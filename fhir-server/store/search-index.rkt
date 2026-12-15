#lang racket/base

;;; search-index.rkt — FHIR search, driven by each parameter's declared TYPE.
;;;
;;; The two halves of search (https://hl7.org/fhir/search.html), both pure — fhir-engine.rkt owns
;;; the SQL connection and the write transaction:
;;;   extraction  — the items a parameter's FHIRPath expression selects become index ROWS, one
;;;                 table per parameter type (rows-for)
;;;   compilation — one query parameter `name[:modifier]=value[,value…]` becomes ONE SQL boolean
;;;                 fragment over the current resource row `r` (compile-param)
;;;
;;; Data definitions
;;;   A Kind is one of: 'token 'reference 'string 'date 'number 'quantity 'uri
;;;     ('composite and 'special are cataloged but not indexed — searching on them is ignored)
;;;   A Row is one of:
;;;     (token-row system code)            system : string|#f
;;;     (reference-row target-type target-id)
;;;     (string-row norm exact)            norm : case- and accent-folded, for the default match
;;;     (date-row low high local-low local-high)
;;;                                        ISO-8601 instants padded to full precision, UTC where the
;;;                                        value carries a zone ("0001-…"/"9999-…" for open ends);
;;;                                        local-low/-high: the same range by the clock the value was
;;;                                        WRITTEN on (its own zone), #f when that is the UTC range
;;;     (number-row value)
;;;     (quantity-row value system code)
;;;   A Clause is (clause sql args) — a fragment usable as `… AND <sql>` over `fhir_resources r`.
;;;   An IndexClause is a Clause that is one index lookup, (index-clause sql args probe rank ids):
;;;     `ids` is the lookup itself (`SELECT x.resource_id FROM <index> x WHERE …`), `sql` finds the
;;;     resources by it (`r.id IN (<ids>)`), `probe` asks the same of ONE resource through the
;;;     index's rows for it (`EXISTS …`), and `rank` says how few resources such a lookup tends to
;;;     leave (1 a reference … 8 "has any value"). The engine counts what `ids` finds and chooses
;;;     between `sql` and `probe` for each clause of a search.
;;;
;;; Search semantics implemented (the rest is ignored, never mis-answered):
;;;   all kinds : comma = OR within one parameter; repeated parameters AND (the caller conjoins);
;;;               `:missing=true|false`
;;;   token     : `code`, `system|code`, `|code` (no system), `system|`; `:not`
;;;   reference : `id`, `Type/id`, an absolute URL ending in `Type/id`
;;;   string    : case- and accent-insensitive STARTS-WITH (default); `:exact`; `:contains`
;;;   uri       : exact match
;;;   date      : prefixes eq ne gt lt ge le sa eb ap over the value's implicit RANGE
;;;               (`2024` means the whole year), per the spec's range semantics
;;;   number    : the same prefixes; `eq` honours the value's precision (100 matches [99.5,100.5))
;;;   quantity  : `[prefix]number|system|code`, `number||code`, `number` (system/code optional)

(require racket/contract racket/list racket/string racket/match racket/math
         (only-in fhir/model/node fhir? fhir-type)
         ;; a field is read where the item was just tested to be a node (`type-is?`, `fhir?`): the
         ;; contract's wrapper was a twentieth of extracting a resource's rows
         (only-in (submod fhir/model/node unchecked) fhir-ref)
         (only-in fhir/model/base primitive-type? primitive-type-value)
         (only-in fhir/primitives/primitives primitive->jsexpr)
         (only-in fhir/model/leaf pv listify)
         (only-in fhir/capability/search-value raise-search-value))

;; the same two without their contracts, for the engine's extraction of a resource's rows (it calls
;; them for every indexed parameter of every resource)
(module+ unchecked (provide rows-for row-table+values))
(provide
 (struct-out token-row) (struct-out implied-code) (struct-out text-row) (struct-out reference-row) (struct-out string-row)
 (struct-out date-row) (struct-out number-row) (struct-out quantity-row)
 (struct-out clause) (struct-out index-clause)
 index-tables shared-tables shared-table? table-of owner-index
 (contract-out
  [indexed-kind?   (-> symbol? boolean?)]
  [rows-for        (-> symbol? list? list?)]
  [row-table+values (-> any/c (values string? list?))]
  [compile-param   (-> string? symbol? (or/c string? #f) string? (or/c clause? #f))]
  [clause-args/type (-> clause? string? list?)]
  ;; how a clause is asked of one resource, and how selective it tends to be (9: not one lookup)
  [clause-probe (-> clause? string?)]
  [clause-rank (-> clause? exact-nonnegative-integer?)]
  [fold-string     (-> string? string?)]
  [date-range      (-> string? (or/c (cons/c string? string?) #f))]
  ;; the same range by the clock the value was written on (no shift to UTC)
  [written-range   (-> string? (or/c (cons/c string? string?) #f))]))

(struct token-row (system code) #:transparent)
;; An ImpliedCode is (implied-code system code): a `code` element's value with the system its
;; required binding implies (implied-system.rkt): FHIR's token search reads such a code as of that
;; system, so `system|code` finds it
(struct implied-code (system code) #:transparent)
;; what a code is called where it was read (a Coding's display, its concept's text): a row of the
;; SHARED table fhir_token_text, one per code and text, not per resource
(struct text-row (system code text) #:transparent)
(struct reference-row (target-type target-id) #:transparent)
(struct string-row (norm exact) #:transparent)
(struct date-row (low high local-low local-high) #:transparent)
(struct number-row (value) #:transparent)
(struct quantity-row (value system code) #:transparent)
(struct clause (sql args) #:transparent)
(struct index-clause clause (probe rank ids) #:transparent)
(define (clause-probe c) (if (index-clause? c) (index-clause-probe c) (clause-sql c)))
(define (clause-rank c) (if (index-clause? c) (index-clause-rank c) 9))

(define indexed-kinds '(token reference string date number quantity uri))
(define (indexed-kind? k) (and (memq k indexed-kinds) #t))

;; table name + column list per row type (the schema lives in fhir-sqlite.rkt)
(define index-tables
  '(("fhir_token_index" system code)
    ("fhir_reference_index" target_type target_id)
    ("fhir_string_index" value_norm value_exact)
    ("fhir_date_index" low high local_low local_high)
    ("fhir_number_index" value)
    ("fhir_quantity_index" value system code)))

;; row-table+values : Row -> (values table (listof column-value))
(define (row-table+values row)
  (match row
    [(token-row s c)      (values "fhir_token_index" (list s c))]
    [(text-row s c t)     (values "fhir_token_text" (list s c t (fold-string t)))]
    [(reference-row t i)  (values "fhir_reference_index" (list t i))]
    [(string-row n e)     (values "fhir_string_index" (list n e))]
    [(date-row l h ll lh) (values "fhir_date_index" (list l h ll lh))]
    [(number-row v)       (values "fhir_number_index" (list v))]
    [(quantity-row v s c) (values "fhir_quantity_index" (list v s c))]))

;; shared-tables : tables whose rows belong to no resource (a dictionary: added when new, never
;; replaced with a resource's rows)
(define shared-tables
  '(("fhir_token_text" system code text text_norm)))
(define (shared-table? table) (and (assoc table shared-tables) #t))

(define (table-of kind)
  (case kind
    [(token uri) "fhir_token_index"] [(reference) "fhir_reference_index"]
    [(string) "fhir_string_index"] [(date) "fhir_date_index"]
    [(number) "fhir_number_index"] [(quantity) "fhir_quantity_index"]))

;; owner-index : table -> index name   the index that finds ONE resource's rows of a table
;; (resource_type, resource_id …): the store's schema names them (idx_<short>_owner; the dates',
;; which carries the values too, idx_date_own). A per-resource
;; lookup names it (`INDEXED BY`): left to itself SQLite took the by-value index for a sort key and
;; walked every date row of the type for each matched resource.
(define (owner-index table)
  (cdr (assoc table '(("fhir_token_index" . "idx_token_owner") ("fhir_reference_index" . "idx_ref_owner")
                      ("fhir_string_index" . "idx_string_owner") ("fhir_date_index" . "idx_date_own")
                      ("fhir_number_index" . "idx_number_owner") ("fhir_quantity_index" . "idx_quantity_owner")))))

;; ==== extraction ==============================================================================

;; scalar : item -> the item's JSON scalar (a string/number/boolean), or #f for complex items
(define (scalar it)
  (cond [(primitive-type? it) (let ([v (primitive->jsexpr it)]) (and (not (eq? v 'null)) v))]
        [(or (string? it) (number? it) (boolean? it)) it]   ; raw fields (Resource.id) and System values
        [else #f]))

(define (render v) (cond [(boolean? v) (if v "true" "false")] [(string? v) v] [else (format "~a" v)]))

(define (str-field n k) (let ([v (pv (fhir-ref n k #f))]) (and v (render v))))
(define (str-fields n k) (filter values (map (lambda (x) (let ([v (pv x)]) (and v (render v))))
                                             (listify (fhir-ref n k '())))))
(define (type-is? it t) (and (fhir? it) (eq? (fhir-type it) t)))

;; distinct-rows : (listof Row) -> (listof Row)   each row once (most parameters select none or one)
(define (distinct-rows rows) (if (or (null? rows) (null? (cdr rows))) rows (remove-duplicates rows)))

;; rows-for : Kind (listof item) -> (listof Row)
(define (rows-for kind items)
  (distinct-rows
   (append-map
    (lambda (it)
      (case kind
        [(token)     (token-rows it)]
        [(uri)       (let ([s (scalar it)]) (if s (list (token-row #f (render s))) '()))]
        [(reference) (reference-rows it)]
        [(string)    (string-rows it)]
        [(date)      (date-rows it)]
        [(number)    (let ([s (scalar it)]) (if (real? s) (list (number-row (exact->inexact s))) '()))]
        [(quantity)  (quantity-rows it)]
        [else '()]))
    items)))

;; token-rows : item -> (listof (token-row | text-row))   the codes an item holds, and what each
;; is called there: a Coding's display, the text of the CodeableConcept it is in, an Identifier's
;; type text (what FHIR's `:text` modifier on a token searches)
(define (token-rows it)
  (define (called rows text)                             ; the tokens, and each one under this text
    (if (and text (not (string=? text "")))
        (append rows (for/list ([r (in-list rows)] #:when (token-row? r)) (text-row (token-row-system r) (token-row-code r) text)))
        rows))
  (cond
    [(implied-code? it) (list (token-row (implied-code-system it) (implied-code-code it)))]
    [(scalar it) => (lambda (s) (list (token-row #f (render s))))]
    [(type-is? it 'CodeableConcept)
     (called (append-map token-rows (listify (fhir-ref it 'coding '()))) (str-field it 'text))]
    [(type-is? it 'Coding)
     (let ([c (str-field it 'code)])
       (if c (called (list (token-row (str-field it 'system) c)) (str-field it 'display)) '()))]
    [(type-is? it 'Identifier)
     (let ([v (str-field it 'value)] [type (fhir-ref it 'type #f)])
       (if v
           (called (list (token-row (str-field it 'system) v)) (and (fhir? type) (str-field type 'text)))
           '()))]
    [(type-is? it 'ContactPoint)
     (let ([v (str-field it 'value)]) (if v (list (token-row #f v)) '()))]
    [else '()]))

(define (reference-rows it)
  (define ref
    (cond [(type-is? it 'Reference) (str-field it 'reference)]
          [(scalar it) => render]                          ; canonical / uri used as a reference
          [else #f]))
  (cond
    [(not ref) '()]
    [(reference-target ref) => (lambda (target) (list (reference-row (car target) (cdr target))))]
    [else (list (reference-row #f ref))]))

;; reference-target : string -> (cons type id) | #f
;; The resource a literal reference names: `[base/]Type/id`, with `/_history/version` after it or
;; not. The type is a capital and one letter or more, the id one to 64 of FHIR's id characters.
;; Read from the end, a character at a time; `reference-target/pattern` is the definition, and the
;; test holds the two equal.
(define (reference-target ref)
  (define n (string-length ref))
  ;; segment-start : end -> index   where the text between the last `/` before `end` and `end` begins
  (define (segment-start end)
    (let loop ([i end]) (if (and (> i 0) (not (char=? (string-ref ref (sub1 i)) #\/))) (loop (sub1 i)) i)))
  ;; type+id : end -> (cons type id) | #f   `Type/id` ending at `end`, at the start or after a `/`
  (define (type+id end)
    (define id-start (segment-start end))
    (and (<= 1 (- end id-start) 64) (>= id-start 3)
         (for/and ([i (in-range id-start end)]) (id-char? (string-ref ref i)))
         (let ([type-start (segment-start (sub1 id-start))])
           (and (>= (- id-start 1 type-start) 2)
                (char<=? #\A (string-ref ref type-start) #\Z)
                (for/and ([i (in-range type-start (sub1 id-start))]) (ascii-letter? (string-ref ref i)))
                (cons (substring ref type-start (sub1 id-start)) (substring ref id-start end))))))
  ;; versioned : -> (cons type id) | #f   `Type/id/_history/version`
  (define (versioned)
    (define version-start (segment-start n))
    (define marker (- version-start 10))                 ; where `/_history/` would begin
    (and (< version-start n) (>= marker 0)
         (string=? (substring ref marker version-start) "/_history/")
         (type+id marker)))
  (or (versioned) (type+id n)))
(define (ascii-letter? c) (or (char<=? #\A c #\Z) (char<=? #\a c #\z)))
(define (id-char? c) (or (ascii-letter? c) (char<=? #\0 c #\9) (char=? c #\.) (char=? c #\-)))
(define (reference-target/pattern ref)
  (match (regexp-match #px"(?:^|/)([A-Z][A-Za-z]+)/([A-Za-z0-9.-]{1,64})(?:/_history/[^/]+)?$" ref)
    [(list _ type id) (cons type id)]
    [#f #f]))

;; fold-string : string -> string   lower-cased, accents stripped (NFD minus combining marks).
;; An ASCII text has no accents to strip and is its own normal form: it is lower-cased and no more
;; (nearly every code's display and every name is one; normalising and matching each was a sixth of
;; extracting a resource's index rows).
(define (fold-string s)
  (if (for/and ([c (in-string s)]) (char<? c #\u80))
      (string-downcase s)
      (fold-string/unicode s)))
(define (fold-string/unicode s)
  (string-downcase (regexp-replace* #px"\\p{Mn}" (string-normalize-nfd s) "")))

(define (string-rows it)
  (define parts
    (cond
      [(scalar it) => (lambda (s) (list (render s)))]
      [(type-is? it 'HumanName)
       (append (filter values (list (str-field it 'family) (str-field it 'text)))
               (str-fields it 'given) (str-fields it 'prefix) (str-fields it 'suffix))]
      [(type-is? it 'Address)
       (append (str-fields it 'line)
               (filter values (map (lambda (k) (str-field it k)) '(city district state postalCode country text))))]
      [else '()]))
  (for/list ([p (in-list parts)]) (string-row (fold-string p) p)))

;; A value is indexed twice over: as the instants it covers (UTC: what a search value with a zone,
;; a sort and two records of different zones are compared by) and as the range its own clock shows
;; (what a search value WITHOUT a zone means: `date=2116-12-17` is the 17th as the record wrote it.
;; Compared with the UTC range, a reading written 23:52-05:00 on the 17th was the 18th, and one of
;; 19:00 the evening before was the 17th).
(define (date-rows it)
  ;; dated : utc-low utc-high written-low written-high -> Row
  (define (dated l h wl wh)
    (if (and (equal? l wl) (equal? h wh)) (date-row l h #f #f) (date-row l h wl wh)))
  (cond
    [(scalar it) => (lambda (s) (let ([b (and (string? s) (date-ranges s))])
                                  (if b
                                      (list (dated (car (car b)) (cdr (car b)) (car (cdr b)) (cdr (cdr b))))
                                      '())))]
    ;; a Period's bounds are read as FHIR writes them (`scalar`: the JSON text). They were read as
    ;; the parsed value printed (`#(struct:t-datetime …)`), which is no date: no Period was ever
    ;; indexed, so `Encounter?date=…` matched nothing and `_sort=date` sorted nothing
    [(type-is? it 'Period)
     ;; bound : key -> (cons utc-range written-range) | #f
     (define (bound k) (let* ([f (fhir-ref it k #f)] [s (and f (scalar f))]) (and (string? s) (date-ranges s))))
     (define lo (bound 'start))
     (define hi (bound 'end))
     (if (or lo hi)
         (list (dated (if lo (car (car lo)) min-instant) (if hi (cdr (car hi)) max-instant)
                      (if lo (car (cdr lo)) min-instant) (if hi (cdr (cdr hi)) max-instant)))
         '())]
    [(type-is? it 'Timing) (append-map date-rows (listify (fhir-ref it 'event '())))]
    [else '()]))

(define (quantity-rows it)
  (cond
    [(or (type-is? it 'Quantity) (type-is? it 'Age) (type-is? it 'Duration)
         (type-is? it 'Distance) (type-is? it 'Count) (type-is? it 'SimpleQuantity) (type-is? it 'Money))
     (define v (let ([x (pv (fhir-ref it 'value #f))]) (and x (scalar (fhir-ref it 'value #f)))))
     (if (real? v)
         (list (quantity-row (exact->inexact v) (str-field it 'system)
                             (or (str-field it 'code) (str-field it 'unit) (str-field it 'currency))))
         '())]
    [else '()]))

;; ==== dates as ranges =========================================================================

(define min-instant "0001-01-01T00:00:00.000")
(define max-instant "9999-12-31T23:59:59.999")

;; pad : width -> (number -> string)   a number written with at least `width` digits
(define ((pad width) n)
  (define s (number->string n))
  (define missing (- width (string-length s)))
  (if (positive? missing) (string-append (make-string missing #\0) s) s))
(define pad3 (pad 3))
(define pad4 (pad 4))
;; pad2 : the two-digit texts are the ones nearly every date is made of, so they are made once
(define two-digits (for/vector #:length 100 ([n (in-range 100)]) ((pad 2) n)))
(define (pad2 n) (if (and (fixnum? n) (<= 0 n 99)) (vector-ref two-digits n) ((pad 2) n)))
(define (days-in y m)
  (case m [(1 3 5 7 8 10 12) 31] [(4 6 9 11) 30]
    [else (if (and (zero? (modulo y 4)) (or (not (zero? (modulo y 100))) (zero? (modulo y 400)))) 29 28)]))

;; date-parts : ISO-8601 date/dateTime/instant (any precision) -> (list low high offset), or #f
;; The range the value covers at its own precision, as components (Y M D h m s ms) AS WRITTEN, and
;; its zone's offset in minutes (#f: it names no zone).
;; A space where the zone's sign stands is a `+`: in a query string an unencoded `+` arrives decoded
;; as a space (`date=ge2023-11-12T10:15:00+00:00` written by hand), and nothing else puts one there.
(define (date-parts s) (or (full-parts s) (pattern-parts s)))

;; full-parts : string -> (list low high offset) | #f
;; date-parts for the two shapes nearly every stored value has, read a character at a time: a
;; full date, and a full dateTime with seconds (a fraction or none; a zone or none). #f for
;; anything else, which the pattern then reads: it answers only what the pattern would.
(define (full-parts s)
  (define n (string-length s))
  (define (at? i c) (char=? (string-ref s i) c))
  (and (>= n 10) (at? 4 #\-) (at? 7 #\-)
       (let ([Y (digits s 0 4)] [M (digits s 5 7)] [D (digits s 8 10)])
         (and Y M D (<= 1 M 12) (<= 1 D (days-in Y M))
              (cond
                [(= n 10) (list (list Y M D 0 0 0 0) (list Y M D 23 59 59 999) #f)]
                [(and (>= n 19) (at? 10 #\T) (at? 13 #\:) (at? 16 #\:))
                 (let ([h (digits s 11 13)] [mi (digits s 14 16)] [se (digits s 17 19)])
                   (and h mi se (<= h 23) (<= mi 59) (<= se 59)
                        (let* ([fraction? (and (> n 20) (at? 19 #\.) (digit-at s 20) #t)]
                               [end (if fraction? (digits-end s 20) 19)]
                               [ms (if fraction? (milliseconds s 20 end) 0)]
                               [off (zone-offset s end)])
                          (and (not (eq? off 'none))
                               (let ([lo (list Y M D h mi se ms)])
                                 (list lo (if fraction? lo (list Y M D h mi se 999)) off))))))]
                [else #f])))))

;; digit-at : string index -> 0..9 | #f   the ASCII digit there
(define (digit-at s i)
  (define d (- (char->integer (string-ref s i)) 48))
  (and (<= 0 d 9) d))
;; digits : string start end -> natural | #f   the number the ASCII digits of [start, end) write
(define (digits s start end)
  (let loop ([i start] [n 0])
    (cond [(= i end) n]
          [(digit-at s i) => (lambda (d) (loop (add1 i) (+ (* 10 n) d)))]
          [else #f])))
;; digits-end : string start -> index   where the run of digits from `start` ends
(define (digits-end s start)
  (let loop ([i start]) (if (and (< i (string-length s)) (digit-at s i)) (loop (add1 i)) i)))
;; milliseconds : string start end -> 0..999   a fraction's first three digits (fewer: zeros after)
(define (milliseconds s start end)
  (for/fold ([n 0]) ([i (in-range start (+ start 3))])
    (+ (* 10 n) (if (< i end) (digit-at s i) 0))))
;; zone-offset : string index -> minutes | #f | 'none
;; the zone that is the rest of the text from `index`: #f for no text, 'none for text that is no zone
(define (zone-offset s i)
  (define left (- (string-length s) i))
  (cond [(zero? left) #f]
        [(and (= left 1) (char=? (string-ref s i) #\Z)) 0]
        [(and (= left 6) (memv (string-ref s i) '(#\+ #\- #\space)) (char=? (string-ref s (+ i 3)) #\:))
         (let ([h (digits s (+ i 1) (+ i 3))] [m (digits s (+ i 4) (+ i 6))])
           (if (and h m)
               (* (if (char=? (string-ref s i) #\-) -1 1) (+ (* 60 h) m))
               'none))]
        [else 'none]))

;; pattern-parts : string -> (list low high offset) | #f   date-parts for every form, by the pattern
(define (pattern-parts s)
  (match (regexp-match #px"^(\\d{4})(?:-(\\d{2})(?:-(\\d{2})(?:T(\\d{2}):(\\d{2})(?::(\\d{2})(?:\\.(\\d+))?)?)?)?)?(Z|[+ -]\\d{2}:\\d{2})?$" s)
    [#f #f]
    [(list _ y mo d h mi se fr tz)
     #:when (on-calendar? y mo d h mi se)
     (define Y (string->number y))
     (define (n x dflt) (if x (string->number x) dflt))
     (define lo (list Y (n mo 1) (n d 1) (n h 0) (n mi 0) (n se 0)
                      (if fr (string->number (substring (string-append fr "000") 0 3)) 0)))
     (define hi
       (cond [(not mo) (list Y 12 31 23 59 59 999)]
             [(not d)  (list Y (n mo 1) (days-in Y (n mo 1)) 23 59 59 999)]
             [(not h)  (list Y (n mo 1) (n d 1) 23 59 59 999)]
             [(not se) (list Y (n mo 1) (n d 1) (n h 0) (n mi 0) 59 999)]
             [(not fr) (list Y (n mo 1) (n d 1) (n h 0) (n mi 0) (n se 0) 999)]
             [else lo]))
     (define off (match tz [#f #f] ["Z" 0]
                   [_ (let ([m (regexp-match #px"([+ -])(\\d{2}):(\\d{2})" tz)])
                        (* (if (equal? (cadr m) "-") -1 1)
                           (+ (* 60 (string->number (caddr m))) (string->number (cadddr m)))))]))
     (list lo hi off)]
    [_ #f]))

;; date-ranges : string -> (cons utc-range written-range), or #f
;; both ranges of one value, each a (cons low high), from one reading of it. A value that names
;; no zone, or UTC, has one range: the two are the same pair.
(define (date-ranges s)
  (match (date-parts s)
    [(list lo hi off)
     (define written (cons (fmt lo) (fmt hi)))
     (cons (if (and off (not (zero? off)))
               (cons (fmt (shift lo (- off))) (fmt (shift hi (- off))))
               written)
           written)]
    [#f #f]))

;; date-range : string -> (cons low high), or #f
;; low/high are "YYYY-MM-DDThh:mm:ss.fff"; a value with a zone is shifted to UTC.
(define (date-range s)
  (match (date-parts s)
    [(list lo hi off) (cons (fmt (shift lo (- (or off 0)))) (fmt (shift hi (- (or off 0)))))]
    [#f #f]))

;; written-range : string -> (cons low high), or #f   the range as the value's own clock shows it
(define (written-range s)
  (match (date-parts s)
    [(list lo hi _) (cons (fmt lo) (fmt hi))]
    [#f #f]))

;; on-calendar? : the matched parts (strings, or #f where absent) -> boolean   a month, a day its
;; month has, an hour, a minute and a second that are ones (`2125-13-45` matches the pattern)
(define (on-calendar? y mo d h mi se)
  (define (in? s lo hi) (or (not s) (<= lo (string->number s) hi)))
  (and (in? mo 1 12)
       (or (not d) (<= 1 (string->number d) (days-in (string->number y) (string->number mo))))
       (in? h 0 23) (in? mi 0 59) (in? se 0 59)))

;; shift : components minutes -> components moved by `minutes` (carrying through the calendar)
(define (shift c minutes)
  (if (zero? minutes) c
      (match-let ([(list Y M D h mi s ms) c])
        (define total (+ (* h 60) mi minutes))
        (define day-delta (floor (/ total 1440)))
        (define rem (- total (* day-delta 1440)))
        (let loop ([Y Y] [M M] [D (+ D day-delta)])
          (cond [(< D 1) (let* ([M2 (if (= M 1) 12 (sub1 M))] [Y2 (if (= M 1) (sub1 Y) Y)])
                           (loop Y2 M2 (+ D (days-in Y2 M2))))]
                [(> D (days-in Y M)) (let* ([D2 (- D (days-in Y M))] [M2 (if (= M 12) 1 (add1 M))] [Y2 (if (= M 12) (add1 Y) Y)])
                                       (loop Y2 M2 D2))]
                [else (list Y M D (quotient rem 60) (remainder rem 60) s ms)])))))

(define (fmt c)
  (match-let ([(list Y M D h mi s ms) c])
    (if (> Y 9999)                       ; past the last year the text compares by (a bound moved by `shift`)
        max-instant
    (string-append (pad4 Y) "-" (pad2 M) "-" (pad2 D) "T" (pad2 h) ":" (pad2 mi) ":" (pad2 s) "." (pad3 ms)))))

;; ==== compilation =============================================================================

;; split-or : value -> (listof value)   comma-separated alternatives; `\,` is a literal comma
(define (split-or v)
  (map (lambda (s) (string-replace s "\u0000" ","))
       (string-split (string-replace v "\\," "\u0000") "," #:trim? #f)))

(define prefix-rx #px"^(eq|ne|gt|lt|ge|le|sa|eb|ap)(.*)$")
(define (split-prefix v)
  (match (regexp-match prefix-rx v) [(list _ p rest) (values (string->symbol p) rest)] [#f (values 'eq v)]))

;; exists-in : table name extra-sql extra-args -> Clause
;; "the resource has an index row of this parameter that …", written so that the store starts from
;; the INDEX: the ids of the rows that match, looked up among the resources. It was a correlated
;; EXISTS, which SQLite ran once per resource of the type, each time walking every index row of the
;; value — over a patient's 28,000 Observations among 813,000 that is 23 billion steps, and the
;; search did not come back; this form is the 28,000. The subquery names the resource type by a
;; bind value of its own (`the-resource-type` among the args, filled in by the engine), so nothing
;; in it depends on the outer row.
(define the-resource-type 'resource-type)
(define (exists-in table name sql args #:rank [rank (table-rank table)])
  (define condition (string-append " AND x.param_name=?" (if (string=? sql "") "" " AND ") sql))
  (define ids (string-append "SELECT x.resource_id FROM " table " x WHERE x.resource_type=?" condition))
  (index-clause (string-append "r.id IN (" ids ")")
                (list* the-resource-type name args)
                ;; the same, asked of the outer row: its own index rows, found by owner
                (string-append "EXISTS (SELECT 1 FROM " table " x INDEXED BY " (owner-index table)
                               " WHERE x.resource_id=r.id AND x.resource_type=?" condition ")")
                rank
                ids))

;; table-rank : table -> rank   how few resources a lookup in an index table tends to leave: a
;; reference (a patient's) fewest, then a code, a string, a number, a date range
(define (table-rank table)
  (case table
    [("fhir_reference_index") 1] [("fhir_token_index") 2] [("fhir_string_index") 3]
    [("fhir_number_index" "fhir_quantity_index") 5] [else 6]))

;; clause-args/type : Clause resource-type -> (listof bind-value)   the clause's values, the
;; resource type in its places
(define (clause-args/type c rtype)
  (for/list ([a (in-list (clause-args c))]) (if (eq? a the-resource-type) rtype a)))

(define (or-clauses cs)
  (define ok (filter values cs))
  (cond [(null? ok) #f]
        [(null? (cdr ok)) (car ok)]                    ; one value: the lookup itself
        [else (clause (string-append "(" (string-join (map clause-sql ok) " OR ") ")") (append-map clause-args ok))]))

;; compile-param : name Kind modifier value -> Clause | #f   (#f = unsupported, caller ignores it)
(define (compile-param name kind modifier value)
  (cond
    [(not (indexed-kind? kind)) #f]
    [(equal? modifier "missing")
     (define c (exists-in (table-of kind) name "" '() #:rank 8))
     (if (equal? value "true") (clause (string-append "NOT " (clause-sql c)) (clause-args c)) c)]
    ;; a token's `:text`: the codes whose display or concept text holds the words, then the
    ;; resources that have such a code (FHIR asks for "begins with or is"; this matches anywhere
    ;; in the text, as someone looking for "hemoglobin" in "Glycated hemoglobin A1c" needs)
    [(and (eq? kind 'token) (equal? modifier "text"))
     (or-clauses (map (lambda (v) (text-clause name v)) (split-or value)))]
    [(and (eq? kind 'token) (equal? modifier "not"))
     (define c (or-clauses (map (lambda (v) (token-clause name v)) (split-or value))))
     (and c (clause (string-append "NOT " (clause-sql c)) (clause-args c)))]
    ;; a reference's [type] modifier: `subject:Patient=123` is `subject=Patient/123`
    [(and (eq? kind 'reference) modifier (regexp-match? #px"^[A-Z][A-Za-z]+$" modifier))
     (or-clauses (for/list ([v (in-list (split-or value))])
                   (if (regexp-match? #rx"/" v)
                       (and (regexp-match? (pregexp (string-append "(?:^|/)" modifier "/")) v) (reference-clause name v))
                       (exists-in "fhir_reference_index" name "x.target_type=? AND x.target_id=?" (list modifier v)))))]
    [(and modifier (not (member modifier (case kind [(string) '("exact" "contains")] [else '()])))) #f]
    [else
     (or-clauses
      (for/list ([v (in-list (split-or value))])
        (case kind
          [(token)     (token-clause name v)]
          [(uri)       (exists-in "fhir_token_index" name "x.code=?" (list v))]
          [(reference) (reference-clause name v)]
          [(string)    (string-clause name modifier v)]
          [(date)      (date-clause name v)]
          [(number)    (number-clause name v)]
          [(quantity)  (quantity-clause name v)])))]))

(define (token-clause name v)
  (match (regexp-match #px"^([^|]*)\\|(.*)$" v)
    [(list _ "" code) (exists-in "fhir_token_index" name "x.code=? AND x.system IS NULL" (list code))]
    [(list _ sys "")  (exists-in "fhir_token_index" name "x.system=?" (list sys) #:rank 6)]
    [(list _ sys code) (exists-in "fhir_token_index" name "x.code=? AND x.system=?" (list code sys))]
    [#f (exists-in "fhir_token_index" name "x.code=?" (list v))]))

;; text-clause : name words -> Clause   resources with a token of this parameter whose text (in
;; fhir_token_text) holds the words: the dictionary's few rows first, then the token index by code
(define (text-clause name v)
  (define pattern (string-append "%" (like-escape (fold-string v)) "%"))
  (define codes "x.code=d.code AND x.system IS d.system AND d.resource_type=x.resource_type AND d.param_name=x.param_name AND d.text_norm LIKE ? ESCAPE '\\'")
  (define ids (string-append "SELECT x.resource_id FROM fhir_token_text d JOIN fhir_token_index x ON " codes
                             " WHERE d.resource_type=? AND d.param_name=?"))
  (index-clause (string-append "r.id IN (" ids ")")
                (list pattern the-resource-type name)
                (string-append "EXISTS (SELECT 1 FROM fhir_token_index x INDEXED BY idx_token_owner JOIN fhir_token_text d ON " codes
                               " WHERE x.resource_id=r.id AND x.resource_type=? AND x.param_name=?)")
                3
                ids))

(define (reference-clause name v)
  (match (regexp-match #px"(?:^|/)([A-Z][A-Za-z]+)/([A-Za-z0-9.-]{1,64})$" v)
    [(list _ t id) (exists-in "fhir_reference_index" name "x.target_type=? AND x.target_id=?" (list t id))]
    [#f (exists-in "fhir_reference_index" name "x.target_id=?" (list v))]))

(define (like-escape s) (regexp-replace* #px"([%_\\\\])" s "\\\\\\1"))
(define (string-clause name modifier v)
  (match modifier
    ["exact"    (exists-in "fhir_string_index" name "x.value_exact=?" (list v))]
    ["contains" (exists-in "fhir_string_index" name "x.value_norm LIKE ? ESCAPE '\\'"
                           (list (string-append "%" (like-escape (fold-string v)) "%")))]
    [_          (exists-in "fhir_string_index" name "x.value_norm LIKE ? ESCAPE '\\'"
                           (list (string-append (like-escape (fold-string v)) "%")))]))

;; the spec's range semantics, over a target's range [lo,hi] and the search value's [plo,phi]
;; A Comparison is (list target-end operator search-end); a prefix's hold together (ne: not eq's).
(define (range-comparisons prefix)
  (case prefix
    [(eq ne) '((lo ">=" plo) (hi "<=" phi))]
    [(gt) '((hi ">" phi))]
    [(lt) '((lo "<" plo))]
    [(ge) '((hi ">=" plo))]
    [(le) '((lo "<=" phi))]
    [(sa) '((lo ">" phi))]
    [(eb) '((hi "<" plo))]
    [(ap) '((lo "<=" phi) (hi ">=" plo))]))

;; build-range : prefix lo-expression hi-expression plo phi -> (values sql args)
;; the prefix's comparisons over the target's two ends (SQL expressions) and the search range
(define (build-range prefix lo-col hi-col plo phi)
  (define cs (range-comparisons prefix))
  (define sql (string-join (for/list ([c (in-list cs)]) (format "~a ~a ?" (if (eq? (car c) 'lo) lo-col hi-col) (cadr c))) " AND "))
  (values (if (eq? prefix 'ne) (string-append "NOT (" sql ")") sql)
          (for/list ([c (in-list cs)]) (if (eq? (caddr c) 'plo) plo phi))))

;; zone-reach : minutes   how far a clock is from UTC at most (zones run -12:00 to +14:00)
(define zone-reach (* 14 60))

;; written-range-sql : prefix components components -> (values sql args)
;; A search value that names no zone, against each value's range AS WRITTEN (`local_low`/
;; `local_high`; a row without them was written in UTC or with no zone, or before the columns
;; were: its UTC range). The UTC columns come first, within a zone's reach of the value: they are
;; what the index is read by, and they only narrow what the written range then decides.
(define (written-range-sql prefix lo hi)
  (define-values (sql args)
    (build-range prefix "COALESCE(x.local_low,x.low)" "COALESCE(x.local_high,x.high)" (fmt lo) (fmt hi)))
  (cond
    [(eq? prefix 'ne) (values sql args)]
    [else
     (define cs (range-comparisons prefix))
     (values (string-append
              (string-join (for/list ([c (in-list cs)]) (format "x.~a ~a ?" (if (eq? (car c) 'lo) "low" "high") (cadr c))) " AND ")
              " AND " sql)
             (append (for/list ([c (in-list cs)])
                       (fmt (shift (if (eq? (caddr c) 'plo) lo hi)
                                   (if (member (cadr c) '(">=" ">")) (- zone-reach) zone-reach))))
                     args))]))

;; a value that is no date is an error, not an ignored parameter (search-value.rkt)
(define (date-clause name v)
  (define-values (p rest) (split-prefix v))
  (define parts (date-parts rest))
  (unless parts
    (raise-search-value name v (string-append "a date: YYYY, YYYY-MM, YYYY-MM-DD or YYYY-MM-DDThh:mm[:ss][Z|±hh:mm] after an optional"
                                              " prefix (eq ne gt lt ge le sa eb ap); a + in a query string is written %2B")))
  (match-define (list lo hi off) parts)
  ;; a zone: the instants (UTC). No zone: the clock each value was written on
  (let-values ([(sql args) (if off
                               (build-range p "x.low" "x.high" (fmt (shift lo (- off))) (fmt (shift hi (- off))))
                               (written-range-sql p lo hi))])
    (exists-in "fhir_date_index" name sql args)))

;; number-range : "100" -> (values 99.5 100.5); "1.5e2" etc. via the lexical precision
(define (number-range s)
  (define n (string->number s 10))
  (cond
    [(not (real? n)) (values #f #f)]
    [else
     (define frac (let ([m (regexp-match #px"\\.(\\d+)" s)]) (if m (string-length (cadr m)) 0)))
     (define half (* 1/2 (expt 10 (- frac))))
     (values (exact->inexact (- (inexact->exact n) half)) (exact->inexact (+ (inexact->exact n) half)))]))

;; number-bounds : prefix text -> (values lo hi)   the search value's range for eq/ne/ap (its
;; precision: 100 is [99.5, 100.5)); the exact value for the comparisons, which FHIR defines
;; "regardless of the precision" (gt8 matches 8.4: the range would have made it 8.5)
(define (number-bounds p s)
  (define-values (lo hi) (number-range s))
  (if (and lo (memq p '(gt lt ge le sa eb)))
      (let ([n (exact->inexact (string->number s 10))]) (values n n))
      (values lo hi)))

(define (number-clause name v)
  (define-values (p rest) (split-prefix v))
  (define-values (lo hi) (number-bounds p rest))
  (unless lo (raise-search-value name v "a number after an optional prefix (eq ne gt lt ge le sa eb ap)"))
  (and lo (let-values ([(sql args) (if (eq? p 'eq)
                                         (values "x.value >= ? AND x.value < ?" (list lo hi))
                                         (build-range p "x.value" "x.value" lo hi))])
            (exists-in "fhir_number_index" name sql args))))

(define (quantity-clause name v)
  (match-define (list num sys code)
    (let ([parts (string-split v "|" #:trim? #f)])
      (list (car parts) (and (> (length parts) 1) (cadr parts)) (and (> (length parts) 2) (caddr parts)))))
  (define-values (p rest) (split-prefix num))
  (define-values (lo hi) (number-bounds p rest))
  (unless lo (raise-search-value name v "a quantity: [prefix]number[|system|code]"))
  (and lo
       (let*-values ([(sql args) (if (eq? p 'eq)
                                     (values "x.value >= ? AND x.value < ?" (list lo hi))
                                     (build-range p "x.value" "x.value" lo hi))]
                     [(sql args) (if (and sys (not (string=? sys ""))) (values (string-append sql " AND x.system=?") (append args (list sys))) (values sql args))]
                     [(sql args) (if (and code (not (string=? code ""))) (values (string-append sql " AND x.code=?") (append args (list code))) (values sql args))])
         (exists-in "fhir_quantity_index" name sql args))))

(module+ test
  (require rackunit)
  ;; fold-string's ASCII route is the Unicode one: every text of one to three characters over an
  ;; alphabet with both cases, digits, punctuation, an accented letter and a combining mark
  (let ([alphabet (list #\a #\Z #\7 #\space #\- #\' #\é #\Å #\u0301 #\ß)])
    (for* ([a alphabet] [b (cons #f alphabet)] [c (cons #f alphabet)])
      (define text (list->string (filter values (list a b c))))
      (check-equal? (fold-string text) (fold-string/unicode text) text)))
  (check-equal? (fold-string "Glycated Hemoglobin") "glycated hemoglobin")
  (check-equal? (fold-string "Müller") "muller")
  ;; numbers: eq at the value's precision, the comparisons against the exact value (FHIR search)
  (define (bounds p s) (call-with-values (lambda () (number-bounds p s)) list))
  (check-equal? (bounds 'eq "100") '(99.5 100.5))
  (check-equal? (bounds 'gt "8") '(8.0 8.0))                      ; gt8 matches 8.4
  (check-equal? (bounds 'le "8.0") '(8.0 8.0))
  (check-equal? (bounds 'ap "8") '(7.5 8.5))
  ;; dates are ranges at their own precision, shifted to UTC when zoned
  (check-equal? (date-range "2024") (cons "2024-01-01T00:00:00.000" "2024-12-31T23:59:59.999"))
  (check-equal? (date-range "2024-02") (cons "2024-02-01T00:00:00.000" "2024-02-29T23:59:59.999"))
  (check-equal? (date-range "2024-03-01T01:30:00+02:00") (cons "2024-02-29T23:30:00.000" "2024-02-29T23:30:00.999"))
  (check-equal? (date-range "1999-12-31T23:00:00-05:00") (cons "2000-01-01T04:00:00.000" "2000-01-01T04:00:00.999"))
  (check-false (date-range "not a date"))
  ;; and as written: the same range on the value's own clock
  (check-equal? (written-range "1999-12-31T23:00:00-05:00") (cons "1999-12-31T23:00:00.000" "1999-12-31T23:00:00.999"))
  (check-equal? (written-range "2024-02") (date-range "2024-02"))
  (check-equal? (date-parts "2024-02-29T10:00+09:00") '((2024 2 29 10 0 0 0) (2024 2 29 10 0 59 999) 540))
  (check-equal? (caddr (date-parts "2024-02-29T10:00Z")) 0)
  (check-false (caddr (date-parts "2024-02-29")))
  ;; the forms read by character are read as the pattern reads them: every text made of a date, a
  ;; time, a fraction and a zone from these parts (the edges of the calendar and the clock, digits
  ;; that are not ASCII's, a part cut short), 31,360 of them, and whatever the reader answers itself
  ;; is the pattern's answer
  (let ([texts (for*/list ([d (in-list '("2024-02-29" "2023-02-29" "1999-12-31" "2024-13-01" "2024-00-10" "2024-04-31"
                                         "0001-01-01" "2024-1-01" "2024-02-3" "٢٠٢٤-02-29" "2024/02/29" "2024-02" "2024"
                                         "20240229"))]
                           [t (in-list '("" "T00:00:00" "T23:59:59" "T24:00:00" "T12:60:00" "T12:00:60" "T12:00" "T12"
                                         "T1٢:00:00" "t12:00:00" " 12:00:00" "T12-00-00" "T12:00:0" "T"))]
                           [f (in-list '("" ".0" ".5" ".12" ".123" ".999" ".1234567" "." ".x" ",5"))]
                           [z (in-list '("" "Z" "z" "+00:00" "-05:00" " 05:30" "+14:00" "-99:99" "+0500" "+05:0" "+5:00"
                                         "+05:00 " "ZZ" "-٠5:00" "+05-00" "x"))])
                 (string-append d t f z))])
    (check-equal? (length texts) 31360)
    (for ([s (in-list texts)])
      (define read (full-parts s))
      (when read (check-equal? read (pattern-parts s) s))
      (check-equal? (date-parts s) (pattern-parts s) s))
    ;; and it does read the usual ones itself
    (check-true (for/and ([s (in-list '("2024-02-29" "2024-02-29T10:00:00Z" "2024-02-29T10:00:00.123-05:00"
                                        "2024-02-29T10:00:00" "2024-02-29T10:00:00.5 05:30"))])
                  (and (full-parts s) #t)))
    (check-false (full-parts "2024-02"))
    ;; both ranges from one reading are the two ranges
    (for ([s (in-list texts)])
      (define both (date-ranges s))
      (check-equal? (and both (car both)) (date-range s) s)
      (check-equal? (and both (cdr both)) (written-range s) s)))
  ;; a reference's target, read by character as the pattern reads it: every text of up to five
  ;; of five parts, every four of twelve (24,641 texts), and the forms a reference takes
  (let* ([parts '("Patient" "P" "patient" "a1" "A-1.b" "_history" "3" "" "Pa" "x y" "http:" "Ünit")]
         [texts (for*/list ([k (in-range 1 6)]
                            [chosen (in-list (let loop ([k k])
                                               (if (zero? k) '(())
                                                   (for*/list ([p (in-list (take parts 5))] [rest (in-list (loop (sub1 k)))])
                                                     (cons p rest)))))])
                  (string-join chosen "/"))]
         [more (for*/list ([a (in-list parts)] [b (in-list parts)] [c (in-list parts)] [d (in-list parts)])
                 (string-join (list a b c d) "/"))])
    (for ([s (in-list (append texts more
                              (list "Patient/a" "http://x.org/fhir/Patient/a/_history/2" "Patient/a/_history/"
                                    "urn:uuid:0d4b" "#c1" "Patient/" "/Patient/a" "Patient//a"
                                    (string-append "Patient/" (make-string 64 #\a))
                                    (string-append "Patient/" (make-string 65 #\a)))))])
      (check-equal? (reference-target s) (reference-target/pattern s) s))
    (check-equal? (reference-target "http://x.org/fhir/Patient/a/_history/2") (cons "Patient" "a"))
    (check-equal? (reference-target "Observation/o-1.b") (cons "Observation" "o-1.b"))
    (check-false (reference-target "urn:uuid:0d4b")))
  (check-equal? (pad2 7) "07") (check-equal? (pad2 31) "31") (check-equal? (pad2 123) "123")
  (check-equal? (pad3 5) "005") (check-equal? (pad4 12345) "12345") (check-equal? (pad4 1) "0001")
  ;; a search value with a zone is compared as instants; one without, with each value as written —
  ;; after the UTC range within a zone's reach, which the index is read by
  (let ([zoned (date-clause "date" "ge2024-03-01T01:30:00+02:00")]
        [plain (date-clause "date" "2116-12-17")]
        [other (date-clause "date" "ne2116-12-17")])
    (check-regexp-match #rx"x[.]high >= [?]\\)$" (clause-sql zoned))
    (check-equal? (clause-args/type zoned "Observation") '("Observation" "date" "2024-02-29T23:30:00.000"))
    (check-regexp-match #rx"x[.]low >= [?] AND x[.]high <= [?] AND COALESCE\\(x[.]local_low,x[.]low\\) >= [?] AND COALESCE\\(x[.]local_high,x[.]high\\) <= [?]"
                        (clause-sql plain))
    (check-equal? (clause-args/type plain "Observation")
                  '("Observation" "date" "2116-12-16T10:00:00.000" "2116-12-18T13:59:59.999" "2116-12-17T00:00:00.000" "2116-12-17T23:59:59.999"))
    (check-regexp-match #rx"NOT \\(COALESCE" (clause-sql other))
    (check-equal? (length (clause-args/type other "Observation")) 4))
  ;; a bound moved past the last year stays one the text compares by
  (check-equal? (fmt (shift '(9999 12 31 23 0 0 0) zone-reach)) max-instant)
  ;; a value with a zone is two ranges, one without (or in UTC) one
  (check-equal? (date-rows "2116-12-17T23:52:00-05:00")
                (list (date-row "2116-12-18T04:52:00.000" "2116-12-18T04:52:00.999" "2116-12-17T23:52:00.000" "2116-12-17T23:52:00.999")))
  (check-equal? (date-rows "2116-12-17") (list (date-row "2116-12-17T00:00:00.000" "2116-12-17T23:59:59.999" #f #f)))
  (check-equal? (date-rows "2116-12-17T23:52:00Z") (list (date-row "2116-12-17T23:52:00.000" "2116-12-17T23:52:00.999" #f #f)))
  ;; an unencoded `+` decoded as a space is the zone's sign it was
  (check-equal? (date-range "2024-03-01T01:30:00 02:00") (date-range "2024-03-01T01:30:00+02:00"))
  ;; the calendar's: no month 13, no 30 February, no 24 o'clock
  (check-false (date-range "2125-13-01"))
  (check-false (date-range "2024-02-30"))
  (check-false (date-range "2024-02-01T24:00"))
  (check-true (pair? (date-range "2024-02-29")))
  (check-equal? (fold-string "Bénédicte") "benedicte")
  ;; comma = OR; escaped comma is literal
  (check-equal? (split-or "a,b\\,c") '("a" "b,c"))
  ;; compilation picks the table from the KIND, not the value's shape
  (check-regexp-match #rx"fhir_string_index" (clause-sql (compile-param "family" 'string #f "Chal")))
  (check-equal? (clause-args/type (compile-param "family" 'string #f "Chal") "Patient") '("Patient" "family" "chal%"))
  (check-regexp-match #rx"^\\(r.id IN .* OR r.id IN" (clause-sql (compile-param "gender" 'token #f "male,female")))
  (check-regexp-match #rx"^NOT r.id IN" (clause-sql (compile-param "gender" 'token "missing" "true")))
  ;; the subquery stands alone: its resource type is a bind value, filled in by the engine
  (check-false (regexp-match? #rx"r[.]resource_type" (clause-sql (compile-param "gender" 'token #f "male"))))
  (check-equal? (clause-args/type (compile-param "gender" 'token #f "male") "Patient") '("Patient" "gender" "male"))
  (check-false (compile-param "x" 'composite #f "a$b"))
  (check-false (compile-param "family" 'string "text" "x"))               ; unsupported modifier
  ;; a reference's type modifier names the target type: subject:Patient=123 = subject=Patient/123
  (check-equal? (compile-param "subject" 'reference "Patient" "123") (or-clauses (list (reference-clause "subject" "Patient/123"))))
  (define-values (lo hi) (number-range "100"))
  (check-equal? (list lo hi) '(99.5 100.5)))
