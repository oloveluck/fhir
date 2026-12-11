#lang racket/base

;;; bulk.rkt — many resources written as a stream: what a bulk load (.ndjson) does.
;;;
;;; Writing one resource is four pieces of work: read its JSON, stamp its meta and write it out as
;;; the text the store keeps, extract its index rows (a typed parse and a FHIRPath evaluation per
;;; search parameter), and the SQL. So the lines of a file go to a pool of worker processes in
;;; chunks, kept for the whole load (fhir/parallel's pool) and told the search catalogue once.
;;;
;;; A worker does ALL FOUR for a chunk of new resources: it writes them and their index rows into
;;; a small SQLite file of its own (a Shard), and this process copies the shard's tables into the
;;; store — SQLite to SQLite, no row passing through Racket. What crosses back from a worker is
;;; a file's name. (When the workers handed back the prepared resources instead, 102 MB of them
;;; for 61,000 resources, this process spent 3.4 s reading them and 7 s binding them to
;;; statements: the one process that writes was busy for 10 of a load's 14 seconds.)
;;;
;;; A shard holds version 1 of each of its resources, so it is copied only when none of them is
;;; stored yet and none comes twice in it. Otherwise that chunk is PREPARED by a worker — everything
;;; but the SQL — and written here statement by statement (`write-prepared!`: the version looked
;;; up, the text stamped again, the old index rows replaced), and so is the rest of the load: a
;;; load that meets one stored resource is most likely a load of stored resources.
;;;
;;; What is stored is what `fhir-update!` stores (the same stamped text, hash, version chain and
;;; index rows; `fhir-create!` for a resource without an id): tests/bulk-test.rkt compares the two
;;; stores table by table, by either route.
;;;
;;; Data definitions
;;;   An Entries is a hash: resource type (string) -> (listof (list name kind path)), the indexed
;;;     search parameters of each type — the catalogue as a worker is told it.
;;;   A Chunk — what a worker is handed — is one of
;;;     (list now bytes)          whole ndjson lines as they are in the file (UTF-8, a newline
;;;                               between them) to prepare, and the instant they are written at.
;;;                               The lines are not split here: this process hands the file's
;;;                               bytes on and the workers find the lines.
;;;     (list 'shard now bytes dir)   the same lines, prepared AND written: a Shard under dir.
;;;     (list 'index (listof json-text))   stored resources whose index rows are wanted again
;;;                               (reindex!): the answer is each one's rows.
;;;   A Prepared is (list type id text sha1 rows now) — a resource ready to write as version 1: the
;;;     stored JSON text (meta stamped at `now`), its SHA-1, and its index rows (name table
;;;     values) — or #f for a line that is not a resource.
;;;   A Shard is (list path count clean?) — an SQLite file holding a chunk's resources (table `r`)
;;;     and their index rows (tables named and laid out as the store's), how many resources, and
;;;     whether no id comes twice among them.

(require racket/contract racket/list racket/string racket/match racket/file json db
         (only-in fhir/serialize/fast-json fast-string->jsexpr fast-bytes->jsexpr fast-read-json fast-jsexpr->string)
         (only-in file/sha1 sha1 bytes->hex-string)
         (only-in fhir/parallel make-worker-pool pool-map close-worker-pool pool?)
         "fhir-sqlite.rkt" (except-in "fhir-engine.rkt" index-rows) (submod "fhir-engine.rkt" unchecked)
         (only-in "search-index.rkt" index-tables shared-tables shared-table?))

(provide
 (contract-out
  ;; a loader holds the workers of one load; close it when the load is done
  [make-bulk-loader (-> hash? (or/c module-path? #f) bulk-loader?)]
  [close-bulk-loader (-> bulk-loader? void?)]
  [bulk-loader? (-> any/c boolean?)]
  ;; every resource of each source of ndjson lines, written; how many of each. A source is a
  ;; procedure that calls its argument with the open port (the file's, gunzipped or not)
  [bulk-load! (-> bulk-loader? fhir-store? (listof (-> (-> input-port? any) any)) (listof exact-nonnegative-integer?))]
  ;; the worker's function: told the Entries, it prepares chunks
  [prepare-chunks (-> hash? (-> list? list?))]
  ;; catalog -> Entries
  [catalog-entries (-> hash? hash?)]
  ;; every stored resource's index rows extracted again, and the indexes replaced by them — after
  ;; the catalogue changed (a guide's search parameters), or the way values are indexed did; how
  ;; many resources. One transaction: a reindex that fails leaves the indexes as they were.
  [reindex! (->* (bulk-loader? fhir-store?) (#:params (or/c #f (listof string?))) exact-nonnegative-integer?)]))

;; ---- preparing (a worker's part; no store) ------------------------------------------------------
;; catalog-entries : catalog -> Entries
(define (catalog-entries sps)
  (for/hash ([type (in-hash-keys sps)])
    (values (symbol->string type) (indexed-entries sps (symbol->string type)))))

;; prepare-chunks : Entries -> (Chunk -> (listof Prepared|#f) | Shard | (listof rows))
;; One worker's function. It remembers which dictionary rows (what a code is called) it has put in
;; a shard of the load in hand already: most resources of a load say the same ones again. A load
;; is known by its directory; the rows told in another load say nothing of this one's store.
(define (prepare-chunks entries)
  (define load #f)
  (define told (make-hash))
  (lambda (chunk)
    (match chunk
      [(list 'index texts)
       (for/list ([text (in-list texts)])
         (define js (fast-string->jsexpr text))
         (index-rows js (hash-ref entries (hash-ref js 'resourceType "") '())))]
      [(list 'shard now lines dir)
       (unless (equal? dir load)
         (set! load dir)
         (hash-clear! told))
       (write-shard! (filter values (prepared-lines lines now entries)) dir told)]
      [(list now lines) (prepared-lines lines now entries)])))

;; prepared-lines : bytes instant Entries -> (listof Prepared|#f)   one for each line of the bytes
(define (prepared-lines lines now entries)
  (for/list ([line (in-list (regexp-split #rx#"\r?\n" lines))])
    (prepare-line line now entries)))

;; prepare-line : bytes instant Entries -> Prepared | #f
(define (prepare-line line now entries)
  (define js (and (regexp-match? #rx#"^[ \t]*{" line)
                  (with-handlers ([exn:fail? (lambda (_) #f)]) (fast-bytes->jsexpr line))))
  (and (hash? js)
       (string? (hash-ref js 'resourceType #f))
       (let* ([type (hash-ref js 'resourceType)]
              [id (let ([i (hash-ref js 'id #f)]) (if (string? i) i (fresh-id)))]
              [stored (stamp-meta (hash-set js 'id id) 1 now)]
              [text (fast-jsexpr->string stored)])
         (list type id text (text-sha1 text) (index-rows stored (hash-ref entries type '())) now))))

(define (text-sha1 text) (bytes->hex-string (sha1-bytes (string->bytes/utf-8 text))))

;; ---- a shard (a worker's part; a file of its own) -------------------------------------------------
;; column-list : (listof symbol) -> string   "a, b, c"
(define (column-list cols) (string-join (map symbol->string cols) ", "))

;; shard-schema : the tables of a shard — `r`, a resource to a row, and the store's index and
;; dictionary tables by their own names and columns. No keys and no indexes: it is written once,
;; in order, and read once.
(define shard-schema
  (cons "CREATE TABLE r (resource_type, id, last_updated, content_hash, resource)"
        (append
         (for/list ([t (in-list index-tables)])
           (format "CREATE TABLE ~a (resource_type, resource_id, param_name, ~a)" (car t) (column-list (cdr t))))
         (for/list ([t (in-list shared-tables)])
           (format "CREATE TABLE ~a (resource_type, param_name, ~a)" (car t) (column-list (cdr t)))))))

;; write-shard! : (listof Prepared) dir (hash DictionaryRow -> #t) -> Shard
;; the resources and their index rows in a new SQLite file under dir (the JSON made JSONB here, so
;; the store is handed bytes to copy); `told` gains the dictionary rows written
(define (write-shard! prepared dir told)
  (define path (make-temporary-file "shard~a.db" #:base-dir dir))
  (define c (sqlite3-connect #:database path #:mode 'read/write))
  (dynamic-wind
   void
   (lambda ()
     (query c "PRAGMA journal_mode=OFF")
     (query c "PRAGMA synchronous=OFF")
     (for ([statement (in-list shard-schema)]) (query-exec c statement))
     (call-with-transaction c
       (lambda ()
         (define insert (prepare c "INSERT INTO r (resource_type,id,last_updated,content_hash,resource) VALUES (?,?,?,?,jsonb(?))"))
         (define pending (make-hash (list (cons 'seen told))))
         (for ([p (in-list prepared)])
           (match-define (list type id text hash rows now) p)
           (query-exec c insert type id now hash text)
           (queue-rows! pending type id rows))
         (flush-rows! c pending))))
   (lambda () (disconnect c)))
  (list (path->string path)
        (length prepared)
        (not (check-duplicates (for/list ([p (in-list prepared)]) (cons (car p) (cadr p)))))))

;; ---- the loader -------------------------------------------------------------------------------
;; A BulkLoader is (bulk-loader pool turn): the workers that prepare, and whose turn it is to ask
;; them (a load asks from two threads: the one that reads ahead, and the one that writes when a
;; shard cannot be copied).
(struct bulk-loader (pool turn))

(define prepare-fn '(fhir/store/bulk prepare-chunks))

;; make-bulk-loader : catalog tower -> BulkLoader   the workers started, each told the catalogue.
;; Without a tower the resources are prepared in this process (a worker could not type them).
(define (make-bulk-loader sps tower)
  (define entries (catalog-entries sps))
  (bulk-loader (if tower
                   (make-worker-pool prepare-fn #:setup tower #:init entries)
                   (make-worker-pool prepare-fn #:workers 1 #:init entries))
               (make-semaphore 1)))

;; asked : BulkLoader (listof Chunk) -> (listof answer)   the workers' answers, in the chunks' order
(define (asked l chunks)
  (call-with-semaphore (bulk-loader-turn l) (lambda () (pool-map (bulk-loader-pool l) chunks))))

(define (close-bulk-loader l) (close-worker-pool (bulk-loader-pool l)))

;; bytes to a chunk, chunks to a group: a chunk is what one worker prepares at a time (small
;; enough that the workers finish together), a group what the workers are asked for in one go
;; while the group before is written. A group of 8 left the workers idle between groups (the
;; sample of 61,396 resources: 10.4 s; of 32: 9.0 s; of 128: 9.4 s, one after the other).
(define chunk-bytes (* 256 1024))
(define group-chunks 32)

;; read-chunk : input-port -> bytes | eof   about chunk-bytes of the port, to the end of a line
(define (read-chunk in)
  (define block (read-bytes chunk-bytes in))
  (cond [(eof-object? block) eof]
        [(eqv? (bytes-ref block (sub1 (bytes-length block))) 10) block]
        [else (define rest (read-bytes-line in 'linefeed))
              (if (eof-object? rest) block (bytes-append block rest))]))

;; read-group : input-port -> (listof Chunk)   up to group-chunks chunks; '() at the end
(define (read-group in)
  (define now (now-iso))
  (let loop ([acc '()] [k 0])
    (define block (if (= k group-chunks) eof (read-chunk in)))
    (if (eof-object? block) (reverse acc) (loop (cons (list now block) acc) (add1 k)))))

;; bulk-load! : BulkLoader store (listof Source) -> (listof count)   one count per source
;; Groups are made ready ahead of the writes, across the sources: while this process is in SQLite
;; for one group, the workers are at the next — the next file's first, when a file ends (a thread
;; reads and hands the groups over, one waiting at most).
;;
;; A Ready — what that thread hands over — is one of
;;   (list source-index 'shards (listof (cons Chunk Shard)))   each chunk with the shard made of it
;;   (list source-index 'prepared (listof Prepared))           the group's resources, to write here
;;   'done
(define (bulk-load! l store sources)
  (define ready (make-channel))
  (define failure #f)
  (define shards? #t)                                ; until a shard could not be copied
  (define dir (make-temporary-directory "fhir-load-~a"))
  ;; made-ready : source-index (listof Chunk) -> Ready
  (define (made-ready i group)
    (cond [shards?
           (define asks (for/list ([chunk (in-list group)]) (list 'shard (car chunk) (cadr chunk) (path->string dir))))
           (list i 'shards (map cons group (asked l asks)))]
          [else (list i 'prepared (filter values (append* (asked l group))))]))
  (define producer
    (thread
     (lambda ()
       (with-handlers ([(lambda (_) #t) (lambda (e) (set! failure e))])
         (for ([source (in-list sources)] [i (in-naturals)])
           (source
            (lambda (in)
              (let loop ()
                (define group (read-group in))
                (unless (null? group)
                  (channel-put ready (made-ready i group))
                  (loop)))))))
       (channel-put ready 'done))))
  (define counts (make-vector (length sources) 0))
  (define (count! i n) (vector-set! counts i (+ (vector-ref counts i) n)))
  ;; written-here : connection Indexes (listof Prepared) -> count
  (define (written-here c indexes prepared)
    (call-with-transaction c (lambda () (write-prepared! c prepared indexes)))
    (length prepared))
  (dynamic-wind
   void
   (lambda ()
     (call-with-bulk-connection store
       (lambda (c indexes)
         (let loop ()
           (match (channel-get ready)
             ['done (when failure (raise failure))]
             [(list i 'prepared prepared)
              (count! i (written-here c indexes prepared))
              (loop)]
             [(list i 'shards pairs)
              (for ([pair (in-list pairs)])
                (count! i (or (copied-shard! c (cdr pair))
                              ;; a resource of it is stored already, or comes twice: this chunk the
                              ;; other way, and the groups not yet asked for
                              (begin (set! shards? #f)
                                     (written-here c indexes (filter values (car (asked l (list (car pair))))))))))
              (loop)])))))
   (lambda ()
     (kill-thread producer)
     (delete-directory/files dir #:must-exist? #f)))
  (vector->list counts))

;; ---- copying a shard (this process; the store) ---------------------------------------------------
;; stored-already : whether a resource of the attached shard has a version in the store
(define stored-already
  "SELECT 1 FROM shard.r s WHERE EXISTS (SELECT 1 FROM fhir_history h WHERE h.resource_type = s.resource_type AND h.id = s.id) LIMIT 1")

;; copy-statements : the attached shard's rows into the store's tables, in the order they were
;; written — each resource as its current version and as version 1 of its history
(define copy-statements
  (append
   (list "INSERT INTO fhir_resources (resource_type,id,version_id,last_updated,resource) SELECT resource_type,id,1,last_updated,resource FROM shard.r ORDER BY rowid"
         "INSERT INTO fhir_history (resource_type,id,version_id,last_updated,content_hash,resource) SELECT resource_type,id,1,last_updated,content_hash,resource FROM shard.r ORDER BY rowid")
   (for/list ([t (in-list index-tables)])
     (define cols (string-append "resource_type,resource_id,param_name," (string-join (map symbol->string (cdr t)) ",")))
     (format "INSERT INTO ~a (~a) SELECT ~a FROM shard.~a ORDER BY rowid" (car t) cols cols (car t)))
   (for/list ([t (in-list shared-tables)])
     (define cols (string-append "resource_type,param_name," (string-join (map symbol->string (cdr t)) ",")))
     (format "INSERT OR IGNORE INTO ~a (~a) SELECT ~a FROM shard.~a ORDER BY rowid" (car t) cols cols (car t)))))

;; copied-shard! : connection Shard -> count | #f   the shard's rows copied into the store in one
;; transaction, and how many resources that was; #f, and nothing written, when a resource of it is
;; stored already or comes twice in it. The shard's file is removed either way.
(define (copied-shard! c shard)
  (match-define (list path count clean?) shard)
  (query-exec c "ATTACH DATABASE ? AS shard" path)
  (dynamic-wind
   void
   (lambda ()
     (call-with-transaction c
       (lambda ()
         (and clean?
              (not (query-maybe-value c stored-already))
              (begin (for ([statement (in-list copy-statements)]) (query-exec c statement))
                     count)))))
   (lambda ()
     (query-exec c "DETACH DATABASE shard")
     (delete-file path))))

;; ---- the connection of a bulk load --------------------------------------------------------------
;; A bulk load holds one connection, set for writing much: a page cache that holds the indexes
;; it is writing into (SQLite's default is 2 MB), and checkpoints of the write-ahead log when it
;; has grown, not every few megabytes. Into a store that holds NOTHING yet, two things more:
;; the search indexes are built once at the end, sorted, instead of kept in order row by row
;; (Indexes, below), and the file is not synced on the way (a machine that loses power in the
;; middle of filling an empty store has lost a load to run again, nothing that was there).
;; Everything is put back when the load ends, however it ends; a process killed in the middle
;; leaves a store whose indexes are made when it is next opened (the schema's IF NOT EXISTS).
;;
;; An Indexes is (indexes (listof (cons name create-sql)) dropped?): the search indexes of the
;; index tables, and whether they are dropped for now.
(struct indexes (definitions [dropped? #:mutable]))

;; call-with-bulk-connection : store (connection Indexes -> a) -> a
(define (call-with-bulk-connection store proc)
  (call-with-store-connection store
    (lambda (c)
      (define empty? (not (query-maybe-value c "SELECT 1 FROM fhir_resources LIMIT 1")))
      (define ix (search-indexes c))
      (dynamic-wind
       (lambda ()
         (query c "PRAGMA cache_size=-262144")
         (query c "PRAGMA wal_autocheckpoint=50000")
         (when empty?
           (query c "PRAGMA synchronous=OFF")
           (drop-indexes! c ix)))
       (lambda () (proc c ix))
       (lambda ()
         (restore-indexes! c ix)
         (query c "PRAGMA synchronous=NORMAL")
         (query c "PRAGMA wal_autocheckpoint=1000")
         (query c "PRAGMA cache_size=-2000")
         (query c "PRAGMA wal_checkpoint(TRUNCATE)"))))))

;; search-indexes : connection -> Indexes   the indexes of the index tables, as the schema made them
(define (search-indexes c)
  (indexes (for/list ([r (in-list (query-rows c "SELECT name, sql FROM sqlite_master WHERE type='index' AND sql IS NOT NULL AND tbl_name LIKE 'fhir!_%!_index' ESCAPE '!'"))])
             (cons (vector-ref r 0) (vector-ref r 1)))
           #f))

(define (drop-indexes! c ix)
  (for ([d (in-list (indexes-definitions ix))]) (query-exec c (string-append "DROP INDEX IF EXISTS " (car d))))
  (set-indexes-dropped?! ix #t))

;; restore-indexes! : connection Indexes -> Void   the dropped indexes made again (nothing to do
;; when they are there)
(define (restore-indexes! c ix)
  (when (indexes-dropped? ix)
    (for ([d (in-list (indexes-definitions ix))]) (query-exec c (cdr d)))
    (set-indexes-dropped?! ix #f)))

;; ---- reindexing --------------------------------------------------------------------------------
;; reindex! : BulkLoader store -> count
;; The index tables are emptied and filled again from the stored resources, a page at a time:
;; the workers extract a page's rows while nothing else waits on this process. The search indexes
;; are dropped for the fill and built at its end, all inside one transaction.
(define reindex-page 2000)
(define (reindex! l store #:params [params #f])
  (call-with-store-connection store
    (lambda (c)
      ;; some parameters only (`--param _profile`: one added to the catalogue): their rows replaced,
      ;; the others and the indexes kept — a whole reindex rewrites every row, and its log can be
      ;; larger than the disk left (the loader was made with a catalogue of these parameters alone)
      (define ix (and (not params) (search-indexes c)))
      (dynamic-wind
       (lambda () (query c "PRAGMA cache_size=-262144"))
       (lambda ()
         (call-with-transaction c
           (lambda ()
             (when ix (drop-indexes! c ix))
             (if params
                 (for* ([t (in-list index-tables)] [p (in-list params)])
                   (query-exec c (string-append "DELETE FROM " (car t) " WHERE param_name=?") p))
                 (for ([t (in-list (append index-tables shared-tables))]) (query-exec c (string-append "DELETE FROM " (car t)))))
             (define pending (make-hash))
             (define total
               (let loop ([after 0] [total 0])
                 (define page (query-rows c "SELECT rowid, resource_type, id, json(resource) FROM fhir_resources WHERE rowid > ? ORDER BY rowid LIMIT ?"
                                          after reindex-page))
                 (cond
                   [(null? page) total]
                   [else
                    (define jobs (for/list ([part (in-list (in-parts page chunk-resources))])
                                   (list 'index (for/list ([r (in-list part)]) (vector-ref r 3)))))
                    (for ([r (in-list page)] [rows (in-list (append* (pool-map (bulk-loader-pool l) jobs)))])
                      (queue-rows! pending (vector-ref r 1) (vector-ref r 2) rows))
                    (flush-rows! c pending)
                    (loop (vector-ref (last page) 0) (+ total (length page)))])))
             (when ix (restore-indexes! c ix))
             total)))
       (lambda ()
         (query c "PRAGMA cache_size=-2000")
         (query c "PRAGMA wal_checkpoint(TRUNCATE)"))))))

;; resources to a reindexing chunk
(define chunk-resources 250)
;; in-parts : list n -> (listof list)   the list in runs of n
(define (in-parts xs n)
  (if (<= (length xs) n) (list xs) (let-values ([(a b) (split-at xs n)]) (cons a (in-parts b n)))))

;; ---- writing (this process; the store) ----------------------------------------------------------
(define insert-current
  "INSERT INTO fhir_resources (resource_type,id,version_id,last_updated,resource) VALUES (?,?,?,?,jsonb(?))
   ON CONFLICT(resource_type,id) DO UPDATE SET version_id=excluded.version_id, last_updated=excluded.last_updated, resource=excluded.resource")
(define insert-history
  "INSERT INTO fhir_history (resource_type,id,version_id,last_updated,content_hash,resource) VALUES (?,?,?,?,?,jsonb(?))")
(define select-version
  "SELECT MAX(version_id) FROM fhir_history WHERE resource_type=? AND id=?")

;; rows-per-statement : how many index rows one INSERT carries
(define rows-per-statement 24)

;; insert-rows-sql : table Nat -> string   an INSERT of n rows into an index table, or into a
;; shared table (a dictionary: no resource id, a row that is there already left alone)
(define (insert-rows-sql table n)
  (define shared? (shared-table? table))
  (define cols (cdr (assoc table (if shared? shared-tables index-tables))))
  (define one (string-append (if shared? "(?,?" "(?,?,?") (apply string-append (for/list ([_ (in-list cols)]) ",?")) ")"))
  (format "INSERT~a INTO ~a (resource_type,~aparam_name,~a) VALUES ~a"
          (if shared? " OR IGNORE" "") table (if shared? "" "resource_id,")
          (string-join (map symbol->string cols) ",") (string-join (for/list ([_ (in-range n)]) one) ",")))

;; write-prepared! : connection (listof Prepared) Indexes -> Void   inside the caller's transaction
(define (write-prepared! c prepared ix)
  (define current (prepare c insert-current))
  (define history (prepare c insert-history))
  (define version (prepare c select-version))
  (define pending (make-hash))                         ; table -> (listof argument-list), newest first
  (for ([p (in-list prepared)])
    (define-values (type id text hash rows now) (apply values p))
    (define prev (query-maybe-value c version type id))
    (define-values (vid text* hash*)
      (if (exact-integer? prev)
          (restamped text (add1 prev) now)
          (values 1 text hash)))
    (query-exec c current type id vid now text*)
    (query-exec c history type id vid now hash* text*)
    ;; a resource stored before has index rows to replace (queued ones included: an id that comes
    ;; twice in one group); a new one has none
    (when (exact-integer? prev)
      (restore-indexes! c ix)                           ; the rows to replace are found by index
      (flush-rows! c pending)
      (for ([t (in-list index-tables)])
        (query-exec c (string-append "DELETE FROM " (car t) " WHERE resource_type=? AND resource_id=?") type id)))
    (queue-rows! pending type id rows))
  (flush-rows! c pending))

;; queue-rows! : (hash table -> rows) type id (listof IndexRow) -> Void   a resource's index rows,
;; queued for flush-rows!
(define (queue-rows! pending type id rows)
  (for ([row (in-list rows)])
    (define vals (map (lambda (v) (or v sql-null)) (caddr row)))
    (cond
      ;; a dictionary row is queued once: most resources of a load say again what a code is called
      [(shared-table? (cadr row))
       (define entry (list* type (car row) vals))
       (define seen (hash-ref! pending 'seen make-hash))
       (unless (hash-ref seen entry #f)
         (hash-set! seen entry #t)
         (hash-update! pending (cadr row) (lambda (acc) (cons entry acc)) '()))]
      [else (hash-update! pending (cadr row) (lambda (acc) (cons (list* type id (car row) vals) acc)) '())])))

;; flush-rows! : connection (hash table -> rows) -> Void   every queued index row inserted, many
;; to a statement, and the queue emptied
(define (flush-rows! c pending)
  (for ([(table rows) (in-hash pending)] #:when (string? table))
    (define many (prepare c (insert-rows-sql table rows-per-statement)))
    (define one (prepare c (insert-rows-sql table 1)))
    (let loop ([rows (reverse rows)] [n (length rows)])
      (cond [(>= n rows-per-statement)
             (define-values (now later) (split-at rows rows-per-statement))
             (apply query-exec c many (append* now))
             (loop later (- n rows-per-statement))]
            [else (for ([r (in-list rows)]) (apply query-exec c one r))])))
  ;; the queue emptied; what the dictionaries were told is remembered for the next rows
  (for ([table (in-list (hash-keys pending))] #:when (string? table)) (hash-remove! pending table)))

;; restamped : text version instant -> (values version text sha1)   the prepared text (stamped as
;; version 1) stamped as the version it turns out to be: its id was stored before
(define (restamped text vid now)
  (define text* (jsexpr->string (stamp-meta (string->jsexpr text) vid now)))
  (values vid text* (text-sha1 text*)))

;; for a benchmark that times the writes alone
(module+ internals (provide write-prepared!))

(module+ test
  (require rackunit (only-in fhir/r4/schemas))         ; index rows are of typed resources
  (define entries (hash "Patient" '(("gender" token "Patient.gender"))))
  (define prep (prepare-chunks entries))
  ;; a line that is a resource is prepared; anything else is #f
  (define out (prep (list "2026-01-01T00:00:00Z"
                          #"{\"resourceType\":\"Patient\",\"id\":\"a\",\"gender\":\"female\"}\n\r\nnot json\n[1]")))
  (check-equal? (map (lambda (p) (and p (take p 2))) out) '(("Patient" "a") #f #f #f))
  (check-equal? (hash-ref (hash-ref (string->jsexpr (caddr (car out))) 'meta) 'versionId) "1")
  (check-equal? (last (car out)) "2026-01-01T00:00:00Z")
  ;; a resource without an id is given one
  (check-true (string? (cadr (car (prep (list "2026-01-01T00:00:00Z" #"{\"resourceType\":\"Patient\"}"))))))
  ;; a chunk ends at the end of a line, wherever the block of bytes ended
  (let ([in (open-input-bytes (bytes-append (make-bytes chunk-bytes 97) #"bcd\nsecond\n"))])
    (check-equal? (bytes-length (read-chunk in)) (+ chunk-bytes 3))
    (check-equal? (read-chunk in) #"second\n")
    (check-true (eof-object? (read-chunk in))))
  ;; an INSERT of n rows names the table's columns once and carries n row tuples
  (check-equal? (insert-rows-sql "fhir_date_index" 2)
                "INSERT INTO fhir_date_index (resource_type,resource_id,param_name,low,high,local_low,local_high) VALUES (?,?,?,?,?,?,?),(?,?,?,?,?,?,?)")
  ;; ---- shards ----
  ;; a chunk asked for as a shard is a file under the load's directory, with how many resources
  ;; it holds and whether none comes twice
  (define dir (make-temporary-directory "bulk-shards-~a"))
  (define (shard-of . lines)
    (prep (list 'shard "2026-01-01T00:00:00Z" (string->bytes/utf-8 (string-join lines "\n")) (path->string dir))))
  (define ann "{\"resourceType\":\"Patient\",\"id\":\"ann\",\"gender\":\"female\"}")
  (define bo "{\"resourceType\":\"Patient\",\"id\":\"bo\",\"gender\":\"male\"}")
  (define first-shard (shard-of ann "not json" bo))
  (check-equal? (cdr first-shard) '(2 #t))
  (check-true (file-exists? (car first-shard)))
  (check-equal? (cdr (shard-of ann ann)) '(2 #f))
  (define store (open-fhir-store (build-path dir "store.db")))
  (call-with-store-connection store
    (lambda (c)
      (define (count table) (query-value c (format "SELECT COUNT(*) FROM ~a" table)))
      ;; copied: each resource as its current version and version 1 of its history, with its rows
      (check-equal? (copied-shard! c first-shard) 2)
      (check-false (file-exists? (car first-shard)) "a copied shard's file is removed")
      (check-equal? (list (count "fhir_resources") (count "fhir_history") (count "fhir_token_index")) '(2 2 2))
      (check-equal? (query-value c "SELECT json(resource) ->> '$.meta.versionId' FROM fhir_resources WHERE id = 'ann'") "1")
      (check-equal? (query-value c "SELECT typeof(resource) FROM fhir_resources WHERE id = 'ann'") "blob" "kept as JSONB")
      ;; not copied, and nothing written: a resource stored already, an id twice in the shard
      (define again (shard-of ann "{\"resourceType\":\"Patient\",\"id\":\"cy\"}"))
      (check-false (copied-shard! c again))
      (check-false (file-exists? (car again)) "a refused shard's file is removed too")
      (check-false (copied-shard! c (shard-of "{\"resourceType\":\"Patient\",\"id\":\"di\"}"
                                              "{\"resourceType\":\"Patient\",\"id\":\"di\"}")))
      (check-equal? (list (count "fhir_resources") (count "fhir_history") (count "fhir_token_index")) '(2 2 2))))
  (close-fhir-store store)
  ;; a worker says what a code is called once a load: again in another load's directory
  (let* ([named (hash "Patient" '(("language" token "Patient.communication.language")))]
         [prep (prepare-chunks named)]
         [speaks (lambda (id) (format "{\"resourceType\":\"Patient\",\"id\":\"~a\",\"communication\":[{\"language\":{\"coding\":[{\"system\":\"urn:ietf:bcp:47\",\"code\":\"nl\",\"display\":\"Dutch\"}]}}]}" id))]
         [other (make-temporary-directory "bulk-shards-~a")]
         [texts (lambda (id d)
                  (define shard (prep (list 'shard "2026-01-01T00:00:00Z" (string->bytes/utf-8 (speaks id)) (path->string d))))
                  (define c (sqlite3-connect #:database (car shard) #:mode 'read-only))
                  (begin0 (query-value c "SELECT COUNT(*) FROM fhir_token_text") (disconnect c)))])
    (check-equal? (texts "a" dir) 1)
    (check-equal? (texts "b" dir) 0 "said once a load")
    (check-equal? (texts "c" other) 1 "and again in another load")
    (delete-directory/files other))
  (delete-directory/files dir)
  ;; restamping keeps the instant and moves the version
  (define-values (vid text sha) (restamped (caddr (car out)) 3 "2026-01-01T00:00:00Z"))
  (check-equal? (hash-ref (string->jsexpr text) 'meta) (hasheq 'versionId "3" 'lastUpdated "2026-01-01T00:00:00Z")))
