#lang racket/base

;;; ir/checks.rkt — a check-program's body (docs/core-ir.md 3.3, phase 5): what a profile's
;;; snapshot is once it is to be CHECKED against a resource. FHIR validation lowers into it
;;; (fhir-validation's conformance/ir/lower.rkt), one program per object of a definition (a
;;; definition path of an element index) and one for the invariants a definition carries.
;;;
;;; ir/ast declares the form `(check-program Type Checks)`; this module says what its field holds,
;;; and verifies it (errors as values, as ir/check: `verify-checks` answers Problems and raises
;;; nothing). What each check MEANS — the message it says, where the issue is placed, what is left
;;; undecided — is the validator's: its rule functions are the definition, and the back ends
;;; (conformance/ir/run.rkt) call them. This module says the SHAPE: which checks a definition asks
;;; of an object and of each value, decided once from the definition, so that what can never say
;;; anything (a pattern an element does not have, a UCUM code on a string) is not asked at all.
;;;
;;; Stages (core-ir.md, phase 5): 1 the invariants (check-sites: FHIRPath's lowered programs), 2
;;; cardinality, fixed and pattern values, types (a choice narrowed by its key) and primitive
;;; formats (check-object). Bindings, slicing and resources inside resources stay the walker's:
;;; a value check names the walker's rule (`binding`, `recurse`, a child's `Slices?`) and the back
;;; end calls it.
;;;
;;; A Checks (a check-program's field) is one of:
;;;   (check-object Path Children)   what is checked of one JSON object that stands at the
;;;                                  definition path Path (a String): its children, in the
;;;                                  definition's order. (The keys no child accounts for, a
;;;                                  resource's ids and a primitive's `_` object are the walker's
;;;                                  rules, asked by the back end of every object.)
;;;   (check-sites Sites)            the invariants of a definition, by element
;;; A CheckChild is (check-child Elem Leaf Key UKey Loc Min Max BaseMax Variants Any Slices? Binding):
;;;   Elem    : ElementRef            the snapshot's ElementDefinition (a hash with a `path`), which
;;;                                   the walker's rules are given; no check READS it but the ones named
;;;   Leaf    : String                the element's own step (`value[x]`, `birthDate`)
;;;   Key     : Symbol | #f           its JSON key; #f for a choice (its keys are its types')
;;;   UKey    : Symbol | #f           `_key`, the primitive's sibling; #f for a choice
;;;   Loc     : String                Path "." Leaf: where its issues are said in the definition
;;;   Min     : Natural               the cardinality, as the walker reads it (a minimum above 0, else 0)
;;;   Max     : Natural | #f          (#f: unbounded, or no number)
;;;   BaseMax : String | #f           the BASE definition's maximum: a list or one value in JSON
;;;                                   (#f: the snapshot says nothing of the base, nothing is decided)
;;;   Variants: (listof CheckVariant) the values it may hold: for an element that is no choice one,
;;;                                   of Key; for a choice one per type it declares, of the key
;;;                                   that type's name makes (`valueQuantity`), first of a key wins
;;;   Any     : CheckVariant | #f     a choice that declares no type takes every key that aims at
;;;                                   it, with no type (fail-open): its one variant (Key #f, Type #f)
;;;   Slices? : Boolean               the element is sliced here (the walker's slicing is asked)
;;;   Binding : String | #f           the value set the element binds its values to: the one in
;;;                                   force while its values are checked (and walked into)
;;; A CheckVariant is (check-variant Key Type Values TypeSlice? Profile?):
;;;   Key       : Symbol | #f
;;;   Type      : String | #f         the concrete type of a value under that key (#f: none known)
;;;   Values    : (listof ValueCheck) what is asked of each value, in this order (a subsequence of
;;;                                   `value-check-order`): 'empty (`{}` holds nothing), 'fixed-pattern,
;;;                                   'range (minValue/maxValue), 'primitive (JSON shape and lexical
;;;                                   form), 'ucum, 'unknown-code, 'binding (stage 3), 'reference-target
;;;                                   (stage 5), 'recurse (into a complex value: a backbone, a datatype,
;;;                                   an extension, a resource inside: the walker's)
;;;   TypeSlice?: Boolean             a choice's slice by this type says more of the value
;;;   Profile?  : Boolean             the element's one type names a datatype profile in context
;;; A CheckSite is (check-site Path Rel Invariants): the element at definition path Path, its path
;;;   from the resource as FHIRPath (Rel; "" the resource itself), the invariants stated there
;;; A CheckInvariant is (check-invariant Key Expression Severity Guide? Program Constraint):
;;;   Key        : String             the constraint's key (`us-core-6`)
;;;   Expression : String             its FHIRPath, as the definition writes it
;;;   Severity   : "error" | "warning" the severity said when it is not met (a best practice rule
;;;                                   is a warning)
;;;   Guide?     : Boolean            a guide's own constraint, not the core specification's (they
;;;                                   are held differently: an empty answer, a failed evaluation)
;;;   Program    : Any | #f           the expression lowered by FHIRPath (an expr-program), #f when
;;;                                   it does not parse (the back end then says why, as the walker)
;;;   Constraint : ConstraintRef      the constraint itself (a hash), for the words of the message
;;; A Problem is ir/check's (problem Where Message).

(require racket/contract racket/list
         (only-in "check.rkt" problem problem? problem-where problem-message))

(provide (struct-out check-object) (struct-out check-sites)
         (struct-out check-child) (struct-out check-variant)
         (struct-out check-site) (struct-out check-invariant)
         value-check-order
         (contract-out
          ;; verify-checks : Checks [#:verify-program (Program -> (listof Problem))] -> (listof Problem)
          [verify-checks (->* (any/c) (#:verify-program (or/c #f (-> any/c list?))) (listof problem?))]))

(struct check-object    (path children)                                              #:prefab)
(struct check-sites     (sites)                                                       #:prefab)
(struct check-child     (elem leaf key ukey loc min max base-max variants any slices? binding) #:prefab)
(struct check-variant   (key type values type-slice? profile?)                        #:prefab)
(struct check-site      (path rel invariants)                                         #:prefab)
(struct check-invariant (key expression severity guide? program constraint)           #:prefab)

;; value-check-order : (listof ValueCheck)   every value check, in the order a value is asked them
(define value-check-order '(empty fixed-pattern range primitive ucum unknown-code binding reference-target recurse))

;; ---- the verifier ---------------------------------------------------------------------------
;; verify-checks : Checks [#:verify-program VerifyProgram] -> (listof Problem)   what is wrong with
;; a check-program's body; `verify-program` asks of each invariant's lowered program what its
;; language's verifier does (FHIRPath's: fhirpath/ir), #f asks nothing of it
(define (verify-checks body #:verify-program [verify-program #f])
  (cond
    [(check-object? body)
     (define path (check-object-path body))
     (define children (check-object-children body))
     (cond
       [(not (string? path)) (one '(path) "the path is a string")]
       [(not (and (list? children) (andmap check-child? children))) (one '(children) "the children are a list of check-child")]
       [else
        (append
         (for*/list ([(c i) (in-indexed children)] [p (in-list (child-problems c path))])
           (at (list 'children i) p))
         (let ([dups (duplicates (filter values (map check-child-key children)))])
           (if (pair? dups) (one '(children) (format "two children of one key: ~a" (car dups))) '())))])]
    [(check-sites? body)
     (define sites (check-sites-sites body))
     (if (and (list? sites) (andmap check-site? sites))
         (for*/list ([(s i) (in-indexed sites)] [p (in-list (site-problems s verify-program))])
           (at (list 'sites i) p))
         (one '(sites) "the sites are a list of check-site"))]
    [else (one '() "not a check-object or check-sites")]))

;; child-problems : CheckChild Path -> (listof Problem)
(define (child-problems c path)
  (define leaf (check-child-leaf c))
  (define key (check-child-key c))
  (define choice? (and (string? leaf) (regexp-match? #rx"\\[x\\]$" leaf)))
  (define vs (check-child-variants c))
  (append
   (if (and (hash? (check-child-elem c)) (string? (hash-ref (check-child-elem c) 'path #f))) '()
       (one '(elem) "the element is an ElementDefinition with a path"))
   (if (string? leaf) '() (one '(leaf) "the leaf is a string"))
   (cond [choice? (if (or key (check-child-ukey c)) (one '(key) "a choice has no key of its own") '())]
         [(not (and (symbol? key) (equal? (symbol->string key) leaf))) (one '(key) "the key is the leaf, as a symbol")]
         [(not (and (symbol? (check-child-ukey c)) (equal? (symbol->string (check-child-ukey c)) (string-append "_" leaf))))
          (one '(ukey) "the `_` key is the leaf after `_`")]
         [else '()])
   (if (equal? (check-child-loc c) (and (string? leaf) (string-append path "." leaf))) '()
       (one '(loc) "the location is the path and the leaf"))
   (if (exact-nonnegative-integer? (check-child-min c)) '() (one '(min) "the minimum is a natural"))
   (let ([m (check-child-max c)]) (if (or (not m) (exact-nonnegative-integer? m)) '() (one '(max) "the maximum is a natural or #f")))
   (let ([m (check-child-base-max c)]) (if (or (not m) (string? m)) '() (one '(base-max) "the base maximum is a string or #f")))
   (if (boolean? (check-child-slices? c)) '() (one '(slices?) "slices? is a boolean"))
   (let ([b (check-child-binding c)]) (if (or (not b) (string? b)) '() (one '(binding) "the binding is a value set url or #f")))
   (cond
     [(not (and (list? vs) (andmap check-variant? vs))) (one '(variants) "the variants are a list of check-variant")]
     [(and (not choice?) (not (and (= (length vs) 1) (eq? (check-variant-key (car vs)) key))))
      (one '(variants) "an element that is no choice has one variant, of its key")]
     [(and choice? (pair? (duplicates (map check-variant-key vs)))) (one '(variants) "a choice's variants have one key each")]
     [(and choice? (not (andmap (lambda (v) (choice-key-of? leaf (check-variant-key v))) vs)))
      (one '(variants) "a choice's variant keys name the choice")]
     [else (for*/list ([(v i) (in-indexed vs)] [p (in-list (variant-problems v))]) (at (list 'variants i) p))])
   (let ([a (check-child-any c)])
     (cond [(not a) '()]
           [(not choice?) (one '(any) "only a choice takes any key")]
           [(not (check-variant? a)) (one '(any) "any is a check-variant")]
           [(pair? vs) (one '(any) "a choice that declares types takes no other key")]
           [(or (check-variant-key a) (check-variant-type a)) (one '(any) "the any variant has no key and no type")]
           [else (map (lambda (p) (at '(any) p)) (variant-problems a))]))))

;; variant-problems : CheckVariant -> (listof Problem)
(define (variant-problems v)
  (define vals (check-variant-values v))
  (append
   (let ([t (check-variant-type v)]) (if (or (not t) (string? t)) '() (one '(type) "the type is a type code or #f")))
   (cond [(not (and (list? vals) (andmap symbol? vals))) (one '(values) "the value checks are symbols")]
         [(not (in-order? vals value-check-order)) (one '(values) (format "the value checks are among ~a, in that order" value-check-order))]
         [else '()])
   (if (and (boolean? (check-variant-type-slice? v)) (boolean? (check-variant-profile? v))) '()
       (one '() "type-slice? and profile? are booleans"))))

;; site-problems : CheckSite VerifyProgram|#f -> (listof Problem)
(define (site-problems s verify-program)
  (define is (check-site-invariants s))
  (append
   (if (and (string? (check-site-path s)) (string? (check-site-rel s))) '() (one '() "a site's path and relative path are strings"))
   (if (and (list? is) (andmap check-invariant? is))
       (for*/list ([(c i) (in-indexed is)] [p (in-list (invariant-problems c verify-program))]) (at (list 'invariants i) p))
       (one '(invariants) "the invariants are a list of check-invariant"))))

;; invariant-problems : CheckInvariant VerifyProgram|#f -> (listof Problem)
(define (invariant-problems c verify-program)
  (append
   (if (string? (check-invariant-expression c)) '() (one '(expression) "the expression is a string"))
   (if (member (check-invariant-severity c) '("error" "warning")) '() (one '(severity) "the severity is error or warning"))
   (if (boolean? (check-invariant-guide? c)) '() (one '(guide?) "guide? is a boolean"))
   (if (hash? (check-invariant-constraint c)) '() (one '(constraint) "the constraint is a hash"))
   (let ([p (check-invariant-program c)])
     (if (and p verify-program) (map (lambda (q) (at '(program) q)) (verify-program p)) '()))))

;; ---- helpers ---------------------------------------------------------------------------------
;; at : Where Problem -> Problem   the problem placed below `where`
(define (at where p) (problem (append where (problem-where p)) (problem-message p)))
;; one : Where String -> (listof Problem)
(define (one where msg) (list (problem where msg)))
;; duplicates : list -> list   the items that occur more than once
(define (duplicates xs)
  (let loop ([xs xs] [seen '()] [dups '()])
    (cond [(null? xs) (reverse dups)]
          [(member (car xs) seen) (loop (cdr xs) seen (if (member (car xs) dups) dups (cons (car xs) dups)))]
          [else (loop (cdr xs) (cons (car xs) seen) dups)])))
;; in-order? : list list -> boolean   `xs` a subsequence of `order`, no item twice
(define (in-order? xs order)
  (cond [(null? xs) #t]
        [(memq (car xs) order) => (lambda (rest) (in-order? (cdr xs) (cdr rest)))]
        [else #f]))
;; choice-key-of? : leaf Symbol -> boolean   the key names the choice: its base, then a capital
(define (choice-key-of? leaf key)
  (define base (substring leaf 0 (- (string-length leaf) 3)))
  (and (symbol? key)
       (let ([k (symbol->string key)])
         (and (> (string-length k) (string-length base)) (string=? (substring k 0 (string-length base)) base)
              (char-upper-case? (string-ref k (string-length base)))))))

(module+ test
  (require rackunit)
  (define elem (hasheq 'path "Observation.status"))
  (define status (check-child elem "status" 'status '_status "Observation.status" 1 1 "1"
                              (list (check-variant 'status "code" '(empty primitive binding recurse) #f #f)) #f #f
                              "http://hl7.org/fhir/ValueSet/observation-status"))
  (define value (check-child (hasheq 'path "Observation.value[x]") "value[x]" #f #f "Observation.value[x]" 0 1 "1"
                             (list (check-variant 'valueQuantity "Quantity" '(empty ucum unknown-code recurse) #t #f)
                                   (check-variant 'valueString "string" '(empty primitive recurse) #f #f))
                             #f #f #f))
  (check-equal? (verify-checks (check-object "Observation" (list status value))) '())
  ;; problems are values, placed
  (check-equal? (map problem-where (verify-checks (check-object "Observation" (list (struct-copy check-child status [min -1])))))
                '((children 0 min)))
  (check-equal? (map problem-where (verify-checks (check-object "Observation" (list (struct-copy check-child status [loc "x"])))))
                '((children 0 loc)))
  ;; value checks out of order, or unknown
  (check-equal? (map problem-where
                     (verify-checks (check-object "O" (list (check-child (hasheq 'path "O.a") "a" 'a '_a "O.a" 0 #f #f
                                                                         (list (check-variant 'a "string" '(primitive empty) #f #f)) #f #f #f)))))
                '((children 0 variants 0 values)))
  ;; a choice's variant must name it; no key of its own
  (check-equal? (map problem-where
                     (verify-checks (check-object "Observation"
                                                  (list (struct-copy check-child value
                                                                     [variants (list (check-variant 'code "Quantity" '() #f #f))])))))
                '((children 0 variants)))
  (check-equal? (map problem-where (verify-checks (check-object "Observation" (list (struct-copy check-child value [key 'value])))))
                '((children 0 key)))
  ;; any only for a choice of no declared type
  (check-equal? (map problem-where
                     (verify-checks (check-object "Observation"
                                                  (list (struct-copy check-child value [any (check-variant #f #f '(empty recurse) #f #f)])))))
                '((children 0 any)))
  ;; sites: the program is asked of the language's verifier
  (define inv (check-invariant "k-1" "a.exists()" "error" #t 'program (hasheq 'key "k-1")))
  (check-equal? (verify-checks (check-sites (list (check-site "Patient" "" (list inv))))) '())
  (check-equal? (map problem-where
                     (verify-checks (check-sites (list (check-site "Patient" "" (list inv))))
                                    #:verify-program (lambda (p) (list (problem '(body) "bad")))))
                '((sites 0 invariants 0 program body)))
  (check-equal? (map problem-where (verify-checks (check-sites (list (check-site "Patient" "" (list (struct-copy check-invariant inv [severity "fatal"])))))))
                '((sites 0 invariants 0 severity)))
  (check-equal? (map problem-where (verify-checks 'nothing)) '(())))
