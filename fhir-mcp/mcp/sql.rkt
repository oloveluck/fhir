#lang racket/base

;;; sql.rkt — SQL over tables of FHIR data: the analysis step after a ViewDefinition has flattened
;;; resources into rows. The tables live in an in-memory SQLite database made for the one query and
;;; dropped after it; only a reading statement runs (SELECT, WITH or VALUES), so nothing is written
;;; anywhere. Over a FHIR store (#:database, fhir-server's SQLite file) the query runs on a READ-ONLY
;;; connection to the store itself: the tables become TEMP tables there, and every resource type
;;; stored is a TEMP view `"<Type>"(id, versionId, lastUpdated, resource)`, plus `resources(type, …)`
;;; and `history(type, id, versionId, lastUpdated, resource)` (every version ever written),
;;; whose `resource` is the stored JSONB — `resource ->> '$.gender'`, `json_each(resource, '$.name')`.
;;; A JSONB cell in the answer is rendered as its JSON text.
;;;
;;; A Table is (table columns rows): columns (listof string), rows (listof (hash column-symbol ->
;;; jsexpr)). A cell that is a JSON array or object (a collection column) is stored as its JSON text,
;;; a boolean as 1/0, null as NULL. Tables are given as thunks, so only the ones a query names are
;;; computed. A thunk may answer a Kept table instead — (kept file name columns), rows already
;;; written to table `name` of the SQLite file `file` (view-cache.rkt keeps a view's rows between
;;; calls): it is attached read-only and read in place, nothing loaded. Or a Defined table —
;;; (defined sql): a reading statement over other tables, which becomes a TEMP view of that name
;;; after the tables IT names are there (a workspace's `<name>.sql` file: a join of views under the
;;; column names a schema asks for).

(require racket/contract racket/list racket/string racket/file racket/match racket/promise json racket/lazy-require racket/runtime-path
         (for-syntax racket/base) (only-in fhir/suggest did-you-mean)
         (only-in fhir/serialize/fast-json fast-string->jsexpr fast-bytes->jsexpr fast-read-json))

(provide
 (struct-out table) (struct-out kept) (struct-out defined)
 (contract-out [reading? (-> string? boolean?)] [statement (-> string? string?)])
 (contract-out
  ;; cell-in : jsexpr -> sql value   how a cell is written (a collection as its JSON text, a boolean 1/0)
  [cell-in (-> any/c any/c)]
  ;; sql-query : sql (hash name -> (-> table)) [#:database store-file] [#:beside owner] -> table
  ;; the statement's answer. `owner` (a value that lives as long as the tables' data: a data
  ;; source) keeps the tables marked lasting in one database for it, between statements.
  [sql-query (->* (string? (hash/c string? procedure?)) (#:database (or/c path-string? #f) #:beside any/c) table?)]
  ;; lasting! : table -> table   the table will not change while its data lives (a view's rows over
  ;; data given in memory): SQL may keep it loaded
  [lasting! (-> table? table?)]
  ;; tables-named : sql (listof name) -> (listof name)   the names the statement mentions
  [tables-named (-> string? (listof string?) (listof string?))]
  ;; current-sql-parameters : the values of the statement's `:name` parameters, in the order they
  ;; first stand (SQLite numbers them so)
  [current-sql-parameters (parameter/c list?)]
  ;; history-resources : store-file type -> (listof jsexpr)   every version of every resource of the
  ;; type, oldest first (meta.versionId says which), read-only
  [history-resources (-> path-string? string? (listof hash?))]))

;; The database library is loaded when a statement is first run: it is a quarter of what a process
;; loads before its first answer, and a process that is asked FHIRPath or to validate never needs it.
(lazy-require [db (sqlite3-connect disconnect query query-exec query-list query-rows query-value prepare
                   rows-result-headers rows-result-rows sql-null? exn:fail:sql? exn:fail:sql-info)])
(define-runtime-module-path-index db-module 'db)
;; null-cell : -> sql-null   SQL's NULL (a value of the library's, so asked of it)
(define (null-cell) (dynamic-require db-module 'sql-null))

;; written-only : connection keyword-text -> string   the condition that leaves out the versions
;; deletes made (fhir-server keeps a delete as a version of its own, with no resource), for a store
;; whose history has that column
(define (written-only c joiner)
  (if (member "deleted" (query-list c "SELECT name FROM pragma_table_info('fhir_history')"))
      (string-append joiner " deleted = 0")
      ""))

(define (history-resources store type)
  (define c (sqlite3-connect #:database store #:mode 'read-only))
  (dynamic-wind void
                (lambda () (for/list ([t (in-list (query-list c (format "SELECT json(resource) FROM fhir_history WHERE resource_type = ?~a ORDER BY id, version_id" (written-only c " AND")) type))])
                             (fast-string->jsexpr t)))
                (lambda () (disconnect c))))

(struct table (columns rows) #:transparent)
;; A Kept is (kept file name columns): a table already written to table `name` of SQLite file `file`
(struct kept (file name columns) #:transparent)
;; A Defined is (defined sql): the table a reading statement over other tables answers
(struct defined (sql) #:transparent)

;; tables-named : sql (listof name) -> (listof name)   the names that occur in the statement as a
;; word of their own, in any case. A name of letters, digits and underscores is looked up among
;; the statement's words, read once (a workspace of fifteen tables and the store's views is asked
;; about sixty names for every statement and every table defined by one: a regular expression
;; compiled and run for each was a sixth of a statement's time); any other name by its pattern.
(define (tables-named sql names)
  (define words (delay (for/hash ([w (in-list (regexp-match* #px"[A-Za-z0-9_]+" sql))]) (values (string-downcase w) #t))))
  (for/list ([n (in-list names)]
             #:when (if (regexp-match? #px"^[A-Za-z0-9_]+$" n)
                        (hash-ref (force words) (string-downcase n) #f)
                        (regexp-match? (pregexp (string-append "(?i:(?<![A-Za-z0-9_])\"?" (regexp-quote n) "\"?(?![A-Za-z0-9_]))")) sql)))
    n))

;; tables-read : sql (listof name) -> (listof name)   those named as a table: after FROM, JOIN or a
;; comma in a FROM list
(define (tables-read sql names)
  (for/list ([n (in-list names)]
             #:when (regexp-match? (pregexp (string-append "(?i:(?:\\bfrom|\\bjoin|,)\\s+\"?" (regexp-quote n) "\"?(?![A-Za-z0-9_]))")) sql))
    n))

;; statement : sql -> sql   the statement without the `-- …` comment lines that lead it (a guide's
;; block names itself with one) and without a closing `;`
(define (statement sql)
  (string-trim (regexp-replace #px";\\s*$" (string-trim (regexp-replace #px"^(?:\\s*--[^\n]*\n)+" sql "")) "")))

;; reading? : sql -> boolean   one statement that reads
(define (reading? sql)
  (define s (statement sql))
  (and (regexp-match? #px"(?i:^(select|with|values)\\b)" s)
       (not (regexp-match? #px";" (regexp-replace* #px"'(?:[^']|'')*'" s "")))))

;; ---- tables kept loaded --------------------------------------------------------------------
;; A statement's tables live in a database made for it: 5,000 rows are written to it in 25 ms, for
;; a statement SQLite then answers in one. Data given in memory does not change, and neither do a
;; view's rows over it (a Lasting table): for an owner — the data source — such tables are loaded
;; once into a database that lives as long as it, and a statement that reads nothing but them is
;; run there. A table of the same name that is another table (a view's text changed) replaces it.
(define lasting (make-weak-hasheq))               ; table -> #t
(define (lasting! t) (hash-set! lasting t #t) t)
(define (lasting? t) (and (table? t) (hash-ref lasting t #f)))
;; A Beside is (beside connection loaded): the database kept for an owner, and what it holds
;; (name in lower case -> the table loaded under it)
(struct beside (connection loaded))
(define besides (make-weak-hasheq))               ; owner -> Beside
(define wills (make-will-executor))
(define (beside-of owner)
  (let loop () (when (will-try-execute wills) (loop)))    ; the databases of owners that are gone
  (or (hash-ref besides owner #f)
      (let ([b (beside (sqlite3-connect #:database 'memory) (make-hash))])
        (hash-set! besides owner b)
        (will-register wills owner (let ([c (beside-connection b)]) (lambda (_) (disconnect c))))
        b)))

;; lasting-answer : sql (hash name -> (-> table)) owner -> table | #f   the statement run in the
;; owner's database, when every table it names is a lasting one (else #f: the usual way)
(define (lasting-answer sql tables owner)
  (define names (tables-named sql (hash-keys tables)))
  (define read (for/list ([n (in-list names)]) (cons n ((hash-ref tables n)))))
  (cond
    [(or (null? read) (not (andmap (lambda (r) (lasting? (cdr r))) read))) #f]
    [else
     (define b (beside-of owner))
     (define c (beside-connection b))
     (for ([r (in-list read)])
       (define key (string-downcase (car r)))
       (define held (hash-ref (beside-loaded b) key #f))
       (unless (and held (eq? (cdr held) (cdr r)))
         (when held (query-exec c (format "DROP TABLE ~a" (q (car held)))))
         (hash-remove! (beside-loaded b) key)
         (load-table! c (car r) (cdr r))
         (hash-set! (beside-loaded b) key r)))
     (answer-of c sql (tables-read sql names))]))

;; answer-of : connection sql (listof name) -> table   the statement's rows, a failure said with
;; the columns of the tables it reads
(define (answer-of c sql named)
  (define r (with-handlers ([exn:fail:sql? (lambda (e) (raise-user-error 'sql (with-columns (sql-message e) c named)))])
              (apply query c (statement sql) (map cell-in (current-sql-parameters)))))
  (define cols (for/list ([h (in-list (rows-result-headers r))]) (cdr (assq 'name h))))
  (table cols
         (for/list ([v (in-list (rows-result-rows r))])
           (for/hasheq ([col (in-list cols)] [x (in-vector v)]) (values (string->symbol col) (cell-out x c))))))

(define current-sql-parameters (make-parameter '()))

(define (sql-query sql tables #:database [store #f] #:beside [owner #f])
  (unless (reading? sql)
    (raise-user-error 'sql "one SELECT (or WITH … SELECT) statement over the views' tables"))
  (or (and owner (not store) (lasting-answer sql tables owner))
      (sql-query/fresh sql tables store)))

;; sql-query/fresh : sql tables store|#f -> table   in a database made for the statement
(define (sql-query/fresh sql tables store)
  (define c (if store (sqlite3-connect #:database store #:mode 'read-only) (sqlite3-connect #:database 'memory)))
  (dynamic-wind
   void
   (lambda ()
     ;; the store's own views (a resource type, `resources`, `history`, the search indexes): each
     ;; made when a statement names it, as a table is
     (define stored (if store (store-views c (hash-keys tables)) (hash)))
     (define types (hash-keys stored))
     (define names (tables-named sql (hash-keys tables)))
     (when (and (null? names) (null? (tables-named sql types)))
       (raise-user-error 'sql (format "the statement names none of the tables: ~a" (string-join (sort (append (hash-keys tables) types) string<?) ", "))))
     (define made-views (make-hash))
     (define (ensure-stored! body)
       (for ([n (in-list (tables-named body types))] #:unless (hash-ref made-views n #f))
         (hash-set! made-views n #t)
         (query-exec c (hash-ref stored n))))
     (ensure-stored! sql)
     (define attached (make-hash))                       ; file -> schema name
     ;; ensure! : name -> void   the table is there, made once; a Defined one after the tables its
     ;; statement names (two that name each other are SQLite's to refuse)
     (define made (make-hash))
     (define (ensure! n)
       (unless (hash-ref made n #f)
         (hash-set! made n #t)
         (match ((hash-ref tables n))
           [(kept file name cols) (view-kept! c n file name cols attached)]
           [(defined body)
            (unless (reading? body)
              (raise-user-error 'sql (format "the table ~a is defined by one SELECT (or WITH … SELECT) statement" n)))
            (for-each ensure! (tables-named body (remove n (hash-keys tables))))
            (ensure-stored! body)
            (with-handlers ([exn:fail:sql? (lambda (e) (raise-user-error 'sql (format "in the table ~a: ~a" n (sql-message e))))])
              (query-exec c (format "CREATE TEMP VIEW ~a AS ~a" (q n) (statement body))))]
           [t (load-table! c n t #:temp? (and store #t))])))
     (for-each ensure! names)
     ;; the tables the statement reads (after FROM or JOIN): a column named `patient` is not the
     ;; `Patient` table (SQL names ignore case), so a column hint listed a table never named
     (define named (tables-read sql (remove-duplicates (append names (tables-named sql types)))))
     (answer-of c sql named))
   (lambda () (disconnect c))))

;; with-columns : message connection tables -> message   a column SQLite does not know is said with
;; the nearest one and each named table's columns (`no such column: gendr (did you mean `gender`?;
;; patients: id, gender)`): a reader cannot otherwise see a view's columns
(define (with-columns msg c tables)
  (define m (regexp-match #px"^no such column: (?:[A-Za-z_][A-Za-z0-9_]*[.])?\"?([^\" ]+)\"?" msg))
  (cond
    [(not m) msg]
    [else
     (define cols (for/list ([t (in-list tables)])
                    (cons t (with-handlers ([exn:fail? (lambda (_) '())])
                              (map (lambda (v) (vector-ref v 1)) (query-rows c (format "PRAGMA table_info(~a)" (q t))))))))
     (define all (remove-duplicates (append-map cdr cols)))
     (format "~a~a~a" msg (did-you-mean (cadr m) all)
             (let ([listed (filter (lambda (tc) (pair? (cdr tc))) cols)])
               (if (null? listed) ""
                   (format " (~a)" (string-join (for/list ([tc (in-list listed)]) (format "~a: ~a" (car tc) (string-join (cdr tc) ", "))) "; ")))))]))

(define (sql-message e)
  (define info (exn:fail:sql-info e))
  (or (let ([m (assq 'message info)]) (and m (cdr m))) (exn-message e)))

;; store-views : connection (listof taken-name) -> (hash name -> sql)   the views a store offers,
;; each with the statement that makes it (a TEMP view): one per resource type in the store, and
;; `resources`, `history` and the search indexes — unless a table of the same name, any case, is
;; given. None is made here: a statement names a few of some twenty, and making them all was a
;; fifth of a statement's time.
(define (store-views c taken)
  (define taken-names (for/hash ([n (in-list taken)]) (values (string-downcase n) #t)))
  (define (free? n) (not (hash-ref taken-names (string-downcase n) #f)))
  (define stored (query-list c "SELECT name FROM main.sqlite_master WHERE type='table'"))
  (for/hash ([view (in-list
                    (append
                     (for/list ([t (in-list (resource-types c))])
                       (cons t (format "CREATE TEMP VIEW ~a AS SELECT id, version_id AS versionId, last_updated AS lastUpdated, resource FROM main.fhir_resources WHERE resource_type = '~a'"
                                       (q t) (string-replace t "'" "''"))))
                     (list (cons "resources" "CREATE TEMP VIEW resources AS SELECT resource_type AS type, id, version_id AS versionId, last_updated AS lastUpdated, resource FROM main.fhir_resources")
                           ;; every version of every resource, the current one included: what changed, when
                           (cons "history" (format "CREATE TEMP VIEW history AS SELECT resource_type AS type, id, version_id AS versionId, last_updated AS lastUpdated, resource FROM main.fhir_history~a" (written-only c " WHERE"))))
                     ;; the search indexes (index-views): a row per resource and value of a search parameter
                     (for/list ([v (in-list index-views)] #:when (member (cadr v) stored))
                       (cons (car v) (format "CREATE TEMP VIEW ~a AS SELECT ~a FROM main.~a" (car v) (caddr v) (cadr v))))))]
             #:when (free? (car view)))
    (values (car view) (cdr view))))

;; resource-types : connection -> (listof string)   the types a store holds, in order. Asked of the
;; primary key one type at a time (the least type above the last): `SELECT DISTINCT resource_type`
;; reads every row's entry, 930,000 of them for a hospital's data.
(define (resource-types c)
  (query-list c (string-append
                 "WITH RECURSIVE t(x) AS (SELECT min(resource_type) FROM main.fhir_resources"
                 " UNION ALL SELECT (SELECT min(resource_type) FROM main.fhir_resources WHERE resource_type > x) FROM t WHERE x IS NOT NULL)"
                 " SELECT x FROM t WHERE x IS NOT NULL")))

;; index-views : (listof (list view table columns))   the store's search indexes as tables. The
;; store keeps, for every resource and search parameter, the values the parameter reads: finding
;; "this patient's observations" in them is a lookup, where a filter on the JSON
;; (`resource ->> '$.subject.reference' = …`) reads every resource of the type. `type` and `id`
;; are the resource's, `param` the search parameter's name.
;;   refs       (type, id, param, target_type, target_id)   references: who or what it points at
;;   tokens     (type, id, param, system, code)             codes, identifiers, statuses
;;   dates      (type, id, param, low, high, local_low, local_high)
;;                                                           a date as the range it means: in UTC, and
;;                                                           by the clock it was written on
;;   quantities (type, id, param, value, system, code)      a quantity's number and unit
;;   numbers    (type, id, param, value)
;;   strings    (type, id, param, value, folded)            names and addresses (folded: lower case, no accents)
;;   token_text (type, param, system, code, text)           what each code is called, once per code
(define index-views
  '(("refs" "fhir_reference_index" "resource_type AS type, resource_id AS id, param_name AS param, target_type, target_id")
    ("tokens" "fhir_token_index" "resource_type AS type, resource_id AS id, param_name AS param, system, code")
    ("dates" "fhir_date_index" "resource_type AS type, resource_id AS id, param_name AS param, low, high, COALESCE(local_low, low) AS local_low, COALESCE(local_high, high) AS local_high")
    ("quantities" "fhir_quantity_index" "resource_type AS type, resource_id AS id, param_name AS param, value, system, code")
    ("numbers" "fhir_number_index" "resource_type AS type, resource_id AS id, param_name AS param, value")
    ("strings" "fhir_string_index" "resource_type AS type, resource_id AS id, param_name AS param, value_exact AS value, value_norm AS folded")
    ("token_text" "fhir_token_text" "resource_type AS type, param_name AS param, system, code, text")))
(define (q s) (string-append "\"" (string-replace s "\"" "\"\"") "\""))

;; view-kept! : connection name file table-name columns attached -> void   a TEMP view `name` over a
;; table of another SQLite file, attached once (read-only when the connection is: a store's is)
(define (view-kept! c name file tbl cols attached)
  (define schema
    (hash-ref! attached file
               (lambda ()
                 (define s (format "kept~a" (hash-count attached)))
                 (query-exec c (format "ATTACH DATABASE ? AS ~a" s) (path->string (path->complete-path file)))
                 s)))
  (query-exec c (format "CREATE TEMP VIEW ~a AS SELECT ~a FROM ~a.~a" (q name)
                        (if (null? cols) "*" (string-join (map q cols) ", ")) schema (q tbl))))

;; load-table! : connection name table [#:temp?] -> void
(define (load-table! c name t #:temp? [temp? #f])
  (define cols (table-columns t))
  (query-exec c (format "CREATE ~aTABLE ~a (~a)" (if temp? "TEMP " "") (q name) (string-join (map q cols) ", ")))
  (unless (null? cols)
    (define insert (prepare c (format "INSERT INTO ~a VALUES (~a)" (q name) (string-join (map (lambda (_) "?") cols) ", "))))
    (query-exec c "BEGIN")
    (for ([row (in-list (table-rows t))])
      (apply query-exec c insert (for/list ([col (in-list cols)]) (cell-in (hash-ref row (string->symbol col) 'null)))))
    (query-exec c "COMMIT")))

;; cell-in : jsexpr -> sql value ; cell-out : sql value -> jsexpr
(define (cell-in v)
  (cond [(eq? v 'null) (null-cell)]
        [(eq? v #t) 1] [(eq? v #f) 0]
        [(or (string? v) (exact-integer? v)) v]
        [(real? v) (exact->inexact v)]
        [else (jsexpr->string v)]))
;; a blob is a JSONB value (a stored resource, or a part of one), rendered as JSON; any other blob as text
(define (cell-out x c)
  (cond [(sql-null? x) 'null]
        [(and (real? x) (inexact? x) (= x (round x)) (< (abs x) 1e15)) (inexact->exact x)]
        [(real? x) x]
        [(string? x) x]
        [(bytes? x) (with-handlers ([exn:fail? (lambda (_) (bytes->string/utf-8 x #\?))])
                      (string->jsexpr (query-value c "SELECT json(?)" x)))]
        [else (format "~a" x)]))

(module+ test
  (require rackunit)
  ;; a column named like a table is not that table (the hint listed Patient's columns for `patient`)
  (check-true (reading? "-- bp-summary\nSELECT 1"))
  (check-false (reading? "-- x\nDELETE FROM t"))
  (check-equal? (tables-read "SELECT patient, avg(systolc) FROM bp GROUP BY patient" '("bp" "Patient")) '("bp"))
  (check-equal? (tables-read "SELECT * FROM a JOIN \"Patient\" p ON p.id = a.x, b" '("a" "Patient" "b")) '("a" "Patient" "b"))
  (define patients (table '("id" "gender" "birth")
                          (list (hasheq 'id "a" 'gender "female" 'birth "1960-01-01")
                                (hasheq 'id "b" 'gender "male" 'birth "1990-01-01")
                                (hasheq 'id "c" 'gender "female" 'birth 'null))))
  (define a1c (table '("patient" "value" "codes")
                     (list (hasheq 'patient "a" 'value 6.2 'codes '("4548-4"))
                           (hasheq 'patient "a" 'value 7.0 'codes '("4548-4"))
                           (hasheq 'patient "b" 'value 9.1 'codes '("4548-4" "x")))))
  (define calls 0)
  (define tables (hash "patients" (lambda () patients) "a1c" (lambda () a1c)
                       "unused" (lambda () (set! calls (add1 calls)) patients)))
  ;; group, join, aggregate: the answer is a table
  (check-equal? (sql-query "SELECT gender, count(*) AS n FROM patients GROUP BY gender ORDER BY gender" tables)
                (table '("gender" "n") (list (hasheq 'gender "female" 'n 2) (hasheq 'gender "male" 'n 1))))
  (check-equal? (table-rows (sql-query "select p.gender, round(avg(v.value), 2) as mean from a1c v join patients p on p.id = v.patient group by p.gender order by mean;" tables))
                (list (hasheq 'gender "female" 'mean 6.6) (hasheq 'gender "male" 'mean 9.1)))
  ;; a collection column is its JSON text (SQLite's json functions read it); null is NULL
  (check-equal? (table-rows (sql-query "SELECT count(*) AS n FROM a1c, json_each(a1c.codes) WHERE json_each.value = 'x'" tables))
                (list (hasheq 'n 1)))
  (check-equal? (table-rows (sql-query "SELECT id FROM patients WHERE birth IS NULL" tables)) (list (hasheq 'id "c")))
  (check-equal? calls 0)                                                      ; only the named tables
  ;; only one reading statement; errors in SQLite's words
  (check-exn #rx"one SELECT" (lambda () (sql-query "DELETE FROM patients" tables)))
  (check-exn #rx"one SELECT" (lambda () (sql-query "SELECT 1 FROM patients; ATTACH 'x.db' AS x" tables)))
  (check-exn #rx"one SELECT" (lambda () (sql-query "ATTACH DATABASE 'x.db' AS x" tables)))
  (check-exn #rx"no such column: gendr [(]did you mean `gender`[?][)] [(]patients: [^)]*gender" (lambda () (sql-query "SELECT gendr FROM patients" tables)))
  (check-exn #rx"names none of the tables: a1c, patients, unused" (lambda () (sql-query "SELECT 1" tables)))
  ;; tables that last are kept loaded beside their owner: the same answers, each table written once
  (let ()
    (define owner (list 'data))
    (define loads 0)
    (define people (lasting! (table '("id" "gender") (list (hasheq 'id "a" 'gender "female") (hasheq 'id "b" 'gender "male")))))
    (define (kept-tables) (hash "people" (lambda () (set! loads (add1 loads)) people) "a1c" (lambda () a1c)))
    (define count "SELECT gender, count(*) AS n FROM people GROUP BY gender ORDER BY gender")
    (define plain (sql-query count (kept-tables)))
    (check-equal? (sql-query count (kept-tables) #:beside owner) plain)
    (check-equal? (sql-query count (kept-tables) #:beside owner) plain)
    (check-equal? (hash-count (beside-loaded (hash-ref besides owner))) 1)
    ;; in any case, and under an alias
    (check-equal? (table-rows (sql-query "select count(*) as n from PEOPLE p where p.gender = 'male'" (kept-tables) #:beside owner)) (list (hasheq 'n 1)))
    ;; a statement that reads another table too is answered the usual way (and the same)
    (check-equal? (table-rows (sql-query "SELECT count(*) AS n FROM people p JOIN a1c v ON v.patient = p.id" (kept-tables) #:beside owner)) (list (hasheq 'n 3)))
    ;; another table under the name (a view whose text changed) replaces the one loaded
    (define fewer (lasting! (table '("id" "gender") (list (hasheq 'id "z" 'gender "female")))))
    (check-equal? (table-rows (sql-query count (hash "people" (lambda () fewer)) #:beside owner)) (list (hasheq 'gender "female" 'n 1)))
    (check-equal? (sql-query count (kept-tables) #:beside owner) plain)
    ;; a mistake is said as ever, and the database goes on
    (check-exn #rx"no such column: gendr [(]did you mean `gender`[?][)] [(]people: id, gender" (lambda () (sql-query "SELECT gendr FROM people" (kept-tables) #:beside owner)))
    (check-equal? (sql-query count (kept-tables) #:beside owner) plain)
    ;; an owner has its own tables
    (check-equal? (table-rows (sql-query count (hash "people" (lambda () fewer)) #:beside (list 'other))) (list (hasheq 'gender "female" 'n 1)))
    (check-equal? (sql-query count (kept-tables) #:beside owner) plain))
  (check-equal? (tables-named "select * from \"a1c\" join patients" '("a1c" "patients" "pat")) '("a1c" "patients"))
  ;; over a store: a view per resource type, the resource as JSONB read in place; tables beside it;
  ;; the store is never written
  (define db (make-temporary-file "sql-store-~a.db"))
  (let ([w (sqlite3-connect #:database db)])
    (query-exec w "CREATE TABLE fhir_resources (resource_type TEXT, id TEXT, version_id INTEGER, last_updated TEXT, resource BLOB)")
    (query-exec w "CREATE TABLE fhir_history (resource_type TEXT, id TEXT, version_id INTEGER, last_updated TEXT, resource BLOB)")
    (for ([r (list "{\"resourceType\":\"Patient\",\"id\":\"a\",\"gender\":\"female\",\"name\":[{\"family\":\"Ng\"}]}"
                   "{\"resourceType\":\"Patient\",\"id\":\"b\",\"gender\":\"male\"}")])
      (query-exec w "INSERT INTO fhir_resources VALUES ('Patient', json_extract(?, '$.id'), 1, '2025-01-01', jsonb(?))" r r))
    (disconnect w))
  (check-equal? (table-rows (sql-query "SELECT resource ->> '$.gender' AS g, count(*) AS n FROM Patient GROUP BY g ORDER BY g" (hash) #:database db))
                (list (hasheq 'g "female" 'n 1) (hasheq 'g "male" 'n 1)))
  (check-equal? (table-rows (sql-query "SELECT p.id, a.value FROM Patient p JOIN a1c a ON a.patient = p.id WHERE a.value > 7" tables #:database db))
                (list (hasheq 'id "b" 'value 9.1)))
  (check-equal? (table-rows (sql-query "SELECT resource -> '$.name' AS names FROM resources WHERE id = 'a'" (hash) #:database db))
                (list (hasheq 'names "[{\"family\":\"Ng\"}]")))
  (check-equal? (table-rows (sql-query "SELECT resource FROM Patient WHERE id = 'b'" (hash) #:database db))
                (list (hasheq 'resource (hasheq 'resourceType "Patient" 'id "b" 'gender "male"))))
  (check-exn #rx"names none of the tables: Patient, history, resources" (lambda () (sql-query "SELECT 1" (hash) #:database db)))
  ;; a store whose history keeps deletes as versions: `history` is the versions written
  (define db2 (make-temporary-file "sql-store-~a.db"))
  (let ([w (sqlite3-connect #:database db2)])
    (query-exec w "CREATE TABLE fhir_resources (resource_type TEXT, id TEXT, version_id INTEGER, last_updated TEXT, resource BLOB)")
    (query-exec w "CREATE TABLE fhir_history (resource_type TEXT, id TEXT, version_id INTEGER, last_updated TEXT, resource BLOB, deleted INTEGER NOT NULL DEFAULT 0)")
    (query-exec w "INSERT INTO fhir_history VALUES ('Patient', 'a', 1, '2025-01-01', jsonb('{\"resourceType\":\"Patient\",\"id\":\"a\",\"gender\":\"female\"}'), 0)")
    (query-exec w "INSERT INTO fhir_history VALUES ('Patient', 'a', 2, '2025-01-02', jsonb('{\"resourceType\":\"Patient\",\"id\":\"a\"}'), 1)")
    (disconnect w))
  (check-equal? (table-rows (sql-query "SELECT versionId FROM history" (hash) #:database db2)) (list (hasheq 'versionId 1)))
  (check-equal? (length (history-resources db2 "Patient")) 1)
  (delete-file db2)
  ;; the store's views are made when a statement names them: by the statement, or by the statement
  ;; of a table it reads; a table of a store view's name (any case) stands in its place
  (check-equal? (table-rows (sql-query "SELECT n FROM women" (hash "women" (lambda () (defined "SELECT count(*) AS n FROM patient WHERE resource ->> '$.gender' = 'female'")))
                                       #:database db))
                (list (hasheq 'n 1)))
  (check-equal? (table-rows (sql-query "SELECT count(*) AS n FROM Patient" (hash "patient" (lambda () patients)) #:database db))
                (list (hasheq 'n 3)) "the table given, not the store's type")
  (let ([c (sqlite3-connect #:database db #:mode 'read-only)])
    (check-equal? (resource-types c) '("Patient"))
    (check-equal? (sort (hash-keys (store-views c '())) string<?) '("Patient" "history" "resources"))
    (check-equal? (sort (hash-keys (store-views c '("PATIENT" "x"))) string<?) '("history" "resources"))
    (disconnect c))
  (delete-file db)
  ;; a name is found as a word of its own, in any case, quoted or not: the pattern each name was
  ;; looked for by, held to here over names and statements of every shape
  (define (by-pattern sql names)
    (for/list ([n (in-list names)]
               #:when (regexp-match? (pregexp (string-append "(?i:(?<![A-Za-z0-9_])\"?" (regexp-quote n) "\"?(?![A-Za-z0-9_]))")) sql))
      n))
  (for* ([sql (in-list '("SELECT * FROM Patient p JOIN \"a1c\" ON x" "select patients.id from PATIENTS, r1" "SELECT 'a1c' FROM x_a1c"
                         "SELECT a1c_value FROM bp WHERE note = 'see patient'" "SELECT * FROM a.b JOIN \"my-view\"" ""))])
    (define names '("Patient" "patients" "a1c" "bp" "r1" "x" "my-view" "a.b" "b" "value"))
    (check-equal? (tables-named sql names) (by-pattern sql names) sql)))
