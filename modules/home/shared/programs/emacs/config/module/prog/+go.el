;;; +go.el --- Summery -*- lexical-binding: t; -*-
;;; Commentary:
;;; Code:

(use-package go-mode :after exec-path-from-shell
    :mode (("\\.go\\'"    . go-ts-mode)
           ("\\go.mod\\'" . go-mod-ts-mode))
    :hook (go-ts-mode . my/eglot-ensure)
    :config
    )

;; :go-tag-add xml db
;; :go-tag-add json,omitempty
(use-package go-tag :after go-mode
    :commands (go-tag-add go-tag-remove go-tag-refresh)
    ;:ensure-system-package (gomodifytags . "go install github.com/fatih/gomodifytags@latest")
    )
(use-package go-impl :load-path "lisp/go-impl" :after go-mode
    ;:ensure-system-package ((impl . "go install github.com/josharian/impl@latest")
    ;                        (godoc . "go install golang.org/x/tools/cmd/godoc@latest"))
    )

(use-package go-fill-struct :after go-mode
    ;:ensure-system-package (fillstruct . "go install github.com/davidrjenni/reftools/cmd/fillstruct@latest")
    )

(use-package go-gen-test :after go-mode
    :commands (go-gen-test-all go-gen-test-functions)
    ;:ensure-system-package (gotests . "go install github.com/cweill/gotests/...@latest")
    )

(use-package gotest :after go-mode)

(use-package go-errcheck :after go-mode
    ;:ensure-system-package (errcheck . "go install github.com/kisielk/errcheck@latest")
   )

(provide '+go)
;;; +go.el ends here
