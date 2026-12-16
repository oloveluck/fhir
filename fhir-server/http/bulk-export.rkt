#lang racket/base

;;; http/bulk-export.rkt — Bulk Data Access 2.0.0's `$export`, served over a store.
;;;
;;; What the guide's package states is generated (fhir/bulkdata/guide/): the three
;;; OperationDefinitions (system, Patient, Group), the parameters each takes with their types and
;;; cardinality, the codes of `includeAssociatedData`, the server's requirement statement. What its
;;; pages say only in prose is written here (export.html, "Bulk Data Kick-off Request" and after):
;;;
;;;   kick-off   GET (or POST, a Parameters body) [base]/$export, [base]/Patient/$export,
;;;              [base]/Group/[id]/$export -> 202 Accepted, `Content-Location` the status url; a
;;;              request that is not one -> 4xx with an OperationOutcome
;;;   status     GET [base]/bulk-status/[job] -> 202 with `X-Progress` and `Retry-After` while the
;;;              job runs; 200 with the manifest (application/json: transactionTime, request,
;;;              requiresAccessToken, output, error) when done; 5xx with an OperationOutcome when
;;;              it failed; 404 with one for a job that is not there (or was deleted)
;;;   delete     DELETE [base]/bulk-status/[job] -> 202; the job and its files are gone
;;;   files      GET [base]/bulk-file/[job]/[name] -> application/fhir+ndjson, a resource a line
;;;
;;; The parameters, as the definitions document them:
;;;   _outputFormat   application/fhir+ndjson (the default), application/ndjson, ndjson; any other
;;;                   is refused
;;;   _since          resources whose meta.lastUpdated is later (the store's `_lastUpdated=gt`)
;;;   _type           the types exported; a name that is no resource type here, or a type outside
;;;                   the Patient compartment in a Patient or Group export, is refused
;;;   _typeFilter     FHIR searches (`Type?query`, comma separated); a type with filters exports
;;;                   what one of them finds; a search parameter the store does not apply is
;;;                   refused, as are `_include`, `_sort` and the other result parameters
;;;   patient         (POST) the patients a Patient or Group export is narrowed to; one the
;;;                   server does not hold, or not in the group, is refused
;;;   _elements, includeAssociatedData   not supported: refused
;;; "When a Prefer: handling=lenient header is included in the request, the server MAY process the
;;; request instead of returning an error": with it, each refusal above is written as an
;;; OperationOutcome line of the manifest's error file and the export goes on without that part.
;;;
;;; Which resources: a system export, every resource of each type the store holds; a Patient
;;; export, the resources in some patient's compartment (FHIR's CompartmentDefinition for Patient,
;;; read by auth/compartment.rkt: each type's parameters that name the patient), and the Patients;
;;; a Group export, the same for the group's members that are Patients and are not marked inactive.
;;; "The FHIR server SHALL limit the data returned to only those FHIR resources for which the client
;;; is authorized" (the guide's statement): with SMART (an Access), a type is exported when the token
;;; reads and searches it with no restriction; a job and its files are its client's alone.
;;;
;;; Decided here, where the guide leaves it open, and said: a missing `Prefer: respond-async` or
;;; `Accept` is taken as given (the guide: the server MAY); the job runs in a thread of this process
;;; and is kept in memory until deleted (a restart forgets it) — its files in a temporary directory
;;; removed with it, or when the process ends; one file a type.
;;;
;;; An app offers the endpoints by holding a Handler under 'bulk-export in its metadata (http/server
;;; asks there). Handler = Request -> Answer, where
;;;   A Request is (request method target path query headers body base access)
;;;     target : the path and query as the client sent them (the manifest's `request`)
;;;     query : (listof (cons name value))   the url's parameters, decoded
;;;     base  : the server's public url (absolute urls of the status and the files)
;;;     access : #f (no authorization: everything, files need no token)
;;;            | (access client reads?)   the token's client, and whether it may export a type
;;;   An Answer is (answer status headers content-type body-bytes)

(require racket/contract racket/list racket/string racket/match racket/file racket/port
         net/uri-codec json
         (only-in racket/random crypto-random-bytes)
         (only-in file/sha1 bytes->hex-string)
         (only-in fhir/primitives/primitives constructor-of calendar-problem)
         (only-in fhir/result/result ok?)
         (only-in fhir/serialize/fhir-json fhir-json->string)
         fhir/bulkdata/guide/operations
         (only-in fhir/bulkdata/guide/codes code:issue-severity code:issue-type)
         (only-in fhir/core/r4/codes code:compartment-type code:operation-parameter-use)
         "../store/fhir-sqlite.rkt"
         (only-in "../store/fhir-engine.rkt" fhir-read fhir-search/ignored)
         (only-in "../store/census.rkt" store-census))

(provide
 (struct-out request) (struct-out access) (struct-out answer)
 (contract-out
  ;; bulk-export-handler : store catalog Compartment -> Handler
  [bulk-export-handler (-> fhir-store? hash? hash? (-> request? answer?))]
  ;; bulk-path : string -> 'kick-off | 'job | #f   which of the endpoints a path is
  [bulk-path (-> string? (or/c 'kick-off 'job #f))]
  ;; the guide's three definitions, as served
  [bulk-export-definitions (listof hash?)]))

(struct request (method target path query headers body base access) #:transparent)
(struct access (client reads?) #:transparent)
(struct answer (status headers content-type body) #:transparent)

(define bulk-export-definitions (list export-definition patient-export-definition group-export-definition))

;; ---- paths -----------------------------------------------------------------------------------------
(define (segments path) (filter (lambda (s) (not (string=? s ""))) (string-split path "/")))
;; the compartment a Patient export is of, and the type of its focus (FHIR's CompartmentDefinition)
(define patient-type (code:compartment-type "Patient"))
(define export-segment (string-append "$" (hash-ref export-definition 'code)))   ; every level's code is `export`
(define status-segment "bulk-status")
(define file-segment "bulk-file")

;; A Level is 'system | 'patient | (cons 'group id)
;; level-of : (listof segment) -> Level | #f
(define (level-of segs)
  (match segs
    [(list (== export-segment)) 'system]
    [(list (== patient-type) (== export-segment)) 'patient]
    [(list "Group" id (== export-segment)) (cons 'group id)]
    [_ #f]))

(define (bulk-path path)
  (define segs (segments path))
  (cond [(level-of segs) 'kick-off]
        [(and (pair? segs) (member (car segs) (list status-segment file-segment))) 'job]
        [else #f]))

;; definition-of : Level -> OperationDefinition
(define (definition-of level)
  (match level
    ['system export-definition]
    ['patient patient-export-definition]
    [_ group-export-definition]))

;; ---- answers ---------------------------------------------------------------------------------------
(define fhir-json "application/fhir+json; charset=utf-8")
(define (outcome severity code text)
  (hasheq 'resourceType "OperationOutcome" 'issue (list (hasheq 'severity severity 'code code 'diagnostics text))))
(define (problem status code text)
  (answer status '() fhir-json (string->bytes/utf-8 (fhir-json->string (outcome (code:issue-severity "error") code text)))))
(define (refused text) (problem 400 (code:issue-type "invalid") text))
(define (not-found text) (problem 404 (code:issue-type "not-found") text))

;; ---- reading a kick-off ----------------------------------------------------------------------------
;; A Params is a hash: name -> (listof value)   a value a string, or a Reference's `reference`

;; given-params : Request -> Params | string   the request's parameters (a POST's Parameters body,
;; a GET's query), or what is wrong with the body
(define (given-params req)
  (cond
    [(equal? (request-method req) "POST")
     (define js (with-handlers ([exn:fail? (lambda (_) #f)]) (string->jsexpr (request-body req))))
     (cond
       [(and (hash? js) (equal? (hash-ref js 'resourceType #f) "Parameters"))
        (for/fold ([h (hash)]) ([p (in-list (let ([ps (hash-ref js 'parameter '())]) (if (list? ps) ps '())))]
                                #:when (and (hash? p) (string? (hash-ref p 'name #f))))
          (define v (for/or ([(k v) (in-hash p)] #:when (regexp-match? #rx"^value" (symbol->string k)))
                      (if (hash? v) (hash-ref v 'reference #f) v)))
          (hash-update h (hash-ref p 'name) (lambda (vs) (append vs (list v))) '()))]
       [(regexp-match? #px"^\\s*$" (request-body req))
        (for/fold ([h (hash)]) ([q (in-list (request-query req))])
          (hash-update h (car q) (lambda (vs) (append vs (list (cdr q)))) '()))]
       [else "a POST kick-off's body is a Parameters resource"])]
    [else
     (for/fold ([h (hash)]) ([q (in-list (request-query req))])
       (hash-update h (car q) (lambda (vs) (append vs (list (cdr q)))) '()))]))

;; param-problems : OperationDefinition Params -> (listof string)   a name the definition does not
;; take, more values than it allows, a value that is no value of its type
(define (param-problems od params)
  (define defined (for/hash ([p (in-list (hash-ref od 'parameter))] #:when (equal? (hash-ref p 'use) (code:operation-parameter-use "in")))
                    (values (hash-ref p 'name) p)))
  (append*
   (for/list ([(name values) (in-hash params)])
     (define p (hash-ref defined name #f))
     (cond
       [(not p) (list (format "~a is no parameter of ~a (it takes ~a)" name (hash-ref od 'url)
                              (string-join (sort (hash-keys defined) string<?) ", ")))]
       [else
        (define max (hash-ref p 'max))
        (append
         (if (and (not (equal? max "*")) (> (length values) (string->number max)))
             (list (format "~a is given ~a times; it takes ~a" name (length values) max))
             '())
         (for*/list ([v (in-list values)] [why (in-value (value-problem (hash-ref p 'type) v))] #:when why)
           (format "~a: ~s ~a" name v why)))]))))

;; value-problem : type value -> string | #f   a primitive held to its type's own constructor
(define (value-problem type value)
  (define make (constructor-of (string->symbol type)))
  (cond
    [(not (string? value)) (and make "is not a value")]
    [(not make) #f]                                    ; a Reference: read as its `reference`
    [(ok? (make value)) #f]
    [(calendar-problem value) => (lambda (why) (format "is no ~a: ~a" type why))]
    [else (format "is no ~a" type)]))

;; comma-values : Params name -> (listof string)   a parameter's values, each split at its commas
(define (comma-values params name)
  (for*/list ([v (in-list (hash-ref params name '()))] #:when (string? v)
              [s (in-list (string-split v ","))] #:unless (string=? (string-trim s) ""))
    (string-trim s)))

(define output-formats '("application/fhir+ndjson" "application/ndjson" "ndjson"))   ; the definition's documentation

;; An Export is (export level types since filters patients)
;;   types    : (listof type)                the types exported, in order
;;   since    : string | #f                  the instant
;;   filters  : hash type -> (listof query)  a type's _typeFilter searches
;;   patients : (listof id) | #f             the patients (a Patient or Group export), #f all of them
(struct export (level types since filters patients) #:transparent)

;; result-parameters : the search parameters that shape a search's answer, not which resources
;; match: the guide says `_include` and `_sort` SHALL NOT be used in a _typeFilter
(define result-parameters '("_include" "_revinclude" "_sort" "_count" "_offset" "_summary" "_elements" "_total" "_contained" "_containedType"))

;; ---- jobs ------------------------------------------------------------------------------------------
;; A Job is (job id client request-url time state dir outputs errors)   mutable: state, outputs
;;   state   : 'running | 'done | (list 'failed message)
;;   outputs : (listof (list type file count))
;;   errors  : (listof OperationOutcome)   what a lenient kick-off went on without, and what failed
(struct job (id client url time [state #:mutable] dir [outputs #:mutable] [errors #:mutable]))

(define (bulk-export-handler store catalog compartment)
  (define jobs (make-hash))
  (define lock (make-semaphore 1))
  (define (job-of id) (call-with-semaphore lock (lambda () (hash-ref jobs id #f))))
  ;; files are removed when the process ends
  (plumber-add-flush! (current-plumber)
                      (lambda (_) (for ([j (in-list (call-with-semaphore lock (lambda () (hash-values jobs))))])
                                    (delete-directory/files (job-dir j) #:must-exist? #f))))
  (define (resource-type? t) (hash-has-key? catalog (string->symbol t)))
  (define (in-compartment? t) (or (equal? t patient-type) (hash-has-key? compartment t)))

  ;; the patients a Patient or Group export is about: #f all of them, else ids (or a refusal text)
  (define (patients-of level params)
    (define asked (for/list ([r (in-list (hash-ref params "patient" '()))] #:when (string? r))
                    (last (string-split r "/"))))
    (match level
      ['system #f]
      ['patient
       (define missing (filter (lambda (id) (not (fhir-read store patient-type id))) asked))
       (cond [(pair? missing) (format "no Patient ~a is held here" (string-join missing ", "))]
             [(null? asked) #f]
             [else asked])]
      [(cons 'group id)
       (define g (fhir-read store "Group" id))
       (cond
         [(not g) 'no-group]
         [else
          (define members
            (for*/list ([m (in-list (let ([ms (hash-ref g 'member '())]) (if (list? ms) ms '())))]
                        #:when (and (hash? m) (not (eq? (hash-ref m 'inactive #f) #t)))
                        [ref (in-value (let ([e (hash-ref m 'entity #f)]) (and (hash? e) (hash-ref e 'reference #f))))]
                        #:when (and (string? ref) (regexp-match? (pregexp (string-append "^" patient-type "/[^/]+$")) ref)))
              (cadr (string-split ref "/"))))
          (define outside (remove* members asked))
          (cond [(pair? outside) (format "Patient ~a is no member of Group/~a" (string-join outside ", ") id)]
                [(null? asked) members]
                [else asked])])]))

  ;; kick-off : Request Level -> Answer
  (define (kick-off req level)
    (define od (definition-of level))
    (define lenient? (let ([p (assoc "prefer" (request-headers req))]) (and p (regexp-match? #rx"handling *= *lenient" (cdr p)))))
    (define params (given-params req))
    (cond
      [(string? params) (refused params)]
      [else
       (define-values (ex problems) (read-export level params))
       (define hard (append (param-problems od params) (if (string? ex) (list ex) '())))
       (define patients (if (string? ex) #f (patients-of level params)))
       (cond
         [(eq? patients 'no-group) (not-found (format "no Group/~a is held here" (cdr level)))]
         [(string? patients) (refused patients)]
         [(pair? hard) (refused (string-join hard "; "))]
         [(and (pair? problems) (not lenient?)) (refused (string-join problems "; "))]
         [else
          (define a (request-access req))
          (define readable (if a (filter (access-reads? a) (export-types ex)) (export-types ex)))
          (define j (job (bytes->hex-string (crypto-random-bytes 16))
                         (and a (access-client a))
                         (string-append (request-base req) (request-target req))
                         (now-instant) 'running (make-temporary-directory "fhir-bulk-~a") '()
                         (for/list ([p (in-list problems)]) (outcome (code:issue-severity "warning") (code:issue-type "not-supported") p))))
          (call-with-semaphore lock (lambda () (hash-set! jobs (job-id j) j)))
          (thread (lambda () (run! j (struct-copy export ex [types readable] [patients patients]))))
          (answer 202 (list (cons "Content-Location" (string-append (request-base req) "/" status-segment "/" (job-id j)))) fhir-json #"")])]))

  ;; read-export : Level Params -> (values Export|string (listof string))   the export asked for, and
  ;; what a lenient request may go without (each a sentence)
  (define (read-export level params)
    (define format* (let ([v (hash-ref params "_outputFormat" '())]) (and (pair? v) (car v))))
    (define named (comma-values params "_type"))
    (define unknown (filter (lambda (t) (not (resource-type? t))) named))
    (define outside (if (eq? level 'system) '() (filter (lambda (t) (and (resource-type? t) (not (in-compartment? t)))) named)))
    (define filters (type-filters params))
    (define type-problems
      (append (for/list ([t (in-list unknown)]) (format "_type: ~a is no resource type here" t))
              (for/list ([t (in-list outside)]) (format "_type: ~a is outside the Patient compartment" t))))
    (define base-types
      (cond [(pair? named) (remove* (append unknown outside) named)]
            [(eq? level 'system) (for/list ([t (in-list (hash-ref (store-census store) 'types))]) (hash-ref t 'type))]
            [else (cons patient-type (sort (filter (lambda (t) (not (equal? t patient-type))) (hash-keys compartment)) string<?))]))
    (define unsupported
      (for/list ([name (in-list '("_elements" "includeAssociatedData"))] #:when (pair? (hash-ref params name '())))
        (format "~a is not supported here" name)))
    (cond
      [(and format* (not (member format* output-formats)))
       (values (format "_outputFormat: ~s is not supported (~a)" format* (string-join output-formats ", ")) '())]
      [else
       (values (export level base-types
                       (let ([s (hash-ref params "_since" '())]) (and (pair? s) (car s)))
                       (car filters) #f)
               (append type-problems (cdr filters) unsupported))]))

  ;; type-filters : Params -> (cons (hash type -> (listof query)) (listof problem))
  (define (type-filters params)
    (for/fold ([acc (cons (hash) '())]) ([q (in-list (comma-values params "_typeFilter"))])
      (match (regexp-match #px"^([A-Za-z]+)[?](.*)$" q)
        [(list _ t query)
         (define pairs (for/list ([p (in-list (form-urlencoded->alist query))]) (cons (symbol->string (car p)) (or (cdr p) ""))))
         (define shaping (filter (lambda (p) (member (car p) result-parameters)) pairs))
         (define-values (_found ignored)
           (if (resource-type? t) (fhir-search/ignored store t (append pairs '(("_count" . "0"))) #:search-params catalog) (values '() '())))
         (define why
           (cond [(not (resource-type? t)) (format "_typeFilter ~a: ~a is no resource type here" q t)]
                 [(pair? shaping) (format "_typeFilter ~a: ~a is no filter" q (car (car shaping)))]
                 [(pair? (remove* '("_count") ignored)) (format "_typeFilter ~a: ~a is not searched here" q (string-join ignored ", "))]
                 [else #f]))
         (if why
             (cons (car acc) (append (cdr acc) (list why)))
             (cons (hash-update (car acc) t (lambda (qs) (append qs (list pairs))) '()) (cdr acc)))]
        [_ (cons (car acc) (append (cdr acc) (list (format "_typeFilter ~a is no search of a type" q))))])))

  ;; selected : Export type -> (listof resource)   what the export takes of a type
  (define (selected ex type)
    (define since (if (export-since ex) (list (cons "_lastUpdated" (string-append "gt" (export-since ex)))) '()))
    (define scopes                                    ; the searches whose union is the type's share
      (match (export-level ex)
        ['system (list '())]
        [_ (define pats (export-patients ex))
           (define (all-patients) (map (lambda (r) (hash-ref r 'id)) (search patient-type '())))
           (define ids (or pats (all-patients)))
           (cond
             [(null? ids) '()]
             [(equal? type patient-type) (list (list (cons "_id" (string-join ids ","))))]
             [else
              (define refs (string-join (for/list ([i (in-list ids)]) (string-append patient-type "/" i)) ","))
              (for/list ([p (in-list (hash-ref compartment type '()))]) (list (cons p refs)))])]))
    (define filters (hash-ref (export-filters ex) type '(())))
    (define found
      (for*/list ([s (in-list scopes)] [f (in-list filters)] [r (in-list (search type (append s f since)))]) r))
    (remove-duplicates found (lambda (a b) (equal? (hash-ref a 'id) (hash-ref b 'id)))))

  (define (search type params)
    (define-values (rs _ignored) (fhir-search/ignored store type params #:search-params catalog))
    rs)

  ;; run! : Job Export -> void   the files written, one a type with something in it
  (define (run! j ex)
    (with-handlers ([exn:fail? (lambda (e) (set-job-state! j (list 'failed (exn-message e))))])
      (define outputs
        (for*/list ([t (in-list (export-types ex))]
                    [rs (in-value (selected ex t))] #:when (pair? rs))
          (define name (string-append t ".ndjson"))
          (call-with-output-file (build-path (job-dir j) name)
            (lambda (out) (for ([r (in-list rs)]) (write-string (fhir-json->string r) out) (newline out))))
          (list t name (length rs))))
      (set-job-outputs! j outputs)
      (when (pair? (job-errors j))
        (call-with-output-file (build-path (job-dir j) error-file)
          (lambda (out) (for ([o (in-list (job-errors j))]) (write-string (fhir-json->string o) out) (newline out)))))
      (set-job-state! j 'done)))

  ;; job-request : Request -> Answer   status, delete, files
  (define (job-request req)
    (match (segments (request-path req))
      [(list seg id rest ...)
       (define j (job-of id))
       (define a (request-access req))
       (cond
         [(or (not j) (and a (not (equal? (job-client j) (access-client a)))))
          (not-found (format "no export job ~a is here (it was deleted, or is another client's)" id))]
         [(and (equal? seg status-segment) (null? rest)) (status req j)]
         [(and (equal? seg file-segment) (= (length rest) 1) (equal? (request-method req) "GET")) (file-of j (car rest))]
         [else (not-found (format "~a is no endpoint of an export job" (request-path req)))])]
      [_ (not-found "no export job")]))

  (define (status req j)
    (match (request-method req)
      ["DELETE"
       (call-with-semaphore lock (lambda () (hash-remove! jobs (job-id j))))
       (delete-directory/files (job-dir j) #:must-exist? #f)
       (answer 202 '() fhir-json
               (string->bytes/utf-8 (fhir-json->string (outcome (code:issue-severity "information") (code:issue-type "informational")
                                                                (format "export job ~a deleted" (job-id j))))))]
      ["GET"
       (match (job-state j)
         ['running (answer 202 '(("X-Progress" . "in progress") ("Retry-After" . "1")) fhir-json #"")]
         [(list 'failed why) (problem 500 (code:issue-type "exception") (format "the export failed: ~a" why))]
         ['done
          (define (file-url name) (string-append (request-base req) "/" file-segment "/" (job-id j) "/" name))
          (answer 200 '() "application/json"
                  (string->bytes/utf-8
                   (jsexpr->string
                    (hasheq 'transactionTime (job-time j)
                            'request (job-url j)
                            'requiresAccessToken (and (request-access req) #t)
                            'output (for/list ([o (in-list (job-outputs j))])
                                      (hasheq 'type (car o) 'url (file-url (cadr o)) 'count (caddr o)))
                            'error (if (pair? (job-errors j))
                                       (list (hasheq 'type "OperationOutcome" 'url (file-url error-file) 'count (length (job-errors j))))
                                       '())))))])]
      [m (problem 405 (code:issue-type "not-supported") (format "~a is not an export status request (GET, or DELETE to cancel)" m))]))

  (define (file-of j name)
    (define known (append (map cadr (job-outputs j)) (if (pair? (job-errors j)) (list error-file) '())))
    (if (and (eq? (job-state j) 'done) (member name known))
        (answer 200 '() "application/fhir+ndjson" (file->bytes (build-path (job-dir j) name)))
        (not-found (format "no file ~a in export job ~a" name (job-id j)))))

  (lambda (req)
    (define level (level-of (segments (request-path req))))
    (cond
      [(and level (member (request-method req) '("GET" "POST"))) (kick-off req level)]
      [level (problem 405 (code:issue-type "not-supported") "an export is begun by GET, or POST with a Parameters body")]
      [else (job-request req)])))

(define error-file "errors.ndjson")

;; now-instant : -> string   this moment as a FHIR instant (UTC, milliseconds)
(define (now-instant)
  (define ms (current-inexact-milliseconds))
  (define d (seconds->date (floor (/ ms 1000)) #f))
  (format "~a-~a-~aT~a:~a:~a.~aZ" (date-year d) (pad (date-month d)) (pad (date-day d))
          (pad (date-hour d)) (pad (date-minute d)) (pad (date-second d))
          (let ([n (inexact->exact (floor (- ms (* 1000 (floor (/ ms 1000))))))]) (string-append (if (< n 100) "0" "") (if (< n 10) "0" "") (number->string n)))))
(define (pad n) (if (< n 10) (string-append "0" (number->string n)) (number->string n)))

(module+ test
  (require rackunit)
  (check-equal? (bulk-path "/$export") 'kick-off)
  (check-equal? (bulk-path "/Patient/$export") 'kick-off)
  (check-equal? (bulk-path "/Group/g1/$export") 'kick-off)
  (check-equal? (bulk-path "/bulk-status/abc") 'job)
  (check-equal? (bulk-path "/Patient/p1") #f)
  (check-equal? (param-problems export-definition (hash "_since" '("2020-01-01T00:00:00Z"))) '())
  (check-match (param-problems export-definition (hash "_since" '("2020-02-30T00:00:00Z"))) (list (regexp #rx"February")))
  (check-match (param-problems export-definition (hash "_outputFormat" '("ndjson" "ndjson"))) (list (regexp #rx"2 times")))
  (check-match (param-problems export-definition (hash "patient" '("Patient/1"))) (list (regexp #rx"no parameter")))
  (check-not-false (regexp-match #px"^\\d{4}-\\d\\d-\\d\\dT\\d\\d:\\d\\d:\\d\\d[.]\\d{3}Z$" (now-instant))))
