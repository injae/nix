;;; +debug.el --- Summery -*- lexical-binding: t; -*-
;;; Commentary:
;;; Code:

;; https://github.com/svaante/dape 
(use-package dape
    :general (leader "dd" '(dape                   :wk "Start")
                     "db" '(dape-breakpoint-toggle :wk "Breakpoint")
                     "dc" '(dape-continue          :wk "Continue")
                     "dn" '(dape-next              :wk "Next")
                     "di" '(dape-step-in           :wk "Step in")
                     "do" '(dape-step-out          :wk "Step out")
                     "dq" '(dape-quit              :wk "Quit"))
    :config
    (setq dape-buffer-window-arrangement 'right)
    (dape-breakpoint-global-mode)
    ;; Hooked here, not with :hook, so Emacs does not load dape just to exit.
    (dape-breakpoint-load)
    (add-hook 'kill-emacs-hook #'dape-breakpoint-save)
    )


(provide '+debug)
;;; +debug.el ends here
