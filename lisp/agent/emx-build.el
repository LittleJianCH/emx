;;; emx-build.el --- Manage the local EMX runtime -*- lexical-binding: t; -*-

;;; Commentary:
;; bin/emx owns dependency checks, locking, compilation and generations.
;; Only probe on demand.  Installing dependencies requires explicit consent.

;;; Code:
(require 'json)
(require 'subr-x)

;; A build command may be autoloaded before agent-emx itself.
(defconst agent-emx--checkout
  (expand-file-name "../../" (file-name-directory (or load-file-name buffer-file-name)))
  "Local package checkout containing bin/emx and the TypeScript sources.")

(defcustom emx-auto-build 'ask
  "Whether to build a missing or outdated runtime on first use.
With `ask', compile automatically but ask before installing dependencies.
With t, also install dependencies automatically.  With nil, require an
explicit `emx-build'.  A current runtime needs no build tools."
  :group 'emx
  :type '(choice (const :tag "Ask before installing dependencies" ask)
                 (const :tag "Build and install automatically" t)
                 (const :tag "Manual builds only" nil)))

(defvar emx-build--process nil "Shared local build until its sentinel runs.")
(defconst emx-build--log "*emx-build*")

(defun emx-build--probe ()
  "Ask the local launcher about the runtime without building it."
  (let ((default-directory agent-emx--checkout))
    (unless (executable-find "node")
      (user-error "未找到 Node.js，请安装后检查 Emacs 的 exec-path"))
    (with-temp-buffer
      (unless (equal 0 (call-process "node" nil t nil "bin/emx" "doctor" "--json"))
        (user-error "EMX 运行时检查失败：%s" (string-trim (buffer-string))))
      (goto-char (point-min))
      (let ((status (json-parse-buffer :object-type 'plist)))
        (dolist (key '(:built :dependencies))
          (unless (memq (plist-get status key) '(t :false))
            (user-error "EMX 运行时检查返回了无效数据：%s" key)))
        status))))

;;;###autoload
(defun emx-doctor ()
  "Show the local build environment without starting or changing EMX."
  (interactive)
  (let ((default-directory agent-emx--checkout)
        (status (condition-case err (emx-build--probe)
                  (error (error-message-string err)))))
    (with-help-window "*emx-doctor*"
      (princ (format "EMX 运行环境\n\n安装目录：%s\nEmacs：%s\nNode.js：%s\nnpm：%s\n"
                     default-directory emacs-version
                     (or (executable-find "node") "未找到")
                     (or (executable-find "npm") "未找到")))
      (if (stringp status) (princ status)
        (princ (format "构建依赖：%s\n运行时：%s\n"
                       (if (eq t (plist-get status :dependencies)) "已就绪" "缺失或过期")
                       (if (eq t (plist-get status :built)) "已就绪" "请运行 M-x emx-build")))))))

(defun emx-build--sentinel (proc _event)
  "Deliver the outcome of PROC to all requests in arrival order."
  (when (and (eq proc emx-build--process) (memq (process-status proc) '(exit signal)))
    (setq emx-build--process nil)
    (let* ((ok (and (eq (process-status proc) 'exit) (zerop (process-exit-status proc))))
           (result (if ok "EMX 构建完成"
                     (format "EMX 构建失败或已取消，请查看 %s" emx-build--log))))
      (when (buffer-live-p (process-buffer proc))
        (with-current-buffer (process-buffer proc)
          (let ((inhibit-read-only t))
            (goto-char (point-max))
            (insert "\n" result "\n"))))
      (message "%s" result)
      (dolist (request (nreverse (process-get proc 'requests)))
        (pcase-let ((`(,buffer ,success ,failure) request))
          (condition-case err
              (cond ((not ok) (when failure (funcall failure result)))
                    ((buffer-live-p buffer) (with-current-buffer buffer (funcall success)))
                    (t (funcall success)))
            ((error quit) (message "EMX 构建回调失败：%s" (error-message-string err)))))))))

(defun emx-build--start (install force)
  "Start one build, allowing INSTALL or forcing recompilation with FORCE."
  (let ((default-directory agent-emx--checkout)
        (log (get-buffer-create emx-build--log)))
    (with-current-buffer log
      (special-mode)
      (let ((inhibit-read-only t))
        (erase-buffer)
        (insert (if install "正在安装依赖并构建 EMX…\n" "正在构建 EMX…\n")))
      (use-local-map (make-composed-keymap
                      (define-keymap "C-c C-k" #'emx-build-cancel) special-mode-map)))
    (setq emx-build--process
          (make-process :name "emx-build" :buffer log :noquery t
                        :command (append '("node" "bin/emx" "build")
                                         (when install '("--install"))
                                         (when force '("--force")))
                        :connection-type 'pipe :coding 'utf-8-unix
                        :sentinel #'emx-build--sentinel))
    emx-build--process))

(defun emx-build-cancel ()
  "Interrupt the current EMX build."
  (interactive)
  (when (and emx-build--process (process-live-p emx-build--process))
    (interrupt-process emx-build--process)))

(defun emx-build--prepare (&optional manual force)
  "Return a pending build, or nil if ready.  MANUAL authorizes installation.
FORCE requests recompilation even if the runtime is current."
  (or emx-build--process
      (let* ((status (emx-build--probe))
             (install (not (eq t (plist-get status :dependencies)))))
        (when (or force (not (eq t (plist-get status :built))))
          (unless (or manual emx-auto-build)
            (user-error "EMX 运行时需要构建，请运行 M-x emx-build"))
          (when (and install (not manual) (not (eq emx-auto-build t)))
            (unless (and (not noninteractive)
                         (y-or-n-p "使用 npm 安装构建依赖并编译 EMX？"))
              (user-error "未安装 EMX 构建依赖，可运行 M-x emx-build")))
          ;; A timer could have started a build during the prompt.
          (or emx-build--process (emx-build--start install force))))))

(defun emx-build--watch (proc)
  "Show the log of PROC, or wait for its sentinel in batch mode."
  (if noninteractive
      (while (eq proc emx-build--process) (accept-process-output proc 0.1))
    (display-buffer emx-build--log)
    nil))

;;;###autoload
(defun emx-build (&optional force)
  "Install missing build dependencies and compile EMX if needed.
With prefix FORCE, recompile even when current.  Cancel with C-c C-k
in the build log."
  (interactive "P")
  (if-let* ((proc (emx-build--prepare t force)))
      (emx-build--watch proc)
    (message "EMX 运行时已就绪")))

;;;###autoload
(defun emx-rebuild ()
  "Install missing build dependencies and force a new EMX build."
  (interactive)
  (emx-build t))

(defun emx-ensure-runtime (callback &optional failure)
  "Call CALLBACK without arguments when the local runtime is ready.
If already built, return its result immediately.  Otherwise share an
asynchronous build, waiting for it in batch mode.  Call FAILURE with a
diagnostic string on failure, if supplied."
  (let ((result (condition-case err (emx-build--prepare)
                  ((error quit)
                   (if failure (error-message-string err)
                     (signal (car err) (cdr err)))))))
    (cond ((stringp result) (funcall failure result))
          ((null result) (funcall callback))
          (t (process-put result 'requests
                          (cons (list (current-buffer) callback failure)
                                (process-get result 'requests)))
             (emx-build--watch result)))))

(provide 'emx-build)
;;; emx-build.el ends here
