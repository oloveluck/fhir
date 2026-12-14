#lang racket/base

;;; reasoning/constraints.rkt — a definition's constraints on the resources that instantiate it.
;;;
;;; FHIR's `targetConstraint` extension (generated: reasoning/cpg/extensions.rkt) "specifies a
;;; constraint that is enforced on instantiated (or target) resources": on a definitional resource
;;; (an ActivityDefinition, a PlanDefinition, a Measure, a Questionnaire) it states a key, a
;;; severity, the words to show, and an Expression that "will have access to `%target` (the
;;; resource that was instantiated) and `%definition`". The Expression is of any language the
;;; Expression seam evaluates, so a rule may be one resource's own business (FHIRPath over
;;; `%target`) or a rule ACROSS a patient's records (a definition of the definition's CQL Library,
;;; whose retrieves read the data). This is how a guide says a rule that refuses a write without
;;; a line of program: the server asks `constraint-findings` before it stores.
;;;
;;; Which definition a resource instantiates is what the resource says, by the standard's own
;;; places: the element of its type that FHIR's workflow patterns map to `instantiatesCanonical`
;;; (read from the type's definition: ServiceRequest.instantiatesCanonical,
;;; QuestionnaireResponse.questionnaire …), and, for a type with no such element, the
;;; `workflow-instantiatesCanonical` and `workflow-shallComplyWith` extensions.
;;;
;;; Held here: the constraints at the definition's ROOT (the resource instantiated from the
;;; definition). One on a part of a definition (a plan's action, a form's item) is about what
;;; that part makes, which this module does not decide.
;;;
;;; A Constraint is (constraint key severity human expression)
;;;   severity : string    a code of `codes:constraint-severity`
;;; A Finding is (finding severity key human definition detail)
;;;   definition : string        the canonical of the definition that states the constraint
;;;   detail     : string | #f   why the expression could not be asked (then severity is warning:
;;;                              a rule that cannot be evaluated refuses nothing, and says so)

(require racket/contract racket/list racket/string
         "../kernel/extension-definition.rkt" "../kernel/code-set.rkt"
         "cpg/extensions.rkt" "cpg/codes.rkt"
         "../expression.rkt" "../context.rkt" "../data-source.rkt" "../canonical.rkt"
         (only-in "apply.rkt" request-element))

