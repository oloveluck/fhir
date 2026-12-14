#lang racket/base

;;; rule-kit.rkt — what code a guide's build wrote (store/build.rkt) is given to read records with.
;;;
;;; A rule is asked of the record being written, the version the server held (#f on a create) and
;;; the server's records AS THEY WOULD STAND with the write made; an operation of its inputs, its
;;; subject and the same records. The records are a Records value, read with three procedures:
;;;   (records-all r type)                every record of a type
;;;   (records-read r type id)            one record, or #f
;;;   (records-of-patient r type patient) a patient's records of a type (patient: an id or
;;;                                       "Patient/<id>")
;;; Records are FHIR JSON (jsexprs). Python code is given the same three as methods of its
;;; `records` argument (store/rule-worker.py).

(require racket/contract racket/string fhir/data-source)

(struct records (source))

(provide
 (contract-out
  [records? (-> any/c boolean?)]
  [records-of (-> data-source? records?)]
  [records-all (-> records? string? (listof hash?))]
  [records-read (-> records? string? string? (or/c hash? #f))]
  [records-of-patient (-> records? string? string? (listof hash?))]))

;; records-of : DataSource -> Records
(define (records-of ds) (records ds))

(define (records-all r type) ((data-source-all (records-source r)) type))
(define (records-read r type id) ((data-source-read (records-source r)) type id))
(define (records-of-patient r type patient)
  ((data-source-of-patient (records-source r)) type (if (string-prefix? patient "Patient/") (substring patient 8) patient)))

(module+ test
  (require rackunit)
  (define p (hasheq 'resourceType "Patient" 'id "ann"))
  (define o (hasheq 'resourceType "Observation" 'id "o1" 'subject (hasheq 'reference "Patient/ann")))
  (define r (records-of (resources->data-source (list p o))))
  (check-equal? (records-all r "Observation") (list o))
  (check-equal? (records-read r "Patient" "ann") p)
  (check-false (records-read r "Patient" "bob"))
  (check-equal? (records-of-patient r "Observation" "Patient/ann") (list o))
  (check-equal? (records-of-patient r "Observation" "ann") (list o)))
