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
;;; The node keeps its Loc; a node with no subexpressions is itself, and so is a node none of whose
;;; subexpressions the procedure changed (eq?): a pass that rewrites nothing hands its input back,
;;; node for node, and `run-passes` does not verify again a program it has verified.

(require racket/contract racket/list racket/string racket/match "ast.rkt")

(provide (struct-out pass)
         (contract-out #:unprotected-submodule unchecked
          [run-passes     (->* ((listof pass?) any/c) (#:verify (-> any/c list?) #:verified? boolean?) any/c)]
          [select-passes  (-> (listof pass?) (or/c #f string?) (listof pass?))]
          [pass-names     (-> (listof pass?) (listof symbol?))]
          [map-children   (-> any/c (-> any/c any/c any/c) any/c)]))

(struct pass (name run))

;; pass-names : (listof Pass) -> (listof Symbol)
(define (pass-names ps) (map pass-name ps))

;; run-passes : (listof Pass) Program [#:verify (Program -> (listof Problem))] [#:verified? Boolean]
;; -> Program   the program through the passes, each output verified unless it is equal to the last
;; program verified (#:verified? #t: the input was, by the caller). Two equal programs answer the
;; same, and a pass that changed nothing gives back its input node for node, so `equal?` stops at
;; the first shared node: what is verified is every program the passes make, once
(define (run-passes ps p #:verify [verify (lambda (_) '())] #:verified? [verified? #f])
  (define-values (q _last)
    (for/fold ([p p] [last (and verified? p)]) ([ps (in-list ps)])
      (define q ((pass-run ps) p))
      (cond
        [(and last (equal? q last)) (values q last)]
        [else
         (define problems (verify q))
         (unless (null? problems)
           (error 'run-passes "the pass ~a made a program that does not verify: ~s" (pass-name ps) problems))
         (values q q)])))
  q)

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
     (define bs (for/list ([b (in-list bindings)])
                  (define v (f (cadr b) (list 'bind (car b))))
                  (if (eq? v (cadr b)) b (list (car b) v))))
     (define body* (f body 'same))
     (if (and (eq? body* body) (andmap eq? bs bindings)) x (ir-let bs body* loc))]
    [(ir-nav s st loc) (let ([s* (f s 'same)]) (if (eq? s* s) x (ir-nav s* st loc)))]
    [(ir-call op os loc) (let ([os* (kept os (for/list ([o (in-list os)]) (f o 'same)))]) (if (eq? os* os) x (ir-call op os* loc)))]
    [(ir-lazy-call op os loc)
     (let ([os* (kept os (for/list ([o (in-list os)] [i (in-naturals)]) (f o (list 'lazy i))))])
       (if (eq? os* os) x (ir-lazy-call op os* loc)))]
    [(ir-if c a b loc)
     (let* ([c* (f c 'same)] [a* (f a 'same)] [b* (f b 'same)])
       (if (and (eq? c* c) (eq? a* a) (eq? b* b)) x (ir-if c* a* b* loc)))]
    [(ir-each k s n b loc)
     (let* ([s* (f s 'same)] [b* (f b 'body)]) (if (and (eq? s* s) (eq? b* b)) x (ir-each k s* n b* loc)))]
    [(ir-sort s ks loc)
     (let* ([s* (f s 'same)]
            [ks* (kept ks (for/list ([k (in-list ks)]) (let ([e (f (car k) 'key)]) (if (eq? e (car k)) k (cons e (cdr k))))))])
       (if (and (eq? s* s) (eq? ks* ks)) x (ir-sort s* ks* loc)))]
    [(ir-aggregate s acc b i loc)
     (let* ([s* (f s 'same)] [b* (f b 'body)] [i* (and i (f i 'init))])
       (if (and (eq? s* s) (eq? b* b) (eq? i* i)) x (ir-aggregate s* acc b* i* loc)))]
    [(ir-new t fs loc)
     (let ([fs* (kept fs (for/list ([fl (in-list fs)]) (let ([e (f (cdr fl) 'same)]) (if (eq? e (cdr fl)) fl (cons (car fl) e)))))])
       (if (eq? fs* fs) x (ir-new t fs* loc)))]
    [_ x]))

;; kept : (listof Any) (listof Any) -> (listof Any)   the old list itself when the new one holds the
;; same objects (eq?), so a node none of whose parts changed is rebuilt by no one
(define (kept old new) (if (andmap eq? old new) old new))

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
  ;; a program is verified once: a pass that hands back an equal program is not verified again, nor
  ;; is a program the caller says it verified
  (define asked 0)
  (define (counting n) (set! asked (add1 asked)) '())
  (define same (pass 'same (lambda (n) n)))
  (run-passes (list same double same same) 5 #:verify counting)
  (check-equal? asked 2)
  (set! asked 0)
  (run-passes (list same same) 5 #:verify counting #:verified? #t)
  (check-equal? asked 0)
  ;; map-children hands back the node itself when no child changed
  (define call (ir-call 'f (list (lit 1) (ir-nav (lit 2) 's #f)) #f))
  (check-eq? (map-children call (lambda (c r) c)) call)
  (check-eq? (map-children x (lambda (c r) c)) x)
  (check-not-eq? (map-children call (lambda (c r) (lit 0))) call)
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
