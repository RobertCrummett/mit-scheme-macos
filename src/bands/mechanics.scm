;;; What mechanics starts with: scmutils, loaded into all.com from its
;;; compiled files (run in build/scmutils), and its settings for macOS.

;; scmutils' loader asks for Edwin and X11, which this system lacks.
(let ((load-option*
       (let ((load-option load-option))
	 (lambda (name #!optional no-error?)
	   (if (not (memq name '(edwin x11 x11-screen)))
	       (load-option name no-error?))))))
  (fluid-let ((load-option load-option*))
    (load "load")))
(load "settings" user-generic-environment)
