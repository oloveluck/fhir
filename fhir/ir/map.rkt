#lang racket/base

;;; ir/map.rkt — a map-program's body (docs/core-ir.md 3.3, phase 4): what a StructureMap is once
;;; it is to be RUN. The FHIR Mapping Language lowers into it (fml/ir/lower.rkt).
;;;
;;; ir/ast declares the form `(map-program Groups)`; this module says what its field holds, and
;;; verifies it (errors as values, as ir/check: `verify-map` answers Problems and raises nothing).
;;; A map builds a target from a source: its rules are LOOPS over what each source selects (with
;;; a `where` filter, a `check`, a list mode, a cardinality, a default), and their targets are
;;; operations on the target being BUILT (an element made — appended when it repeats — set,
;;; created, shared between rules); a rule calls groups (`then g(a, b)`) and nests rules.
;;; What each part MEANS (when a source is read, how a value is coerced into its element, which
;;; error is said where) is the language's: its back ends (fml/ir/tree, fml/ir/closure) are the
;;; definition, held to fml's own engine. This module says the SHAPE, and what a verifier can
;;; decide from it.
;;;
;;; A MapBody (a map-program's field) is (map-body Groups Constants):
;;;   Groups    : (listof MapGroup)   the entry group first; a group is named by its INDEX here
;;;                                   (the first of a name, in the map's order then its imports')
;;;   Constants : (listof MapConstant)
;;; A MapConstant is (map-constant Name Site): `let Name = expression;` (Name a String)
;;; A MapGroup is (map-group Name Params Extends Flags Rules Origin Loc):
;;;   Name    : String
;;;   Params  : (listof MapParam)
;;;   Extends : Index | #f            the parent group, run first (#f: none, or one outside the program)
;;;   Flags   : (listof String)       "types" / "type+": the group answers implicit copies by the
;;;                                   types of its parameters
;;;   Rules   : (listof MapRule)
;;; A MapParam is (map-param Mode Name Declared Type): Mode 'source | 'target; Name a String;
;;;   Declared the type as written (String) or #f; Type the Symbol it resolved to, or #f
;;; A MapRule is (map-rule Label Sources Targets Calls Nested Implicit? Origin Loc):
;;;   Label     : String              how a message names the rule
;;;   Sources   : (non-empty-listof MapSource)   nested loops, each binding its variable
;;;   Targets   : (listof MapTarget)  run in order, each seeing the variables those before it bound
;;;   Calls     : (listof MapCall)    then the dependent group calls
;;;   Nested    : (listof MapRule)    then the nested rules
;;;   Implicit? : Boolean             the simple form `src.x -> tgt.x`: the source value is carried over
;;; A MapSource is (map-source Context Element Type Min Max Default Mode Variable Where Check Log Origin):
;;;   Context : Ref                   the variable read
;;;   Element : String | #f           the element read (#f: the context itself)
;;;   Type    : String | #f           only the values of this type
;;;   Min     : Natural | #f          Max: String ("1", "*") | #f   the count read, held to them
;;;   Default : Site | #f             the value when there is none
;;;   Mode    : 'first | 'not_first | 'last | 'not_last | 'only_one | #f
;;;   Variable: String | #f           the name each value is bound to
;;;   Where, Check, Log : Site | #f
;;; A MapTarget is (map-target Context Steps Transform Variable Share Origin):
;;;   Context  : Ref | #f             the target variable written into (#f: a bare transform, its
;;;                                   value bound to Variable)
;;;   Steps    : (listof String) | #f the element path, a step to a name (#f: the context itself)
;;;   Transform: #f | Arg | (map-op OpId (Arg …)) | (map-evaluate Ref Site)
;;;   Variable : String | #f          the name the element made (or the bare value) is bound to
;;;   Share    : #f | (cons 'id String) | (cons 'element String)   one element shared by the rules
;;;                                   that name the same key
;;; An Arg is one of: (map-lit JSON) | (map-ref Ref) | (map-eval Site)
;;; A Ref is (map-ref-name Name Bound?): Name a String; Bound? says the name is bound where it
;;;   stands (a parameter, a constant, a variable an enclosing source or an earlier target binds).
;;;   An unbound one is the language's error when it is reached, not the verifier's: a program is
;;;   made of every map that parses.
;;; A MapCall is (map-call Name Group Args Origin): Group the callee's Index, or #f (an error when
;;;   it runs); Args (listof Arg)
;;; An OpId is a Symbol naming one of the language's transforms (fml.create, fml.c, fml.qty …).
;;; A Site is (map-site Program Heads Origin): a FHIRPath expression, lowered by FHIRPath's own
;;;   lowering (an expr-program, verified by the caller's `#:verify-site`) with the heads of its
;;;   paths that are variables where it stands made externals; Heads (listof String) the names it
;;;   can read from the scope (its paths' heads and the externals it names that are bound where it
;;;   stands).
;;; An Origin is the language's own node a part was lowered from (opaque here): what the
;;; language's records and messages name (fml's `validate-result` reads its targets by identity).
;;; A Loc is ir/ast's.

