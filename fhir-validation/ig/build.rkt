#lang racket/base

;;; build.rkt — a form in a guide's own words, built into the resource it states.
;;;
;;; An implementation guide's profiles say what a resource of each holds: its elements, the names
;;; of its slices, the values it fixes. fhir/sd/structure reads that as a Structure. This module is
;;; the meaning of a form written against one — pure over the Structure and the form:
;;;
;;;   (us-core-blood-pressure
;;;     (status final)
;;;     (subject (reference "Patient/ann"))
;;;     (effectiveDateTime "2026-01-05")
;;;     (systolic (valueQuantity (value 120) (unit "mmHg")))
;;;     (diastolic (valueQuantity (value 80) (unit "mmHg"))))
;;;
;;; A Form is (word Item ...), as data or as syntax (a problem is reported with the piece it is
;;; about, so a macro can place it). An Item is one of
;;;   a Clause (word Item ...)      the word an element of the shape being built (its JSON name; a
;;;                                 choice by its member, valueQuantity), `_name` for a primitive's
;;;                                 own id and extensions, or a SLICE's name (systolic; written
;;;                                 element:slice where the bare name would mean two things)
;;;   a string, number or boolean   a primitive's value
;;;   a symbol                      a code (final), or null (a list entry that is only extensions)
;;;   #hasheq(…)                    a value as JSON, taken as it stands
;;;   (unquote e) i.e. ,e           a value the program computes (asked of `escape`)
;;;
;;; What a form builds, clause by clause:
;;;   - an element that repeats takes an entry from each clause that names it (a primitive: every
;;;     value of the clause), in the order written; one that does not repeat is written once;
;;;   - a slice's clause is an entry of the sliced element, built by what the guide says of that
;;;     slice. An extension's slice whose Extension holds one kind of value takes the value itself:
;;;     (birthsex "F");
;;;   - an element that holds any resource takes a form: (contained (us-core-medication …));
;;;   - when an object is finished, each element its shape REQUIRES that the form did not write
;;;     starts as what the guide settles: the value it assigns (fixed or pattern); an object whose
;;;     own required elements are all settled; for a list, an entry of each slice it requires when
;;;     those are settled. Nothing is added to what the form wrote.
;;;   - a resource of a profile claims it (meta.profile), unless the form states the profiles.

(require racket/list racket/string
         (only-in fhir/suggest did-you-mean))

(provide (struct-out problem) (struct-out built) hole hole?
         build-form
         ;; what the decompiler shares
         shape-of field-table slice-table slice-word slice-shape defaults-of element-shape
         value-field-of code-word? primitive-kind-ok? stamped)

