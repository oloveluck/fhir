#lang racket/base

;;; data-source.rkt — the store as a fhir/data-source: what operations read when the server runs them
;;; (and what `raco fhir-server evaluate-measure` reads).
;;;
;;; store->data-source : store [#:search-params catalog | (-> catalog)] -> data-source
;;;   (a catalogue given as a procedure is asked for when the store is first read or searched: a
;;;   caller that opens a store to run SQL over it never builds one)
;;;   all / read   : the stored resources
;;;   of-patient   : per type, through its patient / subject / beneficiary search parameter; a full
;;;                  scan matched by reference when the type has none
;;;   search       : FHIR search over the store's indexes (fhir-engine)
;;;   coded        : a patient's resources of a type that hold one of some codes at an element, by
;;;                  the type's token search parameter for that element and its patient parameter —
;;;                  when the patient holds MANY resources of the type (`coded-threshold`): a
;;;                  search costs some tens of milliseconds, and reading a few hundred resources
;;;                  whole costs less (a library with twenty retrieves of one type reads them once).
;;;                  Measured on the MIMIC-IV demo store (928,935 resources): a patient's 48,554
;;;                  Observations are read in 1.3 to 1.6 s, those of one code in 50 to 200 ms.

(require racket/contract racket/promise racket/string racket/list
         fhir/data-source
         "fhir-sqlite.rkt" "fhir-engine.rkt")

(provide (contract-out [store->data-source (->* (fhir-store?) (#:search-params (or/c hash? (-> hash?))) data-source?)]
                       ;; coded-threshold : the number of a patient's resources of a type above
                       ;; which a retrieve by code is a search; coded-limit : the most codes sent
                       [coded-threshold (parameter/c exact-nonnegative-integer?)]
                       [coded-limit (parameter/c exact-nonnegative-integer?)]))

(define coded-threshold (make-parameter 2000))
(define coded-limit (make-parameter 200))

(define (store->data-source store #:search-params [given default-search-params])
  (define catalog (if (procedure? given) (delay/sync (given)) given))
  (define-syntax-rule (sps) (if (promise? catalog) (force catalog) catalog))
  (define (all type) (fhir-search store type '() #:search-params (sps)))
  (define (read type id) (fhir-read store type id))
  (define (of-patient type pid)
    (define ref (string-append "Patient/" pid))
    (cond
      [(equal? type "Patient") (let ([p (read "Patient" pid)]) (if p (list p) '()))]
      [else
       (or (for/or ([param (in-list patient-parameters)])
             (define-values (rs ignored) (fhir-search/ignored store type (list (cons param ref)) #:search-params (sps)))
             (and (not (member param ignored)) rs))
           (filter (lambda (r) (member ref (patient-reference-of r))) (all type)))]))
  ;; the type's parameters, by name
  (define (parameters type) (hash-ref (sps) (string->symbol type) '()))
  ;; patient-parameter : type -> name|#f   the parameter `of-patient` reads the type by
  (define (patient-parameter type)
    (for/first ([name (in-list patient-parameters)]
                #:when (findf (lambda (p) (and (equal? (search-param-name p) name) (eq? (search-param-kind p) 'reference)))
                              (parameters type)))
      name))
  ;; code-parameter : type element -> name|#f   the token parameter that indexes exactly that
  ;; element of the type (`Observation.code`; a choice's concept: `MedicationRequest.medication as
  ;; CodeableConcept`)
  (define (code-parameter type element)
    (define path (string-append type "." element))
    (for/first ([p (in-list (parameters type))]
                #:when (and (eq? (search-param-kind p) 'token)
                            (member (search-param-path p)
                                    (list path (string-append path " as CodeableConcept")
                                          (string-append "(" path " as CodeableConcept)")))))
      (search-param-name p)))
  ;; how many resources of the type the patient holds, counted in the index; the last counts are
  ;; remembered (a library's retrieves ask one after another; a count that has gone stale only
  ;; chooses the other way of reading, and both read the same resources)
  (define counts (make-hash))
  (define (held type param ref)
    (when (> (hash-count counts) 256) (hash-clear! counts))
    (hash-ref! counts (cons type ref)
               (lambda ()
                 (define-values (_rows _ignored total)
                   (fhir-search/page store type (list (cons param ref) (cons "_count" "0")) #:search-params (sps)))
                 total)))
  (define (coded type pid element codes)
    (define ref (string-append "Patient/" pid))
    (define by-patient (patient-parameter type))
    (define by-code (and by-patient (code-parameter type element)))
    (and by-code
         (pair? codes) (<= (length codes) (coded-limit))
         (andmap plain-code? codes)
         (> (held type by-patient ref) (coded-threshold))
         (fhir-search store type (list (cons by-patient ref) (cons by-code (string-join (remove-duplicates codes) ",")))
                      #:search-params (sps))))
  (data-source/coded all read of-patient
                     (lambda (type params) (fhir-search store type params #:search-params (sps)))
                     coded))

(define patient-parameters '("patient" "subject" "beneficiary"))
;; plain-code? : a code a search value holds as it stands (no separator or escape of FHIR's search
;; grammar, no space)
(define (plain-code? c) (and (string? c) (regexp-match? #px"^[^,|$\\\\\\s]+$" c)))
