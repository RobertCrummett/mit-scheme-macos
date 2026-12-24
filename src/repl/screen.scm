;;;; The session: what the console was given, and in which styles
;;;
;;; Loaded with line-edit.scm, into the same environment.
;;;
;;; Text on the console has a style: a name, such as procedure or note.
;;; How a style looks (styles.scm) is a setting, and can change at any
;;; prompt.  So the session is recorded, as text and the names of its
;;; styles, and what the terminal shows is only a view of the record: when
;;; the styles change, repaint! shows it again in the new ones.  Colours
;;; are never recorded, except those that a program's own output has.
;;;
;;; It does so in one of two ways:
;;;
;;; - In place.  While all of the session is on the screen, each of its
;;;   rows is written again where it is.  A terminal cannot be read back,
;;;   so where the rows are is worked out: the record says how its text
;;;   wraps at the window's width, and the terminal says where its cursor
;;;   is (it answers ESC [ 6 n), when the session starts and now.  If the
;;;   cursor is now where it would be had nothing scrolled, every row of the
;;;   session is on the screen where the record puts it.
;;;
;;; - By replaying the session.  No program can change the lines that have
;;;   scrolled off the top, nor know where rows are once the window has
;;;   been resized (the terminal wraps them anew).  A program can only
;;;   erase it all, and write it again.  That erases also what the terminal
;;;   kept from before Scheme started; so it is done only when the first
;;;   way cannot show all of the session, and never if the setting
;;;   scrollback is #f.  Then only the rows at the bottom of the screen
;;;   whose place is sure are written again.

(declare (usual-integrations))

;;;; Styles in force

(define style-codes '())		;((style-name . escape-sequence) ...)
(define styles-changed? #f)		;since the last repaint!

(define (set-styles! codes)
  (if (not (equal? codes style-codes))
      (begin
	(set! style-codes codes)
	(set! styles-changed? #t))))

(define (style-code name)		;#f: NAME shows as plain text
  (let ((entry (assq name style-codes)))
    (cond (entry (cdr entry))
	  ;; A procedure's name where it is defined (names.scm).
	  ((eq? name 'defined-procedure)
	   (or (style-code 'definition) (style-code 'procedure)))
	  (else #f))))

;; What to write to change to the style NAME (#f: plain) from any other.
(define (style-escape name)
  (or (and name (style-code name)) sgr-reset))

;;;; Writing

(define port-previous
  (environment-lookup (->environment '(runtime port)) 'textual-port-previous))
(define set-port-previous!
  (environment-lookup (->environment '(runtime port)) 'set-textual-port-previous!))

(define current-style #f)		;of what is being written
(define current-escape sgr-reset)	;as the terminal was last told

;; NAME's style from here on; #f: plain.
(define (write-style port name)
  (set! current-style name)
  (record-style! name)
  (let ((escape (style-escape name)))
    (if (not (string=? escape current-escape))
	(begin
	  (set! current-escape escape)
	  (write-unrecorded escape port)))))

;; In case something was cut short, or changed the colours itself.
(define (reset-style!)
  (set! current-style #f)
  (set! current-escape sgr-reset)
  (record-style! #f))

;; Do THUNK in NAME's style; then the style before it comes back.
(define (with-style port name thunk)
  (let ((outer current-style))
    (dynamic-wind (lambda () (write-style port name))
		  thunk
		  (lambda () (write-style port outer)))))

;; Write STRING, which moves the cursor, sets colours, or is recorded in
;; another way.  It does not count as text: fresh-line still sees the
;; character before it.
(define (write-unrecorded string port)
  (let ((previous (port-previous port)))
    (fluid-let ((recording? #f))
      (write-string string port))
    (set-port-previous! port previous)))

;;;; The record

;;; The characters written, RECORD-END of them, in RECORD, and where the
;;; style changed, newest first: ((index . name) ...).  It grows as needed,
;;; and when it has RECORD-LIMIT characters drops the oldest half: more
;;; lines than terminals keep.

(define record-limit 1048576)
(define record #f)			;#f: nothing is recorded
(define record-end 0)
(define record-styles '())
(define record-clears '())		;where the screen was cleared, newest first
(define recording? #t)

;; Where the text starts whose rows are where they were written: after the
;; screen was last cleared, or the window resized.
(define placed-from 0)

;; Whether the record is of all since Scheme started.
(define whole-session? #f)

;; The record's index ANCHOR, where a row starts, is on the screen's row
;; ANCHOR-ROW (from 1), unless the screen has scrolled since; #f if that
;; is not known.
(define anchor #f)
(define anchor-row #f)

;; The rows of the input being edited, which is drawn again at every key;
;; they go into the record when it is left.  Each is a list of
;; (style-name . string).
(define drawn-rows '())

;; WHOLE?: Scheme is starting.
(define (start-record! port whole?)
  (set! record (make-string 65536 #\space))
  (set! record-end 0)
  (set! record-styles (list (cons 0 current-style)))
  (set! record-clears '())
  (set! drawn-rows '())
  (set! placed-from 0)
  (set! recorded-size (window-size port))
  (set! resized? #f)
  (set! whole-session? whole?)
  (let ((position (cursor-position port)))
    (set-anchor! 0 (and position (= (cdr position) 1) (car position)))))

(define (set-anchor! index row)
  (set! anchor (and row index))
  (set! anchor-row (and index row)))

(define (stop-record!)
  (set! record #f)
  (set! drawn-rows '()))

(define recorded-size #f)
(define resized? #f)			;by SIGWINCH, since the size was checked

(add-event-receiver! event:console-resize (lambda () (set! resized? #t)))

(define (window-size port)
  (cons (output-port/x-size port) (output-port/y-size port)))

(define (check-size! port)
  (let ((size (window-size port)))
    (if (or resized? (not (equal? size recorded-size)))
	(begin
	  (set! resized? #f)
	  (set! recorded-size size)
	  (record-drawn-rows!)
	  (set! placed-from record-end)
	  (set-anchor! #f #f)))))

;; Clear the screen, as the terminal's description says (ESC [ H ESC [ 2 J).
(define (clear-screen! port)
  (flush-output port)
  (fluid-let ((recording? #f))
    (write-string ((make-primitive-procedure 'tty-command-clear 0)) port)
    (flush-output port))
  (set! drawn-rows '())
  (set! record-clears (cons record-end record-clears))
  (set! placed-from record-end)
  (set-anchor! record-end 1))

;; The operations that write as those of the port type TYPE do, and record
;; it, for a type made from TYPE.
(define (recording-operations type)
  (define (operation name) (textual-port-type-operation type name))
  (let ((write-char (operation 'write-char))
	(write-substring (operation 'write-substring)))
    `((write-char
       ,(lambda (port char)
	  (let ((n (write-char port char)))
	    (if (and recording? record)
		(record-char! char))
	    n)))
      (write-substring
       ,(lambda (port string start end)
	  (let ((n (write-substring port string start end)))
	    (if (and recording? record n)
		(record-substring! string start (+ start n)))
	    n)))
      (flush-output ,(operation 'flush-output))
      (discretionary-flush-output ,(operation 'discretionary-flush-output)))))

;; Likewise for reading: what is typed when a program reads the console is
;; echoed by the terminal, a line at a time.
(define (echo-recording-operations type)
  (define (operation name) (textual-port-type-operation type name))
  (let ((read-char (operation 'read-char))
	(read-substring (operation 'read-substring))
	(unread-char (operation 'unread-char))
	(unread? #f))			;the next character was read before
    (define (echoed? port)
      (and recording? record (eq? 'cooked (input-port-terminal-mode port))))
    `((char-ready? ,(operation 'char-ready?))
      (peek-char ,(operation 'peek-char))
      (read-char
       ,(lambda (port)
	  (let ((char (read-char port)))
	    (if (and (char? char) (not unread?) (echoed? port))
		(record-char! char))
	    (set! unread? #f)
	    char)))
      (read-substring
       ,(lambda (port string start end)
	  (let ((n (read-substring port string start end)))
	    (if (and n (> n 0) (echoed? port))
		(let ((start (if unread? (+ start 1) start))
		      (end (+ start n)))
		  (if (< start end)
		      (record-substring! string start end))))
	    (set! unread? #f)
	    n)))
      (unread-char
       ,(lambda (port char)
	  (unread-char port char)
	  (set! unread? #t))))))

(define (record-char! char)
  (record-drawn-rows!)
  (make-room! 1)
  (string-set! record record-end char)
  (set! record-end (+ record-end 1)))

(define (record-substring! string start end)
  (record-drawn-rows!)
  (append-to-record! string start end))

(define (append-to-record! string start end)
  (let* ((start (max start (- end (quotient record-limit 2))))
	 (n (- end start)))
    (make-room! n)
    (string-copy! record record-end string start end)
    (set! record-end (+ record-end n))))

(define (record-style! name)
  (if record
      (begin
	(record-drawn-rows!)
	(mark-style! name))))

(define (mark-style! name)
  (if (not (eq? name (cdar record-styles)))
      (set! record-styles (cons (cons record-end name) record-styles))))

(define (make-room! n)
  (let ((size (string-length record)))
    (if (> (+ record-end n) size)
	(if (< size record-limit)
	    (let ((larger (make-string (* 2 size) #\space)))
	      (string-copy! larger 0 record 0 record-end)
	      (set! record larger)
	      (make-room! n))
	    (drop-from-record! (- record-end (quotient (- size n) 2)))))))

(define (drop-from-record! dropped)
  (let ((kept (substring record dropped record-end)))
    (string-copy! record 0 kept)
    (set! record-end (string-length kept))
    (set! placed-from (max 0 (- placed-from dropped)))
    (if (and anchor (>= anchor dropped))
	(set-anchor! (- anchor dropped) anchor-row)
	(set-anchor! #f #f))
    (set! record-clears
	  (filter (lambda (index) (> index 0))
		  (map (lambda (index) (- index dropped)) record-clears)))
    (set! record-styles
	  (let loop ((styles record-styles) (newer '()))
	    (let ((index (- (caar styles) dropped))
		  (name (cdar styles)))
	      (if (> index 0)
		  (loop (cdr styles) (cons (cons index name) newer))
		  (append (reverse newer) (list (cons 0 name)))))))))

(define (record-drawn-rows!)
  (if (pair? drawn-rows)
      (let ((rows drawn-rows)
	    (outer (cdar record-styles)))
	(set! drawn-rows '())
	(if record
	    (begin
	      (for-each
	       (lambda (row)
		 (for-each (lambda (run)
			     (mark-style! (car run))
			     (append-to-record! (cdr run) 0 (string-length (cdr run))))
			   row)
		 (append-to-record! "\n" 0 1))
	       rows)
	      (mark-style! outer))))))

;;;; Rows

;;; A row of the screen as the record has it: whether its place and width
;;; are sure (all its characters take one column, and none moves the
;;; cursor); the text, with its escape sequences; how many columns it
;;; takes; and whether it goes on from the row above, because that was
;;; full.

(define-structure row sure? text columns continued?)

;; The recorded rows on a screen WIDTH columns wide, the last first, from
;; the character START on, which begins a row.
(define (recorded-rows width start)
  (let ((styles (list->vector (reverse record-styles)))
	(rows '())
	(pieces '())			;its text, last first
	(column 0)
	(continued? #f)
	(sure? #t)
	(name #f)			;the style's name, and
	(own "")			;colours the program chose itself
	(escape sgr-reset)		;for the two
	(escape-due? #t))		;it is not yet in PIECES
    (define (set-style! new-name new-own)
      (set! name new-name)
      (set! own new-own)
      (set! escape (string-append (style-escape name) own))
      (set! escape-due? #t))
    (define (end-row! full?)
      (set! rows
	    (cons (make-row sure? (apply string-append (reverse pieces))
			    column continued?)
		  rows))
      (set! pieces '())
      (set! column 0)
      (set! escape-due? #t)
      (set! continued? full?)
      (set! sure? #t))
    (define (put! char)
      (let ((columns (if (combining? char) 0 1)))
	(if (> (+ column columns) width)
	    (end-row! #t))
	(if (not (one-column? char))
	    (set! sure? #f))
	(if escape-due?
	    (begin
	      (set! escape-due? #f)
	      (set! pieces (cons escape pieces))))
	(set! pieces (cons (string char) pieces))
	(set! column (+ column columns))))
    (define (own-colours! parameters)
      (if (member parameters '("" "0"))
	  (set-style! #f "")
	  (set-style! name
		      (string-append own (string #\escape) "[" parameters "m"))))
    (let loop ((i start) (s 0))
      (cond ((and (< s (vector-length styles))
		  (<= (car (vector-ref styles s)) i))
	     (set-style! (cdr (vector-ref styles s)) "")
	     (loop i (+ s 1)))
	    ((< i record-end)
	     (let ((char (string-ref record i)))
	       (cond ((char=? char #\newline) (end-row! #f))
		     ((char=? char #\tab)
		      (let ((n (- 8 (modulo column 8))))
			(if (> (+ column n) width) (set! sure? #f))
			(do ((n n (- n 1)))
			    ((= n 0))
			  (put! #\space))))
		     ((char=? char #\escape)
		      (let ((end (control-sequence-end i)))
			;; Colours are kept; anything else moves the cursor.
			(if (and end (char=? (string-ref record end) #\m))
			    (own-colours! (substring record (+ i 2) end))
			    (set! sure? #f))
			(if end (set! i end))))
		     ((char=? char #\alarm) #f)
		     ((and (char=? char #\return)
			   (< (+ i 1) record-end)
			   (char=? (string-ref record (+ i 1)) #\newline))
		      #f)
		     ((char<? char #\space) (set! sure? #f))
		     (else (put! char)))
	       (loop (+ i 1) s)))))
    (end-row! #f)
    rows))

;; The index of the last character of the control sequence (ESC [ ...) at
;; START in the record, or #f if there is none.
(define (control-sequence-end start)
  (and (< (+ start 1) record-end)
       (char=? (string-ref record (+ start 1)) #\[)
       (let loop ((i (+ start 2)))
	 (and (< i record-end)
	      (let ((char (string-ref record i)))
		(cond ((char<=? #\@ char #\~) i)
		      ((char<=? #\space char #\?) (loop (+ i 1)))
		      (else #f)))))))

;; Whether CHAR surely takes one column, if any: others, such as Chinese
;; and emoji, may take two, and a row of them could spill onto the next.
(define (one-column? char)
  (let ((code (char->integer char)))
    (or (< code #x1100)
	(<= #x2010 code #x2319)		;punctuation, arrows, mathematics
	(<= #x2500 code #x25FC)		;lines and boxes
	(<= #x27C0 code #x2AFF))))	;more mathematics

(define (combining? char)
  (and (>= (char->integer char) #x300)
       (memq (char-general-category char) '(mark:nonspacing mark:enclosing))
       #t))

;; The index of the first row that starts at or after INDEX, or the end.
(define (row-start-from index)
  (if (or (<= index 0) (>= index record-end))
      (max 0 (min index record-end))
      (let ((newline (string-search-forward "\n" record (- index 1))))
	(if (and newline (< newline record-end))
	    (+ newline 1)
	    record-end))))

;;;; Where the cursor is

;;; A terminal answers ESC [ 6 n with ESC [ row ; column R.  Keys typed
;;; meanwhile come before the answer: they are kept for the line editor,
;;; which reads with key-char.

(define typed-ahead '())		;characters, first first

(define (key-ready? port)
  (or (pair? typed-ahead) (char-ready? port)))

(define (key-char port)
  (if (pair? typed-ahead)
      (let ((char (car typed-ahead)))
	(set! typed-ahead (cdr typed-ahead))
	char)
      (read-char port)))

(define (peek-key-char port)
  (if (pair? typed-ahead) (car typed-ahead) (peek-char port)))

;; The cursor's (row . column), from 1, or #f if the terminal does not say
;; within half a second.
(define (cursor-position port)
  (flush-output port)
  (with-input-port-terminal-mode port 'raw
    (lambda ()
      (with-line-ending port 'newline
	(lambda ()
	  (write-unrecorded (string #\escape #\[ #\6 #\n) port)
	  (flush-output port)
	  (let ((deadline (+ (real-time-clock) 500)))
	    (let loop ((chars '()))	;of the answer so far, last first
	      (let ((char (answer-char port deadline)))
		(if (not char)
		    (begin (keep-typed! (reverse chars)) #f)
		    (let ((chars (cons char chars)))
		      (case (answer-part (reverse chars))
			((whole) (answer-position (reverse chars)))
			((part) (loop chars))
			(else
			 ;; Typed: all of it, but an ESC that may begin the answer.
			 (if (char=? char #\escape)
			     (begin (keep-typed! (reverse (cdr chars)))
				    (loop (list char)))
			     (begin (keep-typed! (reverse chars))
				    (loop '())))))))))))))))

(define (keep-typed! chars)
  (set! typed-ahead (append typed-ahead chars)))

(define (answer-char port deadline)
  (let loop ()
    (cond ((char-ready? port)
	   (let ((char (read-char port)))
	     (and (char? char) char)))
	  ((< (real-time-clock) deadline)
	   (sleep-current-thread 2)
	   (loop))
	  (else #f))))

;; Whether CHARS are all of an answer, ESC [ digits ; digits R, or the
;; start of one, or neither (#f).
(define (answer-part chars)
  (let loop ((chars chars) (state 'escape))
    (if (null? chars)
	'part
	(let ((char (car chars)))
	  (case state
	    ((escape) (and (char=? char #\escape) (loop (cdr chars) 'bracket)))
	    ((bracket) (and (char=? char #\[) (loop (cdr chars) 'row)))
	    ((row row-digits)
	     (cond ((char-numeric? char) (loop (cdr chars) 'row-digits))
		   ((and (eq? state 'row-digits) (char=? char #\;))
		    (loop (cdr chars) 'column))
		   (else #f)))
	    ((column column-digits)
	     (cond ((char-numeric? char) (loop (cdr chars) 'column-digits))
		   ((and (eq? state 'column-digits) (char=? char #\R))
		    (and (null? (cdr chars)) 'whole))
		   (else #f)))
	    (else #f))))))

(define (answer-position chars)
  (let* ((text (list->string chars))
	 (semicolon (string-search-forward ";" text 0)))
    (cons (string->number (substring text 2 semicolon))
	  (string->number (substring text (+ semicolon 1)
				     (- (string-length text) 1))))))

;;;; Repainting

;; If the styles have changed, show the session in the new ones.  The
;; cursor must not be in the input being edited.
(define (repaint! port)
  (if record
      (begin
	(check-size! port)
	(if styles-changed?
	    (begin
	      (set! styles-changed? #f)
	      (record-drawn-rows!)
	      (flush-output port)
	      ;; An error must not keep the prompt from coming.
	      (call-with-current-continuation
	       (lambda (k)
		 (bind-condition-handler (list condition-type:error)
		     (lambda (condition)
		       (trace "repaint" (condition/report-string condition))
		       (k #f))
		   (lambda ()
		     (let ((position (cursor-position port)))
		       (trace "repaint" position anchor anchor-row placed-from)
		       (cond ((repaint-whole! port position)
			      (trace "repaint" "in place"))
			     ((and scrollback? whole-session?)
			      (trace "repaint" "replay")
			      (replay! port))
			     (else
			      (trace "repaint" "bottom")
			      (repaint-bottom! port position)))))))))))))

;; If all of the session is on the screen, write its rows again where they
;; are, and return #t.
(define (repaint-whole! port position)
  (and position
       (eqv? anchor 0)
       (= placed-from 0)
       (let ((rows (recorded-rows (output-port/x-size port) 0)))
	 (and (every row-sure? rows)
	      (= (+ anchor-row (length rows) -1) (car position))
	      (= (row-columns (car rows)) (- (cdr position) 1))
	      (begin
		(paint! port rows (car position) (cdr position)
			(length rows))
		#t)))))

;; Write again the rows at the bottom of the screen whose place is sure:
;; those up from the cursor, since the screen was cleared or the window
;; resized, as far as the first whose width is not sure.
(define (repaint-bottom! port position)
  (if position
      (let* ((width (output-port/x-size port))
	     (height (output-port/y-size port))
	     (start (max placed-from
			 (row-start-from
			  (- record-end (* 4 (+ width 1) (+ height 1))))))
	     (rows (recorded-rows width start))
	     (n (length rows))
	     (row (car position)))
	(if (= (row-columns (car rows)) (- (cdr position) 1))
	    (let ((count
		   (if (and anchor (>= anchor start))
		       (let ((below (length (recorded-rows width anchor))))
			 (cond ((= (+ anchor-row below -1) row) below) ;not scrolled
			       ((> (+ anchor-row below -1) row) (min n row))
			       ;; Fewer rows than the screen shows: something
			       ;; that was not recorded is there.
			       (else 0)))
		       (min n row))))
	      (paint! port rows row (cdr position)
		      (let loop ((k 0))
			(if (and (< k count) (row-sure? (list-ref rows k)))
			    (loop (+ k 1))
			    k))))))))

;; Write the first COUNT of ROWS (the last first) again, the first on the
;; screen's row ROW, where the cursor is, at COLUMN.
(define (paint! port rows row column count)
  (if (> count 0)
      (begin
	(write-unrecorded
	 (painting (let loop ((rows rows) (k 0) (found '()))
		     (if (< k count)
			 (loop (cdr rows) (+ k 1)
			       (cons (cons (- row 1 k) (car rows)) found))
			 found))
		   (- row 1)
		   (- column 1))
	 port)
	(flush-output port))))

;; Erase the screen and the scrollback, and write the session again.
(define (replay! port)
  (define (escape . parts)
    (apply string-append (string #\escape) "[" parts))
  (let ((clears (reverse record-clears)))
    (write-unrecorded (string-append (escape "?25l") sgr-reset (escape "H")
				     (escape "2J") (escape "3J"))
		      port)
    (let loop ((start 0) (clears clears))
      (write-unrecorded
       (recorded-text start (if (pair? clears) (car clears) record-end))
       port)
      (flush-output port)
      (if (pair? clears)
	  (begin
	    (write-unrecorded ((make-primitive-procedure 'tty-command-clear 0))
			      port)
	    (flush-output port)
	    (loop (car clears) (cdr clears)))))
    (write-unrecorded (string-append sgr-reset (escape "?25h")) port)
    (flush-output port)
    (set! placed-from (if (pair? record-clears) (car record-clears) 0))
    (set-anchor! placed-from 1)
    (set! recorded-size (window-size port))
    (set! resized? #f)))

;; The recorded text from START to END, in the styles in force.
(define (recorded-text start end)
  (let loop ((styles record-styles) (end end) (pieces '()))
    ;; The newest first.
    (let ((from (max start (caar styles))))
      (let ((pieces
	     (if (< from end)
		 (cons* (style-escape (cdar styles))
			(without-bells (substring record from end))
			pieces)
		 pieces)))
	(if (<= (caar styles) start)
	    (apply string-append pieces)
	    (loop (cdr styles) (min from end) pieces))))))

(define (without-bells string)
  (if (string-find-next-char string #\alarm)
      (list->string (remove (lambda (char) (char=? char #\alarm))
			    (string->list string)))
      string))

;; What to write to paint FOUND, a list of (screen-row . row) from the
;; top, with the cursor in the screen's row BOTTOM and at COLUMN (from 0),
;; where it goes back.  Only moves from where the cursor is, up and down,
;; are used: every terminal has them.  A row that goes on from the one
;; above is written straight after it, so that the terminal still knows
;; the two for one line (when copying, say).
(define (painting found bottom column)
  (define (move count direction)
    (if (> count 0)
	(string-append (string #\escape) "[" (number->string count) direction)
	""))
  (let loop ((found found) (at bottom) (above #f) (pieces '()))
    (if (pair? found)
	(let ((index (caar found))
	      (row (cdar found)))
	  (loop (cdr found)
		index
		row
		(cons* (row-text row)
		       (if (and above (row-continued? row) (= index (+ at 1)))
			   ""
			   (string-append "\r"
					  (move (- at index) "A")
					  (move (- index at) "B")))
		       pieces)))
	(apply string-append
	       (reverse (cons* (move column "C")
			       (move (- bottom at) "B")
			       "\r"
			       sgr-reset
			       pieces))))))
