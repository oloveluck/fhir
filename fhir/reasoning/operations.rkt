#lang racket/base

;;; operations.rkt — `$apply` as operation values (fhir/operation), on the definitions the packages
;;; give: FHIR R4's own (the generated R4 operations) and Clinical Practice Guidelines' (generated
;;; from its package: cpg/operations.rkt, `raco fhir regen cpg`). What is written here is each
;;; operation's handler over apply.rkt.
;;;
;;;   ActivityDefinition/$apply   FHIR's: the request resource the definition makes for a subject
;;;   PlanDefinition/$apply       FHIR's: a CarePlan whose one activity is a RequestGroup, the
;;;                               group and what its actions made contained in it
;;;   CPG's two, by their urls (…/cpg/OperationDefinition/cpg-activitydefinition-apply,
;;;   …/cpg-plandefinition-apply): the same activity; a plan as a Bundle for each subject — the
;;;   RequestGroup and each request an entry. They also take `url` (and `version`) for the
;;;   definition, `data` (a Bundle read before the data source), `useServerData` and `parameters`
;;;   (the Libraries' parameters: read by the CQL package's mapping, loaded when one is given).
;;;   `prefetchData`, the endpoints and `artifactEndpointConfiguration` are refused by name.
;;;
;;; The definition is the resource the operation is applied to, the one given (`activityDefinition`
;;; / `planDefinition`), or the one `url` names; `subject` is a reference (`Patient/123`);
;;; `encounter`, `practitioner` and `organization` references in context. Definitions an action
;;; names, Libraries and value sets are read from the data source and the registered resources;
;;; the subject's records from the data source.
;;;
;;; What could not be computed (a dynamic value, a condition) does not stop the rest: it is an
;;; OperationOutcome contained in the result and named by FHIR's `cqf-messages` extension (in a
;;; Bundle, an entry). A definition nothing can be made of is refused.

(require racket/list racket/string racket/lazy-require
         (only-in "../canonical.rkt" canonical-url canonical-version)
         (only-in "../registry.rkt" registered-resource)
         "../operation.rkt" "../data-source.rkt" "../context.rkt" "apply.rkt"
         (only-in "../questionnaire/assemble.rkt" finding-severity finding-code finding-text)
         (only-in "../r4/operations.rkt" ActivityDefinition-apply-definition PlanDefinition-apply-definition)
         (only-in "cpg/operations.rkt" cpg-activitydefinition-apply-definition cpg-plandefinition-apply-definition)
         "../kernel/extension-definition.rkt" "cpg/extensions.rkt")

