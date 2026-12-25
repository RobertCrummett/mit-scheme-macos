#| -*-Scheme-*-

Copyright (C) 1986, 1987, 1988, 1989, 1990, 1991, 1992, 1993, 1994,
    1995, 1996, 1997, 1998, 1999, 2000, 2001, 2002, 2003, 2004, 2005,
    2006, 2007, 2008, 2009, 2010, 2011, 2012, 2013, 2014, 2015, 2016,
    2017, 2018, 2019, 2020, 2021, 2022 Massachusetts Institute of
    Technology

This file is part of MIT/GNU Scheme.

MIT/GNU Scheme is free software; you can redistribute it and/or modify
it under the terms of the GNU General Public License as published by
the Free Software Foundation; either version 2 of the License, or (at
your option) any later version.

MIT/GNU Scheme is distributed in the hope that it will be useful, but
WITHOUT ANY WARRANTY; without even the implied warranty of
MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the GNU
General Public License for more details.

You should have received a copy of the GNU General Public License
along with MIT/GNU Scheme; if not, write to the Free Software
Foundation, Inc., 51 Franklin St, Fifth Floor, Boston, MA 02110-1301,
USA.

|#

;;;; Graphics windows on macOS: the 'macos graphics device

;;; The windows belong to this program run again as "mit-scheme
;;; --graphics-server" (window.m), which the first window starts; this
;;; sends it commands, one a line, through a pipe.  The device has the
;;; operations of MIT Scheme's Win32 device (runtime/ntgraph.scm, before
;;; release 12), which this follows:
;;; device coordinates are points, y down; a colour is a name, "#rgb",
;;; "#rrggbb" or #xRRGGBB.  src/bands/all.scm loads this file into the
;;; bands.

(declare (usual-integrations))

;;;; The program

