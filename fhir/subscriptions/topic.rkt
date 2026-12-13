#lang racket/base

;;; subscriptions/topic.rkt — a subscription topic, read from the resource FHIR R5 defines for one
;;; (SubscriptionTopic). FHIR R4 has no such resource and the backport guide leaves how an R4
;;; server holds its topics to the server; this toolkit takes them as the standard writes a topic,
;;; so a topic published for R5 (or R4B) is a topic here. Pure: what a write IS is asked of the
;;; caller (store/subscriptions in fhir-server).
;;;
;;; The process this runs in holds R4's types, so the resource is read as JSON. Every element read
;;; is declared below by its id in R5's StructureDefinition (`element`), and the module's test
;;; holds each id to that definition in the R5 core package: no element name is typed on this
;;; module's own authority. The codes are generated (backport/codes.rkt, from R5's value sets).
;;;
;;; A Topic is (topic url triggers allowed shapes event-triggers)
;;;   url            : string
;;;   triggers       : (listof Trigger)    `resourceTrigger`: which writes are its events
;;;   allowed        : (listof Allowed)    `canFilterBy`: what a Subscription may filter by ('() = not said)
;;;   shapes         : (listof Shape)      `notificationShape`: what is sent with the focus
;;;   event-triggers : natural             `eventTrigger`s (events outside FHIR: not decided here)
;;; A Trigger is (trigger type interactions previous current for-create for-delete both? fhirpath)
;;;   type         : string               the resource type (the last step of `resource`)
;;;   interactions : (listof symbol)      of `interactions`; all of them when the topic names none
;;;   previous, current : string | #f     search criteria the version before and after must meet
;;;   for-create   : boolean              what the `previous` test is taken to answer for a create
;;;   for-delete   : boolean              what the `current` test is taken to answer for a delete
;;;   both?        : boolean              both tests must hold (else either)
;;;   fhirpath     : string | #f          over `%previous` and `%current`: the rule, when no search
;;;                                       criteria state it
;;; An Allowed is (allowed type parameter)   type #f: of any of the topic's resources
;;; A Shape is (shape type includes rev-includes)   each a search `_include` / `_revinclude` value

(require racket/contract racket/list racket/string
         "../kernel/code-set.rkt" "backport/codes.rkt")

(provide (struct-out topic) (struct-out trigger) (struct-out allowed) (struct-out shape)
         (contract-out
          ;; topic-problems : any -> (listof string)   why this is no topic that can be served
          [topic-problems (-> any/c (listof string?))]
          ;; topic-of : SubscriptionTopic -> Topic
          [topic-of (-> hash? topic?)]
          ;; triggers-for : Topic type interaction -> (listof Trigger)
          [triggers-for (-> topic? string? symbol? (listof trigger?))]
          ;; trigger-met? : Trigger interaction previous? current? fhirpath? -> boolean
          ;;   previous?, current? : criteria -> boolean   asked only of a version that is there
          ;;   fhirpath?           : expression -> boolean
          [trigger-met? (-> trigger? symbol? (-> string? boolean?) (-> string? boolean?) (-> string? boolean?) boolean?)]
          ;; filter-allowed? : Topic type parameter -> boolean   may a Subscription filter by it
          [filter-allowed? (-> topic? string? string? boolean?)]
          ;; shape-for : Topic type -> Shape | #f
          [shape-for (-> topic? string? (or/c shape? #f))]
          ;; elements-read : (listof string)   the ids, in R5's definition, of every element read here
          [elements-read (-> (listof string?))]))

(struct topic (url triggers allowed shapes event-triggers) #:transparent)
(struct trigger (type interactions previous current for-create for-delete both? fhirpath) #:transparent)
(struct allowed (type parameter) #:transparent)
(struct shape (type includes rev-includes) #:transparent)

;; ---- the elements read, by their ids in R5's SubscriptionTopic ---------------------------------------
(define declared '())
;; element : id -> symbol   the JSON key of the element with that id, which is recorded as read
(define (element id)
  (set! declared (cons id declared))
  (string->symbol (last (string-split id "."))))
(define (elements-read) (sort (remove-duplicates declared) string<?))

(define k:url (element "SubscriptionTopic.url"))
(define k:resource-trigger (element "SubscriptionTopic.resourceTrigger"))
(define k:trigger-resource (element "SubscriptionTopic.resourceTrigger.resource"))
(define k:interaction (element "SubscriptionTopic.resourceTrigger.supportedInteraction"))
(define k:query (element "SubscriptionTopic.resourceTrigger.queryCriteria"))
(define k:previous (element "SubscriptionTopic.resourceTrigger.queryCriteria.previous"))
(define k:for-create (element "SubscriptionTopic.resourceTrigger.queryCriteria.resultForCreate"))
(define k:current (element "SubscriptionTopic.resourceTrigger.queryCriteria.current"))
(define k:for-delete (element "SubscriptionTopic.resourceTrigger.queryCriteria.resultForDelete"))
(define k:both (element "SubscriptionTopic.resourceTrigger.queryCriteria.requireBoth"))
(define k:fhirpath (element "SubscriptionTopic.resourceTrigger.fhirPathCriteria"))
(define k:event-trigger (element "SubscriptionTopic.eventTrigger"))
(define k:can-filter (element "SubscriptionTopic.canFilterBy"))
(define k:filter-resource (element "SubscriptionTopic.canFilterBy.resource"))
(define k:filter-parameter (element "SubscriptionTopic.canFilterBy.filterParameter"))
(define k:shape (element "SubscriptionTopic.notificationShape"))
(define k:shape-resource (element "SubscriptionTopic.notificationShape.resource"))
(define k:include (element "SubscriptionTopic.notificationShape.include"))
(define k:rev-include (element "SubscriptionTopic.notificationShape.revInclude"))
(define resource-type "SubscriptionTopic")       ; the first step of every id above

(define (objects j key) (let ([v (hash-ref j key '())]) (if (list? v) (filter hash? v) '())))
(define (texts j key) (let ([v (hash-ref j key '())]) (if (list? v) (filter string? v) '())))
(define (text j key) (let ([v (hash-ref j key #f)]) (and (string? v) v)))

;; type-name : uri -> string   `http://hl7.org/fhir/StructureDefinition/Encounter` and `Encounter`
(define (type-name uri) (last (string-split uri "/")))

(define interactions (map string->symbol (code-set-codes codes:interaction-trigger)))
(define create (string->symbol (code:interaction-trigger "create")))
(define delete (string->symbol (code:interaction-trigger "delete")))
(define passes (code:subscriptiontopic-cr-behavior "test-passes"))

(define (topic-problems t)
  (cond
    [(not (and (hash? t) (equal? (hash-ref t 'resourceType #f) resource-type)))
     (list (format "a topic is a ~a resource (as FHIR R5 defines it)" resource-type))]
    [else
     (append
      (if (text t k:url) '() (list (format "the ~a has no `~a`" resource-type k:url)))
      (if (pair? (objects t k:resource-trigger))
          '()
          (list (format "~a: no `~a` (a topic of events outside FHIR alone is not served)"
                        (or (text t k:url) resource-type) k:resource-trigger)))
      (for*/list ([r (in-list (objects t k:resource-trigger))]
                  [problem (in-list
                            (append (if (text r k:trigger-resource) '() (list (format "a `~a` names no `~a`" k:resource-trigger k:trigger-resource)))
                                    (for/list ([i (in-list (texts r k:interaction))]
                                               #:unless (code-of? codes:interaction-trigger i))
                                      (format "`~a` is no interaction a topic triggers on (~a)" i
                                              (string-join (code-set-codes codes:interaction-trigger) ", ")))))])
        (format "~a: ~a" (or (text t k:url) resource-type) problem)))]))

(define (topic-of t)
  (topic (text t k:url)
         (for/list ([r (in-list (objects t k:resource-trigger))] #:when (text r k:trigger-resource))
           (define q (let ([q (hash-ref r k:query #f)]) (if (hash? q) q (hasheq))))
           (define named (filter (lambda (i) (memq i interactions)) (map string->symbol (texts r k:interaction))))
           (trigger (type-name (text r k:trigger-resource))
                    (if (null? named) interactions named)
                    (text q k:previous)
                    (text q k:current)
                    ;; left unsaid, R5 leaves a create's and a delete's test to the server: taken to pass
                    (equal? (or (text q k:for-create) passes) passes)
                    (equal? (or (text q k:for-delete) passes) passes)
                    (eq? (hash-ref q k:both #f) #t)
                    (text r k:fhirpath)))
         (for/list ([f (in-list (objects t k:can-filter))] #:when (text f k:filter-parameter))
           (allowed (let ([r (text f k:filter-resource)]) (and r (type-name r))) (text f k:filter-parameter)))
         (for/list ([s (in-list (objects t k:shape))] #:when (text s k:shape-resource))
           (shape (type-name (text s k:shape-resource)) (texts s k:include) (texts s k:rev-include)))
         (length (objects t k:event-trigger))))

(define (triggers-for t type interaction)
  (filter (lambda (g) (and (equal? (trigger-type g) type) (memq interaction (trigger-interactions g)) #t))
          (topic-triggers t)))

;; R5, of `queryCriteria`: the `previous` test is of the version before the write (for a create,
;; what `resultForCreate` says), the `current` test of the version after (for a delete, what
;; `resultForDelete` says); with `requireBoth` both hold, else either; a criterion not stated is
;; no test. R5's page gives a topic its state tests "using either" search criteria or FHIRPath:
;; two statements of one rule. Where a trigger has both (R5's own examples do) the search
;; criteria decide, because they say what a create and a delete are (the FHIRPath of the
;; published `admission` topic answers nothing for a create, whose `%previous` is empty — the
;; page warns of exactly that); FHIRPath decides for a trigger that states nothing else.
(define (trigger-met? g interaction previous? current? fhirpath?)
  (define tests
    (append (if (trigger-previous g)
                (list (if (eq? interaction create) (trigger-for-create g) (previous? (trigger-previous g))))
                '())
            (if (trigger-current g)
                (list (if (eq? interaction delete) (trigger-for-delete g) (current? (trigger-current g))))
                '())))
  (cond [(pair? tests) (if (trigger-both? g) (andmap values tests) (and (ormap values tests) #t))]
        [(trigger-fhirpath g) (fhirpath? (trigger-fhirpath g))]
        [else #t]))

(define (filter-allowed? t type parameter)
  (or (null? (topic-allowed t))
      (for/or ([a (in-list (topic-allowed t))])
        (and (or (not (allowed-type a)) (equal? (allowed-type a) type))
             (equal? (allowed-parameter a) parameter)))))

(define (shape-for t type) (findf (lambda (s) (equal? (shape-type s) type)) (topic-shapes t)))

(module+ test
  (require rackunit json racket/runtime-path
           (only-in fhir/spec-package spec-package-path)
           (only-in fhir/package read-package))
  (define-runtime-path vendor "../tests/vendor/subscription-topics")
  (define (published name) (call-with-input-file (build-path vendor name) read-json))
  (define admission (published "SubscriptionTopic-admission.json"))
  (define example (published "SubscriptionTopic-example.json"))

  ;; every element this module reads is an element of R5's SubscriptionTopic
  (let ([core (spec-package-path "hl7.fhir.r5.core.tgz" #:optional? #t)])
    (when core
      (define-values (_m resources _e)
        (read-package core #:select (lambda (n) (regexp-match? #rx"StructureDefinition-SubscriptionTopic[.]json$" n))))
      (define ids (for/list ([e (in-list (hash-ref (hash-ref (cdar resources) 'snapshot) 'element))]) (hash-ref e 'id)))
      (check-true (> (length (elements-read)) 15))
      (for ([id (in-list (elements-read))])
        (check-not-false (member id ids) id))))

  ;; R5's own two examples are topics, read whole
  (check-equal? (topic-problems admission) '())
  (check-equal? (topic-problems example) '())
  (define a (topic-of admission))
  (check-equal? (topic-url a) "http://example.org/FHIR/R5/SubscriptionTopic/admission")
  (check-equal? (map trigger-type (topic-triggers a)) '("Encounter"))
  (check-equal? (trigger-interactions (car (topic-triggers a))) '(create update))
  (check-equal? (trigger-current (car (topic-triggers a))) "status=in-progress")
  (check-equal? (trigger-previous (car (topic-triggers a))) "status:not=in-progress")
  (check-true (trigger-both? (car (topic-triggers a))))
  (check-equal? (topic-event-triggers a) 1)
  (check-equal? (topic-allowed a) (list (allowed "Encounter" "patient")))
  (check-not-false (member "Encounter:patient" (shape-includes (shape-for a "Encounter"))))
  (check-true (filter-allowed? a "Encounter" "patient"))
  (check-false (filter-allowed? a "Encounter" "status"))
  (check-equal? (length (triggers-for a "Encounter" 'create)) 1)
  (check-equal? (triggers-for a "Encounter" 'delete) '())
  (check-equal? (triggers-for a "Patient" 'create) '())

  ;; the rule: an admission is an encounter that was not in progress and now is
  (define g (car (topic-triggers a)))
  (define (yes _) #t)
  (define (no _) #f)
  (check-true (trigger-met? g 'create no yes yes))        ; a create: `previous` passes by resultForCreate
  (check-false (trigger-met? g 'create no no yes))
  (check-true (trigger-met? g 'update yes yes yes))
  (check-false (trigger-met? g 'update no yes yes))       ; it was in progress already
  (check-true (trigger-met? g 'update yes yes no))        ; the search criteria decide where both are stated
  ;; FHIRPath decides for a trigger that states no search criteria
  (define by-path (struct-copy trigger g [previous #f] [current #f]))
  (check-true (trigger-met? by-path 'update no no yes))
  (check-false (trigger-met? by-path 'update yes yes no))
  ;; either test, when both are not required
  (define either (struct-copy trigger g [both? #f] [fhirpath #f]))
  (check-true (trigger-met? either 'update no yes yes))
  (check-false (trigger-met? either 'update no no yes))
  ;; a trigger that states no criteria is met by any write of its type and interaction
  (check-true (trigger-met? (trigger "Patient" '(create) #f #f #t #t #f #f) 'create no no no))
  ;; a delete: `current` is what resultForDelete says (test-fails in the published example)
  (define on-delete (struct-copy trigger g [interactions '(delete)] [previous #f] [fhirpath #f]))
  (check-false (trigger-met? on-delete 'delete yes yes yes))

  ;; what is no topic
  (check-equal? (topic-problems (hasheq 'resourceType "Basic")) '("a topic is a SubscriptionTopic resource (as FHIR R5 defines it)"))
  (check-equal? (length (topic-problems (hasheq 'resourceType "SubscriptionTopic"))) 2)
  (check-regexp-match #rx"`read` is no interaction a topic triggers on [(]create, update, delete[)]"
                      (car (topic-problems (hasheq 'resourceType "SubscriptionTopic" 'url "http://e/t"
                                                   'resourceTrigger (list (hasheq 'resource "Patient" 'supportedInteraction '("read")))))))
  ;; a topic that names no interaction triggers on all of them; no `canFilterBy` forbids nothing
  (define plain (topic-of (hasheq 'resourceType "SubscriptionTopic" 'url "http://e/t"
                                  'resourceTrigger (list (hasheq 'resource "Patient")))))
  (check-equal? (trigger-interactions (car (topic-triggers plain))) '(create update delete))
  (check-true (filter-allowed? plain "Patient" "name")))
