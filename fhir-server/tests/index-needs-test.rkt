#lang racket/base

;;; A search parameter's branch is not evaluated in a resource that lacks what it needs
;;; (fhirpath/needs: the JSON keys of the element its path starts from). The rows must be the
;;; rows of evaluating every branch — over US Core's examples with the R4 core and US Core
;;; catalogue, and over each example changed in the ways the skip turns on: a top-level key
;;; taken out, and a primitive given by its extensions alone (`_birthDate` with no `birthDate`).

(require rackunit racket/list
         (only-in fhir/r4/schemas)
         (only-in fhir/package read-package)
         (only-in fhir/spec-package spec-package-path)
         (only-in fhir/store/fhir-engine index-rows indexed-entries default-search-params)
         (only-in fhir/store/ig-params search-params-from-package merge-search-params))

(define core (spec-package-path "hl7.fhir.r4.core.tgz" #:optional? #t))
(define us-core (spec-package-path "hl7.fhir.us.core.tgz" #:optional? #t))

;; without-key : JSON key -> JSON
(define (without-key json k) (hash-remove json k))
;; extension-only : JSON key -> JSON   the primitive under `k` given by an extension alone
(define (extension-only json k)
  (hash-set (hash-remove json k)
            (string->symbol (string-append "_" (symbol->string k)))
            (hasheq 'extension (list (hasheq 'url "http://hl7.org/fhir/StructureDefinition/data-absent-reason"
                                             'valueCode "unknown")))))

(cond
  [(not (and core us-core)) (printf "index-needs-test: skipped (fhir-spec is not installed)\n")]
  [else
   (define catalogue
     (merge-search-params (merge-search-params default-search-params (search-params-from-package core))
                          (search-params-from-package us-core)))
   (define-values (_m _r examples) (read-package us-core))
   (define records
     (for*/list ([e (in-list examples)] [j (in-value (if (pair? e) (cdr e) e))]
                 #:when (and (hash? j) (string? (hash-ref j 'resourceType #f))))
       j))
   (define (same-rows? json)
     (define entries (indexed-entries catalogue (hash-ref json 'resourceType)))
     (equal? (index-rows json entries) (index-rows json entries #:skip? #f)))
   (define rows
     (for/sum ([r (in-list records)]) (length (index-rows r (indexed-entries catalogue (hash-ref r 'resourceType))))))
   (check-true (> rows 3000) "the examples are indexed")
   (check-equal? (count (lambda (r) (not (same-rows? r))) records) 0 "the examples as published")
   (define changed
     (for*/list ([r (in-list records)]
                 [k (in-list (hash-keys r))] #:unless (memq k '(resourceType id))
                 [c (in-list (cons (without-key r k)
                                   (if (string? (hash-ref r k)) (list (extension-only r k)) '())))])
       c))
   (check-true (> (length changed) 2000))
   (check-equal? (count (lambda (r) (not (same-rows? r))) changed) 0 "each example with a key taken out or given by extension alone")
   (printf "index rows with the skip and without: ~a examples (~a rows) and ~a changed copies, the same rows\n"
           (length records) rows (length changed))])
