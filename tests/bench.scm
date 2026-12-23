;;; Timings of book-style scmutils work, in milliseconds of real time,
;;; for tests/bench.sh: mechanics tests/bench.scm, in a scratch folder.

(define (time-it name thunk)
  (gc-flip)
  (let ((start (real-time-clock)))
    (thunk)
    (let ((ms (round (- (real-time-clock) start))))
      (write-string "BENCH ")
      (write-string (string-pad-right name 32))
      (write (exact ms))
      (write-string " ms")
      (newline))))

;; Section 1.6: the double pendulum's equations of motion, derived and
;; simplified from its Lagrangian in generalized coordinates.
(define ((T-pend m1 m2 l1 l2) local)
  (let ((v (velocity local)) (q (coordinate local)))
    (let ((th1 (ref q 0)) (th2 (ref q 1)) (w1 (ref v 0)) (w2 (ref v 1)))
      (+ (* 1/2 m1 (square (* l1 w1)))
         (* 1/2 m2 (+ (square (* l1 w1)) (square (* l2 w2))
                      (* 2 l1 l2 w1 w2 (cos (- th1 th2)))))))))
(define ((V-pend m1 m2 l1 l2 g) local)
  (let ((q (coordinate local)))
    (let ((th1 (ref q 0)) (th2 (ref q 1)))
      (- (+ (* m1 g l1 (cos th1))
            (* m2 g (+ (* l1 (cos th1)) (* l2 (cos th2)))))))))
(define (L-pend m1 m2 l1 l2 g)
  (- (T-pend m1 m2 l1 l2) (V-pend m1 m2 l1 l2 g)))

(define (sym name i) (string->symbol (string-append name (number->string i))))
(time-it "double pendulum, 5 derivations"
  (lambda ()
    (do ((i 0 (+ i 1))) ((= i 5))
      (let ((L (L-pend (sym "m" i) (sym "n" i) (sym "l" i) (sym "k" i) 'g)))
        (simplify (((Lagrange-equations L)
                    (up (literal-function 'theta1) (literal-function 'theta2)))
                   't))
        (simplify ((Lagrangian->Hamiltonian L)
                   (up 't (up 'theta1 'theta2) (down 'p1 'p2))))))))

;; Section 1.7: integrating the driven pendulum numerically.
(define ((L-harmonic m k) local)
  (- (* 1/2 m (square (velocity local)))
     (* 1/2 k (square (coordinate local)))))
(time-it "integrate oscillator to t=2000"
  (lambda ()
    ((evolve (lambda args (Lagrangian->state-derivative (L-harmonic 1. 1.))))
     (up 0. 1. 0.) (lambda (state) unspecific) .1 2000. 1e-12)))

(time-it "definite-integral x200"
  (lambda ()
    (do ((i 0 (+ i 1))) ((= i 200))
      (definite-integral (lambda (x) (exp (- (* x x)))) 0. 3. 1e-12))))

(define win (frame -1 1 -1 1))
(time-it "plot 20000 points + save"
  (lambda ()
    (do ((i 0 (+ i 1))) ((= i 20000))
      (let ((t (* i .001)))
        (plot-point win (sin (* 3 t)) (cos (* 5 t)))))
    (graphics-operation win 'save-image "bench-plot.png")))
(graphics-close win)
