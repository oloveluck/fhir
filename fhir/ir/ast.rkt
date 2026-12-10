#lang racket/base

;;; ir/ast.rkt — the Core IR's data definition: the form of a FHIR program to be RUN.
;;;
;;; docs/core-ir.md is the plan; this module is sections 3.1 to 3.3 as prefab structs, so an IR
;;; program is literal data (kept in a compiled module, written with racket/fasl: ir/serialize).
;;; The IR is defined as LEVELS, each a grammar and a verifier (ir/check). This is the level
;;; `core`: the forms below, high level (comprehensions, sorts and folds, no ANF), first order (no
;;; lambdas: the catalogue is the function space). A pass is a function from one level to another
;;; (or to itself), and its output is verified (ir/check `verify`). `core` programs may carry
;;; lexical addresses (ir/address); a later level `low`, for native back ends, is reserved.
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
;;; An Expr is one of (3.2); every form's LAST field is its Loc (where it is in the DSL source):
;;;   (ir-lit Literal Type Loc)
;;;   (ir-var Symbol Slot Loc)        a bound name ($this, $index, $total, a query alias, a let);
;;;                                   Slot is #f, or (Depth . Index) once ir/address has run
;;;   (ir-ext Symbol Loc)             an external (%resource, a view constant, a CQL parameter)
;;;   (ir-let ((Symbol Expr) …) Expr Loc)   bindings in a scope of their own, each seeing those
;;;                                   before it; no bindings is just the scope
;;;   (ir-nav Expr Step Loc)          one navigation step
;;;   (ir-call OpId (Expr …) Loc)     an operation of the catalogue, its operands evaluated in order
;;;   (ir-lazy-call OpId (Expr …) Loc) an operation that decides which operands to evaluate, and how
;;;   (ir-if Expr Expr Expr Loc)      its test is a Truth (THE TRUTH RULE, below)
;;;   (ir-each Kind Expr Symbol Expr Loc)   a loop over the source's items in order, the Symbol bound
;;;                                   to each item (and the item the body's focus); Kind is one of
;;;                                   each-kinds, each an ordered fold (each-kind-folds). Two kinds
;;;                                   stop at their absorbing element, and a lowering never writes
;;;                                   them: `any` (exists, ending at the first item whose test is
;;;                                   true) and `find` (the first item whose test is true, or none).
;;;                                   A pass writes them only where the error rule lets a loop end
;;;                                   early: the body is pure and cannot raise (ir/effects)
;;;   (ir-sort Expr ((Expr . Dir) …) Loc)   Dir 'asc | 'desc; no keys is the items' natural order;
;;;                                   each key is evaluated with an item as its focus (it binds no name)
;;;   (ir-aggregate Expr Symbol Expr (or/c #f Expr) Loc)  source, accumulator, body, initial value
;;;   (ir-query Sources Lets Where Return Sort Loc)       CQL (not built yet)
;;;   (ir-retrieve DataType CodePath Codes Profile Loc)   CQL (not built yet)
;;;   (ir-new Type ((Symbol . Expr) …) Loc)   building a value; each field in a scope of its own.
;;;                                   It reads its INPUT too (FHIRPath's selector: of an empty input
;;;                                   nothing, of several an error), so no pass may take it as closed
;;; An OpId is a Symbol naming a catalogue entry (ir/catalogue): fp.where, cql.Add, rt.member-of.
;;;
;;; THE TRUTH RULE. A Truth is what a language's truth operation answers (the Dialect a language
;;; gives ir/check names it: FHIRPath's is fp.is-true, "is the collection [true]?"). The test of an
;;; ir-if, and the body of an ir-each of a test kind (test-kinds: filter all exists), is a call of
;;; that operation, and it is called nowhere else; so a Truth is never where a value is expected,
;;; and a back end reads its host's true or false only from a Truth (never from a value).
;;;
;;; THE ERROR RULE. The reference order of evaluation is the tree walker's (operands left to right,
;;; a loop's items in order, a lazy operation's operands as it asks for them). A pass or a back end
;;; may skip or reorder evaluation only of a subexpression that is pure and cannot raise (by the
;;; catalogue's effects); everything else raises when, and with the message, the reference does.
;;; The harness compares error messages, not only values.
;;;
;;; A Step is one of:
;;;   (step-field Key Many? Type)     an element of the FHIR type named (a Symbol), by its name; Many?
;;;                                   says whether it repeats. The type is the one the step was
;;;                                   resolved against, so a verifier can hold the step to it
;;;   (step-choice Name Type (Key …)) a choice element of a type, read through its member keys; a
;;;                                   node of another type is navigated by Name, as (step-dyn Name)
;;;   (step-dyn Symbol)               a name the type does not settle: resolved when it runs
;;;   (step-children) (step-descendants)
;;;
;;; A Loc is one of: #f (no position known); (ir-loc Source Line Column Position Span) — Source a
;;; string, symbol or #f, Line, Column and Position 1-based, Span a natural; (ir-fused (Loc …)) —
;;; the positions of the nodes a pass merged into one. A Loc is a FIELD, not a wrapper form, so no
;;; match has to see through it and it is serialised with its node.
;;;
;;; A Program is one of (3.3):
;;;   (expr-program Params Type Expr) evaluate one expression; Params are the names bound around it
;;;   (row-program Type Wheres Rows)  (check-program Type Checks)  (map-program Groups)
;;;   (library-program Defs Functions Params)  (membership-program Table)
;;; Only expr-program is built in phases 0 and 1; the other forms are declared so their place is
;;; kept.
;;;
;;; An IR unit (what ir/serialize writes) is (ir-unit Version Release Program).

(require racket/contract racket/list)

(provide (struct-out ty-fhir) (struct-out ty-system) (struct-out ty-coll) (struct-out ty-opt)
         (struct-out ty-list) (struct-out ty-interval) (struct-out ty-tuple) (struct-out ty-choice)
         (struct-out lit-decimal) (struct-out lit-long) (struct-out lit-quantity)
         (struct-out lit-date) (struct-out lit-datetime) (struct-out lit-time)
         (struct-out ir-lit) (struct-out ir-var) (struct-out ir-ext) (struct-out ir-let)
         (struct-out ir-nav) (struct-out ir-call) (struct-out ir-lazy-call) (struct-out ir-if)
         (struct-out ir-each) (struct-out ir-sort) (struct-out ir-aggregate) (struct-out ir-query)
         (struct-out ir-retrieve) (struct-out ir-new)
         (struct-out step-field) (struct-out step-choice) (struct-out step-dyn)
         (struct-out step-children) (struct-out step-descendants)
         (struct-out ir-loc) (struct-out ir-fused)
         (struct-out expr-program) (struct-out row-program) (struct-out check-program)
         (struct-out map-program) (struct-out library-program) (struct-out membership-program)
         (struct-out ir-unit)
         each-kinds test-kinds each-kind-folds system-type-names ir-version ir-levels
         (contract-out
          [type?    (-> any/c boolean?)]
          [literal? (-> any/c boolean?)]
          [expr?    (-> any/c boolean?)]
          [step?    (-> any/c boolean?)]
          [program? (-> any/c boolean?)]
          [loc-well-formed? (-> any/c boolean?)]
          [fuse-locs (-> list? any/c)]
          [expr-loc (-> expr? any/c)]))

;; ir-levels : the levels of the IR there are: core (this module); low is reserved
(define ir-levels '(core))

;; ir-version : Natural   the version of this data definition; a serialised unit carries it
(define ir-version 3)   ; 2: step-field names the type it was resolved against; 3: each kinds any, find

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
(struct ir-lit       (value type loc)                     #:prefab)
(struct ir-var       (name slot loc)                      #:prefab)
(struct ir-ext       (name loc)                           #:prefab)
(struct ir-let       (bindings body loc)                  #:prefab)
(struct ir-nav       (source step loc)                    #:prefab)
(struct ir-call      (op operands loc)                    #:prefab)
(struct ir-lazy-call (op operands loc)                    #:prefab)
(struct ir-if        (test then else loc)                 #:prefab)
(struct ir-each      (kind source name body loc)          #:prefab)
(struct ir-sort      (source keys loc)                    #:prefab)
(struct ir-aggregate (source accumulator body init loc)   #:prefab)
(struct ir-query     (sources lets where return sort loc) #:prefab)
(struct ir-retrieve  (data-type code-path codes profile loc) #:prefab)
(struct ir-new       (type fields loc)                    #:prefab)

;; each-kinds : the loops an ir-each may be
(define each-kinds '(map filter all exists repeat repeat-all any find))
;; test-kinds : the loops whose body is a TEST: its value is a Truth (what the language's truth
;; operation answers, ir/check's Dialect), not a collection
(define test-kinds '(filter all exists any find))

;; each-kind-folds : (listof (list Kind Fold)) — the reference meaning of each Kind as an ORDERED
;; fold over the source's items (a FHIRPath collection is a list, not a bag). A Fold is
;;   (list 'list)                         the items' results appended in order (map), or the items
;;                                        whose test is true kept in order (filter)
;;   (list 'monoid Combine Unit Absorbing) a Boolean monoid: exists is or with unit false, absorbing
;;                                        true; all is and with unit true, absorbing false
;;   (list 'fixpoint Distinct?)           repeat / repeat-all: the body applied to the new items until
;;                                        none are found (repeat keeps each item once)
;; An absorbing element may end a loop early only where the error rule allows it: when the body is
;; pure and cannot raise (phase 2 decides that; phase 1 back ends never stop early unless the
;; reference does — FHIRPath's exists(c) tests every item, all(c) stops at the first that fails).
;; The kinds that DO stop are their own: `any` is exists ending at its absorbing element, `find` the
;; first-of monoid (the first item whose test is true) ending at the first such item; ir/effects
;; says when a pass may write them.
;;   (list 'first)                        find: the first item whose test is true, or none
(define each-kind-folds
  '((map (list)) (filter (list))
    (exists (monoid or false true)) (all (monoid and true false))
    (repeat (fixpoint #t)) (repeat-all (fixpoint #f))
    (any (monoid or false true)) (find (first))))

;; expr? : Any -> Boolean   an Expr at its top (its parts are checked by ir/check)
(define (expr? x)
  (or (ir-lit? x) (ir-var? x) (ir-ext? x) (ir-let? x) (ir-nav? x) (ir-call? x) (ir-lazy-call? x)
      (ir-if? x) (ir-each? x) (ir-sort? x) (ir-aggregate? x) (ir-query? x) (ir-retrieve? x)
      (ir-new? x)))

;; expr-loc : Expr -> Loc   every form's last field
(define (expr-loc x)
  (define v (struct->vector x))
  (vector-ref v (sub1 (vector-length v))))

;; ---- steps ------------------------------------------------------------------------------------
(struct step-field       (key many? type)   #:prefab)
(struct step-choice      (name type keys)   #:prefab)
(struct step-dyn         (name)             #:prefab)
(struct step-children    ()                 #:prefab)
(struct step-descendants ()                 #:prefab)

;; step? : Any -> Boolean
(define (step? s)
  (cond [(step-field? s) (and (symbol? (step-field-key s)) (boolean? (step-field-many? s)) (symbol? (step-field-type s)))]
        [(step-choice? s) (and (symbol? (step-choice-name s)) (symbol? (step-choice-type s))
                               (list? (step-choice-keys s)) (andmap symbol? (step-choice-keys s)))]
        [(step-dyn? s) (symbol? (step-dyn-name s))]
        [else (or (step-children? s) (step-descendants? s))]))

;; ---- source positions -------------------------------------------------------------------------
(struct ir-loc (source line column position span) #:prefab)

(struct ir-fused (locs) #:prefab)

;; loc-well-formed? : Any -> Boolean   a Loc whose fields are what its definition says
(define (loc-well-formed? l)
  (cond [(not l) #t]
        [(ir-loc? l)
         (and (let ([s (ir-loc-source l)]) (or (not s) (string? s) (symbol? s)))
              (exact-positive-integer? (ir-loc-line l))
              (exact-positive-integer? (ir-loc-column l))
              (exact-positive-integer? (ir-loc-position l))
              (exact-nonnegative-integer? (ir-loc-span l)))]
        [(ir-fused? l) (and (list? (ir-fused-locs l)) (andmap ir-loc? (ir-fused-locs l))
                            (andmap loc-well-formed? (ir-fused-locs l)))]
        [else #f]))

;; fuse-locs : (listof Loc) -> Loc   the position of a node a pass made from these: #f when none is
;; known, the one when there is one, else every position (fused ones flattened)
(define (fuse-locs locs)
  (define known (remove-duplicates
                 (apply append (for/list ([l (in-list locs)])
                                 (cond [(ir-loc? l) (list l)] [(ir-fused? l) (ir-fused-locs l)] [else '()])))))
  (cond [(null? known) #f] [(null? (cdr known)) (car known)] [else (ir-fused known)]))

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
  (check-true (expr? (ir-nav (ir-var '$focus #f #f) (step-dyn 'name) #f)))
  (check-equal? (expr-loc (ir-lit 1 'Any (ir-loc "f" 1 2 2 1))) (ir-loc "f" 1 2 2 1))
  (check-false (expr? '(nav x)))
  (check-true (step? (step-choice 'value 'Observation '(valueQuantity valueString))))
  (check-false (step? (step-field "name" #t 'Patient)))
  (check-true (step? (step-field 'name #t 'Patient)))
  (check-false (step? (step-field 'name #t #f)) "a resolved step names its type")
  ;; positions
  (check-true (loc-well-formed? (ir-loc "a.fhirpath" 1 1 1 4)))
  (check-false (loc-well-formed? (ir-loc "a.fhirpath" 0 1 1 4)))
  (check-true (loc-well-formed? #f))
  (define l1 (ir-loc "a" 1 1 1 1)) (define l2 (ir-loc "a" 1 5 5 1))
  (check-equal? (fuse-locs (list #f l1)) l1)
  (check-equal? (fuse-locs (list l1 (ir-fused (list l1 l2)) #f)) (ir-fused (list l1 l2)))
  (check-false (fuse-locs '()))
  (check-true (loc-well-formed? (ir-fused (list l1 l2))))
  ;; a program is literal data: prefab, read back as itself
  (define p (expr-program '($this) 'Any (ir-call 'fp.op.+ (list (ir-lit 1 (ty-system 'Integer) #f) (ir-lit 2 'Any (ir-loc "x" 1 5 5 1))) #f)))
  (check-true (program? p))
  (check-equal? (read (open-input-string (format "~s" p))) p))
