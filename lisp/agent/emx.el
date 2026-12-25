;;; emx.el --- Native agent sessions and reviews for Emacs -*- lexical-binding: t; -*-

;; Version: 0.1.0
;; Package-Requires: ((emacs "31.1"))
;; Keywords: tools, processes

;;; Commentary:
;; Install the repository with package-vc using :lisp-dir "lisp/agent".
;; Set `emx-agents' before loading.  Loading alone starts no services;
;; bind `emx-command-map' yourself or enable `emx-mode' for C-c a.

;;; Code:

(defgroup emx nil
  "Agent workspace and runtime."
  :group 'tools)

(defcustom emx-agents '(claude codex dsh pi agy)
  "Backends to register when loading EMX.  Set before loading the package."
  :type '(repeat symbol)
  :group 'emx)

(require 'agent-emx)
(require 'agent-emx-remote)
(require 'agent-emx-reload)
(require 'agent-session-profile)
(require 'agent-session-list)
(require 'agent-session-quick)
(require 'agent-canvas)
(require 'agent-review)
(require 'agent-collab)
(require 'agent-profiles)
(require 'agent-runs)

(add-to-list 'load-path (expand-file-name "lisp/agent/backend" agent-emx--checkout))
(dolist (agent emx-agents)
  (require (intern (format "agent-%s" agent))))

(defvar emx-command-map agent-session-command-map
  "Prefix keymap for EMX commands.")
(keymap-set emx-command-map "q" #'agent-session-quick)
(keymap-set emx-command-map "v" #'agent-ui-last-view)
(keymap-set emx-command-map "u" #'agent-usage)
(keymap-set emx-command-map "p" #'agent-profiles)
(keymap-set emx-command-map "U" #'agent-runs)

;;;###autoload
(define-minor-mode emx-mode
  "Make EMX commands available under C-c a globally."
  :global t :group 'emx
  :keymap (define-keymap "C-c a" emx-command-map))

(defalias 'emx-restart #'agent-emx-restart-daemon)

(defun emx-reload ()
  "Build if needed and request safe updates of already connected daemons."
  (interactive)
  (emx-ensure-runtime
   (lambda ()
     (if-let* ((reports (agent-emx-reload-daemons)))
         (message "EMX：%s"
                  (mapconcat (lambda (report)
                               (format "%s: %s" (plist-get report :place)
                                       (or (plist-get report :error)
                                           (plist-get report :status))))
                             reports "; "))
       (message "EMX 运行时已就绪，当前没有连接的守护进程")))))

(provide 'emx)
;;; emx.el ends here
