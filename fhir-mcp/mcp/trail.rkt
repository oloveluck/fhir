#lang racket/base

;;; trail.rkt — what the workspace writes about what it does, as FHIR resources in the data itself,
;;; so the trail is searched, read and computed on like any other data (FHIR search, SQL, CQL).
;;;
;;;   a commit  -> a Provenance: the exact versions it wrote (`Patient/ann/_history/2`), when, the
;;;                agent (the MCP client that asked, through fhir-mcp), why (the commit's `reason`),
;;;                and what they were made from — the source text itself (FSH, a map, a CQL library)
;;;                in a contained DocumentReference with its SHA-1, or the result they came from;
;;;             -> an AuditEvent: the transaction, its outcome, every version written
;;;   a run, a query or an apply (workspace.yaml `audit: all`) -> an AuditEvent of the execution
;;;
;;; A Source is a hash: 'kind ("fsh" | "file" | "result" | "query" | "operation" | "resources"), and as the kind has them
;;; 'text, 'path, 'language, 'result, 'entry (a define), 'over.
;;; An Agent is a string: "claude-code 2.0.1 via fhir-mcp".

(require racket/contract racket/string racket/list json file/sha1 net/base64
         ;; FHIR's own codes, generated from the core packages (fhir/codegen/guide.rkt): R4's, and
         ;; R5's for what changed (an AuditEvent's outcome; R6's is R5's)
         (only-in fhir/kernel/code-set code-system-of coding-of)
         (only-in fhir/core/r4/codes codes:provenance-activity-type code:provenance-activity-type
                  codes:provenance-agent-type code:provenance-agent-type code:provenance-entity-role
                  codes:restful-interaction code:restful-interaction codes:audit-event-type code:audit-event-type
                  code:audit-event-outcome code:audit-event-action code:document-reference-status)
         (prefix-in r5: (only-in fhir/core/r5/codes codes:audit-event-outcome code:audit-event-outcome))
         (only-in "views.rkt" sha1-system source-line-url))

