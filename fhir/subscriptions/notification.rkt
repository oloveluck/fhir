#lang racket/base

;;; subscriptions/notification.rkt — topic-based subscriptions as FHIR R4 writes them (the
;;; Subscriptions R5 Backport guide, 1.1.0): what a Subscription asks for, and the notification
;;; Bundle a server sends. Pure: nothing is stored or sent here (fhir-server's store/subscriptions
;;; does that).
;;;
;;; What the guide's PACKAGE states is generated and only named here (subscriptions/backport/):
;;; the extensions an R4 Subscription carries what R5 has elements for (the generated extension definitions), the
;;; parameters of a notification's status and their types (`params:backport-subscription-status-r4`,
;;; a profile of Parameters), the two profiles' canonicals. What its pages say in prose is written
;;; here ("Topic-Based Subscription Components", "Notifications"):
;;;   - a notification is a Bundle of type `history` whose first entry is the subscription's
;;;     status, a Parameters resource, as the answer of `GET …/Subscription/<id>/$status`;
;;;   - the status says the subscription, its topic, its status, the notification's type
;;;     (handshake | heartbeat | event-notification | query-status | query-event), how many events
;;;     there have been since the subscription started and, for an event notification, each event:
;;;     its number, when, and — unless the content asked for is `empty` — its focus;
;;;   - with `full-resource` content each event's resource follows as an entry of its own, with
;;;     the request that made it; with `id-only` the focus's reference is all; with `empty`
;;;     nothing identifies the resource.
;;;
;;; A Subscribed is (subscribed id topic filters status channel endpoint headers payload content
;;;                             heartbeat timeout max-count)
;;;   topic     : string | #f            the topic's canonical (R4: `Subscription.criteria`)
;;;   filters   : (listof string)        each `Type?search` the subscriber narrows the topic by
;;;   status    : string                 requested | active | error | off
;;;   channel   : string                 rest-hook | websocket | email | message
;;;   endpoint  : string | #f, headers : (listof string), payload : string | #f (a MIME type)
;;;   content   : 'empty | 'id-only | 'full-resource
;;;   heartbeat, timeout : natural | #f  (seconds);  max-count : natural | #f (events a notification)
;;;
;;; An Event is (event number timestamp focus interaction additional)
;;;   number      : natural            its place among the subscription's events, from 1
;;;   timestamp   : string             an instant
;;;   focus       : resource           the resource the event is about (with its id)
;;;   interaction : 'create | 'update | 'delete
;;;   additional  : (listof resource)  what the topic says to send with the focus (an encounter's
;;;                                    patient): the guide's "additional context"

(require racket/contract racket/list racket/string
         "../kernel/extension-definition.rkt" "../kernel/parameters-profile.rkt"
         "backport/extensions.rkt" "backport/profiles.rkt")

