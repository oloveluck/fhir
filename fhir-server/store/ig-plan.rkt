#lang racket/base

;;; ig-plan.rkt — reading an Implementation Guide package as the specification of a server.
;;;
;;; The IG is read, nothing is built: package.json picks the FHIR version (the type tower and the
;;; core package), the IG's server CapabilityStatement (rest.mode = server) says which types, which
;;; interactions, which search parameters and which profiles, and package.json's `dependencies`
;;; name the packages the IG builds on. ig-server.rkt builds the server from the plan.
;;;
;;; A guide may state no server at all (WHO's immunization guide and CDC's opioid rules hold
;;; Libraries, plans, measures and forms and no CapabilityStatement). Such a guide is read as a
;;; server of WHAT IT HOLDS (`held-capability-statement`): every resource type it has a resource
;;; of, the types its Libraries read (their published data requirements) and the types its
;;; definitions make (an ActivityDefinition's kind; a plan's RequestGroup, CarePlan and Goal; a
;;; form's QuestionnaireResponse; a measure's MeasureReport), each read, searched and written;
;;; and for each type the operations the guide itself defines and those the caller says it has
;;; for that type. Nothing in it carries an expectation: the guide asked for none.
;;;
;;; Data definitions
;;;   An IgPlan is (ig-plan name version fhir-version tower core-tgz ig-cs resources)
;;;     tower     : the module to instantiate for the FHIR version ('fhir/r4/schemas …)
;;;     core-tgz  : the core package's path
;;;     ig-cs     : the server CapabilityStatement, as jsexpr, with search implied where the IG
;;;                 lists parameters without the interaction (`with-implied-search`)
;;;     resources : (listof IgResource)
;;;   An IgResource is (ig-resource type interactions search-params profiles)
;;;     interactions  : (listof (cons code expectation))   e.g. ("read" . "SHALL")
;;;     search-params : (listof (list name type expectation))
;;;     profiles      : (listof canonical)   the resource's profile and supportedProfiles, unversioned
;;;   An Expectation is "SHALL" | "SHOULD" | "MAY" | "SHOULD-NOT" — the capabilitystatement-expectation
;;;   extension on an element, "MAY" when there is none.

(require racket/contract racket/list racket/string racket/match
         (only-in fhir/package read-package)
         (only-in fhir/spec-package spec-package-path)
         (only-in fhir/release release-named release-types release-core)
         ;; a package's manifest and the packages it builds on are the foundation's (fhir/package-set):
         ;; the validator's command line reads the same set
         (only-in fhir/package-set package-manifest version-matches?
                  [package-dependencies dependency-packages])
         ;; the codes and the extension a statement is written with: generated (the backport
         ;; guide's target carries what any requirement statement uses)
         (only-in fhir/kernel/extension-definition extension-definition-url)
         (only-in fhir/subscriptions/backport/extensions ext:capabilitystatement-expectation)
         fhir/subscriptions/backport/codes)

(provide
 (struct-out ig-plan) (struct-out ig-resource)
 (contract-out
  [package-manifest     (-> path-string? (or/c hash? #f))]
  [ig-package-path      (-> string? path?)]
  [plan-ig-server       (->* (path-string?) ((or/c string? #f) #:held-operations (-> string? (listof pair?))
                                             #:imports (listof hash?))
                             ig-plan?)]
  ;; ig-plan-imports : IgPlan -> (listof canonical)   the statements it was given to import
  [ig-plan-imports      (-> ig-plan? (listof string?))]
  ;; importing : CapabilityStatement (listof CapabilityStatement) -> CapabilityStatement   FHIR's
  ;; `imports`: the statement with every capability of the others (a type, an interaction, a
  ;; search parameter, an operation it does not state itself)
  [importing            (-> hash? (listof hash?) hash?)]
  [ig-plan-derived?     (-> ig-plan? boolean?)]
  [held-capability-statement (->* ((or/c hash? #f) list? list?) ((-> string? (listof pair?))) hash?)]
  [expectation-of       (-> hash? string?)]
  [server-rest          (-> hash? (or/c hash? #f))]
  [dependency-packages  (-> path-string? (listof path?))]
  [version-matches?     (-> string? string? boolean?)]))

(struct ig-plan (name version fhir-version tower core-tgz ig-cs resources) #:transparent)
(struct ig-resource (type interactions search-params profiles) #:transparent)

(define expectation-url (extension-definition-url ext:capabilitystatement-expectation))

;; ---- the package ------------------------------------------------------------------------------

;; ig-package-path : "hl7.fhir.us.core" | "x.tgz" | a path -> the package file
(define (ig-package-path s)
  (cond [(file-exists? s) (string->path s)]
        [(regexp-match? #rx"[.]tgz$" s) (spec-package-path s)]
        [else (spec-package-path (string-append s ".tgz"))]))

;; tower-for : fhir-version -> (values tower-module core-package-file)
(define (tower-for v)
  (define r (release-named v #:who 'fhir))
  (values (release-types r) (release-core r)))

;; jlist : jsexpr -> list   a field that may be absent or not a list, as a list
(define (jlist x) (if (list? x) x '()))

;; ---- the CapabilityStatement --------------------------------------------------------------------

;; expectation-of : jsexpr -> Expectation   the element's capabilitystatement-expectation, or MAY
(define (expectation-of h)
  (or (for/or ([e (in-list (jlist (hash-ref h 'extension '())))])
        (and (equal? (hash-ref e 'url #f) expectation-url) (hash-ref e 'valueCode #f)))
      (code:conformance-expectation "MAY")))

;; server-rest : CapabilityStatement -> rest | #f   its rest entry with mode = server
(define (server-rest cs)
  (findf (lambda (r) (equal? (hash-ref r 'mode #f) "server")) (jlist (hash-ref cs 'rest '()))))

;; server-capability-statement : (listof (cons file jsexpr)) (or/c string #f) -> jsexpr | #f
;; the package's server CapabilityStatement; `capability` chooses one by id or url when the IG
;; ships several (CQF Measures ships four), #f takes the first
(define (server-capability-statement resources capability)
  (for/or ([r (in-list resources)])
    (define js (cdr r))
    (and (equal? (hash-ref js 'resourceType #f) "CapabilityStatement")
         (or (not capability) (equal? (hash-ref js 'id #f) capability) (equal? (hash-ref js 'url #f) capability))
         (server-rest js)
         js)))

;; plan-ig-server : path [capability] -> IgPlan   read the package as the specification of a server
(define (plan-ig-server tgz [capability #f] #:held-operations [held-operations (lambda (_) '())]
                        #:imports [imports '()])
  (define-values (manifest resources examples) (read-package tgz))
  (define fv (let ([vs (and manifest (hash-ref manifest 'fhirVersions #f))])
               (cond [(and (list? vs) (pair? vs)) (car vs)]
                     [else (raise-user-error 'fhir "~a: package.json declares no fhirVersions" tgz)])))
  (define-values (tower core-file) (tower-for fv))
  ;; `held` asks for the guide read from what it holds, whatever servers it states
  (define held? (equal? capability "held"))
  (define stated (and (not held?) (server-capability-statement resources capability)))
  (when (and capability (not held?) (not stated))
    (raise-user-error 'fhir "~a ships no server CapabilityStatement (rest.mode = server) with id or url ~a" tgz capability))
  (define server-cs
    (importing
     (if stated (with-implied-search stated) (held-capability-statement manifest resources examples held-operations))
     (map with-implied-search imports)))
  (define plan
    (ig-plan (and manifest (hash-ref manifest 'name #f)) (and manifest (hash-ref manifest 'version #f))
             fv tower (spec-package-path core-file) server-cs
             (map resource-plan (hash-ref (server-rest server-cs) 'resource '()))))
  (unless stated (hash-set! derived-plans plan #t))
  (hash-set! imported-by plan (filter string? (map (lambda (cs) (hash-ref cs 'url #f)) imports)))
  plan)

;; ---- a statement that imports others -------------------------------------------------------------
;; imported-by : the canonicals each plan imported, by the plan's identity
(define imported-by (make-weak-hasheq))
(define (ig-plan-imports plan) (hash-ref imported-by plan '()))

;; unioned : (listof hash) (listof hash) key -> (listof hash)   the first list, then what the
;; second names (by `key`) that the first does not
(define (unioned own more key)
  (define named (map (lambda (x) (hash-ref x key #f)) own))
  (append own (filter (lambda (x) (not (member (hash-ref x key #f) named))) more)))

(define (importing cs imports)
  (for/fold ([cs cs]) ([other (in-list imports)])
    (define rest (server-rest cs))
    (define theirs (server-rest other))
    (cond
      [(not (and rest theirs)) cs]
      [else
       (define own (jlist (hash-ref rest 'resource '())))
       (define merged
         (append
          (for/list ([res (in-list own)])
            (define more (findf (lambda (r) (equal? (hash-ref r 'type #f) (hash-ref res 'type #f)))
                                (jlist (hash-ref theirs 'resource '()))))
            (if more
                (for/fold ([res res]) ([k+key (in-list '((interaction . code) (searchParam . name) (operation . name)))])
                  (define all (unioned (jlist (hash-ref res (car k+key) '())) (jlist (hash-ref more (car k+key) '())) (cdr k+key)))
                  (if (null? all) res (hash-set res (car k+key) all)))
                res))
          (filter (lambda (r) (not (member (hash-ref r 'type #f) (map (lambda (o) (hash-ref o 'type #f)) own))))
                  (jlist (hash-ref theirs 'resource '())))))
       (define operations (unioned (jlist (hash-ref rest 'operation '())) (jlist (hash-ref theirs 'operation '())) 'name))
       (define rest* (let ([r (hash-set rest 'resource merged)]) (if (null? operations) r (hash-set r 'operation operations))))
       (hash-set cs 'rest (for/list ([r (in-list (jlist (hash-ref cs 'rest '())))]) (if (eq? r rest) rest* r)))])))

;; ---- a guide that states no server ------------------------------------------------------------
;; derived-plans : the plans read from what a guide holds, by identity
(define derived-plans (make-weak-hasheq))
(define (ig-plan-derived? plan) (hash-ref derived-plans plan #f))

(define held-interactions
  (list (code:type-restful-interaction "read") (code:type-restful-interaction "vread")
        (code:type-restful-interaction "search-type") (code:type-restful-interaction "create")
        (code:type-restful-interaction "update") (code:type-restful-interaction "delete")
        (code:type-restful-interaction "history-instance")))

;; made-types : resource -> (listof String)   the types a definition reads or makes when applied
(define (made-types r)
  (case (hash-ref r 'resourceType #f)
    [("Library") (for/list ([d (in-list (jlist (hash-ref r 'dataRequirement '())))] #:when (and (hash? d) (string? (hash-ref d 'type #f))))
                   (hash-ref d 'type))]
    [("ActivityDefinition") (let ([k (hash-ref r 'kind #f)]) (if (string? k) (list k) '()))]
    [("PlanDefinition") '("RequestGroup" "CarePlan" "Goal")]
    [("Questionnaire") '("QuestionnaireResponse")]
    [("Measure") '("MeasureReport")]
    [else '()]))

;; held-capability-statement : manifest resources examples [operations-of] -> CapabilityStatement
;; resources, examples : (listof (cons file jsexpr));  operations-of : type -> (listof (cons name canonical))
(define (held-capability-statement manifest resources examples [operations-of (lambda (_) '())])
  (define all (map cdr (append resources examples)))
  (define types
    (sort (remove-duplicates
           (append (for/list ([r (in-list all)] #:when (string? (hash-ref r 'resourceType #f))) (hash-ref r 'resourceType))
                   (append-map made-types all)))
          string<?))
  (define own                                    ; the guide's own OperationDefinitions
    (for/list ([r (in-list all)] #:when (and (equal? (hash-ref r 'resourceType #f) "OperationDefinition")
                                             (string? (hash-ref r 'url #f)) (string? (hash-ref r 'code #f))))
      r))
  (define (operations type)
    (remove-duplicates
     (append (for/list ([od (in-list own)] #:when (member type (jlist (hash-ref od 'resource '()))))
               (cons (hash-ref od 'code) (hash-ref od 'url)))
             (operations-of type))
     #:key cdr))
  (define (operation-entries ops) (for/list ([o (in-list ops)]) (hasheq 'name (car o) 'definition (cdr o))))
  (define name (and manifest (hash-ref manifest 'name #f)))
  (hasheq 'resourceType "CapabilityStatement"
          'id "held"
          'url (format "~a/CapabilityStatement/held"
                       (let ([c (and manifest (hash-ref manifest 'canonical #f))]) (if (string? c) c "http://example.org")))
          'name "Held"
          'status (code:publication-status "active")
          'kind (code:capability-statement-kind "requirements")
          'date "2026-12-13"
          'description (format "What a server of ~a holds: the guide states no server, so this is read from its content."
                               (or name "this guide"))
          'fhirVersion (let ([vs (and manifest (hash-ref manifest 'fhirVersions #f))]) (if (pair? vs) (car vs) "4.0.1"))
          'format '("json")
          'rest (list
                 (let ([system (operation-entries
                                (for/list ([od (in-list own)] #:when (eq? (hash-ref od 'system #f) #t))
                                  (cons (hash-ref od 'code) (hash-ref od 'url))))]
                       [base (hasheq 'mode "server"
                                     'resource (for/list ([t (in-list types)])
                                                 (let ([ops (operation-entries (operations t))]
                                                       [r (hasheq 'type t
                                                                  'interaction (for/list ([c (in-list held-interactions)])
                                                                                 (hasheq 'code c)))])
                                                   (if (null? ops) r (hash-set r 'operation ops)))))])
                   (if (null? system) base (hash-set base 'operation system))))))

;; resource-plan : rest.resource -> IgResource
(define (resource-plan res)
  (ig-resource (hash-ref res 'type)
               (for/list ([i (in-list (hash-ref res 'interaction '()))]) (cons (hash-ref i 'code) (expectation-of i)))
               (for/list ([sp (in-list (hash-ref res 'searchParam '()))])
                 (list (hash-ref sp 'name) (hash-ref sp 'type #f) (expectation-of sp)))
               (map (lambda (p) (car (string-split p "|")))
                    (append (let ([p (hash-ref res 'profile #f)]) (if (string? p) (list p) '()))
                             (hash-ref res 'supportedProfile '())))))

;; with-implied-search : CapabilityStatement -> CapabilityStatement
;; a server resource that lists search parameters or includes but not the search-type interaction
;; is read as searchable: the parameters mean nothing otherwise, and IGs do omit it (mCODE lists
;; Patient `_id` on a read-only Patient, IPA includes on PractitionerRole, SDC dozens of
;; parameters). The interaction added takes the resource's own expectation.
(define (with-implied-search cs)
  (hash-set cs 'rest
            (for/list ([r (in-list (jlist (hash-ref cs 'rest '())))])
              (if (equal? (hash-ref r 'mode #f) "server")
                  (hash-set r 'resource (map imply-search (hash-ref r 'resource '())))
                  r))))

;; imply-search : rest.resource -> rest.resource
(define (imply-search res)
  (define codes (for/list ([i (in-list (hash-ref res 'interaction '()))]) (hash-ref i 'code #f)))
  (if (and (not (member (code:type-restful-interaction "search-type") codes))
           (for/or ([k (in-list '(searchParam searchInclude searchRevInclude))]) (pair? (hash-ref res k '()))))
      (hash-set res 'interaction
                (append (hash-ref res 'interaction '())
                        (list (hasheq 'code (code:type-restful-interaction "search-type")
                                      'extension (list (hasheq 'url expectation-url 'valueCode (expectation-of res)))))))
      res))

;; ---- living examples ----------------------------------------------------------------------------
(module+ test
  (require rackunit)
  (let-values ([(tower core) (tower-for "4.0.1")]) (check-equal? (list tower core) '(fhir/r4/schemas "hl7.fhir.r4.core.tgz")))
  (check-exn #rx"FHIR version 3.0.2 is not one this toolkit reads" (lambda () (tower-for "3.0.2")))

  (define shall (hasheq 'url expectation-url 'valueCode "SHALL"))
  (check-equal? (expectation-of (hasheq 'code "read" 'extension (list shall))) "SHALL")
  (check-equal? (expectation-of (hasheq 'code "read")) "MAY")

  ;; a resource with parameters but no search-type gets the interaction, at its own expectation
  (define cs (hasheq 'resourceType "CapabilityStatement"
                     'rest (list (hasheq 'mode "client")
                                 (hasheq 'mode "server"
                                         'resource (list (hasheq 'type "Patient" 'extension (list shall)
                                                                 'interaction (list (hasheq 'code "read"))
                                                                 'searchParam (list (hasheq 'name "_id" 'type "token")))
                                                         (hasheq 'type "Observation"
                                                                 'interaction (list (hasheq 'code "read"))))))))
  (define implied (with-implied-search cs))
  (define patient (car (hash-ref (server-rest implied) 'resource)))
  (check-equal? (map (lambda (i) (cons (hash-ref i 'code) (expectation-of i))) (hash-ref patient 'interaction))
                '(("read" . "MAY") ("search-type" . "SHALL")))
  (check-equal? (hash-ref (cadr (hash-ref (server-rest implied) 'resource)) 'interaction)
                (list (hasheq 'code "read")))
  (check-equal? (resource-plan patient)
                (ig-resource "Patient" '(("read" . "MAY") ("search-type" . "SHALL")) '(("_id" "token" "MAY")) '()))
  (check-equal? (ig-resource-profiles (resource-plan (hasheq 'type "Patient" 'profile "http://x/P|1.0"
                                                             'supportedProfile '("http://x/Q"))))
                '("http://x/P" "http://x/Q"))
  (check-false (server-capability-statement (list (cons "a.json" cs)) "other-id"))
  (check-equal? (server-capability-statement (list (cons "a.json" cs)) #f) cs)

  ;; a guide that states no server: what it holds
  (let* ([held (held-capability-statement
                (hasheq 'name "x.guide" 'fhirVersions '("4.0.1"))
                (list (cons "Library-a.json" (hasheq 'resourceType "Library" 'dataRequirement (list (hasheq 'type "Observation"))))
                      (cons "PlanDefinition-p.json" (hasheq 'resourceType "PlanDefinition"))
                      (cons "ActivityDefinition-a.json" (hasheq 'resourceType "ActivityDefinition" 'kind "Task"))
                      (cons "OperationDefinition-o.json" (hasheq 'resourceType "OperationDefinition" 'url "http://x/od" 'code "score"
                                                                 'resource '("Library") 'system #t)))
                (list (cons "Patient-1.json" (hasheq 'resourceType "Patient")))
                (lambda (type) (if (equal? type "Library") '(("evaluate" . "http://cql/evaluate")) '())))]
         [rest (server-rest held)]
         [by-type (for/hash ([r (in-list (hash-ref rest 'resource))]) (values (hash-ref r 'type) r))])
    (check-equal? (sort (hash-keys by-type) string<?)
                  '("ActivityDefinition" "CarePlan" "Goal" "Library" "Observation" "OperationDefinition" "Patient"
                    "PlanDefinition" "RequestGroup" "Task"))
    (check-equal? (map (lambda (i) (hash-ref i 'code)) (hash-ref (hash-ref by-type "Observation") 'interaction)) held-interactions)
    (check-equal? (hash-ref (hash-ref by-type "Library") 'operation)
                  (list (hasheq 'name "score" 'definition "http://x/od") (hasheq 'name "evaluate" 'definition "http://cql/evaluate")))
    (check-false (hash-has-key? (hash-ref by-type "Patient") 'operation))
    (check-equal? (hash-ref rest 'operation) (list (hasheq 'name "score" 'definition "http://x/od"))))

  ;; a guide that states a server is read from what it holds when asked: more types than its
  ;; statement serves, and none of the statement's expectations
  (let ([us-core (spec-package-path "hl7.fhir.us.core.tgz" #:optional? #t)])
    (when us-core
      (define stated (plan-ig-server us-core))
      (define held (plan-ig-server us-core "held"))
      (check-false (ig-plan-derived? stated))
      (check-true (ig-plan-derived? held))
      (check-true (> (length (ig-plan-resources held)) (length (ig-plan-resources stated))))
      (check-not-false (member "StructureDefinition" (map ig-resource-type (ig-plan-resources held))))
      (check-exn #rx"no server CapabilityStatement .* with id or url nothing" (lambda () (plan-ig-server us-core "nothing")))))

  ;; a published IG, when fhir-spec has it: US Core's plan
  (define us-core (spec-package-path "hl7.fhir.us.core.tgz" #:optional? #t))
  (when us-core
    (define plan (plan-ig-server us-core))
    (check-equal? (ig-plan-fhir-version plan) "4.0.1")
    (check-equal? (ig-plan-tower plan) 'fhir/r4/schemas)
    (check-true (and (findf (lambda (r) (equal? (ig-resource-type r) "Patient")) (ig-plan-resources plan)) #t))
    ;; of what US Core declares beyond the core and extensions packages (SDC, SMART App Launch, PHIN
    ;; VADS), fhir-spec holds SDC 4.0.0 (a fetched package elsewhere is found too, and not asked about)
    (define spec-dir (let-values ([(d _n _x) (split-path us-core)]) d))
    (check-equal? (for/list ([p (in-list (dependency-packages us-core))]
                             #:when (let-values ([(d _n _x) (split-path p)]) (equal? d spec-dir)))
                    (let-values ([(_d name _x) (split-path p)]) (path->string name)))
                  '("hl7.fhir.uv.sdc-4.0.0.tgz"))))
