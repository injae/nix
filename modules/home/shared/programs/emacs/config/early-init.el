;;; early-init.el --- -*- lexical-binding: t -*-
;;; Commentary:
;;; Emacs Configuration
;;; This config start here
;;; Code:

(setq package-enable-at-startup nil)

(setq native-comp-jit-compilation t)

;; No GC while init runs; +emacs.el sets the working threshold and
;; gcmh-mode takes over on emacs-startup.
(setq gc-cons-threshold most-positive-fixnum)

;; Drop the bars before the first frame is drawn, so they never flash.
;; +emacs.el still turns the modes off for later frames.
(push '(menu-bar-lines . 0) default-frame-alist)
(push '(tool-bar-lines . 0) default-frame-alist)
(push '(vertical-scroll-bars) default-frame-alist)


(provide 'early-init)
;;; early-init.el ends here
