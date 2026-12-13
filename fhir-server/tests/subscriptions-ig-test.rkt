#lang racket/base

;;; tests/subscriptions-ig-test.rkt — a server generated from a guide, given topics, notifies: over
;;; its HTTP layer (`answer`, no socket) a Subscription POSTed as requested comes back active after
;;; its handshake, an Encounter POSTed for the subscribed patient is notified, one in a
;;; transaction too, and the backport guide's `$status` and `$events` answer. Notifications are
;;; captured in place of the HTTP POST a server makes.

(module+ test
  (require rackunit racket/file racket/list racket/string json
           fhir/store/fhir-sqlite fhir/store/ig-server fhir/store/subscriptions
           (only-in fhir/http/server answer response-status response-body)
           fhir/kernel/extension-definition fhir/subscriptions/backport/extensions
           fsh/project)

  (define dir (make-temporary-directory "subscriptions-ig-~a"))
  (define guide (build-path dir "guide"))
  (make-directory* guide)
  (display-to-file "id: example.admissions\ncanonical: http://example.org/admissions\nname: Admissions\nversion: 0.1.0\nfhirVersion: 4.0.1\nstatus: draft\n"
                   (build-path guide "sushi-config.yaml"))
  (display-to-file
   (string-append
    "RuleSet: Serves(type)\n* rest.resource[+].type = #{type}\n"
    "* rest.resource[=].interaction[+].code = #read\n* rest.resource[=].interaction[+].code = #create\n"
    "* rest.resource[=].interaction[+].code = #update\n* rest.resource[=].interaction[+].code = #search-type\n\n"
    "Instance: admissions-server\nInstanceOf: CapabilityStatement\nUsage: #definition\n"
    "* status = #draft\n* date = \"2026-12-13\"\n* kind = #requirements\n* fhirVersion = #4.0.1\n* format = #json\n"
    "* rest.mode = #server\n* rest.interaction.code = #transaction\n"
    "* insert Serves(Patient)\n* insert Serves(Encounter)\n* insert Serves(Subscription)\n")
   (build-path guide "server.fsh"))
  (define project (compile-project guide))
  (define tgz (build-path dir "admissions.tgz"))
  (void (pack-project! project tgz))

  (define sent '())
  (define srv
    (make-ig-server (open-fhir-store (build-path dir "admissions.db")) tgz
                    #:url "https://example.org/fhir"
                    #:topics (list (hasheq 'resourceType "SubscriptionTopic" 'url "http://example.org/SubscriptionTopic/admission"
                                               'status "active"
                                               'resourceTrigger (list (hasheq 'resource "Encounter" 'supportedInteraction '("create" "update")))))
                    #:send-notification (lambda (endpoint headers bundle) (set! sent (cons (cons endpoint bundle) sent)) 200)))
  (define app (ig-server-app srv))
  (define host '(("host" . "example.org") ("content-type" . "application/fhir+json")))
  (define (ask method target [body #f])
    (define r (answer app method target host (if body (jsexpr->string body) "")))
    (values (response-status r) (with-handlers ([exn:fail? (lambda (_) #f)]) (bytes->jsexpr (response-body r)))))
  (define (id-of js) (hash-ref js 'id))
  (define (kinds) (for/list ([s (in-list (reverse sent))])
                    (for/first ([p (in-list (hash-ref (hash-ref (car (hash-ref (cdr s) 'entry)) 'resource) 'parameter))]
                                #:when (equal? (hash-ref p 'name) "type"))
                      (hash-ref p 'valueCode))))

  (define-values (_ps patient) (ask "POST" "/Patient" (hasheq 'resourceType "Patient" 'active #t)))
  (define subject (hasheq 'reference (string-append "Patient/" (id-of patient))))
  (define-values (status-created subscription)
    (ask "POST" "/Subscription"
         (hasheq 'resourceType "Subscription" 'status "requested" 'reason "admissions of one patient"
                 'criteria "http://example.org/SubscriptionTopic/admission"
                 '_criteria (hasheq 'extension (list (extension-json ext:backport-filter-criteria
                                                                     (string-append "Encounter?patient=Patient/" (id-of patient)))))
                 'channel (hasheq 'type "rest-hook" 'endpoint "https://client.example.org/hook" 'payload "application/fhir+json"
                                  '_payload (hasheq 'extension (list (extension-json ext:backport-payload-content "full-resource")))))))
  (define sid (id-of subscription))

  (test-case "activated by its handshake"
    (check-equal? status-created 201)
    (check-equal? (kinds) '("handshake"))
    (define-values (_s stored) (ask "GET" (string-append "/Subscription/" sid)))
    (check-equal? (hash-ref stored 'status) "active"))

  (test-case "a write over HTTP, and one in a transaction, are notified"
    (define (encounter) (hasheq 'resourceType "Encounter" 'status "in-progress" 'class (hasheq 'code "IMP") 'subject subject))
    (define-values (s1 _e1) (ask "POST" "/Encounter" (encounter)))
    (check-equal? s1 201)
    (define-values (s2 _e2) (ask "POST" "/Encounter" (hash-set (encounter) 'subject (hasheq 'reference "Patient/another"))))
    (check-equal? s2 201)
    (check-equal? (kinds) '("handshake" "event-notification"))
    (check-equal? (car (car sent)) "https://client.example.org/hook")
    (check-equal? (hash-ref (hash-ref (cadr (hash-ref (cdr (car sent)) 'entry)) 'resource) 'resourceType) "Encounter")
    (define-values (s3 _r3)
      (ask "POST" "/" (hasheq 'resourceType "Bundle" 'type "transaction"
                              'entry (list (hasheq 'resource (encounter) 'request (hasheq 'method "POST" 'url "Encounter"))))))
    (check-equal? s3 200)
    (check-equal? (kinds) '("handshake" "event-notification" "event-notification")))

  (test-case "$status and $events, served on the guide's own definitions"
    (define-values (s status) (ask "GET" (string-append "/Subscription/" sid "/$status")))
    (check-equal? s 200)
    (check-equal? (hash-ref status 'type) "searchset")
    (define parameters (hash-ref (hash-ref (car (hash-ref status 'entry)) 'resource) 'parameter))
    (check-equal? (for/first ([p (in-list parameters)] #:when (equal? (hash-ref p 'name) "events-since-subscription-start")) (hash-ref p 'valueString))
                  "2")
    (define-values (se events) (ask "GET" (string-append "/Subscription/" sid "/$events")))
    (check-equal? se 200)
    (check-equal? (length (hash-ref events 'entry)) 3)                       ; the status, and each event's Encounter
    (define-values (sa all) (ask "GET" "/Subscription/$status"))
    (check-equal? (length (hash-ref all 'entry)) 1))

  ;; A guide that says nothing of subscriptions, served with a topic FHIR R5 publishes: what the
  ;; server then does is what the backport guide's OWN requirement statement asks (generated from
  ;; its package), and what it advertises is what the guide's published example server advertises.
  (test-case "a server given topics meets the backport guide's own statement"
    (define plain (build-path dir "plain"))
    (make-directory* plain)
    (display-to-file "id: example.plain\ncanonical: http://example.org/plain\nname: Plain\nversion: 0.1.0\nfhirVersion: 4.0.1\nstatus: draft\n"
                     (build-path plain "sushi-config.yaml"))
    (display-to-file
     (string-append
      "Instance: plain-server\nInstanceOf: CapabilityStatement\nUsage: #definition\n"
      "* status = #draft\n* date = \"2026-12-13\"\n* kind = #requirements\n* fhirVersion = #4.0.1\n* format = #json\n"
      "* rest.mode = #server\n* rest.resource[+].type = #Encounter\n"
      "* rest.resource[=].interaction[+].code = #read\n* rest.resource[=].interaction[+].code = #create\n")
     (build-path plain "server.fsh"))
    (define plain-tgz (build-path dir "plain.tgz"))
    (void (pack-project! (compile-project plain) plain-tgz))
    (define admission
      (call-with-input-file (build-path (collection-path "fhir" "tests") "vendor" "subscription-topics" "SubscriptionTopic-admission.json")
        read-json))
    (define with-topic
      (make-ig-server (open-fhir-store (build-path dir "plain.db")) plain-tgz #:url "https://example.org/fhir"
                      #:topics (list admission) #:send-notification (lambda (endpoint headers bundle) 200)))
    (define without (make-ig-server (open-fhir-store (build-path dir "plain-2.db")) plain-tgz))
    (define (metadata srv)
      (bytes->jsexpr (response-body (answer (ig-server-app srv) "GET" "/metadata" host ""))))
    (define (resource-of statement type)
      (findf (lambda (r) (equal? (hash-ref r 'type) type)) (hash-ref (car (hash-ref statement 'rest)) 'resource)))
    ;; without topics the guide's statement is all there is
    (check-false (resource-of (metadata without) "Subscription"))
    (check-equal? (ig-server-heartbeat! without) 0)
    ;; with one: Subscription is served as the backport statement asks, the statement says which
    ;; requirement it instantiates and names the topic by the guide's extension — the shape of
    ;; the guide's published example server (r4-capabilitystatement-example-server)
    (define statement (metadata with-topic))
    (define backport "http://hl7.org/fhir/uv/subscriptions-backport/CapabilityStatement/backport-subscription-server-r4")
    (check-not-false (member backport (hash-ref statement 'instantiates)))
    (define sub (resource-of statement "Subscription"))
    (check-equal? (sort (map (lambda (i) (hash-ref i 'code)) (hash-ref sub 'interaction)) string<?)
                  '("create" "delete" "read" "search-type" "update"))        ; searched: it names search parameters
    (check-equal? (extension-values sub ext:capabilitystatement-subscriptiontopic-canonical)
                  (list (hash-ref admission 'url)))
    (check-equal? (sort (map (lambda (o) (hash-ref o 'name)) (hash-ref sub 'operation)) string<?) '("$events" "$status"))
    ;; the search parameters that statement names are searched: the core's, and the guide's own
    (check-equal? (sort (map (lambda (p) (hash-ref p 'name)) (hash-ref sub 'searchParam)) string<?) '("status" "url"))
    ;; what the statement asks and this server does not do is a gap, by its name
    (check-equal? (for/list ([g (in-list (ig-server-gaps with-topic))] #:when (equal? (gap-type g) "Subscription"))
                    (list (gap-what g) (gap-name g)))
                  '((operation "$get-ws-binding-token")))
    ;; and it works: a subscription to the published topic, filtered as the topic allows
    (define r
      (answer (ig-server-app with-topic) "POST" "/Subscription" host
              (jsexpr->string
               (hasheq 'resourceType "Subscription" 'status "requested" 'reason "admissions" 'criteria (hash-ref admission 'url)
                       '_criteria (hasheq 'extension (list (extension-json ext:backport-filter-criteria "Encounter?patient=Patient/p1")))
                       'channel (hasheq 'type "rest-hook" 'endpoint "https://client.example.org/hook" 'payload "application/fhir+json")))))
    (check-equal? (response-status r) 201)
    (define-values (found-status found)
      (let ([a (answer (ig-server-app with-topic) "GET" "/Subscription?status=active" host "")])
        (values (response-status a) (bytes->jsexpr (response-body a)))))
    (check-equal? found-status 200)
    (check-equal? (length (hash-ref found 'entry '())) 1))

  (delete-directory/files dir))
