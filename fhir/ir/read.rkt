#lang racket/base

;;; ir/read.rkt — the IR's text read back: the complete form fhir/ir/print writes (`ir->text`,
;;; `ir->datum`; its header states the grammar) as the IR structs of fhir/ir/ast, fhir/ir/map and
;;; fhir/ir/library (docs/core-ir.md 3.6).
;;;
;;; THE LAW, held by the tests of every language that lowers into the IR: for every program p,
;;; (text->ir (ir->text p)) is p (equal?), and for the canonical text t, (ir->text (text->ir t)) is t.
;;;
;;; What the reader checks is the GRAMMAR: every form is one the grammar has, with as many parts as
;;; it takes, of the kinds it takes (a name a symbol, a slot two integers, a literal one of the
;;; literal forms, a type one of the type forms …). A text that is no IR is refused at the part that
;;; is wrong, as a positioned diagnostic (fhir/diagnostic: lang 'ir, phase 'parse). What the
;;; grammar cannot see — a name bound nowhere, an operation the catalogue lacks, its arity, a field
;;; the type lacks — is the VERIFIER's (fhir/ir/check `verify`, with what a language asks): the
;;; reader answers, beside the program, its PLACES, where each part stands in the text, so a
;;; verifier's Problem (whose Where is the path to the node, from the program down) is placed at the
;;; node's line and column (`place-of`).
;;; To be written by hand, the reader takes two things the canonical text does not write: `(lit V)`
;;; is `(lit V Any)`, and a var without a slot is one (`ir/address` gives the slots).
;;;
;;; A Places is (hash Where -> srcloc): every node the reader made, by the path check.rkt, map.rkt
;;; and library.rkt name it with (a field name, an index: (expr operands 0), (groups 1 rules 0 …)).

(require racket/contract racket/match racket/list racket/port
         "ast.rkt" "map.rkt" "library.rkt"
         (only-in fhir/diagnostic diagnostic loc raise-diagnostic exn:fail:diagnostic? exn:fail:diagnostic-diagnostic))