(provide
 (contract-out
  ;; current-agent : (box string)   who asks: set from the MCP client's initialize (clientInfo)
  [current-agent box?]
  ;; agent-from-client : clientInfo -> string
  [agent-from-client (-> any/c string?)]
  ;; provenance : fhir-version targets source reason agent now -> Provenance
  ;;   targets: (listof (list reference action)) — "Type/id[/_history/v]", 'create | 'update
  [provenance (-> string? (listof list?) hash? (or/c string? #f) string? string? hash?)]
  [provenance-reason (-> hash? (or/c string? #f))]
  ;; commit-audit : fhir-version targets agent now -> AuditEvent   the transaction that wrote them
  [commit-audit (-> string? (listof list?) string? string? hash?)]
  ;; execution-audit : fhir-version what source outcome agent now -> AuditEvent   a run, query or apply
  [execution-audit (-> string? string? hash? (or/c #t string?) string? string? hash?)]
  ;; text-sha1 : string -> hex string
  [text-sha1 (-> string? string?)]))

(define current-agent (box "fhir-mcp"))
(define (agent-from-client info)
  (define name (and (hash? info) (hash-ref info 'name #f)))
  (define version (and (hash? info) (hash-ref info 'version #f)))
  (if (string? name)
      (string-append name (if (string? version) (string-append " " version) "") " via fhir-mcp")
      "fhir-mcp"))

(define (text-sha1 s) (sha1 (open-input-bytes (string->bytes/utf-8 s))))
(define (base64 bs) (bytes->string/utf-8 (base64-encode bs #"")))

(define content-types
  (hash "fsh" "text/fsh" "cql" "text/cql" "fml" "text/fhir-mapping" "vcl" "text/plain" "fhirpath" "text/fhirpath"
        "sql-on-fhir" "application/json" "capability" "text/racket" "fhir" "application/fhir+json" "sql" "application/sql"
        "search" "text/plain"))

;; source-document : Source -> DocumentReference | #f   the source text, contained, with its hash
(define (source-document src)
  (define text (hash-ref src 'text #f))
  (and (string? text)
       (hasheq 'resourceType "DocumentReference" 'id "source" 'status (code:document-reference-status "current")
               'description (source-label src)
               'content (list (hasheq 'attachment
                                      (hasheq 'contentType (hash-ref content-types (hash-ref src 'language (hash-ref src 'kind "fsh")) "text/plain")
                                              'title (or (hash-ref src 'path #f) (hash-ref src 'kind "source"))
                                              'data (base64 (string->bytes/utf-8 text))
                                              'hash (base64 (sha1-bytes (open-input-bytes (string->bytes/utf-8 text))))))))))

;; source-label : Source -> string   one line: what the data was made from (its SHA-1 is apart:
;; `source-sha1`, the Provenance entity's identifier — a view reads each as a column of its own)
(define (source-label src)
  (case (hash-ref src 'kind "resources")
    [("fsh") (or (hash-ref src 'path #f) "FSH written in the stage")]
    [("file") (format "~a" (hash-ref src 'path "a file"))]
    [("result") (format "~a of ~a~a" (hash-ref src 'result "a result") (or (hash-ref src 'path #f) (hash-ref src 'language "a query"))
                        (let ([e (hash-ref src 'entry #f)]) (if (string? e) (format " (~a)" e) "")))]
    [("query") (format "a ~a query" (hash-ref src 'language "?"))]
    [("operation") (format "the operation ~a" (hash-ref src 'operation "?"))]
    [else "resources given in the stage"]))

;; source-sha1 : Source -> hex string|#f   the SHA-1 of the source text, when there is one
(define (source-sha1 src) (let ([t (hash-ref src 'text #f)]) (and (string? t) (text-sha1 t))))


(define (activity targets)
  (define actions (remove-duplicates (map cadr targets)))
  (and (= 1 (length actions))
       (hasheq 'coding (list (coded codes:provenance-activity-type
                                    (if (eq? (car actions) 'create) (code:provenance-activity-type "CREATE")
                                        (code:provenance-activity-type "UPDATE")))))))

;; coded : CodeSet code -> Coding   the system and code, as the generated set has them (no display)
(define (coded set code) (hasheq 'system (code-system-of set code) 'code code))

;; agent-who : string -> Reference   who wrote: a reference when the agent is one (`Practitioner/dr-ng`,
;; `Device/intake-kiosk` — an audit can follow it), else a display (`intake desk`)
(define (agent-who agent)
  (if (regexp-match? #px"^[A-Z][A-Za-z]+/[A-Za-z0-9.-]{1,64}$" agent)
      (hasheq 'reference agent)
      (hasheq 'display agent)))


;; target-reference : (list ref action [at]) -> Reference   the version written, and the source's
;; file and line that wrote it when known (`patients.fsh:30`)
(define (target-reference t)
  (define at (and (pair? (cddr t)) (caddr t)))
  (if at
      (hasheq 'reference (car t) 'extension (list (hasheq 'url source-line-url 'valueString at)))
      (hasheq 'reference (car t))))

(define (provenance v targets src reason agent now)
  (define doc (source-document src))
  (define what (for/fold ([w (if doc (hasheq 'reference "#source" 'display (source-label src)) (hasheq 'display (source-label src)))])
                         ([sha (in-value (source-sha1 src))] #:when sha)
                 (hash-set w 'identifier (hasheq 'system sha1-system 'value sha))))
  (define act (activity targets))
  (for/fold ([p (hasheq 'resourceType "Provenance"
                        'target (for/list ([t (in-list targets)]) (target-reference t))
                        'recorded now
                        'agent (list (hasheq 'type (hasheq 'coding (list (coded codes:provenance-agent-type (code:provenance-agent-type "author"))))
                                             'who (agent-who agent))))])
            ([kv (in-list (list (cons 'contained (and doc (list doc)))
                                (cons 'activity act)
                                (reason-element v reason)
                                (cons 'entity (and (not (equal? (hash-ref src 'kind "resources") "resources"))
                                                   (list (hasheq 'role (code:provenance-entity-role "source") 'what what))))))]
            #:when (cdr kv))
    (hash-set p (car kv) (cdr kv))))

;; reason-element : version (string | #f) -> (cons key (jsexpr | #f))
;; Why a commit was made, where each release has a place for it: R4's `reason` (a CodeableConcept's
;; text); R5 renamed it `authorization` and made it a CodeableReference (its concept's text); R6 has
;; `why`, a text of its own. (Until 2026-12-02 an R5 Provenance was written with R6's `why`, which R5
;; does not define: `provenance-reason` still reads one.)
(define (reason-element v reason)
  (cond [(r4? v) (cons 'reason (and reason (list (hasheq 'text reason))))]
        [(r6? v) (cons 'why reason)]
        [else (cons 'authorization (and reason (list (hasheq 'concept (hasheq 'text reason)))))]))

;; provenance-reason : Provenance -> string | #f   the reason a Provenance of any release holds
(define (provenance-reason pv)
  (define (first-of key) (let ([r (hash-ref pv key '())]) (and (pair? r) (hash? (car r)) (car r))))
  (or (let ([r (first-of 'reason)]) (and r (hash-ref r 'text #f)))
      (let ([a (first-of 'authorization)])
        (and a (or (hash-ref (hash-ref a 'concept (hasheq)) 'text #f) (hash-ref a 'text #f))))
      (let ([w (hash-ref pv 'why #f)]) (and (string? w) w))))

;; the AuditEvent shape differs between R4 (type: Coding, outcome: code), R5 (code, outcome.code)
;; and R6 (type and subtype again, as CodeableConcepts; R5's outcome)
(define (r4? v) (regexp-match? #rx"^4[.]" v))
(define (r6? v) (regexp-match? #rx"^6[.]" v))
(define (audit-event v action subtype outcome-ok? outcome-text agent now entities)
  (define interaction (hasheq 'coding (list (coded codes:restful-interaction subtype))))
  (define rest-type (coding-of codes:audit-event-type (code:audit-event-type "rest")))
  ;; R4's outcome codes are 0 (success) and 8 (serious failure); from R5 on the outcome is coded by
  ;; issue severity (R5's and R6's value set `audit-event-outcome`, preferred)
  (define base
    (if (r4? v)
        (hasheq 'resourceType "AuditEvent"
                'type rest-type
                'subtype (list (coded codes:restful-interaction subtype))
                'action action 'recorded now
                'outcome (if outcome-ok? (code:audit-event-outcome "0") (code:audit-event-outcome "8"))
                'agent (list (hasheq 'who (agent-who agent) 'requestor #t))
                'source (hasheq 'observer (hasheq 'display "fhir-mcp"))
                'entity entities)
        (let ([event (hasheq 'resourceType "AuditEvent"
                             'action action 'recorded now
                             'outcome (hasheq 'code (coded r5:codes:audit-event-outcome
                                                           (if outcome-ok? (r5:code:audit-event-outcome "success")
                                                               (r5:code:audit-event-outcome "error"))))
                             'agent (list (hasheq 'who (agent-who agent) 'requestor #t))
                             'source (hasheq 'observer (hasheq 'display "fhir-mcp"))
                             'entity entities)])
          (if (r6? v)
              (hash-set* event
                         'type (hasheq 'coding (list rest-type))
                         'subtype (list interaction))
              (hash-set event 'code interaction)))))
  ;; why it failed: R4's outcomeDesc; from R5 on, a detail of the outcome
  (cond [(or outcome-ok? (not outcome-text)) base]
        [(r4? v) (hash-set base 'outcomeDesc outcome-text)]
        [else (hash-update base 'outcome (lambda (o) (hash-set o 'detail (list (hasheq 'text outcome-text)))))]))

(define (commit-audit v targets agent now)
  (audit-event v (if (andmap (lambda (t) (eq? (cadr t) 'create)) targets) (code:audit-event-action "C") (code:audit-event-action "U"))
               (code:restful-interaction "transaction") #t #f agent now
               (for/list ([t (in-list targets)]) (hasheq 'what (hasheq 'reference (car t))))))

(define (execution-audit v what src outcome agent now)
  (define text (hash-ref src 'text #f))
  (audit-event v (code:audit-event-action "E")
               (if (equal? (hash-ref src 'language #f) "search") (code:restful-interaction "search-type") (code:restful-interaction "operation"))
               (eq? outcome #t)
               (and (string? outcome) outcome) agent now
               (list (for/fold ([e (hasheq 'what (hasheq 'display (format "~a: ~a~a" what (source-label src) (let ([h (source-sha1 src)]) (if h (string-append " sha1:" h) "")))))])
                               ([kv (in-list (list (cons 'query (and (string? text) (base64 (string->bytes/utf-8 text))))))]
                                #:when (cdr kv))
                       (hash-set e (car kv) (cdr kv))))))

(module+ test
  (require rackunit)
  (check-equal? (agent-from-client (hasheq 'name "claude-code" 'version "2.0.1")) "claude-code 2.0.1 via fhir-mcp")
  (check-equal? (agent-from-client #f) "fhir-mcp")
  (define fsh "Instance: ann\nInstanceOf: Patient\n* gender = #female\n")
  (define p (provenance "4.0.1" (list (list "Patient/ann/_history/1" 'create)) (hasheq 'kind "fsh" 'text fsh 'language "fsh")
                        "intake from the clinic's form" "claude-code via fhir-mcp" "2026-11-09T12:00:00Z"))
  (check-equal? (hash-ref p 'target) (list (hasheq 'reference "Patient/ann/_history/1")))
  (check-equal? (hash-ref (car (hash-ref p 'reason)) 'text) "intake from the clinic's form")
  (check-equal? (hash-ref (car (hash-ref (hash-ref p 'activity) 'coding)) 'code) "CREATE")
  ;; the source text travels with the Provenance, with its hash
  (define doc (car (hash-ref p 'contained)))
  (define att (hash-ref (car (hash-ref doc 'content)) 'attachment))
  (check-equal? (bytes->string/utf-8 (base64-decode (string->bytes/utf-8 (hash-ref att 'data)))) fsh)
  (check-equal? (hash-ref att 'contentType) "text/fsh")
  (check-equal? (hash-ref (hash-ref (car (hash-ref p 'entity)) 'what) 'reference) "#source")
  ;; the source and its SHA-1 apart (a view reads each as a column; the display carried both)
  (check-equal? (hash-ref (hash-ref (car (hash-ref p 'entity)) 'what) 'display) "FSH written in the stage")
  (check-equal? (hash-ref (hash-ref (car (hash-ref p 'entity)) 'what) 'identifier)
                (hasheq 'system "urn:ietf:rfc:3174" 'value (text-sha1 fsh)))
  ;; R5 has no Provenance.reason: the reason is its `why`
  (define p5 (provenance "5.0.0" (list (list "Patient/ann/_history/1" 'create)) (hasheq 'kind "fsh" 'text fsh) "intake" "x" "t"))
  (check-equal? (hash-ref p5 'authorization) (list (hasheq 'concept (hasheq 'text "intake"))))
  (check-false (hash-ref p5 'reason #f))
  (check-false (hash-ref p5 'why #f) "R5's Provenance has no `why`")
  (check-equal? (provenance-reason p5) "intake")
  (check-equal? (provenance-reason p) "intake from the clinic's form")
  (check-equal? (provenance-reason (hasheq 'why "as R6 writes it")) "as R6 writes it")
  (check-false (provenance-reason (hasheq 'resourceType "Provenance")))
  ;; mixed creates and updates: no single activity; resources given directly: no source entity
  (define p2 (provenance "4.0.1" (list (list "Patient/a/_history/2" 'update) (list "Patient/b/_history/1" 'create)) (hasheq 'kind "resources") #f "x" "t"))
  (check-false (hash-ref p2 'activity #f))
  (check-false (hash-ref p2 'entity #f))
  ;; AuditEvents in each version's shape
  (check-equal? (hash-ref (commit-audit "4.0.1" (list (list "Patient/a/_history/1" 'create)) "x" "t") 'outcome) "0")
  (check-equal? (hash-ref (commit-audit "4.0.1" (list (list "Patient/a/_history/2" 'update)) "x" "t") 'action) "U")
  (check-true (hash? (hash-ref (commit-audit "5.0.0" (list (list "Patient/a/_history/1" 'create)) "x" "t") 'outcome)))
  ;; R6 names the kind of event as R4 did, as CodeableConcepts
  (let ([a6 (commit-audit "6.0.0-ballot4" (list (list "Patient/a/_history/1" 'create)) "x" "t")])
    (check-equal? (hash-ref (car (hash-ref (hash-ref a6 'type) 'coding)) 'code) "rest")
    (check-equal? (hash-ref (car (hash-ref (car (hash-ref a6 'subtype)) 'coding)) 'code) "transaction")
    (check-false (hash-has-key? a6 'code)))
  (define ex (execution-audit "4.0.1" "query sql" (hasheq 'kind "result" 'language "sql" 'text "SELECT 1") "no such column: x" "x" "t"))
  (check-equal? (hash-ref ex 'outcome) "8")
  (check-equal? (hash-ref ex 'outcomeDesc) "no such column: x")
  (let ([ex5 (execution-audit "5.0.0" "query sql" (hasheq 'kind "result" 'language "sql" 'text "SELECT 1") "no such column: x" "x" "t")])
    (check-false (hash-has-key? ex5 'outcomeDesc))
    (check-equal? (hash-ref (hash-ref ex5 'outcome) 'detail) (list (hasheq 'text "no such column: x")))))
