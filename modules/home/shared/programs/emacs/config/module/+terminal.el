;;; +terminal.el --- Summery -*- lexical-binding: t; -*-
;;; Commentary:
;;; Code:

(use-package ghostel :after exec-path-from-shell
:custom (ghostel-term "xterm-ghostty")
        ;; Keep the downloaded native module outside the elpaca build directory
        ;; so it survives a package rebuild.
        (ghostel-module-directory (no-littering-expand-var-file-name "ghostel/"))
:config
    (add-hook 'ghostel-mode-hook (lambda () (display-line-numbers-mode -1)))
    (add-hook 'ghostel-mode-hook (lambda ()
      (ligature-mode -1)
      (face-remap-add-relative 'default :family "Sarasa Term K" :height 160)))
    ;; Match ghostel-color-black to the Emacs background.
    ;; Opencode/Claude Code use ANSI black (#0) as background for UI
    ;; elements; without this, it renders as gray and clashes with the
    ;; Emacs theme.
    (let ((bg (face-background 'default nil t)))
      (set-face-background 'ghostel-color-black bg)
      (set-face-foreground 'ghostel-color-black bg))
)

;; Lisp input methods (hangul) commit through `self-insert-command', which
;; bypasses ghostel's key remapping; ghostel-ime forwards the committed text to
;; the PTY.  Ships inside the ghostel package, so no separate recipe.
(use-package ghostel-ime :ensure nil :after ghostel
:hook (ghostel-mode . ghostel-ime-mode)
)

(use-package evil-ghostel :after (ghostel evil)
:hook (ghostel-mode . evil-ghostel-mode)
)

(use-package consult-ghostel :after (ghostel consult)
:demand t
:general (leader "tl" '(consult-ghostel         :wk "terminal list")
                 "tp" '(consult-ghostel-project :wk "project terminals")
                 "ts" '(consult-ghostel-status  :wk "terminals needing attention")
                 "th" '(consult-ghostel-history :wk "terminal history"))
:config (consult-ghostel-mode)
)

(defun +terminal--root ()
  "Return the project root, or `default-directory' outside a project."
  (or (and (fboundp 'projectile-project-root) (projectile-project-root))
      default-directory))

(defun +terminal-new (&optional arg)
  "Open a ghostel terminal in the project root.
Without ARG a fresh terminal buffer is created; with a numeric ARG switch to
the terminal with that number, creating it when needed."
  (interactive "P")
  (let ((default-directory (+terminal--root)))
    (ghostel (or arg t))))

(use-package shell-pop
:preface
    (defun +terminal-shell-pop (arg)
      "Pop a terminal in the project root, or in `default-directory' outside a project.
ARG is passed through to `shell-pop'."
      (interactive "P")
      (let ((default-directory (+terminal--root)))
        (shell-pop arg)))
:general (leader "ut" '+terminal-shell-pop :wk "toggle terminal")
         (leader "tn" '+terminal-new :wk "new terminal")
:custom (shell-pop-window-size 30)
        (shell-pop-window-position "bottom")
        (shell-pop-full-span nil)
        (shell-pop-shell-type
         '("ghostel" "*ghostel*"
           (lambda () (let ((ghostel-shell shell-pop-term-shell)) (ghostel)))))
)

(use-package powershell :defer t)

(provide '+terminal)
;;; +terminal.el ends here
