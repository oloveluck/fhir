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

;; ir->sexp : Program|Expr|Step|Type|Literal -> S-expression
(define (ir->sexp x)
  (match x
    [(expr-program params type expr) `(expr-program ,params ,(type->sexp type) ,(ir->sexp expr))]
    [(? program?) `(program ,(vector-ref (struct->vector x) 0) ...)]
    [(ir-unit v release p) `(ir-unit ,v ,release ,(ir->sexp p))]
    [(ir-lit v t) (if (eq? t 'Any) `(lit ,(literal->sexp v)) `(lit ,(literal->sexp v) ,(type->sexp t)))]
    [(ir-var n) `(var ,n)]
    [(ir-ext n) `(ext ,n)]
    [(ir-let bs body) `(let ,(for/list ([b (in-list bs)]) (list (car b) (ir->sexp (cadr b)))) ,(ir->sexp body))]
    [(ir-nav s step) `(nav ,(ir->sexp s) ,(step->sexp step))]
    [(ir-call op args) `(call ,op ,@(map ir->sexp args))]
    [(ir-lazy-call op args) `(lazy-call ,op ,@(map ir->sexp args))]
    [(ir-if c t e) `(if ,(ir->sexp c) ,(ir->sexp t) ,(ir->sexp e))]
    [(ir-each kind s name body) `(each ,kind ,(ir->sexp s) ,name ,(ir->sexp body))]
    [(ir-sort s keys) `(sort ,(ir->sexp s) ,@(for/list ([k (in-list keys)]) (list (ir->sexp (car k)) (cdr k))))]
    [(ir-aggregate s acc body init)
     `(aggregate ,(ir->sexp s) ,acc ,(ir->sexp body) ,@(if init (list (ir->sexp init)) '()))]
    [(ir-query srcs lets where ret sort) `(query ,srcs ,lets ,where ,ret ,sort)]
    [(ir-retrieve dt cp codes profile) `(retrieve ,dt ,cp ,codes ,profile)]
    [(ir-new t fields) `(new ,(type->sexp t) ,@(for/list ([f (in-list fields)]) (list (car f) (ir->sexp (cdr f)))))]
    [(ir-src (ir-loc src line col _pos _span) e) `(src ,(format "~a:~a:~a" (or src "") line col) ,(ir->sexp e))]
    [(? step?) (step->sexp x)]
    [_ `(?? ,x)]))

;; step->sexp : Step -> S-expression
(define (step->sexp s)
  (match s
    [(step-field key many?) (if many? `(field ,key many) `(field ,key))]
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
                          (ir-call 'fp.op.= (list (ir-nav (ir-var '$focus) (step-dyn 'gender))
                                                  (ir-lit "male" (ty-system 'String))))))
  (check-equal? (ir->sexp p)
                '(expr-program ($focus $this) Any
                               (call fp.op.= (nav (var $focus) (dyn gender)) (lit "male" (system String)))))
  (check-equal? (ir->sexp (ir-each 'filter (ir-var '$focus) '$this (ir-lit (lit-decimal "1.50") 'Any)))
                '(each filter (var $focus) $this (lit (decimal "1.50"))))
  (check-equal? (ir->sexp (ir-sort (ir-var 'a) (list (cons (ir-var 'b) 'desc))))
                '(sort (var a) ((var b) desc)))
  (check-equal? (ir->sexp (ir-src (ir-loc "x.fhirpath" 1 3 3 2) (ir-lit 'Quantity 'Any))) '(src "x.fhirpath:1:3" (lit 'Quantity)))
  (check-equal? (ir->sexp (ir-nav (ir-var 'a) (step-choice 'value 'Observation '(valueQuantity))))
                '(nav (var a) (choice value Observation (valueQuantity))))
  (check-equal? (ir->sexp 'nonsense) '(?? nonsense))
  (check-true (regexp-match? #rx"^[(]expr-program" (ir->string p))))
