#lang racket/base

;;; store/subscriptions.rkt — a store that notifies: topic-based subscriptions over the SQLite store,
;;; as the Subscriptions R5 Backport guide has them for FHIR R4. What a Subscription asks for and
;;; what a notification Bundle is are the foundation's (fhir/subscriptions/notification, over the
;;; guide's generated definitions); this module is the server's part: WHICH write is an event of a
;;; topic, and what happens then.
;;;
;;; A Topic is (topic url types interactions)
;;;   url          : string             its canonical: what a Subscription's `criteria` names
;;;   types        : (listof string)    the resource types whose writes are its events
;;;   interactions : (listof string)    of "create" "update" "delete"
;;; R4 has no SubscriptionTopic resource: the guide leaves a server's topics to the server ("the
;;; topics a server supports are advertised out of band", and by a CapabilityStatement extension),
;;; so they are given when the Subscriptions is made.
;;;
;;; The rules (the guide's "Topic-Based Subscription Components" and "Notifications"):
;;;   - A Subscription written as `requested` is ACTIVATED: a handshake notification is sent to
;;;     its endpoint; answered 2xx, the Subscription is stored `active`; anything else — no topic
;;;     of that canonical here, a channel other than rest-hook, an endpoint that refuses or cannot
;;;     be reached — and it is stored `error`.
;;;   - A write of another resource is an EVENT of every active Subscription whose topic has the
;;;     resource's type and the interaction, and each of whose filters (`Type?search`) the
;;;     resource meets — asked of the store's own search, as a search for that one resource. The
;;;     event takes the subscription's next number and is sent, alone, with the content asked
;;;     for (empty, id-only, full-resource). A notification that is not answered 2xx puts the
;;;     Subscription in `error`.
;;;   - `$status` answers a subscription's status as a notification's first entry does; `$events`
;;;     the events kept for it, as a `query-event` notification.
;;;
;;; Kept in the process, not in the store: each subscription's events and their count (a server
;;; started again counts from 1: said in the manual's Limits). Not done: heartbeats (nothing
;;; here runs on a clock), `max-count` batching, the websocket, email and message channels, a
;;; deleted resource held to a filter with a search (it is no longer there to be searched: such a
;;; delete is no event), retries.

(require racket/contract racket/list racket/port racket/string json
         net/url net/http-client net/uri-codec
         fhir/subscriptions/notification fhir/operation
         (only-in fhir/subscriptions/backport/operations status-definition events-definition)
         "fhir-sqlite.rkt" "fhir-engine.rkt")

