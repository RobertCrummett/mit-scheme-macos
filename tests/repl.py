# The REPL in a pseudo-terminal, for tests/run.sh: the line editor,
# colours, the history, Unicode, scmutils' printer and its mathematics,
# and a file name that is not ASCII.  Run in a scratch folder as
#   python3 tests/repl.py build/mechanics
import os, pty, re, select, sys, time

with open("é.scm", "w", encoding="utf-8") as f:
    f.write('(define from-file "é")\n')

SGR = re.compile(rb"\x1b\[[0-9;]*m")
GREY = rb"\x1b\[0;90m"          # the note style: the REPL's own words
RESET = rb"\x1b\[0m"

def start(program, **env):
    # PROGRAM in a pseudo-terminal, with ENV added to the environment.
    global pid, fd, seen, everything
    pid, fd = pty.fork()
    if pid == 0:
        os.environ["TERM"] = "xterm-256color"
        # Not the colour depth of the terminal the tests run in.
        for name in ["COLORTERM", "TERM_PROGRAM", "TERM_PROGRAM_VERSION"]:
            os.environ.pop(name, None)
        os.environ.update(env)
        os.execv(program, [program, "--no-init-file"])
    seen = everything = b""

def expect(pattern, raw=False):
    # Wait up to 30 s for PATTERN in the output since the last match: in
    # the text without its colours, or, if RAW, with them.  Returns what
    # came before the match (if RAW).
    global seen, everything
    end = time.time() + 30
    while True:
        m = re.search(pattern, seen if raw else SGR.sub(b"", seen))
        if m:
            break
        ready = select.select([fd], [], [], max(0, end - time.time()))[0]
        data = os.read(fd, 65536) if ready else b""
        if not data:
            sys.exit("expected %r, after:\n%s" % (pattern, seen.decode(errors="replace")))
        seen += data
        everything += data
    if raw:
        before, seen = seen[:m.start()], seen[m.end():]
        return before
    i, n = 0, m.end()            # past the match, in the text with colours
    while n > 0:
        e = SGR.match(seen, i)
        if e:
            i = e.end()
        else:
            i, n = i + 1, n - 1
    seen = seen[i:]

def send(text):
    os.write(fd, text.encode())

def idle(seconds):
    # Read the output for SECONDS, as a terminal does: an interrupt key
    # throws away output the terminal has not taken yet.
    global seen, everything
    end = time.time() + seconds
    while time.time() < end:
        if select.select([fd], [], [], max(0, end - time.time()))[0]:
            data = os.read(fd, 65536)
            seen += data
            everything += data

def finish():
    global everything
    send("(exit)\r")
    # Read to the end: Scheme's exit waits until its output is read.
    end = time.time() + 30
    while time.time() < end:
        if select.select([fd], [], [], 1)[0]:
            try:
                data = os.read(fd, 65536)
            except OSError:
                break
            if not data:
                break
            everything += data
    code = os.waitstatus_to_exitcode(os.waitpid(pid, 0)[1])
    if code:
        sys.exit("exit code %d" % code)

start(sys.argv[1])
# The banner is the REPL's own words, in grey.
for line in [rb"MIT/GNU Scheme running under ", rb"Copyright \(C\) ",
             rb"Image saved on ", rb"  Release 12\.1 "]:
    expect(GREY + line, raw=True)
expect(rb"1 \]=> ")
send("(define (f x) (* x x))\r"); expect(rb"#\| f \|#")
send("(f 12)\r"); expect(rb"#\| 144 \|#")
# Errors are red, and leave the REPL at level 1.
send("(car 5)\r"); expect(rb"\x1b\[0;1;31m;The object 5, passed as the first", raw=True)
expect(rb"1 \]=> ")
# A name a slip away, in grey, and (help).
send("(lagrange-equation 1)\r"); expect(GREY + rb";Did you mean Lagrange-equations\?", raw=True)
send("(help)\r"); expect(rb"\(source 'name\)"); expect(rb"1 \]=> ")
# The history: up four times is (f 12).
send("\x1b[A\x1b[A\x1b[A\x1b[A\r"); expect(rb"#\| 144 \|#")
# Unicode, and scmutils' printer.
send("(string-length \"θ̇ λ\")\r"); expect(rb"#\| 4 \|#")
send("((D (literal-function 'g)) 't)\r"); expect(rb"\(\(D g\) t\)")
# A file whose name is not ASCII, and its ";Loading" line in grey.
send("(load \"é.scm\")\r")
expect(GREY + re.escape(';Loading "é.scm"...'.encode()), raw=True)
expect(GREY + rb" done" + RESET, raw=True)
expect(rb"#\| from-file \|#")
send("from-file\r"); expect('#| "é" |#'.encode())
# The program's output has no colour; the REPL's words after it are grey.
send('(display (string-append "pl" "ain"))\r')
before = expect(rb"plain", raw=True)
codes = SGR.findall(before)
if codes and codes[-1] != b"\x1b[0m":
    sys.exit("display's output is in colour: %r" % before[-40:])
