;;; gptel-request.el --- LLM request library for gptel         -*- lexical-binding: t; -*-

;; Copyright (C) 2023-2026  Karthik Chikmagalur

;; Author: Karthik Chikmagalur;; <karthikchikmagalur@gmail.com>
;; Keywords: convenience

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

;;; Commentary:

;; LLM querying library used by gptel.  This file provides the basic data
;; structures (models, backends) and prompt construction functions used by
;; gptel, along with the `gptel-request' API.
;;
;; This is everything required to use `gptel-request' to write custom commands,
;; UIs or packages that use gptel to implement custom workflows.  To use gptel's
;; LLM querying API, you can
;;
;; (require 'gptel-request)
;;
;; and make calls to `gptel-request'.
;;
;; Note that this file does not provide any of the UI components used by gptel
;; (chat buffers, tool use prompts, transient menus), nor does it provide the
;; default response callbacks used by `gptel-request'.  You will need to provide
;; your own callback to `gptel-request' to act on the LLM response, or require
;; the larger `gptel' feature.

;;; Code:

(eval-when-compile (require 'subr-x))
(require 'compat nil t)
(require 'cl-lib)
(require 'url)
(require 'text-property-search)
(require 'cl-generic)
(require 'map)
(require 'mailcap)                    ;FIXME Avoid this somehow

(declare-function json-read "json" ())
(defvar json-object-type)
(defvar inhibit-interaction)          ;Emacs 27+
(defvar y-or-n-p-use-read-key)        ;Emacs 27+
(defvar read-char-choice-use-read-key) ;Emacs 27+

(declare-function gptel--stream-convert-markdown->org "gptel-org")
(declare-function gptel--convert-markdown->org "gptel-org")
(declare-function gptel-org--create-prompt-buffer "gptel-org")
(declare-function gptel-context--wrap "gptel-context")
(declare-function gptel--transform-apply-preset "gptel")
(declare-function gptel--insert-response "gptel")
(declare-function gptel-curl--stream-insert-response "gptel")
(declare-function gptel--insert-tool-blocks "gptel")
(declare-function gptel--stop-tool-blocks "gptel")
(declare-function gptel--close-tool-blocks "gptel")
(declare-function gptel--tool-block-finish-header "gptel")
(declare-function gptel-make-openai "gptel-openai")


;;; User options
(defgroup gptel nil
  "Interact with LLMs from anywhere in Emacs."
  :group 'hypermedia)

(defcustom gptel-proxy ""
  "Path to a proxy to use for gptel interactions.
Passed to curl via --proxy arg, for example \"proxy.yourorg.com:80\"
Leave it empty if you don't use a proxy."
  :type 'string)

(defcustom gptel-api-key #'gptel-api-key-from-auth-source
  "An API key (string) for the default LLM backend.

OpenAI by default.

Can also be a function of no arguments that returns an API
key (more secure) for the active backend."
  :type '(choice
          (string :tag "API key")
          (function :tag "Function that returns the API key")))

(defcustom gptel-stream t
  "Stream responses from the LLM as they are received.

This option is ignored unless
- the LLM backend supports streaming, and
- Curl is in use (see `gptel-use-curl')

When set to nil, Emacs waits for the full response and inserts it
all at once.  This wait is asynchronous.

\='tis a bit silly."
  :type 'boolean)

(defcustom gptel-use-curl (and (executable-find "curl") t)
  "Whether gptel should prefer Curl when available.

Can be set to t, nil, or a string path to the curl executable."
  :type '(choice
          (const :tag "Do not use Curl" nil)
          (const :tag "Use Curl" t)
          (string :tag "Specify path to the Curl executable")))

(defcustom gptel-request-timeout nil
  "Number of seconds to wait for a response before giving up.

This is a limit on the entire request, including the time spent
running tool calls and waiting for the user to confirm them, not just
the time spent waiting for the network.

If nil (the default), gptel waits indefinitely for a response.  Set
this to a number to abort requests that no longer make progress: the
request is aborted as with `gptel-abort', with an error explaining the
timeout."
  :group 'gptel
  :type '(choice
          (const :tag "Wait indefinitely" nil)
          (integer :tag "Timeout in seconds")))

(defcustom gptel-org-convert-response t
  "Whether gptel should convert Markdown responses to Org markup.

This only affects requests originating from Org mode buffers."
  :type 'boolean)

(defcustom gptel-curl-file-size-threshold
  (if (memq system-type '(windows-nt ms-dos)) #x6ffe 130000)
  "Size threshold for using file input with Curl.

Specifies the size threshold for when to use a temporary file to pass
data to Curl in gptel queries.  If the size of the data to be sent in
bytes exceeds this threshold, the data is written to a temporary file
and passed to Curl using the `--data-binary' option with a file
reference.  Otherwise, the data is passed directly as a command-line
argument.

The default of #x8000 on Windows comes from Microsoft's documentation."
  :type 'natnum)

(make-obsolete-variable
 'gptel-curl-file-size-threshold
 "gptel now sends request contents via stdin, no longer subject to command-line
argument limits. `gptel-curl-file-size-threshold' and the related temporary-file
mechanism are no longer needed."
 "0.9.9.6")

(define-obsolete-variable-alias 'gptel-prompt-filter-hook
  'gptel-prompt-transform-functions "0.9.9")

(defcustom gptel-prompt-transform-functions
  '(gptel--transform-apply-preset gptel--transform-add-context)
  "Handlers to augment or transform a query before sending it.

This hook is called in a temporary buffer containing the text to
be sent, with the cursor at the end of the prompt.  You can use
it to modify the buffer or buffer-local variables as required.

Since these functions modify the prompt construction buffer, the order
in which they run is significant!  In particular, you may want to add
your function before (the default) or after
`gptel--transform-add-context', which adds gptel's context (other
buffers, files etc) to this buffer.

Example: A typical use case might be to search for occurrences of $(cmd)
and replace it with the output of the shell command cmd, making it easy
to send the output of shell commands to the LLM.

Transform functions can be synchronous or asynchronous.

Synchronous hook functions must accept zero or one argument: the state
 machine (see `gptel-fsm') for the current request.

Asynchronous hook functions must accept two arguments: a callback to
call after the transformation is complete, and the state machine for the
current request.

Note that while this set of handlers can certainly be set with a global
value to be applied to all queries in all buffers, it meant to be set
locally for a specific buffer, or chat topic, or only the context of a
certain task."
  :type 'hook)

(defcustom gptel-post-request-hook nil
  "Hook run after sending a gptel request.

This runs (possibly) before any response is received."
  :type 'hook)

;; TODO(v1.0): Remove this.
(defvar gptel-response-filter-functions nil)
(make-obsolete-variable
 'gptel-response-filter-functions
 "Response filtering is no longer supported in gptel.  To toggle
markdown to Org conversion, see `gptel-org-convert-response'.  To
filter LLM response text, either use `gptel-request' with a
custom callback, or use `gptel-post-response-functions'."
 "0.9.7")

;; TODO: Handle `prog-mode' using the `comment-start' variable
(defcustom gptel-prompt-prefix-alist
  '((markdown-mode . "### ")
    (org-mode . "*** ")
    (text-mode . "### "))
  "String used as a prefix to the query being sent to the LLM.

This is meant for the user to distinguish between queries and
responses, and is removed from the query before it is sent.

This is an alist mapping major modes to the prefix strings.  This
is only inserted in dedicated gptel buffers."
  :type '(alist :key-type symbol :value-type string))

(defcustom gptel-response-prefix-alist
  '((markdown-mode . "")
    (org-mode . "")
    (text-mode . ""))
  "String inserted before the response from the LLM.

This is meant for the user to distinguish between queries and
responses.

This is an alist mapping major modes to the reply prefix strings.  This
is only inserted in dedicated gptel buffers before the AI's response."
  :type '(alist :key-type symbol :value-type string))

(defcustom gptel-response-separator "\n\n"
  "String inserted before responses.

Also inserted before and after non-consecutive tool calls."
  :type 'string)

(defcustom gptel-protect-response t
  "Whether to make a response read-only while it is streaming.

When non-nil, the text of a response is given the `read-only' text
property as it streams in, so that a stray keystroke cannot land in
the middle of it.  The property is removed when the response is
complete: the transcript is the user's to edit afterwards, and
`gptel-rewrite', `gptel--previous-variant' and prompt compaction all
edit it.

The response is not the whole buffer.  The separator and the prompt
prefix that follow it, and everything below them, stay editable --
that is where the next prompt is typed -- because insertion at the end
of the response is not restricted.  Text the user types does not
inherit the property either.

Tools and reasoning blocks are not affected: they are written by gptel
into a response that is its own, and gptel writes through the lock.
A response that arrives in place, replacing text the user selected, is
not locked at all.

See also `gptel-suppress-response-undo'."
  :type 'boolean
  :group 'gptel)

(defcustom gptel-suppress-response-undo t
  "Whether to keep streamed response text out of the undo history.

When non-nil, the response is inserted with undo recording off, so
that a response is not an undo step.  Undoing the LLM's output one
chunk at a time has no use, and it makes `undo' stop at the response
instead of at the user's own last edit, which is the edit they meant
to undo.

The user's own edits stay undoable: recording is turned off around
each insertion of response text only, and it is back on by the time
the command loop runs again.  The buffer is still marked modified, so
`gptel-autosave' and the save prompt behave as before.

An error while the response streams cannot leave undo disabled: the
suppression is a dynamic binding, so it is undone with the
insertion that was interrupted.

A response inserted in place, replacing a region the user selected,
is left in the undo history: the text it replaced has to stay
reachable.

See also `gptel-protect-response'."
  :type 'boolean
  :group 'gptel)

;; Model and interaction parameters
(defcustom gptel-directives
  '((default     . "You are a large language model living in Emacs and a helpful assistant. Respond concisely.")
    (programming . "You are a large language model and a careful programmer. Provide code and only code as output without any additional text, prompt or note.")
    (writing     . "You are a large language model and a writing assistant. Respond concisely.")
    (chat        . "You are a large language model and a conversation partner. Respond concisely."))
  "System prompts or directives for the LLM.

Each entry in this alist maps a symbol naming the prompt/directive to
the directive itself.  By default, gptel uses the directive with the key
\\+`default'.

To set the system prompt for a chat session from this list
interactively, call `gptel-send' with a prefix argument, or call
`gptel-menu'.

A \"directive\" is typically the system prompt (also called system
message or system instruction) sent at the beginning of each request to
the LLM.  It is used to set general instructions, expectations and the
overall tone.

A directive in `gptel-directives' can be a string (included as-is), a
list of strings (system prompt + conversation template) or a function
returning a string or list of strings.  See `gptel-system-prompt' for
details."
  :safe #'always
  :type '(alist :key-type symbol :value-type string))

(define-obsolete-variable-alias 'gptel--system-message 'gptel-system-prompt
  "0.9.9.6")
(put 'gptel--system-message 'safe-local-variable
     #'(lambda (v) (or (string-or-null-p v)
                  (and (listp v)
                       (cl-every #'string-or-null-p v)))))

(defcustom gptel-system-prompt
  (or (alist-get 'default gptel-directives)
      "You are a large language model living in Emacs and a helpful assistant. Respond concisely.")
  "System prompt used by gptel.

A system prompt is used to provide the LLM with general instructions,
set expectations, or establish an overall tone.  It is also commonly
referred to as the \"system message\" or \"directive\".

This is typically a string, but can be specified more generally as well.
It can be

- A string, included with gptel requests as-is.

- nil, to not include any system prompt.

- A list of strings, whose first (possibly nil) element is interpreted
  as the system prompt, and the remaining elements as (possibly nil)
  alternating user prompts and LLM responses.  This can be used to
  template the initial part of a conversation.

- A function of no arguments that returns a string or a list of strings,
  interpreted as the above.  When sending a request, this will be used
  to dynamically generate a system message and/or conversation template
  based on the current context.  See the definition of
  `gptel--rewrite-directive-default' for an example.

If you alternate between a few different system prompts, you can save
them all in `gptel-directives' and pick between them in `gptel-menu'.
This way system prompts can be set globally, per-buffer or for the next
request only.

The system prompt is typically one part of the configuration required
for custom LLM tasks.  You can include system prompts along with other
settings in gptel presets (see `gptel-make-preset') with the :system
key.

By default this system prompt is used when using gptel programmatically
with `gptel-request'.  It can be overridden by supplying an explicit
`:system' argument to this function."
  :group 'gptel
  :type '(choice (string :tag "Prompt string")
                 (const :tag "No system prompt" nil)
                 (repeat :tag "Conversation template" string)
                 (function :tag "Dynamic prompt (function)"))
  :safe #'(lambda (v) (or (string-or-null-p v)
                     (and (listp v)
                          (cl-every #'string-or-null-p v)))))

(defcustom gptel-max-tokens nil
  "Max tokens per response.

This is roughly the number of words in the response.  100-300 is a
reasonable range for short answers, 400 or more for longer
responses.

To set the target token count for a chat session interactively
call `gptel-send' with a prefix argument."
  :safe #'always
  :type '(choice (natnum :tag "Specify Token count")
                 (const :tag "Default" nil)))

(defcustom gptel-temperature nil
  "\"Temperature\" of the LLM response.

This is a number between 0.0 and 2.0 that controls the randomness of the
response, with 2.0 being the most random.  It can also be nil for the
LLM API's default value.

To set the temperature for a chat session interactively call
`gptel-send' with a prefix argument."
  :safe (lambda (v) (or (null v) (numberp v)))
  :type '(choice (number :tag "Temperature value")
                 (const :tag "Use default" nil)))

(defcustom gptel-cache nil
  "Whether the LLM should cache request content.

Some LLM backends can cache content sent to it by gptel, so that
only the newly included part of the text needs to be processed on
subsequent conversation turns.  This results in faster and
significantly cheaper processing.

NOTE: Manual or client-configurable caching is currently
supported only by the Anthropic API and thus the
`gptel-anthropic' backend.  This variable has no effect on the
behavior of other backends.

This variable controls which parts of the query will be cached,
and can be the symbols t or nil to cache everything or nothing
respectively.  It can also be a list of symbols:

- message: Cache conversation messages
- system: Cache the system message
- tool: Cache tool definitions

Examples:

Setting it to (message system) will cache the system message and
the conversation text.

Setting it to (message system tool) will cache everything and is
the same as t."
  :type '(choice
          (const :tag "Cache everything" t)
          (const :tag "Do not cache" nil)
          (repeat symbol))
  :group 'gptel)

(defvar gptel--known-backends nil
  "Alist of LLM backends known to gptel.

This is an alist mapping user-provided names to backend structs,
see `gptel-backend'.

You can have more than one backend pointing to the same resource
with differing settings.")

(defvar gptel--openai nil)
(make-obsolete-variable 'gptel--openai "No longer used" "v0.9.9.5")

(defcustom gptel-backend nil
  "LLM backend to use.

This is the default \"backend\" used by gptel, an object specifying
connection, authentication and model information required to send LLM
requests.

There are two ways to set `gptel-backend':

1. with `setopt' or the Customize interface,
2. and via constructors (such as `gptel-make-openai') in Elisp code.

When using `setopt' or the customize interface, a backend may be
specified in a list such as

  (BACKEND-TYPE NAME . PLIST)

where:

BACKEND-TYPE is one of `gptel-openai' (all OpenAI-compatible
services), `gptel-anthropic', `gptel-gemini', `gptel-ollama',
`gptel-kagi', `gptel--gh' (GitHub Copilot), `gptel-bedrock' (AWS
Bedrock), `gptel-perplexity', `gptel-deepseek' or `gptel-privategpt'.

NAME is a string, any backend name of your choosing.

PLIST is an optional plist specifying connection and authentication
information, with keys

:protocol       - \"http\" or \"https\"
:host           - Host, such as \"api.openai.com\" or \"localhost:1616\"
:endpoint       - connection endpoint, such as \"/v1/chat/completions\"
:header         - HTTP header to inclue with the request, a string
                  or function
:key            - API key, if required for authentication
                  String, symbol or function, see `gptel-api-key'
:models         - List of supported models (symbols, see
                  `gptel--openai-models' for an example)
:stream         - Whether to stream responses, boolean
:request-params - Additional parameters to send with backend queries, as
                  a plist.  This plist is converted to JSON when sending.
                  This is meant for request parameters that gptel does not
                  provide user options for.
:curl-args      - list of strings representing additional Curl arguments (if
                  `gptel-use-curl' is set)

When using the OpenAI, Anthropic, Gemini, Kagi, Github Copilot,
Perplexity or Deepseek backends, all plist keys are optional.  For other
services, specifying some fields may be required.  Examples:

  (setopt gptel-backend \\='(gptel-openai \"OpenAI\"
                          :key gptel-api-key-from-auth-source
                          :stream t))

  (setopt gptel-backend \\='(gptel-anthropic \"Claude\" :key \"sk-...\"))

  (setopt gptel-backend \\='(gptel-ollama \"Ollama\"
                          :host \"localhost:11434\"
                          :models (qwen3:4b llama3.1:8b)
                          :stream t))

This list of keys is non-exhaustive.  Some backends (such as
`gptel-bedrock') recognize or require additional keys.  To see what
other keys are available, check the corresponding constructor (such as
`gptel-make-bedrock').

When not using `setopt', backends for LLM providers (local or remote)
may be constructed and registered using one of the available backend
constructor functions:

- `gptel-make-openai'
- `gptel-make-anthropic'
- `gptel-make-gemini'
- `gptel-make-ollama'
- `gptel-make-azure'
- `gptel-make-gpt4all'
- `gptel-make-kagi'
- `gptel-make-privategpt'
- `gptel-make-perplexity'
- `gptel-make-deepseek'
- `gptel-make-xai'
- `gptel-make-gh-copilot'
- `gptel-make-bedrock'

In addition, `gptel-backend' can be assigned to them.  Examples:

  (setq gptel-backend (gptel-make-openai \"llamacpp\"
                        :host \"localhost:8080\"
                        :protocol \"http\"
                        :models \\='(gpt-oss-120b glm-4.7-flash)))

  (setq gptel-backend (gptel-make-gemini \"Gemini\"
                        :key gptel-api-key :stream t))

  (setq gptel-backend (gptel-make-anthropic \"Claude-think\"
                        :key gptel-api-key
                        :request-params
                        \\='(:thinking (:type \"enabled\" :budget_tokens 1024)
                          :max_tokens 2048)))

See their documentation for more information and the package README for
examples.  Once registered, backends may be retrieved using
`gptel-get-backend' or switched to interactively from gptel's menu (see
`gptel-menu')."
  :safe #'always
  :type
  (let ((types '( choice :tag "Type"
                  (const :tag "OpenAI compatible" gptel-openai)
                  (const gptel-anthropic)
                  (const gptel-gemini)
                  (const gptel-ollama)
                  (const gptel-kagi)
                  (const :tag "GitHub Copilot" gptel-gh)
                  (const gptel-bedrock)
                  (const gptel-perplexity)
                  (const gptel-deepseek)
                  (const gptel-privategpt))))
    `(choice
      (restricted-sexp :match-alternatives (gptel-backend-p 'nil)
                       :tag "No backend")
      (cons :tag "(BACKEND-TYPE NAME . PLIST)" ;accommodate (gptel-openai "chatgpt" . plist)
            ,types (cons string
                         (plist :value-type (choice string symbol function
                                                    (repeat symbol)))))
      (cons :tag "(BACKEND-TYPE . PLIST)" ;accommodate (gptel-openai :name "chatgpt" . plist)
            ,types (plist :value-type (choice string symbol function
                                              (repeat symbol))))))
  :get
  (lambda (sym)
    (when-let* ((backend (default-toplevel-value sym))
                (type (type-of backend))
                (plist (list :protocol (gptel-backend-protocol backend)
                             :host (gptel-backend-host backend)
                             :endpoint (gptel-backend-endpoint backend)
                             :header (gptel-backend-header backend)
                             :key (gptel-backend-key backend)
                             :models (gptel-backend-models backend)
                             :stream (gptel-backend-stream backend)
                             :curl-args (gptel-backend-curl-args backend)
                             :request-params (gptel-backend-request-params backend))))
      (apply #'list type (gptel-backend-name backend)
             (cl-loop for (k v) on plist by #'cddr
                      if (and (readablep v) (not (null v)))
                      collect k and collect v))))
  :set
  (lambda (sym val)
    (cond
     ((null val) (set-default-toplevel-value sym val))
     ((listp val)
      (let* ((name (if (stringp (cadr val)) ;explicit and implicit :name specification
                       (cadr val) (plist-get (cdr val) :name)))
             (args (if name (cddr val) (cdr val)))
             type)
        (cl-remf args :name)
        (if (memq (car val) '(gptel-gh gptel--gh))
            (setq type 'gptel-gh-copilot)
          (setq type (car val)))
        (set-default-toplevel-value
         sym (apply (intern (concat "gptel-make-"
                                    (substring (symbol-name type) 6)))
                    name args))))
     ((gptel-backend-p val) (set-default-toplevel-value sym val)))))

(defcustom gptel-model nil
  (concat
   "Model for gptel queries.

The name of the model, as a symbol.  This is the name as expected
by the LLM provider's API.

To set the model for a chat session interactively call
`gptel-send' with a prefix argument.")
  :safe #'always
  :type `(choice
	  (symbol :tag "Specify model name")
	  ,@(cl-loop
             for (_name . backend) in gptel--known-backends
             append (mapcar
                     (lambda (model) (list 'const :tag (symbol-name model)
			              model))
                     (gptel-backend-models backend)))))

(defvar gptel-expert-commands nil
  "Whether experimental gptel options should be enabled.

This opens up advanced options in `gptel-menu'.")

(defvar gptel--num-messages-to-send nil)
(put 'gptel--num-messages-to-send 'safe-local-variable #'integer-or-null-p)

(defcustom gptel-log-level nil
  "Logging level for gptel.

This is one of nil or the symbols info and debug:

nil: Don't log responses
info: Log request and response bodies
debug: Log request/response bodies, headers and all other
       connection settings.

When non-nil, information is logged to `gptel--log-buffer-name',
which see."
  :type '(choice
          (const :tag "No logging" nil)
          (const :tag "Limited" info)
          (const :tag "Full" debug)))

(defcustom gptel-track-response t
  "Distinguish between user messages and LLM responses.

When creating a prompt to send to the LLM, gptel distinguishes
between text entered by the user and past LLM responses.  This
distinction is necessary for back-and-forth conversation with an
LLM.

In regular Emacs buffers you can turn this behavior off by
setting `gptel-track-response' to nil.  All text, including
past LLM responses, is then treated as user input when sending
queries.

This variable has no effect in dedicated chat buffers (buffers
with `gptel-mode' enabled), where user prompts and responses are
always handled separately."
  :type 'boolean)

(defcustom gptel-track-media nil
  "Whether links to supported media types should be followed.

When this is non-nil, gptel will send text, images or other media from
links in Org and Markdown buffers to the LLM.

Sending images or other binary media from links requires the
active `gptel-model' to support it.  See `gptel-make-openai',
`gptel-make-anthropic', `gptel-make-ollama' or `gptel-make-gemini' for
details on how to specify media support for models.

To include media (including binary formats like images) more generally,
you can also use `gptel-add' or `gptel-add-file' instead."
  :type 'boolean)

(defcustom gptel-use-context 'system
  "Where in the request to inject gptel's additional context.

gptel always includes the active region or the buffer up to the
cursor in the request to the LLM.  Additionally, you can add
other buffers or their regions to the context with
`gptel-add-context', or from gptel's menu.  This data will be
sent with every request.

This option controls whether and where this additional context is
included in the request.

Currently supported options are:

    nil     - Do not use the context.
    system  - Include the context with the system message.
    user    - Include the context with the user prompt."
  :group 'gptel
  :type '(choice
          (const :tag "Don't include context" nil)
          (const :tag "With system message" system)
          (const :tag "With user prompt" user)))

(defcustom gptel-include-reasoning 'ignore
  "How to handle LLM reasoning or \"thinking\" text blocks.

Some LLMs include in their response a \"thinking\" section.  This
text improves the quality of the LLM's final output, but may not
be interesting to you by itself.

Supported options are the symbols

    ignore  - Include in the response but ignore on subsequent
              conversation turns (default)
    t       - Include in the response
    nil     - Do not include

It can also be a string naming a buffer, in which case the
reasoning text will be inserted at the end of that buffer."
  :group 'gptel
  :type '(choice
          (const :tag "Include with response" t)
          (const :tag "Don't include" nil)
          (const :tag "Include but ignore" ignore)
          (string :tag "Include in buffer")))

(define-obsolete-variable-alias 'gptel-context--alist 'gptel-context
  "0.9.9.3")

(defcustom gptel-context nil
  "List of gptel's context sources.

The items in this list (file names or buffers) are included with gptel
queries as additional context.

Each entry can be a file path (string) or a buffer (object, not buffer
name):

 \\='(\"~/path/to/file1\"
   \"./file2\"
   #<buffer *scratch*>
   ...)

The above covers the most common cases.  You can also specify context
sources in a more targeted way, with entries of the form

  (<buffer> . spec)
  (\"/path/to/file\" . spec)

where spec is a plist declaring specific parts of the buffer/file to
include instead of the entire text.

For buffers, you can specify regions to include using buffer spans and
line number ranges as conses, and overlays as a list:

  (<buffer> :bounds ((start1 . end1) (start2 . end2) ...)
            :lines  ((from1 . to1) (from2 . end2) ...)
            :overlays (ov1 ov2 ...))

For files, spec can include buffer spans and line number ranges, as well as
the MIME type of the file:

  (\"/path/to/file\" :bounds ((start1 . end1) (start2 . end2) ...)
                   :lines  ((from1 . to1) (from2 . end2) ...)
                   :mime \"image/png\")

gptel tries to guess file MIME types, but is not always successful, so
it is recommended to provide it with non-text files.

Usage of context commands (such as `gptel-add' and `gptel-add-file')
will modify this variable.  You can also set this variable
buffer-locally, or let-bind it around calls to gptel queries, or via
gptel presets with the :context key."
  :type '(repeat string))

(defcustom gptel-markdown-validate-link #'always
  "Validate links to be sent as context with gptel queries.

When `gptel-track-media' is enabled, this option determines if a
supported link will be followed and its source included with gptel
queries from Markdown buffers.  Currently only links to files are
supported (along with web URLs if the model supports them).

It should be a function that accepts a Markdown link and return non-nil
if the link should be followed.  See `markdown-link-at-pos' for the
structure of a Markdown link object.

By default, all links are considered valid.

Set this to `gptel--link-standalone-p' to only follow links placed on a
line by themselves, separated from surrounding text."
  :type '(choice
          (const :tag "All links" always)
          (const :tag "Standalone links" gptel--link-standalone-p)
          (function :tag "Function"))
  :group 'gptel)

(defvar gptel--request-alist nil
  "Alist of active gptel requests.
Each entry has the form (PROCESS . (FSM ABORT-CLOSURE))
If the ABORT-CLOSURE is called, it must abort the PROCESS.")

(defvar gptel--request-params nil
  "Extra parameters sent with each gptel request.

These parameters are combined with model-specific and backend-specific
:request-params before sending a request, which see.  Warning: values
incompatible with the active backend can break gptel.  Do not use this
variable unless you know what you're doing!")

(defconst gptel--ersatz-json-tool "response_json"
  "Name of ersatz tool used to force JSON output.

Some APIs, like Anthropic, use a tool to produce structured JSON output.")

(defcustom gptel-curl-extra-args nil
  "Extra arguments to pass to Curl when sending queries.

This should be a list of strings, each one a Curl command line
argument.  Note that these should not conflict with the options
in `gptel-curl--common-args', which gptel requires for correct
functioning.

If you want to specify extra arguments only when using a specific
gptel backend, use the `:curl-args' slot of the backend instead.
See `gptel-backend'."
  :group 'gptel
  :type '(repeat string))

(defconst gptel-curl--common-args
  (cond
   ((memq system-type '(windows-nt ms-dos))
    '("--disable" "--location" "--silent" "-XPOST"
      "-y7200" "-Y1" "-N" "-D-"))
   ((eq system-type 'darwin)
    '("--disable" "--location" "--silent" "--compressed"
      "-XPOST" "-y7200" "-Y1" "-N" "-D-"))
   (t
    '("--disable" "--location" "--silent" "--compressed"
      "-XPOST" "-y7200" "-Y1" "-N" "-D-")))
  "Arguments always passed to Curl for gptel queries.")

(defvar gptel--link-type-cache nil
  "Cache of checks for binary files.

Each alist entry maps an absolute file path to a cons cell of the
form (t . binaryp), where binaryp is non-nil if the file is
binary-encoded.")

;; The following is derived from:
;;
;; (concat "\\(?:" markdown-regex-link-inline "\\|" markdown-regex-angle-uri "\\)")
;;
;; Since we want this known at compile time, when markdown-mode is not
;; guaranteed to be available, we have to hardcode it.
(defconst gptel-markdown--link-regex
  "\\(?:\\(?1:!\\)?\\(?2:\\[\\)\\(?3:\\^?\\(?:\\\\\\]\\|[^]]\\)*\\|\\)\\(?4:\\]\\)\\(?5:(\\)\\s-*\\(?6:[^)]*?\\)\\(?:\\s-+\\(?7:\"[^\"]*\"\\)\\)?\\s-*\\(?8:)\\)\\|\\(<\\)\\([a-z][a-z0-9.+-]\\{1,31\\}:[^]	\n<>,;()]+\\)\\(>\\)\\)"
  "Link regex for `gptel-mode' in Markdown mode.")

(defvar gptel--mode-description-alist
  '((js2-mode      . "Javascript")
    (sh-mode       . "Shell")
    (enh-ruby-mode . "Ruby")
    (yaml-mode     . "Yaml")
    (yaml-ts-mode  . "Yaml")
    (rustic-mode   . "Rust")
    (tuareg-mode   . "OCaml"))
  "Mapping from unconventionally named major modes to languages.

This is used when generating system prompts for rewriting and
when including context from these major modes.")


;;; Utility functions

;;;; JSON parsing helpers
;; JSON conversion semantics used by gptel
;; empty object "{}" => empty list '() == nil
;; null              => :null
;; false             => :json-false

;; TODO(tool) Except when reading JSON from a string, where null => nil

(defmacro gptel--json-read ()
  "Parse JSON at point in buffer."
  (if (fboundp 'json-parse-buffer)
      `(json-parse-buffer
        :object-type 'plist
        :null-object :null
        :false-object :json-false)
    (require 'json)
    (defvar json-object-type)
    (defvar json-null)
    (declare-function json-read "json" ())
    `(let ((json-object-type 'plist)
           (json-null :null))
       (json-read))))

(defmacro gptel--json-read-string (str)
  "Pasre JSON string STR."
  (if (fboundp 'json-parse-string)
      `(json-parse-string ,str
        :object-type 'plist
        :null-object nil
        :false-object :json-false)
    (require 'json)
    (defvar json-object-type)
    (declare-function json-read-from-string "json" (string))
    `(let ((json-object-type 'plist))
      (json-read-from-string ,str))))

(defmacro gptel--json-encode (object)
  "Serialize OBJECT as JSON."
  (if (fboundp 'json-serialize)
      `(json-serialize ,object
        :null-object :null
        :false-object :json-false)
    (require 'json)
    (defvar json-false)
    (defvar json-null)
    (declare-function json-encode "json" (object))
    `(let ((json-false :json-false)
           (json-null  :null))
      (json-encode ,object))))

(defmacro gptel--maybe-funcall (func-or-sym &rest args)
  "If FUNC-OR-SYM is a function, call it with ARGS.

Otherwise, evaluate it as a variable."
  `(if (functionp ,func-or-sym)
       ;; TODO(v1.0) Remove this condition-case.  This arity check is for
       ;; benefit of users who have personal customizations touching gptel's
       ;; internal API re: backend header and url functions.
       (condition-case nil
           (apply ,func-or-sym (list ,@args))
         (wrong-number-of-arguments
          (message "Displaying warning")
          (display-warning
           'gptel (format "%s calling convention has changed: \
Called with %d arguments but accept %d.  \
Please update them, and see NEWS (0.9.9.5) for details."
                          (if (symbolp ,func-or-sym) (format "Function %s" ,func-or-sym)
                            "gptel-backend-header/gptel-backend-url function")
                          (length ',args) (car (func-arity ,func-or-sym))))
          (funcall ,func-or-sym)))
     ,func-or-sym))

(defun gptel--process-models (models)
  "Convert items in MODELS to symbols with appropriate properties."
  (let ((models-processed))
    (dolist (model models)
      (cl-etypecase model
        (string (push (intern model) models-processed))
        (symbol (push model models-processed))
        (cons
         (cl-destructuring-bind (name . props) model
           (setf (symbol-plist name)
                 ;; MAYBE: Merging existing symbol plists is safer, but makes it
                 ;; difficult to reset a symbol plist, since removing keys from
                 ;; it (as opposed to setting them to nil) is more work.
                 ;;
                 ;; (map-merge 'plist (symbol-plist name) props)
                 props)
           (push name models-processed)))))
    (nreverse models-processed)))

;;;; Backend interface
(defun gptel-get-backend (name)
  "Return gptel backend with NAME.

Throw an error if there is no match."
  (or (alist-get name gptel--known-backends nil nil #'equal)
      (user-error "Backend %s is not known to be defined"
                  name)))

(gv-define-setter gptel-get-backend (val name)
  `(setf (alist-get ,name gptel--known-backends
          nil t #'equal)
    ,val))

(cl-defstruct
    (gptel-backend (:constructor gptel--make-backend)
                   (:copier gptel--copy-backend))
  name host header protocol stream
  endpoint key models url request-params
  curl-args
  (coding-system
   nil :documentation "Can be set to `binary' if the backend expects non UTF-8 output."))

;;;; Misc utilities
(defun gptel-api-key-from-auth-source (&optional host user)
  "Lookup api key in the auth source.
By default, the LLM host for the active backend is used as HOST,
and \"apikey\" as USER."
  (if-let* ((secret
             (plist-get
              (car (auth-source-search
                    :host (or host (gptel-backend-host gptel-backend))
                    :user (or user "apikey")
                    :require '(:secret)))
              :secret)))
      (if (functionp secret)
          (encode-coding-string (funcall secret) 'utf-8)
        secret)
    (user-error "No `gptel-api-key' found in the auth source")))

;; FIXME Should we utf-8 encode the api-key here?
(defun gptel--get-api-key (&optional key)
  "Get api key from KEY, or from `gptel-api-key'."
  (when-let* ((key-sym (or key (gptel-backend-key gptel-backend))))
    (cl-typecase key-sym
      (function (string-trim-right (funcall key-sym) "[\n\r]+"))
      (string (string-trim-right key-sym "[\n\r]+"))
      (symbol (if-let* ((val (symbol-value key-sym)))
                  (gptel--get-api-key val)
                (error "`gptel-api-key' is not valid")))
      (t (error "`gptel-api-key' is not valid")))))

(defsubst gptel--to-number (val)
  "Ensure VAL is a number."
  (cond
   ((numberp val) val)
   ((stringp val) (string-to-number val))
   ((error "%S cannot be converted to a number" val))))

(defsubst gptel--to-string (s)
  "Convert S to a string, if possible."
  (cl-typecase s
    (symbol (symbol-name s))
    (string s)
    (otherwise (prin1-to-string s))))

(defun gptel--sanitize-raw-bytes (s)
  "Return string S if it is UTF-8 encodable, else a sanitized copy.

Tool results may contain raw bytes that are not valid UTF-8 (e.g. from
reading a binary file), which `json-serialize' rejects.  Decode UTF-8
sequences that arrived undecoded, and replace any remaining raw bytes
with the Unicode replacement character."
  (if (not (memq 'eight-bit (find-charset-string s)))
      s
    ;; Flatten S to bytes and decode it, recovering valid UTF-8 sequences.
    (let ((s (decode-coding-string (encode-coding-string s 'utf-8 'nocopy)
                                   'utf-8 'nocopy)))
      ;; Raw bytes are left as codepoints in the #x3FFF80..#x3FFFFF range.
      (if (unencodable-char-position 0 nil 'utf-8 nil s)
          (replace-regexp-in-string "[\x3FFF80-\x3FFFFF]" "\ufffd" s t t)
        s))))

(defsubst gptel--intern (s)
  "Intern S, if possible."
  (cl-etypecase s
    (symbol s)
    (string (intern s))))

(defun gptel--merge-plists (&rest plists)
  "Merge PLISTS, altering the first one.

Later plists in the sequence take precedence over earlier ones."
  (let (;; (rtn (copy-sequence (pop plists)))
        (rtn (pop plists))
        p v ls)
    (while plists
      (setq ls (pop plists))
      (while ls
        (setq p (pop ls) v (pop ls))
        (setq rtn (plist-put rtn p v))))
    rtn))

(defun gptel--info-put! (info prop value)
  "Set PROP to VALUE in the request state plist INFO, in place.

Return VALUE.  This is `plist-put' for a plist whose head the caller
holds and cannot reassign: the request state is passed around by
value, and `plist-put' on a key the plist does not have yet returns a
new head, which the caller would throw away.  Adding the key at the
tail instead modifies the list the caller is holding.

Use this only for keys that may be absent; `plist-put' on a key INFO
already has modifies it in place and is enough."
  (if (plist-member info prop)
      (plist-put info prop value)
    (let ((tail info))
      (while (cdr tail) (setq tail (cdr tail)))
      (setcdr tail (list prop value))))
  value)

;; MAYBE: Can be generalized to gptel--combine-plists, taking a "combiner"
;; function and default-value as arguments.
(defun gptel--sum-plists (&rest plists)
  "Sum the values of keys across PLISTS.

All values must be numeric or nil.  Returns a new plist."
  (let ((rtn (copy-sequence (pop plists)))
        k v ls)
    (while plists
      (setq ls (pop plists))
      (while ls
        (setq k (pop ls) v (pop ls))
        (setq rtn (plist-put rtn k (+ (or (plist-get rtn k) 0)
                                      (or v 0))))))
    rtn))

;; NOTE: Remove after we drop Emacs 27.1 (#724)
(defmacro gptel--temp-buffer (buf)
  "Generate a temp buffer BUF.

Compatibility macro for Emacs 27.1."
  (if (< emacs-major-version 28)
      `(generate-new-buffer ,buf)
    `(generate-new-buffer ,buf t)))

(defconst gptel--binary-sniff-bytes 8000
  "Number of leading bytes examined to detect binary files.
Matches Git's NUL-detection window.")

(defvar gptel--binary-sniff-buffer nil
  "Reusable unibyte buffer used by `gptel--file-binary-p'.")

(defun gptel--file-binary-p (path)
  "Check if file at PATH is readable and binary.

Return nil if PATH is missing, unreadable or a directory."
  (or (let ((case-fold-search t))
        (string-match-p                 ;Fast heuristic for images (JPEGs etc)
         "\\.\\(jpe?g\\|png\\|gif\\|webp\\)\\'" path))
      (condition-case nil
          (progn
            (unless (buffer-live-p gptel--binary-sniff-buffer)
              (setq gptel--binary-sniff-buffer
                    (gptel--temp-buffer " *gptel-sniff*"))
              (with-current-buffer gptel--binary-sniff-buffer
                (set-buffer-multibyte nil)))
            (with-current-buffer gptel--binary-sniff-buffer
              (erase-buffer)
              (insert-file-contents-literally ;raw bytes, byte 0 included
               path nil 0 gptel--binary-sniff-bytes)
              (goto-char (point-min))
              (skip-chars-forward "^\0") ;C-level scan for first NUL
              (and (not (eobp))          ;NUL found, but...
                   ;; ...not UTF-16 text: exempt a UTF-16 BOM in the
                   ;; first two bytes
                   (not (and (>= (buffer-size) 2)
                             (let ((b0 (char-after (point-min)))
                                   (b1 (char-after (+ (point-min) 1))))
                               (or (and (= b0 #xFF) (= b1 #xFE))
                                   (and (= b0 #xFE) (= b1 #xFF)))))))))
        (file-missing (message "File \"%s\" is not readable." path) nil)
        (file-error nil))))            ;directory, permissions => not binary

(defun gptel--insert-file-string (path)
  "Insert at point the contents of the file at PATH as context."
  (insert (format "In file `%s`:" (abbreviate-file-name path))
          "\n\n```\n")
  (let ((pm (point-marker)))
    (set-marker-insertion-type pm t)
    (insert-file-contents path)
    (goto-char pm))
  (insert "\n```\n"))

(defun gptel--strip-mode-suffix (mode-sym)
  "Remove the -mode suffix from MODE-SYM.

MODE-SYM is typically a major-mode symbol."
  (or (alist-get mode-sym gptel--mode-description-alist)
      (let ((mode-name (thread-last
                         (symbol-name mode-sym)
                         (string-remove-suffix "-mode")
                         (string-remove-suffix "-ts"))))
        ;; NOTE: The advertised calling convention of provided-mode-derived-p
        ;; has changed in Emacs 30, this needs to be updated eventually
        (if (provided-mode-derived-p
             mode-sym 'prog-mode 'text-mode 'tex-mode)
            mode-name ""))))

(defvar url-http-end-of-headers)
(defvar url-http-response-status)
;; TODO: Handle and return HTTP errors
(cl-defun gptel--url-retrieve (url &key method data headers
                                   (content-type "application/json"))
  "Retrieve URL synchronously with METHOD, DATA and HEADERS.

CONTENT-TYPE (optional) is the MIME type of the request body,
defaults to \"application/json\"."
  (declare (indent 1))
  (let ((url-request-method (if (eq method 'post) "POST" "GET"))
        (url-request-data
         (when (eq method 'post)
           (encode-coding-string
            (pcase content-type
              ("application/json" (gptel--json-encode data))
              (_ data))
            'utf-8)))
        (url-mime-accept-string "application/json")
        (url-request-extra-headers
         `(("content-type" . ,content-type) ,@headers)))
    (with-current-buffer (url-retrieve-synchronously url 'silent)
      (goto-char url-http-end-of-headers)
      (gptel--json-read))))

(defsubst gptel-prompt-prefix-string ()
  "Prefix before user prompts in `gptel-mode'."
  (declare (side-effect-free t))
  (or (alist-get major-mode gptel-prompt-prefix-alist) ""))

(defsubst gptel-response-prefix-string ()
  "Prefix before LLM responses in `gptel-mode'."
  (declare (side-effect-free t))
  (or (alist-get major-mode gptel-response-prefix-alist) ""))

(defmacro gptel--at-word-end (&rest body)
  "Execute BODY at end of the current word or punctuation."
  `(save-excursion
     (skip-syntax-forward "w.")
     ,(macroexp-progn body)))

;; This is defined in gptel, but we define it here as well as it's required by
;; `gptel--with-buffer-copy'.
(defvar gptel-mode nil)

(defmacro gptel--with-buffer-copy (buf start end &rest body)
  "Copy gptel's local variables from BUF to a temp buffer and run BODY.

If positions START and END are provided, insert that part of BUF first."
  (declare (indent 3))
  `(gptel--with-buffer-copy-internal ,buf ,start ,end (lambda () ,@body)))

(defun gptel--with-buffer-copy-internal (buf start end body-thunk)
  "Prepare a temp buffer for a gptel request.

For BUF, START, END and BODY-THUNK see `gptel--with-buffer-copy'."
  (let ((temp-buffer (gptel--temp-buffer " *gptel-prompt*")))
    (with-current-buffer temp-buffer
      (dolist (sym '( gptel-backend gptel-system-prompt gptel-model
                      gptel-mode gptel-track-response gptel-track-media
                      gptel-use-tools gptel-tools gptel-use-curl gptel--schema
                      gptel-use-context gptel-context gptel--num-messages-to-send
                      gptel-stream gptel-include-reasoning gptel--request-params
                      gptel-temperature gptel-max-tokens gptel-cache))
        (set (make-local-variable sym) (buffer-local-value sym buf)))
      (when (and start end) (insert-buffer-substring buf start end))
      (setq major-mode (buffer-local-value 'major-mode buf))
      ;; The copy carries text properties, and a response that is still
      ;; streaming is `read-only', see `gptel-protect-response'.  BODY-THUNK
      ;; edits this copy -- it unescapes tool results and strips block
      ;; headers -- so the lock has to come off for it, or the next request
      ;; would fail building its prompt.
      (let ((inhibit-read-only t))
        (funcall body-thunk)))))

(defsubst gptel--trim-prefixes (s)
  "Remove prompt/response prefixes from string S.

Return nil if string collapses to empty string."
  (let* ((trimmed (string-trim-left
                   s (format "[\t\r\n ]*\\(?:%s\\)?[\t\r\n ]*"
                             (regexp-quote
                              (gptel-prompt-prefix-string)))))
         (trimmed (string-trim-right
                   trimmed (format "[\t\r\n ]*\\(?:%s\\)?[\t\r\n ]*"
                                   (regexp-quote
                                    (gptel-response-prefix-string))))))
    (unless (string-empty-p trimmed)
      trimmed)))

(defun gptel--link-standalone-p (link)
  "Return non-nil if Markdown LINK is isolated.

This means the extent from the link beginning to end is the only
non-whitespace content on its line."
  (let ((beg (car link)) (end (cadr link)))
    (save-excursion
      (and (= beg (progn (goto-char beg) (beginning-of-line)
                         (skip-chars-forward "\t ")
                         (point)))
           (= end (progn (goto-char end) (end-of-line)
                         (skip-chars-backward "\t ")
                         (point)))))))

(defsubst gptel--curl-path ()
  "Curl executable to use."
  (if (stringp gptel-use-curl) gptel-use-curl "curl"))

(defun gptel--transform-add-context (callback fsm)
  "Run CALLBACK, adding gptel's context to the request data of FSM."
  (if (and gptel-use-context gptel-context)
      (gptel-context--wrap callback (plist-get (gptel-fsm-info fsm) :data))
    (funcall callback)))

;;;; Model interface
;; NOTE: This interface would be simpler to implement as a defstruct.  But then
;; users cannot set `gptel-model' to a symbol/string directly, or we'd need
;; another map from these symbols to the actual model structs.

(defsubst gptel--model-name (model)
  "Get name of gptel MODEL."
  (gptel--to-string model))

(defsubst gptel--model-capabilities (model)
  "Get MODEL capabilities."
  (get model :capabilities))

(defsubst gptel--model-mimes (model)
  "Get supported mime-types for MODEL."
  (get model :mime-types))

(defsubst gptel--model-capable-p (cap &optional model)
  "Return non-nil if MODEL supports capability CAP."
  (memq cap (gptel--model-capabilities
             (or model gptel-model))))

;; TODO Handle model mime specifications like "image/*"
(defsubst gptel--model-mime-capable-p (mime &optional model)
  "Return non nil if MODEL can understand MIME type."
  (car-safe (member mime (gptel--model-mimes
                          (or model gptel-model)))))

(defsubst gptel--model-request-params (model)
  "Get model-specific request parameters for MODEL."
  (get model :request-params))

;;;; File handling
(defun gptel--base64-encode (file)
  "Encode FILE as a base64 string.

FILE is assumed to exist and be a regular file."
  (with-temp-buffer
    (insert-file-contents-literally file)
    (base64-encode-region (point-min) (point-max)
                          :no-line-break)
    (buffer-string)))

;;;; Directive handling

(defun gptel--describe-directive (directive width &optional replacement)
  "Find description for DIRECTIVE, truncated  to WIDTH.

DIRECTIVE is a gptel directive, and can be a string, a function
or a list of strings.  See `gptel-directives'.

The result is a string intended for display.  Newlines are
replaced with REPLACEMENT."
  (cl-typecase directive
    (string
     (string-replace
      "\n" (or replacement " ")
      (substring directive 0 (min width (length directive)))))
    (function
     (concat
      "λ: "
      (string-replace
       "\n" (or replacement " ")
       (truncate-string-to-width
        (or (and-let* ((doc (documentation directive)))
              (substring doc nil (string-match-p "\n" doc)))
            "[Dynamically generated; no preview available]")
        width nil nil t))))
    (list (and-let* ((from-template (car directive)))
            (gptel--describe-directive
             from-template width)))
    (t "")))

(defun gptel--parse-directive (directive &optional raw)
  "Parse DIRECTIVE into a backend-appropriate form.

DIRECTIVE is a gptel directive: it can be a string, a list or a
function that returns either, see `gptel-directives'.

Return a cons cell consisting of the system message (a string)
and a template consisting of alternating user/LLM
records (a list of strings or nil).

If RAW is non-nil, the user/LLM records are not processed and are
returned as a list of strings."
  (and directive
       (cl-etypecase directive
         (string   (list directive))
         (function (gptel--parse-directive (funcall directive) raw))
         (cons     (if raw directive
                     (cons (car directive)
                           ;; FIXME(augment) do this elsewhere
                           (gptel--parse-list
                            gptel-backend (cdr directive))))))))

;;;; Error handling
(defun gptel--parse-response-plist-error (response)
  "Extract errors from RESPONSE when it is a plist.

Return nil if no error occurred."
  (or (plist-get response :error)     ; generic
      (plist-get response :detail)    ; openai-oauth
      (plist-get response :message)   ; bedrock
      (plist-get response :Message))) ; bedrock

(defun gptel--parse-response-error (response)
  "Extract errors from RESPONSE.

Return nil if no error occurred."
  (cond ((plistp response) (gptel--parse-response-plist-error response))
        ((arrayp response)
         (cl-some #'gptel--parse-response-plist-error response))))

(defun gptel--in-band-error (response)
  "Return the error object carried in-band by RESPONSE, if any.

Some backends report a failure inside an HTTP 200 response: instead of
a completion, the response contains an error object.  RESPONSE is the
parsed JSON response (or stream chunk).  Return nil if it does not
carry an error.

Unlike `gptel--parse-response-error', only the `error' and `detail'
keys are considered, because a top-level `message' key is part of some
valid successful responses."
  (when (plistp response)
    (let ((error-data (or (plist-get response :error)
                          (plist-get response :detail))))
      (and error-data
           (not (member error-data '(:null ""))) ;JSON null, or an empty string
           error-data))))

;;; Logging

(defconst gptel--log-buffer-name "*gptel-log*"
  "Log buffer for gptel.")

(declare-function json-pretty-print "json")

(defun gptel--log (data &optional type no-json)
  "Log DATA to `gptel--log-buffer-name'.

TYPE is a label for data being logged.  DATA is assumed to be
Valid JSON unless NO-JSON is t."
  (with-current-buffer (get-buffer-create gptel--log-buffer-name)
    (let ((p (goto-char (point-max))))
      (unless (bobp) (insert "\n"))
      (insert (format "{\"gptel\": \"%s\", " (or type "none"))
              (format-time-string "\"timestamp\": \"%Y-%m-%d %H:%M:%S\"}\n")
              data)
      (unless no-json (ignore-errors (json-pretty-print p (point)))))))


;;; Structured output
(defvar gptel--schema nil
  "Response output schema for backends that support it.")

(cl-defgeneric gptel--parse-schema (_backend _schema)
  "Parse JSON schema in a backend-appropriate way.")

(defun gptel--dispatch-schema-type (schema)
  "Convert SCHEMA to a valid elisp representation.

SCHEMA can be specified in several ways:
- As a plist readable by `gptel--json-encode'
  Ex: (:type object :properties (:key1 (:type number :description \"...\")
                                 :key2 (:type string)))

- As a serialized JSON string, which will be passed as-is.

- In shorthand form #1, a single-line comma-separated string with object
  keys and (optionally) types:
  Ex: \"key1, key2 number\"
  Ex: \"key1 string, key2 int\"
  The default type is string, and types can be shortened (integer -> int) as
  long as they match a JSON schema type uniquely.

- In shorthand form #2, a multi-line string with keys, (optionally) types and
  (optionally) descriptions
  Ex: \"key1: description 1 here
       key2 integer: description 2 here\"

- Shorthand forms can be placed inside [ and ] to specify an array of
  objects:
  Ex: \"[key1, key2 number]\"
  Ex: \"[key1: description 1 here
        key2 int: description 2 here]\""
  (when (stringp schema)  ;Two possibilities: serialized JSON, or shorthand form
    (let (wrap-in-array)  ;Flag to wrap the object type in an array
      (with-temp-buffer   ;Parser for (possibly) shorthand forms
        (insert schema)
        (goto-char (point-min)) (skip-chars-forward " \n\r\t")
        (if (= (char-after) ?{)
            (setq schema (gptel--json-read)) ;Assume serialized JSON schema, we're done
          (when (= (char-after) ?\[)    ;Shorthand: assume array top-level type
            (save-excursion
              (goto-char (point-max)) (skip-chars-backward " \n\r\t") (delete-char -1))
            (delete-char 1)             ;Delete array markers [ and ]
            (setq wrap-in-array t))
          (let ( props types descriptions ;Nested object and array types are disallowed in shorthand
                 (all-types '("number" "string" "integer" "boolean" "null")))
            (if (= (point-max) (line-end-position)) ; Single or multi-line?
                ;; Single line format (type optional): "key1 type, key2, ..."
                (while (re-search-forward ",?\\([^ ,]+\\) *\\([^ ,]*\\]?\\)" nil t)
                  (push (match-string 1) props)
                  (push (if (string-empty-p (match-string 2))
                            "string" (car (all-completions (match-string 2) all-types)))
                        types)
                  (push nil descriptions))
              ;; Multi-line format (type, description optional):
              ;; "key1 type: description1 \n key2: description2..."
              (while (re-search-forward "\\([^ :]+\\) *\\([^ :]*\\):?"
                                        (line-end-position) t)
                (push (match-string 1) props)
                (push (if (string-empty-p (match-string 2))
                          "string" (car (all-completions (match-string 2) all-types)))
                      types)
                (skip-chars-forward " \t")
                (push (if (eolp) nil (buffer-substring-no-properties
                                      (point) (line-end-position)))
                      descriptions)
                (forward-line 1)))
            (let ((object
                   (list :type "object"
                         :properties
                         (cl-mapcan
                          (lambda (prop type desc)
                            `(,(intern (concat ":" prop))
                              (:type ,type ,@(when desc
                                               (list :description (string-trim desc))))))
                          (nreverse props) (nreverse types) (nreverse descriptions)))))
              (setq schema
                    (if wrap-in-array (list :type "array" :items object) object))))))))
  ;; The OpenAI and Anthropic APIs don't allow arrays at the root of the schema.
  ;; Work around this by wrapping it in an object with the field "items".
  ;; TODO(schema): Find some way to strip this extra layer from the response.
  (if (member (plist-get schema :type) '("array" array))
      (list :type "object"
            :properties (list :items schema)
            :required ["items"]
            :additionalProperties :json-false)
    schema))

(defun gptel--preprocess-schema (spec)
  "Set additionalProperties for objects in SPEC destructively.

Convert symbol :types to strings."
  ;; NOTE: Do not use `sequencep' here, as that covers strings too and breaks
  ;; things.
  (when (or (listp spec) (vectorp spec))
    (cond
     ((vectorp spec)
      (cl-loop for element across spec
               for idx upfrom 0
               do (aset spec idx (gptel--preprocess-schema element))))
     ((keywordp (car spec))
      (let ((tail spec))
        (while tail
          (when (eq (car tail) :type)
            (when (symbolp (cadr tail)) ;Convert symbol :type to string
              (setcar (cdr tail) (symbol-name (cadr tail))))
            (when (equal (cadr tail) "object") ;Add additional object fields
              (plist-put tail :additionalProperties :json-false)
              (let ((vprops (vconcat
                             (cl-loop
                              for prop in (plist-get tail :properties) by #'cddr
                              collect (substring (symbol-name prop) 1)))))
                (plist-put tail :required vprops)
                (plist-put tail :propertyOrdering vprops))))
          (when (or (listp (cadr tail)) (vectorp (cadr tail)))
            (gptel--preprocess-schema (cadr tail)))
          (setq tail (cddr tail)))))
     ((listp spec) (dolist (element spec)
                     (when (listp element)
                       (gptel--preprocess-schema element))))))
  spec)


;;; Tool use

(defcustom gptel-use-tools t
  "Whether gptel should use tools.

Tools are capabilities provided by you to the LLM as functions an
LLM can choose to call.  gptel runs the function call on your
machine.

If set to t, any tools selected in variable `gptel-tools' will be made
available to the LLM.  This is the default.  It has no effect if no
tools are selected.

If set to force, gptel will try to force the LLM to call one or
more of the provided tools.  Support for this feature depends on
the backend/API, and gptel will fall back to the default behavior
when forcing tool use is unsupported.

If nil, tool use is turned off."
  :type '(choice
          (const :tag "Enable" t)
          (const :tag "Force tool use" force)
          (const :tag "Turn Off" nil)))

(defcustom gptel-confirm-tool-calls 'auto
  "Whether tool calls should wait for the user to run them.

If set to t or nil, tool calls always or never seek confirmation
from the user before running.

If set to the symbol auto (the default), a tool call will seek
confirmation only when the corresponding tool spec has a non-nil
:confirm slot.  See `gptel-make-tool'."
  :type '(choice
          (const :tag "Tool decides" auto)
          (const :tag "Always" t)
          (const :tag "Never" nil)))

(defcustom gptel-include-tool-results 'auto
  "Whether tool call results should be included in the buffer.

If set to t, tool calls and results are always included in the LLM
response.

If set to nil, tool calls are never shown in the buffer.

If set to the symbol `call', only the tool call parameters are included
in the buffer; results are omitted.

If set to the symbol auto (the default), this is left up to the tool: a
tool call is included only when the corresponding tool spec has a
non-nil :include slot.  See `gptel-make-tool'."
  :type '(choice
          (const :tag "Tool decides" auto)
          (const :tag "Always" t)
          (const :tag "Call only, no results" call)
          (const :tag "Never" nil)))

(defcustom gptel-tool-call-prompt-policy 'approve
  "What to do about user prompts raised while a tool call runs.

Tool functions run inside gptel's process callbacks, where a prompt
(`y-or-n-p', a dialog box, ...) cannot be answered: it waits for input
that cannot arrive, and since process filters bind `inhibit-quit',
`C-g' does not break out of it either.  Emacs appears to hang.

The value can be

  approve  Answer the prompt the way a non-interactive caller would:
           yes for confirmations that a tool needs in order to finish
           its work (`y-or-n-p', `yes-or-no-p',
           `kill-buffer--possibly-save'), nil -- meaning \"go ahead\"
           -- for the supersession and file locking questions, the
           first choice for the multiple-choice readers and a
           decline for `read-key'.  Prompts it cannot answer this
           way still signal and are reported to the LLM.

  inhibit  Make every prompt signal, and report the signal to the
           LLM as the tool result.  Use this to keep tool calls from
           taking any decision on the user's behalf.

  ask      Leave prompts alone.  A tool that prompts will hang Emacs
           when it was called from gptel's own process callbacks.

Prompting the user about the tool call itself is the job of
`gptel-confirm-tool-calls', so answering a second, in-tool
confirmation of the same action is redundant by default."
  :group 'gptel
  :type '(choice
          (const :tag "Answer prompts" approve)
          (const :tag "Signal and report to the LLM" inhibit)
          (const :tag "Let the tool prompt" ask)))

(defcustom gptel-tools nil
  "A list of tools to include with gptel requests.

Each tool should be a `gptel-tool' struct, which see.  To specify
a tool, use `gptel-make-tool', which see."
  :group 'gptel
  :type '(repeat gptel-tool))

(defcustom gptel-tool-timeout 600
  "Number of seconds to allow a single tool call to run.

This limits one tool call, not the request: when it expires the
tool is abandoned, and an error result explaining the timeout is
sent to the LLM, which can retry with a narrower operation.  The
request itself carries on to the next LLM turn.  Use
`gptel-request-timeout' instead to limit the whole request.

The value is deliberately generous: ten minutes covers the builds,
test suites and sub-agent tasks that tools run in practice, while a
tool that hangs -- an asynchronous tool that never calls its
callback, for example -- does not park the request indefinitely.

This can be overridden per tool with the `:timeout' argument to
`gptel-make-tool', and per call by the `timeout' argument that
gptel advertises to the LLM (see `gptel-tool-universal-args').

The limit is enforced differently for the two kinds of tools.  An
asynchronous tool is abandoned by gptel when the time is up: a
result it delivers later is ignored.  A synchronous tool is
interrupted with `with-timeout', which can only interrupt Emacs
Lisp: a synchronous tool blocked inside `call-process' or a network
wait cannot be interrupted this way, and `gptel-request-timeout' is
the backstop for those.

Set this to nil to wait indefinitely."
  :group 'gptel
  :type '(choice (const :tag "No limit" nil)
                 (number :tag "Seconds")))

(defcustom gptel-tool-timeout-max 3600
  "Upper bound on the timeout a model may ask for a tool call.

The `timeout' argument gptel advertises to the LLM lets the model
shorten or lengthen the limit of a single tool call, see
`gptel-tool-timeout'.  Values above this ceiling are clamped to it,
so a model sending an absurd timeout cannot switch the limit off in
practice.  An hour is long enough for any single tool call worth
waiting for, and short enough to bound the damage of a hung call.

Set this to nil for no ceiling."
  :group 'gptel
  :type '(choice (const :tag "No ceiling" nil)
                 (number :tag "Seconds")))

(defcustom gptel-tool-max-result-chars 20000
  "Maximum number of characters of a tool result to send to the LLM.

A longer result is truncated in `gptel--process-tool-call', with a
notice at the end that says how long the untruncated result was and
how to get at the rest.  The truncated text is what both the buffer
block and the next request carry, so the two always agree.

20000 characters is roughly 5000 tokens: enough for the file
excerpts, search hits and command output tools return in practice,
and small enough that a few large results do not fill a context
window.

This can be overridden per tool with the `:max-result-chars'
argument to `gptel-make-tool' -- where 0 means no limit for that
tool -- and per call by the `max_output_chars' argument gptel
advertises to the LLM, see `gptel-tool-universal-args'.

Set this to nil (or 0) to send tool results whole."
  :group 'gptel
  :type '(choice (const :tag "No limit" nil)
                 (integer :tag "Characters")))

(defcustom gptel-tool-max-result-chars-max 200000
  "Upper bound on the result size a model may ask for a tool call.

The `max_output_chars' argument gptel advertises to the LLM lets
the model change the limit of a single tool call, see
`gptel-tool-max-result-chars'.  Values above this ceiling are
clamped to it.

200000 characters is about 50000 tokens, a quarter of the context
of a large model: more than that should be narrowed rather than
truncated, so a model cannot raise the limit past it in one call.

Set this to nil for no ceiling."
  :group 'gptel
  :type '(choice (const :tag "No ceiling" nil)
                 (integer :tag "Characters")))

(defcustom gptel-tool-universal-args
  '((:name "timeout"
     :type "integer"
     :optional t
     :description
     "Seconds to allow this tool call to run before it is abandoned and reported to you as timed out.")
    (:name "max_output_chars"
     :type "integer"
     :optional t
     :description
     "Maximum number of characters of this call's result to return.  A longer result is truncated, with a notice saying how to get the rest."))
  "Arguments gptel offers to the LLM for every tool call.

These are added to the argument schema of every tool, whether or
not the tool declares them, so that the model can adjust the limits
of a single call without a tool having to declare arguments it does
not take.  They are stripped from the argument list before the tool
function is called.

Each entry is an argument spec in the format used by the ARGS
argument of `gptel-make-tool', which see.  Only the arguments gptel
itself implements can be advertised here:

- \"timeout\", which overrides `gptel-tool-timeout', up to
  `gptel-tool-timeout-max';
- \"max_output_chars\", which overrides `gptel-tool-max-result-chars',
  up to `gptel-tool-max-result-chars-max'.

gptel adds the `:minimum' and `:maximum' keys from those limits, and
appends a sentence to each description saying what the tool's own
limit is, and therefore what omitting the argument means for it, see
`gptel--tool-limit-hint'.  Entries for any other name are ignored,
as are entries whose name the tool declares itself in its own ARGS:
a tool argument always takes precedence over the universal one of the
same name.

Set this to nil not to advertise any of them.  The limits are still
enforced, and a tool that declares its own arguments of these names
keeps working."
  :group 'gptel
  :type '(repeat (plist :key-type symbol :value-type sexp)))

;; The two limits that can be set per tool, per call and globally.  Each entry
;; maps a KIND to a plist, which says
;;   :arg      the argument name advertised to the LLM,
;;   :arg-key  the keyword for that argument in a tool call's argument plist,
;;   :key      the keyword the resolved limit is recorded under, on the tool
;;             call plist, for display and for use when the call finishes,
;;   :slot     the `gptel-tool' accessor for the per-tool setting,
;;   :default  the defcustom holding the global setting,
;;   :min      the floor for a value the model supplies,
;;   :max-var  the defcustom holding the ceiling for it.
;; Per-tool and global values are used as they are (0 means no limit), only
;; values that arrive from the model are clamped.
(defconst gptel--tool-limit-specs
  '((timeout . (:arg "timeout" :arg-key :timeout :key :timeout
                :slot gptel-tool-call-timeout :default gptel-tool-timeout
                :min 1 :max-var gptel-tool-timeout-max))
    (max-result-chars . (:arg "max_output_chars" :arg-key :max_output_chars
                        :key :max-result-chars
                        :slot gptel-tool-call-max-result-chars
                        :default gptel-tool-max-result-chars
                        :min 1000 :max-var gptel-tool-max-result-chars-max)))
  "Description of the per-tool-call limits, see `gptel--tool-limit'.")

;; The slots are called `call-timeout' and `call-max-result-chars' so that
;; their accessors do not collide with the defcustoms that hold the global
;; settings, `gptel-tool-timeout' and `gptel-tool-max-result-chars'.  The
;; keywords accepted by `gptel-make-tool' are the shorter `:timeout' and
;; `:max-result-chars', see `gptel--make-tool-internal'.
(cl-defstruct (gptel-tool (:constructor nil)
                          (:constructor gptel-tool--make
                                        (function name description args async
                                         category confirm include
                                         call-timeout call-max-result-chars
                                         cancel))
                          (:copier gptel--copy-tool))
  "Struct to specify tools for LLMs to run.

A tool is a function specification sent to the LLM along with
a (plain language) task.  If the LLM decides to use the tool to
accomplish the task, gptel will run the tool and (optionally)
feed the LLM the results.  You can add tools via
`gptel-make-tool', which see."
  (function nil :type function :documentation "Function that runs the tool")
  (name nil :type string :documentation "Tool name, snake_case recommended")
  (description nil :type string :documentation "What the tool does, intended for the LLM")
  (args nil :type list :documentation "List of plists specifying function arguments")
  (async nil :type boolean :documentation "Whether the function runs asynchronously")
  (category nil :type string :documentation "Use to group tools by purpose")
  (confirm nil :type boolean :documentation "Seek confirmation before running tool?")
  (include t :type (choice (const :tag "Include call and result" t)
                           (const :tag "Include call only, no result" call)
                           (const :tag "Exclude" nil))
           :documentation "Include tool call in buffer?")
  (call-timeout nil :type (or null number function)
                :documentation "Limit on the run time of a call, in seconds.
nil inherits `gptel-tool-timeout'.  A function is called for each
call to compute it.  See `gptel-make-tool', keyword :timeout.")
  (call-max-result-chars nil :type (or null integer function)
                         :documentation "Limit on the length of a call's result.
nil inherits `gptel-tool-max-result-chars', 0 means no limit.  A
function is called for each call to compute it.  See
`gptel-make-tool', keyword :max-result-chars.")
  (cancel nil :type (or null function)
          :documentation "Function to stop a running call.
Called with the value the asynchronous tool function returned when
the call is abandoned -- because it timed out, or because its
request ended -- so that a tool that owns a process or a buffer can
clean it up.  When the call timed out, the string it returns, if
any, is reported to the LLM as the output produced before the
timeout.  See `gptel-make-tool', keyword :cancel."))

(cl-defun gptel--make-tool-internal
    (&key function name description args async category confirm (include t)
          timeout max-result-chars cancel &allow-other-keys)
  "Construct a `gptel-tool' from the given keyword arguments.

This is an implementation detail, use `gptel-make-tool' instead.
TIMEOUT and MAX-RESULT-CHARS are accepted under these names, but
stored in the `call-timeout' and `call-max-result-chars' slots, see
`gptel-tool'.  Unknown keywords are ignored, so that tools written
against a newer gptel keep loading."
  (gptel-tool--make function name description args async
                    category confirm include
                    timeout max-result-chars cancel))

(defun gptel--preprocess-tool-args (spec)
  "Convert symbol :type values in tool SPEC to strings destructively."
  ;; NOTE: Do not use `sequencep' here, as that covers strings too and breaks
  ;; things.
  (when (or (listp spec) (vectorp spec))
    (cond
     ((vectorp spec)
      (cl-loop for element across spec
               for idx upfrom 0
               do (aset spec idx (gptel--preprocess-tool-args element))))
     ((keywordp (car spec))
      (let ((tail spec))
        (while tail
          (when (and (eq (car tail) :type) (symbolp (cadr tail)))
            (setcar (cdr tail) (symbol-name (cadr tail))))
          ;; TODO: Handle :enum ("provided" "as" "list") here, convert to
          ;; :enum ["provided" "as" "array"]
          (when (or (listp (cadr tail)) (vectorp (cadr tail)))
            (gptel--preprocess-tool-args (cadr tail)))
          (setq tail (cddr tail)))))
     ((listp spec) (dolist (element spec)
                     (when (listp element)
                       (gptel--preprocess-tool-args element))))))
  spec)

(defun gptel--make-tool (&rest spec)
  "Construct a gptel-tool according to SPEC."
  (gptel--preprocess-tool-args (plist-get spec :args))
  (apply #'gptel--make-tool-internal spec))

;;;; Per-call limits
;; A tool call has two limits, its run time and the length of its result.  Each
;; can be set in three places, in increasing precedence: the global defcustom,
;; the tool's own slots, and an argument supplied by the model for this call.
;; Only values from the model are clamped, since the user is free to set any
;; limit they like.

(defun gptel--tool-limit-spec (kind)
  "Return the limit description for KIND, a symbol, see `gptel--tool-limit-specs'."
  (or (alist-get kind gptel--tool-limit-specs)
      (error "Unknown tool limit %S" kind)))

(defun gptel--tool-limit-value (value)
  "Return VALUE, calling it first if it is a function.

A limit slot can hold a function, so that a tool can compute its
limit per call from a user option, as the \"Agent\" tool in
gptel-agent does."
  (if (functionp value) (funcall value) value))

(defun gptel--tool-limit-ceiling (kind)
  "Return the ceiling on a model-supplied limit of KIND, or nil."
  (when-let* ((var (plist-get (gptel--tool-limit-spec kind) :max-var)))
    (symbol-value var)))

(defun gptel--tool-limit (tool-spec args kind)
  "Return the effective KIND limit for a call to TOOL-SPEC with ARGS.

KIND is `timeout' or `max-result-chars', see
`gptel--tool-limit-specs'.  A limit supplied by the model in ARGS
takes precedence over the tool's own slot, which takes precedence
over the global defcustom.  The model's value is clamped to the
floor and ceiling for that limit; a value that is not a number is
ignored, so that malformed input from the model cannot make the
tool call fail.

A tool slot holding a function is called to compute the limit, and
what it returns is the limit as-is: a function returning nil means
\"no limit\", not \"inherit the default\", since it is the tool
deciding, as the \"Agent\" tool in gptel-agent does.

Returns nil (or 0) for \"no limit\"."
  (let* ((spec (gptel--tool-limit-spec kind))
         (supplied (plist-get args (plist-get spec :arg-key)))
         ;; A tool call can have no tool spec: the model asked for a tool
         ;; gptel does not have, and that is reported to it as a result.
         (own (and (gptel-tool-p tool-spec)
                   (funcall (plist-get spec :slot) tool-spec))))
    (cond
     ((numberp supplied)
      (let ((ceiling (gptel--tool-limit-ceiling kind)))
        (max (plist-get spec :min)
             (if ceiling (min ceiling supplied) supplied))))
     ;; A tool that sets a limit, or computes one, decides it on its own.  A
     ;; function returning nil there means "no limit", not "inherit".
     (own (gptel--tool-limit-value own))
     (t (gptel--tool-limit-value
         (symbol-value (plist-get spec :default)))))))

(defun gptel--tool-limit-hint (tool-spec kind)
  "Return a sentence telling the model what KIND limit TOOL-SPEC uses.

The model can only adjust a limit it can see, and it sees neither
the tool's own limit nor the global default: the argument schema is
all it gets.  So say, in the argument's description, what omitting
the argument means for this tool, and how far the value may go."
  (let* ((spec (gptel--tool-limit-spec kind))
         (own (and (gptel-tool-p tool-spec)
                   (gptel--tool-limit tool-spec nil kind)))
         (ceiling (gptel--tool-limit-ceiling kind))
         (unit (if (eq kind 'timeout) "seconds" "characters")))
    (concat
     (if (and (numberp own) (> own 0))
         (format "Omitting it allows %d %s for this tool." own unit)
       (format "This tool has no limit by default, so omitting it allows %s."
               (if ceiling (format "up to %d %s" ceiling unit)
                 "any amount")))
     (when (and ceiling (numberp own) (> own 0))
       (format " The most it accepts is %d %s, the least %d."
               ceiling unit (or (plist-get spec :min)
                                (if (eq kind 'timeout) 1 0)))))))

(defun gptel--tool-universal-args (&optional tool-spec)
  "Return the universal arguments to advertise, see `gptel-tool-universal-args'.

Unknown entries are dropped, so that a typo in the user's value
cannot silently swallow an argument a tool needs.  The `:minimum'
and `:maximum' keys are filled in from the limits gptel enforces,
and TOOL-SPEC's effective limits are spelled out in the
descriptions, see `gptel--tool-limit-hint'."
  (cl-loop for arg in gptel-tool-universal-args
           for kind = (cl-loop for (k . spec) in gptel--tool-limit-specs
                               when (equal (plist-get arg :name)
                                            (plist-get spec :arg))
                               return k)
           when kind
           collect (let ((arg (copy-sequence arg))
                         (ceiling (gptel--tool-limit-ceiling kind)))
                     (unless (plist-member arg :type)
                       (plist-put arg :type "integer"))
                     (unless (plist-member arg :minimum)
                       (plist-put arg :minimum
                                  (plist-get (gptel--tool-limit-spec kind) :min)))
                     (when (and ceiling (not (plist-member arg :maximum)))
                       (plist-put arg :maximum ceiling))
                     (plist-put arg :description
                                (concat (plist-get arg :description) " "
                                        (gptel--tool-limit-hint tool-spec kind)))
                     arg)))

(defun gptel--tool-universal-arg-p (name tool-spec)
  "Return non-nil if NAME is a universal argument that TOOL-SPEC may receive.

This is the case when NAME is one of the limits gptel knows, and
the tool does not declare an argument of that name itself: a tool
argument always wins over the universal one of the same name, so
that existing tools keep getting the arguments they were written
for."
  (and (cl-loop for (_ . spec) in gptel--tool-limit-specs
                thereis (equal name (plist-get spec :arg)))
       (not (cl-loop for arg in (gptel-tool-args tool-spec)
                     thereis (equal name (plist-get arg :name))))))

(defun gptel--tools-with-universal-args (tools)
  "Return TOOLS with the universal arguments added to each tool's ARGS.

The tools themselves are copied, so that a schema-only addition
does not change the tool's argument list, and therefore the shape of
the calls it is given.  Adding the arguments twice is a no-op, which
matters for backends that hand a call to another backend's
`gptel--parse-tools', like =gptel--gh=."
  (mapcar
   (lambda (tool)
     (let ((extra (cl-remove-if
                   (lambda (arg)
                     (not (gptel--tool-universal-arg-p
                           (plist-get arg :name) tool)))
                   (gptel--tool-universal-args tool))))
       (if (null extra) tool
         (let ((copy (gptel--copy-tool tool)))
           (setf (gptel-tool-args copy)
                 (append (gptel-tool-args tool) extra))
           copy))))
   tools))

(defun gptel--tool-call-set-limits (tool-spec tool-call)
  "Record the effective limits for TOOL-CALL in TOOL-CALL's plist.

TOOL-SPEC is the tool being called, and TOOL-CALL the plist
describing the call, which holds the model's arguments in its
:args.  The limits are recorded as :timeout and :max-result-chars,
so that the request carries the numbers it is actually using for
UI purposes, see `gptel--call-tool'.

A limit the model asked for that gptel narrowed or widened to stay
inside its own range is recorded under :clamped, as a list of
\(KIND REQUESTED APPLIED), so that the result can tell the model
what it actually got, see `gptel--tool-clamp-notice'."
  (dolist (spec gptel--tool-limit-specs)
    (let* ((kind (car spec))
           (plist (cdr spec))
           (key (plist-get plist :key))
           (requested (plist-get (plist-get tool-call :args)
                                 (plist-get plist :arg-key)))
           (applied (gptel--tool-limit tool-spec
                                       (plist-get tool-call :args) kind)))
      (unless (plist-member tool-call key)
        (plist-put tool-call key applied))
      (when (and (numberp requested) (numberp applied) (/= requested applied))
        (unless (assq kind (plist-get tool-call :clamped))
          (plist-put tool-call :clamped
                     (append (plist-get tool-call :clamped)
                             (list (list kind requested applied)))))))))

(defun gptel--tool-call-mark-start (tool-spec tool-call)
  "Record TOOL-CALL's limits and start time before it is run.

TOOL-SPEC is the tool being called and TOOL-CALL the plist
describing the call, see `gptel--tool-call-set-limits'.

This is called where the call is dispatched, and by the confirmation
path, which runs the calls the user accepted, one at a time: the
block a call is shown in has to be in the buffer before the call is
made, or a synchronous tool would only be shown after it had already
finished.  The first stamp wins: a call's duration is measured from
the moment it was dispatched, whichever of the two got there first."
  (gptel--tool-call-set-limits tool-spec tool-call)
  (unless (plist-member tool-call :started)
    (plist-put tool-call :started (float-time))))

(defvar gptel--known-tools nil
  "Alist of gptel tools arranged by category.

A \"tool\" is a function spec (definition and description)
provided by gptel to an LLM.  See `gptel-tool'.  Each tool is
assigned a category when it is created, with a category of
\"misc\" if none is specified.

This is a two-level alist mapping categories and tool names to
the tool itself.  It is used as a global register of available
tools and in gptel's UI, see variable `gptel-tools'.

In this example structure, cat-tool and the rest are cl-structs
of type `gptel-tool':

   CATEGORY         TOOL NAME          TOOL
 ((\"filesystem\" . ((\"read_file\"      . cat-tool)
                   (\"list_directory\" . ls-tool)))
  (\"emacs\"      . ((\"read_buffer\"    . buffer-substring-tool)
                   (\"send_message\"   . message-tool))))

This variable is for internal use only, to define a tool use
`gptel-make-tool'.")

(defun gptel-get-tool (path)
  "Find tool in gptel's tool registry at PATH.

PATH can be specified
- as a string representing the tool name, like \"search_db\",
- or as a list representing a category and tool name,
  like \\='(\"emacs\" \"read_buffer\").
In both cases, the first matching gptel-tool is returned.

- as a string representing a category, like \"filesystem\".
In this case a list of all gptel-tools with this category is
returned.
- as a gptel-tool object, which is returned as-is."
  (or (cl-etypecase path
        (cons (let ((tc (map-nested-elt gptel--known-tools path)))
                (if (consp tc) (map-values tc) tc)))
        (string (if-let* ((category (assoc path gptel--known-tools)))
                    (map-values (cdr category))
                  (cl-loop for (_ . tools) in gptel--known-tools
                           if (assoc path tools)
                           return (cdr it))))
        (gptel-tool path))
      (error "No tool matches for %S" path)))

(defun gptel-make-tool (&rest slots)
  "Make a gptel tool for LLM use.

The following keyword arguments are available, of which the first
four SLOTS are required.

NAME: The name of the tool, recommended to be in Javascript style snake_case.

FUNCTION: The function itself (lambda or symbol) that runs the tool.

DESCRIPTION: A verbose description of what the tool does, how to
call it and what it returns.

ARGS: A list of plists specifying the arguments, or nil for a function that
takes no arguments.  Each plist in ARGS requires the following keys:
- argument :name and :description, as strings.
- argument :type, as a symbol.  Allowed types are those understood by the JSON
  schema: string, number, integer, boolean, array, object or null

The following plist keys are conditional/optional:
- :optional, boolean indicating if argument is optional
- :enum for enumerated types, whose value is a vector of strings representing
  allowed values.  Note that :type is still required for enums.
- :items, if the :type is array.  Its value must be a plist including at least
  the item's :type.
- :properties, if the type is object.  Its value must be a plist that can be
  serialized into a JSON object specification by `json-serialize'.

ASYNC: boolean indicating if the elisp function is asynchronous.
If ASYNC is t, the function should take a callback as its first
argument, along with the arguments specified in ARGS, and run the
callback with the tool call result when it's ready.  The callback
itself is an implementation detail and must not be included in
ARGS.

The following keys are optional

CATEGORY: A string indicating a category for the tool.  This is
used only for grouping in gptel's UI.  Defaults to \"misc\".

CONFIRM: Whether the tool call should wait for the user to run it.  If
true, the user will be prompted with the proposed tool call, which can
be examined, accepted, deferred or canceled.  It can also be a function
that receives the same arguments as FUNCTION and returns true if the
user should be prompted.

INCLUDE: Whether the tool results should be included as part of
the LLM output.  This is useful for logging and as context for
subsequent requests in the same buffer.  This is primarily useful
in chat buffers.  Possible values:

- t (default): Include both the call parameters and the result.
- symbol `call': Include only the call parameters, not the result.
- nil: Exclude the tool call from the buffer entirely.

TIMEOUT: Seconds to allow a single call of this tool to run, see
`gptel-tool-timeout'.  It can also be a function returning the number
of seconds, called for each call, which lets the limit follow a user
option.  nil (the default) inherits the global limit.

An asynchronous tool is abandoned when it runs out of time, and
stopped if it declares CANCEL.  A synchronous tool is interrupted
with `with-timeout', which only fires when the tool yields to Emacs --
waiting in `sleep-for' or `accept-process-output' -- so a tool that
spins in Emacs Lisp, or blocks in `call-process', cannot be
interrupted this way.  `gptel-request-timeout' is the backstop for a
request that is stuck that way.

MAX-RESULT-CHARS: Maximum number of characters of this tool's result
to send to the LLM, see `gptel-tool-max-result-chars'.  0 means no
limit for this tool, nil (the default) inherits the global limit.  It
can also be a function, called for each call like TIMEOUT.

The model can adjust both limits for a single call with the `timeout'
and `max_output_chars' arguments, which gptel adds to the schema of
every tool, see `gptel-tool-universal-args'.  A value it supplies is
clamped to `gptel-tool-timeout-max' and
`gptel-tool-max-result-chars-max' respectively.

CANCEL: Function to stop a call that gptel abandons.  It is called
with the value the (asynchronous) tool function returned, so a tool
that owns a process or a buffer can clean it up when the call times
out or its request ends.  A call is abandoned when it exceeds TIMEOUT;
without CANCEL, gptel abandons it but cannot stop it, and it keeps
running in the background:

  (gptel-make-tool
   :name \"shell\"
   :async t
   :function (lambda (callback command)
               (make-process :name \"shell\"
                             :command (list \"bash\" \"-c\" command)
                             :sentinel (lambda (proc _)
                                         (funcall callback ...))))
   :cancel (lambda (proc) (when (processp proc) (delete-process proc))))

When the call was abandoned because it timed out, CANCEL can return a
string: gptel reports it to the LLM as the output the call produced
before it was stopped, which is usually what the output of a slow
build or test run is worth.  Return nil for a call that produced
nothing:

Here is an example definition:

  (gptel-make-tool
   :function (lambda (location unit)
                (url-retrieve-synchronously \"api.weather.com/...\"
                                            location unit))
   :name \"get_weather\"
   :description \"Get the current weather in a given location\"
   :args (list \\='(:name \"location\"
                 :type string
                 :description \"The city and state, e.g. San Francisco, CA\")
               \\='(:name \"unit\"
                 :type string
                 :enum [\"celsius\" \"farenheit\"]
                 :description
                 \"The unit of temperature, either \\='celsius\\=' or \\='fahrenheit\\='\"
                 :optional t)))

If the tool is asynchronous, the function is modified to take a
callback as its first argument, which it runs with the result:

   (lambda (callback location unit)
     (url-retrieve \"api.weather.com/...\"
                   (lambda (_)
                     (let ((result (parse-this-buffer)))
                       (funcall callback result)))))"
  (let* ((tool (apply #'gptel--make-tool slots))
         (category (or (gptel-tool-category tool) "misc")))
    (setf (alist-get
           (gptel-tool-name tool)
           (alist-get category gptel--known-tools nil nil #'equal)
           nil nil #'equal)
          tool)))

;; NOTE: The universal arguments (`gptel-tool-universal-args') are added by the
;; :around method below, not by the methods themselves.

(cl-defgeneric gptel--parse-tools (_backend tools)
  "Parse TOOLS and return a list of prompts.

TOOLS is a list of `gptel-tool' structs, which see.

_BACKEND is the LLM backend in use.  This is the default
implementation, used by OpenAI-compatible APIs and Ollama."
  (vconcat
   (mapcar
    (lambda (tool)
      (list
       :type "function"
       :function
       (append
        (list
         :name (gptel-tool-name tool)
         :description (gptel-tool-description tool))
        (if (gptel-tool-args tool)
            (list
             :parameters
             (list :type "object"
                   ;; gptel's tool args spec is close to the JSON schema, except
                   ;; that we use (:name "argname" ...)
                   ;; instead of  (:argname (...)), and
                   ;; (:optional t) for each arg instead of (:required [...])
                   ;; for all args at once.  Handle this difference by
                   ;; modifying a copy of the gptel tool arg spec.
                   :properties
                   (cl-loop
                    for arg in (gptel-tool-args tool)
                    for argspec = (copy-sequence arg)
                    for name = (plist-get arg :name) ;handled differently
                    for newname = (or (and (keywordp name) name)
                                      (make-symbol (concat ":" name)))
                    do                ;ARGSPEC is ARG without unrecognized keys
                    (cl-remf argspec :name)
                    (cl-remf argspec :optional)
                    if (equal (plist-get arg :type) "object")
                    do (unless (plist-member argspec :required)
                         (plist-put argspec :required []))
                    (plist-put argspec :additionalProperties :json-false)
                    append (list newname argspec))
                   :required
                   (vconcat
                    (delq nil (mapcar
                               (lambda (arg) (and (not (plist-get arg :optional))
                                             (plist-get arg :name)))
                               (gptel-tool-args tool))))
                   :additionalProperties :json-false))
          (list :parameters (list :type "object" :properties nil))))))
    (ensure-list tools))))

;; The universal arguments (`gptel-tool-universal-args') are added in an
;; :around method rather than in each backend's method, or at each call site of
;; this generic function.  Every backend -- including one written later, outside
;; gptel -- has to define a primary method, and an :around method applies to all
;; of them, so no backend can forget to advertise the universal arguments.  This
;; also leaves the tool structs untouched: the schema gains the extra arguments,
;; while the tool's own ARGS still decide what its function is called with.
(cl-defmethod gptel--parse-tools :around (backend tools)
  "Add the universal arguments to the schema of every tool in TOOLS."
  (cl-call-next-method backend (gptel--tools-with-universal-args tools)))

(cl-defgeneric gptel--parse-tool-results (backend results)
  "Return a BACKEND appropriate prompt containing tool call RESULTS.

This will be injected into the messages list in the prompt to
send to the LLM.")

;; FIXME(fsm) unify this with `gptel--inject-media', which is a mess
(cl-defgeneric gptel--inject-prompt
    (_backend data new-prompt &optional position)
  "Inject NEW-PROMPT into existing prompts in query DATA.

NEW-PROMPT can be a single message or a list of messages.

If POSITION is
- nil, append NEW-PROMPT at the end of DATA
- a non-negative integer, insert it at that position in DATA.
- a negative integer, insert it there counting from the end.

- Not implemented: a list of accessors, inject it at that position.

This generic implementation handles the Anthropic,
OpenAI-compatible and Ollama message formats."
  (when (keywordp (car-safe new-prompt)) ;Is new-prompt one or many?
    (setq new-prompt (list new-prompt)))
  (let ((prompts (plist-get data :messages)))
    (pcase position
      ('nil (plist-put data :messages (vconcat prompts new-prompt)))
      ((pred integerp)
       (when (< position 0) (setq position (+ (length prompts) position)))
       (plist-put data :messages (vconcat (substring prompts 0 position)
                                          new-prompt
                                          (substring prompts position)))))))

(cl-defgeneric gptel--inject-tool-call (backend _data _tool-call new-call)
  "Replace TOOL-CALL in query DATA with NEW-CALL.

DATA is the request payload containing the array of user and assistant
messages, typically available as (plist-get INFO :data).  TOOL-CALL is
the call plist as recorded by gptel's response parser(s).  NEW-CALL is
the replacement plist containing the new tool name and arguments, in the
form

  (:name \"newName\" :args (:arg1 \"newArg\" :arg2 ...))

:name and :args are both optional.

If NEW-CALL is nil, the tool call is removed from DATA and thus the turn
history.

BACKEND is the `gptel-backend'."
  (display-warning
   '(gptel tool-call)
   (format "Editing tool call arguments is not implemented for %s.\
  Ignoring new arguments %s"
           (type-of backend)
           (truncate-string-to-width (prin1-to-string new-call) 50 nil nil t))))


;;; State machine for driving requests
(defvar gptel-request--transitions
  `((INIT . ((t                       . WAIT)))
    (WAIT . ((t                       . TYPE)))
    (TYPE . ((,#'gptel--error-p       . ERRS)
             (,#'gptel--tool-use-p    . TOOL)
             (t                       . DONE)))
    (TOOL . ((t                       . TRET)))
    (TRET . ((,#'gptel--error-p       . ERRS)
             (,#'gptel--tool-result-p . WAIT)
             (t                       . DONE))))
  "Alist specifying gptel's default state transition table for requests.

Each entry is a list whose car is a request state (any symbol)
and whose cdr is an alist listing possible next states.  Each key
is either a predicate function or t.  When `gptel--fsm-next' is
called, the predicates are called in the order they appear here
to find the next state.  Each predicate is called with the state
machine's INFO, see `gptel-fsm'.  A predicate of t is
considered a success and acts as a default.")

(defvar gptel-request--handlers
  `((WAIT ,#'gptel--handle-wait)
    (TOOL ,#'gptel--handle-tool-use)
    (TRET ,#'gptel--handle-tool-result)
    (DONE ,#'gptel--handle-post)
    (ERRS ,#'gptel--handle-post)
    (ABRT ,#'gptel--handle-post))
  "Alist specifying handlers for gptel's default state transitions.

Each entry is a list whose car is a request state (a symbol) and
whose cdr is a list of handler functions called when
transitioning to that state.  The handlers are called in the
sequence that they appear in the list, and each function receives
the state machine as its only argument.  Information about the
request state can be retrieved via the machine's INFO slot, see
`gptel-fsm'.

Handlers are responsible for doing state-related tasks (like
logging errors or inserting responses) and transitioning to the
next state by calling `gptel--fsm-transition'.

Handlers can be asynchronous, in which case the transition call
should typically be placed in its callback.")

(cl-defstruct (gptel-fsm (:constructor gptel-make-fsm)
                         (:copier gptel-copy-fsm))
  "State machine for gptel requests.

STATE: The current state of the machine, can be any symbol.

TABLE: Alist mapping states to possible next states
along with predicates to determine the next state.  See
`gptel-request--transitions' for an example.

HANDLERS: Alist mapping states to state handler functions.
Handlers are called when entering each state.  See
`gptel-request--handlers' for an example

INFO: The state machine's current context.  This is a plist
holding all the information required for the ongoing request, and
can be used to tweak and resume a paused request.  This should be
called \"context\", but context means too many things already in
gptel's code!

Each gptel request is passed an instance of this
state machine and driven by it."
  (state 'INIT)
  (table gptel-request--transitions)
  (handlers gptel-request--handlers) info)

(defun gptel--fsm-transition (machine &optional new-state)
  "Move MACHINE to its next state.

MACHINE is an instance of `gptel-fsm'.

The next state is NEW-STATE if given.  Otherwise it is determined
automatically from MACHINE's transition table.

If no next state can be determined, the state is left unchanged.
This is the case for the terminal states (ERRS, ABRT and DONE),
which have no entry in the transition table: a finished request must
stay finished.  Assigning nil to the state here instead would make
`gptel--fsm-live-p' report a live request for a dead one, which lets
`gptel-send--steer' and the transient act on it."
  (unless new-state (setq new-state (gptel--fsm-next machine)))
  (cond
   ((null new-state)
    (when gptel-log-level
      (gptel--log (format "No transition out of state %S, state unchanged."
                          (gptel-fsm-state machine))
                  "fsm" t)))
   (t
    (push (gptel-fsm-state machine)
          (plist-get (gptel-fsm-info machine) :history))
    (setf (gptel-fsm-state machine) new-state)
    ;; A request that has ended will no longer deliver the results of the tool
    ;; calls it had running, so their timeout timers are dead weight.  They are
    ;; cancelled here rather than in each terminal handler, so that every state
    ;; machine gptel runs -- including the one `gptel-rewrite' uses, which has no
    ;; terminal handlers -- is covered.
    (when (gptel--request-ended-p machine)
      (gptel--cancel-tool-timers (gptel-fsm-info machine))
      ;; For the same reason, the blocks of those calls have to be closed
      ;; here: a call that was running when its request ended will never get
      ;; a result, and its block would otherwise be left as a header over an
      ;; empty body, counting for nobody.  This runs before the handlers, so
      ;; that a block is closed even if a handler cannot be -- the buffer the
      ;; request was writing into may have been killed.  Like the blocks
      ;; themselves, this is gptel's buffer UI, which `gptel-request' does not
      ;; load.
      (when (fboundp 'gptel--close-tool-blocks)
        (when-let* ((info (gptel-fsm-info machine)))
          (gptel--close-tool-blocks info))))
    (when-let* ((handlers (alist-get new-state (gptel-fsm-handlers machine))))
      (mapc (lambda (h) (funcall h machine)) handlers)))))

(defun gptel--fsm-next (machine)
  "Determine MACHINE's next state according to its transition table.

MACHINE is an instance of `gptel-fsm'"
  (let* ((current (gptel-fsm-state machine))
         (transitions (alist-get current (gptel-fsm-table machine))))
    (cl-loop
     with info = (gptel-fsm-info machine)
     for (pred . next) in transitions
     when (or (eq pred t) (funcall pred info))
     return next)))

;;;; State machine handlers
;; The next few functions are default state handlers for gptel's state machine,
;; see `gptel-request--handlers'.

(defsubst gptel--request-ended-p (fsm)
  "Return non-nil if FSM's request has ended, one way or another.

The terminal states are ERRS (the request failed), ABRT (it was
aborted or timed out) and DONE (it finished).  A request in a
terminal state must not run tools, inject results or transition
further: an asynchronous tool can deliver its result long after the
request that started it has ended."
  (memq (gptel-fsm-state fsm) '(ERRS ABRT DONE)))

(defun gptel--abandon-tool-call (tool-call)
  "Stop TOOL-CALL: cancel its timeout timer and cancel the run itself.

Cancelling the run means calling the tool's `cancel' function, if it
has one, with the handle the tool function returned, see
`gptel-tool-cancel'.  A tool without one keeps running: gptel can
abandon such a call, but not stop it."
  (when-let* ((timer (plist-get tool-call :timer)))
    (when (timerp timer) (cancel-timer timer))
    (plist-put tool-call :timer nil))
  (when-let* ((cancel (plist-get tool-call :cancel))
              ((functionp cancel))
              (handle (plist-get tool-call :handle)))
    (with-demoted-errors "gptel: could not stop a tool call: %S"
      (funcall cancel handle))
    (plist-put tool-call :handle nil)))

(defun gptel--cancel-tool-timers (info)
  "Stop the tool calls still running in INFO.

This cancels their timeout timers and, for tools that support it,
the calls themselves, see `gptel--abandon-tool-call'.  It runs when
a request ends: nothing will collect those results any more."
  (when (listp info)
    (dolist (tool-call (plist-get info :tool-use))
      (when (or (plist-get tool-call :timer) (plist-get tool-call :handle))
        (gptel--abandon-tool-call tool-call)))))

(defun gptel--handle-wait (fsm)
  "Fire the request contained in state machine FSM's info."
  ;; Reset some flags in info.  This is necessary when reusing fsm's context for
  ;; a second network request: gptel tests for the presence of these flags to
  ;; handle state transitions.  (NOTE: Don't add :uuid to this.)
  (let ((req-info (gptel-fsm-info fsm)))
    (dolist (key '(:tool-result :tool-use :error :http-status :reasoning :tokens
                   :org-src-open))
      (when (plist-get req-info key)
        (plist-put req-info key nil)))
    ;; `:org-src-open' describes the converter of the response being
    ;; streamed, and every turn gets a converter of its own, so it is reset
    ;; here: left in place after a turn that was not closed, it would say a
    ;; block is open in a response that has not written a single line yet.
    ;; `:reasoning-open' is not reset, and for the same reason as
    ;; `:reasoning-block' below: a block that is still open in the buffer
    ;; continues across the turns of a request, and the line that closes it
    ;; is written once, at the end of the reasoning that opened it.
    ;; `:reasoning-block' is not in the list above, and deliberately so: a
    ;; model can keep reasoning across a tool call, so a block that is still
    ;; open (the value `in') has to stay open for the next turn.  But `done'
    ;; and `t' both mean this turn's reasoning is over.  Left in place, they
    ;; make every later turn of the request drop its reasoning twice over:
    ;; the backend's parser stops collecting it (`gptel-openai' checks the
    ;; same key), so it is neither shown nor sent back with the tool results,
    ;; and the user pays for it without seeing it.  Reset those.
    (when (memq (plist-get req-info :reasoning-block) '(done t))
      (plist-put req-info :reasoning-block nil))
    (funcall
     (if gptel-use-curl
         #'gptel-curl-get-response
       #'gptel--url-get-response)
     fsm)
    (with-current-buffer (plist-get req-info :buffer)
      (run-hooks 'gptel-post-request-hook))))

(defun gptel--tool-truncation-notice (limit total)
  "Return the notice appended to a tool result truncated at LIMIT of TOTAL chars.

The notice travels with the result: the buffer block, the callback
and the next request all show the truncated text, so it has to say
what happened and how the model can get the rest.  It is a single
line, and the buffer body it lands in is later passed through
`org-escape-code-in-string', which only escapes lines starting with
`*' or `#' (and a `,' before them), so it survives intact."
  (let ((ceiling (gptel--tool-limit-ceiling 'max-result-chars)))
    (format "\n\n... [gptel: result truncated at %d of %d characters.  \
Re-run with a narrower scope (head/tail/grep filtering, or Read with a line \
range), or pass max_output_chars to raise the limit%s.]"
            limit total
            (if ceiling (format " up to %d" ceiling)
              " (see `gptel-tool-max-result-chars')"))))

(defun gptel--truncate-tool-result (tool-call result)
  "Truncate RESULT for TOOL-CALL to its effective limit, with a notice.

The limit was recorded on TOOL-CALL by `gptel--tool-call-set-limits'.
RESULT, a string, is cut on a character boundary and stays valid
UTF-8, since it has already been through
`gptel--sanitize-raw-bytes'.

A limit the model supplied that gptel had to change is reported
here too, see `gptel--tool-clamp-notice'."
  (let ((limit (plist-get tool-call :max-result-chars))
        (total (length result)))
    (concat
     (if (or (not (numberp limit)) (<= limit 0) (<= total limit))
         result
       (concat (substring result 0 limit)
               (gptel--tool-truncation-notice limit total)))
     (gptel--tool-clamp-notice tool-call))))

(defun gptel--process-tool-call (fsm tool-spec tool-call result)
  "Add tool RESULT to a TOOL-CALL and transition FSM if required.

TOOL-CALL is a plist with the tool :name, :args and other metadata.
TOOL-SPEC is the `gptel-tool' object, and FSM is the request state.

If all pending tool calls in the current request have finished, it
injects the results into the prompt data and transitions the FSM.

RESULT is truncated to the effective limit for the call, see
`gptel-tool-max-result-chars'.  Truncating here, and only here, keeps
the buffer block, the callback and the next request in agreement,
since all three carry this result.  The call also records its
:started, :finished, :timeout and :max-result-chars for display."
  (if (gptel--request-ended-p fsm)
      ;; An asynchronous tool can deliver its result after the request that
      ;; started it has ended -- aborted, timed out or completed.  Such a
      ;; delivery must not inject a result or transition the machine: the
      ;; request is over, and its state has to stay terminal.
      (when gptel-log-level
        (gptel--log (format "Ignoring late result for tool \"%s\": request \
has ended with state %S."
                            (plist-get tool-call :name) (gptel-fsm-state fsm))
                    "late tool result" t))
    (let* ((info (gptel-fsm-info fsm))
           (tool-result-alist (plist-get info :tool-result))
           ;; MAYBE(tool-hooks): Use plist-member for valid nil :result?
           (remaining (cl-loop for call in (plist-get info :tool-use)
                               count (not (plist-get call :result)))))
      (gptel--tool-call-set-limits tool-spec tool-call)
      (let ((result (gptel--truncate-tool-result
                     tool-call
                     (gptel--sanitize-raw-bytes (gptel--to-string result)))))
        (plist-put tool-call :finished (float-time))
        ;; FIXME(tool-hooks): If a hook has changed the tool that was called
        ;; tool-spec needs to be updated.
        (push (list tool-spec (plist-get tool-call :args) result)
              tool-result-alist)
        (plist-put info :tool-result tool-result-alist) ;for the callback
        ;; NOTE: tool-call is a member of (plist-get info :tool-use), so :tool-use
        ;; is modified by side effect.
        ;; FIXME: Make the implicit addition to :tool-use explicit
        (plist-put tool-call :result result)) ;for the LLM
      ;; Drop the call from the list of blocks whose header is being ticked.
      ;; Do this before the FSM transition below, which fills the call's block
      ;; in: a header that is still ticking would be rewritten with a count
      ;; over the duration.
      ;;
      ;; The blocks themselves are part of gptel's buffer UI, which
      ;; `gptel-request' does not need to be loaded with.
      (when (fboundp 'gptel--insert-tool-blocks)
        (gptel--insert-tool-blocks info))
      ;; The call's block stops counting now, even when other calls in the same
      ;; message are still running: its header is final as soon as the call is,
      ;; and it says what became of the call -- a duration, a timeout, an
      ;; error -- instead of the count it was left at.  The body is written
      ;; with the rest of the results, see `gptel--display-tool-results'.
      (when (fboundp 'gptel--tool-block-finish-header)
        (gptel--tool-block-finish-header tool-call))
      ;; All tools have run
      (when (<= (cl-decf remaining) 0) (gptel--fsm-transition fsm)))))

(defun gptel--tool-call-error-string (err)
  "Return a tool result string describing the error ERR.

Tool functions run inside gptel's process callbacks, so a signal from
one of them cannot reach the user.  It is reported as the result of
the tool call instead, which also lets the LLM react to it.

Errors in the same format are used for synchronous tool errors in
`gptel--handle-tool-use', so tool functions look the same to the LLM
whether or not they complete synchronously."
  (if (eq (car-safe err) 'inhibited-interaction)
      (concat "Error: this tool tried to prompt the user.  Tool calls run "
              "without user interaction, so no prompt can be answered.  Do "
              "not ask the user for input; act on the information already "
              "available.")
    (mapconcat #'gptel--to-string err " ")))

(defun gptel--tool-timeout-string (name timeout &optional fate partial)
  "Return the tool result string reporting that tool NAME timed out at TIMEOUT.

A timeout is reported to the LLM as the result of the tool call, not
as a signal and not as an aborted request, so that it can retry
differently in the next turn.

FATE says what became of the call, and defaults to `stopped':
- `stopped', the call was cancelled by the tool, so it produced no
  more output;
- `abandoned', nothing could stop it, so it is still running and
  whatever it produces will be ignored;
- `interrupted', it was a synchronous tool that Emacs interrupted in
  the middle of the call.

PARTIAL, if non-nil, is the output the call had produced when it was
stopped.  It is reported along with the timeout: a build that was
killed at the limit has usually said a great deal by then, and can be
diagnosed from that, where an empty result says nothing except that
something was too slow.  A tool provides it by returning it from its
`cancel' function, see `gptel-tool-cancel'.

The message names both ways out -- a larger limit for an operation
that legitimately needs longer, a narrower one otherwise -- since a
model that is only told to narrow a slow build will keep splitting
it instead of asking for the time it needs."
  (let* ((ceiling (gptel--tool-limit-ceiling 'timeout))
         (partial (and (stringp partial) (not (string-empty-p partial))
                       partial))
         (fate-text
          (pcase fate
            ('abandoned "and was abandoned; it is still running in the background, \
and whatever it returns will be ignored")
            ('interrupted "and was interrupted; its partial output is not available")
            (_ (if partial
                   "and was stopped; the output it produced up to then follows"
                 "and was stopped; its output was discarded"))))
         (raise-text
          (if ceiling
              (format "If it legitimately needs longer, retry with a larger timeout \
(up to %d seconds)" ceiling)
            "If it legitimately needs longer, retry with a larger timeout")))
    (concat
     (format "Error: tool \"%s\" timed out after %s seconds %s.  %s; otherwise \
narrow the command or split the work into steps that finish sooner."
             name timeout fate-text raise-text)
     (when partial (format "\n\nOutput before the timeout:\n\n%s" partial)))))

(defun gptel--tool-clamp-notice (tool-call)
  "Return a note saying which limits gptel changed for TOOL-CALL.

The model that asked for a value outside the range gptel allows is
given the value gptel used instead, so that it can tell what it is
working with.  Returns nil when nothing was clamped."
  (when-let* ((clamped (plist-get tool-call :clamped)))
    (concat
     "\n\n... [gptel: the limits you asked for are outside the range gptel \
allows, so these were used instead: "
     (mapconcat
      (lambda (entry)
        (pcase-let ((`(,kind ,requested ,applied) entry))
          (format "%s %s %s (you asked for %s)"
                  (plist-get (gptel--tool-limit-spec kind) :arg)
                  applied
                  (if (eq kind 'timeout) "seconds" "characters")
                  requested)))
      clamped ", ")
     ".]")))

(defvar gptel--current-tool-call nil
  "The tool call plist of the tool function that is running.

Bound around the call to a tool's function, and nil elsewhere.  A tool
that shows the call while it runs reads its own display from here:
`:progress-handle' is what its progress SETUP returned, see
`gptel--tool-progress-alist', and `:block-body' is where the call's
block gives it to draw, nil when the call has no block.")

(cl-defun gptel--call-tool (tool-spec arg-values deliver &optional tool-call)
  "Call TOOL-SPEC with ARG-VALUES, delivering the outcome to DELIVER.

DELIVER is called with the result of the call.  For an asynchronous
tool it is passed to the tool function as its first argument, and the
tool calls it when it finishes; for a synchronous tool it is called
with the return value here.

A signal from the tool is passed to DELIVER as an error string instead
of being allowed to propagate: tool functions are called from gptel's
process filter, where a signal would abort the filter and leave the
request waiting in the TOOL state forever.

The call is limited in time by the :timeout recorded on TOOL-CALL, see
`gptel-tool-timeout'.

- An asynchronous tool that has not delivered by then is abandoned: a
  timeout result is delivered to DELIVER, and whatever the tool
  delivers later is ignored.  This is the case even if the request
  itself was aborted in the meantime, see `gptel--process-tool-call'.
  The call is also stopped, if the tool knows how: its `cancel'
  function is called with the handle the tool function returned, see
  `gptel-tool-cancel'.  Whatever `cancel' returns is reported as the
  output produced before the timeout, so that a stopped build or test
  run is not thrown away along with the call.  A tool without a
  `cancel' function keeps running in the background, its result
  unread.
- A synchronous tool is interrupted with `with-timeout', which only
  fires when the tool gives Emacs a chance to run timers: a tool
  waiting in `sleep-for', `accept-process-output' or a network wait is
  interrupted, but one that spins in Emacs Lisp, like a runaway
  `(while t)' in a tool that evaluates code, cannot be.  Emacs itself
  is blocked in that case, and only `C-g' recovers.

The timer is cancelled on every path, including when the request is
aborted, see `gptel--cancel-tool-timers'."
  (let* ((gptel--current-tool-call tool-call)
         (name (gptel-tool-name tool-spec))
         (timeout (if tool-call
                      (plist-get tool-call :timeout)
                    ;; Called without the call plist, e.g. by a caller that
                    ;; kept the older (tool args callback) form: resolve the
                    ;; limit from the tool itself, so the call is still timed.
                    (gptel--tool-limit tool-spec nil 'timeout)))
         (asyncp (gptel-tool-async tool-spec))
         (timed (and (numberp timeout) (> timeout 0)))
         (delivered nil)
         (timer nil)
         (handle nil)
         (settle (lambda ()
                   "Take the call out of the tool's hands: mark it delivered."
                   (setq delivered t)
                   (when (timerp timer) (cancel-timer timer))
                   (when tool-call (plist-put tool-call :timer nil))))
         (finish (lambda (&rest result)
                   "Deliver RESULT to DELIVER, at most once."
                   (unless delivered
                     (funcall settle)
                     (apply deliver result))))
         (start (lambda ()
                  "Run the asynchronous tool, keeping the handle it returns."
                  (setq handle (apply (gptel-tool-function tool-spec)
                                      finish arg-values))
                  (when tool-call
                    (plist-put tool-call :handle handle)
                    (plist-put tool-call :cancel (gptel-tool-cancel tool-spec)))
                  handle))
         (on-timeout (lambda ()
                       "Abandon the call and report the timeout."
                       (unless delivered
                         ;; Settle first: stopping the call below can make the
                         ;; tool's sentinel fire, and its late delivery must not
                         ;; be the result that reaches DELIVER.
                         (funcall settle)
                         (let* ((cancel (gptel-tool-cancel tool-spec))
                                ;; Stop what the tool left running, and keep
                                ;; whatever it can salvage of the output: a
                                ;; tool that can stop its call can usually say
                                ;; what the call produced before it stopped,
                                ;; see `gptel-tool-cancel'.
                                (partial
                                 (when (and cancel handle)
                                   (with-demoted-errors
                                       "gptel: could not stop a tool call: %S"
                                     (funcall cancel handle)))))
                           (when tool-call
                             (plist-put tool-call :timed-out t)
                             ;; A timeout is an error result, so that backends
                             ;; that distinguish the two (Anthropic) mark it as
                             ;; such.
                             (plist-put tool-call :error t)
                             ;; The call is stopped, nothing is left to cancel.
                             (plist-put tool-call :handle nil))
                           (apply deliver
                                  (list
                                   (gptel--tool-timeout-string
                                    name timeout
                                    (cond ((not asyncp) 'interrupted)
                                          (cancel 'stopped)
                                          (t 'abandoned))
                                    partial))))))))
    (condition-case err
        (cond
         ((not timed)
          (if asyncp
              (funcall start)
            (funcall finish (apply (gptel-tool-function tool-spec) arg-values))))
         (asyncp
          (setq timer (run-at-time timeout nil on-timeout))
          (when tool-call (plist-put tool-call :timer timer))
          (funcall start))
         (t                              ;Synchronous, interruptible
          (with-timeout (timeout (funcall on-timeout))
            (funcall finish (apply (gptel-tool-function tool-spec) arg-values)))))
      (error
       ;; A tool that signals has no result of its own either: the call ends
       ;; with an error string in its place.  Recorded on the call so that
       ;; its block says so in its header, see `gptel--tool-call-outcome'.
       (when tool-call (plist-put tool-call :failed t))
       (funcall finish (gptel--tool-call-error-string err))))))

(defvar gptel--tool-call-approve-prompts nil
  "Non-nil while a tool call runs under the `approve' prompt policy.

The advice below is installed once and left in place; it does nothing
unless this is non-nil, which `gptel--call-with-approved-prompts'
binds for the duration of a tool call.")

(defun gptel--approve-yes (orig &rest args)
  "Answer yes instead of asking, while a tool call runs.
Otherwise call ORIG with ARGS."
  (if gptel--tool-call-approve-prompts t (apply orig args)))

(defun gptel--approve-no (orig &rest args)
  "Answer nil instead of asking, while a tool call runs.
Nil means \"go ahead\" for `ask-user-about-supersession-threat' and
`ask-user-about-lock'.  Otherwise call ORIG with ARGS."
  (if gptel--tool-call-approve-prompts nil (apply orig args)))

(defun gptel--approve-first-answer (orig prompt answers &rest args)
  "Pick the first of ANSWERS, while a tool call runs.
Otherwise call ORIG with PROMPT, ANSWERS and ARGS."
  (if gptel--tool-call-approve-prompts
      (caar answers)                    ;`read-answer' returns the long answer
    (apply orig prompt answers args)))

(defun gptel--approve-first-choice (orig prompt choices &rest args)
  "Pick the first of CHOICES, while a tool call runs.
Otherwise call ORIG with PROMPT, CHOICES and ARGS."
  (if gptel--tool-call-approve-prompts
      (car choices)                     ;`read-multiple-choice' returns the entry
    (apply orig prompt choices args)))

(defun gptel--approve-first-char (orig prompt chars &rest args)
  "Pick the first of CHARS, while a tool call runs.
Otherwise call ORIG with PROMPT, CHARS and ARGS."
  (if gptel--tool-call-approve-prompts (car chars)
    (apply orig prompt chars args)))

(defun gptel--approve-decline (orig &rest args)
  "Decline instead of reading a key, while a tool call runs.
`read-key' honours neither `inhibit-interaction' nor `use-dialog-box',
so leaving it alone would block.  Otherwise call ORIG with ARGS."
  (if gptel--tool-call-approve-prompts ?n (apply orig args)))

(defun gptel--install-prompt-approvals ()
  "Install the advice used by the `approve' prompt policy.

The functions involved are named in the tools themselves, so they have
to be advised globally rather than bound locally; each advice is inert
unless `gptel--tool-call-approve-prompts' is non-nil.  That variable is
only bound around a tool call, which is the only time this matters.

Advising a primitive makes Emacs compile a trampoline for it, which
can fail if the native compiler is unavailable; that is not fatal, as
a policy of `approve' degrades to `inhibit' for the functions whose
advice could not be installed."
  (dolist (spec '((y-or-n-p . gptel--approve-yes)
                  (yes-or-no-p . gptel--approve-yes)
                  (kill-buffer--possibly-save . gptel--approve-yes)
                  (ask-user-about-supersession-threat . gptel--approve-no)
                  (ask-user-about-lock . gptel--approve-no)
                  (read-answer . gptel--approve-first-answer)
                  (read-multiple-choice . gptel--approve-first-choice)
                  (read-char-choice . gptel--approve-first-char)
                  (read-key . gptel--approve-decline)))
    (unless (advice-member-p (cdr spec) (car spec))
      (with-demoted-errors "gptel-tool-call-prompt-policy: %S"
        (advice-add (car spec) :around (cdr spec))))))

(defun gptel--call-with-approved-prompts (func)
  "Call FUNC with Emacs' confirmation prompts answered in advance.

This is the `approve' setting of `gptel-tool-call-prompt-policy'.
`y-or-n-p', `yes-or-no-p' and `kill-buffer--possibly-save' answer
yes, which is what lets a tool create a missing directory or discard
a buffer it modified.  `ask-user-about-supersession-threat' and
`ask-user-about-lock' answer nil, which is how those two say \"go
ahead\".  The multiple-choice readers pick their first choice and
`read-key' declines.

Interaction is inhibited as a backstop for prompts a tool can open
that cannot be answered in advance, such as `read-string': those
signal, and the signal reaches the LLM as the tool result instead of
hanging Emacs."
  (gptel--install-prompt-approvals)
  (let ((gptel--tool-call-approve-prompts t)
        (inhibit-interaction t)
        (use-dialog-box nil)
        (y-or-n-p-use-read-key nil)
        (read-char-choice-use-read-key nil))
    (funcall func)))

(defun gptel--invoke-tool (tool-spec arg-values deliver &optional tool-call)
  "Invoke TOOL-SPEC with ARG-VALUES, delivering the outcome to DELIVER.

DELIVER is called with the result of the tool call, see
`gptel--call-tool'.

TOOL-CALL, when given, is the plist describing this call, whose :args
carry the model's arguments.  The effective :timeout and
:max-result-chars of the call are resolved and recorded on it, along
with its :started time if it has none, so the request carries the
numbers it is actually using, and so that a late result can be
truncated and reported correctly.

User prompts a tool might raise are handled according to
`gptel-tool-call-prompt-policy', which see: they are answered, made
to signal, or left alone."
  (when tool-call (gptel--tool-call-mark-start tool-spec tool-call))
  (pcase gptel-tool-call-prompt-policy
    ('approve
     (gptel--call-with-approved-prompts
      (lambda () (gptel--call-tool tool-spec arg-values deliver tool-call))))
    ('inhibit
     ;; `read-key' is exempt from `inhibit-interaction', so the options that
     ;; make `y-or-n-p' and `read-char-choice' read a raw key instead of
     ;; prompting are turned off as well: with them on, both would block in
     ;; `read-key' forever.
     (let ((inhibit-interaction t)
           (use-dialog-box nil)
           (y-or-n-p-use-read-key nil)
           (read-char-choice-use-read-key nil))
       (gptel--call-tool tool-spec arg-values deliver tool-call)))
    (_ (gptel--call-tool tool-spec arg-values deliver tool-call))))

(defun gptel--log-ended-request (fsm &optional what)
  "Log that WHAT arrived for FSM's request, which has already ended.

Such an arrival is an asynchronous tool delivering its result, or a
tool call being dispatched, after the request was aborted, timed out
or completed.  It is ignored, see `gptel--process-tool-call'."
  (when gptel-log-level
    (gptel--log (format "Ignoring late %s: the request ended in state %S."
                        (or what "event") (gptel-fsm-state fsm))
                "late tool event" t)))

(defun gptel--handle-tool-use (fsm)
  "Run tool calls captured in FSM, and advance the state machine with the results."
  (if (gptel--request-ended-p fsm)
      ;; A tool call reaching here after the request has ended must not be run:
      ;; nothing would deliver its result, and the state has to stay terminal.
      ;; Only a late delivery gets here, see `gptel--process-tool-call'.
      (gptel--log-ended-request fsm "tool call")
    (if-let* ((info (gptel-fsm-info fsm))
              (backend (plist-get info :backend))
              ;; This function might run many times, so only act on the remaining tool calls.
              (tool-use (cl-remove-if (lambda (tc) (plist-get tc :result))
                                      (plist-get info :tool-use))))
        (with-current-buffer (plist-get info :buffer)
          (let ((pending-calls))
            (mapc                       ; Construct function calls
             (lambda (tool-call)
               (letrec ((args (plist-get tool-call :args))
                        (name (plist-get tool-call :name))
                        (tool-spec (cl-find-if (lambda (ts) (equal (gptel-tool-name ts) name))
                                               (plist-get info :tools)))
                        (process-tool-result (apply-partially #'gptel--process-tool-call
                                                              fsm tool-spec tool-call)))
                 (if (null tool-spec)
                     (if (equal name gptel--ersatz-json-tool) ;Could be a JSON response
                         (progn ;Handle structured JSON output supplied as tool call
                           (funcall (plist-get info :callback)
                                    (gptel--json-encode (plist-get tool-call :args)) info)
                           (plist-put info :tool-use ;Remove this tool call from the list
                                      (cl-remove-if (lambda (tc) (equal (plist-get tc :name)
                                                                 gptel--ersatz-json-tool))
                                                    (plist-get info :tool-use)))
                           (when (plist-get info :stream)
                             (funcall (plist-get info :callback) t info)))
		       (message "Unknown tool called by model: %s" name)
                       ;; Nothing was dispatched, so there is no block to
                       ;; fill: this says so in the one inserted with the
                       ;; result, see `gptel--tool-call-outcome'.
                       (plist-put tool-call :failed t)
                       (funcall process-tool-result
                                (format "Error: Tool '%s' is not available. Available tools: %s"
                                        name (mapconcat #'gptel-tool-name
                                                        (plist-get info :tools) ", "))))
                   (let ((confirm))     ;Check if tool requires confirmation
                     (cond  ;:confirm in tool-call (from hooks) takes precedence
                      ((and-let* ((call-confirm (plist-member tool-call :confirm)))
                         (prog1 t (setq confirm (cadr call-confirm)))))
                      ((and gptel-confirm-tool-calls ;global and tool-specific setting
                            (or (eq gptel-confirm-tool-calls t) ;always confirm, or
                                (and-let* ((confirm (gptel-tool-confirm tool-spec)))
                                  (or (not (functionp confirm))
                                      (apply confirm (gptel--map-tool-args tool-spec args))))))
                       (setq confirm t)))
                     (cond
                      ;; Confirmation needs the user, who cannot be reached from
                      ;; here.  Report the reason to the LLM instead of blocking
                      ;; on a prompt inside a process filter.
                      ((and confirm inhibit-interaction)
                       (funcall process-tool-result
                                (concat "Error: Tool '" name "' requires confirmation "
                                        "from the user, but interaction is inhibited "
                                        "in this session.  Do not call tools that "
                                        "need confirmation.")))
                      ;; To send to callback for confirmation.  The tool call
                      ;; plist travels with the call so that its limits can be
                      ;; resolved and recorded when it is finally run, see
                      ;; `gptel--accept-tool-calls'.
                      (confirm (push (list tool-spec args process-tool-result tool-call)
                                     pending-calls))
                      ;; Run the tool
                      (t (gptel--tool-call-mark-start tool-spec tool-call)
                         ;; The call's block is inserted before the tool runs,
                         ;; so that a synchronous one is shown while it runs,
                         ;; see `gptel--insert-tool-block'.
                         (when (fboundp 'gptel--insert-tool-blocks)
                           (gptel--insert-tool-blocks info))
                         (gptel--invoke-tool
                          tool-spec (gptel--map-tool-args tool-spec args)
                          process-tool-result tool-call)))))))
             tool-use)
            (when pending-calls
              (plist-put info :tool-pending t)
              (funcall (plist-get info :callback)
                       (cons 'tool-call pending-calls) info))))
      ;; No tool calls left to run: either there are none, or they have all been
      ;; run already (e.g. by a `gptel-pre-tool-call-functions' hook that supplied
      ;; a :result).  `gptel--process-tool-call' transitions the FSM as each call
      ;; finishes, so without a transition here the request would stall in the
      ;; TOOL state forever.
      (gptel--fsm-transition fsm))))

(defun gptel--map-tool-args (tool-spec args)
  "Create a tool call argument list from TOOL-SPEC and ARGS.

TOOL-SPEC is a `gptel-tool' and ARGS is a plist of arguments for a tool
call.  The argument list is suitable for supplying to the tool function.

Only the arguments in TOOL-SPEC's own ARGS are collected, in that
order.  ARGS can also carry the universal arguments gptel advertises,
`timeout' and `max_output_chars' (see `gptel-tool-universal-args'), or
anything else the model added: they are consumed by gptel and never
reach the tool function, which has a fixed arity.  A tool that declares
one of those names in its own ARGS gets it here as usual."
  (mapcar
   (lambda (arg)
     (let ((key (intern (concat ":" (plist-get arg :name)))))
       (plist-get args key)))
   (gptel-tool-args tool-spec)))

(defun gptel--handle-tool-result (fsm)
  "Handle the results of tool execution in FSM.

Inject tool results into into the prompt data (for the LLM), run the
callback (for the user), and transition the request state.

Nothing is done if the request has already ended: the results would
be injected into a conversation that is no longer being continued."
  (unless (gptel--request-ended-p fsm)
    (let ((info (gptel-fsm-info fsm)))
      (gptel--inject-prompt
       (plist-get info :backend) (plist-get info :data)
       (gptel--parse-tool-results (plist-get info :backend)
                                  (plist-get info :tool-use)))
      (funcall (plist-get info :callback)
               (cons 'tool-result (plist-get info :tool-result)) info))
    (gptel--fsm-transition fsm)))

(defun gptel--handle-post (fsm)
  "Run cleanup for `gptel-request' with FSM.

The `:post' functions of the request are run one at a time, so that one
that signals cannot stop the others.  This runs in a terminal state
handler, where a failure can be reported but not retried, and where the
rest of the handler -- the next function in the handler list, and the
terminal state itself -- must still be reached."
  (gptel--stop-tool-blocks (gptel-fsm-info fsm))
  (when-let* ((info (gptel-fsm-info fsm))
              (post (plist-get info :post)))
    (mapc (lambda (f)
            (with-demoted-errors "gptel: post-request function failed: %S"
              (funcall f info)))
          post)))

;;;; State machine predicates
;; Predicates used to find the next state to transition to, see
;; `gptel-request--transitions'.

(defun gptel--error-p (info)
  "Return non-nil if INFO contains an error."
  (plist-get info :error))

(defun gptel--tool-use-p (info)
  "Return non-nil if INFO contains pending tool calls."
  (plist-get info :tool-use))

(defun gptel--tool-result-p (info)
  "Return non-nil if INFO contains tool results."
  (plist-get info :tool-result))


;;; Send gptel requests
(cl-defun gptel-request
    (&optional prompt &key callback
               (buffer (current-buffer))
               position context dry-run
               (stream nil) (in-place nil)
               (system gptel-system-prompt)
               schema transforms (fsm (gptel-make-fsm)))
  "Request a response from the `gptel-backend' for PROMPT.

The request is asynchronous, this function returns immediately.

If PROMPT is
- a string, it is used to create a full prompt suitable for
  sending to the LLM.
- A list of strings, it is interpreted as a conversation, i.e. a
  series of alternating user prompts and LLM responses.
  (\"user msg 1\" \"llm msg 1\" \"user msg 2\" \"llm msg 2\" ...)
- nil but region is active, the region contents are used.
- nil, the current buffer's contents up to (point) are used.
  Previous responses from the LLM are identified as responses.

Keyword arguments:

CALLBACK, if supplied, is a function of two arguments, called
with the RESPONSE (usually a string) and INFO (a plist):

 (funcall CALLBACK RESPONSE INFO)

RESPONSE is

- A string if the request was successful
- nil if there was no response or an error.

These are the only two cases you typically need to consider,
unless you need to clean up after aborted requests, use LLM
tools, handle \"reasoning\" content specially or stream
responses (see STREAM).  In these cases, RESPONSE can be

- The symbol `abort' if the request is aborted, see `gptel-abort'.

- A cons cell of the form

  (tool-call . ((TOOL ARGS CB) ...))

  where TOOL is a gptel-tool struct, ARGS is a plist of
  arguments, and CB is a function for handling the results.  You
  can call CB with the result of calling the tool to continue the
  request.

- A cons cell of the form

  (tool-result . ((TOOL ARGS RESULT) ...))

  where TOOL is a gptel-tool struct, ARGS is a plist of
  arguments, and RESULT was returned from calling the tool
  function.

- A cons cell of the form

  (reasoning . text)

  where text is the contents of the reasoning block.  (Also see
  STREAM if you are using streaming.)

See `gptel--insert-response' for an example callback handling all
cases.

The INFO plist has (at least) the following keys:
:data         - The request data included with the query
:position     - marker where the response will (nominally) be inserted.
                Of course, the insertion is left to the CALLBACK.
:buffer       - The buffer current when the request was sent,
                unless BUFFER is specified.
:status       - Short string describing the result of the request,
                including possible HTTP errors.

Example of a callback that messages the user with the response
and info:

 (lambda (response info)
  (if (stringp response)
      (let ((posn (marker-position (plist-get info :position)))
            (buf  (buffer-name (plist-get info :buffer))))
        (message \"Response for request from %S at %d: %s\"
                 buf posn response))
    (message \"gptel-request failed with message: %s\"
             (plist-get info :status))))

Or, for just the response:

 (lambda (response _)
  ;; Do something with response
  (message (rot13-string response)))

If CALLBACK is omitted, the response is inserted at the point the
request was sent.

STREAM is a boolean that determines if the response should be
streamed, as in `gptel-stream'.  If the model or the backend does
not support streaming, this will be ignored.

When streaming responses

- CALLBACK will be called repeatedly with each RESPONSE text
  chunk (a string) as it is received.
- When the HTTP request ends successfully, CALLBACK will be
  called with a RESPONSE argument of t to indicate success.
- Similarly, CALLBACK will be called with
  (reasoning . text-chunk) for each reasoning chunk, and
  (reasoning . t) to indicate the end of the reasoning block.

BUFFER and POSITION are the buffer and position (integer or
marker) at which the response is inserted.  If a CALLBACK is
specified, no response is inserted and these arguments are
ignored, but they are still available in the INFO plist passed
to CALLBACK for you to use.

BUFFER defaults to the current buffer, and POSITION to the value
of (point) or (region-end), depending on whether the region is
active.

CONTEXT is any additional data needed for the callback to run. It
is included in the INFO argument to the callback.
Note: This is intended for storing Emacs state to be used by
CALLBACK, and unrelated to the context supplied to the LLM.

SYSTEM is the system message or extended chat directive sent to
the LLM.  This can be a string, a list of strings or a function
that returns either; see `gptel-directives' for more
information. If SYSTEM is omitted, the value of
`gptel-system-prompt' in the current buffer is used.

The following keywords are mainly for internal use:

IN-PLACE is a boolean used by the default callback when inserting
the response to determine if delimiters are needed between the
prompt and the response.

If DRY-RUN is non-nil, do not send the request.  Construct and
return a state machine object that can be introspected and
resumed.

TRANSFORMS is a list of functions used to transform the prompt or query
parameters dynamically.  Each function is called in a temporary buffer
containing the prompt to be sent, and can conditionally modify this
buffer.  This can include changing the (buffer-local) values of the
model, backend or system prompt, or augmenting the prompt with
additional information (such as from a RAG engine).

- Synchronous transformers are called with zero or one argument, the
  state machine for the request.

- Asynchronous transformers are called with two arguments, a callback
  and the state machine.  It should run the callback after finishing its
  transformation.

See `gptel-prompt-transform-functions' for more.

If provided, SCHEMA forces the LLM to generate JSON output.  Its value
is a JSON schema, which can be provided as
- an elisp object, a nested plist structure.
- A JSON schema serialized to a string
- A shorthand object/array description, see `gptel--dispatch-schema-type'.
See the manual or the wiki for examples.

Note: SCHEMA is presently experimental and subject to change, and not
all providers support structured output.

FSM is the state machine driving the request.  This can be used
to define a custom request control flow, see `gptel-fsm' for
details.  You can safely ignore this -- FSM is an unstable
feature and subject to change.

Note:

1. This function is not fully self-contained.  Consider
let-binding the parameters `gptel-backend', `gptel-model',
`gptel-use-tools' and `gptel-use-context' around calls to it as
required.

2. The return value of this function is a state machine that may
be used to rerun or continue the request at a later time."
  (declare (indent 1))
  ;; TODO Remove this check in version 1.0
  (gptel--sanitize-model)
  (let* ((start-marker
          (cond
           ((null position)
            (if (use-region-p)
                (set-marker (make-marker) (region-end))
              (gptel--at-word-end (point-marker))))
           ((markerp position) position)
           ((integerp position)
            (set-marker (make-marker) position buffer))))
         (gptel-system-prompt system) ;Required for copying into the prompt buffer
         (gptel--schema schema)
         (prompt-buffer
          (cond                       ;prompt from buffer or explicitly supplied
           ((null prompt)           ;Send text up to end of word (for evil-mode users)
            (with-current-buffer buffer
              (gptel--create-prompt-buffer (gptel--at-word-end (point)))))
           ((stringp prompt)
            (gptel--with-buffer-copy buffer nil nil
              (insert prompt)
              (setq major-mode 'fundamental-mode) ;Avoid mode-specific behavior
              (current-buffer)))
           ((and (plistp prompt) (keywordp (car prompt))) ;Elisp-encoded JSON, send as-is
            (gptel--with-buffer-copy buffer nil nil
              ;; FIXME(systemone): gptel-request unfortunately requires a :data
              ;; buffer.  Find a way to avoid this prin1/read round trip.
              (let ((print-level nil) (print-length nil))
                (prin1 prompt (current-buffer)))
              (setq major-mode 'lisp-data-mode) ;For the parser to distinguish type
              (current-buffer)))
           ((consp prompt)
            ;; (gptel--parse-list gptel-backend prompt)
            (gptel--with-buffer-copy buffer nil nil
              ;; TEMP Decide on the annotated prompt-list format
              (gptel--parse-list-and-insert prompt)
              (setq major-mode 'fundamental-mode) ;Avoid mode-specific behavior
              (current-buffer)))))
         (info (list :data prompt-buffer
                     :buffer buffer
                     :position start-marker)))
    (when transforms (plist-put info :transforms transforms))
    ;; Evaluate function valued system prompts in the request buffer, but then
    ;; set it in the prompt construction buffer
    (when-let* ((system (buffer-local-value 'gptel-system-prompt prompt-buffer))
                ((functionp system)))
      (let ((system-list (with-current-buffer buffer
                           (gptel--parse-directive system 'raw))))
        (with-current-buffer prompt-buffer ;and then set the result in the prompt buffer
          (setq gptel-system-prompt        ;guaranteed to be buffer-local
                ;; Retain single-part system messages as strings to avoid surprises
                ;; when applying presets
                (if (cdr system-list) system-list (car system-list))))))
    (when stream (plist-put info :stream stream))
    ;; This context should not be confused with the context aggregation context!
    (when callback (plist-put info :callback callback))
    (when context (plist-put info :context context))
    (when in-place (plist-put info :in-place in-place))
    ;; Add info to state machine context
    (when dry-run (plist-put info :dry-run dry-run))
    (setf (gptel-fsm-info fsm) info))

  ;; TEMP: Augment in separate let block for now.  Are we overcapturing?
  ;; FIXME(augment): Call augmentors with INFO, not FSM
  (let ((info (gptel-fsm-info fsm)))
    (with-current-buffer (plist-get info :data)
      (setq-local gptel-prompt-transform-functions (plist-get info :transforms))
      ;; Preset has highest priority because it can change prompt-transform-functions
      (when (memq 'gptel--transform-apply-preset gptel-prompt-transform-functions)
        (gptel--transform-apply-preset fsm)
        (setq gptel-prompt-transform-functions ;avoid mutation, copy transforms
              (remq 'gptel--transform-apply-preset gptel-prompt-transform-functions)))
      (let ((augment-total              ;act like a hook, count total
             (if (memq t gptel-prompt-transform-functions)
                 (length
                  (setq gptel-prompt-transform-functions
                        (nconc (remq t gptel-prompt-transform-functions)
                               (default-value 'gptel-prompt-transform-functions))))
               (length gptel-prompt-transform-functions)))
            (augment-idx 0))
        (if (null gptel-prompt-transform-functions)
            (gptel--realize-query fsm)
          ;; FIXME(request-lib): Cannot use gptel--update-status from this file
          ;; (with-current-buffer (plist-get info :buffer) ;Apply prompt transformations
          ;;   (gptel--update-status " Augmenting..." 'mode-line-emphasis))

          ;; FIXME(augment): This needs to be converted into a linear callback
          ;; chain to avoid race conditions with multiple async augmentors.
          (run-hook-wrapped
           'gptel-prompt-transform-functions
           (lambda (func fsm-arg)
             (with-current-buffer (plist-get info :data)
               (goto-char (point-max))
               (if (= (car (func-arity func)) 2) ;async augmentor
                   (funcall func (lambda ()
                                   (cl-incf augment-idx)
                                   (when (>= augment-idx augment-total) ;All augmentors have run
                                     (gptel--realize-query fsm-arg)))
                            fsm-arg)
                 (if (= (car (func-arity func)) 0)
                     (funcall func)
                   (funcall func fsm-arg)) ;sync augmentor
                 (cl-incf augment-idx)
                 (when (>= augment-idx augment-total) ;All augmentors have run
                   (gptel--realize-query fsm-arg))))
             nil)           ;always return nil so run-hook-wrapped doesn't abort
           fsm)))))
  fsm)

(defun gptel--realize-query (fsm)
  "Realize the query payload for FSM from its prompt buffer.

Initiate the request when done."
  (let ((info (gptel-fsm-info fsm)))
    (with-current-buffer (plist-get info :data)
      (let* ((directive (gptel--parse-directive gptel-system-prompt 'raw))
             ;; DIRECTIVE contains both the system message and the template prompts
             (gptel-system-prompt
              (unless (gptel--model-capable-p 'nosystem) (car directive)))
             ;; TODO(tool) Limit tool use to capable models after documenting :capabilities
             ;; (gptel-use-tools (and (gptel--model-capable-p 'tool-use) gptel-use-tools))
             (stream (and (plist-get info :stream) gptel-use-curl gptel-stream
                          ;; Check model-specific request-params for streaming preference
                          (let* ((model-params (gptel--model-request-params gptel-model))
                                 (stream-spec (plist-get model-params :stream)))
                            ;; If not present, there is no model-specific preference
                            (or (not (memq :stream model-params))
                                ;; If present, it must not be :json-false or nil
                                (and stream-spec (not (eq stream-spec :json-false)))))
                          ;; Check backend-specific streaming settings
                          (gptel-backend-stream gptel-backend)))
             (gptel-stream stream)
             (full-prompt))
        (when (cdr directive)       ; prompt constructed from directive/template
          (save-excursion (goto-char (point-min))
                          (gptel--parse-list-and-insert (cdr directive))))
        (goto-char (point-max))
        (setq full-prompt (gptel--parse-buffer ;prompt from buffer or explicitly supplied
                           gptel-backend (and gptel--num-messages-to-send
                                              (* 2 gptel--num-messages-to-send))))
        ;; Inject media chunks into the first user prompt if required.  Media
        ;; chunks are always included with the first user message,
        ;; irrespective of the preference in `gptel-use-context'.  This is
        ;; because media cannot be included (in general) with system messages.
        ;; TODO(augment): Find a way to do this in the prompt-buffer?
        (when (and gptel-context gptel-use-context (gptel--model-capable-p 'media))
          (gptel--inject-media gptel-backend full-prompt))
        (unless stream (cl-remf info :stream))
        (plist-put info :backend gptel-backend)
        (plist-put info :model gptel-model)
        (when gptel-include-reasoning   ;Required for next-request-only scope
          (plist-put info :include-reasoning gptel-include-reasoning))
        (when (and gptel-use-tools gptel-tools)
          (plist-put info :tools gptel-tools))
        (plist-put info :data
                   (gptel--request-data gptel-backend full-prompt)))
      (kill-buffer (current-buffer)))
    ;; INIT -> WAIT
    (unless (plist-get info :dry-run)
      (gptel--fsm-transition fsm)
      (when gptel-request-timeout (gptel--set-request-timeout fsm)))
    fsm))

(defun gptel--set-request-timeout (fsm)
  "Abort FSM's request if it is still running after `gptel-request-timeout'.

The timer is one-shot: it fires once per request, and does nothing if
the request has finished by then."
  (run-at-time gptel-request-timeout nil #'gptel--timeout-request fsm))

(defun gptel--timeout-request (fsm)
  "Abort FSM's request, which has exceeded `gptel-request-timeout'.

This is the same as aborting the request with `gptel-abort', except
that the request is aborted even when it is not tracked in
`gptel--request-alist' (for example while it is still being set up)."
  (when (memq (gptel-fsm-state fsm) '(INIT WAIT TYPE TOOL TRET))
    (let ((info (gptel-fsm-info fsm)))
      (unless (plist-get info :error)
        (plist-put info :error
                   (format "Request timed out after %s seconds.  To change \
the limit, see `gptel-request-timeout'." gptel-request-timeout)))
      (plist-put info :status "Request timed out")
      ;; The request ends in ABRT, the same as an abort, but it is not one:
      ;; a limit fired.  The blocks of the calls it had running say which of
      ;; the two stopped them, see `gptel--tool-call-outcome', so that the
      ;; reader and the model are not told the user gave up when a timer did.
      (plist-put info :request-timed-out t)
      (with-demoted-errors "Callback error: %S"
        (let ((callback (plist-get info :callback)))
          (when (functionp callback) (funcall callback 'abort info))))
      ;; Kill the process, if any, and stop tracking the request
      (dolist (proc (cl-loop for entry in gptel--request-alist
                             when (eq (cadr entry) fsm) collect (car entry)))
        (ignore-errors (delete-process proc))
        (setf (alist-get proc gptel--request-alist nil 'remove) nil))
      (gptel--fsm-transition fsm 'ABRT)
      (message "Aborted gptel request in buffer %s after %s seconds"
               (if-let* ((buf (plist-get info :buffer)))
                   (buffer-name buf)
                 "unknown")
               gptel-request-timeout))))

(defun gptel-abort (buf)
  "Stop any active gptel process associated with buffer BUF.

BUF defaults to the current buffer."
  (interactive (list (current-buffer)))
  (when-let* ((proc-attrs
               (cl-find-if
                (lambda (entry)
                  ;; each entry has the form (PROC . (FSM ABORT-FN))
                  (eq (thread-first (cadr entry) ; FSM
                                    (gptel-fsm-info)
                                    (plist-get :buffer))
                      buf))
                gptel--request-alist))
              (proc (car proc-attrs))
              (fsm (cadr proc-attrs))
              (info (gptel-fsm-info fsm))
              (abort-fn (cddr proc-attrs)))
    ;; Run :callback with abort signal
    (with-demoted-errors "Callback error: %S"
      (and-let* ((cb (plist-get info :callback))
                 ((functionp cb)))
        (funcall cb 'abort info)))
    (funcall abort-fn)
    (setf (alist-get proc gptel--request-alist nil 'remove) nil)
    (gptel--fsm-transition fsm 'ABRT)
    (message "Stopped gptel request in buffer %S" (buffer-name buf))))


;;; Prompt creation
(defun gptel--create-prompt-buffer (&optional prompt-end)
  "Return a buffer with the conversation prompt to be sent.

If the region is active limit the prompt text to the region contents.
Otherwise the prompt text is constructed from the contents of the
current buffer up to point, or PROMPT-END if provided."
  (save-excursion
    (save-restriction
      (let ((buf (current-buffer)))
        (cond
         ((derived-mode-p 'org-mode)
          (require 'gptel-org)
          ;; Also handles regions in Org mode
          (gptel-org--create-prompt-buffer prompt-end))
         ((use-region-p)
          (let ((rb (region-beginning)) (re (region-end)))
            (gptel--with-buffer-copy buf rb re
              (current-buffer))))
         (t (unless prompt-end (setq prompt-end (point)))
            (gptel--with-buffer-copy buf (point-min) prompt-end
              (current-buffer))))))))

(defun gptel--create-prompt (&optional prompt-end)
  "Return a full conversation prompt from the contents of this buffer.

If `gptel--num-messages-to-send' is set, limit to that many
recent exchanges.

If PROMPT-END (a marker) is provided, end the prompt contents
there.  This defaults to (point)."
  (with-current-buffer (gptel--create-prompt-buffer prompt-end)
    (unwind-protect
        (gptel--parse-buffer
         gptel-backend (and gptel--num-messages-to-send
                            (* 2 gptel--num-messages-to-send)))
      (kill-buffer (current-buffer)))))

(make-obsolete 'gptel--create-prompt 'gptel--create-prompt-buffer
               "0.9.9")

(cl-defgeneric gptel--parse-buffer (backend max-entries)
  "Parse current buffer backwards from point and return a list of prompts.

BACKEND is the LLM backend in use.

MAX-ENTRIES is the number of queries/responses to include for
contexbt.")

(defun gptel--parse-list-and-insert (prompts)
  "Insert PROMPTS, a list of messages into the current buffer.

Propertize the insertions in a format gptel can parse into a
conversation.

PROMPTS is typically the input to `gptel-request', either a list of strings
representing a conversation with alternate prompt/response turns, or a list of
lists with explicit roles (prompt/response/tool).

See `gptel-request' for the former.  Support for the latter format is
experimental."
  (if (stringp (car prompts))           ; Simple format, list of strings
      (cl-loop for text in prompts
               for response = nil then (not response)
               when text
               if response
               do (insert gptel-response-separator
                          (propertize text 'gptel 'response)
                          gptel-response-separator)
               else do (insert text))
    (dolist (entry prompts)             ; Advanced format, list of lists
      (pcase entry
        (`(prompt . ,msg) (insert (or (car-safe msg) msg)))
        (`(response . ,msg)
         (insert gptel-response-separator
                 (propertize (or (car-safe msg) msg) 'gptel 'response)))
        (`(tool . ,call)
         (insert gptel-response-separator
                 (propertize
                  (concat
                   (prin1-to-string `( :name ,(plist-get call :name)
                                       :args ,(plist-get call :args)))
                   "\n\n" (plist-get call :result))
                  'gptel `(tool . ,(plist-get call :id)))))))))

(cl-defgeneric gptel--parse-list (backend prompt-list)
  "Parse PROMPT-LIST and return a list of prompts for BACKEND.

PROMPT-LIST is interpreted as a conversation, i.e. an alternating
series of user prompts and LLM responses.  The returned structure
is suitable for including in the request payload.

BACKEND is the LLM backend in use.")

(cl-defgeneric gptel--parse-media-links (mode beg end)
  "Find media links between BEG and END.

MODE is the major-mode of the buffer.

Returns a plist where each entry is of the form
  (:text \"some text\")
or
  (:media \"media uri or file path\")."
  (ignore mode)                         ;byte-compiler
  (list `(:text ,(buffer-substring-no-properties
                  beg end))))

(declare-function markdown-link-at-pos "ext:markdown-mode")
(declare-function mailcap-file-name-to-mime-type "mailcap")

(defsubst gptel-markdown--validate-link (link)
  "Validate a Markdown LINK as sendable under the current gptel settings.

Return a form (validp link-type path . REST), where REST is a list
explaining why sending the link is not supported by gptel.  Only the
first nil value in REST is guaranteed to be correct."
  (let ((mime))
    (if-let* ((path (nth 3 link))
              (prefix (or (string-search "://" path) 0))
              (link-type (if (= prefix 0) "file" (substring path 0 prefix)))
              (path (if (and (equal link-type "file") (> prefix 0))
                        (substring path (+ prefix 3)) path))
              (resource-type
               (or (and (equal link-type "file") 'file)
                   (and (gptel--model-capable-p 'url)
                        (member link-type '("http" "https" "ftp")) 'url)))
              (user-check (funcall gptel-markdown-validate-link link))
              (readablep (or (eq resource-type 'url) ;Assume URLs are reachable
                             (file-remote-p default-directory)
                             (file-remote-p path)
                             (file-readable-p path)))
              (mime-valid
               (if (or (eq resource-type 'url)
                       (with-memoization
                           (alist-get (expand-file-name path)
                                      gptel--link-type-cache
                                      nil nil #'string=)
                         (gptel--file-binary-p path)))
                   (progn (setq mime (mailcap-file-name-to-mime-type path))
                          (gptel--model-mime-capable-p mime))
                 t)))
        (list t link-type path resource-type user-check readablep mime-valid mime)
      (list nil link-type path resource-type user-check readablep mime-valid mime))))

(cl-defmethod gptel--parse-media-links ((_mode (eql 'markdown-mode)) beg end)
  "Parse text and actionable links between BEG and END.

Return a list of the form
 ((:text \"some text\")
  (:media \"/path/to/media.png\" :mime \"image/png\")
  (:text \"More text\"))
for inclusion into the user prompt for the gptel request."
  (let ((parts) (from-pt))
    (save-excursion
      (setq from-pt (goto-char beg))
      (while (re-search-forward gptel-markdown--link-regex end t)
        (let* ((link-at-pt (markdown-link-at-pos (point)))
               (link-status (gptel-markdown--validate-link link-at-pt)))
          (cl-destructuring-bind
              (valid type path resource-type user-check readablep mime-valid mime)
              link-status
            (cond
             ((and valid (member type '("http" "https" "ftp")))
              ;; Collect text up to this image, and collect this image url
              (let ((text (buffer-substring-no-properties from-pt (car link-at-pt))))
                (unless (string-blank-p text) (push (list :text text) parts))
                (push (list :url path :mime mime) parts)
                (setq from-pt (cadr link-at-pt))))
             (valid   ; Collect text up to this link, and collect this link data
              (let ((text (buffer-substring-no-properties from-pt (car link-at-pt))))
                (unless (string-blank-p text) (push (list :text text) parts))
                (push (if mime (list :media path :mime mime) (list :textfile path)) parts)
                (setq from-pt (cadr link-at-pt))))
             ((not resource-type)
              (message "Link source not followed for unsupported link type \"%s\"." type))
             ((not user-check)
              (message
               (if (eq gptel-markdown-validate-link 'gptel--link-standalone-p)
                   "Ignoring non-standalone link \"%s\"."
                 "Link %s failed to validate, see `gptel-markdown-validate-link'.")
               path))
             ((not readablep) (message "Ignoring inaccessible file \"%s\"." path))
             ((and (not mime-valid) (eq resource-type 'file))
              (message "Ignoring unsupported binary file \"%s\"." path)))))))
    (unless (= from-pt end)
      (push (list :text (buffer-substring-no-properties from-pt end)) parts))
    (nreverse parts)))

(cl-defgeneric gptel--inject-media (backend _prompts)
  "Wrap the last prompt in PROMPTS with gptel's context.

PROMPTS is a structure as returned by `gptel--parse-buffer'.
Typically this is a list of plists.

BACKEND is the gptel backend in use."
  (display-warning
   '(gptel context)
   (format "Context support not implemented for backend %s, ignoring context"
           (gptel-backend-name backend))))

(cl-defgeneric gptel--request-data (backend prompts)
  "Generate a plist of all data for an LLM query.

BACKEND is the LLM backend in use.

PROMPTS is the plist of previous user queries and LLM responses.")

(cl-defun gptel--sanitize-model (&key (backend gptel-backend)
                                      (model gptel-model)
                                      (shoosh t))
  "Check if MODEL is available in BACKEND, adjust accordingly.

If SHOOSH is true, don't issue a warning."
  (unless backend
    (setq gptel-backend
          (or (cdar gptel--known-backends) ;First available backend
              (gptel-make-openai "ChatGPT" :key 'gptel-api-key :stream t))
          backend gptel-backend)
    (unless shoosh
      (display-warning
       'gptel (format "No gptel-backend defined: defaulting to %s"
                      (gptel-backend-name gptel-backend)))))
  (let ((available (gptel-backend-models backend)))
    (when (stringp model)
      (unless shoosh
        (display-warning
         'gptel
         (format "`gptel-model' expects a symbol, found string \"%s\"
   Resetting `gptel-model' to %s"
                 model model)))
      (setq gptel-model (gptel--intern model)
            model gptel-model))
    (unless (member model available)
      (let ((fallback (car available)))
        (unless shoosh
          (display-warning
           'gptel
           (format (concat "Preferred `gptel-model' \"%s\" not"
                           "supported in \"%s\", using \"%s\" instead")
                   model (gptel-backend-name backend) fallback)))
        (setq gptel-model fallback)))))


;;; url-retrieve response handling
(defun gptel--url-get-response (fsm)
  "Fetch response to prompt in state FSM from the LLM.

FSM is the state machine driving this request.  Its INFO slot
contains the data required for setting up the request.  INFO is a
plist with the following keys, among others:
- :data     (the data being sent)
- :buffer   (the gptel buffer)
- :position (marker at which to insert the response).
- :callback (optional, the request callback)

Call CALLBACK with the response and INFO afterwards.  If omitted
the response is inserted into the current buffer after point."
  (let* ((inhibit-message t)
         (message-log-max nil)
         (url-request-method "POST")
         (info (gptel-fsm-info fsm))
         ;; We have to let-bind the following two since their dynamic
         ;; values are used for key lookup and url resolution
         (gptel-backend (plist-get info :backend))
         (gptel-model (plist-get info :model))
         (url-request-extra-headers
          (append '(("Content-Type" . "application/json"))
                  (when-let* ((header (gptel-backend-header gptel-backend)))
                    (gptel--maybe-funcall header info))))
         (callback (or (plist-get info :callback) ;if not the first run
                       #'gptel--insert-response)) ;default callback
         ;; NOTE: We don't need the decode-coding-string dance here since we
         ;; don't pass it to the OS environment and Curl.
         (url-request-data
          (gptel--json-encode (plist-get info :data))))
    (when (with-current-buffer (plist-get info :buffer)
            (and (derived-mode-p 'org-mode)
                 gptel-org-convert-response))
      ;; The converter reports whether it left a source block open in the
      ;; request state, so that a response cut off inside one is closed, see
      ;; `gptel--close-unterminated-blocks'.  It is called with INFO for
      ;; that, which the bare function symbol would not do.
      ;;
      ;; It also sets the request state's `:stream-finish', which is how the
      ;; text it withholds as incomplete is emitted when the stream ends.
      ;;
      ;; The key is added in place when it is not there yet: a caller holds
      ;; the head of this plist, and `plist-put' on a key it does not have
      ;; returns a new head, which would leave the FSM with the old one and
      ;; the response unconverted.
      (gptel--info-put! info :transformer
                        (lambda (str) (gptel--convert-markdown->org str info))))
    (plist-put info :callback callback)
    (when gptel-log-level               ;logging
      (when (eq gptel-log-level 'debug)
        (gptel--log (gptel--json-encode
                     (mapcar (lambda (pair) (cons (intern (car pair)) (cdr pair)))
                             url-request-extra-headers))
                    "request headers"))
      (gptel--log url-request-data "request body"))
    (let ((proc-buf
           (url-retrieve (let ((backend-url (gptel-backend-url gptel-backend)))
                           (gptel--maybe-funcall backend-url info))
                         (lambda (_)
                           (set-buffer-multibyte t)
                           (set-buffer-file-coding-system 'utf-8-unix)
                           (pcase-let ((`(,response ,http-status ,http-msg ,error)
                                        (gptel--url-parse-response
                                         (plist-get info :backend) info))
                                       (buf (current-buffer)))
                             (plist-put info :http-status http-status)
                             (plist-put info :status http-msg)
                             (gptel--fsm-transition fsm) ;WAIT -> TYPE
                             (when error (plist-put info :error error))
                             (when response ;Look for a reasoning block
                               (if (string-match-p "^\\s-*<think>" response)
                                   (when-let* ((idx (string-search "</think>" response)))
                                     (with-demoted-errors "gptel callback error: %S"
                                       (funcall callback
                                                (cons 'reasoning
                                                      (substring response nil (+ idx 8)))
                                                info))
                                     (setq response (string-trim-left
                                                     (substring response (+ idx 8)))))
                                 (when-let* ((reasoning (plist-get info :reasoning))
                                             ((stringp reasoning)))
                                   (funcall callback (cons 'reasoning reasoning) info))))
                             (when (or response (not (member http-status '("200" "100"))))
                               (with-demoted-errors "gptel callback error: %S"
                                 (funcall callback response info)))
                             (gptel--fsm-transition fsm) ;TYPE -> next
                             (setf (alist-get buf gptel--request-alist nil 'remove) nil)
                             (kill-buffer buf)))
                         nil t nil)))
      ;; TODO: Add transformer here.
      (setf (alist-get proc-buf gptel--request-alist)
            (cons fsm
                  #'(lambda ()
                      (plist-put info :callback #'ignore)
                      (let (kill-buffer-query-functions)
                        ;;Can't stop url-retrieve process
                        (kill-buffer proc-buf))))))))

(cl-defgeneric gptel--parse-response (backend response proc-info)
  "Response extractor for LLM requests.

BACKEND is the LLM backend in use.

RESPONSE is the parsed JSON of the response, as a plist.

PROC-INFO is a plist with process information and other context.
See `gptel-curl--get-response' for its contents.")

(defun gptel--url-parse-response (backend proc-info)
  "Parse response from BACKEND with PROC-INFO."
  (when gptel-log-level                 ;logging
    (save-excursion
      (goto-char url-http-end-of-headers)
      (when (eq gptel-log-level 'debug)
        (gptel--log (gptel--json-encode (buffer-substring-no-properties (point-min) (point)))
                    "response headers"))
      (gptel--log (buffer-substring-no-properties (point) (point-max))
                  "response body")))
  (if-let* ((http-msg (string-trim (buffer-substring (line-beginning-position)
                                                     (line-end-position))))
            (http-status
             (save-match-data
               (and (string-match "HTTP/[.0-9]+ +\\([0-9]+\\)" http-msg)
                    (match-string 1 http-msg))))
            (response (progn (goto-char url-http-end-of-headers)
                             (condition-case nil
                                 (gptel--json-read)
                               (error 'json-read-error)))))
      (cond
       ;; FIXME Handle the case where HTTP 100 is followed by HTTP (not 200) BUG #194
       ((or (memq url-http-response-status '(200 100))
            (string-match-p "\\(?:1\\|2\\)00 OK" http-msg))
        (list (and-let* ((resp (gptel--parse-response backend response proc-info))
                         ((not (string-blank-p resp))))
                (string-trim resp))
              http-status http-msg))
       ((and-let* ((error-data (gptel--parse-response-error response)))
          (list nil http-status http-msg error-data)))
       ((eq response 'json-read-error)
        (list nil http-status (concat "(" http-msg ") Malformed JSON in response.") "json-read-error"))
       (t (list nil http-status (concat "(" http-msg ") Could not parse HTTP response.")
                "Could not parse HTTP response.")))
    (list nil (concat "(" http-msg ") Could not parse HTTP response.")
          "Could not parse HTTP response.")))


;;; Curl request response handling

(defun gptel-curl--get-config-args (info)
  "Return extra Curl arguments for INFO."
  (let ((gptel-backend (plist-get info :backend))
        (gptel-model (plist-get info :model))
        (gptel-stream (plist-get info :stream)))
    (append
     gptel-curl--common-args
     gptel-curl-extra-args
     (and-let* ((curl-args (gptel-backend-curl-args gptel-backend)))
       (gptel--maybe-funcall curl-args)))))

(defun gptel-curl--get-args (info uuid)
  "Produce list of arguments for calling Curl.

INFO contains the request data, UUID is a unique identifier."
  (let* (;; We have to let-bind the following three since their dynamic
         ;; values are used for key lookup and url resolution
         (gptel-backend (plist-get info :backend))
         (gptel-model (plist-get info :model))
         (gptel-stream (plist-get info :stream))
         (url (let ((backend-url (gptel-backend-url gptel-backend)))
                (gptel--maybe-funcall backend-url info)))
         (data (plist-get info :data))
         (data-json (decode-coding-string (gptel--json-encode data) 'utf-8 t)))
    (when gptel-log-level
      (gptel--log data-json "request body"))
    (append
     (gptel-curl--get-config-args info)
     (cl-loop
      for (key . val) in
      (append '(("Content-Type" . "application/json"))
              (when-let* ((header (gptel-backend-header gptel-backend)))
                (gptel--maybe-funcall header info)))
      collect (format "-H%s: %s" key val))
     (list (format "-w(%s . %%{size_header})" uuid))
     (list (format "-d%s" data-json))
     (when (not (string-empty-p gptel-proxy))
       (list "--proxy" gptel-proxy
             "--proxy-negotiate"
             "--proxy-user" ":"))
     (list url))))

(defun gptel-curl--get-config (info uuid)
  "Produce config text for calling Curl.

INFO contains the request data, UUID is a unique identifier."
  (let* (;; We have to let-bind the following three since their dynamic
         ;; values are used for key lookup and url resolution
         (gptel-backend (plist-get info :backend))
         (gptel-model (plist-get info :model))
         (gptel-stream (plist-get info :stream))
         (url (let ((backend-url (gptel-backend-url gptel-backend)))
                (gptel--maybe-funcall backend-url info)))
         (data (plist-get info :data))
         (data-json (encode-coding-string (gptel--json-encode data) 'utf-8-unix t))
         (headers
          (append '(("Content-Type" . "application/json"))
                  (when-let* ((header (gptel-backend-header gptel-backend)))
                    (gptel--maybe-funcall header info))))
         (items
          (nconc
           (cl-loop for (key . val) in headers
                    collect (cons "header" (format "%s: %s" key val)))
           (when (not (string-empty-p gptel-proxy))
             (list (cons "proxy" gptel-proxy) "proxy-negotiate" (cons "proxy-user" ":")))
           (list
            (cons "url" url)
            (cons "write-out" (format "(%s . %%{size_header})" uuid))
            (cons "data-binary" '@-))))
         (config (cl-loop for item in items
                          concat (cl-etypecase item
                                   (string (format "%s" item))
                                   (cons (format "%s = %S" (car item) (cdr item))))
                          concat "\n")))
    (when gptel-log-level
      (when (eq gptel-log-level 'debug)
        (gptel--log config "request config"))
      (gptel--log data-json "request body"))
    (concat config "\n" data-json)))

;;;###autoload
(defun gptel-curl-get-response (fsm)
  "Fetch response to prompt in state FSM from the LLM using Curl.

FSM is the state machine driving this request.

FSM is the state machine driving this request.  Its INFO slot
contains the data required for setting up the request.  INFO is a
plist with the following keys, among others:
- :data     (the data being sent)
- :buffer   (the gptel buffer)
- :position (marker at which to insert the response).
- :callback (optional, the request callback)

Call CALLBACK with the response and INFO afterwards.  If omitted
the response is inserted into the current buffer after point."
  (let* ((uuid (md5 (format "%s%s%s%s" (random)
                            (emacs-pid) (user-full-name) (recent-keys))))
         (info (gptel-fsm-info fsm))
         (backend (plist-get info :backend))
         (stream (plist-get info :stream))
         (command (nconc (list (gptel--curl-path))
                         (gptel-curl--get-config-args info)
                         (list "--config" "-")))
         (process (make-process
                   :name "gptel-curl"
                   :buffer (gptel--temp-buffer " *gptel-curl*")
                   :command command
                   :connection-type 'pipe)))
    (when (eq gptel-log-level 'debug)
      (gptel--log (format "%s" command) "request command"))
    (with-current-buffer (process-buffer process)
      (cond
       ((eq (gptel-backend-coding-system backend) 'binary)
        ;; set-buffer-file-coding-system is not needed since we don't save this buffer
        (set-buffer-multibyte nil)
        (set-process-coding-system process 'binary 'binary))
       (t
        ;; Don't try to convert cr-lf to cr on Windows so that curl's "header size
        ;; in bytes" stays correct. Explicitly set utf-8 for non-win systems too,
        ;; for cases when buffer coding system is not set to utf-8.
        (set-process-coding-system process 'utf-8-unix 'utf-8-unix)))
      (set-process-query-on-exit-flag process nil)
      (process-send-string process (gptel-curl--get-config info uuid))
      (process-send-eof process)
      (if (plist-get info :uuid)        ;not the first run, set only the uuid
          (plist-put info :uuid uuid)
        ;; First run, set all process parameters.  The plist is built before the
        ;; transformer is created so that the streaming converter, which frees
        ;; its temporary buffer from the request's :post functions, receives the
        ;; final plist.
        (let ((new-info (nconc (list :uuid uuid)
                               (unless (plist-get info :callback)
                                 (list :callback
                                       (if stream
                                           #'gptel-curl--stream-insert-response
                                         #'gptel--insert-response)))
                               info)))
          (setq new-info
                (plist-put new-info :transformer
                           (when (with-current-buffer (plist-get info :buffer)
                                   (and (derived-mode-p 'org-mode)
                                        gptel-org-convert-response))
                             (gptel--stream-convert-markdown->org
                              (plist-get info :position) new-info))))
          (setf (gptel-fsm-info fsm) new-info)))
      (if stream
          (progn (set-process-sentinel process #'gptel-curl--stream-cleanup)
                 (set-process-filter process #'gptel-curl--stream-filter))
        (set-process-sentinel process #'gptel-curl--sentinel))
      (setf (alist-get process gptel--request-alist)
            (cons fsm
                  #'(lambda ()
                      ;; Clean up Curl process
                      (set-process-sentinel process #'ignore)
                      (delete-process process)
                      (kill-buffer (process-buffer process))))))))

;; ;; Ahead-Of-Time dispatch code for the parsers
;; :parser ; FIXME `cl--generic-*' are internal functions
;; (cl--generic-method-function
;;  (if stream
;;      (cl-loop
;;       for type in
;;       (cl--class-allparents (get (type-of backend) 'cl--class))
;;       with methods = (cl--generic-method-table
;;                       (cl--generic 'gptel-curl--parse-stream))
;;       when (cl--generic-member-method `(,type t) nil methods)
;;       return (car it))
;;    (cl-loop
;;     for type in
;;     (cl--class-allparents (get (type-of backend) 'cl--class))
;;     with methods = (cl--generic-method-table
;;                     (cl--generic 'gptel--parse-response))
;;     when (cl--generic-member-method `(,type t t) nil methods)
;;     return (car it))))

(defun gptel-curl--log-response (proc-buf proc-info)
  "Parse response buffer PROC-BUF and log response.

PROC-INFO is the plist containing process metadata."
  (with-current-buffer proc-buf
    (save-excursion
      (goto-char (point-min))
      (when (re-search-forward "?\n?\n" nil t)
        (when (eq gptel-log-level 'debug)
          (gptel--log (gptel--json-encode
                       (buffer-substring-no-properties
                        (point-min) (1- (point))))
                      "response headers"))
        (let ((p (point)))
          (when (search-forward (plist-get proc-info :uuid) nil t)
            (goto-char (1- (match-beginning 0)))
            (gptel--log (buffer-substring-no-properties p (point))
                        "response body")))))))

;; TODO: Separate user-messaging from this function
(defun gptel-curl--stream-cleanup (process _status)
  "Process sentinel for gptel curl requests.

PROCESS and _STATUS are process parameters."
  (let ((proc-buf (process-buffer process))
        (exit-status (process-exit-status process)))
    (let* ((fsm (car (alist-get process gptel--request-alist)))
           (info (gptel-fsm-info fsm))
           (http-status (plist-get info :http-status)))
      (when gptel-log-level (gptel-curl--log-response proc-buf info)) ;logging
      (cond
       ;; Curl exited with a non-zero status: connection-level failure
       ((not (zerop exit-status))
        (plist-put info :error
                   (format "Curl failed with exit code %d. See Curl manpage for details."
                           exit-status))
        (plist-put info :status "Curl failure")
        ;; MAYBE: This transition should happen in the process filter, but it's
        ;; not clear how to reliably detect Curl failure there.
        (gptel--fsm-transition fsm)     ;Curl failed, WAIT -> TYPE
        (with-demoted-errors "gptel callback error: %S"
          (funcall (plist-get info :callback) nil info)))
       ;; Finish handling a successful streaming response
       ((member http-status '("200" "100"))
        (cond
         ;; An error object arrived in-band, inside the successfully-received
         ;; stream.  `:error' is set by the stream parser of the backend.
         ((plist-get info :error)
          (with-demoted-errors "gptel callback error: %S"
            (funcall (plist-get info :callback) nil info)))
         ;; The stream carried no content at all: don't report success.
         ((and (not (plist-get info :received-response))
               (not (plist-get info :tool-use)))
          (plist-put info :error "Empty response from the backend.")
          (plist-put info :status "Empty response")
          (with-demoted-errors "gptel callback error: %S"
            (funcall (plist-get info :callback) nil info)))
         (t
          (with-demoted-errors "gptel callback error: %S"
            (funcall (plist-get info :callback) t info)))))
       ;; Capture error message from HTTP error response
       (t
        (with-current-buffer proc-buf
          (goto-char (point-max))
          (if (not (search-backward (plist-get info :uuid) nil t))
              (plist-put info :error "Could not parse Curl response")
            (backward-char)
            (pcase-let* ((`(,_ . ,header-size) (read (current-buffer)))
                         (response (progn (goto-char header-size)
                                          (condition-case nil (gptel--json-read)
                                            (error 'json-read-error))))
                         (error-data (gptel--parse-response-error response)))
              (cond
               (error-data
                (plist-put info :error error-data))
               ((eq response 'json-read-error)
                (plist-put info :error "Malformed JSON in response."))
               (t (plist-put info :error "Could not parse HTTP response."))))))
        (with-demoted-errors "gptel callback error: %S"
          (funcall (plist-get info :callback) nil info))))
      (gptel--fsm-transition fsm))      ; Move to next state
    (setf (alist-get process gptel--request-alist nil 'remove) nil)
    (kill-buffer proc-buf)))

(defun gptel-curl--stream-filter (process output)
  "Process OUTPUT from a Curl PROCESS for gptel.

Run the response callback with any completed chunks in OUTPUT."
  (let* ((fsm (car (alist-get process gptel--request-alist)))
         (proc-info (gptel-fsm-info fsm))
         (callback (or (plist-get proc-info :callback)
                       #'gptel-curl--stream-insert-response)))
    (with-current-buffer (process-buffer process)
      ;; Insert output
      (save-excursion
        (goto-char (process-mark process))
        (insert output)
        (set-marker (process-mark process) (point)))

      ;; Find HTTP status
      (unless (plist-get proc-info :http-status)
        (save-excursion
          (goto-char (point-min))
          (when-let* (((not (= (line-end-position) (point-max))))
                      (http-msg (buffer-substring (line-beginning-position)
                                                  (line-end-position)))
                      (http-status
                       (save-match-data
                         (and (string-match "HTTP/[.0-9]+ +\\([0-9]+\\)" http-msg)
                              (match-string 1 http-msg)))))
            (plist-put proc-info :http-status http-status)
            (plist-put proc-info :status (string-trim http-msg))
            (gptel--fsm-transition fsm)))) ;Response started, WAIT -> TYPE

      (when-let* ((http-msg (plist-get proc-info :status))
                  (http-status (plist-get proc-info :http-status)))
        ;; Find data chunk(s) and run callback
        ;; FIXME Handle the case where HTTP 100 is followed by HTTP (not 200) BUG #194
        (when (member http-status '("200" "100"))
          (let ((response (gptel-curl--parse-stream
                           (plist-get proc-info :backend) proc-info))
                (reasoning-block (plist-get proc-info :reasoning-block)))
            ;; Depending on the API, there are two modes that reasoning or
            ;; chain-of-thought content appears: as part of the main response
            ;; but surrounded by <think>...</think> tags, or as a separate
            ;; JSON field in the response stream.
            ;;
            ;; These cases are handled using two PROC-INFO keys:
            ;;
            ;; :reasoning-block is nil before checking for reasoning, 'in when
            ;; in a reasoning block, t when we reach the end of the block, and
            ;; 'done afterwards or if no reasoning block is found.  This
            ;; applies to both the modes above.
            ;;
            ;; :reasoning contains the reasoning text parsed from the separate
            ;; JSON field.
            ;;
            ;; NOTE: We assume here that the reasoning block always
            ;; precedes the main response block.
            (unless (eq reasoning-block 'done)
              (let ((reasoning (plist-get proc-info :reasoning)))
                (cond
                 ((stringp reasoning)
                  ;; Obtained from separate JSON field in response
                  (plist-put proc-info :received-response t)
                  (funcall callback (cons 'reasoning reasoning) proc-info)
                  (unless reasoning-block ;Record that we're in a reasoning block (#709)
                    (plist-put proc-info :reasoning-block 'in))
                  (plist-put proc-info :reasoning nil)) ;Reset for next parsing round
                 ((and (string-blank-p response) ;Defer checking if response is blank
                       (not reasoning-block))) ;unless we're in a reasoning block already
                 ((and (null reasoning-block) (length> response 0))
                  ;; Obtained from main response stream: reasoning block start
                  (if-let*  ((idx (string-match-p "<think>" response)))
                      (progn
                        (when (> idx 0) ;Collect leading whitespace before <think>
                          (funcall callback (substring response 0 idx) proc-info)
                          (setq response (substring response idx)))
                        (setq response (cons 'reasoning response))
                        (plist-put proc-info :reasoning-block 'in))
                    (plist-put proc-info :reasoning-block 'done)))
                 ((and (not (eq reasoning-block t)) (length> response 0))
                  (if-let* ((idx (string-match-p "</think>" response)))
                      (progn
                        (funcall callback
                                 (cons 'reasoning (substring response nil (+ idx 8)))
                                 proc-info)
                        (setq reasoning-block t) ;Signal end of reasoning stream
                        (plist-put proc-info :reasoning-block t)
                        (setq response (substring response (+ idx 8))))
                    (setq response (cons 'reasoning response)))))
                (when (eq reasoning-block t) ;End of reasoning block
                  (funcall callback '(reasoning . t) proc-info)
                  (plist-put proc-info :reasoning-block 'done))))
            (unless (equal response "") ;Response callback
              (plist-put proc-info :received-response t)
              (funcall callback response proc-info))))))))

(cl-defgeneric gptel-curl--parse-stream (backend proc-info)
  "Stream parser for gptel-curl.

Implementations of this function run as part of the process
filter for the active query, and return partial responses from
the LLM.

BACKEND is the LLM backend in use.

PROC-INFO is a plist with process information and other context.
See `gptel-curl--get-response' for its contents.")

(defun gptel-curl--sentinel (process _status)
  "Process sentinel for gptel curl requests.

PROCESS and _STATUS are process parameters."
  (let ((proc-buf (process-buffer process)))
    (when-let* (((eq (process-status process) 'exit))
                (fsm (car (alist-get process gptel--request-alist)))
                (proc-info (gptel-fsm-info fsm))
                ;; A request may have no callback; the response is then
                ;; discarded, but the request still has to finish.
                (proc-callback (or (plist-get proc-info :callback) #'ignore)))
      (when gptel-log-level (gptel-curl--log-response proc-buf proc-info)) ;logging
      (let ((exit-status (process-exit-status process)))
        (if (zerop exit-status)
            (pcase-let ((`(,response ,http-status ,http-msg ,error)
                         (with-current-buffer proc-buf
                           (gptel-curl--parse-response proc-info))))
              (plist-put proc-info :http-status http-status)
              (plist-put proc-info :status http-msg)
              (gptel--fsm-transition fsm) ;WAIT -> TYPE
              (when error (plist-put proc-info :error error))
              ;; Look for a reasoning block
              (if (and (stringp response) (string-match-p "^\\s-*<think>" response))
                  (when-let* ((idx (string-search "</think>" response)))
                    (with-demoted-errors "gptel callback error: %S"
                      (funcall proc-callback
                               (cons 'reasoning (substring response nil (+ idx 8)))
                               proc-info))
                    (setq response
                          (string-trim-left (substring response (+ idx 8)))))
                (when-let* ((reasoning (plist-get proc-info :reasoning))
                            ((stringp reasoning)))
                  (funcall proc-callback (cons 'reasoning reasoning) proc-info)))
              ;; Call callback with response text
              (when (or response error (not (member http-status '("200" "100"))))
                (with-demoted-errors "gptel callback error: %S"
                  (funcall proc-callback response proc-info))))
          ;; Curl exited with a non-zero status: connection-level failure
          (plist-put proc-info :error
                     (format "Curl failed with exit code %d. See Curl manpage for details."
                             exit-status))
          (plist-put proc-info :status "Curl failure")
          (gptel--fsm-transition fsm)   ;WAIT -> TYPE
          (with-demoted-errors "gptel callback error: %S"
            (funcall proc-callback nil proc-info))))
      (gptel--fsm-transition fsm))      ;TYPE -> next
    ;; Clean up even when the request could not be resumed: leaving the dead
    ;; process in `gptel--request-alist' would leak it, and later requests for
    ;; the same buffer would find it.
    (setf (alist-get process gptel--request-alist nil 'remove) nil)
    (when (buffer-live-p proc-buf) (kill-buffer proc-buf))))

(defun gptel-curl--parse-response (proc-info)
  "Parse the buffer BUF with curl's response.

PROC-INFO is a plist with contextual information."
  (let ((uuid (plist-get proc-info :uuid)))
    (goto-char (point-max))
    (if (not (search-backward uuid nil t))
        (list nil nil nil "Could not parse curl response.")
      (backward-char)
      (pcase-let* ((`(,_ . ,header-size) (read (current-buffer))))
        (goto-char (point-min))
        (if-let* ((http-msg (string-trim
                             (buffer-substring (line-beginning-position)
                                               (line-end-position))))
                  (http-status
                   (save-match-data
                     (and (string-match "HTTP/[.0-9]+ +\\([0-9]+\\)" http-msg)
                          (match-string 1 http-msg))))
                  (response (progn (goto-char header-size)
                                   (condition-case nil
                                       (gptel--json-read)
                                     (error 'json-read-error)))))
            (cond
             ;; FIXME Handle the case where HTTP 100 is followed by HTTP (not 200) BUG #194
             ((member http-status '("200" "100"))
              (let ((resp (and-let* ((resp (gptel--parse-response
                                            (plist-get proc-info :backend)
                                            response proc-info))
                                     ((not (string-blank-p resp))))
                            (string-trim resp))))
                (cond
                 ;; An error object in a 200 response
                 ((and-let* ((error-data (gptel--in-band-error response)))
                    (list nil http-status (concat "(" http-msg ") Error in response.")
                          error-data)))
                 ;; A tool call request has no response text
                 ((or resp (plist-get proc-info :tool-use))
                  (list resp http-status http-msg))
                 ;; A 200 response with no content would otherwise end the
                 ;; request silently, with no response and no error.
                 (t (list nil http-status (concat "(" http-msg ") Empty response.")
                          "Empty response from the backend.")))))
             ((and-let* ((error-data (gptel--parse-response-error response)))
                (list nil http-status http-msg error-data)))
             ((eq response 'json-read-error)
              (list nil http-status (concat "(" http-msg ") Malformed JSON in response.")
                    "Malformed JSON in response"))
             (t (list nil http-status (concat "(" http-msg ") Could not parse HTTP response.")
                      "Could not parse HTTP response.")))
          (list nil http-status (concat "(" http-msg ") Could not parse HTTP response.")
                "Could not parse HTTP response."))))))

(provide 'gptel-request)
;;; gptel-request.el ends here
