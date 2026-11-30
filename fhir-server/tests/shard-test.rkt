#lang racket/base

;;; shard-test.rkt — a bulk load's two routes give one store.
;;;
;;; A bulk load (store/bulk.rkt) copies a chunk of NEW resources into the store from a file a
;;; worker wrote (a shard), and writes a chunk that holds a stored resource, or one id twice,
;;; statement by statement — that chunk and the rest of the load. bulk-test.rkt holds each route
;;; to the engine on its own (a first load, a second load of the same files). This holds the
;;; places where one load meets both, and a store that is not empty: after each load of a
;;; sequence the store holds what `fhir-update!` of the same resources, in the same order, holds
;;; — the same versions, history and index rows — with workers and in this process. And a load
;;; leaves nothing in the temporary directory.

(require rackunit racket/file racket/list json db
         (only-in fhir/r4/schemas)
         (only-in fhir/spec-package spec-package-path)
         fhir/store/fhir-sqlite fhir/store/fhir-engine fhir/store/load
         (only-in fhir/store/ig-params search-params-from-package merge-search-params)
         "store-contents.rkt")

(define catalog (merge-search-params default-search-params
                                     (search-params-from-package (spec-package-path "hl7.fhir.r4.core.tgz"))))

;; ---- the resources -----------------------------------------------------------------------------
(define (patient id gender)
  (hasheq 'resourceType "Patient" 'id id 'gender gender 'birthDate "1980-02-29"
          'name (list (hasheq 'family (string-append "Family-" id) 'given (list "Ann")))))
(define (observation i)
  (hasheq 'resourceType "Observation" 'id (format "o~a" i) 'status "final"
          'code (hasheq 'coding (list (hasheq 'system "http://loinc.org" 'code "8867-4" 'display "Heart rate"))
                        'text "Heart rate")
          'subject (hasheq 'reference "Patient/p1")
          'effectiveDateTime (format "2024-01-~aT23:30:00-05:00" (if (< (add1 (modulo i 28)) 10)
                                                                    (format "0~a" (add1 (modulo i 28)))
                                                                    (add1 (modulo i 28))))
          'valueQuantity (hasheq 'value (+ 60 (modulo i 40)) 'unit "/min" 'system "http://unitsofmeasure.org" 'code "/min")))
(define (observations from to) (for/list ([i (in-range from to)]) (observation i)))

;; The loads, in order. A chunk is about 256 KB of lines, and 2,500 of these Observations are
;; about three times that: the first load is several chunks.
(define loads
  (list
   ;; an id again in a LATER chunk: the chunks before it are copied, that one and the rest written
   (cons "an id again in a later chunk"
         (append (list (patient "p1" "female")) (observations 0 2500) (list (patient "p1" "male") (patient "p2" "male"))))
   ;; an id twice in ONE chunk
   (cons "an id twice in one chunk"
         (list (patient "p3" "female") (patient "p3" "other") (patient "p4" "male")))
   ;; new resources into a store that holds others: copied, with the search indexes in place
   (cons "new resources into a store that is not empty"
         (append (list (patient "p5" "female")) (observations 5000 5050)))
   ;; some stored, some new
   (cons "some stored already, some new"
         (list (patient "p5" "male") (patient "p6" "female") (observation 5001) (observation 9000)))))
(check-true (> (bytes-length (jsexpr->bytes (cdr (first loads)))) (* 2 256 1024)) "the first load is more than two chunks")

;; ---- the three ways ----------------------------------------------------------------------------
(define stores (make-temporary-directory "shard-stores-~a"))
(define data (make-temporary-directory "shard-data-~a"))
(define by-engine (open-fhir-store (build-path stores "engine.db")))
(define by-workers (open-fhir-store (build-path stores "workers.db")))
(define by-this-process (open-fhir-store (build-path stores "here.db")))

;; ndjson-directory : natural (listof jsexpr) -> path   a directory holding the resources as one file
(define (ndjson-directory k resources)
  (define dir (build-path data (number->string k)))
  (make-directory dir)
  (call-with-output-file (build-path dir "load.ndjson")
    (lambda (o) (for ([r (in-list resources)]) (write-json r o) (newline o))))
  dir)

;; load-directories : -> (listof path)   what a load leaves in the temporary directory while it runs
(define (load-directories)
  (for/list ([p (in-list (directory-list (find-system-path 'temp-dir)))]
             #:when (regexp-match? #rx"^fhir-load-" (path->string p)))
    p))
(define before (load-directories))

(for ([load (in-list loads)] [k (in-naturals)])
  (define label (car load))
  (define resources (cdr load))
  (define dir (ndjson-directory k resources))
  (for ([r (in-list resources)]) (fhir-update! by-engine r #:search-params catalog))
  (check-equal? (map cdr (load-files! by-workers dir #:search-params catalog #:tower 'fhir/r4/schemas))
                (list (length resources)) (format "~a: counted, workers" label))
  (check-equal? (map cdr (load-files! by-this-process dir #:search-params catalog))
                (list (length resources)) (format "~a: counted, this process" label))
  (define expected (contents by-engine))
  (for ([store (in-list (list by-workers by-this-process))] [way (in-list '("workers" "this process"))])
    (define got (contents store))
    (for ([(table rows) (in-hash expected)])
      (check-equal? (length (hash-ref got table)) (length rows) (format "~a, ~a: ~a row count" label way table))
      (check-equal? (hash-ref got table) rows (format "~a, ~a: ~a" label way table)))))

;; what the sequence is meant to have made, said outright
(define (version store type id)
  (call-with-store-connection store
    (lambda (c) (query-value c "SELECT version_id FROM fhir_resources WHERE resource_type = ? AND id = ?" type id))))
(for ([store (in-list (list by-workers by-this-process))])
  (check-equal? (for/list ([id (in-list '("p1" "p2" "p3" "p4" "p5" "p6"))]) (version store "Patient" id)) '(2 1 2 1 2 1))
  (check-equal? (list (version store "Observation" "o0") (version store "Observation" "o5001") (version store "Observation" "o9000"))
                '(1 2 1))
  ;; found by search, by the day each reading was written on (23:30 at -05:00)
  (check-equal? (length (fhir-search store "Observation" '(("patient" . "Patient/p1") ("date" . "2024-01-05"))
                                     #:search-params catalog))
                (length (fhir-search by-engine "Observation" '(("patient" . "Patient/p1") ("date" . "2024-01-05"))
                                     #:search-params catalog)))
  (check-equal? (length (fhir-search store "Patient" '(("gender" . "male")) #:search-params catalog)) 4))

;; nothing left behind
(check-equal? (remove* before (load-directories)) '())

(for ([s (in-list (list by-engine by-workers by-this-process))]) (close-fhir-store s))
(for ([d (in-list (list stores data))]) (delete-directory/files d))
