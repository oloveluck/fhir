#lang racket/base

;;; apply.rkt — a definition applied to a subject: `ActivityDefinition/$apply` and
;;; `PlanDefinition/$apply` as FHIR R4 describes them ("Applying an ActivityDefinition", "Applying a
;;; PlanDefinition") and as Clinical Practice Guidelines' operations return them.
;;;
;;; FHIR says of both that it "is not prescriptive about exactly how" a definition is applied, and
;;; then gives steps. They are followed in their order:
;;;
;;;   an activity  1 a resource of the type `kind` names, about the subject
;;;                2 its status `draft`
;;;                3 the definition's structural elements put on it (code, intent, priority,
;;;                  doNotPerform, timing, product, quantity, dosage, body site, location)
;;;                4 `transform`: the StructureMap makes the resource
;;;                5 each `dynamicValue`, in order: its expression's value at its path
;;;   a plan       a RequestGroup about the subject, an action for each APPLICABLE action of the
;;;                plan (its applicability conditions asked), with the elements the two kinds of
;;;                action share, its start and stop conditions, and what its definition makes: an
;;;                activity applied (its intent `option`: it is the group's to decide), a plan
;;;                applied, or the definition itself referenced; then the action's own dynamic
;;;                values, after the activity's
;;;
;;; Nothing here names an element of a request type by hand. WHICH element of a type is its
;;; subject, its encounter, its occurrence or what it instantiates is read from the type's own
;;; definition — the `workflow` mapping every request resource states to FHIR's Request pattern
;;; (`Task.for` is `Request.subject`, `MedicationRequest.medication[x]` is `Request.code`) — and
;;; which elements a plan's action and a RequestGroup's action share is read off the two
;;; definitions. Values are written by definition paths (fhir/sd/element-step); every expression is
;;; asked through the Expression seam (fhir/expression), read in the definition's Libraries.
;;;
;;; An Applied is (applied group goals requests findings)
;;;   group    : RequestGroup (JSON) | #f   its actions' `resource` a LocalRef
;;;   goals    : (listof (cons group-id Goal))   each plan's goal definitions as Goals, with the id
;;;              of the group made from that plan
;;;   requests : (listof resource)   each with an `id` unique among them: what the actions made,
;;;              nested plans' groups among them, in the order made
;;;   findings : (listof Finding)
;;; A LocalRef is a reference `#<id>` to one of `requests`; `care-plan` and `bundle` write it as
;;; each shape does.
;;; A Finding (questionnaire/assemble's) is an error or a warning. A dynamic value or a condition
;;; that cannot be computed is said and the rest goes on.
;;;
;;; Decided where FHIR is silent or cannot be followed as written, each with a case in this
;;; module's tests:
;;;   - R4's text sets an applied activity's STATUS to `option`, which no status is; R5 corrected it
;;;     to the INTENT, and CPG says intent. The intent is set.
;;;   - a plan's result is `draft` and a `proposal`, as an activity's is draft: nothing has been
;;;     decided by applying a definition.
;;;   - an applicability condition that cannot be asked does not hold: its action is left out, and
;;;     the reason is a finding.
;;;   - a nested plan is its RequestGroup, referenced by the action (a contained resource holds
;;;     none of its own, so a nested CarePlan could not hold its requests).
;;;   - a definition that is neither an activity nor a plan (a Questionnaire, an operation) is
;;;     referenced by its canonical, as FHIR says of a Questionnaire.
;;;
;;; Not done, named: `participant` resolved from the user in context; goals; an action's
;;; `transform`; selection and grouping behaviours are carried, not acted on (FHIR: "may require
;;; input from a user"); timing given as an offset from a related action is carried, not computed.

(require racket/contract racket/list racket/string
         "../canonical.rkt" "../expression.rkt" "../context.rkt"
         "../sd/element-step.rkt"
         (only-in "../sd/element-index.rkt" type-index child-elements)
         (only-in "../sd/sd-index.rkt" resolve-sd-raw context-memo)
         (only-in "../kernel/extension-definition.rkt" extension-json)
         (only-in "cpg/extensions.rkt" ext:resource-pertainsToGoal ext:request-doNotPerform)
         "cpg/codes.rkt"
         (only-in "../questionnaire/assemble.rkt" finding finding? finding-severity finding-code finding-text))

(provide
 (struct-out setting)
 (struct-out applied)
 (contract-out
  ;; apply-activity : ActivityDefinition Setting -> (values resource | #f, (listof Finding))
  [apply-activity (-> hash? setting? (values (or/c hash? #f) (listof finding?)))]
  ;; apply-plan : PlanDefinition Setting -> Applied
  [apply-plan (-> hash? setting? applied?)]
  ;; care-plan : PlanDefinition Setting Applied -> CarePlan   R4's shape: the group and the requests
  ;; contained, the group the plan's one activity
  [care-plan (-> hash? setting? applied? hash?)]
  ;; bundle : Applied -> Bundle   CPG's shape: the group and each request an entry
  [bundle (-> applied? hash?)]
  ;; request-element : type-name (listof pattern-element) -> element-name | #f
  [request-element (-> string? (listof string?) (or/c string? #f))]
  ;; shared-action-elements : -> (listof string)   base names; a choice without its `[x]`
  [shared-action-elements (-> (listof string?))]))

;; A Setting is (setting subject encounter practitioner organization context resolve transform)
;;   subject      : String              "Patient/123"
;;   encounter, practitioner, organization : String | #f   references, when in context
;;   context      : Context             the evaluation's (fhir/context): its subject, parameters,
;;                                      data and content; its memo is shared by every expression
;;                                      of one apply
;;   resolve      : canonical -> resource | #f     an ActivityDefinition, a PlanDefinition, anything
;;                                                 an action's definition names
;;   transform    : (definition canonical -> resource)   a StructureMap run over a definition
(struct setting (subject encounter practitioner organization context resolve transform))
(struct applied (group goals requests findings) #:transparent)

(define absent (string->uninterned-symbol "absent"))
(define (listed j key) (let ([v (hash-ref j key '())]) (if (list? v) v '())))
(define (reference text) (hasheq 'reference text))

;; ---- what the definitions say ---------------------------------------------------------------------------
;; snapshot-elements : type-name -> (listof ElementDefinition)
(define (snapshot-elements type)
  (define sd (resolve-sd-raw (core-definition-url type)))
  (if sd (listed (hash-ref sd 'snapshot (hasheq)) 'element) '()))

;; request-element : the element of a type that is one of the Request pattern's (the first of the
;; names given that the type's `workflow` mapping states for a direct child), by its name with
;; no `[x]`; remembered for the package context
(define request-elements (context-memo (lambda () (make-hash))))
(define (request-element type patterns)
  (hash-ref! (request-elements) (cons type patterns)
             (lambda ()
               (define mapped                                 ; pattern element -> the type's element
                 (for*/list ([e (in-list (snapshot-elements type))]
                             #:when (= (length (string-split (hash-ref e 'path "") ".")) 2)
                             [m (in-list (listed e 'mapping))]
                             #:when (equal? (hash-ref m 'identity #f) "workflow")
                             [part (in-list (string-split (hash-ref m 'map "") ","))])
                   (cons (car (string-split (string-trim part) " "))
                         (regexp-replace #rx"\\[x\\]$" (cadr (string-split (hash-ref e 'path) ".")) ""))))
               (for/first ([p (in-list patterns)] #:when (assoc p mapped)) (cdr (assoc p mapped))))))

;; child : type-name element-name -> ElementDefinition | #f   a direct child, a choice by its base name
(define (child type name)
  (define index (type-index type))
  (and index
       (for/first ([e (in-list (child-elements index type))]
                   #:when (member (last (string-split (hash-ref e 'path "") ".")) (list name (string-append name "[x]"))))
         e)))
(define (types-of e) (for/list ([t (in-list (listed e 'type))]) (hash-ref t 'code "")))

;; shared-action-elements : the elements a plan's action and a RequestGroup's action both have,
;; under one name with the same types (title, description, code, timing[x], relatedAction, the
;; behaviours …): what is carried from one to the other. Not `condition` (applicability is asked,
;; not carried), `action` (each is applied) or `id`.
(define shared (context-memo (lambda () (box #f))))
(define (shared-action-elements)
  (define b (shared))
  (or (unbox b)
      (let ()
        (define (children type)
          (define index (type-index type))
          (if index
              (for/hash ([e (in-list (child-elements index (string-append type ".action")))])
                (values (regexp-replace #rx"\\[x\\]$" (last (string-split (hash-ref e 'path "") ".")) "") (sort (types-of e) string<?)))
              (hash)))
        (define plan (children "PlanDefinition"))
        (define group (children "RequestGroup"))
        (define names
          (sort (for/list ([(name types) (in-hash plan)]
                           #:when (equal? (hash-ref group name #f) types)
                           #:unless (member name '("condition" "action" "id")))
                  name)
                string<?))
        (set-box! b names)
        names)))

;; ---- a run ---------------------------------------------------------------------------------------------
;; A Run is the findings made so far, the requests made and the ids taken (mutable: one apply)
(struct run ([findings #:mutable] [requests #:mutable] [ids #:mutable] [applying #:mutable] [goals #:mutable]))
(define (note! r severity code fmt . args)
  (set-run-findings! r (cons (finding severity code (apply format fmt args)) (run-findings r))))
;; new-id! : Run base -> String   the base, or the base with a number when it is taken
(define (new-id! r base)
  (define id (let loop ([n 1])
               (define candidate (if (= n 1) base (format "~a-~a" base n)))
               (if (member candidate (run-ids r)) (loop (add1 n)) candidate)))
  (set-run-ids! r (cons id (run-ids r)))
  id)
(define (keep! r resource) (set-run-requests! r (cons resource (run-requests r))))

;; ---- expressions -----------------------------------------------------------------------------------------
;; libraries-of : definition … -> (listof canonical)   the Libraries an expression of a definition is
;; read in: its own, then those of the definition that applies it
(define (libraries-of . definitions)
  (remove-duplicates (append* (for/list ([d (in-list definitions)]) (filter string? (listed d 'library))))))

;; variables-of : Setting -> (hash name -> value)   the operation's parameters, as `%name`
(define (variables-of s)
  (for/hash ([name (in-list '("subject" "encounter" "practitioner" "organization"))]
             [value (in-list (list (setting-subject s) (setting-encounter s) (setting-practitioner s) (setting-organization s)))]
             #:when value)
    (values name (reference value))))

;; asked : Run Setting Expression (listof canonical) what -> Prepared | #f
(define (asked r s expression libraries what)
  (with-handlers ([exn:fail? (lambda (e) (note! r 'warning "exception" "~a: ~a" what (exn-message e)) #f)])
    (prepare-expression expression (scope libraries #f) (setting-context s))))

;; values-of : Run Setting Expression libraries what -> (listof JSON) | #f   #f when it cannot be asked
(define (values-of r s expression libraries what)
  (define p (asked r s expression libraries what))
  (and p
       (with-handlers ([exn:fail? (lambda (e) (note! r 'warning "exception" "~a: ~a" what (exn-message e)) #f)])
         (expression-json p (setting-context s)))))

;; holds? : Run Setting Expression libraries what -> Boolean   a condition; one that cannot be asked
;; does not hold
(define (holds? r s expression libraries what)
  (define p (asked r s expression libraries what))
  (and p
       (with-handlers ([exn:fail? (lambda (e) (note! r 'warning "exception" "~a: ~a" what (exn-message e)) #f)])
         (expression-true? p (setting-context s)))))

;; ---- values at paths -------------------------------------------------------------------------------------
;; as-element : JSON type-name|#f -> JSON   a value as an element of a type takes it: a resource, or a
;; text, where a Reference goes is a reference to it; a Coding where a CodeableConcept goes is one
;; of that coding; a Coding where a code goes is its code
(define (as-element v type)
  (cond [(and (equal? type "Reference") (hash? v) (hash-ref v 'resourceType #f))
         (reference (format "~a/~a" (hash-ref v 'resourceType) (hash-ref v 'id "")))]
        [(and (equal? type "Reference") (string? v)) (reference v)]
        [(and (equal? type "CodeableConcept") (hash? v) (hash-ref v 'code #f) (not (hash-ref v 'coding #f)))
         (hasheq 'coding (list v))]
        ;; a coded value where a code (or a text) goes is its code: CQL's Code for a `priority`
        [(and (member type '("code" "string" "id")) (hash? v) (string? (hash-ref v 'code #f))) (hash-ref v 'code)]
        [else v]))

;; put : Run resource path values what [#:optional?] -> resource   the values at the path; a path
;; the type lacks is passed over for an optional carry and said otherwise
(define (put r resource path values what #:optional? [optional? #f])
  (cond
    [(null? values) resource]
    [else
     (define-values (made problem) (write-at resource (hash-ref resource 'resourceType "") path values #:convert as-element))
     (cond [(not problem) made]
           [(and optional? (regexp-match? #rx"has no element" problem)) resource]
           [else (note! r 'warning "invalid" "~a: ~a" what problem) resource])]))

;; dynamic : Run Setting resource (listof dynamicValue) libraries what -> resource   each value at its
;; path, in order; `%action.…` / `action.…` paths are the plan's (they are not the resource's)
(define (dynamic r s resource values libraries what)
  (for/fold ([resource resource]) ([d (in-list values)] #:unless (action-path? (hash-ref d 'path "")))
    (define path (hash-ref d 'path ""))
    (define vs (values-of r s (hash-ref d 'expression (hasheq)) libraries (format "~a: the value of `~a`" what path)))
    (if vs (put r resource path vs (format "~a: `~a`" what path)) resource)))
(define (action-path? path) (regexp-match? #rx"^%?action[.]" path))

;; ---- an activity -----------------------------------------------------------------------------------------
;; applied-activity : Run ActivityDefinition Setting (listof canonical) -> resource | #f
(define (applied-activity r definition s outer-libraries)
  (define kind (hash-ref definition 'kind #f))
  (define what (format "ActivityDefinition ~a" (or (hash-ref definition 'id #f) (hash-ref definition 'url "?"))))
  (cond
    [(not (string? kind)) (note! r 'error "invalid" "~a: it names no `kind` of resource to make" what) #f]
    [(not (type-index kind)) (note! r 'error "not-found" "~a: the definition of ~a is not at hand" what kind) #f]
    [else
     (define (pattern . names) (request-element kind names))
     ;; the pattern's element, else the type's element of the same name (R4's MedicationRequest
     ;; has a doNotPerform its mapping to the pattern leaves out)
     (define (pattern/named name) (or (pattern (string-append "Request." name)) (and (child kind name) name)))
     ;; unplaced : an element the definition states that a request of this type has no place for
     ;; is said, never dropped in silence
     (define (unplaced resource name)
       (note! r 'warning "not-supported" "~a: `~a` has no place on a ~a: not carried" what name kind)
       resource)
     (define (carry resource key path #:say? [say? #f])
       (define v (hash-ref definition key absent))
       (cond [(eq? v absent) resource]
             [path (put r resource path (if (list? v) v (list v)) what #:optional? #t)]
             [say? (unplaced resource key)]
             [else resource]))
     (define url (hash-ref definition 'url #f))
     (define canonical (and url (if (hash-ref definition 'version #f) (format "~a|~a" url (hash-ref definition 'version)) url)))
     ;; a choice of the definition's (timing[x], product[x]): its value, by whichever member is there
     (define (choice base)
       (for/first ([(k v) (in-hash definition)]
                   #:when (regexp-match? (regexp (format "^~a[A-Z]" base)) (symbol->string k)))
         (cons (substring (symbol->string k) (string-length base)) v)))
     (define timing (choice "timing"))
     (define product (choice "product"))
     (define dosage-element
       (let ([index (type-index kind)])
         (for/first ([e (in-list (child-elements index kind))] #:when (equal? (types-of e) '("Dosage")))
           (last (string-split (hash-ref e 'path) ".")))))
     (define (step resource f) (f resource))
     (define made
       (for/fold ([resource (hasheq 'resourceType kind)])
                 ([f (in-list
                      (list
                       ;; 1 and 2: of its type, about the subject, a draft
                       (lambda (x) (if (hash-ref definition 'profile #f) (hash-set x 'meta (hasheq 'profile (list (hash-ref definition 'profile)))) x))
                       (lambda (x) (if (pattern/named "status") (put r x (pattern/named "status") (list (code:request-status "draft")) what #:optional? #t) x))
                       (lambda (x) (let ([e (pattern "Request.instantiatesCanonical" "Request.instantiates")])
                                     (if (and e canonical) (put r x e (list canonical) what #:optional? #t) x)))
                       (lambda (x) (let ([e (pattern "Request.subject")])
                                     (if e (put r x e (list (reference (setting-subject s))) what #:optional? #t) x)))
                       (lambda (x) (let ([e (pattern "Request.encounter" "Request.context")])
                                     (if (and e (setting-encounter s)) (put r x e (list (reference (setting-encounter s))) what #:optional? #t) x)))
                       ;; 3: the structural elements
                       (lambda (x) (carry x 'intent (pattern/named "intent")))
                       (lambda (x) (carry x 'priority (pattern/named "priority") #:say? #t))
                       ;; a prohibition is never dropped: where the type has no element for it
                       ;; (R4's Task), FHIR's modifier extension says it
                       (lambda (x)
                         (cond [(pattern/named "doNotPerform") => (lambda (path) (carry x 'doNotPerform path))]
                               [(eq? (hash-ref definition 'doNotPerform #f) #t)
                                (hash-set x 'modifierExtension
                                          (append (listed x 'modifierExtension)
                                                  (list (extension-json ext:request-doNotPerform #t))))]
                               [else x]))
                       (lambda (x) (carry x 'code "code"))
                       (lambda (x) (carry x 'description "description"))
                       ;; a product is what a request of a product is ABOUT (a MedicationRequest's
                       ;; medication: the pattern's code, under another name); a request whose code
                       ;; is `code` has no place for one
                       (lambda (x) (cond [(not product) x]
                                         [(and (pattern "Request.code") (not (equal? (pattern "Request.code") "code")))
                                          (put r x (pattern "Request.code") (list (cdr product)) what #:optional? #t)]
                                         [else (unplaced x 'product)]))
                       (lambda (x) (carry x 'dosage dosage-element #:say? #t))
                       (lambda (x) (cond [(not timing) x]
                                         [(pattern "Request.occurrence[x]")
                                          => (lambda (e) (put r x (string-append e (car timing)) (list (cdr timing)) what #:optional? #t))]
                                         [else (unplaced x 'timing)]))
                       (lambda (x) (carry x 'quantity (and (child kind "quantity") "quantity") #:say? #t))
                       (lambda (x) (carry x 'bodySite (and (child kind "bodySite") "bodySite") #:say? #t))
                       (lambda (x) (carry x 'location (cond [(child kind "location") "location"]
                                                            [(child kind "locationReference") "locationReference"]
                                                            [else #f])
                                          #:say? #t))))])
         (step resource f)))
     ;; 4: the transform makes the resource
     (define transformed
       (let ([map-url (hash-ref definition 'transform #f)])
         (if (string? map-url)
             (with-handlers ([exn:fail? (lambda (e) (note! r 'warning "exception" "~a: its transform ~a: ~a" what map-url (exn-message e)) made)])
               ((setting-transform s) definition map-url))
             made)))
     ;; 5: the dynamic values, in order
     (dynamic r s transformed (listed definition 'dynamicValue) (remove-duplicates (append (libraries-of definition) outer-libraries)) what)]))

(define (apply-activity definition s)
  (define r (run '() '() '() '() '()))
  (define made (applied-activity r definition s '()))
  (values (and made (not (ormap (lambda (f) (eq? (finding-severity f) 'error)) (run-findings r))) made)
          (remove-duplicates (reverse (run-findings r)))))

;; ---- a plan ------------------------------------------------------------------------------------------------
(define (canonical-of definition)
  (define url (hash-ref definition 'url #f))
  (and url (if (hash-ref definition 'version #f) (format "~a|~a" url (hash-ref definition 'version)) url)))

;; applied-goal : Run PlanDefinition.goal Setting what -> Goal   FHIR: "Create goal elements in the
;; CarePlan based on the goal definitions in the plan". What the two say alike is carried (category,
;; description, priority, each target's measure and detail); `start` and a target's `due` are choices
;; of a Goal, taken as the member the definition's type names; a goal that is planned, not yet
;; accepted, is `proposed`. A definition's `addresses` is a concept where a Goal's is a reference:
;; not carried, and said.
(define (applied-goal r g s what)
  (when (pair? (listed g 'addresses))
    (note! r 'warning "not-supported" "~a: `addresses` is a concept in the definition and a reference in a Goal: not carried" what))
  (define (carried from to keys)
    (for/fold ([out to]) ([k (in-list keys)] #:when (hash-has-key? from (car k)))
      (hash-set out (cdr k) (hash-ref from (car k)))))
  (define targets
    (for/list ([t (in-list (listed g 'target))])
      (carried t (hasheq) '((measure . measure) (detailQuantity . detailQuantity) (detailRange . detailRange)
                            (detailCodeableConcept . detailCodeableConcept) (due . dueDuration)))))
  (define goal
    (carried g (hasheq 'resourceType "Goal" 'id (new-id! r "goal") 'lifecycleStatus (code:goal-status "proposed")
                       'subject (reference (setting-subject s)))
             '((category . category) (description . description) (priority . priority) (start . startCodeableConcept))))
  (if (pair? targets) (hash-set goal 'target targets) goal))

;; applied-plan : Run PlanDefinition Setting -> RequestGroup   kept among the run's requests by its caller
(define (applied-plan r plan s)
  (define id (new-id! r (or (hash-ref plan 'id #f) "plan")))
  (define what (format "PlanDefinition ~a" (or (hash-ref plan 'id #f) (hash-ref plan 'url "?"))))
  (for ([g (in-list (listed plan 'goal))] [n (in-naturals 1)])
    (set-run-goals! r (cons (cons id (applied-goal r g s (format "~a, goal ~a" what n))) (run-goals r))))
  (set-run-applying! r (cons (hash-ref plan 'url id) (run-applying r)))
  (define actions (applied-actions r plan s (listed plan 'action) what))
  (set-run-applying! r (cdr (run-applying r)))
  (define group
    (for/fold ([g (hasheq 'resourceType "RequestGroup" 'id id 'status (code:request-status "draft") 'intent (code:request-intent "proposal")
                          'subject (reference (setting-subject s)))])
              ([kv (in-list (list (cons 'instantiatesCanonical (and (canonical-of plan) (list (canonical-of plan))))
                                  (cons 'encounter (and (setting-encounter s) (reference (setting-encounter s))))
                                  (cons 'author (and (setting-practitioner s) (reference (setting-practitioner s))))
                                  (cons 'action (and (pair? actions) actions))))]
               #:when (cdr kv))
      (hash-set g (car kv) (cdr kv))))
  group)

;; applied-actions : Run PlanDefinition Setting (listof action) what -> (listof RequestGroup.action)
(define (applied-actions r plan s actions what)
  (define libraries (libraries-of plan))
  (filter values
          (for/list ([a (in-list actions)] [n (in-naturals 1)])
            (define label (format "~a, action ~a" what (or (hash-ref a 'id #f) (hash-ref a 'title #f) n)))
            (define applicable?
              (for/and ([c (in-list (listed a 'condition))] #:when (equal? (hash-ref c 'kind #f) (code:action-condition-kind "applicability")))
                (holds? r s (hash-ref c 'expression (hasheq)) libraries (format "~a: its applicability" label))))
            (and applicable? (applied-action r plan s a libraries label)))))

;; applied-action : … action -> RequestGroup.action
(define (applied-action r plan s a libraries label)
  (define names (shared-action-elements))
  ;; the elements the two kinds of action share, and its id
  (define carried
    (for/hasheq ([(k v) (in-hash a)]
                 #:when (let ([name (symbol->string k)])
                          (or (eq? k 'id)
                              (member name names)
                              (for/or ([base (in-list names)])   ; a choice member: timingDateTime
                                (and (> (string-length name) (string-length base))
                                     (string-prefix? name base)
                                     (char-upper-case? (string-ref name (string-length base)))
                                     (not (member name names)))))))
      (values k v)))
  ;; start and stop conditions go forward
  (define conditions (filter (lambda (c) (not (equal? (hash-ref c 'kind #f) (code:action-condition-kind "applicability")))) (listed a 'condition)))
  (define with-conditions (if (pair? conditions) (hash-set carried 'condition conditions) carried))
  ;; what its definition makes
  (define definition-url (hash-ref a 'definitionCanonical #f))
  (define with-resource
    (cond
      [(not (string? definition-url)) with-conditions]
      [else
       (define definition ((setting-resolve s) definition-url))
       (define type (and definition (hash-ref definition 'resourceType #f)))
       (cond
         [(equal? type "ActivityDefinition")
          (define made (applied-activity r definition s libraries))
          (cond
            [(not made) with-conditions]
            [else
             (define intent (request-element (hash-ref made 'resourceType) '("Request.intent")))
             (define as-option (if intent (put r made intent (list (code:request-intent "option")) label #:optional? #t) made))
             (define overridden (dynamic r s as-option (listed a 'dynamicValue) libraries label))
             (define id (let ([given (hash-ref overridden 'id #f)])
                          (new-id! r (if (string? given) given (or (hash-ref definition 'id #f) "request")))))
             (keep! r (hash-set overridden 'id id))
             (hash-set with-conditions 'resource (reference (string-append "#" id)))])]
         [(equal? type "PlanDefinition")
          (cond
            [(member (hash-ref definition 'url definition-url) (run-applying r))
             (note! r 'error "invalid" "~a: the plan ~a applies itself" label definition-url)
             with-conditions]
            [else
             (define nested (applied-plan r definition s))
             (keep! r nested)
             (hash-set with-conditions 'resource (reference (string-append "#" (hash-ref nested 'id))))])]
         [else
          (unless definition
            (note! r 'warning "not-found" "~a: its definition ~a is not at hand; it is referenced, not applied" label definition-url))
          (hash-set with-conditions 'resource (reference definition-url))])]))
  ;; the action's own dynamic values (`action.description`)
  (define with-values
    (for/fold ([out with-resource]) ([d (in-list (listed a 'dynamicValue))] #:when (action-path? (hash-ref d 'path "")))
      (define path (regexp-replace #rx"^%" (hash-ref d 'path "") ""))
      (define vs (values-of r s (hash-ref d 'expression (hasheq)) libraries (format "~a: the value of `~a`" label path)))
      (cond
        [(not vs) out]
        [else
         (define-values (made problem) (write-at (hasheq 'resourceType "RequestGroup" 'action (list out)) "RequestGroup" path vs #:convert as-element))
         (cond [problem (note! r 'warning "invalid" "~a: `~a`: ~a" label path problem) out]
               [else (car (hash-ref made 'action))])])))
  ;; its own actions, each applied
  (define below (applied-actions r plan s (listed a 'action) label))
  (if (pair? below) (hash-set with-values 'action below) with-values))

(define (apply-plan plan s)
  (define r (run '() '() '() '() '()))
  (define group (applied-plan r plan s))
  (applied (and (not (ormap (lambda (f) (eq? (finding-severity f) 'error)) (run-findings r))) group)
           (reverse (run-goals r))
           (reverse (run-requests r))
           (remove-duplicates (reverse (run-findings r)))))

;; ---- the two shapes of a plan's result --------------------------------------------------------------------
;; retarget : JSON (id -> reference-text) -> JSON   every LocalRef written as the shape writes it
(define (retarget j to)
  (cond [(hash? j)
         (for/hasheq ([(k v) (in-hash j)])
           (values k (if (and (eq? k 'reference) (string? v) (regexp-match? #rx"^#" v))
                         (to (substring v 1))
                         (retarget v to))))]
        [(list? j) (map (lambda (x) (retarget x to)) j)]
        [else j]))

(define (care-plan plan s a)
  (define group (applied-group a))
  (define base
    (hasheq 'resourceType "CarePlan" 'status (code:request-status "draft") 'intent (code:care-plan-intent "proposal")
            'subject (reference (setting-subject s))))
  (for/fold ([c base])
            ([kv (in-list (list (cons 'instantiatesCanonical (and (canonical-of plan) (list (canonical-of plan))))
                                (cons 'encounter (and (setting-encounter s) (reference (setting-encounter s))))
                                (cons 'goal (and group (pair? (applied-goals a))
                                                 (for/list ([g (in-list (applied-goals a))])
                                                   (reference (string-append "#" (hash-ref (cdr g) 'id))))))
                                (cons 'activity (and group (list (hasheq 'reference (reference (string-append "#" (hash-ref group 'id)))))))
                                (cons 'contained (and group (append (map cdr (applied-goals a))
                                                                    (cons group (applied-requests a)))))))]
             #:when (cdr kv))
    (hash-set c (car kv) (cdr kv))))

;; with-goals : RequestGroup (listof (group-id . Goal)) -> RequestGroup   a RequestGroup has no
;; element for the goals it pertains to: FHIR's extension for that says them
(define (with-goals group goals)
  (define mine (for/list ([g (in-list goals)] #:when (equal? (car g) (hash-ref group 'id #f)))
                 (extension-json ext:resource-pertainsToGoal (reference (string-append "#" (hash-ref (cdr g) 'id))))))
  (if (and (equal? (hash-ref group 'resourceType #f) "RequestGroup") (pair? mine))
      (hash-set group 'extension (append (listed group 'extension) mine))
      group))

(define (bundle a)
  (define goals (applied-goals a))
  (define all (if (applied-group a)
                  (append (map cdr goals)
                          (for/list ([x (in-list (cons (applied-group a) (applied-requests a)))]) (with-goals x goals)))
                  '()))
  (define types (for/hash ([x (in-list all)]) (values (hash-ref x 'id) (hash-ref x 'resourceType))))
  (define (to id) (format "~a/~a" (hash-ref types id "Resource") id))
  (hasheq 'resourceType "Bundle" 'type (code:bundle-type "collection")
          'entry (for/list ([x (in-list all)]) (hasheq 'resource (retarget x to)))))

(module+ test
  (require rackunit
           (only-in "../sd/sd-index.rkt" current-sd-packages)
           (only-in "../spec-package.rkt" spec-package-path)
           (only-in "../data-source.rkt" resources->data-source))
  (define r4 (spec-package-path "hl7.fhir.r4.core.tgz" #:optional? #t))

  ;; a toy language stands for FHIRPath, so the foundation's tests need no engine: `is <text>` is that text, `yes` and
  ;; `no` are conditions, `fail` cannot be asked, `subject` is the Context's subject
  (register-evaluator! '("text/fhirpath")
                       (evaluator (lambda (language expression sc ctx)
                                    (define text (hash-ref expression 'expression ""))
                                    (when (equal? text "fail") (error "this cannot be asked"))
                                    (lambda (ctx)
                                      (cond [(regexp-match #rx"^is (.*)$" text) => cadr]
                                            [(equal? text "subject") (context-subject ctx)]
                                            [(equal? text "coding") (hasheq 'system "http://x" 'code "c")]
                                            [(equal? text "libraries") (string-join (scope-libraries sc) " ")]
                                            [else text])))
                                  (lambda (v) (equal? v "yes"))
                                  (lambda (v) (list v))))
  (define (x text) (hasheq 'language "text/fhirpath" 'expression text))

  (when r4
    (parameterize ([current-sd-packages (list r4)])
      (define defs (make-hash))
      (define (s [encounter #f])
        (setting "Patient/ann" encounter "Practitioner/drew" #f
                 (make-context #:subject "Patient/ann" #:data (resources->data-source '()))
                 (lambda (url) (hash-ref defs (canonical-url url) #f))
                 (lambda (definition url) (hasheq 'resourceType "Basic" 'id url))))

      (test-case "the Request pattern, read from each type's definition"
        (check-equal? (request-element "Task" '("Request.subject")) "for")
        (check-equal? (request-element "ServiceRequest" '("Request.subject")) "subject")
        (check-equal? (request-element "MedicationRequest" '("Request.code")) "medication")
        (check-equal? (request-element "MedicationRequest" '("Request.encounter" "Request.context")) "encounter")
        (check-equal? (request-element "ServiceRequest" '("Request.occurrence[x]")) "occurrence")
        (check-equal? (request-element "MedicationRequest" '("Request.instantiatesCanonical" "Request.instantiates")) "instantiatesCanonical")
        (check-false (request-element "Task" '("Request.doNotPerform")))
        ;; so a prohibition on a Task is FHIR's modifier extension
        (let-values ([(task findings)
                      (apply-activity (hasheq 'resourceType "ActivityDefinition" 'kind "Task" 'doNotPerform #t)
                                      (setting "Patient/ann" #f #f #f (make-context #:subject "Patient/ann") (lambda (u) #f) #f))])
          (check-equal? (hash-ref task 'modifierExtension)
                        (list (hasheq 'url "http://hl7.org/fhir/StructureDefinition/request-doNotPerform" 'valueBoolean #t))))
        ;; what a plan's action and a group's share
        (for ([name (in-list '("title" "description" "code" "timing" "relatedAction" "selectionBehavior" "documentation" "type" "priority"))])
          (check-not-false (member name (shared-action-elements)) name))
        (for ([name (in-list '("condition" "action" "participant" "definition" "dynamicValue" "trigger" "input" "goalId"))])
          (check-false (member name (shared-action-elements)) name)))

      (test-case "an activity: its type, the subject, a draft, its elements, its dynamic values in order"
        (define-values (made findings)
          (apply-activity
           (hasheq 'resourceType "ActivityDefinition" 'id "order" 'url "http://x/ActivityDefinition/order" 'version "1.0"
                   'kind "MedicationRequest" 'profile "http://x/StructureDefinition/p" 'intent "order" 'priority "routine"
                   'doNotPerform #f 'code (hasheq 'text "the kind of activity")
                   'productCodeableConcept (hasheq 'text "aspirin")
                   'dosage (list (hasheq 'text "one a day"))
                   'dynamicValue (list (hasheq 'path "status" 'expression (x "is active"))
                                       (hasheq 'path "priority" 'expression (x "is urgent"))
                                       (hasheq 'path "category.coding" 'expression (x "coding"))
                                       (hasheq 'path "statusReason.text" 'expression (x "coding"))
                                       (hasheq 'path "requester" 'expression (x "is Practitioner/drew"))))
           (s "Encounter/e1")))
        (check-equal? findings '())
        (check-equal? made
                      (hasheq 'resourceType "MedicationRequest" 'meta (hasheq 'profile '("http://x/StructureDefinition/p"))
                              'status "active"                                   ; draft, then the dynamic value
                              'instantiatesCanonical '("http://x/ActivityDefinition/order|1.0")
                              'subject (hasheq 'reference "Patient/ann") 'encounter (hasheq 'reference "Encounter/e1")
                              'intent "order" 'priority "urgent" 'doNotPerform #f
                              'medicationCodeableConcept (hasheq 'text "aspirin")  ; the product is what is requested
                              'dosageInstruction (list (hasheq 'text "one a day"))
                              'category (list (hasheq 'coding (list (hasheq 'system "http://x" 'code "c"))))
                              'statusReason (hasheq 'text "c")              ; a coded value where a text goes
                              'requester (hasheq 'reference "Practitioner/drew"))))

      (test-case "each type by its own elements; what cannot be computed is said, and the rest goes on"
        (define-values (task findings)
          (apply-activity
           (hasheq 'resourceType "ActivityDefinition" 'id "t" 'url "http://x/ActivityDefinition/t" 'kind "Task"
                   'intent "proposal" 'code (hasheq 'text "do it") 'description "what to do" 'doNotPerform #f
                   'timingTiming (hasheq 'repeat (hasheq 'frequency 1))
                   'dynamicValue (list (hasheq 'path "status" 'expression (x "fail"))
                                       (hasheq 'path "nope" 'expression (x "is x"))
                                       (hasheq 'path "priority" 'expression (x "is asap"))))
           (s)))
        (check-equal? task
                      (hasheq 'resourceType "Task" 'status "draft" 'instantiatesCanonical "http://x/ActivityDefinition/t"
                              'for (hasheq 'reference "Patient/ann") 'intent "proposal" 'code (hasheq 'text "do it")
                              'description "what to do" 'priority "asap"))
        (check-equal? (map finding-severity findings) '(warning warning warning))
        ;; a Task has no element for when: said, not dropped in silence
        (check-regexp-match #rx"`timing` has no place on a Task: not carried" (finding-text (car findings)))
        (check-regexp-match #rx"the value of `status`: this cannot be asked" (finding-text (cadr findings)))
        (check-regexp-match #rx"`nope`: Task has no element `nope`" (finding-text (caddr findings)))
        ;; a timing where the type has an occurrence that takes one; a transform makes the resource
        (define-values (service _f)
          (apply-activity (hasheq 'resourceType "ActivityDefinition" 'id "sr" 'kind "ServiceRequest"
                                  'timingTiming (hasheq 'repeat (hasheq 'frequency 1)) 'bodySite (list (hasheq 'text "arm"))
                                  'quantity (hasheq 'value 2))
                          (s)))
        (check-equal? service
                      (hasheq 'resourceType "ServiceRequest" 'status "draft" 'subject (hasheq 'reference "Patient/ann")
                              'occurrenceTiming (hasheq 'repeat (hasheq 'frequency 1)) 'bodySite (list (hasheq 'text "arm"))
                              'quantityQuantity (hasheq 'value 2)))
        (define-values (transformed _g)
          (apply-activity (hasheq 'resourceType "ActivityDefinition" 'id "tr" 'kind "Task" 'transform "http://x/StructureMap/m"
                                  'dynamicValue (list (hasheq 'path "code.text" 'expression (x "is after"))))
                          (s)))
        (check-equal? transformed (hasheq 'resourceType "Basic" 'id "http://x/StructureMap/m" 'code (hasheq 'text "after")))
        ;; no kind: nothing is made
        (define-values (none refused) (apply-activity (hasheq 'resourceType "ActivityDefinition" 'id "k") (s)))
        (check-false none)
        (check-equal? (map finding-severity refused) '(error)))

      (test-case "a plan: applicable actions, shared elements, activities applied as options, the action's values after"
        (hash-set! defs "http://x/ActivityDefinition/send"
                   (hasheq 'resourceType "ActivityDefinition" 'id "send" 'url "http://x/ActivityDefinition/send" 'kind "CommunicationRequest"
                           'intent "proposal" 'library '("http://x/Library/activity")
                           'dynamicValue (list (hasheq 'path "priority" 'expression (x "is routine"))
                                               (hasheq 'path "payload.contentString" 'expression (x "libraries")))))
        (hash-set! defs "http://x/PlanDefinition/inner"
                   (hasheq 'resourceType "PlanDefinition" 'id "inner" 'url "http://x/PlanDefinition/inner"
                           'action (list (hasheq 'title "inside" 'definitionCanonical "http://x/ActivityDefinition/send"))))
        (hash-set! defs "http://x/Questionnaire/q" (hasheq 'resourceType "Questionnaire" 'url "http://x/Questionnaire/q"))
        (define plan
          (hasheq 'resourceType "PlanDefinition" 'id "p" 'url "http://x/PlanDefinition/p" 'version "2" 'library '("http://x/Library/plan")
                  'action
                  (list (hasheq 'id "a1" 'title "Send" 'description "as planned" 'priority "urgent" 'timingDateTime "2026-01-01"
                                'selectionBehavior "any" 'trigger (list (hasheq 'type "named-event" 'name "x"))
                                'condition (list (hasheq 'kind "applicability" 'expression (x "yes"))
                                                 (hasheq 'kind "start" 'expression (x "yes")))
                                'definitionCanonical "http://x/ActivityDefinition/send"
                                'dynamicValue (list (hasheq 'path "priority" 'expression (x "is stat"))
                                                    (hasheq 'path "action.description" 'expression (x "is computed"))))
                        (hasheq 'id "a2" 'title "Not for this subject" 'condition (list (hasheq 'kind "applicability" 'expression (x "no"))))
                        (hasheq 'id "a3" 'title "Cannot be asked" 'condition (list (hasheq 'kind "applicability" 'expression (x "fail"))))
                        (hasheq 'id "a4" 'title "A group"
                                'action (list (hasheq 'title "again" 'definitionCanonical "http://x/ActivityDefinition/send|1.0")
                                              (hasheq 'title "a form" 'definitionCanonical "http://x/Questionnaire/q")
                                              (hasheq 'title "a plan" 'definitionCanonical "http://x/PlanDefinition/inner")
                                              (hasheq 'title "unknown" 'definitionCanonical "http://x/ActivityDefinition/nope"))))))
        (define a (apply-plan plan (s)))
        (define group (applied-group a))
        (check-equal? (map (lambda (x) (hash-ref x 'id #f)) (hash-ref group 'action)) '("a1" "a4"))
        (check-equal? (hash-remove (hash-remove group 'action) 'author)
                      (hasheq 'resourceType "RequestGroup" 'id "p" 'status "draft" 'intent "proposal"
                              'subject (hasheq 'reference "Patient/ann") 'instantiatesCanonical '("http://x/PlanDefinition/p|2")))
        ;; a1: what the two kinds of action share, the start condition, the computed description
        (check-equal? (car (hash-ref group 'action))
                      (hasheq 'id "a1" 'title "Send" 'description "computed" 'priority "urgent" 'timingDateTime "2026-01-01"
                              'selectionBehavior "any" 'condition (list (hasheq 'kind "start" 'expression (x "yes")))
                              'resource (hasheq 'reference "#send")))
        ;; the request: an option; the activity's values, then the action's; read in the activity's
        ;; Library and then the plan's
        (check-equal? (car (applied-requests a))
                      (hasheq 'resourceType "CommunicationRequest" 'id "send" 'status "draft"
                              'subject (hasheq 'reference "Patient/ann") 'priority "stat"
                              'payload (list (hasheq 'contentString "http://x/Library/activity http://x/Library/plan"))))
        ;; the group: the same activity again under another id, a form referenced, a plan applied
        (check-equal? (map (lambda (x) (hash-ref x 'resource #f)) (hash-ref (cadr (hash-ref group 'action)) 'action))
                      (list (hasheq 'reference "#send-2") (hasheq 'reference "http://x/Questionnaire/q")
                            (hasheq 'reference "#inner") (hasheq 'reference "http://x/ActivityDefinition/nope")))
        (check-equal? (map (lambda (x) (hash-ref x 'id)) (applied-requests a)) '("send" "send-2" "send-3" "inner"))
        (check-equal? (length (applied-findings a)) 2)
        (check-regexp-match #rx"action a3: its applicability: this cannot be asked" (finding-text (car (applied-findings a))))
        (check-regexp-match #rx"its definition http://x/ActivityDefinition/nope is not at hand" (finding-text (cadr (applied-findings a))))
        ;; R4's shape: all contained, the group the one activity
        (define cp (care-plan plan (s) a))
        (check-equal? (hash-ref cp 'activity) (list (hasheq 'reference (hasheq 'reference "#p"))))
        (check-equal? (map (lambda (x) (hash-ref x 'id)) (hash-ref cp 'contained)) '("p" "send" "send-2" "send-3" "inner"))
        (check-equal? (hash-ref cp 'instantiatesCanonical) '("http://x/PlanDefinition/p|2"))
        ;; CPG's: entries, referenced by type and id
        (define b (bundle a))
        (check-equal? (length (hash-ref b 'entry)) 5)
        (check-equal? (hash-ref (hash-ref (car (hash-ref (hash-ref (car (hash-ref b 'entry)) 'resource) 'action)) 'resource) 'reference)
                      "CommunicationRequest/send"))

      (test-case "a plan that applies itself is refused"
        (hash-set! defs "http://x/PlanDefinition/loop"
                   (hasheq 'resourceType "PlanDefinition" 'id "loop" 'url "http://x/PlanDefinition/loop"
                           'action (list (hasheq 'definitionCanonical "http://x/PlanDefinition/loop"))))
        (define a (apply-plan (hash-ref defs "http://x/PlanDefinition/loop") (s)))
        (check-false (applied-group a))
        (check-regexp-match #rx"applies itself" (finding-text (car (applied-findings a)))))))

  (when r4
    (parameterize ([current-sd-packages (list r4)])
      (test-case "a plan's goals: Goals of the CarePlan; in a Bundle, entries the group pertains to"
        (define plan
          (hasheq 'resourceType "PlanDefinition" 'id "p" 'url "http://x/PlanDefinition/p"
                  'goal (list (hasheq 'description (hasheq 'text "weight down")
                                      'priority (hasheq 'text "high")
                                      'start (hasheq 'text "at admission")
                                      'addresses (list (hasheq 'text "heart failure"))
                                      'target (list (hasheq 'measure (hasheq 'text "body weight")
                                                            'detailQuantity (hasheq 'value 80 'unit "kg")
                                                            'due (hasheq 'value 7 'unit "d")))))
                  'action (list (hasheq 'id "a1" 'title "Weigh"))))
        (define ann (setting "Patient/ann" #f #f #f (make-context #:subject "Patient/ann") (lambda (u) #f) #f))
        (define a (apply-plan plan ann))
        (define goal
          (hasheq 'resourceType "Goal" 'id "goal" 'lifecycleStatus "proposed" 'subject (hasheq 'reference "Patient/ann")
                  'description (hasheq 'text "weight down") 'priority (hasheq 'text "high")
                  'startCodeableConcept (hasheq 'text "at admission")
                  'target (list (hasheq 'measure (hasheq 'text "body weight") 'detailQuantity (hasheq 'value 80 'unit "kg")
                                        'dueDuration (hasheq 'value 7 'unit "d")))))
        (check-equal? (applied-goals a) (list (cons "p" goal)))
        (check-regexp-match #rx"goal 1: `addresses`" (finding-text (car (applied-findings a))))
        (define cp (care-plan plan ann a))
        (check-equal? (hash-ref cp 'goal) (list (hasheq 'reference "#goal")))
        (check-equal? (map (lambda (x) (hash-ref x 'resourceType)) (hash-ref cp 'contained)) '("Goal" "RequestGroup"))
        (define b (bundle a))
        (check-equal? (map (lambda (e) (hash-ref (hash-ref e 'resource) 'resourceType)) (hash-ref b 'entry)) '("Goal" "RequestGroup"))
        (check-equal? (hash-ref (hash-ref (cadr (hash-ref b 'entry)) 'resource) 'extension)
                      (list (hasheq 'url "http://hl7.org/fhir/StructureDefinition/resource-pertainsToGoal"
                                    'valueReference (hasheq 'reference "Goal/goal"))))))))
