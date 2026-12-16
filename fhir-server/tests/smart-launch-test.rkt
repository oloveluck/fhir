#lang racket/base

;;; smart-launch-test.rkt — a SMART standalone launch end to end, through `answer #:authority` (no
;;; socket), as an app and its user would go through it:
;;;   - discovery: .well-known/smart-configuration names the authorization endpoint and the launch
;;;     capabilities; .well-known/openid-configuration and the key set are served;
;;;   - /authorize answers a page offering the store's Patients; the user's choice is sent back to
;;;     the app's redirect as a code; the code, with its PKCE verifier, is a token at /token, with the
;;;     patient in context, an id_token naming the user, and a refresh token;
;;;   - the token reads the patient's own record and their Observations, and not another patient's:
;;;     a search leaves theirs out, a read of theirs is 403 (the Patient compartment, read from R4's
;;;     CompartmentDefinition);
;;;   - the refresh token is a new access token for the same patient and a new refresh token; the
;;;     one used is refused when used again (rotation), and its grant is revoked;
;;;   - an EHR launch: the EHR stand-in (/ehr-launch) opens a launch for a practitioner, a patient and
;;;     an encounter and sends the browser to the app's launch url with `iss` and `launch`; the app
;;;     echoes `launch` with the scope launch, and its token carries the session's context.

(require rackunit racket/file racket/string racket/list net/uri-codec net/url
         (only-in json bytes->jsexpr jsexpr->string)
         (only-in fhir/http/server answer response-status response-body response-headers current-public-base)
         fhir/auth/authority fhir/auth/compartment fhir/auth/jose fhir/auth/scopes fhir/spec-package)