(provide (contract-out
          [datum->ir  (-> any/c any/c)]
          [syntax->ir (-> syntax? (values any/c hash?))]
          [text->ir   (->* (string?) (#:source any/c) any/c)]
          [read-ir    (->* (input-port?) (#:source any/c) (values any/c hash?))]
          [place-of   (-> hash? list? (or/c #f srcloc?))]))

;; ---- entry points -----------------------------------------------------------------------------
;; datum->ir : S-expression -> IR   no places
(define (datum->ir d) (let-values ([(x _) (syntax->ir (datum->syntax #f d))]) x))

;; syntax->ir : Syntax -> (values IR Places)   a unit, a program, or any part of one (by its head)
(define (syntax->ir stx)
  (define places (make-hash))
  (define x (parameterize ([current-places places]) (top stx)))
  (values x places))

;; text->ir : String [#:source Any] -> IR   the one form the text holds
(define (text->ir text #:source [source #f])
  (let-values ([(x _) (read-ir (open-input-string text) #:source source)]) x))

;; read-ir : Input-Port [#:source Any] -> (values IR Places)   the one form the port holds
(define (read-ir in #:source [source #f])
  (port-count-lines! in)
  (define stx (read-one in source))
  (syntax->ir stx))

;; read-one : Input-Port Any -> Syntax   exactly one form, refused as a positioned diagnostic
(define (read-one in source)
  (define (read-it)
    (with-handlers ([exn:fail:read? (lambda (e) (refuse #f (exn-message e) (first-srcloc e source)))])
      (read-syntax source in)))
  (define stx (read-it))
  (when (eof-object? stx) (refuse #f "the text holds no IR form" (srcloc source 1 0 1 0)))
  (define more (read-it))
  (unless (eof-object? more) (refuse more "the text holds one IR form, and this is a second" #f))
  stx)
(define (first-srcloc e source)
  (define ls (if (exn:srclocs? e) ((exn:srclocs-accessor e) e) '()))
  (if (pair? ls) (car ls) (srcloc source 1 0 1 0)))

;; place-of : Places Where -> srcloc | #f   where the node a Where names stands: the longest leading
;; part of the Where the reader made a node for
(define (place-of places where)
  (let loop ([w where])
    (cond [(hash-ref places w #f) => values]
          [(null? w) #f]
          [else (loop (drop-right w 1))])))

;; ---- errors and places --------------------------------------------------------------------------
(define current-places (make-parameter #f))

;; stx-srcloc : Syntax -> srcloc
(define (stx-srcloc stx)
  (srcloc (syntax-source stx) (syntax-line stx) (syntax-column stx) (syntax-position stx) (syntax-span stx)))

;; here! : Syntax At -> Void   the node made from stx placed at the path `at` (reversed)
(define (here! stx at)
  (define p (current-places))
  (when p (hash-set! p (reverse at) (stx-srcloc stx))))

;; refuse : Syntax|#f String [srcloc|#f] -> !   the reader's error, at the part that is wrong
(define (refuse stx msg [where #f])
  (define s (or where (and stx (stx-srcloc stx))))
  (raise-diagnostic
   (diagnostic 'ir 'parse 'error msg
               (and s (srcloc-line s)
                    (loc (let ([src (srcloc-source s)]) (if (path? src) (path->string src) src))
                         (srcloc-line s) (add1 (or (srcloc-column s) 0)) (srcloc-position s) (or (srcloc-span s) 0))))))

;; shown : Syntax -> String   a part as written, cut at 60 characters
(define (shown stx)
  (define t (format "~s" (syntax->datum stx)))
  (if (> (string-length t) 60) (string-append (substring t 0 57) "...") t))

;; ---- reading forms ------------------------------------------------------------------------------
;; parts : Syntax -> (listof Syntax) | #f   a list form's parts
(define (parts stx) (syntax->list stx))
;; head : Syntax -> Symbol | Keyword | #f
(define (head stx)
  (define ps (parts stx))
  (and ps (pair? ps) (let ([h (syntax-e (car ps))]) (and (or (symbol? h) (keyword? h)) h))))
;; escaped? : Syntax -> Boolean   (#:datum V)
(define (escaped? stx)
  (define ps (parts stx))
  (and ps (= (length ps) 2) (eq? (syntax-e (car ps)) '#:datum)))
(define (escaped stx) (syntax->datum (cadr (parts stx))))

;; args : Syntax Symbol (Natural|(cons Natural Natural)) String -> (listof Syntax)   a form's parts
;; after its head, refused when there are not as many as `n` says ((cons min max), max #f: any)
(define (args stx n what)
  (define as (cdr (parts stx)))
  (define-values (lo hi) (if (pair? n) (values (car n) (cdr n)) (values n n)))
  (unless (and (>= (length as) lo) (or (not hi) (<= (length as) hi)))
    (refuse stx (format "~a: ~a" what (cond [(not hi) (format "at least ~a parts after `~a`" lo (head stx))]
                                             [(= lo hi) (format "~a part~a after `~a`" lo (if (= lo 1) "" "s") (head stx))]
                                             [else (format "~a to ~a parts after `~a`" lo hi (head stx))]))))
  as)

;; raw : Syntax -> Any   an atom as it is, or the escape's value
(define (raw stx)
  (cond [(escaped? stx) (escaped stx)]
        [else (define d (syntax->datum stx))
              (if (or (pair? d) (null? d) (vector? d) (keyword? d))
                  (refuse stx (format "an atom (a string, number, boolean or symbol) or (#:datum …), not ~a" (shown stx)))
                  d)]))
;; sym : Syntax String -> Symbol
(define (sym stx what)
  (define d (syntax-e stx))
  (if (symbol? d) d (refuse stx (format "~a is a name (a symbol), not ~a" what (shown stx)))))
(define (int stx what)
  (define d (syntax-e stx))
  (if (exact-integer? d) d (refuse stx (format "~a is an integer, not ~a" what (shown stx)))))
(define (str stx what)
  (define d (syntax-e stx))
  (if (string? d) d (refuse stx (format "~a is a string, not ~a" what (shown stx)))))
(define (syms stx what)
  (define ps (parts stx))
  (unless ps (refuse stx (format "~a are a list of names, not ~a" what (shown stx))))
  (for/list ([p (in-list ps)]) (sym p what)))
;; tagged : Syntax Symbol -> (listof Syntax)   the parts of (tag …), refused when the head is another
(define (tagged stx tag)
  (unless (eq? (head stx) tag) (refuse stx (format "expected (~a …), not ~a" tag (shown stx))))
  (cdr (parts stx)))

;; ---- units and programs -------------------------------------------------------------------------
;; top : Syntax -> IR   by its head
(define (top stx)
  (case (head stx)
    [(ir-unit)
     (define as (args stx 3 "a unit"))
     (here! (car as) '(version unit))   ; where a reader that refuses the version or release says so
     (here! (cadr as) '(release unit))
     (ir-unit (raw (car as)) (raw (cadr as)) (program (caddr as) '()))]
    [(expr-program row-program map-program library-program check-program membership-program) (program stx '())]
    [(columns null-row for product union) (rows stx '())]
    [(map) (read-map-body stx '())]
    [(field choice dyn children descendants) (step stx)]
    [(#:datum) (escaped stx)]
    [else (if (memq (head stx) expr-heads) (expr stx '()) (refuse stx (format "no IR form begins so: ~a" (shown stx))))]))

;; program : Syntax At -> Program
(define (program stx at)
  (here! stx at)
  (case (head stx)
    [(#:datum) (escaped stx)]
    [(expr-program)
     (define as (args stx 3 "an expr-program"))
     (expr-program (syms (car as) "the params") (type (cadr as)) (expr (caddr as) (cons 'expr at)))]
    [(row-program)
     (define as (args stx 4 "a row-program"))
     (row-program (syms (car as) "the params") (type (cadr as))
                  (for/list ([w (in-list (tagged (caddr as) 'where))] [i (in-naturals)]) (expr w (list* i 'wheres at)))
                  (rows (cadddr as) (cons 'rows at)))]
    [(map-program) (map-program (read-map-body (car (args stx 1 "a map-program")) at))]
    [(library-program)
     (define as (args stx 3 "a library-program"))
     (library-program
      (for/list ([d (in-list (tagged (car as) 'defs))] [i (in-naturals)])
        (here! d (list* i 'defs at))
        (define ds (tagged d 'def))
        (unless (= (length ds) 2) (refuse d "a def: a name and an Expr"))
        (lib-def (raw (car ds)) (expr (cadr ds) (list* 'expr i 'defs at))))
      (for/list ([f (in-list (tagged (cadr as) 'functions))] [i (in-naturals)])
        (here! f (list* i 'functions at))
        (define fs (tagged f 'function))
        (unless (= (length fs) 3) (refuse f "a function: a name, its operands and a body (an Expr or external)"))
        (define ops (if (escaped? (cadr fs)) (escaped (cadr fs))
                        (map raw (or (parts (cadr fs)) (refuse (cadr fs) "a function's operands are a list")))))
        (lib-function (raw (car fs)) ops
                      (if (eq? (syntax-e (caddr fs)) 'external) 'external (expr (caddr fs) (list* 'body i 'functions at)))))
      (for/list ([q (in-list (tagged (caddr as) 'params))] [i (in-naturals)])
        (here! q (list* i 'params at))
        (define qs (tagged q 'param))
        (unless (<= 1 (length qs) 2) (refuse q "a param: a name and, perhaps, its default (an Expr)"))
        (lib-param (raw (car qs)) (and (pair? (cdr qs)) (expr (cadr qs) (list* 'default i 'params at))))))]
    [(check-program) (apply check-program (map raw (args stx 2 "a check-program")))]
    [(membership-program) (apply membership-program (map raw (args stx 1 "a membership-program")))]
    [else (refuse stx (format "a program (expr-program, row-program, map-program, library-program …), not ~a" (shown stx)))]))

;; ---- expressions --------------------------------------------------------------------------------
(define expr-heads '(at lit var ext let nav call lazy-call if each sort aggregate query retrieve new))

;; expr : Syntax At -> Expr
(define (expr stx at)
  (cond
    [(escaped? stx) (here! stx at) (escaped stx)]
    [(eq? (head stx) 'at)
     (define as (args stx 2 "a node with its place"))
     (define l (loc-of (car as)))
     (form (cadr as) at l)]
    [else (form stx at #f)]))

;; form : Syntax At Loc -> Expr   the node, its Loc given
(define (form stx at l)
  (here! stx at)
  (define (sub s name) (expr s (cons name at)))
  (define (subs ss name) (for/list ([s (in-list ss)] [i (in-naturals)]) (expr s (list* i name at))))
  (case (head stx)
    [(lit) (define as (args stx '(1 . 2) "a literal"))
           (ir-lit (literal (car as)) (if (pair? (cdr as)) (type (cadr as)) 'Any) l)]
    [(var) (define as (args stx '(1 . 3) "a var"))
           (match as
             [(list n) (ir-var (sym n "a var") #f l)]
             [(list n d i) (ir-var (sym n "a var") (cons (int d "a slot's depth") (int i "a slot's index")) l)]
             [_ (refuse stx "a var: (var Name) or (var Name Depth Index)")])]
    [(ext) (ir-ext (sym (car (args stx 1 "an ext")) "an ext") l)]
    [(let) (define as (args stx 2 "a let"))
           (define bs (or (parts (car as)) (refuse (car as) "a let's bindings are ((Name Expr) …)")))
           (ir-let (for/list ([b (in-list bs)] [i (in-naturals)])
                     (define nb (parts b))
                     (unless (and nb (= (length nb) 2)) (refuse b "a binding is (Name Expr)"))
                     (list (sym (car nb) "a binding") (expr (cadr nb) (list* i 'bindings at))))
                   (sub (cadr as) 'body) l)]
    [(nav) (define as (args stx 2 "a nav"))
           (ir-nav (sub (car as) 'source) (step (cadr as)) l)]
    [(call lazy-call)
     (define as (args stx '(1 . #f) (format "a ~a" (head stx))))
     ((if (eq? (head stx) 'call) ir-call ir-lazy-call) (sym (car as) "an operation") (subs (cdr as) 'operands) l)]
    [(if) (define as (args stx 3 "an if"))
          (ir-if (sub (car as) 'test) (sub (cadr as) 'then) (sub (caddr as) 'else) l)]
    [(each) (define as (args stx 4 "an each"))
            (ir-each (sym (car as) "an each's kind") (sub (cadr as) 'source) (sym (caddr as) "an each's item") (sub (cadddr as) 'body) l)]
    [(sort) (define as (args stx '(1 . #f) "a sort"))
            (ir-sort (sub (car as) 'source)
                     (for/list ([k (in-list (cdr as))] [i (in-naturals)])
                       (define kp (parts k))
                       (unless (and kp (= (length kp) 2)) (refuse k "a sort key is (Expr asc|desc)"))
                       (cons (expr (car kp) (list* i 'keys at)) (sym (cadr kp) "a sort key's direction")))
                     l)]
    [(aggregate) (define as (args stx '(3 . 4) "an aggregate"))
                 (ir-aggregate (sub (car as) 'source) (sym (cadr as) "an aggregate's accumulator") (sub (caddr as) 'body)
                               (and (pair? (cdddr as)) (sub (cadddr as) 'init)) l)]
    [(query) (define as (args stx 5 "a query"))
             (apply ir-query (append (for/list ([a (in-list as)]) (any a at)) (list l)))]
    [(retrieve) (define as (args stx 4 "a retrieve"))
                (apply ir-retrieve (append (for/list ([a (in-list as)]) (any a at)) (list l)))]
    [(new) (define as (args stx '(1 . #f) "a new"))
           (ir-new (type (car as))
                   (for/list ([f (in-list (cdr as))] [i (in-naturals)])
                     (define fp (parts f))
                     (unless (and fp (= (length fp) 2)) (refuse f "a new's field is (Name Expr)"))
                     (cons (sym (car fp) "a field") (expr (cadr fp) (list* i 'fields at))))
                   l)]
    [else (refuse stx (format "an Expr (lit, var, ext, let, nav, call, lazy-call, if, each, sort, aggregate, new …), not ~a" (shown stx)))]))

;; any : Syntax At -> Any   an Expr, or the escape's value (a query's fields)
(define (any stx at) (if (escaped? stx) (escaped stx) (expr stx at)))

;; literal : Syntax -> Literal
(define (literal stx)
  (define d (syntax-e stx))
  (cond
    [(or (exact-integer? d) (string? d) (boolean? d)) d]
    [(escaped? stx) (escaped stx)]
    [else
     (define (text) (str (car (args stx 1 (format "a ~a literal" (head stx)))) "its text"))
     (case (head stx)
       [(quote) (sym (car (args stx 1 "a symbol literal")) "a symbol literal")]
       [(decimal) (lit-decimal (text))]
       [(long) (lit-long (text))]
       [(date) (lit-date (text))]
       [(datetime) (lit-datetime (text))]
       [(time) (lit-time (text))]
       [(quantity) (define as (args stx 2 "a quantity"))
                   (define n (literal (car as)))
                   (unless (or (exact-integer? n) (lit-decimal? n)) (refuse (car as) "a quantity's number is an integer or (decimal …)"))
                   (lit-quantity n (str (cadr as) "a quantity's unit"))]
       [else (refuse stx (format "a literal (an integer, a string, #t, #f, 'symbol, (decimal …), (long …), (quantity …), (date …), (datetime …), (time …)), not ~a" (shown stx)))])]))

;; type : Syntax -> Type
(define (type stx)
  (define d (syntax-e stx))
  (cond
    [(symbol? d) d]
    [(escaped? stx) (escaped stx)]
    [else
     (define (of) (type (car (args stx 1 (format "a ~a type" (head stx))))))
     (case (head stx)
       [(fhir) (match (args stx '(1 . 2) "a FHIR type")
                 [(list n) (ty-fhir #f (sym n "a FHIR type"))]
                 [(list r n) (ty-fhir (sym r "a release") (sym n "a FHIR type"))])]
       [(system) (ty-system (sym (car (args stx 1 "a System type")) "a System type"))]
       [(coll) (ty-coll (of))] [(opt) (ty-opt (of))] [(list) (ty-list (of))] [(interval) (ty-interval (of))]
       [(tuple) (ty-tuple (for/list ([e (in-list (args stx '(0 . #f) "a tuple type"))])
                            (define ep (parts e))
                            (unless (and ep (= (length ep) 2)) (refuse e "a tuple's element is (Name Type)"))
                            (cons (sym (car ep) "a tuple's element") (type (cadr ep)))))]
       [(choice) (ty-choice (map type (args stx '(0 . #f) "a choice type")))]
       [else (refuse stx (format "a Type (Any, a name, (fhir …), (system …), (coll …), (opt …), (list …), (interval …), (tuple …), (choice …)), not ~a" (shown stx)))])]))

;; step : Syntax -> Step
(define (step stx)
  (if (escaped? stx)
      (escaped stx)
      (case (head stx)
        [(field) (match (args stx '(2 . 3) "a field step")
                   [(list k t) (step-field (sym k "a field") #f (sym t "a field's type"))]
                   [(list k m t) (unless (eq? (syntax-e m) 'many) (refuse m "a repeating field is (field Key many Type)"))
                                 (step-field (sym k "a field") #t (sym t "a field's type"))])]
        [(choice) (define as (args stx 3 "a choice step"))
                  (step-choice (sym (car as) "a choice") (sym (cadr as) "a choice's type") (syms (caddr as) "a choice's keys"))]
        [(dyn) (step-dyn (sym (car (args stx 1 "a dyn step")) "a dyn step"))]
        [(children) (args stx 0 "a children step") (step-children)]
        [(descendants) (args stx 0 "a descendants step") (step-descendants)]
        [else (refuse stx (format "a Step ((field …), (choice …), (dyn …), (children), (descendants)), not ~a" (shown stx)))])))

;; loc-of : Syntax -> Loc
(define (loc-of stx)
  (cond
    [(escaped? stx) (escaped stx)]
    [else
     (case (head stx)
       [(loc) (define as (args stx 5 "a loc"))
              (define src (let ([s (car as)])
                            (if (eq? (head s) 'quote) (sym (car (args s 1 "a source")) "a source") (raw s))))
              (apply ir-loc src (map raw (cdr as)))]
       [(fused) (ir-fused (map loc-of (args stx '(0 . #f) "a fused loc")))]
       [else (refuse stx (format "a Loc ((loc Source Line Column Position Span) or (fused Loc …)), not ~a" (shown stx)))])]))

;; ---- a view's rows ------------------------------------------------------------------------------
;; rows : Syntax At -> Rows
(define (rows stx at)
  (here! stx at)
  (define (columns cs) (for/list ([c (in-list cs)] [i (in-naturals)]) (column c (list* i 'columns at))))
  (case (head stx)
    [(#:datum) (escaped stx)]
    [(columns) (rows-columns (columns (args stx '(0 . #f) "columns")))]
    [(null-row) (rows-null (columns (args stx '(0 . #f) "a null row")))]
    [(for) (define as (args stx 2 "a for"))
           (define it (car as))
           (rows-for
            (case (head it)
              [(each) (define es (args it '(1 . 2) "an each iteration"))
                      (iter-each (expr (car es) (cons 'iteration at))
                                 (and (pair? (cdr es))
                                      (let ([o (tagged (cadr es) 'or)])
                                        (unless (= (length o) 1) (refuse (cadr es) "(or Rows)"))
                                        (rows (car o) (list* 'or-null 'iteration at)))))]
              [(repeat) (iter-repeat (for/list ([x (in-list (args it '(0 . #f) "a repeat iteration"))] [i (in-naturals)])
                                       (expr x (list* i 'iteration at))))]
              [(#:datum) (escaped it)]
              [else (refuse it (format "an iteration ((each …) or (repeat …)), not ~a" (shown it)))])
            (rows (cadr as) (cons 'rows at)))]
    [(product) (rows-product (for/list ([r (in-list (args stx '(0 . #f) "a product"))] [i (in-naturals)]) (rows r (list* i 'parts at))))]
    [(union) (rows-union (for/list ([r (in-list (args stx '(0 . #f) "a union"))] [i (in-naturals)]) (rows r (list* i 'branches at))))]
    [else (refuse stx (format "a Rows (columns, null-row, for, product, union), not ~a" (shown stx)))]))

;; column : Syntax At -> Column
(define (column stx at)
  (here! stx at)
  (cond
    [(escaped? stx) (escaped stx)]
    [else
     (define ps (parts stx))
     (unless (and ps (<= 2 (length ps) 3)) (refuse stx "a column is (Name Expr) or (Name Expr collection)"))
     (when (and (= (length ps) 3) (not (eq? (syntax-e (caddr ps)) 'collection))) (refuse (caddr ps) "a collection column ends in `collection`"))
     (row-column (sym (car ps) "a column") (expr (cadr ps) (cons 'expr at)) (= (length ps) 3))]))

;; ---- a map's body -------------------------------------------------------------------------------
;; clauses : (listof Syntax) -> (hash Symbol -> Syntax)   optional clauses by their heads, each once
(define (clauses ss allowed)
  (for/fold ([h (hasheq)]) ([s (in-list ss)])
    (define k (or (head s) (and (symbol? (syntax-e s)) (syntax-e s))))
    (cond [(not (memq k allowed)) (refuse s (format "one of the clauses ~a, not ~a" allowed (shown s)))]
          [(hash-ref h k #f) (refuse s (format "the clause `~a` is written twice" k))]
          [else (hash-set h k s)])))
;; one-of : Hash Symbol (Syntax -> Any) -> Any   a clause's one part read, #f when absent
(define (one-of h k f)
  (define s (hash-ref h k #f))
  (and s (let ([ps (cdr (parts s))])
           (unless (= (length ps) 1) (refuse s (format "(~a …) holds one part" k)))
           (f (car ps)))))
(define (origin-of h)
  (define s (hash-ref h 'origin #f))
  (and s (let ([ps (cdr (parts s))])
           (unless (= (length ps) 1) (refuse s "(origin …) holds one part"))
           (syntax->datum (car ps)))))

;; with-loc : Syntax At (Syntax Loc -> X) -> X   (at Loc F) or F
(define (with-loc stx at k)
  (if (eq? (head stx) 'at)
      (let ([as (args stx 2 "a part with its place")]) (here! stx at) (k (cadr as) (loc-of (car as))))
      (k stx #f)))

;; read-map-body : Syntax At -> MapBody
(define (read-map-body stx at)
  (here! stx at)
  (if (escaped? stx)
      (escaped stx)
      (let ([as (tagged stx 'map)])
        (unless (= (length as) 2) (refuse stx "a map: (map (groups …) (constants …))"))
        (map-body (for/list ([g (in-list (tagged (car as) 'groups))] [i (in-naturals)]) (group g (list* i 'groups at)))
                   (for/list ([c (in-list (tagged (cadr as) 'constants))] [i (in-naturals)]) (constant c (list* i 'constants at)))))))

(define (constant stx at)
  (here! stx at)
  (if (escaped? stx) (escaped stx)
      (let ([as (tagged stx 'constant)])
        (unless (= (length as) 2) (refuse stx "a constant: (constant Name Site)"))
        (map-constant (raw (car as)) (site (cadr as) at)))))

(define (group stx at)
  (here! stx at)
  (if (escaped? stx) (escaped stx)
      (with-loc stx at
        (lambda (g l)
          (define as (tagged g 'group))
          (unless (>= (length as) 5) (refuse g "a group: (group Name (params …) (extends …) (flags …) (rules …) [(origin …)])"))
          (define h (clauses (drop as 5) '(origin)))
          (map-group (raw (car as))
                     (for/list ([p (in-list (tagged (list-ref as 1) 'params))]) (param p))
                     (let ([e (tagged (list-ref as 2) 'extends)]) (unless (= (length e) 1) (refuse (list-ref as 2) "(extends Index|#f)")) (raw (car e)))
                     (map raw (tagged (list-ref as 3) 'flags))
                     (for/list ([r (in-list (tagged (list-ref as 4) 'rules))] [i (in-naturals)]) (rule r (list* i 'rules at)))
                     (origin-of h) l)))))

(define (param stx)
  (if (escaped? stx) (escaped stx)
      (let ([as (tagged stx 'param)])
        (unless (= (length as) 4) (refuse stx "a param: (param Mode Name Declared Type)"))
        (apply map-param (map raw as)))))

(define (rule stx at)
  (here! stx at)
  (if (escaped? stx) (escaped stx)
      (with-loc stx at
        (lambda (r l)
          (define as (tagged r 'rule))
          (unless (>= (length as) 5) (refuse r "a rule: (rule Label (sources …) (targets …) (calls …) (nested …) [implicit] [(origin …)])"))
          (define h (clauses (drop as 5) '(implicit origin)))
          (map-rule (raw (car as))
                    (for/list ([s (in-list (tagged (list-ref as 1) 'sources))] [i (in-naturals)]) (source s (list* i 'sources at)))
                    (for/list ([t (in-list (tagged (list-ref as 2) 'targets))] [i (in-naturals)]) (target t (list* i 'targets at)))
                    (for/list ([c (in-list (tagged (list-ref as 3) 'calls))] [i (in-naturals)]) (map-call* c (list* i 'calls at)))
                    (for/list ([n (in-list (tagged (list-ref as 4) 'nested))] [i (in-naturals)]) (rule n (list* i 'nested at)))
                    (and (hash-ref h 'implicit #f) #t) (origin-of h) l)))))

(define (source stx at)
  (here! stx at)
  (if (escaped? stx) (escaped stx)
      (let* ([as (tagged stx 'source)]
             [_ (when (null? as) (refuse stx "a source: (source Ref …)"))]
             [h (clauses (cdr as) '(element type min max default mode as where check log origin))]
             [s (lambda (k) (one-of h k (lambda (x) (site x (cons k at)))))])
        (map-source (ref (car as) (cons 'context at)) (one-of h 'element raw) (one-of h 'type raw) (one-of h 'min raw)
                    (one-of h 'max raw) (s 'default) (one-of h 'mode raw) (one-of h 'as raw)
                    (s 'where) (s 'check) (s 'log) (origin-of h)))))

(define (target stx at)
  (here! stx at)
  (if (escaped? stx) (escaped stx)
      (let* ([as (tagged stx 'target)]
             [_ (when (null? as) (refuse stx "a target: (target Ref|#f …)"))]
             [h (clauses (cdr as) '(steps = as share origin))])
        (map-target (if (eq? (syntax-e (car as)) #f) #f (ref (car as) (cons 'context at)))
                    (let ([s (hash-ref h 'steps #f)]) (and s (map raw (cdr (parts s)))))
                    (one-of h '= (lambda (x) (transform x (cons 'transform at))))
                    (one-of h 'as raw)
                    (let ([s (hash-ref h 'share #f)])
                      (and s (let ([ps (cdr (parts s))])
                               (unless (= (length ps) 2) (refuse s "(share Kind Key)"))
                               (cons (raw (car ps)) (raw (cadr ps))))))
                    (origin-of h)))))

;; transform : Syntax At -> Transform
(define (transform stx at)
  (here! stx at)
  (case (head stx)
    [(op) (define as (args stx '(1 . #f) "an op"))
          (map-op (raw (car as)) (for/list ([a (in-list (cdr as))] [i (in-naturals)]) (arg a (cons i at))))]
    [(evaluate) (define as (args stx 2 "an evaluate"))
                (map-evaluate (ref (car as) (cons 'ref at)) (site (cadr as) (cons 'site at)))]
    [else (arg stx at)]))

;; arg : Syntax At -> Arg
(define (arg stx at)
  (here! stx at)
  (case (head stx)
    [(#:datum) (escaped stx)]
    [(lit) (map-lit (raw (car (args stx 1 "a literal argument"))))]
    [(ref) (map-ref (ref (car (args stx 1 "a reference argument")) (cons 'ref at)))]
    [(eval) (map-eval (site (car (args stx 1 "an expression argument")) (cons 'site at)))]
    [else (refuse stx (format "an argument ((lit …), (ref …), (eval …)), not ~a" (shown stx)))]))

;; ref : Syntax At -> Ref
(define (ref stx at)
  (here! stx at)
  (case (head stx)
    [(#:datum) (escaped stx)]
    [(bound) (map-ref-name (raw (car (args stx 1 "a bound reference"))) #t)]
    [(unbound) (map-ref-name (raw (car (args stx 1 "an unbound reference"))) #f)]
    [else (refuse stx (format "a reference ((bound Name) or (unbound Name)), not ~a" (shown stx)))]))

(define (map-call* stx at)
  (here! stx at)
  (if (escaped? stx) (escaped stx)
      (let ([as (tagged stx 'call)])
        (unless (>= (length as) 3) (refuse stx "a call: (call Name Group (args …) [(origin …)])"))
        (define h (clauses (drop as 3) '(origin)))
        (map-call (raw (car as)) (raw (cadr as))
                  (for/list ([a (in-list (tagged (caddr as) 'args))] [i (in-naturals)]) (arg a (list* i 'args at)))
                  (origin-of h)))))

;; site : Syntax At -> Site
(define (site stx at)
  (here! stx at)
  (if (escaped? stx) (escaped stx)
      (let ([as (tagged stx 'site)])
        (unless (>= (length as) 2) (refuse stx "a site: (site (heads …) Program [(origin …)])"))
        (define h (clauses (drop as 2) '(origin)))
        (map-site (program (cadr as) (cons 'program at)) (map raw (tagged (car as) 'heads)) (origin-of h)))))

(module+ test
  (require rackunit (only-in "print.rkt" ir->text ir->datum)
           (only-in fhir/diagnostic diagnostic-message diagnostic-loc loc-line loc-column))
  ;; the law, on programs that hold every form: read(print(p)) = p, print(read(t)) = t
  (define (law p)
    (define t (ir->text p))
    (check-equal? (text->ir t) p t)
    (check-equal? (ir->text (text->ir t)) t))
  (define l1 (ir-loc "a.fhirpath" 1 5 5 10))
  (define l2 (ir-fused (list (ir-loc "a" 1 1 1 2) (ir-loc 'sym 1 9 9 3))))
  (define p
    (expr-program '($focus $this $index $total) (ty-coll (ty-fhir 'R4 'Patient))
                  (ir-let (list (list 'a (ir-lit (lit-decimal "1.50") (ty-system 'Decimal) l1))
                                (list 'b (ir-lit (lit-quantity (lit-decimal "5.0") "mg") 'Any l2)))
                          (ir-if (ir-call 'fp.is-true (list (ir-var 'a '(0 . 0) #f)) #f)
                                 (ir-each 'filter (ir-nav (ir-var '$focus '(1 . 0) #f) (step-field 'name #t 'Patient) #f) '$this
                                          (ir-call 'fp.is-true (list (ir-nav (ir-var '$this #f #f) (step-choice 'value 'Observation '(valueQuantity valueString)) #f)) #f) l1)
                                 (ir-sort (ir-lazy-call 'fp.iif (list (ir-ext 'resource #f) (ir-lit 'empty 'Any #f)) #f)
                                          (list (cons (ir-nav (ir-var '$this #f #f) (step-dyn 'x) #f) 'desc)) #f)
                                 #f)
                          #f)))
  (law p)
  (law (expr-program '() 'Any (ir-aggregate (ir-lit 1 (ty-tuple (list (cons 'a (ty-list (ty-system 'Integer))))) #f) '$total
                                            (ir-new (ty-fhir #f 'Coding) (list (cons 'code (ir-lit "x" 'Any #f))) #f)
                                            (ir-lit (lit-date "2014-01") (ty-choice (list (ty-opt 'Any) (ty-interval 'Quantity))) #f) #f)))
  (law (expr-program '() 'Any (ir-call 'x (list (ir-lit (lit-long "7") 'Any #f) (ir-lit (lit-datetime "2014-01-01T00:00Z") 'Any #f)
                                                (ir-lit (lit-time "12:00") 'Any #f) (ir-lit #f 'Any #f) (ir-lit 'Quantity 'Any #f)
                                                (ir-nav (ir-ext 'r #f) (step-children) #f) (ir-nav (ir-ext 'r #f) (step-descendants) #f)
                                                (ir-aggregate (ir-ext 'r #f) 'acc (ir-ext 'r #f) #f #f))
                                       #f)))
  ;; what the grammar has no form for is escaped, and comes back as it was
  (law (expr-program '() 'Any (ir-call 'x (list (ir-lit 1.5 'Any #f) (ir-lit (vector 1 2) (ty-system 'Nope) #f)
                                                (ir-query 'a (list (ir-lit 1 'Any #f)) #f "w" (ir-lit 2 'Any #f) #f)
                                                (ir-retrieve 'Observation "code" #f #f #f))
                                       (ir-loc #f 2 3 4 5))))
  (law (ir-unit ir-version 'R4 (membership-program (vector 'not 'a 'table))))
  ;; a view's rows
  (define v (ir-var '$focus '(0 . 0) #f))
  (law (row-program '($focus) 'Patient (list v)
                    (rows-product (list (rows-columns (list (row-column 'a v #f)))
                                        (rows-for (iter-each v (rows-null (list (row-column 'b v #t)))) (rows-columns (list (row-column 'b v #t))))
                                        (rows-for (iter-each v #f) (rows-columns '()))
                                        (rows-for (iter-repeat (list v v)) (rows-union (list (rows-columns '()) (rows-null '()))))))))
  ;; a map's body, origins and all
  (define site (map-site (expr-program '($this) 'Any (ir-lit 1 (ty-system 'Integer) #f)) '("a") '#s(fml-literal 1)))
  (define (ref n [b #t]) (map-ref-name n b))
  (define rule
    (map-rule "r" (list (map-source (ref "src") "a" "string" 1 "*" site 'first "a" site site site '#s(origin src)))
              (list (map-target (ref "tgt") '("a" "b") (map-ref (ref "a")) "t" #f #f)
                    (map-target (ref "t") '("b") (map-op 'fml.c (list (map-lit "s") (map-lit 'null) (map-eval site))) #f '(element . "t.b") 'o)
                    (map-target #f #f (map-evaluate (ref "x" #f) site) "v" '(id . "k") #f))
              (list (map-call "g" 1 (list (map-ref (ref "a")) (map-ref (ref "t"))) '(origin call)))
              (list (map-rule "n" (list (map-source (ref "a") #f #f #f #f #f #f #f #f #f #f #f))
                              (list (map-target (ref "t") '("c") #f #f #f #f)) '() '() #t #f (ir-loc "m" 3 1 9 4)))
              #f #f #f))
  (law (map-program (map-body (list (map-group "main" (list (map-param 'source "src" "QR" 'QuestionnaireResponse) (map-param 'target "tgt" #f #f))
                                               #f '() (list rule) '#s(g 1) (ir-loc "m.map" 1 1 1 4))
                                    (map-group "g" '() 0 '("types") '() #f #f))
                              (list (map-constant "k" site)))))
  ;; a library
  (law (library-program (list (lib-def "A" (ir-lit 1 'Any #f)))
                        (list (lib-function "F" '("x") (ir-var 'x #f #f)) (lib-function "G" '() 'external))
                        (list (lib-param "P" #f) (lib-param "Q" (ir-lit 3 'Any #f)))))
  ;; written by hand: a literal's type Any, a var without its slot
  (check-equal? (text->ir "(expr-program ($this) Any (call fp.op.+ (lit 1) (var $this)))")
                (expr-program '($this) 'Any (ir-call 'fp.op.+ (list (ir-lit 1 'Any #f) (ir-var '$this #f #f)) #f)))
  ;; places: each node at its line and column, by the path the verifier names it with
  (define-values (q places) (read-ir (open-input-string "(expr-program ($this) Any\n  (call fp.op.+\n    (lit 1)\n    (nav (var x) (dyn a))))")))
  (check-equal? (srcloc-line (place-of places '(expr operands 1 source))) 4)
  (check-equal? (srcloc-column (place-of places '(expr operands 1 source))) 9)
  (check-equal? (srcloc-line (place-of places '(expr operands 0))) 3)
  (check-equal? (srcloc-line (place-of places '(expr operands 1 nothing here))) 4 "the longest known part")
  ;; a text that is no IR: refused at the part that is wrong
  (define (refusal text)
    (with-handlers ([exn:fail:diagnostic? (lambda (e) (define d (exn:fail:diagnostic-diagnostic e))
                                           (list (loc-line (diagnostic-loc d)) (loc-column (diagnostic-loc d)) (diagnostic-message d)))])
      (text->ir text) 'read))
  (check-equal? (refusal "(expr-program () Any\n  (lit 1.5))")
                '(2 8 "a literal (an integer, a string, #t, #f, 'symbol, (decimal …), (long …), (quantity …), (date …), (datetime …), (time …)), not 1.5"))
  (check-equal? (refusal "(expr-program () Any (nav (lit 1) (feld a T)))")
                '(1 35 "a Step ((field …), (choice …), (dyn …), (children), (descendants)), not (feld a T)"))
  (check-equal? (refusal "(expr-program () Any (if (lit 1) (lit 2)))") '(1 22 "an if: 3 parts after `if`"))
  (check-equal? (refusal "(expr-program () Any (lit 1)) (lit 2)") '(1 31 "the text holds one IR form, and this is a second"))
  (check-equal? (first (refusal "(expr-program () Any (lit 1)")) 1))
