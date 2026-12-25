# Notes for maintainers

MIT/GNU Scheme 12.1 (native AArch64 code) and scmutils 20230902 for
macOS 11 or later on Apple silicon, as one program. This is an
unofficial port. MIT/GNU Scheme and scmutils are GPL: a public copy
must carry the licences, the sources, and a list of changes (this
repository's history). Never ship the book (*SICM*) or its text.

## The build

`make` runs these steps, each redone only when its inputs change
(logs in `build/logs`; about two minutes from nothing):

1. The microcode (`src/microcode`, C): a plain list of sources in the
   Makefile, with `config.h` committed (what the release's `configure
   --without-x` gave on macOS); `cmpauxmd.m4` through m4 into assembly;
   `findprim` makes the table of primitives. The object code is the
   release's, file for file, apart from this port's changes.
2. **Stage 0**: MIT's release for AArch64, downloaded once and checked
   (SHA-256 in the Makefile), run on the new microcode. It syntaxes
   (`sf`) this tree's runtime, sf, compiler and cref in `build/scheme`,
   a copy of `src`, with upstream's scripts (`*.sf`).
3. **Stage 1**: stage 0 compiles this tree's compiler (`build/stage1`).
   Stage 0's compiled code has the first bug below, so stage 1 only
   compiles; nothing of stage 0 is kept. Stage 1 is loaded into stage
   0's runtime for each use, not saved as a band: stage 0's `disk-save`
   fails in a folder whose name is not ASCII.
4. Stage 1 compiles everything (`*.cbf`); the runtime is cold-loaded
   from its files into `runtime.com`, then `compiler.com` (with sf and
   the compiler, upstream's `all.com`) compiles sos and the R7RS
   libraries.
5. The bands (`build/bands`), as `src/bands/*.scm` say: `all.com` adds
   every load option, the line editor and the graphics device;
   `mechanics.com` adds scmutils, compiled from `src/scmutils`, and
   `src/scmutils/settings.scm`.
6. The program: the microcode, the window code and `build/files.tar`
   linked into `build/mit-scheme`.

MIT's scripts redo a file only if it is newer than its output, which
misses changes that reach other files: a definition they integrate, a
macro, a record type, or the compiler itself. So the Makefile redoes a
whole group from a fresh copy when any of its files changes (or is
deleted): runtime, sf, compiler and cref together, with stage 1 and
everything after them; sos and libraries; scmutils. A change to C code
relinks in seconds; one to the runtime or the compiler takes as long
as a full build less the microcode (100 s), one to scmutils,
`src/bands`, sos or the libraries about 20 s. The Scheme steps run on `build/obj/scheme`, the
program without its files, and are not redone when only the C code
changes (`make clean` if that ever matters).

## One program

`microcode/embedded.c` reads a tar archive linked into the executable
as the section `__TEXT,__scheme_files`: the two bands first, the
compressed debugging information (`runtime/list.bci` and so on, under
the names the compiled code records), and the runtime's and scmutils'
sources. A file in it is named as if the program were a folder,
`.../mit-scheme/all.com`, which no real file can be, so `fasl.c` tries
real files first.

- The band: `mechanics.com` when the program is run as `mechanics`
  (`build/mechanics` is a link), else `all.com`; `--band` or
  `MITSCHEME_BAND` choose another, from a file or from the program.
- Debugging information (`pp` of compiled code, the debugger):
  `runtime/infutl.scm` asks the archive before the disk.
- The sources that M-., the editors' servers and `(source 'name)` show:
  `src/repl/ide-system.scm` reads the archive.
- Load options: all of them are loaded into `all.com`, so `load-option`
  needs no files (and prints nothing). The R7RS libraries are
  registered in the band when it is saved.
- The library folder is the program's own unless `--library` or
  `MITSCHEME_LIBRARY_PATH` say otherwise.
- Graphics windows are drawn by the program run again as `mit-scheme
  --graphics-server` (`microcode/boot.c`, `src/graphics/window.m`).

## The command line

`microcode/option.c` takes its options from anywhere before the
script. (Upstream stopped at the first option it did not know, so in
`--no-init-file --quiet` the `--quiet` reached the runtime, which only
warned "Unhandled command line options".) It knows the runtime's
options too, and an option neither has is an error (exit code 1). An
option is an argument that starts with `-` and is not just `-`, as in
the runtime. The first argument that is not an option, nor an argument
of `--load`, `--eval` or `--args`, is a script: it runs in batch mode (`runtime/command-line.scm`), its
arguments are `(command-line-arguments)`, an error it does not handle
ends it with exit code 14, and `#!` at the start of a line is read as a
comment (`runtime/reader.scm`). Output to a closed pipe ends the
program by SIGPIPE (`microcode/uxio.c`); Scheme ignores that signal for
its other pipes.

## Messages

Each failure says in one line what is wrong and what to do, on standard
error. Before Scheme starts (exit code 1), from the microcode:

    mit-scheme: unknown option --lod; did you mean --load? (see mit-scheme --help)
    mit-scheme: can't load the band built in: the heap is too small for it: give a larger --heap, or none
    mit-scheme: can't find nosuch.scm: file does not exist.

The closest options are those within two edits, or that the word
begins (`option.c`). `--help` and `--version` print and exit at once,
without a band. The band is checked (`band_problem` in `fasload.c`)
before it is loaded, since an error while loading it has no handler.

An error in a script, or in batch mode (`--quiet`) with input that is
not a terminal, prints `FILE:LINE: report` and exits with 14
(`error-exit` in `runtime/command-line.scm`; `batch-error-handler` in
`runtime/error.scm`). FILE:LINE is the line of the innermost code that
has a source position (`condition-source-position` in `dbgutl.scm`), in
a procedure that any file loaded defines; the file being loaded is
named as given, another relative to the working directory. Else it is
where the top-level form being read or evaluated starts, in the
innermost file being loaded: `load.scm` counts the forms, and the file
is read again, from a string, for the reader to find the line
(`datum-line` in `reader.scm`). An unbound name gets "did you mean", in
the REPL too (`error-hint` and `did-you-mean` in
`runtime/command-line.scm`).
An abort (`;Aborting!: maximum recursion depth exceeded`) ends them
too, as `FILE:LINE: Aborting!: …` with 14: the script runs inside the
level-1 REPL, which the abort would start again, reading the console
(`batch-abort-handler` in `runtime/rep.scm`; reset when a band starts,
whose first act is an abort). Running out of memory there is one line
too, `FILE:LINE: out of memory; try a larger --heap.`, with 14
(`gc.scm`). `--debug` starts the error REPL instead. MIT's list of restarts is one
line, ";Use (restart 1) to return to level 1, or (restart) to choose
from 3 options." (`condition-restarts-message` in `runtime/rep.scm`). `(help)`, in
`repl/line-edit.scm`, lists `pp`, `pa`, `apropos`, `source` (mechanics),
`restart` and `exit`, as the Windows port's does.

## Names in UTF-8

Scheme keeps strings in one, two or three bytes per character, and the
microcode gave them to the system as they were: "é.scm" reached it as
the Latin-1 byte E9, and wider strings were refused. Now `STRING_ARG`
and the subprocess primitives convert strings that are not ASCII to
UTF-8 (a string with a lone surrogate is refused, as by
`string->utf8`), and C strings from the system are read as UTF-8
(`microcode/string.c`). So a C string can become a string of 1, 2 or 3
bytes per character: code that checks for a legacy string (`STRING_P`)
or reserves space from `strlen` must not take it. `os_string_words`
gives the space; `LOAD-BAND` takes its name, which is the program's
path when the band is built in, through `STRING_ARG`; `disk-save`
passes its name as UTF-8 (`runtime/savres.scm`). The tests run a copy
of the program from a folder named `dé-θ` and save a band as
`band-θ.com`.

## Native code under W^X

macOS on Apple silicon maps no memory writable and executable at once,
and compiled Scheme code writes its own blocks all the time (closures,
caches, links). So Scheme's memory is mapped twice (`ux.c`): at A,
where the microcode reads and writes it, and read-and-execute at A with
`CC_CODE_VIEW` (bit 44) set, made by `mach_vm_remap` of the same pages.

- The microcode always uses the first view: `DATUM_TO_ADDRESS`
  (`confshared.h`) clears the bit.
- Entries that code jumps to and return addresses are in the code
  view; a closure's entry stays in the first, and its PC offset leads
  into the code view (`cmpintmd.c`). The GC keeps an entry's view;
  fasdump writes entries with no view, so compiled files are as on
  other AArch64 systems.
- Compiled code stores into its own block through PC-relative
  addresses, which are in the code view and fault: `uxsig.c` clears bit
  44 in the base register and retries (`aarch64_retry_code_view_store`).
- The compiler's in-core linker (`compiler/base/asstop.scm`, used by
  `compile-procedure`, so by scmutils' integrators) makes entries with
  `primitive-make-object`, whose type-setting primitives (`prim.c`) give
  them their view.

The memory is asked for at 2^43, its code view at 2^43 | 2^44, far from
what macOS places itself (`ux.c`, `HEAP_ADDRESS`): the same address in
every process, so a band loads where the build saved it, without being
relocated, which would take 5 ms at each start of mit-scheme and 7 of
mechanics. If either address is taken, the memory goes where the system
puts it and the band is relocated (`tests/run.sh` takes them first with
`tests/take-address.c`). So it is with a `--stack` other than the
default, as the constant space and the heap follow the stack.

## Upstream bugs fixed here

They crash only when a GC or an interrupt comes at one moment: test
runs from uncompiled files died about half the time before the fixes.

- **Linking a compiled file** (`compiler/machines/aarch64/rules3.scm`):
  the loop that links a file's blocks kept its counter in a register
  across the linker's call, which can return through the interpreter.
  Every file the release's compiler made has this bug: hence stage 1.
- **The dynamic link** (`microcode/cmpauxmd.m4`): `interface_to_scheme`
  set it from the value register with its type tag.
- **fasdump** used memory after freeing it, and crashed while syntaxing
  the compiler.
- **string-search-forward** (`runtime/string.scm`), given a start but no
  end, checked the start against the missing end: any start but 0 was
  out of range. The line editor's analysis met it at a name in bars,
  `|a(|`. (Not a crash; the Windows port has the same fix.)
- **A peeked newline** (`runtime/generic-io.scm`) was not counted as a
  line when read, so the line of a file's port fell behind wherever the
  reader peeked at a line's end (after a name, for one), and a script's
  error, or the location of code, came lines early. (Not a crash;
  Windows has the fix.)

Left as upstream has it: interpreted code finds a variable by scanning
the bindings added to its environment in turn (`microcode/lookup.c`,
`scan_frame`), so in an environment given thousands of definitions,
as by a load of 13,220, each free-variable reference costs about 13 µs.

## Timers and idle

Scheme's threads sleep on the real timer. macOS lets an ordinary timer
(setitimer's, or a sleep's) fire late by up to half its interval, 10 ms
at most, to save wakeups (Python's time.sleep of 10 ms takes 14 to 15),
so the real timer is a strict dispatch timer without leeway
(`microcode/uxenv.c`), which sends SIGALRM to Scheme's thread: sleeps of
1, 5, 10, 20 and 100 ms take 1, 5, 10, 20 and 100 (medians of 20).
Idle, the program takes no processor time and is not woken (under
0.001 s per 10 s, at most 0.1 wakeups a second): at the REPL's prompt
in a terminal or on pipes, in mechanics, at the debugger's prompt, with
a window open (and its graphics process), as an LSP server, serving
SWANK with a client connected or none, and in a long sleep.

## Graphics

AppKit wants the main thread, so plots are drawn by a second process of
the same program; `src/graphics/device.scm` (the `macos` graphics
device, modelled on Win32's) sends it one command a line through a
pipe, as the first comment of `window.m` describes. Each window draws
into a bitmap, in sRGB (so colours are saved as given: a test checks
it); it is a panel that does not take the keyboard; closing it hides
it. With `MITSCHEME_GRAPHICS_HIDDEN` set no window is shown but drawing
and saving work, and the `press` operation fakes the mouse: the tests
use both. scmutils picks how to make a window by the graphics type's
name (`display/open.scm`, which this port changes to know `macos`).
Commands wait in the pipe's buffer until the device's flush, which MIT
Scheme's graphics procedures call after each drawing unless
`graphics-enable-buffering` is on; then they wait for `graphics-flush`
or a command that answers, and a large plot takes about half as long.

**Retina.** A bitmap has as many pixels a point as the sharpest screen
(2 if one is Retina), so a picture is sharp on any screen its window is
moved to; on a screen with fewer, the window averages its pixels in
twos (medium interpolation: high smears a line over two pixels), which
looks as if drawn at 1x. If the window reaches a screen with more (one
attached after it opened), the bitmap is made again at that scale
(`windowDidChangeBackingProperties:`), each old pixel a square of new
ones. Coordinates stay in points, so Scheme's side and the mouse do not
depend on the scale; they are flonums, not rounded (sent exactly, in C's
hexadecimal form), so lines, polygons and so curves are drawn where they
are, and at 2x a curve rises a pixel at a time, not in steps of 2.
Points, lines along an axis (axes, grids) and text go on whole pixels of
the bitmap, so that they are sharp, and the pen is a whole number of
pixels wide, as in the Windows port. Saved pictures have the bitmap's
pixels, at 72 dpi times its scale (a 400-point window at 2x: 800 pixels
at 144 dpi), so they show as large as the window; so do copied ones, on
the pasteboard as a PNG, and a TIFF for programs that take no PNG. A
line covers whole pixels with both end points, at any scale (each end
goes on half a width; Core Graphics puts no caps on dashes). Hidden
windows have 1 pixel a point, or `MITSCHEME_GRAPHICS_SCALE`'s number:
`tests/macos.scm` checks the pixels at 1x and, from a second Scheme, at
2x.

**Drawing modes.** A mode is one of X11's 16 functions, as in MIT's
manual: each 8-bit channel of a pixel gets a colour made bitwise from
the pen's and its own (`combine` in `window.m`), mixed with the pixel by
the shape's coverage a, from 0 to 255, as (d × 255 + (r − d) × a + 127)
/ 255 in sRGB values (`put`). The Windows port has the same table and
mix, so the two give the same pixels where their anti-aliasing agrees.
It nearly does: a line a pixel wide at 45 degrees covers 0.925 of a
pixel its middle crosses for Core Graphics (#131313, black on white),
where Windows finds the area exactly, 0.914 (#161616). Core Graphics has
no bitwise blends, so in modes other than 0, 3 and 15 the shape is drawn
into an 8-bit alpha mask over its pixels within the picture and the clip
(`drawMasked:`), which is then read 8 pixels at a time and each covered
pixel combined in C. Modes 0, 3 and 15 are Core Graphics' own drawing,
as fast as before. Text goes through the mask in every mode, so it is in
plain grays, in the mode and within the clip. From Scheme, points and
short lines take as long in mode 6 as in 3, as Scheme's side takes most
of the time; 10,000 lines across a 400-point picture at 2x, buffered,
take 0.43 s, against 0.27 s in mode 3.

## The REPL

`src/repl/line-edit.scm` is the line editor, loaded into the bands by
`src/repl/install.scm`; it is on only when the console's input and
output are both a terminal.

**Names.** `src/repl/names.scm` (the Windows port's, unchanged) reads
the input at every key, expands it as the syntaxer would (syntax-rules
macros and the system's only, never a transformer of the user's), and
gives each name what it is: a keyword, a procedure (bound to one, called,
or given to what calls it), or nothing. A name defined as a call has what
the call returns; for scmutils' procedures that is learnt from scmutils'
sources when the mechanics band is made (`src/bands/mechanics.scm`, 4 s
of the build). The editor keeps the last text's styles, so a key that does
not change the text costs nothing. On this 8 GB M2, at the end of a
30-line definition (1212 characters), the analysis takes 1.3 ms when the
processor is busy and 7.6 ms (8.7 ms) after 20 ms (100 ms) idle, as
between typed keys: the cores slow down when idle. From a key to the
screen redrawn, over the whole definition typed at 20 ms a key, the mean
is 6.6 ms, the median 6.0 ms and 95% are under 12.5 ms; on its last line,
14 ms (5 ms without the colours of names).

A longer form costs more: at the end of one of 62 (122) lines, the
analysis takes 4.3 ms (7 ms) busy and 19 ms (28 ms) after 100 ms idle. So
a key is drawn at once, in the styles the text had (those of the text last
analysed, moved over the edit; what was typed takes the style of the
character before it), and then, unless another key has come, the text is
analysed and drawn again if its styles changed: mostly they have not.
Keys that come while the editor is busy are taken together and drawn
once, so typing ahead does not lag. Typing the last two lines of such a
form, the median from a key to the screen is 10 ms (19 ms) at a key
every 100 ms, and 5 ms (5 ms) at one every 20 ms; 95% of the keys have
their final colours within 29 ms (63 ms). Fifty keys at once cost two
drawings: 39 ms (60 ms) to the last. Restricting the analysis to the
top-level form around the cursor would not help: such an input is one
form. The rare long pause (300 ms in the 122-line form) is a garbage
collection.

Only the rows that changed are written (`write-rows!`, as the Windows
port does): a key at the end of a long input writes one row, some 180
bytes, not the whole input (6 kB at 62 lines, 12 kB at 122). And the
rows that have scrolled off the top of the window are left alone: each
time one was written again, it would go into the scrollback once more
(in `tests/repl.py`'s terminal, and in WezTerm, whose `cli get-text`
shows its scrollback). With 40 keys at a key every 100 ms in a 40-row
window, the median from a key to the screen is 8 ms (13 ms) at 62 (122)
lines; in a window of 130 rows, which both fit, 8 ms (15 ms).

An input taller than the window fills it, and the rows shown follow the
cursor, as an editor shows a file (as in the Windows port): the view
moves with lines inserted at the window's top (ESC [ L) or deleted below
its first row (ESC [ M), which is then written again, because WezTerm
puts lines deleted at the top row into its scrollback. None of the input
reaches the scrollback until it is left (Enter, ^G, an error), when it
is written once, whole, from the window's top. Up through 80 lines in a
40-row window, a row above the window edited on the way, and down again
(167 keys, one every 60 ms): the widest drawing is 94 bytes, the median
50; the median from a key to the screen 3.4 ms; the first row is in the
scrollback once, which has 10 rows before Enter. In WezTerm too, each
row once, in order.

When the window changes size, the editor is woken (SIGWINCH interrupts
its wait for a key) and draws the input again in the window. A terminal
puts the lines a window loses at its top into the scrollback; WezTerm's
takes lines back when the window grows, and when it shrinks with the
cursor in the top rows, the cursor's line goes too, the cursor staying
in the top row. So the editor asks where the cursor is (ESC [ 6 n),
counts the input's rows the terminal put in the scrollback, writes over
those it takes back, and leaves the lines above them. In WezTerm, with
80 lines in 40 rows, 10 rows fewer then 20 more, or with the cursor in
the top row 10 fewer then 10 more: the scrollback is as it was before,
and after Enter each row is there once, in order (drawn again from the
view's top instead, 10 rows were there twice). Rows a terminal puts in
the scrollback and does not take back stay there, as `tests/repl.py`'s
does with the cursor low in the window. A resize writes the window, 0.8 to 1.4 kB, in
8 to 15 ms; 60 sizes in 1.2 s (a drag) cost 59 drawings.

**The debugger** writes through `write-styled` and
`call-with-styled-output` (`runtime/usrint.scm`), the Windows port's
changes to `debug.scm`, `dbgcmd.scm` and `dbgutl.scm`: code (the
subproblem's expression, `l`, `o`, `h`), data (what a procedure was
applied to), or a style by name. The editor colours code as input and
data as if quoted, makes `#[...]` objects plain and the `<!>` mark
`debug-mark`; its own words and the `3 debug>` prompt are notes. Ctrl-C
asks what to do, and U goes up a level: the hint after `e` says so (C-c
C-u under Emacs).

What the debugger writes of a value (a binding's, an argument, a
constant in an expression) goes through `debugger:object-form`
(`dbgcmd.scm`), also the Windows port's. scmutils sets it, in
`custom-repl.scm`, to show its objects as the REPL writes them but
without simplifying, which can be slow or fail in the middle of an
error: an up as `(up ...)`, a literal number as its expression, a
literal function by its name. An object it fails on is shown as it
was, and the debugger still cuts lines at the window's width. Plain
`mit-scheme` sets nothing. `v` writes its value through the REPL's
writer, so in `mechanics` simplified, in `#| |#`.

**Settings at the prompt.** `(line-editor NAME ARGUMENT ...)` calls the
settings file's procedure NAME on a copy of the settings last applied,
and applies the copy, at once; when the file changes, its settings
replace them all again.

**Colours.** `src/repl/styles.scm` makes a style's escape sequence: a
colour in hexadecimal is sent as 24-bit colour, or as the nearest of
the 256 or of the sixteen, by the terminal's colour depth. That is
guessed from COLORTERM (`truecolor` or `24bit`), then TERM_PROGRAM:
Terminal.app 2.15 (macOS 26, TERM_PROGRAM_VERSION 470.2 here) takes
24-bit colour and sets COLORTERM=truecolor itself; earlier versions
take 256 colours. iTerm2 3 and WezTerm take 24 bits (and set COLORTERM).
Then TERM: `*-256color` is 8 bits, `*direct` 24, anything else 4.
`(color-depth N)` overrides the guess. The microcode keeps the note
style for the farewell at exit in 128 bytes, room for any style of a
few colours.

**The session shown again** (`src/repl/screen.scm`, the design of the
Windows port's, which reads the console's screen back). Everything the
console and the error port write is recorded (to 1 MiB, the oldest
dropped), as text and the names of its styles: the editor's prompts and
input (the rows it drew, recorded when the line is entered), values,
what programs write (`run-shell-command`'s output comes through Scheme's
port too), what is typed for `read-line` (from the echo) and the names
Tab lists. When the styles have changed, the prompt shows the record
again, one of three ways:

- In place, when all of it is on the screen. A terminal cannot be read
  back, but it says where its cursor is (it answers ESC [ 6 n with ESC [
  row ; column R): when the editor starts, at the start of a row, the row
  where the session begins (the anchor), and now. The record says how
  its text wraps at the window's width (a terminal moves to the next row
  only when a character goes past the last column), into N rows; if the
  cursor is now on row anchor + N - 1, at the column where the record
  ends, nothing has scrolled, and each row is written again where it is.
  A row is not sure if it has a character that is not one column wide
  (East Asian wide, emoji) or a control character other than a line
  break, tab, CR or BEL, or an escape sequence other than a colour: then
  the whole session is not in place.
- Otherwise, with `(scrollback #t)`, the default, and the whole session
  recorded: ESC [ H ESC [ 2 J ESC [ 3 J erases the screen and the
  scrollback, and the record is written again, with the screen cleared
  where `(clear)` cleared it. That erases what the terminal showed before
  Scheme; the Windows port keeps its last screenful, read back at the
  start, but nothing here can read it. The session then begins at row 1.
- Otherwise the rows at the bottom of the screen, counted up from the
  cursor as long as they are sure.

The answer is read in raw mode, for at most 500 ms; keys typed meanwhile
are kept, and the editor reads them first. A resized window (SIGWINCH,
which the runtime turns into `event:console-resize`, or a size that
differs from the last) drops the anchor: Terminal.app and WezTerm wrap
the rows anew, so their places are no longer known, and the next repaint
replays. Keys typed while Scheme is busy are echoed by the terminal,
outside the record; the cursor then is not where the record says, and
the repaint replays. Terminal.app 2.15 and WezTerm 20240203 answer ESC [
6 n and erase their scrollback for ESC [ 3 J. In both, sessions were
driven by a program that typed into a pseudo-terminal of its own and
passed its output on: in place, replayed after 150 rows, the bottom rows
with `(scrollback #f)`, and replayed after a resize (WezTerm ignores ESC
[ 8 t, so the resize is Terminal.app's alone). WezTerm's screen was read
with `wezterm cli get-text`; Terminal.app's answers to ESC [ 6 n were the
same as those of `tests/repl.py`'s terminal, given the same output.

**Mathematics in Unicode.** scmutils' `display/exdisplay.scm` has a
second table of unparsers (Greek letters, raised and lowered characters
for scripts, a combining dot over a one-letter name, box-drawing
brackets and bars),
used when the console is a terminal (`scmutils/unicode-display?` is
`auto`), or always with `#t`; `(unicode-math #f)` in the settings sets
it to `#f`. A combining mark takes no column, so widths are counted
with `scmutils/display-columns`. In Terminal.app's font (SF Mono
Terminal) the subscript digits, ϵ ϑ ϖ ϱ ϕ, ∇ and ⅓ ⅔ ⅛ ⅜ ⅝ ⅞ are not
in the font: Core Text draws them from Menlo, and ℏ from Hiragino Sans,
each in one cell, so the columns still line up.

A script is in raised or lowered characters when there are such for
all of it (ẋᵣ², q¹⁺ⁿ, xᵣₒₜ), else a line above or below; a name's
subscript and exponent share one column after it, as in TeX. The
characters are the Windows port's, with lowered h k l m n p s t always:
Windows lowers them only in terminals that fall back to other fonts, as
every macOS terminal does. Asked of Core Text, with SF Mono (the files
in Terminal.app) or Menlo, every raised and lowered character is drawn,
from the font, Menlo, Courier New (ᵝ ᵞ ᵟ ᵠ ᵡ ᵦ ᵧ ᵨ ᵩ ᵪ) or the system
font (ₕ ₖ ₗ ₘ ₙ ₚ ₛ ₜ, 0.3 to 1 cell wide), none wider than a cell.

## Source positions

reader.scm, load.scm, syntax.scm, syntax-items.scm, syntax-rename.scm,
dbgutl.scm and debug.scm are changed as on Windows (but for "macOS
port:"), with load.scm's loop fitted to this port's count of forms
(`param:loading-form`, for a script's file:line). A file's name is as
->namestring writes it, in the case `load` was given it (no true-case
step, as Windows needs), and under /private/tmp for a file loaded from
/tmp by a relative name (the working directory is the real path). The
positions in a band are dropped when it is restored: settings.scm's
`source`, loaded from its source when the band was built, has none
(tests/macos.scm).

Positions make a load 8 to 10% longer: big.scm (22,955 lines,
scmutils' 2,556 procedure definitions, pretty-printed) loads in
mit-scheme in 1.00 to 1.01 s, against 0.92 to 0.93 s without them, the
least of five loads in one process; the loaded code keeps 462 to 528 k
words, against 285 k (about 1.5 MB more). Code typed at the REPL costs
nothing more: `positioning` in syntax.scm counts the forms load is
giving positions for, and while it is 0 a syntax reads no parameter and
calls nothing for positions (syntax-positions is integrated). 15,000
definitions by eval take 2.08 to 2.11 s, against 2.06 to 2.13 s without
positions, in runs alternated with the machine idle.

After an error the REPL writes `;at lag.scm:3`, as a note, when the
innermost frame that has a location is near (the first 100
subproblems, back to the evaluation the error came from). The line
editor shows it as part of the error, before ";Did you mean" and the
restarts. The search takes 12 ms at worst (150 interpreted
frames, none located, with 35,500 pieces of scode from big.scm).
ide.scm's definitions and frame locations (SLIME's M-. and frame
sources) take source-location's: a procedure from a loaded file then
has one location, the same as the definition ide.scm reads in the file,
when the file was loaded by the same name.

## The editors' servers

`src/repl/ide.scm` (what SLIME, SLY, the language server and the
REPL's Tab, Shift-Tab and `(source 'name)` ask: definitions, arglists,
documentation, completions), `ide-check.scm` (a
reader of its own and a static check) and `lsp.scm` (the language
server, `--lsp`) are the Windows port's, byte for byte but for the last
section of `lsp.scm`: here a path in a URI is as it is, with / only, and
two paths are the same only if equal. So are `slynk.scm` (SLY's server),
whole, and `src/runtime/swank.scm`, but for its last section: Emacs's
home, where swank looks for the SLIME installed, is HOME only. The
editors' tests, `common.py` and the scripts on it, are Windows' too, but
for the end of `sly.py` (SIGINT, where Windows types Ctrl-C into a
pseudoconsole). On Unix `common.py` forks a watcher when it is loaded,
told the pid of each process a test starts and ends, which kills those
still running in the script's process group when its pipe from the
script closes without "done", as when the script is killed outright
(kill -9), which runs no atexit. `ide-system.scm` is this port's
(Windows' reads a folder's listing for the names' case, which this port
does not need):

- The runtime's sources and scmutils' come from the program: the
  runtime's 271 files are built into it beside scmutils', as runtime/...
  (3.6 MB of text, 3.8 MB in the archive, 4.1% of the program), read with
  `embedded-file`. Windows reads runtime-sources.fasl and
  scmutils-sources.fasl from its library folder, which this port lacks.
- A definition in them is shown in a copy written, read-only, when it is
  asked for, in ~/Library/Caches/MIT-Scheme/sources/{runtime,scmutils}.
- File names are as they are (`ide-true-name`; Windows writes each part
  in its directory's case). So a file loaded both as /tmp/a.scm and by
  a relative name from /tmp, where the working directory is
  /private/tmp, has its definitions twice; following the links in
  ide-true-name would make them one, but give an editor that opened
  /tmp/a.scm, as the language server's client, a name it does not know.

The first search of all the library's sources takes 0.7 s in mechanics,
0.4 s in mit-scheme; one in a compiled procedure's own
file 0.2 s. Outside those files, two things differ from Windows. The
band writes its banner before the runtime reads its options (Windows
reads them first), so the microcode sets batch mode for `--lsp`, which
it passes on to the runtime (option.c). And ide-check.scm takes
`edit-distance` and `names-phrase` from `(runtime command-line)`, where
the Windows port's REPL has them: here the line editor puts its own
there.

A change to a file of 500 lines is checked and answered in 10 ms. The
diagnostics come 157 to 162 ms after the last change, once for a burst
of changes, and a request meanwhile is answered in 2 ms.

Neovim 0.12.3, headless, with the README's configuration and nothing
else (`--clean`, XDG folders and HOME of its own): the server was
attached in 43 ms, with UTF-32 positions; the diagnostics came at 58 ms
(velocities' arity, squar's "did you mean square?"); hover, signature
help, completion and formatting worked, and `Ctrl-]` opened the
read-only copy of scmutils' Lagrangian.scm, which the server serves too.
It exits 0.25 s after Neovim quits, and 11 ms after its input closes.

What the other .scm files of the workspace define counts as defined (the
client's folders, up to 500 files, 5 MB and 6 levels, or the folder of
each file opened). Here a path's key is the path without a final /, and
paths are joined with /. With scmutils' tree as the workspace (386 files,
4 MB), the first diagnostics of a file in it come 0.54 s after it is
opened, and a change to 500 lines with a hover is
answered in 19 ms meanwhile and after. Neovim 0.12.3 registers the
watcher: a definition changed on disk in chapter1.scm changed
chapter2.scm's diagnostics 138 ms later.

## Editors on pipes

Conjure (Neovim) reads the REPL through pipes. There mechanics writes
a value as MIT's printer does, `;Value: (* 2 x)`, simplified as at the
terminal, and once geiser-mit is loaded it gives that package an eval
that simplifies, a (user) that is the REPL's environment, and arglists
from the sources (`ide-arglist`); in these `custom-repl.scm` is the
Windows port's. Conjure interrupts with
SIGINT, which stops the computation here (`;Quit!`, the REPL at its top
level; Windows needs C-c on a line of its own, as SIGINT ends the
process there). But upstream's handler echoed it, where the terminal
does not echo (Neovim's raw terminal, or none), as a bell written to the
output, which Conjure logged as a line, `; (out) ^G`. The bell now goes
only to a terminal, and to xscheme.el (`--emacs`), which beeps on it
(`uxsig.c`).

Conjure f01c944 (December 2026) in headless Neovim 0.12.3, as the
README sets it: values, output, an error and back, loading a file and
the interrupt work, `;Quit!` within 0.1 s of `<localleader>ei`, and
the same process goes on. Without the README's Lua lines, the first
evaluation's result (its virtual text) was the banner's last line, the
banner was logged in two pieces split in a line, and of eight forms in
one evaluation four were logged as output (`; (out) ;Value: 6`).

Emacs runs Geiser on a pty, as comint does on macOS, with echo off.
Geiser's requests get the answers they get on pipes; its REPL buffer
shows values as Terminal does, `#| 5 |#`, or `#|`, `(* 3 (expt y 2))`
and `|#` on lines of their own, with no escape sequences, and C-c C-c
gives `^G` before `;Quit!`, as upstream on Linux.

## Tests

`make check` (about a minute): `tests/macos.scm` (compiled code in both
views, the built-in files, names that are not ASCII, scmutils,
graphics), `tests/repl.py` (the REPL in a pseudo-terminal),
`tests/editors.py` (what SLIME gets over SWANK from
`src/runtime/swank.scm`, and xscheme.el, pipes and Emacs's comint),
`tests/sly.py` (what SLY gets over slynk, and SIGINT while code from SLY
runs), `tests/lsp.py` (an LSP client), `tests/conjure.py` and
`tests/geiser.py` (Conjure's and geiser-mit's reads and requests),
scripts, the memory's address (`tests/take-address.c`) and each message
above (`tests/run.sh`). `make test` adds MIT Scheme's tests, run on a
copy in `build/test`: 95 of 96 test files pass.
`microcode/test-flonum-except` fails its trap cases because Apple's
cores do not trap on floating-point exceptions. `make test` also runs
`tests/build.sh` (alone: `make check-build`): each wrong way to build
met so far (no command line tools, an Intel Mac, no internet, a bad
download, building as root, a PREFIX not writable or with `~`, two makes
at once, the wrong folder, GCC) must stop make at once with one line
saying what to do.
After a change to the microcode or the compiler, run `make test` several
times: the bugs above showed only now and then.

## What was left out

From MIT's tree: autoconf and the makefiles (replaced by the Makefile),
Edwin, imail, X11 graphics and x11-screen, the FFI generator and its
plugins (gdbm, pgsql, blowfish, Berkeley DB), XML, SSP, the *parser,
xdoc, 6.001, the texinfo manuals, v8, the other machines' compilers and
microcode, and their tests. Edwin's entry points: `--edit` on the command
line, and `(edit)`, `edwin` and `spawn-edwin`.

## Updating

- **scmutils**: replace `src/scmutils` with the new release (one commit),
  copy `kernel/ghelper-pro.scm` to `kernel/ghelper.scm` and
  `solve/nnsolve.scm` to `solve/solve.scm` (links in MIT's tree, which
  its tarballs lack), then compare `display/open.scm`,
  `display/exdisplay.scm` and `kernel/custom-repl.scm` with this port's
  versions in the commit after it.
- **MIT/GNU Scheme**: stage 0 must be a release that can syntax and
  compile the new sources: change the URL and SHA-256 in the Makefile.
  The microcode's source list and `config.h` come from that release's
  `configure`; build, then `make test`.
- The program is signed ad hoc, as the linker leaves it, not notarized:
  a downloaded copy needs `xattr -d com.apple.quarantine mit-scheme`.
