#lang racket/base

;;; tests/mcp-spec-driven-test.rkt — the repository's first rule (the root CLAUDE.md, "The rule:
;;; everything is spec driven"), held for the workspace's trail: the Provenances and AuditEvents a
;;; commit writes name FHIR's codes through the sets generated from the core packages
;;; (fhir/core/r4, fhir/core/r5) and type none as text. Each exception is named with its reason.
;;; (A name of its own: the packages here share the `fhir` collection.)

(module+ test
  (require rackunit fhir/kernel/spec-driven (prefix-in core: fhir/core/r4/codes))
  (define language "the name of one of the workspace's languages (a source's kind)")
  (test-case "mcp/trail.rkt"
    (check-equal?
     (literal-problems (collection-file-path "mcp/trail.rkt" "fhir") #:code-sets core:code-sets
                       #:allowed `(("text/cql" . "a MIME type: the attachment's content type")
                                   ("text/fhirpath" . "a MIME type: the attachment's content type")
                                   ("fhirpath" . ,language) ("capability" . ,language) ("search" . ,language)
                                   ("operation" . "a source's kind: the text an operation was asked with")
                                   ("source" . "the id of the contained source document, and a source's label")))
     '())))