# ";No return value." on a line of its own after the output, and with no
# empty line above it after none.
before = expect(GREY + rb";No return value\." + RESET, raw=True)
if SGR.sub(b"", before) != b"\r\n":
    sys.exit("not on the next line: %r" % before)
send("(if #f #f)\r")
before = expect(GREY + rb";No return value\." + RESET, raw=True)
if before.endswith(b"\n\r\n"):
    sys.exit("an empty line before ;No return value.: %r" % before[-40:])
# Aborts are the REPL's own words too: Ctrl-G, too deep a recursion, and
# the restart to the top level.  An interrupt key's note is on a line of
# its own (no "^G;Quit!"), also after Ctrl-C's menu.
def own_line(name, before):           # a beep (Ctrl-G) moves nothing
    if not SGR.sub(b"", before).rstrip(b"\x07").endswith(b"\n"):
        sys.exit("%s is not on a line of its own: %r" % (name, before[-40:]))
send("(let loop () (loop))\r"); idle(0.5); send("\x07")
own_line(";Quit!", expect(GREY + rb";Quit!" + RESET, raw=True))
send("(let loop () (loop))\r"); idle(0.5); send("\x03")
expect(rb"Interrupt option \(\? for help\): "); send("u")
own_line(";Up!", expect(GREY + rb";Up!" + RESET, raw=True))
send("(define (deep n) (+ 1 (deep n)))\r"); expect(rb"#\| deep \|#")
send("(deep 1)\r")
expect(GREY + rb";Aborting!: maximum recursion depth exceeded" + RESET, raw=True)
send("(restart 1)\r"); expect(GREY + rb";Abort!" + RESET, raw=True)
finish()
# The farewell at exit is grey too.
if not re.search(GREY + rb"[^\x1b\r\n]+" + RESET + rb"\r\n$", everything):
    sys.exit("no grey farewell: %r" % everything[-100:])

# Plain mit-scheme: the ";Value:" label is grey, the value not.
mit_scheme = os.path.join(os.path.dirname(sys.argv[1]), "mit-scheme")
start(mit_scheme)
send("(+ 1 2)\r"); expect(GREY + rb";Value: " + RESET + rb"3", raw=True)

def value(text):
    # Wait for ";Value: TEXT", and return the text before it, without colours.
    return SGR.sub(b"", expect(GREY + rb";Value: " + RESET + text, raw=True))

def without(name, text, before):
    if re.search(text, before):
        sys.exit("%s: %r in %r" % (name, text, before[-200:]))

# Several forms in one submission run as one: only the last one's value
# is shown, with no prompt between them.  The user's example, two lines
# joined by Ctrl-J (typed, so not as Enter):
send('(display "hello, world")'); time.sleep(0.3)
send("\n"); time.sleep(0.3)
send("(newline)\r"); expect(rb"hello, world\r\n;Unspecified return value")
send("(+ 40 2)\r")
before = value(rb"42")
without("one report", rb";Unspecified", before)
without("no empty prompt", rb"\]=> \r\n", before)
# A definition is seen by the forms after it, a macro too.
send("(define a 1) (+ a 1)\r"); without("define", rb";Value: a", value(rb"2"))
send("(define-syntax add1 (syntax-rules () ((_ x) (+ x 1)))) (add1 41)\r")
without("define-syntax", rb";Value: add1", value(rb"42"))
# An error stops the submission: the form after it does not run.
send('(car 5) (display (string-append "sec" "ond"))\r')
expect(rb"\x1b\[0;1;31m;The object 5", raw=True)
send("(+ 1 1)\r"); without("error", rb"second", value(rb"2"))
# Sent text (vim-slime: LF between the lines): each form still reports.
send("(+ 1 2)\n(+ 3 4)\n"); value(rb"3"); value(rb"7")
finish()
# An older settings file, with styles time and restarts: no error, and
# its time style (dim) is used for ";Took"; a note style is taken for the
# banner.
with open("old-settings.scm", "w") as f:
    f.write("(style 'restarts    '())\n(style 'time        '(dim))\n(show-time 0)\n"
            "(style 'note '(italic))\n")
