#lang racket/base

;;; fhir-engine.rkt — FHIR CRUD + search over the SQLite store.
;;;
;;; A SearchParam is (search-param name kind path):
;;;   kind : 'token | 'reference | 'string | 'date | 'number | 'quantity | 'uri  (the SearchParameter's
;;;          `type`; 'composite/'special are cataloged but not indexed)   path : a FHIRPath expression
;;; The per-type catalog is DATA (`default-search-params`, or the IG's SearchParameters via
;;; ig-params.rkt) — the indexer parses each stored resource leniently into a typed node, evaluates
;;; every declared param's path with the repo's FHIRPath engine, and turns the items into index rows
;;; by the param's KIND (search-index.rkt). All index tables are rebuilt for a resource inside the
;;; SAME transaction as the write, so the indexes can never drift from the store.
;;;
;;; Indexing is two steps: `index-rows` EXTRACTS a resource's rows (pure: parse, evaluate every
;;; indexed parameter's path, rows-for) and `write-index!` stores them; a bulk load extracts on every
;;; core first (index-rows/text is the worker entry point, fhir/parallel) and hands the rows to
;;; create-in!/update-in! with #:rows. An IndexRow is (list param-name table (listof value)).
;;;
;;; Search: each query parameter is compiled by its catalog KIND (search-index.rkt documents the
;;; supported grammar: modifiers, comma-OR, prefixes, date ranges). Built in: `_id`, `_lastUpdated`.
;;; Parameters the catalog doesn't know, or uses an unsupported modifier on, are IGNORED (the FHIR
;;; default "lenient" handling) and reported by `fhir-search/ignored`. Multiple parameters AND.
;;; `_sort` orders by `_id`, `_lastUpdated` or any indexed parameter (`-name` descends; a repeating
;;; value sorts by its smallest), `_count` and `_offset` page; a `_sort` naming anything else is
;;; ignored as a whole and reported.

(require racket/contract racket/string racket/list racket/random racket/match
         db json file/sha1
         "fhir-sqlite.rkt"
         (only-in fhir/serialize/fast-json fast-string->jsexpr fast-bytes->jsexpr fast-read-json)
         (except-in "search-index.rkt" rows-for row-table+values)
         (submod "search-index.rkt" unchecked)
         (only-in fhir/serialize/from-json from-json)
         (only-in fhir/result/result ok? ok-value)
         (only-in fhirpath/parser/parse parse-fhirpath)
         (only-in fhirpath/parser/ast fp-binop? fp-binop-op fp-binop-lhs fp-binop-rhs)
         (only-in fhirpath/eval fhirpath-procedure)
         (only-in fhirpath/needs fhirpath-needs need-met?)
         (only-in fhirpath/analyze analyze)
         (only-in "implied-system.rkt" branch-systems)
         (only-in (submod fhir/model/registry unchecked) type-registry-generation)
         (only-in fhir/model/node fhir? fhir-ref fhir-type)
         (only-in fhir/model/base primitive-type? primitive-type-value)
         (only-in fhir/model/leaf pv listify))

