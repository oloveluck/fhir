#lang racket/base

;;; tests/subscription-topics-test.rkt — a server's topics are SubscriptionTopic resources as FHIR
;;; R5 writes them, and here the topic is one R5 PUBLISHES (its `admission` example, vendored in the
;;; foundation's tests/vendor/subscription-topics): an encounter that was not in progress and now
;;; is. Held: which writes are its events (the criteria of the version before and after, its
;;; FHIRPath criteria), what a subscriber may filter by, what is sent with the focus (the topic's
;;; notification shape), and heartbeats.

(module+ test
  (require rackunit racket/file racket/list json
           fhir/r4/schemas fhir/spec-package
           fhir/kernel/extension-definition fhir/kernel/parameters-profile
           fhir/subscriptions/backport/extensions fhir/subscriptions/backport/profiles
           fhir/store/fhir-sqlite fhir/store/fhir-engine fhir/store/ig-params fhir/store/subscriptions)

  (define admission
    (call-with-input-file (build-path (collection-path "fhir" "tests") "vendor" "subscription-topics" "SubscriptionTopic-admission.json")
      read-json))
  (define topic-url (hash-ref admission 'url))
  (define core (spec-package-path "hl7.fhir.r4.core.tgz"))
  (define dir (make-temporary-directory "topics-~a"))
  (define store (open-fhir-store (build-path dir "store.db")))
  (define catalog (search-params-from-package core #:types '(Patient Encounter Subscription)))

  (define sent '())                       ; (list endpoint Bundle), newest first
  (define clock 1000)
  (define subs
    (make-subscriptions store #:topics (list admission) #:base "https://example.org/fhir" #:catalog catalog
                        #:now (lambda () "2026-12-13T10:00:00Z")
                        #:clock (lambda () clock)
                        #:send (lambda (endpoint headers bundle) (set! sent (cons (list endpoint bundle) sent)) 200)))
  (define (write! js action)
    (fhir-update! store js #:search-params catalog)
    (subscriptions-written! subs (hash-ref js 'resourceType) (hash-ref js 'id) action))
  (define (subscription id filter-text #:heartbeat [heartbeat #f])
    (define channel
      (hasheq 'type "rest-hook" 'endpoint (string-append "https://client.example.org/" id)
              'payload "application/fhir+json"
              '_payload (hasheq 'extension (list (extension-json ext:backport-payload-content "full-resource")))))
    (hasheq 'resourceType "Subscription" 'id id 'status "requested" 'reason "test" 'criteria topic-url
            '_criteria (hasheq 'extension (list (extension-json ext:backport-filter-criteria filter-text)))
            'channel (if heartbeat
                         (hash-set channel 'extension (list (extension-json ext:backport-heartbeat-period heartbeat)))
                         channel)))
  (define (status id) (hash-ref (fhir-read store "Subscription" id) 'status))
  (define (kinds) (for/list ([s (in-list (reverse sent))])
                    (car (parameter-values params:backport-subscription-status-r4
                                           (hash-ref (car (hash-ref (cadr s) 'entry)) 'resource) "type"))))
  (define (encounter id status)
    (hasheq 'resourceType "Encounter" 'id id 'status status 'class (hasheq 'code "IMP")
            'subject (hasheq 'reference "Patient/ann")))

  (test-case "a topic that cannot be served is refused when the server is made"
    (check-exn #rx"a topic is a SubscriptionTopic resource"
               (lambda () (make-subscriptions store #:topics (list (hasheq 'resourceType "Basic")) #:base "http://x")))
    (check-equal? (subscriptions-topic-urls subs) (list topic-url)))

  (test-case "a subscriber filters by what the topic lets it filter by"
    (write! (hasheq 'resourceType "Patient" 'id "ann" 'name (list (hasheq 'family "Lovelace"))) "create")
    (write! (subscription "by-patient" "Encounter?patient=Patient/ann" #:heartbeat 60) "create")
    (check-equal? (status "by-patient") "active")
    ;; the published topic's `canFilterBy` names `patient` alone
    (write! (subscription "by-status" "Encounter?status=planned") "create")
    (check-equal? (status "by-status") "error")
    (check-equal? (kinds) '("handshake")))

  (test-case "an admission: not in progress before, in progress now"
    (set! sent '())
    (write! (encounter "e1" "planned") "create")              ; `current` (status=in-progress) fails
    (check-equal? sent '())
    (write! (encounter "e1" "in-progress") "update")          ; planned -> in-progress
    (check-equal? (kinds) '("event-notification"))
    (write! (hash-set (encounter "e1" "in-progress") 'priority (hasheq 'text "urgent")) "update")
    (check-equal? (length sent) 1)                            ; it was in progress already
    (write! (encounter "e1" "finished") "update")
    (check-equal? (length sent) 1)
    ;; created in progress: for a create the `previous` test is what the topic says (it passes)
    (write! (encounter "e2" "in-progress") "create")
    (check-equal? (length sent) 2)
    ;; a PUT that makes the resource is a create, however it was sent
    (write! (encounter "e3" "in-progress") "update")
    (check-equal? (length sent) 3))

  (test-case "what the topic's notification shape includes is sent with the focus"
    (define bundle (cadr (car sent)))
    (define resources (for/list ([e (in-list (cdr (hash-ref bundle 'entry)))]) (hash-ref e 'resource)))
    (check-equal? (map (lambda (r) (hash-ref r 'resourceType)) resources) '("Encounter" "Patient"))
    (check-equal? (hash-ref (cadr resources) 'id) "ann")
    ;; and the status names it as additional context
    (define event (car (filter (lambda (p) (equal? (hash-ref p 'name) "notification-event"))
                               (hash-ref (hash-ref (car (hash-ref bundle 'entry)) 'resource) 'parameter))))
    (check-equal? (for/list ([part (in-list (hash-ref event 'part))] #:when (equal? (hash-ref part 'name) "additional-context"))
                    (hash-ref (hash-ref part 'valueReference) 'reference))
                  '("https://example.org/fhir/Patient/ann")))

  (test-case "a heartbeat, when the period has passed since anything was sent"
    (set! sent '())
    (check-equal? (subscriptions-heartbeat! subs) 0)          ; an event was just sent
    (set! clock (+ clock 59))
    (check-equal? (subscriptions-heartbeat! subs) 0)
    (set! clock (+ clock 1))
    (check-equal? (subscriptions-heartbeat! subs) 1)
    (check-equal? (kinds) '("heartbeat"))
    (check-equal? (parameter-values params:backport-subscription-status-r4
                                    (hash-ref (car (hash-ref (cadr (car sent)) 'entry)) 'resource)
                                    "events-since-subscription-start")
                  '("3"))
    (check-equal? (subscriptions-heartbeat! subs) 0)          ; and not again until the next period
    (set! clock (+ clock 60))
    (check-equal? (subscriptions-heartbeat! subs) 1))

  (delete-directory/files dir))
