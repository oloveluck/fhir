#lang racket/base

;;; ir/address.rkt — a pass of the `core` level: every ir-var given its lexical address.
;;;
;;; core -> core (addressed). A back end that keeps its bindings in frames indexes a frame with the
;;; Slot instead of looking a name up (docs/core-ir.md; the Rust VM will need the same). Frames are
;;; as ir/check states them: the program's Params outermost, then an ir-let's names, an ir-each's
;;; item, an ir-aggregate's accumulator. A Slot is (Depth . Index). The pass changes nothing else,
;;; raises nothing, and leaves an ir-var whose name nothing binds without a Slot (the verifier
;;; says so). Its output is checked by `verify #:addressed? #t`.

(require racket/contract racket/match racket/list
         "ast.rkt" (only-in "check.rkt" address-of))

(provide (contract-out #:unprotected-submodule unchecked
          [address-program (-> program? program?)]
          [address-expr    (-> any/c (listof (listof symbol?)) any/c)]
          [map-rows-exprs  (-> (-> any/c any/c) any/c any/c)]))

;; address-program : Program -> Program   (a node already addressed is handed back as it is)
(define (address-program p)
  (match p
    [(expr-program params type expr)
     (let ([e (address-expr expr (list params))]) (if (eq? e expr) p (expr-program params type e)))]
    [(row-program params type wheres rows)
     (define (a x) (address-expr x (list params)))
     (row-program params type (map a wheres) (map-rows-exprs a rows))]
    [_ p]))

;; map-rows-exprs : (Expr -> Expr) Rows -> Rows   every Expr of a Rows (ir/ast) replaced by f's answer
;; for it, the Rows' shape kept: the one traversal of a view's rows a pass needs
(define (map-rows-exprs f r)
  (define (columns cs) (for/list ([c (in-list cs)]) (row-column (row-column-name c) (f (row-column-expr c)) (row-column-collection? c))))
  (match r
    [(rows-columns cs) (rows-columns (columns cs))]
    [(rows-null cs) (rows-null (columns cs))]
    [(rows-for (iter-each x or-null) body) (rows-for (iter-each (f x) (and or-null (map-rows-exprs f or-null))) (map-rows-exprs f body))]
    [(rows-for (iter-repeat xs) body) (rows-for (iter-repeat (map f xs)) (map-rows-exprs f body))]
    [(rows-product rs) (rows-product (for/list ([x (in-list rs)]) (map-rows-exprs f x)))]
    [(rows-union bs) (rows-union (for/list ([x (in-list bs)]) (map-rows-exprs f x)))]
    [_ r]))

;; address-expr : Expr (listof Frame) -> Expr   the structural recursion
(define (address-expr x frames)
  (define (a y) (address-expr y frames))
  (define (all ys) (let ([zs (map a ys)]) (if (andmap eq? ys zs) ys zs)))
  (match x
    [(ir-var name slot loc) (let ([s (address-of name frames)]) (if (equal? s slot) x (ir-var name s loc)))]
    [(ir-let bindings body loc)
     (define names (map car bindings))
     (define bs (for/list ([b (in-list bindings)] [i (in-naturals)])
                  (define v (address-expr (cadr b) (cons (take names i) frames)))
                  (if (eq? v (cadr b)) b (list (car b) v))))
     (define body* (address-expr body (cons names frames)))
     (if (and (eq? body* body) (andmap eq? bs bindings)) x (ir-let bs body* loc))]
    [(ir-nav source step loc) (let ([s (a source)]) (if (eq? s source) x (ir-nav s step loc)))]
    [(ir-call op operands loc) (let ([os (all operands)]) (if (eq? os operands) x (ir-call op os loc)))]
    [(ir-lazy-call op operands loc) (let ([os (all operands)]) (if (eq? os operands) x (ir-lazy-call op os loc)))]
    [(ir-if c t e loc)
     (let ([c* (a c)] [t* (a t)] [e* (a e)]) (if (and (eq? c* c) (eq? t* t) (eq? e* e)) x (ir-if c* t* e* loc)))]
    [(ir-each kind source name body loc)
     (let ([s (a source)] [b (address-expr body (cons (list name) frames))])
       (if (and (eq? s source) (eq? b body)) x (ir-each kind s name b loc)))]
    [(ir-sort source keys loc)
     (let* ([s (a source)]
            [ks (for/list ([k (in-list keys)]) (let ([e (a (car k))]) (if (eq? e (car k)) k (cons e (cdr k)))))]
            [ks (if (andmap eq? ks keys) keys ks)])
       (if (and (eq? s source) (eq? ks keys)) x (ir-sort s ks loc)))]
    [(ir-aggregate source acc body init loc)
     (let ([s (a source)] [b (address-expr body (cons (list acc) frames))] [i (and init (a init))])
       (if (and (eq? s source) (eq? b body) (eq? i init)) x (ir-aggregate s acc b i loc)))]
    [(ir-new type fields loc)
     (let* ([fs (for/list ([f (in-list fields)]) (let ([e (a (cdr f))]) (if (eq? e (cdr f)) f (cons (car f) e))))]
            [fs (if (andmap eq? fs fields) fields fs)])
       (if (eq? fs fields) x (ir-new type fs loc)))]
    [_ x]))

(module+ test
  (require rackunit (only-in "check.rkt" verify) (only-in "catalogue.rkt" make-op-entry register-op-entry!))
  (register-op-entry! (make-op-entry 'address-test.add #:min 2 #:max 2 #:owner 'tests))
  (define (var n) (ir-var n #f #f))
  (define p (expr-program '($focus $this) 'Any
                          (ir-each 'filter (var '$focus) '$this
                                   (ir-let (list (list 'y (var '$this)) (list 'z (var 'y)))
                                           (ir-call 'address-test.add (list (var 'z) (var '$focus)) #f)
                                           #f)
                                   #f)))
  (define q (address-program p))
  (check-equal? (verify q #:addressed? #t) '())
  ;; the inner $this is the each's item (one frame out from the let's, empty while y is bound), $focus the program's
  (match q
    [(expr-program _ _ (ir-each _ (ir-var '$focus s0 _) _ (ir-let (list (list 'y (ir-var '$this s1 _)) (list 'z (ir-var 'y s2 _)))
                                                                  (ir-call _ (list (ir-var 'z s3 _) (ir-var '$focus s4 _)) _) _) _))
     (check-equal? (list s0 s1 s2 s3 s4) '((0 . 0) (1 . 0) (0 . 0) (0 . 1) (2 . 0)))])
  ;; an unbound name stays without a slot, and the verifier says so
  (check-equal? (length (verify (address-program (expr-program '() 'Any (var 'x))) #:addressed? #t)) 1)
  ;; a row-program's Exprs are addressed in its frame, its Rows' shape kept
  (define rp (row-program '($focus $this) 'Patient (list (var '$this))
                          (rows-for (iter-each (var '$focus) (rows-null (list (row-column 'a (var '$this) #f))))
                                    (rows-columns (list (row-column 'a (var '$focus) #t))))))
  (define rq (address-program rp))
  (check-equal? (verify rq #:addressed? #t) '())
  (check-equal? (row-program-wheres rq) (list (ir-var '$this '(0 . 1) #f)))
  (check-equal? (rows-names (row-program-rows rq)) '(a))
  ;; nothing else changes
  (check-equal? (address-program (expr-program '() 'Any (ir-lit 1 'Any #f))) (expr-program '() 'Any (ir-lit 1 'Any #f))))


