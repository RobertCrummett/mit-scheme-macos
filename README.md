# MIT/GNU Scheme and scmutils for macOS on Apple silicon

An unofficial native port of [MIT/GNU Scheme](https://www.gnu.org/software/mit-scheme/)
12.1 to Macs with Apple silicon (M1 or later, macOS 11 or later), with
**scmutils**, the mathematics library used by *Structure and Interpretation
of Classical Mechanics* (Sussman and Wisdom). It needs no XQuartz, no
Homebrew and no installation: unpack it and run `./mechanics` in Terminal.

- Native AArch64 compiled code, under macOS's rule that no memory is both
  writable and executable: the native-code compiler (`cf`) works too.
- `frame`, `plot-function` and the rest of scmutils' graphics open
  ordinary Mac windows, which keep their pictures when covered, and the
  mouse works in them as the book's programs expect.
- `show-expression` prints the book's two-dimensional notation.
- A line editor for the REPL: multi-line input, history, name completion
  and colours.
- It passes MIT Scheme's own test suite, apart from the floating-point
  trap tests (Apple's processors do not trap).

## Using it

Download the `.tar.gz`, unpack it anywhere, and run `./mechanics` (Scheme
with scmutils) or `./mit-scheme` (plain Scheme) in Terminal. Its
[README](macos/dist/README.txt) has examples and details.

## Building it

You need Apple's command line tools (`xcode-select --install`, or Xcode).
Then, from this folder:

    sh macos/build.sh

It downloads MIT/GNU Scheme 12.1's AArch64 release and scmutils once (into
`build/downloads`, checked against their SHA-256), builds the C part,
compiles the Scheme system again with Scheme itself, and makes
`build/dist/mit-scheme-12.1-macos-arm64.tar.gz`. It takes about two minutes;
the logs are in `build/logs`. Then

    sh macos/test.sh

runs this port's checks and MIT Scheme's own tests. One of MIT's 96 test
files, `microcode/test-flonum-except`, is expected to fail: Apple's chips
do not trap on floating-point errors (`macos/NOTES.md` has the details).

To build with no internet connection, put those two files in
`build/downloads` first (their URLs are at the top of `macos/build.sh`);
the build then downloads nothing.

## What is in this repository

This is MIT/GNU Scheme's source, from the `release-12.1` tag, with:

- a change to the AArch64 microcode that runs compiled code from a
  second, read-and-execute view of Scheme's memory, and a small change to
  the compiler's in-core linker for it;
- fixes of two bugs in upstream's AArch64 code that made rare crashes;
- `macos/`: the build and test scripts, the graphics window program and
  its Scheme device, the REPL line editor, scmutils settings, and the
  maintainer's notes ([NOTES.md](macos/NOTES.md)).

For Windows, see [mit-scheme-windows](https://github.com/RobertCrummett/mit-scheme-windows).

## Licence

MIT/GNU Scheme is free software under the GNU General Public License,
version 2 or later ([COPYING](src/COPYING)), as is scmutils. This port is
not affiliated with MIT or the GNU Project.