(require racket/contract racket/list racket/match racket/string
         "ast.rkt" (only-in "check.rkt" problem problem? problem-where problem-message))

(provide (struct-out map-body) (struct-out map-constant) (struct-out map-group) (struct-out map-param)
         (struct-out map-rule) (struct-out map-source) (struct-out map-target) (struct-out map-call)
         (struct-out map-op) (struct-out map-evaluate) (struct-out map-lit) (struct-out map-ref)
         (struct-out map-eval) (struct-out map-ref-name) (struct-out map-site)
         list-modes
         (contract-out
          [verify-map   (->* (any/c) (#:verify-site (or/c #f (-> any/c list?))) (listof problem?))]
          [map-sites    (-> map-body? list?)]
          [map->sexp    (-> any/c any/c)]))

(struct map-body     (groups constants)                                    #:prefab)
(struct map-constant (name site)                                           #:prefab)
(struct map-group    (name params extends flags rules origin loc)          #:prefab)
(struct map-param    (mode name declared type)                             #:prefab)
(struct map-rule     (label sources targets calls nested implicit? origin loc) #:prefab)
(struct map-source   (context element type min max default mode variable where check log origin) #:prefab)
(struct map-target   (context steps transform variable share origin)        #:prefab)
(struct map-call     (name group args origin)                              #:prefab)
(struct map-op       (op args)                                             #:prefab)
(struct map-evaluate (ref site)                                            #:prefab)
(struct map-lit      (value)                                               #:prefab)
(struct map-ref      (ref)                                                 #:prefab)
(struct map-eval     (site)                                                #:prefab)
(struct map-ref-name (name bound?)                                         #:prefab)
(struct map-site     (program heads origin)                                #:prefab)

;; list-modes : the list modes a source may have
(define list-modes '(first not_first last not_last only_one))

;; ---- verification ----------------------------------------------------------------------------
;; verify-map : Any [#:verify-site (Program -> (listof Problem))] -> (listof Problem)
;; the body is a MapBody of well-formed parts; every group index is in range and a call names the
;; group its Name names (the first of that name) with as many arguments as it has parameters, or
;; none (#f) when no group has the name; every Ref's Bound? is what the scope says (a parameter, a
;; constant, an enclosing source's or an earlier target's variable); every Loc well formed; every
;; Site's program verified by `verify-site` (the language's: its dialect, its steps)
(define (verify-map body #:verify-site [verify-site #f])
  (match body
    [(map-body groups constants)
     (cond
       [(not (and (list? groups) (andmap map-group? groups))) (list (problem '(groups) "the groups are a list of map-group"))]
       [(not (and (list? constants) (andmap map-constant? constants))) (list (problem '(constants) "the constants are a list of map-constant"))]
       [else
        (define names (for/list ([c (in-list constants)]) (map-constant-name c)))
        (append
         (for*/list ([(c i) (in-indexed constants)]
                     [p (in-list (if (string? (map-constant-name c))
                                     (site-problems (map-constant-site c) verify-site names)
                                     (list (problem '() "a constant is named by a string"))))])
           (at (list 'constants i) p))
         (for*/list ([(g i) (in-indexed groups)] [p (in-list (group-problems g groups names verify-site))])
           (at (list 'groups i) p)))])]
    [_ (list (problem '() "not a map-body"))]))

;; at : Where Problem -> Problem   the problem placed below `where`
(define (at where p) (problem (append where (problem-where p)) (problem-message p)))
(define (one where msg) (list (problem where msg)))

;; group-problems : MapGroup (listof MapGroup) (listof String) VerifySite -> (listof Problem)
(define (group-problems g groups constants verify-site)
  (match g
    [(map-group name params extends flags rules _ loc)
     (append
      (if (string? name) '() (one '(name) "a group is named by a string"))
      (if (and (list? params) (andmap param-ok? params)) '() (one '(params) "params are map-param of mode source or target, named by strings"))
      (if (or (not extends) (index-in? extends groups)) '() (one '(extends) "extends names no group of the program"))
      (if (and (list? flags) (andmap string? flags)) '() (one '(flags) "flags are strings"))
      (if (loc-well-formed? loc) '() (one '(loc) "a malformed Loc"))
      (if (and (list? rules) (andmap map-rule? rules))
          (let ([scope (append (if (list? params) (filter-map (lambda (p) (and (map-param? p) (map-param-name p))) params) '()) constants)])
            (for*/list ([(r i) (in-indexed rules)] [p (in-list (rule-problems r scope groups verify-site))])
              (at (list 'rules i) p)))
          (one '(rules) "rules are a list of map-rule")))]))

(define (param-ok? p)
  (and (map-param? p) (memq (map-param-mode p) '(source target)) (string? (map-param-name p))
       (or (not (map-param-declared p)) (string? (map-param-declared p)))
       (or (not (map-param-type p)) (symbol? (map-param-type p)))))
(define (index-in? i xs) (and (exact-nonnegative-integer? i) (< i (length xs))))

;; rule-problems : MapRule (listof String) Groups VerifySite -> (listof Problem)   `scope`: the names
;; bound where the rule stands
(define (rule-problems r scope groups verify-site)
  (match r
    [(map-rule label sources targets calls nested implicit? _ loc)
     (cond
       [(not (string? label)) (one '(label) "a rule's label is a string")]
       [(not (and (pair? sources) (list? sources) (andmap map-source? sources))) (one '(sources) "a rule has one source or more")]
       [(not (and (list? targets) (andmap map-target? targets))) (one '(targets) "targets are a list of map-target")]
       [(not (and (list? calls) (andmap map-call? calls))) (one '(calls) "calls are a list of map-call")]
       [(not (and (list? nested) (andmap map-rule? nested))) (one '(nested) "nested rules are a list of map-rule")]
       [(not (boolean? implicit?)) (one '(implicit?) "implicit? is a boolean")]
       [(not (loc-well-formed? loc)) (one '(loc) "a malformed Loc")]
       [else
        ;; the sources bind their variables in order; the targets theirs, in order
        (define-values (after-sources ps-of-sources)
          (for/fold ([sc scope] [ps '()]) ([(s i) (in-indexed sources)])
            (values (if (map-source-variable s) (cons (map-source-variable s) sc) sc)
                    (append ps (map (lambda (p) (at (list 'sources i) p)) (source-problems s sc verify-site))))))
        (define-values (after-targets ps-of-targets)
          (for/fold ([sc after-sources] [ps '()]) ([(t i) (in-indexed targets)])
            (values (if (map-target-variable t) (cons (map-target-variable t) sc) sc)
                    (append ps (map (lambda (p) (at (list 'targets i) p)) (target-problems t sc verify-site))))))
        (append ps-of-sources ps-of-targets
                (for*/list ([(c i) (in-indexed calls)] [p (in-list (call-problems c after-targets groups verify-site))])
                  (at (list 'calls i) p))
                (for*/list ([(n i) (in-indexed nested)] [p (in-list (rule-problems n after-targets groups verify-site))])
                  (at (list 'nested i) p)))])]))

;; source-problems : MapSource (listof String) VerifySite -> (listof Problem)   `scope` includes the
;; variables the sources before it bound (a `where` sees the source's own variable too)
(define (source-problems s scope verify-site)
  (match s
    [(map-source context element type min max default mode variable where check log _)
     (define own (if (string? variable) (cons variable scope) scope))
     (append
      (ref-problems context scope '(context))
      (if (or (not element) (string? element)) '() (one '(element) "an element is a string"))
      (if (or (not type) (string? type)) '() (one '(type) "a type is a string"))
      (if (or (not min) (exact-nonnegative-integer? min)) '() (one '(min) "min is a natural"))
      (if (or (not max) (string? max)) '() (one '(max) "max is a string"))
      (if (or (not mode) (memq mode list-modes)) '() (one '(mode) (format "a list mode is one of ~a" list-modes)))
      (if (or (not variable) (string? variable)) '() (one '(variable) "a variable is a string"))
      (optional-site default '(default) verify-site scope)
      (optional-site where '(where) verify-site own)
      (optional-site check '(check) verify-site own)
      (optional-site log '(log) verify-site own))]))

(define (optional-site s where verify-site scope)
  (if s (map (lambda (p) (at where p)) (site-problems s verify-site scope)) '()))

;; target-problems : MapTarget (listof String) VerifySite -> (listof Problem)
(define (target-problems t scope verify-site)
  (match t
    [(map-target context steps transform variable share _)
     (append
      (if context (ref-problems context scope '(context)) '())
      (if (or (not steps) (and (pair? steps) (list? steps) (andmap (lambda (x) (and (string? x) (positive? (string-length x)))) steps)))
          '()
          (one '(steps) "steps are a non-empty list of names"))
      (if (and (not context) steps) (one '(steps) "a bare transform has no element") '())
      (if (or (not variable) (string? variable)) '() (one '(variable) "a variable is a string"))
      (if (or (not share) (and (pair? share) (memq (car share) '(id element)) (string? (cdr share)))) '()
          (one '(share) "a share key is (id . String) or (element . String)"))
      (match transform
        [#f '()]
        [(map-op op args) (if (symbol? op)
                              (args-problems args scope verify-site '(transform))
                              (one '(transform op) "an OpId is a symbol"))]
        [(map-evaluate ref site) (append (ref-problems ref scope '(transform ref))
                                         (map (lambda (p) (at '(transform site) p)) (site-problems site verify-site scope)))]
        [arg (map (lambda (p) (at '(transform) p)) (arg-problems arg scope verify-site))]))]))

;; call-problems : MapCall (listof String) Groups VerifySite -> (listof Problem)
(define (call-problems c scope groups verify-site)
  (match c
    [(map-call name group args _)
     (define named (for/first ([(g i) (in-indexed groups)] #:when (equal? (map-group-name g) name)) i))
     (append
      (cond [(not (string? name)) (one '(name) "a call names its group by a string")]
            [(not (equal? group named))
             (one '(group) (format "the call of ~a names group ~a, where its name names ~a" name group named))]
            [(and group (not (= (length args) (length (map-group-params (list-ref groups group))))))
             ;; a call with another number of arguments is the language's error when it runs: kept
             '()]
            [else '()])
      (if (list? args) (args-problems args scope verify-site '(args)) (one '(args) "args are a list")))]))

(define (args-problems args scope verify-site where)
  (if (list? args)
      (for*/list ([(a i) (in-indexed args)] [p (in-list (arg-problems a scope verify-site))])
        (at (append where (list i)) p))
      (one where "arguments are a list")))

;; arg-problems : Arg (listof String) VerifySite -> (listof Problem)
(define (arg-problems a scope verify-site)
  (match a
    [(map-lit v) (if (jsonish? v) '() (one '(value) "a literal is a JSON value"))]
    [(map-ref ref) (ref-problems ref scope '(ref))]
    [(map-eval site) (map (lambda (p) (at '(site) p)) (site-problems site verify-site scope))]
    [_ (one '() "an argument is a map-lit, map-ref or map-eval")]))

(define (jsonish? v) (or (string? v) (boolean? v) (number? v) (eq? v 'null)))

;; ref-problems : Ref (listof String) Where -> (listof Problem)   Bound? is what the scope says
(define (ref-problems ref scope where)
  (match ref
    [(map-ref-name name bound?)
     (cond [(not (string? name)) (one where "a reference names a string")]
           [(not (eq? bound? (and (member name scope) #t)))
            (one where (format "~a is ~a here, the reference says ~a" name (if (member name scope) "bound" "unbound")
                               (if bound? "bound" "unbound")))]
           [else '()])]
    [_ (one where "a reference is a map-ref-name")]))

;; site-problems : Site VerifySite -> (listof Problem)
(define (site-problems s verify-site [scope #f])
  (match s
    [(map-site program heads _)
     (append (cond [(not (and (list? heads) (andmap string? heads))) (one '(heads) "heads are strings")]
                   [(and scope (for/first ([h (in-list heads)] #:unless (member h scope)) h))
                    => (lambda (h) (one '(heads) (format "~a is not bound where the site stands" h)))]
                   [else '()])
             (cond [(not (expr-program? program)) (one '(program) "a site's program is an expr-program")]
                   [verify-site (map (lambda (p) (at '(program) p)) (verify-site program))]
                   [else '()]))]
    [_ (one '() "a site is a map-site")]))

;; in-indexed : list -> sequence of (values item index)
(define (in-indexed xs) (in-parallel (in-list xs) (in-naturals)))

;; map-sites : MapBody -> (listof Site)   every site of the program, in order
(define (map-sites body)
  (define (arg-sites a) (match a [(map-eval s) (list s)] [_ '()]))
  (define (rule-sites r)
    (append (append-map (lambda (s) (filter values (list (map-source-default s) (map-source-where s) (map-source-check s) (map-source-log s))))
                        (map-rule-sources r))
            (append-map (lambda (t) (match (map-target-transform t)
                                      [(map-op _ args) (append-map arg-sites args)]
                                      [(map-evaluate _ s) (list s)]
                                      [#f '()]
                                      [a (arg-sites a)]))
                        (map-rule-targets r))
            (append-map (lambda (c) (append-map arg-sites (map-call-args c))) (map-rule-calls r))
            (append-map rule-sites (map-rule-nested r))))
  (append (map map-constant-site (map-body-constants body))
          (append-map (lambda (g) (append-map rule-sites (map-group-rules g))) (map-body-groups body))))

;; ---- printing ---------------------------------------------------------------------------------
;; map->sexp : MapBody | part -> S-expression   the program as a reader reads it, origins and
;; sites' programs left out (a site printed as its heads): what a person reads
(define (map->sexp x)
  (match x
    [(map-body gs cs) `(map ,@(map map->sexp cs) ,@(map map->sexp gs))]
    [(map-constant n s) `(let ,n ,(map->sexp s))]
    [(map-group n ps ext fl rs _ _) `(group ,n ,(map map->sexp ps) ,@(if ext `((extends ,ext)) '()) ,@(if (pair? fl) `((flags ,@fl)) '())
                                            ,@(map map->sexp rs))]
    [(map-param m n d t) `(,m ,n ,@(if d (list d) '()))]
    [(map-rule l ss ts cs ns imp _ _)
     `(rule ,l ,@(map map->sexp ss) ,@(if (pair? ts) `((-> ,@(map map->sexp ts))) '())
            ,@(if (pair? cs) `((then ,@(map map->sexp cs))) '()) ,@(map map->sexp ns) ,@(if imp '(implicit) '()))]
    [(map-source c e ty mn mx d m v w ch lg _)
     `(each ,(map->sexp c) ,@(if e (list e) '())
            ,@(filter values (list (and ty `(type ,ty)) (and (or mn mx) `(card ,mn ,mx)) (and d `(default ,(map->sexp d)))
                                   (and m `(mode ,m)) (and v `(as ,v)) (and w `(where ,(map->sexp w)))
                                   (and ch `(check ,(map->sexp ch))) (and lg `(log ,(map->sexp lg))))))]
    [(map-target c st tr v sh _)
     `(target ,(if c (map->sexp c) '_) ,@(if st (list (string-join st ".")) '())
              ,@(if tr `((= ,(map->sexp tr))) '()) ,@(if v `((as ,v)) '()) ,@(if sh `((share ,(cdr sh))) '()))]
    [(map-call n g as _) `(call ,n ,g ,@(map map->sexp as))]
    [(map-op op as) `(,op ,@(map map->sexp as))]
    [(map-evaluate r s) `(evaluate ,(map->sexp r) ,(map->sexp s))]
    [(map-lit v) v]
    [(map-ref r) (map->sexp r)]
    [(map-eval s) (map->sexp s)]
    [(map-ref-name n b) (if b (string->symbol n) `(unbound ,n))]
    [(map-site _ hs _) `(fhirpath ,@hs)]
    [_ x]))

(module+ test
  (require rackunit)
  (define site (map-site (expr-program '($this) 'Any (ir-lit 1 (ty-system 'Integer) #f)) '("a") 'origin))
  (define (ref n [b #t]) (map-ref-name n b))
  (define rule
    (map-rule "r" (list (map-source (ref "src") "a" #f #f #f #f #f "a" site #f #f #f))
              (list (map-target (ref "tgt") '("a") (map-ref (ref "a")) "t" #f #f)
                    (map-target (ref "t") '("b") (map-op 'fml.c (list (map-lit "s") (map-eval site))) #f '(element . "t.b") #f))
              (list (map-call "g" 1 (list (map-ref (ref "a")) (map-ref (ref "t"))) #f))
              (list (map-rule "n" (list (map-source (ref "a") #f #f #f #f #f #f #f #f #f #f #f))
                              (list (map-target (ref "t") '("c") #f #f #f #f)) '() '() #t #f (ir-loc "m" 3 1 9 4)))
              #f #f #f))
  (define body (map-body (list (map-group "main" (list (map-param 'source "src" "QR" 'QuestionnaireResponse) (map-param 'target "tgt" #f #f))
                                          #f '() (list rule) #f #f)
                               (map-group "g" (list (map-param 'source "s" #f #f) (map-param 'target "t" #f #f)) #f '("types") '() #f #f))
                         (list (map-constant "k" (struct-copy map-site site [heads '()])))))
  (check-equal? (verify-map body) '())
  (check-equal? (length (map-sites body)) 3)
  ;; a reference the scope does not bind, said to be bound
  (define bad (struct-copy map-body body
                           [groups (list (struct-copy map-group (car (map-body-groups body))
                                                      [rules (list (struct-copy map-rule rule [sources (list (map-source (ref "nope") #f #f #f #f #f #f #f #f #f #f #f))]))])
                                         (cadr (map-body-groups body)))]))
  (check-match (verify-map bad) (list (problem '(groups 0 rules 0 sources 0 context) _) _ ...))
  ;; a call that names the wrong group, a list mode that is none, a malformed Loc
  (define (with-rule r) (map-body (list (map-group "main" '() #f '() (list r) #f #f) (map-group "g" '() #f '() '() #f #f)) '()))
  (check-equal? (map problem-where (verify-map (with-rule (map-rule "r" (list (map-source (ref "x" #f) #f #f #f #f #f 'sometimes #f #f #f #f #f)) '()
                                                                    (list (map-call "g" 0 '() #f)) '() #f #f (ir-loc "m" 0 1 1 1)))))
                '((groups 0 rules 0 loc)))
  (check-equal? (map problem-where (verify-map (with-rule (map-rule "r" (list (map-source (ref "x" #f) #f #f #f #f #f 'sometimes #f #f #f #f #f)) '()
                                                                    (list (map-call "g" 0 '() #f)) '() #f #f #f))))
                '((groups 0 rules 0 sources 0 mode) (groups 0 rules 0 calls 0 group)))
  ;; a site's program verified by the caller's procedure
  (check-equal? (map problem-where (verify-map body #:verify-site (lambda (p) (list (problem '(expr) "no")))))
                '((constants 0 program expr) (groups 0 rules 0 sources 0 where program expr)
                  (groups 0 rules 0 targets 1 transform 1 site program expr)))
  (check-equal? (car (map->sexp body)) 'map)
  ;; a site that reads a name not bound where it stands
  (check-equal? (map problem-where (verify-map (map-body '() (list (map-constant "k" site)))))
                '((constants 0 heads))))
