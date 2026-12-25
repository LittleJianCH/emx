;;; emx-build-test.el --- Local runtime build management -*- lexical-binding: t; -*-

(require 'test-helper
         (expand-file-name "test-helper.el"
                           (file-name-directory (or load-file-name buffer-file-name))))
(require 'emx-build)

(defmacro emx-build-test--with-launcher (status &rest body)
  "Exercise a real Node process with a stub launcher returning STATUS."
  (declare (indent 1))
  `(let* ((agent-emx--checkout (make-temp-file "emx-build-test-" t))
          (default-directory (file-name-as-directory agent-emx--checkout))
          (emx-build--log (generate-new-buffer-name " *emx-test-build*"))
          (emx-build--process nil)
          (emx-auto-build 'ask))
     (unwind-protect
         (progn
           (make-directory "bin")
           (with-temp-file "bin/emx"
             (insert "const fs = require('node:fs');\n"
                     "const args = process.argv.slice(2).join(' ');\n"
                     "fs.appendFileSync('commands', args + '\\n');\n"
                     "if (args === 'doctor --json') console.log('" ,status "');\n"
                     "else if (fs.existsSync('wait')) setTimeout(() => {}, 10000);\n"
                     "else { console.log('test output'); if (fs.existsSync('fail')) process.exitCode = 1; }\n"))
           ,@body)
       (when emx-build--process (delete-process emx-build--process))
       (when (get-buffer emx-build--log) (kill-buffer emx-build--log))
       (delete-directory agent-emx--checkout t))))

(defun emx-build-test--commands ()
  (with-temp-buffer (insert-file-contents "commands") (buffer-string)))

(ert-deftest emx-build-ready-without-tools-is-immediate ()
  (emx-build-test--with-launcher "{\"built\":true,\"dependencies\":false}"
    (setq emx-auto-build nil)
    (should (eq :ready (emx-ensure-runtime (lambda () :ready))))
    (should (equal "doctor --json\n" (emx-build-test--commands)))))

(ert-deftest emx-build-install-requires-permission ()
  (emx-build-test--with-launcher "{\"built\":false,\"dependencies\":false}"
    (let (failure)
      (let ((emx-auto-build nil))
        (should-error (emx-ensure-runtime #'ignore) :type 'user-error))
      (let ((noninteractive t))
        (emx-ensure-runtime #'ignore (lambda (err) (setq failure err)))
        (should (string-match-p "emx-build" failure)))
      (let ((noninteractive nil))
        (cl-letf (((symbol-function 'y-or-n-p) (lambda (_) (signal 'quit nil))))
          (setq failure nil)
          (emx-ensure-runtime #'ignore (lambda (err) (setq failure err)))
          (should (stringp failure))))
      (should-not (string-match-p "build" (emx-build-test--commands))))))

(ert-deftest emx-build-auto-install-and-force ()
  (emx-build-test--with-launcher "{\"built\":false,\"dependencies\":false}"
    (let ((noninteractive t) (emx-auto-build t) called)
      (emx-ensure-runtime (lambda () (setq called t)))
      (should called)
      (should (string-match-p "test output" (with-current-buffer emx-build--log (buffer-string))))
      (let ((emx-auto-build nil)) (emx-rebuild))
      (should (equal (emx-build-test--commands)
                     "doctor --json\nbuild --install\ndoctor --json\nbuild --install --force\n")))))

(ert-deftest emx-build-coalesces-and-resumes-after-buffer-killed ()
  (emx-build-test--with-launcher "{\"built\":false,\"dependencies\":true}"
    (let (results)
      (let ((noninteractive nil))
        (cl-letf (((symbol-function 'display-buffer) #'ignore))
          (with-temp-buffer
            (emx-ensure-runtime (lambda () (push 'first results))))
          (emx-ensure-runtime (lambda () (push 'second results)))
          (should-not results)))
      (should emx-build--process)
      (let ((noninteractive t)) (emx-build--watch emx-build--process))
      (should (equal results '(second first)))
      (should (equal (emx-build-test--commands) "doctor --json\nbuild\n")))))

(ert-deftest emx-build-failure-clears-pending-requests ()
  (emx-build-test--with-launcher "{\"built\":false,\"dependencies\":true}"
    (let ((noninteractive t) failure called)
      (write-region "" nil "fail")
      (emx-ensure-runtime (lambda () (setq called t)) (lambda (err) (setq failure err)))
      (should (stringp failure))
      (should-not called)
      (should-not emx-build--process)
      (delete-file "fail")
      (emx-ensure-runtime #'ignore)
      (should-not called))))

(ert-deftest emx-build-cancel-notifies-all-waiters ()
  (emx-build-test--with-launcher "{\"built\":false,\"dependencies\":true}"
    (write-region "" nil "wait")
    (let (failures (binding (lookup-key special-mode-map (kbd "C-c C-k"))))
      (let ((noninteractive nil))
        (cl-letf (((symbol-function 'display-buffer) #'ignore))
          (dotimes (_ 2)
            (emx-ensure-runtime #'ignore (lambda (reason) (push reason failures))))))
      (should (eq binding (lookup-key special-mode-map (kbd "C-c C-k"))))
      (with-current-buffer emx-build--log
        (should (eq #'emx-build-cancel (key-binding (kbd "C-c C-k")))))
      (let ((proc emx-build--process) (noninteractive t))
        (emx-build-cancel)
        (emx-build--watch proc))
      (should (= 2 (length failures)))
      (should-not emx-build--process))))

(provide 'emx-build-test)
;;; emx-build-test.el ends here
