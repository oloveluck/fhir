#lang racket/base

;;; tests/server-spec-driven-test.rkt — the repository's first rule, held for the server's modules that
;;; implement what guides state (the root CLAUDE.md, "The rule: everything is spec driven"; the
;;; foundation's kernel/spec-driven.rkt and its own tests/spec-driven-test.rkt; this file has a
;;; name of its own because the two packages share the `fhir` collection): they name the
;;; guides' urls and codes through the generated modules and type none as text. Each exception is
;;; named with its reason.

(module+ test
  (require rackunit racket/list
           fhir/kernel/spec-driven fhir/kernel/code-set
           (prefix-in backport: fhir/subscriptions/backport/codes))

  (define (held file allowed)
    (test-case file
      (check-equal? (literal-problems (collection-file-path file "fhir") #:code-sets backport:code-sets #:allowed allowed)
                    '())))
  (define wire "an HTTP method of the wire (the HTTP layer's, not a Bundle entry's)")

  ;; a store that notifies
  (held "store/subscriptions.rkt" `(("POST" . ,wire)))
  ;; a guide read as the specification of a server, and held against what the server executes
  (held "store/ig-plan.rkt" '())
  (held "store/ig-capability.rkt" '())
  ;; CDS Hooks over HTTP
  (held "http/cds-hooks.rkt" `(("GET" . ,wire) ("POST" . ,wire)
                               ("error" . "the key of CDS Hooks' error answer"))))
