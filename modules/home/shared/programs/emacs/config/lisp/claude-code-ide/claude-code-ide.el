;;; claude-code-ide.el --- Claude Code integration for Emacs  -*- lexical-binding: t; -*-

;; Copyright (C) 2025

;; Author: Yoav Orot
;; Version: 0.2.7
;; Package-Requires: ((emacs "28.1") (websocket "1.12") (transient "0.9.0") (web-server "0.1.2"))
;; Keywords: ai, claude, code, assistant, mcp, websocket
;; URL: https://github.com/manzaltu/claude-code-ide.el

;; This file is not part of GNU Emacs.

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

;; Claude Code IDE integration for Emacs provides seamless integration
;; with Claude Code CLI through the Model Context Protocol (MCP).
;; It supports file operations, diagnostics, and editor state management.
;;
;; This package starts a WebSocket server that Claude Code CLI connects to,
;; enabling real-time communication between Emacs and Claude.  It supports
;; multiple concurrent sessions per project.
;;
;; Features:
;; - Automatic IDE mode activation when starting Claude
;; - MCP WebSocket server for bidirectional communication
;; - Project-aware sessions with automatic working directory detection
;; - Clean session management with automatic cleanup on exit
;; - Selection and buffer state tracking
;; - Tool support for file operations, diagnostics, and more
;; - Emacs MCP tools for xref and project navigation
;;
;; Usage:
;; M-x claude-code-ide - Start Claude Code for current project
;; M-x claude-code-ide-continue - Continue most recent conversation in directory
;; M-x claude-code-ide-resume - Resume Claude Code with previous conversation
;; M-x claude-code-ide-stop - Stop Claude Code for current project
;; M-x claude-code-ide-switch-to-buffer - Switch to project's Claude buffer
;; M-x claude-code-ide-list-sessions - List and switch between all sessions
;; M-x claude-code-ide-check-status - Check CLI availability and version
;; M-x claude-code-ide-insert-at-mentioned - Send selected text to Claude
;;
;; Emacs MCP Tools:
;; To enable Emacs tools for Claude, add to your config:
;;   (claude-code-ide-emacs-tools-setup)

;;; Code:

