#lang racket/base

;;; auth/launch.rkt — an app's launch, standalone or from an EHR: the authorization endpoint, the
;;; authorization code exchanged for a token, refresh tokens, the id_token, the discovery documents,
;;; and an EHR session that opens an app (a stand-in, below).
;;;
;;; app-launch.md's steps, as its tables name them (generated, fhir/smart/spec): an app sends the
;;; user to the authorization endpoint with `response_type`, `client_id`, `redirect_uri`, `scope`,
;;; `state`, `aud`, `code_challenge`, `code_challenge_method`; the user decides; the endpoint
;;; redirects back with `code` and `state`; the app posts `grant_type`, `code`, `redirect_uri`,
;;; `code_verifier` (and `client_id`, or a signed assertion) to the token endpoint and receives an
;;; access token, its scope, the launch context (scopes-and-launch-context.md's table: `patient`,
;;; `need_patient_banner`), an `id_token` when `openid` was granted, a `refresh_token` when
;;; `offline_access` or `online_access` was. A refresh token is posted back with `grant_type`
;;; `refresh_token` for a new access token of the same or fewer scopes.
;;;
;;; What the user decides is a page this server writes: who they are (a Patient or Practitioner the
;;; store holds) and which patient is in context. It is a stand-in for a login, said so on the page
;;; (the plan's decision 2): anyone who can reach it can sign in as anyone.
;;;
;;; An EHR launch (app-launch.md, "Launch App: EHR Launch"): the EHR opens the app's launch url
;;; with `iss` (this server) and `launch`, an opaque id for the session's context; the app asks
;;; for the scope `launch` and echoes `launch` to the authorization endpoint; the context — the
;;; user, the patient, the encounter — is the EHR session's, and the token response carries it
;;; (`patient`, `encounter`). This server has no EHR, so the EHR session is a page too (`ehr`, at
;;; `/ehr-launch`): who is signed in, the patient and encounter open, and the app's launch url;
;;; it answers by sending the browser there. A stand-in as the other page is, said on it.
;;;
;;; Written here from other specifications' prose, each cited where it is used: RFC 6749 4.1.2.1's
;;; authorization errors, RFC 7636 4.6 (S256: BASE64URL(SHA256(code_verifier))), OpenID Connect
;;; Core 2's id_token claims beyond JWT's (`iat`, `nonce`), OpenID Connect Discovery 3's fields.
;;;
;;; A Launch is the authority's `launches` table: (cons 'pending id) -> Pending, (cons 'code c) ->
;;; Code, (cons 'refresh r) -> Refresh, 'key -> the server's signing key (a private RSA JWK).
;;; A Pending is (pending client-id redirect state scopes others challenge nonce ehr expires)
;;; A Code is (code client-id redirect challenge scopes others patient user encounter nonce expires)
;;; An Ehr is (ehr user patient encounter expires)   (cons 'ehr id) -> Ehr: a launch's context, each
;;;   part "Type/id" (user) or an id, or #f
;;; A Refresh is (refresh client-id scopes others patient user)

(require racket/contract racket/list racket/match racket/string json net/uri-codec net/url
         (only-in racket/random crypto-random-bytes)
         fhir/kernel/smart-definition
         (rename-in (only-in fhir/smart/spec
                             table:app-launch/launch-app-ehr-launch/request
                             table:app-launch/obtain-authorization-code/request
                             table:app-launch/obtain-authorization-code/response
                             table:app-launch/obtain-access-token/request
                             table:app-launch/obtain-access-token/response
                             table:app-launch/refresh-access-token/request
                             table:app-launch/refresh-access-token/response
                             table:backend-services/obtain-access-token/request
                             table:client-confidential-asymmetric/authenticating-to-the-token-endpoint/request/parameters
                             table:client-confidential-asymmetric/authenticating-to-the-token-endpoint/request/authentication-jwt-claims
                             table:scopes-and-launch-context/quick-start
                             table:scopes-and-launch-context/scopes-for-requesting-context-data
                             table:scopes-and-launch-context/scopes-for-requesting-context-data/launch-context-arrives-with-your-access-token
                             table:scopes-and-launch-context/scopes-for-requesting-a-refresh-token)
                    [table:app-launch/launch-app-ehr-launch/request ehr-table]
                    [table:app-launch/obtain-authorization-code/request authorize-table]
                    [table:app-launch/obtain-authorization-code/response redirect-table]
                    [table:app-launch/obtain-access-token/request exchange-table]
                    [table:app-launch/obtain-access-token/response token-table]
                    [table:app-launch/refresh-access-token/request refresh-table]
                    [table:app-launch/refresh-access-token/response refreshed-table]
                    [table:backend-services/obtain-access-token/request backend-table]
                    [table:client-confidential-asymmetric/authenticating-to-the-token-endpoint/request/parameters assertion-table]
                    [table:client-confidential-asymmetric/authenticating-to-the-token-endpoint/request/authentication-jwt-claims claims-table]
                    [table:scopes-and-launch-context/quick-start scopes-table]
                    [table:scopes-and-launch-context/scopes-for-requesting-context-data context-scopes-table]
                    [table:scopes-and-launch-context/scopes-for-requesting-context-data/launch-context-arrives-with-your-access-token context-table]
                    [table:scopes-and-launch-context/scopes-for-requesting-a-refresh-token refresh-scopes-table])
         (only-in fhir/core/r4/codes code:compartment-type code:http-verb)
         "names.rkt" "jose.rkt" "scopes.rkt" "authority.rkt")

(provide
 (contract-out
  ;; authorize : Authority method params base people -> Answer
  ;;   params : (listof (cons string string))   the query, or the form posted
  ;;   people : -> (listof (list type id label))   who a user may sign in as (the store's)
  ;;   An Answer is (list 'redirect url) | (list 'page status html)
  [authorize (-> authority? string? (listof (cons/c string? string?)) string?
                 (-> (listof (list/c string? string? string?)))
                 (or/c (list/c 'redirect string?) (list/c 'page exact-integer? string?)))]
  ;; ehr : Authority method params base people -> Answer   the EHR session that launches an app:
  ;;   GET its page; POST (user, patient, encounter, launch_url) opens a launch and redirects to
  ;;   the app's launch url with `iss` and `launch`. people lists Encounters too.
  [ehr (-> authority? string? (listof (cons/c string? string?)) string?
           (-> (listof (list/c string? string? string?)))
           (or/c (list/c 'redirect string?) (list/c 'page exact-integer? string?)))]
  ;; token-endpoint : Authority form base -> (values status jsexpr)   every grant type this server
  ;;   takes: a Backend Services assertion, an authorization code, a refresh token
  [token-endpoint (-> authority? (listof (cons/c string? string?)) string? (values exact-integer? hash?))]
  ;; smart-configuration : Authority base -> jsexpr   .well-known/smart-configuration
  [smart-configuration (-> authority? string? hash?)]
  ;; openid-configuration : Authority base -> jsexpr  .well-known/openid-configuration
  [openid-configuration (-> authority? string? hash?)]
  ;; jwks : Authority -> jsexpr   the server's public signing key, as a JWK Set
  [jwks (-> authority? hash?)]))

(struct pending (client-id redirect state scopes others challenge nonce ehr expires) #:transparent)
(struct code (client-id redirect challenge scopes others patient user encounter nonce expires) #:transparent)
(struct ehr-session (user patient encounter expires) #:transparent)
(struct refresh (client-id scopes others patient user) #:transparent)

;; RFC 6749 4.1.2.1: the authorization endpoint's errors (prose, not a package)
(define authorization-errors '("invalid_request" "unauthorized_client" "access_denied" "unsupported_response_type"
                               "invalid_scope" "server_error" "temporarily_unavailable"))
;; RFC 6749 5.2: the token endpoint's
(define token-errors '("invalid_request" "invalid_client" "invalid_grant" "unauthorized_client"
                       "unsupported_grant_type" "invalid_scope"))
(define (error-code code codes) (or (and (member code codes) code) (error 'launch "not RFC 6749's: ~a" code)))

;; the paths this server answers them at
(define authorize-path "/authorize")
(define token-path "/token")
(define jwks-path "/.well-known/jwks.json")

;; how long a pending decision and a code live (RFC 6749 4.1.2: "a maximum authorization code
;; lifetime of 10 minutes is RECOMMENDED")
(define code-seconds 600)

(define (now a) ((authority-now a)))
(define (field-sym name) (string->symbol name))
(define (param params name) (let ([p (assoc name params)]) (and p (cdr p))))
(define (random-id) (base64url-encode (crypto-random-bytes 24)))

;; the scopes other than resource scopes this server grants: the identity, launch-context and
;; refresh scopes of the pages' tables
(define context-scopes (table-names context-scopes-table))
(define refreshing-scopes (table-names refresh-scopes-table))
(define known-others (remove-duplicates (append (table-names scopes-table) context-scopes refreshing-scopes)))
(define openid (row scopes-table "openid"))
(define fhir-user (row scopes-table "fhirUser"))
(define launch-patient (row context-scopes-table "launch/patient"))
(define launch-scope (row scopes-table "launch"))
(define ehr-path "/ehr-launch")
(define patient-context "patient")   ; a scope context (fhir/smart/spec's `scope-contexts`)

;; ---- the authorization endpoint ----------------------------------------------------------------
(define (authorize a method params base people)
  (define decision (param params "request"))
  (if decision
      (decided a decision params)
      (asked a params base people)))

;; page : status title body -> Answer
(define (page status title body)
  (list 'page status
        (string-append "<!doctype html><html><head><meta charset=\"utf-8\"><title>" (h title) "</title></head><body>"
                       "<h1>" (h title) "</h1>" body "</body></html>")))
(define (h s) (let* ([s (string-replace s "&" "&amp;")] [s (string-replace s "<" "&lt;")] [s (string-replace s ">" "&gt;")])
                (string-replace s "\"" "&quot;")))

;; back : redirect state pairs -> Answer   the redirect url with what the app is told
(define (back redirect state pairs)
  (define all (append pairs (if state (list (cons (row redirect-table "state") state)) '())))
  (list 'redirect (string-append redirect (if (string-contains? redirect "?") "&" "?")
                                 (alist->form-urlencoded (for/list ([p (in-list all)]) (cons (string->symbol (car p)) (cdr p)))))))
(define (refused redirect state code description)
  (back redirect state (list (cons "error" (error-code code authorization-errors)) (cons "error_description" description))))

(define (same-base? a b) (equal? (string-trim a "/" #:left? #f) (string-trim b "/" #:left? #f)))

;; asked : the app's request, checked; the page for the user, or the error the app is sent back
(define (asked a params base people)
  (define-syntax-rule (p name) (param params (row authorize-table name)))
  (define c (let ([id (p "client_id")]) (and id (hash-ref (authority-clients a) id #f))))
  (define redirect (p "redirect_uri"))
  (define state (p "state"))
  (cond
    ;; RFC 6749 4.1.2.1: with no client or a redirect it did not register, nothing is sent back
    [(not c) (page 400 "Unknown client" (format "<p>No client ~s is registered with this server.</p>" (h (or (p "client_id") ""))))]
    [(not (and redirect (member redirect (client-redirect-uris c))))
     (page 400 "Unregistered redirect" (format "<p>~a is not a redirect_uri client ~a registered.</p>" (h (or redirect "(none)")) (h (client-id c))))]
    [(not (equal? (p "response_type") (row-fixed authorize-table "response_type")))
     (refused redirect state "unsupported_response_type" (format "response_type must be ~a" (row-fixed authorize-table "response_type")))]
    [(not (and (p "aud") (same-base? (p "aud") base)))
     (refused redirect state "invalid_request" (format "aud must be this FHIR server, ~a" base))]
    [(not (p "code_challenge")) (refused redirect state "invalid_request" "PKCE: a code_challenge is required")]
    ;; conformance.md: S256 SHALL be supported and plain SHALL NOT
    [(not (equal? (p "code_challenge_method") "S256")) (refused redirect state "invalid_request" "PKCE: code_challenge_method must be S256")]
    [else
     (define-values (requested others _bad) (read-scopes (or (p "scope") "")))
     (define granted (narrow requested (client-scopes c)))
     (define granted-others (filter (lambda (o) (and (member o known-others) (member o (client-others c)))) others))
     ;; an EHR launch: the scope `launch` granted, and `launch` naming a session that is open
     (define session
       (and (member launch-scope granted-others)
            (let ([s (and (p "launch") (hash-ref (authority-launches a) (cons 'ehr (p "launch")) #f))])
              (and s (<= (now a) (ehr-session-expires s)) s))))
     (cond
       [(and (null? granted) (null? granted-others))
        (refused redirect state "invalid_scope" "none of the scopes asked for is one this client may have")]
       [(and (member launch-scope granted-others) (not session))
        (refused redirect state "invalid_request"
                 (if (p "launch") "launch names no EHR launch open on this server" "the scope launch was asked for without a launch parameter"))]
       [else
        (define id (random-id))
        (hash-set! (authority-launches a) (cons 'pending id)
                   (pending (client-id c) redirect state granted granted-others (p "code_challenge") (param params "nonce")
                            session (+ (now a) code-seconds)))
        (decision-page id c granted granted-others session (people))])]))

;; needs-patient? : scopes others -> boolean   "If an application requests a FHIR Resource scope
;; which is restricted to a single patient … the EHR SHALL establish a patient in context"
(define (needs-patient? scopes others)
  (or (member launch-patient others) (ormap (lambda (s) (equal? (scope-context s) patient-context)) scopes)))

(define patient-type (code:compartment-type "Patient"))
(define encounter-type (code:compartment-type "Encounter"))
(define user-types (list patient-type (code:compartment-type "Practitioner")))

;; session-text : Ehr -> html   what the EHR session already says
(define (session-text s)
  (format "<p>From the EHR launch: ~a</p>"
          (h (string-join (filter values (list (and (ehr-session-user s) (string-append "signed in as " (ehr-session-user s)))
                                               (and (ehr-session-patient s) (string-append "patient " (ehr-session-patient s)))
                                               (and (ehr-session-encounter s) (string-append "encounter " (ehr-session-encounter s)))))
                          ", "))))

(define (decision-page id c scopes others session choices)
  (define (options pred)
    (string-append*
     (for/list ([x (in-list choices)] #:when (pred x))
       (match-define (list type rid label) x)
       (format "<option value=\"~a/~a\">~a/~a — ~a</option>" (h type) (h rid) (h type) (h rid) (h label)))))
  (page 200 "Authorize"
        (string-append
         "<p><strong>This page signs anyone in as anyone: it stands in for a login.</strong></p>"
         (format "<p>Client <code>~a</code> asks for: <code>~a</code></p>" (h (client-id c))
                 (h (string-join (append (map scope-text scopes) others) " ")))
         "<form method=\"post\" action=\"authorize\">"
         (format "<input type=\"hidden\" name=\"request\" value=\"~a\">" (h id))
         (if session (session-text session) "")
         (if (and session (ehr-session-user session))
             ""
             (string-append "<p><label>Signed in as <select name=\"user\" id=\"user\">"
                            (options (lambda (x) (member (car x) user-types))) "</select></label></p>"))
         (if (and (needs-patient? scopes others) (not (and session (ehr-session-patient session))))
             (string-append "<p><label>Patient in context <select name=\"patient\" id=\"patient\">"
                            (options (lambda (x) (equal? (car x) patient-type))) "</select></label></p>")
             "")
         "<p><button type=\"submit\" name=\"decision\" value=\"allow\" id=\"submit\">Allow</button> "
         "<button type=\"submit\" name=\"decision\" value=\"deny\" id=\"deny\">Deny</button></p></form>")))

;; decided : the user's answer to the page
(define (decided a id params)
  (define pd (hash-ref (authority-launches a) (cons 'pending id) #f))
  (hash-remove! (authority-launches a) (cons 'pending id))
  (cond
    [(or (not pd) (> (now a) (pending-expires pd))) (page 400 "Expired" "<p>This authorization request is no longer open; the app must ask again.</p>")]
    [(not (equal? (param params "decision") "allow"))
     (refused (pending-redirect pd) (pending-state pd) "access_denied" "the user did not allow it")]
    [else
     (define session (pending-ehr pd))
     (define user (or (and session (ehr-session-user session)) (user-param (param params "user"))))
     (define patient
       (cond [(and session (ehr-session-patient session))]
             [(param params "patient") => patient-param]
             [(and user (string-prefix? user (string-append patient-type "/"))) (substring user (add1 (string-length patient-type)))]
             [else #f]))
     (cond
       [(and (needs-patient? (pending-scopes pd) (pending-others pd)) (not patient))
        (refused (pending-redirect pd) (pending-state pd) "access_denied" "no patient was chosen")]
       [else
        (define c (random-id))
        (hash-set! (authority-launches a) (cons 'code c)
                   (code (pending-client-id pd) (pending-redirect pd) (pending-challenge pd) (pending-scopes pd) (pending-others pd)
                         patient user (and session (ehr-session-encounter session)) (pending-nonce pd) (+ (now a) code-seconds)))
        (back (pending-redirect pd) (pending-state pd) (list (cons (row redirect-table "code") c)))])]))

;; the user and the patient as a form gives them: "Type/id", and an id (or Patient/id)
(define (user-param u) (and u (regexp-match? #px"^[A-Z][A-Za-z]+/[A-Za-z0-9.-]+$" u) u))
(define (patient-param p) (let ([m (and p (regexp-match #px"^(?:Patient/)?([A-Za-z0-9.-]+)$" p))]) (and m (cadr m))))
(define (encounter-param e) (let ([m (and e (regexp-match #px"^(?:Encounter/)?([A-Za-z0-9.-]+)$" e))]) (and m (cadr m))))

;; ---- the EHR session that launches an app ------------------------------------------------------------
;; how long an opened launch may be taken up
(define launch-seconds 600)

(define (ehr a method params base people)
  (cond
    [(equal? method (code:http-verb "POST"))
     (define launch-url (param params "launch_url"))
     (cond
       [(not (and launch-url (regexp-match? #rx"^https?://" launch-url)))
        (page 400 "No launch url" "<p>launch_url must be the app's launch url (http or https).</p>")]
       [else
        (define id (random-id))
        (hash-set! (authority-launches a) (cons 'ehr id)
                   (ehr-session (user-param (param params "user")) (patient-param (param params "patient"))
                                (encounter-param (param params "encounter")) (+ (now a) launch-seconds)))
        (define-syntax-rule (e name) (string->symbol (row ehr-table name)))
        (list 'redirect (string-append launch-url (if (string-contains? launch-url "?") "&" "?")
                                       (alist->form-urlencoded (list (cons (e "iss") base) (cons (e "launch") id)))))])]
    [else
     (define choices (people))
     (define (options pred none?)
       (string-append
        (if none? "<option value=\"\">(none)</option>" "")
        (string-append*
         (for/list ([x (in-list choices)] #:when (pred x))
           (match-define (list type rid label) x)
           (format "<option value=\"~a/~a\">~a/~a — ~a</option>" (h type) (h rid) (h type) (h rid) (h label))))))
     (define (of type) (lambda (x) (equal? (car x) type)))
     (page 200 "EHR launch"
           (string-append
            "<p><strong>This page stands in for an EHR session: anyone can open a launch as anyone.</strong></p>"
            (format "<form method=\"post\" action=\"~a\">" (h (substring ehr-path 1)))
            "<p><label>App launch url <input name=\"launch_url\" id=\"launch_url\" size=\"60\"></label></p>"
            "<p><label>Signed in as <select name=\"user\" id=\"user\">" (options (lambda (x) (member (car x) user-types)) #f) "</select></label></p>"
            "<p><label>Patient <select name=\"patient\" id=\"patient\">" (options (of patient-type) #t) "</select></label></p>"
            "<p><label>Encounter <select name=\"encounter\" id=\"encounter\">" (options (of encounter-type) #t) "</select></label></p>"
            "<p><button type=\"submit\" id=\"submit\">Launch</button></p></form>"))]))

;; ---- the token endpoint ------------------------------------------------------------------------
(define (failure status code description)
  (values status (hasheq 'error (error-code code token-errors) 'error_description description)))

(define (token-endpoint a form base)
  (define grant-type (param form (row backend-table "grant_type")))
  (cond
    [(equal? grant-type (row-fixed backend-table "grant_type")) (token-request a form (string-append base token-path))]
    [(equal? grant-type (row-fixed exchange-table "grant_type")) (exchange a form base)]
    [(equal? grant-type (row-fixed refresh-table "grant_type")) (refreshed a form base)]
    [(not grant-type) (failure 400 "invalid_request" "no grant_type")]
    [else (failure 400 "unsupported_grant_type" (format "grant_type ~s is not supported here" grant-type))]))

;; client-of : Authority form base client-id -> Client | string   who is asking: a confidential
;; client by its signed assertion (client-confidential-asymmetric.md), a public one by its id
(define (client-of a form base expected)
  (define assertion (param form (row assertion-table "client_assertion")))
  (cond
    [assertion
     (if (equal? (param form (row assertion-table "client_assertion_type")) (row-fixed assertion-table "client_assertion_type"))
         (authenticate a assertion (string-append base token-path))
         (format "client_assertion_type must be ~a" (row-fixed assertion-table "client_assertion_type")))]
    [else
     (define id (or (param form (row exchange-table "client_id")) expected))
     (define c (and id (hash-ref (authority-clients a) id #f)))
     (cond [(not c) "no client"]
           [(not (client-public? c)) (format "client ~a is confidential: it authenticates with a signed client_assertion" id)]
           [else c])]))

;; RFC 7636 4.6: S256 is BASE64URL(SHA256(ASCII(code_verifier)))
(define (s256 verifier) (base64url-encode (sha256-bytes (string->bytes/utf-8 verifier))))

(define (exchange a form base)
  (define-syntax-rule (f name) (param form (row exchange-table name)))
  (define cd (and (f "code") (hash-ref (authority-launches a) (cons 'code (f "code")) #f)))
  (when cd (hash-remove! (authority-launches a) (cons 'code (f "code"))))   ; a code is used once
  (cond
    [(not cd) (failure 400 "invalid_grant" "the code is not one this server issued, or it was used")]
    [(> (now a) (code-expires cd)) (failure 400 "invalid_grant" "the code has expired")]
    [else
     (match (client-of a form base (code-client-id cd))
       [(? string? why) (failure 401 "invalid_client" why)]
       [c
        (cond
          [(not (equal? (client-id c) (code-client-id cd))) (failure 400 "invalid_grant" "the code was issued to another client")]
          [(not (equal? (f "redirect_uri") (code-redirect cd))) (failure 400 "invalid_grant" "redirect_uri is not the one the code was asked with")]
          [(not (and (f "code_verifier") (equal? (s256 (f "code_verifier")) (code-challenge cd))))
           (failure 400 "invalid_grant" "PKCE: the code_verifier does not match the code_challenge")]
          [else (values 200 (issued a c (code-scopes cd) (code-others cd) (code-patient cd) (code-user cd) (code-encounter cd)
                                    (code-nonce cd) base))])])]))

;; own-user : (listof string) user -> user | #f   the user a token may read as its fhirUser: only
;; when `openid` and `fhirUser` were granted (auth/enforce.rkt)
(define (own-user others user)
  (and user (member openid others) (member fhir-user others) user))

;; issued : … -> jsexpr   the access token response, with its launch context
(define (issued a c scopes others patient user encounter nonce base)
  (define token (issue! a (client-id c) scopes #:patient patient #:user (own-user others user)))
  (define refresh-token
    (and (ormap (lambda (o) (member o refreshing-scopes)) others)
         (let ([r (random-id)])
           (hash-set! (authority-launches a) (cons 'refresh r) (refresh (client-id c) scopes others patient user))
           r)))
  (define-syntax-rule (k name) (field-sym (row token-table name)))
  (define-syntax-rule (ctx name) (field-sym (row context-table name)))
  (for/fold ([js (hasheq (k "access_token") token
                         (k "token_type") (row-fixed token-table "token_type")
                         (k "expires_in") (authority-lifetime a)
                         (k "scope") (string-join (append (map scope-text scopes) others) " "))])
            ([entry (in-list (list (and refresh-token (cons (k "refresh_token") refresh-token))
                                   (and (member openid others) user (cons (k "id_token") (id-token a c user others nonce base)))
                                   (and patient (cons (ctx "patient") patient))
                                   (and encounter (cons (ctx "encounter") encounter))
                                   ;; a standalone launch has no EHR around it to show whose record this is
                                   (and patient (cons (ctx "need_patient_banner") #t))))]
            #:when entry)
    (hash-set js (car entry) (cdr entry))))

(define (refreshed a form base)
  (define-syntax-rule (f name) (param form (row refresh-table name)))
  (define rf (and (f "refresh_token") (hash-ref (authority-launches a) (cons 'refresh (f "refresh_token")) #f)))
  (cond
    [(not rf) (failure 400 "invalid_grant" "the refresh_token is not one this server issued")]
    [else
     (match (client-of a form base (refresh-client-id rf))
       [(? string? why) (failure 401 "invalid_client" why)]
       [c
        (define-values (asked asked-others _bad) (read-scopes (or (f "scope") "")))
        (define scopes (if (f "scope") (narrow asked (refresh-scopes rf)) (refresh-scopes rf)))
        (define others (if (f "scope") (filter (lambda (o) (member o (refresh-others rf))) asked-others) (refresh-others rf)))
        (cond
          [(not (equal? (client-id c) (refresh-client-id rf))) (failure 400 "invalid_grant" "the refresh_token was issued to another client")]
          [(and (f "scope") (< (+ (length scopes) (length others)) (+ (length asked) (length asked-others))))
           (failure 400 "invalid_scope" "a refresh may ask for the scopes it was granted, or fewer")]
          [else
           (define token (issue! a (client-id c) scopes #:patient (refresh-patient rf)
                                 #:user (own-user others (refresh-user rf))))
           (define-syntax-rule (k name) (field-sym (row refreshed-table name)))
           (values 200 (hasheq (k "access_token") token
                               (k "token_type") (row-fixed token-table "token_type")
                               (k "expires_in") (authority-lifetime a)
                               (k "scope") (string-join (append (map scope-text scopes) others) " ")
                               (k "refresh_token") (f "refresh_token")))])])]))

;; ---- the id_token -------------------------------------------------------------------------------
;; the server's signing key: made the first time one is needed, kept for the process
(define (server-key a)
  (or (hash-ref (authority-launches a) 'key #f)
      (let ([k (hash-set (rsa-generate) 'kid (random-id))])
        (hash-set! (authority-launches a) 'key k)
        k)))

;; scopes-and-launch-context.md: "The EHR SHALL support Signing ID Tokens with RSA SHA-256"
(define id-token-alg "RS256")

;; id-token : … -> string   OpenID Connect Core 2: iss, sub, aud, exp, iat (and nonce when the
;; request carried one); SMART's fhirUser, the user's url, when fhirUser was granted
(define (id-token a c user others nonce base)
  (define key (server-key a))
  (define t (now a))
  (define-syntax-rule (claim name) (field-sym (row claims-table name)))
  (define claims
    (for/fold ([js (hasheq (claim "iss") base (claim "sub") user (claim "aud") (client-id c)
                           (claim "exp") (+ t (authority-lifetime a)) 'iat t)])
              ([entry (in-list (list (and nonce (cons 'nonce nonce))
                                     (and (member fhir-user others) (cons (field-sym fhir-user) (string-append base "/" user)))))]
               #:when entry)
      (hash-set js (car entry) (cdr entry))))
  (jws-sign claims key #:alg id-token-alg #:kid (hash-ref key 'kid)))

(define (jwks a)
  (define key (server-key a))
  (hasheq 'keys (list (hash-set* (jwk-public key) 'alg id-token-alg 'use "sig"))))

;; ---- discovery --------------------------------------------------------------------------------------
(define (smart-configuration a base)
  (hasheq (field-sym (config-field "issuer")) base
          (field-sym (config-field "jwks_uri")) (string-append base jwks-path)
          (field-sym (config-field "authorization_endpoint")) (string-append base authorize-path)
          (field-sym (config-field "token_endpoint")) (string-append base token-path)
          (field-sym (config-field "grant_types_supported"))
          (list (row-fixed exchange-table "grant_type") (row-fixed backend-table "grant_type") (row-fixed refresh-table "grant_type"))
          ;; RFC 7591 2's methods: a signed assertion, or none (a public client)
          (field-sym (config-field "token_endpoint_auth_methods_supported")) '("private_key_jwt" "none")
          (field-sym (config-field "response_types_supported")) (list (row-fixed authorize-table "response_type"))
          (field-sym (config-field "scopes_supported"))
          (remove-duplicates (append* (for/list ([c (in-hash-values (authority-clients a))])
                                        (append (map scope-text (client-scopes c)) (client-others c)))))
          (field-sym (config-field "capabilities"))
          (list (capability "launch-standalone") (capability "launch-ehr") (capability "authorize-post")
                (capability "client-public") (capability "client-confidential-asymmetric")
                (capability "sso-openid-connect") (capability "context-banner") (capability "context-standalone-patient")
                (capability "context-ehr-patient") (capability "context-ehr-encounter")
                (capability "permission-offline") (capability "permission-patient") (capability "permission-user")
                (capability "permission-v1") (capability "permission-v2"))
          ;; REQUIRED whatever the server offers; S256 SHALL be included, plain SHALL NOT
          (field-sym (config-field "code_challenge_methods_supported")) '("S256")))

;; OpenID Connect Discovery 1.0 section 3's metadata (its prose; the four SMART also names are its)
(define (openid-configuration a base)
  (hasheq (field-sym (config-field "issuer")) base
          (field-sym (config-field "authorization_endpoint")) (string-append base authorize-path)
          (field-sym (config-field "token_endpoint")) (string-append base token-path)
          (field-sym (config-field "jwks_uri")) (string-append base jwks-path)
          (field-sym (config-field "response_types_supported")) (list (row-fixed authorize-table "response_type"))
          'subject_types_supported '("public")
          'id_token_signing_alg_values_supported (list id-token-alg)
          (field-sym (config-field "scopes_supported")) (list openid fhir-user)))

(module+ test
  (require rackunit)
  (define base "http://example.org/fhir")
  (define app (read-clients (hasheq 'clients (list (hasheq 'client_id "app" 'token_endpoint_auth_method "none"
                                                           'redirect_uris '("http://app/cb")
                                                           'scope "launch/patient openid fhirUser offline_access patient/*.rs")))))
  (define clock (box 1000))
  (define a (make-authority app #:now (lambda () (unbox clock))))
  (define people (lambda () '(("Patient" "85" "Amy") ("Practitioner" "p1" "Dr Who"))))
  (define verifier "a-verifier-of-enough-length-0123456789-abcdefghij")
  (define (ask . extra)
    (authorize a "GET" (append extra (list (cons "response_type" "code") (cons "client_id" "app") (cons "redirect_uri" "http://app/cb")
                                           (cons "scope" "launch/patient openid fhirUser offline_access patient/*.rs")
                                           (cons "state" "s1") (cons "aud" base)
                                           (cons "code_challenge" (s256 verifier)) (cons "code_challenge_method" "S256")))
               base people))
  (define (query-of url) (for/list ([p (in-list (url-query (string->url url)))]) (cons (symbol->string (car p)) (cdr p))))
  ;; the page, then the user's answer
  (match-define (list 'page 200 html) (ask))
  (check-true (string-contains? html "Patient/85"))
  (define id (cadr (regexp-match #rx"name=\"request\" value=\"([^\"]+)\"" html)))
  (match-define (list 'redirect to) (authorize a "POST" (list (cons "request" id) (cons "decision" "allow") (cons "user" "Patient/85") (cons "patient" "85")) base people))
  (check-true (string-prefix? to "http://app/cb?"))
  (define q (query-of to))
  (check-equal? (cdr (assoc "state" q)) "s1")
  (define the-code (cdr (assoc "code" q)))
  ;; the exchange: a wrong verifier, then the right one
  (define (trade verifier)
    (token-endpoint a (list (cons "grant_type" "authorization_code") (cons "code" the-code) (cons "redirect_uri" "http://app/cb")
                            (cons "code_verifier" verifier) (cons "client_id" "app")) base))
  (let-values ([(st js) (trade "wrong")]) (check-equal? (list st (hash-ref js 'error)) '(400 "invalid_grant")))
  ;; a code is used once: the failed trade spent it; ask again
  (match-define (list 'page 200 html2) (ask))
  (define id2 (cadr (regexp-match #rx"name=\"request\" value=\"([^\"]+)\"" html2)))
  (match-define (list 'redirect to2) (authorize a "POST" (list (cons "request" id2) (cons "decision" "allow") (cons "user" "Patient/85") (cons "patient" "85")) base people))
  (set! the-code (cdr (assoc "code" (query-of to2))))
  (define-values (st js) (trade verifier))
  (check-equal? st 200)
  (check-equal? (hash-ref js 'token_type) "Bearer")
  (check-equal? (hash-ref js 'patient) "85")
  (check-equal? (hash-ref js 'scope) "patient/*.rs launch/patient openid fhirUser offline_access")
  (check-equal? (grant-patient (grant-of a (hash-ref js 'access_token))) "85")
  ;; the id_token verifies with the published key and names the user
  (define idt (hash-ref js 'id_token))
  (check-true (jws-verify idt (car (hash-ref (jwks a) 'keys))))
  (match-define (list header claims _ _) (jws-parts idt))
  (check-equal? (hash-ref header 'alg) "RS256")
  (check-equal? (list (hash-ref claims 'iss) (hash-ref claims 'sub) (hash-ref claims 'aud) (hash-ref claims 'fhirUser))
                (list base "Patient/85" "app" (string-append base "/Patient/85")))
  ;; a refresh: the same scopes, the same patient; fewer scopes asked
  (define-values (rst rjs) (token-endpoint a (list (cons "grant_type" "refresh_token") (cons "refresh_token" (hash-ref js 'refresh_token))
                                                    (cons "client_id" "app")) base))
  (check-equal? rst 200)
  (check-equal? (grant-patient (grant-of a (hash-ref rjs 'access_token))) "85")
  (define-values (rst2 rjs2) (token-endpoint a (list (cons "grant_type" "refresh_token") (cons "refresh_token" (hash-ref js 'refresh_token))
                                                      (cons "scope" "patient/Observation.rs") (cons "client_id" "app")) base))
  (check-equal? (hash-ref rjs2 'scope) "patient/Observation.rs")
  (define-values (rst3 rjs3) (token-endpoint a (list (cons "grant_type" "refresh_token") (cons "refresh_token" (hash-ref js 'refresh_token))
                                                      (cons "scope" "patient/*.cruds") (cons "client_id" "app")) base))
  (check-equal? (list rst3 (hash-ref rjs3 'error)) '(400 "invalid_scope"))
  ;; what is refused before the page, and how: unknown client and redirect on a page, the rest sent back
  (check-equal? (car (authorize a "GET" (list (cons "client_id" "nobody")) base people)) 'page)
  (check-equal? (cadr (authorize a "GET" (list (cons "client_id" "app") (cons "redirect_uri" "http://evil/cb")) base people)) 400)
  (match-define (list 'redirect bad) (ask (cons "code_challenge_method" "plain")))
  (check-equal? (cdr (assoc "error" (query-of bad))) "invalid_request")
  (match-define (list 'redirect bad2) (ask (cons "aud" "http://elsewhere/fhir")))
  (check-equal? (cdr (assoc "error" (query-of bad2))) "invalid_request")
  ;; denied
  (match-define (list 'page 200 html3) (ask))
  (define id3 (cadr (regexp-match #rx"name=\"request\" value=\"([^\"]+)\"" html3)))
  (match-define (list 'redirect denied) (authorize a "POST" (list (cons "request" id3) (cons "decision" "deny")) base people))
  (check-equal? (cdr (assoc "error" (query-of denied))) "access_denied")
  ;; an EHR launch: the EHR session opens one; the app echoes it with the scope launch; the context
  ;; is the session's (user, patient, encounter), whatever the form says
  (define ehr-app (read-clients (hasheq 'clients (list (hasheq 'client_id "ehrapp" 'token_endpoint_auth_method "none"
                                                               'redirect_uris '("http://app/cb")
                                                               'scope "launch launch/patient launch/encounter openid fhirUser user/*.rs patient/*.rs")))))
  (define e (make-authority ehr-app #:now (lambda () (unbox clock))))
  (define ehr-people (lambda () '(("Patient" "85" "Amy") ("Practitioner" "p1" "Dr Who") ("Encounter" "e1" "Patient/85"))))
  (match-define (list 'page 200 ehr-html) (ehr e "GET" '() base ehr-people))
  (check-true (string-contains? ehr-html "Encounter/e1"))
  (check-equal? (car (ehr e "POST" (list (cons "launch_url" "javascript:x")) base ehr-people)) 'page)
  (match-define (list 'redirect opened)
    (ehr e "POST" (list (cons "launch_url" "http://app/launch") (cons "user" "Practitioner/p1") (cons "patient" "Patient/85")
                        (cons "encounter" "Encounter/e1")) base ehr-people))
  (check-true (string-prefix? opened "http://app/launch?"))
  (check-equal? (cdr (assoc "iss" (query-of opened))) base)
  (define launch-id (cdr (assoc "launch" (query-of opened))))
  (define (ask-ehr . extra)
    (authorize e "GET" (append extra (list (cons "response_type" "code") (cons "client_id" "ehrapp") (cons "redirect_uri" "http://app/cb")
                                           (cons "scope" "launch openid fhirUser user/*.rs patient/*.rs")
                                           (cons "state" "s2") (cons "aud" base)
                                           (cons "code_challenge" (s256 verifier)) (cons "code_challenge_method" "S256")))
               base ehr-people))
  ;; without the launch parameter, or with one that names nothing, it is sent back
  (match-define (list 'redirect no-launch) (ask-ehr))
  (check-equal? (cdr (assoc "error" (query-of no-launch))) "invalid_request")
  (match-define (list 'redirect bad-launch) (ask-ehr (cons "launch" "nothing")))
  (check-equal? (cdr (assoc "error" (query-of bad-launch))) "invalid_request")
  (match-define (list 'page 200 ehr-page) (ask-ehr (cons "launch" launch-id)))
  (check-true (string-contains? ehr-page "From the EHR launch"))
  (check-false (string-contains? ehr-page "name=\"user\""))
  (define eid (cadr (regexp-match #rx"name=\"request\" value=\"([^\"]+)\"" ehr-page)))
  (match-define (list 'redirect ehr-back)
    (authorize e "POST" (list (cons "request" eid) (cons "decision" "allow") (cons "user" "Patient/85") (cons "patient" "99")) base ehr-people))
  (define-values (est ejs)
    (token-endpoint e (list (cons "grant_type" "authorization_code") (cons "code" (cdr (assoc "code" (query-of ehr-back))))
                            (cons "redirect_uri" "http://app/cb") (cons "code_verifier" verifier) (cons "client_id" "ehrapp")) base))
  (check-equal? est 200)
  (check-equal? (list (hash-ref ejs 'patient) (hash-ref ejs 'encounter)) '("85" "e1"))
  (check-equal? (grant-user (grant-of e (hash-ref ejs 'access_token))) "Practitioner/p1")
  (match-define (list _ eclaims _ _) (jws-parts (hash-ref ejs 'id_token)))
  (check-equal? (hash-ref eclaims 'sub) "Practitioner/p1")
  ;; discovery
  (define conf (smart-configuration a base))
  (check-not-false (member "launch-ehr" (hash-ref conf 'capabilities)))
  (check-equal? (hash-ref conf 'authorization_endpoint) (string-append base "/authorize"))
  (check-not-false (member "authorization_code" (hash-ref conf 'grant_types_supported)))
  (check-equal? (hash-ref (openid-configuration a base) 'id_token_signing_alg_values_supported) '("RS256")))