(provide
 (struct-out search-param)
 (struct-out deletion)
 (contract-out
  [default-search-params (hash/c symbol? (listof search-param?))]
  [fhir-create!  (->* (fhir-store? jsexpr?) (#:search-params hash?)
                      (values string? string? exact-positive-integer?))]
  [fhir-read     (-> fhir-store? string? string? (or/c jsexpr? #f))]
  [fhir-update!  (->* (fhir-store? jsexpr?) (#:search-params hash?) exact-positive-integer?)]
  [fhir-history  (->* (fhir-store? string? string?) (#:since (or/c string? #f) #:count (or/c exact-nonnegative-integer? #f))
                      (listof jsexpr?))]
  [fhir-history-type (->* (fhir-store? string?) (#:since (or/c string? #f) #:count (or/c exact-nonnegative-integer? #f))
                          (listof jsexpr?))]
  [fhir-vread    (-> fhir-store? string? string? exact-positive-integer? (or/c jsexpr? #f))]
  ;; the versions with the deletes among them (a delete is a version: https://hl7.org/fhir/http.html#history)
  [fhir-history-entries (->* (fhir-store? string? (or/c string? #f))
                             (#:since (or/c string? #f) #:count (or/c exact-nonnegative-integer? #f))
                             (listof (or/c jsexpr? deletion?)))]
  [fhir-version-deleted? (-> fhir-store? string? string? exact-positive-integer? boolean?)]
  [fhir-delete!  (-> fhir-store? string? string? boolean?)]
  [fhir-search   (->* (fhir-store? string? (listof (cons/c string? string?)))
                      (#:search-params hash?) (listof jsexpr?))]
  ;; the resources a search's _include / _revinclude parameters pull in, for the given matches
  [fhir-includes (-> fhir-store? string? (listof jsexpr?) (listof (cons/c string? string?)) (listof jsexpr?))]
  ;; the same search, also returning the query parameters that were IGNORED (unknown/unsupported)
  [fhir-search/ignored (->* (fhir-store? string? (listof (cons/c string? string?)))
                            (#:search-params hash?) (values (listof jsexpr?) (listof string?)))]
  ;; … and how many resources match in all, when `_count`/`_offset` made the answer a page
  [fhir-search/page (->* (fhir-store? string? (listof (cons/c string? string?)))
                         (#:search-params hash?) (values (listof jsexpr?) (listof string?) exact-nonnegative-integer?))]
  ;; connection-taking write variants: compose several writes into ONE transaction
  ;; (call-with-store-transaction + these = an atomic FHIR transaction Bundle)
  [create-in!    (->* (connection? jsexpr? hash?) (#:rows (or/c #f list?)) (values string? string? exact-positive-integer?))]
  [update-in!    (->* (connection? jsexpr? hash?) (#:rows (or/c #f list?)) exact-positive-integer?)]
  ;; the catalog's indexed parameters of a type, as (name kind path) rows a worker can be handed
  [indexed-entries (-> hash? string? (listof (list/c string? symbol? string?)))]
  ;; a resource's index rows from its JSON text and those entries — what a worker process runs
  ;; (#:skip? #f evaluates every branch of every parameter: the definition, which the test holds
  ;; the rows to)
  [index-rows (->* (hash? list?) (#:skip? boolean?) (listof (list/c string? string? list?)))]
  ;; what a write stamps and names a resource with (store/bulk.rkt prepares resources as the engine does)
  [stamp-meta (-> hash? exact-positive-integer? string? hash?)]
  [fresh-id (-> string?)]
  [now-iso (-> string?)]
  [index-rows/text (-> (list/c string? list?) (listof (list/c string? string? list?)))]
  [delete-in!    (-> connection? string? string? boolean?)]))

;; index-rows without its contract, for the loader's workers (store/bulk.rkt), which call it for
;; every resource: the contract walked every row of every answer
(module+ unchecked (provide index-rows path-values))

(struct search-param (name kind path) #:transparent)

(define default-search-params
  (hash 'Patient     (list (search-param "identifier" 'token "identifier")
                           (search-param "gender"     'token "gender"))
        'Observation (list (search-param "code"       'token "code")
                           (search-param "status"     'token "status")
                           (search-param "patient"    'reference "subject")
                           (search-param "subject"    'reference "subject"))
        'Condition   (list (search-param "code"       'token "code")
                           (search-param "patient"    'reference "subject")
                           (search-param "subject"    'reference "subject"))))

;; ---- CRUD -------------------------------------------------------------------
;; Each public write opens its own transaction; the `-in!` variants take an open connection so a
;; COMPOSITE write (a FHIR transaction Bundle — store/bundle.rkt) is one atomic transaction.
(define (fhir-create! store resource #:search-params [sps default-search-params])
  (call-with-store-transaction store (lambda (c) (create-in! c resource sps))))

(define (create-in! c resource sps #:rows [rows #f])
  (define rtype (hash-ref resource 'resourceType
                          (lambda () (error 'fhir-create! "resource has no resourceType"))))
  (define id (or (hash-ref resource 'id #f) (fresh-id)))
  (define now (now-iso))
  (when (query-maybe-value c "SELECT 1 FROM fhir_resources WHERE resource_type=? AND id=?" rtype id)
    (error 'fhir-create! "~a/~a already exists (use fhir-update!)" rtype id))
  ;; a re-create after delete CONTINUES the version chain (history is immutable, so v1 may exist)
  (define prev (query-maybe-value c "SELECT MAX(version_id) FROM fhir_history WHERE resource_type=? AND id=?"
                                  rtype id))
  (define vid (add1 (if (exact-integer? prev) prev 0)))
  (define stored (stamp-meta (hash-set resource 'id id) vid now))
  (write-version! c rtype id vid now stored)
  (write-index! c rtype id (or rows (index-rows stored (indexed-entries sps rtype))))
  (values rtype id vid))

(define (fhir-read store rtype id)
  (define raw (call-with-store-connection store
                (lambda (c) (query-maybe-value c "SELECT json(resource) FROM fhir_resources WHERE resource_type=? AND id=?"
                                               rtype id))))
  (and raw (fast-string->jsexpr raw)))

(define (fhir-update! store resource #:search-params [sps default-search-params])
  (call-with-store-transaction store (lambda (c) (update-in! c resource sps))))

(define (update-in! c resource sps #:rows [rows #f])
  (define rtype (hash-ref resource 'resourceType
                          (lambda () (error 'fhir-update! "resource has no resourceType"))))
  (define id (hash-ref resource 'id (lambda () (error 'fhir-update! "resource has no id"))))
  (define now (now-iso))
  ;; version from HISTORY, not the current row: an update-after-delete (upsert) must continue
  ;; the immutable chain rather than colliding with it
  (define prev (query-maybe-value c "SELECT MAX(version_id) FROM fhir_history WHERE resource_type=? AND id=?"
                                  rtype id))
  (define vid (add1 (if (exact-integer? prev) prev 0)))
  (define stored (stamp-meta resource vid now))
  (write-version! c rtype id vid now stored)
  (write-index! c rtype id (or rows (index-rows stored (indexed-entries sps rtype))))
  vid)

;; A Deletion is (deletion type id version-id last-updated): the version a delete made — a version
;; of its own, with no resource (https://hl7.org/fhir/http.html#delete)
(struct deletion (type id version-id last-updated) #:transparent)

;; fhir-history : every version written (deletes left out), NEWEST first
(define (fhir-history store rtype id #:since [since #f] #:count [count #f])
  (history-query store "resource_type=? AND id=?" (list rtype id) since count #f))

;; fhir-history-type : every version of every resource of a type, newest first (type-level history)
(define (fhir-history-type store rtype #:since [since #f] #:count [count #f])
  (history-query store "resource_type=?" (list rtype) since count #f))

;; fhir-history-entries : store type id-or-#f -> (listof (or/c jsexpr deletion))   the versions of one
;; resource (or of every resource of a type), the deletes among them, newest first
(define (fhir-history-entries store rtype id #:since [since #f] #:count [count #f])
  (if id
      (history-query store "resource_type=? AND id=?" (list rtype id) since count #t)
      (history-query store "resource_type=?" (list rtype) since count #t)))

;; since : an instant (versions changed AT OR AFTER it; compared to the second) ; count : page size;
;; deletes? : whether the versions deletes made are answered, as Deletions
(define (history-query store where args since count deletes?)
  (call-with-store-connection store
    (lambda (c)
      (define sql (string-append "SELECT json(resource), deleted, resource_type, id, version_id, last_updated FROM fhir_history WHERE " where
                                 (if deletes? "" " AND deleted = 0")
                                 (if since " AND substr(last_updated,1,19) >= ?" "")
                                 " ORDER BY last_updated DESC, version_id DESC"
                                 (if (exact-nonnegative-integer? count) (format " LIMIT ~a" count) "")))
      (define since-key (and since (let ([r (date-range since)]) (and r (substring (car r) 0 19)))))
      (for/list ([row (in-list (apply query-rows c sql (append args (if since (list (or since-key since)) '()))))])
        (if (eqv? (vector-ref row 1) 1)
            (deletion (vector-ref row 2) (vector-ref row 3) (vector-ref row 4) (vector-ref row 5))
            (fast-string->jsexpr (vector-ref row 0)))))))

;; fhir-vread : one specific version from the immutable history (#f for the version a delete made)
(define (fhir-vread store rtype id vid)
  (define raw (call-with-store-connection store
                (lambda (c) (query-maybe-value c "SELECT json(resource) FROM fhir_history
                                                  WHERE resource_type=? AND id=? AND version_id=? AND deleted = 0"
                                               rtype id vid))))
  (and raw (fast-string->jsexpr raw)))

;; fhir-version-deleted? : whether that version is the one a delete made (a vread of it is Gone)
(define (fhir-version-deleted? store rtype id vid)
  (call-with-store-connection store
    (lambda (c) (eqv? 1 (query-maybe-value c "SELECT deleted FROM fhir_history WHERE resource_type=? AND id=? AND version_id=?"
                                           rtype id vid)))))

;; fhir-delete! : remove the CURRENT resource + its indexes, and keep the delete as a version of
;; its own (history is immutable and remains); -> #t when something was deleted
(define (fhir-delete! store rtype id)
  (call-with-store-transaction store (lambda (c) (delete-in! c rtype id))))

(define (delete-in! c rtype id)
  (define existed? (and (query-maybe-value c "SELECT 1 FROM fhir_resources WHERE resource_type=? AND id=?"
                                           rtype id) #t))
  ;; the delete is the next version: kept in the history with the type, id and meta alone, so the
  ;; history says when the resource went, a vread of that version is Gone, and a resource made
  ;; again continues the chain after it
  (when existed?
    (define prev (query-maybe-value c "SELECT MAX(version_id) FROM fhir_history WHERE resource_type=? AND id=?" rtype id))
    (define vid (add1 (if (exact-integer? prev) prev 0)))
    (define now (now-iso))
    (define text (jsexpr->string (hasheq 'resourceType rtype 'id id
                                         'meta (hasheq 'versionId (number->string vid) 'lastUpdated now))))
    (query-exec c "INSERT INTO fhir_history (resource_type,id,version_id,last_updated,content_hash,resource,deleted)
                   VALUES (?,?,?,?,?,jsonb(?),1)"
                rtype id vid now (sha1 (open-input-bytes (string->bytes/utf-8 text))) text))
  (query-exec c "DELETE FROM fhir_resources WHERE resource_type=? AND id=?" rtype id)
  (for ([t (in-list index-tables)])                       ; every index of it, not only tokens and references
    (query-exec c (format "DELETE FROM ~a WHERE resource_type=? AND resource_id=?" (car t)) rtype id))
  existed?)

;; write the current row + the immutable history row (inside the caller's transaction)
(define (write-version! c rtype id vid now stored)
  (define text (jsexpr->string stored))
  (define hash (sha1 (open-input-bytes (string->bytes/utf-8 text))))
  (query-exec c "INSERT INTO fhir_resources (resource_type,id,version_id,last_updated,resource)
                 VALUES (?,?,?,?,jsonb(?))
                 ON CONFLICT(resource_type,id) DO UPDATE
                 SET version_id=excluded.version_id, last_updated=excluded.last_updated,
                     resource=excluded.resource"
              rtype id vid now text)
  (query-exec c "INSERT INTO fhir_history (resource_type,id,version_id,last_updated,content_hash,resource)
                 VALUES (?,?,?,?,?,jsonb(?))" rtype id vid now hash text))

(define (stamp-meta resource vid now)
  (define meta (let ([m (hash-ref resource 'meta (hash))])
                 (hash-set* (if (hash? m) m (hash))
                            'versionId (number->string vid) 'lastUpdated now)))
  (hash-set resource 'meta meta))

(define (fresh-id) (bytes->hex-string (crypto-random-bytes 16)))
(define (now-iso)
  (define d (seconds->date (current-seconds) #f))
  (define (p2 n) (if (< n 10) (format "0~a" n) (number->string n)))
  (format "~a-~a-~aT~a:~a:~aZ" (date-year d) (p2 (date-month d)) (p2 (date-day d))
          (p2 (date-hour d)) (p2 (date-minute d)) (p2 (date-second d))))

;; ---- indexing ---------------------------------------------------------------
;; indexed-entries : catalog type -> (listof (list name kind path))   the type's indexed parameters
(define (indexed-entries sps rtype)
  (for/list ([sp (in-list (hash-ref sps (string->symbol rtype) '()))]
             #:when (indexed-kind? (search-param-kind sp)))
    (list (search-param-name sp) (search-param-kind sp) (search-param-path sp))))

;; index-rows : jsexpr (listof (list name kind path)) -> (listof IndexRow)
;; the rows every indexed parameter's path selects in the resource; a path that fails to evaluate
;; indexes nothing, a resource that does not parse indexes nothing
(define (index-rows stored entries #:skip? [skip? #t])
  (define node (let ([r (from-json stored #:lenient? #t)]) (and (ok? r) (ok-value r))))
  (if (not node)
      '()
      (for*/list ([e (in-list entries)]
                  [row (in-list (rows-for (cadr e) (path-values (caddr e) node (and skip? stored) #:distinct? #f
                                                               #:systems? (eq? (cadr e) 'token))))])
        (define-values (table vals) (row-table+values row))
        (list (car e) table vals))))

;; path-values : fhirpath-text node -> (listof item)
;; What a search parameter's expression selects in a resource, one `|` branch at a time: a branch
;; that does not evaluate on this type selects nothing, and the others still count. FHIR's own
;; multi-type expressions carry branches written for another type without naming it (R6's `date`:
;; `(start | requestedPeriod.start).first() | … | Observation.effective.ofType(dateTime) | …`), and
;; evaluated whole, the one failing branch left every Observation without a date to search by.
;;
;; What depends only on the expression and the resource's type is worked out once: the branches
;; of the text, and whether a branch passes FHIRPath's static check for a type (`eval-fhirpath`
;; ran that check for every branch of every parameter of every resource — a quarter of indexing
;; one). A branch that passes is evaluated as `eval-fhirpath` would, by a procedure made ready once
;; (`fhirpath-procedure`: the branch compiled, its arguments checked then and not per resource).
;;
;; And a branch is not run at all in a resource that lacks what it needs. Most parameters of a
;; type select nothing in a given resource (`Patient.deceased` of a living patient: two
;; evaluations in three over US Core's examples), and for a path that is which keys the resource's
;; JSON holds (`fhirpath-needs`: the keys of the element the path starts from; a resource with
;; none of them is one the branch answers nothing in). `json` is the JSON the node was read from,
;; or #f when there is none to ask (every branch is run).
;; `systems?` gives a `code` value the system its element's required binding implies, as an
;; ImpliedCode (search-index.rkt; FHIR's token search: "the system is defined in the value set"),
;; for a token parameter's rows.
;; `distinct?` #f leaves an item two branches select in twice: for a caller that makes each row
;; distinct afterwards (index-rows: equal items make equal rows, and comparing two nodes reads
;; every field of both — a tenth of extracting a resource's rows).
(define (path-values text node [json #f] #:distinct? [distinct? #t] #:systems? [systems? #f])
  (define type (and (fhir? node) (fhir-type node)))
  (define roots (list node))
  (define found
    (for*/list ([b (in-list (branch-procedures text type))]
                #:when (or (not json) (need-met? (branch-need b) json))
                [v (in-list (with-handlers ([exn:fail? (lambda (_) '())]) ((branch-run b) roots)))])
      (implied v (and systems? (branch-systems* b)))))
  (if (or (not distinct?) (null? found) (null? (cdr found))) found (remove-duplicates found)))

;; A Branch is (branch Need (roots -> items) Systems|#f): what the branch needs of a resource's
;; JSON to select anything (fhirpath/needs), the branch ready to run, and the systems its `code`
;; element's binding implies (implied-system.rkt; #f for any other branch).
(struct branch (need run systems*))
;; implied : item Systems|#f -> item | ImpliedCode   a code value with its implied system
(define (implied v systems)
  (define code (and systems (primitive-type? v) (primitive-type-value v)))
  (define system (and (string? code) (hash-ref systems code #f)))
  (if system (implied-code system code) v))
;; branch-procedures : fhirpath-text type|#f -> (listof Branch)   the branches of the expression
;; that apply to the type; remembered by the string itself and the type, for as long as the
;; registry is what it was
(define procedures-of (make-weak-hasheq))              ; the string itself -> ByType
(define procedures-generation -1)
;; A ByType is (mcons (cons type procedures) (hasheq type -> procedures)): the last type asked with
;; its answer, in front of every type's (a load meets one type for a run of resources; the table
;; is immutable and replaced whole)
(define (branch-procedures text type)
  (define now (type-registry-generation))
  (unless (eqv? procedures-generation now)
    (hash-clear! procedures-of)
    (set! procedures-generation now))
  (define by-type (or (hash-ref procedures-of text #f)
                      (let ([b (mcons (cons none '()) (hasheq))]) (hash-set! procedures-of text b) b)))
  (define last (mcar by-type))
  (cond
    [(eq? (car last) type) (cdr last)]
    [else
     (define ps (or (hash-ref (mcdr by-type) type #f)
                    (let ([ps (for/list ([b (in-list (path-branches text))] #:when (branch-applies? b type))
                                (branch (fhirpath-needs b type) (fhirpath-procedure b #f) (branch-systems b type)))])
                      (set-mcdr! by-type (hash-set (mcdr by-type) type ps))
                      ps)))
     (set-mcar! by-type (cons type ps))
     ps]))
(define none (string->uninterned-symbol "none"))

;; path-branches : fhirpath-text -> (listof AST)   the operands of the expression's top-level
;; unions; none when the text is not FHIRPath
;; Remembered twice over: by the text, and by the string itself. A catalogue's entries are the
;; same strings for every resource, and looking a text up hashes all of it (FHIR's `date` is
;; 1,500 characters; a type has twenty to forty parameters): that was an eighth of indexing.
(define branches-of (make-hash))                       ; text -> (listof AST)
(define branches-of-string (make-weak-hasheq))         ; the string itself -> (listof AST)
(define (path-branches text)
  (define (branches ast)
    (if (and (fp-binop? ast) (eq? (fp-binop-op ast) 'union))
        (append (branches (fp-binop-lhs ast)) (branches (fp-binop-rhs ast)))
        (list ast)))
  (define (by-text)
    (hash-ref! branches-of text
               (lambda ()
                 (define ast (with-handlers ([exn:fail? (lambda (_) #f)]) (parse-fhirpath text)))
                 (if ast (branches ast) '()))))
  (or (hash-ref branches-of-string text #f)
      (let ([found (by-text)])
        (hash-set! branches-of-string text found)
        found)))

;; branch-applies? : AST type|#f -> boolean   does the branch pass the static check for a resource
;; of this type (remembered per branch and type, for as long as the registry is what it was)
(define verdicts (make-weak-hasheq))                   ; AST -> (hasheq type -> boolean)
(define verdicts-generation -1)
(define (branch-applies? b type)
  (unless (eqv? verdicts-generation (type-registry-generation))
    (hash-clear! verdicts)
    (set! verdicts-generation (type-registry-generation)))
  (hash-ref! (hash-ref! verdicts b make-hasheq) type
             (lambda ()
               (with-handlers ([exn:fail? (lambda (_) #f)])
                 (when type (analyze b type #:strict? #f))
                 #t))))

;; index-rows/text : (list json-text entries) -> (listof IndexRow)   index-rows for a worker
(define (index-rows/text item) (index-rows (fast-string->jsexpr (car item)) (cadr item)))

;; write-index! : connection type id (listof IndexRow) -> Void
;; replace every index row of one resource (inside the write transaction)
(define (write-index! c rtype id rows)
  (for ([t (in-list index-tables)])
    (query-exec c (format "DELETE FROM ~a WHERE resource_type=? AND resource_id=?" (car t)) rtype id))
  (for ([row (in-list rows)])
    (define table (cadr row))
    (define vals (map (lambda (v) (or v sql-null)) (caddr row)))
    (cond
      ;; a dictionary's row belongs to no resource: added when it is new
      [(assoc table shared-tables)
       => (lambda (t)
            (apply query-exec c
                   (format "INSERT OR IGNORE INTO ~a (resource_type,param_name,~a) VALUES (?,?,~a)"
                           table (string-join (map symbol->string (cdr t)) ",")
                           (string-join (map (lambda (_) "?") (cdr t)) ","))
                   rtype (car row) vals))]
      [else
       (define cols (cdr (assoc table index-tables)))
       (apply query-exec c
              (format "INSERT INTO ~a (resource_type,resource_id,param_name,~a) VALUES (?,?,?,~a)"
                      table (string-join (map symbol->string cols) ",")
                      (string-join (map (lambda (_) "?") cols) ","))
              rtype id (car row) vals)])))

;; ---- search -----------------------------------------------------------------
(define (fhir-search store rtype query-params #:search-params [sps default-search-params])
  (define-values (rs _ignored) (fhir-search/ignored store rtype query-params #:search-params sps))
  rs)

(define (fhir-search/ignored store rtype query-params #:search-params [sps default-search-params])
  (define-values (rs ignored _total) (fhir-search/page store rtype query-params #:search-params sps))
  (values rs ignored))

;; fhir-search/page : store type query-params -> (values resources ignored-names total)
;; One page of a search (`_count`, `_offset`) and how many resources match in all: FHIR's
;; Bundle.total is "the total number of matches", not the size of the page
;; (https://hl7.org/fhir/http.html#paging). The count is asked of the store only when the page
;; could be a part: without `_count` and `_offset` it is the page's own length.
(define (fhir-search/page store rtype query-params0 #:search-params [sps default-search-params])
  (define catalog (hash-ref sps (string->symbol rtype) '()))
  (define query-params (unchained store sps rtype query-params0))
  (define-values (clauses ignored)
    (for/fold ([cs '()] [ig '()]) ([qp (in-list query-params)])
      (define c (param->clause catalog (car qp) (cdr qp)))
      (if c (values (cons c cs) ig) (values cs (cons (car qp) ig)))))
  (define (number-of name) (let ([c (assoc name query-params)]) (and c (string->number (cdr c)))))
  (define count (number-of "_count"))
  (define offset (number-of "_offset"))
  (define order (sort-keys catalog (let ([s (assoc "_sort" query-params)]) (and s (cdr s)))))
  (define ordered (reverse clauses))
  (define (where-of forms)
    (string-append " FROM fhir_resources r WHERE r.resource_type=?"
                   (apply string-append (for/list ([f (in-list forms)]) (string-append " AND " f)))))
  (define where-args (append-map (lambda (c) (clause-args/type c rtype)) ordered))
  (define paged? (or (exact-nonnegative-integer? count) (exact-positive-integer? offset)))
  ;; without `_sort` the order is the ids': FHIR defines none, this one costs nothing (the ids
  ;; are the key the resources are found by, so a first page reads a page of rows — by
  ;; last_updated every match was read and sorted to return ten) and a later write does not move it
  (define-values (rows total)
    (call-with-store-connection store
      (lambda (c)
        (define where (where-of (clause-forms c ordered rtype)))
        (define sql
          (string-append "SELECT json(r.resource)" where
                         " ORDER BY " (if order (string-join (map car order) ", ") "r.id")
                         (if (exact-nonnegative-integer? count) (format " LIMIT ~a" count) " LIMIT -1")
                         (if (exact-positive-integer? offset) (format " OFFSET ~a" offset) "")))
        (define rows
          (for/list ([raw (in-list (apply query-list c sql rtype (append where-args (if order (append-map cdr order) '()))))])
            (fast-string->jsexpr raw)))
        (values rows
                (cond [(not paged?) (length rows)]
                      ;; one lookup and nothing else: its distinct ids, counted without the
                      ;; resources (MATERIALIZED: the lookup is run as written, by its `find`
                      ;; index; left to choose, SQLite walked the owner index for the DISTINCT)
                      [(and (pair? ordered) (null? (cdr ordered)) (index-clause? (car ordered)))
                       (apply query-value c (string-append "WITH m AS MATERIALIZED (" (index-clause-ids (car ordered))
                                                           ") SELECT COUNT(DISTINCT resource_id) FROM m")
                              where-args)]
                      [else (apply query-value c (string-append "SELECT COUNT(*)" where) rtype where-args)])))))
  (values
   rows
   (append (filter (lambda (n) (not (member n '("_count" "_offset" "_sort" "_include" "_revinclude" "_total")))) (reverse ignored))
           (if (and (assoc "_sort" query-params) (not order)) '("_sort") '()))
   total))

;; clause-forms : connection (listof Clause) type -> (listof sql)   each clause as the search asks it
;; A clause that is one index lookup can be asked two ways: from the index (the ids that match,
;; found among the resources) or of each candidate resource (its own index rows). Which is cheaper
;; depends on how many rows each lookup finds, so they are counted — up to a limit, which is all
;; the choice needs. The lookup that finds fewest drives the search from its index; another is
;; asked from its index too while it finds about as few (two short lists are intersected), and
;; of each candidate when it finds many more (`patient=X&date=ge…`: the dates on or after a day
;; are most of the store's, and collecting their ids to intersect with one patient's took
;; seconds). With one lookup, or none, there is nothing to choose.
(define count-limit 20000)
(define (clause-forms c clauses rtype)
  (define lookups (filter index-clause? clauses))
  (cond
    [(or (null? lookups) (null? (cdr lookups))) (map clause-sql clauses)]
    [else
     (define found
       (for/hasheq ([l (in-list lookups)])
         (values l (apply query-value c (string-append "SELECT COUNT(*) FROM (" (index-clause-ids l) " LIMIT ?)")
                          (append (clause-args/type l rtype) (list count-limit))))))
     ;; fewest first; among lookups that reach the limit, the kind that tends to leave fewest
     (define driver (argmin (lambda (l) (+ (* 10 (hash-ref found l)) (clause-rank l))) lookups))
     (define near (max 1000 (* 2 (hash-ref found driver))))
     (for/list ([cl (in-list clauses)])
       (cond [(eq? cl driver) (clause-sql cl)]
             [(and (index-clause? cl) (or (>= (hash-ref found cl) count-limit) (> (hash-ref found cl) near)))
              (clause-probe cl)]
             [else (clause-sql cl)]))]))

;; ---- _sort ------------------------------------------------------------------
;; A SortKey is (cons sql-expression (listof arg)): an ORDER BY term over the resource row `r`.
;; sort-keys : catalog (or/c string #f) -> (listof SortKey) | #f
;; `_sort`'s comma-separated names, `-name` descending: `_id` and `_lastUpdated` are columns, an
;; indexed parameter sorts by the smallest of its index values (a correlated subquery); any other
;; name makes the whole `_sort` undecidable (#f: ignored and reported)
(define (sort-keys catalog spec)
  (and spec
       (let ([keys (for/list ([name (in-list (string-split spec ","))]) (sort-key catalog (string-trim name)))])
         (and (andmap values keys) (pair? keys) keys))))
(define (sort-key catalog name0)
  (define desc? (string-prefix? name0 "-"))
  (define name (if desc? (substring name0 1) name0))
  (define dir (if desc? " DESC" ""))
  (define sp (findf (lambda (sp) (equal? (search-param-name sp) name)) catalog))
  (cond
    [(equal? name "_id") (cons (string-append "r.id" dir) '())]
    [(equal? name "_lastUpdated") (cons (string-append "r.last_updated" dir) '())]
    [(and sp (sort-column (search-param-kind sp)))
     => (lambda (col)
          (define table (table-of (search-param-kind sp)))
          (cons (format "(SELECT MIN(i.~a) FROM ~a i INDEXED BY ~a WHERE i.resource_type=r.resource_type AND i.resource_id=r.id AND i.param_name=?)~a"
                        col table (owner-index table) dir)
                (list name)))]
    [else #f]))
;; sort-column : Kind -> column | #f   the index column a kind orders by
(define (sort-column kind)
  (case kind
    [(token uri) "code"] [(reference) "target_id"] [(string) "value_norm"]
    [(date) "low"] [(number quantity) "value"] [else #f]))

;; ---- _include / _revinclude ----------------------------------------------------
;; Both follow the REFERENCE INDEX (so they need the reference parameter in the catalog at index
;; time, as search does). Values: `Source:param`, `Source:param:Target`, or `Source:*` (every
;; reference parameter); :iterate is not supported (ignored). Included resources already among the matches are not repeated.
(define (fhir-includes store rtype matches query-params)
  (define match-ids (for/list ([m (in-list matches)]) (hash-ref m 'id #f)))
  (define seen (make-hash (for/list ([id (in-list match-ids)]) (cons (cons rtype id) #t))))
  (define (fresh! t id) (and (not (hash-ref seen (cons t id) #f)) (hash-set! seen (cons t id) #t) #t))
  (define (spec v) (match (string-split v ":") [(list s p) (list s p #f)] [(list s p t) (list s p t)] [_ #f]))
  (call-with-store-connection store
    (lambda (c)
      (append*
       (for/list ([qp (in-list query-params)] #:when (member (car qp) '("_include" "_revinclude")))
         (match (spec (cdr qp))
           [#f '()]
           [(list source param target)
            (cond
              [(and (equal? (car qp) "_include") (equal? source rtype))
               (for*/list ([id (in-list match-ids)] #:when id
                           [row (in-list (apply query-rows c
                                                (string-append
                                                 "SELECT target_type, target_id FROM fhir_reference_index
                                                  WHERE resource_type=? AND resource_id=?"
                                                 (if (equal? param "*") "" " AND param_name=?")
                                                 (if target " AND target_type=?" ""))
                                                rtype id (append (if (equal? param "*") '() (list param))
                                                                 (if target (list target) '()))))]
                           #:when (string? (vector-ref row 0))
                           #:when (fresh! (vector-ref row 0) (vector-ref row 1))
                           [js (in-value (fhir-read store (vector-ref row 0) (vector-ref row 1)))]
                           #:when js)
                 js)]
              [(and (equal? (car qp) "_revinclude") (or (not target) (equal? target rtype)) (pair? match-ids))
               (for*/list ([raw (in-list (apply query-list c
                                                (string-append
                                                 ;; from the index to the resources (as every search clause is
                                                 ;; written: search-index's `exists-in`)
                                                 "SELECT json(r.resource) FROM fhir_resources r WHERE r.resource_type=? AND r.id IN
                                                  (SELECT x.resource_id FROM fhir_reference_index x WHERE x.resource_type=?"
                                                 (if (equal? param "*") "" " AND x.param_name=?")
                                                 " AND x.target_type=? AND x.target_id IN ("
                                                 (string-join (map (lambda (_) "?") match-ids) ",") "))")
                                                source source (append (if (equal? param "*") '() (list param))
                                                                      (list rtype) match-ids)))]
                           [js (in-value (fast-string->jsexpr raw))]
                           #:when (fresh! source (hash-ref js 'id #f)))
                 js)]
              [else '()])]))))))

;; ---- chained parameters ---------------------------------------------------------------------------
;; FHIR's chaining (search.html#chaining): `medication.code=…` on a MedicationRequest is the
;; requests whose `medication` reference names a resource that `code=…` finds; `subject:Patient.name`
;; names the target type when the reference may point at several. A chain is answered as the
;; search it means: the targets are searched (a chain within the chain the same way), and the
;; parameter becomes the reference to them (`medication=Medication/a,Medication/b`). A chain whose
;; first step is not a reference parameter, or whose rest the target does not search on, is left
;; as it was, and so reported as not applied.
(define chain-limit 5000)

;; unchained : store catalogs type query-params -> query-params
(define (unchained store sps rtype qps)
  (define catalog (hash-ref sps (string->symbol rtype) '()))
  (for/list ([qp (in-list qps)])
    (match (regexp-match #px"^([^.:]+)(?::([A-Z][A-Za-z]+))?[.](.+)$" (car qp))
      [(list _ ref target rest)
       (define sp (findf (lambda (sp) (equal? (search-param-name sp) ref)) catalog))
       (cond
         [(not (and sp (eq? (search-param-kind sp) 'reference))) qp]
         [else
          (define targets (if target (list target) (reference-target-types store rtype ref)))
          (define found
            (for/list ([t (in-list targets)])
              (define-values (rs ignored _total)
                (fhir-search/page store t (list (cons rest (cdr qp)) (cons "_count" (number->string (add1 chain-limit))))
                                  #:search-params sps))
              (cons ignored (for/list ([r (in-list rs)]) (format "~a/~a" t (hash-ref r 'id))))))
          (define refs (append-map cdr found))
          (cond
            ;; the target cannot be searched that way: not applied, and said so
            [(or (null? targets) (ormap (lambda (f) (pair? (car f))) found)) qp]
            [(> (length refs) chain-limit)
             (raise-user-error 'search "`~a=~a` finds more than ~a ~a: narrow it" (car qp) (cdr qp) chain-limit (string-join targets ", "))]
            ;; nothing found: a reference nothing has
            [else (cons ref (if (null? refs) (format "~a/-" (car targets)) (string-join refs ",")))])])]
      [_ qp])))

;; reference-target-types : store type param -> (listof type)   the types the stored references of
;; that parameter point at
(define (reference-target-types store rtype param)
  (call-with-store-connection store
    (lambda (c)
      (filter string? (query-list c "SELECT DISTINCT target_type FROM fhir_reference_index WHERE resource_type=? AND param_name=?"
                                  rtype param)))))

;; param->clause : catalog name value -> Clause | #f   (#f = ignore: unknown or unsupported)
(define (param->clause catalog full-name value)
  (define-values (name modifier)
    (match (regexp-match #px"^([^:]+)(?::(.+))?$" full-name)
      [(list _ n m) (values n m)] [#f (values full-name #f)]))
  (cond
    [(equal? name "_count") #f]
    [(equal? name "_id")
     (clause (string-append "r.id IN (" (string-join (map (lambda (_) "?") (string-split value ",")) ",") ")")
             (string-split value ","))]
    [(equal? name "_lastUpdated")
     ;; reads the row's own column (stored to the second, e.g. "…T10:00:00Z"): compare the
     ;; 19-character second-precision prefix of both sides
     (match (regexp-match #px"^(eq|ne|gt|lt|ge|le|sa|eb|ap)?(.+)$" value)
       [(list _ p v)
        (define rng (date-range v))
        (define lo (and rng (substring (car rng) 0 19)))
        (define hi (and rng (substring (cdr rng) 0 19)))
        (define col "substr(r.last_updated,1,19)")
        (and rng
             (case (string->symbol (or p "eq"))
               [(gt sa) (clause (string-append col " > ?") (list hi))]
               [(ge)    (clause (string-append col " >= ?") (list lo))]
               [(lt eb) (clause (string-append col " < ?") (list lo))]
               [(le)    (clause (string-append col " <= ?") (list hi))]
               [(ne)    (clause (string-append "NOT (" col " >= ? AND " col " <= ?)") (list lo hi))]
               [else    (clause (string-append col " >= ? AND " col " <= ?") (list lo hi))]))]
       [#f #f])]
    [(findf (lambda (sp) (equal? (search-param-name sp) name)) catalog)
     => (lambda (sp) (compile-param name (search-param-kind sp) modifier value))]
    [else #f]))

(module+ test
  (require rackunit racket/file (only-in fhir/r5/schemas))
  (define tmp (make-temporary-file "fhir-engine-~a.db"))
  (define store (open-fhir-store tmp))
  ;; create + read + meta stamping
  (define-values (rt id vid)
    (fhir-create! store (hasheq 'resourceType "Patient" 'gender "female"
                                'identifier (list (hasheq 'system "urn:mrn" 'value "123")))))
  (check-equal? (list rt vid) '("Patient" 1))
  (define read-back (fhir-read store "Patient" id))
  (check-equal? (hash-ref read-back 'gender) "female")
  (check-equal? (hash-ref (hash-ref read-back 'meta) 'versionId) "1")
  ;; update bumps version + history preserves both
  (check-equal? (fhir-update! store (hash-set read-back 'gender "male")) 2)
  (check-equal? (map (lambda (r) (hash-ref r 'gender)) (fhir-history store "Patient" id))
                '("male" "female"))
  ;; token + reference + date search
  (define-values (_o oid _v)
    (fhir-create! store (hasheq 'resourceType "Observation" 'status "final"
                                'code (hasheq 'coding (list (hasheq 'system "http://loinc.org" 'code "883-9")))
                                'subject (hasheq 'reference (string-append "Patient/" id)))))
  (check-equal? (length (fhir-search store "Observation" (list (cons "code" "http://loinc.org|883-9")))) 1)
  (check-equal? (length (fhir-search store "Observation" (list (cons "code" "http://loinc.org|999-9")))) 0)
  (check-equal? (length (fhir-search store "Observation" (list (cons "patient" (string-append "Patient/" id))))) 1)
  (check-equal? (length (fhir-search store "Observation" (list (cons "status" "final")
                                                               (cons "patient" (string-append "Patient/" id))))) 1)
  (check-equal? (length (fhir-search store "Patient" (list (cons "identifier" "urn:mrn|123")))) 1)
  (check-equal? (length (fhir-search store "Patient" (list (cons "_lastUpdated" "ge2000-01-01")))) 1)
  (check-equal? (length (fhir-search store "Patient" (list (cons "_lastUpdated" "lt2000-01-01")))) 0)
  ;; vread reaches into the immutable history; delete removes current + indexes but not history
  (check-equal? (hash-ref (fhir-vread store "Patient" id 1) 'gender) "female")
  (check-equal? (hash-ref (fhir-vread store "Patient" id 2) 'gender) "male")
  (check-false (fhir-vread store "Patient" id 3))
  (check-true (fhir-delete! store "Patient" id))
  (check-false (fhir-read store "Patient" id))
  (check-equal? (length (fhir-search store "Patient" (list (cons "identifier" "urn:mrn|123")))) 0)
  (check-equal? (length (fhir-history store "Patient" id)) 2)  ; history survives delete
  (check-false (fhir-delete! store "Patient" id))              ; second delete -> nothing to do
  ;; the delete is version 3 of its own: in the history's entries (not among the versions
  ;; written), its vread nothing, and a resource made again continues the chain after it
  (define entries (fhir-history-entries store "Patient" id))
  (check-equal? (length entries) 3)
  (check-true (deletion? (car entries)))
  (check-equal? (deletion-version-id (car entries)) 3)
  (check-equal? (deletion-type (car entries)) "Patient")
  (check-false (fhir-vread store "Patient" id 3))
  (check-true (fhir-version-deleted? store "Patient" id 3))
  (check-false (fhir-version-deleted? store "Patient" id 2))
  (check-equal? (fhir-update! store (hasheq 'resourceType "Patient" 'id id 'gender "other")) 4)
  (check-equal? (map (lambda (e) (if (deletion? e) 'deleted (hash-ref e 'gender))) (fhir-history-entries store "Patient" id))
                '("other" deleted "male" "female"))
  (check-equal? (length (fhir-history-entries store "Patient" #f)) (add1 (length (fhir-history-type store "Patient"))))
  (check-true (fhir-delete! store "Patient" id))   ; the tests below count what is stored

  ;; ---- type-driven search semantics: what must NOT match matters as much as what must ----
  (define cat
    (hash 'Patient (list (search-param "family" 'string "name.family")
                         (search-param "name" 'string "name")
                         (search-param "birthdate" 'date "birthDate")
                         (search-param "gender" 'token "gender")
                         (search-param "active" 'token "active"))
          'Observation (list (search-param "value-quantity" 'quantity "value.ofType(Quantity)")
                             (search-param "code" 'token "code")
                             (search-param "date" 'date "effective"))))
  (define (pat family given birth [extra (hasheq)])
    (define-values (_t i _v)
      (fhir-create! store (for/fold ([h (hasheq 'resourceType "Patient" 'birthDate birth
                                               'name (list (hasheq 'family family 'given (list given))))])
                                    ([(k v) (in-hash extra)]) (hash-set h k v))
                    #:search-params cat))
    i)
  (define chalmers (pat "Chalmers" "Peter" "1974-12-25" (hasheq 'gender "male" 'active #t)))
  (define marche (pat "du Marché" "Bénédicte" "1974" (hasheq 'gender "female")))
  (define windsor (pat "Windsor" "Charles" "1948-11-14"))
  (define (ids q) (sort (for/list ([js (in-list (fhir-search store "Patient" q #:search-params cat))])
                          (hash-ref js 'id)) string<?))
  (define (only . xs) (sort xs string<?))
  ;; string: case/accent-insensitive STARTS-WITH by default; :contains; :exact
  (check-equal? (ids '(("family" . "chal"))) (only chalmers))
  (check-equal? (ids '(("family" . "almers"))) '())                       ; not a prefix
  (check-equal? (ids '(("family:contains" . "almers"))) (only chalmers))
  (check-equal? (ids '(("family:exact" . "chalmers"))) '())               ; exact is case-sensitive
  (check-equal? (ids '(("family:exact" . "Chalmers"))) (only chalmers))
  (check-equal? (ids '(("name" . "benedicte"))) (only marche))            ; accents folded; given counts
  ;; token: comma = OR; :not; boolean tokens render as true/false
  (check-equal? (ids '(("gender" . "male,female"))) (only chalmers marche))
  (check-equal? (ids '(("gender:not" . "male"))) (only marche windsor))   ; :not includes the unset
  (check-equal? (ids '(("active" . "true"))) (only chalmers))
  ;; :missing
  (check-equal? (ids '(("gender:missing" . "true"))) (only windsor))
  (check-equal? (ids '(("gender:missing" . "false"))) (only chalmers marche))
  ;; date: implicit ranges and prefixes (du Marché's birthDate is the whole of 1974)
  (check-equal? (ids '(("birthdate" . "1974"))) (only chalmers marche))
  (check-equal? (ids '(("birthdate" . "1974-12-25"))) (only chalmers))    ; 1974 is not WITHIN that day
  (check-equal? (ids '(("birthdate" . "ap1974-12-25"))) (only chalmers marche)) ; but overlaps it
  (check-equal? (ids '(("birthdate" . "lt1950"))) (only windsor))
  (check-equal? (ids '(("birthdate" . "ge1974-06"))) (only chalmers marche))
  (check-equal? (ids '(("birthdate" . "sa1974"))) '())
  (check-equal? (ids '(("birthdate" . "eb1974"))) (only windsor))
  ;; AND across parameters; unknown parameters are ignored and reported
  (check-equal? (ids '(("gender" . "male") ("birthdate" . "1974"))) (only chalmers))
  (define-values (_r ignored)
    (fhir-search/ignored store "Patient" '(("nonsense" . "x") ("family:text" . "y")) #:search-params cat))
  (check-equal? ignored '("nonsense" "family:text"))
  ;; _id and _count
  (check-equal? (ids (list (cons "_id" (string-append chalmers "," windsor)))) (only chalmers windsor))
  (check-equal? (length (fhir-search store "Patient" '(("_count" . "1")) #:search-params cat)) 1)
  ;; a page, and the total of all matches (Bundle.total): three patients, one per page; a filter
  ;; narrows the total too; `_count=0` is the count alone; without paging the total is the length
  (define (page q) (call-with-values (lambda () (fhir-search/page store "Patient" q #:search-params cat))
                                     (lambda (rs ig total) (list (length rs) total))))
  (check-equal? (page '(("_count" . "1"))) '(1 3))
  (check-equal? (page '(("_count" . "1") ("_offset" . "2"))) '(1 3))
  (check-equal? (page '(("_count" . "2") ("_offset" . "2"))) '(1 3))
  (check-equal? (page '(("gender" . "male") ("_count" . "1"))) (list 1 (length (ids '(("gender" . "male"))))))
  (check-equal? (page '(("_count" . "0"))) '(0 3))
  (check-equal? (page '()) '(3 3))
  ;; quantity: precision-aware eq, prefixes, system|code
  (define-values (_q qid _qv)
    (fhir-create! store (hasheq 'resourceType "Observation" 'status "final" 'code (hasheq 'text "wt")
                                'valueQuantity (hasheq 'value 72.4 'system "http://unitsofmeasure.org" 'code "kg"))
                  #:search-params cat))
  (define (obs q) (length (fhir-search store "Observation" q #:search-params cat)))
  (check-equal? (obs '(("value-quantity" . "72.4|http://unitsofmeasure.org|kg"))) 1)
  (check-equal? (obs '(("value-quantity" . "72|http://unitsofmeasure.org|kg"))) 1)   ; 72 means [71.5,72.5)
  (check-equal? (obs '(("value-quantity" . "72.0|http://unitsofmeasure.org|kg"))) 0) ; [71.95,72.05)
  (check-equal? (obs '(("value-quantity" . "gt70||kg"))) 1)
  (check-equal? (obs '(("value-quantity" . "72.4||g"))) 0)
  ;; a token's :text — what the code is CALLED: a coding's display, its concept's text; anywhere in
  ;; the text, any case; kept once per code however many resources say it; with other parameters
  (define (lab code display text)
    (define-values (_t id _v)
      (fhir-create! store (hasheq 'resourceType "Observation" 'status "final"
                                  'code (hasheq 'coding (list (hasheq 'system "http://loinc.org" 'code code 'display display)) 'text text))
                    #:search-params cat))
    id)
  (define a1c (lab "4548-4" "Hemoglobin A1c/Hemoglobin.total in Blood" "HbA1c"))
  (define a1c-again (lab "4548-4" "Hemoglobin A1c/Hemoglobin.total in Blood" "HbA1c"))
  (define glucose (lab "2339-0" "Glucose [Mass/volume] in Blood" "Glucose"))
  (define (obs-ids q) (sort (map (lambda (r) (hash-ref r 'id)) (fhir-search store "Observation" q #:search-params cat)) string<?))
  (check-equal? (obs-ids '(("code:text" . "hemoglobin"))) (sort (list a1c a1c-again) string<?))
  (check-equal? (obs-ids '(("code:text" . "A1C"))) (sort (list a1c a1c-again) string<?) "the concept's text too, any case")
  (check-equal? (obs-ids '(("code:text" . "in blood"))) (sort (list a1c a1c-again glucose) string<?))
  (check-equal? (obs-ids '(("code:text" . "glucose,a1c"))) (sort (list a1c a1c-again glucose) string<?) "comma is OR")
  (check-equal? (obs-ids '(("code:text" . "100%"))) '() "a % in the words is a %")
  (check-equal? (obs-ids (list (cons "code:text" "blood") (cons "_id" glucose))) (list glucose))
  (let-values ([(rs ig total) (fhir-search/page store "Observation" '(("code:text" . "hemoglobin") ("_count" . "1")) #:search-params cat)])
    (check-equal? (list (length rs) ig total) '(1 () 2)))
  (check-equal? (call-with-store-connection store
                  (lambda (c) (query-value c "SELECT COUNT(*) FROM fhir_token_text WHERE code='4548-4' AND param_name='code'")))
                2 "one row per code and text (display, concept text), not per resource")
  ;; chaining: the requests whose medication `identifier` holds a name — the chain asked as the
  ;; search it means; a target type named; a chain the target cannot search is not applied
  (define cat2 (hash-set* cat
                          'Medication (list (search-param "identifier" 'token "identifier"))
                          'MedicationRequest (list (search-param "medication" 'reference "medication.reference")
                                                   (search-param "subject" 'reference "subject"))))
  (define (make! r) (let-values ([(_t id _v) (fhir-create! store r #:search-params cat2)]) id))
  (define hep (make! (hasheq 'resourceType "Medication" 'identifier (list (hasheq 'system "urn:name" 'value "Heparin")))))
  (define asp (make! (hasheq 'resourceType "Medication" 'identifier (list (hasheq 'system "urn:name" 'value "Aspirin")))))
  (define (order m) (make! (hasheq 'resourceType "MedicationRequest" 'status "active" 'intent "order"
                                   'medication (hasheq 'reference (hasheq 'reference (string-append "Medication/" m))))))
  (define o1 (order hep)) (define o2 (order hep)) (define _o3 (order asp))
  (define (mr q) (call-with-values (lambda () (fhir-search/page store "MedicationRequest" q #:search-params cat2))
                                   (lambda (rs ig total) (list (sort (map (lambda (r) (hash-ref r 'id)) rs) string<?) ig))))
  (check-equal? (mr '(("medication.identifier" . "urn:name|Heparin"))) (list (sort (list o1 o2) string<?) '()))
  (check-equal? (mr '(("medication:Medication.identifier" . "Heparin"))) (list (sort (list o1 o2) string<?) '()))
  (check-equal? (mr '(("medication.identifier" . "Nothing"))) (list '() '()) "a chain that finds nothing finds nothing")
  (check-equal? (cadr (mr '(("medication.nope" . "x")))) '("medication.nope") "the target does not search on it")
  (check-equal? (cadr (mr '(("status.code" . "x")))) '("status.code") "not a reference")
  (close-fhir-store store)
  (delete-file tmp))
