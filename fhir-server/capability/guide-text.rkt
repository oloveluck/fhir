#lang racket/base

;;; guide-text.rkt: capability/guide.md as a value (`fhir guide capability`, learn://capability), apart
;;; from the workspace support so that the downloaded tools, which cannot run a server declared in
;;; Racket, still have the guide to one.

(require racket/runtime-path
         (only-in racket/file file->string))
(provide guide)

(define-runtime-path guide-file "guide.md")
(define guide (file->string guide-file))