(define r4 (spec-package-path "hl7.fhir.r4.core.tgz" #:optional? #t))

(when r4
  (define dir (make-temporary-directory "smart-launch-~a"))
  (define app-file (build-path dir "clinic.rkt"))
  (void (call-with-output-file app-file
          (lambda (o) (write-string (string-append "#lang fhir/capability\n(server #:url \"http://example.org/fhir\")\n"
                                                   "(resource Patient #:interactions (read create update search-type))\n"
                                                   "(resource Practitioner #:interactions (read create update search-type))\n"
                                                   "(resource Encounter #:interactions (read create update search-type) #:search-params ([subject reference]))\n"
                                                   "(resource Observation #:interactions (read create update search-type)"
                                                   " #:search-params ([subject reference] [performer reference]))\n") o))))
  (define app (dynamic-require app-file 'app))
  (define a (make-authority (read-clients (hasheq 'clients (list (hasheq 'client_id "app" 'token_endpoint_auth_method "none"
                                                                         'redirect_uris '("http://app.example/cb")
                                                                         'scope "launch launch/patient launch/encounter openid fhirUser offline_access patient/*.rs"))))
                            #:compartment (patient-compartment r4)))
  ;; the store's data: two patients and an Observation of each, written with a system token
  (define host '(("host" . "localhost:8080")))
  (define base "http://localhost:8080")
  (define (ask method target [headers '()] [body ""]) (answer app method target (append host headers) body #:authority a))
  (define (json r) (bytes->jsexpr (response-body r)))
  (define (header r name) (let ([h (assoc name (response-headers r))]) (and h (cdr h))))
  (define (with-token t) (list (cons "authorization" (string-append "Bearer " t))))
  (define loader (issue! a "loader" (list (read-scope "system/*.cruds"))))
  (for ([r (list (hasheq 'resourceType "Patient" 'id "85" 'name (list (hasheq 'family "Smith" 'given '("Amy"))))
                 (hasheq 'resourceType "Patient" 'id "86" 'name (list (hasheq 'family "Jones" 'given '("Bo"))))
                 (hasheq 'resourceType "Observation" 'id "o85" 'status "final" 'code (hasheq 'text "weight") 'subject (hasheq 'reference "Patient/85"))
                 (hasheq 'resourceType "Observation" 'id "o86" 'status "final" 'code (hasheq 'text "weight") 'subject (hasheq 'reference "Patient/86"))
                 (hasheq 'resourceType "Practitioner" 'id "p1" 'name (list (hasheq 'family "Who" 'given '("Ada"))))
                 (hasheq 'resourceType "Encounter" 'id "e85" 'status "in-progress"
                         'subject (hasheq 'reference "Patient/85") 'actualPeriod (hasheq 'start "2026-12-16T09:00:00Z")))])
    (define put (ask "PUT" (format "/~a/~a" (hash-ref r 'resourceType) (hash-ref r 'id)) (with-token loader) (jsexpr->string r)))
    (check-equal? (response-status put) 201 (bytes->string/utf-8 (response-body put))))

  ;; discovery
  (define conf (json (ask "GET" "/.well-known/smart-configuration")))
  (check-equal? (hash-ref conf 'authorization_endpoint) (string-append base "/authorize"))
  (check-not-false (member "launch-standalone" (hash-ref conf 'capabilities)))
  (check-not-false (member "sso-openid-connect" (hash-ref conf 'capabilities)))
  (define oidc (json (ask "GET" "/.well-known/openid-configuration")))
  (check-equal? (hash-ref oidc 'issuer) base)
  (define keys (hash-ref (json (ask "GET" "/.well-known/jwks.json")) 'keys))
  (check-equal? (hash-ref (car keys) 'kty) "RSA")
  (check-false (hash-ref (car keys) 'd #f) "the key set publishes no private part")
  ;; behind a proxy that ends TLS: the urls are https (RFC 7239's Forwarded, else X-Forwarded-Proto)
  (define (endpoint-via headers) (hash-ref (json (ask "GET" "/.well-known/smart-configuration" headers)) 'token_endpoint))
  (check-equal? (endpoint-via '(("forwarded" . "for=192.0.2.1;proto=https"))) "https://localhost:8080/token")
  (check-equal? (endpoint-via '(("forwarded" . "Proto=\"HTTPS\", proto=http"))) "https://localhost:8080/token")
  (check-equal? (endpoint-via '(("x-forwarded-proto" . "https, http"))) "https://localhost:8080/token")
  (check-equal? (endpoint-via '(("x-forwarded-proto" . "gopher"))) "http://localhost:8080/token")
  ;; given the server's url (--base-url), no request's Host or Forwarded header changes it
  (parameterize ([current-public-base "https://fhir.example.org/r4/"])
    (check-equal? (endpoint-via '(("host" . "evil.example") ("forwarded" . "proto=http"))) "https://fhir.example.org/r4/token"))
  ;; a browser's preflight: no token, and what a cross-origin call may send
  (define pre (ask "OPTIONS" "/Patient/85" '(("origin" . "https://app.example") ("access-control-request-headers" . "authorization"))))
  (check-equal? (response-status pre) 204)
  (check-true (string-contains? (header pre "Access-Control-Allow-Headers") "Authorization"))

  ;; the app sends the user to /authorize
  (define verifier "the-app-s-verifier-0123456789-0123456789-abcdef")
  (define challenge (base64url-encode (sha256-bytes (string->bytes/utf-8 verifier))))
  (define query (alist->form-urlencoded
                 (list (cons 'response_type "code") (cons 'client_id "app") (cons 'redirect_uri "http://app.example/cb")
                       (cons 'scope "launch/patient openid fhirUser offline_access patient/*.rs")
                       (cons 'state "xyz") (cons 'aud base) (cons 'code_challenge challenge) (cons 'code_challenge_method "S256"))))
  (define page (ask "GET" (string-append "/authorize?" query)))
  (check-equal? (response-status page) 200)
  (define html (bytes->string/utf-8 (response-body page)))
  (check-true (string-contains? html "Patient/85 — Amy Smith"))
  (define request-id (cadr (regexp-match #rx"name=\"pending\" value=\"([^\"]+)\"" html)))
  ;; the user signs in as patient 85 and allows it
  (define allowed (ask "POST" "/authorize" '(("content-type" . "application/x-www-form-urlencoded"))
                       (alist->form-urlencoded (list (cons 'pending request-id) (cons 'user "Patient/85") (cons 'patient "85") (cons 'decision "allow")))))
  (check-equal? (response-status allowed) 302)
  (define back (string->url (header allowed "Location")))
  (check-equal? (url-host back) "app.example")
  (define code (cdr (assq 'code (url-query back))))
  (check-equal? (cdr (assq 'state (url-query back))) "xyz")

  ;; the code is a token
  (define exchanged (ask "POST" "/token" '(("content-type" . "application/x-www-form-urlencoded"))
                         (alist->form-urlencoded (list (cons 'grant_type "authorization_code") (cons 'code code)
                                                       (cons 'redirect_uri "http://app.example/cb") (cons 'code_verifier verifier)
                                                       (cons 'client_id "app")))))
  (check-equal? (response-status exchanged) 200 (bytes->string/utf-8 (response-body exchanged)))
  (check-equal? (header exchanged "Cache-Control") "no-store")
  (define tok (json exchanged))
  (check-equal? (hash-ref tok 'patient) "85")
  (check-equal? (hash-ref tok 'need_patient_banner) #t)
  (check-true (jws-verify (hash-ref tok 'id_token) (car keys)))
  (check-equal? (hash-ref (cadr (jws-parts (hash-ref tok 'id_token))) 'fhirUser) (string-append base "/Patient/85"))
  (define t (hash-ref tok 'access_token))

  ;; the token sees patient 85's record and not 86's
  (check-equal? (response-status (ask "GET" "/Patient/85" (with-token t))) 200)
  (check-equal? (response-status (ask "GET" "/Patient/86" (with-token t))) 403)
  (define (ids r) (for/list ([e (hash-ref (json r) 'entry '())]) (hash-ref (hash-ref e 'resource) 'id)))
  (check-equal? (ids (ask "GET" "/Observation" (with-token t))) '("o85"))
  (check-equal? (response-status (ask "GET" "/Observation/o86" (with-token t))) 403)
  (check-equal? (response-status (ask "PUT" "/Observation/o85" (with-token t) "{\"resourceType\":\"Observation\",\"id\":\"o85\"}")) 403
                "a patient/*.rs token writes nothing")

  ;; the refresh token: a new token, the same patient
  (define refreshed (ask "POST" "/token" '(("content-type" . "application/x-www-form-urlencoded"))
                         (alist->form-urlencoded (list (cons 'grant_type "refresh_token") (cons 'refresh_token (hash-ref tok 'refresh_token))
                                                       (cons 'client_id "app")))))
  (check-equal? (response-status refreshed) 200)
  (define t2 (hash-ref (json refreshed) 'access_token))
  (check-equal? (ids (ask "GET" "/Observation" (with-token t2))) '("o85"))
  (define (refresh-with token)
    (ask "POST" "/token" '(("content-type" . "application/x-www-form-urlencoded"))
         (alist->form-urlencoded (list (cons 'grant_type "refresh_token") (cons 'refresh_token token) (cons 'client_id "app")))))
  (define next-refresh (hash-ref (json refreshed) 'refresh_token))
  (check-not-equal? next-refresh (hash-ref tok 'refresh_token))
  (check-equal? (response-status (refresh-with (hash-ref tok 'refresh_token))) 400)
  (check-equal? (response-status (refresh-with next-refresh)) 400 "a token used again revokes its grant")

  ;; `openid fhirUser`: "permission to retrieve information about the current logged-in user" —
  ;; a token with no Patient scope reads its own user's resource, and nothing else of Patient
  (define (launch-token scope)
    (define q (alist->form-urlencoded
               (list (cons 'response_type "code") (cons 'client_id "app") (cons 'redirect_uri "http://app.example/cb")
                     (cons 'scope scope) (cons 'state "s") (cons 'aud base)
                     (cons 'code_challenge challenge) (cons 'code_challenge_method "S256"))))
    (define rid (cadr (regexp-match #rx"name=\"pending\" value=\"([^\"]+)\""
                                    (bytes->string/utf-8 (response-body (ask "GET" (string-append "/authorize?" q)))))))
    (define back (string->url (header (ask "POST" "/authorize" '(("content-type" . "application/x-www-form-urlencoded"))
                                           (alist->form-urlencoded (list (cons 'pending rid) (cons 'user "Patient/85")
                                                                         (cons 'patient "85") (cons 'decision "allow"))))
                                      "Location")))
    (hash-ref (json (ask "POST" "/token" '(("content-type" . "application/x-www-form-urlencoded"))
                         (alist->form-urlencoded (list (cons 'grant_type "authorization_code") (cons 'code (cdr (assq 'code (url-query back))))
                                                       (cons 'redirect_uri "http://app.example/cb") (cons 'code_verifier verifier)
                                                       (cons 'client_id "app")))))
              'access_token))
  (define t-user (launch-token "launch/patient openid fhirUser patient/Observation.rs"))
  (check-equal? (response-status (ask "GET" "/Patient/85" (with-token t-user))) 200 "the user's own resource")
  (check-equal? (response-status (ask "GET" "/Patient/86" (with-token t-user))) 403)
  (check-equal? (response-status (ask "GET" "/Patient?_id=85" (with-token t-user))) 403 "a search is no read of the user")
  (define t-no-user (launch-token "launch/patient openid patient/Observation.rs"))
  (check-equal? (response-status (ask "GET" "/Patient/85" (with-token t-no-user))) 403 "without fhirUser, no")

  ;; an EHR launch: the EHR session opens one and sends the browser to the app's launch url
  (check-not-false (member "launch-ehr" (hash-ref conf 'capabilities)))
  (define ehr-page (bytes->string/utf-8 (response-body (ask "GET" "/ehr-launch"))))
  (check-true (string-contains? ehr-page "Encounter/e85 — Patient/85 2026-12-16T09:00:00Z"))
  (define opened (ask "POST" "/ehr-launch" '(("content-type" . "application/x-www-form-urlencoded"))
                      (alist->form-urlencoded (list (cons 'launch_url "http://app.example/launch") (cons 'user "Practitioner/p1")
                                                    (cons 'patient "Patient/85") (cons 'encounter "Encounter/e85")))))
  (check-equal? (response-status opened) 302)
  (define at-app (string->url (header opened "Location")))
  (check-equal? (url-host at-app) "app.example")
  (check-equal? (cdr (assq 'iss (url-query at-app))) base)
  (define launch-id (cdr (assq 'launch (url-query at-app))))
  ;; the app asks with the scope launch and the launch it was given
  (define ehr-query (alist->form-urlencoded
                     (list (cons 'response_type "code") (cons 'client_id "app") (cons 'redirect_uri "http://app.example/cb")
                           (cons 'scope "launch openid fhirUser patient/*.rs") (cons 'launch launch-id)
                           (cons 'state "e") (cons 'aud base) (cons 'code_challenge challenge) (cons 'code_challenge_method "S256"))))
  (define ehr-html (bytes->string/utf-8 (response-body (ask "GET" (string-append "/authorize?" ehr-query)))))
  (check-true (string-contains? ehr-html "signed in as Practitioner/p1, patient 85, encounter e85"))
  (define ehr-rid (cadr (regexp-match #rx"name=\"pending\" value=\"([^\"]+)\"" ehr-html)))
  (define ehr-back (string->url (header (ask "POST" "/authorize" '(("content-type" . "application/x-www-form-urlencoded"))
                                             (alist->form-urlencoded (list (cons 'pending ehr-rid) (cons 'decision "allow"))))
                                        "Location")))
  (define ehr-tok (json (ask "POST" "/token" '(("content-type" . "application/x-www-form-urlencoded"))
                             (alist->form-urlencoded (list (cons 'grant_type "authorization_code") (cons 'code (cdr (assq 'code (url-query ehr-back))))
                                                           (cons 'redirect_uri "http://app.example/cb") (cons 'code_verifier verifier)
                                                           (cons 'client_id "app"))))))
  (check-equal? (list (hash-ref ehr-tok 'patient) (hash-ref ehr-tok 'encounter)) '("85" "e85"))
  (check-equal? (hash-ref (cadr (jws-parts (hash-ref ehr-tok 'id_token))) 'fhirUser) (string-append base "/Practitioner/p1"))
  (check-equal? (ids (ask "GET" "/Observation" (with-token (hash-ref ehr-tok 'access_token)))) '("o85"))
  ;; a launch id the server never opened is sent back to the app
  (define stale (ask "GET" (string-append "/authorize?" (string-replace ehr-query launch-id "nothing"))))
  (check-equal? (cdr (assq 'error (url-query (string->url (header stale "Location"))))) "invalid_request")
  (delete-directory/files dir))