(provide (struct-out constraint) (struct-out finding)
         (contract-out
          ;; target-constraints : definition -> (listof Constraint)
          [target-constraints (-> hash? (listof constraint?))]
          ;; instantiated : resource -> (listof canonical)   the definitions it says it instantiates
          [instantiated (-> hash? (listof string?))]
          ;; subject-of : resource -> "Patient/id" | #f   the patient whose records a rule across
          ;; records about it reads (its own id for a Patient; its Request or Event subject)
          [subject-of (-> hash? (or/c string? #f))]
          ;; constraint-findings : resource resolve data -> (listof Finding)   each constraint, of
          ;; each definition the resource instantiates and `resolve` finds, that does not hold —
          ;; asked of `data` as it would stand with the resource written
          [constraint-findings (-> hash? (-> string? (or/c hash? #f)) data-source? (listof finding?))]
          ;; findings-outcome : (listof Finding) -> OperationOutcome
          [findings-outcome (-> (listof finding?) hash?)]
          ;; refusing? : (listof Finding) -> boolean   one of severity error
          [refusing? (-> (listof finding?) boolean?)]))

(struct constraint (key severity human expression) #:transparent)
(struct finding (severity key human definition detail) #:transparent)

(define severity:error (code:constraint-severity "error"))
(define severity:warning (code:constraint-severity "warning"))

(define (target-constraints definition)
  (for*/list ([e (in-list (extensions-of definition ext:targetConstraint))]
              [expression (in-value (part-value e ext:targetConstraint "expression"))]
              #:when (hash? expression))
    (constraint (or (part-value e ext:targetConstraint "key") "")
                (let ([s (part-value e ext:targetConstraint "severity")])
                  (if (code-of? codes:constraint-severity s) s severity:error))
                (or (part-value e ext:targetConstraint "human") "")
                expression)))

;; ---- which definitions a resource instantiates -------------------------------------------------------
(define instantiating-patterns
  '("Request.instantiatesCanonical" "Event.instantiatesCanonical" "Request.instantiates" "Event.instantiates"))
(define subject-patterns '("Request.subject" "Event.subject"))

(define (canonicals v)
  (cond [(string? v) (list v)]
        [(list? v) (filter string? v)]
        [else '()]))

(define (instantiated resource)
  (define type (hash-ref resource 'resourceType ""))
  (define element (with-handlers ([exn:fail? (lambda (_) #f)]) (request-element type instantiating-patterns)))
  (remove-duplicates
   (append (if element (canonicals (hash-ref resource (string->symbol element) #f)) '())
           (filter string? (extension-values resource ext:workflow-instantiatesCanonical))
           (filter string? (extension-values resource ext:workflow-shallComplyWith)))))

;; subject-of : resource -> "Patient/id" | #f   whose records a rule across records reads
(define (subject-of resource)
  (define type (hash-ref resource 'resourceType ""))
  (cond
    [(equal? type "Patient") (and (string? (hash-ref resource 'id #f)) (string-append "Patient/" (hash-ref resource 'id)))]
    [else
     (define element (with-handlers ([exn:fail? (lambda (_) #f)]) (request-element type subject-patterns)))
     (define ref (and element (hash-ref resource (string->symbol element) #f)))
     (define text (and (hash? ref) (hash-ref ref 'reference #f)))
     (and (string? text) (regexp-match? #rx"^Patient/[^/]+$" text) text)]))

;; ---- asking -------------------------------------------------------------------------------------------
;; libraries-of : definition -> (listof canonical)   its own `library`, and FHIR's extension that
;; names the Library an artifact's logic is in
(define (libraries-of definition)
  (remove-duplicates
   (append (canonicals (hash-ref definition 'library #f))
           (filter string? (extension-values definition ext:cqf-library)))))

;; library-parameters : Context (listof canonical) target definition -> hash   `%target` and
;; `%definition` for a CQL Library: given as its parameters of those names, where it declares them
(define (library-parameters ctx libraries target definition)
  (define declared
    (for*/list ([url (in-list libraries)]
                [library (in-value (context-definition ctx "Library" url))] #:when library
                [p (in-list (let ([ps (hash-ref library 'parameter '())]) (if (list? ps) ps '())))]
                #:when (equal? (hash-ref p 'use #f) (code:operation-parameter-use "in")))
      (hash-ref p 'name #f)))
  (define entries
    (append (if (member "target" declared) (list (hasheq 'name "target" 'resource target)) '())
            (if (member "definition" declared) (list (hasheq 'name "definition" 'resource definition)) '())))
  (if (null? entries)
      (hash)
      ((dynamic-require 'cql/fhir-values 'parameters->values (lambda () (lambda (_) (hash))))
       (hasheq 'resourceType "Parameters" 'parameter entries))))

(define (constraint-findings resource resolve data)
  ;; the data as it would stand with the resource written (one not yet given an id stands under
  ;; a name no stored resource has)
  (define target (if (string? (hash-ref resource 'id #f)) resource (hash-set resource 'id "target-being-written")))
  (define with-target (layered-data-source (resources->data-source (list target)) data))
  (define subject (subject-of target))
  (append*
   (for*/list ([url (in-list (instantiated resource))]
               [definition (in-value (resolve url))] #:when definition)
     (define libraries (libraries-of definition))
     (define base (make-context #:subject subject #:data with-target #:content data))
     (define ctx
       (context-with base
                     #:parameters (library-parameters base libraries target definition)
                     #:variables (hash "target" target "definition" definition "resource" target)
                     #:focus target))
     (for*/list ([c (in-list (target-constraints definition))]
                 [found (in-value
                         (with-handlers ([exn:fail? (lambda (e)
                                                      (finding severity:warning (constraint-key c) (constraint-human c)
                                                               (canonical-url url)
                                                               (format "the constraint could not be evaluated: ~a" (exn-message e))))])
                           (if (expression-true? (prepare-expression (constraint-expression c)
                                                                     (scope libraries (hash-ref target 'resourceType #f))
                                                                     ctx)
                                                 ctx)
                               #f
                               (finding (constraint-severity c) (constraint-key c) (constraint-human c) (canonical-url url) #f))))]
                 #:when found)
       found))))

(define (refusing? findings) (and (ormap (lambda (f) (equal? (finding-severity f) severity:error)) findings) #t))

(define (findings-outcome findings)
  (hasheq 'resourceType "OperationOutcome"
          'issue (for/list ([f (in-list findings)])
                   (hasheq 'severity (if (equal? (finding-severity f) severity:error)
                                         (code:issue-severity "error")
                                         (code:issue-severity "warning"))
                           'code (code:issue-type "invariant")
                           'details (hasheq 'text (finding-human f))
                           'diagnostics (string-append (format "~a (~a)" (finding-key f) (finding-definition f))
                                                       (if (finding-detail f) (string-append ": " (finding-detail f)) ""))))))

(module+ test
  (require rackunit (only-in "../sd/sd-index.rkt" current-sd-packages) (only-in "../spec-package.rkt" spec-package-path)
           "../r4/schemas.rkt")
  (define (constraint-json key severity human expression)
    (extension-json/parts ext:targetConstraint
                          (list (cons "key" key) (cons "severity" severity) (cons "human" human)
                                (cons "expression" expression))))
  (define activity
    (hasheq 'resourceType "ActivityDefinition" 'id "referral" 'url "http://example.org/ActivityDefinition/referral" 'status "active"
            'kind "ServiceRequest"
            'extension (list (constraint-json "ref-1" "error" "a referral says who asked for it"
                                              (hasheq 'language "text/fhirpath" 'expression "%target.requester.exists()"))
                             (constraint-json "ref-2" "warning" "a referral is better with a reason"
                                              (hasheq 'language "text/fhirpath" 'expression "reasonCode.exists()"))
                             (constraint-json "ref-3" "error" "an expression that is no FHIRPath"
                                              (hasheq 'language "text/fhirpath" 'expression "((")))))
  (define (resolve url) (and (equal? (canonical-url url) (hash-ref activity 'url)) activity))
  (define nothing (resources->data-source '()))

  (check-equal? (map constraint-key (target-constraints activity)) '("ref-1" "ref-2" "ref-3"))
  (check-equal? (map constraint-severity (target-constraints activity)) '("error" "warning" "error"))

  (parameterize ([current-sd-packages (list (spec-package-path "hl7.fhir.r4.core.tgz"))])
    ;; which definition a resource instantiates: its type's own element (by FHIR's workflow
    ;; mapping), or the extensions for a type with none
    (define request
      (hasheq 'resourceType "ServiceRequest" 'status "active" 'intent "order" 'subject (hasheq 'reference "Patient/ann")
              'instantiatesCanonical (list "http://example.org/ActivityDefinition/referral|1.0")))
    (check-equal? (instantiated request) '("http://example.org/ActivityDefinition/referral|1.0"))
    (check-equal? (instantiated (hasheq 'resourceType "QuestionnaireResponse" 'questionnaire "http://example.org/Questionnaire/q"))
                  '("http://example.org/Questionnaire/q"))
    (check-equal? (instantiated (hasheq 'resourceType "Observation"
                                        'extension (list (extension-json ext:workflow-instantiatesCanonical "http://example.org/x"))))
                  '("http://example.org/x"))
    (check-equal? (instantiated (hasheq 'resourceType "Appointment"
                                        'extension (list (hasheq 'url (extension-definition-url ext:workflow-shallComplyWith)
                                                                 'valueCanonical "http://example.org/y"))))
                  '("http://example.org/y"))
    (check-equal? (instantiated (hasheq 'resourceType "Patient")) '())

    ;; a constraint that does not hold is a finding of its severity; one that cannot be evaluated
    ;; is a warning that says so, and refuses nothing
    (define found (constraint-findings request resolve nothing))
    (check-equal? (map finding-key found) '("ref-1" "ref-2" "ref-3"))
    (check-equal? (map finding-severity found) '("error" "warning" "warning"))
    (check-regexp-match #rx"could not be evaluated" (finding-detail (caddr found)))
    (check-true (refusing? found))
    (define better (hash-set* request 'requester (hasheq 'reference "Practitioner/p") 'reasonCode (list (hasheq 'text "pain"))))
    (check-equal? (map finding-key (constraint-findings better resolve nothing)) '("ref-3"))
    (check-false (refusing? (constraint-findings better resolve nothing)))
    ;; a resource that instantiates nothing, or a definition not at hand, is held to nothing
    (check-equal? (constraint-findings (hash-remove request 'instantiatesCanonical) resolve nothing) '())
    (check-equal? (constraint-findings request (lambda (_) #f) nothing) '())

    (define outcome (findings-outcome found))
    (check-equal? (map (lambda (i) (hash-ref i 'severity)) (hash-ref outcome 'issue)) '("error" "warning" "warning"))
    (check-equal? (hash-ref (hash-ref (car (hash-ref outcome 'issue)) 'details) 'text) "a referral says who asked for it")
    (check-equal? (hash-ref (car (hash-ref outcome 'issue)) 'code) "invariant")))
