#lang racket/base

;;; tests/tx-spec-driven-test.rkt — the repository's first rule (the root CLAUDE.md, "The rule:
;;; everything is spec driven"), held for the terminology service: FHIR's own codes (issue types,
;;; filter operators, content modes, subsumption outcomes, concept map relationships, concept
;;; properties) and extensions are named through what is generated from the core packages
;;; (fhir/core/r5, fhir/core/r4), none typed as text. Each exception is named with its reason.

(module+ test
  (require rackunit fhir/kernel/spec-driven (prefix-in core: fhir/core/r5/codes))
  (define output "the name of an operation's output parameter (its OperationDefinition's)")
  (define (held file allowed)
    (test-case file
      (check-equal? (literal-problems (collection-file-path file "fhir") #:code-sets core:code-sets
                                      #:allowed allowed)
                    '())))
  (held "terminology/service.rkt"
        `(("value" . ,output) ("message" . ,output) ("outcome" . ,output) ("match" . ,output)))
  (held "terminology/operations.rkt"
        `(("value" . ,output) ("url" . "a parameter's name: an operation's input, and the search parameter by canonical")))
  (held "terminology/index.rkt"
        '(("retired" . "a value of a concept's `status` property, which no value set binds")
          ("inactive" . "a value of a concept's `status` property, which no value set binds"))))