;; ---- data -------------------------------------------------------------------------------------------
;; A Problem is (problem piece message): the piece of the form it is about (syntax or data).
(struct problem (piece message) #:transparent)
;; A Built is (built json problems places): the resource (with `hole` where a value is not known
;; yet), what is wrong with the form, and where each written value is in the resource — a table
;; from its place as FHIR writes one ("Observation.component[1].valueQuantity.value") to its piece.
(struct built (json problems places))
;; hole: the value of an (unquote e) that is not evaluated (a form checked when it is compiled)
(define hole (string->uninterned-symbol "hole"))
(define (hole? v) (eq? v hole))

;; ---- reading a form ---------------------------------------------------------------------------------
(define (bare x) (if (syntax? x) (syntax-e x) x))
(define (plain x) (if (syntax? x) (syntax->datum x) x))
;; parts : Item -> (listof Item) | #f   a list's items
(define (parts x) (if (syntax? x) (syntax->list x) (and (list? x) x)))
;; escape? : Item -> boolean   ,e
(define (escape? x)
  (define ps (parts x))
  (and ps (= (length ps) 2) (eq? (bare (car ps)) 'unquote)))
;; clause? : Item -> boolean   (word …)
(define (clause? x)
  (define ps (parts x))
  (and ps (pair? ps) (symbol? (bare (car ps))) (not (escape? x))))
;; scalar? : Item -> boolean   a value written as one token
(define (scalar? x) (let ([v (bare x)]) (or (string? v) (number? v) (boolean? v) (symbol? v))))

;; ---- reading a Structure ----------------------------------------------------------------------------
;; shape-of : Structure name -> Shape | #f
(define (shape-of s name) (hash-ref (hash-ref s 'shapes) (if (symbol? name) name (string->symbol name)) #f))

;; field-table : Shape -> (hash name Field)   kept with the shape
(define field-tables (make-weak-hasheq))
(define (field-table shape)
  (hash-ref! field-tables shape
             (lambda () (for/hash ([f (in-list (hash-ref shape 'elements))]) (values (hash-ref f 'name) f)))))

;; slice-table : Shape -> (hash word (cons Field Slice))   every slice as element:slice, and by its
;; bare name when that names one slice of the shape and no element
(define slice-tables (make-weak-hasheq))
(define (slice-table shape)
  (hash-ref! slice-tables shape
             (lambda ()
               (define all (for*/list ([f (in-list (hash-ref shape 'elements))] [sl (in-list (hash-ref f 'slices '()))]) (cons f sl)))
               (define names (map (lambda (p) (hash-ref (cdr p) 'name)) all))
               (for/fold ([t (hash)]) ([p (in-list all)])
                 (define n (hash-ref (cdr p) 'name))
                 (define full (string-append (hash-ref (car p) 'name) ":" n))
                 (define alone? (and (= 1 (count (lambda (o) (equal? o n)) names)) (not (hash-ref (field-table shape) n #f))))
                 (let ([t (hash-set t full p)]) (if alone? (hash-set t n p) t))))))

;; slice-word : Shape Field Slice -> string   how a form names the slice: its bare name where that
;; is one thing, else element:slice
(define (slice-word shape f sl)
  (define n (hash-ref sl 'name))
  (if (eq? (cdr (hash-ref (slice-table shape) n (cons #f #f))) sl) n (string-append (hash-ref f 'name) ":" n)))

;; slice-shape : Structure Field Slice -> Shape | #f   what one entry of the slice is built by: the
;; slice's own shape, else the element's
(define (slice-shape s f sl)
  (cond [(hash-ref sl 'shape #f) => (lambda (n) (shape-of s n))]
        [(hash-ref (hash-ref f 'type) 'shape #f) => (lambda (n) (shape-of s n))]
        [else #f]))

;; element-shape : Structure -> Shape   what a primitive's `_name` holds: an id and extensions
(define (element-shape s)
  (hasheq 'name "Element" 'type "Element" 'kind "datatype" 'doc ""
          'elements (list (hasheq 'name "id" 'min 0 'max "1" 'many #f 'type (hasheq 'primitive "string") 'short "")
                          (hasheq 'name "extension" 'min 0 'max "*" 'many #t 'short ""
                                  'type (if (shape-of s "Extension") (hasheq 'shape "Extension") (hasheq 'any "Extension"))))))

;; value-field-of : Shape -> Field | #f   the one value an Extension's shape holds, when it holds
;; one kind and it is a primitive: what (slice "value") sets
(define (value-field-of shape)
  (and (equal? (hash-ref shape 'type #f) "Extension")
       (let ([vs (filter (lambda (f) (regexp-match? #rx"^value[A-Z]" (hash-ref f 'name))) (hash-ref shape 'elements))])
         (and (= (length vs) 1) (hash-ref (hash-ref (car vs) 'type) 'primitive #f) (car vs)))))

;; ---- what the guide settles -------------------------------------------------------------------------
(define none (string->uninterned-symbol "none"))

;; defaults-of : Structure -> (values default fill)
;;   default : Field -> jsexpr | none   what a required element starts as when the form does not
;;     write it: the value the definition assigns; an object of a shape that is settled; for a
;;     list, an entry of each slice it requires when those are settled, else one entry of a
;;     settled shape. `none` when the definition does not settle it.
;;   fill : Shape object -> object   the object with each required element it lacks, when settled
(define (defaults-of s)
  (define settled (make-hasheq))
  ;; settled? : Shape -> boolean   it requires something, and everything it requires has a default
  (define (settled? shape)
    (hash-ref settled shape
              (lambda ()
                (hash-set! settled shape #f)       ; a shape that holds itself is not settled by itself
                (define required (filter (lambda (f) (>= (hash-ref f 'min) 1)) (hash-ref shape 'elements)))
                (define ok? (and (pair? required) (for/and ([f (in-list required)]) (not (eq? none (default f))))))
                (hash-set! settled shape ok?)
                ok?)))
  (define (default f)
    (define assigned (hash-ref f 'fixed (lambda () (hash-ref f 'pattern none))))
    (define many? (hash-ref f 'many))
    (define shape (let ([n (hash-ref (hash-ref f 'type) 'shape #f)]) (and n (shape-of s n))))
    (cond [(< (hash-ref f 'min) 1) none]
          [(not (eq? assigned none)) (if many? (list assigned) assigned)]
          [(not shape) none]
          [(not many?) (if (settled? shape) (fill shape (hasheq)) none)]
          [else
           (define demanded (filter (lambda (sl) (>= (hash-ref sl 'min) 1)) (hash-ref f 'slices '())))
           (cond [(pair? demanded)
                  (define shapes (for/list ([sl (in-list demanded)]) (let ([n (hash-ref sl 'shape #f)]) (and n (shape-of s n)))))
                  (if (and (andmap (lambda (x) (and x (settled? x))) shapes)
                           (>= (apply + (map (lambda (sl) (hash-ref sl 'min)) demanded)) (hash-ref f 'min)))
                      (append* (for/list ([sl (in-list demanded)] [x (in-list shapes)])
                                 (for/list ([_ (in-range (hash-ref sl 'min))]) (fill x (hasheq)))))
                      none)]
                 [(and (= (hash-ref f 'min) 1) (settled? shape)) (list (fill shape (hasheq)))]
                 [else none])]))
  (define (fill shape obj)
    (for/fold ([obj obj]) ([f (in-list (hash-ref shape 'elements))]
                           #:when (>= (hash-ref f 'min) 1))
      (define key (string->symbol (hash-ref f 'name)))
      (cond [(or (hash-has-key? obj key)
                 (hash-has-key? obj (string->symbol (string-append "_" (hash-ref f 'name)))))
             obj]
            [else (let ([d (default f)]) (if (eq? d none) obj (hash-set obj key d)))])))
  (values default fill))

;; stamped : Structure object -> object   a resource of a profile claims it, unless it says which
;; profiles it claims
(define (stamped s json)
  (define url (hash-ref s 'url #f))
  (define meta (hash-ref json 'meta (hasheq)))
  (if (and (hash-ref s 'profile #f) url (hash? meta) (not (hash-has-key? meta 'profile)))
      (hash-set json 'meta (hash-set meta 'profile (list url)))
      json))

;; ---- values -----------------------------------------------------------------------------------------
;; code-word? : string -> boolean   a code a form can write as a word: (status final)
(define (code-word? text) (and (regexp-match? #px"^[A-Za-z][A-Za-z0-9-]*$" text) (not (equal? text "null"))))

;; primitive-kind-ok? : primitive-code value -> boolean   is the value of the JSON kind the
;; primitive is written as
(define (primitive-kind-ok? code v)
  (case code
    [("boolean") (boolean? v)]
    [("integer" "positiveInt" "unsignedInt") (exact-integer? v)]
    [("decimal") (and (real? v) (rational? v))]
    [else (string? v)]))

;; kind-words : primitive-code -> string   what to write
(define (kind-words code)
  (case code
    [("boolean") "#t or #f"]
    [("integer" "positiveInt" "unsignedInt") "a whole number"]
    [("decimal") "a number"]
    [("code") "a string, or the code as a word"]
    [else "a string"]))

;; shown : Item -> string   a piece as the form wrote it
(define (shown x) (let ([o (open-output-string)]) (write (plain x) o) (get-output-string o)))

;; ---- building ---------------------------------------------------------------------------------------
;; build-form : Structure Form [#:escape (Item -> any)] [#:nested (symbol -> Structure | #f)] -> Built
;; `escape`: the value of an (unquote e) item (default: `hole`, nothing is evaluated).
;; `nested`: the Structure a word names, for a resource written inside this one.
(define (build-form s form #:escape [escape (lambda (_) hole)] #:nested [nested (lambda (_) #f)])
  (define problems '())
  (define places (make-hash))
  (define (problem! piece fmt . args) (set! problems (cons (problem piece (apply format fmt args)) problems)))
  (define (place! where piece) (hash-set! places where piece))

  ;; build-resource : Structure Form where -> object   `where`: its place, or #f for its own type's name
  (define (build-resource s form where)
    (define-values (default fill) (defaults-of s))
    (define type (hash-ref s 'type))
    (define loc (or where type))
    (define elements (element-shape s))

    ;; at : loc name many? index -> loc
    (define (at loc name many? i) (string-append loc "." name (if many? (format "[~a]" i) "")))

    ;; build-object : Shape (listof Item) loc -> object
    (define (build-object shape items loc)
      (fill shape
            (for/fold ([obj (hasheq)]) ([item (in-list items)])
              (cond [(clause? item) (clause shape obj item loc)]
                    [else (problem! item "~a is no clause: an element of ~a is written (element value …)" (shown item) (hash-ref shape 'name))
                          obj]))))

    ;; clause : Shape object Clause loc -> object   the object with what the clause states
    (define (clause shape obj item loc)
      (define head (car (parts item)))
      (define args (cdr (parts item)))
      (define word (symbol->string (bare head)))
      (define fields (field-table shape))
      (cond
        [(hash-ref fields word #f) => (lambda (f) (field-clause f obj item args loc))]
        [(and (regexp-match? #rx"^_." word) (let ([f (hash-ref fields (substring word 1) #f)]) (and f (hash-ref (hash-ref f 'type) 'primitive #f) f)))
         => (lambda (f) (element-clause f obj item args loc))]
        [(hash-ref (slice-table shape) word #f) => (lambda (p) (slice-clause (car p) (cdr p) obj item args loc))]
        [else
         (problem! head "~a has no element or slice `~a`~a" (hash-ref shape 'name) word
                   (did-you-mean word (append (hash-keys fields) (hash-keys (slice-table shape)))))
         obj]))

    ;; set-one : object Field value Item -> object   an element that does not repeat, written once
    (define (set-one obj f v item)
      (define key (string->symbol (hash-ref f 'name)))
      (when (hash-has-key? obj key)
        (problem! item "`~a` is written twice: it holds one value" (hash-ref f 'name)))
      (hash-set obj key v))

    ;; add : object Field (listof value) -> object   entries added to an element that repeats
    (define (add obj f vs)
      (define key (string->symbol (hash-ref f 'name)))
      (hash-set obj key (append (hash-ref obj key '()) vs)))

    ;; next : object key -> natural   the index the next entry of a list takes
    (define (next obj key) (length (hash-ref obj key '())))

    ;; field-clause : Field object Clause (listof Item) loc -> object
    (define (field-clause f obj item args loc)
      (define name (hash-ref f 'name))
      (define key (string->symbol name))
      (define many? (hash-ref f 'many))
      (cond
        [(hash-ref (hash-ref f 'type) 'primitive #f)
         (cond [(null? args) (problem! item "`~a` needs a value: ~a" name (kind-words (hash-ref (hash-ref f 'type) 'primitive))) obj]
               [many?
                (add obj f (append* (for/list ([a (in-list args)] [i (in-naturals (next obj key))])
                                      (place! (at loc name #t i) a)
                                      (primitive-values f a #t))))]
               [(pair? (cdr args)) (problem! item "`~a` holds one value, and ~a are given" name (length args)) obj]
               [else (place! (at loc name #f 0) (car args))
                     (define vs (primitive-values f (car args) #f))
                     (if (null? vs) obj (set-one obj f (car vs) item))])]
        [else
         (define here (at loc name many? (next obj key)))
         (place! here item)
         (define vs (complex-values f args here item))
         (cond [(null? vs) obj]
               [many? (add obj f vs)]
               [else (set-one obj f (car vs) item)])]))

    ;; primitive-values : Field Item list? -> (listof value)   one written value as JSON (none when
    ;; it is no value of the primitive; a computed list gives its values to a list)
    (define (primitive-values f a many?)
      (define code (hash-ref (hash-ref f 'type) 'primitive))
      (define name (hash-ref f 'name))
      (define (checked v piece)
        (cond [(hole? v) (list v)]
              [(and many? (eq? v 'null)) (list v)]
              [(primitive-kind-ok? code v)
               (define codes (hash-ref f 'codes #f))
               (cond [(and codes (string? v) (not (member v codes)))
                      (problem! piece "`~a` is ~s, which is not one of its codes~a: ~a" name v
                                (did-you-mean v codes) (string-join codes ", "))
                      '()]
                     [else (list (if (and (real? v) (not (exact-integer? v))) (exact->inexact v) v))])]
              [else (problem! piece "`~a` is a ~a: write ~a, not ~a" name code (kind-words code) (shown piece)) '()]))
      (define v (bare a))
      (cond [(escape? a)
             (define g (escape a))
             (if (and many? (list? g)) (append-map (lambda (x) (checked x a)) g) (checked g a))]
            [(eq? v 'null) (checked 'null a)]
            [(symbol? v) (if (equal? code "code")
                             (checked (symbol->string v) a)
                             (begin (problem! a "`~a` is a ~a: write ~a, not the word ~a" name code (kind-words code) v) '()))]
            [(scalar? a) (checked v a)]
            [else (problem! a "`~a` is a ~a: write ~a, not ~a" name code (kind-words code) (shown a)) '()]))

    ;; complex-values : Field (listof Item) loc Clause -> (listof value)   what a clause gives an
    ;; element that holds objects: one entry (a computed list gives a list its entries)
    (define (complex-values f args here item)
      (define name (hash-ref f 'name))
      (define t (hash-ref f 'type))
      (cond
        [(and (= (length args) 1) (escape? (car args)))
         (define g (escape (car args)))
         (cond [(hole? g) (list g)]
               [(and (hash-ref f 'many) (list? g)) g]
               [(hash? g) (list g)]
               [else (problem! (car args) "`~a` holds an object: the value computed is ~e" name g) '()])]
        [(and (= (length args) 1) (hash? (bare (car args)))) (list (plain (car args)))]
        [(hash-ref t 'shape #f) => (lambda (n) (list (build-object (shape-of s n) args here)))]
        [(and (= (length args) 1) (clause? (car args)) (nested (bare (car (parts (car args))))))
         => (lambda (other) (list (build-resource other (car args) here)))]
        [else
         (problem! item "`~a` holds ~a: write it as a form of a resource type or profile of the guide, as JSON (#hasheq(…)), or computed (,expression)"
                   name (if (member (hash-ref t 'any "") '("Resource" "DomainResource")) "a resource" (format "a ~a" (hash-ref t 'any "value"))))
         '()]))

    ;; element-clause : Field object Clause (listof Item) loc -> object   `_name`: a primitive's own
    ;; id and extensions; for a list, an entry a clause ((_given) is an entry with none)
    (define (element-clause f obj item args loc)
      (define name (string-append "_" (hash-ref f 'name)))
      (define side (hasheq 'name name 'many (hash-ref f 'many) 'type (hasheq 'shape "Element")))
      (define key (string->symbol name))
      (define here (at loc name (hash-ref f 'many) (next obj key)))
      (place! here item)
      (define v (cond [(and (null? args) (hash-ref f 'many)) 'null]
                      [(and (= (length args) 1) (hash? (bare (car args)))) (plain (car args))]
                      [else (build-object elements args here)]))
      (if (hash-ref f 'many) (add obj side (list v)) (set-one obj side v item)))

    ;; slice-clause : Field Slice object Clause (listof Item) loc -> object   an entry of the sliced
    ;; element, built by what the guide says of the slice
    (define (slice-clause f sl obj item args loc)
      (define name (hash-ref f 'name))
      (define key (string->symbol name))
      (define many? (hash-ref f 'many))
      (define here (at loc name many? (next obj key)))
      (place! here item)
      (define shape (slice-shape s f sl))
      (define value-field (and shape (value-field-of shape)))
      (define v
        (cond [(not shape) (problem! item "the slice `~a` of `~a` holds no object: write (~a value)" (hash-ref sl 'name) name name) hole]
              [(and (= (length args) 1) (escape? (car args)))
               (let ([g (escape (car args))])
                 (cond [(or (hole? g) (hash? g)) g]
                       [value-field (build-object shape (list (list (string->symbol (hash-ref value-field 'name)) (car args))) here)]
                       [else (problem! (car args) "the slice `~a` holds an object: the value computed is ~e" (hash-ref sl 'name) g) hole]))]
              [(and (= (length args) 1) (hash? (bare (car args)))) (plain (car args))]
              ;; an extension that holds one kind of value takes the value itself
              [(and value-field (= (length args) 1) (scalar? (car args)))
               (build-object shape (list (list (string->symbol (hash-ref value-field 'name)) (car args))) here)]
              [else (held sl shape (build-object shape args here))]))
      (if many? (add obj f (list v)) (set-one obj f v item)))

    ;; held : Slice Shape object -> object   for a slice with no shape of its own, the values the
    ;; guide says its entries hold, where the form wrote nothing
    (define (held sl shape obj)
      (if (hash-ref sl 'shape #f)
          obj
          (for/fold ([obj obj]) ([h (in-list (hash-ref sl 'holds '()))] #:when (hash-has-key? h 'value))
            (hold-in shape obj (string-split (hash-ref h 'path) ".") (hash-ref h 'value)))))

    ;; hold-in : Shape object (listof step) value -> object
    (define (hold-in shape obj steps value)
      (define f (hash-ref (field-table shape) (car steps) #f))
      (define key (string->symbol (car steps)))
      (define sub (and f (let ([n (hash-ref (hash-ref f 'type) 'shape #f)]) (and n (shape-of s n)))))
      (cond [(not f) obj]
            [(null? (cdr steps)) (if (hash-has-key? obj key) obj (hash-set obj key (if (hash-ref f 'many) (list value) value)))]
            [(not sub) obj]
            [(hash-ref f 'many)
             (define entries (hash-ref obj key '()))
             (cond [(null? entries) (hash-set obj key (list (hold-in sub (hasheq) (cdr steps) value)))]
                   [(and (null? (cdr entries)) (hash? (car entries))) (hash-set obj key (list (hold-in sub (car entries) (cdr steps) value)))]
                   [else obj])]
            [else (define inner (hash-ref obj key (hasheq)))
                  (if (hash? inner) (hash-set obj key (hold-in sub inner (cdr steps) value)) obj)]))

    (define root (shape-of s (hash-ref s 'root)))
    (stamped s (hash-set (build-object root (cdr (parts form)) loc) 'resourceType type)))

  (define json (build-resource s form #f))
  (built json (reverse problems) places))

;; ---- tests ------------------------------------------------------------------------------------------
(module+ test
  (require rackunit)
  ;; a small structure by hand: a profile of a made-up resource with a sliced list and a fixed code
  (define (field name min many type . more) (apply hasheq 'name name 'min min 'max (if many "*" "1") 'many many 'type type 'short "" more))
  (define s
    (hasheq 'root "Reading" 'type "Observation" 'url "http://example.org/StructureDefinition/reading" 'profile #t
            'shapes
            (hasheq 'Reading
                    (hasheq 'name "Reading" 'type "Observation" 'kind "resource" 'doc ""
                            'elements
                            (list (field "id" 0 #f (hasheq 'primitive "id"))
                                  (field "status" 1 #f (hasheq 'primitive "code") 'codes '("final" "amended"))
                                  (field "code" 1 #f (hasheq 'shape "Concept") 'pattern (hasheq 'text "reading"))
                                  (field "note" 0 #t (hasheq 'primitive "string"))
                                  (field "count" 0 #f (hasheq 'primitive "integer"))
                                  (field "category" 1 #t (hasheq 'shape "Concept")
                                         'slices (list (hasheq 'name "kind" 'min 1 'max "1" 'shape "Kind")))
                                  (field "part" 0 #t (hasheq 'shape "Part")
                                         'slices (list (hasheq 'name "high" 'min 0 'max "1" 'shape "High")
                                                       (hasheq 'name "low" 'min 0 'max "1"
                                                               'holds (list (hasheq 'path "label" 'value "low")))))
                                  (field "extension" 0 #t (hasheq 'shape "Extension")
                                         'slices (list (hasheq 'name "mood" 'min 0 'max "1" 'shape "Mood")))
                                  (field "contained" 0 #t (hasheq 'any "Resource"))))
                    'Concept (hasheq 'name "Concept" 'type "CodeableConcept" 'kind "datatype" 'doc ""
                                     'elements (list (field "text" 0 #f (hasheq 'primitive "string"))))
                    'Kind (hasheq 'name "Kind" 'type "CodeableConcept" 'kind "datatype" 'doc ""
                                  'elements (list (field "text" 1 #f (hasheq 'primitive "string") 'fixed "vital")))
                    'Part (hasheq 'name "Part" 'type "BackboneElement" 'kind "backbone" 'doc ""
                                  'elements (list (field "label" 0 #f (hasheq 'primitive "string"))
                                                  (field "value" 0 #f (hasheq 'primitive "decimal"))))
                    'High (hasheq 'name "High" 'type "BackboneElement" 'kind "backbone" 'doc ""
                                  'elements (list (field "label" 1 #f (hasheq 'primitive "string") 'fixed "high")
                                                  (field "value" 1 #f (hasheq 'primitive "decimal"))))
                    'Extension (hasheq 'name "Extension" 'type "Extension" 'kind "datatype" 'doc ""
                                       'elements (list (field "url" 1 #f (hasheq 'primitive "uri"))
                                                       (field "valueString" 0 #f (hasheq 'primitive "string"))
                                                       (field "valueCode" 0 #f (hasheq 'primitive "code"))))
                    'Mood (hasheq 'name "Mood" 'type "Extension" 'kind "datatype" 'doc ""
                                  'elements (list (field "url" 1 #f (hasheq 'primitive "uri") 'fixed "http://example.org/mood")
                                                  (field "valueCode" 0 #f (hasheq 'primitive "code")))))))
  (define (json-of form #:escape [escape (lambda (_) hole)]) (built-json (build-form s form #:escape escape)))
  (define (messages form) (map problem-message (built-problems (build-form s form))))

  ;; what the profile settles is not said: the code's pattern, the required slice, the claim
  (check-equal? (json-of '(reading (status final)))
                (hasheq 'resourceType "Observation" 'status "final" 'code (hasheq 'text "reading")
                        'category (list (hasheq 'text "vital"))
                        'meta (hasheq 'profile (list "http://example.org/StructureDefinition/reading"))))
  ;; what the form writes is kept as written: nothing is added to an element it wrote
  (check-equal? (hash-ref (json-of '(reading (status "amended") (code (text "other")) (category (text "x")))) 'category)
                (list (hasheq 'text "x")))
  (check-equal? (hash-ref (json-of '(reading (status final) (code (text "other")))) 'code) (hasheq 'text "other"))
  ;; a list takes an entry from each clause, in order; a primitive list every value of a clause
  (check-equal? (hash-ref (json-of '(reading (status final) (note "a" "b") (note "c"))) 'note) '("a" "b" "c"))
  (check-equal? (hash-ref (json-of '(reading (status final) (part (label "x")) (high (value 7.5)) (low (value 1)) (part:high (value 9))))
                          'part)
                (list (hasheq 'label "x") (hasheq 'label "high" 'value 7.5) (hasheq 'label "low" 'value 1)
                      (hasheq 'label "high" 'value 9)))
  ;; an extension's slice takes its one value
  (check-equal? (hash-ref (json-of '(reading (status final) (mood calm))) 'extension)
                (list (hasheq 'url "http://example.org/mood" 'valueCode "calm")))
  (check-equal? (hash-ref (json-of '(reading (status final) (mood (valueCode "calm")))) 'extension)
                (list (hasheq 'url "http://example.org/mood" 'valueCode "calm")))
  ;; a primitive's own extensions; JSON as it stands
  (check-equal? (hash-ref (json-of '(reading (status final) (_status (extension (url "http://x") (valueString "y"))))) '_status)
                (hasheq 'extension (list (hasheq 'url "http://x" 'valueString "y"))))
  (check-equal? (hash-ref (json-of '(reading (status final) (note "a" null) (_note) (_note (id "n2")))) '_note) (list 'null (hasheq 'id "n2")))
  (check-equal? (hash-ref (json-of '(reading (status final) (part #hasheq((label . "raw"))))) 'part) (list (hasheq 'label "raw")))
  ;; a computed value: a hole when not evaluated, its value when it is; a list gives a list its entries
  (check-true (hole? (hash-ref (json-of '(reading (status final) (count ,n))) 'count)))
  (check-equal? (hash-ref (json-of '(reading (status final) (count ,n)) #:escape (lambda (_) 3)) 'count) 3)
  (check-equal? (hash-ref (json-of '(reading (status final) (note ,xs)) #:escape (lambda (_) '("a" "b"))) 'note) '("a" "b"))
  (check-equal? (hash-ref (json-of '(reading (status final) (mood ,m)) #:escape (lambda (_) "calm")) 'extension)
                (list (hasheq 'url "http://example.org/mood" 'valueCode "calm")))
  ;; a resource inside: a form of another structure
  (check-equal? (hash-ref (built-json (build-form s '(reading (status final) (contained (reading (id "inner") (status amended))))
                                                  #:nested (lambda (w) (and (eq? w 'reading) s))))
                          'contained)
                (list (hasheq 'resourceType "Observation" 'id "inner" 'status "amended" 'code (hasheq 'text "reading")
                              'category (list (hasheq 'text "vital"))
                              'meta (hasheq 'profile (list "http://example.org/StructureDefinition/reading")))))
  ;; problems, each about its piece
  (check-equal? (messages '(reading (stauts final)))
                '("Reading has no element or slice `stauts` (did you mean `status`?)"))
  (check-regexp-match #rx"not one of its codes \\(did you mean `final`\\?\\): final, amended" (car (messages '(reading (status finl)))))
  (check-regexp-match #rx"`count` is a integer: write a whole number, not \"3\"" (car (messages '(reading (status final) (count "3")))))
  (check-regexp-match #rx"`note` is a string: write a string, not the word a" (car (messages '(reading (status final) (note a)))))
  (check-regexp-match #rx"written twice" (car (messages '(reading (status final) (status amended)))))
  (check-regexp-match #rx"holds one value, and 2 are given" (car (messages '(reading (status final amended)))))
  (check-regexp-match #rx"is no clause" (car (messages '(reading "x" (status final)))))
  (check-regexp-match #rx"holds a resource" (car (messages '(reading (status final) (contained (text "x"))))))
  ;; where each written value is
  (let ([b (build-form s '(reading (status final) (part (label "x")) (high (value 7.5))))])
    (check-equal? (hash-ref (built-places b) "Observation.status") 'final)
    (check-equal? (hash-ref (built-places b) "Observation.part[1].value") 7.5)
    (check-equal? (hash-ref (built-places b) "Observation.part[0]") '(part (label "x"))))
  ;; a form as syntax is read as the same form, and a problem is about its syntax
  (let ([b (build-form s #'(reading (status final) (cuont 3)))])
    (check-equal? (hash-ref (built-json b) 'status) "final")
    (check-true (syntax? (problem-piece (car (built-problems b)))))
    (check-equal? (syntax-e (problem-piece (car (built-problems b)))) 'cuont)))
