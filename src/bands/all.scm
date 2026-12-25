;;; What mit-scheme starts with, loaded into the runtime with sf and the
;;; compiler: the other load options (runtime/optiondb.scm and
;;; src/optiondb.scm), so that load-option needs no files,
;;; the REPL's line editor, what the editors' servers ask (ide.scm), the
;;; language server (lsp.scm), SLY's server (slynk.scm) and the graphics
;;; device.  Run in a folder with copies of src/repl/*.scm and
;;; src/graphics/device.scm.

(for-each load-option
	  '(arithmetic-interface compress cref format hash-table mime-codec
	    ordered-vector rb-tree regular-expression sos stepper subprocess
	    synchronous-subprocess wt-tree))

(cf "styles")
(cf "screen")
(cf "line-edit")
(cf "names")
(cf "ide-system")
(cf "ide")
(cf "ide-check")
(cf "lsp")
(cf "slynk")
(cf "device")
(load "install")
(load "device" (extend-top-level-environment system-global-environment))
