;;; agent-backend-test.el --- Backend module loading tests -*- lexical-binding: t; -*-

;;; Commentary:

;; Check startup in fresh Emacs processes, without starting any agent CLI.

;;; Code:

(require 'test-helper
         (expand-file-name "test-helper.el"
                           (file-name-directory (or load-file-name buffer-file-name))))
(require 'ert)
(require 'cl-lib)
(require 'agent-session)
(require 'agent-usage)
(require 'agent-dsh)

(defconst agent-backend-test--root
  (file-name-directory
   (directory-file-name
    (file-name-directory (or load-file-name buffer-file-name))))
  "EMX root used by the startup checks.")

(ert-deftest agent-backend-test-enabled-modules ()
  "Only enabled backends are loaded and registered at startup."
  (dolist (enabled '(nil (codex) (claude codex dsh pi agy)))
    (with-temp-buffer
      (let* ((default-directory agent-backend-test--root)
             (setup (prin1-to-string
                     `(setq emx-agents ',enabled)))
             (check
              (prin1-to-string
               `(progn
                  (require 'cl-lib)
                  (cl-assert (not (featurep 'init-reload)))
                  (cl-assert (not (featurep 'init-update)))
                  (cl-assert (equal (agent-session--markdown "**plain**") "**plain**"))
                  (emx-mode 1)
                  (cl-assert (eq (key-binding (kbd "C-c a p")) #'agent-profiles))
                  (cl-assert
                   (equal (sort (mapcar #'car agent-session-agents) #'string<)
                          (sort (copy-sequence ',enabled) #'string<)))
                  (dolist (agent '(claude codex dsh pi agy))
                    (let ((enabled (memq agent emx-agents)))
                      (cl-assert
                       (eq (not (null enabled))
                           (featurep (intern (format "agent-%s" agent)))))
                      (when enabled
                        (cl-assert
                         (commandp
                          (intern (format "agent-session-%s" agent)))))))
                  (dolist (agent emx-agents)
                    (cl-assert (eq (agent-session--get agent :backend) 'emx))
                    (cl-assert (equal (agent-session--get agent :emx-agent)
                                      (symbol-name agent)))))))
             (status
              (call-process
               (expand-file-name invocation-name invocation-directory)
               nil t nil "--batch" "-Q"
               "-L" "lisp/agent" "--eval" setup "-l" "emx" "--eval" check)))
        (ert-info ((format "Enabled backends: %S\n%s" enabled (buffer-string)))
          (should (eql status 0)))))))

(provide 'agent-backend-test)
;;; agent-backend-test.el ends here
