# CLAUDE.md

MIT/GNU Scheme 12.1 + scmutils for macOS on Apple silicon, built as one
program, `build/mit-scheme` (and the link `build/mechanics`).
README.md is for users, NOTES.md for maintainers.

## Commands

    make              build (about 2 min from nothing; seconds after small changes)
    make check        quick tests, seconds
    make test         all tests, about a minute; 95/96 upstream files pass
    make bench        start-up and scmutils timings
    make V=1          show the full commands
    build/mechanics tests/bench.scm      a script runs like this

Run long builds and tests with `nice`. Build logs: `build/logs`; test
output: `build/test`.

## Layout

- `src/microcode` C (embedded.c: the files built into the program);
  `src/runtime`, `src/compiler`, `src/sf`, `src/cref`, `src/sos`,
  `src/libraries` MIT's Scheme sources; `src/scmutils` MIT's scmutils
  plus `settings.scm`; `src/graphics`, `src/repl`, `src/bands` this
  port's parts.
- `tests/run.sh` drives the tests; `tests/macos.scm` holds this port's checks.

## Invariants that are easy to break

- **W^X, two views**: Scheme's memory is mapped twice, RW at A and RX at
  A | bit 44 (`CC_CODE_VIEW`). The microcode uses only the RW view;
  jump targets and return addresses are in the RX view. See NOTES.md
  before touching `cmpintmd.c`, `ux.c`, `uxsig.c` or GC code.
- **Upstream AArch64 bugs** are fixed in `rules3.scm` (link loop
  counter) and `cmpauxmd.m4` (dynamic link tag). Code compiled by MIT's
  release has the first bug, so nothing of stage 0 may end up in a band.
- **Bootstrap**: stage 0 (MIT's release, downloaded) only syntaxes and
  compiles stage 1; stage 1 compiles everything.
- **Options**: the microcode takes its options anywhere before a script
  name; the runtime only *warns* about unknown options, so the Makefile
  treats "Unhandled command line options" as an error. Its list of
  runtime options with arguments (`option.c`) must match
  `runtime/command-line.scm`.
- Band code that is loaded, not compiled into the runtime, must call
  primitives with `make-primitive-procedure`, not `ucode-primitive`.
