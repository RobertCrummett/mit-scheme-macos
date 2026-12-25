;;; What mechanics starts with: scmutils, loaded into all.com from its
;;; compiled files (run in build/scmutils, which has its sources too), and
;;; its settings for macOS.

;; scmutils' loader asks for Edwin and X11, which this system lacks.
(let ((load-option*
       (let ((load-option load-option))
	 (lambda (name #!optional no-error?)
	   (if (not (memq name '(edwin x11 x11-screen)))
	       (load-option name no-error?))))))
  (fluid-let ((load-option load-option*))
    (load "load")))
(load "settings" user-generic-environment)

;;; The line editor colours procedures: it learns from scmutils' sources,
;;; as ide.scm reads them (ide-source-files: each .scm file here and in
;;; the folders below), which of its procedures return procedures, and
;;; which operands they call, and may expand scmutils' macros
;;; (src/repl/names.scm).
(let* ((emacs-interface (->environment '(runtime emacs-interface)))
       (editor (access line-editor-environment emacs-interface))
       (environments
	(list user-generic-environment scmutils-base-environment)))
  (for-each (access trust-macros! editor) environments)
  ((access learn-sources! editor)
   (map cdr ((access ide-source-files (access ide-environment emacs-interface))
	     (pwd)))
   environments
   ;; (D f) calls f and can be called; ((partial i) f) likewise.
   '((D ((0 . 1)) ())
     (derivative ((0 . 1)) ())
     (partial () ((0 . 1)) ())
     (literal-function () ()))
   '(+ - * / negate square cube expt)))
