;;; +org.el --- Summery  -*- lexical-binding: t; -*-
;;; Commentary:
;;; Code:

(use-package org
:mode ("\\.org\\'" . org-mode)
:general (leader "oa" 'org-agenda
                 "ob" 'org-iswitchb
                 "oc" 'org-capture
                 "oe" 'org-edit-src-code
                 "ok" 'org-edit-src-exit
                 "ol" 'org-store-link)
;:init   (setq org-directory          (expand-file-name     "~/Dropbox/org   "))
;        (setq org-default-notes-file (concat org-directory "/notes/notes.org"))
:config (setq org-startup-indented   nil)
)

(use-package org-superstar :after org
:hook (org-mode . org-superstar-mode)
:custom (org-superstar-special-todo-items t)
;:custom-face
;    (org-level-1 ((t (:inherit outline-1 :height 1.3))))
;    (org-level-2 ((t (:inherit outline-2 :height 1.2))))
;    (org-level-3 ((t (:inherit outline-3 :height 1.1))))
;    (org-level-4 ((t (:inherit outline-4 :height 1.0))))
;    (org-level-5 ((t (:inherit outline-5 :height 1.0))))
)

(use-package valign :after org
    :hook (org-mode . valign-mode))

(use-package orgtbl-aggregate :after org)

(use-package toc-org :after org
    :hook (org-mode . toc-org-mode))

(use-package org-babel :ensure nil :no-require t :after org
:config (org-babel-do-load-languages
            'org-babel-load-languages
            '((emacs-lisp . t)
              (python     . t)
              (org        . t)
              (shell      . t)
              (C          . t)))
)

(provide '+org)
;;; +org.el ends here
