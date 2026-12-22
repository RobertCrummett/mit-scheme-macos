#!/bin/sh
# Build MIT/GNU Scheme 12.1 and scmutils for macOS on Apple silicon, with
# native code, and package them:
#
#   macos/build.sh
#
# Needs Apple's command line tools (xcode-select --install) and nothing
# else.  MIT's AArch64 release and scmutils are downloaded once into
# build/downloads and checked; with them there, the build needs no
# internet connection.  The release has the whole system compiled to
# native code, and the microcode's source.  The steps:
#   1. unpack it into build/mit, and copy over it this repository's
#      sources that differ from it: the microcode and two compiler files
#      (macos/NOTES.md says why);
#   2. build the microcode with the release's configure and make;
#   3. syntax the changed Scheme files with upstream's own scripts
#      (runtime.sf, compiler.sf ...), run by the new microcode, and
#      compile the compiler;
#   4. compile the whole system again with that compiler;
#   5. make runtime.com, and all.com with the REPL line editor and the
#      graphics device;
#   6. install, with the graphics program, and compile scmutils into
#      mechanics.com;
#   7. package build/dist/<name>/ (it runs from wherever it is copied)
#      and build/dist/<name>.tar.gz.
# Each program's output goes to build/logs/<step>.log.
set -eu
# The oldest macOS to run on: 11 is the first for Apple silicon.  (By
# default, programs need the macOS of the SDK that built them.)
export MACOSX_DEPLOYMENT_TARGET=11.0

mit_version=12.1
mit_tarball=mit-scheme-$mit_version-aarch64le.tar.gz
mit_url=https://ftp.gnu.org/gnu/mit-scheme/stable.pkg/$mit_version/$mit_tarball
mit_sha256=708ffec51843adbc77873fc18dd3bafc4bd94c96a8ad5be3010ff591d84a2a8b
scmutils=scmutils-src-20230902
scmutils_url=https://groups.csail.mit.edu/mac/users/gjs/6946/mechanics-system-installation/native-code/$scmutils.tar.gz
scmutils_sha256=f7fb213b1a0ac09e2e0d31e6bd7aa17a6832dd6f865029a8a859b97b5b775b43
package=mit-scheme-$mit_version-macos-arm64
# The repository: the README of the package says where its source is,
# as the GPL asks.
source_url=https://github.com/RobertCrummett/mit-scheme-macos

root=$(cd "$(dirname "$0")/.." && pwd)
build=$root/build
logs=$build/logs
src=$build/mit/mit-scheme-$mit_version/src
inst=$build/inst
lib=$inst/lib/mit-scheme-aarch64le-$mit_version

step() { echo; echo "== $*"; }
fail() { echo "build.sh: $*" >&2; exit 1; }

# run NAME COMMAND...: run COMMAND, at low priority, with its output in
# build/logs/NAME.log; if it fails, show the log's end.
run() {
  name=$1; shift
  if ! nice -n 10 "$@" > "$logs/$name.log" 2>&1; then
    tail -25 "$logs/$name.log" >&2
    fail "$name failed: see build/logs/$name.log"
  fi
}

# scheme NAME DIR OPTION...: run the new Scheme in DIR, with the library
# being built and the microcode OPTIONs (--band and the like), on the
# standard input.  The options go first: the microcode stops reading
# options at the first it does not know (--batch-mode is the runtime's),
# and the runtime only warns about the rest, so the build checks.
scheme() {
  name=$1 dir=$2; shift 2
  (cd "$dir" && run "$name" "$src/run-build" "$@" --batch-mode --no-init-file)
  ! grep -q "Unhandled command line options" "$logs/$name.log" ||
    fail "$name: Scheme ignored options: see build/logs/$name.log"
}

