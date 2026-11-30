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
;; the same block: it timed out, and the output it produced until then is
;; in the body; its request was aborted, or ran into
;; `gptel-request-timeout', which the block tells apart; its tool signed.
;; The fenced form, folding, the confirmation path and what a save in the
;; middle of a call leaves on disk are covered too, as are the calls that
;; never get a block of their own -- answered by a hook, or waiting for the
;; user -- and the header a post-tool hook rewrites.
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

(defun gptel-tool-block-test-fsm (buffer tools tool-use &rest extra)
  "Return a request state machine for TOOL-USE, in the TOOL state.

BUFFER is where the request's response goes, TOOLS are the tool specs
the calls name, and EXTRA is spliced into the request state as it is
built, for the keys a test needs -- an :error saying why the request
ends, say.  Nothing has run yet: a caller that wants the calls
dispatched passes the state machine to `gptel--handle-tool-use', and one
that wants to see what the request does when it ends without dispatching
them does not."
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
      fsm)))

(defun gptel-tool-block-test-dispatch (buffer tools tool-use &rest extra)
  "Dispatch TOOL-USE into BUFFER, from the TOOL state, and return its FSM.

TOOLS are the tool specs the calls name, and EXTRA is spliced into the
request state as it is built, for the keys a test needs -- an :error
saying why the request ends, say.  Nothing leaves the machine: the
state is hand-built, its callback inserts into BUFFER the way a
streamed response would, and the tools are the caller's own.  The FSM
returned is in whatever state the calls took it to."
  (with-current-buffer buffer
    (let ((fsm (apply #'gptel-tool-block-test-fsm buffer tools tool-use extra)))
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

(defun gptel-tool-block-test-count (buffer regexp)
  "Return how many lines of BUFFER match REGEXP."
  (with-current-buffer buffer
    (save-excursion
      (goto-char (point-min))
      (how-many regexp))))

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
      ;; and the block is still the one it was inserted as: the body is the
      ;; call, so the reader can see what was sent, and no result yet.
      (should (equal (gptel-tool-block-test-block buf)
                     (concat (gptel-tool-block-test-header buf)
                             "\n(:name \"Slow\" :args (:path \"p\"))\n\n#+end_tool")))
      (funcall deliver "slow-out")
      (should (string-match-p
               "slow-out\n#\\+end_tool\nthe rest of the response"
               (gptel-tool-block-test-text buf)))
      (should (gptel-tool-block-test-balanced-p buf))
      (should (eq 'DONE (gptel-fsm-state fsm))))))

;;;; A tool that shows its own call

(ert-deftest gptel-tool-block-test-tool-progress ()
  "A tool with a display of its own draws it inside the block.

A call is shown in its block while it runs, and a block has a body, not
a changing display.  A tool whose calls change as they run registers a
SETUP and a TEARDOWN, see `gptel--tool-progress-alist': the block stays
the container of the call -- header, request, result -- and the tool's
display goes in it, anchored at the call's `:block-body', which is left
unfolded while the call runs so that the display is visible.  The tool
reaches its handle through `gptel--current-tool-call', and the display
is gone when the result is in."
  (gptel-tool-block-test-with-buffer nil
    (let* ((deliver nil)
           (handle nil) (anchor nil) (torn nil)
           (seen-handle nil)
           (setup (lambda (tool-call _info)
                    (setq anchor (plist-get tool-call :block-body))
                    (setq handle
                          (make-overlay (plist-get tool-call :block-body)
                                        (plist-get tool-call :block-body)))
                    (overlay-put handle 'after-string "…task running\n")
                    handle))
           (teardown (lambda (ov)
                       (setq torn t)
                       (when (overlayp ov) (delete-overlay ov))))
           (tool (gptel-tool-block-test-tool
                  "Agent" (lambda (cb _path)
                            (setq deliver cb)
                            (setq seen-handle
                                  (plist-get gptel--current-tool-call
                                             :progress-handle)))
                  :async t :timeout 600)))
      (unwind-protect
          (progn
            (setf (alist-get "Agent" gptel--tool-progress-alist nil nil #'equal)
                  (list setup teardown))
            (let ((fsm (gptel-tool-block-test-dispatch
                        buf (list tool)
                        (list (list :id "p1" :name "Agent"
                                    :args '(:path "p"))))))
              ;; The block is there, and it is the container: the call is in
              ;; its body, and the tool was given that position to draw at.
              (should (string-prefix-p "#+begin_tool (Agent :path \"p\")"
                                       (gptel-tool-block-test-header buf)))
              (should (markerp anchor))
              (should (equal (with-current-buffer buf
                               (char-after (marker-position anchor)))
                             ?\n))
              (should (eq handle seen-handle))
              ;; A block whose call has a display is not folded, or the
              ;; display would be hidden with the body it is anchored in.
              (should-not (gptel-tool-block-test-folded-lines buf))
              (should-not torn)
              (should (eq (overlay-buffer handle) buf))
              ;; The result ends the display and fills the block in, as for
              ;; any other tool: the transcript keeps one call, not two.
              (funcall deliver "agent-out")
              (should torn)
              (should-not (overlay-buffer handle))
              (should (string-match-p "(:name \"Agent\" :args (:path \"p\"))"
                                      (gptel-tool-block-test-block buf)))
              (should (string-match-p "agent-out"
                                      (gptel-tool-block-test-block buf)))
              (should (gptel-tool-block-test-folded-p
                       buf (gptel-tool-block-test-line-of buf "agent-out")))
              (should (gptel-tool-block-test-balanced-p buf))
              (should (eq 'DONE (gptel-fsm-state fsm)))))
        (setf (alist-get "Agent" gptel--tool-progress-alist nil nil #'equal)
              nil)))))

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

(ert-deftest gptel-tool-block-test-timeout-partial ()
  "The output a stopped call produced before its limit reaches its block.

A timeout is reported as the call's result like any other, and what the
tool salvaged is part of it: `gptel--call-tool' stops the call through
the tool's `cancel' function and reports what it returned as the output
produced up to the timeout, and `gptel--tool-timeout-string' puts that
with the error instead of discarding it.  The block's body is where the
model reads the result back from, so that is where it has to arrive.

gptel-agent's Bash tool is the tool this is for -- `gptel-agent--cancel-
bash' returns the killed command's output -- but the pieces are made for
the test here, so that nothing waits on a subprocess to time out."
  (gptel-tool-block-test-with-buffer nil
    (let* ((tool (gptel-tool-block-test-tool
                  "Half" (lambda (_cb _path) 'fake-handle)
                  :async t :timeout 1
                  :cancel (lambda (handle)
                            (when handle "half the build log"))))
           (fsm (gptel-tool-block-test-dispatch
                 buf (list tool)
                 (list (list :id "p1" :name "Half" :args '(:path "p"))))))
      (sleep-for 1.4)                   ;let the limit run out
      (let ((block (gptel-tool-block-test-block buf)))
        (should (string-match-p "timed out after 1 seconds" block))
        (should (string-match-p "Output before the timeout:" block))
        (should (string-match-p "half the build log" block)))
      (should (string-suffix-p "timed out" (gptel-tool-block-test-header buf)))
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

(ert-deftest gptel-tool-block-test-call-in-reasoning-aborted ()
  "A call made inside a reasoning block is closed, and so is the block.

A model can call a tool while it is still reasoning: the call's block is
inserted in the reasoning block, which stays open across it, so that the
reasoning that arrives after the call continues the block the call was
made in.  When a request is aborted in that state, both blocks are still
open.  The call's block is closed by `gptel--close-tool-blocks' and the
reasoning block by `gptel--close-unterminated-blocks', each once, and in
that order -- a reasoning end line written first would close the block
around the call's own block."
  (gptel-tool-block-test-with-buffer nil
    (let* ((tool (gptel-tool-block-test-tool
                  "Slow" (lambda (_cb _path) nil) :async t :timeout 600))
           (fsm (gptel-tool-block-test-fsm
                 buf (list tool)
                 (list (list :id "q1" :name "Slow" :args '(:path "p")))
                 :error "the user aborted the request"
                 :include-reasoning t
                 :reasoning-block 'in))
           (info (gptel-fsm-info fsm)))
      ;; The reasoning comes first, as the filter delivers it: the block it
      ;; opens is the one the call is made in.
      (gptel-curl--stream-insert-response (cons 'reasoning "weighing it\n")
                                          info)
      (should (= 1 (gptel-tool-block-test-count buf "^#\\+begin_reasoning")))
      (should (= 0 (gptel-tool-block-test-count buf "^#\\+end_tool")))
      (gptel--handle-tool-use fsm)
      (should (gptel--tool-call-running-p (car (plist-get info :tool-use))))
      ;; The call's block goes in closed, end line and all: nothing closes
      ;; it, what is still missing is its body and a header that has stopped
      ;; counting.
      (should (= 1 (gptel-tool-block-test-count buf "^#\\+begin_tool")))
      (should (= 1 (gptel-tool-block-test-count buf "^#\\+end_tool")))
      (gptel--fsm-transition fsm 'ABRT)
      ;; One end line each, both written once: closing the reasoning block
      ;; does not close the call's block again.
      (should (= 1 (gptel-tool-block-test-count buf "^#\\+end_tool")))
      (should (= 1 (gptel-tool-block-test-count buf "^#\\+end_reasoning")))
      (should (gptel-tool-block-test-balanced-p buf))
      ;; The call is inside the reasoning block, and the reasoning block's
      ;; end line comes after the call's.
      (let ((text (gptel-tool-block-test-text buf)))
        (should (string-match-p "weighing it\n#\\+begin_tool" text))
        (should (string-match-p "#\\+end_tool\n#\\+end_reasoning" text))))))

(ert-deftest gptel-tool-block-test-request-timeout ()
  "A request that ran out of time says so in its calls' blocks.

`gptel--timeout-request' ends the request in ABRT, the state an abort
leaves it in, so the blocks of its calls used to say the user had given
up on them.  What fired was a limit, and the block says which: \"7s,
request timed out\".  The body carries the reason gptel recorded, which
names the limit and the option that sets it, and the call is not marked
`:timed-out' -- that is the call's own limit, and it arrives as the
call's result."
  (gptel-tool-block-test-with-buffer nil
    (let* ((gptel-request-timeout 30)
           (tool (gptel-tool-block-test-tool
                  "Slow" (lambda (_cb _path) nil) :async t :timeout 600))
           (fsm (gptel-tool-block-test-dispatch
                 buf (list tool)
                 (list (list :id "r1" :name "Slow" :args '(:path "p")))))
           (call (car (plist-get (gptel-fsm-info fsm) :tool-use))))
      (should (gptel--tool-call-running-p call))
      (should (string-match-p "/600s\\'" (gptel-tool-block-test-header buf)))
      ;; The request's limit fires, not the call's: the call had 600s left.
      (gptel--timeout-request fsm)
      (should (eq 'ABRT (gptel-fsm-state fsm)))
      (should (plist-get call :request-timed-out))
      (should-not (plist-get call :aborted))
      (should-not (plist-get call :timed-out))
      (let ((header (gptel-tool-block-test-header buf)))
        (should (string-suffix-p "request timed out" header))
        (should-not (string-match-p "aborted" header))
        (should-not (string-match-p "/600s\\'" header)))
      (should (string-match-p "did not finish"
                              (gptel-tool-block-test-block buf)))
      (should (string-match-p "Request timed out after 30 seconds"
                              (gptel-tool-block-test-block buf)))
      (should (gptel-tool-block-test-balanced-p buf))
      (should (plist-get call :result))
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

(ert-deftest gptel-tool-block-test-close-protected ()
  "Closing the block of a call never signals, whatever the block it finds.

`gptel--close-tool-blocks' runs from `gptel--fsm-transition' -- inside
gptel's process filter and before the terminal handlers -- so a signal
from its buffer writes would leave the request half-ended: terminal,
with the handlers that clean up after it never run.  The writes are
demoted to messages instead, and a block that cannot be filled in still
gets its header written, so the one thing a closed block has to say is
said anyway."
  ;; A body the user typed into is not overwritten, but the header is
  ;; closed: the fallback the fill already had.
  (gptel-tool-block-test-with-buffer nil
    (let* ((tool (gptel-tool-block-test-tool
                  "Slow" (lambda (_cb _path) nil) :async t :timeout 600))
           (fsm (gptel-tool-block-test-dispatch
                 buf (list tool)
                 (list (list :id "x1" :name "Slow" :args '(:path "p")))))
           (call (car (plist-get (gptel-fsm-info fsm) :tool-use))))
      (with-current-buffer buf
        (goto-char (gptel-tool-block-test-line-of buf "#+end_tool"))
        (forward-line -1)
        (insert "typed by the user"))
      (gptel--fsm-transition fsm 'ABRT)
      (should (eq 'ABRT (gptel-fsm-state fsm)))
      (should (string-suffix-p "aborted" (gptel-tool-block-test-header buf)))
      (should (string-match-p "typed by the user"
                              (gptel-tool-block-test-text buf)))
      (should (string-match-p "#\\+end_tool\n\\'"
                              (gptel-tool-block-test-text buf)))
      (should (plist-get call :result))))
  ;; A fill that signals is a message, not a signal: the header is
  ;; written anyway, and the request ends.
  (gptel-tool-block-test-with-buffer nil
    (let* ((tool (gptel-tool-block-test-tool
                  "Slow" (lambda (_cb _path) nil) :async t :timeout 600))
           (fsm (gptel-tool-block-test-dispatch
                 buf (list tool)
                 (list (list :id "x2" :name "Slow" :args '(:path "p")))))
           (call (car (plist-get (gptel-fsm-info fsm) :tool-use))))
      (cl-letf (((symbol-function 'gptel--tool-block-fill)
                 (lambda (&rest _) (error "the block could not be written"))))
        (should (progn (gptel--fsm-transition fsm 'ABRT) t)))
      (should (eq 'ABRT (gptel-fsm-state fsm)))
      (should (string-suffix-p "aborted" (gptel-tool-block-test-header buf)))
      (should (plist-get call :result))
      (should-not (gptel--tool-call-running-p call))
      (should-not (buffer-local-value 'gptel--tool-blocks buf))
      (should-not (buffer-local-value 'gptel--tool-block-timer buf)))))

(ert-deftest gptel-tool-block-test-close-killed-buffer ()
  "A call whose buffer is killed while it runs ends without a signal.

Killing the buffer detaches the markers the call holds, so there is
nowhere left to write its block -- and no block to find: the buffer
took it.  The request still has to end, which it does: the blocks are
skipped, and the terminal handler skips the buffer it can see is gone
rather than signalling from inside the process filter."
  (gptel-tool-block-test-with-buffer nil
    (let* ((tool (gptel-tool-block-test-tool
                  "Slow" (lambda (_cb _path) nil) :async t :timeout 600))
           (fsm (gptel-tool-block-test-dispatch
                 buf (list tool)
                 (list (list :id "x3" :name "Slow" :args '(:path "p"))))))
      (gptel-tool-block-test-quit buf)
      (should-not (buffer-live-p buf))
      (should (progn (gptel--fsm-transition fsm 'ABRT) t))
      (should (eq 'ABRT (gptel-fsm-state fsm))))))

;;;; A request that ends with nothing dispatched

(ert-deftest gptel-tool-block-test-nothing-to-close ()
  "A call with no block of its own leaves no empty one when the request ends.

Two kinds of call are never dispatched, and so never get a block at the
moment the others do:

- a call a `gptel-pre-tool-call-functions' hook answers itself: it does
  not run, and it is given its result before any block is inserted for
  it, so its block is inserted whole, with the answer already in it,
  when the results are displayed;
- a call waiting for the user's confirmation, which is stamped and shown
  only when it is accepted, see `gptel--accept-tool-calls'.

Neither is running as far as `gptel--tool-call-running-p' is concerned,
so `gptel--close-tool-blocks' passes them by: what it closes is a block
that is counting, and these have none.  A request that ends with one of
them in hand therefore leaves no header over an empty body -- the block a
hook answered keeps its answer, and the call held back has no block at
all -- and nothing signals."
  ;; Answered by a pre-tool hook, as the TPRE handler runs it.
  (gptel-tool-block-test-with-buffer nil
    (let* ((tool (gptel-tool-block-test-tool
                  "Answered" (lambda (_path) (error "the tool must not run"))
                  :async nil))
           (call (list :id "n1" :name "Answered" :args '(:path "p")))
           (fsm (gptel-tool-block-test-fsm buf (list tool) (list call))))
      (with-current-buffer buf
        (setq-local gptel-pre-tool-call-functions
                    (list (lambda (&rest _) (list :result "answered by a hook")))))
      (gptel--handle-pre-tool fsm)
      (should (equal "answered by a hook" (plist-get call :result)))
      (should-not (gptel--tool-call-running-p call))
      (should-not (plist-get call :started))
      ;; The block that is there is the whole one, with the answer in it.
      (should (string-match-p "answered by a hook"
                              (gptel-tool-block-test-block buf)))
      (should (gptel-tool-block-test-balanced-p buf))
      (should (progn (gptel--fsm-transition fsm 'ABRT) t))
      (should (eq 'ABRT (gptel-fsm-state fsm)))
      (should-not (plist-get call :aborted))
      (should-not (string-match-p "aborted\\|did not finish"
                                  (gptel-tool-block-test-text buf)))
      (should (string-match-p "answered by a hook"
                              (gptel-tool-block-test-block buf)))
      (should (gptel-tool-block-test-balanced-p buf))
      (should-not (buffer-local-value 'gptel--tool-blocks buf))))
  ;; Held back for confirmation: no stamp, no block, nothing to close.
  (gptel-tool-block-test-with-buffer nil
    (let* ((gptel-confirm-tool-calls t)
           (tool (gptel-tool-block-test-tool
                  "Confirm" (lambda (_path) (error "the tool must not run"))
                  :async nil))
           (call (list :id "n2" :name "Confirm" :args '(:path "p")))
           (fsm (gptel-tool-block-test-dispatch buf (list tool) (list call))))
      (should (plist-get (gptel-fsm-info fsm) :tool-pending))
      (should-not (plist-get call :started))
      (should-not (gptel-tool-block-test-header buf))
      ;; The user aborts while the prompt is still up.
      (should (progn (gptel--fsm-transition fsm 'ABRT) t))
      (should (eq 'ABRT (gptel-fsm-state fsm)))
      (should-not (plist-get call :aborted))
      (should-not (gptel-tool-block-test-header buf))
      (should-not (buffer-local-value 'gptel--tool-blocks buf))
      (should-not (buffer-local-value 'gptel--tool-block-timer buf)))))

;;;; A result a post-tool hook replaced

(ert-deftest gptel-tool-block-test-post-tool-header ()
  "A header rewritten after a post-tool hook says how long the call took.

`gptel-post-tool-call-functions' run after the call has ended, so after
its block's header was finalized: a hook that replaces a result, or
turns the call into an error, has to have that shown in the block, and
the header is written again.  Written with the same fate the call ended
with -- the duration of the call, plus what the header says when a hook
has made it an error -- and not with the count, which is what the call
was left at when the hook ran, or a duration of its own making."
  ;; A result the hook replaces: the header keeps the call's duration.
  (gptel-tool-block-test-with-buffer nil
    (let ((tool (gptel-tool-block-test-tool
                 "Slow" (lambda (_path) (sleep-for 1.05) "original-out")
                 :async nil :timeout 30)))
      (with-current-buffer buf
        (setq-local gptel-post-tool-call-functions
                    (list (lambda (&rest _)
                            (list :result "rewritten by the hook")))))
      (let ((fsm (gptel-tool-block-test-dispatch
                  buf (list tool)
                  (list (list :id "o1" :name "Slow" :args '(:path "p"))))))
        (let ((header (gptel-tool-block-test-header buf)))
          (should (string-match-p
                   "\\`#\\+begin_tool (Slow :path \"p\") [0-9]+s\\'" header))
          (should-not (string-match-p "/30s" header)))
        (should (string-match-p "rewritten by the hook"
                                (gptel-tool-block-test-block buf)))
        (should-not (string-match-p "original-out"
                                    (gptel-tool-block-test-block buf)))
        (should (eq 'DONE (gptel-fsm-state fsm))))))
  ;; A call the hook blocks: the header gains the fate, keeps the duration.
  (gptel-tool-block-test-with-buffer nil
    (let ((tool (gptel-tool-block-test-tool
                 "Slow" (lambda (_path) (sleep-for 1.05) "original-out")
                 :async nil :timeout 30)))
      (with-current-buffer buf
        (setq-local gptel-post-tool-call-functions
                    (list (lambda (&rest _)
                            (list :block "blocked by the hook")))))
      (let ((fsm (gptel-tool-block-test-dispatch
                  buf (list tool)
                  (list (list :id "o2" :name "Slow" :args '(:path "p"))))))
        (let ((header (gptel-tool-block-test-header buf)))
          (should (string-match-p
                   "\\`#\\+begin_tool (Slow :path \"p\") [0-9]+s, error\\'"
                   header))
          (should-not (string-match-p "/30s" header)))
        (should (string-match-p "blocked by the hook"
                                (gptel-tool-block-test-block buf)))
        (should (gptel-tool-block-test-balanced-p buf))
        (should (eq 'DONE (gptel-fsm-state fsm)))))))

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
  "A block starts folded, and a finished one stays folded, and the user wins.

Folding is what happens to a block when it is created, so a running
call takes one line, and again when its result arrives, so the result
does not unfold under the reader.  What folds it hides the body rather
than toggling it, so a block the user (or `org-fold-hide-block-all' in
`gptel-mode-hook') folded while the call ran does not open when the
result arrives, and a block the user opened while the call ran is
folded once, when the call is over."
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
      ;; folded from the start: the header line is the block, until opened
      (should (gptel-tool-block-test-folded-lines buf))
      (should (gptel-tool-block-test-folded-p
               buf (gptel-tool-block-test-line-of buf "#+end_tool")))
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

(ert-deftest gptel-tool-block-test-pending-shows-the-request ()
  "A running block's body is the whole call, not just the header's summary.

The header is one line and has to cut a long command; the body does not,
so opening the block while the call runs shows exactly what was sent.
The body is not propertized with the call's tool property until the
result is in, so nothing reads a half-written block."
  (gptel-tool-block-test-with-buffer nil
    (let* ((command (concat "go test ./... -run TestSomethingVeryLong "
                            "-count=1 -v 2>&1 | grep -E 'PASS|FAIL' | head -50"))
           (tool (gptel-tool-block-test-tool
                  "Bash" (lambda (_cb _cmd) nil) :async t :timeout 600))
           (fsm (gptel-tool-block-test-dispatch
                 buf (list tool)
                 (list (list :id "r1" :name "Bash"
                             :args (list :command command)))))
           (call (car (plist-get (gptel-fsm-info fsm) :tool-use))))
      ;; the header is cut short, and says so
      (should (string-match-p "\\.\\.\\.)" (gptel-tool-block-test-header buf)))
      (should-not (string-match-p (regexp-quote "head -50") 
                                  (gptel-tool-block-test-header buf)))
      ;; the body is the whole request
      (should (string-match-p (regexp-quote command)
                              (gptel-tool-block-test-block buf)))
      ;; and carries no tool property until the result is in
      (should-not (with-current-buffer buf
                    (get-text-property
                     (gptel-tool-block-test-line-of buf ":name \"Bash\"")
                     'gptel))))))

(ert-deftest gptel-tool-block-test-fold-option-off ()
  "With `gptel-tool-block-fold' off a running block is written out in full."
  (skip-unless (fboundp 'org-fold-folded-p))
  (let ((gptel-tool-block-fold nil))
    (gptel-tool-block-test-with-buffer nil
      (let* ((tool (gptel-tool-block-test-tool
                    "Slow" (lambda (_cb _path) nil) :async t :timeout 60)))
        (gptel-tool-block-test-dispatch
         buf (list tool)
         (list (list :id "f3" :name "Slow" :args '(:path "p"))))
        (should-not (gptel-tool-block-test-folded-lines buf))))))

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

(ert-deftest gptel-tool-block-test-fold-drop-strays ()
  "A fold left in a block's text is dropped, and the block's own fold kept.

A block's header is rewritten once a second while its call runs, and
its body when the call returns, by deleting the text and inserting the
replacement.  An Org fold anchored in the deleted text is clamped by
that edit instead of following it: it ends up starting inside the
header line -- which then shows only `#+begin_tool', the rest of the
line hidden -- or running past the block's end line, over text that is
not the block's.  Neither can be undone by toggling the block, so both
are dropped before the block is written to."
  (gptel-tool-block-test-with-buffer nil
    (let* ((tool (gptel-tool-block-test-tool
                  "Sync" (lambda (path) (format "out %s" path))
                  :async nil :timeout 30))
           (fsm (gptel-tool-block-test-dispatch
                 buf (list tool)
                 (list (list :id "z1" :name "Sync" :args '(:path "p")))))
           (info (gptel-fsm-info fsm))
           (call (car (plist-get info :tool-use)))
           (header (marker-position (plist-get call :block-header)))
           (end (marker-position (plist-get call :block-end))))
      (should (gptel-tool-block-test-balanced-p buf))
      (with-current-buffer buf
        ;; The block's own fold, made when the result was written in.
        (let ((own (cl-find-if
                    (lambda (ov)
                      (and (overlay-get ov 'invisible)
                           (= (overlay-start ov)
                              (save-excursion (goto-char header)
                                              (line-end-position)))))
                    (overlays-in header end))))
          (should own)
          ;; Three strays: one starting inside the header line, one starting
          ;; in the body and running past the end line, and a fold of a
          ;; block around this one, which is not this block's text.
          (let ((inner (make-overlay (+ header 3) (+ header 8)))
                (outer (make-overlay (1- end) (min (point-max) (+ end 4))))
                (around (make-overlay (point-min) (point-max))))
            (overlay-put inner 'invisible t)
            (overlay-put outer 'invisible t)
            (overlay-put around 'invisible t)
            (gptel--tool-block-fold-drop-strays call)
            (should-not (overlay-buffer inner))
            (should-not (overlay-buffer outer))
            ;; A fold that encloses the block is not the block's to drop.
            (should (overlay-buffer around))
            ;; The block's own fold is not the block's text being cut up.
            (should (overlay-buffer own))
            (delete-overlay around)))))))

(provide 'gptel-tool-block-test)

;;; gptel-tool-block-test.el ends here
