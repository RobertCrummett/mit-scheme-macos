# Maintaining the macOS port

MIT/GNU Scheme 12.1 (native AArch64 code) and scmutils, built for macOS
11 or later on Apple silicon, with no X11.  The package is a folder to
unpack: `mit-scheme` and `mechanics` run in any terminal, and plots open
ordinary Mac windows.  Building needs Apple's command line tools and
nothing else; the build downloads MIT's AArch64 release and scmutils (or
finds them in `build/downloads`, to build offline).

This is an unofficial community port, not a release of MIT or of the GNU
Project.  MIT/GNU Scheme and scmutils are GPL: a public copy must carry
the licences, the sources of what it ships, and a list of changes (this
branch's history).  Never ship the book (*SICM*) or its text.

The port is small on purpose.  MIT's release for AArch64 already has the
whole system syntaxed and compiled to native code, and its microcode
builds on macOS; what it lacks is a way to run that code under macOS's
rule that no memory is both writable and executable (below).  So the
port is that change to the microcode, a small change to the compiler's
in-core linker, fixes of two upstream AArch64 bugs that make rare
crashes, a graphics window program, a REPL line editor, scmutils
settings, and a build script.

## Layout

The branch `macos` starts at upstream's tag `release-12.1`.  It changes:

- `src/microcode/` : the two views of memory (below): `confshared.h`,
  `cmpintmd/aarch64.[ch]`, `cmpint.[ch]`, `ux.c`, `uxsig.c`, `prim.c`,
  `fasl.c`, `fasload.c`, `fasdump.c`, `gcloop.c`, each change under
  `CC_CODE_VIEW` or the same as before elsewhere.
- `src/compiler/base/asstop.scm` : the in-core linker makes entries with
  a primitive (below).
- `src/compiler/machines/aarch64/rules3.scm` and
  `src/microcode/cmpauxmd/aarch64.m4` : the two upstream bugs (below).
- `tests/check.scm` : `ffi/test-ffi` runs only where `autoreconf` is
  installed (it builds a C plugin with the GNU tools).
- `macos/build.sh` : the one command a user runs; `macos/test.sh` and
  `macos/check.scm` : the tests.
- `macos/graphics/` : the graphics device (`graphics.scm`, built into
  every band) and the window program it drives
  (`mit-scheme-graphics.m`).
- `macos/repl/` : the REPL line editor (`line-edit.scm`), built into
  every band by `install.scm`.
- `macos/scmutils/` : scmutils files changed for macOS, which replace
  scmutils' own: `display/open.scm` (the `macos` graphics type added
  beside X, WIN32 and OS/2), `kernel/custom-repl.scm` (scmutils' REPL
  printer, without Edwin, and able to show values as 2-D math); and
  `settings.scm`, loaded into the scmutils band (frame sizes, the mouse,
  `(source 'name)`).
- `macos/dist/` : the package's README and the launcher both programs
  are made from.
- `build/` (ignored) : everything the build makes.

## How the build works

`macos/build.sh` (about two minutes on an M2; logs in `build/logs`):

1. Downloads `mit-scheme-12.1-aarch64le.tar.gz` and scmutils into
   `build/downloads` once, checked against their SHA-256.
2. Unpacks the release into `build/mit` and copies over it this branch's
   microcode and the runtime and compiler files that differ from it (it
   lists them).  The other files keep the release's dates, so upstream's
   scripts leave them as they are.
3. Builds the microcode with the release's `configure --without-x` and
   `make`, for macOS 11 (`MACOSX_DEPLOYMENT_TARGET`).
4. Runs upstream's own scripts with the new microcode: `runtime.sf`,
   `compiler.sf` and `compiler.cbf`, which syntax the changed files and
   compile the compiler's.  (The release's Makefile cannot: it was made
   with no host Scheme.)
5. Compiles every syntaxed file (`*.bin`) of the release again with that
   compiler, in the release's `runtime.com`, as the `*.cbf` scripts do:
   the release's compiled code has the compiler bug below.
6. Makes `runtime.com` from `make.com`, then `all.com`: the compiler, sf,
   the line editor and the graphics device.
7. `make install` into `build/inst`; compiles the window program into
   the library; copies scmutils into it with this branch's files over
   theirs (each original checked by SHA-256, so a new scmutils that
   changed one stops the build), compiles it with its own `compile.scm`,
   and saves `mechanics.com`, with `settings.scm` loaded.
