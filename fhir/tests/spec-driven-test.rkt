#lang racket/base

;;; tests/spec-driven-test.rkt — the repository's first rule, held (the root CLAUDE.md, "The rule:
;;; everything is spec driven"): the modules that implement what guides say in prose name the
;;; guides' urls and codes through the generated modules, and type none as text
;;; (kernel/spec-driven.rkt reads each module's source). A literal that coincides with a code and
;;; is something else is listed here BY NAME WITH ITS REASON; an exception that no longer occurs
;;; fails too.
;;;
;;; A module is held to the code sets generated for its guide. One set is left out for every
;;; module: `resource-types` — a resource type's name is checked by the type registry, and
;;; `'resourceType "Bundle"` is how a resource says its type.

(module+ test
  (require rackunit racket/list
           fhir/kernel/spec-driven fhir/kernel/code-set
           (prefix-in cpg: fhir/reasoning/cpg/codes)
           (prefix-in sdc: fhir/questionnaire/sdc/codes)
           (prefix-in backport: fhir/subscriptions/backport/codes))

  (define (sets-of all) (filter (lambda (s) (not (equal? (code-set-name s) "resource-types"))) all))
  ;; the functions whose first text argument is an issue's code (FHIR's issue-type)
  (define issue-makers '(operation-error note! refuse refuse!))

  ;; held : file code-sets issue-types (listof (cons literal reason)) -> void
  (define (held file sets issue-types allowed)
    (test-case file
      (check-equal? (literal-problems (collection-file-path file "fhir") #:code-sets (sets-of sets)
                                      #:issue-types issue-types #:allowed allowed #:issue-makers issue-makers)
                    '())))

  (define hooks-word "CDS Hooks' own word (its specification's prose), which coincides with a FHIR code")
  (define datatype "a datatype's name: the key of the table from an element's type to an item's")

  ;; ---- behaviour (Clinical Practice Guidelines; CDS Hooks) --------------------------------------------
  (held "reasoning/apply.rkt" cpg:code-sets cpg:codes:issue-type
        '(("plan" . "the id given to a group whose plan has none")))
  (held "reasoning/operations.rkt" cpg:code-sets cpg:codes:issue-type '())
  (held "reasoning/hooks.rkt" cpg:code-sets cpg:codes:issue-type
        `(("warning" . ,hooks-word) ("update" . ,hooks-word) ("create" . ,hooks-word)
          ("at-most-one" . ,hooks-word) ("any" . ,hooks-word)))
  (held "reasoning/triggers.rkt" cpg:code-sets cpg:codes:issue-type '())
  (held "reasoning/proposals.rkt" cpg:code-sets cpg:codes:issue-type '())
  (held "reasoning/constraints.rkt" cpg:code-sets cpg:codes:issue-type '())
  (held "reasoning/defined-operation.rkt" cpg:code-sets cpg:codes:issue-type
        '(("value" . "the prefix of a value[x] key")))

  ;; ---- forms (Structured Data Capture) -----------------------------------------------------------------
  (held "questionnaire/populate.rkt" sdc:code-sets sdc:codes:issue-type '())
  (held "questionnaire/extract.rkt" sdc:code-sets sdc:codes:issue-type
        '(("date" . "a datatype's name, where a value is written as its element's type")
          ("string" . "a datatype's name, where a value is written as its element's type")))
  (held "questionnaire/assemble.rkt" sdc:code-sets sdc:codes:issue-type
        `(("string" . ,datatype) ("boolean" . ,datatype) ("decimal" . ,datatype) ("integer" . ,datatype)
          ("date" . ,datatype) ("dateTime" . ,datatype) ("time" . ,datatype) ("url" . ,datatype)
          ("1" . "a cardinality's maximum")
          ("extension" . "an element's name")))
  (held "questionnaire/operations.rkt" sdc:code-sets sdc:codes:issue-type
        '(("outcome" . "the name of $assemble's out parameter (the generated definition's)")))

  ;; ---- events (the Subscriptions backport; R5's SubscriptionTopic) ---------------------------------------
  (held "subscriptions/notification.rkt" backport:code-sets #f
        '(("error" . "the name of the status profile's parameter (written through the generated profile)")))
  (held "subscriptions/topic.rkt" backport:code-sets #f '()))
