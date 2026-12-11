#lang racket/base

;;; ir-validate-test.rkt — the Core IR route gives the walker's issues (docs/core-ir.md phase 5).
;;; Every example of US Core 9.0.0 and IPS 2.0.1 (with their core package in context), and copies of
;;; them that each differ in one way, validated by the walker, by the staged back end and by the
;;; reference back end: the whole issue lists equal (severity, code, path, message, location, in
;;; order). Every program the lowering makes is verified when it is made (conformance/ir/run).

(require rackunit racket/list
         (only-in fhir/spec-package spec-package-path)
         (only-in fhir/model/registry type-registered?)
         (only-in fhir/r4/schemas)
         (only-in fhir/sd/sd-index current-sd-packages)
         fhir/ir/ast fhir/ir/checks
         (only-in fhir/conformance/ir/run object-program sites-program)
         (only-in fhir/sd/element-index type-index)
         "ir-differential.rkt"
         (only-in "ig-fhirpath-harness.rkt" package-resources))

;; cases-of : package-name natural -> (listof Case)   each resource of the package, and `k` single
;; changes of each
(define (cases-of name k)
  (define tgz (spec-package-path name))
  (define core (spec-package-path "hl7.fhir.r4.core.tgz"))
  (for*/list ([r (in-list (package-resources tgz))]
              #:when (let ([rt (hash-ref (cdr r) 'resourceType #f)]) (and (string? rt) (type-registered? (string->symbol rt))))
              [j (in-list (cons (cdr r) (single-changes (cdr r) #:limit k)))])
    (case (car r) (list tgz core) j)))

(define (no-differences name k)
  (define cases (cases-of name k))
  ;; differences of the named kind (the walker raising on a lenient read: ir-differential.rkt) are
  ;; counted apart
  (define ds (filter (lambda (d) (not (difference-class d))) (differences cases)))
  (check-true (> (length cases) 100) name)
  (check-equal? (for/list ([d (in-list (take ds (min 3 (length ds))))]) (list (case-name (car d)) (cadr d)))
                '()
                (format "~a: ~a of ~a cases differ" name (length ds) (length cases))))

(no-differences "hl7.fhir.us.core.tgz" 4)
(no-differences "hl7.fhir.uv.ips.tgz" 4)

;; the programs a validation made verify, and say what the lowering read
(parameterize ([current-sd-packages (list (spec-package-path "hl7.fhir.r4.core.tgz"))])
  (define idx (type-index "Observation"))
  (define p (object-program idx "Observation"))
  (check-equal? (verify-checks (check-program-checks p)) '())
  (define value (for/first ([c (in-list (check-object-children (check-program-checks p)))]
                            #:when (equal? (check-child-leaf c) "value[x]"))
                  c))
  (check-equal? (check-variant-values (for/first ([v (in-list (check-child-variants value))]
                                                   #:when (eq? (check-variant-key v) 'valueQuantity))
                                         v))
                '(empty ucum unknown-code recurse))
  (check-equal? (verify-checks (check-program-checks (sites-program idx))) '()))
