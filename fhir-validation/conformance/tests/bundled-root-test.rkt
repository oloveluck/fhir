#lang racket/base

;;; bundled-root-test.rkt — the resource a datatype's constraint reads (validate.rkt `root-below`).
;;; Found serving Clinical Practice Guidelines whole (fhir-examples' ecosystem/served.rkt): two of
;;; its published Bundles were refused for ref-1 ("SHALL have a contained resource if a local
;;; reference is provided") where HL7's validator says nothing. A `#id` reference inside a
;;; Bundle's entry names what THAT resource contains; the constraint was asked of the Bundle,
;;; which contains nothing. Held on both routes (the walker and the one through the Core IR).

(module+ test
  (require rackunit
           fhir/r4/schemas fhir/spec-package
           (only-in fhir/sd/sd-index current-sd-packages)
           fhir/conformance/validate
           (only-in (submod fhir/conformance/validate rules) current-validate-engine))

  (define core (spec-package-path "hl7.fhir.r4.core.tgz"))
  ;; a GuidanceResponse whose outputParameters is a Parameters it contains (CPG's shape)
  (define (response reference)
    (hasheq 'resourceType "GuidanceResponse" 'id "g1" 'status "success"
            'moduleCanonical "http://example.org/PlanDefinition/p"
            'contained (list (hasheq 'resourceType "Parameters" 'id "out"))
            'outputParameters (hasheq 'reference reference)))
  (define (bundle resource)
    (hasheq 'resourceType "Bundle" 'type "collection"
            'entry (list (hasheq 'fullUrl "http://example.org/GuidanceResponse/g1" 'resource resource))))
  (define (ref-1 resource engine)
    (parameterize ([current-sd-packages (list core)] [current-validate-engine engine])
      (for/list ([i (in-list (validate-issues resource))]
                 #:when (and (equal? (format "~a" (issue-severity i)) "error") (regexp-match? #rx"ref-1" (issue-msg i))))
        (issue-path i))))

  (for ([engine (in-list '(walker ir))])
    ;; alone: its own contained resource answers the reference
    (check-equal? (ref-1 (response "#out") engine) '() (format "~a alone" engine))
    (check-true (pair? (ref-1 (response "#nothing") engine)) (format "~a alone, dangling" engine))
    ;; in a Bundle's entry: the same, read in the entry's own resource
    (check-equal? (ref-1 (bundle (response "#out")) engine) '() (format "~a in a Bundle" engine))
    (check-true (pair? (ref-1 (bundle (response "#nothing")) engine)) (format "~a in a Bundle, dangling" engine))
    ;; a Bundle inside a Bundle (CPG's other example)
    (check-equal? (ref-1 (bundle (bundle (response "#out"))) engine) '() (format "~a two deep" engine))))
