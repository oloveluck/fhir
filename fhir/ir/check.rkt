#lang racket/base

;;; ir/check.rkt — is an IR program well formed? (docs/core-ir.md 3.2, 3.3)
;;;
;;; Errors are VALUES: `check-program` answers the problems it finds, none when the program is
;;; well formed, and raises nothing. It checks what the data definition (ir/ast) and the catalogue
;;; (ir/catalogue) say:
;;;   - every form is one the definition has, with fields of the right kinds;
;;;   - every ir-var names a binding in scope: the program's Params, an ir-let's names (each
;;;     binding sees those before it), an ir-each's item, an ir-aggregate's accumulator;
;;;   - every OpId is in the catalogue, called the way its entry says (ir-call or ir-lazy-call)
;;;     with a number of operands its arity allows;
;;;   - every literal is a Literal, every type a Type, every source position well formed.
;;; A Problem is (problem Where Message): Where is the path to the node, from the program down
;;; (a list of field names and indices), Message a string.

(require racket/contract racket/match racket/list
         "ast.rkt" "catalogue.rkt")

(provide (struct-out problem)
         (contract-out
          [check-program (-> any/c (listof problem?))]
          [check-expr    (->* (any/c) ((listof symbol?)) (listof problem?))]
          [well-formed?  (-> any/c boolean?)]))

