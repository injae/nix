;;; +spell.el --- Summery -*- lexical-binding: t; -*-
;;; Commentary:
;;; Code:

;; Korean comes from hunspell-dict-ko, added in programs/aspell:
;; https://github.com/spellcheck-ko/hunspell-dict-ko
(use-package jinx
    :preface
    ;; Words accepted through `jinx-correct' go to the Enchant backend's own
    ;; word list, so point Enchant inside this repository to keep the personal
    ;; dictionary tracked by git.
    (setenv "ENCHANT_CONFIG_DIR" (f-join user-mutable-emacs-directory "config/enchant"))
    :hook (emacs-startup . global-jinx-mode)
    :custom (jinx-languages "en_US ko_KR")
            ;; Identifiers turn up in yaml, nix and every other config language,
            ;; not just in the programming modes jinx ships in this list.
            (jinx-camel-modes t)
    :general (leader "sf" '(jinx-correct :wk "Spell Correct")
                     "sk" '((lambda () (interactive) (jinx-languages "ko_KR")) :wk "Spell Dictionary Korean")
                     "se" '((lambda () (interactive) (jinx-languages "en_US")) :wk "Spell Dictionary English"))
    ;; C-; stays with embark-dwim; jinx takes ispell-word's M-$.
    :bind ([remap ispell-word] . jinx-correct))

(provide '+spell)
;;; +spell.el ends here
