#lang racket/base

;;; tests/subscriptions-test.rkt — a store that notifies (store/subscriptions): a Subscription
;;; written as requested is activated by a handshake; a write is an event of the subscriptions
;;; whose topic and filters it meets, sent with the content asked for; an endpoint that refuses
;;; puts the subscription in error; `$status` and `$events` answer what was kept. Notifications
;;; are captured here in place of an HTTP POST (`#:send`), and each one sent is held to the
;;; backport guide's own profile by the validator.

(module+ test
  (require rackunit racket/file racket/list
           fhir/r4/schemas fhir/spec-package fhir/sd/sd-index fhir/conformance/validate fhir/operation
           fhir/kernel/extension-definition fhir/kernel/parameters-profile
           fhir/subscriptions/backport/extensions fhir/subscriptions/backport/profiles
           fhir/store/fhir-sqlite fhir/store/fhir-engine fhir/store/ig-params fhir/store/subscriptions)

  (define core (spec-package-path "hl7.fhir.r4.core.tgz"))
  (define backport (spec-package-path "inputs/hl7.fhir.uv.subscriptions-backport.r4-1.1.0.tgz"))
  (define dir (make-temporary-directory "subscriptions-~a"))
  (define store (open-fhir-store (build-path dir "store.db")))
  (define catalog (search-params-from-package core #:types '(Patient Encounter Subscription Observation)))

  (define sent '())                       ; (list endpoint headers Bundle), newest first
  (define refuse? #f)
  (define subs
    (make-subscriptions store
                        ;; a topic as FHIR R5 writes one: every create and update of an Encounter
                        #:topics (list (hasheq 'resourceType "SubscriptionTopic"
                                               'url "http://example.org/SubscriptionTopic/admission" 'status "active"
                                               'resourceTrigger (list (hasheq 'resource "Encounter"
                                                                              'supportedInteraction '("create" "update")))))
                        #:base "https://example.org/fhir/"
                        #:catalog catalog
                        #:now (lambda () "2026-12-13T10:00:00Z")
                        #:send (lambda (endpoint headers bundle)
                                 (set! sent (cons (list endpoint headers bundle) sent))
                                 (if refuse? 500 200))))
  ;; write! : resource action -> void   a committed write, then what a server does after one
  (define (write! js action)
    (fhir-update! store js #:search-params catalog)
    (subscriptions-written! subs (hash-ref js 'resourceType) (hash-ref js 'id) action))
  (define (subscription id topic-url content [filter-text "Encounter?patient=Patient/ann"])
    (hasheq 'resourceType "Subscription" 'id id 'status "requested" 'reason "test" 'criteria topic-url
            '_criteria (hasheq 'extension (list (extension-json ext:backport-filter-criteria filter-text)))
            'channel (hasheq 'type "rest-hook" 'endpoint (string-append "https://client.example.org/" id)
                             'header (list "Authorization: Bearer t")
                             'payload "application/fhir+json"
                             '_payload (hasheq 'extension (list (extension-json ext:backport-payload-content content))))))
  (define (status id) (hash-ref (fhir-read store "Subscription" id) 'status))
  (define (kind bundle) (car (parameter-values params:backport-subscription-status-r4 (hash-ref (car (hash-ref bundle 'entry)) 'resource) "type")))
  (define (valid? bundle)
    (parameterize ([current-sd-packages (list backport core)])
      (null? (for/list ([i (in-list (validate-issues bundle #:profiles (list (resolve-sd-raw profile:backport-subscription-notification-r4))))]
                        #:when (equal? (format "~a" (issue-severity i)) "error"))
               i))))

  (test-case "a requested Subscription is activated by a handshake"
    (write! (subscription "s-id" "http://example.org/SubscriptionTopic/admission" "id-only") "create")
    (check-equal? (status "s-id") "active")
    (check-equal? (length sent) 1)
    (check-equal? (take (car sent) 2) '("https://client.example.org/s-id" ("Authorization: Bearer t")))
    (check-equal? (kind (caddr (car sent))) "handshake")
    (check-true (valid? (caddr (car sent))))
    ;; a topic this server does not have; an endpoint that refuses
    (write! (subscription "s-none" "http://example.org/SubscriptionTopic/other" "empty") "create")
    (check-equal? (status "s-none") "error")
    (set! refuse? #t)
    (write! (subscription "s-refused" "http://example.org/SubscriptionTopic/admission" "empty") "create")
    (set! refuse? #f)
    (check-equal? (status "s-refused") "error")
    (write! (subscription "s-full" "http://example.org/SubscriptionTopic/admission" "full-resource") "create")
    (check-equal? (status "s-full") "active"))

  (test-case "a write is an event of the subscriptions whose topic and filters it meets"
    (set! sent '())
    (write! (hasheq 'resourceType "Patient" 'id "ann") "create")                     ; no topic's type
    (check-equal? sent '())
    (write! (hasheq 'resourceType "Encounter" 'id "e-bob" 'status "in-progress"
                    'class (hasheq 'code "IMP") 'subject (hasheq 'reference "Patient/bob"))
            "create")                                                               ; another patient's
    (check-equal? sent '())
    (define encounter (hasheq 'resourceType "Encounter" 'id "e-ann" 'status "in-progress"
                              'class (hasheq 'code "IMP") 'subject (hasheq 'reference "Patient/ann")))
    (write! encounter "create")
    (check-equal? (sort (map car sent) string<?) '("https://client.example.org/s-full" "https://client.example.org/s-id"))
    (for ([s (in-list sent)])
      (check-equal? (kind (caddr s)) "event-notification")
      (check-true (valid? (caddr s))))
    (define (to id) (caddr (findf (lambda (s) (regexp-match? (regexp (string-append id "$")) (car s))) sent)))
    ;; id-only: the status alone, its event naming the focus; full-resource: the Encounter follows
    (check-equal? (length (hash-ref (to "s-id") 'entry)) 1)
    (check-equal? (hash-ref (hash-ref (cadr (hash-ref (to "s-full") 'entry)) 'resource) 'id) "e-ann")
    (check-equal? (hash-ref (cadr (hash-ref (to "s-full") 'entry)) 'fullUrl) "https://example.org/fhir/Encounter/e-ann")
    ;; a second event takes the next number
    (write! (hash-set encounter 'status "finished") "update")
    (check-equal? (parameter-values params:backport-subscription-status-r4
                                    (hash-ref (car (hash-ref (to "s-id") 'entry)) 'resource) "events-since-subscription-start")
                  '("2"))
    ;; a delete is no event of a topic that does not list it
    (define before (length sent))
    (subscriptions-written! subs "Encounter" "e-ann" "delete")
    (check-equal? (length sent) before))

  (test-case "$status and $events"
    (define s (subscription-status subs "s-id"))
    (check-equal? (profile-problems params:backport-subscription-status-r4 s) '())
    (check-equal? (parameter-values params:backport-subscription-status-r4 s "type") '("query-status"))
    (check-equal? (parameter-values params:backport-subscription-status-r4 s "status") '("active"))
    (check-equal? (parameter-values params:backport-subscription-status-r4 s "events-since-subscription-start") '("2"))
    (check-false (subscription-status subs "nobody"))
    (define events (subscription-events subs "s-id"))
    (check-equal? (kind events) "query-event")
    (check-true (valid? events))
    (check-equal? (length (filter (lambda (p) (equal? (hash-ref p 'name) "notification-event"))
                                  (hash-ref (hash-ref (car (hash-ref events 'entry)) 'resource) 'parameter)))
                  2)
    (check-equal? (length (filter (lambda (p) (equal? (hash-ref p 'name) "notification-event"))
                                  (hash-ref (hash-ref (car (hash-ref (subscription-events subs "s-id" 2 2) 'entry)) 'resource) 'parameter)))
                  1))

  (test-case "the guide's operations, as operations"
    (define ops (subscription-operations subs))
    (define $status (car ops))
    (define $events (cadr ops))
    (define sub (fhir-read store "Subscription" "s-id"))
    ;; of the one it is asked of; of those named; of all, narrowed by status
    (define one ($status sub))
    (check-equal? (hash-ref one 'type) "searchset")
    (check-equal? (map (lambda (e) (hash-ref e 'fullUrl)) (hash-ref one 'entry)) '("https://example.org/fhir/Subscription/s-id/$status"))
    (check-equal? (length (hash-ref ($status #:id '("s-id" "s-full" "nobody")) 'entry)) 2)
    (check-equal? (length (hash-ref ($status #:status "error") 'entry)) 2)
    (check-equal? (length (hash-ref ($status) 'entry)) 4)
    (check-equal? (kind ($events sub #:eventsSinceNumber "2")) "query-event")
    (check-exn exn:fail:operation? (lambda () ($events))))

  (test-case "a transaction's writes are events too"
    (set! sent '())
    (define e (hasheq 'resourceType "Encounter" 'id "e-ann-3" 'status "planned"
                      'class (hasheq 'code "AMB") 'subject (hasheq 'reference "Patient/ann")))
    (fhir-update! store e #:search-params catalog)
    (bundle-written! subs
                     (hasheq 'resourceType "Bundle" 'type "transaction"
                             'entry (list (hasheq 'resource e 'request (hasheq 'method "PUT" 'url "Encounter/e-ann-3"))
                                          (hasheq 'request (hasheq 'method "GET" 'url "Patient/ann"))))
                     (hasheq 'resourceType "Bundle" 'type "transaction-response"
                             'entry (list (hasheq 'response (hasheq 'status "200" 'location "Encounter/e-ann-3/_history/1"))
                                          (hasheq 'response (hasheq 'status "200")))))
    (check-equal? (length sent) 2))

  (test-case "an endpoint that stops answering puts the subscription in error"
    (set! refuse? #t)
    (write! (hasheq 'resourceType "Encounter" 'id "e-ann-2" 'status "planned"
                    'class (hasheq 'code "AMB") 'subject (hasheq 'reference "Patient/ann"))
            "create")
    (set! refuse? #f)
    (check-equal? (status "s-id") "error")
    (check-equal? (status "s-full") "error"))

  (delete-directory/files dir))
