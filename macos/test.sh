#!/bin/sh
# Test what macos/build.sh made, its package in build/dist:
#
#   1. this port's checks (macos/check.scm): compiled code, scmutils, and
#      the graphics device, with no windows shown;
#   2. the REPL's line editor, in a pseudo-terminal;
#   3. MIT Scheme's own tests (tests/check.scm, under a minute), compiled
#      in place into files that git ignores.  The expected failures are
#      in macos/NOTES.md.
#
#   sh macos/test.sh [runtime/test-string]   (that upstream test only)
#
# The output of each part is in build/logs.
set -eu

root=$(cd "$(dirname "$0")/.." && pwd)
logs=$root/build/logs
scratch=$root/build/check
test=${1:-}
dist=$(ls -d "$root"/build/dist/mit-scheme-*-macos-arm64 2>/dev/null | tail -1)
[ -n "$dist" ] && [ -x "$dist/mechanics" ] ||
  { echo "no package in build/dist: run macos/build.sh first" >&2; exit 1; }
rm -rf "$scratch"
mkdir -p "$scratch" "$logs"
# Not the REPL history and settings in ~/.mit-scheme.
export MITSCHEME_REPL_HISTORY="$scratch/history"
export MITSCHEME_REPL_SETTINGS="$scratch/settings"
export MITSCHEME_GRAPHICS_HIDDEN=1
status=0

echo "== this port's checks"
if (cd "$scratch" && "$dist/mechanics" --no-init-file \
      --load "$root/macos/check.scm" < /dev/null) > "$logs/check.log" 2>&1; then
  grep -c '^ok ' "$logs/check.log" | sed 's/$/ passed/'
else
  status=1
  grep -a '^FAIL ' "$logs/check.log" || tail -20 "$logs/check.log"
fi

echo "== the REPL in a terminal"
if TERM=xterm-256color python3 - "$dist/mechanics" > "$logs/repl.log" 2>&1 <<'EOF'
import os, pty, re, select, sys, time
pid, fd = pty.fork()
if pid == 0:
    os.execv(sys.argv[1], sys.argv[1:])
seen = b""
def expect(pattern):
    # Wait up to 30 s for PATTERN in the output since the last match.
    global seen
    end = time.time() + 30
    while not re.search(pattern, seen):
        ready = select.select([fd], [], [], max(0, end - time.time()))[0]
        data = os.read(fd, 65536) if ready else b""
        if not data:
            sys.exit("expected %r, after:\n%s" % (pattern, seen.decode(errors="replace")))
        seen += data
    seen = seen[re.search(pattern, seen).end():]
def send(text):
    os.write(fd, text.encode())
expect(rb"1 \]=> ")
send("(define (f x) (* x x))\r"); expect(rb"#\| f \|#")
send("(f 12)\r"); expect(rb"#\| 144 \|#")
# Errors are red, and leave the REPL at level 1.
send("(car 5)\r"); expect(rb"\x1b\[0;1;31m;The object 5, passed as the first")
expect(rb"1 \]=> ")
# The history: up twice is (f 12).
send("\x1b[A\x1b[A\r"); expect(rb"#\| 144 \|#")
# Unicode, and scmutils' printer.
send("(string-length \"θ̇ λ\")\r"); expect(rb"#\| 4 \|#")
send("((D (literal-function 'g)) 't)\r"); expect(rb"\(\(D g\) t\)")
send("(exit)\r")
# Read to the end: Scheme's exit waits until its output is read.
end = time.time() + 30
while time.time() < end:
    if select.select([fd], [], [], 1)[0]:
        try:
            if not os.read(fd, 65536):
                break
        except OSError:
            break
code = os.waitstatus_to_exitcode(os.waitpid(pid, 0)[1])
sys.exit("exit code %d" % code if code else None)
EOF
then
  echo "passed"
else
  status=1
  tail -20 "$logs/repl.log"
fi

echo "== MIT Scheme's tests"
(cd "$root/tests" && echo '(load "check.scm")' |
   env FAST=y ${test:+TEST="$test"} nice -n 10 "$dist/mit-scheme" --no-init-file) \
  > "$logs/tests.log" 2>&1 || true
grep -c '^PASSED: ' "$logs/tests.log" | sed 's/$/ test files passed/'
if grep -a '^FAILED: ' "$logs/tests.log"; then
  status=1
  # How the tests failed: each message once, with how many times.
  grep -a -A1 '^;.* failed [0-9]* sub-tests' "$logs/tests.log" |
    grep -a '^ *assertion' | sort | uniq -c | sort -rn | head -20
fi
grep -q '^PASSED: \|^FAILED: ' "$logs/tests.log" || { status=1; tail -20 "$logs/tests.log"; }
exit $status