start(mit_scheme, MITSCHEME_REPL_SETTINGS=os.path.abspath("old-settings.scm"))
expect(rb"\x1b\[0;3mMIT/GNU Scheme running under ", raw=True)
send("(+ 1 2)\r"); expect(rb"\x1b\[0;2m;Took ", raw=True)
# One ";Took", for the whole submission.
send("(define b 1) (+ b 1)\r"); expect(rb";Value: 2")
before = SGR.sub(b"", expect(rb"\x1b\[0;2m;Took ", raw=True))
without("one ;Took", rb";Took", before)
finish()
if b"using the default settings" in everything:
    sys.exit("old-settings.scm was not taken: %r" % everything[-300:])
# Mathematics on a terminal is drawn in Unicode, by show-expression and
# with (math-display #t) for values; the dot over phi takes no column.
with open("math-settings.scm", "w") as f:
    f.write("(math-display #t)\n")
start(sys.argv[1], MITSCHEME_REPL_SETTINGS=os.path.abspath("math-settings.scm"))
send("(show-expression '(up (/ phidot 2) (* -1 (Omega x_1))))\r")
expect(re.escape("\r\n╭  ½ φ\u0307   ╮\r\n╰ −Ω(x₁) ╯\r\n".encode()))
send("(* 'omega_0 (expt 'xdot 2))\r")
expect(re.escape("#|\r\nω₀ ẋ²\r\n|#".encode()))
send("(set! scmutils/unicode-display? #f)\r"); expect(rb"#\| auto \|#")
send("(2d-show-expression '(* omega (/ 1 b)))\r")
expect(rb"\r\n      1\r\nomega -\r\n      b\r\n")
finish()

# Names are coloured by what they are, the same where they are defined
# and where they are used: keywords {1;34}, procedures {1}, numbers {33},
# quoted {36} (the SGR codes after "0;", and {} for none).  Parameters
# and undefined names are plain (but a parameter that is called is a
# procedure), and so is a procedure's name where the text binds or
# defines it as something else; quoted lists are quoted throughout.
def drawn(before):
    # The input as last drawn in BEFORE, with its styles marked so.
    last = before[before.rindex(b"\x1b[?25l"):]
    text = re.split(rb"(?:\]=>|error>) ", last, maxsplit=1)[1].split(b"\r")[0]
    text = re.sub(rb"\x1b\[0;([0-9;]+)m", rb"{\1}", text).replace(b"\x1b[0m", b"{}")
    return text.decode()[2:] if text.startswith(b"{}") else text.decode()

def colours(text, pattern, after=rb"\]=> "):
    # Enter TEXT; it was drawn as PATTERN; wait for AFTER (the next prompt).
    send(text + "\r")
    before = expect(rb"\x1b\[\?25h\r\r\n", raw=True)
    got = drawn(before)
    if not re.match(pattern.replace("{", r"\{").replace("}", r"\}"), got):
        sys.exit("the colours of %s: %s" % (text, got))
    expect(after)
    return before

start(mit_scheme)
for text, pattern, after in [
        ("(define (cube x) (* x x x))", r"\({1;34}define{} \({1}cube{} x\) \({1}\*{} x x x\)\)$", rb";Value"),
        ("(map cube (list 1 2))", r"\({1}map({} | ){1}cube{} \({1}list({} | ){33}1({} {33}| )2{}\)\)$", rb";Value"),
        ("(define five 5)", r"\({1;34}define{} five({} | ){33}5{}\)$", rb";Value"),
        ("(list five nosuch)", r"\({1}list{} five nosuch\)$", rb"Unbound"),
        ("(define-syntax twice (syntax-rules () ((_ e) (begin e e))))", r"\({1;34}define-syntax{} {1;34}twice{} \({1;34}syntax-rules{}", rb";Value"),
        ("(twice (cube five))", r"\({1;34}twice{} \({1}cube{} five\)\)$", rb";Value"),
        ("(let ((list 3) (f (lambda (y) y))) (f list))", r"\({1;34}let{} \(\(list({} | ){33}3{}\) \({1}f{} \({1;34}lambda{} \(y\) y\)\)\) \({1}f{} list\)\)$", rb";Value"),
        ("(define ((curried a) car) (curried car))", r"\({1;34}define{} \(\({1}curried{} a\) car\) \({1}curried{} car\)\)$", rb";Value"),
        ("'(car (define x))", r"{36}'{}\({36}car({} | {})\({36}define({} {36}| )x{}\)\)$", rb";Value"),
        ("(define cube 5) (list cube)", r"\({1;34}define{} cube({} | ){33}5{}\) \({1}list{} cube\)$", rb";Value"),
        ("(define cube car) (cube '(1))", r"\({1;34}define({} | ){1}cube({} {1}| )car{}\) \({1}cube({} | ){36}'{}\({33}1{}\)", rb";Value"),
        ("(define (twice f) (f (f 1)))", r"\({1;34}define{} \({1}twice({} {1}| )f{}\) \({1}f({} | {})\({1}f({} | ){33}1{}\)\)\)$", rb";Value"),
        ("(eq? (the-environment) 'car)", r"\({1}eq\?{} \({1;34}the-environment{}\) {36}'car{}\)$", rb";Value")]:
    colours(text, pattern, after)
