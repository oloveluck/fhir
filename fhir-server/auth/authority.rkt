#lang racket/base

;;; auth/authority.rkt — the authorization server: clients, the token endpoint, discovery.
;;;
;;; SMART Backend Services (backend-services.md) as its steps say them: a registered client posts
;;; `grant_type`, `client_assertion_type`, `client_assertion` (a JWT it signed) and `scope` to the
;;; token endpoint; the assertion is checked as client-confidential-asymmetric.md's "Signature
;;; Verification" says (RFC 7523 section 3, the `jti` not seen before for the issuer, the key
;;; found by `jku`/`kid`/`kty`); the scope is narrowed to what the client is pre-authorised for;
;;; an access token is issued with the response's properties. Every parameter, claim, header and
;;; property name, and every fixed value, is a row of the specification's generated tables
;;; (auth/names.rkt checks them when this module compiles).
;;;
;;; A Client is (client id jwks jwks-uri scopes others redirect-uris public?)   from the file a
;;;   server is started with, in RFC 7591's client metadata names: {"clients": [{"client_id",
;;;   "jwks" | "jwks_uri", "scope", "redirect_uris", "token_endpoint_auth_method"}]}; `scope` holds
;;;   resource scopes (scopes) and the others (launch/patient, openid, offline_access …); a client
;;;   whose method is "none" is public (an app launch with PKCE, no key)
;;; A Grant is (grant client-id scopes expires patient user)   what a token stands for; scopes:
;;;   (listof Scope); patient: the id of the patient in context, or #f; user: "Type/id" or #f
;;; An Authority is (authority clients stores lifetime now fetch compartment key-promise)
;;;   stores : hash name -> Store (auth/store.rkt), what is kept between requests, each entry
;;;            expiring: `tokens` token -> Grant, `seen` (cons iss jti) -> #t (the assertions
;;;            used, until their exp), and auth/launch.rkt's `pending`, `codes`, `refreshes`,
;;;            `sessions`
;;;   now    : -> seconds                               the clock (a parameter for tests)
;;;   fetch  : url -> jsexpr | #f                       a JWK Set read from its url
;;;   compartment : Compartment                         the Patient compartment (auth/compartment.rkt)
;;;   key-promise : (promise jwk)                          the server's own signing key (the id_token's),
;;;            made once, when first needed
;;;
;;; The OAuth errors (RFC 6749 section 5.2) are its prose: `oauth-errors`.

(require racket/contract racket/list racket/match racket/string racket/random racket/promise json
         net/uri-codec net/url net/base64
         fhir/kernel/smart-definition
         (rename-in (only-in fhir/smart/spec
                             table:backend-services/obtain-access-token/request
                             table:backend-services/obtain-access-token/response
                             table:client-confidential-asymmetric/authenticating-to-the-token-endpoint/request/authentication-jwt-header-values
                             table:client-confidential-asymmetric/authenticating-to-the-token-endpoint/request/authentication-jwt-claims)
                    [table:backend-services/obtain-access-token/request request-table]
                    [table:backend-services/obtain-access-token/response response-table]
                    [table:client-confidential-asymmetric/authenticating-to-the-token-endpoint/request/authentication-jwt-header-values header-table]
                    [table:client-confidential-asymmetric/authenticating-to-the-token-endpoint/request/authentication-jwt-claims claims-table])
         "names.rkt" "jose.rkt" "scopes.rkt" "store.rkt")

