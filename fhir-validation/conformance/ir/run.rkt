#lang racket/base

;;; conformance/ir/run.rkt — check-programs run (docs/core-ir.md phase 5, stages 1 and 2).
;;;
;;; Two back ends, one semantics, as FHIRPath's and the mapping language's:
;;;   'tree     the reference: the program read as data at every object and value it checks
;;;   'closure  staged (the default): the program compiled once to closures, every decision the
;;;             program fixes taken when compiling, the closure doing only the data's part
;;; Both are the walker's walk (conformance/validate.rkt `walk/walker`, `child-issues`,
;;; `present-child-issues`, `value-issues`, `invariant-issues`), rule for rule and in the same
;;; order, over what lower.rkt read once from the index. What they read besides their arguments
;;; is the walker's state, kept as it keeps it: the place (an issue is placed where the walk is
;;; when it is made: `at-place` around each value as the walker does), the binding in force
;;; (`current-binding`, set around a value's checks as `within-binding` sets it), and what the
;;; rules themselves read (the root node, the contained ids, the scope of references, whether
;;; bindings are decided or codes left to a profile). Bindings, slicing, a datatype's profile, a
;;; choice's slice by type and everything inside a complex value are the walker's rules, called.
;;;
;;; Loading this module sets validate.rkt's hooks. It is the route a process takes once it has walked
;;; its first thousand objects (validate.rkt's tier; FHIR_VALIDATE_ENGINE=ir takes it from the first,
;;; =walker never — or the parameter `current-validate-engine`). FHIR_VALIDATE_IR=tree picks the
;;; reference back end.
;;; A Program is made once per package context, index and path, verified (fhir/ir/checks) when it
;;; is made — a program that does not verify is a fault of the lowering — and made again when
;;; the type registry changes.

(require racket/contract racket/list
         fhir/ir/ast fhir/ir/checks
         (only-in fhir/sd/sd-index context-memo)
         (only-in fhir/model/registry type-registry-generation)
         (only-in fhirpath/parser/parse parse-fhirpath)
         (only-in (submod fhir/sd/element-index unchecked) child-elements index-by-id)
         (only-in fhir/model/node fhir? fhir-type fhir-ref)
         (only-in fhir/model/introspect full-field-specs)
         (only-in fhir/model/schema field-spec? field-spec-name field-spec-ftype)
         "lower.rkt"
         (submod fhir/conformance/validate rules))

(provide current-check-backend complex-children
         (contract-out
          [datatype-issues (-> string? any/c list?)]
          [object-issues (-> any/c string? any/c any/c boolean? list?)]
          [site-issues   (-> any/c any/c any/c (or/c #f string?) list?)]
          [object-program (-> any/c string? check-program?)]
          [sites-program  (-> any/c check-program?)]))

;; current-check-backend : parameter of 'closure | 'tree
(define current-check-backend
  (make-parameter (if (equal? (getenv "FHIR_VALIDATE_IR") "tree") 'tree 'closure)))

;; ---- the programs, kept --------------------------------------------------------------------
;; A Kept is (vector Program tree-runner closure-runner|#f): the closure is compiled when first run.
(define generation -1)
(define objects (context-memo make-weak-hasheq))   ; per context: Index -> (hash path -> Kept)
(define site-programs (context-memo make-weak-hasheq))   ; per context: Index -> Kept
(define (fresh!)
  (define now (type-registry-generation))
  (unless (eqv? now generation)
    (hash-clear! (objects)) (hash-clear! (site-programs))
    (set! generation now)))

;; verified : Program -> Program   (raises when the lowering made a program that does not verify)
(define (verified p)
  (define problems (verify-checks (check-program-checks p)))
  (if (null? problems)
      p
      (error 'check-program "the lowering made a program that does not verify: ~s" problems)))

;; kept-object : Index path -> Kept
(define (kept-object idx path)
  (fresh!)
  (define by-path (hash-ref! (objects) idx make-hash))
  (or (hash-ref by-path path #f)
      (let ([k (vector (verified (lower-object idx path)) #f)])
        (hash-set! by-path path k)
        k)))
;; kept-sites : Index -> Kept
(define (kept-sites idx)
  (fresh!)
  (or (hash-ref (site-programs) idx #f)
      (let ([k (vector (verified (lower-sites idx #:programs? #f)) #f)])
        (hash-set! (site-programs) idx k)
        k)))

;; object-program : Index path -> Program   ;  sites-program : Index -> Program
(define (object-program idx path) (vector-ref (kept-object idx path) 0))
(define (sites-program idx) (vector-ref (kept-sites idx) 0))

;; object-issues : Index path jsexpr tx boolean -> (listof Issue)   the walk of one object
(define (object-issues idx path obj tx listed-only?)
  (define k (kept-object idx path))
  (case (current-check-backend)
    [(tree) (tree-object (vector-ref k 0) idx obj tx listed-only?)]
    [else ((or (vector-ref k 1) (let ([c (compile-object (vector-ref k 0) idx)]) (vector-set! k 1 c) c))
           obj tx listed-only?)]))

;; site-issues : Index node root location|#f -> (listof Issue)   the index's invariants on `focus`
;; (a resource, or a value of a datatype, or an extension); `loc` #f says each at its site's path,
;; else at `loc` and the site's relative path
(define (site-issues idx focus root loc)
  (define k (kept-sites idx))
  (case (current-check-backend)
    [(tree) (tree-sites (vector-ref k 0) focus root loc)]
    [else ((or (vector-ref k 1) (let ([c (compile-sites (vector-ref k 0))]) (vector-set! k 1 c) c))
           focus root loc)]))

;; ---- what both back ends share -----------------------------------------------------------------
;; value-rule : ValueCheck -> (Index ElementDef type-code loc value tx -> (listof Issue))   the
;; walker's rule a value check names
(define (value-rule name)
  (case name
    [(empty)            (lambda (idx ce tc loc v tx) (empty-object-issues loc v))]
    [(fixed-pattern)    (lambda (idx ce tc loc v tx) (fixed-pattern-issues* ce loc v))]
    [(range)            (lambda (idx ce tc loc v tx) (range-issues ce loc v))]
    [(primitive)        (lambda (idx ce tc loc v tx) (primitive-issues tc loc v))]
    [(ucum)             (lambda (idx ce tc loc v tx) (ucum-issues tc loc v))]
    [(unknown-code)     (lambda (idx ce tc loc v tx) (unknown-code-issues tc loc v))]
    [(binding)          (lambda (idx ce tc loc v tx) (binding-issues ce loc v tx))]
    [(reference-target) (lambda (idx ce tc loc v tx) (reference-target-issues ce tc loc v tx))]
    ;; a scalar holds nothing to walk into: the rule answers nothing for one
    [(recurse)          (lambda (idx ce tc loc v tx) (if (or (hash? v) (list? v)) (recurse-issues idx ce tc loc v tx) '()))]
    [else (error 'value-rule "no value check ~a" name)]))

;; binding-in-force : vs|#f type-code|#f tx Binding -> Binding   what `within-binding` sets: the
;; element's own value set; a Coding's enclosing one when it has none; else none
(define (binding-in-force vs tc tx saved)
  (cond [vs (cons vs tx)] [(equal? tc "Coding") saved] [else #f]))

;; where-of : location|#f string natural|#f -> location|#f   a value's place in the instance
(define (where-of at ks i)
  (and at (if i (string-append at "." ks "[" (number->string i) "]") (string-append at "." ks))))

;; extension-only : jsexpr CheckChild (key -> CheckVariant|#f) -> (listof jsexpr)   the `_name`
;; siblings of a choice's keys whose value is not there (a primitive given by its extensions)
(define (choice-extension-only obj variant-of)
  (for*/list ([k (in-list (hash-keys obj))]
              [n (in-value (symbol->string k))]
              #:when (and (> (string-length n) 1) (char=? (string-ref n 0) #\_))
              [base (in-value (string->symbol (substring n 1)))]
              #:when (and (not (hash-has-key? obj base)) (variant-of base)))
    (hash-ref obj k)))

;; type-slice-of? : CheckVariant ElementDef Index key -> boolean   a choice's slice by the type of
;; this key says more of the value: the lowering says so of a declared type's key; a choice that
;; declares none takes any key, and a slice by it is looked up when the key is met
(define (type-slice-of? var ce idx k)
  (if (check-variant-key var)
      (check-variant-type-slice? var)
      (let ([id (hash-ref ce 'id #f)])
        (and (check-child-any? var) (string? id) (index-by-id idx (format "~a:~a" id k)) #t))))
(define (check-child-any? var) (not (check-variant-type var)))

;; shape-test : base-max|#f -> (value -> boolean)   could `array-shape-issues` say anything of a
;; value of an element whose base maximum is this? (a list of one where one value belongs; one value
;; where a list belongs): when it cannot, the rule is not asked
(define (shape-test base-max)
  (define one? (equal? base-max "1"))
  (define repeats? (and (string? base-max) (or (equal? base-max "*") (let ([n (string->number base-max)]) (and n (> n 1))))))
  (cond [(not base-max) (lambda (v) #f)]
        [else (lambda (v) (if (list? v) (and one? (pair? v) (null? (cdr v))) repeats?))]))

;; count-of : (listof jsexpr) -> natural   the values a list of read properties holds
(define (count-of vs) (for/sum ([v (in-list vs)]) (length (instances-of v))))

;; variant-lookup : CheckChild -> (key -> CheckVariant | #f)
(define (variant-lookup c)
  (define table (for/hasheq ([v (in-list (check-child-variants c))]) (values (check-variant-key v) v)))
  (define any (check-child-any c))
  (define leaf (check-child-leaf c))
  (if any
      (lambda (k) (and (key-targets-leaf? leaf k) any))
      (lambda (k) (hash-ref table k #f))))

;; ---- the reference: the program read as data ------------------------------------------------
;; tree-object : Program Index jsexpr tx boolean -> (listof Issue)
(define (tree-object prog idx obj tx listed-only?)
  (define body (check-program-checks prog))
  (define path (check-object-path body))
  (cond
    [(not (hash? obj)) '()]
    [else
     (append
      (if (string? (hash-ref obj 'resourceType #f)) (append (resource-id-issues path obj) (contained-id-issues path obj)) '())
      (if listed-only? '() (unknown-element-issues path obj (child-elements idx path)))
      (append* (for/list ([c (in-list (check-object-children body))]) (tree-child c idx path obj tx))))]))

;; tree-child : CheckChild Index path jsexpr tx -> (listof Issue)   the walker's child-issues
(define (tree-child c idx path obj tx)
  (define ce (check-child-elem c))
  (define key (check-child-key c))
  (define ukey (check-child-ukey c))
  (define leaf (check-child-leaf c))
  (define loc (check-child-loc c))
  (define (sliced) (if (check-child-slices? c) (slice-issues idx path ce obj tx) '()))
  (cond
    [(and key (not (hash-has-key? obj key)) (not (hash-has-key? obj ukey)))
     (append (if (> (check-child-min c) 0) (cardinality-issues ce path leaf 0) '()) (sliced))]
    [else
     (define variant-of (if key (lambda (k) (and (eq? k key) (car (check-child-variants c)))) (variant-lookup c)))
     (define matched (if key
                         (if (hash-has-key? obj key) (list key) '())
                         (for/list ([k (in-list (hash-keys obj))] #:when (variant-of k)) k)))
     (define extension-only
       (if key
           (if (and (hash-has-key? obj ukey) (not (hash-has-key? obj key))) (list (hash-ref obj ukey)) '())
           (choice-extension-only obj variant-of)))
     (define present (+ (count-of (map (lambda (k) (hash-ref obj k)) matched)) (count-of extension-only)))
     (append
      (for/list ([k (in-list matched)] #:when (null? (hash-ref obj k))) (issue "error" "structure" loc "array cannot be empty"))
      (if (check-child-base-max c) (append-map (lambda (k) (array-shape-issues ce loc k (hash-ref obj k))) matched) '())
      (cardinality-issues ce path leaf present)
      (append-map (lambda (k) (tree-values (variant-of k) c idx k (hash-ref obj k) tx)) matched)
      (if (or (not key) (hash-has-key? obj ukey)) (primitive-element-issues idx ce path leaf ukey matched obj tx) '())
      (sliced))]))

;; tree-values : CheckVariant CheckChild Index key value tx -> (listof Issue)   each value of a key
(define (tree-values var c idx k v tx)
  (define ce (check-child-elem c))
  (define loc (check-child-loc c))
  (define tc (check-variant-type var))
  (define at (here))
  (define ks (symbol->string k))
  (define (placed x i)
    (define where (where-of at ks i))
    (define (checked)
      (append (let ([saved (thread-cell-ref current-binding)])
                (thread-cell-set! current-binding (binding-in-force (check-child-binding c) tc tx saved))
                (begin0 (append* (for/list ([name (in-list (check-variant-values var))]) ((value-rule name) idx ce tc loc x tx)))
                        (thread-cell-set! current-binding saved)))
              (if (type-slice-of? var ce idx k) (type-slice-issues idx ce k loc where x tx) '())
              (if (check-variant-profile? var) (datatype-profile-issues ce loc where x tx) '())))
    (if at (at-place loc where checked) (checked)))
  (if (list? v)
      (append* (for/list ([x (in-list v)] [i (in-naturals)]) (placed x i)))
      (placed v #f)))

;; tree-sites : Program node root location|#f -> (listof Issue)   the walker's invariant-issues
(define (tree-sites prog focus root loc)
  (append*
   (for/list ([s (in-list (check-sites-sites (check-program-checks prog)))])
     (define rel (check-site-rel s))
     (define path (site-path-at s loc))
     (define foci (focus-items rel focus))
     (append*
      (for/list ([inv (in-list (check-site-invariants s))])
        (define plan (constraint-plan (check-invariant-constraint inv)))
        (append* (for/list ([f (in-list foci)]) (check-planned plan f path root))))))))

;; site-path-at : CheckSite location|#f -> path   where a site's issues are said
(define (site-path-at s loc)
  (define rel (check-site-rel s))
  (cond [(not loc) (check-site-path s)] [(equal? rel "") loc] [else (string-append loc "." rel)]))

;; ---- staged: the program compiled to closures -----------------------------------------------
;; An ObjectRun is (jsexpr tx boolean -> (listof Issue)).
;; compile-object : Program Index -> ObjectRun
(define (compile-object prog idx)
  (define body (check-program-checks prog))
  (define path (check-object-path body))
  (define elems (map check-child-elem (check-object-children body)))
  (define runs (for/list ([c (in-list (check-object-children body))]) (compile-child c idx path)))
  (lambda (obj tx listed-only?)
    (cond
      [(not (hash? obj)) '()]
      [else
       (append
        (if (string? (hash-ref obj 'resourceType #f)) (append (resource-id-issues path obj) (contained-id-issues path obj)) '())
        (if listed-only? '() (unknown-element-issues path obj elems))
        (let each ([runs runs])
          (cond [(null? runs) '()]
                [else (define said ((car runs) obj tx))
                      (if (null? said) (each (cdr runs)) (append said (each (cdr runs))))])))])))

;; compile-child : CheckChild Index path -> (jsexpr tx -> (listof Issue))
(define (compile-child c idx path)
  (define ce (check-child-elem c))
  (define key (check-child-key c))
  (define ukey (check-child-ukey c))
  (define leaf (check-child-leaf c))
  (define loc (check-child-loc c))
  (define required? (> (check-child-min c) 0))
  (define sliced
    (if (check-child-slices? c) (lambda (obj tx) (slice-issues idx path ce obj tx)) (lambda (obj tx) '())))
  (define mis-shaped? (shape-test (check-child-base-max c)))
  (cond
    [key
     ;; an element that is no choice: one key, one variant
     (define values-of (compile-values (car (check-child-variants c)) c idx key))
     (lambda (obj tx)
       (define has-key? (hash-has-key? obj key))
       (define has-ukey? (hash-has-key? obj ukey))
       (cond
         [(and (not has-key?) (not has-ukey?))
          (if required? (append (cardinality-issues ce path leaf 0) (sliced obj tx)) (sliced obj tx))]
         [else
          (define v (and has-key? (hash-ref obj key)))
          (define present (+ (if has-key? (length (instances-of v)) 0)
                             (if (and has-ukey? (not has-key?)) (length (instances-of (hash-ref obj ukey))) 0)))
          (append
           (if (and has-key? (null? v)) (list (issue "error" "structure" loc "array cannot be empty")) '())
           (if (and has-key? (mis-shaped? v)) (array-shape-issues ce loc key v) '())
           (cardinality-issues ce path leaf present)
           (if has-key? (values-of v tx) '())
           (if has-ukey? (primitive-element-issues idx ce path leaf ukey (if has-key? (list key) '()) obj tx) '())
           (sliced obj tx))]))]
    [else
     ;; a choice: its keys found among the object's
     (define variant-of (variant-lookup c))
     (define runs (make-hasheq))   ; key -> values run, compiled when the key is first met
     (define (values-run k)
       (or (hash-ref runs k #f)
           (let ([r (compile-values (variant-of k) c idx k)]) (hash-set! runs k r) r)))
     (lambda (obj tx)
       (define matched (for/list ([k (in-list (hash-keys obj))] #:when (variant-of k)) k))
       (define extension-only (choice-extension-only obj variant-of))
       (define present (+ (count-of (map (lambda (k) (hash-ref obj k)) matched)) (count-of extension-only)))
       (append
        (for/list ([k (in-list matched)] #:when (null? (hash-ref obj k))) (issue "error" "structure" loc "array cannot be empty"))
        (append-map (lambda (k) (let ([v (hash-ref obj k)]) (if (mis-shaped? v) (array-shape-issues ce loc k v) '()))) matched)
        (cardinality-issues ce path leaf present)
        (append-map (lambda (k) ((values-run k) (hash-ref obj k) tx)) matched)
        (primitive-element-issues idx ce path leaf ukey matched obj tx)
        (sliced obj tx)))]))

;; compile-values : CheckVariant CheckChild Index key -> (value tx -> (listof Issue))   each value
;; of a key, placed, checked under the binding in force
(define (compile-values var c idx k)
  (define ce (check-child-elem c))
  (define loc (check-child-loc c))
  (define tc (check-variant-type var))
  (define vs (check-child-binding c))
  (define ks (symbol->string k))
  (define rules (for/list ([name (in-list (check-variant-values var))])
                  (case name
                    ;; primitive-issues, staged: the type is fixed, so is whether it is a canonical
                    [(primitive)
                     (define canonical? (equal? tc "canonical"))
                     (lambda (x tx)
                       (if (or (hash? x) (list? x))
                           '()
                           (let ([shape (json-shape-issue tc loc x)])
                             (if (pair? shape)
                                 shape
                                 (let ([lexical (lexical-issues tc loc x)])
                                   (if canonical? (append lexical (local-canonical-issues tc loc x)) lexical))))))]
                    [else (define r (value-rule name))
                          (lambda (x tx) (r idx ce tc loc x tx))])))
  (define (checks x tx)
    (let loop ([rules rules])
      (cond [(null? rules) '()]
            [else (define said ((car rules) x tx))
                  (if (null? said) (loop (cdr rules)) (append said (loop (cdr rules))))])))
  (define type-slice? (type-slice-of? var ce idx k))
  (define profile? (check-variant-profile? var))
  (define (placed x i tx at)
    (define where (where-of at ks i))
    (define (checked)
      (define saved (thread-cell-ref current-binding))
      (thread-cell-set! current-binding (binding-in-force vs tc tx saved))
      (define said (checks x tx))
      (thread-cell-set! current-binding saved)
      (append said
              (if type-slice? (type-slice-issues idx ce k loc where x tx) '())
              (if profile? (datatype-profile-issues ce loc where x tx) '())))
    (if at (at-place loc where checked) (checked)))
  (lambda (v tx)
    (define at (here))
    (if (list? v)
        (let loop ([v v] [i 0])
          (cond [(null? v) '()]
                [else (define said (placed (car v) i tx at))
                      (if (null? said) (loop (cdr v) (add1 i)) (append said (loop (cdr v) (add1 i))))]))
        (placed v #f tx at))))

;; A SitesRun is (node root location|#f -> (listof Issue)).
;; compile-sites : Program -> SitesRun   each site's focus path and each constraint's procedure made
;; ready once (an expression that is no FHIRPath raises, when it is evaluated, what parsing raised)
(define (compile-sites prog)
  (define sites
    (for/list ([s (in-list (check-sites-sites (check-program-checks prog)))])
      (define rel (check-site-rel s))
      (define focus-of
        (cond [(equal? rel "") list]
              [(focus-path rel) => (lambda (ast)
                                     (define run (with-handlers ([exn:fail? (lambda (_) #f)]) (ready ast 'strict)))
                                     (if run
                                         (lambda (node) (with-handlers ([exn:fail? (lambda (_) '())]) (run (list node))))
                                         (lambda (node) '())))]
              [else (lambda (node) '())]))
      (define plans
        (for/list ([inv (in-list (check-site-invariants s))])
          (define plan (constraint-plan (check-invariant-constraint inv)))
          (define run
            (with-handlers ([exn:fail? (lambda (e) (lambda () (raise e)))])
              (define p (ready (parse-fhirpath (cplan-expr plan)) 'lenient))
              (lambda () p)))
          (struct-copy cplan plan [run run])))
      (vector s focus-of plans)))
  (lambda (focus root loc)
    (append*
     (for/list ([e (in-list sites)])
       (define path (site-path-at (vector-ref e 0) loc))
       (define foci ((vector-ref e 1) focus))
       (if (null? foci)
           '()
           (append* (for/list ([plan (in-list (vector-ref e 2))])
                      (append* (for/list ([f (in-list foci)]) (check-planned plan f path root))))))))))

;; ---- the invariants of datatypes (stage 1) ---------------------------------------------------
;; datatype-issues : type-code node -> (listof Issue)   the walker's datatype-invariant-issues: each
;; value of a complex datatype in the resource, found by walking the typed node, held to its type's
;; sites (their program run as an index's are), its own type's first, then its children's
(define (datatype-issues rt node)
  (append* (for/list ([c (in-list (complex-children node))])
             (datatype-below (cdr c) (string-append rt "." (car c)) (root-below node (car c) (cdr c))))))

;; datatype-below : node loc root -> (listof Issue)
(define (datatype-below n loc root)
  (define i (datatype-site-index (fhir-type n)))
  (append (if i (site-issues i n root loc) '())
          (append* (for/list ([c (in-list (complex-children n))])
                     (datatype-below (cdr c) (string-append loc "." (car c)) (root-below root (car c) (cdr c)))))))

;; complex-children : node -> (listof (cons step node))   the walker's node-children: the nodes
;; directly below a node, by name. Only an element whose type is complex (or any resource) can
;; hold a node, and its type says which those are: they are read alone (a lazy node reads a field
;; when it is asked), so the rest of the node — a Binary's or an Attachment's data, every text —
;; is not read to find them. A type with no schema registered is read whole, as the walker reads it.
(define (complex-children n)
  (define names (complex-field-names (fhir-type n)))
  (if (not names)
      (node-children n)
      (for*/list ([k (in-list names)]
                  [v (in-value (fhir-ref n k #f))] #:when v
                  [c (in-list (cond [(fhir? v) (list (cons (symbol->string k) v))]
                                    [(list? v) (for/list ([x (in-list v)] [i (in-naturals)] #:when (fhir? x))
                                                 (cons (string-append (symbol->string k) "[" (number->string i) "]") x))]
                                    [else '()]))])
        c)))

;; complex-field-names : type -> (listof symbol) | #f   a type's elements that may hold a node,
;; sorted as node-children sorts; #f when the type has no schema. Kept per type for as long as the
;; type registry is what it was.
(define complex-names (make-hasheq))
(define complex-generation -1)
(define (complex-field-names t)
  (unless (eqv? complex-generation (type-registry-generation))
    (hash-clear! complex-names) (set! complex-generation (type-registry-generation)))
  (hash-ref! complex-names t
             (lambda ()
               (define specs (with-handlers ([exn:fail? (lambda (_) #f)]) (full-field-specs t)))
               (and specs
                    (sort (for/list ([fs (in-list specs)]
                                     #:when (and (field-spec? fs)
                                                 (not (memq (vector-ref (field-spec-ftype fs) 0) '(prim raw)))))
                            (field-spec-name fs))
                          symbol<?)))))

;; ---- the hooks -------------------------------------------------------------------------------
(set-box! ir-hooks (vector object-issues site-issues datatype-issues))

(module+ test
  (require rackunit (only-in fhir/sd/element-index make-element-index))
  ;; a definition of two elements and a choice, its objects walked by the walker and both back ends
  (define snap
    (list (hasheq 'id "Obs" 'path "Obs" 'min 0 'max "*")
          (hasheq 'id "Obs.status" 'path "Obs.status" 'min 1 'max "1" 'base (hasheq 'max "1")
                  'type (list (hasheq 'code "code")))
          (hasheq 'id "Obs.note" 'path "Obs.note" 'min 0 'max "2" 'base (hasheq 'max "*")
                  'type (list (hasheq 'code "string")) 'patternString "x")
          (hasheq 'id "Obs.value[x]" 'path "Obs.value[x]" 'min 0 'max "1" 'base (hasheq 'max "1")
                  'type (list (hasheq 'code "integer") (hasheq 'code "string")))))
  (define idx (make-element-index snap))
  (define (three obj)
    (define (at thunk) (at-place "Obs" "Obs" thunk))
    (list (at (lambda () (walk/walker idx "Obs" obj #f #f)))
          (at (lambda () (parameterize ([current-check-backend 'closure]) (object-issues idx "Obs" obj #f #f))))
          (at (lambda () (parameterize ([current-check-backend 'tree]) (object-issues idx "Obs" obj #f #f))))))
  (for ([obj (list (hasheq 'status "final")
                   (hasheq)                                             ; status missing
                   (hasheq 'status (list "final") 'note "x")            ; a list of one, one value
                   (hasheq 'status "final" 'note (list "x" "y" "x"))    ; over the maximum, a pattern
                   (hasheq 'status "final" 'valueInteger "7")           ; a number as text
                   (hasheq 'status "final" 'valueBoolean #t 'valueString "a") ; a type the choice lacks
                   (hasheq 'status "final" 'note '() '_status (hasheq)))])
    (define r (three obj))
    (check-equal? (cadr r) (car r) (format "closure ~s" obj))
    (check-equal? (caddr r) (car r) (format "tree ~s" obj)))
  ;; and they say something
  (check-equal? (length (car (three (hasheq)))) 1)
  (check-true (> (length (car (three (hasheq 'status "final" 'note (list "x" "y" "x"))))) 1)))
