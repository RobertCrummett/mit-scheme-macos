#!/bin/sh
# The tests: "make check" runs the quick ones (this port's checks, the
# REPL in a terminal, what editors get, scripts), "make test" all of them, with MIT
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
if (cd "$work/port" && HOME="$work/port" "$bin/mechanics" --no-init-file \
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

echo "== editors: SWANK for SLIME, --emacs, pipes, comint (tests/editors.py)"
mkdir "$work/editors"
if python3 "$root/tests/editors.py" "$work/editors" "$bin/mit-scheme" "$bin/mechanics" \
     > "$work/editors.log" 2>&1
then
  tail -1 "$work/editors.log"
else
  status=1
  tail -20 "$work/editors.log"
fi

echo "== editors: SLY over slynk (tests/sly.py)"
mkdir "$work/sly"
if python3 -I "$root/tests/sly.py" "$work/sly" "$bin/mit-scheme" "$bin/mechanics" \
     > "$work/sly.log" 2>&1
then
  tail -1 "$work/sly.log"
else
  status=1
  tail -20 "$work/sly.log"
fi

echo "== editors: the language server, --lsp (tests/lsp.py)"
mkdir "$work/lsp"
if python3 -I "$root/tests/lsp.py" "$work/lsp" "$bin/mit-scheme" "$bin/mechanics" \
     > "$work/lsp.log" 2>&1
then
  tail -2 "$work/lsp.log"
else
  status=1
  tail -20 "$work/lsp.log"
fi

echo "== editors: what Neovim's Conjure shows (tests/conjure.py)"
mkdir "$work/conjure"
if python3 -I "$root/tests/conjure.py" "$work/conjure" "$bin/mit-scheme" "$bin/mechanics" \
     > "$work/conjure.log" 2>&1
then
  tail -1 "$work/conjure.log"
else
  status=1
  tail -20 "$work/conjure.log"
fi

echo "== editors: what Emacs's Geiser gets (tests/geiser.py)"
mkdir "$work/geiser"
if python3 -I "$root/tests/geiser.py" "$work/geiser" "$bin/mit-scheme" "$bin/mechanics" \
     > "$work/geiser.log" 2>&1
then
  tail -1 "$work/geiser.log"
else
  status=1
  tail -20 "$work/geiser.log"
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
check error 14 'before
error.scm:2: The object 5, passed as the first argument to car, is not the correct type.' \
  "$bin/mit-scheme" error.scm
check mechanics 0 '(* 3 (expt y 2))' "$bin/mechanics" mechanics.scm
check options-in-any-order 0 '42' "$bin/mit-scheme" --no-init-file --quiet \
  --eval '(begin (display 42) (exit 0))'
check closed-pipe 0 '0' sh -c "\"$bin/mit-scheme\" forever.scm | head -1"
check unknown-option 1 'mit-scheme: unknown option --no-init; did you mean --no-init-file? (see mit-scheme --help)' \
  "$bin/mit-scheme" --no-init args.scm a
# "-" is an argument of --args, not a script (which would be batch mode).
cat > "$s/dash.scm" <<'S'
(exit (if (and (not (nearest-cmdl/batch-mode?))
	       (equal? (command-line-arguments) '("-" "x")))
	  0
	  1))
S
check args-dash 0 '' sh -c "\"$bin/mit-scheme\" --args - x --load dash.scm > /dev/null"
# The environment's variables, by names and with values that are not
# ASCII, each split at its first = (as Windows checks since 42a9981c5).
printf '(write (list (get-environment-variable "ΑΒΓ_CHECK") (get-environment-variable "X_CHECK")))\n' > "$s/env.scm"
check environment-variables 0 '("καλή μέρα" "a=b")' \
  env 'ΑΒΓ_CHECK=καλή μέρα' 'X_CHECK=a=b' "$bin/mit-scheme" env.scm
# The program in a folder whose name is not ASCII and has a space finds
# its bands, its files and its window program by its own name.
moved="$work/my dé θ"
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
# Through a relative link of another name: mech -> mechanics -> mit-scheme.
mkdir "$work/links"
ln -s "../my dé θ/mechanics" "$work/links/mech"
check linked-mechanics 0 '(* 3 (expt y 2))' "$work/links/mech" mechanics.scm

echo "== where Scheme's memory is (src/microcode/ux.c)"
# At 2^43, where the build saved the bands, so they load as saved; if
# that address, or its code view's, is taken (tests/take-address.c takes
# it first), elsewhere, and the band is relocated as it loads.
cc -dynamiclib -o "$work/take-address.dylib" "$root/tests/take-address.c"
cat > "$s/memory.scm" <<'S'
(define (at-2^43?)
  (= (vector-ref ((make-primitive-procedure 'gc-space-status)) 8)
     (expt 2 43)))
(write (list (at-2^43?) (expt 2 70) (> (gc-flip) 0)))
(newline)
(if (environment-bound? (the-environment) 'Lagrange-equations)
    (let ()
      (define ((L m) local) (* 1/2 m (square (velocity local))))
      (pe ((D cube) 'x))
      (pe (((Lagrange-equations (L 'm)) (literal-function 'x)) 't))))
S
for take in memory view; do
  check "memory-$take-taken" 0 '(#f 1180591620717411303424 #t)' \
    env DYLD_INSERT_LIBRARIES="$work/take-address.dylib" TAKE=$take \
    "$bin/mit-scheme" memory.scm
  check "memory-$take-taken-mechanics" 0 '(#f 1180591620717411303424 #t)
(* 3 (expt x 2))
(* m (((expt D 2) x) t))' \
    env DYLD_INSERT_LIBRARIES="$work/take-address.dylib" TAKE=$take \
    "$bin/mechanics" memory.scm
done
check memory-at-2^43 0 '(#t 1180591620717411303424 #t)
(* 3 (expt x 2))
(* m (((expt D 2) x) t))' "$bin/mechanics" memory.scm

echo "== the names the line editor colours (tests/names.scm)"
check names-mit-scheme 0 'names ok' "$bin/mit-scheme" "$root/tests/names.scm" plain
check names-mechanics 0 'names ok' "$bin/mechanics" "$root/tests/names.scm" mechanics

echo "== messages"
# One line, saying what is wrong and what to do.
printf '#| a\n comment |#\n; another\n(define (f x)\n  (car x))\n\n(f 5)\n' > "$s/nested.scm"
printf '(display "in main")\n(newline)\n(load "nested.scm")\n' > "$s/main.scm"
printf '(display "hi")\n(newline\n' > "$s/unclosed.scm"
printf ';;; Not closed:\n(display "hi"\n' > "$s/unclosed-first.scm"
printf ';;; On line 4, past a datum comment:\n#;(not\n   read)\nno-such-name\n' > "$s/datum-comment.scm"
printf '#!/usr/bin/env mechanics\n(lagrange-equation 1)\n' > "$s/slip.scm"
head -c 4096 /dev/zero > "$s/bad.com"
check help-usage 0 'Usage: mit-scheme [OPTION ...] [FILE [ARG ...]]' \
  sh -c "\"$bin/mit-scheme\" --help | head -1"
check help-usage-mechanics 0 'Usage: mechanics [OPTION ...] [FILE [ARG ...]]' \
  sh -c "\"$bin/mechanics\" --help | head -1"
check help-explore 0 '1' sh -c "\"$bin/mit-scheme\" --help | grep -c '(help) shows'"
check version 0 'MIT/GNU Scheme 12.1, with scmutils 20230902 (as mechanics), for macOS on Apple silicon' \
  "$bin/mit-scheme" --version
check option-slip 1 'mit-scheme: unknown option --lod; did you mean --load? (see mit-scheme --help)' \
  "$bin/mit-scheme" --lod main.scm
check option-argument 1 'mit-scheme: --heap needs a whole number, not lots' \
  "$bin/mit-scheme" --heap lots
check no-band 1 "mit-scheme: can't read /nonexistent/x.com (--band): No such file or directory" \
  "$bin/mit-scheme" --band /nonexistent/x.com
check bad-band 1 "mit-scheme: can't load the band bad.com: it is not a band (a file saved by disk-save)" \
  "$bin/mit-scheme" --band bad.com
check small-heap 1 "mit-scheme: can't load the band built in: the heap is too small for it: give a larger --heap, or none" \
  "$bin/mit-scheme" --heap 1
lib=$(cd "$bin" && pwd -P)
check heap-variable 1 'mit-scheme: MITSCHEME_HEAP_SIZE=abc is not a number of blocks; unset it, or make it a whole number' \
  env MITSCHEME_HEAP_SIZE=abc "$bin/mit-scheme" exit.scm
check band-variable 1 "mit-scheme: can't find nosuch.com (MITSCHEME_BAND) in $lib; unset MITSCHEME_BAND to use the band built in" \
  env MITSCHEME_BAND=nosuch.com "$bin/mit-scheme" exit.scm
check band-variable-path 1 "mit-scheme: can't read /nonexistent/x.com (MITSCHEME_BAND): No such file or directory" \
  env MITSCHEME_BAND=/nonexistent/x.com "$bin/mit-scheme" exit.scm
check no-script 1 "mit-scheme: can't find nosuch.scm: file does not exist." \
  "$bin/mit-scheme" nosuch.scm
check folder-script 1 "mit-scheme: can't run .: it is a folder" "$bin/mit-scheme" .
# The line where it happened, in a procedure that a file defines.
check error-line 14 'in main
nested.scm:5: The object 5, passed as the first argument to car, is not the correct type.' \
  "$bin/mit-scheme" main.scm
printf ';;; An error on line 4, in f,\n;;; which line 6 calls.\n(define (f x)\n  (car x))\n\n(f 1)\n(display "not reached")\n' > "$s/in-procedure.scm"
printf ';;; For loads.scm: an error on\n;;; line 4 when called.\n(define (first-of x)\n  (car x))\n' > "$s/loaded.scm"
printf ';;; Line 4 here calls a procedure that loaded.scm defines,\n;;; and the error is on its line 4.\n(load "loaded.scm")\n(first-of 1)\n' > "$s/loads.scm"
check error-in-procedure 14 'in-procedure.scm:4: The object 1, passed as the first argument to car, is not the correct type.' \
  "$bin/mit-scheme" in-procedure.scm
check error-in-loaded-file 14 'loaded.scm:4: The object 1, passed as the first argument to car, is not the correct type.' \
  "$bin/mit-scheme" loads.scm
# Lines that end in a name, whose newlines the reader peeks at, count.
printf ';;; Lines 3 and 4 end in a name.\n(define x 1)\nx\nx\n(car x)\n' > "$s/names-end-lines.scm"
check error-after-names 14 'names-end-lines.scm:5: The object 1, passed as the first argument to car, is not the correct type.' \
  "$bin/mit-scheme" names-end-lines.scm
check unclosed 14 'hi
unclosed.scm:2: Premature EOF: the form that starts here is not closed' \
  "$bin/mit-scheme" unclosed.scm
check unclosed-first 14 'unclosed-first.scm:2: Premature EOF: the form that starts here is not closed' \
  "$bin/mit-scheme" unclosed-first.scm
check datum-comment 14 'datum-comment.scm:4: Unbound variable: no-such-name' \
  "$bin/mit-scheme" datum-comment.scm
# But an EOF too soon in a port the file reads is that port's.
printf ';;; Reads a port that ends too soon.\n(read (open-input-string "(a"))\n' > "$s/short-read.scm"
check short-read 0 1 sh -c "\"$bin/mit-scheme\" short-read.scm 2>&1 |
  grep -c '^short-read.scm:2: Premature EOF on #\\[[^]]*\\]\$'"
check did-you-mean 14 'slip.scm:2: Unbound variable: lagrange-equation; did you mean Lagrange-equations or Lagrange-equations-1?' \
  "$bin/mechanics" slip.scm
# A file's "-*- coding: ... -*-" line, even after "#!", is applied.
printf '#!/usr/bin/env mit-scheme\n;;; -*- coding: iso-8859-1 -*-\n(write (map char->integer (string->list "\351t\351")))\n' > "$s/latin1.scm"
check coding-line 0 '(233 116 233)' "$bin/mit-scheme" latin1.scm
check coding-line-load 0 '(233 116 233)' "$bin/mit-scheme" --quiet --load latin1.scm --eval '(exit 0)'
# A UTF-8 file that starts with a byte-order mark, as editors on Windows
# save it, reads as if it had none.
printf '\357\273\277;;; Saved with a byte-order mark.\n(display "bom")\n' > "$s/bom.scm"
check byte-order-mark 0 'bom' "$bin/mit-scheme" bom.scm
check byte-order-mark-load 0 'bom' "$bin/mit-scheme" --quiet --load bom.scm --eval '(exit 0)'
# An abort ends a script, or batch mode, as an error does.
printf '(define (f n) (+ 1 (f n)))\n(f 0)\n(display "after")\n' > "$s/deep.scm"
check stack-overflow 14 'deep.scm:2: Aborting!: maximum recursion depth exceeded' \
  "$bin/mit-scheme" deep.scm
check batch-stack-overflow 14 'mit-scheme: Aborting!: maximum recursion depth exceeded' \
  sh -c "\"$bin/mit-scheme\" --quiet < deep.scm"
# Also when the code blocks interrupts as it runs and as it unwinds,
# which on the full stack would signal the overflow again: the after
# thunk runs once the stack is empty.
cat > "$s/unwind.scm" <<'S'
;;; A stack overflow in code that blocks interrupts, as it runs and as it
;;; unwinds.
(define (f n) (+ 1 (f n)))
(dynamic-wind (lambda () #f)
	      (lambda () (without-interruption (lambda () (f 0))))
	      (lambda () (without-interruption (lambda () (open-input-string "")))))
S
check stack-overflow-unwinding 14 'unwind.scm:4: Aborting!: maximum recursion depth exceeded' \
  "$bin/mit-scheme" unwind.scm
check batch-stack-overflow-unwinding 14 'mit-scheme: Aborting!: maximum recursion depth exceeded' \
  sh -c "\"$bin/mit-scheme\" --quiet < unwind.scm"
# So does running out of memory, also with 14.
printf ';;; Too much for --heap 100:\n(define l (iota 1000000))\n' > "$s/oom.scm"
check out-of-memory 14 'oom.scm:2: out of memory; try a larger --heap.' \
  "$bin/mit-scheme" --heap 100 oom.scm
check batch-out-of-memory 14 'mit-scheme: out of memory; try a larger --heap.' \
  sh -c "\"$bin/mit-scheme\" --heap 100 --quiet < oom.scm"
check batch-error 14 'mit-scheme: The object 5, passed as the first argument to car, is not the correct type.' \
  sh -c "echo '(car 5) (display 2)' | \"$bin/mit-scheme\" --quiet"
check batch-error-in-loaded-file 14 ';Loading "loaded.scm"... done
loaded.scm:4: The object 1, passed as the first argument to car, is not the correct type.' \
  sh -c "printf '(load \"loaded.scm\")\n(first-of 1)\n' | \"$bin/mit-scheme\" --quiet"
check debug 0 '1' sh -c "echo '(exit 0)' | \"$bin/mit-scheme\" --debug error.scm 2>&1 |
  grep -c '^;Use (restart 1) to return to level 1, or (restart) to choose from 2 options.\$'"
# An error in code loaded from a file, and the debugger, plain: upstream's
# text and the lines of the code loaded; an error in code typed has none.
cp "$root/tests/srcpos.scm" "$s/srcpos.scm"
check debugger-source-lines 0 '1' sh -c "printf '(load \"srcpos.scm\")\n((L-free-rectangular 3) (vector 1))\n(debug)\nu\nl\nq\n(car 5)\n' |
  \"$bin/mit-scheme\" --no-init-file 2>&1 | tr '\n' '~' |
  grep -c '~;The object 1, passed as the second argument to vector-ref, is not in the correct range.~;at srcpos.scm:3~;Use (restart 1) to return to level 1, or (restart) to choose from 2 options.~.*~3 debug> u~Subproblem level: 1~Expression (from stack):~    (let ((vx (velocities local 0)) (vy <!>))~      (\* 1/2 m (+ (square vx) (square vy))))~ subproblem being executed (marked by <!>):~    (velocities local 1)~ at srcpos.scm:7~Environment created by a LAMBDA special form~~ applied to: (#(1))~.*~3 debug> l~(let [^~]*~  [^~]*~ at srcpos.scm:6~.*~;The object 5, passed as the first argument to car, is not the correct type.~;Use (restart 1) '"
# An unbound name, in a REPL without the line editor (from a pipe): the
# names a slip away, before the restarts.
check repl-did-you-mean 0 '1' sh -c "echo '(fold-lft + 0 (list 1 2))' |
  \"$bin/mit-scheme\" --no-init-file 2>&1 | tr '\n' '~' |
  grep -c '~;Unbound variable: fold-lft~;Did you mean fold-left?~;Use (restart 1) '"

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
