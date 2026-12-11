#lang racket/base

;;; ir/check.rkt — the verifier of the IR's `core` level: is a program well formed?
;;; (docs/core-ir.md 3.2, 3.3)
;;;
;;; Errors are VALUES: `verify` answers the problems it finds, none when the program is well
;;; formed, and raises nothing. It checks what the data definition (ir/ast) and the catalogue
;;; (ir/catalogue) say:
;;;   - every form is one the level has, with fields of the right kinds, its Loc well formed;
;;;   - every ir-var names a binding in scope — the program's Params, an ir-let's names (each
;;;     binding sees those before it), an ir-each's item, an ir-aggregate's accumulator — and, when
;;;     it carries a Slot (ir/address), the Slot is that binding's lexical address;
;;;   - every OpId is in the catalogue, called the way its entry says (ir-call or ir-lazy-call)
;;;     with a number of operands its arity allows;
;;;   - every literal is a Literal, every type a Type.
;;; `#:addressed? #t` asks, besides, that every ir-var carries its Slot (what a back end that
;;; indexes frames requires). Three more checks are asked for by what a caller gives:
;;;   #:dialect d     THE TRUTH RULE (ir/ast) for the language d declares: every ir-if test and every
;;;                   body of an ir-each of a test kind is a call of d's truth operation with one
;;;                   operand, and that operation is called nowhere else; and the operands d
;;;                   says are literals are literals of their kind (FHIRPath: a type test's type
;;;                   specifier; the kind and message of the call that raises the language's error
;;;                   — the error rule: the message a program raises is in the program)
;;;   #:backend b     every OpId called has an implementation for the back end b (its own, or the
;;;                   reference back end's: ir/backend `operation-for`), so a back end's
;;;                   `supports?` can answer from here
;;;   #:step-check f  type-directed verification of steps (as MLIR's op verifiers): f : Step ->
;;;                   String | #f says what is wrong with a step that names a type (a step-field
;;;                   key the type lacks, a step-choice whose members are not the type's); the data
;;;                   model is the caller's to give (fhir/ir/schema-check for FHIR's)
;;; A Dialect is (dialect Name Truth Literals): Name a Symbol, Truth an OpId, Literals a list of
;;; (OpId (Index . LitKind) …): the operands of an operation that must be literals, an Index from
;;; the left (0 …) or the right (-1 the last), a LitKind 'symbol | 'string | 'type (a Symbol or #f:
;;; a type specifier, or none).
;;; A Problem is (problem Where Message): Where is the path to the node, from the program down
;;; (field names and indices), Message a string.
;;;
;;; Scopes, as ir/address numbers them: a Frame is a list of names; the program's Params are the
;;; outermost frame; an ir-let is one frame of its names, an ir-each one of its item, an
;;; ir-aggregate one of its accumulator. A Slot is (Depth . Index): Depth frames out from the
;;; innermost, Index into that frame.

(require racket/contract racket/match racket/list
         "ast.rkt" "catalogue.rkt" (only-in "backend.rkt" operation-for))

