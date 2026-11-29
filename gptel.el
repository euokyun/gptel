;;; gptel.el --- Interact with ChatGPT or other LLMs     -*- lexical-binding: t; -*-

;; Copyright (C) 2023-2026  Karthik Chikmagalur

;; Author: Karthik Chikmagalur <karthik.chikmagalur@gmail.com>
;; Version: 0.9.9.6
;; Package-Requires: ((emacs "27.1") (transient "0.7.8") (compat "30.1.0.0"))
;; Keywords: convenience, tools
;; URL: https://github.com/karthink/gptel

;; SPDX-License-Identifier: GPL-3.0-or-later

;; This program is free software; you can redistribute it and/or modify
;; it under the terms of the GNU General Public License as published by
;; the Free Software Foundation, either version 3 of the License, or
;; (at your option) any later version.

;; This program is distributed in the hope that it will be useful,
;; but WITHOUT ANY WARRANTY; without even the implied warranty of
;; MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
;; GNU General Public License for more details.

;; You should have received a copy of the GNU General Public License
;; along with this program.  If not, see <https://www.gnu.org/licenses/>.

;; This file is NOT part of GNU Emacs.

;;; Commentary:

;; gptel is a simple Large Language Model chat client, with support for multiple
;; models and backends.
;;
;; It works in the spirit of Emacs, available at any time and in any buffer.
;;
;; gptel supports:
;;
;; - The services ChatGPT, Azure, Gemini, Anthropic AI, Together.ai, Perplexity,
;;   AI/ML API, Anyscale, OpenRouter, Groq, PrivateGPT, DeepSeek, Cerebras,
;;   GitHub Copilot chat, AWS Bedrock, Novita AI, xAI, Sambanova, Mistral Le
;;   Chat and Kagi (FastGPT & Summarizer).
;; - Local models via Ollama, Llama.cpp, Llamafiles or GPT4All
;;
;; Additionally, any LLM service (local or remote) that provides an
;; OpenAI-compatible API is supported.
;;
;; Features:
;;
;; - Interact with LLMs from anywhere in Emacs (any buffer, shell, minibuffer,
;;   wherever).
;; - LLM responses are in Markdown or Org markup.
;; - Supports conversations and multiple independent sessions.
;; - Supports tool-use to equip LLMs with agentic capabilities.
;; - Supports Model Context Protocol (MCP) integration using the mcp.el package.
;; - Supports multi-modal models (send images, documents).
;; - Supports "reasoning" content in LLM responses.
;; - Save chats as regular Markdown/Org/Text files and resume them later.
;; - You can go back and edit your previous prompts or LLM responses when
;;   continuing a conversation.  These will be fed back to the model.
;; - Redirect prompts and responses easily
;; - Rewrite, refactor or fill in regions in buffers.
;; - Write your own commands for custom tasks with a simple API.
;;
;; Requirements for ChatGPT, Azure, Gemini or Kagi:
;;
;; - You need an appropriate API key.  Set the variable `gptel-api-key' to the
;;   key or to a function of no arguments that returns the key.  (It tries to
;;   use `auth-source' by default)
;;
;; ChatGPT is configured out of the box.  For the other sources:
;;
;; - For Azure: define a gptel-backend with `gptel-make-azure'.
;; - For Gemini: define a gptel-backend with `gptel-make-gemini'.
;; - For Anthropic (Claude): define a gptel-backend with `gptel-make-anthropic'.
;; - For AI/ML API, Together.ai, Anyscale, Groq, OpenRouter, DeepSeek or
;;   Cerebras: define a gptel-backend with `gptel-make-openai'.
;; - For PrivateGPT: define a backend with `gptel-make-privategpt'.
;; - For Perplexity: define a backend with `gptel-make-perplexity'.
;; - For Deepseek: define a backend with `gptel-make-deepseek'.
;; - For Kagi: define a gptel-backend with `gptel-make-kagi'.
;;
;; For local models using Ollama, Llama.cpp or GPT4All:
;;
;; - The model has to be running on an accessible address (or localhost)
;; - Define a gptel-backend with `gptel-make-ollama' or `gptel-make-gpt4all'.
;; - Llama.cpp or Llamafiles: Define a gptel-backend with `gptel-make-openai'.
;;
;; Consult the package README for examples and more help with configuring
;; backends.
;;
;; Usage:
;;
;; gptel can be used in any buffer or in a dedicated chat buffer.  The
;; interaction model is simple: Type in a query and the response will be
;; inserted below.  You can continue the conversation by typing below the
;; response.
;;
;; To use this in any buffer:
;;
;; - Call `gptel-send' to send the buffer's text up to the cursor.  Select a
;;   region to send only the region.
;;
;; - You can select previous prompts and responses to continue the conversation.
;;
;; - Call `gptel-send' with a prefix argument to access a menu where you can set
;;   your backend, model and other parameters, or to redirect the
;;   prompt/response.
;;
;; To use this in a dedicated buffer:
;; 
;; - M-x gptel: Start a chat session.
;;
;; - In the chat session: Press `C-c RET' (`gptel-send') to send your prompt.
;;   Use a prefix argument (`C-u C-c RET') to access a menu.  In this menu you
;;   can set chat parameters like the system directives, active backend or
;;   model, or choose to redirect the input or output elsewhere (such as to the
;;   kill ring or the echo area).
;;
;; - You can save this buffer to a file.  When opening this file, turn on
;;   `gptel-mode' before editing it to restore the conversation state and
;;   continue chatting.
;;
;; - To include media files with your request, you can add them to the context
;;   (described next), or include them as links in Org or Markdown mode chat
;;   buffers.  Sending media is disabled by default, you can turn it on globally
;;   via `gptel-track-media', or locally in a chat buffer via the header line.
;; 
;; Include more context with requests:
;;
;; If you want to provide the LLM with more context, you can add arbitrary
;; regions, buffers, files or directories to the query with `gptel-add'.  To add
;; text or media files, call `gptel-add' in Dired or use the dedicated
;; `gptel-add-file'.
;;
;; You can also add context from gptel's menu instead (`gptel-send' with a
;; prefix arg), as well as examine or modify context.
;;
;; When context is available, gptel will include it with each LLM query.
;;
;; LLM Tool use:
;;
;; gptel supports "tool calling" behavior, where LLMs can specify arguments with
;; which to call provided "tools" (elisp functions).  The results of running the
;; tools are fed back to the LLM, giving it capabilities and knowledge beyond
;; what is available out of the box.  For example, tools can perform web
;; searches or API lookups, modify files and directories, and so on.
;;
;; Tools can be specified via `gptel-make-tool', or obtained from other
;; repositories, or from Model Context Protocol (MCP) servers using the mcp.el
;; package.  See the README for details.
;;
;; Tools can be included with LLM queries using gptel's menu, or from
;; `gptel-tools'.
;;
;; Rewrite interface
;;
;; In any buffer: with a region selected, you can rewrite prose, refactor code
;; or fill in the region.  This is accessible via `gptel-rewrite', and also from
;; the `gptel-send' menu.
;;
;; Presets
;;
;; Define a bundle of configuration (model, backend, system message, tools etc)
;; as a "preset" that can be applied together, making it easy to switch between
;; tasks in gptel.  Presets can be saved and applied from gptel's transient
;; menu.  You can also include a cookie of the form "@preset-name" in the prompt
;; to send a request with a preset applied.  This feature works everywhere, but
;; preset cookies are also fontified in chat buffers.
;;
;; gptel in Org mode:
;;
;; gptel offers a few extra conveniences in Org mode:
;;
;; - You can limit the conversation context to an Org heading with
;;   `gptel-org-set-topic'.
;;   
;; - You can have branching conversations in Org mode, where each hierarchical
;;   outline path through the document is a separate conversation branch.
;;   See the variable `gptel-org-branching-context'.
;;   
;; - You can declare the gptel model, backend, temperature, system message and
;;   other parameters as Org properties with the command
;;   `gptel-org-set-properties'.  gptel queries under the corresponding heading
;;   will always use these settings, allowing you to create mostly reproducible
;;   LLM chat notebooks.
;;
;; Finally, gptel offers a general purpose API for writing LLM ineractions that
;; suit your workflow.  See `gptel-request', and `gptel-fsm' for more advanced
;; usage.

;;; Code:
(defconst gptel-version "0.9.9.6")

(declare-function markdown-mode "ext:markdown-mode")
(declare-function gptel-menu "gptel-transient" nil t)
(declare-function gptel-system-prompt "gptel-transient" nil t)
(declare-function gptel-tools "gptel-transient" nil t)
(declare-function gptel--vterm-pre-insert "gptel-integrations")
(declare-function pulse-momentary-highlight-region "pulse")

(declare-function ediff-make-cloned-buffer "ediff-util")
(declare-function ediff-regions-internal "ediff")
(declare-function hl-line-highlight "hl-line")

(declare-function org-escape-code-in-string "org-src")
(declare-function gptel-org-set-topic "gptel-org")
(declare-function gptel-org--save-state "gptel-org")
(declare-function gptel-org--restore-state "gptel-org")
(declare-function gptel-org--annotate-links "gptel-org")
(declare-function gptel-org--find-file-setup "gptel-org")
(define-obsolete-function-alias
  'gptel-set-topic 'gptel-org-set-topic "0.7.5")

(declare-function markdown-link-at-pos "ext:markdown-mode")