8. Packages `build/dist/mit-scheme-12.1-macos-arm64/` and its `.tar.gz`:
   `lib/` (the microcode as `lib/mit-scheme`, the bands, the window
   program, scmutils' sources for `source`) and the two launchers, which
   find `lib` next to themselves, also through links.

Scheme's options go before `--batch-mode` (the build's `scheme`
function): the microcode stops reading options at the first it does not
know, and `--batch-mode` is the runtime's, which only warns of the rest.
A band option ignored that way leaves the build quietly using the
release's band, so the build stops at that warning.

## Design notes

### Native code under W^X

macOS on Apple silicon maps no memory writable and executable at once.
`MAP_JIT` memory can be either, switched per thread, but compiled Scheme
code writes its own blocks all the time (closures, variable caches,
links), so switching is no answer.  Instead Scheme's memory is mapped
twice (`ux.c`): where the microcode reads and writes it, at address A,
and read and execute only at A with `CC_CODE_VIEW` (bit 44) set, made by
`mach_vm_remap` of the same pages.  The heap is placed below bit 44, and
macOS gives programs 47 bits of address space on every Apple chip, so
the second view is free.

Which addresses are in which view:

- The microcode always uses the first: `DATUM_TO_ADDRESS` (in
  `confshared.h`) clears the bit, so every object's address is there.
- A compiled entry object that the code jumps to directly (a block's
  entry, with PC offset 0) and a return address are in the code view;
  a closure's entry stays in the first view, since the code reads and
  writes the closure, and its PC offset leads into the code view.
  `MAKE_CC_ENTRY` and `MAKE_CC_RETURN` pick the view
  (`cc_entry_object_address` in `cmpintmd/aarch64.c`); the GC keeps an
  entry's view when it moves it (`CC_ENTRY_NEW_ADDRESS`); fasdump writes
  entries with no view, so compiled files are as on other AArch64
  systems, and fasload makes entries anew; the raw-address conversions
  (`fasl.c`, `gcloop.c`) are view-free.
- Closure and execute-cache targets are read in the first view and
  written as the code jumps to them: in the code view, or a closure's
  own address.  Addresses that compiled code passes to the
  microcode's utilities are moved to the first view by type
  (`DECLARE_UTILITY_ARG` in `cmpint.c`).
- Compiled code also stores into its own block through addresses it
  computes from its PC (an `ADR`), which are in the code view and fault.
  `uxsig.c` puts a handler before the microcode's for SIGBUS and SIGSEGV:
  when the faulting instruction is a load or store, in the code view, at
  a code-view address taken from its base register, it clears bit 44 in
  that register and retries (`aarch64_retry_code_view_store`).  This
  is rare: a block storing its environment the first time it runs, for
  one.
- The instruction cache is flushed with `sys_icache_invalidate`, which
  knows each chip's cache lines.
- The compiler's in-core linker (`phase/link` in `asstop.scm`, used by
  `compile-procedure`, so by scmutils' integrators and `definite-integral`)
  made entries with an open-coded `primitive-object-set-type`, which
  cannot pick a view.  It now calls `primitive-make-object`, and the
  type-setting primitives in `prim.c` give an entry object its view.  The
  cross-linker (`crsend.scm`) has the same open-coding but runs only when
  cross-compiling; `%copy-compiled-code-address` (`prgcop.scm`) too, but
  it calls a primitive that no longer exists, upstream as here.

Printed compiled procedures show code-view addresses (`#x1001...`); that
is only their hash text.

### Two upstream AArch64 bugs

Both crash only when a GC or an interrupt comes at one moment, so they
show as a test run that dies now and then: in about half the runs of
the tests from uncompiled files (they compile themselves) before the
fixes.

- **Linking a compiled file** (`generate/remote-links`, `rules3.scm`): the
  loop that links a file's blocks kept its counter in a register across
  each call of the linker.  A link that must wait for a GC returns to the
  loop through the interpreter, which keeps no register, so the loop went
  on with a wrong counter.  The counter now stays on the stack across
  the call, as on x86-64.  Every file the old compiler made has the bug,
  so the build compiles the whole release again (above).
- **The dynamic link** (`interface_to_scheme`, `cmpauxmd/aarch64.m4`): on
  entering compiled code, x21 (the dynamic link) was set from the value
  register with its type tag.  After an interrupt in a procedure that has
  a dynamic link, the value is a tagged stack environment, and the code
  could then make the tagged value its stack pointer.  The tag is now
  cleared, as x86-64's `interface_to_scheme` does.