(provide (struct-out problem) (struct-out dialect)
         (contract-out
          [verify        (->* (any/c) (#:addressed? boolean? #:dialect (or/c #f dialect?) #:backend (or/c #f symbol?)
                                       ;; flat: a wrapped procedure cost 40% of a verification
                                       #:step-check (or/c #f (procedure-arity-includes/c 1)))
                              (listof problem?))]
          [check-program (-> any/c (listof problem?))]
          [check-expr    (->* (any/c) ((listof symbol?)) (listof problem?))]
          [well-formed?  (-> any/c boolean?)]
          [address-of    (-> symbol? (listof (listof symbol?)) (or/c #f pair?))]))

(struct problem (where message) #:prefab)
(struct dialect (name truth literals) #:prefab)

;; A Cx is (cx addressed? dialect backend step-check): what a verification asks, beside the program
(struct cx (addressed? dialect backend step-check))

;; well-formed? : Any -> Boolean
(define (well-formed? p) (null? (verify p)))
;; check-program : Any -> (listof Problem)   `verify`, the name phase 0 gave it
(define (check-program p) (verify p))

;; address-of : Symbol (listof Frame) -> Slot | #f   where a name is bound, innermost frame first
(define (address-of name frames)
  (for/or ([f (in-list frames)] [depth (in-naturals)])
    (define i (index-of f name))
    (and i (cons depth i))))

;; verify : Any [#:addressed? Boolean] [#:dialect Dialect|#f] [#:backend Symbol|#f]
;;          [#:step-check (Step -> String|#f) | #f] -> (listof Problem)
(define (verify p #:addressed? [addressed? #f] #:dialect [d #f] #:backend [b #f] #:step-check [step-check #f])
  (define c (cx addressed? d b step-check))
  (match p
    [(expr-program params type expr)
     (define names? (and (list? params) (andmap symbol? params)))
     (append (if names? '() (list (problem '(params) "the params are a list of names")))
             (if (type? type) '() (list (problem '(type) (format "~s is no Type" type))))
             (check expr (list (if names? params '())) '(expr) c 'value))]
    [(row-program params type wheres rows)
     (define names? (and (list? params) (andmap symbol? params)))
     (define frames (list (if names? params '())))
     (append (if names? '() (list (problem '(params) "the params are a list of names")))
             (if (type? type) '() (list (problem '(type) (format "~s is no Type" type))))
             (if (list? wheres)
                 (append* (for/list ([w (in-list wheres)] [i (in-naturals)]) (check w frames (list i 'wheres) c 'value)))
                 (list (problem '(wheres) "the wheres are a list of Exprs")))
             (check-rows rows frames '(rows) c)
             (let ([names (rows-names rows)])
               (cond [(and names (check-duplicates names))
                      => (lambda (n) (list (problem '(rows) (format "the column ~a is named twice in a row" n))))]
                     [else '()])))]
    [(or (? check-program?) (? map-program?) (? library-program?) (? membership-program?))
     (list (problem '() "only expr-program and row-program are built (phases 0 to 3); this form is declared, not checked"))]
    [_ (list (problem '() (format "~s is no Program" p)))]))

;; check-rows : Any (listof Frame) Where Cx -> (listof Problem)   a Rows (ir/ast), its Exprs checked
;; as values in the program's frame, its columns well formed, a union's branches of one shape and an
;; iteration's null rows of its body's
(define (check-rows r frames at c)
  (define (here msg) (list (problem (reverse at) msg)))
  (define (expr x name) (check x frames (cons name at) c 'value))
  (define (columns cs name)
    (if (list? cs)
        (append*
         (for/list ([col (in-list cs)] [i (in-naturals)])
           (define here* (list* i name at))
           (match col
             [(row-column n x coll?)
              (append (if (symbol? n) '() (list (problem (reverse (cons 'name here*)) (format "~s is no column name" n))))
                      (if (boolean? coll?) '() (list (problem (reverse here*) "a column's collection? is a boolean")))
                      (check x frames (cons 'expr here*) c 'value))]
             [_ (list (problem (reverse here*) (format "~s is no Column" col)))])))
        (here "the columns are a list")))
  (define (parts rs name)
    (if (list? rs)
        (append* (for/list ([x (in-list rs)] [i (in-naturals)]) (check-rows x frames (list* i name at) c)))
        (here (format "the ~a are a list of Rows" name))))
  (match r
    [(rows-columns cs) (columns cs 'columns)]
    [(rows-null cs) (columns cs 'columns)]
    [(rows-for it body)
     (append
      (match it
        [(iter-each x or-null)
         (append (expr x 'iteration)
                 (cond [(not or-null) '()]
                       [(not (rows? or-null)) (here (format "~s is no Rows for an empty path" or-null))]
                       [else (append (check-rows or-null frames (list* 'or-null 'iteration at) c)
                                     (if (equal? (rows-names or-null) (rows-names body)) '()
                                         (here "the rows of an empty path have other columns than the body's")))]))]
        [(iter-repeat xs)
         (if (and (list? xs) (pair? xs))
             (append* (for/list ([x (in-list xs)] [i (in-naturals)]) (check x frames (list* i 'iteration at) c 'value)))
             (here "a repeat follows a non-empty list of paths"))]
        [_ (here (format "~s is no Iteration" it))])
      (check-rows body frames (cons 'rows at) c))]
    [(rows-product rs) (parts rs 'parts)]
    [(rows-union bs)
     (append (if (and (list? bs) (pair? bs)) '() (here "a union has at least one branch"))
             (parts bs 'branches)
             (if (and (list? bs) (pair? bs) (andmap rows? bs)
                      (let ([shapes (map rows-names bs)]) (not (andmap (lambda (s) (equal? s (car shapes))) shapes))))
                 (here "the branches of a union have other columns")
                 '()))]
    [_ (here (format "~s is no Rows" r))]))

;; check-expr : Any [(listof Symbol)] -> (listof Problem)   an Expr with these names bound
(define (check-expr x [bound '()]) (check x (list bound) '() (cx #f #f #f #f) 'value))

;; A Want is 'value | 'truth: what the place an expression stands in takes (THE TRUTH RULE)

;; check : Any (listof Frame) Where Cx Want -> (listof Problem)   the structural recursion
(define (check x frames at c want)
  (define (here msg) (list (problem (reverse at) msg)))
  (define (sub y name [fs frames] [w 'value]) (check y fs (cons name at) c w))
  (define (loc-problems l) (if (loc-well-formed? l) '() (here (format "~s is no Loc" l))))
  (define truth (and (cx-dialect c) (dialect-truth (cx-dialect c))))
  (cond
    ;; a test: a call of the truth operation with one operand, which is a value
    [(and truth (eq? want 'truth))
     (match x
       [(ir-call (== truth) (and os (list _)) l) (append (loc-problems l) (check-call truth os #f frames at c))]
       [(ir-call (== truth) os _) (here (format "~a takes one operand, not ~a" truth (if (list? os) (length os) os)))]
       [_ (here (format "a test is a call of ~a (the truth rule), not ~a" truth (form-name x)))])]
    [(and truth (ir-call? x) (eq? (ir-call-op x) truth))
     (here (format "~a answers a Truth: it is a test (an if's or a ~a loop's), not a value" truth
                   (string-join* (map symbol->string test-kinds))))]
    [else (append (if (expr? x) (loc-problems (expr-loc x)) '()) (check-form x frames at c here sub))]))

;; form-name : Any -> String   what an expression is, for a message
(define (form-name x)
  (match x
    [(ir-call op _ _) (format "a call of ~a" op)]
    [(ir-lazy-call op _ _) (format "a lazy call of ~a" op)]
    [(? expr?) (format "an ~a" (prefab-struct-key x))]
    [_ (format "~s" x)]))
(define (string-join* ss) (apply string-append (add-between ss "/")))

;; check-form : Any (listof Frame) Where Cx (String -> Problems) (… -> Problems) -> (listof Problem)
(define (check-form x frames at c here sub)
  (define addressed? (cx-addressed? c))
  (match x
     [(ir-lit v t _)
      (append (if (literal? v) '() (here (format "~s is no Literal" v)))
              (if (type? t) '() (here (format "~s is no Type" t))))]
     [(ir-var name slot _)
      (define where (and (symbol? name) (address-of name frames)))
      (cond [(not (symbol? name)) (here "a var names a symbol")]
            [(not where) (here (format "~a is not bound here" name))]
            [(and slot (not (equal? slot where)))
             (here (format "~a is at ~s, not ~s" name where slot))]
            [(and addressed? (not slot)) (here (format "~a has no slot (run ir/address)" name))]
            [else '()])]
     [(ir-ext name _) (if (symbol? name) '() (here "an ext names a symbol"))]
     [(ir-let bindings body _)
      (cond
        [(not (and (list? bindings)
                   (andmap (lambda (b) (and (list? b) (= (length b) 2) (symbol? (car b)))) bindings)))
         (here "a let's bindings are ((Symbol Expr) …)")]
        [else
         (define problems
           (append* (for/list ([b (in-list bindings)] [i (in-naturals)])
                      ;; binding i sees the frame's first i names
                      (check (cadr b) (cons (map car (take bindings i)) frames) (list* i 'bindings at) c 'value))))
         (append problems (sub body 'body (cons (map car bindings) frames)))])]
     [(ir-nav source step _)
      (append (sub source 'source)
              (cond [(not (step? step)) (here (format "~s is no Step" step))]
                    [(and (cx-step-check c) ((cx-step-check c) step)) => (lambda (why) (here why))]
                    [else '()]))]
     [(ir-call op operands _) (check-call op operands #f frames at c)]
     [(ir-lazy-call op operands _) (check-call op operands #t frames at c)]
     [(ir-if t th e _) (append (sub t 'test frames 'truth) (sub th 'then) (sub e 'else))]
     [(ir-each kind source name body _)
      (append (if (memq kind each-kinds) '() (here (format "~s is no each kind ~a" kind each-kinds)))
              (sub source 'source)
              (if (symbol? name)
                  (sub body 'body (cons (list name) frames) (if (memq kind test-kinds) 'truth 'value))
                  (here "an each binds a symbol")))]
     [(ir-sort source keys _)
      (append (sub source 'source)
              (if (list? keys)
                  (append*
                   (for/list ([k (in-list keys)] [i (in-naturals)])
                     (if (and (pair? k) (memq (cdr k) '(asc desc)))
                         (check (car k) frames (list* i 'keys at) c 'value)
                         (here (format "a sort key is (Expr . asc|desc), not ~s" k)))))
                  (here "a sort's keys are a list")))]
     [(ir-aggregate source acc body init _)
      (append (sub source 'source)
              (if (symbol? acc) (sub body 'body (cons (list acc) frames)) (here "an aggregate's accumulator is a symbol"))
              (if init (sub init 'init) '()))]
     [(or (? ir-query?) (? ir-retrieve?)) (here "query and retrieve are declared, not built yet")]
     [(ir-new type fields _)
      (append (if (type? type) '() (here (format "~s is no Type" type)))
              (if (and (list? fields) (andmap (lambda (f) (and (pair? f) (symbol? (car f)))) fields))
                  (append* (for/list ([f (in-list fields)] [i (in-naturals)])
                             (check (cdr f) frames (list* i 'fields at) c 'value)))
                  (here "a new's fields are ((Symbol . Expr) …)")))]
     [_ (here (format "~s is no Expr" x))]))

;; check-call : Any Any Boolean (listof Frame) Where Cx -> (listof Problem)
(define (check-call op operands lazy? frames at c)
  (define (here msg) (list (problem (reverse at) msg)))
  (define entry (and (symbol? op) (op-entry-named op)))
  (define d (cx-dialect c))
  (append
   (cond [(not (symbol? op)) (here (format "~s is no OpId" op))]
         [(not entry) (here (format "~a is not in the catalogue" op))]
         [(not (eq? (op-entry-lazy? entry) lazy?))
          (here (format "~a is ~a: call it with ~a" op (if lazy? "eager" "lazy") (if lazy? "ir-call" "ir-lazy-call")))]
         [(not (and (list? operands) (op-arity-ok? entry (length operands))))
          (here (format "~a takes ~a to ~a operands, not ~a" op (op-entry-min entry) (op-entry-max entry)
                        (if (list? operands) (length operands) operands)))]
         [(and (cx-backend c) (not (operation-for (cx-backend c) op)))
          (here (format "~a has no implementation for the back end ~a" op (cx-backend c)))]
         [(and d (list? operands) (assq op (dialect-literals d)))
          => (lambda (spec)
               (append*
                (for/list ([ik (in-list (cdr spec))])
                  (define i (if (negative? (car ik)) (+ (length operands) (car ik)) (car ik)))
                  (define o (and (< -1 i (length operands)) (list-ref operands i)))
                  (if (and o (ir-lit? o) (literal-of? (cdr ik) (ir-lit-value o)))
                      '()
                      (here (format "~a takes a literal ~a as operand ~a" op (cdr ik) (car ik)))))))]
         [else '()])
   (if (list? operands)
       (append* (for/list ([o (in-list operands)] [i (in-naturals)]) (check o frames (list* i 'operands at) c 'value)))
       '())))

;; literal-of? : LitKind Literal -> Boolean
(define (literal-of? kind v)
  (case kind
    [(symbol) (symbol? v)]
    [(string) (string? v)]
    [(type) (or (symbol? v) (eq? v #f))]
    [else #f]))

(module+ test
  (require rackunit)
  (register-op-entry! (make-op-entry 'check-test.add #:min 2 #:max 2 #:owner 'tests))
  (register-op-entry! (make-op-entry 'check-test.or #:min 2 #:max 2 #:lazy? #t #:owner 'tests))
  (define (lit n) (ir-lit n 'Any #f))
  (define (var n [slot #f]) (ir-var n slot #f))
  (define ok (expr-program '($this) 'Any
                           (ir-each 'filter (var '$this) 'x
                                    (ir-lazy-call 'check-test.or
                                                  (list (var 'x)
                                                        (ir-let (list (list 'y (lit 1)) (list 'z (var 'y)))
                                                                (ir-call 'check-test.add (list (var 'z) (lit 2)) #f)
                                                                #f))
                                                  #f)
                                    (ir-loc "f" 1 1 1 3))))
  (check-true (well-formed? ok))
  ;; each mistake is a problem at its place, and nothing raises
  (define (whats p) (map problem-message (verify p)))
  (check-equal? (whats (expr-program '() 'Any (var 'x))) '("x is not bound here"))
  (check-equal? (map problem-where (verify (expr-program '() 'Any (ir-nav (var 'x) (step-dyn 'a) #f)))) '((expr source)))
  (check-equal? (whats (expr-program '() 'Any (ir-call 'check-test.nothing '() #f))) '("check-test.nothing is not in the catalogue"))
  (check-equal? (whats (expr-program '() 'Any (ir-call 'check-test.add (list (lit 1)) #f)))
                '("check-test.add takes 2 to 2 operands, not 1"))
  (check-equal? (whats (expr-program '() 'Any (ir-call 'check-test.or (list (lit 1) (lit 2)) #f)))
                '("check-test.or is lazy: call it with ir-lazy-call"))
  (check-equal? (whats (expr-program '() 'Any (ir-lit 1.5 'Any #f))) '("1.5 is no Literal"))
  (check-equal? (whats (expr-program '() 'Any (ir-lit 1 'Any (ir-loc "f" 0 1 1 1))))
                '("#s(ir-loc \"f\" 0 1 1 1) is no Loc"))
  (check-equal? (whats (expr-program '() 'Any (ir-each 'loop (lit 1) 'x (lit 1) #f)))
                '("loop is no each kind (map filter all exists repeat repeat-all any find)"))
  (check-equal? (whats (expr-program '() 'Any (ir-sort (lit 1) (list (cons (lit 1) 'up)) #f)))
                '("a sort key is (Expr . asc|desc), not (#s(ir-lit 1 Any #f) . up)"))
  ;; a let binding sees only those before it
  (check-equal? (whats (expr-program '() 'Any (ir-let (list (list 'a (var 'b)) (list 'b (lit 1))) (var 'a) #f)))
                '("b is not bound here"))
  ;; slots: what a var carries must be its address; #:addressed? asks for one everywhere
  (define addressed (expr-program '(a b) 'Any (ir-each 'map (var 'a '(0 . 0)) 'x
                                                       (ir-call 'check-test.add (list (var 'x '(0 . 0)) (var 'b '(1 . 1))) #f) #f)))
  (check-equal? (verify addressed #:addressed? #t) '())
  (check-equal? (whats (expr-program '(a b) 'Any (var 'b '(0 . 0)))) '("b is at (0 . 1), not (0 . 0)"))
  (check-equal? (map problem-message (verify (expr-program '(a) 'Any (var 'a)) #:addressed? #t))
                '("a has no slot (run ir/address)"))
  (check-equal? (address-of 'b '((x) (a b))) '(1 . 1))
  (check-false (address-of 'c '((x) (a b))))
  (check-equal? (whats 42) '("42 is no Program"))
  ;; the truth rule, for the dialect a language declares: tests are calls of its truth op, which
  ;; stands nowhere else; its fail op names its error by literals
  (register-op-entry! (make-op-entry 'check-test.truth #:min 1 #:max 1 #:owner 'tests))
  (register-op-entry! (make-op-entry 'check-test.fail #:min 2 #:max +inf.0 #:owner 'tests))
  (define d (dialect 'tests 'check-test.truth '((check-test.fail (-2 . symbol) (-1 . string)) (check-test.add (1 . type)))))
  (define (truth x) (ir-call 'check-test.truth (list x) #f))
  (define (dwhats x) (map problem-message (verify (expr-program '($this) 'Any x) #:dialect d)))
  (check-equal? (dwhats (ir-each 'filter (var '$this) 'x (truth (var 'x)) #f)) '())
  (check-equal? (dwhats (ir-each 'map (var '$this) 'x (var 'x) #f)) '())
  (check-equal? (dwhats (ir-each 'all (var '$this) 'x (var 'x) #f))
                '("a test is a call of check-test.truth (the truth rule), not an ir-var"))
  (check-equal? (dwhats (ir-if (lit 1) (lit 2) (lit 3) #f))
                '("a test is a call of check-test.truth (the truth rule), not an ir-lit"))
  (check-equal? (dwhats (ir-if (truth (lit 1)) (lit 2) (lit 3) #f)) '())
  (check-equal? (dwhats (ir-each 'exists (var '$this) 'x (truth (truth (var 'x))) #f))
                '("check-test.truth answers a Truth: it is a test (an if's or a filter/all/exists/any/find loop's), not a value"))
  (check-equal? (dwhats (ir-each 'map (var '$this) 'x (truth (var 'x)) #f))
                '("check-test.truth answers a Truth: it is a test (an if's or a filter/all/exists/any/find loop's), not a value"))
  (check-equal? (dwhats (ir-if (ir-call 'check-test.truth (list (lit 1) (lit 2)) #f) (lit 2) (lit 3) #f))
                '("check-test.truth takes one operand, not 2"))
  (check-equal? (map problem-where (verify (expr-program '($this) 'Any (ir-each 'filter (var '$this) 'x (lit 1) #f)) #:dialect d))
                '((expr body)))
  (check-equal? (dwhats (ir-call 'check-test.fail (list (lit 'semantic) (lit "no")) #f)) '())
  (check-equal? (dwhats (ir-call 'check-test.fail (list (lit "semantic") (var '$this)) #f))
                '("check-test.fail takes a literal symbol as operand -2" "check-test.fail takes a literal string as operand -1"))
  (check-equal? (dwhats (ir-call 'check-test.add (list (var '$this) (lit 'Quantity)) #f)) '())
  (check-equal? (dwhats (ir-call 'check-test.add (list (var '$this) (lit #f)) #f)) '())
  (check-equal? (dwhats (ir-call 'check-test.add (list (var '$this) (var '$this)) #f)) '("check-test.add takes a literal type as operand 1"))
  ;; without a dialect nothing of the kind is asked
  (check-equal? (whats (expr-program '($this) 'Any (ir-each 'all (var '$this) 'x (var 'x) #f))) '())
  ;; a back end that lacks an operation
  (register-implementation! 'check-test-backend 'check-test.add (lambda (e a b) a))
  (define two (expr-program '() 'Any (ir-call 'check-test.add (list (lit 1) (ir-lazy-call 'check-test.or (list (lit 1) (lit 2)) #f)) #f)))
  (check-equal? (map problem-message (verify two #:backend 'check-test-backend))
                '("check-test.or has no implementation for the back end check-test-backend"))
  ;; a step the data model refuses (the model is the caller's to give)
  (define (steps s) (and (step-field? s) (eq? (step-field-key s) 'nope) "Patient has no element nope"))
  (check-equal? (map problem-message (verify (expr-program '() 'Any (ir-nav (ir-ext 'r #f) (step-field 'nope #f 'Patient) #f))
                                             #:step-check steps))
                '("Patient has no element nope"))
  (check-equal? (verify (expr-program '() 'Any (ir-nav (ir-ext 'r #f) (step-field 'name #t 'Patient) #f)) #:step-check steps) '())
  (check-equal? (length (verify (map-program '()))) 1)
  ;; a row-program (a view's): its Exprs in the program's frame, its Rows of one shape
  (define (col n [x (var '$focus)] [coll? #f]) (row-column n x coll?))
  (define good (row-program '($focus) 'Patient (list (var '$focus))
                            (rows-product (list (rows-columns (list (col 'a)))
                                                (rows-for (iter-each (var '$focus) (rows-null (list (col 'b))))
                                                          (rows-columns (list (col 'b))))
                                                (rows-for (iter-repeat (list (var '$focus))) (rows-columns (list (col 'c))))
                                                (rows-union (list (rows-columns (list (col 'd))) (rows-null (list (col 'd)))))))))
  (check-equal? (verify good) '())
  (define (rwhats rows [wheres '()]) (map problem-message (verify (row-program '($focus) 'Patient wheres rows))))
  (check-equal? (rwhats (rows-columns (list (col 'a (var 'x))))) '("x is not bound here"))
  (check-equal? (map problem-where (verify (row-program '($focus) 'Patient '() (rows-product (list (rows-columns (list (col 'a (var 'x)))))))))
                '((rows parts 0 columns 0 expr)))
  (check-equal? (rwhats (rows-columns '()) (list (var 'y))) '("y is not bound here"))
  (check-equal? (rwhats (rows-columns (list (col "a")))) '("\"a\" is no column name"))
  (check-equal? (rwhats (rows-product (list (rows-columns (list (col 'a))) (rows-columns (list (col 'a))))))
                '("the column a is named twice in a row"))
  (check-equal? (rwhats (rows-union (list (rows-columns (list (col 'a))) (rows-columns (list (col 'b))))))
                '("the branches of a union have other columns"))
  (check-equal? (rwhats (rows-union '())) '("a union has at least one branch"))
  (check-equal? (rwhats (rows-for (iter-each (var '$focus) (rows-null (list (col 'z)))) (rows-columns (list (col 'b)))))
                '("the rows of an empty path have other columns than the body's"))
  (check-equal? (rwhats (rows-for (iter-repeat '()) (rows-columns '()))) '("a repeat follows a non-empty list of paths"))
  (check-equal? (rwhats (rows-for 'each (rows-columns '()))) '("each is no Iteration"))
  (check-equal? (rwhats 'rows) '("rows is no Rows")))
