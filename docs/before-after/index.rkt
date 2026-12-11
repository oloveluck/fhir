#lang racket/base
;; index extraction, cold: every US Core example read afresh and its index rows extracted, as a load's worker does
(require (only-in fhir/r4/schemas) (only-in fhir/package read-package) (only-in fhir/spec-package spec-package-path)
         (only-in fhir/store/fhir-engine indexed-entries default-search-params)
         (only-in fhir/store/ig-params search-params-from-package merge-search-params) "common.rkt")
(define index-rows (with-handlers ([exn:fail? (lambda (_) (dynamic-require 'fhir/store/fhir-engine 'index-rows))])
                     (dynamic-require '(submod fhir/store/fhir-engine unchecked) 'index-rows)))
(define core (spec-package-path "hl7.fhir.r4.core.tgz")) (define us-core (spec-package-path "hl7.fhir.us.core.tgz"))
(define catalogue (merge-search-params (merge-search-params default-search-params (search-params-from-package core)) (search-params-from-package us-core)))
(define-values (_m _r examples) (read-package us-core))
(define records (for*/list ([e (in-list examples)] [j (in-value (if (pair? e) (cdr e) e))] #:when (and (hash? j) (string? (hash-ref j 'resourceType #f))))
                  (cons j (indexed-entries catalogue (hash-ref j 'resourceType)))))
(report "index extraction (per resource, each read once)" (/ (* 1000 (least 15 5 (lambda () (for ([r (in-list records)]) (index-rows (car r) (cdr r)))))) (length records)) "µs")