# fetch FILE URL SHA256: FILE in build/downloads, downloaded if it is not
# there yet, and checked.
fetch() {
  file=$build/downloads/$1
  if [ ! -f "$file" ]; then
    echo "downloading $2"
    mkdir -p "$build/downloads"
    curl -fL --retry 2 -o "$file.part" "$2" ||
      fail "could not download $2; to build without the internet, put that file in build/downloads"
    mv "$file.part" "$file"
  fi
  [ "$(shasum -a 256 "$file" | cut -d' ' -f1)" = "$3" ] ||
    fail "$file is not the expected file; delete it to download it again"
}

step "checks"
[ "$(uname -s)" = Darwin ] && [ "$(uname -m)" = arm64 ] ||
  fail "this builds for macOS on Apple silicon (arm64)"
xcrun --find cc > /dev/null 2>&1 ||
  fail "Apple's command line tools are missing: run xcode-select --install"
mkdir -p "$logs"
fetch "$mit_tarball" "$mit_url" "$mit_sha256"
fetch "$scmutils.tar.gz" "$scmutils_url" "$scmutils_sha256"
echo "sources ok"

step "sources"
rm -rf "$build/mit" "$build/scmutils"
mkdir -p "$build/mit" "$build/scmutils"
tar -xzf "$build/downloads/$mit_tarball" -C "$build/mit"
tar -xzf "$build/downloads/$scmutils.tar.gz" -C "$build/scmutils"
cp -R "$root/src/microcode/." "$src/microcode/"
# The Scheme files that differ from the release's.  The others keep the
# release's dates, so upstream's scripts leave them alone.
changed=
for f in $(cd "$root/src" && find runtime compiler -type f \( -name '*.scm' -o -name '*.pkg' \)); do
  if ! cmp -s "$root/src/$f" "$src/$f"; then
    cp "$root/src/$f" "$src/$f"
    changed="$changed $f"
  fi
done
echo "changed Scheme files:$changed"

step "microcode"
# --without-x: no X11 graphics even where XQuartz is installed; plots
# have their own windows (macos/NOTES.md).
(cd "$src" && run configure ./configure --prefix="$inst" --without-x)
(cd "$src" && run make make -j"$(sysctl -n hw.ncpu)")

step "runtime and compiler"
scheme runtime-syntax "$src/runtime" --band all.com <<'EOF'
(load "runtime.sf")
EOF
scheme compiler-syntax "$src/compiler" --band all.com <<'EOF'
(begin (load "compiler.sf") (load "compiler.cbf"))
EOF

