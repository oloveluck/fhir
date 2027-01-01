#lang racket/base

;;; store/subscriptions.rkt — a store that notifies: topic-based subscriptions over the SQLite store,
;;; as the Subscriptions R5 Backport guide has them for FHIR R4. What a Subscription asks for and
;;; what a notification Bundle is are the foundation's (fhir/subscriptions/notification), a topic
;;; is the resource FHIR R5 defines (fhir/subscriptions/topic), and every code named here is one
;;; of the guide's generated code sets (fhir/subscriptions/backport/codes: a code its value set
;;; lacks does not compile). This module is the server's part: WHICH write is an event of a
;;; topic, and what happens then.
;;;
;;; R4 has no SubscriptionTopic resource: the guide leaves how a server holds its topics to the
;;; server (it advertises them by a CapabilityStatement extension). They are given here as the
;;; standard writes a topic, R5's SubscriptionTopic, when the Subscriptions is made.
;;;
;;; The rules (the guide's "Topic-Based Subscription Components" and "Notifications"; R5's
;;; SubscriptionTopic for what a topic says):
;;;   - A Subscription written as `requested` is ACTIVATED: a handshake notification is sent to
;;;     its endpoint; answered 2xx, the Subscription is stored `active`; anything else — no topic
;;;     of that canonical here, a channel other than rest-hook, a filter by a parameter the topic
;;;     does not let a subscriber filter by (`canFilterBy`), an endpoint that refuses or cannot be
;;;     reached — and it is stored `error`.
;;;   - A write of another resource is an EVENT of every active Subscription one of whose topic's
;;;     resource triggers it meets — the type, the interaction, the search criteria of the version
;;;     before and of the version after (`queryCriteria`), the FHIRPath criteria over `%previous`
;;;     and `%current` — and each of whose filters (`Type?search`) the resource meets. A search
;;;     criterion is asked of the store's own search as a search for that one resource; of the
;;;     version before, in a scratch store that holds that version alone. The event takes the
;;;     subscription's next number and is sent, alone, with the content asked for and, with it,
;;;     what the topic's `notificationShape` includes. A notification that is not answered 2xx
;;;     puts the Subscription in `error`.
;;;   - A HEARTBEAT is sent to an active subscription that asks for one (its heartbeat period)
;;;     when that long has passed since it was last sent anything: `subscriptions-heartbeat!`,
;;;     which whoever owns a clock calls (`raco fhir-server serve-ig --topic` does, each second).
;;;   - `$status` answers a subscription's status as a notification's first entry does; `$events`
;;;     the events kept for it, as a `query-event` notification.
;;;
;;; Kept in the process, not in the store: each subscription's events and their count (a server
;;; started again counts from 1: said in the manual's Limits). Not done: `max-count` batching, the
;;; websocket, email and message channels, a deleted resource held to a filter with a search (it
;;; is no longer there to be searched: such a delete is no event), a topic's `eventTrigger`s
;;; (events outside FHIR), retries.

(require racket/contract racket/list racket/port racket/string json
         net/url net/http-client net/uri-codec
         (only-in racket/file make-temporary-file)
         fhir/subscriptions/notification fhir/subscriptions/topic fhir/operation
         fhir/kernel/code-set fhir/kernel/parameters-profile
         fhir/subscriptions/backport/codes
         (only-in fhir/subscriptions/backport/profiles params:backport-subscription-status-r4)
         (only-in fhir/subscriptions/backport/operations status-definition events-definition)
         (only-in fhir/serialize/from-json from-json)
         (only-in fhir/result/result ok? ok-value)
         (only-in fhirpath/parser/parse parse-fhirpath)
         (only-in fhirpath/eval eval-fhirpath)
         "fhir-sqlite.rkt" "fhir-engine.rkt")

