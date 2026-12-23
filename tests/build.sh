#!/bin/sh
# Checks of the build itself: that a wrong way to build, or a missing
# need, stops make at once with one clear line ("make check-build", and
# "make test").  A few seconds; they need the programs built.  Most
# checks build in a folder of their own, $B, where nothing is built.
set -u
root=$(cd "$(dirname "$0")/.." && pwd)
work=$root/build/test/build
B=build/test/build/b
make=${MAKE:-make}
rm -rf "$work"
mkdir -p "$work/home" "$work/intel" "$work/no-tools"
cd "$root" || exit 1
# Each check is a make of its own, not a part of the one running it.
unset MAKEFLAGS MFLAGS MAKELEVEL
status=0

# check NAME EXPECTED-STATUS EXPECTED-TEXT COMMAND...: the output,
# standard output and error together, must hold the text, or be empty
# if the text is.
check () {
  name=$1 want_status=$2 want=$3
  shift 3
  got=$("$@" 2>&1)
  got_status=$?
  case $got in
    *"$want"*) found=$([ -n "$want" ] || [ -z "$got" ] && echo yes) ;;
    *) found= ;;
  esac
  if [ "$got_status" = "$want_status" ] && [ -n "$found" ]; then
    echo "ok    $name"
  else
    status=1
    echo "FAIL  $name: status $got_status, output:"
    echo "$got" | head -5
  fi
}
# A make that is fine says nothing: -q only asks if $B is up to date.
fine=1

check wrong-folder 2 'run make in the folder of this Makefile' \
  sh -c 'cd "$1" && "$2" -f "$3/Makefile"' - "$work" "$make" "$root"
check make-C $fine '' \
  sh -c 'cd "$1" && "$2" --no-print-directory -C "$3" B=$4 -q all' - "$work" "$make" "$root" $B
printf '#!/bin/sh\nexit 1\n' > "$work/intel/sysctl"
chmod +x "$work/intel/sysctl"
check intel-mac 2 'this port needs a Mac with Apple silicon' \
  env PATH="$work/intel:$PATH" "$make" B=$B -q all
# A shell under Rosetta (make itself may be arm64 only).
if arch -x86_64 /usr/bin/true 2> /dev/null; then
  check rosetta $fine '' arch -x86_64 /bin/sh -c '"$0" B=$1 -q all' "$make" $B
else
  echo "skip  rosetta (not installed)"
fi
printf '#!/bin/sh\necho "xcrun: error: invalid active developer path" >&2\nexit 1\n' \
  > "$work/no-tools/xcrun"
chmod +x "$work/no-tools/xcrun"
check no-command-line-tools 2 'install the command line tools with xcode-select --install' \
  env PATH="$work/no-tools:$PATH" "$make" B=$B -q all
check cc-not-clang 2 'CC=gcc-none is not a clang that runs' \
  "$make" B=$B CC=gcc-none -q all
check cc-environment $fine '' env CC=gcc-none "$make" B=$B -q all

# Root is shown by ROOT=0, as sudo cannot be used here.
check build-as-root 2 'do not build as root' "$make" B=$B ROOT=0
check root-install-unbuilt 2 'is not up to date: run make first' \
  "$make" B=$B ROOT=0 install PREFIX="$work/root"
check root-install 0 "install $work/root/bin/mit-scheme" \
  "$make" ROOT=0 install PREFIX="$work/root"
[ -x "$work/root/bin/mechanics" ] || { status=1; echo "FAIL  root-install: no $work/root/bin/mechanics"; }

# One make at a time: a make (a program called make that sleeps) holds
# $B.
printf '#include <unistd.h>\nint main (void) { sleep (30); return 0; }\n' > "$work/make.c"
xcrun clang -o "$work/make" "$work/make.c"
"$work/make" &
pid=$!
mkdir -p $B && echo $pid > $B/.make-pid
check two-makes 2 "another make (process $pid) is running in this folder" \
  "$make" B=$B -q all
kill $pid && wait $pid 2> /dev/null
check after-a-make $fine '' "$make" B=$B -q all

check no-internet 2 'cannot download stage 0: connect to the internet' \
  "$make" B=$B STAGE0_URL=http://127.0.0.1:9/x $B/stage0/lib/all.com
[ -e $B/downloads/mit-scheme-12.1-aarch64le.tar.gz.part ] \
  && { status=1; echo "FAIL  no-internet: the .part file is left"; }
echo '<html>Log in to the Wi-Fi</html>' > "$work/portal.html"
check not-the-release 2 "is not MIT's release 12.1 (its SHA-256 differs), so it is deleted" \
  "$make" B=$B STAGE0_URL="file://$(printf %s "$work/portal.html" | sed "s/ /%20/g")" $B/stage0/lib/all.com
[ -e $B/downloads/mit-scheme-12.1-aarch64le.tar.gz ] \
  && { status=1; echo "FAIL  not-the-release: the file is left"; }

# install in the build of the make running this, as a part of it.
mkdir "$work/read-only" && chmod 555 "$work/read-only"
check prefix-not-writable 2 "cannot write in $work/read-only/bin: sudo make install" \
  env MAKELEVEL=1 "$make" install PREFIX="$work/read-only"
# zsh passes the ~ to make.
check prefix-tilde 0 "install $work/home/x/bin/mit-scheme" \
  env HOME="$work/home" MAKELEVEL=1 zsh -f -c '"$0" install PREFIX=~/x' "$make"
[ -x "$work/home/x/bin/mit-scheme" ] && [ ! -e "$root/~" ] \
  || { status=1; echo "FAIL  prefix-tilde: not in $work/home/x/bin"; }

# uninstall takes away what install put, and nothing else.
check uninstall 0 "remove  $work/root/bin/mit-scheme, mechanics" \
  env MAKELEVEL=1 "$make" uninstall PREFIX="$work/root"
[ -e "$work/root/bin/mit-scheme" ] || [ -L "$work/root/bin/mechanics" ] \
  && { status=1; echo "FAIL  uninstall: $work/root/bin is not empty"; }
mkdir -p "$work/other/bin" && cp /bin/echo "$work/other/bin/mit-scheme"
check uninstall-other 0 "left $work/other/bin/mit-scheme, which is not this port's" \
  env MAKELEVEL=1 "$make" uninstall PREFIX="$work/other"
check uninstall-as-root 0 "remove  $work/other/bin/mit-scheme" \
  "$make" ROOT=0 uninstall PREFIX="$work/other"

check configure 0 'Nothing to configure: run make' ./configure
check configure-prefix 1 'run make, then make install PREFIX=/opt/x' \
  ./configure --prefix=/opt/x

chmod 755 "$work/read-only"
exit $status
