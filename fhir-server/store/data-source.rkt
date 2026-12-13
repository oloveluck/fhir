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
;;;
;;; DEFINITIONS ARE READ ONCE A STATE OF THE STORE. Every request that evaluates a Library, applies
;;; a plan or reports a measure reads definitions: the Library and each Library it includes (found
;;; by name among all of them), the value sets, the plan. Read from the store each time, that was
;;; the whole cost of a request over a guide's content (WHO's immunization guide, 279 Libraries:
;;; 0.8 s a `$apply`, 1.3 s a `$evaluate`, 98% of it reading and parsing the Libraries), and each
;;; reading made NEW resources, so nothing kept by a resource's identity (a Library's decoded CQL,
;;; its parse, its translation) outlived the request. So the resources of a definition type
;;; (`definition-types`) are kept with the store's stamp — the last history row: every create,
;;; update and delete adds one — and `all`, and a search by `url` alone, answer from them while the
;;; stamp is what it was. Data is never kept: a store may hold a hospital's.

(require racket/contract racket/promise racket/string racket/list
         (only-in db query-value)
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
  (define (listed type) (fhir-search store type '() #:search-params (sps)))
  ;; kept : type -> (cons stamp resources), for the definition types
  (define kept (make-hash))
  (define (stamp) (call-with-store-connection store (lambda (c) (query-value c "SELECT coalesce(max(rowid), 0) FROM fhir_history"))))
  (define (all type)
    (cond
      [(member type definition-types)
       (define now (stamp))
       (define hit (hash-ref kept type #f))
       (cond [(and hit (equal? (car hit) now)) (cdr hit)]
             [else (define rs (listed type))
                   (hash-set! kept type (cons now rs))
                   rs])]
      [else (listed type)]))
  ;; search : a definition asked by its url alone is found among the kept ones
  (define (search type params)
    (if (and (member type definition-types) (pair? params) (null? (cdr params)) (equal? (caar params) "url"))
        (let ([url (cdar params)]) (filter (lambda (r) (equal? (hash-ref r 'url #f) url)) (all type)))
        (fhir-search store type params #:search-params (sps))))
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
  (data-source/coded all read of-patient search coded))

;; definition-types : the types whose resources say what a server computes, not what it holds of
;; anyone: read by every evaluation, changed seldom, a guide's worth in number
(define definition-types
  '("Library" "ValueSet" "CodeSystem" "ConceptMap" "NamingSystem" "PlanDefinition" "ActivityDefinition" "Measure"
    "Questionnaire" "StructureMap" "StructureDefinition" "OperationDefinition" "SearchParameter"))

(define patient-parameters '("patient" "subject" "beneficiary"))
;; plain-code? : a code a search value holds as it stands (no separator or escape of FHIR's search
;; grammar, no space)
(define (plain-code? c) (and (string? c) (regexp-match? #px"^[^,|$\\\\\\s]+$" c)))
