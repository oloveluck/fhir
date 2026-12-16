#lang racket/base

;;; smart-backend-test.rkt — SMART Backend Services end to end, through `answer #:authority`
;;; (no socket): discovery, a client's signed assertion exchanged for a token at /token, and every
;;; other request held to the token's scopes (fhir/auth/enforce):
;;;   - no token, or one that is no token: 401 with a WWW-Authenticate challenge;
;;;   - an interaction no scope grants: 403 (a delete under `.rs`, a type not granted, a write
;;;     under a scope restricted by `?param=value`, a transaction one of whose entries is not granted);
;;;   - a search under a restricted scope answers only what the restriction finds, a read of
;;;     another resource 403;
;;;   - /metadata, public, names SMART-on-FHIR as its security service.

(require rackunit racket/file racket/port racket/system racket/string net/uri-codec
         (only-in json bytes->jsexpr jsexpr->string)
         (only-in fhir/http/server answer response-status response-body response-headers)
         fhir/auth/authority fhir/auth/jose)

(define openssl (find-executable-path "openssl"))

(when openssl
  (define dir (make-temporary-directory "smart-~a"))
  (define app-file (build-path dir "clinic.rkt"))
  (void (call-with-output-file app-file
          (lambda (o) (write-string (string-append "#lang fhir/capability\n(server #:url \"http://example.org/fhir\")\n"
                                                   "(resource Patient #:interactions (read create update delete search-type))\n"
                                                   "(resource Observation #:interactions (read create update search-type)"
                                                   " #:search-params ([category token]))\n") o))))
  (define app (dynamic-require app-file 'app))

  ;; the client's key: made by the openssl command line, read as a JWK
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
  (define a (make-authority (read-clients (hasheq 'clients (list (hasheq 'client_id "svc" 'jwks (hasheq 'keys (list (jwk-public key)))
                                                                         'scope "system/Patient.rs system/Observation.rs system/Observation.c system/Observation.rs?category=laboratory"))))))

  (define host '(("host" . "localhost:8080")))
  (define base "http://localhost:8080")
  (define (ask method target [headers '()] [body ""]) (answer app method target (append host headers) body #:authority a))
  (define (json r) (bytes->jsexpr (response-body r)))
  (define (header r name) (let ([h (assoc name (response-headers r))]) (and h (cdr h))))
  (define (token-for scope)
    (define assertion (jws-sign (hasheq 'iss "svc" 'sub "svc" 'aud (string-append base "/token")
                                        'exp (+ (current-seconds) 240) 'jti (number->string (random 1000000000)))
                                key #:alg "ES384" #:kid "k1"))
    (define r (ask "POST" "/token" '(("content-type" . "application/x-www-form-urlencoded"))
                   (alist->form-urlencoded (list (cons 'grant_type "client_credentials")
                                                 (cons 'client_assertion_type "urn:ietf:params:oauth:client-assertion-type:jwt-bearer")
                                                 (cons 'client_assertion assertion) (cons 'scope scope)))))
    (check-equal? (response-status r) 200 (bytes->string/utf-8 (response-body r)))
    (check-equal? (header r "Cache-Control") "no-store")
    (hash-ref (json r) 'access_token))
  (define (with-token t) (list (cons "authorization" (string-append "Bearer " t))))

  ;; discovery and the CapabilityStatement are public
  (define conf (ask "GET" "/.well-known/smart-configuration"))
  (check-equal? (response-status conf) 200)
  (check-equal? (hash-ref (json conf) 'token_endpoint) (string-append base "/token"))
  (check-equal? (header conf "Access-Control-Allow-Origin") "*")
  (define meta (json (ask "GET" "/metadata")))
  (check-equal? (hash-ref (car (hash-ref (hash-ref (car (hash-ref meta 'rest)) 'security) 'service)) 'coding)
                (list (hasheq 'system "http://terminology.hl7.org/CodeSystem/restful-security-service" 'code "SMART-on-FHIR"
                              'display "SMART-on-FHIR")))

  ;; no token, a token that is none
  (check-equal? (response-status (ask "GET" "/Patient")) 401)
  (check-equal? (header (ask "GET" "/Patient") "WWW-Authenticate") "Bearer")
  (check-equal? (response-status (ask "GET" "/Patient" (with-token "nope"))) 401)

  ;; a token for everything this client may do: data written, then read
  (define writer (token-for "system/Patient.rs system/Observation.rs system/Observation.c"))
  (check-equal? (response-status (ask "POST" "/Patient" (with-token writer) "{\"resourceType\":\"Patient\"}")) 403 "Patient.c is not granted")
  (define (obs code)
    (ask "POST" "/Observation" (with-token writer)
         (jsexpr->string (hasheq 'resourceType "Observation" 'status "final" 'code (hasheq 'text code)
                                 'category (list (hasheq 'coding (list (hasheq 'code code))))))))
  (check-equal? (response-status (obs "laboratory")) 201)
  (check-equal? (response-status (obs "vital-signs")) 201)
  (check-equal? (length (hash-ref (json (ask "GET" "/Observation" (with-token writer))) 'entry)) 2)
  (check-equal? (response-status (ask "DELETE" "/Patient/x" (with-token writer))) 403)
  (check-equal? (response-status (ask "GET" "/Condition" (with-token writer))) 403)

  ;; a transaction holding one entry the token does not grant is refused whole
  (define tx (jsexpr->string (hasheq 'resourceType "Bundle" 'type "transaction"
                                     'entry (list (hasheq 'resource (hasheq 'resourceType "Observation" 'status "final" 'code (hasheq 'text "x"))
                                                          'request (hasheq 'method "POST" 'url "Observation"))
                                                  (hasheq 'request (hasheq 'method "DELETE" 'url "Patient/x"))))))
  (check-equal? (response-status (ask "POST" "/" (with-token writer) tx)) 403)

  ;; a token restricted to laboratory Observations sees only those
  (define lab (token-for "system/Observation.rs?category=laboratory"))
  (define found (json (ask "GET" "/Observation" (with-token lab))))
  (check-equal? (for/list ([e (hash-ref found 'entry)]) (hash-ref (hash-ref (hash-ref e 'resource) 'code) 'text)) '("laboratory"))
  (define ids (for/hash ([e (hash-ref (json (ask "GET" "/Observation" (with-token writer))) 'entry)])
                (values (hash-ref (hash-ref (hash-ref e 'resource) 'code) 'text) (hash-ref (hash-ref e 'resource) 'id))))
  (check-equal? (response-status (ask "GET" (string-append "/Observation/" (hash-ref ids "laboratory")) (with-token lab))) 200)
  (check-equal? (response-status (ask "GET" (string-append "/Observation/" (hash-ref ids "vital-signs")) (with-token lab))) 403)
  (check-equal? (response-status (obs "laboratory")) 201 "the writer still writes")
  (check-equal? (response-status (ask "POST" "/Observation" (with-token lab) "{\"resourceType\":\"Observation\"}")) 403)

  (delete-directory/files dir))
