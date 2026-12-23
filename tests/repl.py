# The REPL in a pseudo-terminal, for tests/run.sh: the line editor,
# colours, the history, Unicode, scmutils' printer, and a file name
# that is not ASCII.  Run in a scratch folder as
#   python3 tests/repl.py build/mechanics
import os, pty, re, select, sys, time

with open("é.scm", "w", encoding="utf-8") as f:
    f.write('(define from-file "é")\n')

pid, fd = pty.fork()
if pid == 0:
    os.environ["TERM"] = "xterm-256color"
    os.execv(sys.argv[1], [sys.argv[1], "--no-init-file"])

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
# A name a slip away, and (help).
send("(lagrange-equation 1)\r"); expect(rb";Did you mean Lagrange-equations\?")
send("(help)\r"); expect(rb"\(source 'name\)"); expect(rb"1 \]=> ")
# The history: up four times is (f 12).
send("\x1b[A\x1b[A\x1b[A\x1b[A\r"); expect(rb"#\| 144 \|#")
# Unicode, and scmutils' printer.
send("(string-length \"θ̇ λ\")\r"); expect(rb"#\| 4 \|#")
send("((D (literal-function 'g)) 't)\r"); expect(rb"\(\(D g\) t\)")
# A file whose name is not ASCII.
send("(load \"é.scm\")\r"); expect(rb"#\| from-file \|#")
send("from-file\r"); expect('#| "é" |#'.encode())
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
