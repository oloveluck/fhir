#lang racket/base

;;; ir/passes.rkt — passes over the IR as DATA, and the pipeline that runs them (docs/core-ir.md
;;; phase 2; nanopass's discipline — Sarkar, Waddell & Dybvig 2004, Keep & Dybvig 2013: many small
;;; passes, each a function from a level to a level, each output checked).
;;;
;;; A Pass is (pass name run):
;;;   name : Symbol                    how a switch names it (FHIRPATH_IR_PASSES=fold,fuse …)
;;;   run  : Program -> Program        core -> core; it raises nothing, and changes what a program
;;;                                    ANSWERS in no way: only how much it costs (the error rule,
;;;                                    ir/ast: the same values, the same errors raised when and as
;;;                                    before)
;;; A pipeline is a list of passes, run in order. `run-passes` verifies the program after every pass
;;; (the caller's verifier: fhir/ir/check's `verify` with what the language asks) and refuses one that
;;; does not verify: that is a fault of the pass, named, never of the program.
;;; A Selection is what a switch says: "all", "none", or names separated by commas (in the
;;; pipeline's order, whatever the order written).
;;;
;;; `map-children` is the one traversal a pass needs to write: a node rebuilt with a procedure applied
;;; to each of its direct subexpressions, told what each one is to the node (a Role), so a pass can
;;; keep track of where it stands (ir/effects' Ctx, a language's types):
;;;   'same            evaluated as the node is (an operand, a source, a let's body, a test, a branch)
;;;   'body            a loop's body (each, aggregate): its focus one item
;;;   'key             a sort key: its focus one item
;;;   'init            an aggregate's initial value: its focus the source
;;;   (list 'lazy I)   operand I of a lazy call: evaluated as the operation decides
;;;   (list 'bind N)   the binding of the name N in a let (it sees the names bound before it)
;;; The node keeps its Loc; a node with no subexpressions is itself.

(require racket/contract racket/list racket/string racket/match "ast.rkt")

(provide (struct-out pass)
         (contract-out #:unprotected-submodule unchecked
          [run-passes     (->* ((listof pass?) any/c) (#:verify (-> any/c list?)) any/c)]
          [select-passes  (-> (listof pass?) (or/c #f string?) (listof pass?))]
          [pass-names     (-> (listof pass?) (listof symbol?))]
          [map-children   (-> any/c (-> any/c any/c any/c) any/c)]))

(struct pass (name run))

;; pass-names : (listof Pass) -> (listof Symbol)
(define (pass-names ps) (map pass-name ps))

;; run-passes : (listof Pass) Program [#:verify (Program -> (listof Problem))] -> Program
(define (run-passes ps p #:verify [verify (lambda (_) '())])
  (for/fold ([p p]) ([ps (in-list ps)])
    (define q ((pass-run ps) p))
    (define problems (verify q))
    (unless (null? problems)
      (error 'run-passes "the pass ~a made a program that does not verify: ~s" (pass-name ps) problems))
    q))

;; select-passes : (listof Pass) String|#f -> (listof Pass)   the passes a Selection names (#f or
;; "all": every one; "none" or "": none); a name the pipeline has not is an error listing those it has
(define (select-passes ps text)
  (cond
    [(or (not text) (equal? text "all")) ps]
    [(member text '("none" "")) '()]
    [else
     (define asked (for/list ([n (in-list (string-split text ","))]) (string->symbol (string-trim n))))
     (for ([a (in-list asked)] #:unless (memq a (pass-names ps)))
       (raise-arguments-error 'select-passes "no pass of this name" "name" a "passes" (pass-names ps)))
     (filter (lambda (p) (memq (pass-name p) asked)) ps)]))

;; map-children : Expr (Expr Role -> Expr) -> Expr
(define (map-children x f)
  (match x
    [(ir-let bindings body loc)
     (ir-let (for/list ([b (in-list bindings)]) (list (car b) (f (cadr b) (list 'bind (car b))))) (f body 'same) loc)]
    [(ir-nav s st loc) (ir-nav (f s 'same) st loc)]
    [(ir-call op os loc) (ir-call op (for/list ([o (in-list os)]) (f o 'same)) loc)]
    [(ir-lazy-call op os loc) (ir-lazy-call op (for/list ([o (in-list os)] [i (in-naturals)]) (f o (list 'lazy i))) loc)]
    [(ir-if c a b loc) (ir-if (f c 'same) (f a 'same) (f b 'same) loc)]
    [(ir-each k s n b loc) (ir-each k (f s 'same) n (f b 'body) loc)]
    [(ir-sort s ks loc) (ir-sort (f s 'same) (for/list ([k (in-list ks)]) (cons (f (car k) 'key) (cdr k))) loc)]
    [(ir-aggregate s acc b i loc) (ir-aggregate (f s 'same) acc (f b 'body) (and i (f i 'init)) loc)]
    [(ir-new t fs loc) (ir-new t (for/list ([fl (in-list fs)]) (cons (car fl) (f (cdr fl) 'same))) loc)]
    [_ x]))

(module+ test
  (require rackunit)
  ;; map-children: each direct subexpression, with its role
  (define (lit n) (ir-lit n 'Any #f))
  (define roles '())
  (define x (ir-each 'map (ir-lazy-call 'l (list (lit 1) (lit 2)) #f) '$this (ir-sort (lit 3) (list (cons (lit 4) 'asc)) #f) (ir-loc "f" 1 1 1 1)))
  (define y (map-children x (lambda (c r) (set! roles (cons r roles)) (ir-lit 0 'Any #f))))
  (check-equal? (reverse roles) '(same body))
  (check-equal? y (ir-each 'map (ir-lit 0 'Any #f) '$this (ir-lit 0 'Any #f) (ir-loc "f" 1 1 1 1)))
  (define lazy-roles '())
  (map-children (ir-lazy-call 'l (list (lit 1) (lit 2)) #f) (lambda (c r) (set! lazy-roles (cons r lazy-roles)) c))
  (check-equal? (reverse lazy-roles) '((lazy 0) (lazy 1)))
  (check-equal? (map-children (lit 7) (lambda (c r) (error "no children"))) (lit 7))
  (define double (pass 'double (lambda (n) (* 2 n))))
  (define inc (pass 'inc add1))
  (define bad (pass 'bad (lambda (n) -1)))
  (check-equal? (run-passes (list double inc) 5) 11)
  (check-equal? (run-passes (list inc double) 5) 12)
  (check-equal? (run-passes '() 5) 5)
  ;; a program the verifier refuses: the pass is named
  (check-exn #rx"the pass bad made a program" (lambda () (run-passes (list double bad) 5 #:verify (lambda (n) (if (negative? n) '(neg) '())))))
  ;; selections keep the pipeline's order
  (check-equal? (pass-names (select-passes (list double inc) "inc,double")) '(double inc))
  (check-equal? (pass-names (select-passes (list double inc) "all")) '(double inc))
  (check-equal? (pass-names (select-passes (list double inc) #f)) '(double inc))
  (check-equal? (select-passes (list double inc) "none") '())
  (check-exn #rx"no pass of this name" (lambda () (select-passes (list double inc) "triple"))))

;; unchecked: the same names without contracts, for the passes themselves (map-children's
;; function argument was wrapped at every node)
(module+ unchecked (provide (struct-out pass)))
