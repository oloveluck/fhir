#lang racket/base

;;; subscriptions/features.rkt — what of the Subscriptions R5 Backport (R4) is done: a row for
;;; EVERYTHING generated from its package (subscriptions/backport/): each extension, operation,
;;; profile, code set, requirement statement and search parameter.
;;; `racket -l fhir/subscriptions/features` prints it; the test holds it both ways
;;; (kernel/feature-table.rkt's laws). The behaviour is subscriptions/notification.rkt (what a
;;; Subscription asks for; the notification Bundle), subscriptions/topic.rkt (a topic, read from
;;; R5's SubscriptionTopic) and fhir-server's store/subscriptions.rkt and store/ig-server.rkt
;;; (which write is an event; activation; heartbeats; `$status`, `$events`; what a server with
;;; topics serves and advertises).

(require racket/contract racket/list "../kernel/feature-table.rkt")

(provide (struct-out feature)
         (contract-out [features (listof feature?)]))

(define notification '("fhir" "subscriptions/notification.rkt"))
(define topics '("fhir" "subscriptions/topic.rkt"))
(define server '("fhir" "store/subscriptions.rkt"))
(define generated-server '("fhir" "store/ig-server.rkt"))
(define plan '("fhir" "store/ig-plan.rkt"))
(define statement '("fhir" "store/ig-capability.rkt"))
(define (at file definition) (append file (list definition)))

(define features
  (append
   (rows 'extension 'subscription 'yes
         (list "backport-filter-criteria" (at notification "subscribed-of") "each `Type?search` a subscriber narrows its topic by; asked of the store's own search, and held to what the topic lets a subscriber filter by")
         (list "backport-payload-content" (at notification "subscribed-of") "empty, id-only or full-resource: what a notification carries of each event")
         (list "backport-heartbeat-period" (at server "subscriptions-heartbeat!") "a heartbeat when that long has passed since anything was sent; whoever owns a clock asks (serve-ig does, each second)")
         (list "capabilitystatement-subscriptiontopic-canonical" (at generated-server "make-ig-server") "a server's topics on its statement's Subscription entry, as the guide's example server has them")
         (list "capabilitystatement-expectation" (at plan "expectation-of") "SHALL, SHOULD or MAY on each thing a requirement statement asks for: what a gap is reported at"))
   (rows 'extension 'subscription 'carried
         (list "backport-timeout" (at notification "subscribed-of") "read; a notification waits as long as the endpoint takes")
         (list "backport-max-count" (at notification "subscribed-of") "read; each event is sent alone"))
   (rows 'extension 'subscription 'no
         "backport-channel-type")                             ; channels beyond R4's own codes
   (rows 'operation 'subscription 'yes
         (list "backport-subscription-status" (at server "subscription-operations") "of one, of those named, of all; narrowed by status")
         (list "backport-subscription-events" (at server "subscription-operations") "the events kept since the server started, between two numbers"))
   (rows 'operation 'subscription 'no "backport-subscription-get-ws-binding-token")
   (rows 'profile 'notification 'yes
         (list "backport-subscription-notification-r4" (at notification "notification") "the Bundle built claims it and takes the type it fixes; what is built is valid against it (fhir-server's tests)")
         (list "backport-subscription-status-r4" (at notification "status-parameters") "each parameter written by the name and type the profile gives it"))
   (rows 'profile 'notification 'no
         "backport-subscription"                                ; a Subscription written is not held to it unless it claims it
         "backport-subscription-notification")                  ; R4B's (a SubscriptionStatus resource)
   (rows 'code-set 'codes 'yes
         (list "subscription-status" (at server "activate!") "requested, active, error")
         (list "subscription-channel-type" (at server "activate!") "rest-hook is served; the others put a subscription in error")
         (list "subscription-notification-type" (at notification "notification-kinds") "handshake, heartbeat, event-notification, query-status, query-event")
         (list "backport-content-value-set" (at notification "contents") "")
         (list "interaction-trigger" (at topics "triggers-for") "what a topic triggers on, and what an event is of")
         (list "subscriptiontopic-cr-behavior" (at topics "topic-of") "what a create's and a delete's missing version is taken to answer")
         (list "bundle-type" (at server "subscription-operations") "`$status` answers a searchset")
         (list "search-entry-mode" (at server "subscription-operations") "")
         (list "http-verb" (at notification "notification") "the request of each entry of a notification")
         ;; a guide's server statement, read and answered (every guide's, not only this one's)
         (list "conformance-expectation" (at plan "expectation-of") "")
         (list "type-restful-interaction" (at plan "with-implied-search") "the interactions a statement lists, and the search one that listing search parameters implies")
         (list "system-restful-interaction" (at statement "instance-capability") "transaction and batch, kept on the instance statement when served")
         (list "capability-statement-kind" (at statement "instance-capability") "a requirements statement read, an instance statement answered")
         (list "publication-status" (at statement "instance-capability") ""))
   (rows 'statement 'server 'yes
         (list "backport-subscription-server-r4" (at generated-server "make-ig-server") "a server given topics imports it: what it asks of Subscription is served or is a gap, and the instance statement instantiates it"))
   (rows 'statement 'server 'no "backport-subscription-server")   ; R4B's: SubscriptionTopic as a resource of the server
   (rows 'search-parameter 'server 'yes
         (list "Subscription-topic" (at generated-server "make-ig-server") "in the catalogue of a server given topics")
         (list "Subscription-filter-criteria" (at generated-server "make-ig-server") "")
         (list "Subscription-payload-type" (at generated-server "make-ig-server") "")
         (list "Subscription-custom-channel" (at generated-server "make-ig-server") ""))))

(module+ main (print-features features "about showing something"))

(module+ test
  (require rackunit racket/file "backport/extensions.rkt" "backport/operations.rkt" "backport/codes.rkt" "backport/serving.rkt"
           "../kernel/extension-definition.rkt" "../kernel/code-set.rkt")
  ;; the profiles generated: `profile:<id>` in the generated module's own text
  (define profile-ids
    (remove-duplicates
     (regexp-match* #px"[(]define profile:([A-Za-z0-9.-]+)" (file->string (collection-file-path "subscriptions/backport/profiles.rkt" "fhir"))
                    #:match-select cadr)))
  (check-equal? (table-problems features
                                (map extension-definition-name extension-definitions)
                                (map (lambda (od) (hash-ref od 'id)) operation-definitions)
                                1
                                #:more (list (cons 'profile profile-ids)
                                             (cons 'code-set (map code-set-name code-sets))
                                             (cons 'statement (map (lambda (c) (hash-ref c 'id)) capability-statements))
                                             (cons 'search-parameter (map (lambda (p) (hash-ref p 'id)) search-parameters))))
                '()))
