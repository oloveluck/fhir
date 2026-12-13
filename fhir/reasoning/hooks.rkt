#lang racket/base

;;; reasoning/hooks.rkt — CDS Hooks served from PlanDefinitions: a plan with a named-event trigger
;;; is a service, a hook call is `PlanDefinition/$apply`, and the RequestGroup it answers is the
;;; cards. The mapping is FHIR's own (R4, Clinical Reasoning, "CDS on FHIR": "Surfacing Clinical
;;; Decision Support Guidance Using CDS Hooks"); the objects on the wire and each hook's context are
;;; the specification's tables, GENERATED into hooks/spec.rkt, and held here: a request that is not
;;; one is refused with what its table says, and nothing is answered that is not a response.
;;;
;;; Discovery (FHIR's table "Representing Services in FHIR"):
;;;   Service.id           the plan's id            (PlanDefinition.url without its base)
;;;   Service.hook         a named event of its actions' triggers
;;;   Service.title, description   the plan's
;;;   Service.prefetch     a template for each resource type the plan's Libraries retrieve
;;;                        (their `dataRequirement`): `Type?patient={{context.patientId}}`, the
;;;                        Patient itself by id — where the hook's context has a patientId that
;;;                        may stand in a template (the hook's table says which fields may)
;;;
;;; A call (FHIR's "Processing CDS Hooks Requests": "The CDS Service responds by performing an
;;; $apply operation against the specified PlanDefinition, and transforming the resulting
;;; RequestGroup into a CDS Hooks response"):
;;;   subject, encounter, practitioner   the context's patientId, encounterId, userId
;;;   data          every resource the request brings — its prefetch, and the resources of its
;;;                 context (an order-sign's draft orders) — read BEFORE the data the service has
;;;   parameters    a parameter one of the plan's Libraries takes (`Library.parameter`, use `in`)
;;;                 whose type is a resource type is given the context's resources of that type
;;;                 (CDC's rules declare `ContextPrescriptions`, MedicationRequests: the orders
;;;                 being signed). No name is known here: the Library's own declaration says it.
;;;
;;; Cards (FHIR's element table, read from RequestGroup to response):
;;;   a card              each top-level action of the plan's RequestGroup
;;;   summary             its title
;;;   detail              its description
;;;   indicator           its priority: routine `info`, urgent `warning`, asap and stat `critical`
;;;   source              its documentation (the first with a label), else the plan's own related
;;;                       documentation, else the plan's title
;;;   selectionBehavior   its selectionBehavior, when it has suggestions
;;;   suggestions         its actions: label the title (else the description), uuid the id; each
;;;                       action below one, or the resource the suggestion itself proposes, an
;;;                       Action: the kind (create unless its type says update or remove), its
;;;                       description, the request it names
;;;   links               its other documentation that has a url
;;; FHIR's table has no row for links, and says of the indicator only "using the mapping specified
;;; here"; those two rows are this module's reading. A summary is REQUIRED: an action with no title
;;; shows its description's first line.
;;;
;;; A request about a patient who is neither in what it brings nor in what the service holds is
;;; refused (412), not answered "no card".
;;;
;;; Not done: the client's FHIR server (`fhirServer`, `fhirAuthorization`) is not called — the data
;;; is what the request brings and what the service holds; feedback; system actions; a prefetch
;;; template narrowed by codes.

(require racket/contract racket/list racket/string
         "../canonical.rkt" "../operation.rkt" "../data-source.rkt"
         (only-in "../sd/sd-index.rkt" resolve-sd-raw)
         (only-in "../kernel/extension-definition.rkt" extension-json)
         "../kernel/hook-definition.rkt"
         (only-in "hooks/spec.rkt" wire-objects hook-definitions)
         (only-in "cpg/extensions.rkt" ext:cqf-cqlType ext:cqf-isEmptyList)
         "cpg/codes.rkt"
         (only-in "triggers.rkt" named-events)
         (only-in "operations.rkt" $cpg-apply-plan))

(provide
 (struct-out exn:fail:hook)
 (contract-out
  ;; plan-hooks : PlanDefinition -> (listof string)   the named events its actions are triggered by
  [plan-hooks (-> hash? (listof string?))]
  ;; services : (listof PlanDefinition) [canonical -> resource | #f] -> (listof Service)
  [services (->* ((listof hash?)) ((-> string? any/c)) (listof hash?))]
  ;; discovery : the same -> the discovery document
  [discovery (->* ((listof hash?)) ((-> string? any/c)) hash?)]
  ;; service-plan : (listof PlanDefinition) id -> PlanDefinition | #f
  [service-plan (-> (listof hash?) string? (or/c hash? #f))]
  ;; hook-call : PlanDefinition request [canonical -> resource | #f] -> (values response applied)
  ;; the response, and the Bundle `$apply` answered (what the cards were made of, and what could
  ;; not be computed); raises exn:fail:hook for a request that is not one
  [hook-call (->* (hash? any/c) ((-> string? any/c)) (values hash? hash?))]
  ;; cards : PlanDefinition applied-Bundle -> (listof Card)
  [cards (-> hash? hash? (listof hash?))]
  ;; request-inputs : PlanDefinition request [resolve] -> (values subject encounter practitioner data parameters)
  [request-inputs (->* (hash? hash?) ((-> string? any/c))
                       (values string? (or/c string? #f) (or/c string? #f) (or/c hash? #f) (or/c hash? #f)))]))

;; A request that is refused: `status` the HTTP status the specification gives it (400 a request
;; that is not one, 412 data the service could not get), `problems` what is wrong
(struct exn:fail:hook exn:fail (status problems))
(define (refuse status problems)
  (raise (exn:fail:hook (string-join problems "; ") (current-continuation-marks) status problems)))

(define (strings v) (if (list? v) (filter string? v) '()))
(define (hashes v) (if (list? v) (filter hash? v) '()))

;; ---- discovery ----------------------------------------------------------------------------------------
;; plan-hooks : PlanDefinition -> (listof String)   its named events (reasoning/triggers reads them)
(define (plan-hooks plan) (named-events plan))

(define (hook-named name) (findf (lambda (h) (equal? (hook-definition-name h) name)) hook-definitions))

;; libraries : PlanDefinition resolve -> (listof Library)   the plan's, that are found
(define (libraries plan resolve)
  (for*/list ([url (in-list (strings (hash-ref plan 'library '())))]
              [l (in-value (resolve url))] #:when (hash? l))
    l))

;; token? : HookDefinition | #f field -> boolean   may the context field stand in a prefetch template
(define (token? hook field)
  (and hook (for/or ([f (in-list (hook-definition-context hook))])
              (and (equal? (context-field-name f) field) (context-field-prefetch-token? f)))))

;; prefetch-templates : PlanDefinition hook-name resolve -> (hash key -> template) | #f
(define (prefetch-templates plan hook resolve)
  (define types
    (remove-duplicates
     (for*/list ([l (in-list (libraries plan resolve))]
                 [d (in-list (hashes (hash-ref l 'dataRequirement '())))]
                 #:when (string? (hash-ref d 'type #f)))
       (hash-ref d 'type))))
  (and (token? (hook-named hook) "patientId")
       (pair? types)
       (for/hasheq ([type (in-list (sort types string<?))])
         (values (string->symbol (string-append (string-downcase (substring type 0 1)) (substring type 1)))
                 (if (equal? type "Patient")
                     "Patient/{{context.patientId}}"
                     (format "~a?patient={{context.patientId}}" type))))))

;; A (plan . hook) is a service; the id is the plan's, with the hook after it for a second hook
(define (service-pairs plans)
  (for*/list ([plan (in-list plans)] #:when (string? (hash-ref plan 'id #f))
              [(hook i) (in-indexed (plan-hooks plan))])
    (list (if (zero? i) (hash-ref plan 'id) (format "~a-~a" (hash-ref plan 'id) hook)) plan hook)))

(define (services plans [resolve (lambda (_) #f)])
  (for/list ([s (in-list (service-pairs plans))])
    (define plan (cadr s))
    (define prefetch (prefetch-templates plan (caddr s) resolve))
    (let* ([j (hasheq 'id (car s) 'hook (caddr s)
                      'description (or (text (hash-ref plan 'description #f)) (text (hash-ref plan 'title #f)) (car s)))]
           [j (if (text (hash-ref plan 'title #f)) (hash-set j 'title (hash-ref plan 'title)) j)]
           [j (if prefetch (hash-set j 'prefetch prefetch) j)])
      j)))

(define (discovery plans [resolve (lambda (_) #f)]) (hasheq 'services (services plans resolve)))

(define (service-plan plans id)
  (for/first ([s (in-list (service-pairs plans))] #:when (equal? (car s) id)) (cadr s)))

(define (text v) (and (string? v) (not (string=? (string-trim v) "")) v))

;; ---- a request as `$apply`'s inputs ------------------------------------------------------------------
;; resources-of : JSON -> (listof resource)   a resource, a Bundle's, a list's
(define (resources-of v)
  (cond [(and (hash? v) (equal? (hash-ref v 'resourceType #f) "Bundle"))
         (for/list ([e (in-list (hashes (hash-ref v 'entry '())))] #:when (hash? (hash-ref e 'resource #f)))
           (hash-ref e 'resource))]
        [(and (hash? v) (string? (hash-ref v 'resourceType #f))) (list v)]
        [(list? v) (append-map resources-of v)]
        [else '()]))

;; referenced : string type -> string   an id, or a reference, as a reference to that type
(define (referenced id type) (if (regexp-match? #rx"/" id) id (string-append type "/" id)))

;; resource-type? : string -> boolean
(define (resource-type? type)
  (define sd (resolve-sd-raw (core-definition-url type)))
  (and (hash? sd) (equal? (hash-ref sd 'kind #f) "resource")))

;; library-parameters : (listof Library) (listof resource) -> Parameters | #f   each `in`
;; parameter of a resource type, given the context's resources of the type: as a list, whatever
;; their number (the mapping of CQL values: a parameter repeated; one value marked a List; none,
;; the empty-list mark)
(define (library-parameters libs given)
  (define wanted
    (remove-duplicates
     (for*/list ([l (in-list libs)]
                 [p (in-list (hashes (hash-ref l 'parameter '())))]
                 #:when (and (equal? (hash-ref p 'use #f) (code:operation-parameter-use "in")) (string? (hash-ref p 'name #f))
                             (string? (hash-ref p 'type #f)) (resource-type? (hash-ref p 'type))))
       (cons (hash-ref p 'name) (hash-ref p 'type)))))
  (define entries
    (append*
     (for/list ([w (in-list wanted)])
       (define mine (filter (lambda (r) (equal? (hash-ref r 'resourceType #f) (cdr w))) given))
       (define list-type (extension-json ext:cqf-cqlType (format "List<FHIR.~a>" (cdr w))))
       (if (null? mine)
           (list (hasheq 'name (car w)
                         '_valueBoolean (hasheq 'extension (list (extension-json ext:cqf-isEmptyList #t)))))
           (for/list ([r (in-list mine)])
             (hasheq 'name (car w) 'extension (list list-type) 'resource r))))))
  (and (pair? entries) (hasheq 'resourceType "Parameters" 'parameter entries)))

(define (request-inputs plan request [resolve (lambda (_) #f)])
  (define context (let ([c (hash-ref request 'context #f)]) (if (hash? c) c (hasheq))))
  (define patient (hash-ref context 'patientId #f))
  (unless (string? patient) (refuse 400 (list "context.patientId is needed: the plan is applied to a patient")))
  (define of-context (append-map resources-of (hash-values context)))
  (define prefetch (let ([p (hash-ref request 'prefetch #f)]) (if (hash? p) p (hasheq))))
  (define given (append (append-map resources-of (hash-values prefetch)) of-context))
  (values (referenced patient "Patient")
          (let ([e (hash-ref context 'encounterId #f)]) (and (string? e) (referenced e "Encounter")))
          (let ([u (hash-ref context 'userId #f)]) (and (string? u) (regexp-match? #rx"/" u) u))
          (and (pair? given)
               (hasheq 'resourceType "Bundle" 'type (code:bundle-type "collection")
                       'entry (for/list ([r (in-list given)]) (hasheq 'resource r))))
          (library-parameters (libraries plan resolve) of-context)))

;; ---- the RequestGroup as cards ------------------------------------------------------------------------
(define (indicator priority)
  ;; a request's priority (FHIR's) as a card's indicator (CDS Hooks' own three words)
  (cond [(equal? priority (code:request-priority "urgent")) "warning"]
        [(member priority (list (code:request-priority "asap") (code:request-priority "stat"))) "critical"]
        [else "info"]))

;; documents : (listof RelatedArtifact) -> (listof (cons label url|#f))   those that are documentation
;; and can be shown
(define (documents artifacts)
  (for*/list ([a (in-list (hashes artifacts))]
              #:when (member (hash-ref a 'type #f) '("documentation" "justification" "citation"))
              [label (in-value (or (text (hash-ref a 'display #f)) (text (hash-ref a 'label #f)) (text (hash-ref a 'citation #f))))]
              #:when label)
    (cons label (text (hash-ref a 'url #f)))))

(define (first-line s) (let ([l (car (string-split s "\n"))]) (if (> (string-length l) 140) (substring l 0 140) l)))

;; action-kind : action -> string   the CDS Hooks Action type of a RequestGroup action that names a resource
(define (action-kind action)
  (define codes (for/list ([c (in-list (hashes (hash-ref (let ([t (hash-ref action 'type #f)]) (if (hash? t) t (hasheq))) 'coding '())))])
                  (hash-ref c 'code #f)))
  ;; FHIR's action types, as CDS Hooks' own three
  (cond [(member (code:action-type "update") codes) "update"]
        [(member (code:action-type "remove") codes) "delete"]
        [else "create"]))

;; cards : PlanDefinition Bundle -> (listof Card)
(define (cards plan applied)
  (define resources (resources-of applied))
  (define (named reference)
    (and (string? reference)
         (for/first ([r (in-list resources)]
                     #:when (equal? reference (format "~a/~a" (hash-ref r 'resourceType "") (hash-ref r 'id ""))))
           r)))
  (define url (hash-ref plan 'url #f))
  (define group
    (or (for/first ([r (in-list resources)]
                    #:when (and (equal? (hash-ref r 'resourceType #f) "RequestGroup")
                                (for/or ([c (in-list (strings (hash-ref r 'instantiatesCanonical '())))])
                                  (equal? (canonical-url c) url))))
          r)
        (findf (lambda (r) (equal? (hash-ref r 'resourceType #f) "RequestGroup")) resources)))
  (define plan-documents (documents (hash-ref plan 'relatedArtifact '())))
  ;; proposal : action -> Action | #f   the request an action names, as a thing to do
  (define (proposal action)
    (define r (named (hash-ref (let ([x (hash-ref action 'resource #f)]) (if (hash? x) x (hasheq))) 'reference #f)))
    (and r (not (equal? (hash-ref r 'resourceType #f) "RequestGroup"))
         (hasheq 'type (action-kind action)
                 'description (or (text (hash-ref action 'description #f)) (text (hash-ref action 'title #f))
                                  (format "~a a ~a" (action-kind action) (hash-ref r 'resourceType)))
                 'resource r)))
  (define (suggestion action)
    (define label (or (text (hash-ref action 'title #f)) (text (hash-ref action 'description #f))))
    (define proposals (filter values (cons (proposal action) (map proposal (hashes (hash-ref action 'action '()))))))
    (and label
         (let* ([s (hasheq 'label (first-line label))]
                [s (if (text (hash-ref action 'id #f)) (hash-set s 'uuid (hash-ref action 'id)) s)]
                [s (if (pair? proposals) (hash-set s 'actions proposals) s)])
           s)))
  (define (card action)
    (define own (documents (hash-ref action 'documentation '())))
    (define all (append own plan-documents))
    (define source
      (cond [(pair? all) (let ([s (hasheq 'label (car (car all)))]) (if (cdr (car all)) (hash-set s 'url (cdr (car all))) s))]
            [else (hasheq 'label (or (text (hash-ref plan 'title #f)) (text (hash-ref plan 'publisher #f))
                                     (text (hash-ref plan 'name #f)) "PlanDefinition"))]))
    (define links
      (for/list ([d (in-list (if (pair? all) (cdr all) '()))] #:when (cdr d))
        (hasheq 'label (car d) 'url (cdr d) 'type "absolute")))
    (define suggestions (filter values (map suggestion (hashes (hash-ref action 'action '())))))
    (define own-proposal (proposal action))
    (define summary (or (text (hash-ref action 'title #f)) (text (hash-ref action 'description #f)) (text (hash-ref plan 'title #f))))
    (and summary
         (let* ([c (hasheq 'summary (first-line summary) 'indicator (indicator (hash-ref action 'priority #f)) 'source source)]
                [c (if (text (hash-ref action 'description #f)) (hash-set c 'detail (hash-ref action 'description)) c)]
                [suggestions (if own-proposal
                                 (cons (hasheq 'label (first-line summary) 'actions (list own-proposal)) suggestions)
                                 suggestions)]
                [c (if (pair? suggestions)
                       (hash-set* c 'suggestions suggestions
                                  'selectionBehavior (if (equal? (hash-ref action 'selectionBehavior #f) (code:action-selection-behavior "at-most-one")) "at-most-one" "any"))
                       c)]
                [c (if (pair? links) (hash-set c 'links links) c)])
           c)))
  (if group (filter values (map card (hashes (hash-ref group 'action '())))) '()))

;; ---- a call --------------------------------------------------------------------------------------------
(define (hook-call plan request [resolve (lambda (_) #f)])
  (let ([problems (wire-problems wire-objects "HTTP Request" request "request")])
    (when (pair? problems) (refuse 400 problems)))
  (define hook (hash-ref request 'hook))
  (unless (member hook (plan-hooks plan))
    (refuse 400 (list (format "this service is called on ~a, not on `~a`"
                              (string-join (map (lambda (h) (format "`~a`" h)) (plan-hooks plan)) ", ") hook))))
  ;; a hook the specification publishes is held to its context's table; another is the caller's own
  (let ([definition (hook-named hook)])
    (when definition
      (let ([problems (context-problems definition (hash-ref request 'context #f))])
        (when (pair? problems) (refuse 400 problems)))))
  (define-values (subject encounter practitioner data parameters) (request-inputs plan request resolve))
  ;; the patient is in what the request brings or in what the service holds; else nothing can be
  ;; said of them, which is not "no card" (the specification's 412: the data could not be had)
  (let ([type+id (string-split subject "/")])
    (unless (or (for/or ([e (in-list (if data (hash-ref data 'entry '()) '()))])
                  (define r (hash-ref e 'resource))
                  (and (equal? (hash-ref r 'resourceType #f) (car type+id)) (equal? (hash-ref r 'id #f) (last type+id))))
                (with-handlers ([exn:fail? (lambda (_) #f)])
                  ((data-source-read (current-data-source)) (car type+id) (last type+id))))
      (refuse 412 (list (format "~a is neither in the request's prefetch nor in the data this service holds" subject)))))
  (define answered
    (with-handlers ([exn:fail:operation?
                     (lambda (e) (refuse (if (regexp-match? #rx"not in the data|no data" (exn-message e)) 412 400)
                                         (list (exn-message e))))])
      (keyword-apply $cpg-apply-plan
                     (map car (inputs-given encounter practitioner data parameters))
                     (map cdr (inputs-given encounter practitioner data parameters))
                     (list plan)
                     #:subject subject)))
  (define applied
    (cond [(and (hash? answered) (equal? (hash-ref answered 'resourceType #f) "Bundle")) answered]
          [(and (hash? answered) (equal? (hash-ref answered 'resourceType #f) "Parameters"))
           (or (for/first ([p (in-list (hashes (hash-ref answered 'parameter '())))] #:when (hash? (hash-ref p 'resource #f)))
                 (hash-ref p 'resource))
               (hasheq 'resourceType "Bundle" 'entry '()))]
          [else (hasheq 'resourceType "Bundle" 'entry '())]))
  (define response (hasheq 'cards (cards plan applied)))
  ;; nothing is answered that the specification's table does not call a response
  (let ([problems (wire-problems wire-objects "HTTP Response" response "response")])
    (when (pair? problems) (error 'hook-call "the response made is not one: ~a" (string-join problems "; "))))
  (values response applied))

;; inputs-given : -> (listof (cons keyword value))   the optional inputs that have a value, in keyword order
(define (inputs-given encounter practitioner data parameters)
  (sort (filter cdr (list (cons '#:encounter encounter) (cons '#:practitioner practitioner)
                          (cons '#:data data) (cons '#:parameters parameters)))
        keyword<? #:key car))

(module+ test
  (require rackunit
           (only-in "../sd/sd-index.rkt" current-sd-packages)
           (only-in "../spec-package.rkt" spec-package-path))
  ;; which elements a plan's action and a group's share is read from FHIR's definitions
  (current-sd-packages (list (spec-package-path "hl7.fhir.r4.core.tgz")))
  (define plan
    (hasheq 'resourceType "PlanDefinition" 'id "greet" 'url "http://example.org/PlanDefinition/greet" 'title "Greeting"
            'description "Says hello when a record is opened"
            'relatedArtifact (list (hasheq 'type "documentation" 'display "The guideline" 'url "http://example.org/guideline")
                                   (hasheq 'type "citation" 'display "A paper" 'url "http://example.org/paper"))
            'action (list (hasheq 'title "Say hello" 'description "The patient is here" 'priority "urgent"
                                  'trigger (list (hasheq 'type "named-event" 'name "patient-view"))
                                  'action (list (hasheq 'description "Greet them"))))))
  (define request
    (hasheq 'hook "patient-view" 'hookInstance "d1577c69-dfbe-44ad-ba6d-3e05e953b2ea"
            'context (hasheq 'userId "Practitioner/dr" 'patientId "ann")
            'prefetch (hasheq 'patient (hasheq 'resourceType "Patient" 'id "ann"))))

  (test-case "discovery: a plan with a named event is a service"
    (check-equal? (plan-hooks plan) '("patient-view"))
    (check-equal? (discovery (list plan (hasheq 'resourceType "PlanDefinition" 'id "none")))
                  (hasheq 'services (list (hasheq 'id "greet" 'hook "patient-view" 'title "Greeting"
                                                  'description "Says hello when a record is opened"))))
    (check-equal? (wire-problems wire-objects "Response" (car (services (list plan))) "service") '())
    (check-equal? (service-plan (list plan) "greet") plan)
    (check-false (service-plan (list plan) "other"))
    ;; prefetch templates from what the plan's Libraries retrieve
    (define library (hasheq 'resourceType "Library" 'dataRequirement (list (hasheq 'type "Observation") (hasheq 'type "Patient"))))
    (check-equal? (hash-ref (car (services (list (hash-set plan 'library (list "http://example.org/Library/l")))
                                           (lambda (url) (and (equal? url "http://example.org/Library/l") library))))
                            'prefetch)
                  (hasheq 'observation "Observation?patient={{context.patientId}}" 'patient "Patient/{{context.patientId}}")))

  (test-case "a request as $apply's inputs"
    (define library (hasheq 'resourceType "Library"
                            'parameter (list (hasheq 'name "Orders" 'use "in" 'type "MedicationRequest" 'max "*")
                                             (hasheq 'name "Period" 'use "in" 'type "Period")
                                             (hasheq 'name "Out" 'use "out" 'type "MedicationRequest"))))
    (define with-library (hash-set plan 'library (list "L")))
    (define order (hasheq 'resourceType "MedicationRequest" 'id "o1"))
    (define-values (subject encounter practitioner data parameters)
      (request-inputs with-library
                      (hasheq 'context (hasheq 'patientId "Patient/ann" 'encounterId "e1" 'userId "Practitioner/dr"
                                               'draftOrders (hasheq 'resourceType "Bundle" 'entry (list (hasheq 'resource order))))
                              'prefetch (hasheq 'p (hasheq 'resourceType "Patient" 'id "ann") 'nothing 'null))
                      (lambda (_) library)))
    (check-equal? (list subject encounter practitioner) '("Patient/ann" "Encounter/e1" "Practitioner/dr"))
    (check-equal? (map (lambda (e) (hash-ref (hash-ref e 'resource) 'resourceType)) (hash-ref data 'entry)) '("Patient" "MedicationRequest"))
    (check-equal? (hash-ref parameters 'parameter)
                  (list (hasheq 'name "Orders" 'resource order
                                'extension (list (hasheq 'url "http://hl7.org/fhir/StructureDefinition/cqf-cqlType"
                                                         'valueString "List<FHIR.MedicationRequest>")))))
    ;; no order: the parameter is a list of none, not nothing
    (define-values (_s _e _p _d none)
      (request-inputs with-library (hasheq 'context (hasheq 'patientId "ann")) (lambda (_) library)))
    (check-equal? (hash-ref none 'parameter)
                  (list (hasheq 'name "Orders"
                                '_valueBoolean (hasheq 'extension (list (hasheq 'url "http://hl7.org/fhir/StructureDefinition/cqf-isEmptyList"
                                                                              'valueBoolean #t)))))))

  (test-case "a call: the plan applied, its group as cards"
    (define-values (response applied)
      (parameterize ([current-data-source (resources->data-source (list (hasheq 'resourceType "Patient" 'id "ann")))])
        (hook-call plan request)))
    (check-equal? response
                  (hasheq 'cards
                          (list (hasheq 'summary "Say hello" 'detail "The patient is here" 'indicator "warning"
                                        'source (hasheq 'label "The guideline" 'url "http://example.org/guideline")
                                        'links (list (hasheq 'label "A paper" 'url "http://example.org/paper" 'type "absolute"))
                                        'suggestions (list (hasheq 'label "Greet them"))
                                        'selectionBehavior "any"))))
    (check-equal? (hash-ref applied 'resourceType) "Bundle"))

  (test-case "a request that is not one is refused, with what its table says"
    (define (refusal thunk) (with-handlers ([exn:fail:hook? (lambda (e) (cons (exn:fail:hook-status e) (exn:fail:hook-problems e)))]) (thunk)))
    (check-equal? (refusal (lambda () (hook-call plan (hasheq 'hook "patient-view"))))
                  '(400 "request.hookInstance is REQUIRED and is not there" "request.context is REQUIRED and is not there"))
    (check-equal? (refusal (lambda () (hook-call plan (hash-set request 'hook "order-sign"))))
                  '(400 "this service is called on `patient-view`, not on `order-sign`"))
    (check-equal? (refusal (lambda () (hook-call plan (hash-set request 'context (hasheq 'patientId "ann")))))
                  '(400 "context.userId is REQUIRED by the hook `patient-view` and is not there"))
    ;; a patient nobody has: not "no card"
    (check-equal? (refusal (lambda () (hook-call plan (hash-remove request 'prefetch))))
                  '(412 "Patient/ann is neither in the request's prefetch nor in the data this service holds")))

  (test-case "a card of a request: a suggestion to create it"
    (define applied
      (hasheq 'resourceType "Bundle"
              'entry (list (hasheq 'resource (hasheq 'resourceType "RequestGroup" 'id "g"
                                                     'instantiatesCanonical (list "http://example.org/PlanDefinition/greet|1")
                                                     'action (list (hasheq 'title "Order a test" 'priority "stat"
                                                                           'resource (hasheq 'reference "ServiceRequest/s"))
                                                                   (hasheq 'description "No title\nsecond line"))))
                           (hasheq 'resource (hasheq 'resourceType "ServiceRequest" 'id "s")))))
    (define made (cards plan applied))
    (check-equal? (map (lambda (c) (hash-ref c 'summary)) made) '("Order a test" "No title"))
    (check-equal? (hash-ref (car made) 'indicator) "critical")
    (check-equal? (hash-ref (car made) 'suggestions)
                  (list (hasheq 'label "Order a test"
                                'actions (list (hasheq 'type "create" 'description "Order a test"
                                                       'resource (hasheq 'resourceType "ServiceRequest" 'id "s"))))))
    (check-equal? (wire-problems wire-objects "HTTP Response" (hasheq 'cards made) "response") '())))
