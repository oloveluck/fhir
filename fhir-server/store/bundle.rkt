#lang racket/base

;;; bundle.rkt — FHIR transaction/batch Bundle processing over the store
;;; (https://build.fhir.org/http.html#transaction).
;;;
;;; A ProcessableBundle is a jsexpr Bundle of type:
;;;   "transaction" — entries apply ATOMICALLY (one store transaction; any failure rolls back all)
;;;                   in the spec's order: DELETEs, then POSTs, then PUTs. Entry fullUrls of the
;;;                   form urn:uuid:… are assigned server ids up front and every reference to them
;;;                   (in every entry) is REWRITTEN to Type/id before anything is applied — the
;;;                   spec's internal-reference resolution.
;;;   "batch"       — entries apply independently, in order; a failing entry yields an error
;;;                   response entry, the rest proceed.
;;;   "collection"  — accepted by `load-bundle!` ONLY (a prepopulation convenience: every entry
;;;                   resource is created as a batch of POSTs); the HTTP endpoint takes
;;;                   transaction|batch, per spec.
;;;
;;; An entry's conditions are kept (http.html#trules, #ccreate, #concurrency): `ifNoneExist` on a POST
;;; creates only when its search finds nothing (one found: that resource is the entry's identity, for
;;; its response and for every reference to its fullUrl, and nothing is written; several: the entry
;;; fails), and `ifMatch` on a PUT or DELETE writes only over the version it names.
;;;
;;; The response mirrors the request: type "transaction-response"/"batch-response", one entry per
;;; request entry (in request order) with response.status ("200 OK"/"201 Created"/"404 …"), the
;;; created/updated resource's location, and — on batch errors — an OperationOutcome.

(require (only-in fhir/core/r4/codes code:http-verb code:bundle-type code:issue-severity code:issue-type)   ; FHIR's own codes, generated from the core package
         racket/contract racket/list racket/string racket/match
         json
         (only-in net/uri-codec form-urlencoded->alist current-alist-separator-mode)
         (only-in "../http/conditional.rkt" resource-version match-failure)
         (only-in fhir/parallel parallel-map)
         (only-in fhir/model/introspect full-field-specs)
         (only-in fhir/model/schema field-spec? field-spec-name field-spec-ftype ftype-prim? ftype-prim-code
                  ftype-type? ftype-type-name ftype-resource?)
         "fhir-sqlite.rkt" "fhir-engine.rkt")

(provide
 (contract-out
  ;; process a transaction|batch Bundle -> the response Bundle (raises on a malformed Bundle;
  ;; a transaction whose any entry fails raises AFTER rolling everything back)
  ;; #:tower names the type tower the store runs on (fhir/r4/schemas …): with it, a bulk load's
  ;; index rows are extracted on every core (index-ahead) before the writes
  [process-bundle! (->* (fhir-store? jsexpr?) (#:search-params hash? #:tower (or/c module-path? #f)) jsexpr?)]
  ;; prepopulation: transaction|batch|collection -> (values created-count response-bundle)
  [load-bundle!    (->* (fhir-store? jsexpr?) (#:search-params hash? #:tower (or/c module-path? #f)) (values exact-nonnegative-integer? jsexpr?))]))

;; ---- entry model -------------------------------------------------------------
;; An Entry is (entry index full-url method url resource if-none-exist if-match) — one
;; Bundle.entry, in request order; its two conditions are the request's text, or #f.
(struct entry (index full-url method url resource if-none-exist if-match) #:transparent)

(define (bundle-entries bundle)
  (for/list ([e (in-list (hash-ref bundle 'entry '()))] [i (in-naturals)])
    (define req (hash-ref e 'request (hasheq)))
    (entry i
           (hash-ref e 'fullUrl #f)
           (and (hash? req) (hash-ref req 'method #f))
           (and (hash? req) (hash-ref req 'url #f))
           (hash-ref e 'resource #f)
           (and (hash? req) (hash-ref req 'ifNoneExist #f))
           (and (hash? req) (hash-ref req 'ifMatch #f)))))

;; ---- conditions --------------------------------------------------------------
;; A Settled is what an entry's `ifNoneExist` comes to, one of:
;;   #f                     no condition, or nothing found: the create is made
;;   (found ref version)    the resource that is there already: Type/id and its version
;;   (same-as index)        an earlier entry of this Bundle makes the create this one asks for
;;   (refused status text)  the condition cannot be decided, or several resources meet it
(struct found (ref version) #:transparent)
(struct same-as (index) #:transparent)
(struct refused (status text) #:transparent)
(struct exn:fail:entry exn:fail (status))      ; an entry's failure that has a status of its own

(define (refuse! status text) (raise (exn:fail:entry text (current-continuation-marks) status)))

;; criteria : Entry -> (cons type query) | #f   the search of `ifNoneExist`, written with or without
;; a leading `?` or `Type?`
(define (criteria e)
  (match e
    [(entry _ _ (code:http-verb "POST") _ (? hash? res) (? string? text) _)
     (cons (hash-ref res 'resourceType "") (last (string-split (string-append " " (string-trim text)) "?" #:trim? #f)))]
    [_ #f]))

;; settle : fhir-store catalog Entry -> Settled   the entry's condition asked of the store. The
;; search is held strictly: a parameter that cannot be applied would match what nobody asked for.
(define (settle store sps e)
  (match (criteria e)
    [#f #f]
    [(cons type query)
     (define asked
       (parameterize ([current-alist-separator-mode 'amp])
         (for/list ([p (in-list (form-urlencoded->alist (string-trim query)))])
           (cons (symbol->string (car p)) (or (cdr p) "")))))
     (define wanted (filter (lambda (p) (not (member (car p) '("_count" "_offset" "_sort" "_summary")))) asked))
     (define (said text) (format "entry ~a (ifNoneExist: ~a): ~a" (entry-index e) (entry-if-none-exist e) text))
     (cond
       [(null? wanted) (refused "400 Bad Request" (said "no search parameter"))]
       [else
        (with-handlers ([exn:fail? (lambda (x) (refused "400 Bad Request" (said (exn-message x))))])
          (define-values (rs ignored total)
            (fhir-search/page store type (append wanted '(("_count" . "2"))) #:search-params sps))
          (cond
            [(pair? ignored)
             (refused "400 Bad Request" (said (format "this server cannot search ~a by ~a" type (string-join ignored ", "))))]
            [(> total 1)
             (refused "412 Precondition Failed" (said (format "~a ~a resources match: the criteria must find at most one" total type)))]
            [(= total 1)
             (define r (car rs))
             (found (format "~a/~a" type (hash-ref r 'id)) (hash-ref (hash-ref r 'meta (hasheq)) 'versionId "1"))]
            [else #f]))])]))

;; settle-all : fhir-store catalog (listof Entry) -> (vectorof Settled)   by entry index; two
;; entries that ask for one type by one search are one create
(define (settle-all store sps entries)
  (define settled (make-vector (length entries) #f))
  (for/fold ([makers (hash)]) ([e (in-list entries)])
    (define c (criteria e))
    (define maker (and c (hash-ref makers c #f)))
    (define s (if maker (same-as maker) (settle store sps e)))
    (vector-set! settled (entry-index e) s)
    (if (and c (not s)) (hash-set makers c (entry-index e)) makers))
  settled)

;; held-to-version! : fhir-store Entry -> void   raises when `ifMatch` names another version
(define (held-to-version! store e)
  (when (and (string? (entry-if-match e))
             (member (entry-method e) (list (code:http-verb "PUT") (code:http-verb "DELETE"))))
    (define-values (rtype id) (parse-type/id (entry-url e)))
    (define current (fhir-read store rtype id))
    (define why (match-failure (list (cons "if-match" (entry-if-match e))) (and current (resource-version current))))
    (when why (refuse! "412 Precondition Failed" (format "entry ~a (~a/~a): ~a" (entry-index e) rtype id why)))))

;; ---- urn:uuid resolution -----------------------------------------------------
;; assign a fresh id to every POST entry whose fullUrl is a urn (or that lacks a resource id) and
;; return (values entries* urn->literal-map). PUT entries keep the id in their url, and a PUT whose
;; fullUrl is a urn maps it to that url (`Type/id`): FHIR replaces a reference to an entry's
;; fullUrl with the resource's identity whatever the method (a conditional PUT's url is no identity).
;; An entry whose condition found a resource has that resource's identity.
(define (assign-ids entries settled)
  (define urn->ref (make-hash))
  (define refs (make-hasheqv))                 ; entry index -> Type/id, for the entries that follow
  (define entries*
    (for/list ([e (in-list entries)])
      (match e
        [(entry i full (code:http-verb "POST") _ res _ _)
         #:when (hash? res)
         (define rtype (hash-ref res 'resourceType "?"))
         (define id (or (hash-ref res 'id #f) (fresh-bundle-id)))
         (define ref (match (vector-ref settled i)
                       [(found there _) there]
                       [(same-as j) (hash-ref refs j)]
                       [_ (string-append rtype "/" id)]))
         (hash-set! refs i ref)
         (when (and (string? full) (string-prefix? full "urn:"))
           (hash-set! urn->ref full ref))
         (struct-copy entry e [resource (hash-set res 'id id)])]
        [(entry i full (code:http-verb "PUT") url res _ _)
         #:when (and (string? full) (string-prefix? full "urn:") (string? url)
                     (regexp-match? #rx"^[A-Za-z]+/[^/?]+$" url))
         (hash-set! urn->ref full url)
         e]
        [_ e])))
  (values entries* urn->ref))

(define bundle-id-counter (box 0))
(define (fresh-bundle-id)
  (set-box! bundle-id-counter (add1 (unbox bundle-id-counter)))
  (format "b~a-~a" (current-milliseconds) (unbox bundle-id-counter)))

;; ---- rewriting links (http.html#trules) ---------------------------------------------------------
;; FHIR replaces a link to an entry's fullUrl in the resource's references, in elements of type uri,
;; url, oid, uuid and canonical, and in the narrative's links; a `string` that happens to hold the
;; same text (an Identifier whose system is urn:ietf:rfc:3986 and whose value is the fullUrl of
;; another entry — Inferno's US Core data has them) is data, not a link. So the walk follows the
;; registered schema of each type; a type with no registered schema is walked generically and only
;; its `reference` keys are rewritten.
(define link-codes '("uri" "url" "oid" "uuid" "canonical"))

;; rewrite-refs : jsexpr (hash urn -> Type/id) -> jsexpr   a resource, its links to entries rewritten
(define (rewrite-refs js urn->ref)
  (if (zero? (hash-count urn->ref)) js (rewrite-resource js urn->ref)))

;; rewrite-resource : jsexpr hash -> jsexpr   a resource (or anything) by its resourceType
(define (rewrite-resource js urn->ref)
  (if (and (hash? js) (string? (hash-ref js 'resourceType #f)))
      (rewrite-typed (string->symbol (hash-ref js 'resourceType)) js urn->ref)
      (rewrite-generic js urn->ref)))

;; field-types : symbol -> (hash key -> Ftype) | #f   the registered schema's fields by JSON key
(define (field-types type)
  (define specs (with-handlers ([exn:fail? (lambda (_) '())]) (full-field-specs type)))
  (and (pair? specs)
       (for/hasheq ([fs (in-list specs)] #:when (field-spec? fs)) (values (field-spec-name fs) (field-spec-ftype fs)))))

;; rewrite-typed : symbol jsexpr hash -> jsexpr   a value of a type, each field by its type
(define (rewrite-typed type js urn->ref)
  (define fields (and (hash? js) (field-types type)))
  (cond
    [(list? js) (for/list ([x (in-list js)]) (rewrite-typed type x urn->ref))]
    [(not fields) (rewrite-generic js urn->ref)]
    [else
     (for/hasheq ([(k v) (in-hash js)])
       (define ft (hash-ref fields k #f))
       (values k
               (cond
                 [(not ft) v]
                 [(and (eq? type 'Reference) (eq? k 'reference)) (rewrite-string v urn->ref)]
                 [(ftype-prim? ft)
                  (cond [(member (ftype-prim-code ft) link-codes) (rewrite-string v urn->ref)]
                        [(equal? (ftype-prim-code ft) "xhtml") (rewrite-narrative v urn->ref)]
                        [else v])]
                 [(ftype-type? ft) (rewrite-typed (ftype-type-name* ft) v urn->ref)]
                 [(ftype-resource? ft)
                  (if (list? v) (for/list ([x (in-list v)]) (rewrite-resource x urn->ref)) (rewrite-resource v urn->ref))]
                 [else v])))]))
(define (ftype-type-name* ft) (let ([n (ftype-type-name ft)]) (if (symbol? n) n (string->symbol n))))

;; rewrite-string : jsexpr hash -> jsexpr   a link (or a list of them) to an entry, as Type/id
(define (rewrite-string v urn->ref)
  (cond [(string? v) (hash-ref urn->ref v v)]
        [(list? v) (for/list ([x (in-list v)]) (rewrite-string x urn->ref))]
        [else v]))

;; rewrite-narrative : jsexpr hash -> jsexpr   the narrative's quoted links (href="urn:…", src=…)
(define (rewrite-narrative v urn->ref)
  (if (and (string? v) (string-contains? v "urn:"))
      (for/fold ([t v]) ([(urn ref) (in-hash urn->ref)])
        (string-replace (string-replace t (format "\"~a\"" urn) (format "\"~a\"" ref))
                        (format "'~a'" urn) (format "'~a'" ref)))
      v))

;; rewrite-generic : jsexpr hash -> jsexpr   no schema to read: only `reference` keys are links
(define (rewrite-generic js urn->ref)
  (cond
    [(list? js) (for/list ([x (in-list js)]) (rewrite-generic x urn->ref))]
    [(hash? js) (for/hasheq ([(k v) (in-hash js)])
                  (values k (if (eq? k 'reference) (rewrite-string v urn->ref) (rewrite-resource v urn->ref))))]
    [else js]))

;; ---- application -------------------------------------------------------------
;; the spec's processing order within a transaction: DELETE, POST, PUT (reads are not supported
;; inside store bundles — they'd be non-deterministic mid-transaction)
(define (method-rank m) (match m [(code:http-verb "DELETE") 0] [(code:http-verb "POST") 1] [(code:http-verb "PUT") 2] [_ 3]))

;; apply one entry on an open connection -> a response-entry jsexpr (raises on failure); `rows`
;; are the entry's index rows when a bulk load extracted them ahead (else the engine extracts)
(define (apply-entry! c e sps [rows #f])
  (match e
    [(entry _ _ (code:http-verb "POST") _ (? hash? res) _ _)
     (define-values (rtype id vid) (create-in! c res sps #:rows rows))
     (hasheq 'response (hasheq 'status "201 Created"
                               'location (format "~a/~a/_history/~a" rtype id vid)))]
    [(entry _ _ (code:http-verb "PUT") url (? hash? res) _ _)
     (define-values (rtype id) (parse-type/id url))
     (define vid (update-in! c (written-resource e) sps #:rows rows))
     (hasheq 'response (hasheq 'status (if (= vid 1) "201 Created" "200 OK")      ; a PUT that creates is a 201
                               'location (format "~a/~a/_history/~a" rtype id vid)))]
    [(entry _ _ (code:http-verb "DELETE") url _ _ _)
     (define-values (rtype id) (parse-type/id url))
     (delete-in! c rtype id)
     (hasheq 'response (hasheq 'status "204 No Content"))]
    [(entry i _ m _ _ _ _)
     (error 'process-bundle! "entry ~a: unsupported method ~a" i (or m "<none>"))]))

(define (parse-type/id url)
  (match (and (string? url) (regexp-match #px"^([A-Za-z]+)/([^/?]+)" url))
    [(list _ t id) (values t id)]
    [_ (error 'process-bundle! "entry url is not Type/id: ~a" url)]))

;; written-resource : Entry -> jsexpr | #f   the resource as it will be stored (a PUT takes its
;; type and id from the url)
(define (written-resource e)
  (match e
    [(entry _ _ (code:http-verb "POST") _ (? hash? res) _ _) res]
    [(entry _ _ (code:http-verb "PUT") url (? hash? res) _ _) (let-values ([(rtype id) (parse-type/id url)]) (hash-set* res 'resourceType rtype 'id id))]
    [_ #f]))

;; index-ahead : (listof Entry) entries-in-all catalog module-path|#f -> (vectorof (or rows #f)), by entry index
;; a bulk load's index rows, extracted on every core before the writes (fhir/parallel; the workers
;; load the tower). Below `parallel-threshold` entries the workers would cost more than they save,
;; so the engine extracts as it writes (#f). Rows come from the resource before the engine stamps
;; meta.versionId/lastUpdated, which no indexed parameter reads (_lastUpdated is a column).
(define parallel-threshold 32)
(define (index-ahead entries n sps tower)
  (define rows (make-vector n #f))
  (define writes (filter written-resource entries))
  (when (and tower (>= (length writes) parallel-threshold))
    (define extracted
      (parallel-map '(fhir/store/fhir-engine index-rows/text)
                    (for/list ([e (in-list writes)])
                      (define res (written-resource e))
                      (list (jsexpr->string res) (indexed-entries sps (hash-ref res 'resourceType ""))))
                    #:setup tower))
    (for ([e (in-list writes)] [r (in-list extracted)]) (vector-set! rows (entry-index e) r)))
  rows)

;; ---- the two bundle kinds ----------------------------------------------------
(define (process-bundle! store bundle #:search-params [sps default-search-params] #:tower [tower #f])
  (define ty (hash-ref bundle 'type #f))
  (unless (member ty (list (code:bundle-type "transaction") (code:bundle-type "batch")))
    (error 'process-bundle! "bundle type must be transaction or batch, got ~a" ty))
  (define given (bundle-entries bundle))
  (define settled (settle-all store sps given))
  (define-values (entries urn->ref) (assign-ids given settled))
  (define resolved
    (for/list ([e (in-list entries)])
      (struct-copy entry e [resource (and (entry-resource e)
                                          (rewrite-refs (entry-resource e) urn->ref))])))
  (define ordered (sort resolved < #:key (lambda (e) (method-rank (entry-method e)))))
  (define (settled-of e) (vector-ref settled (entry-index e)))
  (define rows (index-ahead (filter (lambda (e) (not (settled-of e))) resolved) (length resolved) sps tower))
  (define (apply! c e) (apply-entry! c e sps (vector-ref rows (entry-index e))))
  ;; unwritten : Entry vector -> response entry | #f   the answer of an entry whose condition is
  ;; met already (nothing is written), or its failure
  (define (unwritten e responses [s (settled-of e)])
    (match s
      [#f #f]
      [(found ref v) (hasheq 'response (hasheq 'status "200 OK" 'location (format "~a/_history/~a" ref v)))]
      [(same-as j)
       (define made (hash-ref (or (vector-ref responses j) (hasheq)) 'response (hasheq)))
       (if (hash-ref made 'location #f)
           (hasheq 'response (hasheq 'status "200 OK" 'location (hash-ref made 'location)))
           (refuse! "400 Bad Request" (format "entry ~a asks for what entry ~a makes, and that entry failed" (entry-index e) j)))]
      [(refused status text) (refuse! status text)]))
  (cond
    [(equal? ty (code:bundle-type "transaction"))
     ;; ONE store transaction: any raise rolls back every entry
     (define responses (make-vector (length resolved) #f))
     (for ([e (in-list ordered)])
       (match (settled-of e) [(refused status text) (refuse! status text)] [_ (void)])
       (held-to-version! store e))
     (call-with-store-transaction store
       (lambda (c)
         (for ([e (in-list ordered)])
           (vector-set! responses (entry-index e) (or (unwritten e responses) (apply! c e))))))
     (response-bundle (code:bundle-type "transaction-response") (vector->list responses))]
    [else
     ;; batch: each entry its OWN transaction; failures become error response entries
     (define responses (make-vector (length resolved) #f))
     (for ([e (in-list ordered)])
       (vector-set!
        responses (entry-index e)
        (with-handlers ([exn:fail:entry? (lambda (x) (error-entry (exn-message x) (exn:fail:entry-status x)))]
                        [exn:fail? (lambda (x) (error-entry (exn-message x)))])
          (held-to-version! store e)
          ;; asked again: an entry before this one may have written what this one's search finds
          (or (unwritten e responses (or (settled-of e) (settle store sps e)))
              (call-with-store-transaction store
                (lambda (c) (apply! c e)))))))
     (response-bundle (code:bundle-type "batch-response") (vector->list responses))]))

(define (error-entry msg [status "400 Bad Request"])
  (hasheq 'response (hasheq 'status status
                            'outcome (hasheq 'resourceType "OperationOutcome"
                                             'issue (list (hasheq 'severity (code:issue-severity "error") 'code (code:issue-type "processing")
                                                                  'diagnostics msg))))))

(define (response-bundle ty entries)
  (hasheq 'resourceType "Bundle" 'type ty 'entry entries))

;; ---- prepopulation loader ----------------------------------------------------
;; a collection (e.g. a Synthea export without request entries) loads as creates; transaction/batch
;; go through the full processor. -> (values created-count response)
(define (load-bundle! store bundle #:search-params [sps default-search-params] #:tower [tower #f])
  (define ty (hash-ref bundle 'type #f))
  (define b
    (if (member ty (list (code:bundle-type "transaction") (code:bundle-type "batch")))
        bundle
        ;; collection/searchset/document -> synthesize a batch of POSTs from the entry resources
        (hasheq 'resourceType "Bundle" 'type (code:bundle-type "batch")
                'entry (for/list ([e (in-list (hash-ref bundle 'entry '()))]
                                  #:when (hash? (hash-ref e 'resource #f)))
                         (hasheq 'fullUrl (hash-ref e 'fullUrl "")
                                 'resource (hash-ref e 'resource)
                                 'request (hasheq 'method (code:http-verb "POST")
                                                  'url (hash-ref (hash-ref e 'resource) 'resourceType "")))))))
  (define resp (process-bundle! store b #:search-params sps #:tower tower))
  (define created (for/sum ([e (in-list (hash-ref resp 'entry '()))]
                            #:when (let ([r (hash-ref e 'response (hasheq))])
                                     (string-prefix? (hash-ref r 'status "") "2")))
                    1))
  (values created resp))

(module+ test
  (require rackunit racket/file fhir/r5/schemas)
  (define tmp (make-temporary-file "bundle-~a.db"))
  (define store (open-fhir-store tmp))

  ;; a transaction: two POSTs referencing each other by urn:uuid + internal reference rewriting
  (define txn
    (hasheq 'resourceType "Bundle" 'type "transaction"
            'entry (list
                    (hasheq 'fullUrl "urn:uuid:pat-1"
                            'resource (hasheq 'resourceType "Patient" 'gender "female")
                            'request (hasheq 'method "POST" 'url "Patient"))
                    (hasheq 'fullUrl "urn:uuid:obs-1"
                            'resource (hasheq 'resourceType "Observation" 'status "final"
                                              'code (hasheq 'text "x")
                                              'subject (hasheq 'reference "urn:uuid:pat-1"))
                            'request (hasheq 'method "POST" 'url "Observation")))))
  (define resp (process-bundle! store txn))
  (check-equal? (hash-ref resp 'type) "transaction-response")
  (check-equal? (map (lambda (e) (hash-ref (hash-ref e 'response) 'status)) (hash-ref resp 'entry))
                '("201 Created" "201 Created"))
  ;; the urn reference was rewritten to the assigned literal id
  (define obs (car (fhir-search store "Observation" '())))
  (define pat-ref (hash-ref (hash-ref obs 'subject) 'reference))
  (check-true (string-prefix? pat-ref "Patient/"))
  (check-true (and (fhir-read store "Patient" (cadr (string-split pat-ref "/"))) #t))
  ;; a PUT entry named by a urn: a reference to that urn becomes the PUT's Type/id (Inferno's
  ;; reference data writes its patients so)
  (void (process-bundle! store
                   (hasheq 'resourceType "Bundle" 'type "transaction"
                           'entry (list (hasheq 'fullUrl "urn:uuid:pat-85"
                                                'resource (hasheq 'resourceType "Patient" 'id "p85")
                                                'request (hasheq 'method "PUT" 'url "Patient/p85"))
                                        (hasheq 'fullUrl "urn:uuid:obs-85"
                                                'resource (hasheq 'resourceType "Observation" 'status "final"
                                                                  'code (hasheq 'text "y")
                                                                  'subject (hasheq 'reference "urn:uuid:pat-85"))
                                                'request (hasheq 'method "POST" 'url "Observation"))))))
  (check-equal? (for/list ([o (in-list (fhir-search store "Observation" '()))]
                           #:when (equal? (hash-ref (hash-ref o 'code) 'text #f) "y"))
                  (hash-ref (hash-ref o 'subject) 'reference))
                '("Patient/p85"))
  ;; an Identifier's value (a string) that equals another entry's fullUrl is data, not a link
  (void (process-bundle! store
                         (hasheq 'resourceType "Bundle" 'type "transaction"
                                 'entry (list (hasheq 'fullUrl "urn:uuid:rep-1"
                                                      'resource (hasheq 'resourceType "Observation" 'status "final"
                                                                        'code (hasheq 'text "z"))
                                                      'request (hasheq 'method "POST" 'url "Observation"))
                                              (hasheq 'fullUrl "urn:uuid:doc-1"
                                                      'resource (hasheq 'resourceType "Observation" 'status "final"
                                                                        'code (hasheq 'text "w")
                                                                        'identifier (list (hasheq 'system "urn:ietf:rfc:3986" 'value "urn:uuid:rep-1"))
                                                                        'derivedFrom (list (hasheq 'reference "urn:uuid:rep-1")))
                                                      'request (hasheq 'method "POST" 'url "Observation"))))))
  (define w (for/first ([o (in-list (fhir-search store "Observation" '()))]
                        #:when (equal? (hash-ref (hash-ref o 'code) 'text #f) "w"))
              o))
  (check-equal? (hash-ref (car (hash-ref w 'identifier)) 'value) "urn:uuid:rep-1")
  (check-true (string-prefix? (hash-ref (car (hash-ref w 'derivedFrom)) 'reference) "Observation/"))

  ;; ATOMICITY: a transaction with a failing entry (duplicate create) leaves NO trace
  (define n-before (length (fhir-search store "Patient" '())))
  (define bad
    (hasheq 'resourceType "Bundle" 'type "transaction"
            'entry (list
                    (hasheq 'resource (hasheq 'resourceType "Patient" 'id "atom-1" 'gender "male")
                            'request (hasheq 'method "POST" 'url "Patient"))
                    (hasheq 'resource (hasheq 'resourceType "Patient" 'id "atom-1" 'gender "male")
                            'request (hasheq 'method "POST" 'url "Patient")))))   ; duplicate -> raise
  (check-exn exn:fail? (lambda () (process-bundle! store bad)))
  (check-equal? (length (fhir-search store "Patient" '())) n-before)   ; rolled back
  (check-false (fhir-read store "Patient" "atom-1"))

  ;; BATCH: the same failure only poisons its own entry
  (define bresp (process-bundle! store (hash-set bad 'type "batch")))
  (check-equal? (hash-ref bresp 'type) "batch-response")
  (define statuses (map (lambda (e) (hash-ref (hash-ref e 'response) 'status)) (hash-ref bresp 'entry)))
  (check-equal? (car statuses) "201 Created")
  (check-true (string-prefix? (cadr statuses) "400"))
  (check-true (and (fhir-read store "Patient" "atom-1") #t))           ; first entry landed

  ;; processing ORDER: a delete + recreate of the same id in one transaction works (DELETE first)
  (define redo
    (hasheq 'resourceType "Bundle" 'type "transaction"
            'entry (list
                    (hasheq 'resource (hasheq 'resourceType "Patient" 'id "atom-1" 'gender "other")
                            'request (hasheq 'method "POST" 'url "Patient"))
                    (hasheq 'request (hasheq 'method "DELETE" 'url "Patient/atom-1")))))
  (define rresp (process-bundle! store redo))
  (check-equal? (hash-ref (fhir-read store "Patient" "atom-1") 'gender) "other")

  ;; PUT in a transaction updates and reports 200 + a versioned location
  (define put
    (hasheq 'resourceType "Bundle" 'type "transaction"
            'entry (list (hasheq 'resource (hasheq 'resourceType "Patient" 'gender "unknown")
                                 'request (hasheq 'method "PUT" 'url "Patient/atom-1")))))
  (define presp (process-bundle! store put))
  (check-true (string-prefix? (hash-ref (hash-ref (car (hash-ref presp 'entry)) 'response) 'location)
                              "Patient/atom-1/_history/"))

  ;; collection loading (the Synthea-style convenience)
  (define-values (n cresp)
    (load-bundle! store (hasheq 'resourceType "Bundle" 'type "collection"
                                'entry (list (hasheq 'resource (hasheq 'resourceType "Patient" 'gender "female"))
                                             (hasheq 'resource (hasheq 'resourceType "Patient" 'gender "male"))))))
  (check-equal? n 2)
  (close-fhir-store store)
  (delete-file tmp))
