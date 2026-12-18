#lang racket/base

;;; tests/validation-spec-driven-test.rkt — the repository's first rule (the root CLAUDE.md, "The
;;; rule: everything is spec driven"), held for the validator's modules that implement what the
;;; Structured Data Capture guide and FHIR's Questionnaire pages say in prose: a response held to
;;; its form, and the rules of one resource that are no FHIRPath. They name the guide's urls and
;;; codes through the generated modules (fhir/questionnaire/sdc/) and type none as text; the check
;;; is the foundation's (fhir/kernel/spec-driven: it reads each module's source). Each exception
;;; is named with its reason. (A name of its own: the packages here share the `fhir` collection.)

(module+ test
  (require rackunit racket/list
           fhir/kernel/spec-driven fhir/kernel/code-set
           (prefix-in sdc: fhir/questionnaire/sdc/codes)
           (prefix-in core: fhir/core/r4/codes))

  ;; a resource type's name is checked by the type registry, not by a code set
  (define sets (filter (lambda (s) (not (equal? (code-set-name s) "resource-types"))) sdc:code-sets))
  (define (held file allowed)
    (test-case file
      (check-equal? (literal-problems (collection-file-path file "fhir") #:code-sets sets
                                      #:issue-types sdc:codes:issue-type #:allowed allowed #:issue-makers '())
                    '())))

  (held "conformance/questionnaire-response.rkt"
        '(("value" . "the prefix of a value[x] key")))
  (held "conformance/resource-rules.rkt" '())

  ;; the validator proper: FHIR's own codes (issue severities and types, binding strengths, kinds of
  ;; definition, discriminators …), through the core package's generated sets (fhir/core/r4)
  (test-case "conformance/validate.rkt"
    (check-equal?
     (literal-problems (collection-file-path "conformance/validate.rkt" "fhir") #:code-sets core:code-sets
                       #:issue-types core:codes:issue-type #:issue-makers '()
                       #:allowed
                       '(("http://hl7.org/fhir/StructureDefinition/"
                          . "the base of FHIR's own canonicals: a definition of FHIR itself is one under it")
                         ("resource" . "the name of FHIRPath's %resource, given to an invariant")
                         ("date" . "a primitive type's name: the types whose text is held to the calendar")
                         ("extension" . "an element's name, where a location is written")
                         ("url" . "an extension's url element, read by its name")
                         ("pattern" . "the prefix of an element's pattern[x] key")))
     '())))
