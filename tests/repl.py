# The REPL in a pseudo-terminal, for tests/run.sh: the line editor,
# colours, the history, Unicode, scmutils' printer and its mathematics,
# and a file name that is not ASCII.  Run in a scratch folder as
#   python3 tests/repl.py build/mechanics
import codecs, fcntl, os, pty, re, select, struct, subprocess, sys, termios, time, unicodedata

# The REPL's history and settings: files in the scratch folder, unless
# run.sh gives its own, never the user's ~/.mit-scheme.
os.environ.setdefault("MITSCHEME_REPL_HISTORY", os.path.abspath("history"))
os.environ.setdefault("MITSCHEME_REPL_SETTINGS", os.path.abspath("settings.scm"))

with open("é.scm", "w", encoding="utf-8") as f:
    f.write('(define from-file "é")\n')

SGR = re.compile(rb"\x1b\[[0-9;]*m")
GREY = rb"\x1b\[0;90m"          # the note style: the REPL's own words
RESET = rb"\x1b\[0m"

class Terminal:
    # Enough of a terminal for the REPL: a screen and its scrollback, of
    # characters with their colours, and the answer to ESC [ 6 n, "where
    # is the cursor?".  A cleared screen goes to the scrollback, as in
    # Terminal.app and iTerm2.
    def __init__(self, rows, columns):
        self.rows, self.columns = rows, columns
        self.screen = [self.blank() for _ in range(rows)]
        self.scrollback = []
        self.row = self.column = 0
        self.wrap_due = False
        self.sgr = ""
        self.decoder = codecs.getincrementaldecoder("utf-8")("replace")
        self.pending = ""
    def blank(self):
        return [[" ", ""] for _ in range(self.columns)]
    def linefeed(self):
        if self.row == self.rows - 1:
            self.scrollback.append(self.screen.pop(0))
            self.screen.append(self.blank())
        else:
            self.row += 1
    def put(self, char):
        if unicodedata.combining(char) and self.column + self.wrap_due > 0:
            cell = self.screen[self.row][self.column - (not self.wrap_due)]
            cell[0] += char
            return
        if self.wrap_due:
            self.column, self.wrap_due = 0, False
            self.linefeed()
        self.screen[self.row][self.column] = [char, self.sgr]
        if self.column == self.columns - 1:
            self.wrap_due = True
        else:
            self.column += 1
    def csi(self, params, final):
        numbers = [int(p) if p.isdigit() else 0 for p in params.split(";")]
        n = max(1, numbers[0])
        if params.startswith("?"):
            return b""
        if final == "m":
            if params in ("", "0"):
                self.sgr = ""
            elif params.startswith("0;"):
                self.sgr = params[2:]
            else:
                self.sgr = self.sgr + ";" + params if self.sgr else params
            return b""
        self.wrap_due = False
        if final == "A": self.row = max(0, self.row - n)
        elif final == "B": self.row = min(self.rows - 1, self.row + n)
        elif final == "C": self.column = min(self.columns - 1, self.column + n)
        elif final == "D": self.column = max(0, self.column - n)
        elif final in "Hf":
            self.row = min(self.rows, max(1, numbers[0])) - 1
            self.column = min(self.columns, max(1, numbers[1] if len(numbers) > 1 else 1)) - 1
        elif final == "J":
            if numbers[0] == 0:
                self.screen[self.row][self.column:] = self.blank()[self.column:]
                for r in range(self.row + 1, self.rows):
                    self.screen[r] = self.blank()
            elif numbers[0] == 2:
                used = [r for r in range(self.rows) if self.line(self.screen[r])]
                self.scrollback += self.screen[:used[-1] + 1] if used else []
                self.screen = [self.blank() for _ in range(self.rows)]
            elif numbers[0] == 3:
                self.scrollback = []
        elif final == "K":
            self.screen[self.row][self.column:] = self.blank()[self.column:]
        elif final == "n" and params == "6":
            return ("\x1b[%d;%dR" % (self.row + 1, self.column + 1)).encode()
        return b""
    def feed(self, data):
        # Returns what the terminal answers.
        text = self.pending + self.decoder.decode(data)
        self.pending = ""
        answer = b""
        i = 0
        while i < len(text):
            char = text[i]
            if char == "\x1b":
                m = re.match(r"\x1b\[([0-9;?]*)([@-~])", text[i:])
                if m:
                    answer += self.csi(m.group(1), m.group(2))
                    i += m.end()
                    continue
                if len(text) - i < 16 and re.fullmatch(r"\x1b(\[[0-9;?]*)?", text[i:]):
                    self.pending = text[i:]
                    break
                i += 2
                continue
            if char == "\r": self.column, self.wrap_due = 0, False
            elif char == "\n": self.wrap_due = False; self.linefeed()
            elif char == "\b": self.column, self.wrap_due = max(0, self.column - 1), False
            elif char == "\t": self.column = min(self.columns - 1, (self.column // 8 + 1) * 8)
            elif char >= " ": self.put(char)
            i += 1
        return answer
    def resize(self, rows, columns, like_wezterm=False):
        # Rows are cut or filled out, not wrapped anew; when there are
        # fewer, those above the cursor go to the scrollback.  WezTerm
        # drops blank rows below the cursor first, then puts rows from the
        # top in the scrollback, the cursor's too (it stays in the top
        # row), and when there are more, takes rows back from it.
        fit = lambda cells: (cells + self.blank())[:columns]
        blank = lambda cells: all(char == " " for char, _ in cells)
        self.columns = columns
        self.scrollback = [fit(cells) for cells in self.scrollback]
        screen = [fit(cells) for cells in self.screen]
        while len(screen) > rows:
            if like_wezterm and self.row < len(screen) - 1 and blank(screen[-1]):
                screen.pop()
            elif self.row > 0 or like_wezterm:
                self.scrollback.append(screen.pop(0))
                self.row = max(0, self.row - 1)
            else:
                screen.pop()
        while like_wezterm and len(screen) < rows and self.scrollback:
            screen.insert(0, self.scrollback.pop())
            self.row += 1
        self.rows = rows
        self.screen = screen + [self.blank() for _ in range(rows - len(screen))]
        self.column, self.wrap_due = min(self.column, columns - 1), False
    def line(self, cells):
        # A row as text, with {SGR} where the colours change ({} for none).
        out, sgr = "", ""
        for char, cell_sgr in cells:
            if cell_sgr != sgr:
                out += "{%s}" % cell_sgr
                sgr = cell_sgr
            out += char
        return re.sub(r"(\{\})? +$", "", out)
    def text(self):
        # The scrollback and the screen, after a line break, without the
        # empty rows at the end.
        lines = [self.line(cells) for cells in self.scrollback + self.screen]
        while lines and not lines[-1]:
            lines.pop()
        return "\n" + "\n".join(lines)

def take(data):
    # What the program wrote, as the terminal sees it; it may answer.
    global seen, everything
    seen += data
    everything += data
    answer = terminal.feed(data)
    if answer:
        os.write(fd, answer)

ROWS, COLUMNS = 60, 100

def start(program, **env):
    # PROGRAM in a pseudo-terminal, with ENV added to the environment.
    global pid, fd, seen, everything, terminal
    pid, fd = pty.fork()
    if pid == 0:
        fcntl.ioctl(0, termios.TIOCSWINSZ, struct.pack("HHHH", ROWS, COLUMNS, 0, 0))
        os.environ["TERM"] = "xterm-256color"
        # Not the colour depth of the terminal the tests run in.
        for name in ["COLORTERM", "TERM_PROGRAM", "TERM_PROGRAM_VERSION"]:
            os.environ.pop(name, None)
        os.environ.update(env)
        os.execv(program, [program, "--no-init-file"])
    seen = everything = b""
    terminal = Terminal(ROWS, COLUMNS)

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
        take(data)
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
            take(os.read(fd, 65536))

def resize(rows, columns, like_wezterm=False):
    # The window changes size; the program is told (SIGWINCH).
    terminal.resize(rows, columns, like_wezterm)
    fcntl.ioctl(fd, termios.TIOCSWINSZ, struct.pack("HHHH", rows, columns, 0, 0))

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
            take(data)
    else:
        os.kill(pid, 9)
        os.waitpid(pid, 0)
        sys.exit("(exit) did not end the program, after:\n%s"
                 % everything[-600:].decode(errors="replace"))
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
send("(lagrange-equation 1)\r"); expect(GREY + rb";Did you mean Lagrange-equations or Lagrange-equations-1\?",
                                     raw=True)
send("(help)\r"); expect(rb"\(source 'Lagrangian\)   where Lagrangian is defined")
expect(rb"1 \]=> ")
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
# Aborts are the REPL's own words too: Ctrl-G, too deep a recursion, out
# of memory, and the restart to the top level.  An interrupt key's note
# is on a line of its own (no "^G;Quit!"), also after Ctrl-C's menu.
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
send("(make-vector 1000000000)\r")
expect(GREY + rb";Aborting!: out of memory \(for more, start Scheme with --heap 200000\)"
       + RESET, raw=True)
send("(restart 1)\r"); expect(GREY + rb";Abort!" + RESET, raw=True)
finish()
# The farewell at exit is grey too.
if not re.search(GREY + rb"[^\x1b\r\n]+" + RESET + rb"\r\n$", everything):
    sys.exit("no grey farewell: %r" % everything[-100:])
# And still when the editor has been turned off and on again: its
# settings are applied again.
start(sys.argv[1])
expect(rb"1 \]=> ")
send("(line-editor #f)\r"); expect(rb"\]=> ")
send("(line-editor #t)\r"); expect(rb"\]=> ")
finish()
if not re.search(GREY + rb"[^\x1b\r\n]+" + RESET + rb"\r\n$", everything):
    sys.exit("no grey farewell after (line-editor #f) and #t: %r" % everything[-100:])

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
def shown(*rows):                      # one after another, as written
    expect(b"\r\n" + b"".join(re.escape(row.encode()) + rb" *\r\n" for row in rows))
# Scripts are raised and lowered letters, or a line below (y has no
# lowered letter) with the exponent in the column of the subscript; h k
# l m n p s t are lowered too, from another font.
send("(show-expression '(+ (* 1/2 m (expt xdot_r 2)) (expt v_y 2) (expt q (+ n 1))))\r")
shown("½ m ẋᵣ² + v² + q¹⁺ⁿ", "           y")
send("(show-expression '(+ x_rot k_b y_s))\r")
shown("k  + xᵣₒₜ + yₛ", " b")
# A free particle in a frame turning at Omega: its Lagrangian, a value,
# and its Lagrange equations.
send("(define ((L-rotating m Omega) local)"
     " (let ((q (coordinate local)) (v (velocity local)))"
     " (+ (* 1/2 m (+ (square (ref v 0)) (square (ref v 1))))"
     " (* 1/2 m (square Omega) (+ (square (ref q 0)) (square (ref q 1))))"
     " (* m Omega (- (* (ref q 0) (ref v 1)) (* (ref v 0) (ref q 1)))))))\r")
expect(rb"#\| L-rotating \|#")
send("((L-rotating 'm 'Omega) (up 't (up 'x_r 'y_r) (up 'xdot_r 'ydot_r)))\r")
expect(re.escape("#|\r\n½ Ω² m xᵣ² + ½ Ω² m yᵣ² + Ω m xᵣ ẏᵣ − Ω m ẋᵣ yᵣ"
                 " + ½ m ẋᵣ² + ½ m ẏᵣ²\r\n|#".encode()))
send("(show-expression (((Lagrange-equations (L-rotating 'm 'Omega))"
     " (up (literal-function 'x_r) (literal-function 'y_r))) 't))\r")
shown("┌ −Ω² m xᵣ(t) − 2 Ω m Dyᵣ(t) + m D²xᵣ(t) ┐",
      "└ −Ω² m yᵣ(t) + 2 Ω m Dxᵣ(t) + m D²yᵣ(t) ┘")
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
    # The input as last drawn in BEFORE, with its styles marked so: the
    # row with the prompt, in the last drawing that wrote it (one that
    # only moves the cursor writes no row).
    last = [d for d in before.split(b"\x1b[?25l")[1:] if re.search(rb"(?:\]=>|error>) ", d)][-1]
    text = re.split(rb"(?:\]=>|error>) ", last, maxsplit=1)[1].split(b"\r")[0]
    text = text.replace(b"\x1b[K", b"")      # a row written again ends so
    # Each mark where the colours of the characters change, as on a screen.
    out, sgr, shown = "", "", ""
    for piece in re.split(rb"(\x1b\[[0-9;]*m)", text):
        m = re.fullmatch(rb"\x1b\[(?:0;)?([0-9;]*)m", piece)
        if m:
            sgr = "" if m.group(1) == b"0" else m.group(1).decode()
        elif piece:
            if sgr != shown:
                out += "{%s}" % sgr
                shown = sgr
            out += piece.decode()
    return out

def prompt():
    # Wait for an empty prompt: the editor is reading keys.  (Keys sent
    # before are echoed by the terminal, which the REPL does not know of.)
    expect(rb"(\]=>|error>) (\x1b\[0m)?(\x1b\[K)?\r\x1b\[\d+C\x1b\[\?25h", raw=True)

def colours(text, pattern, after=None):
    # Enter TEXT; it was drawn as PATTERN; wait for AFTER, then the prompt.
    send(text + "\r")
    before = expect(rb"\x1b\[\?25h\r\r\n", raw=True)
    got = drawn(before)
    if not re.match(pattern.replace("{", r"\{").replace("}", r"\}"), got):
        sys.exit("the colours of %s: %s" % (text, got))
    if after:
        expect(after)
    prompt()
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

# The cursor on a parenthesis or bracket shows it and its match, from
# either end; just after a closing one, the opening one.  Those in a
# string, a comment, #\( or |a(| do not count, and one with no match is
# left alone.  Ctrl-G leaves each line.
def keys(text):
    # Type TEXT; the input as drawn then.
    send(text); idle(0.4)
    return drawn(everything)

def parens(text, *steps):
    # Type TEXT, then each step's keys; each is drawn as its pattern.
    for typed, pattern in [(text, steps[0])] + list(zip(steps[1::2], steps[2::2])):
        got = keys(typed)
        if not re.fullmatch(pattern.replace("{", r"\{").replace("}", r"\}"), got):
            sys.exit("the parentheses of %r after %r: %s" % (text, typed, got))
    send("\x07"); expect(rb";Quit!"); prompt()

right = lambda n: "\x1b[C" * n
start(mit_scheme)
prompt()
parens("(+ 1 (* 2 3))", r"{7}\({1}\+{} {33}1{} \({1}\*{} {33}2{} {33}3{}\)\)",
       "\x1b[H", r"{7}\({1}\+{} {33}1{} \({1}\*{} {33}2{} {33}3{}\){7}\)",
       right(5), r"\({1}\+{} {33}1{} {7}\({1}\*{} {33}2{} {33}3{7}\){}\)",
       right(5), r"\({1}\+{} {33}1{} \({1}\*{} {33}2{} {33}3{}\)\)",
       right(1), r"\({1}\+{} {33}1{} {7}\({1}\*{} {33}2{} {33}3{7}\){}\)")
plain = r'\({1}list{} {32}"\("{} {33}#\\\({} {36}\'\|a\(\|{} {33}1{}\)'
parens('(list "(" #\\( \'|a(| 1)', r'{7}' + plain[:-4] + r'{}\)',
       "\x1b[H", r'{7}' + plain[:-4] + r'{7}\)',
       right(7), plain, right(5), plain, right(5), plain)
parens("(car '(1))", r"{7}\({1}car{} {36}'{}\({33}1{}\)\)")
parens("(car (cdr x)", r"\({1}car{} {7}\({1}cdr{} x\)",
       "\x1b[H", r"\({1}car{} \({1}cdr{} x\)",
       right(5), r"\({1}car{} {7}\({1}cdr{} x{7}\)")
parens("[1 (2)]", r"{7}\[{33}1{} \({33}2{}\)\]", "\x1b[H", r"{7}\[{33}1{} \({33}2{}\){7}\]")
parens("#\\", r"{33}#\\")
finish()

# A key is drawn at once, in the styles the text had (what was typed
# takes the style before it); then the text is analysed, and drawn again
# if that changes its styles.  Keys typed ahead are drawn once.
start(mit_scheme)
prompt()
send("(ca"); idle(0.5)
mark = len(everything)
send("r"); idle(0.5)
renders = [drawn(b"\x1b[?25l" + r) for r in everything[mark:].split(b"\x1b[?25l")[1:]]
if renders != ["(car", "({1}car"]:
    sys.exit("a key, drawn at once and then coloured: %r" % renders)
mark = len(everything)
send(" '(1 2))"); idle(0.5)
renders = everything[mark:].count(b"\x1b[?25l")
if renders > 2:
    sys.exit("keys typed ahead were drawn %d times" % renders)
send("\r"); expect(rb";Value"); prompt()
finish()

# An input taller than the window fills it, and the rows shown follow
# the cursor, as an editor shows a file: none of it reaches the
# scrollback until Enter writes it there, once and in order, and a key
# writes only the rows that changed.  Up to the first row, a row above
# the window edited on the way, and down to the end, a row added there
# and taken away:
ROWS = 40
start(mit_scheme)
ROWS = 60
prompt()
tall = "(list 'first-row" + "".join("\r'row-%d" % i for i in range(2, 81))
send(tall); idle(2)
mark = len(everything)
for key in ["\x1b[A"] * 59 + ["Q"] + ["\x1b[A"] * 20:   # Q on 'row-21
    send(key); idle(0.05)
top_row = re.sub(r"\{[0-9;]*\}", "", terminal.line(terminal.screen[0]))
for key in ["\x1b[B"] * 79 + ["\x1b[F"] + list(" 'last\r'extra") + ["\x7f"] * 7:
    send(key); idle(0.05)
widest = max(len(d) for d in everything[mark:].split(b"\x1b[?25l"))
send(")\r"); expect(rb";Value"); prompt()
text = re.sub(r"\{[0-9;]*\}", "", terminal.text())
rows = [int(n) for n in re.findall(r"'row-(\d+)", text)]
if ("(list 'first-row" not in top_row or text.count("(list 'first-row") != 1
        or rows != list(range(2, 81)) or "'row-21Q\n" not in text
        or "'row-80 'last\n" not in text or "'extra" in text):
    sys.exit("a long input in a short window, after Enter:\n" + text[-1500:])
if widest >= 300:
    sys.exit("a key in a long input wrote %d bytes" % widest)
# The window changes size under it, here as WezTerm's does: shorter, with
# the cursor in the top row, so that rows go into the scrollback, and
# then taller, so that they come back with lines above them.  The input
# is drawn again in the window: the rows of it that came back are
# written over, and the lines above are left, the scrollback as it was.
send(tall); idle(2)
for _ in range(39):
    send("\x1b[A"); idle(0.05)
before = len(terminal.scrollback)
def shows(first, cursor):
    # The window's rows are the input's from 'row-FIRST on, the cursor on
    # 'row-CURSOR.
    found = [re.search(r"'row-(\d+)", terminal.line(cells)) for cells in terminal.screen]
    numbers = [int(m.group(1)) if m else None for m in found]
    if numbers != list(range(first, first + terminal.rows)) or numbers[terminal.row] != cursor:
        sys.exit("after a resize to %d rows, the window shows rows %s, the cursor on %s:\n%s"
                 % (terminal.rows, numbers, numbers[terminal.row], terminal.text()[-3000:]))
resize(30, 100, like_wezterm=True); idle(0.5); shows(41, 41)
resize(50, 100, like_wezterm=True); idle(0.5); shows(31, 41)
if len(terminal.scrollback) != before:
    sys.exit("a resize under a long input took the scrollback from %d rows to %d"
             % (before, len(terminal.scrollback)))
send("Z\x1b[F)\r"); expect(rb";Value"); prompt()
text = re.sub(r"\{[0-9;]*\}", "", terminal.text())
rows = [int(n) for n in re.findall(r"'row-(\d+)", text)]
if (text.count("(list 'first-row") != 2 or rows != list(range(2, 81)) * 2
        or "'row-41Z)\n" not in text):
    sys.exit("a long input in a window resized, after Enter:\n" + text[-1500:])
finish()

# Settings changed at the prompt, for the session: a style, the styles
# shown in their colours, mistakes.  The session is shown again in the
# new style: none is left in the old one.
def screen(pattern, present=True):
    # Whether the terminal shows PATTERN, with colours marked as in
    # drawn(); \n is a line break, and the screen starts with one.
    text = terminal.text()
    found = re.search(pattern.replace("{", r"\{").replace("}", r"\}"), text)
    if bool(found) != present:
        sys.exit("the screen %s %s:\n%s" % ("lacks" if present else "has",
                                            pattern, text))

def together(*lines):
    # Whether LINES are lines of the screen, one after another, as text.
    text = re.sub(r"\{[0-9;]*\}", "", terminal.text()) + "\n"
    if "\n" + "\n".join(lines) + "\n" not in text:
        sys.exit("not on the screen together: %r\n%s" % (lines, text))

start(mit_scheme)
prompt()
colours("(line-editor 'style 'procedure '(underline))", r"\({1}line-editor")
colours("(car '(1 2))", r"\({4}car({} | ){36}'", rb";Value")
send("(line-editor 'styles)\r")
expect(rb"\r\n\x1b\[0;4mprocedure\x1b\[0m +\(underline\)\r\n", raw=True); prompt()
send("(line-editor 'nosuch 1)\r")
expect(rb";Not a setting of the line editor \(styles, style, colors, "); prompt()
send("(line-editor 'style 'procedure '(purplish))\r")
expect(rb";Unknown style word: purplish"); prompt()
colours("(line-editor 'style 'procedure '(bright-red))", r"\({4}line-editor")
colours("(cdr '(1 2))", r"\({91}cdr", rb";Value")
screen(r"\({91}car({} | ){36}'")
screen(r"\n{91}procedure({})? +({})?\(underline\)\n")
screen(r";Not a setting of the line editor \(styles, style,")
screen(r"1 \]=> {}\({91}cdr")
screen(r"{4}", False)
finish()

# (line-editor 'colors #f) takes the colours off the screen too.
start(mit_scheme)
prompt()
colours("(car '(1 2))", r"\(", rb";Value")
colours("(line-editor 'colors #f)", r"\(")
before = colours("(cdr '(3 4))", r"\(cdr '\(3 4\)\)$", rb"Value")
if re.search(rb"\x1b\[0;", before[before.rindex(b"\x1b[?25l"):]):
    sys.exit("colours after (line-editor 'colors #f): %r" % before[-200:])
together("1 ]=> (car '(1 2))", ";Value: 1")
screen(r"{[0-9]", False)
finish()

# A colour scheme loaded at the prompt repaints what is on the screen:
# earlier prompts, input, values and notes, and nothing else.
with open("theme.scm", "w") as f:
    f.write("(line-editor 'style 'prompt '(cyan))\n"
            "(line-editor 'style 'procedure '(underline))\n"
            "(line-editor 'style 'string '(red))\n"
            "(line-editor 'style 'value '(green))\n"
            "(line-editor 'style 'note '(blue))\n")
start(mit_scheme)
prompt()
colours('(string-append "one" "two")', r"\(", rb";Value")
send("(define (sq x)"); expect(rb"sq"); idle(0.1)
send("\n"); idle(0.1)
send("(* x x))\r"); expect(rb";Value"); prompt()
colours('(begin (run-shell-command "echo from-cmd") (write-string "café φ\u0307 end") 5)',
        r"\(", rb";Value")
colours("(make-string 130 #\\w)", r"\(", rb";Value")
colours("(write-string (list->string (list #\\escape #\\[ #\\3 #\\5 #\\m #\\o #\\w #\\n #\\escape #\\[ #\\m #\\!)))",
        r"\(", rb";Unspecified")
colours("(car 5)", r"\(", rb"correct type")
colours('(load "theme.scm")', r"\(", rb"done")
colours('(string-append "x" "y")', r"\(", rb";Value")
screen(r'\n{36}1 \]=> {}\({4}string-append({} | ){31}"one"({} {31}| )"two"{}\)\n(\n)?{34};Value:({} | ){32}"onetwo"')
screen(r"\n{36}1 \]=> {}\({1;34}define{} \({4}sq({} | )x\)\n")
screen(r"\({4}\*({} | )x x\)\)\n{34};Value:({} | ){32}sq")
screen(r"\nfrom-cmd\n")
screen("\ncafé φ\u0307 end\n")
screen(r'{32}"w+({})?\n({32})?w+"')
screen(r"{35}own({})?!")
screen(r"{1;31};The object 5")
screen(r'{34};Loading "theme.scm"')
screen(r'\({4}string-append({} | ){31}"x"')
screen(r"{1;35}", False)
screen(r'{33}"|{32}"one"', False)
screen(r"\({1}car", False)
finish()

# When the session is longer than the screen, a new colour scheme shows
# all of it again: what has scrolled off the top, what was cleared, and
# what was typed for a program.
start(mit_scheme, COLORTERM="truecolor")
prompt()
colours('(string-append "first" "one")', r"\(", rb";Value")
colours("(clear)", r"\(")
send("(read-line)\r"); idle(0.3)
send("typed by hand\r"); expect(rb";Value"); prompt()
colours("(do ((i 0 (+ i 1))) ((= i 90)) (write (list 'row i)) (newline))", r"\(", rb"row 89")
colours("""(begin (line-editor 'style 'procedure '("#ff8800")) (line-editor 'style 'value '(bold "#08f" "on-#101010")))""",
        r"\(", rb"Unspecified")
colours("(car '(last))", r"\(", rb";Value")
screen(r"\n{90}MIT/GNU Scheme running")
screen(r'\({38;2;255;136;0}string-append({} | ){32}"first"')
screen(r'{90};Value:({} | ){1;38;2;0;136;255;48;2;16;16;16}"firstone"')
screen(r"\ntyped by hand\n")
screen(r'{90};Value:({} | ){1;38;2;0;136;255;48;2;16;16;16}"typed by hand"')
together("(row 0)", "(row 1)", "(row 2)")
together("(row 41)", "(row 42)")
together("(row 88)", "(row 89)")
screen(r"\({38;2;255;136;0}car")
screen(r"{1}", False)
finish()

# Once the window has changed size, where the rows are is not known (a
# terminal may wrap them anew): a new style shows the session again, at
# the new width.
start(mit_scheme)
prompt()
colours("(make-string 70 #\\w)", r"\(", rb";Value")
resize(40, 60)
colours("(line-editor 'style 'procedure '(underline))", r"\(", rb"Unspecified")
colours("(car '(1 2))", r"\({4}car", rb";Value")
text = re.sub(r"\{[0-9;]*\}", "", terminal.text())
if text.count("MIT/GNU Scheme running") != 1 or not re.search(r'\n;Value: "w{51}\nw{19}"\n', text):
    sys.exit("after the window changed size:\n" + terminal.text())
screen(r"\({4}make-string")
finish()

# With (scrollback #f), what has scrolled away stays as it was; and
# (color-depth 4) gives the nearest of the terminal's sixteen colours.
with open("keep-settings.scm", "w") as f:
    f.write("(scrollback #f)\n(color-depth 4)\n")
start(mit_scheme, MITSCHEME_REPL_SETTINGS=os.path.abspath("keep-settings.scm"))
prompt()
colours('(string-append "first" "one")', r"\(", rb";Value")
colours("(do ((i 0 (+ i 1))) ((= i 90)) (write (list 'row i)) (newline))", r"\(", rb"row 89")
colours("""(line-editor 'style 'procedure '("#ff1010"))""", r"\(", rb"Unspecified")
colours("(car '(last))", r"\(", rb";Value")
screen(r'\({1}string-append({} | ){32}"first"')
screen(r"\({91}line-editor")
screen(r"\({91}car")
finish()

# A style's colours can be given in hexadecimal, before and behind; a
# terminal with sixteen colours (color-depth 4) is given the nearest.
start(mit_scheme, COLORTERM="truecolor")
colours("(line-editor 'style 'procedure '(bold \"#ff8800\" \"on-#123\"))", r"\({1}line-editor")
colours("(car '(1 2))", r"\({1;38;2;255;136;0;48;2;17;34;51}car", rb";Value")
send("(line-editor 'style 'procedure '(\"#ff88\"))\r")
expect(rb'Unknown style word: "#ff88"'); prompt()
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

# The debugger, after an error in a let of the user's, with error levels
# on: its prompt and its own words are notes, expressions are coloured as
# input is, the <!> that marks the subexpression being executed is in the
# debug-mark style, #[...] objects are plain, the arguments are data, ?'s
# letters are keywords, c colours a procedure's name, v writes its value
# as the REPL does, and the hint after e names the console's keys.  Its
# output is recorded with the names of its styles, so new styles show it
# again.
with open("levels-settings.scm", "w") as f:
    f.write("(error-levels #t)\n")

def command(keys, word, then=rb"debug> "):
    # Once the debugger reads keys, type KEYS; wait for WORD, then THEN.
    idle(0.1)
    send(keys); expect(re.escape(word).encode())
    if then:
        expect(then)

def debug_session(**env):
    start(mit_scheme, MITSCHEME_REPL_SETTINGS=os.path.abspath("levels-settings.scm"), **env)
    prompt()
    command("(define (f x) (let ((g car)) (let ((a (g x 1))) a)))\r", ";Value", rb"\]=> ")
    command("(f '(1 2))\r", "restart 1", rb"error> ")
    command("(debug)\r", "for commands")
    command("u", "reductions")

debug_session()
for keys, word in [("l", "let"), ("c", "bindings"), ("p", "bindings"), ("o", "named-lambda"),
                   ("h", "Procedure-name"), ("i", "has been called"), ("?", "return FROM")]:
    command(keys, word)
command("v", "xpression", None)
send("(list \"s\" x 'k 1.5)\r"); expect(rb";Value"); expect(rb"debug> ")
command("e", "return to the debugger", rb"\]=> ")
command("x\r", ";Value", None)
prompt()
idle(0.2); send("\x03"); expect(rb"Interrupt option"); send("u"); expect(rb"Up!"); expect(rb"debug> ")
command("q", "Unspecified", None)
prompt()
for pattern in [r"\n{90}There are \d+ subproblems on the stack\.\n",
                r"\n    \(#\[compiled-procedure [^{\n]*\] {36}'{}\({33}1{} {33}2{}\) {33}1{}\)\n",
                r"\n{90}You are now in the debugger\.  Type q to quit, \? for commands\.\n",
                r"\n{90}3 debug> ({})?u\n{90}Subproblem level: 1\n",
                r"\n{90}Expression \(from stack\):\n    \({1;34}let{} \(\(a {1;31}<!>{}\)\)\n      a\)\n",
                r"\n{90} subproblem being executed \(marked by {1;31}<!>{90}\):\n    \(g x {33}1{}\)\n",
                r"\n{90}Environment created by a {1;34}LET{90} special form\n",
                r"\n{90} applied to: {}\(#\[compiled-procedure [^{\n]*\]\)\n",
                r"\n{90}3 debug> ({})?l\n\({1;34}let{} \(\(a \(g x {33}1{}\)\)\)\n  a\)\n",
                r"\n{1}g{} = #\[compiled-procedure ",
                r"\n{90}Environment created by the procedure: {1}F\n",
                r"\nx = \(1 2\)\n",
                r"\n{90}3 debug> ({})?o\n\({1;34}named-lambda{} \({1}f{} x\)\n",
                r"\n{90}SL#  Procedure-name          Expression\n",
                r"\n\d+ +{90};compiled code\n",
                r"\n{90}3 debug> ({})?i\n{1;31}The procedure #\[compiled-procedure",
                r"\n   {1;34}U{}   {90}move \(Up\) to the next subproblem \(earlier in time\)\n",
                r'\n{90};Value:( {}|{} )\("s" \(1 2\) k 1\.5\)\n',
                r"\n{90};Type Ctrl-C then U to return to the debugger\.\n",
                r"\n{90};Up!\n"]:
    screen(pattern)
screen(r"C-c C-u", False)
colours("(line-editor 'style 'debug-mark '(reverse))", r"\(", rb"Unspecified")
colours("(line-editor 'style 'note '(cyan))", r"\(", rb"Unspecified")
screen(r"\n{36}3 debug> ({})?u\n{36}Subproblem level: 1\n")
screen(r"\n    \({1;34}let{} \(\(a {7}<!>{}\)\)\n")
screen(r"\(marked by {7}<!>{36}\):\n")
screen(r"{1;31}<!>", False)
screen(r"{90}(Subproblem|3 debug|There are)", False)
finish()

# In mechanics the debugger shows scmutils' objects as the REPL writes
# them, not simplified: here an up of literal numbers, as an argument (on
# one line), a binding's value and a constant in the expression.  v's
# value is written, and simplified, as at the REPL.
start(sys.argv[1], MITSCHEME_REPL_SETTINGS=os.path.abspath("levels-settings.scm"))
prompt()
command("(define ((L-free-rectangular m) local)"
        " (let ((vx (velocities local 0)) (vy (velocities local 1)))"
        " (* 1/2 m (+ (square vx) (square vy)))))\r", "|#", rb"\]=> ")
command("(define (L-free-polar m) (compose (L-free-rectangular m) (F->C p->r)))\r",
        "|#", rb"\]=> ")
command("((L-free-polar 'm) (up 't (up 'r 'phi) (up 'rdot 'phidot)))\r",
        "restart 1", rb"error> ")
command("(debug)\r", "for commands")
for keys, word in [("u", "reductions"), ("c", "bindings"), ("h", "Procedure-name")]:
    command(keys, word)
command("v", "xpression", None)
send("local\r"); expect(rb"\|#"); expect(rb"debug> ")
command("q", "No return value", None)
prompt()
for pattern in [r"\n{90}Expression \(from stack\):\n    \(#\[compiled-procedure [^\n]*\]\n"
                r"     \({1}up{} t\n         \({1}up{} \({1}\*{} \({1}\+{} r \.\.\.\) \({1}cos{} \.\.\.\)\)",
                r"\n{90} applied to: {}\(\({36}up{} {36}t{} \({36}up{} \({36}\*{} \({36}\+{} {36}r{} "
                r"\({36}\*{} {33}0{} {36}rdot{}\)\)[^\n]*\n{90}The execution history",
                r"\nlocal = \(up t \(up \(\* \(\+ r \(\* 0 rdot\)\) \(cos \(\+ phi \(\* 0 phidot\)\)\)\)",
                r"\n{90}#\|\n\(up\n t\n \(up \(\* r \(cos phi\)\) \(\* r \(sin phi\)\)\)\n"]:
    screen(pattern)
screen(r"\*number\*", False)
screen(r"#\(t", False)
finish()

# Where a frame's code came from: after an error in a procedure loaded
# from a file (srcpos.scm), the debugger's u shows the file and line of
# the subexpression being executed, l those of the frame's expression,
# both as notes.  Code typed at the REPL has none.
with open(os.path.join(os.path.dirname(os.path.abspath(__file__)), "srcpos.scm")) as f:
    srcpos = f.read()
with open("srcpos.scm", "w") as f:
    f.write(srcpos)
start(mit_scheme, MITSCHEME_REPL_SETTINGS=os.path.abspath("levels-settings.scm"))
prompt()
command('(load "srcpos.scm")\r', ";Value", rb"\]=> ")
command("((L-free-rectangular 3) (vector 1))\r", "restart 1", rb"error> ")
command("(debug)\r", "for commands")
command("u", "srcpos.scm:7")
command("l", "srcpos.scm:6")
command("q", "Unspecified", None)
prompt()
command("(source-location (lambda (x) x))\r", ";Value", rb"error> ")
together("3 debug> u", "Subproblem level: 1", "Expression (from stack):",
         "    (let ((vx (velocities local 0)) (vy <!>))",
         "      (* 1/2 m (+ (square vx) (square vy))))",
         " subproblem being executed (marked by <!>):", "    (velocities local 1)",
         " at srcpos.scm:7", "Environment created by a LAMBDA special form")
screen(r"\n({90} | {90})at srcpos\.scm:7\n")
together("3 debug> l", "(let ((vx (velocities local 0)) (vy (velocities local 1)))",
         "  (* 1/2 m (+ (square vx) (square vy))))", " at srcpos.scm:6")
screen(r"\n({90} | {90})at srcpos\.scm:6\n")
screen(r"\n{90};Value: {}#f\n")
finish()

# After an error in code loaded from a file, at the prompt that comes
# back: ";at srcpos.scm:3" as a note, the line of the innermost code that
# has a location (the vector-ref that failed, in velocities).  An error
# in code typed at the REPL has none.
start(mit_scheme)
prompt()
command('(load "srcpos.scm")\r', ";Value", rb"\]=> ")
command("((L-free-rectangular 3) (vector 1))\r", "srcpos.scm:3", rb"\]=> ")
command("(car 5)\r", "first argument", rb"\]=> ")
finish()
together(";The object 1, passed as the second argument to vector-ref, is not in the correct range.",
         ";at srcpos.scm:3")
screen(r"\n{90};at srcpos\.scm:3\n")
screen(r"correct type\.\n\n{1;35}1 \]=>")

# The case that asked for it: a Lagrangian in a file, which calls
# scmutils' velocities (compiled) with a local tuple that has none.  u
# goes from the compiled frame to the line of the call.
with open("lagrangian.scm", "w") as f:
    f.write(";;; A Lagrangian, with scmutils' velocities.\n\n"
            "(define ((L-free-particle mass) local)\n"
            "  (let ((v (velocities local)))\n"
            "    (* 1/2 mass (dot-product v v))))\n")
start(sys.argv[1], MITSCHEME_REPL_SETTINGS=os.path.abspath("levels-settings.scm"))
prompt()
command('(load "lagrangian.scm")\r', "|#", rb"\]=> ")
command("((L-free-particle 3) (up 't (up 1 2)))\r", "restart 1", rb"error> ")
command("(debug)\r", "for commands")
command("u", "lagrangian.scm:4")
command("q", "No return value", None)
prompt()
finish()
screen(r"\n{90};at lagrangian\.scm:4\n")
together(" subproblem being executed (marked by <!>):", "    (velocities local)",
         " at lagrangian.scm:4")

# The debugger is plain with NO_COLOR, with the editor off, and when the
# input and output are not a terminal.
debug_session(NO_COLOR="1")
command("h", "Procedure-name")
command("q", "Unspecified", None)
prompt()
finish()
together("3 debug> u", "Subproblem level: 1", "Expression (from stack):", "    (let ((a <!>))")
if re.search(rb"\x1b\[0;[0-9]", everything):
    sys.exit("colours in the debugger with NO_COLOR")
start(mit_scheme, MITSCHEME_REPL_SETTINGS=os.path.abspath("levels-settings.scm"))
prompt()
command("(line-editor #f)\r", "Value", rb"\]=> ")
mark = len(everything)
command("(car 1)\r", "restart 1", rb"error> ")
command("(debug)\r", "for commands")
command("u", "Subproblem level")
command("q", "error> ", None)
finish()
if b"\x1b[" in everything[mark:]:
    sys.exit("escapes in the debugger with the editor off: %r" % everything[mark:mark + 300])
with open("piped-settings.scm", "w") as f:
    f.write("(colors #t)\n")
piped = subprocess.run([mit_scheme, "--no-init-file"], capture_output=True, timeout=60,
                       input=b'(display "piped")\n(squar 2)\n(debug)\nuhq(exit)\n',
                       env=dict(os.environ, MITSCHEME_REPL_SETTINGS=os.path.abspath("piped-settings.scm")))
out = piped.stdout + piped.stderr
if b"piped" not in out or b"debug> u\nSubproblem level: 1" not in out or b"\x1b" in out:
    sys.exit("the debugger, piped: %r" % out[-600:])

# NO_COLOR: no grey, in the banner either.
start(mit_scheme, NO_COLOR="1")
expect(rb"^(\x1b\[6n)?MIT/GNU Scheme running under ", raw=True)
send("(+ 1 2)\r"); expect(rb";Value: 3", raw=True)
finish()
if re.search(GREY, everything):
    sys.exit("grey with NO_COLOR")

# Tab completes a name from those the REPL's environment binds
# (ide-completions); mit-scheme's reader folds case, so a name begun in
# capitals completes in lower case.  Shift-Tab shows under the input the
# parameters of the call it is in: a procedure's, from its code (map's
# without the entity map itself), or a special form's.  As Windows'
# tests/repl/complete.txt.
start(mit_scheme)
prompt()
send("(string-pad-l"); idle(0.2); send("\t"); expect(rb"string-pad-left")
send(' "ab" 4)\r'); expect(rb';Value: "  ab"')
prompt()
send("(STRING-PAD-R"); idle(0.2); send("\t"); expect(rb"\(string-pad-right")
send(' "ab" 4)\r'); expect(rb';Value: "ab  "')
for call, hint in [("(string-pad-left", rb"\(string-pad-left string n #!optional char\)"),
                   ("(let", rb"\(let bindings \. body\)"),
                   ("(map", rb"\(map procedure first \. rest\)")]:
    prompt()
    send(call); idle(0.2); send("\x1b[Z"); expect(hint)
    send("\x07"); expect(rb"Quit!")
# In a string, a file name, ignoring case, as macOS's file systems do:
# completed to the name as it is.
open("Orbit-Data.txt", "w").close()
prompt()
send('(file-exists? "orbit-d'); idle(0.2); send("\t"); expect(rb'"Orbit-Data\.txt')
send('")\r'); expect(rb";Value: #t")
finish()
# In mechanics Tab completes scmutils' names, and Shift-Tab shows a
# generic operator's parameters from its arity, as MIT Scheme names a
# primitive's: (dot-product a1 a2) (complete-mechanics.txt).
start(sys.argv[1])
prompt()
send("(Lagrange-equa"); idle(0.2); send("\t"); expect(rb"Lagrange-equations")
send("\x07"); expect(rb"Quit!")
prompt()
send("(dot-product"); idle(0.2); send("\x1b[Z"); expect(rb"\(dot-product a1 a2\)")
send("\x07"); expect(rb"Quit!")
finish()
