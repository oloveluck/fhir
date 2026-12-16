#lang racket/base

;;; ig-server.rkt — a FHIR server GENERATED FROM an Implementation Guide package.
;;;
;;; The IG is the specification of the server, so the server is derived from it:
;;;   FHIR version  — package.json `fhirVersions` picks the type tower (fhir/r4|r5|r6) and the core
;;;                   package (from fhir-spec) the IG builds on
;;;   resources     — the IG's server CapabilityStatement (rest.mode = server): which types, which
;;;                   interactions, which search parameters, which supported profiles
;;;   search        — the catalog = the core package's SearchParameters overlaid by the IG's own
;;;   validation    — every create/update is validated against its base type, the profiles it
;;;                   claims in meta.profile (resolved over IG + core) and the type's SYSTEM PROFILE:
;;;                   the statement's `rest.resource.profile`, which FHIR defines as the profile every
;;;                   resource of the type on this server meets (`supportedProfile` lists profiles a
;;;                   resource MAY claim); errors -> HTTP 422
;;;   references    — a type whose `rest.resource.referencePolicy` holds `enforced` takes no create or
;;;                   update whose literal reference names a resource of a served type the store
;;;                   does not hold
;;;   /metadata     — the IG's OWN CapabilityStatement turned into an `instance` statement and TRIMMED
;;;                   to what this server executes; everything trimmed is listed in the gap report
;;;
;;; Data definitions (the IgPlan and IgResource are ig-plan.rkt's, the Gap and Executes
;;; ig-capability.rkt's)
;;;   An IgServer is (ig-server plan app gaps catalog sd-packages store validate? tgz)
;;;     app         : the capability app (serve with http/server)
;;;     gaps        : (listof Gap)   the IG requirements this server does not meet
;;;     catalog     : the search-param catalog (ig-params.rkt): core overlaid by the dependencies and the IG
;;;     sd-packages : the validation context — the IG, its dependencies, the core
;;;
;;; Supported: interactions read vread create update delete search-type history-instance history-type
;;; patch (JSON Patch); search parameters of every type except composite/special
;;; (store/search-index.rkt); transaction/batch Bundles; _include/_revinclude of the form
;;; Source:param[:Target] (not :iterate). IG operations that have a registered implementation
;;; (fhir/operation: $validate, $snapshot, the terminology operations, Measure $evaluate-measure from
;;; cql, US Core $docref here), at every level their OperationDefinition declares; they run with the
;;; store as `current-data-source` and the server's packages as `current-sd-packages`.
;;; Not yet: chained parameters, other IG operations, SMART auth — each listed as a gap.

(require (only-in "validated.rkt" write-json-of))
(require racket/contract racket/list racket/string
         (only-in fhir/package read-package)
         (only-in fhir/sd/sd-index current-sd-packages resolve-sd-raw)
         (only-in fhir/serialize/from-json from-json)
         (only-in fhir/serialize/to-json node->jsexpr)
         (only-in fhir/serialize/read-json strip-jnum)
         (only-in fhir/result/result ok-or-raise)
         (only-in fhir/model/registry type-registered? pin-registered-types!)
         (only-in fhir/release release-of release-types)
         (only-in fhir/http/cds-hooks cds-services-handler)
         (only-in fhir/http/bulk-export bulk-export-handler bulk-export-definitions)
         (only-in fhir/bulkdata/guide/serving capability:bulk-data)
         (only-in fhir/auth/compartment patient-compartment)
         (only-in fhir/store/subscriptions make-subscriptions subscriptions-written! subscription-operations bundle-written!
                  subscriptions? subscriptions-heartbeat!)
         (only-in fhir/subscriptions/backport/serving capability:backport-subscription-server-r4
                  [search-parameters backport:search-parameters])
         (only-in fhir/subscriptions/backport/extensions ext:capabilitystatement-subscriptiontopic-canonical)
         (only-in fhir/subscriptions/backport/operations status-definition events-definition)
         (only-in fhir/kernel/extension-definition extension-json extension-definition-contexts)
         (only-in fhir/reasoning/cpg/extensions ext:targetConstraint)
         (only-in fhir/reasoning/constraints instantiated constraint-findings refusing? finding-human finding-key finding-definition)
         (only-in fhir/canonical canonical-url canonical-version)
         (only-in fhir/reasoning/defined-operation logic-defined? defined-operation)
         (only-in fhir/operation operation-definition)
         (only-in fhir/capability/runtime make-repository build-app repository-read repository-vread
                  repository-create repository-update repository-delete repository-search
                  repository-history)
         (only-in fhir/conformance/validate validate-issues issue issue-severity issue-code issue-path issue-msg)
         (only-in fhir/parallel parallel-map)
         (only-in json jsexpr->string)
         "fhir-sqlite.rkt" "fhir-engine.rkt" "ig-params.rkt" "bundle.rkt" "ig-plan.rkt" "ig-capability.rkt"
         (only-in "search-index.rkt" indexed-kind? date-range)
         (only-in "serve.rkt" store-repository)
         fhir/operation fhir/data-source
         "data-source.rkt"
         (only-in fhir/capability/operations operation->entries)
         ;; the operation implementations this server can serve register themselves when loaded
         (only-in fhir/conformance/operations) (only-in fhir/terminology/operations)
         (only-in fhir/sd/operations)
         (only-in cql/measure current-measure-offset))

(provide
 ;; the plan (ig-plan.rkt) and the gaps (ig-capability.rkt) are this module's API too
 (struct-out ig-plan) (struct-out ig-resource) (struct-out gap) (struct-out ig-server)
 package-manifest ig-package-path plan-ig-server gap->list
 ;; is there an implementation to serve under this canonical? (store/build.rkt asks)
 implemented-url?
 (contract-out
  [make-ig-server   (->* (fhir-store? path-string?)
                           (#:validate? boolean? #:url (or/c string? #f) #:capability (or/c string? #f)
                            ;; topics: SubscriptionTopic resources, as FHIR R5 writes one
                            #:offset (or/c exact-integer? #f) #:topics (listof hash?) #:send-notification (or/c #f procedure?)
                            ;; operations: registered operations to serve beside what the guide's
                            ;; statement names (a code `$sql-run`, `Type/$code`, or a canonical)
                            #:operations (listof string?)
                            ;; rules: the server's own business rules (store/build.rkt), asked of
                            ;; every create and update: resource previous data -> refusals' words
                            #:rules (or/c #f (-> hash? (or/c hash? #f) any/c (listof string?)))
                            ;; bulk-export?: Bulk Data's `$export` (system, Patient, Group) served over
                            ;; the store, and the guide's requirement statement imported
                            #:bulk-export? boolean?)
                           ig-server?)]
  [ig-server-heartbeat! (-> ig-server? exact-nonnegative-integer?)]
  ;; validate + upsert one resource by its id (the loader's path: ids and references preserved)
  [ig-server-put!   (-> ig-server? hash? (or/c 'ok any/c))]
  ;; what the generated server, without a build's rules, says of a write: its errors as
  ;; "path: message" (store/build.rkt asks it of a rule's tests)
  [ig-server-write-errors (->* (ig-server? hash?) (#:data (or/c #f data-source?)) (listof string?))]
  ;; every example in the IG package, through ig-server-put!
  [load-ig-examples! (-> ig-server? (values exact-nonnegative-integer? (listof (cons/c string? string?))))]))

;; app : the capability app (serve with http/server) ; gaps : (listof gap)
;; held : Held   the system profiles every write of a type is held to
(struct ig-server (plan app gaps catalog sd-packages store validate? tgz held subs))

;; ig-server-heartbeat! : IgServer -> natural   the heartbeats due to its topic-based
;; subscriptions, sent (0 for a server with no topics); whoever owns a clock calls it
(define (ig-server-heartbeat! srv)
  (if (ig-server-subs srv) (subscriptions-heartbeat! (ig-server-subs srv)) 0))

;; the interactions the repository implements (ig-repository)
(define supported-interactions '("read" "vread" "create" "update" "delete" "search-type"
                                 "history-instance" "history-type" "patch"))

;; ---- the app ------------------------------------------------------------------------------------

;; validation-outcome : jsexpr (listof issue) [Held] -> OperationOutcome node (first issue: processing)
(define (validation-outcome js issues [held held-to-nothing])
  (define claimed
    (remove-duplicates
     (append (let ([m (hash-ref js 'meta #f)]) (if (hash? m) (hash-ref m 'profile '()) '()))
             (for/list ([sd (in-list (held (hash-ref js 'resourceType "")))] #:when (hash-ref sd 'url #f)) (hash-ref sd 'url)))))
  (ok-or-raise
   (from-json
    (hasheq 'resourceType "OperationOutcome"
            'issue (cons (hasheq 'severity "error" 'code "processing"
                                 'diagnostics (format "~a does not conform to ~a"
                                                      (hash-ref js 'resourceType "resource")
                                                      (if (null? claimed) "its base type" (string-join claimed ", "))))
                         (for/list ([i (in-list issues)])
                           (hasheq 'severity (issue-severity i) 'code (issue-code i)
                                   'diagnostics (issue-msg i)
                                   'expression (list (or (issue-path i) ""))))))
    #:lenient? #t)))

;; A Held is (string -> (listof StructureDefinition-jsexpr)): the system profiles of a resource type,
;; those every resource of the type is held to whatever it claims
(define (held-to-nothing type) '())

;; write-errors : jsexpr validate? sd-packages [Held] -> (listof issue)   error-severity issues only
(define (write-errors js validate? sd-packages [held held-to-nothing] #:data [data #f] #:rules [rules #f])
  (append
   (if validate?
       (parameterize ([current-sd-packages sd-packages]
                      ;; what the server holds is where a written resource's canonicals are read: a
                      ;; QuestionnaireResponse is held to the form it answers when the server has it
                      [current-data-source (or data (current-data-source))])
         (append
          (filter (lambda (i) (member (issue-severity i) '("error" "fatal")))
                  (validate-issues js #:profiles (held (hash-ref js 'resourceType ""))))
          (if data (constraint-errors js data) '())))
       '())
   (parameterize ([current-sd-packages sd-packages]) (rule-errors js data rules))))

;; A Rules is (resource previous DataSource -> (listof string)): the server's own business rules
;; (a build's: store/build.rkt), each refusal as the words it is refused with; `previous`
;; is the version the server holds, #f on a create.
;; rule-errors : jsexpr DataSource|#f Rules|#f -> (listof issue)
(define (rule-errors js data rules)
  (cond
    [(and rules data)
     (define type (hash-ref js 'resourceType ""))
     (define id (hash-ref js 'id #f))
     (define previous (and (string? id) ((data-source-read data) type id)))
     (for/list ([m (in-list (rules js previous data))])
       (issue "error" "business-rule" type m))]
    [else '()]))

;; constraint-errors : jsexpr DataSource -> (listof issue)   the target constraints (FHIR's
;; `targetConstraint`, fhir/reasoning/constraints) of the definitions the resource says it
;; instantiates and the server holds, that do not hold and are errors — asked of the server's
;; data as it would stand with the resource written. A definition is looked for among the types
;; the extension's own definition says it may stand on.
(define constraint-holders
  (remove-duplicates
   (for/list ([c (in-list (extension-definition-contexts ext:targetConstraint))] #:unless (regexp-match? #rx"[.]" c)) c)))
(define (constraint-errors js data)
  (define (resolve canonical)
    (define url (canonical-url canonical))
    (define version (canonical-version canonical))
    (for*/first ([type (in-list constraint-holders)]
                 [r (in-list (with-handlers ([exn:fail? (lambda (_) '())]) ((data-source-all data) type)))]
                 #:when (and (equal? (hash-ref r 'url #f) url)
                             (or (not version) (equal? (hash-ref r 'version #f) version))))
      r))
  (if (null? (instantiated js))
      '()
      (for/list ([f (in-list (constraint-findings js resolve data))]
                 #:when (refusing? (list f)))
        (issue "error" "invariant" (hash-ref js 'resourceType "")
               (format "~a (~a, a constraint of ~a)" (finding-human f) (finding-key f) (finding-definition f))))))

;; statement-of : IgPlan string -> jsexpr   the server statement's rest.resource entry of a type
(define (statement-of plan type)
  (or (findf (lambda (r) (equal? (hash-ref r 'type #f) type))
             (hash-ref (or (server-rest (ig-plan-ig-cs plan)) (hasheq)) 'resource '()))
      (hasheq)))

;; system-profiles : IgPlan sd-packages -> (values Held (listof string))
;; each type's `rest.resource.profile`, resolved once in the server's packages; and a line for
;; each one nothing defines (said when the server starts: a profile that is not found holds nothing)
(define (system-profiles plan sd-packages)
  (define-values (table missing)
    (parameterize ([current-sd-packages sd-packages])
      (for/fold ([table (hash)] [missing '()]) ([r (in-list (ig-plan-resources plan))])
        (define type (ig-resource-type r))
        (define url (let ([p (hash-ref (statement-of plan type) 'profile #f)]) (and (string? p) (car (string-split p "|")))))
        (define sd (and url (resolve-sd-raw url)))
        (cond [(not url) (values table missing)]
              [sd (values (hash-set table type (list sd)) missing)]
              [else (values table
                            (cons (format "~a: the system profile ~a is not defined by the guide or its dependencies: writes are held to the base type only" type url)
                                  missing))]))))
  (values (lambda (type) (hash-ref table type '())) (reverse missing)))

;; enforces-references? : IgPlan string -> boolean   the type's referencePolicy holds `enforced`
(define (enforces-references? plan type)
  (let ([p (hash-ref (statement-of plan type) 'referencePolicy '())]) (and (list? p) (member "enforced" p) #t)))

;; literal-references : jsexpr -> (listof (cons string string))   the relative literal references
;; (`Type/id`, a version dropped) anywhere in a resource; a contained (`#x`), absolute or urn: one
;; is not among them
(define (literal-references js)
  (remove-duplicates
   (let walk ([v js])
     (cond [(hash? v)
            (append (let* ([r (hash-ref v 'reference #f)]
                           [m (and (string? r) (regexp-match #px"^([A-Z][A-Za-z]+)/([A-Za-z0-9.-]{1,64})(?:/_history/[^/]+)?$" r))])
                      (if m (list (cons (cadr m) (caddr m))) '()))
                    (append-map walk (hash-values v)))]
           [(list? v) (append-map walk v)]
           [else '()]))))

;; unheld-references : jsexpr (string string -> boolean) -> (listof string)   the references to a
;; resource `holds?` says is not there (it answers #t for a type it does not decide)
(define (unheld-references js holds?)
  (for/list ([r (in-list (literal-references js))] #:unless (holds? (car r) (cdr r))) (format "~a/~a" (car r) (cdr r))))

;; reference-outcome : jsexpr (listof string) -> OperationOutcome node
(define (reference-outcome js missing)
  (ok-or-raise
   (from-json
    (hasheq 'resourceType "OperationOutcome"
            'issue (list (hasheq 'severity "error" 'code "processing"
                                 'diagnostics (format "~a refers to ~a, which this server does not hold (referencePolicy: enforced): nothing was written; create ~a first"
                                                      (hash-ref js 'resourceType "resource") (string-join missing ", ")
                                                      (if (= 1 (length missing)) "it" "them")))))
    #:lenient? #t)))

;; validated-bundle : Bundle validate? packages (Bundle -> response-Bundle) -> response-Bundle
;; A Bundle's writes are held to what a single write is held to (base type and claimed profiles):
;; POST / was the one way to store a resource the server would refuse at POST /Patient. A
;; transaction with an invalid entry is refused whole (a raise: nothing is written); a batch
;; answers each invalid entry with its problems and processes the others.
(define (validated-bundle bundle validate? sd-packages held process #:data [data #f] #:rules [rules #f])
  (define entries (let ([es (hash-ref bundle 'entry '())]) (if (list? es) es '())))
  ;; problems : entry -> (listof string)   the errors of the resource an entry writes
  (define (problems e)
    (define r (and (hash? e) (hash-ref e 'resource #f)))
    (define method (let ([q (hash-ref e 'request #f)]) (and (hash? q) (hash-ref q 'method #f))))
    (if (and (hash? r) (member method '("POST" "PUT" #f)))
        (for/list ([i (in-list (write-errors (strip-jnum r) validate? sd-packages held #:data data #:rules rules))])
          (format "~a~a" (if (issue-path i) (format "~a: " (issue-path i)) "") (issue-msg i)))
        '()))
  (define found (map problems entries))
  (define (described i e ps)
    (format "Bundle.entry[~a] (~a): ~a" i
            (let ([r (hash-ref e 'resource #f)]) (if (hash? r) (hash-ref r 'resourceType "resource") "resource"))
            (string-join ps "; ")))
  (cond
    [(andmap null? found) (process bundle)]
    [(equal? (hash-ref bundle 'type #f) "transaction")
     (error (format "the transaction was refused, and nothing was written: ~a"
                    (string-join (for/list ([e (in-list entries)] [ps (in-list found)] [i (in-naturals)] #:when (pair? ps))
                                   (described i e ps))
                                 " | ")))]
    [else
     ;; batch: the valid entries are processed, the invalid ones answered in place
     (define response (process (hash-set bundle 'entry (for/list ([e (in-list entries)] [ps (in-list found)] #:when (null? ps)) e))))
     (define answered (hash-ref response 'entry '()))
     (hash-set response 'entry
               (let loop ([es entries] [fs found] [i 0] [rest answered])
                 (cond [(null? es) '()]
                       [(pair? (car fs))
                        (cons (hasheq 'response
                                      (hasheq 'status "422 Unprocessable Entity"
                                              'outcome (hasheq 'resourceType "OperationOutcome"
                                                               'issue (list (hasheq 'severity "error" 'code "processing"
                                                                                    'diagnostics (described i (car es) (car fs)))))))
                              (loop (cdr es) (cdr fs) (add1 i) rest))]
                       [else (cons (if (pair? rest) (car rest) (hasheq)) (loop (cdr es) (cdr fs) (add1 i) (if (pair? rest) (cdr rest) '())))])))]))

;; a repository restricted to the IG's interactions, validating writes when asked
(define (ig-repository store type catalog allowed validate? sd-packages [held held-to-nothing] [holds? #f] [record #f]
                       #:data [data #f] #:rules [rules #f])
  (define base (store-repository store type catalog record))
  (define (allowed? code) (member code allowed))
  (define (checked write)
    (lambda args
      (define node (last args))
      (define js (write-json-of node))                  ; as sent: the lenient node has dropped what it did not know
      (define errors (write-errors js validate? sd-packages held #:data data #:rules rules))
      (define missing (if (and holds? (null? errors)) (unheld-references js holds?) '()))
      (cond [(pair? errors) (validation-outcome js errors held)]
            [(pair? missing) (reference-outcome js missing)]
            [else (apply write args)])))
  (make-repository
   #:read   (and (allowed? "read") (repository-read base))
   #:vread  (and (allowed? "vread") (repository-vread base))
   #:create (and (allowed? "create") (checked (repository-create base)))
   #:update (and (allowed? "update") (checked (repository-update base)))
   #:delete (and (allowed? "delete") (repository-delete base))
   ;; PATCH applies over read + the validated update, independently of the read/update interactions
   #:patch (and (allowed? "patch") (cons (repository-read base) (checked (repository-update base))))
   #:search (and (allowed? "search-type") (repository-search base))
   ;; one closure serves both levels; each level answers only when the IG declares it
   #:history (and (or (allowed? "history-instance") (allowed? "history-type"))
                  (let ([h (repository-history base)])
                    (lambda (id params)
                      (and (allowed? (if id "history-instance" "history-type"))   ; #f = not supported
                           (h id params)))))))

(define (make-ig-server store tgz #:validate? [validate? #t] #:url [url #f] #:capability [cs-choice #f]
                        #:offset [offset 0] #:topics [topics '()] #:send-notification [send #f]
                        #:operations [extra-operations '()] #:rules [rules #f] #:bulk-export? [bulk? #f])
  (load-operation-modules!)
  (when (pair? extra-operations) (load-asked-operation-modules! tgz))
  ;; a server with topics is one that also meets the backport guide's own requirement statement
  ;; (generated from its package): what that asks of Subscription is served, or is a gap
  (define plan (plan-ig-server tgz cs-choice #:held-operations held-operations
                               #:imports (append (if (pair? topics) (list capability:backport-subscription-server-r4) '())
                                                 ;; Bulk Data's `$export`: the guide's own requirement statement
                                                 (if bulk? (list capability:bulk-data) '())
                                                 (if (pair? extra-operations) (list (operations-statement extra-operations)) '()))))
  (dynamic-require (ig-plan-tower plan) #f)                       ; register the IG's FHIR version
  (define core (ig-plan-core-tgz plan))
  ;; the IG's own dependencies (US Core under mCODE, …), found in fhir-spec: their profiles resolve
  ;; Parents and claimed profiles during validation, their SearchParameters join the catalog
  (define deps (dependency-packages tgz))
  (define catalog
    (let ([packaged (for/fold ([c (search-params-from-package core)]) ([p (in-list (append deps (list tgz)))])
                      (merge-search-params c (search-params-from-package p)))])
      ;; with topics, the search parameters the backport guide defines on Subscription
      (if (pair? topics)
          (merge-search-params packaged (search-params-from-resources backport:search-parameters))
          packaged)))
  (define served
    (filter (lambda (r) (type-registered? (string->symbol (ig-resource-type r)))) (ig-plan-resources plan)))
  ;; the IG's OperationDefinitions, then the core package's (ValueSet-expand lives in core)
  ;; and, for an operation the statement names that neither package defines (a guide that names
  ;; another guide's operation; a guide read from what it holds), the registered operation's own
  (define ods (let* ([core-ods (package-operation-definitions (ig-plan-core-tgz plan))]
                     [packaged (for/fold ([h core-ods]) ([(k v) (in-hash (package-operation-definitions tgz))]) (hash-set h k v))])
                (for/fold ([h packaged]) ([u (in-list (named-operations (ig-plan-ig-cs plan)))]
                                          #:unless (hash-has-key? h u))
                  (define op (registered-operation u))
                  (if op (hash-set h u (operation-definition op)) h))))
  (define sd-packages (append (list tgz) deps (list core)))
  ;; what this server executes, held against the IG's statement: the gaps and the instance statement
  (define ex (executes (lambda (code) (and (member code supported-interactions) #t))
                       (lambda (type name) (executable? catalog type name))
                       include-supported?
                       ;; with topics, the two operations of the backport guide served over
                       ;; this server's own subscriptions (below), by their generated definitions
                       (lambda (u) (or (implemented-url? u)
                                       (logic-defined? (hash-ref ods u #f))
                                       (and (pair? topics)
                                            (member u (map (lambda (d) (hash-ref d 'url)) (list status-definition events-definition)))
                                            #t)
                                       ;; with Bulk Data, its three `$export`s (http/bulk-export)
                                       (and bulk? (member u (map (lambda (d) (hash-ref d 'url)) bulk-export-definitions)) #t)))))
  (define gaps (plan-gaps plan served ex))
  ;; the topics are advertised as the guide says an R4 server advertises them: its extension on
  ;; the statement's Subscription entry, a canonical each
  (define (advertising statement)
    (define (with-topics res)
      (if (equal? (hash-ref res 'type #f) "Subscription")
          (hash-set res 'extension
                    (append (let ([es (hash-ref res 'extension '())]) (if (list? es) es '()))
                            (for/list ([t (in-list topics)])
                              (extension-json ext:capabilitystatement-subscriptiontopic-canonical (hash-ref t 'url)))))
          res))
    (hash-set statement 'rest
              (for/list ([rest (in-list (hash-ref statement 'rest '()))])
                (hash-set rest 'resource (map with-topics (hash-ref rest 'resource '()))))))
  (define capability
    (ok-or-raise (from-json (let ([statement (instance-capability plan served ex url)])
                              (if (pair? topics) (advertising statement) statement))
                            #:lenient? #t)))
  (define data (store->data-source store #:search-params catalog))
  ;; what the statement holds every resource of a type to: its system profile, its references
  (define-values (held unresolved) (system-profiles plan sd-packages))
  (for ([line (in-list unresolved)]) (eprintf "fhir-server: warning: ~a\n" line))
  (define served-types (map ig-resource-type served))
  (define (holds? type id) (or (not (member type served-types)) (and (fhir-read store type id) #t)))
  (define served-ops                       ; (url . operation) for the IG's ODs with an implementation
    (for*/list ([(u od) (in-hash ods)] [op (in-value (implementation-of u ods))] #:when op) (cons u op)))
  ;; with topics, the store notifies (store/subscriptions): a write is an event of the topic-based
  ;; Subscriptions it meets, and the backport guide's `$status` and `$events` are served
  (define subs
    (and (pair? topics)
         (if send
             (make-subscriptions store #:topics topics #:base (or url "http://localhost") #:catalog catalog #:send send)
             (make-subscriptions store #:topics topics #:base (or url "http://localhost") #:catalog catalog))))
  (define written (and subs (lambda (action type id) (subscriptions-written! subs type id action))))
  (define subscription-ops (if subs (subscription-operations subs) '()))
  (define app
    (build-app #:capability capability
               #:operation-definitions
               (append
                (for/list ([u+op (in-list served-ops)])
                  (ok-or-raise (from-json (strip-jnum (hash-ref ods (car u+op))) #:lenient? #t)))
                (for/list ([op (in-list subscription-ops)])
                  (ok-or-raise (from-json (strip-jnum (operation-definition op)) #:lenient? #t))))
               #:repositories
               (for/list ([r (in-list served)])
                 (define allowed (filter (lambda (c) (member c supported-interactions)) (map car (ig-resource-interactions r))))
                 (cons (string->symbol (ig-resource-type r))
                       (ig-repository store (string->symbol (ig-resource-type r)) catalog allowed validate? sd-packages
                                      held (and (enforces-references? plan (ig-resource-type r)) holds?) written
                                      #:data data #:rules rules)))
               #:operations
               ;; every implemented operation at the levels and on the types its definition declares;
               ;; it reads instance subjects from the store and runs with the store as data source
               (append*
                (for/list ([op (in-list (append (map cdr served-ops) subscription-ops))])
                  (operation->entries
                   op
                   #:read (lambda (type id) (fhir-read store type id))
                   #:around (lambda (thunk)
                              (parameterize ([current-data-source data] [current-sd-packages sd-packages]
                                             [current-measure-offset offset])
                                (thunk))))))
               #:transaction (lambda (bundle-js)
                               (validated-bundle bundle-js validate? sd-packages held
                                                 (lambda (b)
                                                   (define response (process-bundle! store b #:search-params catalog
                                                                                     #:tower (ig-plan-tower plan)))
                                                   (when (and subs (hash? response)) (bundle-written! subs b response))
                                                   response)
                                                 #:data data #:rules rules))
               ;; CDS Hooks over the plans the store holds (http/cds-hooks): /cds-services
               #:metadata (let ([m (hash 'cds-services (cds-services-handler data sd-packages))])
                            ;; Bulk Data's `$export` over the store (http/bulk-export): /$export, its
                            ;; status and its files
                            (if bulk?
                                (hash-set m 'bulk-export (bulk-export-handler store catalog (patient-compartment core)))
                                m))))
  (ig-server plan app gaps catalog sd-packages store validate? tgz held subs))

;; ig-server-write-errors : IgServer jsexpr [DataSource] -> (listof string)   validated as a write is
;; (base type, claimed and system profiles, target constraints over `data`), whatever the server's
;; own validate? flag
(define (ig-server-write-errors srv js #:data [data #f])
  (for/list ([i (in-list (write-errors (strip-jnum js) #t (ig-server-sd-packages srv) (ig-server-held srv) #:data data))])
    (if (issue-path i) (format "~a: ~a" (issue-path i) (issue-msg i)) (issue-msg i))))

(define (ig-server-put! srv js0)
  (define js (strip-jnum js0))
  (define errors (write-errors js (ig-server-validate? srv) (ig-server-sd-packages srv) (ig-server-held srv)))
  (cond [(pair? errors) (validation-outcome js errors (ig-server-held srv))]
        [else (fhir-update! (ig-server-store srv) js #:search-params (ig-server-catalog srv)) 'ok]))

;; ---- IG operations ---------------------------------------------------------------------------
;; operation-modules : the modules that register the operations this family implements, by name.
;; A server generated from a guide serves those its statement names; the packages that hold them
;; may not be installed (the mapping language's is no dependency of this package).
(define operation-modules
  '(fhir/sd/operations fhir/conformance/operations fhir/terminology/operations
    cql/measure cql/operations fhir/questionnaire/operations fhir/reasoning/operations fml/operations))

;; asked-operation-modules : the modules of operations a server serves only when asked
;; (`#:operations`): SQL on FHIR's carries a model of its own (ViewDefinition, built over R6), so it
;; is loaded after the guide's FHIR version is registered and pinned, as sql-on-fhir's command line
;; loads it, and never by a server that does not serve it
(define asked-operation-modules '(sql-on-fhir/operations))

;; load-asked-operation-modules! : path -> void   the guide's types registered and pinned, then the
;; modules above (each one that is installed)
(define (load-asked-operation-modules! tgz)
  (define m (package-manifest tgz))
  (define vs (and m (hash-ref m 'fhirVersions #f)))
  (define r (and (pair? vs) (release-of (car vs))))
  (parameterize ([current-namespace (variable-reference->empty-namespace (#%variable-reference))])
    (when r
      (dynamic-require (release-types r) #f)
      (pin-registered-types!))
    (for ([mod (in-list asked-operation-modules)])
      (with-handlers ([exn:fail:filesystem? void]) (dynamic-require mod #f)))))

;; load-operation-modules! : -> void   each loaded once, in this module's own namespace (asked
;; from another, a second instance would register with a second table)
(define operation-modules-loaded? #f)
(define (load-operation-modules!)
  (unless operation-modules-loaded?
    (set! operation-modules-loaded? #t)
    (parameterize ([current-namespace (variable-reference->empty-namespace (#%variable-reference))])
      (for ([m (in-list operation-modules)])
        (with-handlers ([exn:fail? void]) (dynamic-require m #f))))))

;; operations-statement : (listof string) -> CapabilityStatement   a server statement that names
;; each operation given (a code, `Type/$code`, or a canonical) where its OperationDefinition says it
;; is applied: at the system level, or on each type it names at the type or instance level. Imported
;; into the guide's own (`make-ig-server #:operations`), so the server serves it, /metadata says so
;; and the gap report holds the server to it. One nothing has registered is a user error.
(define (operations-statement refs)
  (define ods
    (for/list ([r (in-list refs)])
      (define op (with-handlers ([exn:fail? (lambda (_) #f)]) (operation r)))
      (unless (and op (operation-url op))
        (raise-user-error 'serve-ig "no operation ~a is implemented here (the operations: ~a)" r
                          (string-join (sort (remove-duplicates
                                              (for/list ([o (in-list (registered-operations))])
                                                (format "$~a" (hash-ref (operation-definition o) 'code))))
                                             string<?)
                                       ", ")))
      (operation-definition op)))
  (define (entry od) (hasheq 'name (hash-ref od 'code) 'definition (hash-ref od 'url)))
  (define types
    (remove-duplicates
     (for*/list ([od (in-list ods)] #:when (or (eq? (hash-ref od 'type #f) #t) (eq? (hash-ref od 'instance #f) #t))
                 [t (in-list (let ([v (hash-ref od 'resource '())]) (if (list? v) v '())))])
       t)))
  (hasheq 'resourceType "CapabilityStatement"
          'rest (list (hasheq 'mode "server"
                              'operation (for/list ([od (in-list ods)] #:when (eq? (hash-ref od 'system #f) #t)) (entry od))
                              'resource (for/list ([t (in-list types)])
                                          (hasheq 'type t
                                                  'operation (for/list ([od (in-list ods)]
                                                                        #:when (and (or (eq? (hash-ref od 'type #f) #t) (eq? (hash-ref od 'instance #f) #t))
                                                                                    (member t (hash-ref od 'resource '()))))
                                                               (entry od))))))))

;; registered-operation : canonical -> operation | #f
(define (registered-operation url)
  (findf (lambda (o) (equal? (operation-url o) url)) (registered-operations)))

;; named-operations : CapabilityStatement -> (listof canonical)   every operation its server names
(define (named-operations cs)
  (define rest (or (server-rest cs) (hasheq)))
  (define (urls holder)
    (for/list ([o (in-list (let ([v (hash-ref holder 'operation '())]) (if (list? v) v '())))]
               #:when (string? (hash-ref o 'definition #f)))
      (car (string-split (hash-ref o 'definition) "|"))))
  (remove-duplicates
   (append (urls rest)
           (append-map urls (let ([v (hash-ref rest 'resource '())]) (if (list? v) v '()))))))

;; held-operations : type -> (listof (cons name canonical))
;; for a guide read from what it holds: the registered operations of a type, one a code — where
;; two definitions share a code (FHIR's `$apply` and a guide's), the one `Type/$code` means
(define (held-operations type)
  (define codes
    (remove-duplicates
     (for/list ([o (in-list (registered-operations))]
                #:when (member type (let ([v (hash-ref (operation-definition o) 'resource '())]) (if (list? v) v '()))))
       (hash-ref (operation-definition o) 'code))))
  (for*/list ([code (in-list (sort codes string<?))]
              [o (in-value (with-handlers ([exn:fail? (lambda (_) #f)]) (operation (format "~a/$~a" type code))))]
              #:when (and o (operation-url o)))
    (cons code (operation-url o))))

;; implemented-url? : canonical -> Boolean   is there an implementation to serve under this url?
(define (implemented-url? url)
  (or (and (member url (map operation-url (registered-operations))) #t)
      (and (member url docref-urls) #t)))

;; implementation-of : canonical ods -> operation|#f   the registered implementation; US Core's
;; $docref is built here from the IG's own OperationDefinition (it needs the store's search)
(define (implementation-of url ods)
  (cond [(member url (map operation-url (registered-operations))) (operation url)]
        ;; an operation the guide defines and says the Library of (FHIR's `cqf-library`): made
        ;; from the definition and the Library's logic, with no handler (fhir/reasoning/defined-operation)
        [(logic-defined? (hash-ref ods url #f)) (defined-operation (hash-ref ods url))]
        [(member url docref-urls) (docref-operation (hash-ref ods url))]
        [else #f]))

;; US Core $docref (https://hl7.org/fhir/us/core/OperationDefinition-docref.html): the patient's
;; DocumentReferences, start/end bounding DocumentReference.context.period, `type` matching; with
;; neither start nor end, "the most recent or current document is in scope" (the definition's words
;; for both): of each document type, the document of the latest care date (`most-recent`). Only
;; EXISTING documents are returned: on-demand generation and the profile filter are not supported
;; (on-demand=true is answered from storage, which the operation permits when nothing is generated).
;; IPA defines the same operation (same parameters) under its own canonical
(define docref-url "http://hl7.org/fhir/us/core/OperationDefinition/docref")
(define docref-urls (list docref-url "http://hl7.org/fhir/uv/ipa/OperationDefinition/docref"))
(define (docref-operation od)
  (make-operation
   (strip-jnum od)
   (lambda (in _)
     (define search (or (data-source-search (current-data-source))
                        (operation-error "not-supported" "$docref needs a searchable data source")))
     (define types
       (for/list ([c (in-list (hash-ref in "type" '()))] #:when (hash? c)
                  [cd (in-list (let ([cs (hash-ref c 'coding #f)]) (if (list? cs) cs (list c))))])
         (string-append (hash-ref cd 'system "") "|" (hash-ref cd 'code ""))))
     (define q (append (list (cons "patient" (input in "patient")))
                       (let ([s (input in "start")]) (if s (list (cons "period" (string-append "ge" s))) '()))
                       (let ([e (input in "end")]) (if e (list (cons "period" (string-append "le" e))) '()))
                       (if (pair? types) (list (cons "type" (string-join types ","))) '())))
     (define found (search "DocumentReference" q))
     (define hits (if (or (input in "start") (input in "end")) found (most-recent found)))
     (hasheq 'resourceType "Bundle" 'type "searchset" 'total (length hits)
             'entry (for/list ([h (in-list hits)]) (hasheq 'resource h 'search (hasheq 'mode "match")))))))

;; most-recent : (listof DocumentReference) -> (listof DocumentReference)   of each document type
;; (its first coding, else its text), the one whose care date is latest, in the order found. A care
;; date is the context period's end, else its start, else `date` (the latest instant each can mean);
;; a document with none is kept only when its type has no dated document.
(define (most-recent docs)
  (define (type-key d)
    (define t (hash-ref d 'type (hasheq)))
    (define c (let ([cs (and (hash? t) (hash-ref t 'coding #f))]) (and (pair? cs) (hash? (car cs)) (car cs))))
    (if c (string-append (hash-ref c 'system "") "|" (hash-ref c 'code "")) (if (hash? t) (hash-ref t 'text "") "")))
  (define (care-date d)
    (define period (let ([ctx (hash-ref d 'context #f)]) (and (hash? ctx) (hash-ref ctx 'period #f))))
    (define text (or (and (hash? period) (or (hash-ref period 'end #f) (hash-ref period 'start #f))) (hash-ref d 'date #f)))
    (define r (and (string? text) (date-range text)))
    (if r (cdr r) ""))
  (define best
    (for/fold ([best (hash)]) ([d (in-list docs)])
      (define k (type-key d))
      (define b (hash-ref best k #f))
      (if (or (not b) (string>? (care-date d) (care-date b))) (hash-set best k d) best)))
  (filter (lambda (d) (eq? (hash-ref best (type-key d) #f) d)) docs))

;; OperationDefinitions of a package (url -> jsexpr), reading only OperationDefinition-*.json
(define (package-operation-definitions tgz)
  (define-values (_m ods _e) (read-package tgz #:select (lambda (f) (string-prefix? f "OperationDefinition-"))))
  (for/hash ([od (in-list ods)] #:when (hash-ref (cdr od) 'url #f)) (values (hash-ref (cdr od) 'url) (cdr od))))

;; include-supported? : String -> Boolean
;; Source:param[:Target] and Source:* includes are implemented (fhir-includes); :iterate is not
(define (include-supported? v) (and (regexp-match? #px"^[A-Z][A-Za-z]+:([A-Za-z0-9_-]+(:[A-Z][A-Za-z]+)?|[*])$" v) #t))

;; executable? : catalog type name -> Boolean   a parameter the store indexes (or a built-in one)
(define (executable? catalog type name)
  (or (and (member name '("_id" "_lastUpdated")) #t)
      (for/or ([sp (in-list (hash-ref catalog (string->symbol type) '()))])
        (and (equal? (search-param-name sp) name) (indexed-kind? (search-param-kind sp))))
      #f))

;; load-ig-examples! : ig-server -> (values loaded rejected)   rejected : (listof (cons file reason))
(define (load-ig-examples! srv)
  (define-values (_m resources examples0) (read-package (ig-server-tgz srv)))
  ;; plus the IG's own ValueSets and CodeSystems, so they are readable and expandable by id; and,
  ;; for a guide served from what it holds, every resource it holds: its Libraries, plans,
  ;; measures, forms and maps are what its operations are applied to
  (define held? (ig-plan-derived? (ig-server-plan srv)))
  (define examples (append (filter (lambda (r) (or held? (member (hash-ref (cdr r) 'resourceType #f) '("ValueSet" "CodeSystem"))))
                                   resources)
                           examples0))
  (define admitted (for/list ([ex (in-list examples)] #:when (loadable? (cdr ex))) (cons (car ex) (strip-jnum (cdr ex)))))
  ;; validation is the cost, and each example's is independent: every core validates a share
  ;; (fhir/parallel; the workers load this server's tower), then the writes go in, in order
  (define errors
    (if (ig-server-validate? srv)
        (parallel-map '(fhir/conformance/validate write-errors/rows)
                      (for/list ([ex (in-list admitted)])
                        (list (jsexpr->string (cdr ex)) (map path-string (ig-server-sd-packages srv))))
                      #:setup (ig-plan-tower (ig-server-plan srv)))
        (map (lambda (_) '()) admitted)))
  ;; A guide served from what it holds keeps its own definitions AS PUBLISHED: they are what its
  ;; operations are applied to, and a published guide's are not all valid by its own profiles
  ;; (WHO's 41 Measures lack an improvement notation their profile requires; HL7's validator
  ;; refuses them too). Such a definition is stored and listed, its reason beginning
  ;; `stored as published: `; an example that is no definition is refused, as ever.
  (define definitions (and held? (for/hasheq ([r (in-list resources)]) (values (cdr r) #t))))
  (define (put! js) (fhir-update! (ig-server-store srv) js #:search-params (ig-server-catalog srv)))
  (define originals (for/hasheq ([ex (in-list examples)] #:when (loadable? (cdr ex))) (values (car ex) (cdr ex))))
  (for/fold ([n 0] [rejected '()] #:result (values n (reverse rejected)))
            ([ex (in-list admitted)] [rows (in-list errors)])
    (define reason (string-join (for/list ([r (in-list rows)]) (format "~a ~a" (or (caddr r) "") (cadddr r))) "; "))
    (cond
      [(null? rows) (put! (cdr ex)) (values (add1 n) rejected)]
      [(and definitions (hash-ref definitions (hash-ref originals (car ex) #f) #f))
       (put! (cdr ex))
       (values (add1 n) (cons (cons (car ex) (string-append "stored as published: " reason)) rejected))]
      [else (values n (cons (cons (car ex) reason) rejected))])))

;; loadable? : jsexpr -> Boolean   a resource of a type this tower has, with an id to store it under
(define (loadable? js)
  (define t (hash-ref js 'resourceType #f))
  (and (string? t) (type-registered? (string->symbol t)) (string? (hash-ref js 'id #f))))

;; path-string : path-string -> String
(define (path-string p) (if (path? p) (path->string p) p))