send("(car (let loop (("); idle(0.5); send("\x07")
got = drawn(expect(GREY + rb";Quit!", raw=True))
if not re.match(r"\(\{1\}car\{\} \(\{1;34\}let(\{\} | )\{1\}loop\{\} \(\($", got):
    sys.exit("the colours of an unfinished let: %s" % got)
finish()

# Settings changed at the prompt, for the session: a style, the styles
# shown in their colours, mistakes, and no colours.
start(mit_scheme)
colours("(line-editor 'style 'procedure '(underline))", r"\({1}line-editor")
colours("(car '(1 2))", r"\({4}car({} | ){36}'", rb";Value")
send("(line-editor 'styles)\r")
expect(rb"\r\n\x1b\[0;4mprocedure\x1b\[0m +\(underline\)\r\n", raw=True)
send("(line-editor 'nosuch 1)\r")
expect(rb";Not a setting of the line editor \(styles, style, colors, ")
send("(line-editor 'style 'procedure '(purplish))\r")
expect(rb";Unknown style word: purplish")
colours("(line-editor 'colors #f)", r"\({4}line-editor")
before = colours("(cdr '(1 2))", r"\(cdr '\(1 2\)\)$", rb"Value")
if re.search(rb"\x1b\[0;", before[before.rindex(b"\x1b[?25l"):]):
    sys.exit("colours after (line-editor 'colors #f): %r" % before[-200:])
finish()

# A style's colours can be given in hexadecimal, before and behind; a
# terminal with sixteen colours (color-depth 4) is given the nearest.
start(mit_scheme, COLORTERM="truecolor")
colours("(line-editor 'style 'procedure '(bold \"#ff8800\" \"on-#123\"))", r"\({1}line-editor")
colours("(car '(1 2))", r"\({1;38;2;255;136;0;48;2;17;34;51}car", rb";Value")
send("(line-editor 'style 'procedure '(\"#ff88\"))\r")
expect(rb'Unknown style word: "#ff88"')
colours("(line-editor 'color-depth 4)", r"\(")
colours("(line-editor 'style 'procedure '(\"#ff1010\"))", r"\(")
colours("(line-editor 'style 'number '(\"on-#0000e0\"))", r"\(")
colours("(car '(1 2))", r"\({91}car({} | ){36}'{}\({44}1", rb";Value")
# A note style of many words (65 bytes) is still the farewell's.
colours("(line-editor 'color-depth 24)", r"\(")
colours("(line-editor 'style 'note '(bold dim italic underline reverse \"#fff\" \"on-#fff\" \"#eee\"))", r"\(")
finish()
long_note = rb"\x1b\[0;1;2;3;4;7;38;2;255;255;255;48;2;255;255;255;38;2;238;238;238m"
if not re.search(long_note + rb"[^\x1b\r\n]+" + RESET + rb"\r\n$", everything):
    sys.exit("the farewell, in a long style: %r" % everything[-120:])

# The colour depth is guessed from COLORTERM, TERM_PROGRAM (Terminal.app
# from 2.15, iTerm2, WezTerm) and TERM.
with open("hex-settings.scm", "w") as f:
    f.write("(style 'procedure '(\"#ff8800\"))\n")
for env, code in [({}, "38;5;208"),
                  ({"COLORTERM": "truecolor"}, "38;2;255;136;0"),
                  ({"TERM_PROGRAM": "Apple_Terminal", "TERM_PROGRAM_VERSION": "470.2"}, "38;2;255;136;0"),
                  ({"TERM_PROGRAM": "Apple_Terminal", "TERM_PROGRAM_VERSION": "455"}, "38;5;208"),
                  ({"TERM": "xterm"}, "33")]:
    start(mit_scheme, MITSCHEME_REPL_SETTINGS=os.path.abspath("hex-settings.scm"), **env)
    colours("(car '(1 2))", r"\({%s}car" % code, rb";Value")
    finish()

# NO_COLOR: no grey, in the banner either.
start(mit_scheme, NO_COLOR="1")
expect(rb"^MIT/GNU Scheme running under ", raw=True)
send("(+ 1 2)\r"); expect(rb";Value: 3", raw=True)
finish()
if re.search(GREY, everything):
    sys.exit("grey with NO_COLOR")
