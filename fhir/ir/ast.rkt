#lang racket/base

;;; ir/ast.rkt — the Core IR's data definition: the form of a FHIR program to be RUN.
;;;
;;; docs/core-ir.md is the plan; this module is sections 3.1 to 3.3 as prefab structs, so an IR
;;; program is literal data (kept in a compiled module, written with racket/fasl: ir/serialize).
;;; Every struct is named `ir-…` (or `ty-…`, `step-…`, `lit-…`): the plan's `if`, `let` and `var`
;;; would shadow Racket's own.
;;;
;;; A Type is one of (3.1):
;;;   (ty-fhir Release Symbol)       a FHIR type of one release ('R4 'Observation); Release may be #f
;;;   (ty-system Symbol)             Boolean Integer Long Decimal String Date DateTime Time Quantity
;;;                                  Code Concept Ratio
;;;   (ty-coll Type)                 FHIRPath's collection (empty is a value, never null)
;;;   (ty-opt Type)                  CQL's single value that may be null
;;;   (ty-list Type) (ty-interval Type) (ty-tuple ((Symbol . Type) …))   CQL's structured values
;;;   (ty-choice (Type …))
;;;   'Any                           not known
;;;   Symbol                         a type named as written and resolved when the program runs
;;;                                  (a FHIRPath instance selector's `FHIR.Coding`, `System.Quantity`)
;;;
;;; A Literal is one of — a literal keeps its lexeme, so no precision is lost on the way:
;;;   Integer | String | Boolean | 'empty | Symbol (a name the operation reads: a type specifier,
;;;   an error kind)
;;;   (lit-decimal Lexeme)          "1.50" — the scale is in the lexeme
;;;   (lit-long Digits)             FHIRPath's `42L`
;;;   (lit-quantity Number Unit)    Number an Integer or a lit-decimal; Unit a UCUM string or a
;;;                                 calendar word
;;;   (lit-date Text) (lit-datetime Text) (lit-time Text)   the temporal as written, without its `@`
;;;
;;; An Expr is one of (3.2):
;;;   (ir-lit Literal Type)
;;;   (ir-var Symbol)                 a bound name ($this, $index, $total, a query alias, a let)
;;;   (ir-ext Symbol)                 an external (%resource, a view constant, a CQL parameter)
;;;   (ir-let ((Symbol Expr) …) Expr) bindings, in a scope of their own (no bindings: just the scope)
;;;   (ir-nav Expr Step)              one navigation step
;;;   (ir-call OpId (Expr …))         an operation of the catalogue, its operands evaluated in order
;;;   (ir-lazy-call OpId (Expr …))    an operation that decides which operands to evaluate, and how
;;;   (ir-if Expr Expr Expr)
;;;   (ir-each Kind Expr Symbol Expr) a loop over the source's items, the Symbol bound to each item
;;;                                   (and the item the body's focus); Kind is one of each-kinds
;;;   (ir-sort Expr ((Expr . Dir) …)) Dir 'asc | 'desc; no keys is the items' natural order
;;;   (ir-aggregate Expr Symbol Expr (or/c #f Expr))   source, accumulator, body, initial value
;;;   (ir-query Sources Lets Where Return Sort)        CQL (not built yet)
;;;   (ir-retrieve DataType CodePath Codes Profile)    CQL (not built yet)
;;;   (ir-new Type ((Symbol . Expr) …))                building a value
;;;   (ir-src Loc Expr)               a source position around a node
;;; An OpId is a Symbol naming a catalogue entry (ir/catalogue): fp.where, cql.Add, rt.member-of.
;;;
;;; A Step is one of:
;;;   (step-field Key Many?)          an element known to the type, by its JSON key
;;;   (step-choice Name Type (Key …)) a choice element of a type, read through its member keys; a
;;;                                   node of another type is navigated by Name, as (step-dyn Name)
;;;   (step-dyn Symbol)               a name the type does not settle: resolved when it runs
;;;   (step-children) (step-descendants)
;;;
;;; A Loc is (ir-loc Source Line Column Position Span): Source a string, symbol or #f; Line and
;;; Column 1-based; Position 1-based; Span a natural.
;;;
;;; A Program is one of (3.3):
;;;   (expr-program Params Type Expr) evaluate one expression; Params are the names bound around it
;;;   (row-program Type Wheres Rows)  (check-program Type Checks)  (map-program Groups)
;;;   (library-program Defs Functions Params)  (membership-program Table)
;;; Only expr-program is built in phases 0 and 1; the other forms are declared so their place is
;;; kept.
;;;
;;; An IR unit (what ir/serialize writes) is (ir-unit Version Release Program).

(require racket/contract)

(provide (struct-out ty-fhir) (struct-out ty-system) (struct-out ty-coll) (struct-out ty-opt)
         (struct-out ty-list) (struct-out ty-interval) (struct-out ty-tuple) (struct-out ty-choice)
         (struct-out lit-decimal) (struct-out lit-long) (struct-out lit-quantity)
         (struct-out lit-date) (struct-out lit-datetime) (struct-out lit-time)
         (struct-out ir-lit) (struct-out ir-var) (struct-out ir-ext) (struct-out ir-let)
         (struct-out ir-nav) (struct-out ir-call) (struct-out ir-lazy-call) (struct-out ir-if)
         (struct-out ir-each) (struct-out ir-sort) (struct-out ir-aggregate) (struct-out ir-query)
         (struct-out ir-retrieve) (struct-out ir-new) (struct-out ir-src)
         (struct-out step-field) (struct-out step-choice) (struct-out step-dyn)
         (struct-out step-children) (struct-out step-descendants)
         (struct-out ir-loc)
         (struct-out expr-program) (struct-out row-program) (struct-out check-program)
         (struct-out map-program) (struct-out library-program) (struct-out membership-program)
         (struct-out ir-unit)
         each-kinds system-type-names ir-version
         (contract-out
          [type?    (-> any/c boolean?)]
          [literal? (-> any/c boolean?)]
          [expr?    (-> any/c boolean?)]
          [step?    (-> any/c boolean?)]
          [program? (-> any/c boolean?)]
          [loc-well-formed? (-> any/c boolean?)]))

;; ir-version : Natural   the version of this data definition; a serialised unit carries it
(define ir-version 1)

;; ---- types ------------------------------------------------------------------------------------
(struct ty-fhir     (release name)  #:prefab)
(struct ty-system   (name)          #:prefab)
(struct ty-coll     (of)            #:prefab)
(struct ty-opt      (of)            #:prefab)
(struct ty-list     (of)            #:prefab)
(struct ty-interval (of)            #:prefab)
(struct ty-tuple    (elements)      #:prefab)
(struct ty-choice   (types)         #:prefab)

(define system-type-names
  '(Boolean Integer Long Decimal String Date DateTime Time Quantity Code Concept Ratio))

;; type? : Any -> Boolean   a Type, structurally
(define (type? t)
  (cond [(eq? t 'Any) #t]
        [(symbol? t) #t]
        [(ty-fhir? t) (and (or (not (ty-fhir-release t)) (symbol? (ty-fhir-release t))) (symbol? (ty-fhir-name t)))]
        [(ty-system? t) (and (memq (ty-system-name t) system-type-names) #t)]
        [(ty-coll? t) (type? (ty-coll-of t))]
        [(ty-opt? t) (type? (ty-opt-of t))]
        [(ty-list? t) (type? (ty-list-of t))]
        [(ty-interval? t) (type? (ty-interval-of t))]
        [(ty-tuple? t) (and (list? (ty-tuple-elements t))
                            (for/and ([e (in-list (ty-tuple-elements t))])
                              (and (pair? e) (symbol? (car e)) (type? (cdr e)))))]
        [(ty-choice? t) (and (list? (ty-choice-types t)) (andmap type? (ty-choice-types t)))]
        [else #f]))

;; ---- literals ---------------------------------------------------------------------------------
(struct lit-decimal  (lexeme)       #:prefab)
(struct lit-long     (digits)       #:prefab)
(struct lit-quantity (number unit)  #:prefab)
(struct lit-date     (text)         #:prefab)
(struct lit-datetime (text)         #:prefab)
(struct lit-time     (text)         #:prefab)

;; literal? : Any -> Boolean
(define (literal? v)
  (cond [(or (exact-integer? v) (string? v) (boolean? v) (symbol? v)) #t]
        [(lit-decimal? v) (string? (lit-decimal-lexeme v))]
        [(lit-long? v) (string? (lit-long-digits v))]
        [(lit-quantity? v) (and (or (exact-integer? (lit-quantity-number v)) (lit-decimal? (lit-quantity-number v)))
                                (string? (lit-quantity-unit v)))]
        [(lit-date? v) (string? (lit-date-text v))]
        [(lit-datetime? v) (string? (lit-datetime-text v))]
        [(lit-time? v) (string? (lit-time-text v))]
        [else #f]))

;; ---- expressions ------------------------------------------------------------------------------
(struct ir-lit       (value type)                         #:prefab)
(struct ir-var       (name)                               #:prefab)
(struct ir-ext       (name)                               #:prefab)
(struct ir-let       (bindings body)                      #:prefab)
(struct ir-nav       (source step)                        #:prefab)
(struct ir-call      (op operands)                        #:prefab)
(struct ir-lazy-call (op operands)                        #:prefab)
(struct ir-if        (test then else)                     #:prefab)
(struct ir-each      (kind source name body)              #:prefab)
(struct ir-sort      (source keys)                        #:prefab)
(struct ir-aggregate (source accumulator body init)       #:prefab)
(struct ir-query     (sources lets where return sort)     #:prefab)
(struct ir-retrieve  (data-type code-path codes profile)  #:prefab)
(struct ir-new       (type fields)                        #:prefab)
(struct ir-src       (loc expr)                           #:prefab)

;; each-kinds : the loops an ir-each may be
(define each-kinds '(map filter all exists repeat repeat-all))

;; expr? : Any -> Boolean   an Expr at its top (its parts are checked by ir/check)
(define (expr? x)
  (or (ir-lit? x) (ir-var? x) (ir-ext? x) (ir-let? x) (ir-nav? x) (ir-call? x) (ir-lazy-call? x)
      (ir-if? x) (ir-each? x) (ir-sort? x) (ir-aggregate? x) (ir-query? x) (ir-retrieve? x)
      (ir-new? x) (ir-src? x)))

;; ---- steps ------------------------------------------------------------------------------------
(struct step-field       (key many?)        #:prefab)
(struct step-choice      (name type keys)   #:prefab)
(struct step-dyn         (name)             #:prefab)
(struct step-children    ()                 #:prefab)
(struct step-descendants ()                 #:prefab)

;; step? : Any -> Boolean
(define (step? s)
  (cond [(step-field? s) (and (symbol? (step-field-key s)) (boolean? (step-field-many? s)))]
        [(step-choice? s) (and (symbol? (step-choice-name s)) (symbol? (step-choice-type s))
                               (list? (step-choice-keys s)) (andmap symbol? (step-choice-keys s)))]
        [(step-dyn? s) (symbol? (step-dyn-name s))]
        [else (or (step-children? s) (step-descendants? s))]))

;; ---- source positions -------------------------------------------------------------------------
(struct ir-loc (source line column position span) #:prefab)

;; loc-well-formed? : Any -> Boolean   a Loc whose fields are what its definition says
(define (loc-well-formed? l)
  (and (ir-loc? l)
       (let ([s (ir-loc-source l)]) (or (not s) (string? s) (symbol? s)))
       (exact-positive-integer? (ir-loc-line l))
       (exact-positive-integer? (ir-loc-column l))
       (exact-positive-integer? (ir-loc-position l))
       (exact-nonnegative-integer? (ir-loc-span l))))

;; ---- programs ---------------------------------------------------------------------------------
(struct expr-program       (params type expr)           #:prefab)
(struct row-program        (type wheres rows)           #:prefab)
(struct check-program      (type checks)                #:prefab)
(struct map-program        (groups)                     #:prefab)
(struct library-program    (defs functions params)      #:prefab)
(struct membership-program (table)                      #:prefab)

;; program? : Any -> Boolean
(define (program? p)
  (or (expr-program? p) (row-program? p) (check-program? p) (map-program? p)
      (library-program? p) (membership-program? p)))

;; ---- units ------------------------------------------------------------------------------------
(struct ir-unit (version release program) #:prefab)

(module+ test
  (require rackunit)
  ;; types
  (check-true (type? 'Any))
  (check-true (type? (ty-coll (ty-fhir 'R4 'Observation))))
  (check-true (type? (ty-tuple (list (cons 'a (ty-system 'Integer))))))
  (check-false (type? (ty-system 'Float)))
  (check-false (type? (ty-coll 3)))
  ;; literals keep their lexemes
  (check-true (literal? (lit-decimal "1.50")))
  (check-true (literal? (lit-quantity (lit-decimal "5.0") "mg")))
  (check-true (literal? 'Quantity))
  (check-false (literal? (lit-quantity 1.5 "mg")))
  (check-false (literal? 1.5))
  ;; expressions and steps
  (check-true (expr? (ir-nav (ir-var '$focus) (step-dyn 'name))))
  (check-false (expr? '(nav x)))
  (check-true (step? (step-choice 'value 'Observation '(valueQuantity valueString))))
  (check-false (step? (step-field "name" #t)))
  ;; positions
  (check-true (loc-well-formed? (ir-loc "a.fhirpath" 1 1 1 4)))
  (check-false (loc-well-formed? (ir-loc "a.fhirpath" 0 1 1 4)))
  ;; a program is literal data: prefab, read back as itself
  (define p (expr-program '($this) 'Any (ir-call 'fp.op.+ (list (ir-lit 1 (ty-system 'Integer)) (ir-lit 2 'Any)))))
  (check-true (program? p))
  (check-equal? (read (open-input-string (format "~s" p))) p))
