#lang racket/base

;;; auth/compartment.rkt — the Patient compartment, read from the core package.
;;;
;;; scopes-and-launch-context.md: "patient-specific scopes … allow access to specific data about a
;;; single patient". Which resources are about a patient is FHIR's own definition, the
;;; CompartmentDefinition whose `code` is Patient (in every core package): for each resource type,
;;; the search parameters that name the patient (an Observation's `subject` and `performer`, an
;;; AllergyIntolerance's `patient`, `recorder` and `asserter`). A type the definition lists without a
;;; parameter, or does not list, is in no patient's compartment.
;;;
;;; A Compartment is a hash: type -> (listof param), the types that have at least one parameter.
;;; The Patient resource is listed with `link` (another Patient linked to it); the patient itself is
;;; the compartment's focus, so `in-compartment` adds `_id`.

(require racket/contract racket/list
         fhir/package
         (only-in fhir/core/r4/codes code:compartment-type))

(provide
 (contract-out
  ;; patient-compartment : core-package -> Compartment
  [patient-compartment (-> path-string? hash?)]
  ;; compartment-of : jsexpr -> Compartment   from a CompartmentDefinition as JSON
  [compartment-of (-> hash? hash?)]
  ;; in-compartment : Compartment type patient-id -> (listof (cons param value)) | #f
  ;;   the searches, any of which finds a resource of the type that is in the patient's compartment;
  ;;   #f for a type in no patient's compartment
  [in-compartment (-> hash? string? string? (or/c #f (listof (cons/c string? string?))))]))

(define patient-type (code:compartment-type "Patient"))

(define (compartment-of cd)
  (for*/hash ([r (in-list (hash-ref cd 'resource '()))]
              [params (in-value (hash-ref r 'param '()))]
              #:when (pair? params))
    (values (hash-ref r 'code) params)))

(define (patient-compartment tgz)
  (define-values (_manifest resources _examples)
    (read-package tgz #:select (lambda (name) (regexp-match? #rx"^CompartmentDefinition-" name))))
  (or (for/first ([e (in-list resources)] #:when (equal? (hash-ref (cdr e) 'code #f) patient-type))
        (compartment-of (cdr e)))
      (raise-arguments-error 'patient-compartment "the package defines no Patient compartment" "package" tgz)))

(define (in-compartment c type id)
  (define params (hash-ref c type #f))
  (define reference (string-append patient-type "/" id))
  (cond
    [(equal? type patient-type) (cons (cons "_id" id) (for/list ([p (in-list (or params '()))]) (cons p reference)))]
    [params (for/list ([p (in-list params)]) (cons p reference))]
    [else #f]))

(module+ test
  (require rackunit fhir/spec-package)
  (define r4 (spec-package-path "hl7.fhir.r4.core.tgz" #:optional? #t))
  (when r4
    (define c (patient-compartment r4))
    (check-equal? (hash-ref c "Observation") '("subject" "performer"))
    (check-equal? (hash-ref c "AllergyIntolerance") '("patient" "recorder" "asserter"))
    (check-false (hash-ref c "Medication" #f))
    (check-equal? (in-compartment c "Observation" "85") '(("subject" . "Patient/85") ("performer" . "Patient/85")))
    (check-equal? (car (in-compartment c "Patient" "85")) '("_id" . "85"))
    (check-false (in-compartment c "Medication" "85"))))
