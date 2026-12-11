#lang racket/base

;;; ir/print.rkt — an IR program as text, in two modes (docs/core-ir.md 3.6).
;;;
;;; BRIEF, for a person reading a program: one form per node, what a person need not read left out
;;; (a literal's type when it is 'Any, a position's span, a map's origins and its sites' programs).
;;;   (expr-program ($focus $this) Any (call fp.op.= (nav (var $focus) (dyn gender)) (lit "male")))
;;; `ir->sexp` is that s-expression (data, for tests and tools); `ir->string` lays it out. A value
;;; that is no IR is printed as `(?? value)`.
;;;
;;; COMPLETE, for a file: everything the program holds, so that fhir/ir/read reads it back as the
;;; same program (equal?) — THE LAW: (text->ir (ir->text p)) = p, and (ir->text (text->ir t)) = t
;;; for the canonical text t `ir->text` writes. `ir->datum` is that s-expression, `ir->text` lays it
;;; out (one canonical layout: `pretty-write` at 100 columns, a newline at the end).
;;; The complete grammar, beside the brief one (the same forms, every field written):
;;;   Unit     (ir-unit Version Release Program)
;;;   Program  (expr-program (Name …) Type Expr)
;;;            (row-program (Name …) Type (where Expr …) Rows)
;;;            (map-program Map)
;;;            (library-program (defs (def Raw Expr) …) (functions (function Raw (Raw …) Expr|external) …)
;;;                             (params (param Raw [Expr]) …))
;;;            (check-program Raw …) (membership-program Raw …)    declared forms: fields as data
;;;   Expr     Form | (at Loc Form)          a node whose Loc is not #f is wrapped in `at`
;;;   Form     (lit Literal Type) (var Name) (var Name Depth Index) (ext Name)
;;;            (let ((Name Expr) …) Expr) (nav Expr Step) (call Op Expr …) (lazy-call Op Expr …)
;;;            (if Expr Expr Expr) (each Kind Expr Name Expr) (sort Expr (Expr Dir) …)
;;;            (aggregate Expr Name Expr [Expr]) (query Any Any Any Any Any) (retrieve Any Any Any Any)
;;;            (new Type (Name Expr) …)
;;;   Literal  Integer | String | #t | #f | 'Symbol | (decimal "1.50") | (long "42")
;;;            | (quantity Integer|(decimal …) "unit") | (date "…") | (datetime "…") | (time "…")
;;;   Type     Any | Symbol | (fhir Release Name) | (fhir Name) | (system Name) | (coll Type) | (opt Type)
;;;            | (list Type) | (interval Type) | (tuple (Name Type) …) | (choice Type …)
;;;   Step     (field Key Type) | (field Key many Type) | (choice Name Type (Key …)) | (dyn Name)
;;;            | (children) | (descendants)
;;;   Loc      (loc Source Line Column Position Span) | (fused Loc …)   Source a string, 'symbol or #f
;;;   Rows     (columns Column …) (null-row Column …) (for (each Expr [(or Rows)]) Rows)
;;;            (for (repeat Expr …) Rows) (product Rows …) (union Rows …)
;;;   Column   (Name Expr) | (Name Expr collection)
;;;   Map      (map (groups Group …) (constants (constant Raw Site) …))
;;;   Group    [(at Loc] (group Raw (params (param Raw Raw Raw Raw) …) (extends Raw) (flags Raw …)
;;;                       (rules Rule …) [(origin Origin)])[)]
;;;   Rule     [(at Loc] (rule Raw (sources Source …) (targets Target …) (calls Call …) (nested Rule …)
;;;                      [implicit] [(origin Origin)])[)]
;;;   Source   (source Ref [(element Raw)] [(type Raw)] [(min Raw)] [(max Raw)] [(default Site)] [(mode Raw)]
;;;                    [(as Raw)] [(where Site)] [(check Site)] [(log Site)] [(origin Origin)])
;;;   Target   (target Ref|#f [(steps Raw …)] [(= Transform)] [(as Raw)] [(share Raw Raw)] [(origin Origin)])
;;;   Transform Arg | (op Op Arg …) | (evaluate Ref Site)
;;;   Arg      (lit Raw) | (ref Ref) | (eval Site)        Ref  (bound Raw) | (unbound Raw)
;;;   Call     (call Raw Raw (args Arg …) [(origin Origin)])
;;;   Site     (site (heads Raw …) Program [(origin Origin)])
;;; A clause in [] is written when its field is not #f (a list field: always). An Origin is the
;;; language's own node, written as Racket writes it (a prefab is `#s(…)`) and read as it is.
;;; Raw is an atom (a string, number, boolean, symbol), or (#:datum V): THE ESCAPE. Wherever a field
;;; holds what its form cannot say (a Literal that is none of the above, a query's fields, a declared
;;; program's table, a node whose fields are of other kinds than its definition says), the complete
;;; printer writes `(#:datum V)`, V as Racket writes it, and the reader takes V as it is: so the
;;; text is lossless for every value Racket's reader reads back (prefabs, lists, strings, numbers,
;;; symbols). A keyword stands in no other place of the grammar, so the escape is never ambiguous.

(require racket/contract racket/match racket/pretty racket/list
         "ast.rkt" "map.rkt" "library.rkt")

(provide (contract-out
          [ir->sexp   (-> any/c any/c)]
          [ir->string (->* (any/c) (#:width exact-positive-integer? #:mode (or/c 'brief 'complete)) string?)]
          [ir->datum  (-> any/c any/c)]
          [ir->text   (-> any/c string?)]
          [escape     (-> any/c any/c)]
          [escape?    (-> any/c boolean?)]
          [text-width exact-positive-integer?]))

;; ir->string : Program|Expr [#:width Natural] [#:mode 'brief|'complete] -> String
(define (ir->string x #:width [width 100] #:mode [mode 'brief])
  (parameterize ([pretty-print-columns width])
    (pretty-format (if (eq? mode 'complete) (ir->datum x) (ir->sexp x)) #:mode 'write)))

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

;; ==== the complete mode ==========================================================================
;; text-width : the columns the canonical layout fills
(define text-width 100)

;; ir->text : Unit|Program|… -> String   the canonical text: the complete datum laid out at
;; `text-width` columns, ending in a newline
(define (ir->text x)
  (parameterize ([pretty-print-columns text-width]
                 [pretty-print-current-style-table text-style]
                 [print-graph #f] [print-struct #t] [print-reader-abbreviations #t])
    (string-append (pretty-format (ir->datum x) #:mode 'write) "\n")))

;; text-style : the layout of the forms: a form's first part on its line (`lambda`'s style), a let's
;; bindings on theirs; the rest one under another
(define text-style
  (let ([firsts '(ir-unit expr-program row-program map-program library-program call lazy-call nav each at
                  aggregate sort new for product union columns null-row map groups group rules rule
                  sources targets source target site defs def functions function params constant constants)])
    (pretty-print-extend-style-table (pretty-print-current-style-table)
                                     (cons 'let firsts) (cons 'let (map (lambda (_) 'lambda) firsts)))))

;; escape : Any -> S-expression   THE ESCAPE: (#:datum V), V read back as it is
(define (escape v) (list '#:datum v))
;; escape? : Any -> Boolean   an S-expression that is the escape
(define (escape? d) (and (pair? d) (eq? (car d) '#:datum) (pair? (cdr d)) (null? (cddr d))))

;; raw : Any -> S-expression   an atom as it is, anything else escaped
(define (raw v)
  (if (or (string? v) (number? v) (boolean? v) (symbol? v) (char? v)) v (escape v)))
(define (symbols? xs) (and (list? xs) (andmap symbol? xs)))

;; ir->datum : Any -> S-expression   the complete form of a unit, a program or any part of one
(define (ir->datum x)
  (match x
    [(ir-unit v r p) `(ir-unit ,(raw v) ,(raw r) ,(program-datum p))]
    [(? program?) (program-datum x)]
    [(? expr?) (expr-datum x)]
    [(? rows?) (rows-datum x)]
    [(? map-body?) (map-datum x)]
    [_ (cond [(step-form x) => values]
             [(type-form x) => values]
             [else (escape x)])]))

;; program-datum : Program -> S-expression
(define (program-datum p)
  (match p
    [(expr-program ps t x) #:when (symbols? ps) `(expr-program ,ps ,(type-datum t) ,(expr-datum x))]
    [(row-program ps t ws rows) #:when (and (symbols? ps) (list? ws))
     `(row-program ,ps ,(type-datum t) (where ,@(map expr-datum ws)) ,(rows-datum rows))]
    [(map-program body) `(map-program ,(map-datum body))]
    [(library-program ds fs ps)
     #:when (and (list? ds) (andmap lib-def? ds) (list? fs) (andmap lib-function? fs) (list? ps) (andmap lib-param? ps))
     `(library-program
       (defs ,@(for/list ([d (in-list ds)]) `(def ,(raw (lib-def-name d)) ,(expr-datum (lib-def-expr d)))))
       (functions ,@(for/list ([f (in-list fs)])
                      (define ops (lib-function-operands f))
                      (define body (lib-function-body f))
                      `(function ,(raw (lib-function-name f)) ,(if (list? ops) (map raw ops) (escape ops))
                                 ,(if (eq? body 'external) 'external (expr-datum body)))))
       (params ,@(for/list ([q (in-list ps)])
                   `(param ,(raw (lib-param-name q)) ,@(if (lib-param-default q) (list (expr-datum (lib-param-default q))) '())))))]
    [(or (? check-program?) (? membership-program?))
     (define v (struct->vector p))
     `(,(prefab-struct-key p) ,@(map raw (cdr (vector->list v))))]
    [_ (escape p)]))

;; ---- expressions --------------------------------------------------------------------------------
;; expr-datum : Expr -> S-expression   the form, inside (at Loc …) when its Loc is not #f
(define (expr-datum x)
  (cond [(not (expr? x)) (escape x)]
        [else (define form (expr-form x))
              (define l (expr-loc x))
              (if l `(at ,(loc-datum l) ,form) form)]))

;; expr-form : Expr -> S-expression   the node without its Loc (escaped whole when its fields are
;; not of the kinds its form says)
(define (expr-form x)
  (match x
    [(ir-lit v t _) `(lit ,(literal-datum v) ,(type-datum t))]
    [(ir-var n #f _) #:when (symbol? n) `(var ,n)]
    [(ir-var n (cons (? exact-integer? d) (? exact-integer? i)) _) #:when (symbol? n) `(var ,n ,d ,i)]
    [(ir-ext n _) #:when (symbol? n) `(ext ,n)]
    [(ir-let bs body _) #:when (and (list? bs) (andmap (lambda (b) (and (list? b) (= (length b) 2) (symbol? (car b)))) bs))
     `(let ,(for/list ([b (in-list bs)]) (list (car b) (expr-datum (cadr b)))) ,(expr-datum body))]
    [(ir-nav s step _) `(nav ,(expr-datum s) ,(step-datum step))]
    [(ir-call op os _) #:when (and (symbol? op) (list? os)) `(call ,op ,@(map expr-datum os))]
    [(ir-lazy-call op os _) #:when (and (symbol? op) (list? os)) `(lazy-call ,op ,@(map expr-datum os))]
    [(ir-if c t e _) `(if ,(expr-datum c) ,(expr-datum t) ,(expr-datum e))]
    [(ir-each k s n b _) #:when (and (symbol? k) (symbol? n)) `(each ,k ,(expr-datum s) ,n ,(expr-datum b))]
    [(ir-sort s keys _) #:when (and (list? keys) (andmap (lambda (k) (and (pair? k) (symbol? (cdr k)))) keys))
     `(sort ,(expr-datum s) ,@(for/list ([k (in-list keys)]) (list (expr-datum (car k)) (cdr k))))]
    [(ir-aggregate s acc b init _) #:when (symbol? acc)
     `(aggregate ,(expr-datum s) ,acc ,(expr-datum b) ,@(if init (list (expr-datum init)) '()))]
    [(ir-query a b c d e _) `(query ,@(map any-datum (list a b c d e)))]
    [(ir-retrieve a b c d _) `(retrieve ,@(map any-datum (list a b c d)))]
    [(ir-new t fs _) #:when (and (list? fs) (andmap (lambda (f) (and (pair? f) (symbol? (car f)))) fs))
     `(new ,(type-datum t) ,@(for/list ([f (in-list fs)]) (list (car f) (expr-datum (cdr f)))))]
    [_ (escape x)]))

;; any-datum : Any -> S-expression   an Expr as one, anything else escaped
(define (any-datum v) (if (expr? v) (expr-datum v) (escape v)))

;; literal-datum : Literal -> S-expression
(define (literal-datum v)
  (match v
    [(? exact-integer?) v] [(? string?) v] [(? boolean?) v]
    [(? symbol?) `(quote ,v)]
    [(lit-decimal (? string? s)) `(decimal ,s)]
    [(lit-long (? string? s)) `(long ,s)]
    [(lit-quantity (and n (or (? exact-integer?) (lit-decimal (? string?)))) (? string? u)) `(quantity ,(literal-datum n) ,u)]
    [(lit-date (? string? s)) `(date ,s)]
    [(lit-datetime (? string? s)) `(datetime ,s)]
    [(lit-time (? string? s)) `(time ,s)]
    [_ (escape v)]))

;; type-form : Any -> S-expression | #f   a Type's form, #f when it is none
(define (type-form t)
  (match t
    [(? symbol?) t]
    [(ty-fhir #f (? symbol? n)) `(fhir ,n)]
    [(ty-fhir (? symbol? r) (? symbol? n)) `(fhir ,r ,n)]
    [(ty-system (? symbol? n)) `(system ,n)]
    [(ty-coll t) `(coll ,(type-datum t))]
    [(ty-opt t) `(opt ,(type-datum t))]
    [(ty-list t) `(list ,(type-datum t))]
    [(ty-interval t) `(interval ,(type-datum t))]
    [(ty-tuple (? list? es)) #:when (andmap (lambda (e) (and (pair? e) (symbol? (car e)))) es)
     `(tuple ,@(for/list ([e (in-list es)]) (list (car e) (type-datum (cdr e)))))]
    [(ty-choice (? list? ts)) `(choice ,@(map type-datum ts))]
    [_ #f]))
;; type-datum : Type -> S-expression
(define (type-datum t) (or (type-form t) (escape t)))

;; step-form : Any -> S-expression | #f
(define (step-form s)
  (match s
    [(step-field (? symbol? k) #f (? symbol? t)) `(field ,k ,t)]
    [(step-field (? symbol? k) #t (? symbol? t)) `(field ,k many ,t)]
    [(step-choice (? symbol? n) (? symbol? t) (? symbols? ks)) `(choice ,n ,t ,ks)]
    [(step-dyn (? symbol? n)) `(dyn ,n)]
    [(step-children) '(children)]
    [(step-descendants) '(descendants)]
    [_ #f]))
(define (step-datum s) (or (step-form s) (escape s)))

;; loc-datum : Loc -> S-expression
(define (loc-datum l)
  (match l
    [(ir-loc src line col pos span)
     `(loc ,(if (symbol? src) `(quote ,src) (raw src)) ,(raw line) ,(raw col) ,(raw pos) ,(raw span))]
    [(ir-fused (? list? ls)) `(fused ,@(map loc-datum ls))]
    [_ (escape l)]))

;; ---- a view's rows --------------------------------------------------------------------------------
;; rows-datum : Rows -> S-expression
(define (rows-datum r)
  (define (columns cs) (if (list? cs) (map column-datum cs) (list (escape cs))))
  (match r
    [(rows-columns (? list? cs)) `(columns ,@(columns cs))]
    [(rows-null (? list? cs)) `(null-row ,@(columns cs))]
    [(rows-for (iter-each x or-null) body) #:when (or (not or-null) (rows? or-null))
     `(for (each ,(expr-datum x) ,@(if or-null (list `(or ,(rows-datum or-null))) '())) ,(rows-datum body))]
    [(rows-for (iter-repeat (? list? xs)) body) `(for (repeat ,@(map expr-datum xs)) ,(rows-datum body))]
    [(rows-product (? list? rs)) `(product ,@(map rows-datum rs))]
    [(rows-union (? list? bs)) `(union ,@(map rows-datum bs))]
    [_ (escape r)]))
(define (column-datum c)
  (match c
    [(row-column (? symbol? n) x #f) `(,n ,(expr-datum x))]
    [(row-column (? symbol? n) x #t) `(,n ,(expr-datum x) collection)]
    [_ (escape c)]))

;; ---- a map's body (fhir/ir/map) ---------------------------------------------------------------------
;; map-datum : MapBody -> S-expression
(define (map-datum b)
  (match b
    [(map-body (? list? gs) (? list? cs))
     `(map (groups ,@(map group-datum gs)) (constants ,@(map constant-datum cs)))]
    [_ (escape b)]))
(define (constant-datum c)
  (match c [(map-constant n s) `(constant ,(raw n) ,(site-datum s))] [_ (escape c)]))
;; origin : Any -> (listof S-expression)   the origin clause, none for #f
(define (origin o) (if o (list `(origin ,o)) '()))
;; at-loc : Loc S-expression -> S-expression
(define (at-loc l form) (if l `(at ,(loc-datum l) ,form) form))
(define (group-datum g)
  (match g
    [(map-group n (? list? ps) ext (? list? fl) (? list? rs) o l)
     (at-loc l `(group ,(raw n) (params ,@(map param-datum ps)) (extends ,(raw ext)) (flags ,@(map raw fl))
                       (rules ,@(map rule-datum rs)) ,@(origin o)))]
    [_ (escape g)]))
(define (param-datum p)
  (match p [(map-param m n d t) `(param ,(raw m) ,(raw n) ,(raw d) ,(raw t))] [_ (escape p)]))
(define (rule-datum r)
  (match r
    [(map-rule lab (? list? ss) (? list? ts) (? list? cs) (? list? ns) (? boolean? imp) o l)
     (at-loc l `(rule ,(raw lab) (sources ,@(map source-datum ss)) (targets ,@(map target-datum ts))
                      (calls ,@(map call-datum cs)) (nested ,@(map rule-datum ns))
                      ,@(if imp '(implicit) '()) ,@(origin o)))]
    [_ (escape r)]))
;; clause : Symbol Any (Any -> S-expression) -> (listof S-expression)   (name v'), none for #f
(define (clause name v [f raw]) (if v (list (list name (f v))) '()))
(define (source-datum s)
  (match s
    [(map-source c e ty mn mx d m v w ch lg o)
     `(source ,(ref-datum c) ,@(clause 'element e) ,@(clause 'type ty) ,@(clause 'min mn) ,@(clause 'max mx)
              ,@(clause 'default d site-datum) ,@(clause 'mode m) ,@(clause 'as v) ,@(clause 'where w site-datum)
              ,@(clause 'check ch site-datum) ,@(clause 'log lg site-datum) ,@(origin o))]
    [_ (escape s)]))
(define (target-datum t)
  (match t
    [(map-target c st tr v sh o) #:when (and (or (not st) (list? st)) (or (not sh) (pair? sh)))
     `(target ,(if c (ref-datum c) #f) ,@(if st (list `(steps ,@(map raw st))) '())
              ,@(clause '= tr transform-datum) ,@(clause 'as v)
              ,@(if sh (list `(share ,(raw (car sh)) ,(raw (cdr sh)))) '()) ,@(origin o))]
    [_ (escape t)]))
(define (transform-datum tr)
  (match tr
    [(map-op op (? list? as)) `(op ,(raw op) ,@(map arg-datum as))]
    [(map-evaluate r s) `(evaluate ,(ref-datum r) ,(site-datum s))]
    [_ (arg-datum tr)]))
(define (arg-datum a)
  (match a
    [(map-lit v) `(lit ,(raw v))]
    [(map-ref r) `(ref ,(ref-datum r))]
    [(map-eval s) `(eval ,(site-datum s))]
    [_ (escape a)]))
(define (ref-datum r)
  (match r
    [(map-ref-name n #t) `(bound ,(raw n))]
    [(map-ref-name n #f) `(unbound ,(raw n))]
    [_ (escape r)]))
(define (call-datum c)
  (match c
    [(map-call n g (? list? as) o) `(call ,(raw n) ,(raw g) (args ,@(map arg-datum as)) ,@(origin o))]
    [_ (escape c)]))
(define (site-datum s)
  (match s
    [(map-site p (? list? hs) o) `(site (heads ,@(map raw hs)) ,(program-datum p) ,@(origin o))]
    [_ (escape s)]))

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

;; the complete mode: every field written (the law, text read back, is read.rkt's test)
(module+ test
  (check-equal? (ir->datum (expr-program '($this) 'Any (ir-lit 1 'Any #f))) '(expr-program ($this) Any (lit 1 Any)))
  (check-equal? (ir->datum (ir-lit (lit-quantity (lit-decimal "5.0") "mg") (ty-system 'Quantity) (ir-loc "a" 1 2 2 3)))
                '(at (loc "a" 1 2 2 3) (lit (quantity (decimal "5.0") "mg") (system Quantity))))
  (check-equal? (ir->datum (ir-var '$this '(1 . 0) #f)) '(var $this 1 0))
  (check-equal? (ir->datum (ir-lit 1.5 'Any #f)) '(lit (#:datum 1.5) Any) "what has no form is escaped")
  (check-equal? (ir->datum (ir-unit 4 'R5 (ir-lit 1 'Any #f))) '(ir-unit 4 R5 (#:datum #s(ir-lit 1 Any #f))))
  (check-true (escape? (escape 'x)))
  (check-equal? (ir->text (expr-program '() 'Any (ir-lit 'empty 'Any #f))) "(expr-program () Any (lit 'empty Any))\n")
  ;; brief is what it was
  (check-equal? (ir->string (ir-lit 1 'Any #f)) "(lit 1)")
  (check-equal? (ir->string (ir-lit 1 'Any #f) #:mode 'complete) "(lit 1 Any)"))
