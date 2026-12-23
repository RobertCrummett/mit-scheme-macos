;;; What mit-scheme starts with, loaded into the runtime with sf and the
;;; compiler: the REPL's line editor and the graphics device.  Run in a
;;; folder with copies of src/repl/*.scm and src/graphics/device.scm.

(cf "line-edit")
(cf "device")
(load "install")
(load "device" (extend-top-level-environment system-global-environment))
