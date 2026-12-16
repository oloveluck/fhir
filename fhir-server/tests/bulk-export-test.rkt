#lang racket/base

;;; tests/bulk-export-test.rkt — Bulk Data's `$export` over a generated server's store
;;; (http/bulk-export), through its HTTP layer (`answer`, no socket): a guide written in FSH, served
;;; with `#:bulk-export? #t`; the kick-off at each level answered 202 with a status url, the status
;;; polled to its manifest, the files read, a job deleted; the parameters (_type, _since,
;;; _typeFilter, _outputFormat, patient) and what is refused, leniently or not; and with SMART, the
;;; types a token may export and a job that is its client's alone.

(module+ test
  (require rackunit racket/file racket/list racket/string racket/port racket/system net/uri-codec json
           fhir/store/fhir-sqlite fhir/store/fhir-engine fhir/store/ig-server
           (only-in fhir/http/server answer response-status response-body response-headers response-content-type)
           fhir/auth/authority fhir/auth/jose
           fsh/project)

  (define dir (make-temporary-directory "bulk-export-~a"))
  (define guide (build-path dir "guide"))
  (make-directory* guide)
  (display-to-file "id: example.clinic\ncanonical: http://example.org/clinic\nname: Clinic\nversion: 0.1.0\nfhirVersion: 4.0.1\nstatus: draft\n"
                   (build-path guide "sushi-config.yaml"))
  (display-to-file
   (string-append
    "RuleSet: Serves(type)\n* rest.resource[+].type = #{type}\n"
    "* rest.resource[=].interaction[+].code = #read\n* rest.resource[=].interaction[+].code = #create\n"
    "* rest.resource[=].interaction[+].code = #update\n* rest.resource[=].interaction[+].code = #search-type\n\n"
    "Instance: clinic-server\nInstanceOf: CapabilityStatement\nUsage: #definition\n"
    "* status = #draft\n* date = \"2026-12-16\"\n* kind = #requirements\n* fhirVersion = #4.0.1\n* format = #json\n"
    "* rest.mode = #server\n"
    "* insert Serves(Patient)\n* insert Serves(Observation)\n* insert Serves(Organization)\n* insert Serves(Group)\n")
   (build-path guide "server.fsh"))
  (define tgz (build-path dir "clinic.tgz"))
  (void (pack-project! (compile-project guide) tgz))
  (define store (open-fhir-store (build-path dir "clinic.db")))
  (define srv (make-ig-server store tgz #:url "https://example.org/fhir" #:bulk-export? #t #:validate? #f))
  (define catalog (ig-server-catalog srv))
  (define (put! js) (fhir-update! store js #:search-params catalog))
  (for ([p '("p1" "p2" "p3")]) (put! (hasheq 'resourceType "Patient" 'id p 'active #t)))
  (for ([p '("p1" "p2" "p3")] [code '("a" "a" "b")])
    (put! (hasheq 'resourceType "Observation" 'id (string-append "o-" p) 'status "final"
                  'code (hasheq 'coding (list (hasheq 'system "http://example.org/codes" 'code code)))
                  'subject (hasheq 'reference (string-append "Patient/" p)))))
  (put! (hasheq 'resourceType "Organization" 'id "org" 'name "The clinic"))
  (put! (hasheq 'resourceType "Group" 'id "g" 'type "person" 'actual #t
                'member (list (hasheq 'entity (hasheq 'reference "Patient/p1"))
                              (hasheq 'entity (hasheq 'reference "Patient/p2") 'inactive #t))))

  (define app (ig-server-app srv))
  (define base "https://example.org/fhir")
  (define host '(("host" . "example.org") ("accept" . "application/fhir+json") ("prefer" . "respond-async")))
  (define (ask method target #:headers [headers '()] #:body [body ""] #:authority [a #f])
    (answer app method target (append headers host) body #:authority a))
  (define (header r name) (let ([h (assoc name (response-headers r))]) (and h (cdr h))))
  (define (json r) (bytes->jsexpr (response-body r)))
  (define (path-of url) (regexp-replace #rx"^https?://[^/]+" url ""))

  ;; done : response(kick-off) [headers] [authority] -> manifest   the status polled until it is not 202
  (define (done kick #:headers [headers '()] #:authority [a #f])
    (check-equal? (response-status kick) 202 (bytes->string/utf-8 (response-body kick)))
    (define status (path-of (header kick "Content-Location")))
    (let loop ([n 0])
      (define r (ask "GET" status #:headers headers #:authority a))
      (cond [(and (= (response-status r) 202) (< n 200))
             (check-equal? (header r "X-Progress") "in progress")
             (sleep 0.05) (loop (add1 n))]
            [else (check-equal? (response-status r) 200) (check-regexp-match #rx"application/json" (response-content-type r)) (json r)])))
  (define (outputs manifest) (for/list ([o (in-list (hash-ref manifest 'output))]) (cons (hash-ref o 'type) (hash-ref o 'count))))
  (define (ids-in manifest type #:headers [headers '()] #:authority [a #f])
    (define o (findf (lambda (o) (equal? (hash-ref o 'type) type)) (hash-ref manifest 'output)))
    (if o
        (let ([r (ask "GET" (path-of (hash-ref o 'url)) #:headers headers #:authority a)])
          (check-equal? (response-status r) 200)
          (sort (for/list ([line (in-lines (open-input-bytes (response-body r)))]) (hash-ref (string->jsexpr line) 'id)) string<?))
        '()))

  (test-case "the statement names the three exports and instantiates the guide's"
    (define cs (json (ask "GET" "/metadata")))
    (check-not-false (member "http://hl7.org/fhir/uv/bulkdata/CapabilityStatement/bulk-data" (hash-ref cs 'instantiates '())))
    (define rest (car (hash-ref cs 'rest)))
    (check-not-false (findf (lambda (o) (regexp-match? #rx"OperationDefinition/export$" (hash-ref o 'definition))) (hash-ref rest 'operation '())))
    (for ([t '("Patient" "Group")])
      (define res (findf (lambda (r) (equal? (hash-ref r 'type) t)) (hash-ref rest 'resource)))
      (check-not-false (and res (pair? (hash-ref res 'operation '()))) t)))

  (test-case "a system export: every resource, a file a type"
    (define m (done (ask "GET" "/$export")))
    (for ([k '(transactionTime request requiresAccessToken output error)]) (check-true (hash-has-key? m k) (symbol->string k)))
    (check-equal? (path-of (hash-ref m 'request)) "/$export")
    (check-false (hash-ref m 'requiresAccessToken))
    (check-equal? (sort (outputs m) string<? #:key car) '(("Group" . 1) ("Observation" . 3) ("Organization" . 1) ("Patient" . 3)))
    (check-equal? (ids-in m "Observation") '("o-p1" "o-p2" "o-p3")))

  (test-case "a Patient export: the Patient compartment's resources and the patients"
    ;; FHIR's Patient compartment holds a Group by its `member`; an Organization it does not hold
    (define m (done (ask "GET" "/Patient/$export")))
    (check-equal? (sort (outputs m) string<? #:key car) '(("Group" . 1) ("Observation" . 3) ("Patient" . 3))))

  (test-case "a Group export: its active members' resources"
    (define m (done (ask "GET" "/Group/g/$export")))
    (check-equal? (ids-in m "Patient") '("p1"))
    (check-equal? (ids-in m "Observation") '("o-p1"))
    (check-equal? (response-status (ask "GET" "/Group/nope/$export")) 404))

  (test-case "_type, _since, _typeFilter, _outputFormat"
    (check-equal? (outputs (done (ask "GET" "/$export?_type=Observation,Organization"))) '(("Observation" . 3) ("Organization" . 1)))
    (check-equal? (outputs (done (ask "GET" "/$export?_since=2999-01-01T00:00:00Z"))) '())
    (check-equal? (outputs (done (ask "GET" (string-append "/$export?_type=Observation&_typeFilter="
                                                           (uri-encode "Observation?code=http://example.org/codes|b")))))
                  '(("Observation" . 1)))
    (for ([f '("application/fhir+ndjson" "application/ndjson" "ndjson")])
      (check-equal? (response-status (ask "GET" (string-append "/$export?_outputFormat=" (uri-encode f)))) 202 f))
    (check-equal? (response-status (ask "GET" "/$export?_outputFormat=text/csv")) 400)
    (check-equal? (response-status (ask "GET" "/$export?_since=2020-02-30T00:00:00Z")) 400)
    (check-equal? (response-status (ask "GET" "/$export?_bogus=1")) 400)
    (check-equal? (response-status (ask "GET" (string-append "/$export?_typeFilter=" (uri-encode "Observation?_sort=date")))) 400)
    (check-equal? (response-status (ask "GET" "/Patient/$export?_type=Organization")) 400 "outside the compartment"))

  (test-case "what is not supported is refused, or with handling=lenient said in the error file"
    (check-equal? (response-status (ask "GET" "/$export?_type=Nothing")) 400)
    (check-equal? (response-status (ask "GET" "/$export?_elements=id")) 400)
    (define m (done (ask "GET" "/$export?_type=Nothing,Patient&_elements=id" #:headers '(("prefer" . "respond-async, handling=lenient")))))
    (check-equal? (outputs m) '(("Patient" . 3)))
    (define e (car (hash-ref m 'error)))
    (check-equal? (hash-ref e 'type) "OperationOutcome")
    (define lines (port->lines (open-input-bytes (response-body (ask "GET" (path-of (hash-ref e 'url)))))))
    (check-equal? (length lines) 2))

  (test-case "a POST kick-off narrowed to patients"
    (define (post params) (ask "POST" "/Group/g/$export" #:headers '(("content-type" . "application/fhir+json"))
                               #:body (jsexpr->string (hasheq 'resourceType "Parameters" 'parameter params))))
    (check-equal? (ids-in (done (post (list (hasheq 'name "patient" 'valueReference (hasheq 'reference "Patient/p1"))))) "Observation") '("o-p1"))
    (check-equal? (response-status (post (list (hasheq 'name "patient" 'valueReference (hasheq 'reference "Patient/p3"))))) 400 "no member"))

  (test-case "a job deleted is gone"
    (define kick (ask "GET" "/$export"))
    (define status (path-of (header kick "Content-Location")))
    (check-equal? (response-status (ask "DELETE" status)) 202)
    (define r (ask "GET" status))
    (check-equal? (response-status r) 404)
    (check-equal? (hash-ref (json r) 'resourceType) "OperationOutcome"))

  ;; ---- with SMART: a token exports what it reads whole; a job is its client's ----------------------
  (define openssl (find-executable-path "openssl"))
  (when openssl
    (define (make-key file kid)
      (parameterize ([current-error-port (open-output-nowhere)])
        (system* openssl "genpkey" "-algorithm" "EC" "-pkeyopt" "ec_paramgen_curve:P-384" "-out" (path->string file)))
      (define text (with-output-to-string (lambda () (system* openssl "pkey" "-in" (path->string file) "-text" "-noout"))))
      (define (hex name)
        (define m (regexp-match (pregexp (string-append "(?m:^" name ":\\s*\n((?:\\s+[0-9a-f:]+\n)+))")) text))
        (define h (regexp-replace* #px"[\\s:]" (cadr m) ""))
        (apply bytes (for/list ([i (in-range 0 (string-length h) 2)]) (string->number (substring h i (+ i 2)) 16))))
      (define pub (hex "pub"))
      (hasheq 'kty "EC" 'crv "P-384" 'kid kid 'd (base64url-encode (hex "priv"))
              'x (base64url-encode (subbytes pub 1 49)) 'y (base64url-encode (subbytes pub 49 97))))
    (define k1 (make-key (build-path dir "one.pem") "k1"))
    (define k2 (make-key (build-path dir "two.pem") "k2"))
    (define a (make-authority
               (read-clients (hasheq 'clients (list (hasheq 'client_id "one" 'jwks (hasheq 'keys (list (jwk-public k1))) 'scope "system/*.rs system/Patient.rs")
                                                    (hasheq 'client_id "two" 'jwks (hasheq 'keys (list (jwk-public k2))) 'scope "system/*.rs"))))))
    (define (token client key scope)
      (define assertion (jws-sign (hasheq 'iss client 'sub client 'aud (string-append "http://example.org/token")
                                          'exp (+ (current-seconds) 240) 'jti (number->string (random 1000000000)))
                                  key #:alg "ES384" #:kid (hash-ref key 'kid)))
      (define r (ask "POST" "/token" #:authority a #:headers '(("content-type" . "application/x-www-form-urlencoded"))
                     #:body (alist->form-urlencoded (list (cons 'grant_type "client_credentials")
                                                          (cons 'client_assertion_type "urn:ietf:params:oauth:client-assertion-type:jwt-bearer")
                                                          (cons 'client_assertion assertion) (cons 'scope scope)))))
      (check-equal? (response-status r) 200 (bytes->string/utf-8 (response-body r)))
      (list (cons "authorization" (string-append "Bearer " (hash-ref (json r) 'access_token)))))
    (test-case "with SMART"
      (check-equal? (response-status (ask "GET" "/Patient/$export" #:authority a)) 401)
      (define patients-only (token "one" k1 "system/Patient.rs"))
      (define m (done (ask "GET" "/Patient/$export" #:headers patients-only #:authority a) #:headers patients-only #:authority a))
      (check-true (hash-ref m 'requiresAccessToken))
      (check-equal? (outputs m) '(("Patient" . 3)) "Observation is not the token's to export")
      (define o (car (hash-ref m 'output)))
      (check-equal? (response-status (ask "GET" (path-of (hash-ref o 'url)) #:authority a)) 401 "a file needs a token")
      (define other (token "two" k2 "system/*.rs"))
      (check-equal? (response-status (ask "GET" (path-of (hash-ref o 'url)) #:headers other #:authority a)) 404 "another client's job")
      (check-equal? (ids-in m "Patient" #:headers patients-only #:authority a) '("p1" "p2" "p3"))
      (check-equal? (response-status (ask "GET" "/$export" #:headers patients-only #:authority a)) 403 "a system export needs r on *"))))
