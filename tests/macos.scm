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
       (string=? (picture '(* (/ 1 2) (expt phidot 2)))
		 "\n\n1          2\n- (dot phi) \n2           \n\n"))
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
		   "\n\n╭ √(x + y) ╮\n│          │\n│ ┌ ∂₀L ┐  │\n╰ └ −a  ┘  ╯\n\n")))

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
(graphics-close window)
(check 'closed-window
       (string? (error-report (lambda () (graphics-draw-line window 0 0 1 1)))))

(exit failures)
