#lang racket/base

;;; server.rkt — a minimal HTTP/1.1 server (racket/tcp) that serves a capability `app`.
;;;
;;; web-server-lib isn't in this (minimal) Racket, so this is a small from-scratch transport: parse the
;;; request line + headers + Content-Length body, hand (method, path, query, body) to http/router's pure
;;; `handle`, and write back the status + JSON. One request per connection (Connection: close), each
;;; connection served on its own thread. `serve-app` returns a shutdown thunk.

(require racket/tcp
         racket/match
         (only-in racket/list append*)
         racket/string
         racket/port
         racket/contract
         (only-in json jsexpr->string bytes->jsexpr)
         (only-in fhir/serialize/fhir-json fhir-json->string)
         (only-in fhir/capability/runtime app? app-metadata current-search-strict?)
         (only-in "router.rkt" handle/raw parse-query)
         (only-in "conditional.rkt" resource-version version-headers not-modified? match-failure)
         (only-in "cds-hooks.rkt" cds-path)
         (only-in "conditional-writes.rkt" conditional-step answered? answered-status answered-js
                  rewritten? rewritten-method rewritten-path rewritten-body)
         (only-in net/uri-codec form-urlencoded->alist)
         (only-in fhir/core/r4/codes codes:restful-security-service code:issue-type)
         (only-in fhir/kernel/code-set concept-of)
         (only-in fhir/auth/authority authority? grant-of grant-client-id)
         (only-in "bulk-export.rkt" bulk-path request access answer-status answer-headers answer-content-type answer-body)
         (only-in fhir/auth/launch authorize ehr token-endpoint smart-configuration openid-configuration jwks)
         (only-in fhir/auth/enforce decide pass? refuse? refuse-status refuse-outcome refuse-headers permit? permit-grant exports? screen))

