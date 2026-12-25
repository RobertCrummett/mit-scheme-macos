# Notes for coding agents

MIT/GNU Scheme 12.1 + scmutils for macOS on Apple silicon, built as one
program, `build/mit-scheme` (and the link `build/mechanics`).
README.md is for users, NOTES.md for maintainers.

## Commands

    make              build: about 2 min from nothing, as long after a change
                      to the runtime or compiler, seconds after one to C code
    make check        quick tests, about a minute
    make test         all tests, about two minutes; 95/96 upstream files pass
    make check-build  that wrong ways to build stop at once with one clear
                      line (tests/build.sh; make test runs it too)
    make bench        start-up and scmutils timings
    make V=1          show the full commands
    build/mechanics tests/bench.scm      a script runs like this

Run long builds and tests with `nice`. Build logs: `build/logs`; test
output: `build/test`. A test run by hand, as `python3 tests/repl.py`,
needs `MITSCHEME_REPL_HISTORY` and `MITSCHEME_REPL_SETTINGS` set to
scratch files, as `tests/run.sh` sets them, or it writes the user's
`~/.mit-scheme`.

## Layout

- `src/microcode` C (embedded.c: the files built into the program);
  `src/runtime`, `src/compiler`, `src/sf`, `src/cref`, `src/sos`,
  `src/libraries` MIT's Scheme sources; `src/scmutils` MIT's scmutils
  plus `settings.scm` and this port's `display/open.scm`,
  `display/exdisplay.scm` and `kernel/custom-repl.scm` (and
  `kernel/ghelper.scm` and `solve/solve.scm`, copies of `ghelper-pro.scm`
  and `nnsolve.scm`, links in MIT's tree that its tarballs lack);
  `src/graphics`, `src/repl` (the line editor,
  `line-edit.scm`; `names.scm` finds what each name is, `styles.scm`
  how a style looks, `screen.scm` records the session and shows it again
  when the styles change; `ide.scm` what the editors' servers and the
  REPL share, with `ide-system.scm` this system's part of it; `lsp.scm` the language
  server, `--lsp`, with `ide-check.scm`, its reader and static check;
  `slynk.scm` SLY's server), `src/bands` this port's parts.
- `tests/run.sh` drives the tests; `tests/macos.scm` holds this port's
  checks, `tests/names.scm` the colours of names, `tests/editors.py`,
  `tests/sly.py`, `tests/conjure.py`, `tests/geiser.py` (with
  geiser-mit's Scheme side, `tests/geiser-mit`) and `tests/lsp.py` what
  editors get, on `tests/common.py`: their checks' count, Scheme's
  environment, a Scheme serving on a port it writes in a file, Emacs's
  reader, and the processes a test starts, which end with it.

## Invariants that are easy to break

- **W^X, two views**: Scheme's memory is mapped twice, RW at A and RX at
  A | bit 44 (`CC_CODE_VIEW`). The microcode uses only the RW view;
  jump targets and return addresses are in the RX view. See NOTES.md
  before touching `cmpintmd.c`, `ux.c`, `uxsig.c` or GC code.
- **Memory's address**: `ux.c` asks for A = 2^43 (`HEAP_ADDRESS`), where
  the build saves the bands, so they load without relocation; if A or
  its code view is taken, the memory goes anywhere and the band is
  relocated (`tests/run.sh` takes them first with `tests/take-address.c`).
- **Timers and idle**: the real timer is a strict dispatch timer, with
  no leeway, that sends SIGALRM to Scheme's thread (`uxenv.c`), so a
  sleep lasts as long as asked, and an idle Scheme takes no processor
  time. Add no periodic wakeups.
- **Upstream AArch64 bugs** are fixed in `rules3.scm` (link loop
  counter) and `cmpauxmd.m4` (dynamic link tag). Code compiled by MIT's
  release has the first bug, so nothing of stage 0 may end up in a band.
- **Bootstrap**: stage 0 (MIT's release, downloaded) only syntaxes and
  compiles stage 1; stage 1 compiles everything.
- **Options**: the microcode takes its options anywhere before a script
  name and rejects any option it and the runtime do not know. Its list
  of the runtime's options (`runtime_options` in `option.c`) must match
  `runtime/command-line.scm`.
- **Messages**: a failure is one line, saying what is wrong and what to
  do; `tests/run.sh` checks each word for word ("Messages" in
  NOTES.md). Before the band runs, the microcode must not signal an
  error (no handler yet: "Microcode Error: No error handlers"); check
  and exit with `termination_usage_error`.
- **Strings from C** may have 1, 2 or 3 bytes per character (UTF-8 is
  decoded): never check them with `STRING_P` or size them by `strlen`;
  use `STRING_ARG` and `os_string_words` (NOTES.md, "Names in UTF-8").
- **Incremental builds** redo a whole group of Scheme files when one
  changes (NOTES.md, "The build"): do not make the Makefile rely on
  sf's or cf's per-file dates.
- **Paths**: the clone may be in a folder whose name has spaces and
  characters that are not ASCII ("My Projects/año θ"). Quote every
  absolute path in a recipe or script; the checks run the program from
  "my dé θ".
- **Shared with the Windows port**, byte for byte: `src/repl/ide.scm`,
  `ide-check.scm`, `slynk.scm` and `names.scm`, and `tests/common.py`,
  `editors.py`, `lsp.py`, `conjure.py`, `geiser.py` and `geiser-mit`;
  and, but for their last sections, `src/repl/lsp.scm` (paths),
  `src/runtime/swank.scm` (Emacs's home) and `tests/sly.py` (Ctrl-C).
  What differs between the systems is in those sections and
  `src/repl/ide-system.scm`. Keep them so: a change to one goes into
  both ports.
- Band code that is loaded, not compiled into the runtime, must call
  primitives with `make-primitive-procedure`, not `ucode-primitive`.
- **Colours of names** (`src/repl/names.scm`) come from an analysis of
  the text at every key: it must never fail, take long, or run the
  user's code (only syntax-rules macros and the system's are expanded).
  It reaches into the syntaxer's packages. `src/bands/mechanics.scm`
  has it learn from scmutils' sources which procedures return
  procedures. `tests/names.scm` holds the cases, marked `{p:car}`.
- **Repainting** (`src/repl/screen.scm`): console output is recorded
  with the names of its styles, never their escape sequences, so write
  in a style with `with-style` or `write-style`, and what is not text
  (the editor's drawing, cursor moves) with `write-unrecorded`; the
  editor records the rows it drew when a line is entered. Each drawing
  of the input writes only the rows that changed and none above the
  window's top (`write-rows!`); one taller than the window is a view of
  it (`view-top`, `view-rows`), moved by deleting lines below the
  window's first row, never at it (WezTerm keeps those), and drawn again
  after a resize from where the cursor is (`redraw-view!`). Whatever
  writes over the input some other way must set `drawn-screen` to #f,
  so the next drawing is whole, as `leave-region!` and Ctrl-L do. A repaint in
  place works out where each row is from the record and the cursor's
  position (ESC [ 6 n), so the record must hold every character that
  reached the terminal, and `recorded-rows` must wrap them as a terminal
  does; a row it cannot be sure of is never written in place.
  `tests/repl.py` has a small terminal (`Terminal`) to check the screen.
- **Styles from the runtime**: the REPL's own words are written between
  `(repl-note port #t)` and `(repl-note port #f)`, the debugger's inside
  `with-note-style`, and its text through `write-styled` and
  `call-with-styled-output` (`runtime/usrint.scm`). A port without the
  editor's operations turns these into plain writes, so the output is
  then exactly upstream's.
- **Editors' core**: src/repl/ide.scm is what the editors' servers and
  the REPL share: definitions (M-., go to definition, `(source 'name)`),
  arglists (Shift-Tab, SLIME's and SLY's hints, signature help),
  documentation and completions (Tab); ide-system.scm is this system's
  part (the library's sources, built into the program, and the folder
  of their copies).
- **SLIME**: src/runtime/swank.scm (Emacs's home, in its last section,
  is HOME). It reports the :sigio
  style, so SLIME's C-c C-c comes as a message, which swank looks for
  every 0.2 s while Scheme computes; SIGINT (C-c C-c in
  *inferior-lisp*) still enters the debugger. M-., who-calls, arglists
  and a frame's source come from ide.scm. tests/editors.py is a SLIME
  stand-in.
- **SLY**: src/repl/slynk.scm is loaded by
  install.scm into an environment extending swank.scm's package (its
  packets, debugger state and inspector), with its own loop: one thread,
  and a 200 ms timer while code runs, for output and C-c C-c, which
  comes on the connection (:sigio). SIGINT (comint's C-c C-c in
  *inferior-lisp*, Ctrl-C at a terminal) is ^G here (uxsig.c), which
  slynk's keyboard-interrupt handler turns into sly-db too.
  tests/sly.py is a SLY stand-in.
- **Editors on pipes**: where the console's output is not a terminal,
  mechanics writes values as MIT does (";Value: x", simplified), which
  Conjure and xscheme.el look for, and it gives Geiser's Scheme side its
  eval, (user) and arglists once that is loaded
  (`scmutils/kernel/custom-repl.scm`, as on Windows but for the notes'
  style). An interrupt (Conjure's SIGINT) echoes no bell into a pipe,
  but for `--emacs` (`uxsig.c`).
- **Source positions** (syntax.scm, "Source positions"): load reads each
  form with read-with-positions (reader.scm: where each list starts) and
  syntaxes it inside with-source-positions. Each piece of scode gets the
  position of the list it came from (a list a macro or classifier makes,
  its origin's), carried through the renaming pass, which makes all the
  scode again; they are kept in weak lists per file, since a table keyed
  by address is hashed again after every GC, and dropped when a band is
  restored. source-location (dbgutl.scm) looks them up for procedures,
  scode and frames, and the debugger shows ` at file.scm:12`. After an
  error's report, rep.scm's make-repl-message writes `;at file.scm:3`:
  condition-source-line, the innermost of the first 100 interpreted
  subproblems with a location (its reductions too, so an error in a
  primitive names the line that called it). Code typed at the REPL has
  none, nor .bin and .com files (sf and the compiler are MIT's,
  compiled). The same as on Windows but for "macOS port:".
- **A setting of the line editor** is in three places of
  `line-edit.scm`: `default-settings`, `settings-environment` (what the
  settings file calls) and `setting-names` (what `(line-editor 'NAME
  ...)` takes at the prompt).
- **Unicode mathematics** (`scmutils/display/exdisplay.scm`) is drawn on
  a terminal; files and pipes get upstream's ASCII. That file is
  compiled with the reader folding case, so names with capitals are
  written as strings. Its raised and lowered characters are drawn in
  every macOS terminal (Core Text's fallback), so unlike Windows it does
  not ask which terminal it is in.
