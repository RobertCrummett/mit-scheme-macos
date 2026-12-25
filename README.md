# MIT/GNU Scheme and scmutils for macOS on Apple silicon

An unofficial native port of [MIT/GNU Scheme](https://www.gnu.org/software/mit-scheme/)
12.1 to Macs with Apple silicon (M1 or later, macOS 11 or later), with
**scmutils**, the mathematics library of *Structure and Interpretation
of Classical Mechanics* (Sussman and Wisdom). It is one program,
`mit-scheme`, with nothing to install beside it: no XQuartz, no Homebrew.

- Native AArch64 compiled code, and the native-code compiler (`cf`).
- scmutils' graphics (`frame`, `plot-function`, ...) open ordinary Mac
  windows; `show-expression` prints the book's notation.
- A line editor for the REPL: multi-line input, history, completion,
  colours.
- Scripts: `mit-scheme file.scm args...`, or a `#!/usr/bin/env mechanics`
  line.
- Editors: SLIME, SLY, xscheme.el, Geiser, Conjure and vim-slime, and a
  language server (`mechanics --lsp`) for Neovim and other LSP editors.
- It passes MIT Scheme's own tests, apart from the floating-point trap
  tests (Apple's processors do not trap).

## Building

You need Apple's command line tools (`xcode-select --install`). In this
folder:

    make            # build/mit-scheme and build/mechanics, about 2 minutes
    make check      # a quick test, about a minute
    make test       # all the tests, about two minutes
    make install    # into /usr/local/bin (PREFIX=... for elsewhere)
    make uninstall  # out of there again (the same PREFIX=...)
    make dist       # build/mit-scheme-12.1-macos-arm64.tar.gz, to give away
    make bench      # timings: start-up, scmutils work, plotting

The first `make` downloads MIT's own release of Scheme 12.1 for AArch64
once, into `build/downloads`: Scheme's compiler is written in Scheme, so
it is needed to compile this one (see [NOTES.md](NOTES.md)). Everything
else is built from `src/`. To build offline, put
`mit-scheme-12.1-aarch64le.tar.gz` in `build/downloads` first.

If something the build needs is missing, `make` stops at once with a
line that says what to do. It cannot say it when the command line tools
themselves are broken, as they can be after a macOS update: if `make`
says `xcrun: error: invalid active developer path`, run
`xcode-select --install`. The C code is compiled by Apple's clang,
whatever `CC` the environment has; `make CC=...` takes another clang,
not GCC. Build as yourself: `sudo make install` installs what `make`
built, and builds nothing.

## Using it

    build/mechanics          # Scheme with scmutils: the system of the book
    build/mit-scheme         # plain MIT/GNU Scheme
    build/mechanics orbit.scm 1 2   # run a script with arguments

`mechanics` is a link to `mit-scheme`: the program starts scmutils when
it is run by that name, or through a link to `mechanics` of any name.
Leave the REPL with `(exit)` or Ctrl-D.

In mechanics:

```scheme
(define ((L-harmonic m k) local)
  (let ((q (coordinate local))
        (v (velocity local)))
    (- (* 1/2 m (square v)) (* 1/2 k (square q)))))

(show-expression
 (((Lagrange-equations (L-harmonic 'm 'k)) (literal-function 'x)) 't))

(define win (frame 0 10 -1.5 1.5))
(plot-function win cos 0 10 .01)

(source 'Lagrange-equations)    ; how scmutils defines it
```

`show-expression` draws with Greek letters, raised and lowered digits
and letters, dots over letters and drawn fraction bars (1/2 is one
character where nothing beside it is tall): name things `'phi`,
`'Omega`, `'x_1`, `'xdot_r`, `'thetadot`, `'thetadotdot`, `'xprime`.
A subscript with no lowered letters (as `y`) goes a line below, with
the exponent in its column. An up is in round brackets and a down in
square ones. Written to a file or a pipe it is plain ASCII,
unless `(set! scmutils/unicode-display? #t)`.

Graphics windows keep their pictures when covered, and do not take the
keyboard from the terminal; closing one hides it, and the next
`(graphics-clear win)` shows it again. The mouse works as with X: in
`(explore-map win map)` of chapter 3, the left button starts a
trajectory, the middle one (or Control and the left) continues it, and
the right one shows the coordinates. A window's title-bar menu copies
or saves the picture; from Scheme,
`(graphics-operation win 'save-image "orbit.png")`.

### The REPL

    Return       runs the input when it is complete, else starts a new line
    Ctrl-J       always a new line
    Up, Down     move between lines, and through earlier inputs
    Tab          completes a name, or a file name in a string;
                 Shift-Tab shows the parameters of the call it is in,
                 a procedure's or a special form's
    Ctrl-R       searches earlier inputs
    Ctrl-G       stops a computation (Ctrl-C asks what to do)
    Ctrl-D       on an empty line, exits

With the cursor on a parenthesis, it and its match are shown in reverse
video; just after a closing one, its opening one.

Several forms entered at once (on one line, or with Ctrl-J between
lines) run as one: only the last one's value is shown, and an error
stops the rest. Sent or pasted text (vim-slime) runs line by line.

In the input a name shows what it is, where it is defined and where it
is used: special forms and macros are blue, procedures bold, quoted
names cyan, variables and names that are not defined plain (so a
procedure that stays plain is missing or misspelt). This follows your
definitions, lets and macros as you type: in `(define (twice f) (f (f
1)))` f is bold, since it is called.

`(help)` shows ways to explore: `(pp x)` pretty-prints x (a procedure's
code), `(pa f)` gives the parameters of f, `(apropos "vector")` the
names that contain "vector", and in mechanics `(source 'Lagrangian)`
where Lagrangian is defined, in scmutils, the runtime or a file loaded. A name that is not bound gets
a "Did you mean" of the names a slip away, and an error in code loaded
from a file the line it happened at (`;at lag.scm:3`).

After an error the same prompt comes back, as in Python; for MIT
Scheme's own `2 error>` levels and debugger, put `(error-levels #t)` in
`~/.mit-scheme/repl-settings.scm`, which also takes `(colors #f)`,
`(float-digits 6)`, `(math-display #t)` (values laid out as
mathematics), `(unicode-math #f)` (mathematics in ASCII) and styles, as
`(style 'procedure '(bright-cyan))` or `(style 'note '(dim))`. `note` is the grey of the REPL's own words
(the banner, `;Value:`, `;No return value.`, `;Loading`, `;Did you
mean`, the farewell at exit), apart from values and what programs write; `time` (`;Took 3.2 s`) and `restarts`
(`;Use (restart 1) ...`) are the same grey, as styles of their own. The
others are `prompt`, `keyword`, `procedure`, `definition` (a name
where it is defined; none unless set), `string`, `number`,
`quoted`, `comment`, `paren-match`, `hint`, `value`, `error` and
`debug-mark` (the debugger's `<!>`). A
style's words are colours and bold, dim, italic, underline and
reverse. A colour is one of the terminal's own (black red green yellow
blue magenta cyan white, also as bright-red, on-red, on-bright-red) or
any at all, as `"#ff8800"` or `"#f80"`, or `"on-#ff8800"` behind the
text. A terminal with fewer colours gets the nearest it has; if Scheme
misjudges the terminal, `(color-depth 24)`, 8 (256 colours) or 4
(sixteen) says what it takes.

The same can be tried at the prompt, for the session, with
`line-editor` and the setting's name, as `(line-editor 'style
'procedure '(bright-cyan))` or `(line-editor 'unicode-math #f)`;
`(line-editor 'styles)` shows every style in its colours.

When the styles change (so also when a file of them is loaded), the
session is shown again in the new ones. While all of it is on the
screen, it is written again where it is; once some has scrolled away,
or the window was resized, the screen and its scrollback are cleared
and the session written out again, which clears too what the terminal
showed before Scheme started. `(scrollback #f)` in the settings file
never clears: then only the rows at the bottom of the screen change.

With error levels on, `(debug)` after an error starts the debugger at
the grey `3 debug>` prompt, where each key is a command: u and d go up
and down the stack, l shows the expression, c the bindings, h a summary
of the stack, e opens a REPL in the frame's environment (Ctrl-C then U
comes back), ? lists the rest and q quits. Its expressions are coloured
as input is, its own words are grey, and the `<!>` that marks the part
being evaluated is in the `debug-mark` style. In `mechanics` it shows
ups, downs, literal numbers and functions as the REPL writes them,
`(up t (up r phi) ...)`, but not simplified; v's value is written as at
the REPL. For code loaded from a file it shows the file and line
(` at lag.scm:6`), and `(source-location procedure)` gives `(file line
column)`, from 0.

The history is in `~/.mit-scheme/repl-history`. `NO_COLOR=1` turns colours off, and
`MITSCHEME_PLAIN_REPL=1` the editor. A file `~/.scheme.init` is loaded
when the REPL starts.

### Scripts

`mit-scheme FILE ARG...` (or `mechanics FILE ARG...`) loads FILE with
no banner and exits: with 0 at its end, with the status it gives to
`(exit n)`, or with 14 after an error it does not handle (or an abort,
or running out of memory), whose message goes to standard error with the file and line, as
`orbit.scm:12: Unbound variable: lagrange-equation; did you mean Lagrange-equations or Lagrange-equations-1?`:
the line where it happened, inside a procedure if a file defined it.
`--debug` (before FILE) starts MIT's error REPL instead. A mistake in
the command line, as an unknown option or a FILE that is not there,
exits with 1.
`(command-line-arguments)` is the list of ARGs. A first line
`#!/usr/bin/env mechanics` makes FILE a command of its own.

The options of MIT Scheme still work: `--load`, `--eval`, `--quiet`,
`--heap BLOCKS`, `--band`, `--library`; `mit-scheme --help` lists them.

### Editors

Emacs with SLIME: `(start-swank)` at the REPL listens on port 4005 of
this Mac only (127.0.0.1), for `M-x slime-connect`. Swank reports the
version of the SLIME it finds in Emacs's packages (`~/.emacs.d/elpa`),
so SLIME does not ask whether to go on; if it does, answer y, or set
`slime-protocol-version` to `'ignore`. These work, with scmutils in
mechanics: the REPL, and `(read-line)` in it; `C-x C-e`, `C-c C-c` and
`C-c C-k` in a buffer; completion and parameter hints; `C-c C-c` at the
REPL, to interrupt; `M-.`, to your files and to the sources of Scheme
and scmutils (read-only copies under `~/Library/Caches/MIT-Scheme/sources`);
`C-c C-w c` and `C-c C-w r`, who calls and who refers to a name; the
debugger (backtrace, a frame's variables and source, evaluation in a
frame, `r` and `R` to restart a frame or return from it, and restarts,
with use-value asking for its value); and the inspector.

Emacs with SLY: with this in your init file, `M-x sly` starts mechanics,
and `C-u M-x sly` asks which of the two (Emacs must find them on its
`exec-path`; else give their full paths).

```elisp
(defun sly-mit-scheme-init (port-file _coding-system)
  (format "(start-slynk %S)\n" port-file))
(setq sly-lisp-implementations
      '((mechanics ("mechanics") :init sly-mit-scheme-init)
        (mit-scheme ("mit-scheme") :init sly-mit-scheme-init)))
(add-hook 'scheme-mode-hook 'sly-editing-mode)
```

Or `(start-slynk)` at the REPL, then `M-x sly-connect`, to 127.0.0.1 and
the port it names (4005, or the next free one). SLY's REPL (with
scmutils' simplified values in mechanics), `C-x C-e`, `C-c C-c` on a
definition, `C-c C-l` and `C-c C-k`, completion, the arglist as you
type, `M-.` (into the runtime's and scmutils' sources too), describe,
apropos, the debugger, the inspector, and `C-c C-c` in the REPL (`C-c
C-b` in a file) to interrupt work, as does `C-c C-c` in the
`*inferior-lisp*` buffer. Stickers, the trace dialog, stepping and
who-calls are not supported, and SLY says so.

`M-x run-scheme` with
xscheme.el (`mit-scheme --emacs`), Geiser (geiser-mit), cmuscheme and
`M-x shell` (the line editor stays off under Emacs), and Neovim's
Conjure work too; vim-slime sends to Scheme in a terminal. Where
Scheme's output is a pipe, as for Conjure, mechanics writes a value as
mit-scheme does, `;Value: (* 2 x)`, simplified. `tests/editors.py`,
`tests/sly.py`, `tests/conjure.py` and `tests/geiser.py` check what each
gets, and `tests/lsp.py` what LSP clients get.

For Geiser, set `geiser-mit-binary` to `"mechanics"`: completion,
parameter hints and values then know scmutils' names and yours, and
show values as the REPL does.

For Conjure, with `mechanics` on your `PATH`, `init.lua` has

```lua
vim.g["conjure#client#scheme#stdio#command"] = "mechanics"
```

and, until Conjure does these itself, the lines below. The first
evaluation then waits for Scheme to start; a prompt ends a reply however
the output is split as it is read, which on a busy computer can be
anywhere; what comes between evaluations is shown a line as soon as it
cannot be the value, and not in pieces; each of several forms gets its
value; a file whose name has `"` or `\` loads (`<localleader>ef`); and
`<localleader>ei` interrupts Scheme (back to the top level, `;Quit!`).

```lua
package.preload["conjure.remote.stdio"] = function(name)
  package.preload[name], package.loaded[name] = nil, nil
  local stdio = require(name)
  local start = stdio.start
  local prompt = "\n%d+ [%]e][=r]r?o?r?> "
  -- The replies in TEXT, each ended by a prompt, and what follows the last.
  local function replies(text)
    local found, from = {}, 2
    text = "\n" .. text
    while true do
      local a, b = text:find(prompt, from - 1)
      if not a then return found, text:sub(from) end
      table.insert(found, text:sub(from, a - 1))
      from = b + 1
    end
  end
  -- How Conjure shows a reply: its last line can be the value.
  local function lines_of(text, fresh)
    if fresh then text = text:gsub("^%s+", "") end
    text = text:gsub("%s+$", "")
    if text == "" then return {} end
    local lines = vim.split(text, "\n", {plain = true})
    for i, line in ipairs(lines) do
      lines[i] = i == #lines and line:match("^;Value: (.*)")
                 or "; (out) " .. line
    end
    return lines
  end
  stdio.start = function(opts)
    local cmd = type(opts.cmd) == "table" and opts.cmd[1] or opts.cmd or ""
    if not (cmd:find("mit%-scheme") or cmd:find("mechanics")) then
      return start(opts)
    end
    local repl, held, fresh, log = nil, "", true, require("conjure.log")
    local function next_eval()     -- as the transport does at a prompt it saw
      repl.current = table.remove(repl.queue, 1)
      if repl.current then repl["immediate-send"](repl.current.code) end
    end
    opts["await-initial-prompt?"] = true
    -- Between evaluations, a line goes out as soon as it cannot be the
    -- value or a prompt; the rest when the prompt has come.
    opts["on-stray-output"] = function(msg)
      local found
      found, held = replies(held .. (msg.out or msg.err or ""))
      for _, reply in ipairs(found) do
        log.append(lines_of(reply, fresh))
        fresh = true
      end
      if #found > 0 and held == "" and not msg["done?"] and repl.current
         and not repl.current.cb then
        next_eval()
      end
      local partial = held:match("[^\n]*$")
      local complete = held:sub(1, #held - #partial)
      local cut = #complete
      if not partial:find("%S")
         or partial:find("^%d+ ?[%]e]?[=r]?r?o?r?>?$") then
        local last = complete:match("()[^\n]*%S[^\n]*\n%s*$")
        cut = not last and 0
              or complete:find("^;Value: ", last) and last - 1
              or complete:find("\n", last)
      end
      local out = held:sub(1, cut)
      if fresh then out = out:gsub("^%s+", "") end
      if out ~= "" then
        local lines = vim.split(out:sub(1, -2), "\n", {plain = true})
        log.append(vim.tbl_map(function(l) return "; (out) " .. l end, lines))
        fresh = false
      end
      held = held:sub(cut + 1)
    end
    repl = start(opts)
    if not repl then return repl end
    -- An evaluation's reply ends at a prompt, wherever the reads split it.
    local send = repl.send
    repl.send = function(code, cb, o)
      if not (o and o["batch?"]) then return send(code, cb, o) end
      local msgs, text = {}, ""
      return send(code, function(msg)
        table.insert(msgs, msg)
        text = text .. (msg.out or msg.err or "")
        if msg["done?"] or text:find("[%]e][=r]r?o?r?> $") then
          cb(msgs)
          if not msg["done?"] then next_eval() end
        end
      end, {})
    end
    local client = package.loaded["conjure.client.scheme.stdio"]
    if client and not client.mit then
      client.mit = true
      client["format-msg"] = function(msg)
        local found, rest = replies(msg.out or "")
        table.insert(found, rest)
        local lines = {}
        for _, reply in ipairs(found) do
          vim.list_extend(lines, lines_of(reply, true))
        end
        return lines
      end
      client["eval-file"] = function(o)
        local path = o["file-path"]:gsub('[\\"]', "\\%0")
        local code = '(load "' .. path .. '")'
        client["eval-str"](vim.tbl_extend("force", o, {code = code}))
      end
    end
    if vim.fn.has("win32") == 1 then
      repl["send-signal"] = function() repl["immediate-send"]("\3\n") end
    end
    return repl
  end
  return stdio
end
```

### Neovim (and other LSP editors)

`mechanics --lsp` (or `mit-scheme --lsp`, without scmutils) serves LSP on
stdin and stdout. It reads your files and never runs them: it reports
reader errors, names that are not defined, and calls with the wrong number
of arguments (`velocities takes 1 argument; 2 given`), and offers
completion, hover, signature help, go to definition (into scmutils' and
the runtime's sources too, read-only copies in
`~/Library/Caches/MIT-Scheme`), symbols, references, rename and
indentation. What the other `.scm` files of the project define counts as
defined, as when chapter1.scm is loaded at the REPL before chapter2.scm.
For Neovim 0.11 or later, with `mechanics` on your `PATH`, in `init.lua`:

```lua
vim.lsp.config('mechanics', {
  cmd = { 'mechanics', '--lsp' },
  filetypes = { 'scheme' },
  root_markers = { '.git' },
})
vim.lsp.enable('mechanics')
```

Then `K` shows what a name is, `Ctrl-]` goes to its definition, `grr` lists
its references, `grn` renames it, `gq` indents, and `Ctrl-X Ctrl-O`
completes.

## What is in this repository

    Makefile       the build
    src/           the sources: MIT/GNU Scheme 12.1's microcode (C),
                   runtime, compiler, sf, cref, sos and libraries; scmutils;
                   and this port's graphics/, repl/ (the line editor and the
                   editors' servers) and bands/ (what goes into each saved
                   Scheme world)
    tests/         MIT Scheme's tests and this port's
    build/         everything the build makes (not in git)

MIT/GNU Scheme's own build machinery, Edwin, X11 and the other systems'
code are left out; [NOTES.md](NOTES.md) has what changed and why. For
Windows, see [mit-scheme-windows](https://github.com/RobertCrummett/mit-scheme-windows).

## Licence

MIT/GNU Scheme and scmutils are free software under the GNU General
Public License, version 2 or later ([COPYING](COPYING),
[src/scmutils](src/scmutils)). This port is not affiliated with MIT or
the GNU Project; the book is published by The MIT Press.