(provide
 bundle-with-urls
 (struct-out response)
 (contract-out
  ;; answer : one request answered, as a value (no socket): what `serve-app` writes for it
  ;; #:authority: SMART (fhir/auth): discovery and the token endpoint answered, every other
  ;; request held to its access token (fhir/auth/enforce)
  [answer (->* (app? string? string? (listof (cons/c string? string?)) string?) (#:authority (or/c authority? #f)) response?)]
  ;; #:bearer token — require `Authorization: Bearer <token>` on every request except GET /metadata
  ;; (a static token: enough for test kits that take a manually supplied access token; NOT SMART)
  ;; #:port 0 takes a free port; #:on-listen receives the port listened on (the one to print)
  [serve-app (->* (app?) (#:port (integer-in 0 65535) #:host (or/c string? #f) #:bearer (or/c string? #f) #:log? boolean?
                          #:authority (or/c authority? #f)
                          #:base-url (or/c #f (and/c string? #rx"^https?://"))
                          #:on-listen (or/c #f (-> (integer-in 1 65535) any)))
                  (-> void))]
  ;; current-public-base : the server's public url when given (#:base-url), else #f: urls are
  ;; then made from the request's Host (and Forwarded) header
  [current-public-base (parameter/c (or/c #f string?))]))

;; start serving `app` on `port`; returns a thunk that stops the server.
(define (serve-app app #:port [port 8080] #:host [host #f] #:bearer [bearer #f] #:log? [log? #f] #:on-listen [on-listen #f]
                   #:authority [authority #f] #:base-url [base-url #f])
  (define listener (tcp-listen port 128 #t host))
  (when on-listen (let-values ([(_h p _rh _rp) (tcp-addresses listener #t)]) (on-listen p)))
  (define stopped? (box #f))
  (define (accept-loop)
    (define conn
      (with-handlers ([exn:fail? (lambda (_) #f)])
        (call-with-values (lambda () (tcp-accept listener)) list)))
    (when (and conn (not (unbox stopped?)))
      (thread (lambda () (parameterize ([current-public-base (or base-url (current-public-base))])
                           (serve-conn app (car conn) (cadr conn) bearer log? authority))))
      (accept-loop)))
  (define worker (thread accept-loop))
  (lambda ()
    (set-box! stopped? #t)
    (with-handlers ([exn:fail? void]) (tcp-close listener))
    (kill-thread worker)))

;; serve exactly one request on this connection, then close it
(define (serve-conn app in out [bearer #f] [log? #f] [authority #f])
  ;; a failure is the server's: logged here, and the client told no more than that (its message
  ;; may hold a path, a query or another patient's data)
  (with-handlers ([exn:fail? (lambda (e)
                               (eprintf "fhir-server: ~a\n" (exn-message e))
                               (write-response out 500 (oo-json "exception" "the server failed to answer this request")))])
    (define reqline (read-line in 'any))
    (when (string? reqline)
      (define parts (string-split reqline))
      (cond
        [(< (length parts) 2) (write-response out 400 (oo-json "invalid" "malformed request line"))]
        [else
         (define method (car parts))
         (define target (cadr parts))
         (define headers (read-headers in))
         (define clen (content-length headers))
         (define body (if (> clen 0)
                          (bytes->string/utf-8 (or (read-bytes clen in) #"") #\?)
                          ""))
         (cond
           [(and bearer (not (authorized? headers bearer)) (not (metadata-request? method (path-of target))))
            (write-response out 401 (oo-json "login" "a valid bearer token is required"))]
           [else
            (define r (answer app method target headers body #:authority authority))
            ;; --log: one line per request, as a server log reads (method, target, status)
            (when log? (eprintf "~a ~a ~a\n" method target (response-status r)) (flush-output (current-error-port)))
            (write-raw-response out (response-status r) (response-body r) (response-content-type r)
                                #:headers (response-headers r))])])))
  (flush-output out)
  (close-output-port out)
  (close-input-port in))

;; A Response is (response status body-bytes content-type headers): what goes on the wire, the
;; headers beyond Content-Type and Content-Length as (listof (cons name value)).
(struct response (status body content-type headers) #:transparent)

;; answer : app method target Headers body -> Response
;; One request answered, with no port in sight: the router's answer (http/router), and around it
;; what only HTTP knows — the base url (the Host header: absolute links, `fullUrl`s, `Location`),
;; the client's preference for strict search, and the resource's version (http/conditional): its
;; ETag and Last-Modified, a conditional read answered 304, a write refused 412 when `If-Match`
;; names another version than the current one. A write conditional on a search (If-None-Exist,
;; PUT or DELETE on /{Type}?…: http/conditional-writes) is answered there, or becomes the plain
;; write it is.
(define (answer app method target headers body #:authority [authority #f])
  (if authority
      (answer/authorized authority app method target headers body)
      (answer/open app method target headers body)))

;; answer/authorized : SMART (fhir/auth). The discovery documents (SMART's, OpenID Connect's, the
;; server's key set), the authorization endpoint and the token endpoint, which need no token, are
;; answered here (fhir/auth/launch), with the EHR stand-in that launches an app (`/ehr-launch`); every other request is decided first (fhir/auth/enforce:
;; 401 without a valid token, 403 for what its scopes do not grant), then answered as it would be
;; and screened (a search's entries the token may not see left out). The CapabilityStatement
;; names SMART as its security service, and the three public documents allow any origin (CORS).
(define (answer/authorized a app method target headers body)
  (define-values (path query) (split-target target))
  (define (alist s) (for/list ([p (in-list (form-urlencoded->alist s))]) (cons (symbol->string (car p)) (or (cdr p) ""))))
  ;; a page's parameters: a GET's query, a POST's form (authorize-post: the parameters are the body)
  (define (form) (if (equal? method "POST") (alist body) (alist query)))
  (define base (or (base-of headers) ""))
  (define cors '(("Access-Control-Allow-Origin" . "*")))
  (define (json-response status js extra) (response status (string->bytes/utf-8 (jsexpr->string js)) "application/json" extra))
  (cond
    ;; a browser's CORS preflight (Fetch's): no token, and what a cross-origin call may send
    [(equal? method "OPTIONS")
     (response 204 #"" "text/plain"
               (append cors '(("Access-Control-Allow-Methods" . "GET, POST, PUT, PATCH, DELETE, OPTIONS")
                              ("Access-Control-Allow-Headers" . "Authorization, Content-Type, Accept, If-Match, If-None-Match, If-None-Exist, If-Modified-Since, Prefer")
                              ("Access-Control-Max-Age" . "600"))))]
    [(and (equal? method "GET") (regexp-match? #rx"^/?[.]well-known/smart-configuration/?$" path))
     (json-response 200 (smart-configuration a base) cors)]
    [(and (equal? method "GET") (regexp-match? #rx"^/?[.]well-known/openid-configuration/?$" path))
     (json-response 200 (openid-configuration a base) cors)]
    [(and (equal? method "GET") (regexp-match? #rx"^/?[.]well-known/jwks[.]json$" path))
     (json-response 200 (jwks a) cors)]
    [(and (member method '("GET" "POST")) (regexp-match? #rx"^/?authorize/?$" path))
     ;; app-launch.md: the request by GET, or by POST as a form (`authorize-post`)
     (page-answer (authorize a method (form) base (lambda () (people app))))]
    [(and (member method '("GET" "POST")) (regexp-match? #rx"^/?ehr-launch/?$" path))
     ;; the EHR session that launches an app (a stand-in: fhir/auth/launch)
     (page-answer (ehr a method (form) base (lambda () (append (people app) (encounters app)))))]
    [(and (equal? method "POST") (regexp-match? #rx"^/?token/?$" path))
     (define-values (status js) (token-endpoint a (alist body) base))
     ;; RFC 6749 section 5.1: a token response is not cached
     (json-response status js (append cors '(("Cache-Control" . "no-store") ("Pragma" . "no-cache"))))]
    ;; a Bulk Data export's status and files (http/bulk-export): any live token, and the job is its
    ;; client's alone
    [(and (bulk-of app) (eq? (bulk-path path) 'job))
     (define g (let ([t (bearer-of headers)]) (and t (grant-of a t))))
     (if g
         (bulk-answer app method path query headers body base (access (grant-client-id g) (lambda (_type) #t)) cors)
         (response 401 (json-bytes (oo-json (code:issue-type "login") "an access token is required")) fhir-json
                   (append cors '(("WWW-Authenticate" . "Bearer")))))]
    [else
     (define d (decide a headers method path body))
     (cond
       [(refuse? d) (response (refuse-status d) (json-bytes (refuse-outcome d)) fhir-json (append cors (refuse-headers d)))]
       ;; a Bulk Data kick-off: the types exported are those the token reads whole
       [(and (permit? d) (bulk-of app) (eq? (bulk-path path) 'kick-off))
        (bulk-answer app method path query headers body base
                     (access (grant-client-id (permit-grant d)) (lambda (type) (exports? d type))) cors)]
       [(pass? d)
        (define r (answer/open app method target headers body))
        (if (and (= (response-status r) 200) (regexp-match? #rx"^/?metadata/?$" path))
            (response 200 (with-security (response-body r)) (response-content-type r) (append cors (response-headers r)))
            r)]
       [else
        (define r (answer/open app method target headers body))
        (define (ask type pairs)
          (define-values (status bs _ct) (handle/raw app "GET" (string-append "/" type)
                                                     (for/list ([p (in-list pairs)]) (cons (string->symbol (car p)) (cdr p))) ""))
          (define js (and (= status 200) (with-handlers ([exn:fail? (lambda (_) #f)]) (bytes->jsexpr bs))))
          ;; a search that left a parameter out (an OperationOutcome entry says so) finds nothing
          ;; here: the restriction it was asked for was not applied
          (if (and (hash? js) (not (left-out? js)))
              (for*/list ([e (in-list (hash-ref js 'entry '()))]
                          [res (in-value (and (hash? e) (hash-ref e 'resource #f)))]
                          #:when (and (hash? res) (equal? (hash-ref res 'resourceType #f) type)))
                (hash-ref res 'id))
              '()))
        (define-values (status bs) (screen d method path (response-status r) (response-body r) ask))
        ;; a public client is an app in a browser (app-launch.md): the API's answers allow its origin
        (response status bs (response-content-type r) (append cors (if (= status (response-status r)) (response-headers r) '())))])]))

;; bulk-of : app -> Handler | #f   an app that serves Bulk Data's `$export` holds its handler
(define (bulk-of app) (hash-ref (app-metadata app) 'bulk-export #f))

;; bulk-answer : … Access|#f headers -> response   the export handler asked, its answer on the wire
(define (bulk-answer app method path query headers body base acc extra)
  (define a ((bulk-of app) (request method (if (string=? query "") path (string-append path "?" query)) path
                                    (for/list ([p (in-list (form-urlencoded->alist query))]) (cons (symbol->string (car p)) (or (cdr p) "")))
                                    headers body base acc)))
  (response (answer-status a) (answer-body a) (answer-content-type a) (append extra (answer-headers a))))

;; bearer-of : headers -> token | #f
(define (bearer-of headers)
  (define v (assoc "authorization" headers))
  (and v (let ([m (regexp-match #px"^(?i:bearer)\\s+(\\S+)\\s*$" (cdr v))]) (and m (cadr m)))))

;; page-answer : Answer -> response   a page of fhir/auth/launch, or where it sends the browser
(define (page-answer answer)
  (match answer
    [(list 'redirect url) (response 302 #"" "text/plain" (list (cons "Location" url)))]
    [(list 'page status html) (response status (string->bytes/utf-8 html) "text/html; charset=utf-8" '())]))

;; left-out? : searchset -> boolean   whether the server says it did not apply part of the search
(define (left-out? js)
  (for/or ([e (in-list (hash-ref js 'entry '()))])
    (and (hash? e) (hash? (hash-ref e 'resource #f)) (equal? (hash-ref (hash-ref e 'resource) 'resourceType #f) "OperationOutcome"))))

;; people : app -> (listof (list type id label))   who the authorization page offers to sign in as:
;; the Patients and Practitioners the server holds (their first name's text, or family and given)
(define (people app)
  (append (held app "Patient" name-of) (held app "Practitioner" name-of)))

;; encounters : app -> (listof (list type id label))   the Encounters the EHR stand-in may open,
;; each labelled by its subject and when it began
(define (encounters app)
  (held app "Encounter"
        (lambda (r)
          (string-join (filter string? (list (let ([s (hash-ref r 'subject #f)]) (and (hash? s) (hash-ref s 'reference #f)))
                                             ;; R4's period, R5's and R6's actualPeriod
                                             (for/or ([k '(period actualPeriod)])
                                               (let ([p (hash-ref r k #f)]) (and (hash? p) (hash-ref p 'start #f))))))
                       " "))))

;; held : app type (resource -> string) -> (listof (list type id label))   the first hundred
(define (held app type label)
  (define-values (status bs _ct) (handle/raw app "GET" (string-append "/" type) '((_count . "100")) ""))
  (define js (and (= status 200) (with-handlers ([exn:fail? (lambda (_) #f)]) (bytes->jsexpr bs))))
  (for*/list ([e (in-list (if (hash? js) (hash-ref js 'entry '()) '()))]
              [r (in-value (and (hash? e) (hash-ref e 'resource #f)))]
              #:when (and (hash? r) (equal? (hash-ref r 'resourceType #f) type) (string? (hash-ref r 'id #f))))
    (list type (hash-ref r 'id) (label r))))

(define (name-of r)
  (define n (let ([ns (hash-ref r 'name '())]) (and (pair? ns) (hash? (car ns)) (car ns))))
  (cond [(not n) ""]
        [(string? (hash-ref n 'text #f)) (hash-ref n 'text)]
        [else (string-join (append (filter string? (hash-ref n 'given '())) (let ([f (hash-ref n 'family #f)]) (if (string? f) (list f) '()))) " ")]))

;; with-security : bytes -> bytes   a CapabilityStatement whose server rests name SMART-on-FHIR
(define (with-security bs)
  (define js (with-handlers ([exn:fail? (lambda (_) #f)]) (bytes->jsexpr bs)))
  (if (and (hash? js) (equal? (hash-ref js 'resourceType #f) "CapabilityStatement"))
      (json-bytes
       (hash-set js 'rest
                 (for/list ([r (in-list (hash-ref js 'rest '()))])
                   (if (hash? r)
                       (hash-set r 'security (hasheq 'service (list (concept-of codes:restful-security-service "SMART-on-FHIR"))))
                       r))))
      bs))

(define (answer/open app method target headers body)
  (define-values (path query) (split-target target))
  (define cds (and (cds-path path) (hash-ref (app-metadata app) 'cds-services #f)))
  (define bulk? (and (bulk-of app) (bulk-path path)))
  (define step (and (not cds) (not bulk?) (conditional-step app method path query headers body)))
  (cond
    ;; Bulk Data's `$export`, its status and its files (http/bulk-export): no token asked
    [bulk? (bulk-answer app method path query headers body (or (base-of headers) "") #f '())]
    ;; CDS Hooks (http/cds-hooks): an app that holds plans answers discovery and hook calls; the
    ;; answer is CDS Hooks JSON, no FHIR resource
    [cds
     (define-values (status js) (cds method (cds-path path) body))
     (response status (json-bytes js) "application/json" '())]
    [(answered? step)
     (define js (answered-js step))
     (define v (and (= (answered-status step) 200) (resource-version js)))
     (response (answered-status step) (if js (json-bytes js) #"") fhir-json (if v (version-headers v) '()))]
    [(rewritten? step)
     (answer/open app (rewritten-method step) (rewritten-path step)
             (filter (lambda (h) (not (equal? (car h) "if-none-exist"))) headers)
             (rewritten-body step))]
    [else (answer/plain app method target path query headers body)]))

;; answer/plain : the request as it is
(define (answer/plain app method target path query headers body)
  (define base (base-of headers))
  (define refusal (and (member method '("PUT" "PATCH" "DELETE")) (assoc "if-match" headers)
                       (match-failure headers (current-version app path))))
  (cond
    [refusal (response 412 (json-bytes (oo-json "conflict" refusal)) fhir-json '())]
    [else
     (define prefer (let ([v (assoc "prefer" headers)]) (and v (cdr v))))
     (define-values (status bytes0 ctype)
       (parameterize ([current-search-strict? (and prefer (regexp-match? #rx"handling *= *strict" prefer))])
         (handle/raw app method path (parse-query query) body)))
     (define bytes (with-bundle-urls bytes0 base target))
     ;; the one resource the answer is, when it is one (a Bundle of others has no version of its own)
     (define js (and (memv status '(200 201)) (regexp-match? #rx"json" ctype)
                     (not (regexp-match? #rx#"^{\"resourceType\": ?\"Bundle\"" bytes))
                     (with-handlers ([exn:fail? (lambda (_) #f)]) (bytes->jsexpr bytes))))
     (define v (resource-version js))
     (define location (absolute base (created-location status js)))
     (define extra (append (if v (version-headers v) '())
                           (if location (list (cons "Location" location)) '())))
     (if (and v (= status 200) (equal? method "GET") (not-modified? headers v))
         (response 304 #"" ctype extra)
         (response status bytes ctype extra))]))

;; current-version : app path -> Version | #f   the version a read of `path` answers now
(define (current-version app path)
  (define-values (status bytes _ctype) (handle/raw app "GET" path '() ""))
  (and (= status 200)
       (resource-version (with-handlers ([exn:fail? (lambda (_) #f)]) (bytes->jsexpr bytes)))))

(define fhir-json "application/fhir+json; charset=utf-8")
(define (json-bytes js) (string->bytes/utf-8 (fhir-json->string js)))
(define (path-of target) (let-values ([(path _q) (split-target target)]) path))

;; authorized? : headers token -> boolean   `Authorization: Bearer <token>` (scheme case-insensitive)
(define (authorized? headers token)
  (define v (assoc "authorization" headers))
  (and v (let ([m (regexp-match #px"^(?i:bearer)\\s+(\\S+)\\s*$" (cdr v))]) (and m (equal? (cadr m) token)))))
;; the CapabilityStatement stays public (clients discover the server before authenticating)
(define (metadata-request? method path)
  (and (equal? method "GET") (regexp-match? #rx"^/?metadata/?$" path)))

;; read header lines until the blank line -> (listof (cons lowercased-name value))
(define (read-headers in)
  (let loop ([acc '()])
    (define line (read-line in 'any))
    (cond
      [(or (eof-object? line) (equal? line "")) (reverse acc)]
      [else
       (define i (for/or ([c (in-string line)] [j (in-naturals)]) (and (char=? c #\:) j)))
       (loop (if i (cons (cons (string-downcase (string-trim (substring line 0 i)))
                               (string-trim (substring line (add1 i)))) acc)
                 acc))])))

(define (content-length headers)
  (define v (assoc "content-length" headers))
  (or (and v (string->number (cdr v))) 0))

(define (split-target target)
  (define i (for/or ([c (in-string target)] [j (in-naturals)]) (and (char=? c #\?) j)))
  (if i (values (substring target 0 i) (substring target (add1 i))) (values target "")))

;; ---- response ------------------------------------------------------------------------------
(define (write-response out status js)
  (write-raw-response out status (if js (json-bytes js) #"") fhir-json))

;; base-of : headers -> string|#f   the server's base url as the client reached it (its Host header);
;; absolute : base location -> location   FHIR's Location is [base]/Type/id/_history/vid
;; The scheme is http unless a proxy in front says the client came by https: RFC 7239's
;; `Forwarded: proto=https` (its first element), else the older `X-Forwarded-Proto`. Only "http"
;; and "https" are taken: a proxy that ends TLS makes every url a client is given (Location, the
;; SMART discovery document, a searchset's links) one it can follow.
;; current-public-base : (parameter (or/c string #f))   the server's public url, when it is given
;; (`serve-app #:base-url`, `--base-url`): then every url the server hands out — links, Location,
;; SMART's endpoints, the `aud` an assertion must name, the id_token's `iss` — is it, and no
;; request's Host or Forwarded header can change it
(define current-public-base (make-parameter #f))

(define (base-of headers)
  (define h (assoc "host" headers))
  (define given (current-public-base))
  (if given (string-trim given "/" #:left? #f) (host-base headers h)))

(define (host-base headers h)
  (and h (not (string=? (cdr h) "")) (format "~a://~a" (scheme-of headers) (cdr h))))

;; scheme-of : headers -> "http" | "https"
(define (scheme-of headers)
  (define (named k) (let ([h (assoc k headers)]) (and h (cdr h))))
  (define (first-of s) (string-trim (car (string-split (string-append s ",") ","))))
  (define forwarded
    (let ([f (named "forwarded")])
      (and f (for/or ([pair (in-list (string-split (first-of f) ";"))])
               (match (string-split (string-trim pair) "=")
                 [(list k v) (and (string-ci=? (string-trim k) "proto")
                                  (string-downcase (string-trim (string-trim v) "\"")))]
                 [_ #f])))))
  (define proto (or forwarded
                    (let ([x (named "x-forwarded-proto")]) (and x (string-downcase (first-of x))))))
  (if (member proto '("http" "https")) proto "http"))
(define (absolute base location)
  (and location (if base (string-append base "/" location) location)))

;; with-bundle-urls : bytes (string|#f) string -> bytes
;; A searchset or history Bundle as FHIR requires it (bdl-15, bdl-18 …): each entry's `fullUrl`
;; ([base]/Type/id, a urn:uuid for an entry without an id) and a `self` link ([base] + the request
;; target). The router answers without the base, which only the request's Host header gives.
(define (with-bundle-urls bs base target)
  (cond
    [(not (and base (regexp-match? #rx#"\"(searchset|history)\"" bs))) bs]
    [else
     (define js (with-handlers ([exn:fail? (lambda (_) #f)]) (bytes->jsexpr bs)))
     (if (and (hash? js) (equal? (hash-ref js 'resourceType #f) "Bundle")
              (member (hash-ref js 'type #f) '("searchset" "history")))
         (string->bytes/utf-8 (fhir-json->string (bundle-with-urls js base target)))
         bs)]))

;; bundle-with-urls : Bundle-jsexpr string string -> Bundle-jsexpr
(define (bundle-with-urls js base target)
  (define (full-url r)
    (if (and (hash? r) (string? (hash-ref r 'resourceType #f)) (string? (hash-ref r 'id #f)))
        (format "~a/~a/~a" base (hash-ref r 'resourceType) (hash-ref r 'id))
        (format "urn:uuid:~a" (random-uuid))))
  (define entries
    (for/list ([e (in-list (hash-ref js 'entry '()))])
      (define given (and (hash? e) (hash-ref e 'fullUrl #f)))
      (cond [(not (hash? e)) e]
            [(not given) (hash-set e 'fullUrl (full-url (hash-ref e 'resource #f)))]
            ;; a history's entries name theirs from the base ("Patient/ann")
            [(and (string? given) (regexp-match? #px"^[A-Za-z]+/[^/:]+$" given)) (hash-set e 'fullUrl (format "~a/~a" base given))]
            [else e])))
  (define with-entries (if (null? entries) js (hash-set js 'entry entries)))
  ;; the links: `self` first (the request as received), then the paging links the search gave,
  ;; which are relative to the base ("Patient?_count=2&_offset=2")
  (define (absolute-link l)
    (define url (hash-ref l 'url ""))
    (if (regexp-match? #rx"^[a-z][a-z0-9+.-]*:" url) l (hash-set l 'url (string-append base "/" url))))
  (define given (map absolute-link (filter hash? (hash-ref js 'link '()))))
  (hash-set with-entries 'link
            (if (for/or ([l (in-list given)]) (equal? (hash-ref l 'relation #f) "self"))
                given
                (cons (hasheq 'relation "self" 'url (string-append base target)) given))))

;; random-uuid : -> string   a version-4 UUID
(define (random-uuid)
  (define (hex n) (apply string-append (for/list ([_ (in-range n)]) (number->string (random 16) 16))))
  (format "~a-~a-4~a-~a~a-~a" (hex 8) (hex 4) (hex 3) (string-ref "89ab" (random 4)) (hex 3) (hex 12)))

;; created-location : status jsexpr -> string | #f   a create's Location: Type/id/_history/version
(define (created-location status js)
  (and (= status 201) js (hash? js) (string? (hash-ref js 'resourceType #f)) (string? (hash-ref js 'id #f))
       (let ([v (let ([m (hash-ref js 'meta #f)]) (and (hash? m) (hash-ref m 'versionId #f)))])
         (format "~a/~a~a" (hash-ref js 'resourceType) (hash-ref js 'id) (if (string? v) (format "/_history/~a" v) "")))))

;; the general form: any body bytes with their own content type (raw Binary streams use this)
(define (write-raw-response out status bytes ctype #:headers [headers '()])
  (fprintf out "HTTP/1.1 ~a ~a\r\n" status (reason status))
  (fprintf out "Content-Type: ~a\r\n" ctype)
  (for ([h (in-list headers)]) (fprintf out "~a: ~a\r\n" (car h) (cdr h)))
  (fprintf out "Content-Length: ~a\r\n" (bytes-length bytes))
  (fprintf out "Connection: close\r\n\r\n")
  (write-bytes bytes out))

(define (oo-json code msg)
  (hasheq 'resourceType "OperationOutcome"
          'issue (list (hasheq 'severity "error" 'code code 'diagnostics msg))))

(define (reason status)
  (case status
    [(200) "OK"] [(201) "Created"] [(202) "Accepted"] [(204) "No Content"] [(302) "Found"] [(304) "Not Modified"] [(400) "Bad Request"]
    [(401) "Unauthorized"] [(403) "Forbidden"] [(404) "Not Found"] [(405) "Method Not Allowed"] [(406) "Not Acceptable"]
    [(409) "Conflict"] [(410) "Gone"] [(412) "Precondition Failed"] [(422) "Unprocessable Entity"]
    [(500) "Internal Server Error"] [else "OK"]))
