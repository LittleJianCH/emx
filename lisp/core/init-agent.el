;;; init-agent.el --- Wiring for agent support -*- lexical-binding: t; -*-

;;; Commentary:

;; Agent CLIs run under the emx daemon; Emacs renders the
;; conversation (agent-session).
;; Session buffer (modeled on telega): the conversation on top, the input area after
;; the separator and prompt; model and other info in the mode line.
;; Global commands live under the C-c a prefix:
;;   C-c a a  show / hide the agent column  C-c a n  new session (choose profile)
;;   C-c a i  message the project's session  C-c a s  session list (live + history)
;;   C-c a f  input with current file ref    C-c a r  input with region code block
;;   C-c a k  end session                    C-c a v  back to agent's last page
;;   C-c a u  usage and quota of the agents  C-c a p  subagent profiles
;;   C-c a U  subagent runs and ratings      C-c a q  one-shot request (SPC SPC)
;;   C-x p a  new session in the project; also `a' after C-x p p
;; In a session buffer: C-c C-c sends the input area, RET inserts a newline,
;; M-p / M-n history, TAB completes (/ commands, @ files);
;; C-c C-k clears input or interrupts, C-c C-o settings menu, C-c C-y / C-c C-n
;; allow / deny;
;; while the agent runs: C-c C-c queues, C-u C-c C-c steers (sent into the
;; current turn at once), C-c C-g turns the oldest queued message into a steer;
;; typing in the transcript jumps to the input area.
;;
;; Adding an agent: implement emx/backends/NAME.ts and register its emx view
;; in backend/agent-NAME.el,
;; then add NAME to `my/agents' in init.el.

;;; Code:

(defvar my/agents)
(defvar emx-agents)
(setq emx-agents my/agents)
;; The unsplit configuration already supplies EMX.  Once moved out of the
;; repository, use the same package-vc source as a standalone installation.
(unless (locate-library "emx")
  (require 'package-vc)
  (package-vc-install '(emx :url "https://github.com/LittleJianCH/emacs.d.git"
                            :lisp-dir "lisp/agent")))
(require 'emx)
(require 'init-emx-integration)
(keymap-global-set "C-c a" emx-command-map)
(with-eval-after-load 'project
  (keymap-set project-prefix-map "a" #'agent-session-create)
  (add-to-list 'project-switch-commands '(agent-session-create "Agent" ?a) t))

(with-eval-after-load 'evil
  (require 'emx-evil)
  (evil-define-key* '(normal motion visual) 'global
    (kbd "<leader>a") agent-session-command-map
    (kbd "<leader>SPC") #'agent-session-quick))

(agent-usage-echo-mode 1)

;; Bare command-line emx operations still use the editor server.
(use-package server
  :demand t
  :config
  (unless (or noninteractive (daemonp) (server-running-p))
    (server-start)))

(provide 'init-agent)
;;; init-agent.el ends here