(provide (struct-out topic)
         (contract-out
          ;; make-subscriptions : store #:topics #:base [#:send #:catalog #:now] -> Subscriptions
          ;;   send : endpoint headers Bundle -> status   (default: an HTTP POST of the Bundle as JSON)
          [make-subscriptions (->* (fhir-store? #:topics (listof topic?) #:base string?)
                                   (#:send (-> string? (listof string?) hash? any/c) #:catalog (or/c hash? #f)
                                    #:now (-> string?))
                                   subscriptions?)]
          [subscriptions? (-> any/c boolean?)]
          ;; subscriptions-written! : Subscriptions type id action -> void   after a committed write
          [subscriptions-written! (-> subscriptions? string? string? string? void?)]
          ;; subscription-status : Subscriptions id -> Parameters | #f   `$status`
          [subscription-status (-> subscriptions? string? (or/c hash? #f))]
          ;; subscription-events : Subscriptions id [low high] -> Bundle | #f   `$events`
          [subscription-events (->* (subscriptions? string?) ((or/c exact-nonnegative-integer? #f) (or/c exact-nonnegative-integer? #f))
                                    (or/c hash? #f))]
          [rest-hook-send (-> string? (listof string?) hash? exact-integer?)]
          ;; subscription-operations : Subscriptions -> (listof operation)   `$status` and `$events`
          ;; on the backport guide's own OperationDefinitions (generated), over this state
          [subscription-operations (-> subscriptions? (listof operation?))]
          ;; bundle-written! : Subscriptions request-Bundle response-Bundle -> void   after a
          ;; committed transaction or batch: each entry that wrote
          [bundle-written! (-> subscriptions? hash? hash? void?)]))

(struct topic (url types interactions) #:transparent)
;; log : mutable hash  subscription id -> (listof Event), newest first
(struct subscriptions (store topics base send catalog now log))

(define (instant-now)
  (define d (seconds->date (current-seconds) #f))
  (define (two n) (if (< n 10) (format "0~a" n) (number->string n)))
  (format "~a-~a-~aT~a:~a:~aZ" (date-year d) (two (date-month d)) (two (date-day d))
          (two (date-hour d)) (two (date-minute d)) (two (date-second d))))

;; rest-hook-send : endpoint headers Bundle -> status   0 when the endpoint cannot be reached
(define (rest-hook-send endpoint headers bundle)
  (with-handlers ([exn:fail? (lambda (_) 0)])
    (define u (string->url endpoint))
    (define ssl? (equal? (url-scheme u) "https"))
    (define path (let ([s (url->string (struct-copy url u [scheme #f] [host #f] [port #f] [user #f]))]) (if (string=? s "") "/" s)))
    (define-values (status _headers in)
      (http-sendrecv (url-host u) path #:ssl? ssl? #:port (or (url-port u) (if ssl? 443 80)) #:method "POST"
                     #:headers (cons "Content-Type: application/fhir+json" headers)
                     #:data (jsexpr->bytes bundle)))
    (port->string in)
    (let ([m (regexp-match #rx#"^[^ ]+ ([0-9]+)" status)]) (if m (string->number (bytes->string/utf-8 (cadr m))) 0))))

(define (make-subscriptions store #:topics topics #:base base #:send [send rest-hook-send] #:catalog [catalog #f]
                            #:now [now instant-now])
  (subscriptions store topics (regexp-replace #rx"/+$" base "") send catalog now (make-hash)))

(define (events-of subs id) (hash-ref (subscriptions-log subs) id '()))
(define (topic-of subs url) (findf (lambda (t) (equal? (topic-url t) url)) (subscriptions-topics subs)))

;; stored! : Subscriptions Subscription status -> void   the Subscription stored with that status
;; (the engine's own write: no event of its own)
(define (stored! subs sub status)
  (define js (hash-set sub 'status status))
  (if (subscriptions-catalog subs)
      (fhir-update! (subscriptions-store subs) js #:search-params (subscriptions-catalog subs))
      (fhir-update! (subscriptions-store subs) js))
  (void))

(define (ok? status) (and (exact-integer? status) (<= 200 status 299)))

;; sent? : Subscriptions Subscribed Bundle -> boolean
(define (sent? subs s bundle)
  (ok? (with-handlers ([exn:fail? (lambda (_) 0)])
         ((subscriptions-send subs) (subscribed-endpoint s) (subscribed-headers s) bundle))))

;; activate! : Subscriptions Subscription -> void
(define (activate! subs sub)
  (define s (subscribed-of sub))
  (define handshake
    (notification s 'handshake #:base (subscriptions-base subs) #:timestamp ((subscriptions-now subs)) #:events-since 0))
  (stored! subs sub
           (if (and (topic-of subs (subscribed-topic s))
                    (equal? (subscribed-channel s) "rest-hook")
                    (subscribed-endpoint s)
                    (sent? subs s handshake))
               "active"
               "error")))

;; query-of : string -> (listof (cons name value))   a filter's search, as the engine takes one
(define (query-of q)
  (for/list ([kv (in-list (string-split q "&"))] #:when (regexp-match? #rx"=" kv))
    (define i (caar (regexp-match-positions #rx"=" kv)))
    (cons (uri-decode (substring kv 0 i)) (uri-decode (substring kv (add1 i))))))

;; meets? : Subscriptions filter type id action -> boolean   the written resource is the filter's
(define (meets? subs f type id action)
  (define-values (ftype query) (filter-parts f))
  (cond [(not (equal? ftype type)) #f]
        [(string=? query "") #t]
        [(equal? action "delete") #f]
        [else
         (define params (cons (cons "_id" id) (query-of query)))
         (pair? (with-handlers ([exn:fail? (lambda (_) '())])
                  (if (subscriptions-catalog subs)
                      (fhir-search (subscriptions-store subs) type params #:search-params (subscriptions-catalog subs))
                      (fhir-search (subscriptions-store subs) type params))))]))

(define (active-subscriptions subs)
  (filter (lambda (r) (and (backport-subscription? r) (equal? (hash-ref r 'status #f) "active")))
          (with-handlers ([exn:fail? (lambda (_) '())]) (fhir-search (subscriptions-store subs) "Subscription" '()))))

(define (subscriptions-written! subs type id action)
  (define store (subscriptions-store subs))
  (cond
    [(equal? type "Subscription")
     (define sub (and (not (equal? action "delete")) (fhir-read store type id)))
     (when (and sub (backport-subscription? sub) (equal? (hash-ref sub 'status #f) "requested"))
       (activate! subs sub))]
    [else
     (for ([sub (in-list (active-subscriptions subs))])
       (define s (subscribed-of sub))
       (define t (topic-of subs (subscribed-topic s)))
       (when (and t (member type (topic-types t)) (member action (topic-interactions t))
                  (for/and ([f (in-list (subscribed-filters s))]) (meets? subs f type id action)))
         (define focus (or (and (not (equal? action "delete")) (fhir-read store type id))
                           (hasheq 'resourceType type 'id id)))
         (define e (event (add1 (length (events-of subs (subscribed-id s)))) ((subscriptions-now subs)) focus
                          (string->symbol action) '()))
         (hash-set! (subscriptions-log subs) (subscribed-id s) (cons e (events-of subs (subscribed-id s))))
         (unless (sent? subs s (notification s 'event-notification #:base (subscriptions-base subs)
                                             #:timestamp (event-timestamp e) #:events (list e)
                                             #:events-since (event-number e)))
           (stored! subs sub "error"))))])
  (void))

(define (stored-subscription subs id)
  (define sub (fhir-read (subscriptions-store subs) "Subscription" id))
  (and sub (backport-subscription? sub) sub))

(define (subscription-status subs id)
  (define sub (stored-subscription subs id))
  (and sub (status-parameters (subscribed-of sub) 'query-status #:base (subscriptions-base subs)
                              #:events-since (length (events-of subs id)))))

(define (subscription-events subs id [low #f] [high #f])
  (define sub (stored-subscription subs id))
  (define all (reverse (events-of subs id)))
  (and sub
       (notification (subscribed-of sub) 'query-event #:base (subscriptions-base subs) #:timestamp ((subscriptions-now subs))
                     #:events (filter (lambda (e) (and (or (not low) (>= (event-number e) low)) (or (not high) (<= (event-number e) high))))
                                      all)
                     #:events-since (length all))))

;; ---- the guide's operations ---------------------------------------------------------------------------
;; `$status`: of the Subscription it is asked of, or (at the type) of those named by `id`, else of
;; every topic-based subscription, narrowed by `status` — a searchset of status Parameters.
;; `$events`: the events kept for one, between `eventsSinceNumber` and `eventsUntilNumber`.
(define (inputs in name) (let ([v (hash-ref in name '())]) (if (list? v) v (list v))))

(define (subscription-operations subs)
  (define (number-of in name)
    (define v (input in name))
    (and (string? v) (string->number v)))
  (define status
    (make-operation
     status-definition
     (lambda (in subject)
       (define ids
         (cond [(hash? subject) (list (hash-ref subject 'id ""))]
               [(pair? (inputs in "id")) (filter string? (inputs in "id"))]
               [else (for/list ([r (in-list (with-handlers ([exn:fail? (lambda (_) '())])
                                              (fhir-search (subscriptions-store subs) "Subscription" '())))]
                                #:when (backport-subscription? r))
                       (hash-ref r 'id ""))]))
       (define wanted (filter string? (inputs in "status")))
       (hasheq 'resourceType "Bundle" 'type "searchset"
               'entry (for*/list ([id (in-list ids)]
                                  [p (in-value (subscription-status subs id))]
                                  #:when (and p (or (null? wanted)
                                                    (for/or ([e (in-list (hash-ref p 'parameter))])
                                                      (and (equal? (hash-ref e 'name) "status") (member (hash-ref e 'valueCode #f) wanted))))))
                        (hasheq 'fullUrl (format "~a/Subscription/~a/$status" (subscriptions-base subs) id)
                                'resource p
                                'search (hasheq 'mode "match")))))
     #:subject #f))
  (define events
    (make-operation
     events-definition
     (lambda (in subject)
       (or (and (hash? subject)
                (subscription-events subs (hash-ref subject 'id "") (number-of in "eventsSinceNumber") (number-of in "eventsUntilNumber")))
           (operation-error "not-found" "$events: a topic-based Subscription is expected")))
     #:subject #f))
  (list status events))

(define (bundle-written! subs request response)
  (define (entries b) (let ([es (hash-ref b 'entry '())]) (if (list? es) es '())))
  (for ([req (in-list (entries request))] [res (in-list (entries response))])
    (define method (hash-ref (let ([r (hash-ref req 'request #f)]) (if (hash? r) r (hasheq))) 'method #f))
    (define location (hash-ref (let ([r (hash-ref res 'response #f)]) (if (hash? r) r (hasheq))) 'location #f))
    (define url (hash-ref (let ([r (hash-ref req 'request #f)]) (if (hash? r) r (hasheq))) 'url #f))
    (define where (or (and (string? location) (regexp-match #rx"^([A-Za-z]+)/([^/]+)" location))
                      (and (string? url) (regexp-match #rx"^([A-Za-z]+)/([^/?]+)$" url))))
    (define action (case method [("POST") "create"] [("PUT" "PATCH") "update"] [("DELETE") "delete"] [else #f]))
    (when (and where action)
      (subscriptions-written! subs (cadr where) (caddr where) action))))