;; a Parameters resource as the Libraries' parameters is CQL's mapping (the CQL package's); the
;; foundation depends on no language, so it is asked for by name when a call gives `parameters`
(define (cql-parameters p)
  ((dynamic-require 'cql/fhir-values 'parameters->values
                    (lambda () (operation-error "not-supported" "$apply: `parameters` needs the cql package, which is not installed")))
   p))

(provide $apply-activity $apply-plan $cpg-apply-activity $cpg-apply-plan)

(define messages ext:cqf-messages)

(define (input in name) (let ([v (hash-ref in name '())]) (and (pair? v) (car v))))
(define (inputs in name) (hash-ref in name '()))

;; ---- what a call names -------------------------------------------------------------------------------
;; definitions : DataSource -> (canonical -> resource | #f)   an ActivityDefinition, PlanDefinition
;; or Questionnaire by canonical: the data source's (the version when one is named; each type read
;; once a call), then a registered one
(define (definitions source)
  (define types '("ActivityDefinition" "PlanDefinition" "Questionnaire"))
  (define by-type (make-hash))
  (define (stored type)
    (hash-ref! by-type type
               (lambda ()
                 (define table (make-hash))
                 (for ([r (in-list (with-handlers ([exn:fail? (lambda (_) '())]) ((data-source-all source) type)))])
                   (define url (hash-ref r 'url #f))
                   (when (string? url) (hash-update! table url (lambda (rs) (append rs (list r))) '())))
                 table)))
  (lambda (canonical)
    (define url (canonical-url canonical))
    (define version (canonical-version canonical))
    (define (fits? r) (or (not version) (equal? (hash-ref r 'version #f) version)))
    (or (for*/first ([type (in-list types)] [r (in-list (hash-ref (stored type) url '()))] #:when (fits? r)) r)
        (for*/first ([type (in-list types)]
                     [r (in-value (with-handlers ([exn:fail? (lambda (_) #f)]) (registered-resource type url)))]
                     #:when (and r (fits? r)))
          r))))

;; definition-given : Inputs type input-name DataSource -> resource
(define (definition-given in type name source)
  (define given (input in name))
  (define url (input in "url"))
  (cond
    [(and (hash? given) (equal? (hash-ref given 'resourceType #f) type)) given]
    ;; named, not given whole (a caller that holds no resource: a shell, a workspace): the
    ;; definition by its canonical, or by `Type/id`, read where definitions are
    [(string? given)
     (or ((definitions source) given)
         (let ([m (regexp-match #rx"^([A-Za-z]+)/([^/]+)$" given)])
           (and m (equal? (cadr m) type) ((data-source-read source) type (caddr m))))
         (operation-error "not-found" "$apply: no ~a ~a is in the data" type given))]
    [(string? url)
     (define version (input in "version"))
     (or ((definitions source) (if (string? version) (format "~a|~a" url version) url))
         (operation-error "not-found" "$apply: no ~a ~a is in the data" type url))]
    [else (operation-error "invalid" "$apply: apply it to a ~a, or give `~a`" type name)]))

;; refused-inputs : what the CPG definitions take that is not done, by name
(define refused-inputs '("prefetchData" "dataEndpoint" "artifactEndpointConfiguration" "terminologyEndpoint"))
(define (refuse-unheld! in)
  (for ([name (in-list refused-inputs)] #:when (pair? (inputs in name)))
    (operation-error "not-supported" "$apply: `~a` is not supported: give the data as `data`, or load it" name)))

;; data-of : Inputs -> DataSource   the subject's records: `data` (a Bundle) before the data source,
;; alone when `useServerData` is false
(define (data-of in)
  (define given (input in "data"))
  (define bundled
    (and (hash? given)
         (resources->data-source
          (for/list ([e (in-list (let ([es (hash-ref given 'entry '())]) (if (list? es) es '())))] #:when (hash? (hash-ref e 'resource #f)))
            (hash-ref e 'resource)))))
  (cond [(and bundled (equal? (input in "useServerData") #f)) bundled]
        [bundled (layered-data-source bundled (current-data-source))]
        [else (current-data-source)]))

;; setting-of : Inputs subject -> Setting
(define (setting-of in subject)
  (define source (current-data-source))
  (define parameters (let ([p (input in "parameters")]) (if (hash? p) (cql-parameters p) (hash))))
  (setting subject (input in "encounter") (input in "practitioner") (input in "organization")
           (make-context #:subject subject #:parameters parameters #:data (data-of in) #:content source)
           (definitions source)
           (lambda (definition map-url) (apply-operation "StructureMap/$transform" definition #:source map-url))))

;; subjects : Inputs -> (listof String)   one at least
(define (subjects in)
  (define given (filter string? (inputs in "subject")))
  (when (null? given) (operation-error "invalid" "$apply: `subject` is required (a reference: Patient/123)"))
  given)

;; ---- what could not be computed, on the result ---------------------------------------------------------
(define (findings-outcome findings id)
  (hasheq 'resourceType "OperationOutcome" 'id id
          'issue (for/list ([f (in-list findings)])
                   (hasheq 'severity (symbol->string (finding-severity f)) 'code (finding-code f)
                           'diagnostics (finding-text f)))))

;; with-messages : resource (listof Finding) -> resource   the findings contained, and named
(define (with-messages resource findings)
  (cond
    [(null? findings) resource]
    [else
     (define id "apply-messages")
     (hash-set* resource
                'contained (append (let ([c (hash-ref resource 'contained '())]) (if (list? c) c '()))
                                   (list (findings-outcome findings id)))
                'extension (append (let ([e (hash-ref resource 'extension '())]) (if (list? e) e '()))
                                   (list (extension-json messages (hasheq 'reference (string-append "#" id))))))]))

(define (refuse code findings)
  (define errors (filter (lambda (f) (eq? (finding-severity f) 'error)) findings))
  (raise (exn:fail:operation (format "$apply: ~a" (string-join (map finding-text errors) "; "))
                             (current-continuation-marks)
                             (hash-remove (findings-outcome findings "x") 'id))))

;; ---- the handlers ------------------------------------------------------------------------------------------
(define (activity in)
  (refuse-unheld! in)
  (define definition (definition-given in "ActivityDefinition" "activityDefinition" (current-data-source)))
  (define-values (made findings) (apply-activity definition (setting-of in (car (subjects in)))))
  (if made (with-messages made findings) (refuse "invalid" findings)))

(define (plan-applied in subject)
  (define definition (definition-given in "PlanDefinition" "planDefinition" (current-data-source)))
  (define s (setting-of in subject))
  (define a (apply-plan definition s))
  (unless (applied-group a) (refuse "invalid" (applied-findings a)))
  (values definition s a))

(define $apply-activity
  (make-operation ActivityDefinition-apply-definition
                  (lambda (in _subject) (activity in))
                  #:subject "activityDefinition"))

(define $cpg-apply-activity
  (make-operation cpg-activitydefinition-apply-definition
                  (lambda (in _subject) (activity in))
                  #:subject "activityDefinition"))

(define $apply-plan
  (make-operation PlanDefinition-apply-definition
                  (lambda (in _subject)
                    (refuse-unheld! in)
                    (define-values (definition s a) (plan-applied in (car (subjects in))))
                    (with-messages (care-plan definition s a) (applied-findings a)))
                  #:subject "planDefinition"))

(define $cpg-apply-plan
  (make-operation cpg-plandefinition-apply-definition
                  (lambda (in _subject)
                    (refuse-unheld! in)
                    (hash "return"
                          (for/list ([subject (in-list (subjects in))])
                            (define-values (_definition _s a) (plan-applied in subject))
                            (define b (bundle a))
                            (if (null? (applied-findings a))
                                b
                                (hash-set b 'entry (append (hash-ref b 'entry)
                                                           (list (hasheq 'resource (findings-outcome (applied-findings a) "apply-messages")))))))))
                  #:subject "planDefinition"))

(for-each register-operation! (list $apply-activity $apply-plan $cpg-apply-activity $cpg-apply-plan))

(module+ test
  (require rackunit
           (only-in "../sd/sd-index.rkt" current-sd-packages)
           (only-in "../spec-package.rkt" spec-package-path)
           (only-in "../expression.rkt" register-evaluator! evaluator))
  (define r4 (spec-package-path "hl7.fhir.r4.core.tgz" #:optional? #t))
  ;; a toy language stands for FHIRPath: `is <text>`, `yes`, `no`, `fail`
  (register-evaluator! '("text/fhirpath")
                       (evaluator (lambda (language expression sc ctx)
                                    (define text (hash-ref expression 'expression ""))
                                    (when (equal? text "fail") (error "this cannot be asked"))
                                    (lambda (ctx) (cond [(regexp-match #rx"^is (.*)$" text) => cadr] [else text])))
                                  (lambda (v) (equal? v "yes"))
                                  (lambda (v) (list v))))
  (define (x text) (hasheq 'language "text/fhirpath" 'expression text))
  (define activity-definition
    (hasheq 'resourceType "ActivityDefinition" 'id "send" 'url "http://x/ActivityDefinition/send" 'version "1"
            'kind "CommunicationRequest" 'doNotPerform #f
            'dynamicValue (list (hasheq 'path "priority" 'expression (x "is routine")))))
  (define plan
    (hasheq 'resourceType "PlanDefinition" 'id "p" 'url "http://x/PlanDefinition/p"
            'action (list (hasheq 'id "a" 'title "Send" 'definitionCanonical "http://x/ActivityDefinition/send"
                                  'dynamicValue (list (hasheq 'path "payload.contentString" 'expression (x "fail")))))))
  (when r4
    (parameterize ([current-sd-packages (list r4)]
                   [current-data-source (resources->data-source (list activity-definition plan))])
      (test-case "FHIR's operations: applied to the definition, or given it"
        (define made (apply-operation "ActivityDefinition/$apply" activity-definition #:subject "Patient/ann"))
        (check-equal? made
                      (hasheq 'resourceType "CommunicationRequest" 'status "draft" 'subject (hasheq 'reference "Patient/ann")
                              'doNotPerform #f 'priority "routine"))
        (check-equal? (apply-operation "ActivityDefinition/$apply" #:activityDefinition activity-definition #:subject "Patient/ann") made)
        (check-exn #rx"needs input 'subject'" (lambda () (apply-operation "ActivityDefinition/$apply" activity-definition)))
        (check-exn #rx"apply it to a ActivityDefinition" (lambda () (apply-operation "ActivityDefinition/$apply" #:subject "Patient/ann")))
        ;; a plan: a CarePlan, the group and the request contained; what could not be computed said
        (define cp (apply-operation "PlanDefinition/$apply" plan #:subject "Patient/ann" #:encounter "Encounter/e"))
        (check-equal? (hash-ref cp 'resourceType) "CarePlan")
        (check-equal? (map (lambda (r) (hash-ref r 'resourceType)) (hash-ref cp 'contained))
                      '("RequestGroup" "CommunicationRequest" "OperationOutcome"))
        (check-equal? (hash-ref (cadr (hash-ref cp 'contained)) 'encounter) (hasheq 'reference "Encounter/e"))
        (check-equal? (hash-ref cp 'extension)
                      (list (hasheq 'url "http://hl7.org/fhir/StructureDefinition/cqf-messages" 'valueReference (hasheq 'reference "#apply-messages"))))
        (check-regexp-match #rx"the value of `payload.contentString`: this cannot be asked"
                            (hash-ref (car (hash-ref (last (hash-ref cp 'contained)) 'issue)) 'diagnostics)))

      (test-case "CPG's operations, by their urls: the definition by `url`, a Bundle for each subject"
        (define cpg-activity "http://hl7.org/fhir/uv/cpg/OperationDefinition/cpg-activitydefinition-apply")
        (define cpg-plan "http://hl7.org/fhir/uv/cpg/OperationDefinition/cpg-plandefinition-apply")
        (check-equal? (hash-ref (apply-operation cpg-activity #:url "http://x/ActivityDefinition/send" #:subject "Patient/ann") 'priority) "routine")
        (check-exn #rx"no ActivityDefinition http://x/ActivityDefinition/send is in the data"
                   (lambda () (apply-operation cpg-activity #:url "http://x/ActivityDefinition/send" #:version "2" #:subject "Patient/ann")))
        (define answer (apply-operation cpg-plan #:url "http://x/PlanDefinition/p" #:subject (list "Patient/ann" "Patient/bob")))
        (define bundles (for/list ([p (in-list (hash-ref answer 'parameter))]) (hash-ref p 'resource)))
        (check-equal? (length bundles) 2)
        (check-equal? (for/list ([e (in-list (hash-ref (cadr bundles) 'entry))]) (hash-ref (hash-ref e 'resource) 'resourceType))
                      '("RequestGroup" "CommunicationRequest" "OperationOutcome"))
        (check-equal? (hash-ref (hash-ref (hash-ref (cadr (hash-ref (cadr bundles) 'entry)) 'resource) 'subject) 'reference) "Patient/bob")
        (check-exn #rx"`prefetchData` is not supported"
                   (lambda () (apply-operation cpg-plan plan #:subject "Patient/ann" #:prefetchData (hasheq 'key "x")))))

      (test-case "the type's own `$apply` is FHIR's; a guide's is named by its url"
        (check-equal? (operation-url (operation "ActivityDefinition/$apply")) "http://hl7.org/fhir/OperationDefinition/ActivityDefinition-apply")
        (check-equal? (operation-url (operation "PlanDefinition/$apply")) "http://hl7.org/fhir/OperationDefinition/PlanDefinition-apply")))))