(define helper #f)			;the running program, or #f
(define helper-port #f)			;a binary port, both ways
(define helper-lock (make-thread-mutex))	;for one command at a time
(define last-serial 0)
(define last-window 0)

(define (helper-pathname)
  ((make-primitive-procedure 'executable-pathname 0)))

;;; The running program, started if need be.  A band saved with windows
;;; open forgets them when restored (see the end of this file).
(define (start-helper!)
  (if (not (and helper (eq? 'running (subprocess-status helper))))
      (begin
	(if helper (stop-helper!))
	(let ((program (helper-pathname)))
	  (set! helper
		(start-pipe-subprocess program
				       (vector program "--graphics-server")
				       #f))
	  (set! helper-port (subprocess-binary-i/o-port helper))
	  (request "sync" 0))))
  helper)

(define (stop-helper!)
  (let ((process helper))
    (set! helper #f)
    (set! helper-port #f)
    (if process
	(begin
	  (if (eq? 'running (subprocess-status process))
	      (subprocess-kill process))
	  (subprocess-delete process)))))

(define (helper-failed)
  (stop-helper!)
  (error "The graphics windows' program has stopped."))

;;; Send a command: its name, then ITEMS (exact integers, flonums, or a
;;; last text) with spaces between.  It waits in the port's buffer for a
;;; flush: the device's flush operation, which MIT Scheme's graphics
;;; procedures do after each drawing unless buffering is enabled (so a
;;; plot drawn with graphics-enable-buffering goes in fewer, larger
;;; writes), or a request.
(define (send name . items)
  (with-thread-mutex-lock helper-lock
    (lambda ()
      (apply %send name items))))

(define (flush-helper!)
  (with-thread-mutex-lock helper-lock
    (lambda ()
      (if helper-port (flush-output helper-port)))))

;;; The line is made in COMMAND, as UTF-8, and written at once to a
;;; binary port (a textual port encodes and writes one character at a
;;; time, which slowed plots).  Its numbers are written there digit by
;;; digit: number->string and string-append took longer than the rest of
;;; a plot.  COMMAND is used under helper-lock.
(define (%send name . items)
  (let ((port helper-port))
    (if (not port) (helper-failed))
    (set! command-end 0)
    (put-text! name)
    (for-each (lambda (item)
		(put-byte! 32)
		(cond ((string? item) (put-text! (one-line item)))
		      ((flo:flonum? item) (put-flonum! item))
		      (else (put-integer! item))))
	      items)
    (put-byte! 10)
    (write-bytevector command port 0 command-end)))

(define command (make-bytevector 256))
(define command-end 0)

(define (room! n)
  (if (fix:> (fix:+ command-end n) (bytevector-length command))
      (let ((new (make-bytevector (fix:* 2 (fix:+ command-end n)))))
	(bytevector-copy! new 0 command 0 command-end)
	(set! command new))))

(define (put-byte! byte)
  (room! 1)
  (bytevector-u8-set! command command-end byte)
  (set! command-end (fix:+ command-end 1)))

(define (put-text! string)
  (let ((utf8 (string->utf8 string)))
    (room! (bytevector-length utf8))
    (bytevector-copy! command command-end utf8)
    (set! command-end (fix:+ command-end (bytevector-length utf8)))))

;;; The digits of N, a fixnum not below 0, in base RADIX (10 or 16).
(define (put-digits! n radix)
  (let ((count (let loop ((k (fix:quotient n radix)) (count 1))
		 (if (fix:> k 0)
		     (loop (fix:quotient k radix) (fix:+ count 1))
		     count))))
    (room! count)
    (do ((i (fix:+ command-end (fix:- count 1)) (fix:- i 1))
	 (n n (fix:quotient n radix)))
	((fix:< i command-end))
      (bytevector-u8-set! command i (bytevector-u8-ref digits (fix:remainder n radix))))
    (set! command-end (fix:+ command-end count))))

(define digits (string->utf8 "0123456789abcdef"))

(define (put-integer! n)
  (cond ((not (fix:fixnum? n)) (put-text! (number->string n 10)))
	((fix:< n 0) (put-byte! 45) (put-digits! (fix:- 0 n) 10))	;-
	(else (put-digits! n 10))))

;;; A flonum as window.m reads it exactly: an integer if it is one, else
;;; C's hexadecimal form, the significand's digits and a power of 2
;;; ("0x1f5p-1" is 250.5), much faster to write than the shortest
;;; decimal.
(define (put-flonum! v)
  (if (flo:= v (flo:round v))
      (put-integer! (flo:truncate->exact v))
      (let* ((r (flonum-normalize (flo:abs v)))
	     (m (flo:truncate->exact (flo:ldexp (car r) 53))))
	(if (flo:< v 0.) (put-byte! 45))	;-
	(put-byte! 48)				;0
	(put-byte! 120)				;x
	;; M has 53 bits: its digits without the zeros at the end.
	(let loop ((m m) (e (fix:- (cdr r) 53)))
	  (if (fix:= 0 (fix:and m 15))
	      (loop (fix:lsh m -4) (fix:+ e 4))
	      (begin
		(put-digits! m 16)
		(put-byte! 112)			;p
		(put-integer! e)))))))

(define flonum-normalize (make-primitive-procedure 'flonum-normalize 1))

(define (read-answer port)
  (let loop ((bytes '()))
    (let ((byte (read-u8 port)))
      (cond ((eof-object? byte) byte)
	    ((fix:= byte (char->integer #\newline))
	     (utf8->string (list->bytevector (reverse! bytes))))
	    (else (loop (cons byte bytes)))))))

(define (one-line string)
  (string-map (lambda (c) (if (char=? c #\newline) #\space c)) string))

;;; Send a command that answers, with a new serial number after the
;;; window number, and return the answer's words after the serial.
;;; Answers to earlier requests, that were interrupted, are skipped.
(define (request name window . items)
  (with-thread-mutex-lock helper-lock
    (lambda ()
      (set! last-serial (+ last-serial 1))
      (let ((serial last-serial))
	(apply %send name window serial items)
	(flush-output helper-port)
	(let loop ()
	  (let ((line (read-answer helper-port)))
	    (if (eof-object? line) (helper-failed))
	    (let ((words (burst-string line #\space #t)))
	      (if (and (pair? words)
		       (equal? (car words) (number->string serial 10)))
		  (cdr words)
		  (loop)))))))))

;;;; Windows

(define-record-type <window>
    (%make-window index helper width height)
    window?
  (index window-index set-window-index!)
  (helper window-helper)
  (width window-width set-window-width!)
  (height window-height set-window-height!)
  (x-left window-x-left set-window-x-left!)
  (y-bottom window-y-bottom set-window-y-bottom!)
  (x-right window-x-right set-window-x-right!)
  (y-top window-y-top set-window-y-top!)
  (x-scale window-x-scale set-window-x-scale!)
  (y-scale window-y-scale set-window-y-scale!)
  (foreground window-foreground set-window-foreground!)
  (background window-background set-window-background!)
  (line-style window-line-style set-window-line-style!)
  (line-width window-line-width set-window-line-width!)
  (drawing-mode window-drawing-mode set-window-drawing-mode!)
  (cursor-x window-cursor-x set-window-cursor-x!)
  (cursor-y window-cursor-y set-window-cursor-y!))

(define (window-open? window)
  (and (window-index window)
       (eq? (window-helper window) helper)
       helper
       (eq? 'running (subprocess-status helper))))

(define (descriptor device)
  (let ((window (graphics-device/descriptor device)))
    (if (not (window-open? window))
	(error "Graphics window is closed:" device))
    window))

(define (index device)
  (window-index (descriptor device)))

(define (rescale! window)
  (let ((dx (- (window-x-right window) (window-x-left window)))
	(dy (- (window-y-top window) (window-y-bottom window))))
    (set-window-x-scale! window
			 (if (zero? dx) 0. (/ (- (window-width window) 1.) dx)))
    (set-window-y-scale! window
			 (if (zero? dy) 0. (/ (- (window-height window) 1.) dy)))))

;;; A device coordinate: a flonum, not rounded, so that where the
;;; picture has more pixels than points (on a Retina screen) curves are
;;; drawn where they are; within a million either way.  (A scale that is
;;; an exact rational, as (frame -1 1 -1 1) makes, would otherwise be
;;; converted at every point.)
(define (device-coordinate v)
  (if (real? v)
      (let ((v (exact->inexact v)))
	(cond ((flo:nan? v) 0.)
	      ((flo:< v -1e6) -1e6)
	      ((flo:> v 1e6) 1e6)
	      (else v)))
      0.))

;;; The same, rounded to a whole point.
(define (pixel v)
  (flo:round->exact (device-coordinate v)))

(define (device-x window x)
  (device-coordinate (* (- x (window-x-left window)) (window-x-scale window))))

(define (device-y window y)
  (device-coordinate (* (- (window-y-top window) y) (window-y-scale window))))

(define (macos-graphics/coordinate-limits device)
  (let ((window (descriptor device)))
    (values (window-x-left window) (window-y-bottom window)
	    (window-x-right window) (window-y-top window))))

(define (macos-graphics/device-coordinate-limits device)
  (let ((window (descriptor device)))
    (values 0 (- (window-height window) 1) (- (window-width window) 1) 0)))

(define (macos-graphics/set-coordinate-limits device x-left y-bottom
					      x-right y-top)
  (let ((window (descriptor device)))
    (set-window-x-left! window x-left)
    (set-window-y-bottom! window y-bottom)
    (set-window-x-right! window x-right)
    (set-window-y-top! window y-top)
    (rescale! window)))

;;;; Colours

;;; A colour is a name (X11's values), "#rgb" or "#rrggbb", or an
;;; integer #xRRGGBB.

(define color-names
  '(("black" . #x000000) ("white" . #xFFFFFF) ("red" . #xFF0000)
    ("green" . #x00FF00) ("blue" . #x0000FF) ("yellow" . #xFFFF00)
    ("cyan" . #x00FFFF) ("magenta" . #xFF00FF) ("gray" . #xBEBEBE)
    ("grey" . #xBEBEBE) ("dark gray" . #xA9A9A9) ("darkgray" . #xA9A9A9)
    ("light gray" . #xD3D3D3) ("lightgray" . #xD3D3D3)
    ("dim gray" . #x696969) ("orange" . #xFFA500) ("purple" . #xA020F0)
    ("brown" . #xA52A2A) ("pink" . #xFFC0CB) ("navy" . #x000080)
    ("maroon" . #xB03060) ("olive" . #x808000) ("teal" . #x008080)
    ("silver" . #xC0C0C0) ("gold" . #xFFD700) ("violet" . #xEE82EE)
    ("dark green" . #x006400) ("darkgreen" . #x006400)
    ("dark blue" . #x00008B) ("darkblue" . #x00008B)
    ("dark red" . #x8B0000) ("darkred" . #x8B0000)
    ("forest green" . #x228B22) ("sky blue" . #x87CEEB)
    ("steel blue" . #x4682B4) ("salmon" . #xFA8072) ("tan" . #xD2B48C)
    ("khaki" . #xF0E68C) ("turquoise" . #x40E0D0) ("coral" . #xFF7F50)
    ("orchid" . #xDA70D6) ("beige" . #xF5F5DC) ("ivory" . #xFFFFF0)))

(define (color->rgb color)
  (cond ((and (exact-nonnegative-integer? color) (< color #x1000000))
	 color)
	((symbol? color)
	 (color->rgb (symbol->string color)))
	((string? color)
	 (let ((name (string-downcase color)))
	   (cond ((assoc name color-names) => cdr)
		 ((and (fix:> (string-length name) 0)
		       (char=? #\# (string-ref name 0))
		       (string->number (string-tail name 1) 16))
		  => (lambda (n)
		       (case (string-length name)
			 ((7) n)
			 ((4)
			  (let ((r (quotient n #x100))
				(g (remainder (quotient n #x10) #x10))
				(b (remainder n #x10)))
			    (+ (* r #x110000) (* g #x1100) (* b #x11))))
			 (else (error "Unknown colour:" color)))))
		 (else (error "Unknown colour:" color)))))
	(else (error "Unknown colour:" color))))

(define (update-colors! window)
  (send "colors" (window-index window)
	(window-foreground window) (window-background window)))

(define (update-line! window)
  (send "pen" (window-index window) (window-line-style window)
	(window-line-width window) (window-drawing-mode window)))

;;;; Operations

(define (macos-graphics/available?)
  (file-exists? (helper-pathname)))

;;; A window's width or height, in points: an integer (exact or not)
;;; from 1 to 16384, as in the Windows port.
(define (window-size size caller)
  (if (and (integer? size) (<= 1 size 16384))
      (exact size)
      (error:bad-range-argument size caller)))

;;; (make-graphics-device 'macos [WIDTH [HEIGHT]])
(define (macos-graphics/open descriptor->device #!optional width height)
  (let ((width (if (default-object? width)
		   512
		   (window-size width 'make-graphics-device)))
	(height (if (default-object? height)
		    512
		    (window-size height 'make-graphics-device))))
    (start-helper!)
    (set! last-window (+ last-window 1))
    (send "open" last-window width height -1000000 -1000000 "Scheme Graphics")
    (flush-helper!)
    (let ((window (%make-window last-window helper width height)))
      (set-window-foreground! window #x000000)
      (set-window-background! window #xFFFFFF)
      (set-window-line-style! window 0)
      (set-window-line-width! window 1)
      (set-window-drawing-mode! window 3)
      (set-window-cursor-x! window 0)
      (set-window-cursor-y! window 0)
      (set-window-x-left! window -1)
      (set-window-y-bottom! window -1)
      (set-window-x-right! window 1)
      (set-window-y-top! window 1)
      (rescale! window)
      (descriptor->device window))))

(define (macos-graphics/open? device)
  (window-open? (graphics-device/descriptor device)))

(define (macos-graphics/close device)
  (let ((window (graphics-device/descriptor device)))
    (if (window-open? window)
	(begin
	  (send "close" (window-index window))
	  (flush-helper!)))
    (set-window-index! window #f)))

(define (macos-graphics/clear device)
  (send "clear" (index device)))

(define (macos-graphics/flush device)
  (declare (ignore device))
  (flush-helper!))

(define (macos-graphics/draw-point device x y)
  (let ((window (descriptor device)))
    (send "point" (window-index window) (device-x window x) (device-y window y))))

(define (macos-graphics/draw-line device x0 y0 x1 y1)
  (let ((window (descriptor device)))
    (send "line" (window-index window)
	  (device-x window x0) (device-y window y0)
	  (device-x window x1) (device-y window y1))))

(define (macos-graphics/draw-text device x y text)
  (let ((window (descriptor device)))
    (send "text" (window-index window) (device-x window x) (device-y window y)
	  (if (string? text) text (write-to-string text)))))

(define (macos-graphics/move-cursor device x y)
  (let ((window (descriptor device)))
    (set-window-cursor-x! window x)
    (set-window-cursor-y! window y)))

(define (macos-graphics/drag-cursor device x y)
  (let ((window (descriptor device)))
    (macos-graphics/draw-line device
			      (window-cursor-x window) (window-cursor-y window)
			      x y)
    (set-window-cursor-x! window x)
    (set-window-cursor-y! window y)))

(define (macos-graphics/set-clip-rectangle device x-left y-bottom
					   x-right y-top)
  (let ((window (descriptor device)))
    (let ((x0 (flo:round->exact (device-x window x-left)))
	  (x1 (flo:round->exact (device-x window x-right)))
	  (y0 (flo:round->exact (device-y window y-top)))
	  (y1 (flo:round->exact (device-y window y-bottom))))
      (send "clip" (window-index window)
	    (min x0 x1) (min y0 y1) (max x0 x1) (max y0 y1)))))

(define (macos-graphics/reset-clip-rectangle device)
  (send "noclip" (index device)))

;;; MODE is one of X11's 16 functions, 0 to 15 (window.m's combine).
(define (macos-graphics/set-drawing-mode device mode)
  (if (not (and (exact-nonnegative-integer? mode) (< mode 16)))
      (error:bad-range-argument mode 'set-drawing-mode))
  (let ((window (descriptor device)))
    (set-window-drawing-mode! window mode)
    (update-line! window)))

(define (macos-graphics/set-line-style device style)
  (let ((window (descriptor device)))
    (set-window-line-style! window style)
    (update-line! window)))

(define (macos-graphics/set-line-width device width)
  (let ((window (descriptor device)))
    (set-window-line-width! window (max 1 (pixel width)))
    (update-line! window)))

(define (macos-graphics/set-foreground-color device color)
  (let ((window (descriptor device)))
    (set-window-foreground! window (color->rgb color))
    (update-colors! window)))

(define (macos-graphics/set-background-color device color)
  (let ((window (descriptor device)))
    (set-window-background! window (color->rgb color))
    (update-colors! window)))

(define (macos-graphics/fill-polygon device points)
  ;; POINTS: a vector or list x0 y0 x1 y1 ...
  (let ((window (descriptor device)))
    (let loop ((points (if (vector? points) (vector->list points) points))
	       (pixels '()))
      (if (and (pair? points) (pair? (cdr points)))
	  (loop (cddr points)
		(cons* (device-y window (cadr points))
		       (device-x window (car points))
		       pixels))
	  (apply send "fill" (window-index window) (reverse! pixels))))))

;;; As with X geometry, a negative X or Y counts from the right or bottom
;;; edge of the screen.  (-1000000 is the graphics server's mark for the
;;; default place.)
(define (macos-graphics/move-window device x y)
  (define (place v)
    (if (and (integer? v) (< (abs v) 1000000))
	(exact v)
	(error:bad-range-argument v 'move-window)))
  (send "move" (index device) (place x) (place y)))

(define (macos-graphics/resize-window device width height)
  (let ((window (descriptor device))
	(width (window-size width 'resize-window))
	(height (window-size height 'resize-window)))
    (send "resize" (window-index window) width height)
    (set-window-width! window width)
    (set-window-height! window height)
    (rescale! window)))

(define (macos-graphics/set-window-name device name)
  (send "title" (index device) (if (string? name) name (write-to-string name))))

;;; Pictures: saved in the format the file name's extension names, or
;;; put on the clipboard.  (The menu in a window's title bar has both.)
(define (macos-graphics/save-image device filename)
  (let ((answer
	 (request "save" (index device) (->namestring (merge-pathnames filename)))))
    (if (not (equal? answer '("ok")))
	(error (string-append "Cannot save the picture: "
			      (decorated-string-append "" " " "" (cdr answer)))
	       filename))))

(define (macos-graphics/copy-image device)
  (request "copy" (index device))
  unspecific)

;;;; Mouse

;;; A button press, as the window's coordinates and the button: 0 (left),
;;; 1 (middle, or Ctrl and left) or 2 (right), as with X.  The program
;;; queues the presses; this waits for one, asking every 20 ms.
(define (macos-graphics/read-button device)
  (let ((window (descriptor device)))
    (let loop ()
      (let ((answer (request "button" (index device))))
	(cond ((= 3 (length answer))
	       (values (virtual-x window (string->number (car answer)))
		       (virtual-y window (string->number (cadr answer)))
		       (string->number (caddr answer))))
	      ((equal? answer '("none"))
	       (sleep-current-thread 20)
	       (loop))
	      (else
	       (error "Window closed while waiting for a button press:"
		      device)))))))

(define (macos-graphics/discard-events device)
  (send "discard" (index device)))

;;; As if the mouse were pressed at X, Y (the window's coordinates) with
;;; BUTTON: for testing programs that read the mouse.
(define (macos-graphics/press device x y button)
  (let ((window (descriptor device)))
    (send "press" (window-index window)
	  (flo:round->exact (device-x window x))
	  (flo:round->exact (device-y window y))
	  button)))

(define (virtual-x window x)
  (let ((scale (window-x-scale window)))
    (exact->inexact
     (if (zero? scale)
	 (window-x-left window)
	 (+ (window-x-left window) (/ x scale))))))

(define (virtual-y window y)
  (let ((scale (window-y-scale window)))
    (exact->inexact
     (if (zero? scale)
	 (window-y-top window)
	 (- (window-y-top window) (/ y scale))))))

(define (macos-graphics/ignore device . arguments)
  (declare (ignore arguments))
  (descriptor device)
  unspecific)

(define macos-graphics-device-type
  (make-graphics-device-type
   'macos
   `((available? ,macos-graphics/available?)
     (clear ,macos-graphics/clear)
     (close ,macos-graphics/close)
     (coordinate-limits ,macos-graphics/coordinate-limits)
     (copy-image ,macos-graphics/copy-image)
     (device-coordinate-limits ,macos-graphics/device-coordinate-limits)
     (discard-events ,macos-graphics/discard-events)
     (drag-cursor ,macos-graphics/drag-cursor)
     (draw-line ,macos-graphics/draw-line)
     (draw-point ,macos-graphics/draw-point)
     (draw-text ,macos-graphics/draw-text)
     (fill-polygon ,macos-graphics/fill-polygon)
     (flush ,macos-graphics/flush)
     (move-cursor ,macos-graphics/move-cursor)
     (move-window ,macos-graphics/move-window)
     (open ,macos-graphics/open)
     (open? ,macos-graphics/open?)
     (press ,macos-graphics/press)
     (read-button ,macos-graphics/read-button)
     (reset-clip-rectangle ,macos-graphics/reset-clip-rectangle)
     (resize-window ,macos-graphics/resize-window)
     (save-bitmap ,macos-graphics/save-image)	;the old Windows name
     (save-image ,macos-graphics/save-image)
     (set-background-color ,macos-graphics/set-background-color)
     (set-clip-rectangle ,macos-graphics/set-clip-rectangle)
     (set-coordinate-limits ,macos-graphics/set-coordinate-limits)
     (set-drawing-mode ,macos-graphics/set-drawing-mode)
     (set-foreground-color ,macos-graphics/set-foreground-color)
     (set-line-style ,macos-graphics/set-line-style)
     (set-line-width ,macos-graphics/set-line-width)
     (set-window-name ,macos-graphics/set-window-name)
     ;; Accepted for programs written for X11.
     (set-border-color ,macos-graphics/ignore)
     (set-font ,macos-graphics/ignore)
     (set-icon-name ,macos-graphics/ignore)
     (set-mouse-color ,macos-graphics/ignore)
     (set-mouse-shape ,macos-graphics/ignore))))

;;; A restored band has no program running (nor its windows).
(add-event-receiver! event:after-restore
  (lambda ()
    (set! helper #f)
    (set! helper-port #f)))
