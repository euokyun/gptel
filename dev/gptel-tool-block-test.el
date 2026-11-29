;;; gptel-tool-block-test.el --- Tests for the tool call block lifecycle -*- lexical-binding: t -*-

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

;; ERT tests for the blocks gptel inserts for a tool call -- `#+begin_tool'
;; in Org buffers, a fenced block elsewhere -- over the whole of a call's
;; life: the block is in the buffer before the tool runs, its header counts
;; while the call runs and says how it ended, and its body is written once,
;; when the result is in.  A call that does not finish cleanly says so in
;; the same block: it timed out, its request was aborted, its tool signed.
;; The fenced form, folding, the confirmation path and what a save in the
;; middle of a call leaves on disk are covered too.
;;
;; No network and no LLM: the request state machine is hand-built, its
;; handlers are driven directly, and the tools are made for the test.
;;
;; These live in `dev' rather than in `test', because `test' is the
;; gptel-test submodule: a file there belongs to another repository and
;; cannot be committed with the code it tests.  Run them from the checkout
;; with
;;
;;   emacs --batch -Q -L . -L <markdown-mode> -l dev/gptel-tool-block-test.el \
;;     --eval '(ert-run-tests-batch-and-exit)'
;;
;; or one test at a time by naming it, e.g.
;;
;;   ... --eval '(ert-run-tests-batch-and-exit "gptel-tool-block-test-abort")'

;;; Code:

(require 'ert)
(require 'cl-lib)
(require 'gptel)
(require 'gptel-openai)
(require 'gptel-org)
(require 'org)
(require 'markdown-mode nil t)

(declare-function markdown-mode "markdown-mode")

;;;; A request state machine with no network

(defconst gptel-tool-block-test-backend
  (gptel-make-openai "block-test" :host "localhost" :stream t
                     :models '((m1 :capabilities nil)))
  "Backend for the tests: streaming, on localhost, never contacted.")

(defconst gptel-tool-block-test-transitions
  `((TOOL . ((t . TRET)))
    (TRET . ((,#'gptel--error-p . ERRS)
             (t . DONE))))
  "State transitions for the tests, as `gptel-send--transitions' but short.

Only the states a dispatched tool call passes through are here: the
request is put in TOOL, and the results take it to DONE.  The terminal
states have no entry, so a request that ended cannot transition again,
see `gptel--fsm-transition'.")

(defconst gptel-tool-block-test-handlers
  `((TOOL ,#'gptel--handle-tool-use)
    (TRET ,#'gptel--handle-post-tool ,#'gptel--handle-tool-result)
    (DONE ,#'gptel--handle-post-insert ,#'gptel--fsm-last)
    (ERRS ,#'gptel--handle-error)
    (ABRT ,#'gptel--handle-abort))
  "Handlers for the tests, as `gptel-send--handlers' without the network.

They are the real ones: what is being tested is what they make of a
call, so replacing them would test nothing.")

(defconst gptel-tool-block-test-open-regexp "^#\\+begin_tool\\|^``` tool"
  "Regexp matching the first line of a tool call block, in either form.")

(defun gptel-tool-block-test-make-buffer (&optional mode)
  "Return a new response buffer in MODE, or Org, ready for a tool call.

The buffer holds a prompt, has `gptel-mode' on with the test backend,
and no tool call block of its own yet."
  (let ((buffer (generate-new-buffer " *gptel-tool-block-test*")))
    (with-current-buffer buffer
      (funcall (or mode #'org-mode))
      (insert "* prompt\n")
      (setq-local gptel-mode t)
      (setq-local gptel-backend gptel-tool-block-test-backend)
      (setq-local gptel--tool-blocks nil)
      (setq-local gptel--tool-block-timer nil))
    buffer))

(defun gptel-tool-block-test-quit (buffer)
  "Cancel BUFFER's tool block timer, then kill BUFFER."
  (when (buffer-live-p buffer)
    (with-current-buffer buffer
      (gptel--tool-block-unschedule)
      (set-buffer-modified-p nil))
    (kill-buffer buffer)))

(defmacro gptel-tool-block-test-with-buffer (mode &rest body)
  "Run BODY with `buf' bound to a fresh response buffer in MODE.
MODE nil means Org.  The buffer and its timer are cleaned up
afterwards, whether BODY returns or signals."
  (declare (indent 1))
  `(let ((buf (gptel-tool-block-test-make-buffer ,mode)))
     (unwind-protect (progn ,@body)
       (gptel-tool-block-test-quit buf))))

(defun gptel-tool-block-test-tool (name function &rest plist)
  "Return a tool called NAME that runs FUNCTION, with PLIST properties.

The tool takes one string argument, \"path\", which is what the calls
in these tests pass."
  (apply #'gptel-make-tool
         :name name :category "test" :function function
         :description (format "Test tool %s." name)
         :args (list (list :name "path" :type 'string
                           :description "a path"))
         plist))

(defun gptel-tool-block-test-dispatch (buffer tools tool-use &rest extra)
  "Dispatch TOOL-USE into BUFFER, from the TOOL state, and return its FSM.

TOOLS are the tool specs the calls name, and EXTRA is spliced into the
request state as it is built, for the keys a test needs -- an :error
saying why the request ends, say.  Nothing leaves the machine: the
state is hand-built, its callback inserts into BUFFER the way a
streamed response would, and the tools are the caller's own.  The FSM
returned is in whatever state the calls took it to."
  (with-current-buffer buffer
    (let* ((info (append
                  (list :buffer buffer
                        :position (point-max-marker)
                        :backend gptel-tool-block-test-backend
                        :data (list :messages [])
                        :tools tools
                        :tool-use tool-use
                        :callback #'gptel-curl--stream-insert-response)
                  extra))
           (fsm (gptel-make-fsm :table gptel-tool-block-test-transitions
                                :handlers gptel-tool-block-test-handlers
                                :info info)))
      (setf (gptel-fsm-state fsm) 'TOOL)
      (gptel--handle-tool-use fsm)
      fsm)))

;;;; Reading what the block says

(defun gptel-tool-block-test-line-bounds (buffer regexp n)
  "Return the (BEG . END) bounds of the Nth line of BUFFER matching REGEXP.

N counts from zero.  Return nil if there is no such line."
  (with-current-buffer buffer
    (save-excursion
      (goto-char (point-min))
      (let ((bounds nil))
        (dotimes (_ (1+ n))
          (setq bounds (when (re-search-forward regexp nil t)
                         (cons (line-beginning-position)
                               (line-end-position)))))
        bounds))))

(defun gptel-tool-block-test-header (buffer &optional n)
  "Return the text of the Nth tool call block's header line in BUFFER.

N counts from zero and defaults to the first block.  Text properties
are stripped: what is asserted about a header is what the reader sees."
  (when-let* ((bounds (gptel-tool-block-test-line-bounds
                       buffer gptel-tool-block-test-open-regexp (or n 0))))
    (with-current-buffer buffer
      (buffer-substring-no-properties (car bounds) (cdr bounds)))))

(defun gptel-tool-block-test-block (buffer &optional n)
  "Return the text of the Nth tool call block in BUFFER, header to end line.

N counts from zero.  Return nil if the block does not close, which is
how a block missing its end line shows up here.  The search for the end
line starts on the line after the header, because outside Org the
header is itself a fence."
  (when-let* ((start (car-safe
                      (gptel-tool-block-test-line-bounds
                       buffer gptel-tool-block-test-open-regexp (or n 0)))))
    (with-current-buffer buffer
      (save-excursion
        (goto-char start)
        (forward-line 1)
        (when (re-search-forward
               (concat "^" (regexp-quote (gptel--tool-block-end-line))) nil t)
          (buffer-substring-no-properties start (line-end-position)))))))

(defun gptel-tool-block-test-text (buffer)
  "Return the text of BUFFER, without its text properties."
  (with-current-buffer buffer
    (substring-no-properties (buffer-string))))

(defun gptel-tool-block-test-balanced-p (buffer)
  "Return non-nil if every tool call block in BUFFER is closed.

A closed block is what keeps the rest of the buffer from being read as
its body, by Org or by the next request."
  (with-current-buffer buffer
    (let ((opens 0) (ends 0))
      (save-excursion
        (goto-char (point-min))
        (while (re-search-forward gptel-tool-block-test-open-regexp nil t)
          (cl-incf opens))
        (goto-char (point-min))
        (while (re-search-forward
                (concat "^" (regexp-quote (gptel--tool-block-end-line)) "$")
                nil t)
          (cl-incf ends)))
      (and (> opens 0) (= opens ends)))))

(defun gptel-tool-block-test-line-of (buffer needle)
  "Return the position of the beginning of BUFFER's line holding NEEDLE."
  (with-current-buffer buffer
    (save-excursion
      (goto-char (point-min))
      (when (search-forward needle nil t)
        (line-beginning-position)))))

(defun gptel-tool-block-test-folded-p (buffer position)
  "Return non-nil if POSITION in BUFFER is hidden by a fold of its block."
  (with-current-buffer buffer
    (save-excursion
      (goto-char position)
      (and (fboundp 'org-fold-folded-p)
           (org-fold-folded-p (point) 'block)))))

(defun gptel-tool-block-test-folded-lines (buffer)
  "Return the lines of BUFFER that a fold hides, without text properties."
  (with-current-buffer buffer
    (save-excursion
      (goto-char (point-min))
      (let (lines)
        (while (not (eobp))
          (when (gptel-tool-block-test-folded-p buffer (point))
            (push (buffer-substring-no-properties
                   (line-beginning-position) (line-end-position))
                  lines))
          (forward-line 1))
        (nreverse lines)))))

;;;; A call that runs and returns

(ert-deftest gptel-tool-block-test-sync-call ()
  "A synchronous call is in the buffer before it runs, and filled in after.

The block is inserted when the call is dispatched, not when it
returns, so a synchronous tool is seen while it runs instead of a
block that appears with the result already in it.  The header counts
while the call runs and ends with the duration once it has returned;
the body is written once, when the result is in."
  (gptel-tool-block-test-with-buffer nil
    (let* ((gptel-tool-block-refresh-interval nil) ;one count, no ticking
           (seen nil)
           (tool (gptel-tool-block-test-tool
                  "Sync"
                  (lambda (path)
                    (setq seen (gptel-tool-block-test-text buf))
                    (sleep-for 1.05)    ;long enough to earn a duration
                    (format "sync-out %s" path))
                  :async nil :timeout 30))
           (fsm (gptel-tool-block-test-dispatch
                 buf (list tool)
                 (list (list :id "s1" :name "Sync" :args '(:path "p"))))))
      ;; What the tool itself saw: the block, counting, with no result.
      (should seen)
      (should (string-match-p
               "#\\+begin_tool (Sync :path \"p\") [0-9]+/30s\n" seen))
      (should-not (string-match-p "sync-out" seen))
      ;; What the buffer holds now: the body in, a duration on the header.
      (let* ((header (gptel-tool-block-test-header buf))
             (seconds (and (string-match " \\([0-9]+\\)s\\'" header)
                           (string-to-number (match-string 1 header)))))
        (should (string-prefix-p "#+begin_tool (Sync :path \"p\")" header))
        (should (and seconds (>= seconds 1)))
        (should-not (string-match-p "/30s" header))) ;the count is gone
      (should (equal (gptel-tool-block-test-block buf)
                     (concat (gptel-tool-block-test-header buf)
                             "\n(:name \"Sync\" :args (:path \"p\"))\n\n"
                             "sync-out p\n#+end_tool")))
      (should (gptel-tool-block-test-balanced-p buf))
      (should (eq 'DONE (gptel-fsm-state fsm))))))

(ert-deftest gptel-tool-block-test-async-count ()
  "A running call counts up in its header, out of its own limit.

While an asynchronous call runs, its header reads \"7/120s\": the
seconds elapsed out of the seconds allowed, so that a call with no
limit and a slow one can be told apart at a glance.  Text that streams
in after the block was inserted -- the rest of the response, a turn
that began with a call -- lands after the block's end line and leaves
its body alone."
  (gptel-tool-block-test-with-buffer nil
    (let* ((deliver nil)
           (tool (gptel-tool-block-test-tool
                  "Slow" (lambda (cb _path) (setq deliver cb))
                  :async t :timeout 120))
           (fsm (gptel-tool-block-test-dispatch
                 buf (list tool)
                 (list (list :id "a1" :name "Slow" :args '(:path "p")))))
           (info (gptel-fsm-info fsm)))
      (should (timerp (buffer-local-value 'gptel--tool-block-timer buf)))
      (let* ((header (gptel-tool-block-test-header buf))
             (counts (and (string-match
                           "#\\+begin_tool (Slow :path \"p\") \
\\([0-9]+\\)/\\([0-9]+\\)s\\'"
                           header)
                          (list (match-string 1 header)
                                (match-string 2 header)))))
        (should (equal '("0" "120") counts)))
      (sleep-for 2.1)                   ;let the tick timer run
      (let* ((header (gptel-tool-block-test-header buf))
             (elapsed (and (string-match "\\([0-9]+\\)/120s\\'" header)
                           (string-to-number (match-string 1 header)))))
        (should (and elapsed (>= elapsed 1))))
      ;; The rest of the response arrives while the call is still running.
      (funcall (plist-get info :callback) "the rest of the response\n" info)
      (should (string-match-p "#\\+end_tool\nthe rest of the response"
                              (gptel-tool-block-test-text buf)))
      ;; and the block is still the empty one it was inserted as.
      (should (equal (gptel-tool-block-test-block buf)
                     (concat (gptel-tool-block-test-header buf)
                             "\n\n#+end_tool")))
      (funcall deliver "slow-out")
      (should (string-match-p
               "slow-out\n#\\+end_tool\nthe rest of the response"
               (gptel-tool-block-test-text buf)))
      (should (gptel-tool-block-test-balanced-p buf))
      (should (eq 'DONE (gptel-fsm-state fsm))))))

;;;; Several calls in one message

(ert-deftest gptel-tool-block-test-concurrent-calls ()
  "Two calls in one message get a block each, and their own result each.

The blocks are inserted in the order the calls were made, and each is
matched to its own result by name and arguments -- a message with two
calls is where a block filled by whichever result arrived first would
show.  A call's header is final as soon as that call returns, even
while a slower call in the same message is still counting, but the
bodies wait for the message: they are written together, once."
  (gptel-tool-block-test-with-buffer nil
    (let* ((deliver-alpha nil) (deliver-beta nil)
           (alpha (gptel-tool-block-test-tool
                   "Alpha" (lambda (cb _path) (setq deliver-alpha cb))
                   :async t :timeout 60))
           (beta (gptel-tool-block-test-tool
                  "Beta" (lambda (cb _path) (setq deliver-beta cb))
                  :async t :timeout 60))
           (fsm (gptel-tool-block-test-dispatch
                 buf (list alpha beta)
                 (list (list :id "c1" :name "Alpha" :args '(:path "p"))
                       (list :id "c2" :name "Beta" :args '(:path "q"))))))
      (should (= 2 (length (buffer-local-value 'gptel--tool-blocks buf))))
      (should (string-prefix-p "#+begin_tool (Alpha :path \"p\")"
                               (gptel-tool-block-test-header buf 0)))
      (should (string-prefix-p "#+begin_tool (Beta :path \"q\")"
                               (gptel-tool-block-test-header buf 1)))
      ;; Beta returns first: its header stops counting, Alpha's does not.
      (funcall deliver-beta "beta-out")
      (should (string-match-p "/60s\\'"
                              (gptel-tool-block-test-header buf 0)))
      (should-not (string-match-p "/60s\\'"
                                  (gptel-tool-block-test-header buf 1)))
      (should-not (string-match-p "beta-out"
                                  (gptel-tool-block-test-text buf)))
      (funcall deliver-alpha "alpha-out")
      ;; Each body holds its own result, and only its own.
      (should (string-match-p "alpha-out"
                              (gptel-tool-block-test-block buf 0)))
      (should-not (string-match-p "beta-out"
                                  (gptel-tool-block-test-block buf 0)))
      (should (string-match-p "beta-out" (gptel-tool-block-test-block buf 1)))
      (should-not (string-match-p "alpha-out"
                                  (gptel-tool-block-test-block buf 1)))
      (should (gptel-tool-block-test-balanced-p buf))
      (should (eq 'DONE (gptel-fsm-state fsm)))
      (should-not (buffer-local-value 'gptel--tool-blocks buf)))))

;;;; Calls that do not finish cleanly

(ert-deftest gptel-tool-block-test-timeout ()
  "A call that runs into its time limit says so in its block.

The timeout is reported as the call's result, so the block is filled
in like any other -- but the header replaces the count with what
became of the call, and the body carries the timeout as the model will
read it."
  (gptel-tool-block-test-with-buffer nil
    (let* ((tool (gptel-tool-block-test-tool
                  "Never" (lambda (_cb _path) nil) :async t :timeout 1))
           (fsm (gptel-tool-block-test-dispatch
                 buf (list tool)
                 (list (list :id "t1" :name "Never" :args '(:path "p")))))
           (call (car (plist-get (gptel-fsm-info fsm) :tool-use))))
      (should (string-match-p "/1s\\'" (gptel-tool-block-test-header buf)))
      (sleep-for 1.4)                   ;let the limit run out
      (should (eq t (plist-get call :timed-out)))
      (should (eq t (plist-get call :error)))
      (let ((header (gptel-tool-block-test-header buf)))
        (should (string-suffix-p "timed out" header))
        (should-not (string-match-p "/1s\\'" header)))
      (should (string-match-p "timed out after 1 seconds"
                              (gptel-tool-block-test-block buf)))
      (should (gptel-tool-block-test-balanced-p buf))
      (should (eq 'DONE (gptel-fsm-state fsm))))))

(ert-deftest gptel-tool-block-test-abort ()
  "A call whose request ends first gets a closed block, saying so.

Nothing will ever deliver the result of a call that was running when
its request was aborted, so `gptel--close-tool-blocks' closes the
block from the request's terminal state instead of leaving it as a
header over an empty body.  The header stops counting and says
\"aborted\", the body says the call did not finish and why, the call is
given a result so nothing waits for one, and the block is balanced."
  (gptel-tool-block-test-with-buffer nil
    (let* ((tool (gptel-tool-block-test-tool
                  "Slow" (lambda (_cb _path) nil) :async t :timeout 600))
           (fsm (gptel-tool-block-test-dispatch
                 buf (list tool)
                 (list (list :id "b1" :name "Slow" :args '(:path "p")))
                 :error "the user aborted the request"))
           (call (car (plist-get (gptel-fsm-info fsm) :tool-use))))
      (should (gptel--tool-call-running-p call))
      (should (string-match-p "/600s\\'" (gptel-tool-block-test-header buf)))
      (should-not (string-match-p "did not finish"
                                  (gptel-tool-block-test-text buf)))
      (gptel--fsm-transition fsm 'ABRT)
      (should (eq 'ABRT (gptel-fsm-state fsm)))
      (should (string-suffix-p "aborted" (gptel-tool-block-test-header buf)))
      (should (string-match-p "did not finish"
                              (gptel-tool-block-test-block buf)))
      (should (string-match-p "the user aborted the request"
                              (gptel-tool-block-test-block buf)))
      (should (gptel-tool-block-test-balanced-p buf))
      (should (plist-get call :result))
      (should-not (gptel--tool-call-running-p call))
      (should-not (buffer-local-value 'gptel--tool-blocks buf))
      (should-not (buffer-local-value 'gptel--tool-block-timer buf)))))

(ert-deftest gptel-tool-block-test-tool-signals ()
  "A tool that signals gets an error block, and the request moves on.

Tool functions run inside gptel's callbacks, so a signal from one
cannot reach the user: it becomes the call's result and the block is
filled in with it.  The header says \"error\" where it would say the
duration, and marks it so that it is not read as a normal result."
  (gptel-tool-block-test-with-buffer nil
    (let* ((tool (gptel-tool-block-test-tool
                  "Boom" (lambda (_path) (error "the tool gave up"))
                  :async nil))
           (fsm (gptel-tool-block-test-dispatch
                 buf (list tool)
                 (list (list :id "e1" :name "Boom" :args '(:path "p")))))
           (call (car (plist-get (gptel-fsm-info fsm) :tool-use))))
      (should (plist-get call :failed))
      (should (string-suffix-p "error" (gptel-tool-block-test-header buf)))
      (should (string-match-p "the tool gave up"
                              (gptel-tool-block-test-block buf)))
      (let ((bounds (gptel-tool-block-test-line-bounds
                     buf gptel-tool-block-test-open-regexp 0)))
        (should (eq 'error
                    (with-current-buffer buf
                      (get-text-property (1- (cdr bounds)) 'face)))))
      (should (gptel-tool-block-test-balanced-p buf))
      (should (eq 'DONE (gptel-fsm-state fsm))))))

;;;; The confirmation path

(ert-deftest gptel-tool-block-test-confirm-path ()
  "A call run from the confirmation prompt is in the buffer as it runs.

With `gptel-confirm-tool-calls' non-nil a call is not run when it is
dispatched: it is held back for the user, and `gptel--accept-tool-calls'
stamps and shows it before it runs, in that order, the same as a call
that was never held back.  What the tool captures of the buffer while
it runs is the assertion: the block, counting, with no result in it."
  (gptel-tool-block-test-with-buffer nil
    (let* ((gptel-confirm-tool-calls t)
           (seen nil)
           (tool (gptel-tool-block-test-tool
                  "Confirm"
                  (lambda (_path)
                    (setq seen (gptel-tool-block-test-text buf))
                    "confirmed-out")
                  :async nil :timeout 20))
           (call (list :id "k1" :name "Confirm" :args '(:path "p"))))
      (let* ((fsm (gptel-tool-block-test-dispatch buf (list tool)
                                                 (list call)))
             (ov (with-current-buffer buf
                   (cl-find-if (lambda (o) (overlay-get o 'gptel-tool))
                               (overlays-in (point-min) (point-max))))))
        ;; Held back: the tool has not run and there is no block yet.
        (should (plist-get (gptel-fsm-info fsm) :tool-pending))
        (should (eq 'TOOL (gptel-fsm-state fsm)))
        (should-not seen)
        (should-not (gptel-tool-block-test-header buf))
        (should ov)
        ;; The user accepts, from the overlay the prompt left in the buffer.
        (gptel--accept-tool-calls (overlay-get ov 'gptel-tool) ov)
        (should seen)
        (should (string-match-p "#\\+begin_tool (Confirm :path \"p\") \
[0-9]+/20s\n"
                                seen))
        (should-not (string-match-p "confirmed-out" seen))
        (should (string-match-p "confirmed-out"
                                (gptel-tool-block-test-block buf)))
        (should-not (gptel-tool-block-test-header buf 1)) ;one block, not two
        (should-not (string-match-p "(Confirm \"p\")" ;the prompt is gone
                                    (gptel-tool-block-test-text buf)))
        (should (gptel-tool-block-test-balanced-p buf))
        (should (eq 'DONE (gptel-fsm-state fsm)))))))

;;;; The fenced form outside Org

(ert-deftest gptel-tool-block-test-markdown-fence ()
  "Outside Org a call is a fenced block, and gptel reads it back as one.

The block opens with \"``` tool (Name :arg \\\"x\\\")\" and closes with a bare
fence.  Both fences carry the `gptel' property `ignore', so neither is
sent to the LLM as text, and the body carries `(tool . ID)', which is
how the result is found again when the session is restored."
  (skip-unless (fboundp 'markdown-mode))
  (gptel-tool-block-test-with-buffer #'markdown-mode
    (let* ((deliver nil)
           (tool (gptel-tool-block-test-tool
                  "Slow" (lambda (cb _path) (setq deliver cb))
                  :async t :timeout 60))
           (fsm (gptel-tool-block-test-dispatch
                 buf (list tool)
                 (list (list :id "m1" :name "Slow" :args '(:path "p")))))
           (header (gptel-tool-block-test-line-bounds
                    buf gptel-tool-block-test-open-regexp 0))
           (fence (gptel-tool-block-test-line-bounds buf "^```$" 0)))
      (should (string-match-p "\\```` tool (Slow :path \"p\") [0-9]+/60s\\'"
                              (gptel-tool-block-test-header buf)))
      (should (eq 'ignore (with-current-buffer buf
                            (get-text-property (car header) 'gptel))))
      (should fence)
      (should (eq 'ignore (with-current-buffer buf
                            (get-text-property (car fence) 'gptel))))
      (funcall deliver "markdown-out")
      (should (string-match-p "(:name \"Slow\" :args (:path \"p\"))\n\n\
markdown-out\n```\\'"
                              (gptel-tool-block-test-block buf)))
      (should (equal '(tool . "m1")
                     (with-current-buffer
                         buf
                       (get-text-property
                        (gptel-tool-block-test-line-of buf "markdown-out")
                        'gptel))))
      (should (gptel-tool-block-test-balanced-p buf))
      (should (eq 'DONE (gptel-fsm-state fsm))))))

;;;; Folding

(ert-deftest gptel-tool-block-test-folding ()
  "A finished block is folded and a running one is not, and the user wins.

Folding is what happens to a block once the result is in: a block that
is still being written would otherwise fold under the reader as its
body arrives.  What folds it hides the block rather than toggling it,
so a block the user (or `org-fold-hide-block-all' in `gptel-mode-hook')
folded while the call ran does not open when the result arrives."
  (skip-unless (fboundp 'org-fold-folded-p))
  (gptel-tool-block-test-with-buffer nil
    (let* ((deliver nil)
           (tool (gptel-tool-block-test-tool
                  "Slow" (lambda (cb _path) (setq deliver cb))
                  :async t :timeout 60))
           (fsm (gptel-tool-block-test-dispatch
                 buf (list tool)
                 (list (list :id "f1" :name "Slow" :args '(:path "p"))))))
      (sleep-for 1.1)
      (should-not (gptel-tool-block-test-folded-lines buf))
      (funcall deliver "folded-out")
      (should (gptel-tool-block-test-folded-lines buf))
      (should (gptel-tool-block-test-folded-p
               buf (gptel-tool-block-test-line-of buf "folded-out")))
      ;; the body is folded, not lost
      (should (string-match-p "\nfolded-out\n"
                              (gptel-tool-block-test-text buf)))
      (should (eq 'DONE (gptel-fsm-state fsm)))))
  ;; The same call, with the block folded by the user while it runs.
  (gptel-tool-block-test-with-buffer nil
    (let* ((deliver nil)
           (tool (gptel-tool-block-test-tool
                  "Slow" (lambda (cb _path) (setq deliver cb))
                  :async t :timeout 60))
           (fsm (gptel-tool-block-test-dispatch
                 buf (list tool)
                 (list (list :id "f2" :name "Slow" :args '(:path "p"))))))
      (sleep-for 1.1)
      (with-current-buffer buf (org-fold-hide-block-all))
      (should (gptel-tool-block-test-folded-p
               buf (gptel-tool-block-test-line-of buf "#+end_tool")))
      (funcall deliver "kept-out")
      (should (string-match-p "kept-out" (gptel-tool-block-test-text buf)))
      (should (gptel-tool-block-test-folded-p
               buf (gptel-tool-block-test-line-of buf "kept-out")))
      (should (gptel-tool-block-test-balanced-p buf))
      (should (eq 'DONE (gptel-fsm-state fsm))))))

;;;; Saving in the middle of a call

(ert-deftest gptel-tool-block-test-save-and-revisit ()
  "A save in the middle of a call leaves a file that reads back right.

The running block is written out closed -- its end line is in the
buffer from the start -- while only the blocks of finished calls are
recorded in `GPTEL_BOUNDS', since a running call has no result to
restore.  Visiting the file again brings the bound back, and the two
functions that prepare an Org buffer for the next request work on what
the file holds."
  (let* ((file (make-temp-file "gptel-tool-block-test" nil ".org"))
         (gptel-autosave nil)
         (saved nil)
         (quick (gptel-tool-block-test-tool
                 "Quick" (lambda (_path) "quick-out") :async nil))
         (slow (gptel-tool-block-test-tool
                "Slow" (lambda (_cb _path) nil) :async t :timeout 600))
         (buf nil)
         (visit nil))
    (unwind-protect
        (progn
          (with-temp-file file (insert "#+title: tool blocks\n\n* prompt\n"))
          (setq buf (find-file-noselect file))
          (with-current-buffer buf
            (goto-char (point-max))
            (setq-local gptel-backend gptel-tool-block-test-backend)
            (gptel-mode 1)
            ;; A finished call first, so that there is a session to restore.
            (gptel-tool-block-test-dispatch
             buf (list quick)
             (list (list :id "q1" :name "Quick" :args '(:path "p"))))
            (setq saved (alist-get 'tool (gptel--get-buffer-bounds)))
            (basic-save-buffer)
            (should (with-temp-buffer
                      (insert-file-contents file)
                      (string-match-p "GPTEL_BOUNDS" (buffer-string))))
            ;; A second call, still running when the file is saved again.
            (goto-char (point-max))
            (let ((fsm (gptel-tool-block-test-dispatch
                        buf (list slow)
                        (list (list :id "s1" :name "Slow"
                                    :args '(:path "p"))))))
              (sleep-for 1.1)
              (should (string-match-p "#\\+begin_tool (Slow"
                                      (gptel-tool-block-test-text buf)))
              (basic-save-buffer)
              (with-temp-buffer     ;what is on disk
                (insert-file-contents file)
                (should (= 2 (how-many "#\\+begin_tool"
                                       (point-min) (point-max))))
                (should (= 2 (how-many "#\\+end_tool"
                                       (point-min) (point-max))))
                (should-not (string-match-p "did not finish"
                                            (buffer-string))))
              ;; Only the finished call is recorded: a running one has no
              ;; result to restore, and the block it is shown in is not one.
              (setq saved (alist-get 'tool (gptel--get-buffer-bounds)))
              (should (= 1 (length saved)))
              ;; The request ends before the call does.
              (gptel--fsm-transition fsm 'ABRT)
              (should (string-match-p "did not finish"
                                      (gptel-tool-block-test-text buf)))
              (should (= 2 (length (alist-get
                                    'tool (gptel--get-buffer-bounds)))))))
          ;; Kill the buffer so that the file is read again from disk.
          (gptel-tool-block-test-quit buf)
          (setq buf nil)
          (setq visit (find-file-noselect file))
          (with-current-buffer visit
            (goto-char (point-max))
            (should (progn (org-element-parse-buffer 'element) t))
            (should (string-match-p "tool"
                                    (prin1-to-string
                                     (org-element-parse-buffer 'element))))
            (setq-local gptel-backend gptel-tool-block-test-backend)
            (gptel-mode 1)
            (should gptel-mode)
            ;; The finished block's bound is restored as it was saved.
            (should (equal (alist-get 'tool (gptel--get-buffer-bounds))
                           saved))
            (goto-char (point-min))
            (should (text-property-search-forward
                     'gptel (cons 'tool (nth 2 (car saved))) t))
            ;; and what the next request makes of the file.
            (should (with-temp-buffer
                      (insert (with-current-buffer
                                  visit
                                (save-restriction
                                  (widen)
                                  (buffer-substring-no-properties
                                   (point-min) (point-max)))))
                      (let ((major-mode 'org-mode))
                        (gptel-org--strip-block-headers))
                      (not (string-match-p "#\\+begin_tool\\|#\\+end_tool"
                                           (buffer-string)))))
            (should (progn (gptel-org--unescape-tool-results) t))
            (should (gptel--valid-bounds (gptel--get-buffer-bounds)))))
      (gptel-tool-block-test-quit buf)
      (gptel-tool-block-test-quit visit)
      (delete-file file))))

(provide 'gptel-tool-block-test)

;;; gptel-tool-block-test.el ends here
