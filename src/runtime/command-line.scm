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

;;;; Command-line processing
;;; package: (runtime command-line)

(declare (usual-integrations))

(add-boot-deps! '(runtime dynamic))

(define (scheme-program-name)
  ((ucode-primitive scheme-program-name 0)))

(define (command-line)
  (vector->list ((ucode-primitive get-command-line 0))))

(define-deferred param:load-init-file?
  (make-settable-parameter #t))

(define *command-line-arguments*)

(define (command-line-arguments)
  *command-line-arguments*)

(define (process-command-line)
  (let ((after-parsing-actions '()))

    (define (process-keyword command-line unused)
      (if (pair? command-line)
	  (let ((keyword (car command-line)))
	    (if (option-keyword? keyword)
		(let ((parser (find-keyword-parser keyword)))
		  (if parser
		      (receive (next tail-action) (parser command-line)
			(if tail-action
			    (set! after-parsing-actions
				  (cons tail-action after-parsing-actions)))
			(process-keyword next unused))
		      (find-next-keyword command-line unused)))
		(begin
		  (set! *command-line-arguments*
			(append! *command-line-arguments* (cdr command-line)))
		  (set! after-parsing-actions
			(cons (lambda () (run-script keyword))
			      after-parsing-actions))
		  (done unused))))
	  (done unused)))

    (define (find-next-keyword command-line unused)
      (let ((unused (cons (car command-line) unused))
	    (command-line (cdr command-line)))
	(if (pair? command-line)
	    (if (option-keyword? (car command-line))
		(process-keyword command-line unused)
		(find-next-keyword command-line unused))
	    (done unused))))

    (define (done unused)
      (if (pair? unused)
	  (warn "Unhandled command line options:" (reverse unused))))

    (set! *command-line-arguments* '())
    (set! debug-errors? #f)
    (let ((unused (or ((ucode-primitive get-unused-command-line 0)) '#())))
      (parameterize ((param:load-init-file? #t))
	(process-keyword (vector->list unused) '())
	;; Batch mode, with input that is not a terminal: an error ends
	;; Scheme, as in a script.
	(set! batch-error-handler
	      (and (nearest-cmdl/batch-mode?)
		   (not (let ((channel (input-port-channel (console-i/o-port))))
			  (and channel (channel-type=terminal? channel))))
		   error-exit-unless-debugging))
	(set! batch-abort-handler (and batch-error-handler abort-exit))
	(for-each (lambda (act) (act))
		  (reverse after-parsing-actions))
	(if (and (param:load-init-file?)
		 (not (nearest-cmdl/batch-mode?)))
	    (load-init-file))))))
(add-event-receiver! event:after-restart process-command-line)

;; A band keeps the handlers of the session that saved it, and starts
;; with an abort (runtime/savres.scm), before process-command-line.
(add-event-receiver! event:after-restore
  (lambda ()
    (set! batch-error-handler #f)
    (set! batch-abort-handler #f)))

;;; A script: the first argument that is neither an option nor an
;;; argument of one.  It is loaded in batch mode (the microcode saw it
;;; too, in microcode/option.c), with the arguments after it as
;;; (command-line-arguments), and then Scheme exits.  An error that the
;;; script does not handle ends it, with the error's message on standard
;;; error and the exit code 14, as for an error in batch mode.  With
;;; --debug, the error REPL starts instead.
(define (run-script filename)
  (run-in-nearest-repl
   (lambda (repl)
     ;; The script runs in the REPL, which an abort would start again,
     ;; reading the console.
     (set! batch-abort-handler abort-exit)
     (parameterize ((param:standard-error-hook error-exit-unless-debugging)
		    (param:suppress-loading-message? #t))
       (load filename (repl/environment repl)))
     (exit 0))))

(define debug-errors? #f)		;--debug

;; The options' actions run after all are parsed, in order: --debug may
;; come after the script's error hook is set.
(define (error-exit-unless-debugging condition)
  (if (not debug-errors?)
      (error-exit condition)))

;;; "FILE:LINE: " and the error's report, on standard error, and the exit
;;; code 14.  FILE:LINE is where the error happened (error-location);
;;; with no file, the report is MIT's ";report".  error-hint adds a hint,
;;; as "did you mean for?" for an unbound variable.  Also
;;; batch-error-handler (runtime/error.scm) in batch mode with input that
;;; is not a terminal.
(define (error-exit condition)
  (let ((port (console-error-port))
	(where (guarded (lambda () (error-location condition)) #f))
	(hint (error-hint condition)))
    (fresh-line (console-i/o-port))
    (flush-output (console-i/o-port))
    (if where
	(begin
	  (write-string where port)
	  (write-string ": " port))
	(write-string ";" port))
    ;; A form of the file being loaded is not closed: its own report
    ;; names the port, not where the form starts.  (An EOF in another
    ;; port that the file reads keeps its report.)
    (if (and where
	     (reading-form?)
	     (string=? "premature-eof"
			(condition-type/name (condition/type condition))))
	(write-string "Premature EOF: the form that starts here is not closed"
		      port)
	(write-condition-report condition port))
    (if hint
	(begin
	  (write-string "; " port)
	  (write-string hint port)))
    (newline port)
    (exit 14)))

;;; "did you mean a or b?", or #f
(define (error-hint condition)
  (let ((names (condition-suggestions condition)))
    (and (pair? names)
	 (string-append "did you mean " (names-phrase names) "?"))))

;;; An abort, as "Aborting!: maximum recursion depth exceeded", in a
;;; script or in batch mode (batch-abort-handler in runtime/rep.scm):
;;; called where it happened, this notes where, and returns the message
;;; that the REPL prints once the stack is unwound: "FILE:LINE: " and the
;;; abort's message, on standard error, and the exit code 14.
(define (abort-exit message)
  (and (not debug-errors?)
       (let ((form (let ((form (param:loading-form)))
		     (and form (list (car form) (cadr form))))))
	 (lambda (cmdl)
	   (let ((port (console-error-port))
		 (where (and form (guarded (lambda () (form-location form)) #f))))
	     (fresh-line (console-i/o-port))
	     (flush-output (console-i/o-port))
	     (if (string? message)
		 (begin
		   (write-string (if where (string-append where ": ") ";") port)
		   (write-string message port)
		   (newline port))
		 (begin
		   (message cmdl)		;a cmdl message: "Aborting!: out of memory"
		   (fresh-line (console-i/o-port))))
	     (exit 14))))))

(define (guarded thunk default)		;THUNK's value, or DEFAULT on an error
  (call-with-current-continuation
    (lambda (k)
      (with-exception-handler (lambda (condition) condition (k default))
	thunk))))

;;; "FILE:LINE" for CONDITION: the line of the innermost code that has a
;;; location (dbgutl.scm), so in a procedure that a file defines, in the
;;; file being loaded (named as given) or another, relative to the
;;; working directory; or else where the top-level form being read or
;;; evaluated starts, in the innermost file being loaded; or #f.
(define (error-location condition)
  (let ((form (param:loading-form))
	(position (condition-source-position condition)))
    (cond (position
	   (string-append
	    (enough-namestring
	     (if (and form
		      (equal? (vector-ref position 0)
			      (->namestring (pathname-simplify (car form)))))
		 (car form)
		 (vector-ref position 0)))
	    ":"
	    (number->string (+ (vector-ref position 1) 1))))
	  (form (form-location form))
	  (else #f))))

(define (reading-form?)			;load is reading a form, not evaluating it
  (let ((form (param:loading-form)))
    (and form (caddr form))))

(define (form-location form)		;"FILE:LINE" of (PATHNAME N ...), or #f
  (let ((line (form-line (file-text (car form)) (cadr form))))
    (and line
	 (string-append (enough-namestring (car form))
			":"
			(number->string line)))))

(define (file-text pathname)
  (call-with-input-file pathname
    (lambda (port)
      (let ((builder (string-builder)))
	(let loop ()
	  (let ((char (read-char port)))
	    (if (eof-object? char)
		(builder)
		(begin
		  (builder char)
		  (loop)))))))))

;; The line (from 1) where the top-level form number N (from 0) of TEXT
;; starts, past the comments before it, as the reader finds it: read
;; again, from a string.  The form itself may not read, as when it is not
;; closed.  #f if unknown.
(define (form-line text n)
  (let ((port (open-input-string text)))
    (do ((i 0 (+ i 1)))
	((not (< i n)))
      (read port))
    (guarded (lambda () (read port)) #f)
    (let ((line (datum-line port)))
      (and line (+ line 1)))))

(define (find-keyword-parser keyword)
  (let ((entry (assoc (strip-leading-hyphens keyword) *command-line-parsers*)))
    (and entry
	 (cddr entry))))

(define (option-keyword? argument)
  (and (fix:> (string-length argument) 1)
       (char=? #\- (string-ref argument 0))))

(define (load-init-file)
  (let ((pathname (init-file-pathname)))
    (if pathname
	(load pathname user-initial-environment)))
  unspecific)

(define *command-line-parsers* '())

(define (set-command-line-parser! keyword proc #!optional description)
  (guarantee string? keyword 'set-command-line-parser!)
  (let ((keyword (strip-leading-hyphens keyword))
	(desc (if (default-object? description)
		  ""
		  (begin
		    (guarantee string? description
			       'set-command-line-parser!)
		    description))))

    (let ((place (assoc keyword *command-line-parsers*)))
      (if place
	  (begin
	    (set-car! (cdr place) desc)
	    (set-cdr! (cdr place) proc))
	  (begin
	    (set! *command-line-parsers*
		  (cons (cons* keyword desc proc)
			*command-line-parsers*))
	    unspecific)))))

(define (strip-leading-hyphens keyword)
  (let ((end (string-length keyword)))
    (let loop ((start 0))
      (cond ((and (fix:< start end)
		  (char=? #\- (string-ref keyword start)))
	     (loop (fix:+ start 1)))
	    ((fix:= start 0)
	     keyword)
	    (else
	     (string-slice keyword start end))))))

(define (command-line-option-description keyword-line description-lines caller)
  (if (pair? description-lines)
      (if (and (null? (cdr description-lines))
	       (not (car description-lines)))
	  ""
	  (begin
	    (for-each (lambda (description-line)
			(guarantee string? description-line caller))
		      description-lines)
	    (decorated-string-append "" "\n  " ""
				     (cons keyword-line description-lines))))
      (string-append keyword-line "\n  (No description.)")))

(define (simple-command-line-parser keyword thunk . description-lines)
  (guarantee string? keyword 'simple-command-line-parser)
  (set-command-line-parser! keyword
    (lambda (command-line)
      (values (cdr command-line) thunk))
    (command-line-option-description
     (string-append "--" keyword)
     description-lines
     'simple-command-line-parser)))

(define (argument-command-line-parser keyword multiple? procedure
				      . description-lines)
  (set-command-line-parser! keyword
    (if multiple?
	(lambda (command-line)
	  (for-each-non-keyword (cdr command-line) procedure))
	(lambda (command-line)
	  (if (pair? (cdr command-line))
	      (values (cddr command-line)
		      (lambda () (procedure (cadr command-line))))
	      (values '()
		      (lambda ()
			(warn "Missing argument to command-line option:"
			      (string-append "--" keyword)))))))
    (command-line-option-description
     (string-append "--" keyword " ARG" (if multiple? " ..." ""))
     description-lines
     'argument-command-line-parser)))

(define (for-each-non-keyword command-line processor)
  (let ((end
	 (lambda (command-line accum)
	   (if (pair? accum)
	       (let ((objects (reverse! accum)))
		 (values command-line
			 (lambda () (for-each processor objects))))
	       (values command-line #f)))))
    (let loop ((command-line command-line) (accum '()))
      (if (pair? command-line)
	  (let ((next (car command-line)))
	    (if (option-keyword? next)
		(end command-line accum)
		(loop (cdr command-line) (cons next accum))))
	  (end '() accum)))))

(define (collect-args command-line)

  (define-integrable (end unused args)
    (set! *command-line-arguments*
	  (append! *command-line-arguments* (reverse! args)))
    (values unused #f))

  (let loop ((unused (cdr command-line)) (args '()))
    (if (pair? unused)
	(let ((next (car unused)))
	  (if (option-keyword? next)
	      (end unused args)
	      (loop (cdr unused) (cons next args))))
	(end unused args))))

(define (collect-remaining-args command-line)
  (set! *command-line-arguments*
	(append! *command-line-arguments* (cdr command-line)))
  (values '() #f))

(define (show-command-line-options)
  (let ((port (console-error-port)))
    (do ((parsers (sort *command-line-parsers*
			(lambda (a b) (string<? (car a) (car b))))
		  (cdr parsers)))
	((null? parsers))
      (let ((description (cadar parsers)))
	(if (not (fix:= 0 (string-length description)))
	    (begin
	      (newline port)
	      (write-string description port)
	      (newline port)))))
    (newline port)
    (write-string "Please report bugs to bug-mit-scheme@gnu.org." port)
    (newline port))
  (exit))

;;; mit-scheme --lsp: the language server (src/repl/lsp.scm), on stdin
;;; and stdout, for the REPL's environment.  It never returns.
(define (serve-lsp)
  (let ((env (->environment '(runtime emacs-interface))))
    (if (environment-bound? env 'lsp-serve)
	(run-in-nearest-repl
	 (lambda (repl)
	   ((environment-lookup env 'lsp-serve) (repl/environment repl))))
	(let ((port (console-error-port)))
	  (write-string (program-name) port)
	  (write-string ": --lsp needs the band with the REPL's editor" port)
	  (write-string " (all.com or mechanics.com)" port)
	  (newline port)
	  (exit 1)))))

(define (program-name)			;"mechanics", say
  (let ((name (pathname-name (scheme-program-name))))
    (if (and (string? name) (fix:> (string-length name) 0))
	name
	"mit-scheme")))

(add-boot-init!
 (lambda ()

   (simple-command-line-parser "no-init-file"
     (lambda ()
       (param:load-init-file? #f))
     "Inhibits automatic loading of the ~/.scheme.init file.")

   (simple-command-line-parser "suspend-file"
     (lambda ()
       (set! generate-suspend-file? #t)
       unspecific)
     "If specified, Scheme saves a band to ~/scheme_suspend on reception"
     "of some signals.  This is unavailable on some operating systems."
     "Under Unix, this is triggered by SIGUSR1 and SIGPWR, and also, if"
     "Scheme is not running under Emacs, SIGHUP.")

   (simple-command-line-parser "no-suspend-file"
     (lambda ()
       (set! generate-suspend-file? #f)
       unspecific)
     "Inhibits automatic saving of bands to ~/scheme_suspend.")

   (argument-command-line-parser "load" #t
     (lambda (arg)
       (run-in-nearest-repl
	(lambda (repl)
	  (parameterize ((param:suppress-loading-message?
			  (cmdl/batch-mode? repl)))
	    (load arg (repl/environment repl))))))
     "Loads the argument files as if in the REPL."
     "In batch mode, loading messages are suppressed.")

   (argument-command-line-parser "eval" #t
     (lambda (arg)
       (run-in-nearest-repl
	(lambda (repl)
	  (let ((environment (repl/environment repl)))
	    (repl-eval/write (read (open-input-string arg))
			     environment
			     repl)))))
     "Evaluates the argument expressions as if in the REPL.")

   (simple-command-line-parser "debug"
     (lambda ()
       (set! debug-errors? #t)
       unspecific)
     "On an error in a script, or in batch mode, starts the error REPL.")

   (simple-command-line-parser "help" show-command-line-options #f)

   (simple-command-line-parser "version" (lambda () (exit)) #f)

   ;; In batch mode, which the microcode sets for --lsp (option.c), so
   ;; that no banner is written: stdout is the editor's.
   (set-command-line-parser! "lsp"
     (lambda (command-line)
       (values (cdr command-line) serve-lsp)))

   (set-command-line-parser! "args" collect-args
     (command-line-option-description
      "--args ARG ..."
      '("Appends ARGs (until the next keyword)"
	"to the list (command-line-arguments).")
      (default-object)))

   (set-command-line-parser! "" collect-remaining-args
     (command-line-option-description
      "-- ARG ..."
      '("Appends all ARGs (until the end of the command-line)"
	"to the list (command-line-arguments).")
      (default-object)))))

;;;; Hints

;;; For an unbound variable, the bound names a few typing slips from it (a
;;; letter left out, added or changed, or two swapped), nearest first, at
;;; most 3; otherwise ().  The REPL shows them after the error (rep.scm),
;;; and a script's error line ends with them.
(define (condition-suggestions condition)
  (if (eq? condition-type:unbound-variable (condition/type condition))
      (let ((name (access-condition condition 'location))
	    (environment (access-condition condition 'environment)))
	(if (and (symbol? name) (environment? environment))
	    (call-with-current-continuation
	      (lambda (k)
		(bind-condition-handler (list condition-type:error)
		    (lambda (condition)
		      condition
		      (k '()))
		  (lambda ()
		    (let ((names (close-names (symbol->string name)
					      (visible-names environment))))
		      (list-head names (min 3 (length names))))))))
	    '()))
      '()))

;;; "Did you mean a or b?", or #f
(define (did-you-mean condition)
  (let ((names (condition-suggestions condition)))
    (and (pair? names)
	 (string-append "Did you mean " (names-phrase names) "?"))))

;;; The names bound in ENVIRONMENT and its ancestors, as strings.
(define (visible-names environment)
  (let loop ((environment environment) (names '()))
    (let ((names
	   (fold (lambda (name names)
		   (if (symbol? name)
		       (cons (symbol->string name) names)
		       names))
		 names
		 (environment-bound-names environment))))
      (if (environment-has-parent? environment)
	  (loop (environment-parent environment) names)
	  names))))

;;; "a", "a or b", "a, b or c"
(define (names-phrase names)
  (cond ((null? (cdr names)) (car names))
	((null? (cddr names)) (string-append (car names) " or " (cadr names)))
	(else (string-append (car names) ", " (names-phrase (cdr names))))))

;;; The CANDIDATES (strings) nearest to STRING, nearest first: a few
;;; insertions, deletions, changes or swaps of two characters away,
;;; ignoring case.
;;; Every name of one or two letters is a slip from another: none for them.
(define (close-names string candidates)
  (let* ((n (string-length string))
	 (limit (cond ((fix:< n 3) 0)
		      ((fix:< n 6) 1)
		      (else (fix:min 3 (fix:quotient n 3))))))
    (delete-duplicates
     (map cdr
	  (sort (filter-map (lambda (candidate)
			      (and (fix:> limit 0)
				   (not (string=? candidate string))
				   (let ((d (edit-distance string candidate
							   limit)))
				     (and d (cons d candidate)))))
			    candidates)
		(lambda (a b)
		  (or (fix:< (car a) (car b))
		      (and (fix:= (car a) (car b))
			   (string<? (cdr a) (cdr b)))))))
     string=?)))

;;; The optimal-string-alignment distance between A and B, ignoring case,
;;; or #f if it is more than LIMIT.
(define (edit-distance a b limit)
  (let ((n (string-length a))
	(m (string-length b)))
    (and (fix:<= (fix:- (fix:max n m) (fix:min n m)) limit)
	 (let ((first (make-vector (fix:+ m 1) 0)))
	   (do ((j 0 (fix:+ j 1)))
	       ((fix:> j m))
	     (vector-set! first j j))
	   ;; ROW is row I, PREVIOUS row I-1 and BEFORE row I-2.
	   (let loop ((i 1)
		      (before (make-vector (fix:+ m 1) 0))
		      (previous first)
		      (row (make-vector (fix:+ m 1) 0))
		      (previous-least 0))
	     (if (fix:> i n)
		 (let ((d (vector-ref previous m)))
		   (and (fix:<= d limit) d))
		 (let ((ai (string-ref a (fix:- i 1))))
		   (vector-set! row 0 i)
		   (let row-loop ((j 1) (least i))
		     (if (fix:<= j m)
			 (let* ((bj (string-ref b (fix:- j 1)))
				(d (fix:min
				    (fix:+ (vector-ref previous (fix:- j 1))
					   (if (char-ci=? ai bj) 0 1))
				    (fix:+ (fix:min (vector-ref previous j)
						    (vector-ref row (fix:- j 1)))
					   1)))
				(d (if (and (fix:> i 1)
					    (fix:> j 1)
					    (char-ci=? ai (string-ref b (fix:- j 2)))
					    (char-ci=? (string-ref a (fix:- i 2)) bj))
				       (fix:min d
						(fix:+ (vector-ref before (fix:- j 2))
						       1))
				       d)))
			   (vector-set! row j d)
			   (row-loop (fix:+ j 1) (fix:min least d)))
			 ;; Later rows are no less than these two.
			 (and (not (and (fix:> least limit)
					(fix:> previous-least limit)))
			      (loop (fix:+ i 1) previous row before least)))))))))))