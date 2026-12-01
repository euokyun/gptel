;;; gptel-close-blocks-test.el --- Tests for closing left-open blocks -*- lexical-binding: t -*-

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

;; ERT tests for `gptel--close-unterminated-blocks': what gptel adds to
;; a response that ended -- aborted, timed out, failed -- while a block
;; it opened was still open.
;;
;; What is closed is decided from the request state, not from the shape
;; of the text: the reasoning block gptel is streaming, see
;; `:reasoning-block', and the source block the response converter is
;; inside, see `:org-src-open'.  The distinction these tests are about is
;; that between a block gptel opened and a block header the model merely
;; wrote -- a `#+begin_tool' in the model's reasoning is text, not a
;; block, and nothing may be inserted to close it.
;;
;; No network and no LLM: the response is inserted with the function the
;; real callbacks use, and the request state is hand-built.  Run the file
;; from the checkout with
;;
;;   emacs --batch -Q -L . -L <markdown-mode> \
;;     -l dev/gptel-close-blocks-test.el --eval '(ert-run-tests-batch-and-exit)'
;;
;; or one test at a time by naming it, e.g.
;;
;;   ... --eval '(ert-run-tests-batch-and-exit "gptel-close-blocks-test-reasoning-aborted")'

;;; Code:

(require 'ert)
(require 'cl-lib)
(require 'gptel)
(require 'gptel-openai)
(require 'gptel-org)
(require 'org)

(defconst gptel-cbt-backend
  (gptel-make-openai "close-blocks-test" :host "localhost" :stream t
                     :models '((m1 :capabilities nil)))
  "Backend for these tests: streaming, on localhost, never contacted.")

(defun gptel-cbt-buffer ()
  "Return a fresh Org response buffer with `gptel-mode' on."
  (let ((buffer (generate-new-buffer " *gptel-close-blocks-test*")))
    (with-current-buffer buffer
      (org-mode)
      (insert "* prompt\n\nquestion\n\n")
      (setq-local gptel-mode t)
      (setq-local gptel-backend gptel-cbt-backend)
      (setq-local gptel--tool-blocks nil)
      (setq-local gptel--tool-block-timer nil))
    buffer))

(defmacro gptel-cbt-with-buffer (&rest body)
  "Run BODY with `buf' bound to a fresh response buffer."
  (declare (indent 0))
  `(let ((buf (gptel-cbt-buffer)))
     (unwind-protect (with-current-buffer buf ,@body)
       (when (buffer-live-p buf)
         (with-current-buffer buf
           (gptel--tool-block-unschedule)
           (set-buffer-modified-p nil))
         (kill-buffer buf)))))

(defun gptel-cbt-info (buffer &rest extra)
  "Return response state for BUFFER, positioned at its end.

EXTRA is spliced into it, for the keys a test needs."
  (with-current-buffer buffer
    (append (list :buffer buffer
                  :position (point-max-marker)
                  :backend gptel-cbt-backend
                  :callback #'gptel-curl--stream-insert-response)
            extra)))

(defun gptel-cbt-write (text info &optional raw)
  "Insert TEXT into INFO's buffer with the real streaming callback."
  (with-current-buffer (plist-get info :buffer)
    (gptel-curl--stream-insert-response text info raw)))

(defun gptel-cbt-reason (text info)
  "Insert reasoning TEXT into INFO's buffer, as the process filter does.

The filter marks the reasoning block open in the request state before
showing the text, see `gptel-request--filter' and `:reasoning-block';
both halves are done here, so that a test sees what a real stream
leaves behind."
  (plist-put info :reasoning-block 'in)
  (gptel-cbt-write (cons 'reasoning text) info))

(defun gptel-cbt-reason-end (info)
  "End the reasoning block INFO's buffer is showing, as the filter does.

The end of the reasoning stream arrives as `(reasoning . t)', see
`gptel--display-reasoning-stream', and the request state records that
the block is over."
  (plist-put info :reasoning-block 'done)
  (gptel-cbt-write '(reasoning . t) info))

(defun gptel-cbt-convert (info)
  "Return INFO with the Markdown to Org converter as its transformer.

This is what a streaming request into an Org buffer gets, see
`gptel--stream-convert-markdown->org'.  The converter is created with
the state that then holds it, because it extends that state in place."
  (plist-put info :transformer
             (gptel--stream-convert-markdown->org
              (plist-get info :position) info)))

(defun gptel-cbt-count (regexp)
  "Return how many lines of the current buffer match REGEXP."
  (save-excursion
    (goto-char (point-min))
    (how-many regexp)))

(defun gptel-cbt-text ()
  "Return the current buffer's text, without its text properties."
  (substring-no-properties (buffer-string)))

(defun gptel-cbt-has (text)
  "Return non-nil if the current buffer holds TEXT literally."
  (string-match-p (regexp-quote text) (gptel-cbt-text)))

;;;; Reasoning blocks

(ert-deftest gptel-close-blocks-test-reasoning-aborted ()
  "A reasoning block left open by a cut-off response is closed, once.

The end of the reasoning stream never arrives for a response that was
aborted, so nothing has written the block's closing line: it is added,
as the last line of the response, and running this again adds no
second one."
  (gptel-cbt-with-buffer
   (let ((info (gptel-cbt-info buf :include-reasoning t)))
     (gptel-cbt-reason "weighing the options\n" info)
     (should (= 1 (gptel-cbt-count "^#\\+begin_reasoning")))
     (should (= 0 (gptel-cbt-count "^#\\+end_reasoning")))
     (gptel--close-unterminated-blocks info)
     (should (= 1 (gptel-cbt-count "^#\\+end_reasoning")))
     (should (gptel-cbt-has "weighing the options\n#+end_reasoning\n")))))

(ert-deftest gptel-close-blocks-test-reasoning-ended ()
  "A reasoning block whose end arrived is not closed again."
  (gptel-cbt-with-buffer
   (let ((info (gptel-cbt-info buf :include-reasoning t)))
     (gptel-cbt-reason "weighing the options\n" info)
     (gptel-cbt-reason-end info)
     (should (= 1 (gptel-cbt-count "^#\\+end_reasoning")))
     (let ((before (gptel-cbt-text)))
       (gptel--close-unterminated-blocks info)
       (should (equal before (gptel-cbt-text)))))))

(ert-deftest gptel-close-blocks-test-model-written-header ()
  "A `#+begin_tool' the model wrote in its reasoning is not a block.

It is text the model produced, not a call gptel made: the reasoning
block it is in is closed, and the text is left exactly as it was
written, with no `#+end_tool' inserted after it."
  (gptel-cbt-with-buffer
   (let ((info (gptel-cbt-info buf :include-reasoning t)))
     (gptel-cbt-reason
      "I could answer with\n#+begin_tool (Bash :command \"ls\")\nand stop."
      info)
     (gptel--close-unterminated-blocks info)
     (should (= 0 (gptel-cbt-count "#\\+end_tool")))
     (should (= 1 (gptel-cbt-count "^#\\+end_reasoning")))
     (should (gptel-cbt-has
              "I could answer with\n#+begin_tool (Bash :command \"ls\")\n\
and stop.\n#+end_reasoning\n")))))

;;;; Source blocks

(ert-deftest gptel-close-blocks-test-converted-fence-aborted ()
  "A source block the response converter left open is closed.

The response was cut off before the fence that would close the block,
which is the converter's own record of an open block, see
`:org-src-open'."
  (gptel-cbt-with-buffer
   (let ((info (gptel-cbt-convert (gptel-cbt-info buf))))
     (gptel-cbt-write "```elisp\n(+ 1 1)\n" info)
     (should (= 1 (gptel-cbt-count "^#\\+begin_src")))
     (should (= 0 (gptel-cbt-count "^#\\+end_src")))
     (gptel--close-unterminated-blocks info)
     (should (= 1 (gptel-cbt-count "^#\\+end_src")))
     (should (gptel-cbt-has "(+ 1 1)\n#+end_src\n")))))

(ert-deftest gptel-close-blocks-test-converted-fence-closed ()
  "A source block whose closing fence arrived is not closed again."
  (gptel-cbt-with-buffer
   (let ((info (gptel-cbt-convert (gptel-cbt-info buf))))
     (gptel-cbt-write "```elisp\n(+ 1 1)\n```\n" info)
     (should (= 1 (gptel-cbt-count "^#\\+end_src")))
     (let ((before (gptel-cbt-text)))
       (gptel--close-unterminated-blocks info)
       (should (equal before (gptel-cbt-text)))))))

(ert-deftest gptel-close-blocks-test-src-in-reasoning ()
  "A source block open inside a reasoning block is closed before it.

The blocks are closed innermost first, or the reasoning block's own end
line would fall inside the source block."
  (gptel-cbt-with-buffer
   (let ((info (gptel-cbt-convert (gptel-cbt-info buf :include-reasoning t))))
     (gptel-cbt-reason "a quick check:\n```elisp\n(+ 1 1)\n" info)
     (should (= 1 (gptel-cbt-count "^#\\+begin_src")))
     (gptel--close-unterminated-blocks info)
     (should (= 1 (gptel-cbt-count "^#\\+end_src")))
     (should (= 1 (gptel-cbt-count "^#\\+end_reasoning")))
     (should (gptel-cbt-has "(+ 1 1)\n#+end_src\n#+end_reasoning\n")))))

;;;; What the option says

(ert-deftest gptel-close-blocks-test-option-aborted ()
  "`aborted' closes a cut-off response, and leaves a completed one alone."
  (gptel-cbt-with-buffer
   (let ((info (gptel-cbt-info buf :include-reasoning t))
         (gptel-close-unterminated-blocks 'aborted))
     (gptel-cbt-reason "weighing the options\n" info)
     (gptel--close-unterminated-blocks info 'completed)
     (should (= 0 (gptel-cbt-count "^#\\+end_reasoning")))
     (gptel--close-unterminated-blocks info)
     (should (= 1 (gptel-cbt-count "^#\\+end_reasoning"))))))

(ert-deftest gptel-close-blocks-test-option-always ()
  "`t' closes the blocks a completed response left open as well."
  (gptel-cbt-with-buffer
   (let ((info (gptel-cbt-info buf :include-reasoning t))
         (gptel-close-unterminated-blocks t))
     (gptel-cbt-reason "weighing the options\n" info)
     (gptel--close-unterminated-blocks info 'completed)
     (should (= 1 (gptel-cbt-count "^#\\+end_reasoning"))))))

(ert-deftest gptel-close-blocks-test-option-never ()
  "Nil leaves the response text alone, however it ended."
  (gptel-cbt-with-buffer
   (let ((info (gptel-cbt-info buf :include-reasoning t))
         (gptel-close-unterminated-blocks nil)
         (before nil))
     (gptel-cbt-reason "weighing the options\n" info)
     (setq before (gptel-cbt-text))
     (gptel--close-unterminated-blocks info)
     (gptel--close-unterminated-blocks info 'completed)
     (should (equal before (gptel-cbt-text))))))

(ert-deftest gptel-close-blocks-test-inline-code-aborted ()
  "Inline code a cut-off response left open is not a block.

Backticks are inline code unless there are exactly three of them at the
start of a line, in which case the converter writes `#+begin_src'.  An
inline span cut off by the end of the response is written as \"=\", and
there is no block in the buffer to close: nothing is inserted."
  (gptel-cbt-with-buffer
   (let ((info (gptel-cbt-convert (gptel-cbt-info buf))))
     (gptel-cbt-write "call `gptel-send` and `gptel-abc" info)
     (should (= 0 (gptel-cbt-count "^#\\+begin_src")))
     (should-not (plist-get info :org-src-open))
     (gptel--close-unterminated-blocks info)
     (should (= 0 (gptel-cbt-count "^#\\+end_src")))
     (should (gptel-cbt-has "call =gptel-send= and =gptel-abc")))))

(ert-deftest gptel-close-blocks-test-src-open-reset ()
  "A source block left open is recorded once, and reported per response.

The converter's record goes into the request state in place, so that the
state the FSM holds says what the response left open -- a `plist-put'
that consed a new head would be invisible to it."
  (gptel-cbt-with-buffer
   (let* ((info (gptel-cbt-info buf))
          (head info)                   ;what a caller holds on to
          (converter (gptel--stream-convert-markdown->org
                      (plist-get info :position) info)))
     ;; The state the caller holds is the state that is written.
     (plist-put info :transformer converter)
     (funcall converter "```elisp\n(+ 1 1)\n")
     (should (eq head info))
     (should (plist-get head :org-src-open))
     (funcall converter "```\n")
     (should-not (plist-get head :org-src-open)))))

(ert-deftest gptel-close-blocks-test-whole-response-converter ()
  "The whole-response converter reports a source block it left open too.

A response that arrives whole is converted in one pass, see
`gptel--convert-markdown->org' -- the non-curl path, where the converter
is called with the entire text.  It records what it left open the same
way the streaming one does, inline code included."
  (let ((info (list :buffer (current-buffer))))
    (gptel--convert-markdown->org "```elisp\n(+ 1 1)\n" info)
    (should (plist-get info :org-src-open))
    (gptel--convert-markdown->org "```elisp\n(+ 1 1)\n```\n" info)
    (should-not (plist-get info :org-src-open))
    (gptel--convert-markdown->org "call `gptel-send" info)
    (should-not (plist-get info :org-src-open))
    ;; Model-written Org blocks are tracked as well.
    (gptel--convert-markdown->org "#+begin_src elisp\n(+ 1 1)\n" info)
    (should (plist-get info :org-src-open))
    (gptel--convert-markdown->org "#+begin_src elisp\n(+ 1 1)\n#+end_src\n"
                                  info)
    (should-not (plist-get info :org-src-open))))

(ert-deftest gptel-close-blocks-test-state-outlives-text ()
  "A block the state says is open, and the text does not, is left alone.

The request state is reused across the turns of a tool loop, and
`:reasoning-block' stays `in' across them on purpose.  A turn that ends
before the model writes another reasoning block therefore has a state
that says a block is open and a response that has none: nothing is
inserted, and the end line of the block the earlier turn closed is not
written a second time."
  (gptel-cbt-with-buffer
   ;; The state of a request whose reasoning block was written and closed in
   ;; an earlier turn: the marker is still live, the block is not there.
   (let ((info (gptel-cbt-info buf :include-reasoning t
                                   :reasoning-block 'in
                                   :reasoning-marker (point-marker))))
     (gptel-cbt-write "a second turn with no reasoning of its own\n" info)
     (gptel--close-unterminated-blocks info)
     (should (= 0 (gptel-cbt-count "^#\\+end_reasoning")))
     (should (gptel-cbt-has "a second turn with no reasoning of its own\n")))))

(ert-deftest gptel-close-blocks-test-reasoning-after-text ()
  "A reasoning block that begins after response text starts its own line.

A model can write some of its response before it reasons.  The block's
opening line has to begin a line: Org reads `#+begin_reasoning' only
there, so a block that begins mid-line leaves the closing line gptel
writes -- which does begin a line -- as a stray `#+end_reasoning', text
the model never wrote that ends nothing."
  (gptel-cbt-with-buffer
   (let ((info (gptel-cbt-info buf :include-reasoning t)))
     (gptel-cbt-write "the answer is 42" info)
     (gptel-cbt-reason "wait, let me check\n" info)
     (gptel-cbt-reason-end info)
     (should (gptel-cbt-has "the answer is 42\n#+begin_reasoning\n"))
     (should-not (gptel-cbt-has "42#+begin_reasoning"))
     (should (= 1 (gptel-cbt-count "^#\\+begin_reasoning")))
     (should (= 1 (gptel-cbt-count "^#\\+end_reasoning")))
     (gptel--close-unterminated-blocks info)
     (should (= 1 (gptel-cbt-count "^#\\+end_reasoning"))))))

(ert-deftest gptel-close-blocks-test-stray-end ()
  "An end of reasoning that has no block to end writes nothing.

A backend can report the end of a reasoning block gptel never opened --
a turn that reasoned without writing any of it, say.  The closing line
used to be written anyway, and Org then read it as the end of whatever
block was open at that point."
  (gptel-cbt-with-buffer
   (let ((info (gptel-cbt-info buf :include-reasoning t)))
     (gptel-cbt-write "straight to the answer\n" info)
     (gptel-cbt-reason-end info)
     (should (= 0 (gptel-cbt-count "#\\+begin_reasoning")))
     (should (= 0 (gptel-cbt-count "#\\+end_reasoning"))))))

(ert-deftest gptel-close-blocks-test-end-written-once ()
  "A reasoning block is closed once, however many ends the stream reports.

A tool loop reports the end of the reasoning stream once per turn, and a
turn can report one without having begun a block: the block that is open
is the one an earlier turn opened, and the second report is not about it.
The block is closed once, and the closer has nothing left to close."
  (gptel-cbt-with-buffer
   (let ((info (gptel-cbt-info buf :include-reasoning t)))
     (gptel-cbt-reason "weighing it\n" info)
     (gptel-cbt-reason-end info)
     (gptel-cbt-reason-end info)     ;a later turn, with no reasoning of its own
     (should (= 1 (gptel-cbt-count "^#\\+end_reasoning")))
     (let ((before (gptel-cbt-text)))
       (gptel--close-unterminated-blocks info)
       (should (equal before (gptel-cbt-text)))))))

(defun gptel-cbt-folds (&optional buffer)
  "Return the (START . END) of the folds in BUFFER, default current."
  (with-current-buffer (or buffer (current-buffer))
    (mapcar (lambda (ov) (cons (overlay-start ov) (overlay-end ov)))
            (cl-remove-if-not (lambda (ov) (overlay-get ov 'invisible))
                              (overlays-in (point-min) (point-max))))))

(defun gptel-cbt-stray-folds (&optional buffer)
  "Return the folds in BUFFER that begin inside a line.

Org starts a block's fold at the end of its opening line, on the
newline, so a fold that begins strictly inside a line hides part of
that line -- part of a header, say -- and no toggle of the block brings
it back."
  (with-current-buffer (or buffer (current-buffer))
    (cl-loop for (beg . _) in (gptel-cbt-folds)
             when (and (> beg (save-excursion (goto-char beg)
                                             (line-beginning-position)))
                       (< beg (save-excursion (goto-char beg)
                                              (line-end-position))))
             collect beg)))

;;;; Folding the blocks

(ert-deftest gptel-close-blocks-test-reasoning-fold-option ()
  "`gptel-reasoning-block-fold' decides whether the block is folded.

The block is open while the reasoning streams and closed when the stream
ends; folding it then is a display choice, and the option is where gptel
makes it."
  (gptel-cbt-with-buffer
   (let ((info (gptel-cbt-info buf :include-reasoning t))
         (gptel-reasoning-block-fold nil))
     (gptel-cbt-reason "weighing it\n" info)
     (gptel-cbt-reason-end info)
     (should-not (gptel-cbt-folds)))
   (let ((info (gptel-cbt-info buf :include-reasoning t))
         (gptel-reasoning-block-fold t))
     (gptel-cbt-reason "weighing it\n" info)
     (gptel-cbt-reason-end info)
     (should (gptel-cbt-folds))
     ;; One fold, over the block's body: the header and the end line stay
     ;; visible, and the text is untouched.
     (should (= 1 (length (gptel-cbt-folds))))
     (should (gptel-cbt-has "#+end_reasoning")))))

(ert-deftest gptel-close-blocks-test-fold-on-enable ()
  "A buffer that asks Org to fold its blocks gets them folded whole.

The buffer in the test nests its blocks -- a tool call inside a reasoning
block -- and asks for them to be folded with `org-hide-block-startup',
the variable Org folds blocks for, or with =#+STARTUP: hideblocks=,
which sets it.  Org folded them one by one when the major mode was set
up, which leaves a chain rather than folds of the blocks themselves;
enabling `gptel-mode' folds them again, the way a buffer of nested blocks
has to be folded.  A buffer that did not ask for it is left alone."
  (gptel-cbt-with-buffer
   (let ((info (gptel-cbt-info buf :include-reasoning t))
         (gptel-tool-block-fold nil))
     (gptel-cbt-reason "weighing it\n" info)
     (let ((call (list :id "f1" :name "Bash" :args '(:command "ls")
                       :started (float-time))))
       (gptel--insert-tool-block call info)
       (gptel--tool-block-fill
        call (gptel--tool-block-body-string "Bash" '(:command "ls") "f1"
                                            "out\n")
        info))
     (gptel-cbt-reason-end info)
     (should (= 4 (gptel-cbt-count "^#\\+\\(begin\\|end\\)_"))))
   ;; Four block lines: reasoning begin/end and tool begin/end, the tool
   ;; block inside the reasoning block.  One outermost block.
   (let ((org-cycle-hide-block-startup t))
     (gptel-mode -1)
     (gptel-mode 1)
     (should (= 1 (length (gptel-cbt-folds))))
     ;; And a buffer that did not ask for folding keeps the folds it has:
     ;; the reader's own are not gptel's to make or unmake.
     (let ((org-cycle-hide-block-startup nil)
           (before (gptel-cbt-folds)))
       (gptel-mode -1)
       (gptel-mode 1)
       (should (equal before (gptel-cbt-folds)))))))

(ert-deftest gptel-close-blocks-test-hide-block-all-in-gptel-buffer ()
  "`org-fold-hide-block-all' folds a gptel buffer's outermost blocks only.

Every way of asking Org to fold the blocks in a buffer goes through this
function -- the `org-hide-block-startup' path, =#+STARTUP: hideblocks=,
a call from a hook, `M-x org-fold-hide-block-all'.  In a gptel buffer it
folds the outermost blocks, since folding the inner ones as well cuts
the enclosing folds up; anywhere else it does what Org always did.  What
the reader sees is the same either way."
  (gptel-cbt-with-buffer
   (let ((info (gptel-cbt-info buf :include-reasoning t))
         (gptel-tool-block-fold nil))
     (gptel-cbt-reason "weighing it\n" info)
     (let ((call (list :id "h1" :name "Bash" :args '(:command "ls")
                       :started (float-time))))
       (gptel--insert-tool-block call info)
       (gptel--tool-block-fill
        call (gptel--tool-block-body-string "Bash" '(:command "ls") "h1"
                                            "out\n")
        info))
     (gptel-cbt-reason-end info))
   ;; Two blocks, one inside the other: one fold, and it is the reasoning
   ;; block's, which is what the reader has to see.
   (org-fold-hide-block-all)
   (should (= 1 (length (gptel-cbt-folds))))
   (should-not (gptel-cbt-stray-folds))
   ;; A buffer that is not gptel's is folded block by block, as before.
   (with-temp-buffer
     (org-mode)
     (insert "#+begin_reasoning\nthinking\n"
             "#+begin_tool (Bash :command \"x\")\n(:name \"Bash\")\n\nout\n#+end_tool\n"
             "more\n#+end_reasoning\n")
     (org-fold-hide-block-all)
     ;; Org's own folding: a chain, one piece per block boundary.
     (should (> (length (gptel-cbt-folds)) 2)))))

(ert-deftest gptel-close-blocks-test-fold-keeps-nested-blocks ()
  "A folded reasoning block holds its tool blocks in one fold.

The tool call's block is folded while the call runs; when the reasoning
stream ends, gptel folds the block the call was made in, and that fold
covers the inner one.  Org then holds a single fold whose boundaries are
the reasoning block's -- not a chain of folds whose boundaries are the
inner blocks'.  Opening it shows the call whole.

A block that is inside a fold is folded by folding the enclosing fold
again, and never by toggling the inner block: a toggle first removes the
folds in the block's range, which is the enclosing fold itself, so the
enclosing block would be left open with only the inner one folded."
  (gptel-cbt-with-buffer
   (let* ((info (gptel-cbt-info buf :include-reasoning t))
          (call (list :id "n1" :name "Bash" :args '(:command "ls")
                      :started (float-time))))
     (gptel-cbt-reason "weighing it\n" info)
     (gptel--insert-tool-block call info)
     (gptel--tool-block-fill
      call (gptel--tool-block-body-string "Bash" '(:command "ls") "n1"
                                          "out\n")
      info)
     (gptel-cbt-reason-end info)
     (should (= 1 (length (gptel-cbt-folds))))
     ;; No fold starts inside a line: a fold that does hides part of a
     ;; header, and no toggle of the block restores it.
     (should-not (gptel-cbt-stray-folds))
     ;; The fold is the block's own: it begins at the end of the opening
     ;; line and ends at the end of the closing line, which is what Org
     ;; folds for a block and what TAB on the block toggles.
     (let* ((fold (car (gptel-cbt-folds)))
            (beg (car fold)) (end (cdr fold)))
       (should (= beg (save-excursion
                        (goto-char (point-min))
                        (search-forward "#+begin_reasoning")
                        (line-end-position))))
       (should (= end (save-excursion
                        (goto-char (point-min))
                        (search-forward "#+end_reasoning")
                        (line-end-position))))
       ;; And Org agrees that the block is folded there.
       (should (org-fold-folded-p (1+ beg) 'block)))
     ;; Opening it shows the call, header and body.
     (goto-char (point-min))
     (search-forward "#+end_reasoning")
     (org-fold-hide-block-toggle)
     (should (gptel-cbt-has "#+begin_tool (Bash :command \"ls\")\n"))
     (should (gptel-cbt-has "out\n\n#+end_tool")))))

(ert-deftest gptel-close-blocks-test-fold-survives-stale-cache ()
  "Folding does not depend on Org having re-parsed the buffer.

A running call's header line is rewritten in place, without the buffer's
change hooks, and the rewrite can change the line's length.  Org's
element cache can then be out of date, and anything that asks Org where
a block is gets an answer that is off by however much the line grew.
gptel folds a tool call block from the block's own markers instead, so
the fold lands where the text is, whatever the cache says."
  (gptel-cbt-with-buffer
   (let* ((info (gptel-cbt-info buf :include-reasoning t))
          (call (list :id "s1" :name "Bash" :args '(:command "ls")
                      :started (float-time))))
     (gptel-cbt-reason "weighing it\n" info)
     (gptel--insert-tool-block call info)
     (gptel-cbt-reason-end info)
     ;; Let the header grow by a character, as the clock does when the count
     ;; goes from one digit to two.  The rewrite is the real one, which asks
     ;; no change hooks to run; warm the cache first, so that it is the stale
     ;; one that is in use afterwards.
     (goto-char (marker-position (plist-get call :block-header)))
     (org-element-at-point)
     (plist-put call :started (- (float-time) 10))
     (gptel--tool-block-rewrite-header call info)
     ;; The line is a character longer now, and Org was not told.
     (should (gptel-cbt-has "10/600s"))
     (gptel--tool-block-fill
      call (gptel--tool-block-body-string "Bash" '(:command "ls") "s1"
                                          "out\n")
      info)
     ;; One fold, the reasoning block's, with the inner block inside it.
     (should (= 1 (length (gptel-cbt-folds))))
     (should-not (gptel-cbt-stray-folds))
     ;; Opening it shows the call, whole.
     (goto-char (point-min))
     (search-forward "#+end_reasoning")
     (org-fold-hide-block-toggle)
     (should (gptel-cbt-has "#+begin_tool (Bash :command \"ls\")"))
     (should (gptel-cbt-has "out\n\n#+end_tool")))))

(ert-deftest gptel-close-blocks-test-fold-does-not-edit ()
  "Folding and unfolding a block leaves the text exactly as it was.

Folding is display: it hides text, and the buffer's text -- and its
modification state -- must be the same before and after, however many
times the reader toggles.  A fold that edited the text would make the
transcript disagree with the file, and a toggle must never lose a line."
  (gptel-cbt-with-buffer
   (let ((info (gptel-cbt-info buf :include-reasoning t)))
     (gptel-cbt-reason "weighing it\n" info)
     (gptel-cbt-reason-end info)
     (let ((text (gptel-cbt-text))
           (tick (buffer-chars-modified-tick)))
       (dotimes (_ 3)
         (goto-char (point-min))
         (search-forward "#+end_reasoning")
         (org-fold-hide-block-toggle)
         (org-fold-hide-block-toggle))
       (should (equal text (gptel-cbt-text)))
       (should (= tick (buffer-chars-modified-tick)))))))

(provide 'gptel-close-blocks-test)
;;; gptel-close-blocks-test.el ends here