(struct problem (where message) #:prefab)

;; well-formed? : Any -> Boolean
(define (well-formed? p) (null? (check-program p)))

;; check-program : Any -> (listof Problem)
(define (check-program p)
  (match p
    [(expr-program params type expr)
     (append (if (and (list? params) (andmap symbol? params)) '()
                 (list (problem '(params) "the params are a list of names")))
             (if (type? type) '() (list (problem '(type) (format "~s is no Type" type))))
             (check expr (if (and (list? params) (andmap symbol? params)) params '()) '(expr)))]
    [(or (? row-program?) (? check-program?) (? map-program?) (? library-program?) (? membership-program?))
     (list (problem '() "only expr-program is built (phases 0 and 1); this form is declared, not checked"))]
    [_ (list (problem '() (format "~s is no Program" p)))]))

;; check-expr : Any [(listof Symbol)] -> (listof Problem)   an Expr with these names bound
(define (check-expr x [bound '()]) (check x bound '()))

;; check : Any (listof Symbol) Where -> (listof Problem)   the structural recursion
(define (check x bound at)
  (define (here msg) (list (problem (reverse at) msg)))
  (define (sub y name [names bound]) (check y names (cons name at)))
  (match x
    [(ir-lit v t)
     (append (if (literal? v) '() (here (format "~s is no Literal" v)))
             (if (type? t) '() (here (format "~s is no Type" t))))]
    [(ir-var name)
     (cond [(not (symbol? name)) (here "a var names a symbol")]
           [(memq name bound) '()]
           [else (here (format "~a is not bound here" name))])]
    [(ir-ext name) (if (symbol? name) '() (here "an ext names a symbol"))]
    [(ir-let bindings body)
     (cond
       [(not (and (list? bindings)
                  (andmap (lambda (b) (and (list? b) (= (length b) 2) (symbol? (car b)))) bindings)))
        (here "a let's bindings are ((Symbol Expr) …)")]
       [else
        (define-values (problems names)
          (for/fold ([ps '()] [names bound]) ([b (in-list bindings)] [i (in-naturals)])
            (values (append ps (check (cadr b) names (list* i 'bindings at))) (cons (car b) names))))
        (append problems (sub body 'body names))])]
    [(ir-nav source step)
     (append (sub source 'source) (if (step? step) '() (here (format "~s is no Step" step))))]
    [(ir-call op operands) (check-call op operands #f bound at)]
    [(ir-lazy-call op operands) (check-call op operands #t bound at)]
    [(ir-if c t e) (append (sub c 'test) (sub t 'then) (sub e 'else))]
    [(ir-each kind source name body)
     (append (if (memq kind each-kinds) '() (here (format "~s is no each kind ~a" kind each-kinds)))
             (sub source 'source)
             (if (symbol? name) (sub body 'body (cons name bound)) (here "an each binds a symbol")))]
    [(ir-sort source keys)
     (append (sub source 'source)
             (if (list? keys)
                 (append*
                  (for/list ([k (in-list keys)] [i (in-naturals)])
                    (if (and (pair? k) (memq (cdr k) '(asc desc)))
                        (check (car k) bound (list* i 'keys at))
                        (here (format "a sort key is (Expr . asc|desc), not ~s" k)))))
                 (here "a sort's keys are a list")))]
    [(ir-aggregate source acc body init)
     (append (sub source 'source)
             (if (symbol? acc) (sub body 'body (cons acc bound)) (here "an aggregate's accumulator is a symbol"))
             (if init (sub init 'init) '()))]
    [(or (? ir-query?) (? ir-retrieve?)) (here "query and retrieve are declared, not built yet")]
    [(ir-new type fields)
     (append (if (type? type) '() (here (format "~s is no Type" type)))
             (if (and (list? fields) (andmap (lambda (f) (and (pair? f) (symbol? (car f)))) fields))
                 (append* (for/list ([f (in-list fields)] [i (in-naturals)])
                            (check (cdr f) bound (list* i 'fields at))))
                 (here "a new's fields are ((Symbol . Expr) …)")))]
    [(ir-src loc e)
     (append (if (loc-well-formed? loc) '() (here (format "~s is no well-formed source position" loc)))
             (sub e 'expr))]
    [_ (here (format "~s is no Expr" x))]))

;; check-call : Any Any Boolean (listof Symbol) Where -> (listof Problem)
(define (check-call op operands lazy? bound at)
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
       (append* (for/list ([o (in-list operands)] [i (in-naturals)]) (check o bound (list* i 'operands at))))
       '())))

(module+ test
  (require rackunit)
  (register-op-entry! (op-entry 'check-test.add 2 2 #f 'Any '(pure) "x" 'tests))
  (register-op-entry! (op-entry 'check-test.or 2 2 #t 'Any '(pure) "x" 'tests))
  (define (lit n) (ir-lit n 'Any))
  (define ok (expr-program '($this) 'Any
                           (ir-each 'filter (ir-var '$this) 'x
                                    (ir-lazy-call 'check-test.or
                                                  (list (ir-var 'x)
                                                        (ir-let (list (list 'y (lit 1)) (list 'z (ir-var 'y)))
                                                                (ir-call 'check-test.add (list (ir-var 'z) (lit 2)))))))))
  (check-true (well-formed? ok))
  ;; each mistake is a problem at its place, and nothing raises
  (define (whats p) (map problem-message (check-program p)))
  (check-equal? (whats (expr-program '() 'Any (ir-var 'x))) '("x is not bound here"))
  (check-equal? (map problem-where (check-program (expr-program '() 'Any (ir-nav (ir-var 'x) (step-dyn 'a)))))
                '((expr source)))
  (check-equal? (whats (expr-program '() 'Any (ir-call 'check-test.nothing '()))) '("check-test.nothing is not in the catalogue"))
  (check-equal? (whats (expr-program '() 'Any (ir-call 'check-test.add (list (lit 1)))))
                '("check-test.add takes 2 to 2 operands, not 1"))
  (check-equal? (whats (expr-program '() 'Any (ir-call 'check-test.or (list (lit 1) (lit 2)))))
                '("check-test.or is lazy: call it with ir-lazy-call"))
  (check-equal? (whats (expr-program '() 'Any (ir-lit 1.5 'Any))) '("1.5 is no Literal"))
  (check-equal? (whats (expr-program '() 'Any (ir-src (ir-loc "f" 0 1 1 1) (lit 1))))
                '("#s(ir-loc \"f\" 0 1 1 1) is no well-formed source position"))
  (check-equal? (whats (expr-program '() 'Any (ir-each 'loop (lit 1) 'x (lit 1))))
                '("loop is no each kind (map filter all exists repeat repeat-all)"))
  (check-equal? (whats (expr-program '() 'Any (ir-sort (lit 1) (list (cons (lit 1) 'up)))))
                '("a sort key is (Expr . asc|desc), not (#s(ir-lit 1 Any) . up)"))
  ;; a let binding sees only those before it
  (check-equal? (whats (expr-program '() 'Any (ir-let (list (list 'a (ir-var 'b)) (list 'b (lit 1))) (ir-var 'a))))
                '("b is not bound here"))
  (check-equal? (whats 42) '("42 is no Program"))
  (check-equal? (length (check-program (row-program 'Any '() '()))) 1))