Nothing here depends on the chip beyond AArch64 itself: the instruction
decoding uses the architecture's register field; the binaries are
`arm64` (not `arm64e`) for macOS 11, built for the M1's instruction set
(clang's default, `apple-m1`), which every later chip has; and Scheme's
compiler emits ARMv8.0 code, older than any Apple chip.  It has been
tested on an M2 with macOS 26.

### Graphics

AppKit wants the main thread, and the microcode is not built for that, so
plots are drawn by a separate program, `lib/mit-scheme-graphics`
(`macos/graphics/mit-scheme-graphics.m`, Cocoa and Core Graphics).  The
graphics device `macos` (`graphics.scm`, modelled on `ntgraph.scm`) starts
it at the first window and sends it one command a line through a pipe;
the protocol is in the program's first comment.  Each window draws into
a bitmap at the screen's scale, so it keeps its picture when covered; it
is a panel that does not take the keyboard from the terminal.  Closing
one hides it; `graphics-clear` shows it again.  Mouse presses are queued
by the program and `read-button` asks for one every 20 ms, so that while
it waits other threads can draw (one command at a time: a mutex).  `save-image` writes PNG, JPEG, TIFF, GIF or BMP;
`copy-image` puts the picture on the clipboard.

With `MITSCHEME_GRAPHICS_HIDDEN` set the program shows no windows but
draws, saves and copies all the same, and the device's `press` operation
queues a press as if the mouse made it: the tests use both.

scmutils chooses how to make a window by the graphics type's name
(`display/open.scm`); this branch's copy adds `macos`.  `settings.scm`
makes frames 400 by 400 at the top right and gives `x-graphics/read-button` and `x-graphics/discard-events` to any
device.

### The REPL

The line editor (`macos/repl/line-edit.scm`) works in any macOS
terminal; it keeps its history and settings in `~/.mit-scheme`.  Ctrl-C
during a computation gives upstream's Unix prompt ("Interrupt option (?
for help):"), and Ctrl-G returns to the REPL at once, as with any MIT
Scheme on Unix.

## Testing

`macos/test.sh [runtime/test-string]` tests the package in `build/dist`
(about a minute; logs in `build/logs`):

1. `macos/check.scm` with `mechanics`, graphics hidden: compiled code in
   both views (closures, continuations, `compile-procedure`, a compiled
   file, after GC), scmutils (Lagrange equations, a pendulum integrated
   with its energy kept, `definite-integral`), the graphics device
   (plotting, saving, mouse presses, errors).  Expected: all pass.
2. The REPL in a pseudo-terminal (python3, from the command line tools):
   values, a red error that keeps the prompt, history, Unicode, scmutils'
   printer.
3. Upstream's tests (`tests/check.scm`, `FAST=y`).  Expected: 95 of 96
   test files pass.  `microcode/test-flonum-except` fails its `.../trap`
   cases: Apple's cores do not trap on floating-point exceptions (Arm
   makes trapping optional), so the microcode cannot untrap them.
   `ffi/test-ffi` is left out unless the GNU autotools are installed.

The REPL test and the checks set `MITSCHEME_REPL_HISTORY` and
`MITSCHEME_REPL_SETTINGS` to scratch files, so they leave
`~/.mit-scheme` alone.

Upstream's tests compile themselves once and are then run compiled.  A
change to the microcode or the compiler deserves several runs from
uncompiled tests (`git clean -fdX tests` between them): bugs like the two
above show only now and then.

## Updating and releasing

- **New upstream release**: rebase `macos` onto the new tag.  In
  `build.sh`, update `mit_version`, the two
  downloads (URL and SHA-256), and the SHA-256 of each scmutils file
  overlaid if scmutils changed (the build says which).  The version is
  also in `macos/dist/README.txt` and `README.md`.  Then build and run
  `macos/test.sh`.
- **Before publishing**: build from a clean checkout, so that the
  package's README, which names `source_url` (in `build.sh`) and the
  commit as its source, does not give a `-dirty` commit.
- The binaries are signed ad hoc, as the linker leaves them, and not
  notarized, so a downloaded copy needs `xattr -dr
  com.apple.quarantine` once (the README says so).  Notarizing needs the
  hardened runtime, under which the code view would need the entitlement
  `com.apple.security.cs.allow-unsigned-executable-memory`; untested.

## Known gaps

- Tested on one chip (M2) and one macOS (26); built for macOS 11 and
  later.
- No floating-point traps (above).
- The FFI is built but untested (its test needs the GNU autotools).
- The code view is not unmapped when the heap is freed, which happens
  only at exit.
