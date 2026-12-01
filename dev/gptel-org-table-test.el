;;; gptel-org-table-test.el --- Tests for response table handling -*- lexical-binding: t -*-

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

;; ERT tests for the two halves of table handling in an Org response:
;;
;; 1. The end of a streamed response.  A converter cannot emit a line it
;;    has only half of -- a table row with the rest of it missing is a
;;    row with a hole in it -- so it withholds the tail of the response
;;    until it learns that no more is coming.  `:stream-finish' is how it
;;    hands the tail over, and `gptel-curl--stream-insert-response' emits
;;    it when the request says the stream of the turn is over.
;;
;; 2. Aligning the tables of a finished response, see
;;    `gptel-org-align-tables'.  What is tested is what it must not touch
;;    as much as what it must: a table gptel did not write, a table
;;    inside a block, and a table that runs past the response are all
;;    left alone, and the response text keeps the properties the rest of
;;    gptel reads it by.
;;
;; No network and no LLM: the response is inserted with the function the
;; real callbacks use, and the request state is hand-built.  Run the file
;; from the checkout with
;;
;;   emacs --batch -Q -L . -l dev/gptel-org-table-test.el \
;;     --eval '(ert-run-tests-batch-and-exit)'
;;
;; or one test at a time by naming it, e.g.
;;
;;   ... --eval '(ert-run-tests-batch-and-exit "gptel-org-table-test-last-row")'

;;; Code:

(require 'ert)
(require 'cl-lib)
(require 'gptel)
(require 'gptel-openai)
(require 'gptel-org)
(require 'org)

(defconst gptel-ott-backend
  (gptel-make-openai "org-table-test" :host "localhost" :stream t
                     :models '((m1 :capabilities nil)))
  "Backend for these tests: streaming, on localhost, never contacted.")

(defconst gptel-ott-handlers
  `((DONE ,#'gptel--handle-post-insert)
    (ERRS ,#'gptel--handle-error)
    (ABRT ,#'gptel--handle-abort))
  "The real terminal handlers, so the tests see what a request really does.")

(defun gptel-ott-buffer ()
  "Return a fresh Org response buffer with `gptel-mode' on."
  (let ((buffer (generate-new-buffer " *gptel-org-table-test*")))
    (with-current-buffer buffer
      (org-mode)
      (insert "* prompt\n\nquestion\n\n")
      (buffer-enable-undo)
      (setq-local gptel-mode t)
      (setq-local gptel-backend gptel-ott-backend)
      (setq-local gptel--tool-blocks nil)
      (setq-local gptel--tool-block-timer nil))
    buffer))

(defmacro gptel-ott-with-buffer (&rest body)
  "Run BODY with `buf' bound to a fresh response buffer, and current."
  (declare (indent 0))
  `(let ((buf (gptel-ott-buffer)))
     (unwind-protect (with-current-buffer buf ,@body)
       (when (buffer-live-p buf)
         (with-current-buffer buf
           (gptel--tool-block-unschedule)
           (set-buffer-modified-p nil))
         (kill-buffer buf)))))

(defun gptel-ott-info (buffer &rest extra)
  "Return request state for BUFFER, positioned at its end.

The transformer is built the way `gptel-curl--get-response' builds it,
so that the state carries what the streaming converter puts in it --
`:post' and `:stream-finish'."
  (let ((info (append extra
                      (list :buffer buffer
                            :position (point-max-marker)
                            :backend gptel-ott-backend
                            :callback #'gptel-curl--stream-insert-response))))
    (when (with-current-buffer buffer
            (and (derived-mode-p 'org-mode) gptel-org-convert-response))
      (gptel--info-put! info :transformer
                        (gptel--stream-convert-markdown->org
                         (plist-get info :position) info)))
    info))

(defun gptel-ott-fsm (info)
  "Return a state machine for INFO, in no particular state."
  (gptel-make-fsm :handlers gptel-ott-handlers :info info))

(defun gptel-ott-send (chunks info &optional finish)
  "Insert CHUNKS into INFO's buffer as the stream filter does.

Then, when FINISH is non-nil, tell the callback that the stream of the
turn is over, which is what the process sentinel does."
  (with-current-buffer (plist-get info :buffer)
    (dolist (chunk chunks)
      (gptel-curl--stream-insert-response chunk info))
    (when finish
      (gptel-curl--stream-insert-response t info))))

(defun gptel-ott-done (info)
  "Run the terminal handler for a completed response in INFO."
  (gptel--handle-post-insert (gptel-ott-fsm info)))

(defun gptel-ott-text ()
  "Return the current buffer's text, without properties."
  (buffer-substring-no-properties (point-min) (point-max)))

(defun gptel-ott-response ()
  "Return the response text of the current buffer, without properties."
  (pcase-let ((`(,beg . ,end) (gptel--get-response-bounds)))
    (and beg end (buffer-substring-no-properties beg end))))

(defun gptel-ott-pos (text)
  "Position of the first occurrence of TEXT in the current buffer."
  (save-excursion (goto-char (point-min)) (search-forward text)
                  (match-beginning 0)))

;;;; The end of a streamed response

(ert-deftest gptel-org-table-test-last-row-kept ()
  "A response that ends with a table keeps its last row.

The last row arrives in pieces, so the converter withholds it until the
stream ends.  Without that, the row that was in the middle of arriving
when the response ended is lost."
  (gptel-ott-with-buffer
   (let ((info (gptel-ott-info buf)))
     (gptel-ott-send '("Results:\n\n| Region | Sales |\n"
                       "|--------|------:|\n"
                       "| North | 1200 |\n"
                       "| South ")
                     info)
     (gptel-ott-send '("| 980 |") info 'finish)
     (should (string-match-p "^| South +| +980 |$" (gptel-ott-text))))))

(ert-deftest gptel-org-table-test-last-row-not-partial ()
  "The withheld row is not emitted before the stream ends."
  (gptel-ott-with-buffer
   (let ((info (gptel-ott-info buf)))
     (gptel-ott-send '("| A | B |\n|---|---|\n| 1 | 22 |\n| half") info)
     (should-not (string-match-p "half" (gptel-ott-text))))))

(ert-deftest gptel-org-table-test-finish-is-idempotent ()
  "Finishing a stream twice emits nothing the second time."
  (gptel-ott-with-buffer
   (let ((info (gptel-ott-info buf)))
     (gptel-ott-send '("| A | B |\n|---|---|\n| 1 | 22 |\n| 3 ") info)
     (gptel-curl--stream-insert-response t info)
     (let ((once (gptel-ott-text)))
       (gptel-curl--stream-insert-response t info)
       (should (equal once (gptel-ott-text)))))))

(ert-deftest gptel-org-table-test-finish-without-converter ()
  "Ending a stream that has no converter to finish is harmless."
  (gptel-ott-with-buffer
   (let ((info (list :buffer buf
                     :position (point-max-marker)
                     :backend gptel-ott-backend
                     :callback #'gptel-curl--stream-insert-response)))
     (gptel-ott-send '("plain text") info)
     (should (eq 'ok (progn (gptel-curl--stream-insert-response t info) 'ok)))
     (should (string-match-p "plain text" (gptel-ott-text))))))

(ert-deftest gptel-org-table-test-finish-after-full-chunk ()
  "Finishing right after a whole line emits nothing."
  (gptel-ott-with-buffer
   (let ((info (gptel-ott-info buf)))
     (gptel-ott-send '("| A | B |\n|---|---|\n| 1 | 22 |\n") info)
     (let ((before (gptel-ott-text)))
       (gptel-curl--stream-insert-response t info)
       (should (equal before (gptel-ott-text)))))))

(ert-deftest gptel-org-table-test-finish-emits-prose-tail ()
  "The withheld tail of a response that is not a table is emitted too."
  (gptel-ott-with-buffer
   (let ((info (gptel-ott-info buf)))
     ;; The trailing "|" makes the converter withhold the line.
     (gptel-ott-send '("a list:\n\n- one\n- two | three") info)
     (gptel-curl--stream-insert-response t info)
     (should (string-match-p "two | three" (gptel-ott-text))))))

;;;; Aligning a finished response

(ert-deftest gptel-org-table-test-aligns-finished-table ()
  "A finished response has its table aligned."
  (gptel-ott-with-buffer
   (let ((info (gptel-ott-info buf)))
     (gptel-ott-send '("| Region | Sales |\n|---|---:|\n| North | 1200 |\n| S | 9 |\n")
                     info 'finish)
     (gptel-ott-done info)
     (should (equal (gptel-ott-response)
                    (concat "| Region | Sales |\n"
                            "| North  |  1200 |\n"
                            "| S      |     9 |\n"))))))

(ert-deftest gptel-org-table-test-aligns-hline ()
  "A horizontal rule is aligned as a rule."
  (gptel-ott-with-buffer
   (let ((info (gptel-ott-info buf)))
     (gptel-ott-send '("| A | B |\n|---+---|\n| 1 | 22 |\n") info 'finish)
     (gptel-ott-done info)
     (should (equal (gptel-ott-response)
                    (concat "| A |  B |\n"
                            "|---+----|\n"
                            "| 1 | 22 |\n"))))))

(ert-deftest gptel-org-table-test-aligns-table-at-end-without-newline ()
  "A table that is the last thing in the response is aligned.

Its last row has no newline of its own -- the response text stops after
its last pipe, and the newline after that is the separator's -- so the
table ends one character past the response."
  (gptel-ott-with-buffer
   (let ((info (gptel-ott-info buf)))
     (gptel-ott-send '("| A | B |\n|---|---|\n| 1 | 22 |") info 'finish)
     (gptel-ott-done info)
     (should (equal (gptel-ott-response)
                    "| A |  B |\n| 1 | 22 |\n")))))

(ert-deftest gptel-org-table-test-keeps-response-properties ()
  "Aligning a table leaves the response one region, ending at its end.

`org-table-align' rewrites a row by inserting the new one and deleting
the old, so the row it rewrites loses the properties that say it is
response text.  gptel walks a response by them, so a row without them
splits the response in two, and the rows after it are no longer the
response's."
  (gptel-ott-with-buffer
   (let ((info (gptel-ott-info buf)))
     (gptel-ott-send '("| A | B |\n|---|---|\n| 1 | 22 |\n| 333 | 4 |\n")
                     info 'finish)
     (gptel-ott-done info)
     (pcase-let ((`(,beg . ,end) (gptel--get-response-bounds)))
       ;; Every row, and nothing but the rows.
       (should (equal (buffer-substring-no-properties beg end)
                      "|   A |  B |\n|   1 | 22 |\n| 333 |  4 |\n"))
       ;; No holes in the run, and the response ends where it ends.
       (should-not (text-property-not-all beg end 'gptel 'response))
       (should-not (eq (get-text-property end 'gptel) 'response))))))

(ert-deftest gptel-org-table-test-keeps-tool-block-property ()
  "Aligning a table inside a tool call's block keeps the block's property."
  (gptel-ott-with-buffer
   (let* ((info (gptel-ott-info buf))
          (call '(:id "c1" :name "T" :args (:path "p"))))
     (gptel-ott-send '("| A | B |\n|---|---|\n| 1 | 22 |\n") info 'finish)
     ;; Mark the table as a tool call's, the way gptel does while the
     ;; response is still locked.
     (let ((beg (gptel-ott-pos "| A |"))
           (inhibit-read-only t))
       (add-text-properties beg (point-max)
                            (list gptel--tool-block-property call)))
     (gptel-ott-done info)
     (let ((pos (gptel-ott-pos "| 1 |")))
       (should (eq (get-text-property pos gptel--tool-block-property) call))))))

(ert-deftest gptel-org-table-test-align-is-idempotent ()
  "Aligning twice changes nothing the second time."
  (gptel-ott-with-buffer
   (let ((info (gptel-ott-info buf)))
     (gptel-ott-send '("| A | B |\n|---|---|\n| 1 | 22 |\n") info 'finish)
     (gptel-ott-done info)
     (let ((once (gptel-ott-text)))
       (gptel-org--align-response-tables
        (car (gptel--get-response-bounds)) (cdr (gptel--get-response-bounds)))
       (should (equal once (gptel-ott-text)))))))

(ert-deftest gptel-org-table-test-skips-user-table ()
  "A table that was in the buffer before the response is left alone."
  (gptel-ott-with-buffer
   (goto-char (point-max))
   (insert "| x | y |\n| 1 | 2 |\n\n")
   (let ((info (gptel-ott-info buf)))
     (gptel-ott-send '("| A | B |\n|---|---|\n| 1 | 22 |\n") info 'finish)
     (gptel-ott-done info)
     (should (string-match-p "^| x | y |\n| 1 | 2 |$" (gptel-ott-text)))
     (should (string-match-p "^| 1 | 22 |$" (gptel-ott-text))))))

(ert-deftest gptel-org-table-test-skips-table-in-src-block ()
  "A table inside a source block is not aligned."
  (gptel-ott-with-buffer
   (let ((info (gptel-ott-info buf)))
     (gptel-ott-send '("#+begin_src text\n| A | B |\n| 1 | 22 |\n#+end_src\n")
                     info 'finish)
     (gptel-ott-done info)
     (should (string-match-p "^| A | B |$" (gptel-ott-text))))))

(ert-deftest gptel-org-table-test-aligns-after-block-text ()
  "Block markers that are only text do not stop later tables aligning.

A session file is full of them: inside an example, inside a source
block, in the middle of a tool call's arguments.  Counting them by hand
makes the count drift by one where a marker is text rather than a block,
and once it does, every later line of the buffer looks like the inside
of a block.  Org tells the two apart, so a row is a row where
`org-at-table-p' says it is."
  (gptel-ott-with-buffer
   (goto-char (point-max))
   ;; An example block containing an unmatched block marker as text: a
   ;; counter that does not know what an example block is now thinks the
   ;; rest of the buffer is inside a block.
   (insert "#+begin_example\n#+begin_reasoning\n#+end_example\n\n")
   (let ((info (gptel-ott-info buf)))
     (gptel-ott-send '("| A | B |\n|---|---|\n| 1 | 22 |\n") info 'finish)
     (gptel-ott-done info)
     (should (equal (gptel-ott-response) "| A |  B |\n| 1 | 22 |\n")))))

(ert-deftest gptel-org-table-test-aligns-past-a-tool-block ()
  "A table after a tool call's block is aligned.

Tool call blocks are special blocks, not code: a table after one is a
table, and a table inside one is one too."
  (gptel-ott-with-buffer
   (let ((info (gptel-ott-info buf)))
     (gptel-ott-send '("#+begin_tool (Read :path \"p\")\nresult\n#+end_tool\n\n\
| A | B |\n|---|---|\n| 1 | 22 |\n")
                     info 'finish)
     (gptel-ott-done info)
     (should (string-match-p "^| 1 | 22 |$" (gptel-ott-text))))))

(ert-deftest gptel-org-table-test-skips-table-past-the-response ()
  "A table that runs past the end of the response is not aligned."
  (gptel-ott-with-buffer
   (erase-buffer)
   (insert "| A | B |\n| 1 | 22 |\n| 333 | 4 |\n")
   ;; Only the first two rows are the response's.
   (gptel-org--align-response-tables 1 (gptel-ott-pos "| 333 |"))
   (should (equal (gptel-ott-text)
                  "| A | B |\n| 1 | 22 |\n| 333 | 4 |\n"))))

(ert-deftest gptel-org-table-test-custom-off ()
  "With `gptel-org-align-tables' off, nothing is aligned."
  (gptel-ott-with-buffer
   (let ((gptel-org-align-tables nil)
         (info (gptel-ott-info buf)))
     (gptel-ott-send '("| A | B |\n|---|---|\n| 1 | 22 |\n") info 'finish)
     (gptel-ott-done info)
     (should (equal (gptel-ott-response) "| A | B |\n| 1 | 22 |\n")))))

(ert-deftest gptel-org-table-test-narrowed-buffer ()
  "A narrowed buffer is aligned, and stays narrowed."
  (gptel-ott-with-buffer
   (let ((info (gptel-ott-info buf)))
     (gptel-ott-send '("| A | B |\n|---|---|\n| 1 | 22 |\n") info 'finish)
     (let ((beg (gptel-ott-pos "| A |")))
       (narrow-to-region beg (point-max))
       (gptel-ott-done info)
       (should (= (point-min) beg))
       (should (equal (gptel-ott-response) "| A |  B |\n| 1 | 22 |\n"))))))

(ert-deftest gptel-org-table-test-aborted-response ()
  "An aborted response keeps what arrived whole, and does not signal."
  (gptel-ott-with-buffer
   (let ((info (gptel-ott-info buf)))
     (gptel-ott-send '("| A | B |\n|---|---|\n| 1 ") info)
     (should (eq 'ok (progn (gptel--handle-abort (gptel-ott-fsm info)) 'ok)))
     ;; The row that was still arriving is not emitted: half a row is not
     ;; a row, and an aborted response has no more coming.
     (should (equal (gptel-ott-response) "| A | B |\n")))))

(ert-deftest gptel-org-table-test-markdown-unaffected ()
  "A Markdown response is left alone."
  (skip-unless (require 'markdown-mode nil t))
  (let ((buffer (generate-new-buffer " *gptel-org-table-markdown*")))
    (unwind-protect
        (with-current-buffer buffer
          (markdown-mode)
          (insert "# prompt\n\nquestion\n\n")
          (setq-local gptel-mode t)
          (setq-local gptel-backend gptel-ott-backend)
          (setq-local gptel--tool-blocks nil)
          (setq-local gptel--tool-block-timer nil)
          (let ((info (gptel-ott-info buffer)))
            (gptel-ott-send '("| A | B |\n|---|---|\n| 1 | 22 |\n") info)
            (gptel-ott-done info)
            (should (string-match-p "^| A | B |$" (gptel-ott-text)))))
      (kill-buffer buffer))))

;;;; The hook contract

(ert-deftest gptel-org-table-test-status-completed ()
  "`gptel-response-status' says how the response ended."
  (gptel-ott-with-buffer
   (let* ((info (gptel-ott-info buf))
          (seen nil)
          (fn (lambda (&rest _) (setq seen gptel-response-status))))
     (gptel-ott-send '("hello") info 'finish)
     (add-hook 'gptel-post-response-functions fn)
     (unwind-protect (gptel-ott-done info)
       (remove-hook 'gptel-post-response-functions fn))
     (should (eq seen 'completed)))))

(ert-deftest gptel-org-table-test-status-aborted ()
  "`gptel-response-status' is `aborted' when the request was stopped."
  (gptel-ott-with-buffer
   (let* ((info (gptel-ott-info buf))
          (seen nil)
          (fn (lambda (&rest _) (setq seen gptel-response-status))))
     (gptel-ott-send '("hello") info)
     (add-hook 'gptel-post-response-functions fn)
     (unwind-protect (gptel--handle-abort (gptel-ott-fsm info))
       (remove-hook 'gptel-post-response-functions fn))
     (should (eq seen 'aborted)))))

(ert-deftest gptel-org-table-test-hook-failure-isolated ()
  "A post-response function that signals does not stop the others."
  (gptel-ott-with-buffer
   (let* ((info (gptel-ott-info buf))
          (reached nil)
          (bad (lambda (&rest _) (error "boom")))
          (good (lambda (&rest _) (setq reached t))))
     (gptel-ott-send '("hello") info 'finish)
     (add-hook 'gptel-post-response-functions bad -80)
     (add-hook 'gptel-post-response-functions good 80)
     (unwind-protect (gptel-ott-done info)
       (remove-hook 'gptel-post-response-functions bad)
       (remove-hook 'gptel-post-response-functions good))
     (should reached))))

(provide 'gptel-org-table-test)
;;; gptel-org-table-test.el ends here
