#lang racket/base
;;; index-bench.rkt — what indexing a resource costs when it is met ONCE: every US Core example read
;;; afresh from its JSON and its index rows extracted with the R4 core and US Core search parameters
;;; (what a load does for each resource; nothing about the resource is warm).
;;;
;;;   racket bench/index-bench.rkt [rounds]     least and median µs a resource (CPU time outside collection)
;;;   racket bench/index-bench.rkt --profile    a sampling profile of the same passes
;;; The rows are extracted as a load's workers extract them (store/bulk.rkt: `index-rows` without its
;;; contract). The warm benchmarks of fhirpath (tests/bench.rkt) ask the same resource again and
;;; again; a store meets each resource once, and what that costs is mostly reading it.
(require racket/list racket/cmdline
         (only-in fhir/r4/schemas)
         (only-in fhir/package read-package)
         (only-in fhir/spec-package spec-package-path)
         (only-in fhir/store/fhir-engine indexed-entries default-search-params)
         (only-in (submod fhir/store/fhir-engine unchecked) index-rows)
         (only-in fhir/store/ig-params search-params-from-package merge-search-params))
(define core (spec-package-path "hl7.fhir.r4.core.tgz" #:optional? #t))
(define us-core (spec-package-path "hl7.fhir.us.core.tgz" #:optional? #t))
(define (cpu) (- (current-process-milliseconds) (current-gc-milliseconds)))
(module test racket/base)                          ; a benchmark: nothing for `raco test` to run
(module+ main
  (define profile? #f)
  (define rounds
    (command-line #:once-each [("--profile") "a sampling profile" (set! profile? #t)]
                  #:args ([rounds "40"]) (string->number rounds)))
  (cond
    [(not (and core us-core)) (printf "index-bench: fhir-spec is not installed\n")]
    [else
     (define catalogue
       (merge-search-params (merge-search-params default-search-params (search-params-from-package core))
                            (search-params-from-package us-core)))
     (define-values (_m _r examples) (read-package us-core))
     (define records
       (for*/list ([e (in-list examples)] [j (in-value (if (pair? e) (cdr e) e))]
                   #:when (and (hash? j) (string? (hash-ref j 'resourceType #f))))
         (cons j (indexed-entries catalogue (hash-ref j 'resourceType)))))
     (define (pass) (for/sum ([r (in-list records)]) (length (index-rows (car r) (cdr r)))))
     (define rows (pass))
     (cond
       [profile?
        ((dynamic-require 'profile 'profile-thunk) (lambda () (for ([_ (in-range 150)]) (pass))) #:delay 0.001)]
       [else
        (define times
          (for/list ([_ (in-range rounds)])
            (collect-garbage 'minor)
            (define t0 (cpu))
            (for ([_ (in-range 10)]) (pass))
            (/ (- (cpu) t0) 10.0)))
        (define (each ms) (real->decimal-string (/ (* 1000 ms) (length records)) 1))
        (printf "index extraction, each resource read afresh: ~a resources, ~a rows; least ~a µs a resource, median ~a\n"
                (length records) rows (each (apply min times)) (each (list-ref (sort times <) (quotient rounds 2))))])]))
