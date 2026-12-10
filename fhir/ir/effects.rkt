#lang racket/base

;;; ir/effects.rkt — effect inference per expression (docs/core-ir.md phase 2; the research survey's
;;; section 5: Lucassen & Gifford, "Polymorphic effect systems", POPL 1988; Koka's effect rows).
;;;
;;; The catalogue states effects per OPERATION (ir/catalogue: pure clock data terminology trace binds
;;; may-raise, and the traits that say why an operation may raise). A pass needs them per EXPRESSION:
;;; may this subexpression be skipped, computed once, computed ahead, stopped early? This module
;;; answers that as data on the side, by node identity, and changes no program.
;;;
;;; An Fx is (fx kinds raises? card):
;;;   kinds   : (listof Effect)   the effects beyond purity: clock data terminology trace binds (in
;;;                               that order, no duplicates) — the union over the subexpressions
;;;   raises? : Boolean           may evaluating it raise (the union, `may-raise` refined below)
;;;   card    : Card              how many items its value holds: 'none (none), 'one (exactly one),
;;;                               'opt (at most one), 'many (any number). A Truth (a call of the
;;;                               language's truth operation) is 'one.
;;; An expression is PURE when it has no kinds and cannot raise: a pass may skip it, compute it
;;; ahead, or evaluate it fewer or more times (the error rule: ir/ast).
;;;
;;; REFINING may-raise. An operation that may raise says why (its traits' causes). A cause is
;;; SETTLED when the operands show it cannot occur, and an operation all of whose causes are settled
;;; raises nothing (its operands may, and say so themselves). Which causes a language can settle,
;;; and how, is the language's: the Facts below. The one every FHIRPath-like language has —
;;; "an operand of several items where one is expected" — is settled when every operand at a
;;; position whose cardinality is 'one or 'opt (every operand, when the entry states none) holds at
;;; most one item; fhirpath's tests/traits-test.rkt holds the implementations to exactly that.
;;;
;;; A Ctx is (ctx where vars): where the expression stands —
;;;   'root     the program's own scope: its params are what the caller gave
;;;   'item     a loop's body or a sort key: the focus is one item
;;;   'unknown  an operand a lazy operation evaluates with a focus of its own choosing
;;; and vars, the cards of the names ir-lets bound around it ((Symbol . Card) …).
;;;
;;; Facts — what a language says the IR alone cannot — is (facts truth var-card literal-fx
;;; step-raises? settled? lazy-ctx):
;;;   truth          : OpId                          the truth operation (its value is a Truth: 'one)
;;;   var-card       : Symbol Where -> Card          a parameter's card where it stands
;;;   literal-fx     : Literal -> Fx                 evaluating this literal: does it raise
;;;                                                  (@2019-02-29), how many items is it
;;;   step-raises?   : Step -> Boolean               may this navigation step raise?
;;;   settled?       : String OpEntry (listof Expr) (listof Fx) -> Boolean   is this cause settled?
;;;   lazy-ctx       : OpId Natural Where -> Where   where a lazy operation evaluates operand i
;;; A loop of a fixpoint kind (repeat, repeat-all) may raise whatever its body does (a runaway), and
;;; a sort compares its items (which may not compare), so both are said to raise.

(require racket/contract racket/match racket/list
         "ast.rkt" "catalogue.rkt")

(provide (struct-out fx) (struct-out ctx) (struct-out facts)
         effect-kinds
         (contract-out #:unprotected-submodule unchecked
          [make-effects   (-> facts? (-> any/c ctx? fx?))]
          [program-effects (-> facts? program? (-> any/c (or/c #f fx?)))]
          [pure-fx?       (-> fx? boolean?)]
          [at-most-one?   (-> symbol? boolean?)]
          [card-join      (-> symbol? symbol? symbol?)]
          [root-ctx       ctx?]
          [item-ctx       (-> ctx? ctx?)]))

(struct fx (kinds raises? card) #:prefab)
(struct ctx (where vars) #:prefab)
(struct facts (truth var-card literal-fx step-raises? settled? lazy-ctx))

;; effect-kinds : the effects an Fx lists, in this order
(define effect-kinds '(clock data terminology trace binds))

;; root-ctx : Ctx   the program's own scope
(define root-ctx (ctx 'root '()))
;; item-ctx : Ctx -> Ctx   a loop body's (the names bound around the loop still bound)
(define (item-ctx c) (ctx 'item (ctx-vars c)))

;; pure-fx? : Fx -> Boolean   no effect, and it cannot raise
(define (pure-fx? f) (and (null? (fx-kinds f)) (not (fx-raises? f))))

;; at-most-one? : Card -> Boolean
(define (at-most-one? c) (and (memq c '(none one opt)) #t))

;; card-join : Card Card -> Card   the least card both are within
(define (card-join a b)
  (cond [(eq? a b) a]
        [(or (eq? a 'many) (eq? b 'many)) 'many]
        [else 'opt]))                     ; two of none, one, opt that differ: at most one

;; kinds-union : (listof (listof Effect)) -> (listof Effect)
(define (kinds-union kss)
  (for/list ([k (in-list effect-kinds)] #:when (for/or ([ks (in-list kss)]) (memq k ks))) k))

;; op-kinds : OpEntry -> (listof Effect)   an entry's effects beyond pure and may-raise
(define (op-kinds e) (kinds-union (list (op-entry-effects e))))

;; join-fx : (listof Fx) Card Boolean -> Fx   the parts' effects and raising, with this card; `raises?`
;; says whether the form itself may raise
(define (join-fx parts card raises?)
  (fx (kinds-union (map fx-kinds parts)) (or raises? (ormap fx-raises? parts)) card))

;; make-effects : Facts -> (Expr Ctx -> Fx)   the inference, remembered per node and Ctx (a node a
;; pass made is inferred when it is first asked about)
(define (make-effects f)
  (define memo (make-weak-hasheq))
  (define (of x c)
    (define known (hash-ref memo x '()))
    (cond [(assoc c known) => cdr]
          [else (define r (infer x c)) (hash-set! memo x (cons (cons c r) known)) r]))
  (define (infer x c)
    (match x
      [(ir-lit v _ _) ((facts-literal-fx f) v)]
      [(ir-var name _ _)
       (fx '() #f (cond [(assq name (ctx-vars c)) => cdr]
                        [else ((facts-var-card f) name (ctx-where c))]))]
      [(ir-ext _ _) (fx '() #t 'many)]
      [(ir-let bindings body _)
       (define-values (parts c*)
         (for/fold ([parts '()] [c* c]) ([b (in-list bindings)])
           (define bf (of (cadr b) c*))
           (values (cons bf parts) (ctx (ctx-where c*) (cons (cons (car b) (fx-card bf)) (ctx-vars c*))))))
       (define bodyf (of body c*))
       (join-fx (cons bodyf parts) (fx-card bodyf) #f)]
      [(ir-nav source step _)
       (define sf (of source c))
       (join-fx (list sf) (step-card step (fx-card sf)) ((facts-step-raises? f) step))]
      [(ir-call op operands _) (call-fx op operands (for/list ([o (in-list operands)]) (of o c)))]
      [(ir-lazy-call op operands _)
       (call-fx op operands (for/list ([o (in-list operands)] [i (in-naturals)])
                              (of o (ctx ((facts-lazy-ctx f) op i (ctx-where c)) (ctx-vars c)))))]
      [(ir-if test then else _)
       (define tf (of test c)) (define a (of then c)) (define b (of else c))
       (join-fx (list tf a b) (card-join (fx-card a) (fx-card b)) #f)]
      [(ir-each kind source _ body _)
       (define sf (of source c))
       (define bf (of body (item-ctx c)))
       (join-fx (list sf bf) (each-card kind (fx-card sf) (fx-card bf)) (and (memq kind '(repeat repeat-all)) #t))]
      [(ir-sort source keys _)
       (define sf (of source c))
       (join-fx (cons sf (for/list ([k (in-list keys)]) (of (car k) (item-ctx c)))) (fx-card sf) #t)]
      [(ir-aggregate source acc body init _)
       (define sf (of source c))
       (define bf (of body (ctx 'item (cons (cons acc 'many) (ctx-vars c)))))
       (define inf (if init (list (of init (ctx 'unknown (ctx-vars c)))) '()))
       (join-fx (list* sf bf inf) 'many #f)]
      [(ir-new _ fields _) (join-fx (for/list ([fl (in-list fields)]) (of (cdr fl) c)) 'opt #t)]
      [_ (fx effect-kinds #t 'many)]))                 ; a form not built yet: anything
  ;; call-fx : OpId (listof Expr) (listof Fx) -> Fx
  (define (call-fx op operands parts)
    (define e (op-entry-named op))
    (cond
      [(not e) (join-fx parts 'many #t)]
      [else
       (define tr (op-entry-traits e))
       (define causes (traits-raises tr))
       (define settled (for/and ([cause (in-list causes)]) ((facts-settled? f) cause e operands parts)))
       (define result-card
         (cond [(eq? op (facts-truth f)) 'one]
               [(propagated-empty? e parts) 'none]
               [else (match (traits-cardinality tr)
                       [(cardinality _ (card (or 'one 'opt) _)) 'opt]
                       [_ 'many])]))
       (fx (kinds-union (cons (op-kinds e) (map fx-kinds parts)))
           (or (ormap fx-raises? parts) (and (memq 'may-raise (op-entry-effects e)) (not settled) #t))
           result-card)]))
  of)

;; propagated-empty? : OpEntry (listof Fx) -> Boolean   an operand at a propagating position holds
;; nothing and every operand is within its cardinality: the answer is empty (ir/catalogue's trait)
(define (propagated-empty? e parts)
  (define tr (op-entry-traits e))
  (and (for/or ([p (in-list parts)] [i (in-naturals)]) (and (eq? (fx-card p) 'none) (propagates-empty? e i)))
       (within-cardinality? e parts)))

;; within-cardinality? : OpEntry (listof Fx) -> Boolean   every operand at a 'one or 'opt position (any
;; position, when the entry states no cardinality) holds at most one item
(define (within-cardinality? e parts)
  (define cards (match (traits-cardinality (op-entry-traits e)) [(cardinality cs _) cs] [_ #f]))
  (for/and ([p (in-list parts)] [i (in-naturals)])
    (define c (and cards (< i (length cards)) (list-ref cards i)))
    (or (and cards c (eq? (card-count c) 'many)) (at-most-one? (fx-card p)))))
(provide within-cardinality?)

;; step-card : Step Card -> Card   a step's items from a source of this card
(define (step-card step source)
  (cond [(eq? source 'none) 'none]
        [(and (step-field? step) (not (step-field-many? step)) (at-most-one? source)) 'opt]
        [else 'many]))

;; each-card : Kind Card Card -> Card
(define (each-card kind source body)
  (case kind
    [(exists all any) 'one]
    [(find) (if (eq? source 'none) 'none 'opt)]
    [(filter) (case source [(none) 'none] [(one opt) 'opt] [else 'many])]
    [(map) (cond [(eq? source 'none) 'none]
                 [(and (at-most-one? source) (at-most-one? body)) 'opt]
                 [else 'many])]
    [else (if (eq? source 'none) 'none 'many)]))

;; program-effects : Facts Program -> (Expr -> Fx | #f)   the inference over a whole program: every
;; node's Fx where it stands (a node met in two places: the join of both), by identity
(define (program-effects f p)
  (define of (make-effects f))
  (define table (make-hasheq))
  (define (note! x c)
    (define r (of x c))
    (hash-update! table x (lambda (old) (if old (fx (kinds-union (list (fx-kinds old) (fx-kinds r)))
                                                    (or (fx-raises? old) (fx-raises? r))
                                                    (card-join (fx-card old) (fx-card r)))
                                            r))
                  #f))
  (define (walk x c)
    (note! x c)
    (match x
      [(ir-let bindings body _)
       (define c* (for/fold ([c* c]) ([b (in-list bindings)])
                    (walk (cadr b) c*)
                    (ctx (ctx-where c*) (cons (cons (car b) (fx-card (of (cadr b) c*))) (ctx-vars c*)))))
       (walk body c*)]
      [(ir-nav s _ _) (walk s c)]
      [(ir-call _ os _) (for ([o (in-list os)]) (walk o c))]
      [(ir-lazy-call op os _) (for ([o (in-list os)] [i (in-naturals)]) (walk o (ctx ((facts-lazy-ctx f) op i (ctx-where c)) (ctx-vars c))))]
      [(ir-if t a b _) (walk t c) (walk a c) (walk b c)]
      [(ir-each _ s _ b _) (walk s c) (walk b (item-ctx c))]
      [(ir-sort s ks _) (walk s c) (for ([k (in-list ks)]) (walk (car k) (item-ctx c)))]
      [(ir-aggregate s acc b i _) (walk s c) (walk b (ctx 'item (cons (cons acc 'many) (ctx-vars c)))) (when i (walk i (ctx 'unknown (ctx-vars c))))]
      [(ir-new _ fs _) (for ([fl (in-list fs)]) (walk (cdr fl) c))]
      [_ (void)]))
  (match p
    [(expr-program _ _ x) (walk x root-ctx)]
    [_ (void)])
  (lambda (x) (hash-ref table x #f)))

(module+ test
  (require rackunit)
  ;; a toy language: `one` a pure op of one operand that raises for several items; `clock` reads the
  ;; clock; `t` the truth op; $focus is one item in a loop body, any number at the root
  (define several "several")
  (register-op-entry! (make-op-entry 'fx-test.one #:min 1 #:max 1 #:effects '(pure may-raise) #:owner 'tests
                                     #:traits (traits (propagation 'empty '(0)) (cardinality (list (card 'one 'raise)) (card 'opt 'none))
                                                      (list several) #f #f)))
  (register-op-entry! (make-op-entry 'fx-test.many #:min 1 #:max 1 #:owner 'tests))
  (register-op-entry! (make-op-entry 'fx-test.clock #:min 0 #:max 0 #:effects '(clock) #:owner 'tests))
  (register-op-entry! (make-op-entry 'fx-test.t #:min 1 #:max 1 #:effects '(pure may-raise) #:owner 'tests
                                     #:traits (traits 'none 'unstated (list several) #f #f)))
  (register-op-entry! (make-op-entry 'fx-test.bind #:min 1 #:max 1 #:effects '(binds) #:owner 'tests))
  (define toy
    (facts 'fx-test.t
           (lambda (name where) (if (and (eq? where 'item) (memq name '($focus $this))) 'one 'many))
           (lambda (v) (cond [(equal? v "bad") (fx '() #t 'many)] [(eq? v 'empty) (fx '() #f 'none)] [else (fx '() #f 'one)]))
           (lambda (s) (and (step-dyn? s) (eq? (step-dyn-name s) 'Patient)))
           (lambda (cause e operands parts) (and (equal? cause several) (within-cardinality? e parts)))
           (lambda (op i where) where)))
  (define of (make-effects toy))
  (define (lit v) (ir-lit v 'Any #f))
  (define (var n) (ir-var n #f #f))
  (define (call op . os) (ir-call op os #f))
  (define (nav s st) (ir-nav s st #f))
  ;; literals: pure; a literal that raises says so; empty holds none
  (check-equal? (of (lit 1) root-ctx) (fx '() #f 'one))
  (check-equal? (of (lit 'empty) root-ctx) (fx '() #f 'none))
  (check-true (fx-raises? (of (lit "bad") root-ctx)))
  ;; the several cause is settled when the operand holds at most one item: in a loop body, not at the root
  (check-true (fx-raises? (of (call 'fx-test.one (var '$focus)) root-ctx)))
  (check-false (fx-raises? (of (call 'fx-test.one (var '$focus)) (item-ctx root-ctx))))
  ;; a single-valued field of one item is at most one; a repeating one is any number
  (check-equal? (fx-card (of (nav (var '$focus) (step-field 'gender #f 'Patient)) (item-ctx root-ctx))) 'opt)
  (check-equal? (fx-card (of (nav (var '$focus) (step-field 'name #t 'Patient)) (item-ctx root-ctx))) 'many)
  (check-false (fx-raises? (of (call 'fx-test.one (nav (var '$this) (step-field 'gender #f 'Patient))) (item-ctx root-ctx))))
  ;; a step the language says may raise
  (check-true (fx-raises? (of (nav (var '$focus) (step-dyn 'Patient)) root-ctx)))
  ;; an empty operand at a propagating position: the answer is empty
  (check-equal? (fx-card (of (call 'fx-test.one (lit 'empty)) root-ctx)) 'none)
  ;; effects are the union; the truth op answers one
  (check-equal? (fx-kinds (of (call 'fx-test.many (call 'fx-test.clock)) root-ctx)) '(clock))
  (check-false (pure-fx? (of (call 'fx-test.clock) root-ctx)))
  (check-equal? (fx-card (of (call 'fx-test.t (var '$focus)) root-ctx)) 'one)
  ;; loops: the body in an item's context; exists and any answer one; repeat may raise
  (define body (call 'fx-test.t (call 'fx-test.one (var '$this))))
  (check-true (pure-fx? (of (ir-each 'filter (var '$focus) '$this body #f) root-ctx)))
  (check-equal? (fx-card (of (ir-each 'any (var '$focus) '$this body #f) root-ctx)) 'one)
  (check-equal? (fx-card (of (ir-each 'find (var '$focus) '$this body #f) root-ctx)) 'opt)
  (check-true (fx-raises? (of (ir-each 'repeat (var '$focus) '$this (var '$this) #f) root-ctx)))
  ;; a let's names carry their binding's card
  (check-false (fx-raises? (of (ir-let (list (list 'x (lit 1))) (call 'fx-test.one (var 'x)) #f) root-ctx)))
  (check-equal? (fx-kinds (of (ir-let '() (call 'fx-test.bind (lit 1)) #f) root-ctx)) '(binds))
  ;; the whole program's table, by node
  (define inner (call 'fx-test.one (var '$this)))
  (define prog (expr-program '($focus $this) 'Any (ir-each 'map (var '$focus) '$this inner #f)))
  (define table (program-effects toy prog))
  (check-equal? (table inner) (fx '() #f 'opt))
  (check-false (table (lit 9)))
  (check-equal? (card-join 'none 'one) 'opt)
  (check-equal? (card-join 'one 'many) 'many))

;; unchecked: the same names without contracts, for the passes of the family's languages (an
;; effects table is asked at every node of every pass: its contract was most of a pass's time)
(module+ unchecked (provide (struct-out fx) (struct-out ctx) (struct-out facts) effect-kinds within-cardinality?))