(provide (struct-out subscribed) (struct-out event)
         (contract-out
          [subscribed-of (-> hash? subscribed?)]
          ;; backport-subscription? : resource -> boolean   a Subscription whose criteria is a
          ;; topic's canonical (not a search: R4's own kind of subscription)
          [backport-subscription? (-> any/c boolean?)]
          ;; status-parameters : Subscribed kind #:base url … -> Parameters
          [status-parameters (->* (subscribed? notification-kind/c #:base string?)
                                  (#:events (listof event?) #:events-since natural-number/c #:status (or/c string? #f)
                                   #:error (or/c hash? #f) #:id (or/c string? #f))
                                  hash?)]
          ;; notification : the same, #:timestamp instant -> Bundle
          [notification (->* (subscribed? notification-kind/c #:base string? #:timestamp string?)
                             (#:events (listof event?) #:events-since natural-number/c #:status (or/c string? #f)
                              #:error (or/c hash? #f) #:id (or/c string? #f))
                             hash?)]
          ;; filter-parts : string -> (values type query) | (values #f #f)   `Encounter?patient=Patient/123`
          [filter-parts (-> string? (values (or/c string? #f) (or/c string? #f)))]
          [notification-kinds (listof symbol?)]))

(struct subscribed (id topic filters status channel endpoint headers payload content heartbeat timeout max-count) #:transparent)
(struct event (number timestamp focus interaction additional) #:transparent)

(define notification-kinds '(handshake heartbeat event-notification query-status query-event))
(define notification-kind/c (apply or/c notification-kinds))

(define (object j key) (let ([v (and (hash? j) (hash-ref j key #f))]) (if (hash? v) v (hasheq))))
(define (text j key) (let ([v (and (hash? j) (hash-ref j key #f))]) (and (string? v) v)))

(define (backport-subscription? r)
  (and (hash? r) (equal? (hash-ref r 'resourceType #f) "Subscription")
       (let ([c (text r 'criteria)]) (and c (regexp-match? #rx"^[a-z][a-z0-9+.-]*:" c) #t))))

(define (subscribed-of sub)
  (define channel (object sub 'channel))
  (subscribed (text sub 'id)
              (text sub 'criteria)
              (filter string? (extension-values (object sub '_criteria) ext:backport-filter-criteria))
              (or (text sub 'status) "requested")
              (or (text channel 'type) "rest-hook")
              (text channel 'endpoint)
              (let ([hs (hash-ref channel 'header '())]) (if (list? hs) (filter string? hs) '()))
              (text channel 'payload)
              (let ([c (extension-value (object channel '_payload) ext:backport-payload-content)])
                (if (member c '("id-only" "full-resource")) (string->symbol c) 'empty))
              (extension-value channel ext:backport-heartbeat-period)
              (extension-value channel ext:backport-timeout)
              (extension-value channel ext:backport-max-count)))

(define (filter-parts f)
  (define m (regexp-match #rx"^([A-Za-z]+)(?:[?](.*))?$" (string-trim f)))
  (if m (values (cadr m) (or (caddr m) "")) (values #f #f)))

(define (reference-of base r) (format "~a/~a/~a" base (hash-ref r 'resourceType "") (hash-ref r 'id "")))
(define (trimmed base) (regexp-replace #rx"/+$" base ""))

(define status-profile params:backport-subscription-status-r4)

(define (status-parameters s kind #:base base0 #:events [events '()] #:events-since [since (length events)]
                           #:status [status #f] #:error [failure #f] #:id [id #f])
  (define base (trimmed base0))
  (define (entry name value) (parameter-entry status-profile name value))
  (define parameters
    (append
     (list (entry "subscription" (hasheq 'reference (format "~a/Subscription/~a" base (or (subscribed-id s) "")))))
     (if (subscribed-topic s) (list (entry "topic" (subscribed-topic s))) '())
     (list (entry "status" (or status (subscribed-status s)))
           (entry "type" (symbol->string kind))
           (entry "events-since-subscription-start" (number->string since)))
     (if (memq kind '(event-notification query-event))
         (for/list ([e (in-list events)])
           (parameter-entry/parts
            status-profile "notification-event"
            (append (list (cons "event-number" (number->string (event-number e)))
                          (cons "timestamp" (event-timestamp e)))
                    (if (eq? (subscribed-content s) 'empty)
                        '()
                        (cons (cons "focus" (hasheq 'reference (reference-of base (event-focus e))))
                              (for/list ([r (in-list (event-additional e))])
                                (cons "additional-context" (hasheq 'reference (reference-of base r)))))))))
         '())
     (if failure (list (entry "error" failure)) '())))
  (let ([p (hasheq 'resourceType "Parameters"
                   'meta (hasheq 'profile (list (parameters-profile-url status-profile)))
                   'parameter parameters)])
    (if id (hash-set p 'id id) p)))

(define (notification s kind #:base base0 #:timestamp timestamp #:events [events '()] #:events-since [since (length events)]
                      #:status [status #f] #:error [failure #f] #:id [id #f])
  (define base (trimmed base0))
  (define status-entry
    (let ([e (hasheq 'resource (status-parameters s kind #:base base #:events events #:events-since since
                                                  #:status status #:error failure #:id id)
                     'request (hasheq 'method "GET" 'url (format "~a/Subscription/~a/$status" base (or (subscribed-id s) "")))
                     'response (hasheq 'status "200"))])
      (if id (hash-set e 'fullUrl (string-append "urn:uuid:" id)) e)))
  (define resources
    (if (and (eq? (subscribed-content s) 'full-resource) (memq kind '(event-notification query-event)))
        (append*
         (for/list ([e (in-list events)])
           (define r (event-focus e))
           (define type (hash-ref r 'resourceType ""))
           (append
            (if (eq? (event-interaction e) 'delete)
                '()
                (list (hasheq 'fullUrl (reference-of base r)
                              'resource r
                              'request (if (eq? (event-interaction e) 'create)
                                           (hasheq 'method "POST" 'url type)
                                           (hasheq 'method "PUT" 'url (format "~a/~a" type (hash-ref r 'id ""))))
                              'response (hasheq 'status (if (eq? (event-interaction e) 'create) "201" "200")))))
            ;; what is sent with it is as it stands on the server: a read
            (for/list ([a (in-list (event-additional e))])
              (hasheq 'fullUrl (reference-of base a)
                      'resource a
                      'request (hasheq 'method "GET" 'url (format "~a/~a" (hash-ref a 'resourceType "") (hash-ref a 'id "")))
                      'response (hasheq 'status "200"))))))
        '()))
  (hasheq 'resourceType "Bundle"
          'meta (hasheq 'profile (list profile:backport-subscription-notification-r4))
          'type "history"
          'timestamp timestamp
          'entry (cons status-entry resources)))

(module+ test
  (require rackunit)
  (define sub
    (hasheq 'resourceType "Subscription" 'id "admission" 'status "active"
            'criteria "http://hl7.org/SubscriptionTopic/admission"
            '_criteria (hasheq 'extension (list (extension-json ext:backport-filter-criteria "Encounter?patient=Patient/123")))
            'channel (hasheq 'type "rest-hook" 'endpoint "https://example.org/Endpoints/d7" 'payload "application/fhir+json"
                             'header (list "Authorization: Bearer x")
                             '_payload (hasheq 'extension (list (extension-json ext:backport-payload-content "id-only")))
                             'extension (list (extension-json ext:backport-heartbeat-period 86400)
                                              (extension-json ext:backport-max-count 20)))))
  (define s (subscribed-of sub))

  (test-case "what a Subscription asks for"
    (check-equal? s (subscribed "admission" "http://hl7.org/SubscriptionTopic/admission" '("Encounter?patient=Patient/123") "active"
                                "rest-hook" "https://example.org/Endpoints/d7" '("Authorization: Bearer x") "application/fhir+json"
                                'id-only 86400 #f 20))
    (check-true (backport-subscription? sub))
    ;; R4's own subscription, by a search, is not one
    (check-false (backport-subscription? (hash-set sub 'criteria "Observation?code=1234-5")))
    (check-equal? (call-with-values (lambda () (filter-parts "Encounter?patient=Patient/123")) list) '("Encounter" "patient=Patient/123"))
    (check-equal? (call-with-values (lambda () (filter-parts "Encounter")) list) '("Encounter" ""))
    (check-equal? (call-with-values (lambda () (filter-parts "?x=1")) list) '(#f #f)))

  (define encounter (hasheq 'resourceType "Encounter" 'id "e1" 'status "in-progress"))
  (define patient (hasheq 'resourceType "Patient" 'id "p1"))
  (define e2 (event 2 "2020-05-29T11:44:13Z" encounter 'create '()))
  (define (names bundle) (map (lambda (p) (hash-ref p 'name)) (hash-ref (hash-ref (car (hash-ref bundle 'entry)) 'resource) 'parameter)))

  (test-case "a handshake: the status, no event"
    (define b (notification s 'handshake #:base "https://example.org/fhir/" #:timestamp "2020-05-29T11:44:13Z" #:events-since 0))
    (check-equal? (hash-ref b 'type) "history")
    (check-equal? (length (hash-ref b 'entry)) 1)
    (check-equal? (names b) '("subscription" "topic" "status" "type" "events-since-subscription-start"))
    (check-equal? (hash-ref (car (hash-ref b 'entry)) 'request)
                  (hasheq 'method "GET" 'url "https://example.org/fhir/Subscription/admission/$status"))
    (check-equal? (profile-problems status-profile (hash-ref (car (hash-ref b 'entry)) 'resource)) '()))

  (test-case "an event, by what content was asked for"
    (define (made content)
      (notification (struct-copy subscribed s [content content]) 'event-notification #:base "https://example.org/fhir"
                    #:timestamp "2020-05-29T11:44:13Z" #:events (list e2) #:events-since 2))
    (define (event-parts b)
      (map (lambda (p) (hash-ref p 'name))
           (hash-ref (last (hash-ref (hash-ref (car (hash-ref b 'entry)) 'resource) 'parameter)) 'part)))
    (check-equal? (event-parts (made 'empty)) '("event-number" "timestamp"))
    (check-equal? (event-parts (made 'id-only)) '("event-number" "timestamp" "focus"))
    (check-equal? (length (hash-ref (made 'id-only) 'entry)) 1)
    (define full (made 'full-resource))
    (check-equal? (cadr (hash-ref full 'entry))
                  (hasheq 'fullUrl "https://example.org/fhir/Encounter/e1" 'resource encounter
                          'request (hasheq 'method "POST" 'url "Encounter") 'response (hasheq 'status "201")))
    ;; with what the topic sends beside the focus
    (define with-patient
      (notification (struct-copy subscribed s [content 'full-resource]) 'event-notification #:base "https://example.org/fhir"
                    #:timestamp "2020-05-29T11:44:13Z" #:events (list (struct-copy event e2 [additional (list patient)]))))
    (check-equal? (event-parts with-patient) '("event-number" "timestamp" "focus" "additional-context"))
    (check-equal? (caddr (hash-ref with-patient 'entry))
                  (hasheq 'fullUrl "https://example.org/fhir/Patient/p1" 'resource patient
                          'request (hasheq 'method "GET" 'url "Patient/p1") 'response (hasheq 'status "200")))))
