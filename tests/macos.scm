;;; Checks of this port, for tests/run.sh: compiled code under macOS's
;;; two views of memory, the files built into the program, names that
;;; are not ASCII, scmutils, and the graphics device (with
;;; MITSCHEME_GRAPHICS_HIDDEN set, so no windows appear).  Run with
;;; mechanics, in a scratch folder: it writes files there.  Prints a line
;;; per check and exits with the number that failed.

(define failures 0)

(define (check name ok?)
  (if (not ok?) (set! failures (+ failures 1)))
  (write-string (if ok? "ok    " "FAIL  "))
  (write name)
  (newline))

;;; The condition report of what THUNK signals, or #f.
(define (error-report thunk)
  (call-with-current-continuation
    (lambda (k)
      (with-exception-handler
	  (lambda (e) (k (if (condition? e) (condition/report-string e) e)))
	(lambda () (thunk) #f)))))

;;;; Compiled code

;;; Closures: entries in the data view whose code is in the other.
(define (make-counter)
  (let ((n 0))
    (lambda () (set! n (+ n 1)) n)))
(define counter (make-counter))
(counter)
(counter)
(gc-flip)
(check 'closure-after-gc (= (counter) 3))

(define squarers (map (lambda (i) (lambda () (* i i))) (iota 100000)))
(gc-flip)
(check 'many-closures (= ((list-ref squarers 777)) (* 777 777)))

(check 'call/cc (= 42 (+ 1 (call-with-current-continuation (lambda (k) (k 41))))))
(define reentries 0)
(let ((k #f))
  (let ((v (call-with-current-continuation (lambda (c) (set! k c) 0))))
    (set! reentries (+ reentries 1))
    (if (< v 3) (k (+ v 1)))))
(check 'reentered-continuation (= reentries 4))
(check 'error-caught (string? (error-report (lambda () (car 5)))))

;;; Code compiled in core: its entries are made by the microcode.
(define (fib n) (if (< n 2) n (+ (fib (- n 1)) (fib (- n 2)))))
(set! fib (compile-procedure fib))
(check 'compile-procedure (and (compiled-procedure? fib) (= (fib 25) 75025)))
(gc-flip)
(check 'compiled-after-gc (= (fib 20) 6765))
(define square* (compile-procedure (lambda (x) (* x x))))
(check 'called-from-compiled-code (equal? (map square* '(1 2 3)) '(1 4 9)))
(check 'compiled-predicate
       (equal? (sort (list 5 3 9 1) (compile-procedure (lambda (a b) (< a b))))
	       '(1 3 5 9)))

;;; A compiled file: entries made by fasload; a block that stores into
;;; itself when first run.
(call-with-output-file "check-cf.scm"
  (lambda (port)
    (write '(define (tri n) (if (= n 0) 0 (+ n (tri (- n 1))))) port)
    (write '(define tri-10 (tri 10)) port)))
(cf "check-cf")
(load "check-cf")
(check 'compiled-file (and (compiled-procedure? tri) (= tri-10 55)))
(gc-flip)
(check 'compiled-file-after-gc (= (tri 1000) 500500))

(define table (make-equal-hash-table))
(do ((i 0 (+ i 1))) ((= i 100000)) (hash-table-set! table i (* 2 i)))
(gc-flip)
(check 'hash-table (= (hash-table-ref/default table 4242 #f) 8484))
(check 'bignum (= (* 99999999999999999999 99999999999999999999)
		  9999999999999999999800000000000000000001))
(check 'flonum (< (abs (- (sin 1.) .8414709848078965)) 1e-15))

;;;; The files built into the program

(define (output-of thunk)
  (call-with-output-string
    (lambda (port)
      (parameterize ((current-output-port port))
	(thunk)))))

;;; The debugging information of compiled code: its source.
(check 'compiled-source
       (string-search-forward "number-of-arguments" (output-of (lambda () (pp map))) 0))
;;; scmutils' sources.
(check 'scmutils-source
       (string-search-forward "mechanics/Lagrangian.scm, line"
			      (output-of (lambda () (source 'Lagrange-equations)))
			      0))
;;; The load options are in the band.
(check 'load-option (eq? 'synchronous-subprocess (load-option 'synchronous-subprocess)))
;;; Edwin is not, nor are its entry points, which could only fail.
(check 'no-edwin
       (not (any (lambda (name) (environment-bound? system-global-environment name))
		 '(edit edwin spawn-edwin))))

;;;; Names that are not ASCII: in UTF-8 to and from the system

(call-with-output-file "é.scm"
  (lambda (port) (write '(define loaded-from 'é) port)))
(check 'utf8-file-exists (file-exists? "é.scm"))
(check 'utf8-open (equal? (call-with-input-file "é.scm" read)
			  '(define loaded-from 'é)))
(load "é.scm")
(check 'utf8-load (eq? loaded-from 'é))
(call-with-output-file "λ.txt" (lambda (port) (write-string "λ" port)))
(check 'utf8-directory-read
       (member "λ.txt" (map file-namestring (directory-read "./"))))
(check 'directory-read-files-only
       (not (any (lambda (name) (member name '("." "..")))
		 (map file-namestring (directory-read "./")))))
(check 'utf8-subprocess
       (string-search-forward "λ.txt"
			      (call-with-output-string
				(lambda (port)
				  (run-shell-command "ls λ.txt" 'output port)))
			      0))
(disk-save "band-θ.com")
(check 'utf8-disk-save (file-exists? "band-θ.com"))
(delete-file "band-θ.com")
;;; A lone surrogate has no UTF-8: refused, as by string->utf8.
(check 'utf8-surrogate
       (string? (error-report
		 (lambda () (file-exists? (string #\a (integer->char #xD800)))))))

;;;; scmutils

(define ((L-harmonic m k) local)
  (let ((q (coordinate local))
	(v (velocity local)))
    (- (* 1/2 m (square v)) (* 1/2 k (square q)))))
(check 'lagrange-equations
       (equal? (simplify (((Lagrange-equations (L-harmonic 'm 'k))
			   (literal-function 'x))
			  't))
	       '(+ (* k (x t)) (* m (((expt D 2) x) t)))))

;;; A pendulum, integrated for 10 s (code compiled in core): energy kept.
(define ((L-pendulum m l g) local)
  (let ((theta (coordinate local))
	(thetadot (velocity local)))
    (+ (* 1/2 m (square (* l thetadot))) (* m g l (cos theta)))))
(define (pendulum-energy state)
  (- (* 1/2 (square (ref state 2))) (* 9.8 (cos (ref state 1)))))
(define pendulum-end
  ((state-advancer
    (lambda (m l g) (Lagrangian->state-derivative (L-pendulum m l g)))
    1. 1. 9.8)
   (up 0. 1. 0.) 10. 1e-12))
(check 'pendulum
       (and (< (abs (- (ref pendulum-end 0) 10.)) 1e-9)
	    (< (abs (- (pendulum-energy pendulum-end)
		       (pendulum-energy (up 0. 1. 0.))))
	       1e-6)))
(check 'definite-integral
       (< (abs (- (definite-integral (lambda (x) (* x x)) 0. 1.) 1/3)) 1e-10))

;;; Mathematics in Unicode, and in ASCII when not on a terminal (as here).
(define (picture expression)
  (call-with-output-string
    (lambda (port)
      (parameterize ((current-output-port port))
	(2d-show-expression expression)))))
(check 'ascii-display
       (and (string=? (picture '(* (/ 1 2) (expt phidot 2)))
		      "\n\n1          2\n- (dot phi) \n2           \n\n")
	    (string=? (picture '(expt v_y 2))
		      "\n\n  2\nv  \n y \n\n")))
;;; A free particle in a frame turning at Omega.
(define ((L-rotating m Omega) local)
  (let ((q (coordinate local))
	(v (velocity local)))
    (+ (* 1/2 m (+ (square (ref v 0)) (square (ref v 1))))
       (* 1/2 m (square Omega) (+ (square (ref q 0)) (square (ref q 1))))
       (* m Omega (- (* (ref q 0) (ref v 1)) (* (ref v 0) (ref q 1)))))))

(fluid-let ((scmutils/unicode-display? #t))
  (check 'unicode-display
	 (string=? (picture '(+ (* (/ 1 2) m (expt phidot 2))
				(* -1 (Omega x_1))))
		   "\n\n½ m φ\x307;² − Ω(x₁)\n\n"))
  (check 'unicode-fractions
	 (and (string=? (picture '(+ (* 3/16 x) (/ -2 3) (expt y 1/2)))
			"\n\n              ½\n³/₁₆ x − ⅔ + y \n\n")
	      ;; With a bar beside one, and by element in a tuple
	      (string=? (picture '(+ (* 1/2 x) (/ a b)))
			"\n\n1     a\n─ x + ─\n2     b\n\n")
	      (string=? (picture '(up (* 1/2 x) (/ a b)))
			"\n\n╭ ½ x ╮\n│     │\n│  a  │\n│  ─  │\n╰  b  ╯\n\n")))
  (check 'unicode-tuples
	 (string=? (picture '(up (sqrt (+ x y)) (down ((partial 0) L) (* -1 a))))
		   "\n\n╭ √(x + y) ╮\n│          │\n│ ┌ ∂₀L ┐  │\n╰ └ −a  ┘  ╯\n\n"))
  ;; Scripts in raised and lowered letters on the line, or else a line
  ;; above or below, a subscript and an exponent in one column.
  (check 'unicode-scripts
	 (and (string=? (picture '(+ (expt x_10 3) (* m_1 (expt x n))
				     (expt theta_1 2) (expt v_y 2)
				     (expt x_r 2) (expt xdot_r 2)
				     (expt q (+ 1 n))))
			"\n\nx₁₀³ + m₁ xⁿ + θ₁² + v² + xᵣ² + ẋᵣ² + q¹⁺ⁿ\n                      y                   \n\n")
	      (string=? (picture '(+ (expt x_r -1) (expt x (- n 1))
				     (expt x (* 2 n)) (expt x_r (+ 1 n))))
			"\n\nxᵣ⁻¹ + xⁿ⁻¹ + x²ⁿ + xᵣ¹⁺ⁿ\n\n")))
  (check 'unicode-scripts-stacked
	 (and (string=? (picture '(expt v_y 2)) "\n\nv²\n y\n\n")
	      (string=? (picture '(+ (expt v_y omega)
				     (expt omega_cm (/ 3 2))))
			"\n\n ω    ³/₂\nv  + ω   \n y    cm \n\n")
	      (string=? (picture '(* (expt x_r omega) (expt theta_1 Q)))
			"\n\n ω  Q\nxᵣ θ₁\n\n")
	      (string=? (picture '(+ (expt omega_cm 2) (expt p_y n)))
			"\n\nω²  + pⁿ\n cm    y\n\n")))
  (check 'unicode-scripts-in-fractions-and-tuples
	 (and (string=? (picture '(/ (* m (expt xdot_r 2)) (* 2 l_1)))
			"\n\nm ẋᵣ²\n─────\n2 l₁ \n\n")
	      (string=? (picture '(+ (/ (expt v_y 2) (* 2 g))
				     (/ (expt p_y 2) m_1)))
			"\n\nv²    p²\n y     y\n─── + ──\n2 g   m₁\n\n")
	      (string=? (picture '(up (expt xdot_r 2)
				      (down (* 1/2 m (expt xdot_r 2))
					    (expt v_y 2))))
			"\n\n╭     ẋᵣ²     ╮\n│             │\n│ ┌ ½ m ẋᵣ² ┐ │\n│ │         │ │\n│ │   v²    │ │\n╰ └    y    ┘ ╯\n\n")
	      (string=? (picture '(+ (expt (+ x_r y) 2) (expt (* a x_r) n)
				     (expt (/ a b) 2) (expt (/ a b) q)))
			"\n\n                                    q\n                      ╭ a ╮²   ╭ a ╮ \n(xᵣ + y)² + (a xᵣ)ⁿ + │ ─ │  + │ ─ │ \n                      ╰ b ╯    ╰ b ╯ \n\n")))
  ;; h k l m n p s t are lowered too: every macOS terminal draws them
  ;; from another font (Core Text's fallback); b never is.
  (check 'unicode-names
	 (and (string=? (picture '(+ (* theta_r omega_cm) (expt phi_x 2)
				     (expt omega_r 3)))
			"\n\nθᵣ ω   + φₓ² + ωᵣ³\n    cm            \n\n")
	      (string=? (picture '(+ x_rev q_10 x_r1 x_rot x^n x^2_r))
			"\n\n                                2ᵣ\nxᵣₑᵥ + q₁₀ + xᵣ₁ + xᵣₒₜ + xⁿ + x  \n\n")
	      (string=? (picture '(+ x_rot k_b y_s p_n))
			"\n\nxᵣₒₜ + k  + yₛ + pₙ\n        b          \n\n")
	      (string=? (picture '(+ ((D x_r) t) (((expt D 2) theta_1) t)
				     (((partial 0) L) q_r) (((expt D n) f) t)))
			"\n\nDxᵣ(t) + D²θ₁(t) + ∂₀L(qᵣ) + Dⁿf(t)\n\n")))
  ;; A pendulum on a moving support, and the free particle above.
  (check 'unicode-lagrangians
	 (and (string=? (picture '(+ (* 1/2 (expt l_1 2) m_1 (expt thetadot_1 2))
				     (* l_1 m_1 thetadot_1 (sin theta_1) ((D y_s) t))
				     (* g l_1 m_1 (cos theta_1))
				     (* -1 g m_1 (y_s t))
				     (* 1/2 m_1 (expt ((D y_s) t) 2))))
			"\n\n½ l₁² m₁ θ\x307;₁² + l₁ m₁ θ\x307;₁ sin(θ₁) Dyₛ(t) + g l₁ m₁ cos(θ₁) − g m₁ yₛ(t) + ½ m₁ (Dyₛ(t))²\n\n")
	      (string=? (picture
			 (simplify
			  ((L-rotating 'm 'Omega)
			   (up 't (up 'x_r 'y_r) (up 'xdot_r 'ydot_r)))))
			"\n\n½ Ω² m xᵣ² + ½ Ω² m yᵣ² + Ω m xᵣ ẏᵣ − Ω m ẋᵣ yᵣ + ½ m ẋᵣ² + ½ m ẏᵣ²\n\n")
	      (string=? (picture
			 (simplify
			  (((Lagrange-equations (L-rotating 'm 'Omega))
			    (up (literal-function 'x_r) (literal-function 'y_r)))
			   't)))
			"\n\n┌ −Ω² m xᵣ(t) − 2 Ω m Dyᵣ(t) + m D²xᵣ(t) ┐\n└ −Ω² m yᵣ(t) + 2 Ω m Dxᵣ(t) + m D²yᵣ(t) ┘\n\n"))))

;;;; Graphics

(define window (frame 0 10 -1.5 1.5))
(check 'graphics-device (eq? 'macos (graphics-type-name (graphics-type window))))
(plot-function window cos 0 10 .01)
(graphics-draw-text window 1 1.2 "cos t, θ")
(graphics-operation window 'save-image "check-plot.png")
(check 'save-image (and (file-exists? "check-plot.png")
			(> (file-length "check-plot.png") 1000)))
(check 'save-image-error
       (string? (error-report
		 (lambda () (graphics-operation window 'save-image "check.xyz")))))
;;; A press read back is at the nearest pixel.
(define (pressed? x y button)
  (call-with-values (lambda () (x-graphics/read-button window))
    (lambda (x* y* button*)
      (and (< (abs (- x x*)) .03) (< (abs (- y y*)) .03) (= button button*)))))
(graphics-operation window 'press 5 0 2)
(graphics-operation window 'press 1 1 0)
(check 'read-button (pressed? 5 0 2))
(x-graphics/discard-events window)
(graphics-operation window 'press 10 -1.5 1)
(check 'discard-events (pressed? 10 -1.5 1))
;;; Colours are saved as given: the first pixel of a picture cleared to
;;; COLOUR, read from a BMP file, as (red green blue).
(define (saved-colour colour)
  (let ((device (make-graphics-device 'macos)))
    (graphics-operation device 'set-background-color colour)
    (graphics-clear device)
    (graphics-operation device 'save-image "check-colour.bmp")
    (graphics-close device)
    (let* ((bytes (call-with-port (open-binary-input-file "check-colour.bmp")
		    (lambda (port) (read-bytevector 1000 port))))
	   (offset (+ (bytevector-u8-ref bytes 10)
		      (* 256 (bytevector-u8-ref bytes 11)))))
      (map (lambda (i) (bytevector-u8-ref bytes (+ offset i))) '(2 1 0)))))
(check 'colours (equal? (saved-colour "#FF8040") '(255 128 64)))

(define (little-endian bytes start count)
  (do ((i (- count 1) (- i 1))
       (n 0 (+ (* 256 n) (bytevector-u8-ref bytes (+ start i)))))
      ((< i 0) n)))

;;; A picture saved in the BMP file FILE (32 bits a pixel, the top row
;;; first, as ImageIO writes it): (width height dots-per-inch shade),
;;; where (shade x y) is the grey of the pixel at X, Y, from 0 (black)
;;; to 255.
(define (read-picture file)
  (let* ((bytes (call-with-port (open-binary-input-file file)
		  (lambda (port) (read-bytevector (file-length file) port))))
	 (start (little-endian bytes 10 4))
	 (width (little-endian bytes 18 4)))
    (list width
	  (- (expt 2 32) (little-endian bytes 22 4))
	  (round (* (little-endian bytes 38 4) 254/10000))
	  (lambda (x y)
	    (let ((i (+ start (* 4 (+ x (* y width))))))
	      (quotient (+ (bytevector-u8-ref bytes i)
			   (bytevector-u8-ref bytes (+ i 1))
			   (bytevector-u8-ref bytes (+ i 2)))
			3))))))

(define (shades-are? picture shade pixels)
  (every (lambda (pixel) (= shade ((cadddr picture) (car pixel) (cadr pixel))))
	 pixels))

;;; Lines cover whole pixels, both end points' too, and so do dashes:
;;; a line and a dotted one, in a window whose coordinates are its
;;; points (y down), saved as FILE.
(define save-lines
  '(lambda (file)
     (let ((device (make-graphics-device 'macos 40 20)))
       (graphics-set-coordinate-limits device 0 19 39 0)
       (graphics-draw-line device 2 3 10 3)
       (graphics-bind-line-style device 2
	 (lambda () (graphics-draw-line device 2 8 14 8)))
       (graphics-operation device 'save-image file)
       (graphics-close device))))
((eval save-lines system-global-environment) "check-lines.bmp")
(define lines (read-picture "check-lines.bmp"))
(check 'line-ends
       (and (shades-are? lines 0 '((2 3) (6 3) (10 3)))
	    (shades-are? lines 255 '((1 3) (11 3) (2 2) (2 4)))))
(check 'dotted-line
       (and (shades-are? lines 0 '((2 8) (5 8) (8 8) (14 8)))
	    (shades-are? lines 255 '((3 8) (4 8) (15 8)))))
;;; A curve, to be drawn where it is, not on whole points: the line
;;; through (x, 20 + x/10), drawn as 100 pieces, saved as FILE.
(define save-smooth
  '(lambda (file)
     (let ((device (make-graphics-device 'macos 120 60)))
       (graphics-set-coordinate-limits device 0 59 119 0)
       (do ((x 0 (+ x 1))) ((= x 100))
	 (graphics-draw-line device x (+ 20 (/ x 10.))
			     (+ x 1) (+ 20 (/ (+ x 1) 10.))))
       (graphics-operation device 'save-image file)
       (graphics-close device))))
;;; The lines at 2 pixels a point, as on a Retina screen, and the curve:
;;; drawn by a second Scheme with MITSCHEME_GRAPHICS_SCALE=2 (which only
;;; a hidden window takes), each point 2 by 2 pixels, and saved at 144
;;; dots an inch, to show as large as the window.
(call-with-output-file "check-2x.scm"
  (lambda (port)
    (write `(begin (,save-lines "check-lines-2x.bmp")
		   (,save-smooth "check-smooth-2x.bmp")
		   (exit 0))
	   port)))
(define lines-2x
  (and (= 0 (run-synchronous-subprocess
	     ((make-primitive-procedure 'executable-pathname 0))
	     '("--no-init-file" "--quiet" "--load" "check-2x.scm")
	     'output #f
	     'environment
	     (list->vector
	      (cons "MITSCHEME_GRAPHICS_SCALE=2"
		    (map (lambda (binding)
			   (string-append (car binding) "=" (cdr binding)))
			 (get-environment-variables))))))
       (file-exists? "check-lines-2x.bmp")
       (read-picture "check-lines-2x.bmp")))
(check 'saved-resolution
       (and (equal? (list-head lines 3) '(40 20 72))
	    lines-2x
	    (equal? (list-head lines-2x 3) '(80 40 144))))
(check 'scale-2
       (and lines-2x
	    (shades-are? lines-2x 0 '((4 6) (5 7) (21 6) (21 7)
				      (4 16) (5 17) (10 16) (11 17)))
	    (shades-are? lines-2x 255 '((3 6) (22 6) (4 5) (4 8)
					(6 16) (9 16) (12 16)))))
;;; The smooth line rises from column to column of the picture with no
;;; steps of 2 pixels, as it would if its places were rounded to whole
;;; points (by 0.95 of a pixel, steps of 1.12; now 0.05 and 0.15, as in
;;; the Windows port at 192 dpi).  A column's middle is its rows
;;; weighted by how dark they are.  The line's middle is half a pen (a
;;; pixel) right of and below its place, so the middle of column C,
;;; C + 1/2 across, is at x = (C - 1/2)/2, where the line's middle is
;;; 2 (20 + x/10) + 1 down.
(check 'smooth-at-scale-2
       (and lines-2x
	    (file-exists? "check-smooth-2x.bmp")
	    (let* ((shade (cadddr (read-picture "check-smooth-2x.bmp")))
		   (middle
		    (lambda (c)
		      (let loop ((y 30) (sum 0) (weight 0))
			(if (= y 70)
			    (/ sum weight)
			    (let ((dark (- 255 (shade c y))))
			      (loop (+ y 1) (+ sum (* (+ y .5) dark))
				    (+ weight dark))))))))
	      (every (lambda (c)
		       (and (< (abs (- (middle c) (+ 41 (/ (- c .5) 10)))) .2)
			    (< (abs (- (middle (+ c 1)) (middle c))) .3)))
		     (iota 160 20)))))
;;; Points, and lines along an axis, as axes and grids are, go on whole
;;; pixels, wherever they are: no grays.  (A line along an axis shorter
;;; than half a pixel is a point.)
(define sharp
  (let ((device (make-graphics-device 'macos 40 20)))
    (graphics-set-coordinate-limits device 0 19 39 0)
    (graphics-draw-line device 2 10.5 30 10.5)
    (graphics-draw-line device 35.5 2 35.5 18)
    (graphics-draw-point device 5.3 3.7)
    (graphics-draw-line device 10.2 15 10.4 15)
    (graphics-operation device 'save-image "check-sharp.bmp")
    (graphics-close device)
    (read-picture "check-sharp.bmp")))
(check 'sharp-axes-and-points
       (and (every (lambda (y)
		     (every (lambda (x) (memv ((cadddr sharp) x y) '(0 255)))
			    (iota 40)))
		   (iota 20))
	    (= 0 ((cadddr sharp) 10 15))))
;;;; Drawing modes

;;; The colour (#xRRGGBB) of the pixel at X, Y of DEVICE's picture as it
;;; is now, read from a BMP file.
(define (colours-of device)
  (graphics-operation device 'save-image "check-colours.bmp")
  (let* ((bytes (call-with-port (open-binary-input-file "check-colours.bmp")
		  (lambda (port)
		    (read-bytevector (file-length "check-colours.bmp") port))))
	 (start (little-endian bytes 10 4))
	 (width (little-endian bytes 18 4)))
    (lambda (x y)
      (little-endian bytes (+ start (* 4 (+ x (* y width)))) 3))))

;;; Colour D mixed with R by coverage A (0 to 255), in sRGB values, as
;;; window.m mixes.
(define (mix d r a)
  (let loop ((unit 1) (colour 0))
    (if (> unit #x10000)
	colour
	(let ((dc (remainder (quotient d unit) 256))
	      (rc (remainder (quotient r unit) 256)))
	  (loop (* unit 256)
		(+ colour
		   (* unit (quotient (+ (* dc 255) (* (- rc dc) a) 127) 255))))))))

;;; Whether colour A is within 2 of B in each of red, green and blue.
(define (near? a b)
  (every (lambda (unit)
	   (<= (abs (- (remainder (quotient a unit) 256)
		       (remainder (quotient b unit) 256)))
	       2))
	 '(1 #x100 #x10000)))

;;; A picture whose coordinates are its pixels, y down.
(define small (make-graphics-device 'macos 40 40))
(graphics-set-coordinate-limits small 0 39 39 0)
(define (every-pixel? good?)
  (every (lambda (y) (every (lambda (x) (good? x y)) (iota 40))) (iota 40)))
(define (some-pixel? good?)
  (any (lambda (y) (any (lambda (x) (good? x y)) (iota 40))) (iota 40)))

;;; Anti-aliasing: at 45 degrees, a line a pixel wide covers 0.925 of
;;; each pixel its middle crosses, as Core Graphics reckons, and 0.247
;;; of those beside them, mixed with the picture in sRGB values.  (The
;;; Windows port finds the areas exactly, 0.914 and 0.25: #161616 and
;;; #BFBFBF.)
(graphics-draw-line small 10 10 30 30)
(let ((pixel (colours-of small)))
  (check 'anti-aliasing
	 (and (near? (pixel 20 20) #x131313) (near? (pixel 21 20) #xC0C0C0)
	      (near? (pixel 19 20) #xC0C0C0) (= (pixel 22 20) #xFFFFFF))))

;;; The 16 modes, as X11 has them: a bitwise operation on each channel of
;;; the pen's colour and the pixel's, mixed with the pixel by coverage.
;;; The same pixels as the Windows port's, but for its coverage (#167FB4
;;; and #BF8060 for the line).
(graphics-operation small 'set-background-color "#FF8040")
(graphics-clear small)
(graphics-operation small 'set-foreground-color "#0F0FF0")
(define (in-mode mode thunk)
  (graphics-bind-drawing-mode small mode thunk))
(in-mode 1 (lambda () (graphics-draw-point small 1 1)))	;and
(in-mode 6 (lambda () (graphics-draw-point small 3 1)))	;xor
(in-mode 7 (lambda () (graphics-draw-point small 5 1)))	;or
(in-mode 7 (lambda () (graphics-draw-point small 7 1)))
(in-mode 0 (lambda () (graphics-draw-point small 7 1)))	;erase
(graphics-operation small 'set-foreground-color "white")
(in-mode 2 (lambda () (graphics-draw-point small 9 1)))	;and not
(in-mode 10 (lambda () (graphics-draw-line small 10 10 30 30)))	;not
(let ((pixel (colours-of small)))
  (check 'drawing-modes
	 (and (= (pixel 1 1) #x0F0040) (= (pixel 3 1) #xF08FB0)
	      (= (pixel 5 1) #xFF8FF0) (= (pixel 7 1) #xFF8040)
	      (= (pixel 9 1) #x007FBF)))
  (check 'drawing-mode-coverage
	 (and (near? (pixel 20 20) #x137FB6) (near? (pixel 21 20) #xC0805F)
	      (near? (pixel 19 20) #xC0805F) (= (pixel 22 20) #xFF8040))))
(check 'drawing-mode-range
       (string? (error-report (lambda () (in-mode 16 (lambda () #t))))))

;;; Text is drawn as everything is: in grays, in the drawing mode, and
;;; within the clip.  Black on white, it gives each pixel's coverage
;;; (255 less its gray); then in mode 6 on #FF8040, each pixel under it
;;; is #FF8040 XOR the pen's colour, mixed in by that coverage, and the
;;; others are as they were.  Some pixels are mostly covered, not all:
;;; how fully a stem covers a pixel depends on the system's fonts (at
;;; most 236 of 255 on macOS 27, 255 on macOS 26).
(define (clipped-text background)
  (graphics-operation small 'set-background-color background)
  (graphics-clear small)
  (graphics-set-clip-rectangle small 0 39 9 0)
  (graphics-draw-text small 2 30 "MMMM")
  (graphics-reset-clip-rectangle small)
  (colours-of small))
(graphics-operation small 'set-foreground-color "black")
(define black-text (clipped-text "white"))
(define (text-coverage x y) (- 255 (remainder (black-text x y) 256)))
(graphics-operation small 'set-foreground-color "#0F0FF0")
(define text-in-mode-6 (in-mode 6 (lambda () (clipped-text "#FF8040"))))
(check 'text-drawing-mode
       (and (some-pixel? (lambda (x y) (>= (text-coverage x y) 192)))
	    (some-pixel? (lambda (x y) (< 0 (text-coverage x y) 255)))
	    (every-pixel?
	     (lambda (x y)
	       (let ((c (black-text x y)))
		 (and (= c (* (remainder c 256) #x10101))
		      (or (< x 10) (= c #xFFFFFF))
		      (= (text-in-mode-6 x y)
			 (mix #xFF8040 #xF08FB0 (text-coverage x y)))))))))
(graphics-close small)

;;; A window's size is a whole number of points, exact or not, from 1
;;; to 16384: a window opened or resized is that size, and others are
;;; refused at once.
(define (saved-size device)
  (graphics-operation device 'save-image "check-size.bmp")
  (list-head (read-picture "check-size.bmp") 2))
(check 'window-size
       (guard (e (#t #f))
	 (let* ((device (make-graphics-device 'macos 30. 10))
		(opened (saved-size device))
		(resized
		 (begin (graphics-operation device 'resize-window 20 12.)
			(saved-size device)))
		(refused
		 (and (every (lambda (size)
			       (error-report
				(lambda ()
				  (make-graphics-device 'macos size 10))))
			     '(0 -5 30.5 16385 "30"))
		      (error-report
		       (lambda ()
			 (graphics-operation device 'resize-window 0 10)))))
		(kept (saved-size device)))
	   (graphics-close device)
	   (and (equal? opened '(30 10))
		(equal? resized '(20 12))
		refused
		(equal? kept '(20 12))))))
(graphics-close window)
(check 'closed-window
       (string? (error-report (lambda () (graphics-draw-line window 0 0 1 1)))))

;;; The editors' servers (src/repl/ide.scm) find definitions in the
;;; runtime's and scmutils' sources built into the program, in read-only
;;; copies written to ~/Library/Caches/MIT-Scheme/sources (tests/run.sh
;;; gives this a HOME of its own).
(define (defined-at? name file)
  (let ((found (ide-definitions name)))
    (and (pair? found)
	 (let ((file* (car (car found)))
	       (line (cadr (car found))))
	   (and (string-suffix? (string-append "/Library/Caches/MIT-Scheme/sources/" file)
				file*)
		(= 0 (fix:and (file-modes file*) #o222))
		(let ((text (list-ref (burst-string (ide-source-text file*) #\newline #f)
				      line)))
		  (and (string-prefix? "(define (" text)
		       (string-search-forward (symbol->string name) text 0))))))))
(check 'ide-runtime-source (defined-at? 'list-copy "runtime/list.scm"))
(check 'ide-scmutils-source
       (defined-at? 'Lagrange-equations "scmutils/mechanics/Lagrangian.scm"))

;;; Where code that load read from a file came from (source-location):
;;; (file line column), from 0.
(call-with-output-file "macos-where.scm"
  (lambda (port)
    (write-string ";;; Written by macos.scm\n" port)
    (write-string "(define (where x)\n  (car x))\n" port)
    (write-string "(define (here)\n  (list (call-with-current-continuation\n" port)
    (write-string "\t (lambda (k) (source-location k)))))\n" port)
    (write-string "(define (plus-car x)\n  (+ 1 (car x)))\n" port)))
(load "macos-where")
(check 'source-locations
       (let ((file (->namestring (merge-pathnames "macos-where.scm"))))
	 (and (equal? (source-location where) (list file 1 0))
	      ;; A continuation's: where its first subproblem is.
	      (equal? (here) (list (list file 4 8)))
	      ;; Code not read from a file has none, nor compiled code.
	      (not (source-location (eval (list 'lambda '(x) 'x)
					  system-global-environment)))
	      (not (source-location car)))))
;;; The band's positions, of the build's files, are dropped when it is
;;; restored: source (settings.scm) was loaded from its source.
(check 'source-locations-not-saved
       (and (compound-procedure? source) (not (source-location source))))
;;; Where an error happened, for a script's "FILE:LINE: message": the
;;; line of the innermost code with a location, here the car in
;;; plus-car, though the code that calls it was loaded too.
(define condition-source-position
  (access condition-source-position
	  (->environment '(runtime debugger-utilities))))
(define error-location
  (access error-location (->environment '(runtime command-line))))
(check 'error-locations
       (let ((condition
	      (call-with-current-continuation
		(lambda (k)
		  (with-exception-handler k (lambda () (plus-car 1)))))))
	 (and (equal? (condition-source-position condition)
		      (vector (->namestring (merge-pathnames "macos-where.scm"))
			      7 7))
	      (equal? (error-location condition) "macos-where.scm:8"))))

;;; A newline counts as a line when it is read, peeked at first or not
;;; (the reader peeks at the newline after a name), and unread-char
;;; takes it back.
(call-with-output-file "macos-lines.txt"
  (lambda (port) (write-string "a\nb\n" port)))
(check 'peeked-newline-counts
       (call-with-input-file "macos-lines.txt"
	 (lambda (port)
	   (read-char port)
	   (peek-char port)
	   (read-char port)
	   (let ((after-read (input-port/line port)))
	     (unread-char #\newline port)
	     (let ((after-unread (input-port/line port)))
	       (read-char port)
	       (equal? (list after-read after-unread (input-port/line port))
		       '(1 0 1)))))))

;;; A sleep is as long as asked: 20 ms took 25 (22 to 30) when the real
;;; timer was an ordinary one, which macOS lets fire late.  The median
;;; of five, in whole milliseconds; a bound of 23.
(check 'sleeps-on-time
       (let ((times (map (lambda (i)
			   i
			   (let ((start (real-time-clock)))
			     (sleep-current-thread 20)
			     (- (real-time-clock) start)))
			 (iota 5))))
	 (< (list-ref (sort times <) 2) 23)))

;;; A file-exists? parses and merges the name, then asks the system: 5 us
;;; of processor time here, where it was 24 when each call built its
;;; strings twice and parsed the working directory.  The best of five
;;; rounds of 10000 (the processor clock ticks at 100 Hz), as other work
;;; on the machine slows some; a bound of 15 us a call.
(check 'file-operations-quickly
       (< (apply min
		 (map (lambda (round)
			round
			(let ((start (process-time-clock)))
			  (do ((i 0 (+ i 1)))
			      ((= i 10000))
			    (file-exists? "macos-where.scm"))
			  (- (process-time-clock) start)))
		      (iota 5)))
	  150))

(exit failures)
