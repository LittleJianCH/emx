;;; init-emx-integration.el --- Configuration tools for EMX -*- lexical-binding: t; -*-

;;; Commentary:
;; Only this configuration exposes its reload and update commands to agents.

;;; Code:

(require 'init-reload)
(require 'init-update)
(require 'emx)

(setq my/reload-emx-function #'agent-emx-reload-daemons)

(defun my/emx--reload-entry (entry)
  "Convert ENTRY of a `my/reload-config' report to JSON-ready form."
  (let (json)
    (cl-loop for (key value) on entry by #'cddr
             when value
             do (setq json (plist-put json key
                                      (cond ((stringp value) value)
                                            ((symbolp value) (symbol-name value))
                                            (t (vconcat (mapcar (lambda (item)
                                                                  (format "%s" item))
                                                                value)))))))
    json))

(agent-ui-defmethod "reload"
    ((files string "Files to reload, separated by spaces, relative to the Emacs \
configuration root or absolute. Default: every loaded configuration file changed \
on disk since it was loaded"))
  "Apply edited Emacs configuration files to the running Emacs, no restart.
Call it once your edits are done, instead of loading the files through eval.
Files load in dependency order, byte-compiled first so their functions run
compiled; compiler warnings are returned per file, and a file that does not
compile is not loaded.  Unlike a plain load, keymap definitions are
merged into the live keymaps, options nobody customized move to their new
default and changed faces are applied; other defvars keep their state.  A file
whose struct layout changed, and init.el, are not loaded: they report
restart_required.  Also rebuild changed emx sources and update connected daemons.
The emx array reports restarted, restart_scheduled (with English blockers),
up_to_date or failed.  Scheduled restarts happen after all turns, asks,
children and collaboration deliveries finish; sessions resume on next send."
  (let* ((report (my/reload-config (and files (split-string files))))
         (emx (plist-get (seq-find (lambda (e) (plist-member e :emx)) report) :emx))
         (files (seq-filter (lambda (e) (plist-member e :file)) report))
         (statuses (mapcar (lambda (entry) (plist-get entry :status)) files)))
    (list :files (vconcat (mapcar #'my/emx--reload-entry files))
          :emx (or emx [])
          :next_step
          (agent-ui--json-value
           (cond ((null report)
                  "Nothing to reload: no loaded configuration file changed on disk.")
                 ((or (memq 'failed statuses)
                      (seq-some (lambda (e) (equal (plist-get e :status) "failed")) emx))
                  "Fix the errors and call reload again.  A file that failed \
to compile was not loaded; one that failed while loading may be partly loaded.")
                 ((memq 'restart_required statuses)
                  "Tell the user these changes take effect after restarting \
Emacs.")
                 ((seq-some (lambda (e) (equal (plist-get e :status) "restart_scheduled")) emx)
                  "The daemon will restart automatically when its waiting sessions and deliveries finish. Sessions resume on their next send."))))))

(agent-ui-defmethod "update" ()
  "Fetch the configuration upstream, fast-forward and apply revision-owned steps.
Returns immediately with a deferred result, polled until the update finishes.
The final report includes git, steps, reload and restart_required.  Never
prompts for a restart; tell the user when restarting Emacs is required."
  (let (result)
    (my/update-config (lambda (report) (setq result report)))
    (agent-ui-defer
     (lambda ()
       (when result
         (list (plist-put
                (copy-sequence result) :reload
                (vconcat (mapcar (lambda (entry)
                                   (if (plist-member entry :file)
                                       (my/emx--reload-entry entry) entry))
                                 (plist-get result :reload))))))))))

(defun my/emx--tools-loaded (file)
  "Publish editor definitions if FILE is a configuration module."
  (when (and (stringp file) (file-exists-p file)
             (my/reload--config-file-p (file-truename file)))
    (run-hooks 'agent-ui-tools-change-functions)))

(add-hook 'after-load-functions #'my/emx--tools-loaded)

(provide 'init-emx-integration)
;;; init-emx-integration.el ends here
