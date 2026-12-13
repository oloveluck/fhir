#lang racket/base

;;; tests/guide-rules-test.rkt — the two things a served guide could not say, said with what the
;;; standard publishes for them, and no program:
;;;   - a rule across a patient's records that refuses a write: FHIR's `targetConstraint` on the
;;;     definition a resource instantiates, its expression a definition of the definition's CQL
;;;     Library (fhir/reasoning/constraints; store/ig-server `constraint-errors`);
;;;   - an operation the guide defines, answered by its logic: FHIR's `cqf-library` on the
;;;     OperationDefinition, each output a definition of that Library
;;;     (fhir/reasoning/defined-operation).
;;; The guide is the application guide's own two blocks (store/app-guide.md: a Library's CQL; a
;;; Library, an ActivityDefinition with three constraints and an OperationDefinition in FSH),
;;; packed, and served from what it holds.

(module+ test
  (require rackunit racket/file racket/list racket/string racket/runtime-path net/base64 json
           fhir/r4/schemas
           fhir/store/fhir-sqlite fhir/store/ig-server
           (only-in fhir/http/server answer response-status response-body)
           fsh/project)

  (define-runtime-path guide-file "../store/app-guide.md")
  (define dir (make-temporary-directory "guide-rules-~a"))
  (define guide (build-path dir "guide"))
  (make-directory* guide)
  ;; the guide's two blocks, as the application guide prints them (store/app-guide.md)
  (define guide-text (file->string guide-file))
  ;; block : string string -> string   the first ```lang block of the guide that holds `mark`
  (define (block lang mark)
    (or (for/or ([m (in-list (regexp-match* (pregexp (string-append "```" lang "\n(.*?)\n```")) guide-text #:match-select cadr))])
          (and (string-contains? m mark) m))
        (error 'guide-rules-test "no ~a block with ~a" lang mark)))
  (define cql (string-append (block "cql" "library Referrals") "\n"))
  (define (b64 text) (bytes->string/utf-8 (base64-encode (string->bytes/utf-8 text) #"")))
  (display-to-file "id: example.rules\ncanonical: http://example.org/rules\nname: Rules\nversion: 0.1.0\nfhirVersion: 4.0.1\nstatus: draft\n"
                   (build-path guide "sushi-config.yaml"))
  (display-to-file
   (string-append
    (string-replace (block "fsh" "// rules-and-operation") "BASE64-OF-THE-CQL-ABOVE" (b64 cql))
    "\n\nInstance: ann\nInstanceOf: Patient\nUsage: #example\n* name.family = \"Ng\"\n\n"
    "Instance: bob\nInstanceOf: Patient\nUsage: #example\n* name.family = \"Oduya\"\n")
   (build-path guide "guide.fsh"))
  (define tgz (build-path dir "rules.tgz"))
  (void (pack-project! (compile-project guide) tgz))

  (define store (open-fhir-store (build-path dir "rules.db")))
  (define srv (make-ig-server store tgz #:url "http://example.org/fhir"))
  (define-values (loaded listed) (load-ig-examples! srv))
  (define app (ig-server-app srv))
  (define host '(("host" . "example.org") ("content-type" . "application/fhir+json")))
  (define (ask method target [body #f])
    (define r (answer app method target host (if body (jsexpr->string body) "")))
    (values (response-status r) (with-handlers ([exn:fail? (lambda (_) #f)]) (bytes->jsexpr (response-body r)))))
  (define (referral patient #:status [status "active"] #:requester [requester "Practitioner/p1"] #:instantiates? [instantiates? #t])
    (define base
      (hasheq 'resourceType "ServiceRequest" 'status status 'intent "order"
              'code (hasheq 'text "Referral") 'subject (hasheq 'reference (string-append "Patient/" patient))))
    (define with-requester (if requester (hash-set base 'requester (hasheq 'reference requester)) base))
    (if instantiates?
        (hash-set with-requester 'instantiatesCanonical (list "http://example.org/rules/ActivityDefinition/referral"))
        with-requester))
  (define (texts outcome) (for/list ([i (in-list (hash-ref outcome 'issue '()))]) (format "~a" (hash-ref i 'diagnostics ""))))

  (test-case "the guide is served, and nothing it defines is unserved"
    (check-equal? listed '())
    (check-equal? (for/list ([g (in-list (ig-server-gaps srv))]) (gap->list g)) '()))

  (test-case "a rule of one record: the definition's FHIRPath constraint refuses the write"
    (define-values (status outcome) (ask "POST" "/ServiceRequest" (referral "ann" #:requester #f)))
    (check-equal? status 422)
    (check-true (for/or ([t (in-list (texts outcome))])
                  (regexp-match? #rx"a referral says who asked for it [(]who, a constraint of http://example.org/rules/ActivityDefinition/referral[)]" t))))

  (test-case "a rule across records: the patient's other referrals decide, by the Library's CQL"
    ;; the first open referral is stored (a constraint that is a warning refuses nothing)
    (define-values (s1 first) (ask "POST" "/ServiceRequest" (referral "ann")))
    (check-equal? s1 201)
    ;; a second open one for the same patient is refused, in the guide's own words
    (define-values (s2 refused) (ask "POST" "/ServiceRequest" (referral "ann")))
    (check-equal? s2 422)
    (check-true (for/or ([t (in-list (texts refused))]) (regexp-match? #rx"a patient has one open referral at a time [(]one-open" t)))
    ;; another patient's is not: the rule is about ONE patient's records
    (define-values (s3 _b) (ask "POST" "/ServiceRequest" (referral "bob")))
    (check-equal? s3 201)
    ;; one that is not open is not held back
    (define-values (s4 _d) (ask "POST" "/ServiceRequest" (referral "ann" #:status "draft")))
    (check-equal? s4 201)
    ;; the rule is of the data as it would stand: the first, written again as it is, passes …
    (define-values (s5 _u) (ask "PUT" (string-append "/ServiceRequest/" (hash-ref first 'id)) first))
    (check-equal? s5 200)
    ;; … and once it is completed, a new open one is taken
    (define-values (s6 _c) (ask "PUT" (string-append "/ServiceRequest/" (hash-ref first 'id)) (hash-set first 'status "completed")))
    (check-equal? s6 200)
    (define-values (s7 _n) (ask "POST" "/ServiceRequest" (referral "ann")))
    (check-equal? s7 201)
    ;; in a transaction too: refused whole
    (define-values (s8 _t)
      (ask "POST" "/" (hasheq 'resourceType "Bundle" 'type "transaction"
                              'entry (list (hasheq 'resource (referral "ann") 'request (hasheq 'method "POST" 'url "ServiceRequest"))))))
    (check-equal? s8 400)
    ;; a resource that says it instantiates nothing is held to no definition's constraints
    (define-values (s9 _f) (ask "POST" "/ServiceRequest" (referral "ann" #:instantiates? #f)))
    (check-equal? s9 201))

  (test-case "an operation the guide defines is answered by the guide's Library"
    (define (out parameters name)
      (for/first ([p (in-list (hash-ref parameters 'parameter))] #:when (equal? (hash-ref p 'name) name))
        (for/first ([(k v) (in-hash p)] #:when (regexp-match? #rx"^value" (symbol->string k))) v)))
    (define-values (s answer-ann) (ask "GET" "/Patient/ann/$open-referrals"))
    (check-equal? s 200)
    (check-equal? (hash-ref answer-ann 'resourceType) "Parameters")
    (check-equal? (out answer-ann "any") #t)
    (check-equal? (out answer-ann "count") 2)                  ; the one taken last, and the one that instantiates nothing
    (check-equal? (out answer-ann "within-limit") #f)
    ;; an input is the Library's parameter of that name
    (define-values (s2 lenient) (ask "GET" "/Patient/ann/$open-referrals?limit=5"))
    (check-equal? s2 200)
    (check-equal? (out lenient "within-limit") #t)
    (define-values (s3 answer-bob) (ask "GET" "/Patient/bob/$open-referrals"))
    (check-equal? (out answer-bob "count") 1)
    ;; the server says it serves it, on the guide's own definition
    (define-values (_m statement) (ask "GET" "/metadata"))
    (define patient (findf (lambda (r) (equal? (hash-ref r 'type) "Patient")) (hash-ref (car (hash-ref statement 'rest)) 'resource)))
    (check-not-false (member "http://example.org/rules/OperationDefinition/open-referrals"
                             (map (lambda (o) (hash-ref o 'definition)) (hash-ref patient 'operation '())))))

  (delete-directory/files dir))