step "recompile"
# The release's compiled code has a bug of the AArch64 compiler that
# this branch fixes (macos/NOTES.md): a file of it can crash as it
# loads.  So all of it is compiled again, by the fixed compiler, from
# the release's syntaxed files (*.bin), as upstream's scripts (*.cbf)
# compile them.
dirs=$(cd "$src" && find . -name '*.bin' | sed 's|/[^/]*$||' | sort -u | sed 's/.*/"&"/')
scheme recompile "$src" --band runtime.com <<EOF
(begin
  (load-option 'compiler)
  (fluid-let ((compiler:coalescing-constant-warnings? #f))
    (for-each (lambda (dir) (compile-directory dir #f #t))
              '($dirs))))
EOF

step "bands"
rm -f "$src/lib/runtime.com"
scheme runtime-band "$src/runtime" --fasl make.com <<'EOF'
(disk-save "../lib/runtime.com")
EOF
# The line editor and the graphics device: compiled, and built in.
rm -rf "$build/extras"
mkdir -p "$build/extras"
cp "$root/macos/repl/"*.scm "$root/macos/graphics/graphics.scm" "$build/extras/"
rm -f "$src/lib/all.com"
scheme all-band "$build/extras" --band runtime.com <<EOF
(begin
  (load-option 'compiler)
  (load-option 'sf)
  (cf "line-edit")
  (cf "graphics")
  (load "install")
  (load "graphics" (extend-top-level-environment system-global-environment))
  (disk-save "$src/lib/all.com"))
EOF

step "install"
rm -rf "$inst"
(cd "$src" && run install make install)

# The graphics program, for the 'macos graphics device.
xcrun clang -O2 -Wall -fobjc-arc \
  -framework Cocoa -framework CoreText -framework ImageIO \
  -framework UniformTypeIdentifiers \
  -o "$lib/mit-scheme-graphics" "$root/macos/graphics/mit-scheme-graphics.m" \
  > "$logs/graphics.log" 2>&1 || { cat "$logs/graphics.log" >&2; fail "the graphics program failed to compile"; }

step "scmutils"
# MIT's tarball lacks two files that are symbolic links in its tree:
# kernel/ghelper.scm is ghelper-pro.scm and solve/solve.scm is
# nnsolve.scm (MIT's own band shows that choice).  The files in
# macos/scmutils replace scmutils' own; each original must be the one
# the copy was made from.
s=$lib/scmutils
cp -R "$build/scmutils/$scmutils" "$s"
[ -f "$s/kernel/ghelper.scm" ] || cp "$s/kernel/ghelper-pro.scm" "$s/kernel/ghelper.scm"
[ -f "$s/solve/solve.scm" ] || cp "$s/solve/nnsolve.scm" "$s/solve/solve.scm"
overlay() {			# overlay FILE SHA256
  [ "$(shasum -a 256 "$s/$1" | cut -d' ' -f1)" = "$2" ] ||
    fail "scmutils' $1 is not the one macos/scmutils/$1 was made from; merge its changes"
  cp "$root/macos/scmutils/$1" "$s/$1"
}
overlay kernel/custom-repl.scm 81f73f6eec0e7d8fb557c4079a2238a904b6fb2f74fbd2bccf2db0e046f0cd0d
overlay display/open.scm d9ada8b0e87a83879a1aa4dbd20fd7244ecbca97453ec0a304f713cf5c3e2b76
scheme scmutils-compile "$s" --library "$lib" --band all.com <<'EOF'
(load "compile")
EOF
scheme mechanics-band "$s" --library "$lib" --band all.com <<EOF
(begin
  (let ((load-option*
         (let ((load-option load-option))
           (lambda (name #!optional no-error?)
             (if (not (memq name '(edwin x11 x11-screen)))
                 (load-option name no-error?))))))
    (fluid-let ((load-option load-option*))
      (load "load")))
  (load "$root/macos/scmutils/settings.scm" user-generic-environment)
  (disk-save "$lib/mechanics.com"))
EOF

step "package"
dist=$build/dist/$package
rm -rf "$dist" "$dist.tar.gz"
mkdir -p "$dist"
cp -R "$lib" "$dist/lib"
cp "$inst/bin/mit-scheme-aarch64le-$mit_version" "$dist/lib/mit-scheme"
# scmutils as its sources only, for (source 'name).
find "$dist/lib/scmutils" -type f ! -name '*.scm' -delete
sed "s/ @OPTIONS@//" "$root/macos/dist/launcher.sh" > "$dist/mit-scheme"
sed "s/@OPTIONS@/--band mechanics.com/" "$root/macos/dist/launcher.sh" > "$dist/mechanics"
chmod +x "$dist/mit-scheme" "$dist/mechanics"
commit=$(git -C "$root" describe --always --dirty 2>/dev/null || echo unknown)
if [ -n "$source_url" ]; then where="$source_url (commit $commit)"
else where="this port's repository (commit $commit)"
     echo "warning: macos/build.sh sets no source_url: set it before publishing a release" >&2
fi
sed "s|@SOURCE@|$where|" "$root/macos/dist/README.txt" > "$dist/README.txt"
cp "$root/src/COPYING" "$dist/COPYING.txt"
cp "$build/scmutils/$scmutils/COPYING" "$dist/COPYING-scmutils.txt"
tar -czf "$dist.tar.gz" -C "$build/dist" "$package"
echo "$dist  ($(du -sh "$dist" | cut -f1))"
echo "$dist.tar.gz  ($(du -sh "$dist.tar.gz" | cut -f1))"
