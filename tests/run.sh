#!/bin/sh
# The tests: "make check" runs the quick ones (this port's checks, the
# REPL in a terminal, scripts), "make test" all of them, with MIT
# Scheme's own tests (about a minute).  They run on copies in
# build/test, where each part's output is.
#
#   sh tests/run.sh [all] [TEST=runtime/test-string]
set -u
root=$(cd "$(dirname "$0")/.." && pwd)
bin=$root/build
work=$root/build/test
all=${1:-}
rm -rf "$work"
mkdir -p "$work"
# Not the REPL history and settings of ~/.mit-scheme.
export MITSCHEME_REPL_HISTORY="$work/history"
export MITSCHEME_REPL_SETTINGS="$work/settings.scm"
export MITSCHEME_GRAPHICS_HIDDEN=1
export LANG=en_US.UTF-8
status=0

echo "== this port's checks (tests/macos.scm)"
mkdir "$work/port"
if (cd "$work/port" && "$bin/mechanics" --no-init-file \
      --load "$root/tests/macos.scm" < /dev/null) > "$work/port.log" 2>&1
then
  echo "$(grep -c '^ok ' "$work/port.log") passed"
else
  status=1
  grep -a '^FAIL ' "$work/port.log" || tail -20 "$work/port.log"
fi

echo "== the REPL in a terminal (tests/repl.py)"
mkdir "$work/repl"
if (cd "$work/repl" && python3 "$root/tests/repl.py" "$bin/mechanics") \
     > "$work/repl.log" 2>&1
then
  echo "passed"
else
  status=1
  tail -20 "$work/repl.log"
fi

echo "== scripts"
s=$work/scripts
mkdir "$s"
cat > "$s/args.scm" <<'S'
#!/usr/bin/env mit-scheme
(write (command-line-arguments))
S
chmod +x "$s/args.scm"
printf '(display "before")\n(car 5)\n(display "after")\n' > "$s/error.scm"
printf '(exit 3)\n' > "$s/exit.scm"
printf "(pe ((D (lambda (x) (* x x x))) 'y))\n" > "$s/mechanics.scm"
printf '(let loop ((i 0)) (write i) (newline) (loop (+ i 1)))\n' > "$s/forever.scm"
# check NAME EXPECTED-STATUS EXPECTED-OUTPUT COMMAND...: the output is
# standard output and standard error, together.
check () {
  name=$1 want_status=$2 want=$3
  shift 3
  got=$(cd "$s" && "$@" 2>&1)
  got_status=$?
  if [ "$got_status" = "$want_status" ] && [ "$got" = "$want" ]; then
    echo "ok    $name"
  else
    status=1
    echo "FAIL  $name: status $got_status, output:"
    echo "$got" | head -5
  fi
}
check arguments 0 '("a" "b c" "é")' "$bin/mit-scheme" args.scm a "b c" é
check '#! line' 0 '("x")' env PATH="$bin:$PATH" ./args.scm x
check exit-status 3 '' "$bin/mit-scheme" exit.scm
check error 14 'before;The object 5, passed as the first argument to car, is not the correct type.' \
  "$bin/mit-scheme" error.scm
check mechanics 0 '(* 3 (expt y 2))' "$bin/mechanics" mechanics.scm
check options-in-any-order 0 '42' "$bin/mit-scheme" --no-init-file --quiet \
  --eval '(begin (display 42) (exit 0))'
check closed-pipe 0 '0' sh -c "\"$bin/mit-scheme\" forever.scm | head -1"
check unknown-option 1 'mit-scheme: unknown option --no-init (mit-scheme --help lists them)' \
  "$bin/mit-scheme" --no-init args.scm a
# "-" is an argument of --args, not a script (which would be batch mode).
cat > "$s/dash.scm" <<'S'
(exit (if (and (not (nearest-cmdl/batch-mode?))
	       (equal? (command-line-arguments) '("-" "x")))
	  0
	  1))
S
check args-dash 0 '' sh -c "\"$bin/mit-scheme\" --args - x --load dash.scm > /dev/null"
# The program in a folder whose name is not ASCII finds its bands, its
# files and its window program by its own name.
moved="$work/dé-θ"
mkdir "$moved"
cp "$bin/mit-scheme" "$moved/"
ln -s mit-scheme "$moved/mechanics"
cat > "$s/moved.scm" <<'S'
(define (shows-source? procedure)
  (string-search-forward "(list-copy"
			 (with-output-to-string (lambda () (pp procedure)))
			 0))
(write (list (if (shows-source? list-copy) 'source 'no-source)
	     (graphics-type-name (graphics-type (make-graphics-device 'macos)))))
S
check moved-program 0 '(source macos)' "$moved/mit-scheme" moved.scm
check moved-mechanics 0 '(* 3 (expt y 2))' "$moved/mechanics" mechanics.scm

if [ "$all" = all ]; then
  echo "== MIT Scheme's tests (tests/check.scm)"
  # On a copy, where they are compiled; ../src is for compiler/test-toplev.
  mkdir "$work/upstream"
  cp -R "$root/tests" "$work/upstream/tests"
  ln -s "$root/src" "$work/upstream/src"
  (cd "$work/upstream/tests" && echo '(load "check.scm")' |
     env FAST=y nice "$bin/mit-scheme" --no-init-file) > "$work/upstream.log" 2>&1
  passed=$(grep -c '^PASSED: ' "$work/upstream.log")
  # Apple's processors do not trap on floating-point exceptions.
  failed=$(grep -a '^FAILED: ' "$work/upstream.log" | grep -v '"microcode/test-flonum-except"')
  echo "$passed passed; microcode/test-flonum-except fails, as expected"
  if [ -n "$failed" ] || [ "$passed" -lt 1 ]; then
    status=1
    echo "$failed"
    grep -a -A1 '^;.* failed [0-9]* sub-tests' "$work/upstream.log" |
      grep -a '^ *assertion' | sort | uniq -c | sort -rn | head -20
  fi
fi
exit $status
