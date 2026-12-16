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
;;; A refresh token is used once (rotation): each refresh answers a new one, of the grant's own
;;; scopes, and the response table says the app "should discard any previous refresh_token". A
;;; token used a second time is taken to have leaked, and the whole grant it belongs to (its
;;; family) is revoked: every refresh token of it is refused from then on, and the user must
;;; launch the app again. How long a grant lasts is "a mechanism that the server chooses"
;;; (app-launch.md): `grant-seconds` from the user's decision, rotation does not extend it; an
;;; `online_access` grant without `offline_access` ("usable for as long as the end-user remains
;;; online") also ends when it has not been refreshed for `online-idle-seconds`. An access token
;;; already issued keeps its few minutes.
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
;;; What is kept between requests is the authority's stores (auth/store.rkt; each entry expires,
;;; and taking one is atomic): `pending` id -> Pending, `codes` code -> Code, `sessions` launch id
;;; -> Ehr, `refreshes` refresh token -> Refresh, `spent` a refresh token used once -> Refresh,
;;; `revoked` family -> #t; the id_token's key is `authority-key`.
;;; A Pending is (pending client-id redirect state scopes others challenge nonce session)
;;;   session : Ehr | #f   the EHR launch the request echoed
;;; A Code is (code client-id redirect challenge scopes others patient user encounter nonce)
;;; An Ehr is (ehr-session user patient encounter)   a launch's context: "Type/id" (the user) or an
;;;   id, each or #f
;;; A Refresh is (refresh client-id scopes others patient user family ends)
;;;   family : string   the grant's id, shared by the tokens one rotates into
;;;   ends   : seconds  when the grant ends, whatever the rotations

(require racket/contract racket/list racket/match racket/string json net/uri-codec net/url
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
         "names.rkt" "jose.rkt" "scopes.rkt" "authority.rkt" "store.rkt")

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

