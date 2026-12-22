;;; +ai.el --- Summery -*- lexical-binding: t; -*-
;;; Commentary:
;;; Code:

(use-package websocket :demand t)
(use-package web-server :demand t)

(use-package claude-code-ide :ensure nil :load-path "~/.emacs.d/lisp/claude-code-ide/"
    ;; emacs-sync mod calls claude-code-ide-mcp-file-changed on every Claude
    ;; edit, including sessions started outside claude-code-ide.
    :demand t
    :preface
    (defun +claude-code-ide-buffer-name (directory)
        "Name the session buffer after the full path of DIRECTORY.
The default uses only the last path component, so checkouts such as
a/main and b/main would share one buffer."
        (format "%s%s]*"
                (claude-code-ide--backend-buffer-prefix)
                (abbreviate-file-name (directory-file-name directory))))
    :general (leader "a" '(claude-code-ide-menu :wk "AI CLI Menu"))
    :custom
    (claude-code-ide-open-in-new-frame t)
    (claude-code-ide-buffer-name-function #'+claude-code-ide-buffer-name)
    (claude-code-ide-enable-mcp-server t)
    ;; 고정 포트. emacs-mcp-bridge.py가 emacsclient 왕복 없이 바로 붙는다.
    ;; Emacs 인스턴스를 둘 이상 띄우면 두 번째는 이 포트를 못 잡는다.
    (claude-code-ide-mcp-server-port 10777)
    (claude-code-ide-terminal-backend 'ghostel)
    ;; 클라이언트측 배칭 hack 비활성 (default가 t라 nil 명시 필요).
    ;; 대신 CLI 네이티브 NO_FLICKER 렌더러 사용.
    (claude-code-ide-no-flicker nil)
    (claude-code-ide-focus-claude-after-ediff nil)
    ;; (claude-code-ide-backend 'opencode)   ;; switch to opencode
    ;; (claude-code-ide-open-code-model "anthropic/claude-sonnet-4-20250514")
    ;; (claude-code-ide-backend 'pi)          ;; switch to pi
    ;; (claude-code-ide-pi-model "anthropic/claude-sonnet-4")
    :config
    (claude-code-ide-emacs-tools-setup)
    (require 'claude-code-ide-emacs-tools-extra))

(defun +ediff-setup-header ()
  "Show key hints in ediff control buffer header line."
  (when (and (boundp 'ediff-control-buffer) ediff-control-buffer)
    (with-current-buffer ediff-control-buffer
      (setq-local header-line-format
        (concat
         (propertize " n/p" 'face 'bold) ":다음/이전  "
         (propertize "a/b" 'face 'bold) ":A→B/B→A 복사  "
         (propertize "q" 'face '(:weight bold :foreground "red")) ":종료(수락/거부)  "
         (propertize "?" 'face 'bold) ":전체도움말")))))

(add-hook 'ediff-startup-hook #'+ediff-setup-header)

(provide '+ai)
;;; +ai.el ends here
