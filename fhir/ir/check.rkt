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
;;; indexes frames requires).
;;; A Problem is (problem Where Message): Where is the path to the node, from the program down
;;; (field names and indices), Message a string.
;;;
;;; Scopes, as ir/address numbers them: a Frame is a list of names; the program's Params are the
;;; outermost frame; an ir-let is one frame of its names, an ir-each one of its item, an
;;; ir-aggregate one of its accumulator. A Slot is (Depth . Index): Depth frames out from the
;;; innermost, Index into that frame.

(require racket/contract racket/match racket/list
         "ast.rkt" "catalogue.rkt")

(provide (struct-out problem)
         (contract-out
          [verify        (->* (any/c) (#:addressed? boolean?) (listof problem?))]
          [check-program (-> any/c (listof problem?))]
          [check-expr    (->* (any/c) ((listof symbol?)) (listof problem?))]
          [well-formed?  (-> any/c boolean?)]
          [address-of    (-> symbol? (listof (listof symbol?)) (or/c #f pair?))]))

(struct problem (where message) #:prefab)

;; well-formed? : Any -> Boolean
(define (well-formed? p) (null? (verify p)))
;; check-program : Any -> (listof Problem)   `verify`, the name phase 0 gave it
(define (check-program p) (verify p))

;; address-of : Symbol (listof Frame) -> Slot | #f   where a name is bound, innermost frame first
(define (address-of name frames)
  (for/or ([f (in-list frames)] [depth (in-naturals)])
    (define i (index-of f name))
    (and i (cons depth i))))

;; verify : Any [#:addressed? Boolean] -> (listof Problem)
(define (verify p #:addressed? [addressed? #f])
  (match p
    [(expr-program params type expr)
     (define names? (and (list? params) (andmap symbol? params)))
     (append (if names? '() (list (problem '(params) "the params are a list of names")))
             (if (type? type) '() (list (problem '(type) (format "~s is no Type" type))))
             (check expr (list (if names? params '())) '(expr) addressed?))]
    [(or (? row-program?) (? check-program?) (? map-program?) (? library-program?) (? membership-program?))
     (list (problem '() "only expr-program is built (phases 0 and 1); this form is declared, not checked"))]
    [_ (list (problem '() (format "~s is no Program" p)))]))

;; check-expr : Any [(listof Symbol)] -> (listof Problem)   an Expr with these names bound
(define (check-expr x [bound '()]) (check x (list bound) '() #f))

;; check : Any (listof Frame) Where Boolean -> (listof Problem)   the structural recursion
(define (check x frames at addressed?)
  (define (here msg) (list (problem (reverse at) msg)))
  (define (sub y name [fs frames]) (check y fs (cons name at) addressed?))
  (define (loc-problems l) (if (loc-well-formed? l) '() (here (format "~s is no Loc" l))))
  (append
   (if (expr? x) (loc-problems (expr-loc x)) '())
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
                      (check (cadr b) (cons (map car (take bindings i)) frames) (list* i 'bindings at) addressed?))))
         (append problems (sub body 'body (cons (map car bindings) frames)))])]
     [(ir-nav source step _)
      (append (sub source 'source) (if (step? step) '() (here (format "~s is no Step" step))))]
     [(ir-call op operands _) (check-call op operands #f frames at addressed?)]
     [(ir-lazy-call op operands _) (check-call op operands #t frames at addressed?)]
     [(ir-if c t e _) (append (sub c 'test) (sub t 'then) (sub e 'else))]
     [(ir-each kind source name body _)
      (append (if (memq kind each-kinds) '() (here (format "~s is no each kind ~a" kind each-kinds)))
              (sub source 'source)
              (if (symbol? name) (sub body 'body (cons (list name) frames)) (here "an each binds a symbol")))]
     [(ir-sort source keys _)
      (append (sub source 'source)
              (if (list? keys)
                  (append*
                   (for/list ([k (in-list keys)] [i (in-naturals)])
                     (if (and (pair? k) (memq (cdr k) '(asc desc)))
                         (check (car k) frames (list* i 'keys at) addressed?)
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
                             (check (cdr f) frames (list* i 'fields at) addressed?)))
                  (here "a new's fields are ((Symbol . Expr) …)")))]
     [_ (here (format "~s is no Expr" x))])))

;; check-call : Any Any Boolean (listof Frame) Where Boolean -> (listof Problem)
(define (check-call op operands lazy? frames at addressed?)
  (define (here msg) (list (problem (reverse at) msg)))
  (define entry (and (symbol? op) (op-entry-named op)))
  (append
   (cond [(not (symbol? op)) (here (format "~s is no OpId" op))]
         [(not entry) (here (format "~a is not in the catalogue" op))]
         [(not (eq? (op-entry-lazy? entry) lazy?))
          (here (format "~a is ~a: call it with ~a" op (if lazy? "eager" "lazy") (if lazy? "ir-call" "ir-lazy-call")))]
         [(not (and (list? operands) (op-arity-ok? entry (length operands))))
          (here (format "~a takes ~a to ~a operands, not ~a" op (op-entry-min entry) (op-entry-max entry)
                        (if (list? operands) (length operands) operands)))]
         [else '()])
   (if (list? operands)
       (append* (for/list ([o (in-list operands)] [i (in-naturals)]) (check o frames (list* i 'operands at) addressed?)))
       '())))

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
                '("loop is no each kind (map filter all exists repeat repeat-all)"))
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
  (check-equal? (length (verify (row-program 'Any '() '()))) 1))