(struct pending (client-id redirect state scopes others challenge nonce session) #:transparent)
(struct code (client-id redirect challenge scopes others patient user encounter nonce) #:transparent)
(struct ehr-session (user patient encounter) #:transparent)
(struct refresh (client-id scopes others patient user family ends) #:transparent)

;; RFC 6749 4.1.2.1: the authorization endpoint's errors (prose, not a package; the token
;; endpoint's are auth/authority.rkt's `oauth-errors`)
(define authorization-errors '("invalid_request" "unauthorized_client" "access_denied" "unsupported_response_type"
                               "invalid_scope" "server_error" "temporarily_unavailable"))

;; the paths this server answers them at
(define authorize-path "/authorize")
(define token-path "/token")
(define jwks-path "/.well-known/jwks.json")
(define ehr-path "/ehr-launch")

;; how long a pending decision, a code and an opened EHR launch live (RFC 6749 4.1.2: "a maximum
;; authorization code lifetime of 10 minutes is RECOMMENDED")
(define code-seconds 600)

(define (field-sym name) (string->symbol name))

;; how long a grant of refresh tokens lasts, and how long an online one may go unrefreshed: the
;; server's choice (app-launch.md: "a mechanism that the server chooses"); an app refreshes about
;; every `authority-lifetime` seconds while its user is there
(define grant-seconds (* 90 24 3600))
(define online-idle-seconds 3600)

;; the decision page's own field: the open request it answers (not OAuth's or OpenID Connect's
;; `request`, which is a request object)
(define pending-field "pending")

;; the scopes other than resource scopes this server grants: the identity, launch-context and
;; refresh scopes of the pages' tables
(define context-scopes (table-names context-scopes-table))
(define refreshing-scopes (table-names refresh-scopes-table))
(define known-others (remove-duplicates (append (table-names scopes-table) context-scopes refreshing-scopes)))
(define openid (row scopes-table "openid"))
(define fhir-user (row scopes-table "fhirUser"))
(define launch-scope (row scopes-table "launch"))
(define offline (row refresh-scopes-table "offline_access"))
(define online (row refresh-scopes-table "online_access"))
(define launch-patient (row context-scopes-table "launch/patient"))
(define patient-context "patient")   ; a scope context (fhir/smart/spec's `scope-contexts`)

(define patient-type (code:compartment-type "Patient"))
(define encounter-type (code:compartment-type "Encounter"))
;; who signs in: the user types the pages offer (scopes-and-launch-context.md's fhirUser names
;; Patient, Practitioner, PractitionerRole, RelatedPerson or Person; the store's first two)
(define user-types (list patient-type (code:compartment-type "Practitioner")))

;; ---- pages ---------------------------------------------------------------------------------------------
;; page : status title body -> Answer
(define (page status title body)
  (list 'page status
        (string-append "<!doctype html><html><head><meta charset=\"utf-8\"><title>" (h title) "</title></head><body>"
                       "<h1>" (h title) "</h1>" body "</body></html>")))
(define (h s) (let* ([s (string-replace s "&" "&amp;")] [s (string-replace s "<" "&lt;")] [s (string-replace s ">" "&gt;")])
                (string-replace s "\"" "&quot;")))

;; choice : name label choices (choice -> boolean) none? -> html   a <select> of the people given
(define (choice name label choices keep? none?)
  (string-append
   (format "<p><label>~a <select name=\"~a\" id=\"~a\">" (h label) name name)
   (if none? "<option value=\"\">(none)</option>" "")
   (string-append*
    (for/list ([x (in-list choices)] #:when (keep? (car x)))
      (match-define (list type rid text) x)
      (format "<option value=\"~a/~a\">~a/~a — ~a</option>" (h type) (h rid) (h type) (h rid) (h text))))
   "</select></label></p>"))
(define (of-type t) (lambda (type) (equal? type t)))
(define (user-type? type) (and (member type user-types) #t))

;; the user, the patient and the encounter as a form gives them: "Type/id" (a user type), and an
;; id or Type/id
(define (user-param u)
  (match (and u (regexp-match #px"^([A-Z][A-Za-z]+)/[A-Za-z0-9.-]{1,64}$" u))
    [(list _ type) (and (user-type? type) u)]
    [_ #f]))
(define ((id-param type) v)
  (match (and v (regexp-match (pregexp (string-append "^(?:" type "/)?([A-Za-z0-9.-]{1,64})$")) v))
    [(list _ id) id]
    [_ #f]))
(define patient-param (id-param patient-type))
(define encounter-param (id-param encounter-type))

(define (with-query url pairs)
  (string-append url (if (string-contains? url "?") "&" "?") (alist->form-urlencoded pairs)))

;; ---- the authorization endpoint ----------------------------------------------------------------
(define (authorize a method params base people)
  (define decision (form-ref params pending-field))
  (if decision
      (decided a decision params)
      (asked a params base people)))

;; back : redirect state pairs -> Answer   the redirect url with what the app is told
(define (back redirect state pairs)
  (define all (append pairs (if state (list (cons (row redirect-table "state") state)) '())))
  (list 'redirect (with-query redirect (for/list ([p (in-list all)]) (cons (string->symbol (car p)) (cdr p))))))
(define (refused redirect state code description)
  (unless (member code authorization-errors) (error 'refused "not RFC 6749's: ~a" code))
  (back redirect state (list (cons "error" code) (cons "error_description" description))))

(define (same-base? a b) (equal? (string-trim a "/" #:left? #f) (string-trim b "/" #:left? #f)))

;; asked : the app's request, checked; the page for the user, or the error the app is sent back
(define (asked a params base people)
  (define-syntax-rule (p name) (form-ref params (row authorize-table name)))
  (define c (let ([id (p "client_id")]) (and id (hash-ref (authority-clients a) id #f))))
  (define redirect (p "redirect_uri"))
  (define state (p "state"))
  (cond
    ;; RFC 6749 4.1.2.1: with no client or a redirect it did not register, nothing is sent back
    [(not c) (page 400 "Unknown client" (format "<p>No client ~a is registered with this server.</p>" (h (or (p "client_id") ""))))]
    [(not (and redirect (member redirect (client-redirect-uris c))))
     (page 400 "Unregistered redirect" (format "<p>~a is not a redirect_uri client ~a registered.</p>" (h (or redirect "(none)")) (h (client-id c))))]
    ;; RFC 6749 3.1: "Request and response parameters MUST NOT be included more than once"
    [(repeated params) => (lambda (n) (refused redirect state "invalid_request" (format "~a is given more than once" n)))]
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
     (define ehr? (and (member launch-scope granted-others) #t))
     (define session (and ehr? (p "launch") (store-ref (authority-store a 'sessions) (p "launch") (authority-time a))))
     (cond
       [(and (null? granted) (null? granted-others))
        (refused redirect state "invalid_scope" "none of the scopes asked for is one this client may have")]
       [(and ehr? (not session))
        (refused redirect state "invalid_request"
                 (if (p "launch") "launch names no EHR launch open on this server" "the scope launch was asked for without a launch parameter"))]
       [else
        (define id (random-token))
        (define now (authority-time a))
        (store-put! (authority-store a 'pending) id
                    (pending (client-id c) redirect state granted granted-others (p "code_challenge") (form-ref params "nonce") session)
                    (+ now code-seconds) now)
        (decision-page id c granted granted-others session (people))])]))

;; needs-patient? : scopes others -> boolean   "If an application requests a FHIR Resource scope
;; which is restricted to a single patient … the EHR SHALL establish a patient in context"
(define (needs-patient? scopes others)
  (or (member launch-patient others) (ormap (lambda (s) (equal? (scope-context s) patient-context)) scopes)))

;; session-text : Ehr -> html   what the EHR session already says
(define (session-text s)
  (define said (filter values (list (and (ehr-session-user s) (string-append "signed in as " (ehr-session-user s)))
                                    (and (ehr-session-patient s) (string-append "patient " (ehr-session-patient s)))
                                    (and (ehr-session-encounter s) (string-append "encounter " (ehr-session-encounter s))))))
  (format "<p>From the EHR launch: ~a</p>" (h (string-join said ", "))))

(define (decision-page id c scopes others session choices)
  (define (said f) (and session (f session)))
  (page 200 "Authorize"
        (string-append
         "<p><strong>This page signs anyone in as anyone: it stands in for a login.</strong></p>"
         (format "<p>Client <code>~a</code> asks for: <code>~a</code></p>" (h (client-id c))
                 (h (string-join (append (map scope-text scopes) others) " ")))
         "<form method=\"post\" action=\"authorize\">"
         (format "<input type=\"hidden\" name=\"~a\" value=\"~a\">" pending-field (h id))
         (if session (session-text session) "")
         (if (said ehr-session-user) "" (choice "user" "Signed in as" choices user-type? #f))
         (if (or (said ehr-session-patient) (not (needs-patient? scopes others)))
             ""
             (choice "patient" "Patient in context" choices (of-type patient-type) #f))
         "<p><button type=\"submit\" name=\"decision\" value=\"allow\" id=\"submit\">Allow</button> "
         "<button type=\"submit\" name=\"decision\" value=\"deny\" id=\"deny\">Deny</button></p></form>")))

;; decided : the user's answer to the page; what an EHR launch said is not asked of the form
(define (decided a id params)
  (define now (authority-time a))
  (define pd (store-take! (authority-store a 'pending) id now))
  (cond
    [(not pd) (page 400 "Expired" "<p>This authorization request is no longer open; the app must ask again.</p>")]
    [(not (equal? (form-ref params "decision") "allow"))
     (refused (pending-redirect pd) (pending-state pd) "access_denied" "the user did not allow it")]
    [else
     (define session (pending-session pd))
     (define (said f) (and session (f session)))
     (define user (or (said ehr-session-user) (user-param (form-ref params "user"))))
     (define patient
       (or (said ehr-session-patient)
           (patient-param (form-ref params "patient"))
           (and user (patient-param user))))
     (cond
       [(and (needs-patient? (pending-scopes pd) (pending-others pd)) (not patient))
        (refused (pending-redirect pd) (pending-state pd) "access_denied" "no patient was chosen")]
       [else
        (define c (random-token))
        (store-put! (authority-store a 'codes) c
                    (code (pending-client-id pd) (pending-redirect pd) (pending-challenge pd) (pending-scopes pd) (pending-others pd)
                          patient user (said ehr-session-encounter) (pending-nonce pd))
                    (+ now code-seconds) now)
        (back (pending-redirect pd) (pending-state pd) (list (cons (row redirect-table "code") c)))])]))

;; ---- the EHR session that launches an app ------------------------------------------------------------
(define (ehr a method params base people)
  (cond
    [(equal? method (code:http-verb "POST"))
     (define launch-url (form-ref params "launch_url"))
     (cond
       [(not (and launch-url (regexp-match? #rx"^https?://[^ ]+$" launch-url)))
        (page 400 "No launch url" "<p>launch_url must be the app's launch url (http or https).</p>")]
       [else
        (define id (random-token))
        (define now (authority-time a))
        (store-put! (authority-store a 'sessions) id
                    (ehr-session (user-param (form-ref params "user")) (patient-param (form-ref params "patient"))
                                 (encounter-param (form-ref params "encounter")))
                    (+ now code-seconds) now)
        (define-syntax-rule (e name) (string->symbol (row ehr-table name)))
        (list 'redirect (with-query launch-url (list (cons (e "iss") base) (cons (e "launch") id))))])]
    [else
     (define choices (people))
     (page 200 "EHR launch"
           (string-append
            "<p><strong>This page stands in for an EHR session: anyone can open a launch as anyone.</strong></p>"
            (format "<form method=\"post\" action=\"~a\">" (h (substring ehr-path 1)))
            "<p><label>App launch url <input name=\"launch_url\" id=\"launch_url\" size=\"60\"></label></p>"
            (choice "user" "Signed in as" choices user-type? #f)
            (choice "patient" patient-type choices (of-type patient-type) #t)
            (choice "encounter" encounter-type choices (of-type encounter-type) #t)
            "<p><button type=\"submit\" id=\"submit\">Launch</button></p></form>"))]))

;; ---- the token endpoint ------------------------------------------------------------------------
(define failure token-failure)

(define (token-endpoint a form base)
  (define grant-type (form-ref form (row backend-table "grant_type")))
  (cond
    [(repeated form) => (lambda (n) (failure 400 "invalid_request" (format "~a is given more than once" n)))]
    [(equal? grant-type (row-fixed backend-table "grant_type")) (token-request a form (string-append base token-path))]
    [(equal? grant-type (row-fixed exchange-table "grant_type")) (exchange a form base)]
    [(equal? grant-type (row-fixed refresh-table "grant_type")) (refreshed a form base)]
    [(not grant-type) (failure 400 "invalid_request" "no grant_type")]
    [else (failure 400 "unsupported_grant_type" (format "grant_type ~s is not supported here" grant-type))]))

;; client-of : Authority form base client-id -> Client | string   who is asking: a confidential
;; client by its signed assertion (client-confidential-asymmetric.md), a public one by its id
(define (client-of a form base expected)
  (define assertion (form-ref form (row assertion-table "client_assertion")))
  (cond
    [assertion
     (if (equal? (form-ref form (row assertion-table "client_assertion_type")) (row-fixed assertion-table "client_assertion_type"))
         (authenticate a assertion (string-append base token-path))
         (format "client_assertion_type must be ~a" (row-fixed assertion-table "client_assertion_type")))]
    [else
     (define id (or (form-ref form (row exchange-table "client_id")) expected))
     (define c (and id (hash-ref (authority-clients a) id #f)))
     (cond [(not c) "no client"]
           [(not (client-public? c)) (format "client ~a is confidential: it authenticates with a signed client_assertion" id)]
           [else c])]))

;; RFC 7636 4.6: S256 is BASE64URL(SHA256(ASCII(code_verifier)))
(define (s256 verifier) (base64url-encode (sha256-bytes (string->bytes/utf-8 verifier))))

(define (exchange a form base)
  (define-syntax-rule (f name) (form-ref form (row exchange-table name)))
  ;; a code is used once, whatever the outcome: taken here, under the store's lock
  (define cd (and (f "code") (store-take! (authority-store a 'codes) (f "code") (authority-time a))))
  (cond
    [(not cd) (failure 400 "invalid_grant" "the code is not one this server issued, was used, or has expired")]
    [else
     (match (client-of a form base (code-client-id cd))
       [(? string? why) (failure 401 "invalid_client" why)]
       [c
        (cond
          [(not (equal? (client-id c) (code-client-id cd))) (failure 400 "invalid_grant" "the code was issued to another client")]
          [(not (equal? (f "redirect_uri") (code-redirect cd))) (failure 400 "invalid_grant" "redirect_uri is not the one the code was asked with")]
          [(not (and (f "code_verifier") (equal? (s256 (f "code_verifier")) (code-challenge cd))))
           (failure 400 "invalid_grant" "PKCE: the code_verifier does not match the code_challenge")]
          [else (values 200 (issued a c cd base))])])]))

;; own-user : (listof string) user -> user | #f   the user a token may read as its fhirUser: only
;; when `openid` and `fhirUser` were granted (auth/enforce.rkt)
(define (own-user others user)
  (and user (member openid others) (member fhir-user others) user))

;; token-answer : table Authority token scopes others (listof (cons key value) | #f) -> jsexpr
;;   what both token responses say, by the table's names, and the entries given that are there
(define-syntax-rule (token-answer table a token scopes others entry ...)
  (for/fold ([js (hasheq (field-sym (row table "access_token")) token
                         (field-sym (row table "token_type")) (row-fixed token-table "token_type")
                         (field-sym (row table "expires_in")) (authority-lifetime a)
                         (field-sym (row table "scope")) (string-join (append (map scope-text scopes) others) " "))])
            ([e (in-list (list entry ...))] #:when e)
    (hash-set js (car e) (cdr e))))

;; issued : Authority Client Code base -> jsexpr   the access token response, with its launch context
(define (issued a c cd base)
  (match-define (code _ _ _ scopes others patient user encounter nonce) cd)
  (define token (issue! a (client-id c) scopes #:patient patient #:user (own-user others user)))
  (define refresh-token
    (and (ormap (lambda (o) (member o refreshing-scopes)) others)
         (refresh! a (refresh (client-id c) scopes others patient user (random-token) (+ (authority-time a) grant-seconds)))))
  (define-syntax-rule (k name) (field-sym (row token-table name)))
  (define-syntax-rule (ctx name) (field-sym (row context-table name)))
  (token-answer token-table a token scopes others
                (and refresh-token (cons (k "refresh_token") refresh-token))
                (and (member openid others) user (cons (k "id_token") (id-token a c user others nonce base)))
                (and patient (cons (ctx "patient") patient))
                (and encounter (cons (ctx "encounter") encounter))
                ;; no EHR around the app shows whose record this is (the stand-in EHR shows none either)
                (and patient (cons (ctx "need_patient_banner") #t))))

;; refresh! : Authority Refresh -> token   a new refresh token of the grant: it lives to the
;;   grant's end, an online-only grant's an idle hour at most
(define (refresh! a rf)
  (define now (authority-time a))
  (define online-only? (and (member online (refresh-others rf)) (not (member offline (refresh-others rf)))))
  (define r (random-token))
  (store-put! (authority-store a 'refreshes) r rf
              (if online-only? (min (refresh-ends rf) (+ now online-idle-seconds)) (refresh-ends rf)) now)
  r)

;; revoke! : Authority Refresh -> void   the grant ended: no refresh token of its family is taken
(define (revoke! a rf)
  (store-put! (authority-store a 'revoked) (refresh-family rf) #t (refresh-ends rf) (authority-time a)))

(define (revoked? a rf)
  (and (store-ref (authority-store a 'revoked) (refresh-family rf) (authority-time a)) #t))

;; within? : asked asked-others Refresh -> boolean   whether a refresh asks for what was granted, or less
(define (within? asked asked-others rf)
  (and (= (length (narrow asked (refresh-scopes rf))) (length asked))
       (andmap (lambda (o) (member o (refresh-others rf))) asked-others)))

(define (refreshed a form base)
  (define-syntax-rule (f name) (form-ref form (row refresh-table name)))
  (define given (f "refresh_token"))
  (define (live name) (and given (store-ref (authority-store a name) given (authority-time a))))
  (define rf (live 'refreshes))
  (define spent (and (not rf) (live 'spent)))
  (define (reused rf)
    (revoke! a rf)
    (failure 400 "invalid_grant" "the refresh_token was used before: the grant it belongs to is revoked"))
  (cond
    [spent (reused spent)]
    [(or (not rf) (revoked? a rf)) (failure 400 "invalid_grant" "the refresh_token is not one this server issued, or its grant has ended")]
    [else
     (match (client-of a form base (refresh-client-id rf))
       [(? string? why) (failure 401 "invalid_client" why)]
       [c
        (define-values (asked asked-others _bad) (if (f "scope") (read-scopes (f "scope")) (values (refresh-scopes rf) (refresh-others rf) '())))
        (cond
          [(not (equal? (client-id c) (refresh-client-id rf))) (failure 400 "invalid_grant" "the refresh_token was issued to another client")]
          [(not (within? asked asked-others rf)) (failure 400 "invalid_scope" "a refresh may ask for the scopes it was granted, or fewer")]
          ;; used once: whoever takes it second is refused, and the grant with it
          [(not (store-take! (authority-store a 'refreshes) given (authority-time a))) (reused rf)]
          [else
           (store-put! (authority-store a 'spent) given rf (refresh-ends rf) (authority-time a))
           ;; RFC 6749 6: a new refresh token has the scope of the one it replaces
           (define next (refresh! a rf))
           (define token (issue! a (client-id c) asked #:patient (refresh-patient rf) #:user (own-user asked-others (refresh-user rf))))
           (values 200 (token-answer refreshed-table a token asked asked-others
                                     (cons (field-sym (row refreshed-table "refresh_token")) next)))])])]))

;; ---- the id_token -------------------------------------------------------------------------------
;; scopes-and-launch-context.md: "The EHR SHALL support Signing ID Tokens with RSA SHA-256"
(define id-token-alg "RS256")

;; id-token : … -> string   OpenID Connect Core 2: iss, sub, aud, exp, iat (and nonce when the
;; request carried one); SMART's fhirUser, the user's url, when fhirUser was granted
(define (id-token a c user others nonce base)
  (define key (authority-key a))
  (define t (authority-time a))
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
  (define key (authority-key a))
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
  (define id (cadr (regexp-match #rx"name=\"pending\" value=\"([^\"]+)\"" html)))
  (match-define (list 'redirect to) (authorize a "POST" (list (cons "pending" id) (cons "decision" "allow") (cons "user" "Patient/85") (cons "patient" "85")) base people))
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
  (define id2 (cadr (regexp-match #rx"name=\"pending\" value=\"([^\"]+)\"" html2)))
  (match-define (list 'redirect to2) (authorize a "POST" (list (cons "pending" id2) (cons "decision" "allow") (cons "user" "Patient/85") (cons "patient" "85")) base people))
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
  ;; a refresh: the same scopes, the same patient, and a new refresh token each time (rotation);
  ;; fewer scopes asked; a refusal spends nothing
  (define latest (hash-ref js 'refresh_token))
  (define (refresh! . extra)
    (define-values (st rjs) (token-endpoint a (append (list (cons "grant_type" "refresh_token") (cons "refresh_token" latest)
                                                            (cons "client_id" "app")) extra) base))
    (when (= st 200) (set! latest (hash-ref rjs 'refresh_token)))
    (values st rjs))
  (define first-token latest)
  (define-values (rst rjs) (refresh!))
  (check-equal? rst 200)
  (check-equal? (grant-patient (grant-of a (hash-ref rjs 'access_token))) "85")
  (check-not-equal? latest first-token)
  (define-values (rst2 rjs2) (refresh! (cons "scope" "patient/Observation.rs")))
  (check-equal? (hash-ref rjs2 'scope) "patient/Observation.rs")
  ;; the token after a narrowed refresh still holds the whole grant
  (define-values (rst3 rjs3) (refresh! (cons "scope" "patient/*.cruds")))
  (check-equal? (list rst3 (hash-ref rjs3 'error)) '(400 "invalid_scope"))
  (define-values (rst3b rjs3b) (refresh!))
  (check-equal? (list rst3b (hash-ref rjs3b 'scope)) (list 200 "patient/*.rs launch/patient openid fhirUser offline_access"))
  ;; what is refused before the page, and how: unknown client and redirect on a page, the rest sent back
  (check-equal? (car (authorize a "GET" (list (cons "client_id" "nobody")) base people)) 'page)
  (check-equal? (cadr (authorize a "GET" (list (cons "client_id" "app") (cons "redirect_uri" "http://evil/cb")) base people)) 400)
  (match-define (list 'redirect bad) (ask (cons "code_challenge_method" "plain")))
  (check-equal? (cdr (assoc "error" (query-of bad))) "invalid_request")
  (match-define (list 'redirect bad2) (ask (cons "aud" "http://elsewhere/fhir")))
  (check-equal? (cdr (assoc "error" (query-of bad2))) "invalid_request")
  ;; denied
  (match-define (list 'page 200 html3) (ask))
  (define id3 (cadr (regexp-match #rx"name=\"pending\" value=\"([^\"]+)\"" html3)))
  (match-define (list 'redirect denied) (authorize a "POST" (list (cons "pending" id3) (cons "decision" "deny")) base people))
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
  (define eid (cadr (regexp-match #rx"name=\"pending\" value=\"([^\"]+)\"" ehr-page)))
  (match-define (list 'redirect ehr-back)
    (authorize e "POST" (list (cons "pending" eid) (cons "decision" "allow") (cons "user" "Patient/85") (cons "patient" "99")) base ehr-people))
  (define-values (est ejs)
    (token-endpoint e (list (cons "grant_type" "authorization_code") (cons "code" (cdr (assoc "code" (query-of ehr-back))))
                            (cons "redirect_uri" "http://app/cb") (cons "code_verifier" verifier) (cons "client_id" "ehrapp")) base))
  (check-equal? est 200)
  (check-equal? (list (hash-ref ejs 'patient) (hash-ref ejs 'encounter)) '("85" "e1"))
  (check-equal? (grant-user (grant-of e (hash-ref ejs 'access_token))) "Practitioner/p1")
  (match-define (list _ eclaims _ _) (jws-parts (hash-ref ejs 'id_token)))
  (check-equal? (hash-ref eclaims 'sub) "Practitioner/p1")
  ;; a code taken by fifty exchanges at once: one token
  (match-define (list 'page 200 html4) (ask))
  (define id4 (cadr (regexp-match #rx"name=\"pending\" value=\"([^\"]+)\"" html4)))
  (match-define (list 'redirect to4) (authorize a "POST" (list (cons "pending" id4) (cons "decision" "allow") (cons "user" "Patient/85") (cons "patient" "85")) base people))
  (define code4 (cdr (assoc "code" (query-of to4))))
  (define statuses
    (let ([ch (make-channel)])
      (for ([i 50])
        (thread (lambda ()
                  (define-values (st _) (token-endpoint a (list (cons "grant_type" "authorization_code") (cons "code" code4)
                                                                (cons "redirect_uri" "http://app/cb") (cons "code_verifier" verifier)
                                                                (cons "client_id" "app")) base))
                  (channel-put ch st))))
      (for/list ([i 50]) (channel-get ch))))
  (check-equal? (length (filter (lambda (s) (= s 200)) statuses)) 1)
  ;; a parameter given twice is refused, at both endpoints
  (match-define (list 'redirect twice) (ask (cons "scope" "patient/*.rs")))
  (check-equal? (cdr (assoc "error" (query-of twice))) "invalid_request")
  (let-values ([(st js) (token-endpoint a (list (cons "grant_type" "refresh_token") (cons "grant_type" "refresh_token")) base)])
    (check-equal? (list st (hash-ref js 'error)) '(400 "invalid_request")))
  ;; the user is one of the types a user may be
  (check-equal? (user-param "Practitioner/p1") "Practitioner/p1")
  (check-false (user-param "Organization/o1"))
  (check-false (user-param "Patient/a b"))
  ;; a refresh may not ask for a scope its grant did not hold
  (define-values (rst4 rjs4) (refresh! (cons "scope" "patient/*.rs launch")))
  (check-equal? (list rst4 (hash-ref rjs4 'error)) '(400 "invalid_scope"))
  ;; a refresh token used again revokes its grant: the newest one is refused too
  (define-values (rst5 rjs5) (token-endpoint a (list (cons "grant_type" "refresh_token") (cons "refresh_token" first-token)
                                                      (cons "client_id" "app")) base))
  (check-equal? (list rst5 (hash-ref rjs5 'error)) '(400 "invalid_grant"))
  (check-true (string-contains? (hash-ref rjs5 'error_description) "used before"))
  (define-values (rst6 rjs6) (refresh!))
  (check-equal? (list rst6 (hash-ref rjs6 'error)) '(400 "invalid_grant"))
  ;; how long a grant lasts: an offline grant to its end, rotation or not; an online-only grant
  ;; also ends an idle hour after its last refresh
  (define (grant-of-scopes others)
    (define c (hash-ref (authority-clients a) "app"))
    (define-values (scopes _o _b) (read-scopes "patient/*.rs"))
    (hash-ref (issued a c (code "app" "http://app/cb" "x" scopes others "85" #f #f #f) base)
              'refresh_token))
  (define (refresh-with token)
    (token-endpoint a (list (cons "grant_type" "refresh_token") (cons "refresh_token" token) (cons "client_id" "app")) base))
  (define (refreshed-token token)
    (define-values (st js) (refresh-with token))
    (and (= st 200) (hash-ref js 'refresh_token)))
  (set-box! clock 1000)
  (define off (grant-of-scopes (list "offline_access")))
  (set-box! clock (+ 1000 (* 60 24 3600)))
  (define off2 (refreshed-token off))
  (check-true (string? off2))
  (set-box! clock (+ 1000 grant-seconds))
  (check-false (refreshed-token off2))
  (set-box! clock 1000)
  (define on (grant-of-scopes (list "online_access")))
  (set-box! clock (+ 1000 3000))
  (define on2 (refreshed-token on))
  (check-true (string? on2))
  (set-box! clock (+ 1000 3000 3599))
  (define on3 (refreshed-token on2))
  (check-true (string? on3))
  (set-box! clock (+ 1000 3000 3599 3601))
  (check-false (refreshed-token on3))
  ;; two refreshes with one token at once: one is answered, and the grant is revoked
  (set-box! clock 1000)
  (define both (grant-of-scopes (list "offline_access")))
  (define racing
    (let ([ch (make-channel)])
      (for ([i 20]) (thread (lambda () (channel-put ch (refreshed-token both)))))
      (for/list ([i 20]) (channel-get ch))))
  (check-equal? (length (filter values racing)) 1)
  (check-false (refreshed-token (findf values racing)))
  ;; discovery
  (define conf (smart-configuration a base))
  (check-not-false (member "launch-ehr" (hash-ref conf 'capabilities)))
  (check-equal? (hash-ref conf 'authorization_endpoint) (string-append base "/authorize"))
  (check-not-false (member "authorization_code" (hash-ref conf 'grant_types_supported)))
  (check-equal? (hash-ref (openid-configuration a base) 'id_token_signing_alg_values_supported) '("RS256")))
