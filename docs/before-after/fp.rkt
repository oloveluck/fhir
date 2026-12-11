#lang racket/base
;; FHIRPath, warm: search-parameter expressions and constraints over US Core's examples (a procedure
;; a consumer holds, a search branch skipped when the resource lacks what it needs), and two loops
;; over a Bundle of every example four times
(require racket/list (only-in fhir/r4/schemas) (only-in fhir/spec-package spec-package-path)
         (only-in fhir/model/node fhir-type) (only-in fhir/serialize/from-json from-json) (only-in fhir/result/result ok-value)
         (only-in fhirpath/eval fhirpath-procedure) (only-in fhirpath/parser/parse parse-fhirpath)
         (only-in fhirpath/needs fhirpath-needs need-met?) "common.rkt")
(define material (collection-file-path "tests/material.rkt" "fhirpath"))
(define examples+json (dynamic-require material 'examples+json))
(define search-jobs (dynamic-require material 'search-jobs))
(define constraint-jobs (dynamic-require material 'constraint-jobs))
(define core (spec-package-path "hl7.fhir.r4.core.tgz")) (define us-core (spec-package-path "hl7.fhir.us.core.tgz"))
(define pairs (examples+json us-core)) (define nodes (map car pairs))
(define json-of (for/hasheq ([p (in-list pairs)]) (values (car p) (cdr p))))
(define procs (make-hasheq))
(define (proc ast mode) (hash-ref! procs ast (lambda () (fhirpath-procedure ast mode))))
(define (guarded thunk) (with-handlers ([exn:fail? (lambda (_) 0)]) (length (thunk))))
;; search: (node . ast), skipped when the Need is not met
(define search
  (for/list ([j (in-list (search-jobs nodes (list core us-core)))]
             #:when (need-met? (fhirpath-needs (cdr j) (fhir-type (car j))) (hash-ref json-of (car j))))
    (let ([p (proc (cdr j) #f)] [root (list (car j))]) (lambda () (p root)))))
(define all-search (length (search-jobs nodes (list core us-core))))
(define constraints
  (for/list ([j (in-list (constraint-jobs nodes core))])
    (define root (vector-ref j 0)) (define focus (vector-ref j 1))
    (let ([p (proc (vector-ref j 2) 'lenient)] [f (list focus)]
          [ext (hash "resource" (list root) "rootResource" (list root) "context" (list focus))])
      (lambda () (p f ext)))))
(define (run thunks) (lambda () (for/sum ([t (in-list thunks)]) (guarded t))))
(report "fhirpath search expressions (per expression asked, warm)" (/ (* 1000 (least 15 20 (run search))) all-search) "µs")
(report "fhirpath profile constraints (per constraint, warm)" (/ (* 1000 (least 15 20 (run constraints))) (length constraints)) "µs")
(define bundle
  (ok-value (from-json (hasheq 'resourceType "Bundle" 'type "collection"
                               'entry (for*/list ([k (in-range 4)] [p (in-list pairs)])
                                        (hasheq 'fullUrl (format "urn:uuid:~a-~a" k (hash-ref (cdr p) 'id "x")) 'resource (cdr p))))
                       #:lenient? #t)))
(for ([text (list "entry.resource.ofType(Observation).where(status = 'final').first()"
                  "entry.exists(resource.ofType(Encounter).status = 'finished')"
                  "entry.where(resource.ofType(Patient).exists()).count()"
                  "entry.select(resource.id).count()")])
  (define p (fhirpath-procedure (parse-fhirpath text) 'lenient)) (define root (list bundle))
  (report (format "fhirpath over a 920-entry Bundle: ~a" text) (* 1000 (least 15 100 (lambda () (p root)))) "µs"))
