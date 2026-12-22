MIT/GNU Scheme 12.1 and scmutils for macOS on Apple silicon
===========================================================

This is MIT/GNU Scheme, with scmutils, the Scheme mathematics library
that "Structure and Interpretation of Classical Mechanics" (Sussman and
Wisdom) uses, built for Macs with Apple silicon (M1 or later) and macOS
11 or later.  Scheme compiles to native ARM code.  It needs nothing
else: no XQuartz, no Homebrew, no installation.  Unpack it anywhere and
run one of the two programs in Terminal (or any terminal), from this
folder:

  ./mechanics      Scheme with scmutils loaded: the system of the book.
  ./mit-scheme     plain MIT/GNU Scheme.

Leave with (exit).

If macOS refuses to open them ("cannot be verified", or "damaged"), it
is because they were downloaded and are not notarized by Apple.  Clear
the download mark once, from this folder:

  xattr -dr com.apple.quarantine .

To start them from anywhere, link them into a folder on your PATH:

  sudo mkdir -p /usr/local/bin
  sudo ln -s "$PWD/mechanics" "$PWD/mit-scheme" /usr/local/bin/


Trying it out
-------------

In mechanics:

  (define ((L-harmonic m k) local)
    (let ((q (coordinate local))
          (v (velocity local)))
      (- (* 1/2 m (square v)) (* 1/2 k (square q)))))

  (show-expression
   (((Lagrange-equations (L-harmonic 'm 'k)) (literal-function 'x)) 't))

  (define win (frame 0 10 -1.5 1.5))
  (plot-function win (lambda (t) (cos t)) 0 10 .01)

  (source 'Lagrange-equations)    ; how scmutils defines it

scmutils' source files are in lib/scmutils; (source 'name) shows the
definition of any of its procedures, with the file and line.

Graphics windows are ordinary Mac windows.  They keep their pictures
when covered, and do not take the keyboard from the terminal.  Closing
one hides it; the next (graphics-clear win) shows it again.

The mouse works as with X: in (explore-map win map) of chapter 3, the
left button starts a trajectory, the middle one (or Control and the
left) continues it, and the right one (or a two-finger click) shows the
coordinates.  The button at the right of a window's title bar has "Copy
Picture" and "Save Picture As"; from Scheme:

  (graphics-operation win 'save-image "orbit.png")  ; or .jpg .tif .gif .bmp
  (graphics-operation win 'copy-image)              ; to the clipboard


Typing at the REPL
------------------

In a terminal, the REPL has a line editor:

  Return           runs the input when it is a complete expression;
                   otherwise starts a new, indented line
  Ctrl-J           always a new line (also Option-Return, if Terminal's
                   "Use Option as Meta key" is on)
  Up, Down         move between lines, and through earlier inputs
  Tab              completes a name, or a file name inside a string;
                   Shift-Tab shows a procedure's parameters
  Ctrl-R           searches earlier inputs
  Ctrl-G           stops a computation (Ctrl-C asks what to do; Ctrl-U
                   goes up a level), as in MIT Scheme
  Ctrl-D           on an empty line, exits

Input, values and errors are coloured (NO_COLOR=1 turns colours off).
After an error the same prompt comes back, as in Python; for MIT
Scheme's own "2 error>" levels, with its debugger, put (error-levels #t)
in the settings file below.  A misspelt name gets a suggestion
(";Did you mean square?").

Earlier inputs are kept in ~/.mit-scheme/repl-history.  Colours and the
like can be set in ~/.mit-scheme/repl-settings.scm, which is read again
whenever it changes; for example:

  (colors #f)
  (error-levels #t)
  (float-digits 6)     ; values like 3.14159 instead of 3.141592653589793
  (math-display #t)    ; in mechanics, values laid out as mathematics

(line-editor #f) turns the editor off for the session, and setting the
environment variable MITSCHEME_PLAIN_REPL=1 leaves it off altogether.
Input that does not come from a terminal (a pipe, or Emacs) is never
edited.


Your own files
--------------

  (pwd)                       where Scheme looks for files
  (cd "~/sicm")               change it
  (load "chapter1.scm")       load a file
  (cf "chapter1")             compile it to native code (chapter1.com)

A file named .scheme.init in your home folder is loaded when Scheme
starts.


Command line
------------

  ./mit-scheme --help         the options
  ./mechanics --load file.scm
  ./mit-scheme --band mechanics.com   the same as ./mechanics

The library (the lib folder) is found next to the two programs, also
through links to them.


Licence and sources
-------------------

MIT/GNU Scheme is Copyright (C) Massachusetts Institute of Technology,
and scmutils Copyright (C) MIT; both are free software under the GNU
General Public License, version 2 or later: see COPYING.txt and
COPYING-scmutils.txt.  This is an unofficial port, not a release of
MIT or of the GNU Project.  Its source, which is MIT/GNU Scheme 12.1 with
the changes for macOS, and the build scripts:

  @SOURCE@

It also uses MIT's releases, downloaded by the build:

  MIT/GNU Scheme 12.1 for AArch64:
      https://www.gnu.org/software/mit-scheme/
  scmutils 20230902:
      https://groups.csail.mit.edu/mac/users/gjs/6946/mechanics-system-installation/native-code/

The book itself is published by The MIT Press.