(provide
 (struct-out client) (struct-out grant)
 (contract-out
  [authority? (-> any/c boolean?)]
  ;; make-authority : (listof Client) -> Authority
  [make-authority (->* ((listof client?)) (#:lifetime exact-positive-integer? #:now (-> real?)
                                          #:fetch (-> string? (or/c hash? #f)) #:compartment hash?)
                       authority?)]
  ;; read-clients : jsexpr -> (listof Client)   the registry file's content; raises on a bad entry
  [read-clients (-> any/c (listof client?))]
  ;; token-request : Authority form token-url -> (values status jsexpr)
  [token-request (-> authority? (listof (cons/c string? string?)) string? (values exact-integer? hash?))]
  ;; grant-of : Authority token -> Grant | #f   a live token's grant
  [grant-of (-> authority? string? (or/c grant? #f))]
  ;; issue! : Authority client-id (listof Scope) -> string   a token for a grant made elsewhere
  ;;   (an app launch, tests); #:patient and #:user its launch context
  [issue! (->* (authority? string? (listof scope?)) (#:patient (or/c string? #f) #:user (or/c string? #f)) string?)]
  ;; authenticate : Authority assertion token-url -> Client | string   a client's signed assertion
  [authenticate (-> authority? string? string? (or/c client? string?))]
  [authority-clients (-> authority? hash?)]
  [authority-lifetime (-> authority? exact-positive-integer?)]
  [authority-compartment (-> authority? hash?)]
  ;; authority-time : Authority -> seconds   the authority's clock, read now
  [authority-time (-> authority? real?)]
  ;; authority-store : Authority name -> Store   one of `store-names`
  [authority-store (-> authority? (apply or/c store-names) store?)]
  ;; authority-key : Authority -> jwk   the server's private signing key
  [authority-key (-> authority? hash?)]
  [store-names (listof symbol?)]
  [oauth-errors (listof string?)]
  ;; token-failure : status code description -> (values status jsexpr)   RFC 6749 5.2's error answer
  [token-failure (-> exact-integer? (apply or/c oauth-errors) string? (values exact-integer? hash?))]
  ;; form-ref : (listof (cons name value)) name -> value | #f   a form's first value of a name
  [form-ref (-> (listof (cons/c string? string?)) string? (or/c string? #f))]
  ;; repeated : (listof (cons name value)) -> name | #f   a name given more than once (RFC 6749 3.1)
  [repeated (-> (listof (cons/c string? string?)) (or/c string? #f))]
  ;; random-token : -> string   32 random bytes, base64url: a token, code or id no one can guess
  [random-token (-> string?)]))

(struct client (id jwks jwks-uri scopes others redirect-uris public?) #:transparent)
(struct grant (client-id scopes expires patient user) #:transparent)
(struct authority (clients stores lifetime now fetch compartment key-promise))

(define store-names '(tokens seen pending codes refreshes spent revoked sessions))
(define (authority-store a name) (hash-ref (authority-stores a) name))
(define (authority-time a) ((authority-now a)))
(define (authority-key a) (force (authority-key-promise a)))

;; RFC 6749 section 5.2's error codes (prose, not a package)
(define oauth-errors '("invalid_request" "invalid_client" "invalid_grant" "unauthorized_client"
                       "unsupported_grant_type" "invalid_scope"))

(define (token-failure status code description)
  (values status (hasheq 'error code 'error_description description)))

(define (form-ref form name) (let ([p (assoc name form)]) (and p (cdr p))))

(define (repeated form)
  (let loop ([ps form] [seen '()])
    (match ps
      ['() #f]
      [(cons (cons n _) more) (if (member n seen) n (loop more (cons n seen)))])))

(define (random-token) (base64url-encode (crypto-random-bytes 32)))

;; client-credentials : the grant_type of a Backend Services token request, its fixed value
(define client-credentials (row-fixed request-table "grant_type"))
(define jwt-bearer (row-fixed request-table "client_assertion_type"))
(define bearer (row-fixed response-table "token_type"))

;; the assertion's lifetime: "no more than five minutes in the future" (client-confidential-asymmetric.md)
(define max-assertion-seconds 300)

(define (make-authority clients #:lifetime [lifetime 300] #:now [now current-seconds] #:fetch [fetch fetch-jwks]
                        #:compartment [compartment (hash)])
  (authority (for/hash ([c (in-list clients)]) (values (client-id c) c))
             (for/hasheq ([n (in-list store-names)]) (values n (make-store)))
             lifetime now fetch compartment
             ;; the id_token's signing key, with a kid (made by libcrypto: a second or so)
             (delay/sync (hash-set (rsa-generate) 'kid (random-token)))))

;; ---- the registry ----------------------------------------------------------------------------------
(define (read-clients js)
  (define entries (and (hash? js) (hash-ref js 'clients #f)))
  (unless (list? entries) (raise-user-error 'clients "a clients file holds {\"clients\": [ … ]}"))
  (for/list ([e (in-list entries)] [k (in-naturals)])
    (define (bad why) (raise-user-error 'clients "clients[~a]: ~a" k why))
    (define id (hash-ref e 'client_id #f))
    (unless (string? id) (bad "no client_id"))
    (define jwks (hash-ref e 'jwks #f))
    (define uri (hash-ref e 'jwks_uri #f))
    ;; RFC 7591 2: "none" is a public client, which has no key (it proves itself with PKCE)
    (define public? (equal? (hash-ref e 'token_endpoint_auth_method #f) "none"))
    (unless (or public? (hash? jwks) (string? uri)) (bad "neither jwks nor jwks_uri (and its token_endpoint_auth_method is not \"none\")"))
    (define redirects (hash-ref e 'redirect_uris '()))
    (unless (and (list? redirects) (andmap string? redirects)) (bad "redirect_uris is not a list of urls"))
    (define-values (rs others badscopes) (read-scopes (hash-ref e 'scope "")))
    (unless (null? badscopes) (bad (format "no SMART scope: ~a" (string-join badscopes " "))))
    (client id (and (hash? jwks) (hash-update jwks 'keys (lambda (ks) (map jwk-public ks)) '())) uri rs others redirects public?)))

;; fetch-jwks : url -> JWK Set | #f   the keys at a client's jwks_uri; #f when they are not there
;; within `fetch-seconds` (a token request waits on it)
(define fetch-seconds 5)
(define (fetch-jwks u)
  (define answer (make-channel))
  (define worker
    (thread (lambda ()
              (channel-put answer
                           (with-handlers ([exn:fail? (lambda (_) #f)])
                             (define in (get-pure-port (string->url u) '("Accept: application/json")))
                             (begin0 (let ([v (read-json in)]) (and (hash? v) v)) (close-input-port in)))))))
  (begin0 (sync/timeout fetch-seconds answer) (kill-thread worker)))

;; ---- the token endpoint ----------------------------------------------------------------------------
(define failure token-failure)

(define (token-request a form token-url)
  (define grant-type (form-ref form (row request-table "grant_type")))
  (define assertion-type (form-ref form (row request-table "client_assertion_type")))
  (define assertion (form-ref form (row request-table "client_assertion")))
  (define asked (form-ref form (row request-table "scope")))
  (cond
    [(not grant-type) (failure 400 "invalid_request" "no grant_type")]
    [(not (equal? grant-type client-credentials))
     (failure 400 "unsupported_grant_type" (format "grant_type ~s is not supported here" grant-type))]
    [(not (equal? assertion-type jwt-bearer))
     (failure 401 "invalid_client" (format "client_assertion_type must be ~a" jwt-bearer))]
    [(not assertion) (failure 401 "invalid_client" "no client_assertion")]
    [else
     (match (authenticate a assertion token-url)
       [(? string? why) (failure 401 "invalid_client" why)]
       [(? client? c)
        (define-values (requested _others bad) (read-scopes (or asked "")))
        (define granted (narrow requested (client-scopes c)))
        (cond
          [(not asked) (failure 400 "invalid_request" "no scope")]
          [(null? granted)
           (failure 400 "invalid_scope" (format "none of the scopes asked for is one this client may have (it may have: ~a)"
                                                (string-join (map scope-text (client-scopes c)) " ")))]
          [else
           (define token (issue! a (client-id c) granted))
           (values 200 (hasheq (string->symbol (row response-table "access_token")) token
                               (string->symbol (row response-table "token_type")) bearer
                               (string->symbol (row response-table "expires_in")) (authority-lifetime a)
                               (string->symbol (row response-table "scope"))
                               (string-join (map scope-text granted) " ")))])])]))

(define (issue! a client-id scopes #:patient [patient #f] #:user [user #f])
  (define token (random-token))
  (define now (authority-time a))
  (define expires (+ now (authority-lifetime a)))
  (store-put! (authority-store a 'tokens) token (grant client-id scopes expires patient user) expires now)
  token)

(define (grant-of a token) (store-ref (authority-store a 'tokens) token (authority-time a)))

;; authenticate : Authority assertion token-url -> Client | string   the client, or why not
(define header-alg (row header-table "alg"))
(define header-kid (row header-table "kid"))
(define header-jku (row header-table "jku"))
(define header-typ (row header-table "typ"))
(define (claim name) (string->symbol name))

(define (authenticate a assertion token-url)
  (match (jws-parts assertion)
    [#f "client_assertion is not a signed JWT"]
    [(list header claims _ _)
     (define missing (for/list ([n (in-list (table-required claims-table))] #:unless (hash-ref claims (claim n) #f)) n))
     (define iss (hash-ref claims (claim (row claims-table "iss")) #f))
     (define sub (hash-ref claims (claim (row claims-table "sub")) #f))
     (define aud (hash-ref claims (claim (row claims-table "aud")) #f))
     (define exp (hash-ref claims (claim (row claims-table "exp")) #f))
     (define jti (hash-ref claims (claim (row claims-table "jti")) #f))
     (define c (and (string? iss) (hash-ref (authority-clients a) iss #f)))
     (define now (authority-time a))
     ;; the header's members as its table says them: alg, kid and typ required, typ "JWT"
     (define missing-header (for/list ([n (in-list (table-required header-table))] #:unless (hash-ref header (claim n) #f)) n))
     (cond
       [(pair? missing-header) (format "the JWT header lacks ~a" (string-join missing-header ", "))]
       [(not (equal? (hash-ref header (claim header-typ) #f) (row-fixed header-table "typ")))
        (format "the JWT header's typ must be ~a" (row-fixed header-table "typ"))]
       [(pair? missing) (format "the JWT lacks ~a" (string-join missing ", "))]
       [(not c) (format "no client ~s is registered" iss)]
       [(not (equal? iss sub)) "iss and sub must both be the client_id"]
       [(not (if (list? aud) (member token-url aud) (equal? aud token-url))) (format "aud must be the token endpoint, ~a" token-url)]
       [(not (real? exp)) "exp is not a number"]
       [(<= exp now) "the JWT has expired"]
       [(> exp (+ now max-assertion-seconds)) "exp is more than five minutes away"]
       [(store-ref (authority-store a 'seen) (cons iss jti) now) "this jti was used before"]
       [else
        (define keys (candidate-keys a c header))
        (cond
          [(string? keys) keys]
          [(not (= (length keys) 1)) (format "~a keys match kid ~s and the algorithm (one must)" (length keys) (hash-ref header (claim header-kid) #f))]
          [(not (jws-verify assertion (car keys))) "the signature does not verify"]
          ;; the jti is claimed once the signature holds, and kept until the assertion expires: of
          ;; two requests with one assertion at once, one is taken
          [(not (store-claim! (authority-store a 'seen) (cons iss jti) #t exp now)) "this jti was used before"]
          [else c])])]))

;; candidate-keys : Authority Client header -> (listof jwk) | string   the signature's key, by the
;; specification's algorithm: a `jku` only when it is the registered JWK Set url
(define (candidate-keys a c header)
  (define jku (hash-ref header (claim header-jku) #f))
  (define alg (hash-ref header (claim header-alg) #f))
  (define kid (hash-ref header (claim header-kid) #f))
  (define set
    (cond
      [jku (and (equal? jku (client-jwks-uri c)) ((authority-fetch a) jku))]
      [(client-jwks c) (client-jwks c)]
      [(client-jwks-uri c) ((authority-fetch a) (client-jwks-uri c))]
      [else #f]))
  (cond
    [(and jku (not (equal? jku (client-jwks-uri c)))) "jku is not the JWK Set url this client registered"]
    [(not (hash? set)) "the client's JWK Set could not be read"]
    [(not (string? alg)) "the JWT names no alg"]
    [else (for/list ([k (in-list (hash-ref set 'keys '()))]
                     #:when (and (hash? k) (equal? (hash-ref k 'kid #f) kid) (jwk-fits? k alg)))
            (jwk-public k))]))


(module+ test
  (require rackunit racket/system racket/port racket/file)
  ;; a client's key, made by the openssl command line, read back as a JWK
  (define openssl (find-executable-path "openssl"))
  (when openssl
    (define dir (make-temporary-directory))
    (define pem (build-path dir "ec.pem"))
    (parameterize ([current-error-port (open-output-nowhere)])
      (system* openssl "genpkey" "-algorithm" "EC" "-pkeyopt" "ec_paramgen_curve:P-384" "-out" (path->string pem)))
    (define text (with-output-to-string (lambda () (system* openssl "pkey" "-in" (path->string pem) "-text" "-noout"))))
    (define (hex name)
      (define m (regexp-match (pregexp (string-append "(?m:^" name ":\\s*\n((?:\\s+[0-9a-f:]+\n)+))")) text))
      (define h (regexp-replace* #px"[\\s:]" (cadr m) ""))
      (apply bytes (for/list ([i (in-range 0 (string-length h) 2)]) (string->number (substring h i (+ i 2)) 16))))
    (define pub (hex "pub"))
    (define key (hasheq 'kty "EC" 'crv "P-384" 'kid "k1" 'd (base64url-encode (hex "priv"))
                        'x (base64url-encode (subbytes pub 1 49)) 'y (base64url-encode (subbytes pub 49 97))))
    (delete-directory/files dir)
    (define clients (read-clients (hasheq 'clients (list (hasheq 'client_id "svc" 'jwks (hasheq 'keys (list key))
                                                                 'scope "system/*.rs system/Observation.c")))))
    (check-false (hash-ref (car (hash-ref (client-jwks (car clients)) 'keys)) 'd #f) "the private part is not kept")
    (define clock (box 1000))
    (define a (make-authority clients #:now (lambda () (unbox clock))))
    (define url "http://example.org/fhir/token")
    (define (assertion #:iss [iss "svc"] #:aud [aud url] #:exp [exp 1200] #:jti [jti (number->string (random 1000000))] #:key [k key])
      (jws-sign (hasheq 'iss iss 'sub iss 'aud aud 'exp exp 'jti jti) k #:alg "ES384" #:kid "k1"))
    (define (ask #:grant [g "client_credentials"] #:type [t "urn:ietf:params:oauth:client-assertion-type:jwt-bearer"]
                 #:assertion [as (assertion)] #:scope [s "system/Patient.rs"])
      (token-request a (list (cons "grant_type" g) (cons "client_assertion_type" t) (cons "client_assertion" as) (cons "scope" s)) url))
    (define-values (st js) (ask))
    (check-equal? st 200)
    (check-equal? (hash-ref js 'token_type) "bearer")
    (check-equal? (hash-ref js 'scope) "system/Patient.rs")
    (check-equal? (map scope-text (grant-scopes (grant-of a (hash-ref js 'access_token)))) '("system/Patient.rs"))
    ;; asked for more than allowed: narrowed; nothing allowed: invalid_scope
    (let-values ([(st js) (ask #:scope "system/Patient.rs system/Patient.d")]) (check-equal? (hash-ref js 'scope) "system/Patient.rs"))
    (let-values ([(st js) (ask #:scope "system/Patient.d")]) (check-equal? (list st (hash-ref js 'error)) '(400 "invalid_scope")))
    ;; each way an assertion is wrong
    (for ([bad (list (lambda () (ask #:grant "password"))
                     (lambda () (ask #:type "not_an_assertion_type"))
                     (lambda () (ask #:assertion "not.a.jwt"))
                     (lambda () (ask #:assertion (assertion #:iss "nobody")))
                     (lambda () (ask #:assertion (assertion #:aud "http://elsewhere/token")))
                     (lambda () (ask #:assertion (assertion #:exp 900)))
                     (lambda () (ask #:assertion (assertion #:exp 5000)))
                     (lambda () (let ([as (assertion #:jti "same")]) (ask #:assertion as) (ask #:assertion as))))]
          [want '(400 401 401 401 401 401 401 401)])
      (define-values (st js) (bad))
      (check-equal? st want (hash-ref js 'error_description)))
    ;; a header without its kid, or of another typ
    (let-values ([(st js) (ask #:assertion (jws-sign (hasheq 'iss "svc" 'sub "svc" 'aud url 'exp 1200 'jti "nokid") key #:alg "ES384"))])
      (check-equal? (list st (hash-ref js 'error_description)) '(401 "the JWT header lacks kid")))
    (let-values ([(st js) (ask #:assertion (jws-sign (hasheq 'iss "svc" 'sub "svc" 'aud url 'exp 1200 'jti "typ") key #:alg "ES384" #:kid "k1" #:typ "at+jwt"))])
      (check-equal? (list st (hash-ref js 'error_description)) '(401 "the JWT header's typ must be JWT")))
    ;; signed by a key not registered
    (define other (hash-set key 'd (base64url-encode (make-bytes 48 7))))
    (let-values ([(st js) (ask #:assertion (assertion #:key other))])
      (check-equal? (list st (hash-ref js 'error_description)) '(401 "the signature does not verify")))
    ;; a token outlives nothing: past its lifetime it is no token
    (set-box! clock 2000)
    (check-false (grant-of a (hash-ref js 'access_token)))
    ;; a public client: no key, its redirect urls and its other scopes kept
    (match-define (list public-app) (read-clients (hasheq 'clients (list (hasheq 'client_id "app" 'token_endpoint_auth_method "none"
                                                                          'redirect_uris '("http://app/cb")
                                                                          'scope "launch/patient openid fhirUser patient/*.rs")))))
    (check-true (client-public? public-app))
    (check-equal? (client-others public-app) '("launch/patient" "openid" "fhirUser"))
    (check-equal? (client-redirect-uris public-app) '("http://app/cb"))))
