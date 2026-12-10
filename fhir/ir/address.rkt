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

;; address-program : Program -> Program
(define (address-program p)
  (match p
    [(expr-program params type expr) (expr-program params type (address-expr expr (list params)))]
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
  (match x
    [(ir-var name _ loc) (ir-var name (address-of name frames) loc)]
    [(ir-let bindings body loc)
     (define names (map car bindings))
     (ir-let (for/list ([b (in-list bindings)] [i (in-naturals)])
               (list (car b) (address-expr (cadr b) (cons (take names i) frames))))
             (address-expr body (cons names frames))
             loc)]
    [(ir-nav source step loc) (ir-nav (a source) step loc)]
    [(ir-call op operands loc) (ir-call op (map a operands) loc)]
    [(ir-lazy-call op operands loc) (ir-lazy-call op (map a operands) loc)]
    [(ir-if c t e loc) (ir-if (a c) (a t) (a e) loc)]
    [(ir-each kind source name body loc)
     (ir-each kind (a source) name (address-expr body (cons (list name) frames)) loc)]
    [(ir-sort source keys loc) (ir-sort (a source) (for/list ([k (in-list keys)]) (cons (a (car k)) (cdr k))) loc)]
    [(ir-aggregate source acc body init loc)
     (ir-aggregate (a source) acc (address-expr body (cons (list acc) frames)) (and init (a init)) loc)]
    [(ir-new type fields loc) (ir-new type (for/list ([f (in-list fields)]) (cons (car f) (a (cdr f)))) loc)]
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


