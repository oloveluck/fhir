#lang racket/base

;;; words.rkt — what a `#lang fhir/ig` module's language needs while a module is EXPANDED, and
;;; nothing more: it requires racket/base alone and loads the guide's reader, the builder and the
;;; validator (fhir/ig/expand) only when a module is being compiled. A program that loads a built
;;; module declares none of them (the rule of fhir/lang/kept).

(provide module-words word-transformer)

;; from-expander : symbol -> any   an export of the module that does the build's work
(define (from-expander name) (dynamic-require 'fhir/ig/expand name))

;; module-words : string directory|#f syntax -> (cons string (listof symbol))   the FHIR version
;; and the words of the guide a module names (and the guide's files registered as what the module
;; was built from); a guide that cannot be opened is an error at its name
(define (module-words spec dir at) ((from-expander 'module-words) spec dir at))

;; word-transformer : string directory|#f -> (syntax -> syntax)   the meaning of a form that
;; begins with one of the guide's words
(define (word-transformer spec dir)
  (lambda (stx) ((from-expander 'expand-form) spec dir stx)))
