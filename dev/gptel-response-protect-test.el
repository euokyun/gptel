;;; gptel-response-protect-test.el --- Tests for the response lock and undo -*- lexical-binding: t -*-

;; Copyright (C) 2026

;; This program is free software; you can redistribute it and/or modify
;; it under the terms of the GNU General Public License as published by
;; the Free Software Foundation, either version 3 of the License, or
;; (at your option) any later version.

;; This program is distributed in the hope that it will be useful,
;; but WITHOUT ANY WARRANTY; without even the implied warranty of
;; MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
;; GNU General Public License for more details.

;;; Commentary:

;; ERT tests for the two things gptel does to a response while it
;; streams: it makes the text read-only, so that a stray keystroke cannot
;; land in the middle of it, and it keeps the text out of the undo
;; history, so that `undo' reaches the user's own last edit instead of a
;; chunk of the model's output.
;;
;; Both are bounded by the same rule: the response is not the buffer.  The
;; text after it -- the separator, the prompt prefix and the next prompt --
;; stays editable, the user's own edits stay undoable, and the buffer is
;; still marked modified so that autosave and the save prompt work.
;;
;; No network and no LLM: the response is inserted with the function the
;; real callback uses, and the request state is hand-built.  Run the file
;; from the checkout with
;;
;;   emacs --batch -Q -L . -l dev/gptel-response-protect-test.el \
;;     --eval '(ert-run-tests-batch-and-exit)'
;;
;; or one test at a time by naming it.

;;; Code:

(require 'ert)
(require 'cl-lib)
(require 'gptel)
(require 'gptel-openai)
(require 'gptel-org)
(require 'org)

(defconst gptel-rpt-backend
  (gptel-make-openai "response-protect-test" :host "localhost" :stream t
                     :models '((m1 :capabilities nil)))
  "Backend for these tests: streaming, on localhost, never contacted.")

(defconst gptel-rpt-handlers
  `((DONE ,#'gptel--handle-post-insert)
    (ERRS ,#'gptel--handle-error)
    (ABRT ,#'gptel--handle-abort))
  "The real terminal handlers, so the tests see what a request really does.")

(defun gptel-rpt-buffer ()
  "Return a fresh Org response buffer with `gptel-mode' on."
  (let ((buffer (generate-new-buffer " *gptel-response-protect-test*")))
    (with-current-buffer buffer
      (org-mode)
      (insert "* prompt\n\nquestion\n\n")
      ;; A new buffer has undo disabled; these tests are about undo.
      (buffer-enable-undo)
      (setq-local gptel-mode t)
      (setq-local gptel-backend gptel-rpt-backend)
      (setq-local gptel--tool-blocks nil)
      (setq-local gptel--tool-block-timer nil))
    buffer))

(defmacro gptel-rpt-with-buffer (&rest body)
  "Run BODY with `buf' bound to a fresh response buffer, and current."
  (declare (indent 0))
  `(let ((buf (gptel-rpt-buffer)))
     (unwind-protect (with-current-buffer buf ,@body)
       (when (buffer-live-p buf)
         (with-current-buffer buf
           (gptel--tool-block-unschedule)
           (set-buffer-modified-p nil))
         (kill-buffer buf)))))

(defun gptel-rpt-info (buffer &rest extra)
  "Return response state for BUFFER, positioned at its end."
  (with-current-buffer buffer
    (append (list :buffer buffer
                  :position (point-max-marker)
                  :backend gptel-rpt-backend
                  :callback #'gptel-curl--stream-insert-response)
            extra)))

(defun gptel-rpt-write (text info &optional raw)
  "Insert TEXT into INFO's buffer with the real streaming callback."
  (with-current-buffer (plist-get info :buffer)
    (gptel-curl--stream-insert-response text info raw)))

(defun gptel-rpt-pos (text)
  "Position of the first occurrence of TEXT in the current buffer."
  (save-excursion (goto-char (point-min)) (search-forward text)
                  (match-beginning 0)))

(defun gptel-rpt-insert-at (pos text)
  "Try to insert TEXT at POS, returning `ok' or `blocked'."
  (goto-char pos)
  (condition-case nil (progn (insert text) 'ok) (text-read-only 'blocked)))

(defun gptel-rpt-fsm (info)
  "Return a state machine for INFO, in no particular state."
  (gptel-make-fsm :handlers gptel-rpt-handlers :info info))

;;;; The lock

(ert-deftest gptel-rpt-stream-is-read-only ()
  "A streamed response is read-only inside, and open at the end."
  (gptel-rpt-with-buffer
   (let* ((info (gptel-rpt-info buf))
          (beg nil))
     (gptel-rpt-write "the response" info)
     (setq beg (gptel-rpt-pos "the response"))
     (should (eq t (get-text-property beg 'read-only)))
     (should (equal '(read-only) (get-text-property beg 'rear-nonsticky)))
     (should (eq 'response (get-text-property beg 'gptel)))
     ;; insertion at the end, where the next prompt goes, is allowed
     (should (eq 'ok (gptel-rpt-insert-at (+ beg (length "the response"))
                                          "USER")))
     (should (string-match-p "USER" (buffer-string))))))

(ert-deftest gptel-rpt-insert-inside-is-refused ()
  "A keystroke inside a streaming response does not land there."
  (gptel-rpt-with-buffer
   (let* ((info (gptel-rpt-info buf))
          (beg nil))
     (gptel-rpt-write "the response" info)
     (setq beg (gptel-rpt-pos "the response"))
     (should (eq 'blocked (gptel-rpt-insert-at (1+ beg) "X")))
     (should (string-match-p "the response" (buffer-string)))
     (should-not (string-match-p "tXhe" (buffer-string))))))

(ert-deftest gptel-rpt-completion-unlocks ()
  "A finished response is editable again."
  (gptel-rpt-with-buffer
   (let* ((info (gptel-rpt-info buf))
          (beg nil))
     (gptel-rpt-write "the response" info)
     (setq beg (gptel-rpt-pos "the response"))
     (should (eq t (get-text-property beg 'read-only)))
     (gptel--handle-post-insert (gptel-rpt-fsm info))
     (should-not (get-text-property beg 'read-only))
     (should (eq 'ok (gptel-rpt-insert-at (1+ beg) "edit"))))))

(ert-deftest gptel-rpt-abort-unlocks ()
  "A response that was cut off is editable too."
  (gptel-rpt-with-buffer
   (let* ((info (gptel-rpt-info buf :error "the user aborted"))
          (beg nil))
     (gptel-rpt-write "half a resp" info)
     (setq beg (gptel-rpt-pos "half a resp"))
     (should (eq t (get-text-property beg 'read-only)))
     (gptel--handle-abort (gptel-rpt-fsm info))
     (should-not (get-text-property beg 'read-only)))))

(ert-deftest gptel-rpt-toggle-off ()
  "With the option off, nothing is locked."
  (let ((gptel-protect-response nil))
    (gptel-rpt-with-buffer
     (let ((info (gptel-rpt-info buf)))
       (gptel-rpt-write "the response" info)
       (should-not (get-text-property (gptel-rpt-pos "the response")
                                      'read-only))))))

(ert-deftest gptel-rpt-in-place-is-left-alone ()
  "A response inserted in place is not locked: it replaced the user's text."
  (gptel-rpt-with-buffer
   (let ((info (gptel-rpt-info buf :in-place t)))
     (should-not (gptel--response-protect-p info))
     (should-not (gptel--response-suppress-undo-p info))
     (gptel-rpt-write "the response" info)
     (should-not (get-text-property (gptel-rpt-pos "the response")
                                    'read-only)))))

(ert-deftest gptel-rpt-tool-block-into-locked-response ()
  "A tool call block can be written at the end of a locked response."
  (gptel-rpt-with-buffer
   (let ((info (gptel-rpt-info buf)))
     (gptel-rpt-write "thinking about it" info)
     (should (eq 'ok
                 (gptel-rpt-insert-at
                  (marker-position (plist-get info :tracking-marker))
                  "#+begin_tool (Bash) 0/1s\n\n#+end_tool\n")))
     (should (string-match-p "#\\+end_tool" (buffer-string))))))

(ert-deftest gptel-rpt-prompt-builds-with-locked-response ()
  "The next request can be built while a response is still locked."
  (gptel-rpt-with-buffer
   (let ((info (gptel-rpt-info buf)))
     (gptel-rpt-write "the response" info)
     (with-current-buffer buf
       (goto-char (point-max))
       (insert "\nnext question\n"))
     (should (condition-case nil
                 (progn (gptel--create-prompt nil) t)
               (error nil))))))

;;;; Undo

(ert-deftest gptel-rpt-response-not-in-undo ()
  "A response is not an undo step, and the buffer stays modified."
  (gptel-rpt-with-buffer
   (let ((info (gptel-rpt-info buf)))
     (with-current-buffer buf
       (goto-char (point-max))
       (insert "user text")
       (undo-boundary)
       (let ((before (copy-sequence buffer-undo-list)))
         (gptel-rpt-write "the response" info)
         (should (equal before buffer-undo-list))
         (should (buffer-modified-p)))))))

(ert-deftest gptel-rpt-user-edit-still-undoable ()
  "The user's own edit is undone, not the response."
  (gptel-rpt-with-buffer
   (let ((info (gptel-rpt-info buf)))
     (with-current-buffer buf
       (goto-char (point-max))
       (insert "user text")
       (undo-boundary)
       (plist-put info :position (point-max-marker))
       (gptel-rpt-write "the response" info)
       (undo-boundary)
       (undo)
       (should-not (string-match-p "user text" (buffer-string)))
       (should (string-match-p "the response" (buffer-string)))))))

(ert-deftest gptel-rpt-undo-toggle-off ()
  "With the option off, the response is recorded."
  (let ((gptel-suppress-response-undo nil))
    (gptel-rpt-with-buffer
     (let ((info (gptel-rpt-info buf)))
       (with-current-buffer buf
         (undo-boundary)
         (let ((before (copy-sequence buffer-undo-list)))
           (gptel-rpt-write "the response" info)
           (should-not (equal before buffer-undo-list))))))))

(ert-deftest gptel-rpt-undo-survives-an-error ()
  "An error while streaming cannot leave undo disabled."
  (gptel-rpt-with-buffer
   (let ((info (gptel-rpt-info buf)))
     (with-current-buffer buf
       (undo-boundary)
       (let ((before buffer-undo-list))
         (cl-letf (((symbol-function 'gptel--response-lock)
                    (lambda (&rest _) (error "boom"))))
           (should-error (gptel-rpt-write "the response" info)))
         (should-not (eq buffer-undo-list t))
         (insert "after")
         (should-not (equal before buffer-undo-list)))))))

(provide 'gptel-response-protect-test)
;;; gptel-response-protect-test.el ends here