(eval-when-compile
  (require 'subr-x))
(require 'cl-lib)
(require 'compat nil t)
(require 'url)
(require 'map)
(require 'text-property-search)
(require 'cl-generic)
(eval-and-compile (require 'gptel-request))


;;; User options
(defcustom gptel-pre-response-hook nil
  "Hook run before inserting the LLM response into the current buffer.

This hook is called in the buffer where the LLM response will be
inserted.

Note: this hook only runs if the request succeeds."
  :type 'hook
  :group 'gptel)

(define-obsolete-variable-alias
  'gptel-post-response-hook 'gptel-post-response-functions
  "0.6.0"
  "Post-response functions are now called with two arguments: the
start and end buffer positions of the response.")

(defcustom gptel-post-response-functions nil
  "Abnormal hook run after inserting the LLM response into the current buffer.

This hook is called in the buffer to which the LLM response is
sent, and after the full response has been inserted.  Each
function is called with two arguments: the response beginning and
end positions.

Note: this hook runs even if the request fails.  In this case the
response beginning and end positions are both the cursor position
at the time of the request."
  :type 'hook
  :group 'gptel)

(add-hook 'gptel-post-response-functions 'pulse-momentary-highlight-region 70)

(defcustom gptel-autosave nil
  "Whether to save the chat buffer after each response is received.

The value can be

  nil        Never save automatically.

  file       Save the buffer's visited file, if it has one.  A chat
             buffer that visits no file, such as a scratch gptel
             buffer, is left alone.

  temp-file  Save a copy to a temporary file instead of to the
             buffer's file, backing up the conversation without
             touching the user's file.  Not implemented yet.

Only a completed response triggers a save; a failed or aborted
request does not."
  :type '(choice
          (const :tag "Never save" nil)
          (const :tag "Save the buffer's file" file)
          (const :tag "Save to a temporary file" temp-file))
  :group 'gptel)

(defun gptel--autosave ()
  "Save the current gptel buffer, as `gptel-autosave' says.

This runs after a response has been inserted, with the buffer that
received it current."
  (pcase gptel-autosave
    ('file
     (when (and buffer-file-name (buffer-modified-p))
       (save-buffer)))
    ('temp-file
     ;; TODO: Write the buffer to a temporary file and keep the previous
     ;; copy around, without touching `buffer-file-name'.  Until this is
     ;; implemented, ask for more than we can do rather than silently
     ;; saving the user's file.
     (message "gptel-autosave: saving to a temporary file is not implemented yet"))))

(defcustom gptel-close-unterminated-blocks t
  "Whether to close Org blocks that the response left open.

gptel inserts the closing `#+end_...' line of a block only when it
knows that the block has ended: when the backend signals the end of a
reasoning block, when a tool call result is complete, or, for
converted code fences, when the stream ends.  A response that is
aborted, that fails or that is cut off by the token limit therefore
leaves `#+begin_reasoning', `#+begin_tool' or `#+begin_src' open, and
Org -- including gptel's own parsing of the buffer for the next
request -- reads the rest of the buffer as part of that block.

The value can be

  t        Close unfinished blocks at the end of every response.  No
           text is inserted when the blocks are balanced, so this only
           affects responses that were cut off.

  aborted  Close them only for a response that did not complete, i.e.
           one that was aborted, timed out or failed.

  nil      Never touch the response text.

This applies to Org buffers only; markdown fences are left alone."
  :type '(choice
          (const :tag "Always" t)
          (const :tag "Only for aborted or failed responses" aborted)
          (const :tag "Never" nil))
  :group 'gptel)

(defcustom gptel-post-stream-hook nil
  "Hook run after each insertion of the LLM's streaming response.

This hook is called in the buffer from which the prompt was sent
to the LLM, and after a text insertion."
  :type 'hook
  :group 'gptel)

(defcustom gptel-pre-tool-call-functions nil
  "Abnormal hook called before each tool call.

Each hook function is called a plist with the following keys:

:name - the name of the tool being called, a string
:args - a plist of the tool call arguments, as specified in the tool
        definition.  For a hypothetical edit_file tool that takes three
        arguments, a FILENAME, an ORIGINAL and REPLACEMENT strings, this
        plist is structured as

  (:filename \"/path/to/file.md\"
   :original \"...\"
   :replacement \"...\")

:buffer  - The name of the buffer from which the request was sent.
:backend - The name of the gptel backend used for the request.
:model   - The name of the gptel model used for the request.

The function can work by side effects and return nil, or return a plist
with one or more of the following keys.

:stop        - If non-nil, stop the request entirely.
:stop-reason - If :stop is non-nil, the reason for stopping.  Intended
               for the user, not the LLM.

:block -   If non-nil, continue the request but block this tool call and
           mark it as having erred.  Can be a string to send as the
           result instead, typically an explanation for why the tool was
           not run.  Intended for the LLM, not the user.

:confirm - Whether the tool call should seek confirmation from the user.
           t and nil are both meaningful, signifying that the tool call
           should and should not seek user confirmation, respectively.
           When present, this key overrides all other confirmation
           options (such as `gptel-confirm-tool-calls' and the tool's
           CONFIRM slot).
:args    - The updated argument plist for the tool call.
:result  - The result of this tool call, used instead of the tool call
           output.  Not marked as an error."
  :type 'hook
  :group 'gptel)

(defcustom gptel-post-tool-call-functions nil
  "Abnormal hook called after each tool call.

Each hook function is called a plist with the following keys:

:name - the name of the tool being called, a string
:args - a plist of the tool call arguments, as specified in the tool
        definition.  For a hypothetical edit_file tool that takes three
        arguments, a FILENAME, an ORIGINAL and REPLACEMENT strings, this
        plist is structured as

  (:filename \"/path/to/file.md\"
   :original \"...\"
   :replacement \"...\")

:result  - The tool call result, serialized to a string.
:buffer  - The name of the buffer from which the request was sent.
:backend - The name of the gptel backend used for the request.
:model   - The name of the gptel model used for the request.

The function can work by side effects and return nil, or return a plist
with one or more of the following keys.

:stop        - If non-nil, stop the request entirely.
:stop-reason - If :stop is non-nil, the reason for stopping.  Intended
               for the user, not the LLM.

:block -   If non-nil, continue the request but block this tool call and
           mark it as having erred.  Can be a string to send as the
           result instead, typically an explanation for why the tool was
           not run.  Intended for the LLM, not the user.

:result  - The updated result of this tool call, used instead of the
           tool call output.  Not marked as an error."
  :type 'hook
  :group 'gptel)

(defcustom gptel-save-state-hook nil
  "Hook run before gptel saves model parameters to a file.

You can use this hook to store additional conversation state or
model parameters to the chat buffer, or to modify the buffer in
some other way."
  :type 'hook
  :group 'gptel)

(defcustom gptel-default-mode (if (fboundp 'markdown-mode)
				  'markdown-mode
				'text-mode)
  "The default major mode for dedicated chat buffers.

If `markdown-mode' is available, it is used.  Otherwise gptel
defaults to `text-mode'."
  :type 'function
  :group 'gptel)

(defcustom gptel-use-header-line t
  "Whether `gptel-mode' should use header-line for status information.

When set to nil, use the mode line for (minimal) status
information and the echo area for messages."
  :type 'boolean
  :group 'gptel)

;; Set minimally to avoid display-buffer action alist conflicts (#533)
(defcustom gptel-display-buffer-action `(nil (body-function . ,#'select-window))
  "The action used to display gptel chat buffers.

The gptel buffer is displayed in a window using

  (display-buffer BUFFER gptel-display-buffer-action)

The value of this option has the form (FUNCTION . ALIST),
where FUNCTION is a function or a list of functions.  Each such
function should accept two arguments: a buffer to display and an
alist of the same form as ALIST.  See info node `(elisp)Choosing
Window' for details."
  :type display-buffer--action-custom-type
  :group 'gptel)

(defcustom gptel-crowdsourced-prompts-file
  (let ((cache-dir (or (eval-when-compile
			 (require 'xdg)
			 (xdg-cache-home))
                       user-emacs-directory)))
    (expand-file-name "gptel-crowdsourced-prompts.csv" cache-dir))
  "File used to store crowdsourced system prompts.

These are prompts cached from an online source (see
`gptel--crowdsourced-prompts-url'), and can be set from the
transient menu interface provided by `gptel-menu'."
  :type 'file
  :group 'gptel)

(defvar gptel-refresh-buffer-hook '(jit-lock-refontify)
  "Hook run in gptel buffers after changing gptel's configuration.

This hook runs in gptel chat buffers after making a change to gptel's
configuration that might require a UI update.")

(defvar-local gptel--bounds nil)
(put 'gptel--bounds 'safe-local-variable #'listp)

(defvar gptel--preset nil
  "Name of last applied gptel preset.

For internal use only.")
(put 'gptel--preset 'safe-local-variable #'symbolp)

(defvar-local gptel--tool-names nil
  "Store to persist tool names to file across Emacs sessions.

Note: Changing this variable does not affect gptel\\='s behavior
in any way.")
(put 'gptel--tool-names 'safe-local-variable #'listp)

(defvar-local gptel--backend-name nil
  "Store to persist backend name across Emacs sessions.

Note: Changing this variable does not affect gptel\\='s behavior
in any way.")
(put 'gptel--backend-name 'safe-local-variable #'stringp)

(defvar-local gptel--old-header-line nil)

(defvar gptel--markdown-block-map
  (define-keymap
    "<tab>" 'gptel-markdown-cycle-block
    "TAB"   'gptel-markdown-cycle-block)
  "Keymap for folding and unfolding Markdown code blocks.")


;;; Utility functions
(defun gptel--modify-value (original new-spec)
  "Combine ORIGINAL with NEW-SPEC and return the new result.

This function is non-destructive, ORIGINAL is not modified.

NEW-SPEC is either a declarative action spec (plist) of the form
 (:key val ...), or a simple value.  Recognized spec keys are :append,
:prepend, :eval, :function and :merge.  If NEW-SPEC does not have this
form it is returned as is.

- :append and :prepend will append/prepend val (a list or string) to ORIGINAL.
  Actions on strings are idempotent, they will only be appended/prepended once.
- :eval will evaluate val and return the result, and
- :function will call val with ORIGINAL as its argument, and return the result.
- :merge will treat ORIGINAL and NEW-SPEC as plists and return a merged plist,
  with NEW-SPEC taking precedence."
  (if (not (and (consp new-spec) (keywordp (car new-spec))))
      new-spec
    (let ((current original) (tail new-spec))
      (while tail
        (let ((key (pop tail)) (form (pop tail)))
          (setq current
                (pcase key
                  (:append (if (stringp form)
                               (if (string-suffix-p form current t)
                                   current (concat current form))
                             (append current form)))
                  (:prepend (if (stringp form)
                                (if (string-prefix-p form current t)
                                    current (concat form current))
                              (append form current)))
                  (:eval (eval form t))
                  (:function (funcall form current))
                  (:merge (gptel--merge-plists (copy-sequence current) form))
                  (_ new-spec)))))
      current)))

(defun gptel-auto-scroll ()
  "Scroll window if LLM response continues below viewport.

Note: This will move the cursor."
  (when-let* ((win (get-buffer-window (current-buffer) 'visible))
              ((not (pos-visible-in-window-p (point) win)))
              (scroll-error-top-bottom t))
    (condition-case nil
        (with-selected-window win
          (scroll-up-command))
      (error nil))))

(defun gptel-beginning-of-response (&optional beg _end arg)
  "Move point to BEG, or to the beginning of the LLM response ARG times."
  (interactive (list nil nil
                     (prefix-numeric-value current-prefix-arg)))
  (gptel-end-of-response beg nil (- (or arg 1))))

(defun gptel-end-of-response (&optional beg end arg)
  "Move point to end of LLM response.

With BEG, start search from BEG when ARG is negative.
With END, start search from END when ARG is positive.
Otherwise move ARG times, defaulting to 1."
  (interactive (list nil nil
                     (prefix-numeric-value current-prefix-arg)))
  (unless arg (setq arg 1))
  (let* ((search (if (> arg 0)
                     #'text-property-search-forward
                   #'text-property-search-backward))
         (goto-prefix-end
          (lambda () (when-let* ((prefix (gptel-prompt-prefix-string))
                            ((not (string-empty-p prefix)))
                            ((looking-at (concat "\n\\{1,2\\}"
                                                 (regexp-quote prefix) "?"))))
                  (goto-char (match-end 0)))))
         (goto-prefix-beg
          (lambda () (when-let* ((prefix (gptel-response-prefix-string))
                            ((not (string-empty-p prefix)))
                            ((looking-back (concat (regexp-quote prefix) "?")
                                           (point-min))))
                  (goto-char (match-beginning 0))))))
    (cond
     ((and end (> arg 0)) (goto-char end) (cl-decf arg) (funcall goto-prefix-end))
     ((and beg (< arg 0)) (goto-char beg) (cl-incf arg) (funcall goto-prefix-beg)))
    (dotimes (_ (abs arg))
      (funcall search 'gptel 'response t)
      (if (> arg 0)
          (funcall goto-prefix-end)
        (funcall goto-prefix-beg)))))

(defun gptel-markdown-cycle-block ()
  "Cycle code blocks in Markdown."
  (interactive)
  (save-excursion
    (forward-line 0)
    (let (start end (parity 0))
      (cond            ;Find start and end of block, with possible nested blocks
       ((looking-at-p "^``` *\n")       ;end of block, find corresponding start
        (setq parity -1 end (line-end-position))
        (while (and (not (= parity 0)) (not (bobp)) (forward-line -1))
          (cond ((looking-at-p "^``` *\n") (cl-decf parity))
                ((looking-at-p "^``` ?[a-z]") (cl-incf parity))))
        (when (= parity 0) (setq start (point))))

       ((looking-at-p "^``` ?[a-z]") ;beginning of block, find corresponding end
        (setq parity 1 start (point))
        (while (and (not (= parity 0)) (not (eobp)) (forward-line 1))
          (cond ((looking-at-p "^``` *\n") (cl-decf parity))
                ((looking-at-p "^``` ?[a-z]") (cl-incf parity))))
        (when (= parity 0) (setq end (line-end-position)))))
      (when (and start end)
        (goto-char start)
        (end-of-line)
        (pcase-let* ((`(,value . ,hide-ov)
                      (get-char-property-and-overlay (point) 'invisible)))
          (if (and hide-ov (eq value t))
              (delete-overlay hide-ov)
            (unless hide-ov (setq hide-ov (make-overlay (point) end)))
            (overlay-put hide-ov 'evaporate t)
            (overlay-put hide-ov 'invisible t)
            (overlay-put hide-ov 'before-string
                         (propertize "..." 'face 'shadow))))))))

(defsubst gptel--annotate-link (ov link-status)
  "Annotate link overlay OV according to LINK-STATUS.

LINK-STATUS is a list of link properties relevant to gptel queries, of
the form (valid . REST).  See `gptel-markdown--validate-link' for
details.  Indicate the (in)validity of the link for inclusion with gptel
queries via OV."
  (cl-destructuring-bind
      (valid _ path resource-type user-check readablep mime-valid _mime)
      link-status
    (if valid
        (progn
          (overlay-put
           ov 'before-string
           (concat (propertize "SEND" 'face '(:inherit success :height 0.8))
                   (if (display-graphic-p)
                       (propertize " " 'display '(space :width 0.5)) " ")))
          (overlay-put ov 'help-echo
                       (format "Sending %s %s with gptel requests" resource-type path)))
      (overlay-put ov 'before-string
                   (concat (propertize "!" 'face '(:inherit error))
                           (propertize " " 'display '(space :width 0.3))))
      (overlay-put
       ov 'help-echo
       (concat
        "Sending only link text with gptel requests, "
        "this link will not be followed to its source.\n\nReason: "
        (cond
         ((not resource-type) "Not a supported link type\
 (Only \"file\" and \"attachment\" are supported)")
         ((not user-check)
          (concat
           "\nNot a standalone link -- separate link from text around it. \n           (OR)
Link failed to validate, see `gptel-markdown-validate-link' or `gptel-org-validate-link'."))
         ((not readablep) (format "File %s is not readable" path))
         ((not mime-valid)
          (pcase resource-type
            ('file (format "%s does not support binary file %s" gptel-model path))
            ('url (format "%s does not support fetching non-image URLs" gptel-model))))))))))

(defun gptel--annotate-link-clear (&optional beg end)
  "Delete all gptel org link annotations between BEG and END."
  (mapc #'delete-overlay
        (cl-delete-if-not
         (lambda (o) (overlay-get o 'gptel-track-media))
         (overlays-in (or beg (point-min)) (or end (point-max))))))

(defun gptel-send--steer-relocate (req-info)
  "Move an unsent steering message in REQ-INFO to the next prompt."
  (when-let* ((msg (plist-get req-info :steering-message)))
    (plist-put req-info :steering-message nil) ;consume and move to next prompt
    (if-let* ((tm (plist-get req-info :tracking-marker))
              (tbuf (marker-buffer tm))
              ((and (not (plist-get req-info :in-place)) (buffer-live-p tbuf))))
        (with-current-buffer tbuf ;Insert steering prompt at start of next prompt
          (save-excursion
            (save-restriction
              (goto-char tm)
              (dolist (elem (list gptel-response-separator (gptel-prompt-prefix-string)))
                (when (looking-at (regexp-quote elem)) (goto-char (match-end 0))))
              (if (or buffer-read-only (get-char-property (point) 'read-only))
                  (message "Cannot insert steering message, buffer read-only: \"%s\"" msg)
                (message "Could not send steering message, moving to next prompt")
                (insert msg)))))
      (message "Could not send steering message: \"%s\"" msg))))

;;;; Response text recognition

(defun gptel--get-buffer-bounds ()
  "Return the gptel response boundaries in the buffer as an alist."
  (save-excursion
    (save-restriction
      (widen)
      (goto-char (point-max))
      (let ((bounds) (prev-pt (point)))
        (while (and (/= prev-pt (point-min))
                    (goto-char (previous-single-property-change
                                (point) 'gptel nil (point-min))))
          (when-let* ((prop (get-char-property (point) 'gptel)))
            (let* ((prop-name (if (symbolp prop) prop (car prop)))
                   (val (when (consp prop) (cdr prop)))
                   (bound (if val
                              (list (point) prev-pt val)
                            (list (point) prev-pt))))
              (push bound (alist-get prop-name bounds))))
          (setq prev-pt (point)))
        bounds))))

(defun gptel--bound-usable-p (beg end)
  "Return non-nil if the region from BEG to END is usable in this buffer.

BEG and END must be integers within the accessible buffer positions,
with BEG not after END."
  (and (integerp beg) (integerp end)
       (<= (point-min) beg) (<= beg end) (<= end (point-max))))

(defun gptel--tool-call-bound-p (beg)
  "Return non-nil if BEG looks like the start of a stored tool call.

Tool calls live in `#+begin_tool' blocks in Org and in fenced blocks
elsewhere, so BEG must be at a block boundary: the end of a header
line, the start of one, or the start of the line after one.  Text that
carries a tool call property but does not start at a block boundary has
been shifted by an edit, and restoring the property there would corrupt
the session."
  (let ((header "[ \t]*\\(?:#\\+begin_tool\\|```\\)"))
    (save-excursion
      (goto-char beg)
      (or (looking-at-p header)                  ;start of a header line
          (and (eq (char-after) ?\n)             ;end of a header line
               (progn (forward-line 0) (looking-at-p header)))
          (and (bolp)                            ;start of the body line
               (progn (forward-line -1) (looking-at-p header)))))))

(defun gptel--valid-bounds (bounds-alist)
  "Return BOUNDS-ALIST with unusable response boundaries removed.

BOUNDS-ALIST is of the form (PROP . ((BEG END [VAL]) ...)), as
returned by `gptel--get-buffer-bounds' and accepted by
`gptel--restore-props'.  The legacy (BEG . END) structure is also
accepted.

A boundary is dropped if it does not describe a usable region (see
`gptel--bound-usable-p'), or if it claims to start a tool call that
does not start there.  The boundaries are buffer positions, which other
members of `before-save-hook' may invalidate by editing the buffer:
restoring such a boundary puts gptel text properties in the wrong
place, which corrupts the session when the file is next visited.  A
dropped tool boundary costs less than a misplaced one -- the block is
then read back as user text instead of as a tool result -- and the
warning names it, so the trade is deliberate.  The shape of
BOUNDS-ALIST is unchanged when all of it is valid."
  (let ((bad nil) (kept nil) (legacy (not (symbolp (caar bounds-alist)))))
    (save-restriction
      (widen)
      (dolist (entry bounds-alist)
        (if legacy
            (if (gptel--bound-usable-p (car entry) (cdr entry))
                (push entry kept)
              (push (cons 'response entry) bad))
          (let ((bounds (cdr entry)) (ok nil))
            (dolist (bound bounds)
              (if (and (gptel--bound-usable-p (car bound) (cadr bound))
                       (or (not (eq (car entry) 'tool))
                           (not (> (length bound) 2))
                           (gptel--tool-call-bound-p (car bound))))
                  (push bound ok)
                (push (cons (car entry) bound) bad)))
            (when ok (push (cons (car entry) (nreverse ok)) kept))))))
    (when bad
      (display-warning
       '(gptel save-state)
       (format "Ignoring invalid gptel response bounds (property . bounds): %S"
               (nreverse bad))))
    (nreverse kept)))

(define-obsolete-function-alias
  'gptel--get-bounds 'gptel--get-response-bounds "0.9.8")

(defun gptel--get-response-bounds ()
  "Return the gptel response boundaries around point."
  (let (prop)
    (save-excursion
      (when (text-property-search-forward
                          'gptel 'response t)
        (when (setq prop (text-property-search-backward
                          'gptel 'response t))
          (cons (prop-match-beginning prop)
                (prop-match-end prop)))))))

(defsubst gptel--in-response-p (&optional pt)
  "Check if position PT is not a user prompt."
  (get-char-property (or pt (point)) 'gptel))

(defun gptel--at-response-history-p (&optional pt)
  "Check if gptel response at position PT has variants."
  (get-char-property (or pt (point)) 'gptel-history))


;;; Saving and restoring state
;; The properties that gptel state is stored under in an Org file are listed
;; here, in gptel.el, and not with the rest of the Org support in gptel-org.el,
;; because they are needed to recognize a session file before gptel-org is
;; loaded.  See `gptel--session-find-file-setup'.
(defconst gptel--session-state-properties
  '("GPTEL_BOUNDS" "GPTEL_PRESET" "GPTEL_SYSTEM" "GPTEL_BACKEND" "GPTEL_MODEL"
    "GPTEL_TEMPERATURE" "GPTEL_MAX_TOKENS" "GPTEL_NUM_MESSAGES_TO_SEND"
    "GPTEL_TOOLS")
  "Org properties that mark a buffer as holding gptel state.

These are the properties written by `gptel-org-set-properties' and
`gptel-org--save-state'.  The list is used both for looking properties
up with `org-entry-get' (see `gptel-org--properties-p') and for
searching the text of the buffer (see `gptel-org-session-p'),
`gptel--session-file-p' and `gptel--session-state-property-regexp'), so
the two ways of asking whether a buffer holds gptel state always
agree.")

(defconst gptel--session-state-property-regexp
  (concat "^[ \t]*:" (regexp-opt gptel--session-state-properties) ":")
  "Regexp matching an Org property line that names gptel state.

See `gptel--session-state-properties' and `gptel--session-file-p'.")

(defun gptel--session-file-p ()
  "Return non-nil if the current buffer holds gptel session state.

A buffer holds gptel session state if it visits a file, and that file
contains the Org properties written by `gptel-org--save-state' (see
`gptel--session-state-properties'), which include the response bounds
in `GPTEL_BOUNDS'.

The file is only read as text, so this needs neither `org-mode' nor
gptel-org: it is what `gptel--session-find-file-setup' runs in
`find-file-hook' to decide whether gptel-org is worth loading.  It does
not move point, does not depend on the major mode -- which may already
have been replaced by `so-long-mode' -- and only searches the first few
kilobytes of the buffer, where the property drawer is written.

See `gptel-org-session-p' for the public entry point."
  (and buffer-file-name
       (save-restriction
         (widen)
         (save-excursion
           (save-match-data
             (goto-char (point-min))
             ;; 4kB is plenty: gptel writes the drawer at `point-min'.
             (re-search-forward gptel--session-state-property-regexp
                                (min (point-max) (+ (point-min) 4096))
                                t))))))

(defun gptel--restore-props (bounds-alist)
  "Restore text properties from BOUNDS-ALIST.
BOUNDS-ALIST is (PROP . BOUNDS).  BOUNDS is a list of BOUND.  Each BOUND
is either (BEG END VAL) or (BEG END).

For (BEG END VAL) forms, even if VAL is nil, the gptel property will be
set to (PROP . VAL).  For (BEG END) forms, except when PROP is response,
the gptel property is set to just PROP.

The legacy structure, a list of (BEG . END) is also supported and will be
applied before being re-persisted in the new structure.

Boundaries that do not describe a usable region are dropped with a
warning, see `gptel--valid-bounds'."
  ;; Drop boundaries that cannot be restored at the right place: they were
  ;; computed before an edit to the text around them, and applying them
  ;; blindly would corrupt the session.
  (setq bounds-alist (gptel--valid-bounds bounds-alist))
  ;; Run silently to avoid `gptel--inherit-stickiness' and other hooks that
  ;; might modify the gptel text property.
  (with-silent-modifications
    (if (symbolp (caar bounds-alist))
        (mapc
         (lambda (bounds)
           (let* ((prop (pop bounds)))
             (mapc
              (lambda (bound)
                (let ((prop-has-val (> (length bound) 2)))
                  (add-text-properties
                   (pop bound) (pop bound)
                   (if (eq prop 'response)
                       '(gptel response front-sticky (gptel))
                     (list 'gptel
                           (if prop-has-val
                               (cons prop (pop bound))
                             prop))))))
              bounds)))
         bounds-alist)
      (mapc (lambda (bound)
              (add-text-properties
               (car bound) (cdr bound) '(gptel response front-sticky (gptel))))
            bounds-alist))))

(defun gptel--restore-state ()
  "Restore gptel state when turning on `gptel-mode'."
  (when (buffer-file-name)
    (if (derived-mode-p 'org-mode)
        (progn
          (require 'gptel-org)
          (gptel-org--restore-state))
      (when gptel--bounds
        (gptel--restore-props gptel--bounds)
        (message "gptel chat restored."))
      (when gptel--preset
        (if (gptel-get-preset gptel--preset)
            (gptel--apply-preset
             gptel--preset (lambda (sym val) (set (make-local-variable sym) val)))
          (display-warning
           '(gptel presets)
           (format "Could not activate gptel preset `%s' in buffer \"%s\""
                   gptel--preset (buffer-name)))))
      (when gptel--backend-name
        (if-let* ((backend (alist-get
                            gptel--backend-name gptel--known-backends
                            nil nil #'equal)))
            (setq-local gptel-backend backend)
          (message
           (substitute-command-keys
            (concat
             "Could not activate gptel backend \"%s\"!  "
             "Switch backends with \\[universal-argument] \\[gptel-send]"
             " before using gptel."))
           gptel--backend-name)))
      (when gptel--tool-names
        (if-let* ((tools (cl-loop
                          for tname in gptel--tool-names
                          for tool = (with-demoted-errors "gptel: %S"
                                       (gptel-get-tool tname))
                          if tool collect tool else do
                          (display-warning
                           '(gptel org tools)
                           (format "Tool %s not found, ignoring" tname)))))
            (setq-local gptel-tools tools))))))

(defun gptel--save-state ()
  "Write the gptel state to the buffer.

This saves chat metadata when writing the buffer to disk.  To
restore a chat session, turn on `gptel-mode' after opening the
file.

If a gptel preset has been applied in this buffer, a reference to it is
saved.

Additional metadata is stored only if no preset was applied or if it
differs from the preset specification.  This is limited to the active
gptel model and backend names, the system message, active tools, the
response temperature, max tokens and number of conversation turns to
send in queries.  (See `gptel--num-messages-to-send' for the last one.)

This function is added to `write-contents-functions' so that it runs
after every member of `before-save-hook': those may edit the buffer
(trim whitespace, insert a table of contents), which would invalidate
the response boundaries saved here.  It always returns nil, which is
load-bearing: a non-nil return value would tell `basic-save-buffer'
that the buffer has been written, and the actual write would be
skipped.  Errors while saving are demoted to warnings: a failure to
save the state must never prevent the buffer from being saved."
  ;; Errors are caught here rather than with `with-demoted-errors', which
  ;; lets them through when `debug-on-error' is non-nil.
  (condition-case err
      (progn (gptel--save-state-1) nil) ;must stay nil, see docstring
    (error
     (display-warning
      '(gptel save-state)
      (format "Could not save gptel state in buffer \"%s\": %s"
              (buffer-name) (error-message-string err)))
     nil)))                         ;`display-warning' returns non-nil

(defun gptel--save-state-1 ()
  "Save the gptel state in the current buffer.

See `gptel--save-state' for the state that is stored.  Unlike
`gptel--save-state', this may signal an error, and its return value is
not meaningful."
  (run-hooks 'gptel-save-state-hook)
  (if (derived-mode-p 'org-mode)
      (progn
        (require 'gptel-org)
        (gptel-org--save-state))
    (let ((print-escape-newlines t)
          (preset-spec (and gptel--preset
                            (gptel-get-preset gptel--preset))))
      (save-excursion
        (save-restriction

          (if preset-spec
              (add-file-local-variable 'gptel--preset gptel--preset)
            (delete-file-local-variable 'gptel--preset))

          ;; Model and backend
          (if (gptel--preset-mismatch-value preset-spec :model gptel-model)
              (add-file-local-variable 'gptel-model gptel-model))
          (if (gptel--preset-mismatch-value preset-spec :backend gptel-backend)
              (add-file-local-variable 'gptel--backend-name
                                       (gptel-backend-name gptel-backend)))
          ;; System message compat
          ;; TODO(v1.0): Remove this fix for duplicate system prompts
          (delete-file-local-variable 'gptel--system-message)
          ;; System message
          (let ((parsed (car-safe (gptel--parse-directive gptel-system-prompt))))
            (if (gptel--preset-mismatch-value preset-spec :system parsed)
                (add-file-local-variable 'gptel-system-prompt parsed)
              (delete-file-local-variable 'gptel-system-prompt)))
          ;; Tools
          (let ((tool-names (mapcar #'gptel-tool-name gptel-tools)))
            (if (gptel--preset-mismatch-value preset-spec :tools tool-names)
                (add-file-local-variable 'gptel--tool-names tool-names)
              (delete-file-local-variable 'gptel--tool-names)))
          ;; Temperature, max tokens and cutoff
          (if (and (gptel--preset-mismatch-value preset-spec :temperature gptel-temperature)
                   (not (equal (default-value 'gptel-temperature) gptel-temperature)))
              (add-file-local-variable 'gptel-temperature gptel-temperature)
            (delete-file-local-variable 'gptel-temperature))
          (if (and (gptel--preset-mismatch-value preset-spec :max-tokens gptel-max-tokens)
                   gptel-max-tokens)
              (add-file-local-variable 'gptel-max-tokens gptel-max-tokens)
            (delete-file-local-variable 'gptel-max-tokens))
          (if (and (gptel--preset-mismatch-value
                    preset-spec :num-messages-to-send gptel--num-messages-to-send)
                   (natnump gptel--num-messages-to-send))
              (add-file-local-variable 'gptel--num-messages-to-send
                                       gptel--num-messages-to-send)
            (delete-file-local-variable 'gptel--num-messages-to-send))
          (add-file-local-variable
           'gptel--bounds (gptel--valid-bounds (gptel--get-buffer-bounds))))))))

(defun gptel--session-find-file-setup ()
  "Prepare a visited file for holding a gptel session.

Runs from `find-file-hook', which gptel registers itself, so that it
applies as soon as gptel is loaded.  The work is done by
`gptel-org--find-file-setup', which lives in gptel-org: it re-reads the
file with the right coding system, keeps `so-long' from replacing the
major mode, and turns on `gptel-mode' to restore the session, in that
order.

The registration has to be here rather than in gptel-org.el because
gptel loads gptel-org lazily -- from `gptel-mode' and
`gptel--restore-state' -- so a hook registered there does not exist yet
when a session file is first visited, and by the time `gptel-mode'
loads gptel-org it is too late: restoring a session with the coding
system Emacs guessed for a file with a NUL byte in it, or after
`so-long' replaced the major mode, restores the response bounds at the
wrong positions, which is exactly the corruption
`gptel-org--find-file-setup' is meant to prevent.

To keep ordinary file visits free, gptel-org is loaded and called only
if the buffer passes the textual check in `gptel--session-file-p' --
two regexp searches in the first 4kB, no `org-mode', no gptel-org.
Errors are demoted: a broken session file must not make visiting files
fail."
  (with-demoted-errors "gptel: Session setup failed: %S"
    (when (gptel--session-file-p)
      (require 'gptel-org)
      (gptel-org--find-file-setup))))

(add-hook 'find-file-hook #'gptel--session-find-file-setup)


;;; Minor modes and UI

;; NOTE: It's not clear that this is the best strategy:
(cl-pushnew '(gptel . t) (default-value 'text-property-default-nonsticky)
            :test #'equal)

(defun gptel--inherit-stickiness (beg end _pre)
  "Mark any change to an LLM response region as a response.

Intended to be added to `after-change-functions' in gptel chat buffers,
which see for BEG, END and PRE."
  (and (/= beg end) (< end (point-max))
       (and-let* ((val (get-text-property end 'gptel)))
         (add-text-properties
          beg end `(gptel ,val front-sticky (gptel))))))

(defun gptel-markdown--annotate-links (beg end)
  "Annotate Markdown links whose sources will be sent with `gptel-send'.

Search between BEG and END."
  (when gptel-track-media
    (save-excursion
      (goto-char beg) (forward-line -1)
      (let ((link-ovs (cl-loop for o in (overlays-in (point) end)
                               if (overlay-get o 'gptel-track-media)
                               collect o into os finally return os)))
        (while (re-search-forward gptel-markdown--link-regex end t)
          (unless (gptel--in-response-p (1- (point)))
            (let* ((link (markdown-link-at-pos (point)))
                   (from (car link)) (to (cadr link))
                   (link-status (gptel-markdown--validate-link link))
                   (ov (cl-loop for o in (overlays-in from to)
                                if (overlay-get o 'gptel-track-media)
                                return o)))
              (if ov                    ; Ensure overlay over each link
                  (progn (move-overlay ov from to)
                         (setq link-ovs (delq ov link-ovs)))
                (setq ov (make-overlay from to nil t))
                (overlay-put ov 'gptel-track-media t)
                (overlay-put ov 'evaporate t)
                (overlay-put ov 'priority -80))
              ;; Check if link will be sent, and annotate accordingly
              (gptel--annotate-link ov link-status))))
        (and link-ovs (mapc #'delete-overlay link-ovs))))
    `(jit-lock-bounds ,beg . ,end)))

;;;; Header line formatting
(defvar gptel--header-line-info
  '(:eval
    (let* ((model (gptel--model-name gptel-model))
           (system
            (propertize
             (buttonize
              (format "[Prompt: %s]"
                      (or (car-safe (rassoc gptel-system-prompt gptel-directives))
                          (gptel--describe-directive gptel-system-prompt 15)))
              (lambda (&rest _) (gptel-system-prompt)))
             'mouse-face 'highlight
             'help-echo "System message for session"))
           (context
            (and gptel-context
                 (cl-loop
                  for entry in gptel-context
                  if (bufferp (or (car-safe entry) entry)) count it into bufs
                  else count (stringp (or (car-safe entry) entry)) into files
                  finally return
                  (propertize
                   (buttonize
                    (concat "[" (and (> bufs 0) (format "%d buf" bufs))
                            (and (> bufs 1) "s")
                            (and (> bufs 0) (> files 0) ", ")
                            (and (> files 0) (format "%d file" files))
                            (and (> files 1) "s") "]")
                    (lambda (&rest _)
                      (require 'gptel-context)
                      (gptel-context--buffer-setup)))
                   'mouse-face 'highlight
                   'help-echo "Active gptel context"))))
           (toggle-track-media
            (lambda (&rest _)
              (setq-local gptel-track-media (not gptel-track-media))
              (if gptel-track-media
                  (progn
                    (run-hooks 'gptel-refresh-buffer-hook)
                    (message "Sending media from included links."))
                (without-restriction (gptel--annotate-link-clear))
                (message "Ignoring links.  Only link text will be sent."))
              (run-at-time 0 nil #'force-mode-line-update)))
           (track-media
            (and (gptel--model-capable-p 'media)
                 (if gptel-track-media
                     (propertize
                      (buttonize "[Media: Send]" toggle-track-media)
                      'mouse-face 'highlight
                      'help-echo
                      "Sending media from links/urls when supported.\nClick to toggle")
                   (propertize
                    (buttonize "[Media: No]" toggle-track-media)
                    'mouse-face 'highlight
                    'help-echo
                    "Ignoring media from links/urls.\nClick to toggle"))))
           (toggle-tools (lambda (&rest _) (interactive)
                           (run-at-time 0 nil
                                        (lambda () (call-interactively #'gptel-tools)))))
           (tools (when (and gptel-use-tools gptel-tools)
                    (propertize
                     (buttonize (pcase (length gptel-tools)
                                  (0 "[No tools]") (1 "[1 tool]")
                                  (len (format "[%d tools]" len)))
                                toggle-tools)
                     'mouse-face 'highlight
                     'help-echo "Select tools")))
           (usage
            (and-let* ((idx (car-safe gptel--token-usage-strings))
                       (entry (or (nth (1+ idx) gptel--token-usage-strings)
                                  "[usage...]"))
                       (noinfo "[No info]")
                       (toggle-usage
                        (lambda (strings) (interactive)
                          (and (car-safe strings)
                               (cl-callf (lambda (pos) (% (1+ pos) 2)) (car strings))))))
              (buttonize entry toggle-usage gptel--token-usage-strings
                         (concat "Token usage (C = cached tokens)\nLast request: "
                                 (or (cadr gptel--token-usage-strings) noinfo)
                                 "\nThis buffer:  "
                                 (or (caddr gptel--token-usage-strings) noinfo))))))
      (let ((rhs (concat
                  usage (and usage " ") tools (and tools " ")
                  track-media (and track-media " ")
                  context (and context " ") system " "
                  (propertize
                   (buttonize (concat "[" model "]")
                              (lambda (&rest _) (gptel-menu)))
                   'mouse-face 'highlight
                   'help-echo "Model in use"))))
        (concat
         (propertize
          " " 'display
          (if (and (fboundp 'string-pixel-width)
                   (display-graphic-p))
              `(space :align-to (- right (,(string-pixel-width rhs))))
            `(space :align-to (- right ,(+ 5 (string-width rhs))))))
         rhs))))
  "Information segment for the header-line in `gptel-mode'.")

(defun gptel-use-header-line ()
  "Set up the header-line for a gptel buffer.

It is composed of three segments: the backend name, the
status (Ready/Waiting etc) and the info segment, showing the current
context, tools, system prompt, model and more."
  (setq
   header-line-format
   (list '(:eval (concat (propertize " " 'display '(space :align-to 0))
                         (format "%s" (gptel-backend-name gptel-backend))))
         (propertize " Ready" 'face 'success)
         gptel--header-line-info)))

;;;; Token usage display UI
(defvar-local gptel--token-usage nil
  "Token usage details for gptel.

This is a list of two plists, the token usage for the ongoing/last
request and for the buffer/session:

  ((:input ... :output ... :cache ... :cached ...)
   (:input ... :output ... :cache ... :cached ...))")

(defvar-local gptel--token-usage-strings nil
  "Token usage strings formatted for display.

This is a list (IDX REQUEST BUFFER), where IDX is the usage type to
display (0 or 1), and REQUEST and BUFFER are the token usage for the
last request and the buffer/session.")

(defun gptel--format-token-usage (token-plist)
  "Format TOKEN-PLIST (token usage) for display."
  (when token-plist
    (let ((input (plist-get token-plist :input))
          (output (plist-get token-plist :output))
          (cached (plist-get token-plist :cached)))
      (concat
       "[" (and input
                (concat (file-size-human-readable input 'si)
                        (and (numberp cached) (/= cached 0)
                             (format ", C%s"
                                     (file-size-human-readable cached 'si)))
                        "↑"))
       (and output (concat " " (file-size-human-readable output 'si) "↓")) "]"))))

(defun gptel--update-token-usage (tokens &optional tokens-full)
  "Update token usage information for buffer from TOKENS.

TOKENS is the token usage for the current turn.
TOKENS-FULL is the cumulative token usage for the request (so far)."
  (when tokens
    (let ((tokens-full (or tokens-full tokens)))
      (if (not gptel--token-usage)
          (setq gptel--token-usage (list tokens-full (copy-sequence tokens-full)))
        (setcar gptel--token-usage tokens-full)
        (cl-callf gptel--sum-plists (nth 1 gptel--token-usage) tokens))
      (unless gptel--token-usage-strings ;show buffer usage by default
        (setq gptel--token-usage-strings (list 1)))
      (setcdr gptel--token-usage-strings
              (mapcar #'gptel--format-token-usage gptel--token-usage)))))

;;;; Minor mode
;;;###autoload
(define-minor-mode gptel-mode
  "Minor mode for interacting with LLMs."
  :lighter " GPT"
  :keymap
  (let ((map (make-sparse-keymap)))
    (define-key map (kbd "C-c RET") #'gptel-send)
    map)
  (if gptel-mode
      (progn
        (unless (derived-mode-p 'org-mode 'markdown-mode 'text-mode)
          (gptel-mode -1)
          (user-error (format "`gptel-mode' is not supported in `%s'." major-mode)))
        ;; Save the session state as late as possible.  This runs after
        ;; every `before-save-hook' member -- including ones added later,
        ;; which may edit the buffer -- because `basic-save-buffer' runs
        ;; `write-contents-functions' only after that hook is done.
        (add-hook 'write-contents-functions #'gptel--save-state t t)
        (add-hook 'after-change-functions 'gptel--inherit-stickiness nil t)
        (gptel--prettify-preset)
        (cond
         ((derived-mode-p 'org-mode)
          (require 'gptel-org)
          (jit-lock-register 'gptel-org--annotate-links)
          ;; Work around bug in `org-fontify-extend-region'.
          (add-hook 'gptel-post-response-functions #'font-lock-flush nil t))
         ((derived-mode-p 'markdown-mode)
          (font-lock-add-keywords ;keymap is a font-lock-managed property in markdown-mode
           nil '(("^```[ \t]*\\([[:alpha:]][^\n]*\\)?$" ;match code fences
                  0 (list 'face nil 'keymap gptel--markdown-block-map))))
          (jit-lock-register 'gptel-markdown--annotate-links)))
        (gptel--restore-state)
        (if gptel-use-header-line
            (progn (setq gptel--old-header-line header-line-format)
                   (gptel-use-header-line))
          (gptel--update-status " Ready" 'success)))
    (remove-hook 'write-contents-functions #'gptel--save-state t)
    (remove-hook 'after-change-functions 'gptel--inherit-stickiness t)
    (cond
     ((derived-mode-p 'org-mode)
      (jit-lock-unregister #'gptel-org--annotate-links)
      (without-restriction (gptel--annotate-link-clear)))
     ((derived-mode-p 'markdown-mode)
      (jit-lock-unregister #'gptel-markdown--annotate-links)
      (without-restriction (gptel--annotate-link-clear))))
    (gptel--prettify-preset)
    (if gptel-use-header-line
        (setq header-line-format gptel--old-header-line
              gptel--old-header-line nil)
      (setq mode-line-process nil))))

;; ;TODO(request-lib): Declaration no longer needed
(defvar gptel--fsm-last)                ;Defined further below
(defun gptel--update-status (msg &optional face)
  "Update status MSG with FACE."
  (when gptel-mode
    (let* ((inspect (lambda (&rest _) (gptel--inspect-fsm)))
           (button (propertize (buttonize msg inspect)
                              'mouse-face 'highlight)))
      (when face (setq button (propertize button 'face face)))
      (if gptel-use-header-line
          (and (consp header-line-format) (setf (nth 1 header-line-format) button))
        (if (equal msg " Ready")
            (setq mode-line-process
                  `(:eval (concat " " (buttonize (gptel--model-name gptel-model)
                                                 ,inspect))))
          (setq mode-line-process button)
          (message msg))))
    (force-mode-line-update)))


;;;; gptel-highlight-mode

(defcustom gptel-highlight-methods '(margin)
  "Types of LLM response highlighting used by `gptel-highlight-mode'.

This must be a list of symbols denoting types of highlighting for LLM responses:
- face: highlight LLM responses using face `gptel-response-highlight'.
- fringe: highlight using a (left) fringe marker.
- margin: highlight in the (left) display margin.

margin and fringe markings are mutually exclusive, and use the
`gptel-response-fringe-highlight' face."
  :type '(set (const :tag "Fringe marker" fringe)
              (const :tag "Face highlighting" face)
              (const :tag "Margin indicator" margin))
  :group 'gptel)

(defface gptel-response-highlight
  '((((background light) (min-colors 88)) :background "linen" :extend t)
    (((background dark)  (min-colors 88)) :background "gray14" :extend t)
    (t :inherit mode-line))
  "Face used to highlight LLM responses when using `gptel-highlight-mode'.

To enable this face for responses, `gptel-highlight-methods' must be set."
  :group 'gptel)

(defface gptel-response-fringe-highlight
  ;; NOTE: Remove conditional after we drop Emacs 28.1 (#1254)
  (if (< emacs-major-version 29)
      '((t :inherit outline-1 :height 1.0))
    '((t :inherit outline-1 :height reset)))
  "LLM response fringe/margin face when using `gptel-highlight-mode'.

To enable response highlights in the fringe, `gptel-highlight-methods'
must be set."
  :group 'gptel)

(define-fringe-bitmap 'gptel-highlight-fringe
  (make-vector 28 #b01100000)
  nil nil 'center)

;; Common options for margin indicator:
;; BOX DRAWINGS LIGHT VERTICAL  0x002502
;; LEFT ONE QUARTER BLOCK       0x00258E
;; LEFT THREE EIGHTHS BLOCK     0x00258D
;; BOX DRAWINGS HEAVY VERTICAL  0x002503
;; VERTICAL ONE EIGHTH BLOCK-2  0x01FB70

(defun gptel-highlight--margin-prefix (type)
  "Create margin prefix string for TYPE.

Supported TYPEs are response, ignore and tool calls."
  (propertize ">" 'display
              `( (margin left-margin)
                 ,(propertize "▎" 'face
                              (pcase type
                                ('response 'gptel-response-fringe-highlight)
                                ('ignore 'shadow)
                                (`(tool . ,_) 'shadow))))))

(defun gptel-highlight--fringe-prefix (type)
  "Create fringe prefix string for TYPE.

Supported TYPEs are response, ignore and tool calls."
  (propertize ">" 'display
              `( left-fringe gptel-highlight-fringe
                 ,(pcase type
                    ('response 'gptel-response-fringe-highlight)
                    ('ignore 'shadow)
                    (`(tool . ,_) 'shadow)))))

(defun gptel-highlight--decorate (ov &optional val)
  "Decorate gptel indicator overlay OV whose type is VAL."
  (overlay-put ov 'evaporate t)
  (overlay-put ov 'gptel-highlight t)
  (when (memq 'face gptel-highlight-methods)
    (overlay-put ov 'font-lock-face
                 (pcase val
                   ('response 'gptel-response-highlight)
                   ('ignore 'shadow)
                   (`(tool . ,_) 'shadow))))
  (when-let* ((prefix
               (cond ((memq 'margin gptel-highlight-methods)
                      (gptel-highlight--margin-prefix (or val 'response)))
                     ((memq 'fringe gptel-highlight-methods)
                      (gptel-highlight--fringe-prefix (or val 'response))))))
    (overlay-put ov 'line-prefix prefix)
    (overlay-put ov 'wrap-prefix prefix)))

(defun gptel-highlight--update (beg end)
  "JIT-lock function: mark gptel response/reasoning regions.

BEG and END delimit the region to refresh."
  (save-excursion                ;Scan across region for the gptel text property
    (let ((prev-pt (goto-char end)))
      (while (and (goto-char (previous-single-property-change
                              (point) 'gptel nil beg))
                  (/= (point) prev-pt))
        (pcase (get-char-property (point) 'gptel)
          ((and (or 'response 'ignore `(tool . ,_)) val)
           (if-let* ((ov (or (cdr-safe (get-char-property-and-overlay
                                        (point) 'gptel-highlight))
                             (cdr-safe (get-char-property-and-overlay
                                        prev-pt 'gptel-highlight))))
                     (from (overlay-start ov)) (to (overlay-end ov)))
               (unless (<= from (point) prev-pt to)
                 (move-overlay ov (min from (point)) (max to prev-pt)))
             (gptel-highlight--decorate ;Or make new overlay covering just region
              (make-overlay (point) prev-pt nil t) val)))
          ('nil                     ;If there's an overlay, we need to split it.
           (when-let* ((ov (cdr-safe (get-char-property-and-overlay
                                      (point) 'gptel-highlight)))
                       (from (overlay-start ov)) (to (overlay-end ov)))
             (move-overlay ov from (point)) ;Move overlay to left side
             (gptel-highlight--decorate     ;Make a new one on the right
              (make-overlay prev-pt to nil t)
              (get-char-property prev-pt 'gptel)))))
        (setq prev-pt (point)))))
  `(jit-lock-bounds ,beg . ,end))

(define-minor-mode gptel-highlight-mode
  "Visually highlight LLM respones regions.

Highlighting is via fringe or margin markers, and optionally a response
face.  See `gptel-highlight-methods' for highlighting methods, and
`gptel-response-highlight' and `gptel-response-fringe-highlight' for the
faces.

This minor mode can be used anywhere in Emacs, and not just gptel chat
buffers."
  :lighter nil
  :global nil
  (cond
   (gptel-highlight-mode
    (when (memq 'margin gptel-highlight-methods)
      (setq left-margin-width (1+ left-margin-width))
      (if-let* ((win (get-buffer-window (current-buffer))))
          (set-window-buffer win (current-buffer))))
    (jit-lock-register #'gptel-highlight--update)
    (gptel-highlight--update (point-min) (point-max)))
   (t (when (memq 'margin gptel-highlight-methods)
        (setq left-margin-width (max (1- left-margin-width) 0))
        (if-let* ((win (get-buffer-window (current-buffer))))
            (set-window-buffer win (current-buffer))))
      (jit-lock-unregister #'gptel-highlight--update)
      (without-restriction
        (remove-overlays nil nil 'gptel-highlight t)))))


;;; State machine additions for `gptel-send'.

(defvar gptel-send--transitions
  `((INIT . ((t                       . WAIT)))
    (WAIT . ((t                       . TYPE)))
    (TYPE . ((,#'gptel--error-p       . ERRS)
             (,#'gptel--tool-use-p    . TPRE)
             (t                       . DONE)))
    (TPRE . ((,#'gptel--error-p       . ERRS)
             (t                       . TOOL)))
    (TOOL . ((t                       . TRET)))
    (TRET . ((,#'gptel--error-p       . ERRS)
             (,#'gptel--tool-steer-p  . TSTR)
             (,#'gptel--tool-result-p . WAIT)
             (t                       . DONE)))
    (TSTR . ((,#'gptel--tool-result-p . WAIT)
             (t                       . DONE))))
  "Alist specifying state transitions for `gptel-send'.

See `gptel-request--transitions' for details.")

(defvar gptel-send--handlers
  `((WAIT ,#'gptel--handle-wait ,#'gptel--update-wait)
    (TYPE ,#'gptel--handle-pre-insert)
    (ERRS ,#'gptel--handle-error ,#'gptel--fsm-last)
    (TPRE ,#'gptel--handle-token-usage ,#'gptel--handle-pre-tool
          ,#'gptel--fsm-transition)
    (TOOL ,#'gptel--update-tool-call ,#'gptel--handle-tool-use
          ,#'gptel--update-tool-ask)
    (TRET ,#'gptel--handle-post-tool ,#'gptel--handle-tool-result)
    (TSTR ,#'gptel--handle-tool-steer)
    (DONE ,#'gptel--handle-post-insert ,#'gptel--fsm-last)
    (ABRT ,#'gptel--handle-abort))
  "Alist specifying handlers for `gptel-send' state transitions.

See `gptel-request--handlers' for details.")

(defvar-local gptel--fsm-last nil
  "State machine for latest request in the buffer.")

(defsubst gptel--fsm-live-p (&optional fsm)
  "Check if FSM is a live (ongoing) request.
Defaults to checking the variable `gptel--fsm-last'."
  (unless fsm (setq fsm gptel--fsm-last))
  (and fsm (not (memq (gptel-fsm-state fsm) '(ERRS ABRT DONE)))))

(defun gptel--fsm-last (fsm)
    "Capture the latest request state FSM for introspection."
    (let ((info (gptel-fsm-info fsm)))
      (unless gptel-log-level
        (let ((data (plist-get info :data)))
          (dolist (key '(:messages :contents :query))
            (setf (plist-get data key) nil))))
      (setf (gptel-fsm-info fsm)
            (plist-put info :end-time (current-time-string)))
      (with-current-buffer (plist-get info :buffer)
        (setq gptel--fsm-last fsm))))

(defun gptel--inspect-fsm (&optional fsm)
  "Inspect gptel request state FSM.

FSM defaults to the state of the last request in the current
buffer."
  (unless fsm
    (setq fsm (or gptel--fsm-last
                  (cadr (cl-find-if
                         (lambda (proc-list)
                           (eq (thread-first (cadr proc-list)
                                             (gptel-fsm-info)
                                             (plist-get :buffer))
                               (current-buffer)))
                         gptel--request-alist)))))
  (unless (cl-typep fsm 'gptel-fsm)
    (user-error "No gptel request log in this buffer yet!"))
  (require 'tabulated-list)
  (with-current-buffer (get-buffer-create "*gptel-diagnostic*")
    (setq tabulated-list-format [("Request attribute" 30 t) ("Value" 30)])
    (let* ((pb (lambda (s) (propertize s 'face 'font-lock-builtin-face)))
           (ps (lambda (s) (propertize s 'face 'font-lock-string-face)))
           (fmt (lambda (s) (cond ((memq (car-safe s) '(closure lambda))
                              (format "#<lambda %#x>" (sxhash s)))
                             ((byte-code-function-p s)
                              (format "#<compiled %#x>" (sxhash s)))
                             ((stringp s) (string-replace "\n" "⮐ " s))
                             (t (prin1-to-string s)))))
           (inhibit-read-only t)
           (info (gptel-fsm-info fsm))
           (entries-info
            (cl-loop
             for idx upfrom 3
             for (key val) on info by #'cddr
             unless (memq key '(:data :history :tools
                                :partial_text :partial_json))
             collect
             (list idx `[,(funcall pb (symbol-name key))
                         ,(funcall ps (funcall fmt val))])))
           (entries-data
            (cl-loop
             for idx upfrom 50
             for (key val) on (plist-get info :data) by #'cddr
             unless (memq key '(:messages :stream :contents :query))
             collect
             (list idx `[,(funcall pb (symbol-name key))
                         ,(funcall ps (funcall fmt val))]))))
      (setq tabulated-list-entries
            (nconc (list `(2 [,(funcall pb ":state")
                              ,(funcall ps
                                (mapconcat
                                 fmt (reverse (cons (gptel-fsm-state fsm)
                                               (plist-get info :history)))
                                 " → "))]))
                   entries-info
                   entries-data))
      (tabulated-list-print)
      (tabulated-list-mode)
      (tabulated-list-init-header)
      (hl-line-mode 1)
      (display-buffer
       (current-buffer)
       '((display-buffer-in-side-window)
         (side . bottom)
         (window-height . fit-window-to-buffer)
         (slot . 10)
         (body-function . select-window))))))

(defun gptel--close-unterminated-blocks (info &optional completed)
  "Close Org blocks left open in INFO's response region.

gptel inserts a block's closing `#+end_...' line only when the backend
reports the end of the block (`#+end_reasoning', `#+end_tool') or the
end of the stream.  A response that is aborted, that times out, or
whose stream dies therefore leaves `#+begin_reasoning',
`#+begin_tool' or a converted code fence (`#+begin_src') without its
closing line.  Org then reads the rest of the buffer -- and so does
`gptel-org' when it builds the next request -- as block contents.

Append the missing closing lines, innermost block first.  Nothing is
inserted when the region is balanced, so running this for every
response is harmless.

COMPLETED is non-nil for a response that finished normally, in which
case only `gptel-close-unterminated-blocks' set to t applies.  See
that variable."
  (when (if completed
            (eq gptel-close-unterminated-blocks t)
          gptel-close-unterminated-blocks)
    (when-let* ((start-marker (plist-get info :position))
                (buffer (marker-buffer start-marker))
                ((buffer-live-p buffer)))
      (with-current-buffer buffer
        (when (and (derived-mode-p 'org-mode)
                   (not (plist-get info :in-place))
                   (not buffer-read-only))
          (let ((end (marker-position (or (plist-get info :tracking-marker)
                                          start-marker)))
                (open nil))
            (save-excursion
              (goto-char (marker-position start-marker))
              (while (re-search-forward
                      "^[ \t]*#\\+\\(begin\\|end\\)_\\([^ \t\n]+\\)" end t)
                (let ((name (downcase (match-string 2))))
                  (if (equal (match-string 1) "begin")
                      (push name open)
                    (when (equal (car open) name) (pop open))))))
            (when open
              (save-excursion
                (when-let* ((tm (plist-get info :tracking-marker)))
                  (set-marker-insertion-type tm t))
                (goto-char end)
                (unless (bolp) (insert "\n"))
                (insert (mapconcat (lambda (name) (concat "#+end_" name))
                                   open "\n")
                        "\n")
                (when-let* ((tm (plist-get info :tracking-marker)))
                  (set-marker-insertion-type tm nil))))))))))

;;;; State machine handlers
;; The next few functions are default state handlers for gptel-send, see
;; `gptel-send--handlers'.

(defun gptel--response-inserting-p (info)
  "Return non-nil if INFO's response is inserted into a buffer.

This is the case unless the caller of `gptel-request' supplied its
own `:callback', as `gptel-rewrite' and the `Agent' tool do.  Their
responses are not inserted as text, so they have no insertion point
to insert a tool call block -- or an indicator for it -- at."
  (memq (plist-get info :callback)
        '(gptel--insert-response gptel-curl--stream-insert-response)))

(defun gptel--handle-pre-insert (fsm)
  "Tasks before inserting the LLM response for state FSM.

Handle read-only buffers and run pre-response hooks (but only if
the request succeeded)."
  (let* ((info (gptel-fsm-info fsm))
         (start-marker (plist-get info :position)))
    (when (gptel--response-inserting-p info)
      (with-current-buffer (marker-buffer start-marker)
        (when (or buffer-read-only (get-char-property start-marker 'read-only))
          (cond
           ((derived-mode-p 'vterm-mode)
            (require 'gptel-integrations)
            (gptel--vterm-pre-insert info))
           (t
            (message "Buffer is read only, displaying reply in buffer \"*LLM response*\"")
            (display-buffer
             (with-current-buffer (get-buffer-create "*LLM response*")
               (visual-line-mode 1)
               (goto-char (point-max))
               (move-marker start-marker (point) (current-buffer))
               (current-buffer))
             '((display-buffer-reuse-window
                display-buffer-pop-up-window)
               (reusable-frames . visible))))))))
    (with-current-buffer (marker-buffer start-marker)
      (when (plist-get info :stream)
        (gptel--update-status " Typing..." 'success))
      (save-excursion
        (goto-char start-marker)
        (when (and (member (plist-get info :http-status) '("200" "100"))
                   gptel-pre-response-hook)
          (run-hooks 'gptel-pre-response-hook))))))

(defun gptel--handle-post-insert (fsm)
  "Tasks after successfully inserting the LLM response with state FSM.

Indicate gptel status, pulse the inserted text and run post-response hooks.

No state transition here since that's handled by the process sentinels."
  (let* ((info (gptel-fsm-info fsm))
         (start-marker (plist-get info :position))
         (tracking-marker (or (plist-get info :tracking-marker)
                              start-marker))
         ;; start-marker may have been moved if :buffer was read-only
         (gptel-buffer (marker-buffer start-marker)))
    (gptel--close-unterminated-blocks info 'completed)
    (gptel--clear-tool-progress info)
    ;; The user may have killed the buffer while the request ran: there is
    ;; then nothing left to update, and nowhere to run the hooks.
    (when (buffer-live-p gptel-buffer)
      (with-current-buffer gptel-buffer
        (if (not tracking-marker)         ;Empty response
            (when gptel-mode (gptel--update-status " Empty response" 'success))
          (set-marker-insertion-type tracking-marker nil) ;Lock tracking-marker
          (when gptel-mode
            (unless (plist-get info :in-place)
              (save-excursion (goto-char tracking-marker)
                              (insert gptel-response-separator
                                      (gptel-prompt-prefix-string))))
            (gptel--update-status  " Ready" 'success)
            (gptel--update-token-usage (plist-get info :tokens)
                                       (plist-get info :tokens-full)))))
      ;; Run hook in visible window to set window-point, BUG #269
      (if-let* ((gptel-window (get-buffer-window gptel-buffer 'visible)))
          (with-selected-window gptel-window
            (mapc (lambda (f) (funcall f info)) (plist-get info :post))
            (run-hook-with-args
             'gptel-post-response-functions
             (marker-position start-marker) (marker-position tracking-marker)))
        (with-current-buffer gptel-buffer
          (mapc (lambda (f) (funcall f info)) (plist-get info :post))
          (run-hook-with-args
           'gptel-post-response-functions
           (marker-position start-marker) (marker-position tracking-marker))))
      ;; Only a completed response is saved: `gptel--handle-error' and
      ;; `gptel--handle-abort' run the hook above too, and saving half a
      ;; conversation there is not what `gptel-autosave' is for.
      (with-current-buffer gptel-buffer
        (when (and (buffer-local-value 'gptel-mode gptel-buffer) gptel-autosave)
          (gptel--autosave))))))

(defun gptel--handle-error (fsm)
  "Check for errors in request state FSM.

Perform UI updates and run post-response hooks.  Nothing is reported
if the buffer FSM was writing into is gone: the error is recorded in
the request state, but there is no status line to show it in and no
hooks to run there."
  (gptel--clear-tool-progress (gptel-fsm-info fsm))
  (when-let* ((info (gptel-fsm-info fsm))
              (error-data (plist-get info :error))
              (gptel-buffer (plist-get info :buffer))
              ;; The user may have killed the buffer while the request ran:
              ;; the error is then only recorded, not reported.
              ((buffer-live-p gptel-buffer)))
    (let* ((status (plist-get info :status))
           (start-marker (plist-get info :position))
           (tracking-marker (or (plist-get info :tracking-marker)
                                start-marker))
           (backend-name
            (gptel-backend-name
             (buffer-local-value 'gptel-backend gptel-buffer))))
      (gptel--close-unterminated-blocks info)
      (if (stringp error-data)
          (message "%s error: (%s) %s" backend-name status (string-trim error-data))
        (when-let* ((error-type (plist-get error-data :type)))
          (setq status (concat "("  status ") "
                               (string-trim (gptel--to-string error-type)))))
        (when-let* ((error-msg (plist-get error-data :message)))
          (message "%s error: (%s) %s" backend-name status
                   (string-trim (gptel--to-string error-msg)))))
      (if-let* ((gptel-window (get-buffer-window gptel-buffer 'visible)))
          (with-selected-window gptel-window
            (mapc (lambda (f) (funcall f info)) (plist-get info :post))
            (run-hook-with-args
             'gptel-post-response-functions
             (marker-position start-marker) (marker-position tracking-marker)))
        (with-current-buffer gptel-buffer
          (mapc (lambda (f) (funcall f info)) (plist-get info :post))
          (run-hook-with-args
           'gptel-post-response-functions
           (marker-position start-marker) (marker-position tracking-marker))))
      (with-current-buffer gptel-buffer
        (when gptel-mode
          (gptel--update-status (format " Error: %s" status) 'error)
          (gptel--update-token-usage (plist-get info :tokens)
                                     (plist-get info :tokens-full)))))))

(defun gptel--handle-abort (fsm)
  "Perform UI update on `gptel-abort' for FSM.

Nothing is done if the buffer FSM was writing into is gone: there is
no status line to update and no hooks to run in it."
  (gptel--clear-tool-progress (gptel-fsm-info fsm))
  (when-let* ((info (gptel-fsm-info fsm))
              (gptel-buffer (plist-get info :buffer))
              ;; The user may have killed the buffer while the request ran.
              ((buffer-live-p gptel-buffer))
              (start-marker (plist-get info :position))
              (tracking-marker (or (plist-get info :tracking-marker)
                                   start-marker)))
    (gptel--close-unterminated-blocks info)
    (if-let* ((gptel-window (get-buffer-window gptel-buffer 'visible)))
        (with-selected-window gptel-window
          (mapc (lambda (f) (funcall f info)) (plist-get info :post))
          (run-hook-with-args
           'gptel-post-response-functions
           (marker-position start-marker) (marker-position tracking-marker)))
      (with-current-buffer gptel-buffer
        (mapc (lambda (f) (funcall f info)) (plist-get info :post))
        (run-hook-with-args
         'gptel-post-response-functions
         (marker-position start-marker) (marker-position tracking-marker))))
    (with-current-buffer gptel-buffer
      (when gptel-mode
        (gptel--update-status  " Abort" 'error)
        (gptel--update-token-usage (plist-get info :tokens)
                                   (plist-get info :tokens-full))))))

;; NOTE: Some other FSM handlers do this internally instead of calling this
;; dedicated function.
(defun gptel--handle-token-usage (fsm)
  "Update token usage in gptel buffers for FSM."
  (let* ((info (gptel-fsm-info fsm))
         (buffer (plist-get info :buffer)))
    (when (and (buffer-live-p buffer)
               (buffer-local-value 'gptel-mode buffer))
      (with-current-buffer buffer
        (gptel--update-token-usage (plist-get info :tokens)
                                   (plist-get info :tokens-full))))))

(defun gptel--handle-pre-tool (fsm)
  "Run `gptel-pre-tool-call-functions' for FSM."
  (let* ((info (gptel-fsm-info fsm))
         (buffer (plist-get info :buffer)))
    (when (buffer-local-value 'gptel-pre-tool-call-functions buffer)
      ;; This function might run many times, so only act on the remaining tool calls.
      (let ((tool-use (cl-remove-if (lambda (tc) (plist-get tc :result))
                                    (plist-get info :tool-use)))
            (hook-func-args (list :buffer (buffer-name buffer)
                                  :backend (plist-get info :backend)
                                  :model (plist-get info :model))))
        (with-current-buffer buffer
          (run-hook-wrapped             ; Run pre tool call functions
           'gptel-pre-tool-call-functions
           (lambda (hook-func)
             (prog1 nil
               (dolist (tool-call tool-use)
                 (let* ((name (plist-get tool-call :name))
                        (args (plist-get tool-call :args))
                        (hook-func-result
                         (with-demoted-errors "gptel-pre-tool-call hook error: %S"
                           (funcall hook-func (nconc (list :name name :args args)
                                                     hook-func-args)))))
                   (if (plist-get hook-func-result :stop) ; Stop the request immediately
                       (let ((reason (or (plist-get hook-func-result :stop-reason)
                                         (concat "Request stopped by pre-tool-call hook "
                                                 (and (symbolp hook-func)
                                                      (symbol-name hook-func))
                                                 " (tool \"" name "\")"))))
                         (plist-put info :stop-reason reason)
                         (plist-put info :status "Stopped by hook")
                         (plist-put info :error reason))
                     ;; if hook-func returns :confirm, add the check
                     (when-let* ((confirm-tail
                                  (plist-member hook-func-result :confirm)))
                       (plist-put tool-call :confirm (cadr confirm-tail)))
                     ;; if hook-func returns :args or :name, replace in the call
                     (when (or (plist-get hook-func-result :args)
                               (plist-get hook-func-result :name))
                       ;; Merge with args in the messages array sent to the LLM
                       (gptel--inject-tool-call
                        (plist-get info :backend) (plist-get info :data)
                        tool-call hook-func-result)
                       ;; Merge with the tool-call in tool-use that actually runs
                       (gptel--merge-plists tool-call hook-func-result))
                     ;; TODO(tool-hooks): :block behavior not final!
                     (let ((blockp (plist-get hook-func-result :block))
                           (result (plist-get hook-func-result :result)))
                       (when blockp
                         (plist-put tool-call :error t)
                         ;; :error is what the backend reports to the model;
                         ;; :failed is what the block's header says, see
                         ;; `gptel--tool-call-outcome'.
                         (plist-put tool-call :failed t)
                         (setq result
                               (concat "<tool_call_error>\n"
                                       (if (stringp blockp) blockp
                                         (format "Tool %s blocked by user" name))
                                       "\n</tool_call_error>")))
                       (when result
                         (gptel--process-tool-call
                          fsm (cl-find-if (lambda (ts) (equal (gptel-tool-name ts) name))
                                          (plist-get info :tools))
                          tool-call result))))))))))))))

(defun gptel--handle-post-tool (fsm)
  "Run `gptel-post-tool-call-functions' for FSM.

Also run the request-local :post-tool functions."
  (let* ((info (gptel-fsm-info fsm))
         (buffer (plist-get info :buffer))
         (post-tool (plist-get info :post-tool)))
    (when (buffer-local-value 'gptel-post-tool-call-functions buffer)
      (let ((hook-func-args (list :buffer (buffer-name buffer)
                                  :backend (plist-get info :backend)
                                  :model (plist-get info :model))))
        (with-current-buffer buffer
          (run-hook-wrapped             ; Run pre tool call functions
           'gptel-post-tool-call-functions
           (lambda (hook-func)
             (prog1 nil
               (dolist (tool-call (plist-get info :tool-use))
                 (let* ((name (plist-get tool-call :name))
                        (args (plist-get tool-call :args))
                        (hook-func-result
                         (with-demoted-errors "gptel-post-tool-call hook error: %S"
                           (funcall hook-func
                                    (nconc (list :name name :args args
                                                 :result (plist-get tool-call :result))
                                           hook-func-args)))))
                   (if (plist-get hook-func-result :stop)
                       (let ((reason (or (plist-get hook-func-result :stop-reason)
                                         (concat "Request stopped by post-tool-call hook "
                                                 (and (symbolp hook-func)
                                                      (symbol-name hook-func))
                                                 " (tool \"" name "\")"))))
                         (plist-put info :stop-reason reason)
                         (plist-put info :status "Stopped by hook")
                         (plist-put info :error reason))
                     ;; TODO(tool-hooks): :block behavior not final!
                     (let ((blockp (plist-get hook-func-result :block))
                           (result (plist-get hook-func-result :result)))
                       (when blockp
                         (plist-put tool-call :error t)
                         (plist-put tool-call :failed t)
                         (setq result
                               (concat "<tool_call_error>\n"
                                       (if (stringp blockp) blockp
                                         (format "Tool %s blocked by user" name))
                                       "\n</tool_call_error>")))
                       (when result
                         (cl-loop       ; Update results sent to callback
                          for call in (plist-get info :tool-result)
                          for (spec stored-args _) = call
                          when (and (equal (gptel-tool-name spec) name)
                                    (null (cl-set-difference
                                           stored-args args :test #'equal)))
                          do (setf (caddr call) result) and return nil
                          finally
                          (display-warning
                           '(gptel tools)
                           (format "Tool %s: Could not replace tool results" name)))
                         ;; Update results sent to LLM
                         (plist-put tool-call :result result))))))))))))
    (when post-tool
      (mapc (lambda (f) (funcall f info)) (plist-get info :post-tool))
      (plist-put info :post-tool nil))))

(defun gptel--handle-tool-steer (fsm)
  "Handle steering messages during tool use for FSM."
  (when-let* ((info (gptel-fsm-info fsm))
              (steer-list (plist-get info :steering-message))
              ;; TODO(steer) We support multiple steering messages but there is
              ;; no support for it in the UI yet (in-buffer or from the menu)
              (steer (apply #'concat (ensure-list steer-list))))
    ;; Inject the steering message into the messages array as a user message
    (gptel--inject-prompt
     (plist-get info :backend) (plist-get info :data)
     (gptel--parse-list (plist-get info :backend) (list steer)))
    ;; Close reasoning block if required
    (when (eq (plist-get info :reasoning-block) 'in)
      (funcall (plist-get info :callback) '(reasoning . t) info))
    ;; Insert the steering message response buffer
    (funcall (plist-get info :callback) (concat "\n" steer "\n") info 'raw)
    (plist-put info :steering-message nil))
  (gptel--fsm-transition fsm))

(defun gptel--update-wait (fsm)
  "Update gptel's status in FSM after sending a request.
Also record the FSM for introspection and other actions."
  (with-current-buffer (plist-get (gptel-fsm-info fsm) :buffer)
    (setq gptel--fsm-last fsm)
    (when gptel-mode
      (gptel--update-status " Waiting..." 'warning))))

(defun gptel--update-tool-call (fsm)
  "Update gptel's status in FSM when calling a tool."
  (with-current-buffer (plist-get (gptel-fsm-info fsm) :buffer)
    (setq gptel--fsm-last fsm)
    (when gptel-mode
      (if-let* ((info (gptel-fsm-info fsm))
                (names (cl-loop for call in (plist-get info :tool-use)
                                collect (plist-get call :name))))
          (gptel--update-status
           (concat
            (propertize
             (if (length> names 1) " Calling tools (" " Calling tool (")
             'face 'mode-line-emphasis)
            (mapconcat (lambda (name) (propertize name 'face 'font-lock-keyword-face))
                       names (propertize ", " 'face 'mode-line-emphasis))
            (propertize ")" 'face 'mode-line-emphasis)))
        ;; FIXME: Is this branch reachable?
        (gptel--update-status " Calling tool..." 'mode-line-emphasis)))))

(defun gptel--update-tool-ask (fsm)
  "Update gptel's status in FSM when there are pending tool-calls."
  (when (plist-get (gptel-fsm-info fsm) :tool-pending)
    (plist-put (gptel-fsm-info fsm) :tool-pending nil)
    (let* ((info (gptel-fsm-info fsm))
           (buf (plist-get info :buffer)))
      (with-current-buffer buf
        (when gptel-mode
          (gptel--update-status " Run tools?" 'mode-line-emphasis))))))

(defun gptel--tool-steer-p (info)
  "Check if INFO contains any steering messages."
  (plist-get info :steering-message))


;;; Send queries, handle responses
;;;###autoload
(defun gptel-send (&optional arg)
  "Submit this prompt to the current LLM backend.

By default, the contents of the buffer up to the cursor position
are sent.  If the region is active, its contents are sent
instead.

The response from the LLM is inserted below the cursor position
at the time of sending.

To change this behavior, model parameters, or interact with a query
already in progress, use prefix arg ARG:

- Use a prefix arg of \\[universal-argument] to bring up a menu with
  more options.

- Use a prefix arg of 0 to add more instructions to a request already in
  progress.  The instructions are read from the active region, or from
  text entered below an ongoing response.  This is sent when the LLM
  next makes tool calls, so if no tools are provided or called the
  additional instructions are ignored.

This command is asynchronous, you can continue to use Emacs while
waiting for the response."
  (interactive "P")
  (pcase arg
    (0 (gptel-send--steer))
    ('(4) (require 'gptel-transient nil t) (call-interactively #'gptel-menu))
    (_
     (let ((fsm (gptel-make-fsm :table gptel-send--transitions
                                :handlers gptel-send--handlers)))
       (gptel-request nil
         :stream gptel-stream
         :transforms gptel-prompt-transform-functions
         :fsm fsm)
       (message "Querying %s..."
                (thread-first (gptel-fsm-info fsm)
                              (plist-get :backend)
                              (or gptel-backend)
                              (gptel-backend-name))))
     (gptel--update-status " Waiting..." 'warning))))

(defun gptel-send--steer ()
  "Mark active region or text following a response as a steering message."
  (unless (gptel--fsm-live-p)
    (user-error "No active gptel request in this buffer; nothing to steer"))
  (if-let* (((eq (get-pos-property (point) 'gptel) 'steer))
            (ov (or (cdr (get-char-property-and-overlay (point) 'gptel))
                    (cdr (get-char-property-and-overlay (1- (point)) 'gptel)))))
      ;; Cancel pending steering message
      (progn (delete-overlay ov) (message "Steering message canceled"))
    (let* ((info (gptel-fsm-info gptel--fsm-last))
           (sm (plist-get info :position))
           (tracking-marker (plist-get info :tracking-marker))
           (bounds                      ;Find the bounds of the steering prompt
            (cond
             ((use-region-p) (deactivate-mark) (car-safe (region-bounds)))
             ((and tracking-marker (> (point) tracking-marker))
              (cons (save-excursion
                      (goto-char tracking-marker) (skip-chars-forward " \t\n")
                      (point))
                    (point)))
             ((and (>= (point) sm) (not (get-text-property (point) 'gptel)))
              (cons (save-excursion
                      (goto-char        ;Go to start of steering message
                       (max (previous-single-property-change ;below response
                             (point) 'gptel nil (or sm (point-min)))
                            (previous-single-property-change ;below pending tool call
                             (point) 'read-only nil (or sm (point-min)))))
                      (skip-chars-forward " \r\t\n") (point))
                    (point))))))
      (unless (and bounds (> (cdr bounds) (car bounds)))
        (user-error "No steering message at point"))
      (letrec ((steer-ov (make-overlay (car bounds) (cdr bounds) nil t t))
               (clear-steer-ov
                (lambda (req-info)
                  (plist-put req-info :post
                             (delete move-steer-msg (plist-get req-info :post)))
                  (when-let* ((obuf (overlay-buffer steer-ov))
                              (beg (overlay-start steer-ov))
                              (end (overlay-end steer-ov))
                              (msg (string-trim-right
                                    (with-current-buffer obuf
                                      (buffer-substring-no-properties beg end)))))
                    (with-current-buffer obuf
                      (delete-region beg end) (delete-overlay steer-ov))
                    (if (string-blank-p msg)
                        (message "Buffer \"%s\": steering message is blank, canceling"
                                 (buffer-name obuf))
                      (plist-put req-info :steering-message msg)))))
               (move-steer-msg (lambda (req-info)
                                 (funcall clear-steer-ov req-info)
                                 (gptel-send--steer-relocate req-info))))
        (overlay-put steer-ov 'gptel 'steer)
        (overlay-put steer-ov 'evaporate t)
        (overlay-put steer-ov 'face 'warning)
        (overlay-put
         steer-ov 'before-string
         (concat (propertize "QUEUED" 'face '(:inherit shadow :box -1))
                 (propertize ": " 'face 'shadow)))
        (plist-put info :post (cons move-steer-msg (plist-get info :post)))
        (plist-put info :post-tool
                   (cons clear-steer-ov (plist-get info :post-tool)))))))

(declare-function json-pretty-print-buffer "json")
(defun gptel--inspect-query (&optional request-fsm format)
  "Show the full LLM query that will be sent in a buffer.

This functions as a dry run of `gptel-send'.  The request data
may be edited and the query continued from this buffer.

REQUEST-FSM is the state of the request, as returned by
`gptel-request'.  If FORMAT is the symbol json, show the encoded
JSON query instead of the Lisp structure gptel uses."
  (unless request-fsm (setq request-fsm gptel--fsm-last))
  (if (bufferp (plist-get (gptel-fsm-info request-fsm) :data))
      (letrec ((dry-run-poll
                (run-with-timer
                 0 1 (lambda (fsm form)
                       (unless (bufferp (plist-get (gptel-fsm-info fsm) :data))
                         (cancel-timer dry-run-poll)
                         (gptel--inspect-query fsm form)))
                 request-fsm format))))
    (with-current-buffer (plist-get (gptel-fsm-info request-fsm) :buffer)
      (gptel--update-status " Ready" 'success))
    (with-current-buffer (get-buffer-create "*gptel-query*")
      (let* ((standard-output (current-buffer))
             (inhibit-read-only t)
             (print-length nil)
             (request-data
              (plist-get (gptel-fsm-info request-fsm) :data)))
        (buffer-disable-undo)
        (erase-buffer)
        (if (eq format 'json)
            (progn (fundamental-mode)
                   (insert (gptel--json-encode request-data))
                   (json-pretty-print-buffer))
          (lisp-data-mode)
          (prin1 request-data)
          (pp-buffer))
        (setq-local gptel--fsm-last request-fsm)
        (goto-char (point-min))
        (view-mode 1)
        (setq buffer-undo-list nil)
        (use-local-map
         (make-composed-keymap
          (define-keymap
            "C-c C-c" #'gptel--continue-query
            "C-c C-w" (lambda () "Copy Curl command for query."
                        (interactive) (gptel--continue-query 'copy))
            "C-c C-k" #'quit-window)
          (current-local-map)))
        (unless header-line-format
          (setq header-line-format
                (substitute-command-keys
                 (concat
                  "Edit request: \\[read-only-mode],"
                  " Send request: \\[gptel--continue-query],"
                  (format " Copy Curl: %s"
                          (propertize "C-c C-w" 'face 'help-key-binding))
                  " Quit: \\[quit-window]"))))
        (display-buffer (current-buffer) gptel-display-buffer-action)))))

(defun gptel--continue-query (&optional copy)
  "Continue sending the gptel query displayed in this buffer.

The request is continued with the same parameters as originally
specified.

With prefix arg COPY, copy the Curl command for the request to the
kill ring instead."
  (interactive "P" lisp-data-mode fundamental-mode)
  (unless (equal (buffer-name) "*gptel-query*")
    (user-error "This command is meant for use in a gptel dry-run buffer"))
  (save-excursion
    (goto-char (point-min))
    (condition-case-unless-debug nil
        (when-let* ((data (if (eq major-mode 'lisp-data-mode)
                              (read (current-buffer))
                            (gptel--json-read))))
          (cl-assert (cl-typep gptel--fsm-last 'gptel-fsm))
          (plist-put (gptel-fsm-info gptel--fsm-last) :data data)
          (if copy                 ;Copy Curl command instead of sending request
              (let ((args (gptel-curl--get-args (gptel-fsm-info gptel--fsm-last)
                                                (md5 (format "%s" (random))))))
                (kill-new
                 (mapconcat #'shell-quote-argument
                            (cons (gptel--curl-path) args) " \\\n"))
                (message "Curl command for request copied to kill-ring"))
            (gptel--fsm-transition gptel--fsm-last) ;INIT -> WAIT
            (quit-window)))
      (error
       (user-error "Can not resume request: could not read data from buffer!")))))

(defun gptel--insert-response (response info &optional raw)
  "Insert the LLM RESPONSE into the gptel buffer.

INFO is a plist containing information relevant to this buffer.
See `gptel--url-get-response' for details.

Optional RAW disables text properties and transformation."
  (let* ((gptel-buffer (plist-get info :buffer))
         (start-marker (plist-get info :position))
         (tracking-marker (plist-get info :tracking-marker)))
    (pcase response
      ((pred stringp)                ;Response text
       (with-current-buffer gptel-buffer
         (when tracking-marker           ;separate from previous response
           (set-marker-insertion-type tracking-marker t)
           (setq response (concat gptel-response-separator response)))
         (save-excursion
           (with-current-buffer (marker-buffer start-marker)
             (goto-char (or tracking-marker start-marker))
             ;; (run-hooks 'gptel-pre-response-hook)
             (unless (or (bobp) (plist-get info :in-place)
                         tracking-marker)
               (insert gptel-response-separator)
               (when gptel-mode
                 (insert (gptel-response-prefix-string)))
               (move-marker start-marker (point)))
             (unless raw
               (when-let* ((transformer (plist-get info :transformer)))
                 (setq response (funcall transformer response)))
               (add-text-properties
                0 (length response) '(gptel response front-sticky (gptel)) response))
             (insert response)
             (plist-put info :tracking-marker (setq tracking-marker (point-marker)))
             ;; "Lock" the tracking marker after inserting the response
             (set-marker-insertion-type tracking-marker nil)))))
      (`(reasoning . ,text)
       (when-let* ((include (plist-get info :include-reasoning)))
         (if (stringp include)
             (with-current-buffer (get-buffer-create
                                   (plist-get info :include-reasoning))
               (save-excursion (goto-char (point-max)) (insert text)))
           (with-current-buffer (marker-buffer start-marker)
             (let ((separator         ;Separate from response prefix if required
                    (and (not tracking-marker) gptel-mode
                         (not (string-suffix-p "\n" (gptel-response-prefix-string)))
                         "\n"))
                   (blocks (if (derived-mode-p 'org-mode)
                               `("#+begin_reasoning\n" . ,(concat "\n#+end_reasoning"
                                                           gptel-response-separator))
                             ;; TODO(reasoning) remove properties and strip instead
                             (cons (propertize "``` reasoning\n" 'gptel 'ignore
                                               'keymap gptel--markdown-block-map)
                                   (concat (propertize "\n```" 'gptel 'ignore
                                                       'keymap gptel--markdown-block-map)
                                           gptel-response-separator)))))
               (if (eq include 'ignore)
                   (progn
                     (add-text-properties
                      0 (length text) '(gptel ignore front-sticky (gptel)) text)
                     (gptel--insert-response
                      (concat (car blocks) text (cdr blocks)) info t))
                 (gptel--insert-response (concat separator (car blocks)) info t)
                 (gptel--insert-response text info)
                 (gptel--insert-response (cdr blocks) info t))
               (save-excursion
                 (goto-char (plist-get info :tracking-marker))
                 (if (derived-mode-p 'org-mode) ;fold block
                     (progn (search-backward "#+end_reasoning" start-marker t)
                            (when (looking-at "^#\\+end_reasoning")
                              (org-cycle)))
                   (when (re-search-backward "^```" start-marker t)
                     (gptel-markdown-cycle-block)))))))))
      (`(tool-call . ,tool-calls)
       (gptel--display-tool-calls tool-calls info))
      (`(tool-result . ,tool-results)
       (gptel--display-tool-results tool-results info)))))

(defun gptel-curl--stream-insert-response (response info &optional raw)
  "Insert streaming RESPONSE from an LLM into the gptel buffer.

INFO is a mutable plist containing information relevant to this buffer.
See `gptel--url-get-response' for details.

Optional RAW disables text properties and transformation."
  (pcase response
    ((pred stringp)
     (let ((start-marker (plist-get info :position))
           (tracking-marker (plist-get info :tracking-marker))
           (transformer (plist-get info :transformer)))
       (with-current-buffer (marker-buffer start-marker)
         (save-excursion
           (unless tracking-marker
             (goto-char start-marker)
             (unless (or (bobp) (plist-get info :in-place))
               (insert gptel-response-separator)
               (when gptel-mode
                 ;; Put prefix before AI response.
                 (insert (gptel-response-prefix-string)))
               (move-marker start-marker (point)))
             (setq tracking-marker (set-marker (make-marker) (point)))
             ;; Ensure that you can type below the response while it's streaming
             (if (eobp) (insert "\n"))
             (plist-put info :tracking-marker tracking-marker))
           ;; "Unlock" the tracking marker before inserting the response chunk
           (set-marker-insertion-type tracking-marker t)
           (goto-char tracking-marker)
           (unless raw
             (when transformer
               (setq response (funcall transformer response)))
             (add-text-properties
              0 (length response) '(gptel response front-sticky (gptel))
              response))
           ;; (run-hooks 'gptel-pre-stream-hook)
           (insert response)
           (run-hooks 'gptel-post-stream-hook)
           ;; "Lock" the tracking marker again
           (set-marker-insertion-type tracking-marker nil)))))
    (`(reasoning . ,text)
     (gptel--display-reasoning-stream text info))
    (`(tool-call . ,tool-calls)
     (gptel--display-tool-calls tool-calls info))
    (`(tool-result . ,tool-results)
     (gptel--display-tool-results tool-results info)
     ;; Adjust for tool calls inside reasoning blocks
     (when (eq (plist-get info :reasoning-block) 'in)
       (when-let* ((rm (plist-get info :reasoning-marker))
                   (tm (plist-get info :tracking-marker)))
         (move-marker rm tm (marker-buffer tm)))))))

;;;###autoload
(defun gptel (name &optional _key initial interactivep)
  "Switch to or start a chat session with NAME.

Ask for KEY if required by the chat backend.

If region is active, use it as the INITIAL prompt.  Returns the
buffer created or switched to.

INTERACTIVEP is t when gptel is called interactively."
  (interactive
   (let* ((backend (default-value 'gptel-backend))
          (backend-name
           (format "*%s*" (if backend (gptel-backend-name backend) "gptel"))))
     (list (read-buffer
            "Create or choose gptel buffer: "
            backend-name nil            ; DEFAULT and REQUIRE-MATCH
            (lambda (b)                 ; PREDICATE
              ;; NOTE: buffer check is required (#450)
              (and-let* ((buf (get-buffer (or (car-safe b) b))))
                (buffer-local-value 'gptel-mode buf))))
           (condition-case nil
               (gptel--get-api-key
                (gptel-backend-key backend))
             ((error user-error)
              (setq gptel-api-key
                    (read-passwd
                     (format "%s API key: " backend-name)))))
           (and (use-region-p) (buffer-substring (region-beginning)
                                                 (region-end)))
           t)))
  (with-current-buffer (get-buffer-create name)
    (cond                               ;Set major mode
     ((eq major-mode gptel-default-mode))
     ((eq gptel-default-mode 'text-mode)
      (text-mode)
      (visual-line-mode 1))
     (t (funcall gptel-default-mode)))
    (gptel--sanitize-model :backend (default-value 'gptel-backend)
                           :model (default-value 'gptel-model)
                           :shoosh nil)
    (unless gptel-mode (gptel-mode 1))
    (goto-char (point-max))
    (skip-chars-backward "\t\r\n")
    (if (bobp) (insert (or initial (gptel-prompt-prefix-string))))
    (when interactivep
      (display-buffer (current-buffer) gptel-display-buffer-action)
      (message "Send your query with %s!"
               (substitute-command-keys "\\[gptel-send]")))
    (current-buffer)))


;;; Reasoning content UI
(defun gptel--display-reasoning-stream (text info)
  "Show reasoning TEXT in an appropriate location.

INFO is the request INFO, see `gptel--url-get-response'.  This is
for streaming responses only."
  (when-let* ((include (plist-get info :include-reasoning)))
    (if (stringp include)
        (unless (eq text t)
          (with-current-buffer (get-buffer-create include)
            (save-excursion (goto-char (point-max))
                            (insert text))))
      (let* ((reasoning-marker (plist-get info :reasoning-marker))
             (tracking-marker (plist-get info :tracking-marker))
             (start-marker (plist-get info :position)))
        (with-current-buffer (marker-buffer start-marker)
          (if (eq text t)               ;end of stream
              (progn
                (gptel-curl--stream-insert-response
                 (concat (if (derived-mode-p 'org-mode)
                             "\n#+end_reasoning"
                           ;; TODO(reasoning) remove properties and strip instead
                           (propertize "\n```" 'gptel 'ignore
                                       'keymap gptel--markdown-block-map))
                         gptel-response-separator)
                 info t)
                (ignore-errors          ;fold block
                  (save-excursion
                    (goto-char tracking-marker)
                    (if (derived-mode-p 'org-mode)
                        (progn (search-backward "#+end_reasoning" start-marker t)
                               (when (looking-at "^#\\+end_reasoning")
                                 (org-cycle)))
                      (when (re-search-backward "^```" start-marker t)
                        (gptel-markdown-cycle-block))))))
            (unless (and reasoning-marker tracking-marker
                         (= reasoning-marker tracking-marker))
              (let ((separator        ;Separate from response prefix if required
                     (and (not tracking-marker) gptel-mode
                          (not (string-suffix-p
                                "\n" (gptel-response-prefix-string)))
                          "\n")))
                (gptel-curl--stream-insert-response
                 (concat separator
                         (if (derived-mode-p 'org-mode)
                             "#+begin_reasoning\n"
                           ;; TODO(reasoning) remove properties and strip instead
                           (propertize "``` reasoning\n" 'gptel 'ignore
                                       'keymap gptel--markdown-block-map)))
                 info t)))
            (if (eq include 'ignore)
                (progn
                  (add-text-properties
                   0 (length text) '(gptel ignore front-sticky (gptel)) text)
                  (gptel-curl--stream-insert-response text info t))
              (gptel-curl--stream-insert-response text info)))
          (setq tracking-marker (plist-get info :tracking-marker))
          (if reasoning-marker
              (move-marker reasoning-marker tracking-marker)
            (plist-put info :reasoning-marker
                       (copy-marker tracking-marker nil))))))))

(defvar gptel--tool-preview-alist nil
  "Alist mapping tool names to preview functions for tools.

Each key is a tool name (string) and value is a list of one or two
functions, for preview-setup and (optional) preview-teardown.

The preview-setup function is called with two arguments: a plist of the
corresponding tool call arguments and the request INFO plist.  It must
set up the preview for the tool call and return a handle to the preview,
which can be any object, but typically an overlay or a buffer.

The preview-setup can integrate with gptel's default previewer by
inserting at point (and moving point), or use a different preview method
entirely.

The preview-teardown function, if provided, is called with this handle
when the tool call is accepted or rejected, and it must clear the
preview.

Note: This tool call preview API is currently experimental.")


;;; Tool use UI
(defvar-keymap gptel-tool-call-actions-map
  :doc "Keymap for actions on tool calls."
  "<mouse-1>" #'gptel--dispatch-tool-calls
  "C-c C-c" #'gptel--accept-tool-calls
  "C-c C-k" #'gptel--reject-tool-calls
  "C-c C-r" #'gptel--steer-tool-calls
  "C-c C-i" #'gptel--inspect-tool-calls)

(defun gptel--display-tool-calls (tool-calls info &optional use-minibuffer)
  "Handle tool call confirmation.

TOOL-CALLS should be a list of tool call specifications or results,
structured as:

 ((tool args callback) ...)

for tool call specifications to be confirmed.  INFO contains the
state of the request.  To prompt for tool call confirmation, use
either an overlay in the request buffer or the minibuffer (if
USE-MINIBUFFER is non-nil)."
  (let* ((start-marker (plist-get info :position))
         (tracking-marker (plist-get info :tracking-marker)))
    ;; pending tool calls look like ((tool callback args) ...)
    (with-current-buffer (marker-buffer start-marker)
      (if (or use-minibuffer   ;prompt for confirmation from the minibuffer
              buffer-read-only ;TEMP(tool-preview) Handle read-only buffers better
              (get-char-property
               (max (point-min) (1- (or tracking-marker start-marker)))
               'read-only))
          (let* ((minibuffer-allow-text-properties t)
                 (backend-name (gptel-backend-name (plist-get info :backend)))
                 (tool-call-names
                  (mapconcat (lambda (c) (propertize (gptel-tool-name (car c))
                                                'face 'font-lock-keyword-face))
                             tool-calls ", "))
                 (len (length tool-calls))
                 (prompt (format "%s wants to run %s tool %s (%s). "
                                 backend-name len (if (> len 1) "calls" "call")
                                 tool-call-names))
                 (choices '((?y "Run tools") (?n "Cancel (resumable)")
                            (?r "Steer") (?i "Inspect or edit")))
                 (choice (read-multiple-choice prompt choices)))
            (pcase (car choice)
              (?y (gptel--accept-tool-calls tool-calls))
              (?n (gptel--reject-tool-calls))
              (?r (gptel--steer-tool-calls tool-calls nil info))
              (?i (gptel--inspect-tool-calls tool-calls info))))
        ;; Prompt for confirmation from the response buffer
        (let* ((backend-name (gptel-backend-name (plist-get info :backend)))
               (actions-string
                (concat (propertize "Run tools: " 'face 'font-lock-string-face)
                        (propertize "C-c C-c" 'face 'help-key-binding)
                        (propertize ", Cancel: " 'face 'font-lock-string-face)
                        (propertize "C-c C-k" 'face 'help-key-binding)
                        (propertize ", Steer: " 'face 'font-lock-string-face)
                        (propertize "C-c C-r" 'face 'help-key-binding)
                        (propertize ", Inspect: " 'face 'font-lock-string-face)
                        (propertize "C-c C-i" 'face 'help-key-binding)))
               (confirm-strings)
               ;; FIXME(tool) use a wrapper instead of a manual text-property search,
               ;; this is fragile
               (ov-start (save-excursion
                           (goto-char start-marker)
                           (text-property-search-backward 'gptel 'response)
                           (point)))
               (preview-handlers)
               (ov (or (cdr-safe (get-char-property-and-overlay
                                  start-marker 'gptel-tool))
                       (make-overlay ov-start (or tracking-marker start-marker)
                                     nil nil nil)))
               (arg-values)
               (prompt-ov))
          (if tracking-marker
              ;; "Unlock" the tracking marker before inserting tool call previews
              (set-marker-insertion-type tracking-marker t)
            ;; If the cursor is at the overlay-end, it ends up outside, so move it back
            (when (= (point) start-marker) (ignore-errors (backward-char))))
          (save-excursion
            (goto-char (overlay-end ov))
            (pcase-dolist (`(,tool-spec ,arg-plist _ ,_tool-call) tool-calls)
              ;; Call tool-specific confirmation prompt
              (setq arg-values (gptel--map-tool-args tool-spec arg-plist))
              (if-let* ((funcs (cdr (assoc (gptel-tool-name tool-spec)
                                           gptel--tool-preview-alist)))
                        ((functionp (car-safe funcs))))
                  ;;preview-teardown func   preview-handle overlay/buffer
                  (push (list (cadr funcs) (funcall (car funcs) arg-values info))
                        preview-handlers)
                (push (gptel--format-tool-call (gptel-tool-name tool-spec) arg-values)
                      confirm-strings)))
            (and confirm-strings (apply #'insert (nreverse confirm-strings)))
            (add-text-properties (overlay-end ov) (1- (point))
                                 '(read-only t font-lock-fontified t))
            ;; "Lock" the tracking marker again
            (when tracking-marker (set-marker-insertion-type tracking-marker nil))
            (setq prompt-ov (make-overlay (overlay-end ov) (point) nil t))
            (overlay-put
             prompt-ov 'before-string
             (concat
              "\n"
              (propertize " " 'display `(space :align-to (- right ,(length actions-string) 2))
                          'face '(:inherit font-lock-string-face :underline t :extend t))
              actions-string
              (format (propertize "\n%s wants to run:\n\n"
                                  'face 'font-lock-string-face)
                      backend-name)))
            (overlay-put
             prompt-ov 'after-string
             (concat (propertize "\n" 'face
                                 '(:inherit font-lock-string-face :underline t :extend t))))
            (overlay-put prompt-ov 'evaporate t)
            (overlay-put ov 'prompt (cons prompt-ov (overlay-get ov 'prompt)))
            (move-overlay ov ov-start (point)))
          ;; Add confirmation prompt to the overlay
          (when preview-handlers
            (overlay-put ov 'previews
                         (nconc (overlay-get ov 'previews) preview-handlers)))
          ;; Including INFO is required for tool call inspection (state
          ;; management and updates)
          (overlay-put ov 'info info)
          (overlay-put ov 'mouse-face 'highlight)
          (overlay-put ov 'gptel-tool
                       (nconc (overlay-get ov 'gptel-tool) tool-calls))
          (overlay-put ov 'help-echo
                       (concat "Tool call(s) requested: " actions-string))
          (overlay-put ov 'keymap gptel-tool-call-actions-map)
          prompt-ov)))))

(defvar gptel-tool-result-duration)     ;Defined with the tool indicator below

(defun gptel--tool-call-display-string (name args &optional width)
  "Return the one-line text that shows a call to NAME with ARGS.

This is the call as it appears in a tool call block header, and the
indicator that shows the call while it runs uses it too, so that a
running call and the block it becomes carry the same text.  WIDTH,
when given, truncates the result.

Arguments are printed with a limit on their length and on how deep
they nest -- a call to a tool like `Write' carries a whole file --
and newlines are flattened, because this ends up on one line."
  (let ((print-length 6)
        (print-level 4))
    (let ((string
           (string-replace
            "\n" " "
            (format "(%s %s)" name
                    (string-trim
                     (prin1-to-string
                      (cl-loop for (key value) on (ensure-list args) by #'cddr
                               collect key
                               collect (if (stringp value)
                                           (truncate-string-to-width
                                            value 200 nil nil "...")
                                         value)))
                     "(" ")")))))
      (if width (truncate-string-to-width string width 0 nil " ...)") string))))

(defun gptel--tool-call-duration-string (tool-call)
  "Return how long TOOL-CALL took, formatted for a tool call block header.

TOOL-CALL is the plist describing the call, see
`gptel--tool-call-mark-start'; it is nil when gptel cannot find the
call.  The string is empty when the duration is not wanted, see
`gptel-tool-result-duration', when it is not known, or when the
call finished before the indicator would have shown it at all, see
`gptel--tool-progress-duration-minimum'."
  (let ((started (plist-get tool-call :started))
        (finished (plist-get tool-call :finished)))
    (when (and gptel-tool-result-duration
               (numberp started)
               (numberp finished))
      (let ((elapsed (max 0 (- finished started))))
        (when (>= elapsed (gptel--tool-progress-duration-minimum))
          (format " %s" (gptel--tool-progress-duration elapsed)))))))

(defun gptel--tool-call-outcome (tool-call)
  "Return how TOOL-CALL ended, when it did not end cleanly.

The value is one of `timed-out', `aborted' and `error', for a call
that has no result of its own: it was cut off at its time limit, the
request that made it ended before the call returned, or the tool
signalled instead of returning.  A call that is still running, and
one that returned normally, both have none.

The keys this reads are recorded where each of those happens, see
`gptel--call-tool' and `gptel--close-tool-blocks'; :error is
deliberately not one of them, since gptel also sets it to mark a
result for the backends that report failures to the model."
  (cond ((plist-get tool-call :timed-out) 'timed-out)
        ((plist-get tool-call :aborted) 'aborted)
        ((plist-get tool-call :failed) 'error)))

(defun gptel--tool-call-outcome-string (tool-call)
  "Return what became of a cut-short TOOL-CALL, for its block header.

It takes the place of the duration, and is laid out like it:
\"120s, timed out\", \"7s, aborted\", \"3s, error\".  A call whose
duration is not shown, see `gptel-tool-result-duration', says only
what became of it.  Either way the fate is marked with the `error'
face, so that it is not read as a normal result at a glance."
  (when-let* ((outcome (gptel--tool-call-outcome tool-call)))
    (concat (if-let* ((duration (gptel--tool-call-duration-string tool-call)))
                (concat duration ", ")
              " ")
            (propertize
             (pcase outcome
               ('timed-out "timed out")
               ('aborted "aborted")
               ('error "error"))
             'face 'error))))

;;; Tool call blocks
;;
;; A tool call is shown as a block -- `#+begin_tool' in Org buffers, a fenced
;; block elsewhere -- and the block is inserted when the call is dispatched,
;; not when it returns:
;;
;;     #+begin_tool (Bash :command "npm test") 43/120s
;;
;;     #+end_tool
;;
;; The call is then visible from the start, in the place it will keep, so a
;; synchronous tool is shown while it runs instead of after it has finished,
;; and a call with no limit or a slow one is visible as such.  Only the header
;; line is rewritten as the call runs, see `gptel--tool-block-tick': the body
;; is written once, when the call returns.  Rewriting the body on every tick
;; would cost it the text properties gptel puts on it, its undo history and
;; anything the user typed into it, and the count belongs on the header
;; anyway.
;;
;; The block's markers are recorded on the call plist -- `:block-header' for
;; the header line, `:block-body' and `:block-body-end' for the body region,
;; `:block-end' for the end line -- because the header changes length as the
;; count grows, and because the user may delete the block meanwhile, leaving
;; nothing to fill in.  `:block-filled' says whether the body has been
;; written, which is how two calls with the same name and arguments are told
;; apart when their results arrive.
;;
;; A call that does not finish cleanly says so in its block.  It has three
;; ways not to finish, and each ends with the count replaced by the call's
;; fate -- `120s, timed out', `7s, aborted', `3s, error' -- and the body
;; holding what happened, see `gptel--tool-call-outcome-string':
;;
;;   - it runs into its time limit: `gptel--call-tool' reports the timeout
;;     as the tool's result, so the block is filled in like any other;
;;   - the tool signals: also a result, and the block is filled in; so is a
;;     call that gptel or a `gptel-pre-tool-call-functions' hook answers
;;     itself, which never gets a block until its result is inserted whole;
;;   - the request ends first -- aborted, timed out, failed: no result will
;;     ever arrive, so `gptel--close-tool-blocks' closes the block itself.
;;
;; The last is why blocks have to be closed from the request's terminal
;; states as well as from the result path: an aborted call leaves a block
;; that nothing else will ever fill.

(defun gptel--tool-call-running-p (tool-call)
  "Return non-nil if TOOL-CALL has been dispatched and has not returned."
  (and (plist-get tool-call :started)
       (not (plist-get tool-call :result))))

(defvar-local gptel--tool-blocks nil
  "Tool calls in this buffer whose block header is being ticked.

A call is added when its block is inserted, see
`gptel--insert-tool-block', and dropped when it returns or its block
goes, see `gptel--tool-block-tick'.  The calls hold the block's own
markers, so the tick needs neither the request state nor the overlay
to find them.")

(defun gptel--tool-block-included-p (tool info)
  "Return non-nil if TOOL's call belongs in the buffer, according to INFO.

This is the test `gptel-include-tool-results' makes, in one place: the
block a running call is shown in is the block its result goes into, so
both have to agree on whether there is a block at all.  TOOL may be
nil, for a call to a tool gptel does not know, which has no `:include'
of its own to consult."
  (and gptel-include-tool-results
       (or (not tool)
           (memq gptel-include-tool-results '(t call))
           (member (gptel-tool-name tool)
                   (cl-loop for spec in (plist-get info :tools)
                            when (gptel-tool-include spec)
                            collect (gptel-tool-name spec))))))

(defun gptel--tool-block-call-string (tool-call)
  "Return the one-line call text that TOOL-CALL's block header shows.

The call is truncated to part of the window's width, as it always has
been: a call to a tool like `Write' carries a whole file, which is not
going to fit on the header line."
  (string-replace
   "\n" " "
   (truncate-string-to-width
    (gptel--tool-call-display-string (plist-get tool-call :name)
                                     (plist-get tool-call :args))
    (floor (* (window-width) 0.6)) 0 nil " ...)")))

(defun gptel--tool-block-header-properties (tool-call info)
  "Return the text properties of TOOL-CALL's block header line, from INFO.

The line is fontified by the buffer's own mode, so it carries only
what cannot be fontified: the tooltip that says when the call started
and the limit it is under.  Elsewhere than in Org the header is not a
block boundary the buffer's mode recognizes, so it is marked `ignore',
which keeps it out of what gptel sends to the LLM."
  (let ((detail (or (gptel--tool-call-detail-string tool-call info)
                    (format "%s" (plist-get tool-call :name)))))
    (if (derived-mode-p 'org-mode)
        (list 'help-echo detail)
      (list 'gptel 'ignore 'keymap gptel--markdown-block-map
            'help-echo detail))))

(defun gptel--tool-block-header-string (tool-call info &optional finished)
  "Return the propertized header line of TOOL-CALL's block, from INFO.

The line ends with how long the call has been running while it runs,
see `gptel--tool-progress-count-string', and, once it has returned,
with how long it took, see `gptel--tool-call-duration-string', or with
what became of it when it did not finish cleanly, see
`gptel--tool-call-outcome-string'.  FINISHED says that it has
returned; by default TOOL-CALL is asked, which knows as soon as its
result is recorded.  The line does not include the newline that ends
it."
  (let* ((orgp (derived-mode-p 'org-mode))
         (finished (or finished (plist-get tool-call :result)))
         (string (concat (if orgp "#+begin_tool " "``` tool ")
                         (gptel--tool-block-call-string tool-call)
                         (if finished
                             (or (gptel--tool-call-outcome-string tool-call)
                                 (gptel--tool-call-duration-string tool-call)
                                 "")
                           (if-let* ((count (gptel--tool-progress-count-string
                                             tool-call info)))
                               (concat " " count)
                             "")))))
    (add-text-properties
     0 (length string) (gptel--tool-block-header-properties tool-call info)
     string)
    string))

(defun gptel--tool-block-end-line ()
  "Return the line that closes a tool call block in this buffer, without newlines."
  (if (derived-mode-p 'org-mode) "#+end_tool" "```"))

(defun gptel--tool-block-end-string ()
  "Return the propertized end line of a tool call block, with its newlines.

The leading newline ends the body's last line.  The body region --
everything between the header line's own newline and this end line --
is what `gptel--tool-block-fill' writes."
  (let ((line (gptel--tool-block-end-line)))
    (if (derived-mode-p 'org-mode)
        (concat "\n" line "\n")
      (propertize (concat "\n" line "\n")
                  'gptel 'ignore 'keymap gptel--markdown-block-map))))

(defun gptel--tool-block-body-string (name args id result)
  "Return the body of a tool call block, propertized for gptel.

NAME and ARGS are the call's, ID the id the backend gave it, and
RESULT what the tool returned.  The body is the call, which gptel reads
back out of the buffer to know which call the result belongs to, and
the result -- so the gptel text property that marks it covers both,
see `gptel--tool-call-bound-p'."
  (propertize
   (let ((call (prin1-to-string `(:name ,name :args ,args))))
     (if (derived-mode-p 'org-mode)
         (org-escape-code-in-string (concat "\n" call "\n\n" result))
       (concat "\n" call "\n\n" result)))
   'gptel (cons 'tool id)))

(defconst gptel--tool-block-property 'gptel--tool-block
  "Text property that marks the header line as a call's own block.

Its value is the call whose block it is, so that the line can be told
from any other `#+begin_tool' that happens to be where the markers
point: what is written into a block is resolved through the text, and
text outlives the block it belonged to -- a revert, a `erase-buffer',
or a copy of the block elsewhere leaves a marker and a matching line
behind.  The overlay that shows a running call is identified the same
way, by being the overlay object itself, see `gptel--tool-progress-tick'.")

(defun gptel--tool-block-intact-p (tool-call)
  "Return non-nil if TOOL-CALL's block is still in the current buffer.

The markers are in order and still in this buffer, the header line
still begins a tool call block, and it is this call's own header line,
see `gptel--tool-block-property'.  Either may have gone: the user can
delete the block, and a revert takes the buffer's text with it, but
the markers survive both as detached or collapsed positions.  A block
that is no longer a block is not written to -- the result is inserted
afresh instead, see `gptel--display-tool-results'."
  (let ((header (plist-get tool-call :block-header))
        (body (plist-get tool-call :block-body))
        (body-end (plist-get tool-call :block-body-end))
        (end (plist-get tool-call :block-end)))
    (and (markerp header) (markerp body) (markerp body-end) (markerp end)
         (eq (marker-buffer header) (current-buffer))
         (eq (marker-buffer body) (current-buffer))
         (eq (marker-buffer body-end) (current-buffer))
         (eq (marker-buffer end) (current-buffer))
         (save-restriction
           (widen)
           (let ((h (marker-position header)) (b (marker-position body))
                 (be (marker-position body-end)) (e (marker-position end)))
             (and h b be e
                  (<= (point-min) h)
                  (< h b) (<= b be) (< be e)
                  (<= e (point-max))
                  (eq (get-text-property h gptel--tool-block-property) tool-call)
                  (save-excursion
                    (goto-char h)
                    (looking-at-p
                     (if (derived-mode-p 'org-mode)
                         "#\\+begin_tool"
                       "``` tool")))))))))

(defun gptel--tool-block-end-p (tool-call)
  "Return non-nil if the end line of TOOL-CALL's block is where it should be.

The body region is bounded by it, so a block whose end line the user
deleted is not filled in: doing so would leave a block that no longer
closes."
  (save-excursion
    (goto-char (marker-position (plist-get tool-call :block-body-end)))
    (looking-at-p (concat "\n" (regexp-quote (gptel--tool-block-end-line))))))

(defun gptel--tool-block-put-header-properties (beg end tool-call info)
  "Put the header line's properties on the text from BEG to END.
TOOL-CALL and INFO describe the call the line shows.

The properties are set rather than left to the string that was
inserted, because the buffer's own `after-change-functions' can give
new text the gptel property of whatever it was inserted next to, see
`gptel--inherit-stickiness'.  On a header line that property is always
wrong: in Org the line is stripped from the prompt by its own regexp,
see `gptel-org--strip-block-headers', and a gptel property on it would
make `gptel-org--unescape-tool-results' read it as a tool call; outside
Org the line has to stay `ignore'.  The line also carries
`gptel--tool-block-property', which says whose block it is."
  (if (derived-mode-p 'org-mode)
      (remove-text-properties beg end '(gptel nil front-sticky nil))
    (add-text-properties beg end
                         (gptel--tool-block-header-properties tool-call info)))
  ;; Which call the line belongs to, for `gptel--tool-block-intact-p': the
  ;; header is rewritten in place as the call runs, so it is put back here
  ;; rather than left to the text that was inserted.
  (add-text-properties beg end (list gptel--tool-block-property tool-call)))

(defun gptel--tool-block-put-end-properties (beg end)
  "Put the end line's properties on the text from BEG to END.

In Org the line is a block boundary that gptel strips by its own
regexp, and carries nothing.  Elsewhere it has to stay `ignore', or
`gptel-send' would read the closing fence as text to send to the LLM."
  (if (derived-mode-p 'org-mode)
      (remove-text-properties beg end '(gptel nil front-sticky nil))
    (add-text-properties beg end
                         (list 'gptel 'ignore
                               'keymap gptel--markdown-block-map))))

(defun gptel--tool-block-rewrite-header (tool-call info &optional finished)
  "Rewrite the header line of TOOL-CALL's block in the current buffer.

INFO is the request state, for the limit the count is out of, and
FINISHED says the call has returned, see
`gptel--tool-block-header-string'.  Nothing is done if the line would
read the same, so a tick that lands on the same second as the one
before it does not touch the buffer.

The buffer's change hooks are silenced, see
`with-silent-modifications': this is the display of the call, not an
edit of the response, and it happens once a second for as long as the
call runs.  The call's own end is written by
`gptel--tool-block-fill', which does leave an undo entry."
  (when (and (eq (marker-buffer (plist-get tool-call :block-header))
                 (current-buffer))
             (gptel--tool-block-intact-p tool-call))
    (save-excursion
      (goto-char (marker-position (plist-get tool-call :block-header)))
      (let* ((beg (point))
             (end (line-end-position))
             (text (gptel--tool-block-header-string tool-call info finished)))
        (unless (string= (buffer-substring-no-properties beg end)
                         (substring-no-properties text))
          (with-silent-modifications
            (let ((inhibit-read-only t))
              (delete-region beg end)
              (goto-char beg)
              (insert text)
              (gptel--tool-block-put-header-properties
               beg (+ beg (length text)) tool-call info))))))))

(defun gptel--tool-block-finish-header (tool-call)
  "Rewrite TOOL-CALL's block header now that the call has ended.

The body is written when the results are displayed, see
`gptel--display-tool-results', which happens once every call in the
message has returned.  The header does not have to wait for that: a
call that has ended knows its duration, or what became of it, and a
block that has stopped counting is not to be mistaken for one that is
still running -- which it would be, next to a slower call in the same
message.  Nothing is done if the block is gone, see
`gptel--tool-block-intact-p'."
  (let* ((header (plist-get tool-call :block-header))
         (buffer (and (markerp header) (marker-buffer header))))
    (when (buffer-live-p buffer)
      (with-current-buffer buffer
        (gptel--tool-block-rewrite-header tool-call nil 'finished)))))

(defun gptel--tool-block-fill (tool-call body info)
  "Write BODY into TOOL-CALL's block, and its duration into its header.

TOOL-CALL's block has to still be in the current buffer and still look
like a tool call block; BODY is the text of its body, see
`gptel--tool-block-body-string'.  Return non-nil if the block was
filled in, nil if it is gone, in which case the caller inserts the
block itself."
  (when (and tool-call
             (gptel--tool-block-intact-p tool-call)
             (gptel--tool-block-end-p tool-call))
    (let ((body-start (plist-get tool-call :block-body))
          (body-end (plist-get tool-call :block-body-end)))
      (gptel--tool-block-rewrite-header tool-call info 'finished)
      (let ((inhibit-read-only t))
        (goto-char (marker-position body-start))
        (delete-region (marker-position body-start) (marker-position body-end))
        (let ((beg (point)))
          (insert body)
          ;; As with the header, the gptel property is set rather than
          ;; inherited: the text after the body is the end line, which
          ;; outside Org is `ignore', and inheriting that would hide the
          ;; tool call from gptel's own parser.
          (add-text-properties beg (point)
                               (list 'gptel (cons 'tool
                                                  (plist-get tool-call :id))))
          (set-marker body-start beg)
          (set-marker body-end (point))))
      (plist-put tool-call :block-filled t)
      t)))

(defun gptel--insert-tool-block (tool-call info)
  "Insert an empty tool call block for TOOL-CALL into INFO's response buffer.

The block goes where the result block would be inserted, see
`gptel--display-tool-results', and its markers are recorded on
TOOL-CALL as `:block-header', `:block-body', `:block-body-end' and
`:block-end', so that the header can be rewritten and the body filled
in later without writing the block again.

INFO's `:tracking-marker' is moved past the block, so that the rest of
the response -- text streamed by the next turn -- is inserted after it.
Return non-nil if a block was inserted: nothing is done if the call is
not running, if its block is already there, or if its result would not
be shown in the buffer anyway."
  (when (and (gptel--response-inserting-p info)
             (gptel--tool-call-running-p tool-call)
             (not (markerp (plist-get tool-call :block-header)))
             (gptel--tool-block-included-p
              (gptel--tool-progress-tool-spec tool-call info) info))
    (let* ((anchor (or (plist-get info :tracking-marker)
                       (plist-get info :position)))
           (buffer (and (markerp anchor) (marker-buffer anchor)))
           (tracking (plist-get info :tracking-marker)))
      (when (buffer-live-p buffer)
        (with-current-buffer buffer
          (let ((inhibit-read-only t)
                header-start body-start body-end block-end)
            (goto-char (min (marker-position anchor) (point-max)))
            (cond
             ((not (markerp tracking))
              ;; Nothing of this response is in the buffer yet: start it the
              ;; way `gptel--insert-response' does, so that a turn which
              ;; begins with a tool call is laid out like one that begins
              ;; with text.
              (unless (or (bobp) (plist-get info :in-place))
                (insert gptel-response-separator)
                (when gptel-mode
                  (insert (gptel-response-prefix-string)))
                (when (markerp (plist-get info :position))
                  (move-marker (plist-get info :position) (point)))))
             ((not (bolp))              ;the model wrote text before the call
              (insert gptel-response-separator)))
            (setq header-start (point))
            (insert (gptel--tool-block-header-string tool-call info))
            (setq body-start (point))
            (insert "\n")               ;the empty body: one blank line
            (setq body-end (point))
            (insert (gptel--tool-block-end-string))
            (setq block-end (point))
            (gptel--tool-block-put-header-properties
             header-start body-start tool-call info)
            ;; Outside Org the end line has to keep its `ignore', and the
            ;; body has to be plain until it is filled in.
            (gptel--tool-block-put-end-properties body-end block-end)
            (remove-text-properties body-start body-end
                                    '(gptel nil front-sticky nil))
            (plist-put tool-call :block-header (copy-marker header-start nil))
            (plist-put tool-call :block-body (copy-marker body-start t))
            (plist-put tool-call :block-body-end (copy-marker body-end nil))
            (plist-put tool-call :block-end (copy-marker block-end nil))
            (let ((marker (plist-get info :tracking-marker)))
              (if (markerp marker)
                  (set-marker marker block-end)
                (setq marker (copy-marker block-end))
                (plist-put info :tracking-marker marker))
              (set-marker-insertion-type marker nil))
            (unless (memq tool-call gptel--tool-blocks)
              (push tool-call gptel--tool-blocks))
            (gptel--tool-progress-schedule)
            t))))))

(defun gptel--tool-block-tick ()
  "Rewrite the header of every running tool call block in this buffer.

Return the number of blocks left with a call still running in them.  A
call that has returned, or whose block is gone from the buffer, is
dropped from the list: the first is the result block's business now,
and there is nothing left to show for the second.

The rewrite is silent, see `with-silent-modifications': it is the
display of the call, not an edit of the response, and it runs once a
second for as long as the call does."
  (setq gptel--tool-blocks
        (cl-remove-if-not
         (lambda (tool-call)
           (and (gptel--tool-call-running-p tool-call)
                (gptel--tool-block-intact-p tool-call)))
         gptel--tool-blocks))
  (dolist (tool-call gptel--tool-blocks)
    (gptel--tool-block-rewrite-header tool-call nil))
  (length gptel--tool-blocks))

(defun gptel--tool-block-cut-short-result (info)
  "Return the result text for a call its request ended before.

INFO is the request state, whose `:error' says why the request ended
when gptel knows -- a request timeout, a failed connection, a hook
that stopped it.  The text is phrased as a tool result because that is
what the block holds: the call was made, and it produced nothing.  It
is read back as that result by the next request, which is why it says
what became of the call rather than being left blank."
  (let ((reason (plist-get info :error)))
    (concat "Error: this tool call did not finish.  The request ended "
            "before it returned, so no result is available."
            (when reason
              (concat "\n" (string-trim (gptel--to-string reason)))))))

(defun gptel--close-tool-blocks (info)
  "End the blocks of INFO's tool calls that are still running.

Called when the request ends, one way or another: a call that was
running when its request was aborted, timed out or failed will not get
a result, so its block is closed here rather than left as a header
pointing at nothing.  The header stops counting and says the call was
aborted, the body says why, see
`gptel--tool-block-cut-short-result', and the call is given a :result,
so that nothing looks for one afterwards.

A block that is gone from the buffer, or that has been edited out of
shape, is left alone: the text there is the user's, and this only ever
writes into a block it still recognizes as its own, see
`gptel--tool-block-intact-p'."
  (when (listp info)
    (let ((result (gptel--tool-block-cut-short-result info)))
      (dolist (tool-call (plist-get info :tool-use))
        (when (and (gptel--tool-call-running-p tool-call)
                   (markerp (plist-get tool-call :block-header))
                   (buffer-live-p (marker-buffer
                                   (plist-get tool-call :block-header))))
          (with-current-buffer (marker-buffer
                                (plist-get tool-call :block-header))
            ;; Before the header is written: the fate is what it says.
            (plist-put tool-call :aborted t)
            (plist-put tool-call :finished (float-time))
            (unless (gptel--tool-block-fill
                     tool-call
                     (gptel--tool-block-body-string
                      (plist-get tool-call :name) (plist-get tool-call :args)
                      (plist-get tool-call :id) result)
                     info)
              ;; The body could not be written -- the block lost its end
              ;; line, say -- but a header that stops counting and says
              ;; what became of the call is still worth having.
              (gptel--tool-block-rewrite-header tool-call info 'finished)))
          (plist-put tool-call :result result))))))

(defun gptel--display-tool-results (tool-results info)
  "Insert TOOL-RESULTS into buffer.

TOOL-RESULTS is

 ((tool args result) ...)

for tool call results.  INFO contains the state of the request.

The block of a call is normally already in the buffer, inserted when
the call was dispatched, see `gptel--insert-tool-block': its header is
finished off with the duration and its body is filled in.  When the
block is gone -- the user deleted it, or the buffer was reverted -- the
block is inserted whole, as it used to be."
  (let* ((start-marker (plist-get info :position))
         (buffer (marker-buffer start-marker))
         (tool-marker (plist-get info :tool-marker))
         (tracking-marker (plist-get info :tracking-marker)))
    ;; Insert tool results.  The buffer they belong in may be gone, if the
    ;; user killed it while the call was running: there is then nowhere to
    ;; put them, and the request is over as far as the buffer is concerned.
    (when (buffer-live-p buffer)
      (with-current-buffer buffer
        (when gptel-include-tool-results
          (cl-loop
           for (tool args result) in tool-results
           if (gptel--tool-block-included-p tool info)
           do (let* ((called (and tool (gptel-tool-name tool)))
                     (separator        ;Separate from response prefix if required
                      (cond ((not tracking-marker)
                             (and gptel-mode
                                  (not (string-suffix-p
                                        "\n" (gptel-response-prefix-string)))
                                  "\n")) ;start of response
                            ((not tool-marker) gptel-response-separator)
                            ((and (not (= tracking-marker tool-marker))
                                  (not (eq (char-before tracking-marker) ?\n)))
                             gptel-response-separator)))
                     (tool-use
                      ;; A tool can be called more than once in a message, so
                      ;; the call is matched by its arguments as well; the name
                      ;; alone picks the first of them, and with it the wrong
                      ;; id and the wrong duration.  Two identical calls are
                      ;; told apart by which of them has been filled in
                      ;; already.  A call gptel cannot find is given the
                      ;; block's text from the result itself, so that the block
                      ;; still says which call it holds.  A tool gptel does not
                      ;; know has no spec to take a name from, so such a call
                      ;; is found by its arguments, and named by the call.
                      (or (and called
                               (cl-find-if
                                (lambda (tu)
                                  (and (not (plist-get tu :block-filled))
                                       (equal (plist-get tu :name) called)
                                       (equal (plist-get tu :args) args)))
                                (plist-get info :tool-use)))
                          (and called
                               (cl-find-if
                                (lambda (tu) (and (equal (plist-get tu :name) called)
                                                  (equal (plist-get tu :args) args)))
                                (plist-get info :tool-use)))
                          (and called
                               (cl-find-if
                                (lambda (tu) (equal (plist-get tu :name) called))
                                (plist-get info :tool-use)))
                          (cl-find-if
                           (lambda (tu)
                             (and (not (plist-get tu :block-filled))
                                  (equal (plist-get tu :args) args)))
                           (plist-get info :tool-use))
                          (list :args args :result t)))
                     (name (or called (plist-get tool-use :name) "tool"))
                     (result-final       ;Check if the results should be excluded
                      (if (or (eq gptel-include-tool-results 'call)
                              (and tool
                                   (eq gptel-include-tool-results 'auto)
                                   (eq (gptel-tool-include tool) 'call)))
                          "(Cached tool result — available during original generation but not replayed)"
                        result))
                     (body (gptel--tool-block-body-string
                            name args (plist-get tool-use :id) result-final)))
                (unless (gptel--tool-block-fill tool-use body info)
                  ;; The block is gone from the buffer, so it is inserted whole,
                  ;; as it used to be.
                  ;;
                  ;; TODO(tool) the fenced block is used for all front-ends but
                  ;; Org.  At least escape markdown.
                  (funcall
                   (plist-get info :callback)
                   (concat separator
                           (gptel--tool-block-header-string tool-use info 'finished)
                           body
                           (gptel--tool-block-end-string))
                   info
                   'raw))
                ;; tool-result insertion has updated the tracking marker
                (unless tracking-marker
                  (setq tracking-marker (plist-get info :tracking-marker)))
                (if tool-marker
                    (move-marker tool-marker tracking-marker)
                  (setq tool-marker (copy-marker tracking-marker nil))
                  (plist-put info :tool-marker tool-marker))
                (ignore-errors             ;fold drawer
                  (save-excursion
                    (goto-char (or (plist-get tool-use :block-end)
                                   tracking-marker))
                    (forward-line -1)
                    (if (derived-mode-p 'org-mode)
                        (when (looking-at-p "^#\\+end_tool") (org-cycle))
                      (when (looking-at-p "^```")
                        (gptel-markdown-cycle-block))))))))))))

(defun gptel--format-tool-call (name arg-values)
  "Format a tool call for display in the buffer.

NAME and ARG-VALUES are the name and arguments for the call."
  (if (null arg-values)
      (format "(%s)\n" (propertize name 'font-lock-face 'font-lock-keyword-face))
    (format "(%s %s)\n"
            (propertize name 'font-lock-face 'font-lock-keyword-face)
            (propertize
             (mapconcat (lambda (arg)
                          (cond ((stringp arg)
                                 (prin1-to-string
                                  (replace-regexp-in-string
                                   "\n" "⮐" (truncate-string-to-width
                                             arg 256
                                             nil nil t))))
                                (t (prin1-to-string arg))))
                        arg-values " ")
             'font-lock-face 'font-lock-constant-face))))

;;; Running tool indicator
;;
;; A tool call is shown as the block it will become -- `#+begin_tool' in Org
;; buffers, a fenced block elsewhere -- and the block is inserted before the
;; tool runs, see `gptel--insert-tool-block'.  Its header line carries the
;; time the call has been running out of the limit it is subject to, and is
;; rewritten while the call runs; the body is filled in when it returns, see
;; `gptel--display-tool-results'.  A call is thus shown twice over:
;;
;;   1. in the confirmation prompt, `gptel--display-tool-calls', before the
;;      call is made,
;;   2. in its block, from dispatch to result, and
;;   3. in the overlay below the response, with a spinner, while it runs.
;;
;; (2) is the block itself: it is part of the transcript, it is what the
;; result goes into, and it is what the user edits around.  (3) duplicates it
;; outside the buffer text -- it can never disturb the Org block structure of
;; the buffer, the next prompt, or gptel's stream parsing -- and is the
;; leftover of an earlier design in which the block was only inserted once the
;; tool had returned.  The two are meant to agree, and stage 3 of this work
;; retires (3).
(defcustom gptel-tool-progress-indicator t
  "Whether to show the tool calls that are running in the buffer.

When non-nil, gptel displays the tool calls that have not returned
yet below the end of the response, with the spinner, the time each
started, how long it has been running and the time limit it is
subject to.  The calls are also shown in their own tool call blocks,
which is not affected by this option: the block is where the result
goes, and its header line carries the same count.

The indicator is an overlay, so it is not part of the buffer
text, is not sent to the LLM, and does not affect Org block
structure or gptel's parsing of the buffer.  It is skipped in
buffers where `gptel-mode' is off, and for requests that do not
insert their response into a buffer, such as `gptel-rewrite' and
the `Agent' tool -- see `gptel--response-inserting-p'.  Nothing
is left behind if the request fails or is aborted.

See also `gptel-tool-progress-refresh-interval' and
`gptel-tool-result-duration'."
  :type 'boolean
  :group 'gptel)

(defcustom gptel-tool-progress-refresh-interval 1
  "Seconds between refreshes of the running tool indicator.

While an asynchronous tool runs, Emacs is idle and this timer
updates the elapsed time shown for it.  The time is shown in whole
seconds, so making this shorter than a second gains nothing; make it
longer if you would rather not have the indicator tick.

A call that finishes within one refresh is not reported with a
duration in its result block either, see
`gptel-tool-result-duration': its call was never drawn running, and
the whole-second count would read \"0s\".

Set this to nil to disable the timer.  The counter in the block's
header, and the overlay, are still shown and updated whenever a tool
call starts or finishes, and they then show the elapsed time
without ticking."
  :type '(choice (number :tag "Seconds between refreshes")
                 (const :tag "No live updates" nil))
  :group 'gptel)

(defcustom gptel-tool-progress-spinner ["⠋" "⠙" "⠹" "⠸" "⠼" "⠴" "⠦" "⠧" "⠇" "⠏"]
  "Frames of the spinner shown in front of a running tool call.

The overlay reproduces the header of the block the call is shown in,
and the spinner is the one thing it adds: it marks the line as still
being written, which the count cannot do on its own.  Frames are
advanced once per `gptel-tool-progress-refresh-interval'.

Set this to nil for no spinner.  The overlay then differs from the
block's header only in its position."
  :type '(choice (const :tag "No spinner" nil)
                 (repeat :tag "Frames" (string :tag "Frame")))
  :group 'gptel)

(defcustom gptel-tool-result-duration t
  "Whether to show how long each tool call took in its result block.

When non-nil, the block gptel inserts for a tool call -- the
`#+begin_tool' header in Org buffers, or the fenced block
elsewhere -- ends with the call's duration, in whole seconds, like

    #+begin_tool (Bash :command \"npm test\") 12s

Calls that took less than `gptel-tool-progress-refresh-interval'
get no duration at all, since the time would read \"0s\".

gptel strips these header lines before sending the buffer to the
LLM, see `gptel-org--strip-block-headers', so the duration is for
the reader of the transcript and never reaches the model."
  :type 'boolean
  :group 'gptel)

(defvar-local gptel--tool-progress-overlay nil
  "Overlay showing the tool calls currently running in this buffer.")

(defvar-local gptel--tool-progress-timer nil
  "Timer refreshing the running tool indicator in this buffer.

The timer is one-shot and re-arms itself, see
`gptel--tool-progress-tick': a timer whose buffer is gone therefore
fires once more and stops, instead of running on in the background.
It ticks the block headers as well as the overlay.")

(defun gptel--tool-progress-running (info)
  "Return the tool calls in INFO that are running.

These are the calls that have been dispatched -- `:started' is
recorded just before the tool runs -- and have not delivered a
result yet.  A call waiting for the user to confirm it is not
running, and is not included."
  (cl-remove-if-not #'gptel--tool-call-running-p (plist-get info :tool-use)))

(defun gptel--tool-progress-tool-spec (tool-call info)
  "Return the tool TOOL-CALL calls in INFO, or nil if it is unknown."
  (let ((name (plist-get tool-call :name)))
    (cl-find-if (lambda (spec) (equal (gptel-tool-name spec) name))
                (plist-get info :tools))))

(defun gptel--tool-progress-arg-values (tool-call info)
  "Return the argument values of TOOL-CALL to display, from INFO.

Only the arguments the tool declares are shown, in declaration
order, the same way the confirmation prompt shows them: gptel's
universal arguments (`timeout', `max_output_chars', see
`gptel-tool-universal-args') are not the tool's own, and the limits
they set are reported separately."
  (let ((args (plist-get tool-call :args)))
    (if-let* ((spec (gptel--tool-progress-tool-spec tool-call info)))
        (gptel--map-tool-args spec args)
      (map-values args))))

(defun gptel--tool-progress-duration (seconds)
  "Return SECONDS, a number, as a short duration string.

Whole seconds only, and never in minutes: a tool call is not measured
precisely enough for a decimal, and \"163s\" is both shorter to read
and easier to compare with a limit than \"2m43s\"."
  (format "%ds" (floor seconds)))

(defun gptel--tool-progress-duration-minimum ()
  "Return the shortest duration worth reporting, in seconds.

A call that finished before the indicator could have been refreshed
once is not worth a duration: the picture the user saw never showed
it running, and rounding it to whole seconds would report \"0s\".
This is `gptel-tool-progress-refresh-interval', or one second when
live updates are off."
  (or (and (numberp gptel-tool-progress-refresh-interval)
           (> gptel-tool-progress-refresh-interval 0)
           gptel-tool-progress-refresh-interval)
      1))

(defun gptel--tool-progress-timeout (tool-call info)
  "Return the time limit TOOL-CALL is subject to, or nil if it has none.

The limit is the one recorded for the call, or, for a call that has
not been dispatched yet, the one it would get, see
`gptel--tool-limit'."
  (if (plist-member tool-call :timeout)
      (plist-get tool-call :timeout)
    (gptel--tool-limit (gptel--tool-progress-tool-spec tool-call info)
                       (plist-get tool-call :args) 'timeout)))

(defconst gptel--tool-progress-block-prefix "#+begin_tool "
  "Text a running tool call starts with, matching its result block.

The indicator is meant to look like the block the call is shown in,
so the same header text introduces both, see
`gptel--tool-block-header-string'.")

(defvar-local gptel--tool-progress-fontified nil
  "Cache of header text fontified for this buffer.

An alist keyed by the text that was fontified, so that a call shown
on every refresh of the indicator is fontified once.  Cleared with
the indicator, see `gptel--clear-tool-progress', since the way Org
fontifies a header can change with the buffer's settings.")

(defcustom gptel-tool-progress-fontify-modes
  '(org-modern-mode org-modern-indent-mode org-indent-mode)
  "Minor modes to turn on in the buffer that fontifies a tool call header.

The indicator shows a header fontified by Org in a throwaway buffer,
which starts out with none of this buffer's minor modes.  A mode that
draws block headers differently would therefore not show, so the ones
listed here are turned on there, and the buffer-local values of their
own options -- the variables whose names begin with the mode's name,
\"org-modern-\" for `org-modern-mode' -- are carried over with them.
A mode that is not installed is ignored, so listing one costs
nothing.

Add the mode of any other package that draws block headers, in the
same way, to have the indicator follow it too."
  :type '(repeat symbol)
  :group 'gptel)

(defun gptel--tool-progress-fontify-prefixes (modes)
  "Return the variable name prefixes belonging to MODES.

`org-modern-mode' owns the variables whose names start with
\"org-modern-\", and so on: this is how a mode's options are found
without naming the package they come from."
  (cl-loop for mode in modes
           for name = (symbol-name mode)
           collect (if (string-suffix-p "-mode" name)
                       (substring name 0 (- (length name) (length "-mode")))
                     name)))

(defconst gptel--tool-progress-fontify-variables
  '(font-lock-keywords
    font-lock-keywords-only
    font-lock-keywords-case-fold-search
    font-lock-extra-managed-props
    font-lock-syntactic-keywords
    font-lock-syntactic-face-function
    font-lock-multiline
    jit-lock-functions)
  "Fontification state copied into the buffer that fontifies a header.

Any of these can be set buffer-locally to draw a block header
differently -- by a package, or by a user's own configuration -- and
the header is fontified in a fresh buffer, which starts with none of
it.  Copying them is what makes the indicator show the header the
buffer would show, rather than the header a default Org buffer
would show.  Variables that are not buffer-local in the source are
left alone: their global value is already right.")

(defun gptel--tool-progress-fontified (text)
  "Return TEXT fontified the way Org fontifies a block header in this buffer.

TEXT is a tool call block header, e.g.
\"#+begin_tool (Bash :command \\\"npm test\\\")\".  It is fontified in
a throwaway Org buffer holding a complete block, and the header line
is returned with whatever properties fontification put on it --
`face', and also `invisible', `display' and the rest.

The fontification is Org's own, not gptel's imitation of it: a header
is inserted as part of a block and fontified there, so a change in how
Org draws block headers -- its keywords, its functions, a theme,
anything that reaches a block header -- shows up here without gptel
being told about it.  The buffer's own fontification state is carried
over first -- its keywords, `jit-lock' functions, and the modes listed
in `gptel-tool-progress-fontify-modes' with their options -- and
`jit-lock' functions are run too, which `font-lock-ensure' alone does
not do.

What cannot be carried over is anything that does not live in the
text: an overlay a package puts on a block header has no counterpart
in a string, so a header drawn that way is shown unfontified."
  (or (cdr (assoc text gptel--tool-progress-fontified))
      (let* ((source (current-buffer))
             ;; The modes this buffer has on, of those that draw headers.
             (modes (cl-remove-if-not
                     (lambda (mode)
                       (and (fboundp mode)
                            (boundp mode)
                            (buffer-local-value mode source)))
                     gptel-tool-progress-fontify-modes))
             (prefixes (gptel--tool-progress-fontify-prefixes modes))
             (string
              (with-temp-buffer
                (org-mode)
                ;; The options of those modes, as this buffer has them: a
                ;; buffer-local setting has to be the value the mode sees
                ;; here, or the header is drawn differently.
                (when prefixes
                  (dolist (cell (buffer-local-variables source))
                    (when (and (consp cell)
                               (cl-some (lambda (prefix)
                                          (string-prefix-p prefix
                                                           (symbol-name (car cell))))
                                        prefixes))
                      (set (make-local-variable (car cell)) (cdr cell)))))
                (dolist (var gptel--tool-progress-fontify-variables)
                  (when (local-variable-p var source)
                    (set (make-local-variable var) (buffer-local-value var source))))
                (dolist (mode modes)
                  (with-demoted-errors "gptel tool indicator: %S"
                    (funcall mode 1)))
                ;; A header is fontified as part of a block, so give it one.
                (insert text "\n#+end_tool\n")
                (font-lock-ensure)
                ;; `font-lock-ensure' runs the keywords; a package that
                ;; fontifies with jit-lock instead needs this.  It is only
                ;; called when there is a jit-lock function to run: with none,
                ;; and no window showing the buffer, it signals.
                (when (and (fboundp 'jit-lock-fontify-now)
                           jit-lock-functions)
                  (with-demoted-errors "gptel tool indicator: %S"
                    (jit-lock-fontify-now (point-min) (point-max))))
                (goto-char (point-min))
                (buffer-substring (point-min) (line-end-position)))))
        ;; Keep the cache from growing without bound in a long session.
        (when (>= (length gptel--tool-progress-fontified) 20)
          (setq gptel--tool-progress-fontified
                (take 10 gptel--tool-progress-fontified)))
        (push (cons text string) gptel--tool-progress-fontified)
        string)))

(defun gptel--tool-progress-width (string)
  "Return the number of columns STRING occupies when displayed.

Unlike `string-width', this accounts for the properties fontification
adds: a header whose `#+begin_' part is made invisible, as
`org-modern-block-name' does, takes up less room than its characters
suggest, and the layout has to know that."
  (with-temp-buffer
    (insert string)
    (goto-char (point-max))
    (current-column)))

(defun gptel--tool-progress-spinner-frame ()
  "Return the spinner frame to show now, or nil for none.

The frame is derived from the time rather than stored, so that
refreshing the indicator needs no state of its own: every refresh
within the same `gptel-tool-progress-refresh-interval' shows the same
frame, and the next one advances it."
  (when-let* ((frames gptel-tool-progress-spinner)
              ((> (length frames) 0)))
    (let ((step (or gptel-tool-progress-refresh-interval 1)))
      ;; `elt' so that the option may be a vector or a list.
      (elt frames (mod (floor (/ (float-time) (max 0.1 step)))
                       (length frames))))))

(defun gptel--tool-progress-count-string (tool-call info)
  "Return how long TOOL-CALL has been running, and its limit, from INFO.

The count reads \"43/120s\": the seconds elapsed out of the seconds
allowed.  With no limit it is just the elapsed time, \"43s\".  It
takes the place of the duration in the header of the block the call
will become."
  (let* ((started (plist-get tool-call :started))
         (finished (plist-get tool-call :finished))
         (timeout (gptel--tool-progress-timeout tool-call info))
         (elapsed (and (numberp started)
                       (max 0 (floor (- (or finished (float-time)) started))))))
    (when elapsed
      (propertize
       (if (and (numberp timeout) (> timeout 0))
           (format "%d/%ds" elapsed (floor timeout))
         (format "%ds" elapsed))
       'face (if (and (numberp timeout) (> timeout 0)
                      (>= elapsed timeout))
                 'error
               'shadow)))))

(defun gptel--tool-call-detail-string (tool-call &optional info)
  "Return a description of TOOL-CALL's timing, for a tooltip.

This is the part of a call's story that does not fit on its line:
when it started, how long it took or has been running, and the limit
it is under.  It is put on the `help-echo' property of the indicator
and of the block header, so that the information is a mouse hover
away, without adding text to the transcript.  INFO, when given, is
the request state, and supplies the limit of a call that has not
been dispatched yet."
  (let* ((started (plist-get tool-call :started))
         (finished (plist-get tool-call :finished))
         (timeout (if (plist-member tool-call :timeout)
                      (plist-get tool-call :timeout)
                    (and info (gptel--tool-progress-timeout tool-call info))))
         (parts
          (delq nil
                (list (and (numberp started)
                           (format "started %s"
                                   (format-time-string
                                    "%H:%M:%S" (seconds-to-time started))))
                      (and (numberp started)
                           (format "%s %.0fs"
                                   (if (numberp finished) "took" "running")
                                   (max 0 (- (or finished (float-time)) started))))
                      (and (numberp timeout) (> timeout 0)
                           (format "limit %ds" (floor timeout)))
                      (and (null timeout) "no limit")))))
    (when parts
      (format "%s: %s"
              (or (plist-get tool-call :name) "tool")
              (mapconcat #'identity parts ", ")))))

(defconst gptel--tool-progress-indent "  "
  "Indentation of a tool call under the \"Running tools:\" heading.")

(defconst gptel--tool-progress-min-width 12
  "Fewest columns to leave for a tool call before dropping the count.

Below this the call would be too short to recognize, so the running
time moves to its own line instead.")

(defun gptel--tool-progress-entry-lines (tool-call info width)
  "Return the lines that show TOOL-CALL alone, at most WIDTH columns wide.

The line is the header of the block the call will become -- the
spinner, `#+begin_tool', the call and the time it has been running --
fontified by Org as this buffer is fontified, see
`gptel--tool-progress-fontified', so that a running call and its
result are drawn the same.  When the count does not fit, it moves to a
continuation line rather than letting the line run past the window:
the call is what the reader is looking for, and a wrapped line would
break the one-call-per-line layout for every other call."
  (let* ((spinner (gptel--tool-progress-spinner-frame))
         (count (gptel--tool-progress-count-string tool-call info))
         (name (or (plist-get tool-call :name) "tool"))
         (args (plist-get tool-call :args))
         (prefix gptel--tool-progress-block-prefix)
         ;; What the prefix costs once fontified: a mode may hide part of
         ;; it, and the call has to be given the room that is really left.
         (prefix-width (gptel--tool-progress-width
                        (gptel--tool-progress-fontified (concat prefix name))))
         (head-width (+ prefix-width (if spinner 2 0)))
         (count-width (if count (1+ (string-width count)) 0))
         (call-width (- width head-width count-width))
         (call-only (- width head-width))
         (align (make-string head-width ?\s))
         (detail (gptel--tool-call-detail-string tool-call info)))
    (cl-labels
        ((line (&rest parts)
           (propertize (mapconcat #'identity (delq nil parts) "")
                       'help-echo detail))
         (header (call)
           "The fontified block header for CALL, an argument string."
           (gptel--tool-progress-fontified (concat prefix call))))
      (cond
       ;; The call and its count fit on one line.
       ((>= call-width gptel--tool-progress-min-width)
        (list (line (and spinner (concat spinner " "))
                    (header (gptel--tool-call-display-string
                             name args call-width))
                    (and count " ")
                    count)))
       ;; The call fits without the count: hang the count beneath it.
       ((>= call-only gptel--tool-progress-min-width)
        (list (line (and spinner (concat spinner " "))
                    (header (gptel--tool-call-display-string
                             name args call-only)))
              (line align (or count ""))))
       ;; Not even that: give the call the whole width, and keep the block
       ;; prefix on its own line so that the call is what gets cut.
       (t (list (line (gptel--tool-progress-fontified prefix))
                (line (gptel--tool-progress-fontified
                       (gptel--tool-call-display-string
                        name args
                        (max 1 (- width (if count
                                            (1+ (string-width count))
                                          0)))))
                      (and count " ") count)))))))

(defun gptel--tool-progress-string (tool-calls info)
  "Return the indicator text for TOOL-CALLS, from INFO.

Each running call is shown the way its result block will look, with
the time it has been running where the block carries the duration:

    ⠙ #+begin_tool (Bash :command \"npm test\") 43/120s

A call is thus the same line before and after it returns, apart from
the count, and is fontified with the face the block header has, see
`gptel--tool-progress-block-face'.  Hovering it shows when it started
and the limit it is under, see `gptel--tool-call-detail-string'.

Several running calls are listed one line each under a heading, so
that the reader knows the blocks they show are still being written."
  (let* ((multiple (cdr tool-calls))
         (heading (and multiple "Running tools:"))
         (prefix (if multiple gptel--tool-progress-indent ""))
         (pad (make-string (string-width prefix) ?\s))
         ;; Leave a column at the right so that the line does not reach the
         ;; window edge, where it would be truncated or continued.
         (width (max gptel--tool-progress-min-width
                     (- (window-width) (string-width prefix) 1))))
    (concat
     (if heading
         (concat (propertize heading 'face 'font-lock-string-face) "\n")
       "")
     (mapconcat
      (lambda (tool-call)
        (let ((lines (gptel--tool-progress-entry-lines tool-call info width)))
          (concat prefix (car lines)
                  (mapconcat (lambda (line) (concat "\n" pad line))
                             (cdr lines) ""))))
      tool-calls
      "\n"))))

(defun gptel--tool-progress-target (info)
  "Return (BUFFER . POSITION) where INFO's tool indicator should go.

The response buffer is the one that `:tracking-marker' (or
`:position') points into, which is not necessarily `:buffer': a
read-only `:buffer' is redirected to \"*LLM response*\", see
`gptel--handle-pre-insert'."
  (let ((anchor (or (plist-get info :tracking-marker)
                    (plist-get info :position))))
    (cons (or (and (markerp anchor) (marker-buffer anchor))
              (plist-get info :buffer))
          (and (markerp anchor) (marker-position anchor)))))

(defun gptel--tool-progress-unschedule ()
  "Cancel the timer refreshing this buffer's tool indicator and blocks, if any."
  (when (timerp gptel--tool-progress-timer)
    (cancel-timer gptel--tool-progress-timer))
  (setq gptel--tool-progress-timer nil))

(defun gptel--tool-progress-schedule ()
  "Arrange for the next refresh of this buffer's tool indicator and blocks."
  (when (and gptel-tool-progress-refresh-interval
             (not (timerp gptel--tool-progress-timer)))
    (setq gptel--tool-progress-timer
          (run-at-time gptel-tool-progress-refresh-interval nil
                       #'gptel--tool-progress-tick (current-buffer)))))

(defun gptel--tool-progress-tick (buffer)
  "Refresh the running tool indicator in BUFFER, then schedule the next tick.

Both halves are refreshed: the header line of each tool call block,
see `gptel--tool-block-tick', and the overlay that shows the same
calls.  Nothing is refreshed, and no further tick is scheduled, when
neither is left: the request they belonged to has ended.  That is what
keeps a timer that outlived its request -- or its buffer -- from
bringing the indicator back."
  (when (buffer-live-p buffer)
    (with-current-buffer buffer
      (setq gptel--tool-progress-timer nil)
      (let ((ov gptel--tool-progress-overlay))
        (when (and (overlayp ov) (overlay-buffer ov))
          (gptel--tool-progress-refresh (overlay-get ov 'info)))
        (when (or (> (gptel--tool-block-tick) 0)
                  (and (overlayp ov) (overlay-buffer ov)))
          (gptel--tool-progress-schedule))))))

(defun gptel--clear-tool-progress (info)
  "Remove the running tool call indicator shown for INFO.

The tool call blocks are left in the buffer: they are the response,
not the indicator, and a request that ended takes their headers as
they are."
  (let ((buffer (car (gptel--tool-progress-target info))))
    (when (buffer-live-p buffer)
      (with-current-buffer buffer
        (gptel--tool-progress-unschedule)
        ;; Stop ticking the blocks: the request they belong to is over, and a
        ;; call left running -- aborted, or delivering into a request that has
        ;; ended -- must not go on counting.
        (setq gptel--tool-blocks nil)
        ;; The cache holds text fontified for this buffer, which is about to
        ;; change its settings or its contents: drop it with the indicator.
        (setq gptel--tool-progress-fontified nil)
        (when (overlayp gptel--tool-progress-overlay)
          (delete-overlay gptel--tool-progress-overlay)
          (setq gptel--tool-progress-overlay nil))))))

(defun gptel--tool-progress-refresh (info)
  "Redraw the existing tool indicator for INFO and schedule its next tick.

This never creates the indicator: an indicator that is gone means
the request it showed is over, see `gptel--update-tool-progress'."
  (let ((tool-calls (gptel--tool-progress-running info))
        (ov gptel--tool-progress-overlay))
    (if (null tool-calls)
        (gptel--clear-tool-progress info)
      (when (and (overlayp ov) (overlay-buffer ov))
        (overlay-put ov 'after-string
                     (concat (unless (and (> (overlay-start ov) (point-min))
                                          (eq (char-before (overlay-start ov))
                                              ?\n))
                               "\n")
                             (gptel--tool-progress-string tool-calls info)))
        (gptel--tool-progress-schedule)))))

(defun gptel--update-tool-progress (info)
  "Show, update or remove the running tool call indicator for INFO.

A tool call is shown in its block, which is inserted here, before the
tool runs, and ticked while it does, see `gptel--tool-block-tick'.  On
top of that the overlay lists the calls that are running, and is
removed once none of them is.  INFO is the `gptel-request' state
plist, see `gptel--handle-tool-use' and `gptel--process-tool-call'."
  (let ((inserted
         ;; The block is the call's own, not the overlay's: it is inserted
         ;; even when `gptel-tool-progress-indicator' is off, because it is
         ;; also where the result goes.
         (cl-loop for tool-call in (gptel--tool-progress-running info)
                  when (gptel--insert-tool-block tool-call info)
                  count 1)))
    (pcase-let* ((`(,buffer . ,pos) (gptel--tool-progress-target info))
                 (running (and (buffer-live-p buffer)
                               (gptel--response-inserting-p info)
                               (buffer-local-value 'gptel-mode buffer)
                               (buffer-local-value 'gptel-tool-progress-indicator
                                                   buffer)
                               (gptel--tool-progress-running info))))
      (cond
       ((null running)
        ;; A block may still be ticking for a call the overlay does not
        ;; show: the indicator is optional, the block's counter is not, and
        ;; clearing here would stop it.
        (unless (or (> inserted 0) (gptel--tool-progress-running info))
          (gptel--clear-tool-progress info)))
       (pos
        (with-current-buffer buffer
          (setq pos (min pos (point-max)))
          (let ((ov (and (overlayp gptel--tool-progress-overlay)
                         (eq (overlay-buffer gptel--tool-progress-overlay)
                             buffer)
                         gptel--tool-progress-overlay)))
            (unless ov
              (setq ov (make-overlay pos pos))
              (setq gptel--tool-progress-overlay ov))
            ;; The request state is how the refresh timer reaches the calls.
            (overlay-put ov 'info info)
            (move-overlay ov pos pos)
            (gptel--tool-progress-refresh info))))
       (t (gptel--clear-tool-progress info)))
      ;; Refresh the display: synchronous tools run to completion without
      ;; returning to the command loop, so the block and the indicator (like
      ;; the mode line status for the tool call) would otherwise only be
      ;; shown afterwards.
      (when (and (or running (> inserted 0))
                 (buffer-live-p buffer)
                 (get-buffer-window buffer t))
        (with-demoted-errors "gptel tool indicator: %S"
          (redisplay))))))

(defun gptel--accept-tool-calls (&optional tool-calls ov)
  "Run pending tool-calls.

TOOL-CALLS is the edited tool call list, OV is the tool call dispatch
overlay in the query buffer."
  (interactive (pcase-let ((`(,resp . ,o) (get-char-property-and-overlay
                                           (point) 'gptel-tool)))
                 (list resp o)))
  (when (overlayp ov)                   ;Update UI indicator
    (with-current-buffer (overlay-buffer ov)
      (when gptel-mode
        (let ((names (cl-loop for call in tool-calls
                              collect (gptel-tool-name (car call)))))
          (gptel--update-status
           (concat
            (propertize
             (if (length> names 1) " Calling tools (" " Calling tool (")
             'face 'mode-line-emphasis)
            (mapconcat (lambda (name) (propertize name 'face 'font-lock-keyword-face))
                       names (propertize ", " 'face 'mode-line-emphasis))
            (propertize ")" 'face 'mode-line-emphasis)))))))
  ;; Clear the overlays first, because we need the buffer to be cleaned up
  ;; before inserting synchronous tool results.
  (let ((info (and (overlayp ov) (overlay-get ov 'info))))
    (when (and (overlayp ov) (overlay-buffer ov))
      (with-current-buffer (overlay-buffer ov)
        (when-let* ((preview-handles (overlay-get ov 'previews)))
          (dolist (func-to-handle preview-handles)
            (when (car func-to-handle) (apply func-to-handle))))
        (dolist (prompt-ov (overlay-get ov 'prompt))
          (when-let* (((overlay-buffer prompt-ov))
                      (inhibit-read-only t))
            (delete-region (overlay-start prompt-ov)
                           (overlay-end prompt-ov)))))
      (delete-overlay ov))
    (message "Continuing query...")
    ;; The calls are stamped and shown one at a time: the indicator has to
    ;; exist before the call runs, or a synchronous tool would only be shown
    ;; after it had finished.
    (cl-loop for (tool-spec arg-plist process-tool-result tool-call) in tool-calls
             do (when tool-call
                  (gptel--tool-call-mark-start tool-spec tool-call))
                (when info (gptel--update-tool-progress info))
                (gptel--invoke-tool tool-spec
                                    (gptel--map-tool-args tool-spec arg-plist)
                                    process-tool-result tool-call))))

(defun gptel--reject-tool-calls (&optional _tool-calls ov)
  "Cancel pending tool-calls.

OV is the tool call dispatch overlay."
  (interactive (pcase-let ((`(,resp . ,o) (get-char-property-and-overlay
                                           (point) 'gptel-tool)))
                 (list resp o)))
  (gptel--update-status " Tools cancelled" 'error)
  (message (substitute-command-keys
            "Tool calls canceled.  \\[gptel-menu] to continue them!"))
  (when (and (overlayp ov) (overlay-buffer ov))
    (with-current-buffer (overlay-buffer ov)
      (when-let* ((preview-handles (overlay-get ov 'previews)))
        (dolist (func-to-handle preview-handles)
          (when (car func-to-handle) (apply func-to-handle))))
      (dolist (prompt-ov (overlay-get ov 'prompt))
        (when-let* (((overlay-buffer prompt-ov))
                    (inhibit-read-only t))
          (delete-region (overlay-start prompt-ov)
                         (overlay-end prompt-ov)))))
    (delete-overlay ov)))

(defun gptel--steer-tool-calls (&optional tool-calls ov info)
  "Reject pending TOOL-CALLS and continue the request chain.

Feed a rejection message to the LLM for each tool call so the
conversation can proceed.  OV is the tool call dispatch overlay, INFO is
the request state plist."
  (interactive (pcase-let ((`(,resp . ,o) (get-char-property-and-overlay
                                           (point) 'gptel-tool)))
                 (list resp o (and (overlayp o) (overlay-get o 'info)))))
  (setq info (or info (and (overlayp ov) (overlay-get ov 'info))))
  (when (and tool-calls info)
    (gptel--update-status " Tools rejected" 'error)
    (let* ((tool-result "Tool call rejected by user.")
           (msg (read-string "Reject with instructions: "
                             nil nil tool-result)))
      (plist-put info :steering-message msg)
      (cl-loop for (_tool-spec _arg-plist process-tool-result _tool-call)
               in tool-calls
               do (funcall process-tool-result tool-result))))
  (when (and (overlayp ov) (overlay-buffer ov))
    (with-current-buffer (overlay-buffer ov)
      (when-let* ((preview-handles (overlay-get ov 'previews)))
        (dolist (func-to-handle preview-handles)
          (when (car func-to-handle) (apply func-to-handle))))
      (dolist (prompt-ov (overlay-get ov 'prompt))
        (when-let* (((overlay-buffer prompt-ov))
                    (inhibit-read-only t))
          (delete-region (overlay-start prompt-ov)
                         (overlay-end prompt-ov)))))
    (delete-overlay ov)))

(defun gptel--dispatch-tool-calls (choice)
  "Dispatch on tool-calls with CHOICE."
  (interactive
   (list
    (let ((choices '((?y "yes") (?n "do nothing")
                     (?k "cancel request") (?r "reject (continue)")
                     (?i "inspect call(s)"))))
      (read-multiple-choice "Run tool calls? " choices))))
  (pcase (car choice)
    (?y (call-interactively #'gptel--accept-tool-calls))
    (?k (call-interactively #'gptel--reject-tool-calls))
    (?r (call-interactively #'gptel--steer-tool-calls))
    (?i (call-interactively #'gptel--inspect-tool-calls))))

;;;; Tool call inspection UI
(defvar-keymap gptel-tool-call-inspection-map
  :doc "Actions in the gptel tool inspection buffer."
  "C-c C-c" #'gptel--inspect-accept-tool-calls
  "C-c C-k" #'gptel--inspect-reject-tool-calls
  "C-c C-r" #'gptel--inspect-steer-tool-calls
  "C-c C-i" #'gptel--inspect-quit-tool-calls)

(defun gptel--inspect-accept-tool-calls (&optional _)
  "Run possibly edited tool-calls read from the tool call inspection buffer."
  (interactive)
  (let ((call) (index)
        (read-error
         (lambda () (user-error
                "Cannot read modified arguments, please check modifications")))
        (apply-error
         (lambda () (message "Cannot apply argument modifications.  \
This is a bug, please report it!"))))
    (unless (gptel-fsm-p gptel--fsm-last) (funcall apply-error))
    (cond
     ((buffer-modified-p)
      (let* ((info (gptel-fsm-info gptel--fsm-last))
             (backend (plist-get info :backend))
             (tool-use (plist-get info :tool-use))
             (tool-spec-args-cb) (name)
             (tool-calls))
        (dolist (o (cl-remove-if-not (lambda (ov) (overlay-get ov 'gptel-overlay))
                                     (overlays-in (point-min) (point-max))))
          (goto-char (overlay-start o))
          (condition-case nil
              (save-restriction
                (narrow-to-region (point) (overlay-end o))
                (skip-chars-forward "\n\r\ ")
                (unless (eobp)
                  (setq call (read (current-buffer))
                        name (plist-get call :name))))
            (error (funcall read-error)))
          (unless (integerp (setq index (overlay-get o 'gptel-overlay)))
            (funcall read-error))
          ;; Merge with or remove from messages array...
          (gptel--inject-tool-call
           backend (plist-get info :data) (nth index tool-use) call)
          (if (not call)
              ;; Remove from tool-use
              (plist-put info :tool-use
                         (append (cl-subseq tool-use 0 index)
                                 (cl-subseq tool-use (1+ index))))
            ;; ...before modifying the tool use block
            (gptel--merge-plists (nth index tool-use) call)
            (setq tool-spec-args-cb (overlay-get o 'gptel-tool))
            ;; and modifying the arguments sent to the callback
            (setf (nth 0 tool-spec-args-cb)
                  (or (cl-find name (plist-get info :tools)
                               :key #'gptel-tool-name :test #'string=)
                      (gptel-get-tool name)))
            (setf (nth 1 tool-spec-args-cb) (plist-get call :args))
            (push tool-spec-args-cb tool-calls)))
        (gptel--accept-tool-calls   ;include overlay to clean up if there is one
         tool-calls (cadr (plist-get info :tool-display)))))
     (t (let* ((tool-display (plist-get (gptel-fsm-info gptel--fsm-last)
                                        :tool-display)))
          (apply #'gptel--accept-tool-calls tool-display)))))
  (quit-window t))

(defun gptel--inspect-reject-tool-calls (&optional _)
  "Cancel tool-calls and return to query buffer."
  (interactive)
  (apply #'gptel--reject-tool-calls
         (thread-first (gptel-fsm-info gptel--fsm-last)
                       (plist-get :tool-display)))
  (quit-window t))

(defun gptel--inspect-steer-tool-calls (&optional _)
  "Reject tool-calls from the inspection buffer and continue the chain.

Feed a rejection message to the LLM for each tool call and clean up."
  (interactive)
  (apply #'gptel--steer-tool-calls
         (append                        ;(tool-calls overlay info)
          (thread-first (gptel-fsm-info gptel--fsm-last)
                        (plist-get :tool-display))
          (list (gptel-fsm-info gptel--fsm-last))))
  (quit-window t))

(defun gptel--inspect-quit-tool-calls (&optional _)
  "Quit inspection window and return to query buffer."
  (interactive)
  (quit-window t))

(defalias 'gptel--inspect-tool-post-command
  (let ((highlight-ov))
    (lambda ()
      (unless (memq highlight-ov (overlays-at (point)))
        (let ((context-ov
               (cl-loop for ov in (overlays-at (point))
                        thereis (and (overlay-get ov 'gptel-overlay) ov)))
              (line (propertize "\n" 'font-lock-face
                                '(:inherit separator-line :extend t))))
          (when highlight-ov
            (overlay-put highlight-ov 'face nil)
            (overlay-put highlight-ov 'before-string nil)
            (overlay-put highlight-ov 'after-string nil))
          (when context-ov
            (overlay-put context-ov 'face 'gptel-response-highlight)
            (overlay-put context-ov 'before-string line)
            (overlay-put context-ov 'after-string (concat "\n" line)))
          (setq highlight-ov context-ov)))))
  "Highlight tool call under cursor in gptel tool call inspection buffers.")

(defun gptel--inspect-tool-calls (tool-calls info &optional tool-overlay)
  "Set up and switch to a buffer to inspect pending tool-calls.

TOOL-CALLS is the alist of tool calls.  INFO is the request context
plist.  TOOL-OVERLAY is the tool call dispatch overlay (if any) in the
query buffer."
  (interactive (pcase-let ((`(,resp . ,o) (get-char-property-and-overlay
                                           (point) 'gptel-tool)))
                 (list resp (overlay-get o 'info) o)))
  (with-current-buffer (get-buffer-create "*gptel-tool-calls*")
    (let ((inhibit-read-only t)
          (tool-use (plist-get info :tool-use)))
      (remove-overlays)
      (erase-buffer)
      (unless (derived-mode-p 'lisp-data-mode)
        (lisp-data-mode)
        (add-hook 'post-command-hook #'gptel--inspect-tool-post-command nil t))
      ;; NOTE: This needs to be called after setting the major mode, as
      ;; buffer-local variables are wiped out.
      ;; Required to store state for accepting/rejecting calls
      (setq gptel--fsm-last (gptel-make-fsm :info info))
      (plist-put info :tool-display (list tool-calls tool-overlay)) ;NOTE: INFO is never nil
      (insert ";; Inspect or edit tool calls.
;; Adding or deleting tool calls is not supported.\n\n")
      (cl-loop for tool-spec-args-cb in tool-calls
               for (tool-spec arg-plist _process-tool-result _tool-call) = tool-spec-args-cb
               with o
               for name = (gptel-tool-name tool-spec)
               for pt = (point)
               for index =
               (cl-position-if
                (lambda (call) (and (not (plist-get call :result))
                               (string= (plist-get call :name) name)
                               (null (cl-set-difference
                                      (plist-get call :args) arg-plist
                                      :test #'equal))))
                tool-use)
               do (prin1 (list :name name :args arg-plist)
                         (current-buffer) '((length . nil) (level . nil)))
               (insert "\n\n")          ;Avoid extending the overlay
               (setq o (make-overlay pt (- (point) 2) nil nil t))
               (overlay-put o 'gptel-tool tool-spec-args-cb)
               (overlay-put o 'gptel-overlay index))
      (goto-char (point-min)) (forward-line 3))
    (use-local-map
     (make-composed-keymap
      gptel-tool-call-inspection-map (current-local-map)))
    (unless header-line-format
      (setq header-line-format
            (substitute-command-keys
             (concat
              (propertize "Tool calls" 'face 'font-lock-string-face) ": "
              (buttonize "Confirm" #'gptel--inspect-accept-tool-calls)
              " \\[gptel--inspect-accept-tool-calls], "
              (buttonize "Cancel" #'gptel--inspect-reject-tool-calls)
              " \\[gptel--inspect-reject-tool-calls], "
              (buttonize "Steer" #'gptel--inspect-steer-tool-calls)
              " \\[gptel--inspect-steer-tool-calls], "
              (buttonize "Return" #'gptel--inspect-quit-tool-calls)
              " \\[gptel--inspect-quit-tool-calls], "
              (buttonize "Edit" (lambda (_) (read-only-mode 'toggle)))
              " \\[read-only-mode]"))))
    (set-buffer-modified-p nil)
    (read-only-mode)
    (gptel--inspect-tool-post-command)
    (display-buffer (current-buffer) gptel-display-buffer-action)))


;;; Presets
;;;; Presets implementation
(defvar gptel--known-presets
  '((gptel-default
     :description "Use gptel's default configuration."
     :context nil :use-context system
     :tools nil :use-tools t
     :temperature nil :max-tokens nil
     :num-messages-to-send nil
     :request-params nil
     :org-convert-response t
     :track-media nil
     :track-response t
     :system nil
     :stream t
     :cache nil))
  "Alist of presets for gptel.

Each entry maps a preset name (a symbol) to a plist of
specifications (see `gptel-make-preset').")

(defun gptel-make-preset (name &rest keys)
  "Define a gptel preset with NAME.

A preset is a combination of gptel options intended to be applied and
used together.  Presets can make it less tedious to change gptel
settings on the fly.

Typically this will include a model, backend, system message and perhaps
some tools, but any set of gptel options can be set this way.

NAME must be a symbol.  KEYS is a plist corresponding to the options
being set.  All KEYS are optional.

Recognized keys:

DESCRIPTION is a description of the preset, used when selecting a
preset.

PARENTS is a preset name (or list of preset names) to apply before this
one.

PRE and POST are functions to run before and after the preset is
applied.  They take no arguments.

BACKEND is the `gptel-backend' to set, or its name (like \"ChatGPT\").

MODEL is the `gptel-model', a symbol.

SYSTEM is the directive.  It can be
- the system message (a string),
- a list of strings (a conversation template)
- or a function (dynamic system message).
- It can also be a symbol naming a directive in `gptel-directives'.

TOOLS is a list of gptel tools or tool names, like
\\='(\"read_url\" \"read_buffer\" ...)

Recognized keys are not limited to the above.  Any other key (like
`:foo') corresponds to the value of either `gptel-foo' (preferred) or
`gptel--foo'.
- So TOOLS corresponds to option `gptel-tools',
- CONFIRM-TOOL-CALLS to `gptel-confirm-tool-calls',
- TEMPERATURE to `gptel-temperature' and so on.
See gptel's customization options for all available settings.

Specifying the value of a key will set the corresponding gptel option to
it.  For example,

  (gptel-make-preset \\='websearch
    :tools \\='(\"search_web\" \"read_url\")
    :system \"Use the provided tools to search the web
              for up-to-date information\")

will replace the currently active option `gptel-tools' and the system
message.

Alternatively,

- You can require that the value be appended or prepended to the
  existing value instead of replacing it.  This can be done by
  specifying the value as a plist instead with the keys `:prepend' or
  `:append'.

  (gptel-make-preset \\='websearch
    :tools  \\='(:append (\"search_web\" \"read_url\"))
    :system \\='(:prepend \"Use the provided tools to search the web
                        for up-to-date information.\"))

- You can dynamically compute the value for a key at the time the preset
  is applied with `:eval' or `:function'.  This is mostly useful when
  using presets in the prompt, as @preset-name.

  An `:eval' form is evaluated when the preset is applied:

  (gptel-make-preset \\='visible-buffers
    :description \"Include the full text of all buffers visible in the
                 frame.\"
    :context \\='(:eval (mapcar #\\='window-buffer (window-list))))
    ▲                ▲
    │                ╰╴evaluated when preset is applied
    ╰╴sets `gptel-context'

  `:function' should take the current value of the key as an input and
  return the new value.  Here we combine it with `:append' in the plist.

  (gptel-make-preset \\='github-read-only
    :description \"Provide read-only GitHub tools\"
    :pre (lambda () (gptel-mcp-connect \\='(\"github\") \\='sync))
    :tools
    \\='( :append (\"mcp-github\")       ;Adds all github MCP tools
       :function (lambda (tools)
                   (cl-delete-if    ;Remove \"write\" access to GitHub
                    (lambda (tool)
                      (string-match-p \"create_\" (gptel-tool-name tool)))
                    tools))))

  NOTE: `:eval' and `:function' are evaluated in a temporary buffer, and
  not the buffer from which the request is sent."
  (declare (indent 1))
  (if-let* ((p (assoc name gptel--known-presets)))
      (setcdr p keys)
    (setq gptel--known-presets          ;Add at end of presets for menu ordering
          (nconc gptel--known-presets (list (cons name keys))))))

(defun gptel-get-preset (name)
  "Get the gptel preset spec with NAME."
  (alist-get name gptel--known-presets nil nil #'equal))

(defun gptel--save-preset (name &optional description)
  "Save gptel's current settings as a preset with NAME.

NAME must be a symbol.  DESCRIPTION is added if provided.  In addition
to registering the preset, elisp code to do the same is copied to the
`kill-ring'."
  (interactive
   (list (intern (completing-read "Save gptel settings to (existing or new) preset: "
                                  gptel--known-presets))
         (read-string "Description (optional): ")))
  (let ((preset-code
         `(gptel-make-preset ',name
           :description ,(when (and description
                                (not (string-blank-p description)))
                          description)
           :backend ,(gptel-backend-name gptel-backend)
           :model ',gptel-model
           :system ,(if-let* ((directive (car-safe (rassoc gptel-system-prompt
                                                           gptel-directives))))
                         `',directive
                      gptel-system-prompt)
           :tools ',(mapcar #'gptel-tool-name gptel-tools)
           :stream ,gptel-stream
           :temperature ,gptel-temperature
           :max-tokens ,gptel-max-tokens
           :use-context ',gptel-use-context
           :track-media ,gptel-track-media
           :include-reasoning ,(let ((reasoning gptel-include-reasoning))
                                   (if (eq reasoning 'ignore)
                                       ''ignore reasoning)))))
    (kill-new (pp-to-string preset-code))
    (eval preset-code)
    (message "Preset %s saved. (Lisp expression for preset saved to kill-ring)"
             (propertize (symbol-name name) 'face 'highlight))))

(defvar gptel--rewrite-directive)
(defun gptel--apply-preset (preset &optional setter)
  "Apply gptel PRESET with SETTER.

PRESET is the name of a preset, or a spec (plist) of the form
 (:KEY1 VAL1 :KEY2 VAL2 ...).

SETTER is the function used to set the gptel options.  It must accept
two arguments, the symbol being set and the value to set it to.  It
defaults to `set', and can be set to a different function to (for
example) apply the preset buffer-locally."
  (unless setter (setq setter #'set))
  (cl-flet ((preset-spec (preset)
              (if (memq (type-of preset) '(symbol string))
                  (or (gptel-get-preset preset)
                      (user-error "gptel preset \"%s\": Cannot find preset"
                                  preset))
                preset)))
    ;; Record preset name for persistence and UI display
    (when (memq (type-of preset) '(string symbol))
      (funcall setter 'gptel--preset preset))
    ;; Ensure that preset is a plist spec
    (setq preset (preset-spec preset))
    (when-let* ((func (plist-get preset :pre))) (funcall func))
    (when-let* ((parents (plist-get preset :parents)))
      (mapc (lambda (parent) (gptel--apply-preset (preset-spec parent) setter))
            (ensure-list parents))))
  (map-do
   (lambda (key val)
     (pcase key
       ((or :parents :description :pre :post) nil)
       ;; TODO(v1.0): Remove :system-message from this list
       ((or :system :system-prompt :system-message :rewrite-directive)
        (let ((sym (if (eq key :rewrite-directive)
                       'gptel--rewrite-directive 'gptel-system-prompt)))
          (when (consp val)
            ;; Possibly complain about trying to compose a system message string
            ;; with a non-string
            ;; TODO(modify-list): Catch other incompatible combinations
            (and (or (plist-member val :append) (plist-member val :prepend))
                 (not (stringp (symbol-value sym)))
                 (user-error "Composing non-string system messages is not implemented"))
            (setq val (gptel--modify-value (symbol-value sym) val)))
          (if (and val (symbolp val) (not (functionp val)))
              (if-let* ((directive (alist-get val gptel-directives)))
                  (funcall setter sym directive)
                (user-error "gptel preset: Cannot find directive %s" val))
            (funcall setter sym val))))
       (:backend
        (when (consp val) (setq val (gptel--modify-value 'gptel-backend val)))
        (setq val (cl-etypecase val
                    (gptel-backend val)
                    (string (gptel-get-backend val))))
        (unless val
          (user-error "gptel preset: Cannot find backend %s" val))
        (funcall setter 'gptel-backend val))
       (:tools                          ;TEMP Confirm this `:append' convention
        (setq val (gptel--modify-value gptel-tools val))
        (let* ((tools
                (flatten-list
                 (cl-loop for tool-spec in (ensure-list val)
                          for tool = (ignore-errors
                                       (gptel-get-tool tool-spec))
                          do (unless tool
                               (user-error "gptel preset: Cannot find tool %S"
                                           tool-spec))
                          collect tool))))
          (funcall setter 'gptel-tools (cl-delete-duplicates tools :test #'eq))))
       ((and (let sym
               (or (and-let* ((s (intern-soft
                                  (concat "gptel-" (substring (symbol-name key) 1))))
                              ((boundp s)))
                     s)
                   (and-let* ((s (intern-soft
                                  (concat "gptel--" (substring (symbol-name key) 1))))
                              (boundp s))
                     s)))
             (guard sym))
        (funcall setter sym (if (consp val)
                                (gptel--modify-value (symbol-value sym) val)
                              val)))
       (_ (display-warning
           '(gptel presets)
           (format "gptel preset: setting for %s not found, ignoring." key)))))
   preset)
  (when-let* ((func (plist-get preset :post))) (funcall func)))

(defun gptel--preset-syms (preset)
  "Return a list of gptel variables (symbols) set by PRESET.

PRESET is the name of a preset, or a spec (plist) of the form
 (:KEY1 VAL1 :KEY2 VAL2 ...)."
  (when (memq (type-of preset) '(string symbol))
    (let ((spec (or (gptel-get-preset preset)
                    (user-error "gptel preset \"%s\": Cannot find preset"
                                preset))))
      (setq preset spec)))
  (let* ((index preset)
         syms key val)
    (while index
      (setq key (pop index) val (pop index))
      (pcase key
        ((or :description :pre :post))
        (:parents
         (setq syms
               (nconc syms (mapcan #'gptel--preset-syms (ensure-list val)))))
        (:system (push 'gptel-system-prompt syms))
        (_ (if-let* ((var (or (intern-soft
                               (concat "gptel-" (substring (symbol-name key) 1)))
                              (intern-soft
                               (concat "gptel--" (substring (symbol-name key) 1))))))
               (push var syms)
             (display-warning
              '(gptel presets)
              (format "gptel preset \"%s\": setting for %s not found, ignoring."
                      (car preset) key))))))
    (cl-delete-duplicates syms)))

;; This is identical to `cl-progv', only we let-bind symbols SYM from the preset
;; to their current values instead of evaluating the values explicitly. (#1005)
(defmacro gptel-with-preset (name &rest body)
  "Run BODY with gptel preset NAME applied.

This macro can be used to create `gptel-request' command with settings
from a gptel preset applied.

NAME is the name of a preset, or a spec (plist) of the form
 (:KEY1 VAL1 :KEY2 VAL2 ...).  It must be quoted."
  (declare (indent 1))
  (let ((syms (make-symbol "syms"))
        (binds (make-symbol "binds"))
        (bodyfun (make-symbol "body")))
    ;; Let-bind symbols that we want to modify with the presets.  Also include
    ;; `gptel--preset' in this list as we don't want to change its value outside
    ;; of this macro's scope.
    `(let* ((,syms (cons 'gptel--preset (gptel--preset-syms ,name)))
            (,bodyfun (lambda () (gptel--apply-preset ,name) ,@body))
            (,binds nil))
       (while ,syms (push (list (car ,syms) (pop ,syms)) ,binds))
       (eval (list 'let (nreverse ,binds) (list 'funcall (list 'quote ,bodyfun)))))))

(defun gptel--preset-mismatch-value (preset-spec key val)
  "Determine if the value of KEY in PRESET-SPEC matches VAL.

This is an imperfect check for whether the value corresponding to KEY (a
keyword) in PRESET-SPEC (a plist) matches VAL.  This is required
primarily to identify which gptel variable values have changed since
PRESET-SPEC was applied, which is relevant when writing gptel metadata
to a chat file.

See also `gptel--preset-mismatch-p'."
  ;; In all cases, assume a mismatch if the preset's value for KEY is a
  ;; modify-list spec, such as (:append ...)
  ;; Mismatches may not even be well-defined/determinable in these cases.
  (or (not preset-spec)
      (pcase key
        ;; special cases
        ((or :system :system-message)
         (let ((system (plist-get preset-spec :system)))
           (or (and (stringp system) (not (equal system val)))
               (functionp system)
               (and (consp system) (keywordp (car system)))
               (and (consp system)
                    (not (equal (car-safe (gptel--parse-directive system))
                                val))))))
        (:backend
         (let ((backend (plist-get preset-spec :backend)))
           (or (and (consp backend) (keywordp (car-safe backend)))
               (not (equal (or (and (gptel-backend-p val) (gptel-backend-name val))
                               val)
                           (or (and (gptel-backend-p backend) (gptel-backend-name backend))
                               backend))))))
        ;; FIXME: We're assuming that val is a list of tool names, not tools
        (:tools
         (and-let* ((preset-tools (plist-get preset-spec :tools)))
           (or (keywordp (car-safe preset-tools))
               (cl-loop
                for tool in preset-tools
                for tool-name =
                (or (and (stringp tool) tool)
                    (ignore-errors (gptel-tool-name
                                    (gptel-get-tool tool))))
                if (not (member tool-name uniq-tool-names))
                collect tool-name into uniq-tool-names
                finally return
                (not (equal (sort uniq-tool-names #'string-lessp)
                            (sort (copy-sequence (ensure-list val)) #'string-lessp)))))))
        ;; Generic case
        (_ (let ((field-val (plist-get preset-spec key)))
             (or (and (consp field-val) (keywordp (car field-val)))
                 (not (equal field-val val))))))))

;;;; Presets in-buffer UI
(defun gptel--transform-apply-preset (_fsm)
  "Apply a gptel preset to the buffer depending on the prompt.

If the last user prompt includes @foo, the preset foo is applied.
Before applying the preset, \"@foo\" is removed from the prompt and
point is placed at its position."
  (when gptel--known-presets
    (text-property-search-backward 'gptel nil t)
    (while (re-search-forward "@\\([^[:space:]]+\\)\\_>" nil t)
      ;; The following convoluted check is because re-search is much faster if
      ;; the search pattern begins with a non-whitespace char.
      (when (or (= (match-beginning 0) (point-min))
                (memq (char-syntax (char-before (match-beginning 0))) '(32 62)))
        (when-let* ((name (match-string 1))
                    (preset (or (gptel-get-preset (intern-soft name))
                                (gptel-get-preset name))))
          (delete-region (match-beginning 0) (match-end 0))
          ;; Point must be after @foo when the preset is applied to allow for
          ;; more advanced transformations.
          (gptel--apply-preset preset
                               (lambda (sym val)
                                 (set (make-local-variable sym) val))))))))

;; ;; Alternative approach with string search
;; (search-forward "@" nil t)
;; (if (and (memq (char-syntax (char-before (1- (point)))) '(32 62))
;;          (looking-at "\\([^[:blank:]]+?\\)[[:punct:]]?\\s-+"))
;;     do-stuff)

(defun gptel--fontify-preset-keyword (end)
  "Font-lock function for preset indicators in chat buffers.

Return preset fontification info for text up to END."
  (and (re-search-forward "@\\([^[:space:]]+\\)\\_>" end t)
       (or (= (match-beginning 0) (point-min))
           (memq (char-syntax (char-before (match-beginning 0))) '(32 62)))
       (not (plist-get (text-properties-at (match-beginning 1)) 'gptel))))

(defun gptel-preset-capf ()
  "Completion at point for gptel presets in `gptel-mode'.

Add this to `completion-at-point-functions'."
  (and gptel--known-presets
       (save-excursion
         (let ((num (- (skip-syntax-backward "w_"))))
           (when (eql (char-before) ?@)
             (list (point) (+ (point) num)
                   gptel--known-presets
                   :exclusive 'no
                   :annotation-function
                   #'(lambda (c) (thread-first
                              (intern-soft c)
                              (assq gptel--known-presets) (cdr)
                              (plist-get :description)))))))))

(defun gptel--prettify-preset ()
  "Get visual and completion help with presets in gptel buffers.

Intended to be added to `gptel-mode-hook'."
  (let ((keyword '((gptel--fontify-preset-keyword
                    ;; subexp 0 here is not required, we retain it to make it
                    ;; easy to swtich to more complex patterns in the future
                    0 (when-let* ((comps (all-completions (match-string 1)
                                          gptel--known-presets))
                                  ((member (match-string 1) comps)))
                       '(:box -1 :inherit secondary-selection))
                    prepend))))
    (cond
     (gptel-mode
      (font-lock-add-keywords nil keyword t)
      (add-hook 'completion-at-point-functions #'gptel-preset-capf nil t))
     (t (font-lock-remove-keywords nil keyword)
        (remove-hook 'completion-at-point-functions #'gptel-preset-capf t)))))


;;; Response tweaking commands

(defun gptel--attach-response-history (history &optional buf)
  "Attach HISTORY to the next gptel response in buffer BUF.

HISTORY is a list of strings typically containing text replaced
by gptel.  BUF is the current buffer if not specified.

This is used to maintain variants of prompts or responses to diff
against if required."
  (with-current-buffer (or buf (current-buffer))
    (letrec ((gptel--attach-after
              (lambda (b e)
                (when (and b e)
                  (add-text-properties
                   b e `(gptel-history
                         ,(append (ensure-list history)
                           (get-char-property (1- e) 'gptel-history))
                         front-sticky (gptel gptel-history))))
                (remove-hook 'gptel-post-response-functions
                             gptel--attach-after 'local))))
      (add-hook 'gptel-post-response-functions gptel--attach-after
                nil 'local))))

(defun gptel--ediff (&optional arg bounds-func)
  "Ediff response at point against previous gptel responses.

If prefix ARG is non-nil, select the previous response to ediff
against interactively.

If specified, use BOUNDS-FUNC to compute the bounds of the
response at point.  This can be used to include additional
context for the ediff session."
  (interactive "P")
  (when (gptel--at-response-history-p)
    (pcase-let* ((`(,beg . ,end) (funcall (or bounds-func #'gptel--get-response-bounds)))
                 (prev-response
                  (if arg
                      (completing-read "Choose response variant to diff against: "
                                       (get-char-property (point) 'gptel-history)
                                       nil t)
                    (car-safe (get-char-property (point) 'gptel-history))))
                 (buffer-mode major-mode)
                 (bufname (buffer-name))
                 (`(,new-buf ,new-beg ,new-end)
                  (with-current-buffer
                      (get-buffer-create (concat bufname "-PREVIOUS-*"))
                    (let ((inhibit-read-only t))
                      (erase-buffer)
                      (delay-mode-hooks (funcall buffer-mode))
                      (visual-line-mode)
                      (insert prev-response)
                      (goto-char (point-min))
                      (list (current-buffer) (point-min) (point-max))))))
      (unless prev-response (user-error "gptel response is additive: no changes to ediff"))
      (require 'ediff)
      (letrec ((cwc (current-window-configuration))
               (gptel--ediff-restore
                (lambda ()
                  (when (window-configuration-p cwc)
                    (set-window-configuration cwc))
                  (kill-buffer (get-buffer (concat bufname "-PREVIOUS-*")))
                  (kill-buffer (get-buffer (concat bufname "-CURRENT-*")))
                  (remove-hook 'ediff-quit-hook gptel--ediff-restore))))
        (add-hook 'ediff-quit-hook gptel--ediff-restore)
        (apply
         #'ediff-regions-internal
         (get-buffer (ediff-make-cloned-buffer (current-buffer) "-CURRENT-*"))
         beg end new-buf new-beg new-end
         nil
         (list 'ediff-regions-wordwise 'word-wise nil)
         ;; (if (transient-arg-value "-w" args)
         ;;     (list 'ediff-regions-wordwise 'word-wise nil)
         ;;   (list 'ediff-regions-linewise nil nil))
         )))))

(defun gptel--mark-response ()
  "Mark gptel response at point, if any."
  (interactive)
  (unless (gptel--in-response-p) (user-error "No gptel response at point"))
  (pcase-let ((`(,beg . ,end) (gptel--get-response-bounds)))
    (goto-char beg) (push-mark) (goto-char end) (activate-mark)))

(defun gptel--previous-variant (&optional arg)
  "Switch to ARG previous gptel-response at this point, if it exists."
  (interactive "p")
  (pcase-let* ((`(,beg . ,end) (gptel--get-response-bounds))
               (history (get-char-property (point) 'gptel-history))
               (alt-response (car-safe history))
               (offset))
    (unless (and history alt-response)
      (user-error "No variant responses available"))
    (if (> arg 0)
        (setq history (append (cdr history)
                              (list (buffer-substring-no-properties beg end))))
      (setq
       alt-response (car (last history))
       history (cons (buffer-substring-no-properties beg end)
                     (nbutlast history))))
    (add-text-properties
             0 (length alt-response)
             `(gptel response gptel-history ,history)
             alt-response)
    (setq offset (min (- (point) beg) (1- (length alt-response))))
    (delete-region beg end)
    (insert alt-response)
    (goto-char (+ beg offset))
    (pulse-momentary-highlight-region beg (+ beg (length alt-response)))))

(defun gptel--next-variant (&optional arg)
  "Switch to ARG next gptel-response at this point, if it exists."
  (interactive "p")
  (gptel--previous-variant (- arg)))

(provide 'gptel)
;;; gptel.el ends here

;; Local Variables:
;; bug-reference-url-format: "https://github.com/karthink/gptel/issues/%s"
;; End:
