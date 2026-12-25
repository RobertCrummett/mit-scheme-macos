;;;; This port's part of ide.scm: macOS
;;; ide.scm is the same in the Windows port; what differs between the
;;; systems is here, loaded first into the same environment.

(declare (usual-integrations))

;;; The sources the library carries, NAME being "runtime" or "scmutils":
;;; ((file-name . text) ...), the names within NAME's folder, or () if
;;; there are none.  They are built into the program (microcode/embedded.c)
;;; as NAME/....
(define (ide-library-files name)
  (let ((prefix (string-append name "/")))
    (call-with-current-continuation
      (lambda (k)
	(with-exception-handler (lambda (condition) condition (k '()))
	  (lambda ()
	    (map (lambda (file)
		   (cons (string-tail file (string-length prefix))
			 (bytes-text ((make-primitive-procedure 'embedded-file 1)
				      file))))
		 (sort (filter (lambda (file)
				 (and (string-prefix? prefix file)
				      (string-suffix? ".scm" file)))
			       ((make-primitive-procedure 'embedded-file-names 0)))
		       string<?))))))))

(define (bytes-text bytes)		;UTF-8, or else Latin-1
  (call-with-current-continuation
    (lambda (k)
      (with-exception-handler (lambda (condition) condition
				(k (iso8859-1->string bytes)))
	(lambda () (utf8->string bytes))))))

;;; The folder where ide.scm writes the sources that the library carries,
;;; so that editors can open them as files: ~/Library/Caches/MIT-Scheme/
;;; sources, made when a file is first written there.
(define (ide-cache-directory)
  (let ((home (get-environment-variable "HOME")))
    (and home
	 (not (string-null? home))
	 (merge-pathnames "Library/Caches/MIT-Scheme/sources/"
			  (pathname-as-directory home)))))

;;; Those files are read-only: they are copies, and editing one changes
;;; nothing.
(define (ide-file-read-only! pathname)
  (set-file-modes! pathname (fix:andc (file-modes pathname) #o222)))

(define (ide-file-writable! pathname)
  (set-file-modes! pathname (fix:or (file-modes pathname) #o200)))

;;; Whether two file names, or parts of them, name the same file: ide.scm
;;; compares them with this.  On macOS, as the runtime's pathnames do:
;;; by string=?, without folding case.
(define (ide-file-name=? x y)
  (string=? x y))

;;; A file's name as editors know it: the name as it is.
(define (ide-true-name namestring)
  namestring)