(require 'cl-lib)
(require 'project)
(require 'claude-code-ide-debug)
(require 'claude-code-ide-mcp)
(require 'claude-code-ide-mcp-server)
(require 'claude-code-ide-emacs-tools)
(require 'json)

;; External variable declarations
(defvar eat-terminal)
(defvar eat--synchronize-scroll-function)
(defvar vterm-shell)
(defvar vterm-environment)
(defvar eat-term-name)
(defvar vterm--process)
(defvar ghostel-set-title-function)
(defvar ghostel-enable-title-tracking)
(defvar ghostel-kill-buffer-on-exit)
(defvar evil-ghostel-mode)
(defvar evil-ghostel--escape-mode)

;; External function declarations for vterm
(declare-function vterm "vterm" (&optional arg))
(declare-function vterm-send-string "vterm" (string))
(declare-function vterm-send-escape "vterm" ())
(declare-function vterm-send-return "vterm" ())
(declare-function vterm--window-adjust-process-window-size "vterm" (&optional frame))

;; External function declarations for eat
(declare-function eat-mode "eat" ())
(declare-function eat-exec "eat" (buffer name command startfile &rest switches))
(declare-function eat-term-send-string "eat" (terminal string))
(declare-function eat-term-display-cursor "eat" (terminal))
(declare-function eat--adjust-process-window-size "eat" (process windows))

;; External function declarations for ghostel
(declare-function ghostel-exec "ghostel" (buffer program &optional args))
(declare-function ghostel-mode "ghostel" ())
(declare-function ghostel-send-string "ghostel" (string))
(declare-function ghostel--window-adjust-process-window-size "ghostel" (process windows))

;;; Customization

(defgroup claude-code-ide nil
  "AI CLI integration for Emacs (Claude Code / Opencode / Pi)."
  :group 'tools
  :prefix "claude-code-ide-")

(defcustom claude-code-ide-cli-path "claude"
  "Path to the Claude Code CLI executable."
  :type 'string
  :group 'claude-code-ide)

(defcustom claude-code-ide-pi-cli-path "pi"
  "Path to the Pi CLI executable."
  :type 'string
  :group 'claude-code-ide)

(defcustom claude-code-ide-backend 'claude
  "AI backend for terminal sessions.
'claude runs Claude Code, 'opencode runs Opencode, 'pi runs Pi.
Changes CLI path, buffer naming, and MCP configuration."
  :type '(choice (const :tag "Claude Code" claude)
                 (const :tag "Opencode" opencode)
                 (const :tag "Pi" pi))
  :group 'claude-code-ide)

(defcustom claude-code-ide-buffer-name-function #'claude-code-ide--default-buffer-name
  "Function to generate buffer names for the AI session.
The function is called with one argument, the working directory,
and should return a string to use as the buffer name."
  :type 'function
  :group 'claude-code-ide)

(defcustom claude-code-ide-cli-debug nil
  "When non-nil, launch Claude Code with the -d debug flag."
  :type 'boolean
  :group 'claude-code-ide)

(defcustom claude-code-ide-cli-extra-flags ""
  "Additional flags to pass to the Claude Code CLI.
This should be a string of space-separated flags, e.g. \"--model opus\"."
  :type 'string
  :group 'claude-code-ide)

(defcustom claude-code-ide-open-code-model nil
  "Model to use with opencode (--model flag).
If nil, uses opencode's default model."
  :type '(choice (const :tag "Default" nil)
                 (string :tag "Model name (e.g. provider/model)"))
  :group 'claude-code-ide)

(defcustom claude-code-ide-open-code-agent nil
  "Agent to use with opencode (--agent flag).
If nil, uses opencode's default agent."
  :type '(choice (const :tag "Default" nil)
                 (string :tag "Agent name"))
  :group 'claude-code-ide)

(defcustom claude-code-ide-pi-model nil
  "Model to use with pi (--model flag).
If nil, uses pi's default model."
  :type '(choice (const :tag "Default" nil)
                 (string :tag "Model name (e.g. anthropic/claude-sonnet-4)"))
  :group 'claude-code-ide)

(defcustom claude-code-ide-system-prompt nil
  "System prompt to append to Claude's default system prompt.
When non-nil, the --append-system-prompt flag will be added with this value.
Set to nil to disable (default)."
  :type '(choice (const :tag "Disabled" nil)
                 (string :tag "System prompt text"))
  :group 'claude-code-ide)

(defcustom claude-code-ide-mcp-allowed-tools 'auto
  "Configuration for allowed MCP tools when MCP server is enabled.
Can be one of:
  'auto - Automatically allow all configured emacs-tools (default)
  nil - Disable tool allowlist flag
  A string - Custom pattern/tools passed to backend tool flag
  A list of strings - List of specific tool names to allow

Backend mapping:
  claude -> --allowedTools
  pi     -> (no tool allowlist flag; keep CLI defaults)"
  :type '(choice (const :tag "Auto (all emacs-tools)" auto)
                 (const :tag "Disabled" nil)
                 (string :tag "Custom pattern")
                 (repeat :tag "Specific tools" string))
  :group 'claude-code-ide)

(defcustom claude-code-ide-window-side 'right
  "Side of the frame where the Claude Code window should appear.
Can be `'left', `'right', `'top', or `'bottom'."
  :type '(choice (const :tag "Left" left)
                 (const :tag "Right" right)
                 (const :tag "Top" top)
                 (const :tag "Bottom" bottom))
  :group 'claude-code-ide)

(defcustom claude-code-ide-window-width 100
  "Body width of the Claude Code side window when opened on left or right.
This sets the usable text area width, excluding fringes and margins."
  :type 'integer
  :group 'claude-code-ide)

(defcustom claude-code-ide-window-height 20
  "Height of the Claude Code side window when opened on top or bottom."
  :type 'integer
  :group 'claude-code-ide)

(defcustom claude-code-ide-focus-on-open t
  "Whether to focus the Claude Code window when it opens."
  :type 'boolean
  :group 'claude-code-ide)

(defcustom claude-code-ide-focus-claude-after-ediff t
  "Whether to focus the Claude Code window after opening ediff.
When non-nil (default), focus returns to the Claude Code window
after opening ediff.  When nil, focus remains on the ediff control
window, allowing direct interaction with the diff controls."
  :type 'boolean
  :group 'claude-code-ide)

(defcustom claude-code-ide-show-claude-window-in-ediff t
  "Whether to show the Claude Code side window when viewing diffs.
When non-nil (default), the Claude Code side window is restored
after opening ediff.  When nil, the Claude Code window remains
hidden during diff viewing, giving you more screen space for the
diff comparison."
  :type 'boolean
  :group 'claude-code-ide)

(defcustom claude-code-ide-enable-execute-code t
  "Whether to expose the executeCode tool to the model.
When non-nil, Claude Code can evaluate Elisp expressions in Emacs
via the executeCode MCP tool.  Set to nil to hide the tool entirely."
  :type 'boolean
  :group 'claude-code-ide)

(defcustom claude-code-ide-use-ide-diff t
  "Whether to use IDE diff viewer for file differences.
When non-nil (default), Claude Code will open an IDE diff viewer
(ediff) when showing file changes.  When nil, Claude Code will
display diffs in the terminal instead."
  :type 'boolean
  :group 'claude-code-ide)

(defcustom claude-code-ide-switch-tab-on-ediff t
  "Whether to switch back to Claude's original tab when opening ediff.
When non-nil (default), Claude Code will switch back to the tab
where Claude Code was started when opening an ediff session.
When nil, the current tab remains active when ediff is opened."
  :type 'boolean
  :group 'claude-code-ide)

(defcustom claude-code-ide-use-side-window t
  "Whether to display Claude Code in a side window.
When non-nil (default), Claude Code opens in a dedicated side window
controlled by `claude-code-ide-window-side' and related settings.
When nil, Claude Code opens in a regular buffer that follows standard
display-buffer behavior."
  :type 'boolean
  :group 'claude-code-ide)

(defcustom claude-code-ide-terminal-backend 'vterm
  "Terminal backend to use for Claude Code sessions.
Can be `vterm', `eat', or `ghostel'.  The vterm backend is the default
and provides a fully-featured terminal emulator.  The eat backend
is an alternative terminal emulator that may work better in some
environments."
  :type '(choice (const :tag "vterm" vterm)
                 (const :tag "eat" eat)
                 (const :tag "ghostel" ghostel))
  :group 'claude-code-ide)

(defcustom claude-code-ide-ghostel-evil-escape 'evil
  "How insert-state ESC is routed in the ghostel backend's Claude buffers.
Applied per buffer via `evil-ghostel--escape-mode', so it overrides the
global `evil-ghostel-escape' default for Claude Code sessions only.

Claude Code runs as a full-screen TUI (alt-screen / DECSET 1049), so
`evil-ghostel-escape's default `auto' routes ESC to the terminal and
never enters evil normal state.  The default here is `evil' so ESC
switches to normal state for editing the prompt; note that Claude then
no longer receives ESC as its interrupt key.

Valid values match `evil-ghostel-escape': `auto', `terminal', `evil'.
Set to nil to leave the buffer at the global `evil-ghostel-escape'
default.  Has no effect unless the `evil-ghostel' package is loaded and
the terminal backend is `ghostel'."
  :type '(choice (const :tag "Evil (ESC enters normal state)" evil)
                 (const :tag "Terminal (ESC sent to Claude)" terminal)
                 (const :tag "Auto (alt-screen heuristic)" auto)
                 (const :tag "Leave global default" nil))
  :group 'claude-code-ide)

(defcustom claude-code-ide-no-flicker nil
  "Enable Claude Code's flicker-free terminal renderer.
When non-nil, sets CLAUDE_CODE_NO_FLICKER=1 which activates an
alternative rendering mode that eliminates terminal flicker."
  :type 'boolean
  :group 'claude-code-ide)

(defcustom claude-code-ide-prevent-reflow-glitch t
  "Workaround for Claude Code terminal scrolling bug #1422.
When non-nil (default), prevents the terminal from reflowing on height-only
changes which can trigger uncontrollable scrolling in Claude Code.
See: https://github.com/anthropics/claude-code/issues/1422
This setting should be removed once the upstream bug is fixed."
  :type 'boolean
  :group 'claude-code-ide)

(defcustom claude-code-ide-vterm-anti-flicker t
  "Enable intelligent flicker reduction for vterm display.
When enabled, this feature optimizes terminal rendering by detecting
and batching rapid update sequences.  This provides smoother visual
output during complex terminal operations such as expanding text areas
and rapid screen updates.

This optimization applies only to vterm and uses advanced pattern
matching to maintain responsiveness while improving visual quality."
  :type 'boolean
  :group 'claude-code-ide)

(defcustom claude-code-ide-vterm-render-delay 0.005
  "Rendering optimization delay for batched terminal updates.
This parameter defines the collection window for related terminal
update sequences when anti-flicker mode is active.  The timing
balances visual smoothness with interaction responsiveness.

The 0.005 second (5ms) default delivers optimal rendering quality
with imperceptible latency."
  :type 'number
  :group 'claude-code-ide)

(defcustom claude-code-ide-terminal-initialization-delay 0.1
  "Initialization delay for terminal stability.
Provides a brief stabilization period when launching terminals
to ensure proper layout calculation and rendering.

The delay allows terminals to complete initial dimension calculations,
preventing display artifacts like prompt misalignment and cursor
positioning errors.  The 100ms default ensures reliable initialization
without noticeable latency."
  :type 'number
  :group 'claude-code-ide)

(defcustom claude-code-ide-eat-preserve-position t
  "Maintain terminal scroll position when switching windows.
When enabled, prevents the eat terminal from jumping to the top
when you switch focus to other windows and return.  This provides
a more stable viewing experience when working with multiple windows."
  :type 'boolean
  :group 'claude-code-ide)

(define-obsolete-variable-alias
  'claude-code-ide-eat-initialization-delay
  'claude-code-ide-terminal-initialization-delay
  "0.2.6")

;;; Constants

(defconst claude-code-ide--active-editor-notification-delay 0.1
  "Delay in seconds before sending active editor notification after connection.")

;;; Variables

(defvar claude-code-ide--cli-available nil
  "Whether Claude Code CLI is available and detected.")

(defvar claude-code-ide--processes (make-hash-table :test 'equal)
  "Hash table mapping project/directory roots to their Claude Code processes.")

(defvar claude-code-ide--session-ids (make-hash-table :test 'equal)
  "Hash table mapping project/directory roots to their session IDs.")

(defvar claude-code-ide--last-accessed-buffer nil
  "The most recently accessed Claude Code buffer.")

;;; Backend Helpers

(defun claude-code-ide--opencode-p ()
  "Return non-nil if the current backend is opencode."
  (eq claude-code-ide-backend 'opencode))

(defun claude-code-ide--pi-p ()
  "Return non-nil if the current backend is pi."
  (eq claude-code-ide-backend 'pi))

(defun claude-code-ide--backend-cli-path ()
  "Return the CLI path for the current backend."
  (cond
   ((claude-code-ide--opencode-p) "opencode")
   ((claude-code-ide--pi-p) claude-code-ide-pi-cli-path)
   (t claude-code-ide-cli-path)))

(defun claude-code-ide--backend-buffer-prefix ()
  "Return the buffer name prefix for the current backend."
  (cond
   ((claude-code-ide--opencode-p) "*opencode[")
   ((claude-code-ide--pi-p) "*pi[")
   (t "*claude-code[")))

(defun claude-code-ide--backend-name ()
  "Return the display name for the current backend."
  (cond
   ((claude-code-ide--opencode-p) "Opencode")
   ((claude-code-ide--pi-p) "Pi")
   (t "Claude Code")))

;;; Opencode MCP Config Management

(defvar claude-code-ide--opencode-mcp-content nil
  "MCP config JSON content to pass via OPENCODE_CONFIG_CONTENT.")

(defvar claude-code-ide--opencode-buffer-hooks nil
  "Alist of (session-id . hook-fn) for opencode active-buffer tracking cleanup.")

(defun claude-code-ide--opencode-config-path ()
  "Return the path to opencode.jsonc."
  (expand-file-name "~/.config/opencode/opencode.jsonc"))

(defun claude-code-ide--jsonc-read-file (filename)
  "Read a JSONC file, stripping comments.
Returns a hash table with symbol keys."
  (with-temp-buffer
    (insert-file-contents filename)
    ;; Strip single-line comments
    (goto-char (point-min))
    (while (re-search-forward "//[^\n]*" nil t)
      (replace-match ""))
    ;; Strip multi-line comments
    (goto-char (point-min))
    (while (re-search-forward "/\\*.*?\\*/" nil t)
      (replace-match ""))
    ;; Parse JSON as hash-table with symbol keys for consistent gethash/puthash/remhash usage
    (let ((json-object-type 'hash-table)
          (json-key-type 'symbol))
        (json-read))
      ))

(defun claude-code-ide--opencode-add-mcp (port session-id)
  "Build MCP config JSON for opencode, stored for OPENCODE_CONFIG_CONTENT.
The config is passed via environment variable instead of writing to
opencode.jsonc, so that opencode.jsonc can be Nix-managed."
  (let ((mcp (make-hash-table :test 'equal))
        (entry (make-hash-table :test 'equal)))
    (puthash 'type "remote" entry)
    (puthash 'url (format "http://localhost:%d/mcp/%s" port session-id) entry)
    (puthash 'enabled t entry)
    (puthash 'emacs-tools entry mcp)
    (let ((config (make-hash-table :test 'equal)))
      (puthash 'mcp mcp config)
      (setq claude-code-ide--opencode-mcp-content (json-encode config)))))

(defun claude-code-ide--opencode-remove-mcp ()
  "Clear the stored MCP config (opencode.jsonc is Nix-managed)."
  (setq claude-code-ide--opencode-mcp-content nil))

(defun claude-code-ide--setup-opencode-buffer-tracking (session-id)
  "Set up active-buffer tracking for opencode SESSION-ID.
Adds a `buffer-list-update-hook' that calls
`claude-code-ide-mcp-server-update-last-active-buffer' whenever the
user switches to a file-visiting buffer, so MCP tools execute in the
correct file context."
  (let ((hook-fn (lambda ()
                   (let ((buf (current-buffer)))
                     (when (and (buffer-file-name buf)
                                (not (claude-code-ide--session-buffer-p buf)))
                       (claude-code-ide-mcp-server-update-last-active-buffer
                        session-id buf))))))
    (push (cons session-id hook-fn) claude-code-ide--opencode-buffer-hooks)
    (add-hook 'buffer-list-update-hook hook-fn)))

(defun claude-code-ide--teardown-opencode-buffer-tracking (session-id)
  "Remove active-buffer tracking hook for opencode SESSION-ID."
  (when-let* ((hook-fn (alist-get session-id claude-code-ide--opencode-buffer-hooks
                                  nil nil #'equal)))
    (remove-hook 'buffer-list-update-hook hook-fn)
    (setq claude-code-ide--opencode-buffer-hooks
          (cl-remove session-id claude-code-ide--opencode-buffer-hooks
              :key #'car :test #'equal))
      ))

;;; Vterm Rendering Optimization

(defvar-local claude-code-ide--vterm-render-queue nil
  "List of pending terminal output strings awaiting batched rendering.
Stored in reverse order for O(1) push, joined at flush time.")

(defvar-local claude-code-ide--vterm-render-timer nil
  "Timer for executing queued rendering operations.")

(defun claude-code-ide--count-escape-sequence (sequence input)
  "Count occurrences of escape SEQUENCE in INPUT.
More efficient than split-string + cl-count-if for simple counting."
  (let ((count 0) (start 0))
    (while (setq start (string-search sequence input start))
      (cl-incf count)
      (cl-incf start (length sequence)))
    count))

(defun claude-code-ide--vterm-smart-renderer (orig-fun process input)
  "Smart rendering filter for optimized vterm display updates.
This advanced filter analyzes terminal output patterns to identify
rapid update sequences that benefit from batched processing.
It significantly improves visual quality during complex operations.

ORIG-FUN is the underlying filter to enhance.
PROCESS is the terminal process being optimized.
INPUT contains the terminal output stream."
  (if (or (not claude-code-ide-vterm-anti-flicker)
          (not (claude-code-ide--session-buffer-p (process-buffer process))))
      ;; Feature disabled or not a Claude buffer, pass through normally
      (funcall orig-fun process input)
    (with-current-buffer (process-buffer process)
      ;; Fast path: plain text with no active queue skips all pattern detection
      ;; This optimizes the common case of typing in the prompt
      (if (and (not claude-code-ide--vterm-render-queue)
               (not (string-search "\033" input)))
          (funcall orig-fun process input)
        ;; Detect rapid terminal redraw sequences
        ;; Pattern analysis for complex terminal updates:
        ;; - Vertical cursor movements (ESC[<n>A)
        ;; - Line clearing operations (ESC[K)
        ;; - High escape sequence density
        (let* ((complex-redraw-detected
                ;; Pattern: vertical movement + clear, repeated
                (string-match-p "\033\\[[0-9]*A.*\033\\[K.*\033\\[[0-9]*A.*\033\\[K" input))
               (clear-count (claude-code-ide--count-escape-sequence "\033[K" input))
               (escape-count (cl-count ?\033 input))
               (input-length (length input))
               ;; High escape density indicates redrawing, not normal output
               (escape-density (if (> input-length 0)
                                   (/ (float escape-count) input-length)
                                 0)))
          ;; Optimize rendering for detected patterns:
          ;; 1. Complex redraw sequence detected, OR
          ;; 2. Escape sequence density exceeds threshold with line operations
          ;; 3. OR already queuing (to complete the sequence)
          (if (or complex-redraw-detected
                  (and (> escape-density 0.3)
                       (>= clear-count 2))
                  claude-code-ide--vterm-render-queue)
              (progn
                ;; Add to queue (list for O(1) push, joined at flush time)
                (push input claude-code-ide--vterm-render-queue)
                ;; Reset existing render timer
                (when claude-code-ide--vterm-render-timer
                  (cancel-timer claude-code-ide--vterm-render-timer))
                ;; Schedule optimized rendering
                ;; Timing calibrated for visual quality
                (setq claude-code-ide--vterm-render-timer
                      (run-at-time claude-code-ide-vterm-render-delay nil
                                   (lambda (buf)
                                     (when (buffer-live-p buf)
                                       (with-current-buffer buf
                                         (when claude-code-ide--vterm-render-queue
                                           (let* ((copy-mode-p (bound-and-true-p vterm-copy-mode))
                                                  ;; Preserve scroll position in copy-mode
                                                  (saved-windows
                                                   (when copy-mode-p
                                                     (mapcar (lambda (w)
                                                               (list w (window-start w) (window-point w)))
                                                             (get-buffer-window-list buf nil t))))
                                                  (inhibit-redisplay t)
                                                  (queue claude-code-ide--vterm-render-queue)
                                                  ;; Join list in correct order
                                                  (data (apply #'concat (nreverse queue))))
                                             ;; Clear queue first to prevent recursion
                                             (setq claude-code-ide--vterm-render-queue nil
                                                   claude-code-ide--vterm-render-timer nil)
                                             ;; Execute queued rendering
                                             (funcall orig-fun
                                                      (get-buffer-process buf)
                                                      data)
                                             ;; Restore scroll position after flush
                                             (when copy-mode-p
                                               (dolist (win-info saved-windows)
                                                 (when (window-live-p (nth 0 win-info))
                                                   (set-window-start (nth 0 win-info) (nth 1 win-info))
                                                   (set-window-point (nth 0 win-info) (nth 2 win-info))))))))))
                                   (current-buffer))))
            ;; Standard processing for regular output
            (funcall orig-fun process input)))))))

(defvar-local claude-code-ide--saved-cursor-type nil
  "Saved cursor-type before entering vterm-copy-mode.")

(defun claude-code-ide--vterm-copy-mode-hook ()
  "Make sure cursor is visible in `vterm-copy-mode'.
Saves the current cursor-type when entering copy mode and restores it
when exiting, ensuring compatibility with evil-mode and other packages
that manage cursor appearance."
  (if vterm-copy-mode
      ;; Entering copy mode: save current cursor-type and make cursor visible
      (progn
        (setq claude-code-ide--saved-cursor-type cursor-type)
        (when (null cursor-type)
          (setq cursor-type t)))
    ;; Exiting copy mode: restore previous cursor-type
    (setq cursor-type claude-code-ide--saved-cursor-type)))

(defun claude-code-ide--configure-vterm-buffer ()
  "Configure vterm for enhanced performance and visual quality.
Establishes optimal terminal settings including rendering optimizations,
cursor management, and process buffering for superior user experience."
  ;; Disable automatic scrolling to bottom on output to prevent flickering
  (setq-local vterm-scroll-to-bottom-on-output nil)
  ;; Disable immediate redraw to batch updates and reduce flickering
  (when (boundp 'vterm--redraw-immididately)
    (setq-local vterm--redraw-immididately nil))
  ;; Try to prevent cursor flickering by disabling Emacs' own cursor management
  (setq-local cursor-in-non-selected-windows nil)
  (setq-local blink-cursor-mode nil)
  (setq-local cursor-type nil)  ; Let vterm handle the cursor entirely
  ;; disable hl-line-mode, eliminates another source of flicker
  (setq-local global-hl-line-mode nil)
  (when (featurep 'hl-line)
    (hl-line-mode -1))
  ;; make sure the non-breaking space in the prompt isn't themed
  (face-remap-add-relative 'nobreak-space :inherit 'default)
  ;; Register hook for copy-mode cursor visibility
  (add-hook 'vterm-copy-mode-hook #'claude-code-ide--vterm-copy-mode-hook nil t)
  ;; Increase process read buffering to batch more updates together
  (when-let* ((proc (get-buffer-process (current-buffer))))
    (set-process-query-on-exit-flag proc nil)
    ;; Try to make vterm read larger chunks at once
    (when (fboundp 'process-put)
      (process-put proc 'read-output-max 4096)))
  ;; Set up rendering optimization
  (when claude-code-ide-vterm-anti-flicker
    (advice-add 'vterm--filter :around #'claude-code-ide--vterm-smart-renderer)))


;;; Terminal Backend Abstraction

(defun claude-code-ide--terminal-ensure-backend ()
  "Ensure the selected terminal backend is available."
  (cond
   ((eq claude-code-ide-terminal-backend 'vterm)
    (unless (featurep 'vterm)
      (require 'vterm nil t))
    (unless (featurep 'vterm)
      (user-error "The package vterm is not installed.  Please install the vterm package or change `claude-code-ide-terminal-backend' to 'eat")))
   ((eq claude-code-ide-terminal-backend 'eat)
    (unless (featurep 'eat)
      (require 'eat nil t))
    (unless (featurep 'eat)
      (user-error "The package eat is not installed.  Please install the eat package or change `claude-code-ide-terminal-backend' to 'vterm")))
   ((eq claude-code-ide-terminal-backend 'ghostel)
    (unless (featurep 'ghostel)
      (require 'ghostel nil t))
    (unless (featurep 'ghostel)
      (user-error "The package ghostel is not installed.  Please install the ghostel package or change `claude-code-ide-terminal-backend' to `vterm' or `eat'"))
    (unless (fboundp 'ghostel-exec)
      (user-error "The installed ghostel package does not provide `ghostel-exec'.  Please update ghostel or change `claude-code-ide-terminal-backend' to `vterm' or `eat'")))
   (t
    (user-error "Invalid terminal backend: %s.  Valid options are 'vterm, 'eat, or 'ghostel" claude-code-ide-terminal-backend))))

(defun claude-code-ide--disable-ghostel-title-tracking ()
  "Disable Ghostel OSC title tracking in the current buffer."
  (cond
   ((boundp 'ghostel-set-title-function)
    (setq-local ghostel-set-title-function nil))
   ((boundp 'ghostel-enable-title-tracking)
    (setq-local ghostel-enable-title-tracking nil))))

(defun claude-code-ide--apply-ghostel-evil-escape ()
  "Set the buffer-local ESC routing for the current ghostel buffer.
Overrides `evil-ghostel--escape-mode' with
`claude-code-ide-ghostel-evil-escape' so ESC behaves as configured in
Claude Code sessions only, without touching the global
`evil-ghostel-escape' default.  A nil setting leaves the value that
`evil-ghostel-mode' derived from the global default in place.  No-op
unless `evil-ghostel-mode' is active in this buffer."
  (when (and claude-code-ide-ghostel-evil-escape
             (bound-and-true-p evil-ghostel-mode))
    (setq-local evil-ghostel--escape-mode claude-code-ide-ghostel-evil-escape)))

(defun claude-code-ide--terminal-send-string (string)
  "Send STRING to the terminal in the current buffer."
  (cond
   ((eq claude-code-ide-terminal-backend 'vterm)
    (vterm-send-string string))
   ((eq claude-code-ide-terminal-backend 'eat)
    (when eat-terminal
      (eat-term-send-string eat-terminal string)))
   ((eq claude-code-ide-terminal-backend 'ghostel)
    (if (fboundp 'ghostel-send-string)
        (ghostel-send-string string)
      (when-let* ((process (get-buffer-process (current-buffer))))
        (process-send-string process string))))
   (t
    (error "Unknown terminal backend: %s" claude-code-ide-terminal-backend))))

(defun claude-code-ide--terminal-send-escape ()
  "Send escape key to the terminal in the current buffer."
  (cond
   ((eq claude-code-ide-terminal-backend 'vterm)
    (vterm-send-escape))
   ((eq claude-code-ide-terminal-backend 'eat)
    (when eat-terminal
      (eat-term-send-string eat-terminal "\e")))
   ((eq claude-code-ide-terminal-backend 'ghostel)
    (claude-code-ide--terminal-send-string "\e"))
   (t
    (error "Unknown terminal backend: %s" claude-code-ide-terminal-backend))))

(defun claude-code-ide--terminal-send-return ()
  "Send return key to the terminal in the current buffer."
  (cond
   ((eq claude-code-ide-terminal-backend 'vterm)
    (vterm-send-return))
   ((eq claude-code-ide-terminal-backend 'eat)
    (when eat-terminal
      (eat-term-send-string eat-terminal "\r")))
   ((eq claude-code-ide-terminal-backend 'ghostel)
    (claude-code-ide--terminal-send-string "\r"))
   (t
    (error "Unknown terminal backend: %s" claude-code-ide-terminal-backend))))

(defun claude-code-ide--terminal-redraw ()
  "Repaint the terminal display in the current buffer from terminal state."
  (cond
   ((eq claude-code-ide-terminal-backend 'vterm)
    (when (and (bound-and-true-p vterm--term)
               (fboundp 'vterm--redraw))
      (vterm--redraw vterm--term)))
   ((eq claude-code-ide-terminal-backend 'eat)
    ;; eat: ask the running program to repaint via Ctrl-L
    (when (bound-and-true-p eat-terminal)
      (eat-term-send-string eat-terminal "\f")))
   (t
    (error "Unknown terminal backend: %s" claude-code-ide-terminal-backend))))

(defun claude-code-ide--sync-terminal-dimensions (buffer window)
  "Sync terminal dimensions in BUFFER to match WINDOW size.
This ensures the terminal process has the correct dimensions after
the buffer has been displayed in its final window, which may differ
from the window where it was initially created."
  (when (and buffer window (buffer-live-p buffer) (window-live-p window))
    (with-current-buffer buffer
      (when-let* ((proc (get-buffer-process buffer)))
        (let ((height (window-body-height window))
              (width (window-body-width window)))
          (if (eq claude-code-ide-terminal-backend 'ghostel)
              (progn
                (when (fboundp 'ghostel--window-adjust-process-window-size)
                  (ghostel--window-adjust-process-window-size proc (list window)))
                (set-process-window-size proc height width))
            (set-process-window-size proc height width)))))))

(defun claude-code-ide--setup-terminal-keybindings ()
  "Set up keybindings for the Claude Code terminal buffer.
This function binds:
- M-RET (Alt-Return) to insert a newline
- C-<escape> to send escape"
  (cond
   ((eq claude-code-ide-terminal-backend 'vterm)
    ;; For vterm, we set up local keybindings in vterm-mode-map
    (local-set-key (kbd "S-<return>") #'claude-code-ide-insert-newline)
    (local-set-key (kbd "C-<escape>") #'claude-code-ide-send-escape))
   ((eq claude-code-ide-terminal-backend 'eat)
    ;; For eat, we need to modify the semi-char mode map which is the default
    ;; We use local-set-key to make it buffer-local
    (local-set-key (kbd "S-<return>") #'claude-code-ide-insert-newline)
    (local-set-key (kbd "C-<escape>") #'claude-code-ide-send-escape))
   ((eq claude-code-ide-terminal-backend 'ghostel)
    (local-set-key (kbd "S-<return>") #'claude-code-ide-insert-newline)
    (local-set-key (kbd "C-<escape>") #'claude-code-ide-send-escape))
   (t
    (error "Unknown terminal backend: %s" claude-code-ide-terminal-backend))))

;;; Terminal Reflow Glitch Prevention
;;
;; This section implements a workaround for Claude Code bug #1422
;; where terminal reflows during height-only changes can cause
;; uncontrollable scrolling. This code should be removed once
;; the upstream bug is fixed.
;; See: https://github.com/anthropics/claude-code/issues/1422

(defun claude-code-ide--terminal-resize-handler ()
  "Retrieve the terminal's resize handling function based on backend."
  (pcase claude-code-ide-terminal-backend
    ('vterm #'vterm--window-adjust-process-window-size)
    ('eat #'eat--adjust-process-window-size)
    ;; Ghostel manages resizing differently enough that the vterm/eat
    ;; reflow workaround should stay disabled for it.
    ('ghostel nil)
    (_ (error "Unsupported terminal backend: %s" claude-code-ide-terminal-backend))))

(defun claude-code-ide--terminal-scroll-mode-active-p ()
  "Determine if terminal is currently in scroll/copy mode."
  (pcase claude-code-ide-terminal-backend
    ('vterm (bound-and-true-p vterm-copy-mode))
    ('eat (not (bound-and-true-p eat--semi-char-mode)))
    (_ nil)))

(defconst claude-code-ide--session-buffer-prefixes
  '("*claude-code[" "*opencode[" "*pi[")
  "Buffer name prefixes used by claude-code-ide backends.")

(defun claude-code-ide-session-buffer-p (buffer)
  "Return non-nil if BUFFER belongs to any claude-code-ide backend session."
  (when-let* ((name (if (stringp buffer) buffer (buffer-name buffer))))
    (cl-some (lambda (prefix)
               (string-prefix-p prefix name))
             claude-code-ide--session-buffer-prefixes)))

(defun claude-code-ide--session-buffer-p (buffer)
  "Backward-compatible alias for `claude-code-ide-session-buffer-p'."
  (claude-code-ide-session-buffer-p buffer))

(defun claude-code-ide--terminal-reflow-filter (original-fn &rest args)
  "Filter terminal reflows to prevent height-only resize triggers.
This wraps ORIGINAL-FN to suppress reflow signals unless the terminal
width has actually changed, working around the scrolling glitch."
  (let* ((base-result (apply original-fn args))
         (dimensions-stable t))
    ;; Examine each window showing a Claude session
    (dolist (win (window-list))
      (when-let* ((buf (window-buffer win))
                  ((claude-code-ide--session-buffer-p buf)))
        (let* ((new-width (window-width win))
               (cached-width (window-parameter win 'claude-code-ide-cached-width)))
          ;; Width change detected
          (unless (eql new-width cached-width)
            (setq dimensions-stable nil)
            (set-window-parameter win 'claude-code-ide-cached-width new-width)))))
    ;; Decide whether to allow reflow
    (cond
     ;; Not in a Claude buffer - pass through
     ((not (claude-code-ide--session-buffer-p (current-buffer)))
      base-result)
     ;; In scroll mode - suppress reflow
     ((claude-code-ide--terminal-scroll-mode-active-p)
      nil)
     ;; Dimensions changed - allow reflow
     ((not dimensions-stable)
      base-result)
     ;; No width change - suppress reflow
     (t nil))))

(defun claude-code-ide--window-size-change-hook (frame)
  "Sync terminal dimensions for Opencode windows in FRAME on resize.
This runs independently of the reflow filter, ensuring opencode terminal
processes always have correct dimensions. Only applies to opencode buffers
since the same sync for claude-code would trigger the scrolling glitch."
  (dolist (win (window-list frame))
    (when-let* ((buf (window-buffer win))
                (name (buffer-name buf))
                ((string-prefix-p "*opencode[" name))
                (proc (get-buffer-process buf)))
      (set-process-window-size proc
                               (window-body-height win)
                               (window-body-width win)))))


;;; Helper Functions

(defun claude-code-ide--default-buffer-name (directory)
  "Generate default buffer name for DIRECTORY."
  (format "%s%s]*"
          (claude-code-ide--backend-buffer-prefix)
          (file-name-nondirectory (directory-file-name directory))))

(defun claude-code-ide--get-working-directory ()
  "Get the current working directory (project root or current directory)."
  (if-let* ((project (project-current)))
      (expand-file-name (project-root project))
    (expand-file-name default-directory)))

(defun claude-code-ide--get-buffer-name (&optional directory)
  "Get the buffer name for the Claude Code session in DIRECTORY.
If DIRECTORY is not provided, use the current working directory."
  (funcall claude-code-ide-buffer-name-function
           (or directory (claude-code-ide--get-working-directory))))

(defun claude-code-ide--get-process (&optional directory)
  "Get the Claude Code process for DIRECTORY or current working directory."
  (gethash (or directory (claude-code-ide--get-working-directory))
           claude-code-ide--processes))

(defun claude-code-ide--set-process (process &optional directory)
  "Set the Claude Code PROCESS for DIRECTORY or current working directory."
  ;; Check if this is the first session starting
  (when (= (hash-table-count claude-code-ide--processes) 0)
    ;; Register window-size hook for opencode to keep terminal dims in sync
    ;; even when the reflow filter suppresses height-only resize signals
    (when (claude-code-ide--opencode-p)
      (add-hook 'window-size-change-functions #'claude-code-ide--window-size-change-hook))
    ;; Apply reflow-glitch prevention advice for the first session.
    ;; Backends without a resize handler (ghostel) return nil.
    (when-let* ((resize-handler
                (and claude-code-ide-prevent-reflow-glitch
                     (claude-code-ide--terminal-resize-handler))))
      (advice-add resize-handler
                  :around #'claude-code-ide--terminal-reflow-filter)))
  (puthash (or directory (claude-code-ide--get-working-directory))
           process
           claude-code-ide--processes))

(defun claude-code-ide--cleanup-dead-processes ()
  "Remove entries for dead processes from the process table."
  (maphash (lambda (directory process)
             (unless (process-live-p process)
               (remhash directory claude-code-ide--processes)))
           claude-code-ide--processes))

(defun claude-code-ide--cleanup-all-sessions ()
  "Clean up all active Claude Code sessions."
  (maphash (lambda (directory process)
             (when (process-live-p process)
               (claude-code-ide--cleanup-on-exit directory)))
           claude-code-ide--processes))

;; Ensure cleanup on Emacs exit
(add-hook 'kill-emacs-hook #'claude-code-ide--cleanup-all-sessions)

(defun claude-code-ide--display-buffer-in-side-window (buffer)
  "Display BUFFER in a side window according to customization.
The window is displayed on the side specified by
`claude-code-ide-window-side' with dimensions from
`claude-code-ide-window-width' or `claude-code-ide-window-height'.
If `claude-code-ide-focus-on-open' is non-nil, the window is selected."
  (let ((window
         (if claude-code-ide-use-side-window
             ;; Use side window
             (let* ((side claude-code-ide-window-side)
                    (slot 0)
                    (window-parameters '((no-delete-other-windows . t)))
                    (display-buffer-alist
                     `((,(regexp-quote (buffer-name buffer))
                        (display-buffer-in-side-window)
                        (side . ,side)
                        (slot . ,slot)
                        ,@(when (memq side '(left right))
                            `((window-width
                               . ,(lambda (win)
                                    (let ((delta (- claude-code-ide-window-width
                                                    (window-body-width win))))
                                      (unless (zerop delta)
                                        (window-resize win delta t)))))))
                        ,@(when (memq side '(top bottom))
                            `((window-height . ,claude-code-ide-window-height)))
                        (window-parameters . ,window-parameters)))))
               (display-buffer buffer))
           ;; Use regular buffer
           (display-buffer buffer))))
    ;; Update last accessed buffer whenever we display a Claude buffer
    (setq claude-code-ide--last-accessed-buffer buffer)
    ;; Select the window to give it focus if configured to do so
    (when (and window claude-code-ide-focus-on-open)
      (select-window window))
    ;; For bottom/top windows, explicitly set and preserve the height
    (when (and window
               claude-code-ide-use-side-window
               (memq claude-code-ide-window-side '(top bottom)))
      (set-window-text-height window claude-code-ide-window-height)
      (set-window-dedicated-p window t))
    ;; Sync terminal dimensions with the actual window size
    ;; This is necessary because vterm/eat may have been created with
    ;; different dimensions before being displayed in this window
    (when window
      (claude-code-ide--sync-terminal-dimensions buffer window))
    window))

(defvar claude-code-ide--cleanup-in-progress nil
  "Flag to prevent recursive cleanup calls.")

(defvar claude-code-ide--buffer-being-killed nil
  "Session buffer whose `kill-buffer-hook' is running cleanup.
Cleanup must not kill this buffer again: a nested `kill-buffer' finishes
it early, and the remaining hooks, such as ghostel's, then run in
another buffer and stop that buffer's terminal.")

(defun claude-code-ide--cleanup-on-buffer-kill (directory)
  "Clean up the session for DIRECTORY from its buffer's `kill-buffer-hook'."
  (let ((claude-code-ide--buffer-being-killed (current-buffer)))
    (claude-code-ide--cleanup-on-exit directory)))

(defun claude-code-ide--cleanup-on-exit (directory)
  "Clean up MCP server and process tracking when session exits for DIRECTORY."
  (unless claude-code-ide--cleanup-in-progress
    (setq claude-code-ide--cleanup-in-progress t)
    (unwind-protect
        (progn
          ;; Remove from process table
          (remhash directory claude-code-ide--processes)
          ;; Check if this was the last session
          (when (= (hash-table-count claude-code-ide--processes) 0)
            ;; Remove window-size hook (opencode only)
            (when (claude-code-ide--opencode-p)
              (remove-hook 'window-size-change-functions
                           #'claude-code-ide--window-size-change-hook))
            ;; Remove reflow-glitch prevention advice
            (when-let* ((resize-handler
                        (and claude-code-ide-prevent-reflow-glitch
                             (claude-code-ide--terminal-resize-handler))))
              (advice-remove resize-handler
                             #'claude-code-ide--terminal-reflow-filter)))
          ;; Remove vterm rendering optimization if no sessions remain
          (when (and (eq claude-code-ide-terminal-backend 'vterm)
                     claude-code-ide-vterm-anti-flicker
                     (= (hash-table-count claude-code-ide--processes) 0))
            (advice-remove 'vterm--filter #'claude-code-ide--vterm-smart-renderer))
          ;; Clean up opencode buffer tracking hook (no-op for claude backend)
          (when (claude-code-ide--opencode-p)
            (claude-code-ide--teardown-opencode-buffer-tracking
             (gethash directory claude-code-ide--session-ids)))
          ;; Restore opencode.jsonc (no-op for claude backend)
          (claude-code-ide--opencode-remove-mcp)
          ;; Stop WebSocket MCP server (claude only)
          (unless (claude-code-ide--opencode-p)
            (claude-code-ide-mcp-stop-session directory))
          ;; Notify MCP tools server about session end with session ID.
          ;; The kill-buffer hook and the process sentinel can both run
          ;; this cleanup; only the first run may decrement the session
          ;; count, or the shared tools server stops under other sessions.
          (when-let* ((session-id (gethash directory claude-code-ide--session-ids)))
            (claude-code-ide-mcp-server-session-ended session-id)
            ;; Clean up session ID mapping
            (remhash directory claude-code-ide--session-ids))
          ;; Kill the vterm buffer if it exists
          (let ((buffer-name (claude-code-ide--get-buffer-name directory)))
            (when-let* ((buffer (get-buffer buffer-name)))
              (when (and (buffer-live-p buffer)
                         (not (eq buffer claude-code-ide--buffer-being-killed)))
                (let ((kill-buffer-hook nil) ; Disable hooks to prevent recursion
                      (kill-buffer-query-functions nil)) ; Don't ask for confirmation
                  (kill-buffer buffer)))))
          (claude-code-ide-debug "Cleaned up %s session for %s"
                                 (claude-code-ide--backend-name)
                                 (file-name-nondirectory (directory-file-name directory))))
      (setq claude-code-ide--cleanup-in-progress nil))))

;;; CLI Detection

(defun claude-code-ide--detect-cli ()
  "Detect if the selected backend CLI is available."
  (let* ((cli-path (claude-code-ide--backend-cli-path))
         (available (condition-case nil
                        (eq (call-process cli-path nil nil nil "--version") 0)
                      (error nil))))
    (setq claude-code-ide--cli-available available)))

(defun claude-code-ide--ensure-cli ()
  "Ensure the selected backend CLI is available, detect if needed."
  (unless claude-code-ide--cli-available
    (claude-code-ide--detect-cli))
  claude-code-ide--cli-available)

;;; Commands

(defun claude-code-ide--toggle-existing-window (existing-buffer working-dir)
  "Toggle visibility of EXISTING-BUFFER window for WORKING-DIR.
If the window is visible, it will be hidden.
If the window is not visible, it will be shown in a side window."
  (let ((window (get-buffer-window existing-buffer)))
    (if window
        ;; Window is visible, hide it
        (progn
          ;; Track this buffer as last accessed when closing
          (setq claude-code-ide--last-accessed-buffer existing-buffer)
          (delete-window window)
          (claude-code-ide-debug "%s window hidden" (claude-code-ide--backend-name)))
      ;; Window is not visible, show it
      (progn
        (claude-code-ide--display-buffer-in-side-window existing-buffer)
        ;; Update the original tab when showing the window
        (when-let* ((session (claude-code-ide-mcp--get-session-for-project working-dir)))
          (when (fboundp 'tab-bar--current-tab)
            (setf (claude-code-ide-mcp-session-original-tab session) (tab-bar--current-tab))))
        (claude-code-ide-debug "%s window shown" (claude-code-ide--backend-name))))))

(defun claude-code-ide--build-claude-command (&optional continue resume session-id)
  "Build the Claude command with optional flags.
If CONTINUE is non-nil, add the -c flag.
If RESUME is non-nil, add the -r flag.
If SESSION-ID is provided, it's included in the MCP server URL path.
If `claude-code-ide-cli-debug' is non-nil, add the -d flag.
If `claude-code-ide-system-prompt' is non-nil, add the --append-system-prompt flag.
Additional flags from `claude-code-ide-cli-extra-flags' are also included."
  (let ((claude-cmd claude-code-ide-cli-path))
    ;; Add debug flag if enabled
    (when claude-code-ide-cli-debug
      (setq claude-cmd (concat claude-cmd " -d")))
    ;; Add resume flag if requested
    (when resume
      (setq claude-cmd (concat claude-cmd " -r")))
    ;; Add continue flag if requested
    (when continue
      (setq claude-cmd (concat claude-cmd " -c")))
    ;; Add append-system-prompt flag with Emacs context
    (let ((emacs-prompt "IMPORTANT: Connected to Emacs via claude-code-ide.el integration. Emacs uses mixed coordinates: Lines: 1-based (line 1 = first line), Columns: 0-based (column 0 = first column). Example: First character in file is at line 1, column 0. Available: xref (LSP), tree-sitter, imenu, project.el, flycheck/flymake diagnostics. Context-aware with automatic project/file/selection tracking.")
          (combined-prompt nil))
      ;; Always include the Emacs-specific prompt
      (setq combined-prompt emacs-prompt)
      ;; Append user's custom prompt if set
      (when claude-code-ide-system-prompt
        (setq combined-prompt (concat combined-prompt "\n\n" claude-code-ide-system-prompt)))
      ;; Add the combined prompt to the command
      (setq claude-cmd (concat claude-cmd " --append-system-prompt "
                               (shell-quote-argument combined-prompt))))
    ;; Add any extra flags
    (when (and claude-code-ide-cli-extra-flags
               (not (string-empty-p claude-code-ide-cli-extra-flags)))
      (setq claude-cmd (concat claude-cmd " " claude-code-ide-cli-extra-flags)))
    ;; Add MCP tools config if enabled
    (when (claude-code-ide-mcp-server-ensure-server)
      (when-let* ((config (claude-code-ide-mcp-server-get-config session-id)))
        (let ((json-str (json-encode config)))
          (claude-code-ide-debug "MCP tools config JSON: %s" json-str)
          ;; For vterm, we need to escape for sh -c context
          ;; First escape backslashes, then quotes
          (setq json-str (replace-regexp-in-string "\\\\" "\\\\\\\\" json-str))
          (setq json-str (replace-regexp-in-string "\"" "\\\\\"" json-str))
          (setq claude-cmd (concat claude-cmd " --mcp-config \"" json-str "\""))
          ;; Add allowedTools flag if configured
          (let ((allowed-tools
                 (cond
                  ;; Auto mode: get all emacs-tools names
                  ((eq claude-code-ide-mcp-allowed-tools 'auto)
                   (mapconcat 'identity (claude-code-ide-mcp-server-get-tool-names "mcp__emacs-tools__") " "))
                  ;; List of specific tools
                  ((listp claude-code-ide-mcp-allowed-tools)
                   (mapconcat 'identity claude-code-ide-mcp-allowed-tools " "))
                  ;; String pattern or nil
                  (t claude-code-ide-mcp-allowed-tools))))
            (when allowed-tools
              (setq claude-cmd (concat claude-cmd " --allowedTools " allowed-tools)))))))
    claude-cmd))

(defun claude-code-ide--write-mcp-config-temp-file (config)
  "Write MCP CONFIG JSON to a temp file and return its path."
  (let ((file (make-temp-file "claude-code-ide-mcp-" nil ".json"))
        (json-str (json-encode config)))
    (with-temp-file file
      (insert json-str))
    file))

(defun claude-code-ide--build-pi-command (&optional continue resume session-id)
  "Build the pi command with optional flags.
If CONTINUE is non-nil, add the -c flag.
If RESUME is non-nil, add the -r flag.
If SESSION-ID is provided, it's included in the MCP server URL path.
If `claude-code-ide-pi-model' is non-nil, add the --model flag.
If `claude-code-ide-system-prompt' is non-nil, add the --append-system-prompt flag.
Additional flags from `claude-code-ide-cli-extra-flags' are also included."
  (let ((cmd (claude-code-ide--backend-cli-path)))
    ;; Add resume flag if requested
    (when resume
      (setq cmd (concat cmd " -r")))
    ;; Add continue flag if requested
    (when continue
      (setq cmd (concat cmd " -c")))
    ;; Add model if configured
    (when claude-code-ide-pi-model
      (setq cmd (concat cmd " --model " (shell-quote-argument claude-code-ide-pi-model))))
    ;; Add append-system-prompt flag with Emacs context
    (let ((emacs-prompt "IMPORTANT: Connected to Emacs via claude-code-ide.el integration. Emacs uses mixed coordinates: Lines: 1-based (line 1 = first line), Columns: 0-based (column 0 = first column). Example: First character in file is at line 1, column 0. Available: xref (LSP), tree-sitter, imenu, project.el, flycheck/flymake diagnostics. Context-aware with automatic project/file/selection tracking. For edits to existing files, prefer showing an `openDiff` review first, then apply `edit`/`write` after confirmation.")
          (combined-prompt nil))
      (setq combined-prompt emacs-prompt)
      (when claude-code-ide-system-prompt
        (setq combined-prompt (concat combined-prompt "\n\n" claude-code-ide-system-prompt)))
      (setq cmd (concat cmd " --append-system-prompt "
                        (shell-quote-argument combined-prompt))))
    ;; Add any extra flags
    (when (and claude-code-ide-cli-extra-flags
               (not (string-empty-p claude-code-ide-cli-extra-flags)))
      (setq cmd (concat cmd " " claude-code-ide-cli-extra-flags)))
    ;; Add MCP config if enabled
    (when (claude-code-ide-mcp-server-ensure-server)
      (when-let* ((config (claude-code-ide-mcp-server-get-config session-id)))
        (let* ((json-str (json-encode config))
               (config-path (claude-code-ide--write-mcp-config-temp-file config)))
          (claude-code-ide-debug "MCP tools config JSON (pi): %s" json-str)
          (claude-code-ide-debug "MCP config path (pi): %s" config-path)
          ;; pi expects --mcp-config PATH (not inline JSON).
          (setq cmd (concat cmd " --mcp-config " (shell-quote-argument config-path)))
          ;; NOTE: Do not pass tool allowlist flags to pi.
          ;; pi's --tools is global allowlist; passing MCP-only names can
          ;; hide built-in tools (read/bash/edit/write). Keep CLI defaults.
          )))
    cmd))

(defun claude-code-ide--build-opencode-command (&optional continue session-id)
  "Build the opencode command with optional flags.
If CONTINUE is non-nil, add the -c flag.
SESSION-ID is used to register the MCP endpoint with the correct session path.
Additional flags from `claude-code-ide-cli-extra-flags' are also included."
  (let ((cmd "opencode"))
    ;; Add continue flag if requested
    (when continue
      (setq cmd (concat cmd " -c")))
    ;; Add model if configured
    (when claude-code-ide-open-code-model
      (setq cmd (concat cmd " -m " (shell-quote-argument claude-code-ide-open-code-model))))
    ;; Add agent if configured
    (when claude-code-ide-open-code-agent
      (setq cmd (concat cmd " --agent " (shell-quote-argument claude-code-ide-open-code-agent))))
    ;; Add any extra flags
    (when (and claude-code-ide-cli-extra-flags
               (not (string-empty-p claude-code-ide-cli-extra-flags)))
      (setq cmd (concat cmd " " claude-code-ide-cli-extra-flags)))
    ;; Register MCP tools in opencode.jsonc
    (when (claude-code-ide-mcp-server-ensure-server)
      (let ((port (claude-code-ide-mcp-server-get-port)))
        (when port
          (claude-code-ide--opencode-add-mcp port session-id)
          (claude-code-ide-debug "Registered Emacs MCP server in opencode.jsonc on port %d session %s"
                                 port session-id))))
    cmd))

(defun claude-code-ide--terminal-position-keeper (window-list)
  "Maintain stable terminal view position across window switches.
WINDOW-LIST contains windows requiring position synchronization.
Implements intelligent scroll management to preserve user context
when navigating between terminal and other buffers."
  (unless (claude-code-ide--terminal-scroll-mode-active-p)
    (dolist (win window-list)
      (if (eq win 'buffer)
          ;; Direct buffer point update
          (goto-char (eat-term-display-cursor eat-terminal))
        ;; Window-specific position management
        (let ((terminal-point (eat-term-display-cursor eat-terminal)))
          ;; Update window point to match terminal state
          (set-window-point win terminal-point)
          ;; Apply smart positioning strategy
          (cond
           ;; Terminal at bottom: maintain bottom alignment for active prompts
           ((>= terminal-point (- (point-max) 2))
            (with-selected-window win
              (goto-char terminal-point)
              (recenter -1)))  ; Pin to bottom
           ;; Terminal out of view: restore visibility
           ((not (pos-visible-in-window-p terminal-point win))
            (with-selected-window win
              (goto-char terminal-point)
              (recenter)))))))))

(defun claude-code-ide--parse-command-string (command-string)
  "Parse a command string into (program . args) for terminal exec APIs.
COMMAND-STRING is a shell command line to parse.
Returns a cons cell (program . args) where program is the executable
and args is a list of arguments."
  (let ((parts (split-string-shell-command command-string)))
    (cons (car parts) (cdr parts))))

(defun claude-code-ide--resolve-program (program)
  "Return an absolute path for PROGRAM when it resolves locally.
A bare name is looked up via `exec-path'; a name with a directory
component is expanded relative to `default-directory'.  Returns
PROGRAM unchanged when the lookup fails, leaving the missing
executable for the terminal backend to report.

Ghostel's native PTY path (ghostel 0.35.x) execs PROGRAM against the
raw process environment, whose PATH can be missing `exec-path'
entries that the rest of the package resolves against; passing an
absolute path sidesteps that lookup."
  (or (if (file-name-directory program)
          (expand-file-name program)
        (executable-find program))
      program))


(defun claude-code-ide--create-terminal-session (buffer-name working-dir port continue resume session-id)
  "Create a new terminal session for the selected AI CLI.
BUFFER-NAME is the name for the terminal buffer.
WORKING-DIR is the working directory.
PORT is the MCP server port.
CONTINUE is whether to continue the most recent conversation.
RESUME is whether to resume a previous conversation.
SESSION-ID is the unique identifier for this session.

Returns a cons cell of (buffer . process) on success.
Signals an error if terminal fails to initialize."
  ;; Ensure terminal backend is available before proceeding
  (claude-code-ide--terminal-ensure-backend)
  (let* ((ai-cmd (cond
                  ((claude-code-ide--opencode-p)
                   (claude-code-ide--build-opencode-command continue session-id))
                  ((claude-code-ide--pi-p)
                   (claude-code-ide--build-pi-command continue resume session-id))
                  (t
                   (claude-code-ide--build-claude-command continue resume session-id))))
         (default-directory working-dir)
         (env-vars (cond
                    ((claude-code-ide--opencode-p)
                     (append (list "TERM_PROGRAM=emacs")
                             (when claude-code-ide--opencode-mcp-content
                               (list (concat "OPENCODE_CONFIG_CONTENT="
                                             claude-code-ide--opencode-mcp-content)))))
                    ((claude-code-ide--pi-p)
                     (list "TERM_PROGRAM=emacs"))
                    (t
                     (append (list (format "CLAUDE_CODE_SSE_PORT=%d" port)
                                   "TERM_PROGRAM=emacs"
                                   "FORCE_CODE_TERMINAL=true")
                             (when claude-code-ide-no-flicker
                               (list "CLAUDE_CODE_NO_FLICKER=1")))))))
    ;; Log the command for debugging
    (claude-code-ide-debug "Starting %s with command: %s" (claude-code-ide--backend-name) ai-cmd)
    (claude-code-ide-debug "Working directory: %s" working-dir)
    (claude-code-ide-debug "Session ID: %s" session-id)
    (claude-code-ide-debug "Terminal backend: %s" claude-code-ide-terminal-backend)

    (cond
     ;; vterm backend
     ((eq claude-code-ide-terminal-backend 'vterm)
      (let* ((vterm-buffer-name buffer-name)
              ;; Set vterm-shell to run the AI CLI directly
              (vterm-shell ai-cmd)
             ;; vterm uses vterm-environment for passing env vars
             (vterm-environment (append env-vars vterm-environment)))
        ;; Create vterm buffer without switching to it
        (let ((buffer (save-window-excursion
                        (vterm vterm-buffer-name))))
          ;; Check if vterm successfully created a buffer
          (unless buffer
            (error "Failed to create vterm buffer.  Please ensure vterm is properly installed and compiled"))
          ;; Configure vterm buffer for optimal performance
          (with-current-buffer buffer
            (claude-code-ide--configure-vterm-buffer))
          ;; Get the process that vterm created
          (let ((process (get-buffer-process buffer)))
            (unless process
              (error "Failed to get vterm process.  The vterm module may not be compiled correctly"))
            ;; Check if buffer is still alive
            (unless (buffer-live-p buffer)
              (error "Vterm buffer was killed during initialization"))
            (cons buffer process)))))

     ;; eat backend
     ((eq claude-code-ide-terminal-backend 'eat)
      (let* ((buffer (get-buffer-create buffer-name))
             (eat-term-name "xterm-256color")
             ;; Parse command string into program and args
             (cmd-parts (claude-code-ide--parse-command-string ai-cmd))
             (program (car cmd-parts))
             (args (cdr cmd-parts)))
        (with-current-buffer buffer
          ;; Set up eat mode
          (unless (eq major-mode 'eat-mode)
            (eat-mode))
          ;; Configure position preservation if enabled
          (when claude-code-ide-eat-preserve-position
            (setq-local eat--synchronize-scroll-function
                        #'claude-code-ide--terminal-position-keeper))
          ;; Prepend our env vars to the buffer-local process-environment
          (setq-local process-environment
                      (append env-vars process-environment))
          (eat-exec buffer buffer-name program nil args)
          ;; Get the process
          (let ((process (get-buffer-process buffer)))
            (unless process
              (error "Failed to create eat process.  Please ensure eat is properly installed"))
            (cons buffer process)))))

     ;; ghostel backend
     ((eq claude-code-ide-terminal-backend 'ghostel)
      (let* ((cmd-parts (claude-code-ide--parse-command-string ai-cmd))
             (program (claude-code-ide--resolve-program (car cmd-parts)))
             (args (cdr cmd-parts))
             (buffer nil))
        (when-let* ((stale-buffer (get-buffer buffer-name)))
          (kill-buffer stale-buffer))
        (setq buffer (get-buffer-create buffer-name))
        (unless (buffer-live-p buffer)
          (error "Failed to create ghostel buffer.  Please ensure ghostel is properly installed"))
        (with-current-buffer buffer
          (setq default-directory working-dir)
          (claude-code-ide--disable-ghostel-title-tracking)
          ;; Let `claude-code-ide--cleanup-on-exit' be the single place that
          ;; kills the buffer.  Otherwise ghostel's sentinel kills the buffer
          ;; first, firing `kill-buffer-hook' → cleanup-on-exit, and then our
          ;; wrapping sentinel runs cleanup-on-exit a second time.
          (setq-local ghostel-kill-buffer-on-exit nil)
          ;; Enter the mode before `ghostel-exec' would: mode hooks such as
          ;; envrc `setq-local' `process-environment', and doing that inside
          ;; a let-binding of it logs "buffer-local while let-bound".
          (ghostel-mode)
          (setq-local process-environment (append env-vars process-environment))
          (let ((process (ghostel-exec buffer program args)))
            ;; `ghostel-mode' resets buffer-local variables.
            (claude-code-ide--disable-ghostel-title-tracking)
            (setq-local ghostel-kill-buffer-on-exit nil)
            ;; `ghostel-mode-hook' has run by now, so if `evil-ghostel-mode'
            ;; is enabled it has already seeded `evil-ghostel--escape-mode'
            ;; from the global default; override it for this buffer only.
            (claude-code-ide--apply-ghostel-evil-escape)
            (unless process
              (error "Failed to create ghostel process.  Please ensure ghostel is properly installed"))
            ;; Chain ghostel's own sentinel so its buffer-local timers,
            ;; focus-change hook, and `ghostel-exit-functions' still run
            ;; when `claude-code-ide--start-session' installs its own
            ;; sentinel on top.  Without this, ghostel teardown is skipped.
            (process-put process 'claude-code-ide--ghostel-sentinel
                         (process-sentinel process))
            (cons buffer process)))))

     (t
      (error "Unknown terminal backend: %s" claude-code-ide-terminal-backend)))))

(defun claude-code-ide--start-session (&optional continue resume)
  "Start a session for the current AI backend.
If CONTINUE is non-nil, pass the continue flag.
If RESUME is non-nil, pass the resume flag.

This function handles:
- CLI availability checking
- Dead process cleanup
- Existing session detection and window toggling
- New session creation with MCP server setup
- Process and buffer lifecycle management"
  (unless (claude-code-ide--ensure-cli)
    (user-error "%s CLI not available. Please install it and ensure it's in PATH"
                (claude-code-ide--backend-name)))

  ;; Clean up any dead processes first
  (claude-code-ide--cleanup-dead-processes)

  (let* ((working-dir (claude-code-ide--get-working-directory))
         (buffer-name (claude-code-ide--get-buffer-name))
         (existing-buffer (get-buffer buffer-name))
         (existing-process (claude-code-ide--get-process working-dir)))

    ;; If buffer exists and process is alive, toggle the window
    (if (and existing-buffer
             (buffer-live-p existing-buffer)
             existing-process)
        (claude-code-ide--toggle-existing-window existing-buffer working-dir)
      ;; Ensure the selected terminal backend is available before starting MCP
      (claude-code-ide--terminal-ensure-backend)
      ;; Start MCP server with project directory
      (let ((port nil)
            (session-id (format "%s-%s-%s"
                                (file-name-nondirectory (directory-file-name working-dir))
                                (format-time-string "%Y%m%d-%H%M%S")
                                (cond
                                 ((claude-code-ide--opencode-p) "open")
                                 ((claude-code-ide--pi-p) "pi")
                                 (t "claude")))))
        (condition-case err
            (progn
              ;; Start MCP server (WebSocket IDE server for Claude, skip for opencode)
              (setq port (if (claude-code-ide--opencode-p)
                             0
                           (claude-code-ide-mcp-start working-dir)))
              ;; Create new terminal session
              (let* ((buffer-and-process (claude-code-ide--create-terminal-session
                                          buffer-name working-dir port continue resume session-id))
                     (buffer (car buffer-and-process))
                     (process (cdr buffer-and-process)))
                ;; Notify MCP tools server about new session with session info
                (claude-code-ide-mcp-server-session-started session-id working-dir buffer)
                ;; For opencode: track active buffer via hook (WebSocket server not available)
                (when (claude-code-ide--opencode-p)
                  (claude-code-ide--setup-opencode-buffer-tracking session-id))
                (claude-code-ide--set-process process working-dir)
                ;; Store session ID for cleanup
                (puthash working-dir session-id claude-code-ide--session-ids)
                ;; Set up process sentinel to clean up when Claude exits.
                ;; The ghostel backend stashes its native sentinel on the
                ;; process so we can chain it here — otherwise ghostel's
                ;; buffer-local timers and focus-change hook never tear down.
                (let ((prev-sentinel (process-get process 'claude-code-ide--ghostel-sentinel)))
                  (set-process-sentinel process
                                        (lambda (proc event)
                                          (when prev-sentinel
                                            (ignore-errors (funcall prev-sentinel proc event)))
                                          ;; Check for abnormal exit with error code
                                          (when (string-match "exited abnormally with code \\([0-9]+\\)" event)
                                            (let ((exit-code (match-string 1 event)))
                                              (claude-code-ide-debug "%s process exited with code %s, event: %s"
                                                                     (claude-code-ide--backend-name) exit-code event)
                                              (message "%s exited with error code %s"
                                                       (claude-code-ide--backend-name) exit-code)))
                                          (when (or (string-match "finished" event)
                                                    (string-match "exited" event)
                                                    (string-match "killed" event)
                                                    (string-match "terminated" event))
                                            (claude-code-ide--cleanup-on-exit working-dir)))))
                ;; Also add buffer kill hook as a backup
                (with-current-buffer buffer
                  (add-hook 'kill-buffer-hook
                            (lambda ()
                              (claude-code-ide--cleanup-on-buffer-kill working-dir))
                            nil t)
                  ;; Set up terminal keybindings
                  (claude-code-ide--setup-terminal-keybindings)
                  ;; Add terminal-specific exit hooks
                  (cond
                   ((eq claude-code-ide-terminal-backend 'vterm)
                    ;; Add vterm exit hook to ensure buffer is killed when process exits
                    ;; vterm runs Claude directly, no shell involved
                    (add-hook 'vterm-exit-functions
                              (lambda (&rest _)
                                (when (buffer-live-p buffer)
                                  (kill-buffer buffer)))
                              nil t))
                   ((eq claude-code-ide-terminal-backend 'eat)
                    ;; eat uses kill-buffer-on-exit variable
                    (setq-local eat-kill-buffer-on-exit t))))
                ;; Stabilization period for terminal layout initialization
                (sleep-for claude-code-ide-terminal-initialization-delay)
                ;; The CLI can die within the stabilization delay (e.g. it
                ;; failed to exec in the terminal backend's environment), in
                ;; which case the exit sentinel has already killed the buffer.
                ;; Displaying the dead buffer would surface only as a cryptic
                ;; wrong-type-argument, so fail with a real explanation.
                (unless (and (buffer-live-p buffer) (process-live-p process))
                  (error "Claude Code exited immediately after startup.  Verify that `claude-code-ide-cli-path' (%s) is executable in the %s backend's environment"
                         claude-code-ide-cli-path claude-code-ide-terminal-backend))
                ;; Display the buffer in a side window
                (claude-code-ide--display-buffer-in-side-window buffer)
                (claude-code-ide-log "%s %sstarted in %s%s"
                                     (claude-code-ide--backend-name)
                                     (cond (continue "continued and ")
                                           (resume "resumed and ")
                                           (t ""))
                                     (file-name-nondirectory (directory-file-name working-dir))
                                     (if claude-code-ide-cli-debug " (debug mode enabled)" ""))))
          (error
           ;; Terminal session creation failed - clean up MCP server
           (when (and port (not (claude-code-ide--opencode-p)))
             (claude-code-ide-mcp-stop-session working-dir))
           ;; Restore opencode.jsonc if we modified it
           (when (claude-code-ide--opencode-p)
             (claude-code-ide--opencode-remove-mcp))
           ;; Re-signal the error with improved message
           (signal (car err) (cdr err))))))))

;;;###autoload
(defun claude-code-ide ()
  "Run the selected AI CLI in a terminal for the current project or directory."
  (interactive)
  (claude-code-ide--start-session))

;;;###autoload
(defun claude-code-ide-resume ()
  "Resume the AI CLI for the current project or directory.
For claude/pi: starts with -r (resume) flag.
For opencode: starts with -c (continue) flag."
  (interactive)
  (if (claude-code-ide--opencode-p)
      (claude-code-ide--start-session t)
    (claude-code-ide--start-session nil t)))

;;;###autoload
(defun claude-code-ide-continue ()
  "Continue the most recent conversation in the current directory.
For claude/pi/opencode: starts with -c (continue) flag."
  (interactive)
  (claude-code-ide--start-session t))

;;;###autoload
(defun claude-code-ide-check-status ()
  "Check the selected AI CLI status."
  (interactive)
  (let ((backend-name (claude-code-ide--backend-name))
        (cli-path (claude-code-ide--backend-cli-path)))
    (claude-code-ide--detect-cli)
    (if claude-code-ide--cli-available
        (let ((version-output
               (with-temp-buffer
                 (call-process cli-path nil t nil "--version")
                 (buffer-string))))
          (claude-code-ide-log "%s CLI version: %s" backend-name (string-trim version-output)))
      (claude-code-ide-log "%s is not installed." backend-name))))

(defun claude-code-ide--session-directory-for-buffer (directories)
  "Return the directory in DIRECTORIES whose session buffer is current."
  (cl-find-if (lambda (dir)
                (string= (claude-code-ide--get-buffer-name dir) (buffer-name)))
              directories))

(defun claude-code-ide--read-session-directory (directories default)
  "Ask which of DIRECTORIES to stop, defaulting to DEFAULT."
  (let ((choices (mapcar (lambda (dir) (cons (abbreviate-file-name dir) dir))
                         directories))
        (default (and default (abbreviate-file-name default))))
    (alist-get (completing-read
                (format-prompt "Stop %s session" default
                               (claude-code-ide--backend-name))
                choices nil t nil nil default)
               choices nil nil #'string=)))

(defun claude-code-ide--stop-directory (working-dir)
  "Stop the session for WORKING-DIR by killing its buffer."
  (if-let* ((buffer (get-buffer (claude-code-ide--get-buffer-name working-dir))))
      (progn
        ;; Kill the buffer (cleanup will be handled by hooks)
        ;; The process sentinel will handle cleanup when the process dies
        (kill-buffer buffer)
        (claude-code-ide-log "Stopping %s in %s..."
                             (claude-code-ide--backend-name)
                             (file-name-nondirectory (directory-file-name working-dir))))
    (claude-code-ide-log "No %s session is running in this directory"
                         (claude-code-ide--backend-name))))

;;;###autoload
(defun claude-code-ide-stop ()
  "Stop an AI CLI session.
When the current buffer is a session buffer, stop that session.
Otherwise, when several sessions are running, ask which one to stop,
defaulting to the session for the current project or directory."
  (interactive)
  (claude-code-ide--cleanup-dead-processes)
  (let ((directories (cl-loop for dir being the hash-keys of claude-code-ide--processes
                              collect dir)))
    (claude-code-ide--stop-directory
     (or (claude-code-ide--session-directory-for-buffer directories)
         (if (cdr directories)
             (let ((current (claude-code-ide--get-working-directory)))
               (claude-code-ide--read-session-directory
                directories (car (member current directories))))
           (claude-code-ide--get-working-directory))))))

;;;###autoload
(defun claude-code-ide-stop-session ()
  "Ask which AI CLI session to stop, then stop it.
The default is the session of the current buffer, else the session
for the current project or directory."
  (interactive)
  (claude-code-ide--cleanup-dead-processes)
  (let ((directories (cl-loop for dir being the hash-keys of claude-code-ide--processes
                              collect dir)))
    (unless directories
      (user-error "No active %s sessions" (claude-code-ide--backend-name)))
    (claude-code-ide--stop-directory
     (claude-code-ide--read-session-directory
      directories
      (or (claude-code-ide--session-directory-for-buffer directories)
          (car (member (claude-code-ide--get-working-directory) directories)))))))


;;;###autoload
(defun claude-code-ide-switch-to-buffer ()
  "Switch to the AI CLI buffer for the current project.
If the buffer is not visible, display it in the configured side window.
If the buffer is already visible, switch focus to it."
  (interactive)
  (let ((buffer-name (claude-code-ide--get-buffer-name)))
    (if-let* ((buffer (get-buffer buffer-name)))
        (if-let* ((window (get-buffer-window buffer)))
            ;; Buffer is visible, just focus it
            (select-window window)
          ;; Buffer exists but not visible, display it
          (claude-code-ide--display-buffer-in-side-window buffer))
      (user-error "No %s session for this project.  Use M-x claude-code-ide to start one"
                  (claude-code-ide--backend-name)))))

;;;###autoload
(defun claude-code-ide-list-sessions ()
  "List all active Claude Code sessions and switch to selected one."
  (interactive)
  (claude-code-ide--cleanup-dead-processes)
  (let ((sessions '()))
    (maphash (lambda (directory _)
               (push (cons (abbreviate-file-name directory)
                           directory)
                     sessions))
             claude-code-ide--processes)
    (if sessions
        (let ((choice (completing-read (format "Switch to %s session: " (claude-code-ide--backend-name))
                                       sessions nil t)))
          (when choice
            (let* ((directory (alist-get choice sessions nil nil #'string=))
                   (buffer-name (funcall claude-code-ide-buffer-name-function directory)))
              (if-let* ((buffer (get-buffer buffer-name)))
                  (claude-code-ide--display-buffer-in-side-window buffer)
                (user-error "Buffer for session %s no longer exists" choice)))))
      (claude-code-ide-log "No active %s sessions" (claude-code-ide--backend-name)))))

;;;###autoload
(defun claude-code-ide-insert-at-mentioned ()
  "Insert selected text into the AI prompt."
  (interactive)
  (if-let* ((project-dir (claude-code-ide-mcp--get-buffer-project))
            (session (claude-code-ide-mcp--get-session-for-project project-dir))
            (client (claude-code-ide-mcp-session-client session)))
      (progn
        (claude-code-ide-mcp-send-at-mentioned)
        (claude-code-ide-debug "Sent selection to %s" (claude-code-ide--backend-name)))
    (user-error "%s is not connected.  Please start it first" (claude-code-ide--backend-name))))

;;;###autoload
(defun claude-code-ide-send-escape ()
  "Send escape key to the AI CLI terminal buffer for the current project."
  (interactive)
  (let ((buffer-name (claude-code-ide--get-buffer-name)))
    (if-let* ((buffer (get-buffer buffer-name)))
        (with-current-buffer buffer
          (claude-code-ide--terminal-send-escape))
      (user-error "No %s session for this project" (claude-code-ide--backend-name)))))

;;;###autoload
(defun claude-code-ide-insert-newline ()
  "Send newline (backslash + return) to the AI CLI terminal buffer for the current project."
  (interactive)
  (let ((buffer-name (claude-code-ide--get-buffer-name)))
    (if-let* ((buffer (get-buffer buffer-name)))
        (with-current-buffer buffer
          (claude-code-ide--terminal-send-string "\\")
          ;; Small delay to ensure prompt text is processed before sending return
          (sit-for 0.1)
          (claude-code-ide--terminal-send-return))
      (user-error "No %s session for this project" (claude-code-ide--backend-name)))))

;;;###autoload
(defun claude-code-ide-toggle-vterm-optimization ()
  "Toggle vterm rendering optimization.
This command switches the advanced rendering optimization on or off.
Use this to balance between visual smoothness and raw responsiveness."
  (interactive)
  (setq claude-code-ide-vterm-anti-flicker
        (not claude-code-ide-vterm-anti-flicker))
  (message "Vterm rendering optimization %s"
           (if claude-code-ide-vterm-anti-flicker
               "enabled (smoother display with minimal latency)"
             "disabled (direct rendering, maximum responsiveness)")))

;;;###autoload
(defun claude-code-ide-redraw ()
  "Force-redraw the AI CLI terminal for the current project.
Use this to recover the display after it has been corrupted (for example
by another package reconfiguring windows).  Nudges the CLI to repaint its
full-screen UI via a resize round-trip, resynchronizes the terminal
buffer, and forces an Emacs redisplay."
  (interactive)
  (let ((buffer-name (claude-code-ide--get-buffer-name)))
    (if-let* ((buffer (get-buffer buffer-name)))
        (with-current-buffer buffer
          ;; 1. Nudge the CLI to repaint via a resize round-trip (SIGWINCH).
          (when-let* ((proc (get-buffer-process buffer))
                     (window (get-buffer-window buffer t)))
            (let ((height (window-body-height window))
                  (width (window-body-width window)))
              (when (and (> height 1) (> width 1))
                (set-process-window-size proc height (1- width))
                (set-process-window-size proc height width))))
          ;; 2. Resynchronize the terminal buffer from terminal state.
          (claude-code-ide--terminal-redraw)
          ;; 3. Force Emacs to redisplay.
          (force-window-update buffer)
          (redraw-display)
          (message "Redrew %s terminal" (claude-code-ide--backend-name)))
      (user-error "No %s session for this project" (claude-code-ide--backend-name)))))

;;;###autoload
(defun claude-code-ide-send-prompt (&optional prompt)
  "Send a prompt to the AI CLI terminal.
When called interactively, reads a prompt from the minibuffer.
When called programmatically, sends the given PROMPT string."
  (interactive)
  (let ((backend-name (claude-code-ide--backend-name))
        (buffer-name (claude-code-ide--get-buffer-name)))
    (if-let* ((buffer (get-buffer buffer-name)))
        (let ((prompt-to-send (or prompt (read-string (format "%s prompt: " backend-name)))))
          (when (not (string-empty-p prompt-to-send))
            (with-current-buffer buffer
              (claude-code-ide--terminal-send-string prompt-to-send)
              ;; Small delay to ensure prompt text is processed before sending return
              (sit-for 0.1)
              (claude-code-ide--terminal-send-return))
            (claude-code-ide-debug "Sent prompt to %s: %s" backend-name prompt-to-send)))
      (user-error "No %s session for this project" backend-name))))

;;;###autoload
(defun claude-code-ide-toggle ()
  "Toggle visibility of the AI CLI window for the current project."
  (interactive)
  (let* ((working-dir (claude-code-ide--get-working-directory))
         (buffer-name (claude-code-ide--get-buffer-name))
         (buffer (get-buffer buffer-name)))
    (if buffer
        (claude-code-ide--toggle-existing-window buffer working-dir)
      (user-error "No %s session for this project" (claude-code-ide--backend-name)))))

;;;###autoload
(defun claude-code-ide-toggle-recent ()
  "Toggle visibility of the most recent AI CLI window.
If any such window is visible, hide all of them.
If none are visible, show the most recently accessed one."
  (interactive)
  (let ((found-visible nil))
    ;; Check all sessions and close any visible windows
    (maphash (lambda (directory _process)
               (let* ((buffer-name (funcall claude-code-ide-buffer-name-function directory))
                      (buffer (get-buffer buffer-name)))
                 (when (and buffer
                            (buffer-live-p buffer)
                            (get-buffer-window buffer))
                   ;; Window is visible, use the toggle function to close it
                   (claude-code-ide--toggle-existing-window buffer directory)
                   (setq found-visible t))))
             claude-code-ide--processes)

    (cond
     ;; We found and closed visible windows
     (found-visible
      (message "Closed all %s windows" (claude-code-ide--backend-name)))

     ;; No windows were visible, show the most recent one
     ((and claude-code-ide--last-accessed-buffer
           (buffer-live-p claude-code-ide--last-accessed-buffer))
      (claude-code-ide--display-buffer-in-side-window claude-code-ide--last-accessed-buffer)
      (message "Opened most recent %s session" (claude-code-ide--backend-name)))

     ;; No recent session available
     (t
      (user-error "No recent %s session to toggle" (claude-code-ide--backend-name))))))

(require 'claude-code-ide-transient)

(provide 'claude-code-ide)

;;; claude-code-ide.el ends here