(provide (contract-out
          ;; make-subscriptions : store #:topics #:base [#:send #:catalog #:now #:clock] -> Subscriptions
          ;;   topics : (listof SubscriptionTopic)   as FHIR R5 writes one; one that cannot be served is an error
          ;;   send   : endpoint headers Bundle -> status   (default: an HTTP POST of the Bundle as JSON)
          ;;   clock  : -> seconds                   what a heartbeat's period is measured by
          [make-subscriptions (->* (fhir-store? #:topics (listof hash?) #:base string?)
                                   (#:send (-> string? (listof string?) hash? any/c) #:catalog (or/c hash? #f)
                                    #:now (-> string?) #:clock (-> real?))
                                   subscriptions?)]
          [subscriptions? (-> any/c boolean?)]
          ;; subscriptions-topics : Subscriptions -> (listof url)   the topics' canonicals
          [subscriptions-topic-urls (-> subscriptions? (listof string?))]
          ;; subscriptions-written! : Subscriptions type id action -> void   after a committed write
          [subscriptions-written! (-> subscriptions? string? string? string? void?)]
          ;; subscriptions-heartbeat! : Subscriptions -> natural   a heartbeat to each active
          ;; subscription whose period has passed since it was last sent anything; how many were sent
          [subscriptions-heartbeat! (-> subscriptions? exact-nonnegative-integer?)]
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

;; log     : mutable hash  subscription id -> (listof Event), newest first
;; sent-at : mutable hash  subscription id -> seconds   when it was last sent a notification
;; scratch : box of (fhir-store | #f)   where a version before a write is searched, made when first needed
(struct subscriptions (store topics base send catalog now clock log sent-at scratch))

;; the codes this module decides by, each checked against its generated set when this compiles
(define status:requested (code:subscription-status "requested"))
(define status:active (code:subscription-status "active"))
(define status:error (code:subscription-status "error"))
(define channel:rest-hook (code:subscription-channel-type "rest-hook"))
(define interaction:create (string->symbol (code:interaction-trigger "create")))
(define interaction:update (string->symbol (code:interaction-trigger "update")))
(define interaction:delete (string->symbol (code:interaction-trigger "delete")))
(define kind:handshake (string->symbol (code:subscription-notification-type "handshake")))
(define kind:heartbeat (string->symbol (code:subscription-notification-type "heartbeat")))
(define kind:event (string->symbol (code:subscription-notification-type "event-notification")))
(define kind:query-status (string->symbol (code:subscription-notification-type "query-status")))
(define kind:query-event (string->symbol (code:subscription-notification-type "query-event")))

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
                            #:now [now instant-now] #:clock [clock current-seconds])
  (for* ([t (in-list topics)] [problem (in-list (topic-problems t))])
    (raise-user-error 'subscriptions "~a" problem))
  (subscriptions store (map topic-of topics) (regexp-replace #rx"/+$" base "") send catalog now clock
                 (make-hash) (make-hash) (box #f)))

(define (subscriptions-topic-urls subs) (map topic-url (subscriptions-topics subs)))
(define (events-of subs id) (hash-ref (subscriptions-log subs) id '()))
(define (topic-named subs url) (findf (lambda (t) (equal? (topic-url t) url)) (subscriptions-topics subs)))

(define (search subs store type params)
  (with-handlers ([exn:fail? (lambda (_) '())])
    (if (subscriptions-catalog subs)
        (fhir-search store type params #:search-params (subscriptions-catalog subs))
        (fhir-search store type params))))

;; stored! : Subscriptions Subscription status -> void   the Subscription stored with that status
;; (the engine's own write: no event of its own)
(define (stored! subs sub status)
  (define js (hash-set sub 'status status))
  (if (subscriptions-catalog subs)
      (fhir-update! (subscriptions-store subs) js #:search-params (subscriptions-catalog subs))
      (fhir-update! (subscriptions-store subs) js))
  (void))

(define (ok-status? status) (and (exact-integer? status) (<= 200 status 299)))

;; sent? : Subscriptions Subscribed Bundle -> boolean   and when it was, is remembered
(define (sent? subs s bundle)
  (define ok
    (ok-status? (with-handlers ([exn:fail? (lambda (_) 0)])
                  ((subscriptions-send subs) (subscribed-endpoint s) (subscribed-headers s) bundle))))
  (when ok (hash-set! (subscriptions-sent-at subs) (subscribed-id s) ((subscriptions-clock subs))))
  ok)

;; query-of : string -> (listof (cons name value))   a search, as the engine takes one
(define (query-of q)
  (for/list ([kv (in-list (string-split q "&"))] #:when (regexp-match? #rx"=" kv))
    (define i (caar (regexp-match-positions #rx"=" kv)))
    (cons (uri-decode (substring kv 0 i)) (uri-decode (substring kv (add1 i))))))

;; filters-allowed? : Topic Subscribed -> boolean   each parameter each filter names is one the
;; topic lets a subscriber filter by (a modifier is no part of the parameter's name)
(define (filters-allowed? t s)
  (for/and ([f (in-list (subscribed-filters s))])
    (define-values (type query) (filter-parts f))
    (and type
         (for/and ([p (in-list (query-of query))])
           (filter-allowed? t type (car (string-split (car p) ":")))))))

;; activate! : Subscriptions Subscription -> void
(define (activate! subs sub)
  (define s (subscribed-of sub))
  (define t (topic-named subs (subscribed-topic s)))
  (define handshake
    (notification s kind:handshake #:base (subscriptions-base subs) #:timestamp ((subscriptions-now subs)) #:events-since 0))
  (stored! subs sub
           (if (and t
                    (equal? (subscribed-channel s) channel:rest-hook)
                    (subscribed-endpoint s)
                    (filters-allowed? t s)
                    (sent? subs s handshake))
               status:active
               status:error)))

;; meets? : Subscriptions filter type id interaction -> boolean   the written resource is the filter's
(define (meets? subs f type id interaction)
  (define-values (ftype query) (filter-parts f))
  (cond [(not (equal? ftype type)) #f]
        [(string=? query "") #t]
        [(eq? interaction interaction:delete) #f]
        [else (pair? (search subs (subscriptions-store subs) type (cons (cons "_id" id) (query-of query))))]))

;; ---- a topic's trigger, asked of one write -------------------------------------------------------------
;; scratch-store : Subscriptions -> store   a store of its own, in a temporary file
(define (scratch-store subs)
  (or (unbox (subscriptions-scratch subs))
      (let* ([file (make-temporary-file "fhir-topic-~a.db")]
             [store (open-fhir-store file)])
        (plumber-add-flush! (current-plumber)
                            (lambda (_) (for ([suffix (in-list '("" "-wal" "-shm"))])
                                          (with-handlers ([exn:fail? void])
                                            (delete-file (string-append (path->string file) suffix))))))
        (set-box! (subscriptions-scratch subs) store)
        store)))

;; version-meets? : Subscriptions resource criteria -> boolean   a version that is no longer the
;; store's current one, held to search criteria: written alone into the scratch store and searched
(define (version-meets? subs version criteria)
  (define scratch (scratch-store subs))
  (define type (hash-ref version 'resourceType))
  (define id (hash-ref version 'id))
  (with-handlers ([exn:fail? (lambda (_) #f)])
    (if (subscriptions-catalog subs)
        (fhir-update! scratch version #:search-params (subscriptions-catalog subs))
        (fhir-update! scratch version))
    (begin0 (pair? (search subs scratch type (cons (cons "_id" id) (query-of criteria))))
            (fhir-delete! scratch type id))))

(define (typed js) (let ([r (and js (from-json js #:lenient? #t))]) (if (and r (ok? r)) (list (ok-value r)) '())))

;; path-holds? : expression previous current -> boolean   FHIRPath over `%previous` and `%current`
(define (path-holds? text previous current)
  (with-handlers ([exn:fail? (lambda (_) #f)])
    (equal? (eval-fhirpath (parse-fhirpath text) (typed (or current previous))
                           #:externals (hash "previous" (typed previous) "current" (typed current))
                           #:strict? #f)
            '(#t))))

;; previous-version : Subscriptions type id current -> resource | #f   the version before the write
(define (previous-version subs type id current)
  (define store (subscriptions-store subs))
  (cond [current
         (define n (string->number (hash-ref (hash-ref current 'meta (hasheq)) 'versionId "1")))
         (and n (> n 1) (fhir-vread store type id (sub1 n)))]
        [else (let ([versions (fhir-history store type id #:count 1)]) (and (pair? versions) (car versions)))]))

;; event-of? : Subscriptions Topic type id interaction previous current -> boolean
(define (event-of? subs t type id interaction previous current)
  (for/or ([g (in-list (triggers-for t type interaction))])
    (trigger-met? g interaction
                  (lambda (criteria) (and previous (version-meets? subs previous criteria)))
                  (lambda (criteria) (pair? (search subs (subscriptions-store subs) type (cons (cons "_id" id) (query-of criteria)))))
                  (lambda (text) (path-holds? text previous current)))))

;; sent-with : Subscriptions Topic resource -> (listof resource)   what the topic's shape includes
(define (sent-with subs t focus)
  (define s (shape-for t (hash-ref focus 'resourceType "")))
  (if (and s (hash-ref focus 'id #f))
      (with-handlers ([exn:fail? (lambda (_) '())])
        (fhir-includes (subscriptions-store subs) (shape-type s) (list focus)
                       (append (for/list ([i (in-list (shape-includes s))]) (cons "_include" i))
                               (for/list ([i (in-list (shape-rev-includes s))]) (cons "_revinclude" i)))))
      '()))

(define (active-subscriptions subs)
  (filter (lambda (r) (and (backport-subscription? r) (equal? (hash-ref r 'status #f) status:active)))
          (search subs (subscriptions-store subs) "Subscription" '())))

(define (subscriptions-written! subs type id action)
  (define store (subscriptions-store subs))
  (define given (string->symbol (code:interaction-trigger action)))
  (cond
    [(equal? type "Subscription")
     (define sub (and (not (eq? given interaction:delete)) (fhir-read store type id)))
     (when (and sub (backport-subscription? sub) (equal? (hash-ref sub 'status #f) status:requested))
       (activate! subs sub))]
    [else
     (define current (and (not (eq? given interaction:delete)) (fhir-read store type id)))
     (define previous (previous-version subs type id current))
     ;; a write of a resource that had no version before it is a create, however it was sent
     (define interaction (if (and current (not previous)) interaction:create given))
     (for ([sub (in-list (active-subscriptions subs))])
       (define s (subscribed-of sub))
       (define t (topic-named subs (subscribed-topic s)))
       (when (and t
                  (event-of? subs t type id interaction previous current)
                  (for/and ([f (in-list (subscribed-filters s))]) (meets? subs f type id interaction)))
         (define focus (or current (hasheq 'resourceType type 'id id)))
         (define e (event (add1 (length (events-of subs (subscribed-id s)))) ((subscriptions-now subs)) focus
                          interaction (if current (sent-with subs t current) '())))
         (hash-set! (subscriptions-log subs) (subscribed-id s) (cons e (events-of subs (subscribed-id s))))
         (unless (sent? subs s (notification s kind:event #:base (subscriptions-base subs)
                                             #:timestamp (event-timestamp e) #:events (list e)
                                             #:events-since (event-number e)))
           (stored! subs sub status:error))))])
  (void))

(define (subscriptions-heartbeat! subs)
  (define now ((subscriptions-clock subs)))
  (for/sum ([sub (in-list (active-subscriptions subs))])
    (define s (subscribed-of sub))
    (define period (subscribed-heartbeat s))
    (define last (hash-ref (subscriptions-sent-at subs) (subscribed-id s) #f))
    (cond [(and (exact-positive-integer? period) (or (not last) (>= (- now last) period)))
           (if (sent? subs s (notification s kind:heartbeat #:base (subscriptions-base subs)
                                           #:timestamp ((subscriptions-now subs))
                                           #:events-since (length (events-of subs (subscribed-id s)))))
               1
               (begin (stored! subs sub status:error) 0))]
          [else 0])))

(define (stored-subscription subs id)
  (define sub (fhir-read (subscriptions-store subs) "Subscription" id))
  (and sub (backport-subscription? sub) sub))

(define (subscription-status subs id)
  (define sub (stored-subscription subs id))
  (and sub (status-parameters (subscribed-of sub) kind:query-status #:base (subscriptions-base subs)
                              #:events-since (length (events-of subs id)))))

(define (subscription-events subs id [low #f] [high #f])
  (define sub (stored-subscription subs id))
  (define all (reverse (events-of subs id)))
  (and sub
       (notification (subscribed-of sub) kind:query-event #:base (subscriptions-base subs) #:timestamp ((subscriptions-now subs))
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
       (hasheq 'resourceType "Bundle" 'type (code:bundle-type "searchset")
               'entry (for*/list ([id (in-list ids)]
                                  [p (in-value (subscription-status subs id))]
                                  #:when (and p (or (null? wanted)
                                                    (for/or ([v (in-list (parameter-values params:backport-subscription-status-r4 p "status"))])
                                                      (member v wanted)))))
                        (hasheq 'fullUrl (format "~a/Subscription/~a/$status" (subscriptions-base subs) id)
                                'resource p
                                'search (hasheq 'mode (code:search-entry-mode "match"))))))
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
    (define action
      (cond [(equal? method (code:http-verb "POST"))
             ;; a create whose `ifNoneExist` found a resource is answered 200: nothing was written
             (and (not (regexp-match? #rx"^200" (hash-ref (hash-ref res 'response (hasheq)) 'status "")))
                  (code:interaction-trigger "create"))]
            [(member method (list (code:http-verb "PUT") (code:http-verb "PATCH"))) (code:interaction-trigger "update")]
            [(equal? method (code:http-verb "DELETE")) (code:interaction-trigger "delete")]
            [else #f]))
    (when (and where action)
      (subscriptions-written! subs (cadr where) (caddr where) action))))

