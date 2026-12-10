#lang racket/base

;;; ir/print.rkt — an IR program as a person reads it: an s-expression, one form per node.
;;;
;;;   (expr-program ($focus $this) Any (call fp.op.= (nav (var $focus) (dyn gender)) (lit "male")))
;;;
;;; `ir->sexp` is the s-expression (data, for tests and tools); `ir->string` lays it out. The
;;; printer reads every form of ir/ast; a value that is no IR is printed as `(?? value)`.

(require racket/contract racket/match racket/pretty
         "ast.rkt")

(provide (contract-out
          [ir->sexp   (-> any/c any/c)]
          [ir->string (->* (any/c) (#:width exact-positive-integer?) string?)]))

;; ir->string : Program|Expr [#:width Natural] -> String
(define (ir->string x #:width [width 100])
  (parameterize ([pretty-print-columns width])
    (pretty-format (ir->sexp x) #:mode 'write)))

;; ir->sexp : Program|Expr|Step|Type|Literal -> S-expression   a node with a Loc is printed inside
;; `(at "file:line:col" …)`
(define (ir->sexp x)
  (match x
    [(expr-program params type expr) `(expr-program ,params ,(type->sexp type) ,(ir->sexp expr))]
    [(row-program params type wheres rows)
     `(row-program ,params ,(type->sexp type) (where ,@(map ir->sexp wheres)) ,(rows->sexp rows))]
    [(? program?) `(program ,(vector-ref (struct->vector x) 0) ...)]
    [(ir-unit v release p) `(ir-unit ,v ,release ,(ir->sexp p))]
    [(? expr?) (with-loc (expr-loc x) (expr->sexp x))]
    [(? step?) (step->sexp x)]
    [_ `(?? ,x)]))

;; rows->sexp : Rows -> S-expression   a view's rows (ir/ast)
(define (rows->sexp r)
  (define (columns cs) (for/list ([c (in-list cs)])
                         `(,(row-column-name c) ,(ir->sexp (row-column-expr c)) ,@(if (row-column-collection? c) '(collection) '()))))
  (match r
    [(rows-columns cs) `(columns ,@(columns cs))]
    [(rows-null cs) `(null-row ,@(columns cs))]
    [(rows-for (iter-each x or-null) body)
     `(for (each ,(ir->sexp x) ,@(if or-null (list `(or ,(rows->sexp or-null))) '())) ,(rows->sexp body))]
    [(rows-for (iter-repeat xs) body) `(for (repeat ,@(map ir->sexp xs)) ,(rows->sexp body))]
    [(rows-product rs) `(product ,@(map rows->sexp rs))]
    [(rows-union bs) `(union ,@(map rows->sexp bs))]
    [_ `(?? ,r)]))

;; with-loc : Loc S-expression -> S-expression
(define (with-loc l s)
  (match l
    [#f s]
    [(ir-loc src line col _pos _span) `(at ,(format "~a:~a:~a" (or src "") line col) ,s)]
    [(ir-fused ls) `(at ,(for/list ([l (in-list ls)]) (format "~a:~a:~a" (or (ir-loc-source l) "") (ir-loc-line l) (ir-loc-column l))) ,s)]
    [_ s]))

;; var->sexp : Symbol Slot -> S-expression
(define (var->sexp n slot) (if slot `(var ,n ,(car slot) ,(cdr slot)) `(var ,n)))

;; expr->sexp : Expr -> S-expression   the form, without its Loc
(define (expr->sexp x)
  (match x
    [(ir-lit v t _) (if (eq? t 'Any) `(lit ,(literal->sexp v)) `(lit ,(literal->sexp v) ,(type->sexp t)))]
    [(ir-var n slot _) (var->sexp n slot)]
    [(ir-ext n _) `(ext ,n)]
    [(ir-let bs body _) `(let ,(for/list ([b (in-list bs)]) (list (car b) (ir->sexp (cadr b)))) ,(ir->sexp body))]
    [(ir-nav s step _) `(nav ,(ir->sexp s) ,(step->sexp step))]
    [(ir-call op args _) `(call ,op ,@(map ir->sexp args))]
    [(ir-lazy-call op args _) `(lazy-call ,op ,@(map ir->sexp args))]
    [(ir-if c t e _) `(if ,(ir->sexp c) ,(ir->sexp t) ,(ir->sexp e))]
    [(ir-each kind s name body _) `(each ,kind ,(ir->sexp s) ,name ,(ir->sexp body))]
    [(ir-sort s keys _) `(sort ,(ir->sexp s) ,@(for/list ([k (in-list keys)]) (list (ir->sexp (car k)) (cdr k))))]
    [(ir-aggregate s acc body init _)
     `(aggregate ,(ir->sexp s) ,acc ,(ir->sexp body) ,@(if init (list (ir->sexp init)) '()))]
    [(ir-query srcs lets where ret sort _) `(query ,srcs ,lets ,where ,ret ,sort)]
    [(ir-retrieve dt cp codes profile _) `(retrieve ,dt ,cp ,codes ,profile)]
    [(ir-new t fields _) `(new ,(type->sexp t) ,@(for/list ([f (in-list fields)]) (list (car f) (ir->sexp (cdr f)))))]))

;; step->sexp : Step -> S-expression
(define (step->sexp s)
  (match s
    [(step-field key many? type) (if many? `(field ,key many ,type) `(field ,key ,type))]
    [(step-choice name type keys) `(choice ,name ,type ,keys)]
    [(step-dyn name) `(dyn ,name)]
    [(step-children) '(children)]
    [(step-descendants) '(descendants)]
    [_ `(?? ,s)]))

;; type->sexp : Type -> S-expression
(define (type->sexp t)
  (match t
    [(ty-fhir r n) (if r `(fhir ,r ,n) `(fhir ,n))]
    [(ty-system n) `(system ,n)]
    [(ty-coll t) `(coll ,(type->sexp t))]
    [(ty-opt t) `(opt ,(type->sexp t))]
    [(ty-list t) `(list ,(type->sexp t))]
    [(ty-interval t) `(interval ,(type->sexp t))]
    [(ty-tuple es) `(tuple ,@(for/list ([e (in-list es)]) (list (car e) (type->sexp (cdr e)))))]
    [(ty-choice ts) `(choice ,@(map type->sexp ts))]
    [_ t]))

;; literal->sexp : Literal -> S-expression
(define (literal->sexp v)
  (match v
    [(lit-decimal lexeme) `(decimal ,lexeme)]
    [(lit-long digits) `(long ,digits)]
    [(lit-quantity n u) `(quantity ,(literal->sexp n) ,u)]
    [(lit-date t) `(date ,t)]
    [(lit-datetime t) `(datetime ,t)]
    [(lit-time t) `(time ,t)]
    [(? symbol?) `(quote ,v)]
    [_ v]))

(module+ test
  (require rackunit)
  (define p (expr-program '($focus $this) 'Any
                          (ir-call 'fp.op.= (list (ir-nav (ir-var '$focus #f #f) (step-dyn 'gender) #f)
                                                  (ir-lit "male" (ty-system 'String) #f))
                                   #f)))
  (check-equal? (ir->sexp p)
                '(expr-program ($focus $this) Any
                               (call fp.op.= (nav (var $focus) (dyn gender)) (lit "male" (system String)))))
  (check-equal? (ir->sexp (ir-each 'filter (ir-var '$focus '(0 . 0) #f) '$this (ir-lit (lit-decimal "1.50") 'Any #f) #f))
                '(each filter (var $focus 0 0) $this (lit (decimal "1.50"))))
  (check-equal? (ir->sexp (ir-sort (ir-var 'a #f #f) (list (cons (ir-var 'b #f #f) 'desc)) #f))
                '(sort (var a) ((var b) desc)))
  (check-equal? (ir->sexp (ir-lit 'Quantity 'Any (ir-loc "x.fhirpath" 1 3 3 2))) '(at "x.fhirpath:1:3" (lit 'Quantity)))
  (check-equal? (ir->sexp (ir-lit 1 'Any (ir-fused (list (ir-loc "x" 1 3 3 2) (ir-loc "x" 2 1 9 1)))))
                '(at ("x:1:3" "x:2:1") (lit 1)))
  (check-equal? (ir->sexp (ir-nav (ir-var 'a #f #f) (step-choice 'value 'Observation '(valueQuantity)) #f))
                '(nav (var a) (choice value Observation (valueQuantity))))
  (check-equal? (ir->sexp 'nonsense) '(?? nonsense))
  (check-true (regexp-match? #rx"^[(]expr-program" (ir->string p)))
  ;; a view's program
  (define v (ir-var '$focus #f #f))
  (check-equal? (ir->sexp (row-program '($focus) 'Patient (list v)
                                       (rows-product (list (rows-columns (list (row-column 'a v #f)))
                                                           (rows-for (iter-each v (rows-null (list (row-column 'b v #t))))
                                                                     (rows-columns (list (row-column 'b v #t))))))))
                '(row-program ($focus) Patient (where (var $focus))
                              (product (columns (a (var $focus)))
                                       (for (each (var $focus) (or (null-row (b (var $focus) collection))))
                                            (columns (b (var $focus) collection)))))))
