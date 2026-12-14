#lang racket/base

;;; validate.rkt — validate a FHIR resource (raw jsexpr) against its StructureDefinition / profiles.
;;;
;;; Architecture (after fhir4s): a structural recursion over the raw JSON against the target's snapshot
;;; element index, applying pure rule functions per child element (cardinality, unknown-element, choice,
;;; primitive format, fixed/pattern, required binding, basic value/pattern slicing), plus an invariant
;;; pass that evaluates each element's constraint.expression with the FHIRPath engine over the typed
;;; node. The governing rule is FAIL-OPEN: never report an issue when anything is undecidable
;;; (unresolvable type/profile/ValueSet, unparseable expression, unknown discriminator). Result is an
;;; OperationOutcome node. Validate the RAW jsexpr (lenient parsing would hide unknown elements); the
;;; typed node is used only for invariants.

(require racket/runtime-path (for-syntax racket/base)
         (only-in fhir/canonical canonical-url)
         (only-in fhir/suggest did-you-mean)
         racket/contract (only-in json jsexpr->string string->jsexpr)
         racket/string
         racket/list
         (only-in fhir/sd/sd-index resolve-sd-raw current-sd-packages sd-context context-memo)
         (only-in (submod fhir/sd/element-index unchecked)
                  make-element-index index-elements index-root child-elements slices-of
                  index-by-id type-index extension-index opaque-type?)
         (only-in fhir/model/leaf listify)
         ;; FHIR's own codes and extensions, generated from the core package (codegen/guide.rkt)
         (only-in fhir/core/r4/codes code:issue-severity code:issue-type code:binding-strength
                  code:codesystem-content-mode code:constraint-severity code:discriminator-type
                  code:expression-language code:extension-context-type code:resource-slicing-rules
                  code:structure-definition-kind code:type-derivation-rule)
         (only-in fhir/core/r4/extensions ext:elementdefinition-bestpractice)
         (only-in fhir/kernel/extension-definition extension-value)
         (only-in fhir/model/binding binding-expansion binding-expansion-codes)
         (only-in fhir/sd/snapshot generate-snapshot shipped-snapshot)
         (only-in fhir/serialize/from-json from-json)
         (only-in fhir/serialize/to-json node->jsexpr)
         (only-in fhir/serialize/read-json jnum? jnum-lexeme jnum-value)
         (only-in fhir/result/result ok? ok-value ok-or-raise err)
         (only-in fhir/model/registry constructor-of all-types type-registered?)
         (only-in fhirpath/eval eval-fhirpath fhirpath-procedure current-unresolved-references)
         (only-in fhirpath/parser/parse parse-fhirpath)
         (only-in fhirpath/error exn:fp? exn:fp-kind)
         (only-in fhirpath/types fhir-ancestors)
         (only-in fhirpath/parser/ast fp-invoke fp-invoke? fp-invoke-target fp-invoke-name fp-call fp-call? fp-call-target fp-lit? fp-lit-value
                  fp-call-name fp-call-args fp-binop? fp-binop-op fp-binop-lhs fp-binop-rhs fp-unop? fp-unop-operand
                  fp-typeop? fp-typeop-operand fp-index? fp-index-target fp-var?)
         (only-in fhirpath/print fhirpath->string)
         (only-in fhir/model/node fhir? fhir-type)
         (only-in (submod fhir/model/node unchecked) fhir-fields)
         (only-in fhirpath/value item->system)
         (only-in fhirpath/ucum ucum-valid? ucum-suggestion ucum-convert)
         (only-in racket/format ~r)
         (only-in fhir/serialize/jsexpr-util drop-false)
         (only-in fhir/primitives/temporal calendar-problem)
         (only-in fhirpath/terminology tx-service-validate tx-service-expand)
         (only-in fhir/terminology/service expand/json validate-code/json packages->resolver missing-imports make-terminology/resolver)
         (only-in fhir/terminology/index find-concept cs-index csix-by-code)
         (only-in fhir/registry registered-resource)
         (only-in fhir/data-source current-data-source data-source-all)
         (only-in fhir/canonical canonical-url)
         (only-in racket/promise delay force)
         "resource-rules.rkt" "questionnaire-response.rkt")

(provide
 issue issue? issue-severity issue-code issue-path issue-msg issue-location
 (contract-out
  [validate-issues (->* (hash?) (#:profiles (listof hash?) #:terminology any/c #:invariants? boolean? #:duplicates (listof string?)) (listof issue?))]
  [validate-json   (->* (hash?) (#:profiles (listof hash?) #:terminology any/c #:invariants? boolean? #:duplicates (listof string?)) any/c)]
  ;; the error-severity issues of a resource given as JSON text, validated over the named
  ;; packages, as rows — what a worker process (fhir/parallel) can be handed and can answer
  [write-errors/rows (-> (list/c string? (listof string?)) (listof (list/c string? string? (or/c string? #f) string?)))]))

;; ---- data -----------------------------------------------------------------------------------
;; An Issue is (issue severity code path msg): severity "error" | "warning" | "fatal"; code an
;; OperationOutcome issue-type code ("structure", "required", "value", "invalid", "code-invalid",
;; "invariant"); path the dotted element path ("Observation.component.value[x]") or #f; msg a sentence.
;; An ElementDef is a snapshot ElementDefinition as raw jsexpr (path, id, min, max, type, fixed[x],
;; pattern[x], binding, slicing, constraint, …); an Index is fhir/sd/element-index's element-index
;; over a snapshot (children by path, slices, by id).
;; A Pin is (list disc-path kind value): a slice's pinned value for one discriminator, kind 'fixed
;; or 'pattern (see slice-pins). A Membership is 'yes | 'no | 'unknown (a code in a value set;
;; 'unknown is fail-open).
;; An issue's `location` is where it is in the INSTANCE, by the JSON's own names and every list
;; entry's index ("Patient.name[0].given[1]", "Observation.valueQuantity.code"), or #f when the
;; walk does not know it (an invariant, a slice's own rule); its `path` is the definition's, which
;; tracing to the rule that constrains an element reads. The OperationOutcome's expression is the
;; location when there is one.
(struct issue (severity code path msg location) #:transparent #:constructor-name make-issue #:name issue-info)

;; A Place is (cons definition-path instance-location): where the walk is, both ways. It is kept
;; in a thread cell (a validation is one thread's; a parameterize per value was measured too dear).
(define current-place (make-thread-cell #f))
;; issue : severity code path msg -> Issue   an issue at `path`, placed in the instance when the
;; path is at or below the place the walk is at
(define (issue severity code path msg)
  (make-issue severity code path msg (instance-location path)))
;; instance-location : path|#f -> string|#f
(define (instance-location path)
  (define place (thread-cell-ref current-place))
  (and place (string? path)
       (let ([d (car place)])
         (cond [(string=? path d) (cdr place)]
               [(and (> (string-length path) (string-length d))
                     (string-prefix? path d)
                     (char=? (string-ref path (string-length d)) #\.))
                (string-append (cdr place) (substring path (string-length d)))]
               [else #f]))))
;; at-place : path location (-> X) -> X   run `thunk` with the walk at this place
(define (at-place path location thunk)
  (define saved (thread-cell-ref current-place))
  (thread-cell-set! current-place (cons path location))
  (begin0 (thunk) (thread-cell-set! current-place saved)))
;; here : -> location|#f   the instance location the walk is at
(define (here) (let ([p (thread-cell-ref current-place)]) (and p (cdr p))))

;; write-errors/rows : (list json-text (listof package-path)) -> (listof (list severity code path msg))
;; the issues a write must refuse on (error or fatal), each as a row; the packages are the
;; validation context (an IG, its dependencies, the core), as current-sd-packages takes them
(define (write-errors/rows item)
  (parameterize ([current-sd-packages (cadr item)])
    (for/list ([i (in-list (validate-issues (string->jsexpr (car item))))]
               #:when (member (issue-severity i) (list (code:issue-severity "error") (code:issue-severity "fatal"))))
      (list (issue-severity i) (issue-code i) (issue-path i) (issue-msg i)))))

;; ---- entry -----------------------------------------------------------------------------------
;; validate-json : jsexpr [#:profiles #:terminology #:invariants? #:duplicates] -> OperationOutcome
;; Invariants are ON by default (since 2026-11-05): each runs at its element with %resource,
;; %rootResource and %context bound; the universal base keys (ele-1, ext-1, dom-*) and constraints on
;; slices are left out, and anything that does not evaluate holds (fail-open).
(define (validate-json json #:profiles [profiles '()] #:terminology [tx #f] #:invariants? [inv? #t] #:duplicates [dups '()])
  (issues->outcome (validate-issues json #:profiles profiles #:terminology tx #:invariants? inv? #:duplicates dups)))

;; `duplicates` are dotted paths of collapsed duplicate JSON keys (from read-fhir-json/duplicates) —
;; a fact the reader observed, so reporting them is never a false positive. Each is one error issue.
;; validate-issues : jsexpr [#:profiles #:terminology #:invariants? #:duplicates] -> (listof Issue)
(define (validate-issues json #:profiles [profiles '()] #:terminology [tx #f] #:invariants? [inv? #t] #:duplicates [dups '()])
  ;; keep the jnum-bearing tree: decimals must be validated on their exact lexeme (a stripped number
  ;; loses the precision the FHIR decimal regex is about). Per-check helpers strip where needed.
  (define dup-issues
    (for/list ([p (in-list dups)])
      (issue (code:issue-severity "error") (code:issue-type "invalid") p (format "duplicate JSON property '~a'" p))))
  (define rt (and (hash? json) (hash-ref json 'resourceType #f)))
  (cond
    [(not (string? rt)) (append dup-issues (list (issue (code:issue-severity "error") (code:issue-type "structure") #f "resource has no resourceType")))]
    [else
     ;; targets: the base type (cached index) + any resolvable meta.profile + supplied profiles
     (define indexes (target-indexes rt json profiles))
     (cond
       ;; a resourceType the packages do not define, while they define the types (an index is
       ;; there): decided, not undecidable — `Observaton` would otherwise pass as clean
       [(and (null? indexes) (unknown-resource-type? rt))
        (append dup-issues (list (issue (code:issue-severity "error") (code:issue-type "structure") rt
                                        (format "`~a` is not a resource type~a" rt
                                                (did-you-mean rt (map symbol->string (all-types)))))))]
       [(null? indexes) dup-issues]                   ; unresolvable -> fail-open (dups still real)
       [else
        (define node (let ([r (from-json json #:lenient? #t)]) (and (ok? r) (ok-value r))))
        (define seen (make-hash))
        ;; the invariants of the datatypes the resource's values are of: the same for every index
        (define of-datatypes (if inv? (datatype-invariant-issues rt node) '()))
        (for/fold ([acc (reverse (append dup-issues (unchecked-profile-issues rt json profiles) of-datatypes
                                         (resource-rule-issues json inv?)))] #:result (reverse acc))
                  ([i (in-list indexes)] [n (in-naturals)] #:when i)
          ;; with a profile walked too, its bindings are the ones in force (its snapshot holds the
          ;; base's elements, the bindings it changes changed): the base walk leaves codes to it
          (define (walked)
            (thread-cell-set! current-root-node (and inv? node))
            (thread-cell-set! current-contained-ids (contained-ids json))
            (begin0 (in-scope json #f (lambda () (walk i rt json tx)))
                    (thread-cell-set! current-root-node #f)
                    (thread-cell-set! current-contained-ids #f)))
          (define issues (append (at-place rt rt (if (and (zero? n) (pair? (cdr indexes))) (lambda () (codes-left-to-profiles walked)) walked))
                                 (if inv? (invariant-issues i rt node) '())))
          (for/fold ([acc acc]) ([is (in-list issues)])
            (define k (list (issue-code is) (or (issue-location is) (issue-path is)) (issue-msg is)))
            (if (hash-ref seen k #f) acc (begin (hash-set! seen k #t) (cons is acc)))))])]))

;; resource-rule-issues : jsexpr boolean -> (listof Issue)
;; the rules about a whole resource's JSON (resource-rules.rkt); dom-3 with the invariants
(define (resource-rule-issues json inv?)
  (for/list ([f (in-list (append (if inv? (contained-reference-findings json) '())
                                 (value-set-system-findings json)
                                 (bundle-full-url-findings json)
                                 (derived-questionnaire-findings json questionnaire-at)
                                 (response-findings json)))])
    (apply issue f)))

;; response-findings : jsexpr -> (listof Finding)   a QuestionnaireResponse held to the Questionnaire
;; it names (questionnaire-response.rkt), when that is at hand; a code's membership of an item's
;; value set as the packages in context decide it. A Questionnaire that is not at hand is a
;; warning at `questionnaire`: the answers were held to nothing.
(define (response-findings json)
  (define canonical (and (equal? (hash-ref json 'resourceType #f) "QuestionnaireResponse") (hash-ref json 'questionnaire #f)))
  (define q (and (string? canonical) (questionnaire-at canonical)))
  (cond
    [(not (string? canonical)) '()]
    [(not q)
     (list (list (code:issue-severity "warning") (code:issue-type "not-found") "QuestionnaireResponse.questionnaire"
                 (format "questionnaire ~a is not at hand: the answers were not held to it" canonical)))]
    [else
     (questionnaire-response-findings
      json q
      #:member? (lambda (vs coding)
                  (with-handlers ([exn:fail? (lambda (_) 'unknown)])
                    (member? #f (canonical-url vs) (hash-ref coding 'code #f) (coding-system coding))))
      #:enabled-by (expression-enabled json))]))

;; expression-enabled : response -> (Expression -> #t | #f | 'unknown)
;; SDC's enableWhenExpression, where it is FHIRPath: evaluated over the response, `%resource` the
;; response, `memberOf()` answered by the terminology of the packages in context. True is enabled;
;; false or nothing is not; several items, another language or an expression that fails decide
;; nothing.
(define (expression-enabled json)
  (define node (delay (let ([r (from-json json #:lenient? #t)]) (and (ok? r) (ok-value r)))))
  (define tx (delay (let ([r (context-terminology)]) (and r (make-terminology/resolver r)))))
  (lambda (e)
    (define text (hash-ref e 'expression #f))
    (cond
      [(not (and (equal? (hash-ref e 'language #f) (code:expression-language "text/fhirpath")) (string? text) (force node))) 'unknown]
      [else
       (with-handlers ([exn:fail? (lambda (_) 'unknown)])
         (define run (ready (parse-fhirpath text) 'lenient))
         (define externals
           (let ([h (hash "resource" (list (force node)) "rootResource" (list (force node)))])
             (if (force tx) (hash-set h "terminologies" (list (force tx))) h)))
         (define answer (run (list (force node)) externals))
         (cond [(equal? answer '(#t)) #t]
               [(or (null? answer) (equal? answer '(#f))) #f]
               [else 'unknown]))])))

;; questionnaire-at : url -> Questionnaire | #f   a Questionnaire by its canonical (a |version is not
;; matched): what a program registered, else the data source's
(define (questionnaire-at u)
  (define url (canonical-url u))
  (or (with-handlers ([exn:fail? (lambda (_) #f)]) (registered-resource "Questionnaire" url))
      (for/first ([r (in-list (with-handlers ([exn:fail? (lambda (_) '())])
                                ((data-source-all (current-data-source)) "Questionnaire")))]
                  #:when (equal? (hash-ref r 'url #f) url))
        r)))

;; unknown-resource-type? : string -> boolean   a plain name that neither the packages in context (which
;; do define the base types) nor the registered towers and logical models know
(define (unknown-resource-type? rt)
  (and (regexp-match? #px"^[A-Za-z][A-Za-z0-9_]*$" rt)
       (resolve-sd-raw "Resource")
       (not (resolve-sd-raw rt))
       (not (type-registered? (string->symbol rt)))))

;; element indexes to validate against: the base type via the cached `type-index`, plus meta.profile +
;; supplied profiles whose `type` matches (their snapshots generated on demand)
;; target-indexes : type-code jsexpr (listof SD) -> (listof Index)
(define (target-indexes rt json profiles)
  (define metaprofs (claimed-profiles json))
  (define profile-sds
    (filter (lambda (sd) (and sd (equal? (hash-ref sd 'type #f) rt)))
            (append (filter-map resolve-sd-raw metaprofs) profiles)))
  (filter values (cons (type-index rt) (map idx-of profile-sds))))

;; claimed-profiles : jsexpr -> (listof string)   the canonicals in meta.profile
(define (claimed-profiles json)
  (define m (and (hash? json) (hash-ref json 'meta #f)))
  (define ps (if (hash? m) (hash-ref m 'profile '()) '()))
  (if (list? ps) (filter string? ps) '()))

;; unchecked-profile-issues : type-code jsexpr (listof SD) -> (listof Issue)
;; A profile the resource claims that it was NOT held to is said, as a warning at its place in
;; meta.profile: one nothing in context defines (the packages, the profiles supplied), or one whose
;; own base definition is not there, so no element set could be built from it. Without this a
;; resource claiming a guide's profile, validated with only the core package, was "All OK" — true
;; of what was checked, and read as conforming to the guide.
(define (unchecked-profile-issues rt json profiles)
  (define (supplied url) (findf (lambda (sd) (and (hash? sd) (equal? (hash-ref sd 'url #f) url))) profiles))
  ;; why : string -> string | #f   the reason the claimed profile was not checked, when it was not
  (define (why p)
    (define sd (or (resolve-sd-raw p) (supplied (canonical-url p))))
    (cond [(not sd) "nothing in context defines it"]
          [(and (equal? (hash-ref sd 'type #f) rt) (not (idx-of sd)))
           (format "its base definition~a was not found"
                   (let ([b (hash-ref sd 'baseDefinition #f)]) (if (string? b) (format " `~a`" b) "")))]
          [else #f]))
  (for*/list ([(p i) (in-parallel (claimed-profiles json) (in-naturals))]
              [reason (in-value (why p))] #:when reason)
    (issue (code:issue-severity "warning") (code:issue-type "not-found") (format "~a.meta.profile[~a]" rt i)
           (format "the resource claims profile `~a`, but ~a: it was not checked against that profile" p reason))))

;; a target's element index: its shipped snapshot, else one generated from its differential.
;; FAIL OPEN on a snapshot we could not really build: when a profile's baseDefinition is not
;; resolvable (an IG profile deriving from another IG profile), generation yields little more than
;; the differential, and validating against THAT would report every unmentioned element as
;; undefined. An index whose root has no children is unusable — discard it.
;; idx-of : SD -> element-index | #f   memoised per SD (by identity) and package context: a profile
;; that many resources claim had its snapshot generated again for every one of them
(define profile-indexes (context-memo make-weak-hasheq))   ; per package context: SD -> Index | #f
(define (idx-of sd)
  (hash-ref! (profile-indexes) sd (lambda () (build-idx sd))))
;; build-idx : SD -> Index | #f
(define (build-idx sd)
  (define snap (or (shipped-snapshot sd) (and (hash-ref sd 'differential #f) (generate-snapshot sd))))
  (define idx (and (list? snap) (pair? snap) (make-element-index snap)))
  (and idx (usable-index? idx) idx))

;; usable when the root element actually has children to validate against
;; usable-index? : Index -> boolean
(define (usable-index? idx)
  (define root (index-root idx))
  (and root (pair? (child-elements idx (hash-ref root 'path "")))))

;; ---- the Core IR route ---------------------------------------------------------------------
;; A validation runs through the Core IR (docs/core-ir.md, phase 5; conformance/ir/): an object's
;; children and its values, and a definition's invariants, as check-programs lowered from the
;; element index once and run by a back end that calls the rule functions below. The issues are
;; the walker's, in the walker's order (tests/ir-validate-test.rkt holds the two to it).
;; The DEFAULT is the TIER: the walker below, the definition, for the first `compile-after` objects
;; a process walks, and the Core IR's route from then on. Loading the route and lowering a
;; resource's check-programs costs about 25 ms, which a process that validates one resource never
;; earns back (the route saves about 0.4 ms a resource); the two give the same issues, so a
;; validation may begin by one and end by the other. FHIR_VALIDATE_ENGINE=walker (or the
;; parameter) runs the walker for a whole process, =ir the route from the first object.
;; current-validate-engine : parameter of 'tiered | 'ir | 'walker
(define current-validate-engine
  (make-parameter (case (getenv "FHIR_VALIDATE_ENGINE") [("walker") 'walker] [("ir") 'ir] [else 'tiered])))
;; walked : the objects this process has walked, by either route
(define walked 0)
;; compile-after : Natural   FHIR_VALIDATE_COMPILE_AFTER, else 1000 objects (some twenty resources)
(define compile-after
  (let ([n (string->number (or (getenv "FHIR_VALIDATE_COMPILE_AFTER") ""))])
    (if (exact-nonnegative-integer? n) n 1000)))
;; ir? : -> boolean
(define (ir?)
  (case (current-validate-engine) [(ir) #t] [(walker) #f] [else (> walked compile-after)]))
;; ir-hooks : box of (vector walk sites datatypes) | #f   set by conformance/ir/run.rkt when it is
;; loaded, which is the first time a hook is asked for (it requires this module's rules: a static
;; require of it here would be a cycle). Named as a runtime module path, so a standalone build
;; carries it.
(define ir-hooks (box #f))
(define-runtime-module-path-index ir-run-module "ir/run.rkt")
;; ir-hook : index -> procedure   0: (idx path obj tx listed-only? -> Issues); 1: (idx focus root
;; loc|#f -> Issues), the invariants of an index's sites on one focus; 2: (type-code node ->
;; Issues), the invariants of the datatypes a resource's values are of
(define (ir-hook i)
  (vector-ref (or (unbox ir-hooks)
                  ;; in this module's own namespace: loaded in whatever namespace is current, it
                  ;; would fill the box of another instance of this module
                  (begin (parameterize ([current-namespace (variable-reference->empty-namespace
                                                            (#%variable-reference))])
                           (dynamic-require ir-run-module #f))
                         (unbox ir-hooks)))
              i))

;; ---- structural walk -------------------------------------------------------------------------
;; walk the JSON object `obj` sitting at snapshot `path`, against element-index `idx`
;; walk : Index path jsexpr tx -> (listof Issue)
(define (walk idx path obj tx #:listed-only? [listed-only? #f])
  (set! walked (add1 walked))
  (if (ir?) ((ir-hook 0) idx path obj tx listed-only?) (walk/walker idx path obj tx listed-only?)))
;; walk/walker : Index path jsexpr tx boolean -> (listof Issue)   the walker's own walk
(define (walk/walker idx path obj tx listed-only?)
  (cond
    [(not (hash? obj)) '()]
    [else
     (define children (child-elements idx path))
     (append
      ;; a resource's id must match the FHIR id grammar (checked at each resource boundary)
      (if (string? (hash-ref obj 'resourceType #f))
          (append (resource-id-issues path obj) (contained-id-issues path obj))
          '())
      ;; (`listed-only?`: the children listed say more of their elements and are not all there are)
      (if listed-only? '() (unknown-element-issues path obj children))
      ;; most children are not in the object and have nothing to say: only what was said is joined
      (let each ([children children])
        (cond [(null? children) '()]
              [else (define said (child-issues idx path (car children) obj tx))
                    (if (null? said) (each (cdr children)) (append said (each (cdr children))))])))]))

(define id-rx #px"^[A-Za-z0-9.-]{1,64}$")
;; resource-id-issues : path jsexpr -> (listof Issue)   a resource id must match the FHIR id grammar
(define (resource-id-issues path obj)
  (define id (hash-ref obj 'id #f))
  (if (and (string? id) (not (regexp-match? id-rx id)))
      (list (issue (code:issue-severity "error") (code:issue-type "invalid") (string-append path ".id") (format "invalid resource id '~a'" id)))
      '()))

;; every contained resource must have an id, and those ids must be UNIQUE within the container
;; (they are the targets of that resource's internal `#id` references). Purely structural — a
;; duplicate is unambiguously invalid, so this can never be a false positive.
;; contained-id-issues : path jsexpr -> (listof Issue)
(define (contained-id-issues path obj)
  (define contained (let ([c (hash-ref obj 'contained #f)]) (if (list? c) c '())))
  (define ids (for/list ([c (in-list contained)] #:when (hash? c)) (hash-ref c 'id #f)))
  (define dups
    (for/fold ([seen (hash)] [out '()] #:result (reverse out)) ([id (in-list ids)])
      (cond [(not (string? id)) (values seen out)]
            [(hash-ref seen id #f) (values seen (cons id out))]
            [else (values (hash-set seen id #t) out)])))
  (for/list ([id (in-list (remove-duplicates dups))])
    (issue (code:issue-severity "error") (code:issue-type "invalid") (string-append path ".contained")
           (format "duplicate contained resource id '~a'" id))))

;; child-issues : Index path ElementDef jsexpr tx -> (listof Issue)   one child element of `obj`: its
;; matched keys (choice variants narrowed), cardinality, empty arrays, values, and the slicing on it
(define (child-issues idx path ce obj tx)
  (define facts (leaf-facts ce path))
  (define leaf (vector-ref facts 1))
  (define key (vector-ref facts 2))               ; the one key of a leaf that is no choice
  (cond
    ;; the element is not there (most of a type's elements, for most objects): only its minimum
    ;; and its slices' minima can say anything — what the general case below comes to for it
    [(and key (not (hash-has-key? obj key)) (not (hash-has-key? obj (vector-ref facts 3))))
     (define missing (if (> (vector-ref facts 4) 0) (cardinality-issues ce path leaf 0) '()))
     (define sliced (slice-issues idx path ce obj tx))
     (if (null? missing) sliced (append missing sliced))]
    [else (present-child-issues idx path ce obj tx facts)]))

;; present-child-issues : Index path ElementDef jsexpr tx LeafFacts -> (listof Issue)   the general
;; case of child-issues
(define (present-child-issues idx path ce obj tx facts)
  (define leaf (vector-ref facts 1))
  (define key (vector-ref facts 2))
  ;; keys aimed at this element with an ALLOWED variant (a disallowed choice variant is left for
  ;; unknown-element-issues and is not counted toward cardinality). A leaf that is no choice has
  ;; one key, looked up; a choice's keys are found among the object's.
  (define matched
    (if key
        (if (hash-has-key? obj key) (list key) '())
        (for/list ([k (in-list (hash-keys obj))] #:when (allowed-key? leaf ce k)) k)))
  (define instances (append-map (lambda (k) (instances-of (hash-ref obj k))) matched))
  ;; a primitive carried ONLY by its `_name` sibling (extensions, no value — e.g. a data-absent-reason
  ;; on `_performedDateTime`) is PRESENT for cardinality (https://hl7.org/fhir/json.html#primitive)
  (define extension-only
    (if key
        (let ([under (vector-ref facts 3)])
          (if (and (hash-has-key? obj under) (not (hash-has-key? obj key))) (list (hash-ref obj under)) '()))
        (for*/list ([k (in-list (hash-keys obj))]
                    [n (in-value (symbol->string k))]
                    #:when (and (> (string-length n) 1) (char=? (string-ref n 0) #\_))
                    [base (in-value (string->symbol (substring n 1)))]
                    #:when (and (not (hash-has-key? obj base)) (allowed-key? leaf ce base)))
          (hash-ref obj k))))
  (define present (+ (length instances) (for/sum ([v (in-list extension-only)]) (length (instances-of v)))))
  (append
   ;; an empty JSON array is never valid — the property should be absent if it has no values
   (for/list ([k (in-list matched)] #:when (null? (hash-ref obj k)))
     (issue (code:issue-severity "error") (code:issue-type "structure") (child-loc path leaf) "array cannot be empty"))
   (append-map (lambda (k) (array-shape-issues ce (child-loc path leaf) k (hash-ref obj k))) matched)
   (cardinality-issues ce path leaf present)
   (append-map (lambda (k)
                 (define tc (matched-type leaf ce k))     ; the concrete (narrowed) type of this variant
                 (define v (hash-ref obj k))
                 (define at (here))
                 (define loc (child-loc path leaf))
                 (define (placed x i)
                   (define where (and at (if i (format "~a.~a[~a]" at k i) (format "~a.~a" at k))))
                   (define (checked)
                     (append (value-issues idx ce tc loc x tx)
                             (if key '() (type-slice-issues idx ce k loc where x tx))
                             (datatype-profile-issues ce loc where x tx)))
                   (if at (at-place loc where checked) (checked)))
                 (if (list? v)
                     (for/fold ([out '()] #:result (reverse out)) ([x (in-list v)] [i (in-naturals)])
                       (append (reverse (placed x i)) out))
                     (placed v #f)))
               matched)
   (primitive-element-issues idx ce path leaf (vector-ref facts 3) matched obj tx)
   (slice-issues idx path ce obj tx)))

;; array-shape-issues : ElementDef loc key jsexpr -> (listof Issue)
;; FHIR JSON writes an element that may repeat as an array, whatever a profile narrows it to, and
;; an element that holds one value as that value (https://hl7.org/fhir/json.html#repeating): a
;; list of one where one value belongs, or one value where a list belongs, is no FHIR JSON. Which
;; of the two an element is, is its BASE definition's maximum (`base.max`, which a snapshot
;; carries): an element whose snapshot says nothing of its base decides nothing.
(define (array-shape-issues ce loc k v)
  (define base (hash-ref ce 'base #f))
  (define base-max (and (hash? base) (hash-ref base 'max #f)))
  (define repeats? (and (string? base-max) (or (equal? base-max "*") (let ([n (string->number base-max)]) (and n (> n 1))))))
  (cond
    [(not (string? base-max)) '()]
    ;; (a list of several is over the element's maximum, which the cardinality check says)
    [(and (list? v) (pair? v) (null? (cdr v)) (equal? base-max "1"))
     (list (issue (code:issue-severity "error") (code:issue-type "structure") loc
                  (format "`~a` holds one value, but a list of one was given: write the value without the brackets" k)))]
    [(and (not (list? v)) repeats?)
     (list (issue (code:issue-severity "error") (code:issue-type "structure") loc
                  (format "`~a` may repeat, so its values are written as a list: write [ … ] around the value" k)))]
    [else '()]))

;; type-slice-issues : Index ElementDef key loc location|#f value tx -> (listof Issue)
;; A choice element's slice by type (`Observation.value[x]:valueQuantity`, what FSH's
;; `* valueQuantity …` compiles to) says more of a value of that type: its fixed or pattern value,
;; its range, its binding and constraints, and — below it — what a Quantity's `code` or `value`
;; must be. The walk read such a slice only inside a named slice, so `* valueInteger
;; ^maxValueInteger = 5` and `* valueQuantity.code = #kg` on a profile's own element held nothing.
(define (type-slice-issues idx ce k loc where x tx)
  (define id (hash-ref ce 'id #f))
  (define sl (and (string? id) (index-by-id idx (format "~a:~a" id k))))
  (if sl
      (append (fixed-pattern-issues sl loc x) (range-issues sl loc x) (binding-issues sl loc x tx)
              (constraint-issues-at sl loc where)
              (if (hash? x) (slice-member-issues idx (hash-ref sl 'id) (symbol->string k) loc where x tx) '())
              ;; the datatype profile the slice types the value with (an extension's
              ;; `value[x]:valueAddress`, an Address of the guide's own profile)
              (datatype-profile-issues sl loc where x tx))
      '()))

;; primitive-element-issues : Index ElementDef path leaf key|#f (listof key) jsexpr tx -> (listof Issue)
;; A primitive's `_key` object (FHIR JSON's place for its id and extensions) held to the element:
;; `{}` holds nothing; its children are the element's in the snapshot when a profile describes them
;; (US Core's `QuestionnaireResponse.questionnaire.extension:url`, at most one), else an id and
;; extensions, each extension walked as any extension is. Nothing in it was checked.
(define (primitive-element-issues idx ce path leaf under matched obj tx)
  ;; the `_` keys aimed at this element: a plain element's one; a choice's are found among the
  ;; object's — also where the value itself is not there (`_onsetDateTime` alone, a date known
  ;; only by its data-absent-reason: it was never walked, so nothing inside it was checked)
  (define keys
    (remove-duplicates
     (append (if under (list under) '())
             (for/list ([k (in-list matched)]) (string->symbol (string-append "_" (symbol->string k))))
             (if (choice-leaf? leaf)
                 (for*/list ([k (in-list (hash-keys obj))]
                             [n (in-value (symbol->string k))]
                             #:when (and (> (string-length n) 1) (char=? (string-ref n 0) #\_)
                                         (allowed-key? leaf ce (string->symbol (substring n 1)))))
                   k)
                 '()))))
  (define loc (child-loc path leaf))
  (define at (here))
  (append*
   (for/list ([u-key (in-list keys)] #:when (hash-has-key? obj u-key))
     (define name (substring (symbol->string u-key) 1))
     (define v (hash-ref obj u-key))
     (define (one x i)
       (define (go)
         (cond [(not (hash? x)) '()]
               [(zero? (hash-count x)) (empty-object-issues loc x)]
               [(pair? (child-elements idx loc)) (walk idx loc x tx)]
               [else (element-content-issues loc x tx)]))
       (if at (at-place loc (if i (format "~a.~a[~a]" at name i) (format "~a.~a" at name)) go) (go)))
     ;; a list's entries pair with the values' by position, a null where one of the two has
     ;; nothing (https://hl7.org/fhir/json.html#primitive): an entry that is null here with no
     ;; value at its position holds nothing at all
     (define beside (let ([vs (hash-ref obj (string->symbol name) #f)]) (if (list? vs) vs '())))
     (define (valueless? i) (or (>= i (length beside)) (eq? (list-ref beside i) 'null)))
     (if (list? v)
         (append* (for/list ([x (in-list v)] [i (in-naturals)])
                    (if (and (eq? x 'null) (valueless? i))
                        (list (issue (code:issue-severity "error") (code:issue-type "structure") loc
                                     (format "entry ~a of `~a` is null and `~a` has no value at that position: an entry holds a value or extensions"
                                             i u-key name)))
                        (one x i))))
         (one v #f)))))

;; element-content-issues : path jsexpr tx -> (listof Issue)   what an Element holds with no
;; definition of its own: an id and extensions
(define (element-content-issues loc x tx)
  (append
   (for/list ([k (in-list (hash-keys x))] #:unless (memq k '(id extension)))
     (issue (code:issue-severity "error") (code:issue-type "structure") (child-loc loc (symbol->string k))
            (format "element '~a' is not defined at ~a" k loc)))
   (let ([e (hash-ref x 'extension '())])
     (if (list? e)
         (append* (for/list ([x (in-list e)] [i (in-naturals)])
                    (define at (here))
                    (define (go) (if (hash? x) (extension-issues (child-loc loc "extension") x tx) '()))
                    (if at (at-place (child-loc loc "extension") (format "~a.extension[~a]" at i) go) (go))))
         '()))))

;; per-instance value checks, against the element's concrete (narrowed) type `tc`
;; value-issues : Index ElementDef type-code loc value tx -> (listof Issue)
(define (value-issues idx ce tc loc v tx)
  (within-binding ce tc tx
    (lambda ()
      (append (empty-object-issues loc v)
              (fixed-pattern-issues ce loc v)
              (range-issues ce loc v)
              (primitive-issues tc loc v)
              (ucum-issues tc loc v)
              (unknown-code-issues tc loc v)
              (binding-issues ce loc v tx)
              (reference-target-issues ce tc loc v tx)
              (recurse-issues idx ce tc loc v tx)))))

;; current-binding : thread cell of (cons value-set-url tx) | #f   the binding of the coded element
;; the walk is in. A CodeableConcept's codings are walked against the CodeableConcept datatype,
;; whose `coding` element has no binding: the one that decides them is the element's above.
(define current-binding (make-thread-cell #f))
;; within-binding : ElementDef type-code tx thunk -> any   the thunk with the binding in force for a
;; value of this element: its own; a Coding's enclosing one when it has none; none for other values
(define (within-binding ce tc tx thunk)
  (define b (hash-ref ce 'binding #f))
  (define vs (and (hash? b) (let ([u (hash-ref b 'valueSet #f)]) (and (string? u) (canonical-url u)))))
  (define saved (thread-cell-ref current-binding))
  (thread-cell-set! current-binding (cond [vs (cons vs tx)] [(equal? tc "Coding") saved] [else #f]))
  (begin0 (thunk) (thread-cell-set! current-binding saved)))

;; empty-object-issues : loc value -> (listof Issue)   `{}` says nothing: an element that is there
;; has a value, children or extensions (a fact about the JSON, whatever the definition says)
(define (empty-object-issues loc v)
  (if (and (hash? v) (zero? (hash-count v)))
      (list (issue (code:issue-severity "error") (code:issue-type "structure") loc "an object must have some content: `{}` holds nothing (leave the element out)"))
      '()))

;; unknown-code-issues : type-code loc value -> (listof Issue)
;; A Coding (and a Quantity that names a system) names a code of its system. When the packages in context hold that CodeSystem WHOLE
;; (content `complete`, its concepts listed) and the code is not one of them, the code does not
;; exist — whatever the element's binding (an extensible or example binding lets other SYSTEMS in,
;; not codes a system does not define). A system nothing here defines, one held in part, or a
;; version asked for that is not here decides nothing; nor does a coding under a binding whose
;; value set cannot say whether it holds the coding (one nothing here defines — a VSAC set
;; offline —, or one that takes systems whose content is not here). HL7's validator checks a code
;; against its system as part of the binding it decides, and says nothing of the code when it
;; cannot decide the binding; and the code systems a core package copies from terminology.hl7.org
;; are a release's snapshot, which a newer code is not in (fhir-examples' V-profile, sixth pass).
(define (unknown-code-issues tc loc v)
  (define system (and (hash? v) (hash-ref v 'system #f)))
  (define code (and (hash? v) (hash-ref v 'code #f)))
  ;; a Quantity's system and code are a coding too (a dose in `v3-orderableDrugForm`)
  (define r (and (or (equal? tc "Coding") (member tc quantity-types)) (string? system) (string? code) (context-terminology)))
  (define cs
    (and r (with-handlers ([exn:fail? (lambda (_) #f)])
             (let ([version (hash-ref v 'version #f)]) (if (string? version) (r system version) (r system))))))
  (cond
    [(not (and (hash? cs) (equal? (hash-ref cs 'resourceType #f) "CodeSystem")
               (equal? (hash-ref cs 'content #f) (code:codesystem-content-mode "complete")) (pair? (hash-ref cs 'concept '()))))
     '()]
    [(find-concept cs code) '()]
    [(undecided-binding? code system cs) '()]
    ;; a code system that is not case sensitive holds the code in any case
    [(and (not (eq? (hash-ref cs 'caseSensitive #f) #t))
          (for/or ([k (in-hash-keys (csix-by-code (cs-index cs)))]) (and (string? k) (string-ci=? k code))))
     '()]
    [else
     (list (issue (code:issue-severity "error") (code:issue-type "code-invalid") (string-append loc ".code")
                  (format "`~a` is not a code of ~a~a" code system
                          (did-you-mean code (filter string? (hash-keys (csix-by-code (cs-index cs))))))))]))

;; undecided-binding? : code system CodeSystem -> boolean   the walk is the base type's while a
;; profile's is made too; or the coding is under a binding that cannot say whether its value set
;; holds it AND the code system at hand may be a stale copy (below). A system that is whole as it
;; stands — FHIR's own (`http://hl7.org/fhir/…`, fixed with the version), a guide's own, a
;; terminology.hl7.org system read from the terminology package the guide declares — decides its
;; codes whatever the binding: HL7's validator says "Unknown code … in the CodeSystem …" under an
;; extensible binding to a value set nothing defines (fhir-examples' experiment J).
;; Where this departs from HL7's validator, by decision: it says nothing of such a code when a
;; sibling coding of the same concept is of a system it cannot check offline (SNOMED CT beside a
;; v2 table: US Core's specimens). A code its code system lacks does not exist either way.
(define (undecided-binding? code system cs)
  (define b (thread-cell-ref current-binding))
  (or (thread-cell-ref codes-left?)
      (and b (stale-copy? cs)
           (or (partial-value-set? (car b))
               (eq? (member? (cdr b) (car b) code system) 'unknown)))))
;; stale-copy? : CodeSystem -> boolean   a terminology.hl7.org code system with no terminology
;; package in context: what is at hand is then a FHIR core package's copy, a release's snapshot,
;; which a code added since is not in
(define (stale-copy? cs)
  (and (regexp-match? #rx"^http://terminology[.]hl7[.]org/" (hash-ref cs 'url ""))
       (not (terminology-package-in-context?))))
(define terminology-package-in-context?
  (context-memo (lambda ()
                  (for/or ([p (in-list (or (sd-context) '()))])
                    (define-values (_base name _dir) (split-path p))
                    (and (path? name) (regexp-match? #rx"^hl7[.]terminology" (path->string name)))))))
;; partial-value-set? : url -> boolean   the value set imports one nothing in context defines (US
;; Core's location types import a VSAC set): what it holds cannot be known here
(define (partial-value-set? vs)
  (define r (context-terminology))
  (and r (hash-ref! (hash-ref! partial-sets r make-hash) vs
                    (lambda () (pair? (with-handlers ([exn:fail? (lambda (_) '())]) (missing-imports r vs)))))))
(define partial-sets (make-weak-hasheq))
;; codes-left-to-profiles : thunk -> any   the base type's walk when a profile is walked as well: a
;; code's check against its system is the profile's, under the binding the profile puts in force
;; (US Core's Specimen.type is bound to a VSAC set, the base's to v2-0487 as an example)
(define codes-left? (make-thread-cell #f))
(define (codes-left-to-profiles thunk)
  (define saved (thread-cell-ref codes-left?))
  (thread-cell-set! codes-left? #t)
  (begin0 (thunk) (thread-cell-set! codes-left? saved)))

;; ucum-issues : type-code loc value -> (listof Issue)   a Quantity coded in UCUM must carry a UCUM
;; code: `mmHg` is not one (`mm[Hg]` is), and a unit nobody can convert breaks every comparison made
;; on it. A warning, not an error: HL7's own published examples write `m^2` (mCODE's body surface
;; area), and they must validate; the nearest common clinical unit is suggested.
(define quantity-types '("Quantity" "SimpleQuantity" "Age" "Duration" "Distance" "Count" "MoneyQuantity"))
(define (ucum-issues tc loc v)
  (cond
    [(and (hash? v)
          (equal? (hash-ref v 'system #f) "http://unitsofmeasure.org")
          (member tc quantity-types)
          (string? (hash-ref v 'code #f))
          (not (ucum-valid? (hash-ref v 'code))))
     (define code (hash-ref v 'code))
     ;; a warning: published examples write `m^2` (mCODE), and the never-over-report gate holds
     (list (issue (code:issue-severity "warning") (code:issue-type "code-invalid") (string-append loc ".code")
                  (format "`~a` is not a UCUM unit~a" code (ucum-suggestion code))))]
    [else '()]))
;; recurse into a complex value (of concrete type `tc`): nested resource | backbone | datatype jump
;; recurse-issues : Index ElementDef type-code loc value tx -> (listof Issue)
(define (recurse-issues idx ce tc loc v tx)
  (cond
    [(list? v) (append-map (lambda (x) (recurse-issues idx ce tc loc x tx)) v)]
    [(not (hash? v)) '()]
    [(string? (hash-ref v 'resourceType #f))          ; an inlined independent resource
     (let ([ti (type-index (hash-ref v 'resourceType))]
           [contained? (equal? (hash-ref ce 'path #f) (string-append (root-of (hash-ref ce 'path "")) ".contained"))]
           [claimed (claimed-indexes v)])
       (if ti
           (append
            (re-rooted (hash-ref v 'resourceType)
                       (lambda ()
                         ;; a contained resource's `#id` names a resource contained beside it; any
                         ;; other inlined resource (a Bundle's entry) has its own
                         (define outer (thread-cell-ref current-contained-ids))
                         (unless contained? (thread-cell-set! current-contained-ids (contained-ids v)))
                         (define (base) (in-scope v contained? (lambda () (walk ti (hash-ref v 'resourceType) v tx))))
                         ;; with a profile of its own walked too, the codes are the profile's to decide
                         (begin0 (if (pair? claimed) (codes-left-to-profiles base) (base))
                                 (thread-cell-set! current-contained-ids outer))))
            ;; the profiles it claims itself (a Bundle's entry, a contained resource): held to
            ;; each as a resource on its own is
            (if (pair? claimed)
                (relocated (held-issues v claimed tx #:contained? contained?) (hash-ref v 'resourceType) (here))
                '()))
           '()))]
    ;; a datatype whose definition lists only some of its elements under this one: a published
    ;; snapshot gives a choice of several types (`medication[x]`: CodeableConcept | Reference) the
    ;; children every type shares, `id` and `extension`, and no more. The value's own type says
    ;; which elements there are; the listed children say more of theirs. Read as all there are,
    ;; QI-Core's own example was refused: "element 'text' is not defined at
    ;; MedicationDispense.medication[x]".
    [(and (pair? (child-elements idx (hash-ref ce 'path))) (partial-children? idx ce tc))
     (append (re-rooted tc (lambda () (walk (type-index tc) tc v tx)))
             (walk idx (hash-ref ce 'path) v tx #:listed-only? #t))]
    [(pair? (child-elements idx (hash-ref ce 'path)))  ; a backbone element (inline children)
     (walk idx (hash-ref ce 'path) v tx)]
    ;; an element defined as another of the same definition (`contentReference`: a
    ;; QuestionnaireResponse's `item.item` is `#QuestionnaireResponse.item`) is walked against it;
    ;; nested items, answers and their items were never checked
    [(referenced-element idx ce)
     => (lambda (target) (re-rooted (cdr target) (lambda () (walk (car target) (cdr target) v tx))))]
    [else                                               ; a complex datatype -> jump to its own SD
     ;; An Extension is walked against the Extension datatype (its url, its one value of a FHIR
     ;; type, its own extensions): it was skipped as opaque, so nothing inside an extension was
     ;; ever checked — an element the type lacks, a date that is no date, a second value. (HL7's
     ;; validator, over changed copies of a guide's examples, found it: fhir-examples'
     ;; value-experiment/verify.) The other abstract types stay unwalked: they say nothing of
     ;; what a value holds.
     (cond [(not tc) '()]
           [(equal? tc "Extension") (extension-issues loc v tx)]
           [(opaque-type? tc) '()]
           [(type-index tc) => (lambda (ti) (re-rooted tc (lambda () (walk ti tc v tx))))]
           [else '()])]))

;; partial-children? : Index ElementDef type-code|#f -> boolean   does the value's datatype define
;; an element the definition does not list under this one (so the listed children are not all
;; the value may hold)? Kept with the element, by type.
(define partial-answers (make-weak-hasheq))
(define (partial-children? idx ce tc)
  (define by-type (hash-ref! partial-answers ce make-hash))
  (hash-ref! by-type tc
             (lambda ()
               (define ti (and tc (not (opaque-type? tc)) (not (equal? tc "Extension")) (type-index tc)))
               (define path (hash-ref ce 'path))
               (and ti
                    (let ([listed (for/hash ([c (in-list (child-elements idx path))])
                                    (values (regexp-replace #rx"^.*[.]" (hash-ref c 'path "") "") #t))])
                      (for/or ([c (in-list (child-elements ti tc))])
                        (not (hash-ref listed (regexp-replace #rx"^.*[.]" (hash-ref c 'path "") "") #f))))))))

;; referenced-element : Index ElementDef -> (cons Index path) | #f   the element a
;; `contentReference` names, with the definition it is an element of, when that has children
;; there. `#QuestionnaireResponse.item` is an element of this definition. `<url>#Type.element`
;; is an element of the definition the url names: a profile's snapshot writes its nested items
;; as `http://hl7.org/fhir/StructureDefinition/Questionnaire#Questionnaire.item`, the BASE
;; type's item, so what the profile says of `item` (its extension slices, their maxima) is not
;; said of an item inside an item — as HL7's validator reads it. A url that is no FHIR type's
;; (another profile's) is read in this definition, as before.
(define (referenced-element idx ce)
  (define r (hash-ref ce 'contentReference #f))
  (define m (and (string? r) (regexp-match #rx"^(.*)#(.+)$" r)))
  (define base (and m (regexp-match #rx"^http://hl7[.]org/fhir/StructureDefinition/([A-Za-z]+)$" (cadr m))))
  (define target-index (or (and base (type-index (cadr base))) idx))
  (and m (pair? (child-elements target-index (caddr m))) (cons target-index (caddr m))))

;; re-rooted : path (-> X) -> X   the walk continues against another definition (a datatype's, a
;; contained resource's) at the same place in the instance
(define (re-rooted root thunk)
  (define at (here))
  (if at (at-place root at thunk) (thunk)))

;; extension-issues : loc jsexpr tx -> (listof Issue)   one extension: what every extension must be
;; (ext-1), then its elements against its own definition — the StructureDefinition its url names,
;; when the packages in context hold it (its slices of nested extensions, the types its value may
;; take, its bindings) — else against the Extension datatype.
(define (extension-issues loc v tx)
  (define sd (extension-definition v))
  (define idx (or (and sd (idx-of sd)) (extension-index)))
  (append (extension-content-issues loc v)
          (cond [(not idx) '()]
                [(and sd (core-copy? sd)) (parameterize ([bindings-decided? #f]) (re-rooted "Extension" (lambda () (walk idx "Extension" v tx))))]
                [else (append (if sd (extension-context-issues loc sd) '())
                              (re-rooted "Extension" (lambda () (append (walk idx "Extension" v tx)
                                                                        (if sd (extension-constraint-issues idx) '())))))])))

;; extension-context-issues : loc StructureDefinition -> (listof Issue)   where an extension may be
;; used: its definition's `context`. Decided only when every context names an element of a
;; resource by its path (`Observation.component`, `Patient`) and the extension sits in a resource's
;; own element — at the resource or in one of its backbone elements. An extension inside a
;; datatype (the walk is then the datatype's and does not know the element), a context given as
;; FHIRPath or as another extension, or as a datatype or an abstract type, decides nothing. It
;; was not read at all: an extension defined for `Observation.component` passed on the
;; Observation itself (fhir-examples' experiment N2; HL7's validator refuses it).
(define (extension-context-issues loc sd)
  (define holder (regexp-replace #rx"[.](modifierExtension|extension)$" loc ""))
  (define contexts (let ([c (hash-ref sd 'context '())]) (if (list? c) c '())))
  (define expressions
    (for/list ([c (in-list contexts)])
      (and (hash? c) (equal? (hash-ref c 'type #f) (code:extension-context-type "element")) (hash-ref c 'expression #f))))
  (define (plain p) (regexp-replace* #rx"\\[x\\]" (regexp-replace* #rx":[^.]+" p "") ""))
  (cond
    [(or (null? contexts) (not (andmap string? expressions))) '()]
    [(not (and (resource-rooted? holder) (andmap resource-rooted? expressions))) '()]
    [(member (plain holder) (map plain expressions)) '()]
    [else
     (list (issue (code:issue-severity "error") (code:issue-type "invalid") loc
                  (format "the extension ~a is not allowed here, on ~a: its definition allows it on ~a"
                          (hash-ref sd 'url "") holder (string-join expressions ", "))))]))

;; resource-rooted? : path -> boolean   the path begins at a concrete resource type
(define (resource-rooted? path)
  (define sd (with-handlers ([exn:fail? (lambda (_) #f)]) (resolve-sd-raw (car (string-split path ".")))))
  (and (hash? sd) (equal? (hash-ref sd 'kind #f) (code:structure-definition-kind "resource")) (not (eq? (hash-ref sd 'abstract #f) #t))
       (not (equal? (hash-ref sd 'derivation #f) (code:type-derivation-rule "constraint")))))

;; extension-constraint-issues : Index -> (listof Issue)   the constraints an extension's own
;; definition states (`Extension: SalineBolus` with `* valueQuantity.value obeys ext-saline`),
;; evaluated on the extension the walk is at: its typed value is found in the resource by its
;; place. They were not evaluated at all. Nothing when the extension is not found there (one on
;; a primitive, under its `_` key).
(define (extension-constraint-issues idx)
  (define extension (node-at (here)))
  (define root (thread-cell-ref current-root-node))
  (cond
    [(not (and extension root)) '()]
    [(ir?) ((ir-hook 1) idx extension root #f)]
    [else
     (append-map
      (lambda (st)
        (append-map (lambda (c) (append-map (lambda (f) (check-constraint c f (site-path st) root))
                                            (focus-items (site-rel st) extension)))
                    (site-constraints st)))
      (invariant-sites idx))]))

;; extension-definition : jsexpr -> StructureDefinition | #f   the definition an extension's url names
(define (extension-definition v)
  (define url (hash-ref v 'url #f))
  (define sd (and (string? url) (regexp-match? #rx":" url) (resolve-sd-raw url)))
  (and (hash? sd) (equal? (hash-ref sd 'type #f) "Extension") sd))

;; core-copy? : StructureDefinition -> boolean   an extension as a core package published it (its
;; version is the FHIR version's). Those extensions have been maintained since in the extensions
;; package, and their value sets have grown: FHIR 4.0.1's copy of `structuredefinition-wg` binds a
;; work group to a value set without `cgp` or `cic`, which every US Core and mCODE value set
;; published since carries. So what such a copy says of the SHAPE of the extension is held (the
;; types its value takes, its nested extensions), and its bindings are left undecided: the
;; validator cannot know the codes added since.
(define (core-copy? sd)
  (and (string? (hash-ref sd 'version #f)) (equal? (hash-ref sd 'version) (hash-ref sd 'fhirVersion #f))
       (regexp-match? #rx"^http://hl7.org/fhir/StructureDefinition/" (hash-ref sd 'url ""))))

;; bindings-decided? : are required bindings decided in the walk under way? (not inside an
;; extension whose definition is a core package's copy)
(define bindings-decided? (make-parameter #t))

;; extension-content-issues : loc jsexpr -> (listof Issue)   ext-1, decided on the JSON: an
;; extension has a value or nested extensions — one of the two, not both, not neither. (The
;; invariant itself is among the universal ones not evaluated as FHIRPath.) A value given only by
;; its `_value…` sibling is a value.
(define (extension-content-issues loc v)
  (define value? (for/or ([k (in-hash-keys v)]) (regexp-match? #px"^_?value[A-Z]" (symbol->string k))))
  (define nested? (pair? (let ([e (hash-ref v 'extension #f)]) (if (list? e) e '()))))
  (cond [(and value? nested?)
         (list (issue (code:issue-severity "error") (code:issue-type "invariant") loc "an extension has a value or extensions, not both (ext-1)"))]
        [(or value? nested? (zero? (hash-count v))) '()]
        [else (list (issue (code:issue-severity "error") (code:issue-type "invariant") loc "an extension has a value or extensions: this one has neither (ext-1)"))]))

;; ---- rule functions --------------------------------------------------------------------------
;; cardinality-issues : ElementDef path leaf count -> (listof Issue)   fewer than the element's
;; minimum, or more than its maximum
(define (cardinality-issues ce path leaf count)
  (define b (bounds ce))
  (define minv (car b))
  (define maxv (cdr b))
  (cond
    [(< count minv)
     (list (issue (code:issue-severity "error") (code:issue-type "required") (child-loc path leaf)
                  (format "minimum required = ~a, but found ~a" minv count)))]
    [(and maxv (> count maxv))
     (list (issue (code:issue-severity "error") (code:issue-type "structure") (child-loc path leaf)
                  (format "maximum allowed = ~a, but found ~a" (hash-ref ce 'max) count)))]
    [else '()]))

;; unknown-element-issues : path jsexpr (listof ElementDef) -> (listof Issue)   keys no child
;; element (nor a `_` sibling of one) accounts for
(define (unknown-element-issues path obj children)
  (define known (known-keys children path))
  (for/list ([k (in-list (hash-keys obj))]
             #:unless (or (eq? k 'resourceType)
                          (char=? (string-ref (symbol->string k) 0) #\_)   ; primitive _field sibling
                          ;; the key of a child that is no choice
                          (hash-ref (car known) k #f)
                          ;; a disallowed choice variant (allowed-key? #f) is NOT known -> flagged here
                          (for/or ([ce (in-list (cdr known))]) (allowed-key? (elem-leaf ce path) ce k))))
    (issue (code:issue-severity "error") (code:issue-type "structure") (string-append path "." (symbol->string k))
           (format "element '~a' is not defined at ~a~a" k path
                   (did-you-mean (symbol->string k)
                                 (for/list ([ce (in-list children)]) (regexp-replace #rx"\\[x\\]$" (elem-leaf ce path) "")))))))

;; known-keys : (listof ElementDef) path -> (cons (hasheq key -> #t) (listof ElementDef))   the keys
;; of the children that are no choice, and the children that are one. Kept with the list of
;; children (an index answers the same list for a path): each key of each object was looked for
;; among the children one by one.
(define keys-of-children (make-weak-hasheq))
(define (known-keys children path)
  (or (hash-ref keys-of-children children #f)
      (let ([known (cons (for/hasheq ([ce (in-list children)] #:when (leaf-key ce path)) (values (leaf-key ce path) #t))
                         (for/list ([ce (in-list children)] #:unless (leaf-key ce path)) ce))])
        (unless (null? children) (hash-set! keys-of-children children known))
        known)))

;; fixed[x] must equal; pattern[x] must be contained (recursive subset)
;; fixed-pattern-issues : ElementDef loc value -> (listof Issue)
(define (fixed-pattern-issues ce loc v)
  (define fp (fixed+pattern ce))
  (if (or (car fp) (cdr fp)) (fixed-pattern-issues* ce loc v) '()))
(define (fixed-pattern-issues* ce loc v)
  (append
   (cond [(choice-value ce "fixed") => (lambda (fx) (if (equal? (prune fx) (prune v)) '()
                                                        (list (issue (code:issue-severity "error") (code:issue-type "value") loc (format "value does not match fixed value ~a" (compact fx))))))]
         [else '()])
   (cond [(choice-value ce "pattern") => (lambda (pt) (if (json-contains? (prune pt) (prune v)) '()
                                                         (list (issue (code:issue-severity "error") (code:issue-type "value") loc (format "value does not match required pattern ~a" (compact pt))))))]
         [else '()])))

;; ---- minValue[x], maxValue[x] ---------------------------------------------------------------
;; An element's least and greatest permitted value (ElementDefinition.minValue[x], maxValue[x]:
;; a number, a Quantity, a date or time). Neither was read: a profile's `* value[x]
;; ^maxValueInteger = 24` passed 25 (fhir-examples' experiment N2; HL7's validator refuses it).
;; range-issues : ElementDef loc value -> (listof Issue)
(define (range-issues ce loc v)
  (define b (bounds-of ce))
  (if (or (car b) (cdr b))
      (append (bound-issue (car b) v loc '< "less than permitted minimum")
              (bound-issue (cdr b) v loc '> "greater than permitted maximum"))
      '()))

;; bounds-of : ElementDef -> (cons minValue|#f maxValue|#f)   found once an element
(define value-limits (make-weak-hasheq))
(define (bounds-of ce)
  (hash-ref! value-limits ce (lambda () (cons (choice-value* ce "minValue") (choice-value* ce "maxValue")))))

;; bound-issue : jsexpr|#f jsexpr loc (or '< '>) string -> (listof Issue)   the value on the wrong
;; side of a limit; nothing when the two cannot be compared
(define (bound-issue limit v loc side words)
  (define order (and limit (compared v limit)))
  (if (eq? order side)
      (list (issue (code:issue-severity "error") (code:issue-type "value") loc (format "value ~a is ~a value of ~a" (compact v) words (compact limit))))
      '()))

;; compared : jsexpr jsexpr -> '< | '= | '> | #f   a value against a limit. Decided for two
;; numbers; two Quantities of one unit (the same system and code, or a limit that names none);
;; two dates or times written to the same precision in the same zone (as text they are then in
;; order). Anything else is not decided: a unit to convert, a partial date against a full one.
(define (compared v limit)
  (define (number-of x) (cond [(jnum? x) (jnum-value x)] [(real? x) x] [else #f]))
  (define (order a b) (cond [(< a b) '<] [(> a b) '>] [else '=]))
  (cond
    [(and (number-of v) (number-of limit)) (order (number-of v) (number-of limit))]
    [(and (hash? v) (hash? limit))
     (define a (number-of (hash-ref v 'value #f)))
     (define b (number-of (hash-ref limit 'value #f)))
     (and a b
          (or (not (hash-ref limit 'code #f))
              (and (equal? (hash-ref v 'code #f) (hash-ref limit 'code #f))
                   (equal? (hash-ref v 'system #f) (hash-ref limit 'system #f))))
          (order a b))]
    [(and (string? v) (string? limit) (same-form? v limit))
     (cond [(string<? v limit) '<] [(string>? v limit) '>] [else '=])]
    [else #f]))

;; same-form? : string string -> boolean   two dates or times of one precision and zone
(define (same-form? a b)
  (define (zone s) (cond [(regexp-match #px"(Z|[+-]\\d\\d:\\d\\d)$" s) => car] [else ""]))
  (and (= (string-length a) (string-length b))
       (regexp-match? #px"^\\d" a) (regexp-match? #px"^\\d" b)
       (equal? (zone a) (zone b))))

;; compact : jsexpr -> string   the expected value, as JSON, in the message (what a reader — or a
;; model fixing its output — needs to see); long values are cut
(define (compact v)
  (define s (with-handlers ([exn:fail? (lambda (_) (format "~a" v))]) (jsexpr->string (prune v))))
  (if (> (string-length s) 300) (string-append (substring s 0 300) "…") s))

;; the JSON representation a FHIR primitive must use (https://build.fhir.org/json.html#primitive):
;; numbers for the numeric types, a JSON boolean for boolean, a JSON string for everything else.
;; A decimal written as "1" (a string) is invalid JSON FHIR however well the lexeme parses — a
;; fact about the DOCUMENT, so reporting it can never be a false positive.
;; json-shape-issue : type-code loc value -> (listof Issue)
(define (json-shape-issue tc loc v)
  (define expected
    (case tc
      [("decimal" "integer" "integer64" "positiveInt" "unsignedInt") 'number]
      [("boolean") 'boolean]
      [else 'string]))
  (define actual
    (cond [(jnum? v) 'number] [(number? v) 'number] [(boolean? v) 'boolean]
          [(string? v) 'string] [else 'other]))
  (if (or (eq? actual 'other) (eq? actual expected))
      '()
      (list (issue (code:issue-severity "error") (code:issue-type "invalid") loc
                   (format "~a must be a JSON ~a, not a ~a" tc expected actual)))))

;; primitive-issues : type-code|#f loc value -> (listof Issue)   a scalar primitive value: its JSON
;; shape, then its lexical form
(define (primitive-issues tc loc v)
  (cond
    [(or (not tc) (not (primitive-code? tc)) (hash? v) (list? v)) '()]   ; only scalar primitives
    [else
     (define shape (json-shape-issue tc loc v))
     (if (pair? shape) shape (append (lexical-issues tc loc v) (local-canonical-issues tc loc v)))]))

;; current-contained-ids : thread cell of (listof string) | #f   the ids of the resources contained
;; in the resource being walked (#f outside a walk)
(define current-contained-ids (make-thread-cell #f))
;; contained-ids : jsexpr -> (listof string)
(define (contained-ids resource)
  (define cs (and (hash? resource) (hash-ref resource 'contained #f)))
  (if (list? cs) (for/list ([c (in-list cs)] #:when (and (hash? c) (string? (hash-ref c 'id #f)))) (hash-ref c 'id)) '()))
;; root-of : path -> string   `Questionnaire.contained` -> `Questionnaire`
(define (root-of path) (car (string-split path "." #:trim? #f)))
;; local-canonical-issues : type-code loc value -> (listof Issue)
;; A canonical written `#id` names a resource contained in this one (a Questionnaire's
;; `answerValueSet`: `#vs1`); with none of that id it names nothing. A fact of the document, as
;; HL7's validator reports it ("no matching target").
(define (local-canonical-issues tc loc v)
  (define ids (thread-cell-ref current-contained-ids))
  (cond [(and (equal? tc "canonical") (string? v) (list? ids)
              (regexp-match? #rx"^#." v)
              (not (member (car (string-split (substring v 1) "|")) ids)))
         (list (issue (code:issue-severity "error") (code:issue-type "invalid") loc
                      (format "`~a` names a resource contained in this one, and none contained here has the id `~a`~a"
                              v (substring v 1) (did-you-mean (substring v 1) ids))))]
        [else '()]))

;; lexical-issues : type-code loc value -> (listof issue)   the value against its primitive's
;; validating constructor (the JSON shape already right)
(define (lexical-issues tc loc v)
  (cond
    [else
     ;; decimals validate on a string LEXEME (make-decimal rejects Racket numbers): the exact jnum
     ;; lexeme when available (read-fhir-json), else the plain number's printed form; others on the value
     (define input (cond [(and (equal? tc "decimal") (jnum? v)) (jnum-lexeme v)]
                         [(and (equal? tc "decimal") (number? v)) (number->string v)]
                         [(jnum? v) (jnum-value v)]
                         [else v]))
     (define ctor (primitive-constructor tc))
     (cond [(not ctor) '()]
           [(let ([r (with-handlers ([exn:fail? (lambda (_) (err #f))]) (ctor input))]) (and (not (ok? r))))
            (define why (and (member tc '("date" "dateTime" "instant")) (string? input)
                             (calendar-problem input)))
            (list (issue (code:issue-severity "error") (code:issue-type "invalid") loc
                         (if why
                             (format "'~a' is not a valid ~a (~a)" input tc why)
                             (format "'~a' is not a valid ~a" input tc))))]
           ;; a canonical reference must not end in '|' (a version separator with no version)
           [(and (equal? tc "canonical") (string? input) (regexp-match? #rx"[|]$" input))
            (list (issue (code:issue-severity "error") (code:issue-type "invalid") loc "canonical URL cannot end in '|'"))]
           [else '()])]))

;; primitive-constructor : type-code -> constructor|#f   by code string (interned once per code;
;; only a found constructor is kept, so a lookup made before a tower registers stays open)
(define primitive-ctors (make-hash))
(define ctors-of-codes (make-weak-hasheq))        ; the code string itself (an element's own) -> constructor
(define (primitive-constructor tc)
  (or (hash-ref ctors-of-codes tc #f)
      (let ([c (or (hash-ref primitive-ctors tc #f)
                   (let ([c (constructor-of (string->symbol tc))])
                     (when c (hash-set! primitive-ctors tc c))
                     c))])
        (when c (hash-set! ctors-of-codes tc c))
        c)))

;; required binding: a bound `code`/coded value must be a member of the ValueSet. Membership comes
;; from the tx-service when one is supplied, else from the GENERATED offline expansions
;; (model/binding.rkt — populated by the loaded tower's terminology.rkt); both are exact, so a
;; 'no is never a false positive, and everything else stays fail-open.
;; binding-issues : ElementDef loc value tx -> (listof Issue)
(define (binding-issues ce loc v tx)
  (define b (hash-ref ce 'binding #f))
  (cond
    [(or (not (bindings-decided?)) (not (hash? b)) (not (equal? (hash-ref b 'strength #f) (code:binding-strength "required")))) '()]
    [else
     ;; the binding valueSet often carries a |version suffix; resolve against the canonical
     (define vs (let ([u (hash-ref b 'valueSet #f)]) (and (string? u) (canonical-url u))))
     (define codes (coded-values ce v))               ; (listof (cons system code))
     (cond
       [(not vs) '()]
       ;; a CodeableConcept that holds no code (its text alone, or codings without one): the
       ;; binding asks for a code from the value set, and there is none to be one
       [(and (null? (filter cdr codes)) (equal? (single-type-code ce) "CodeableConcept") (hash? v))
        (list (issue (code:issue-severity "error") (code:issue-type "code-invalid") loc
                     (format "no code given, and a code from the required value set ~a is needed (a CodeableConcept's text is not one)" vs)))]
       [(null? codes) '()]
       [(for/and ([c (in-list codes)]) (eq? (member? tx vs (cdr c) (car c)) 'no))
        ;; the code found, quoted (`femme`): the message named the value set, never the value
        (list (issue (code:issue-severity "error") (code:issue-type "code-invalid") loc (format "code ~a not in required value set ~a~a"
                                                        (string-join (map (lambda (c) (format "`~a`" (cdr c))) codes) ", ")
                                                        vs (if (for/and ([c (in-list codes)]) (eq? (car c) 'none))
                                                               " (a coding that names no system is in no value set: give its system)"
                                                               (code-hint vs codes)))))]
       [else '()])]))                                  ; any yes/unknown -> fail-open

;; code-hint : value-set-url (listof (cons system code)) -> string   what the value set does hold, from
;; its offline expansion: the closest codes, and every code when there are at most 20 ("" otherwise)
(define (code-hint vs codes)
  (define members (or (binding-expansion-codes vs) (context-codes vs)))
  (cond
    [(not (and members (pair? codes) (string? (cdr (car codes))))) ""]
    [else
     (define near (did-you-mean (cdr (car codes)) members))
     (if (<= (length members) 20)
         (format "~a; it holds ~a" near (string-join members ", "))
         near)]))

;; -> 'yes | 'no | 'unknown. tx first when present; then the offline expansion generated with the
;; tower; then the value sets of the packages in context — a profile's OWN value set (an FSH
;; project's `* gender from BinarySex (required)`, a guide's) is in no tower, and a caller that
;; supplied no terminology had such a binding decide nothing.
;; member? : tx|#f value-set-url code system|#f -> Membership
(define (member? tx vs code system)
  (if (eq? system 'none)
      (if (and (eq? (member/system? tx vs code #f) 'unknown) (not (context-codes vs))) 'unknown 'no)
      (member/system? tx vs code system)))
;; a Coding that names no system has no defined meaning, and every member of a value set has its
;; system: it is in none — where the value set's members can be known at all (`codes-of` and
;; `coded-values` say 'none for it; a bare `code` is #f). One whose value set does not expand here
;; (a VSAC set offline) decides nothing, as before; one that expands in context, or whose code the
;; tower's expansion holds or lacks, is decided.
(define (member/system? tx vs code system)
  (define via-tx (if tx (tx-member? tx vs code system) 'unknown))
  ;; a coding names its system, and the tower's expansion holds codes alone (`active` of some
  ;; other system read as Condition's): the packages in context, which know the systems, are asked
  ;; first for a coding
  (define via-context
    (if (and system (eq? via-tx 'unknown))
        (let ([r (context-terminology)]) (if r (tx-member? r vs code system) 'unknown))
        'unknown))
  (cond
    [(not (eq? via-tx 'unknown)) via-tx]
    [(not (eq? via-context 'unknown)) via-context]
    [(binding-expansion vs) => (lambda (exp) (if (hash-ref exp code #f) 'yes 'no))]
    [(and (not system) (context-terminology)) => (lambda (r) (tx-member? r vs code system))]
    [else 'unknown]))

;; context-terminology : -> resolver | #f   the terminology of the packages in context, one resolver
;; per package list (its package indexes and expansions are kept with it)
(define context-resolver
  (context-memo (lambda () (let ([pkgs (sd-context)]) (and (pair? pkgs) (box (packages->resolver pkgs)))))))
(define (context-terminology)
  (define kept (context-resolver))
  (and kept (unbox kept)))

;; context-codes : value-set-url -> (listof string) | #f   the codes of a value set the packages in
;; context define, for the hint (#f when it does not expand there)
(define (context-codes vs)
  (define r (context-terminology))
  (define contains
    (and r (with-handlers ([exn:fail? (lambda (_) #f)])
             (let ([e (hash-ref (expand/json r vs) 'expansion #f)]) (and (hash? e) (hash-ref e 'contains #f))))))
  (and (pair? contains)
       (for/list ([c (in-list contains)] #:when (string? (hash-ref c 'code #f))) (hash-ref c 'code))))

;; value/pattern discriminator slicing: each declared slice with min>=1 must have >=min matching
;; instances. Fail-open at every step: a slicing whose discriminators aren't all value/pattern, a
;; slice whose pinned value can't be resolved, or an undecidable per-instance match -> skip.
;; slice-issues : Index path ElementDef jsexpr [tx] -> (listof Issue)
(define (slice-issues idx path ce obj [tx #f] #:slices [given #f])
  (define slices (or given (element-slices idx ce)))
  (define discs (and (pair? slices) (discriminator-paths ce)))
  (cond
    [(or (null? slices) (not discs)) '()]
    [else
     (define leaf (elem-leaf ce path))
     (define entries (entries-of obj leaf))               ; (listof (cons entry location|#f))
     (define instances (map car entries))
     (define pinned (for/list ([sl (in-list slices)]) (cons sl (slice-pins idx sl discs))))
     (append
      ;; a slice that gives its value beside its discriminator (below it, or above it) and nothing
      ;; on it cannot be told
      ;; (said once for the element: the first such slice)
      (if (pair? entries)
          (for*/list ([sp (in-list (let ([first-such (for/first ([sp (in-list pinned)]
                                                                 #:when (and (not (cdr sp)) (pinned-beside idx (car sp) discs)))
                                                      sp)])
                                     (if first-such (list first-such) '())))]
                      [beside (in-value (pinned-beside idx (car sp) discs))] #:when beside)
            (define name (hash-ref (car sp) 'sliceName))
            (issue (code:issue-severity "error") (code:issue-type "invalid") (child-loc path leaf)
                   (format "the slicing of `~a` cannot be evaluated: slice '~a' gives a value at `~a`, ~a its discriminator `~a`, and none on `~a` itself. ~a"
                           leaf name (cdr beside) (if (below? beside) "below" "above") (car beside) (car beside)
                           (if (below? beside)
                               (format "Give the value on `~a` (in FSH: `* ~a[~a].~a = …`)" (car beside) leaf name (car beside))
                               (format "Slice by `~a` (in FSH: `* ~a ^slicing.discriminator.path = \"~a\"`)" (cdr beside) leaf (cdr beside))))))
          '())
      (append-map
       (lambda (sp)
         (define sl (car sp))
         (define minv (let ([m (hash-ref sl 'min 0)]) (if (integer? m) m 0)))
         (define maxv (let ([m (hash-ref sl 'max #f)]) (and (string? m) (string->number m))))
         (define pins (cdr sp))                          ; (listof (list disc-path kind value)) | #f
         (cond
           [(not pins) '()]                              ; undecidable -> skip
           [else
            (define memberships (for/list ([inst (in-list instances)]) (slice-membership pins inst tx)))
            (define n (count (lambda (m) (eq? m 'yes)) memberships))
            (define open (count (lambda (m) (eq? m 'unknown)) memberships))
            (append
             ;; too few even if every undecided entry were one
             (if (< (+ n open) minv)
                 (list (issue (code:issue-severity "error") (code:issue-type "required") (child-loc path leaf)
                              (format "slice '~a' requires ~a, found ~a" (hash-ref sl 'sliceName) minv n)))
                 '())
             (if (and (integer? maxv) (> n maxv))
                 (list (issue (code:issue-severity "error") (code:issue-type "structure") (child-loc path leaf)
                              (format "slice '~a' allows ~a, found ~a" (hash-ref sl 'sliceName) maxv n)))
                 '()))]))
       pinned)
      ;; a CLOSED slicing holds no entry outside its slices: one that is certainly of none of
      ;; them (every slice decidable, and the entry no member of any) is an error
      (if (and (equal? (hash-ref (hash-ref ce 'slicing (hasheq)) 'rules #f) (code:resource-slicing-rules "closed"))
               (for/and ([sp (in-list pinned)]) (cdr sp)))
          (for/list ([entry (in-list entries)]
                     #:when (hash? (car entry))
                     #:when (for/and ([sp (in-list pinned)]) (eq? (slice-membership (cdr sp) (car entry) tx) 'no)))
            (placed (child-loc path leaf) (cdr entry)
                    (lambda ()
                      (issue (code:issue-severity "error") (code:issue-type "structure") (child-loc path leaf)
                             (format "this entry is of none of the slices of `~a` (~a), and the slicing is closed"
                                     leaf (string-join (map (lambda (sp) (hash-ref (car sp) 'sliceName "?")) pinned) ", "))))))
          '())
      ;; an entry that matches exactly ONE slice is held to what the slice says of it, at every
      ;; depth. Every slice must be decidable, except one that constrains nothing at its
      ;; discriminator paths (no value, required binding or profile there), which claims no entry;
      ;; an ambiguous match, or a slice whose constraint we cannot read, -> skip (fail-open)
      (if (for/and ([sp (in-list pinned)]) (or (cdr sp) (slice-unconstrained? idx (car sp) discs)))
          (append-map
           (lambda (entry)
             (define inst (car entry))
             (define memberships
               (for/list ([sp (in-list pinned)] #:when (cdr sp) #:when (hash? inst))
                 (cons (car sp) (slice-membership (cdr sp) inst tx))))
             (define hits (for/list ([m (in-list memberships)] #:when (eq? (cdr m) 'yes)) (car m)))
             (if (and (= (length hits) 1) (not (for/or ([m (in-list memberships)]) (eq? (cdr m) 'unknown))))
                 (let ([sl (car hits)] [loc (child-loc path leaf)])
                   (placed loc (cdr entry)
                           (lambda ()
                             (append (constraint-issues-at sl loc (cdr entry))
                                     (slice-member-issues idx (hash-ref sl 'id "") (hash-ref sl 'sliceName "")
                                                          loc (cdr entry) inst tx)
                                     (datatype-profile-issues sl loc (cdr entry) inst tx)))))
                 '()))
           entries)
          '()))]))

;; entries-of : jsexpr leaf -> (listof (cons jsexpr location|#f))   the values `obj` holds for an
;; element, each with its place in the instance (`Observation.component[2]`) when the walk knows
;; where it is
(define (entries-of obj leaf)
  (define at (here))
  (for*/list ([k (in-list (hash-keys obj))] #:when (key-targets-leaf? leaf k)
              [v (in-value (hash-ref obj k))]
              [entry (in-list (if (list? v)
                                  (for/list ([x (in-list v)] [i (in-naturals)]) (cons x (and at (format "~a.~a[~a]" at k i))))
                                  (list (cons v (and at (format "~a.~a" at k))))))])
    entry))

;; placed : path location|#f (-> X) -> X   run `thunk` with the walk at this place, when there is one
(define (placed path location thunk)
  (if location (at-place path location thunk) (thunk)))

;; pinned-beside : idx slice (listof disc-path) -> (cons disc-path value-path) | #f
;; a discriminator path at which the slice says nothing (no fixed or pattern value, no required
;; binding) while an element BELOW it, or ABOVE it, carries a fixed or pattern value: `component`
;; sliced by `code` with `component[weight].code.coding.code = #29463-7`, or sliced by
;; `code.coding.code` with `component[weight].code = $loinc#29463-7`. HL7's validator refuses
;; every entry of such a slicing ("the discriminator [code] does not have fixed value, binding or
;; existence assertions"); matching by the value beside it would pass records the reference refuses.
(define (pinned-beside idx sl discs)
  (define id (hash-ref sl 'id #f))
  (define (value-at eid) (let ([e (index-by-id idx eid)]) (and (hash? e) (or (choice-value e "fixed") (choice-value e "pattern")))))
  (and (string? id)
       (for/or ([dp (in-list discs)] #:unless (or (by-profile? dp) (by-type? dp) (equal? dp "$this")))
         (define at (string-append id "." dp))
         (define on (index-by-id idx at))
         (and (not (value-at at))
              (not (and (hash? on) (required-value-set on)))
              (not (and (equal? dp "url") (extension-slice-url sl)))
              (or
               ;; below: an element under the discriminator's
               (for/or ([ce (in-list (index-elements idx))])
                 (define cid (hash-ref ce 'id #f))
                 (and (string? cid) (string-prefix? cid (string-append at "."))
                      (or (choice-value ce "fixed") (choice-value ce "pattern"))
                      (cons dp (string-append dp (substring cid (string-length at))))))
               ;; above: an element on the way to it
               (let ([steps (string-split dp ".")])
                 (for/or ([n (in-range 1 (length steps))])
                   (define above (string-join (take steps n) "."))
                   (and (value-at (string-append id "." above)) (cons dp above)))))))))
;; below? : (cons disc-path value-path) -> boolean   is the value below the discriminator?
(define (below? beside) (string-prefix? (cdr beside) (string-append (car beside) ".")))

;; slice-unconstrained? : idx slice (listof disc-path) -> boolean
;; does the slice leave every discriminator path open — no fixed/pattern value, no required or
;; extensible binding and no type profile on the slice ($this) or on any element at or below
;; <slice-id>.<disc-path>? Such a slice cannot be told by its discriminator, so it claims no entry.
(define (slice-unconstrained? idx sl discs)
  (define id (hash-ref sl 'id #f))
  (define (constrains? ce)
    (or (choice-value ce "fixed") (choice-value ce "pattern")
        (let ([b (hash-ref ce 'binding #f)])
          (and (hash? b) (member (hash-ref b 'strength #f) (list (code:binding-strength "required") (code:binding-strength "extensible"))) #t))
        (for/or ([t (in-list (hash-ref ce 'type '()))])
          (and (hash? t) (pair? (hash-ref t 'profile '()))))))
  (and (string? id)
       (for/and ([dp (in-list (map disc-path discs))])
         (if (equal? dp "$this")
             (not (constrains? sl))
             (let ([at (string-append id "." dp)])
               (for/and ([ce (in-list (index-elements idx))])
                 (define cid (hash-ref ce 'id #f))
                 (not (and (string? cid)
                           (or (equal? cid at) (string-prefix? cid (string-append at ".")) (string-prefix? cid (string-append at ":")))
                           (constrains? ce)))))))))

;; slice-member-issues : idx element-id slice-name loc location|#f entry tx -> issues
;; What the elements below `id` (a slice's id, then each of its children's in turn) say of the
;; entry, at every depth: cardinality, fixed / pattern values and required bindings on what is
;; present, choice variants the slice does not allow, and the constraints the slice's elements
;; carry, each evaluated on the value it is about. Only a slice's DIRECT children were held (a
;; profile's `component[weight].valueQuantity.system = $ucum` and an invariant on
;; `component[weight].valueQuantity.value` said nothing of any record). What the unsliced element
;; says of the entry is the unsliced walk's.
(define (slice-member-issues idx id name loc at inst tx)
  (define prefix (string-append id "."))
  (append*
   (for/list ([ce (in-list (index-elements idx))]
              #:when (let ([cid (hash-ref ce 'id #f)])
                       (and (string? cid) (string-prefix? cid prefix)
                            (not (regexp-match? #rx"[.:]" (substring cid (string-length prefix)))))))
     (define leaf (substring (hash-ref ce 'id) (string-length prefix)))
     (define matched (for/list ([k (in-list (hash-keys inst))] #:when (allowed-key? leaf ce k)) k))
     (define stray (for/list ([k (in-list (hash-keys inst))]
                              #:when (and (choice-leaf? leaf) (key-targets-leaf? leaf k) (not (allowed-key? leaf ce k))
                                          (pair? (elem-type-codes ce))))
                     k))
     (define here (string-append loc "." leaf))
     (append
      (for/list ([i (in-list (cardinality-issues ce loc leaf (for/sum ([k (in-list matched)]) (length (instances-of (hash-ref inst k))))))])
        (struct-copy issue-info i [msg (format "~a (slice '~a')" (issue-msg i) name)]))
      (for/list ([k (in-list stray)])
        (issue (code:issue-severity "error") (code:issue-type "structure") here
               (format "~a is not allowed in slice '~a' (~a: ~a)" k name leaf (string-join (elem-type-codes ce) " | "))))
      ;; the slices this element has INSIDE the slice (`…coding.extension:medicationClass` under a
      ;; typed choice's slice): their minima and maxima, and what each says of its entries. The
      ;; ordinary walk never comes here (it leaves a slice's elements to this function), so an
      ;; extension given twice inside such a coding passed.
      (let ([nested (slices-by-id idx (hash-ref ce 'id))])
        (if (null? nested) '() (slice-issues idx loc ce inst tx #:slices nested)))
      (append-map
       (lambda (k)
         (define v (hash-ref inst k))
         (append-map
          (lambda (x i)
            (define where (and at (if i (format "~a.~a[~a]" at k i) (format "~a.~a" at k))))
            (placed here where
                    (lambda ()
                      (append (fixed-pattern-issues ce here x) (range-issues ce here x) (binding-issues ce here x tx)
                              (constraint-issues-at ce here where)
                              ;; the datatype profile the slice types this element with
                              ;; (`Patient.contact:contact.address`, an Address of a profile)
                              (datatype-profile-issues ce here where x tx)
                              (if (hash? x)
                                  (append (slice-member-issues idx (hash-ref ce 'id) name here where x tx)
                                          ;; a choice's slice by type (`value[x]:valueQuantity`)
                                          (if (choice-leaf? leaf)
                                              (slice-member-issues idx (format "~a:~a" (hash-ref ce 'id) k) name here where x tx)
                                              '()))
                                  '())))))
          (instances-of v) (if (list? v) (range (length v)) (list #f))))
       matched)))))

;; slices-by-id : Index element-id -> (listof ElementDef)   the slices of the element with this ID
;; (`<id>:<name>`, no deeper): inside a slice, elements share a path with those outside it and
;; with other slices', so the slices are told by id
(define slices-of-id (make-weak-hasheq))            ; Index -> (hash element-id (listof ElementDef))
(define (slices-by-id idx id)
  (define table
    (hash-ref! slices-of-id idx
               (lambda ()
                 (for/fold ([t (hash)]) ([e (in-list (reverse (index-elements idx)))])
                   (define eid (hash-ref e 'id #f))
                   (define m (and (string? eid) (hash-ref e 'sliceName #f) (regexp-match #rx"^(.*):[^.:]+$" eid)))
                   (if m (hash-update t (cadr m) (lambda (l) (cons e l)) '()) t)))))
  (hash-ref table id '()))

;; ---- a slice's constraints -----------------------------------------------------------------
;; The walk is over the JSON; a constraint is evaluated on the typed value. So the typed resource
;; is kept beside the walk, and the value a slice's element is about is found in it by its place
;; (`Observation.component[2].valueQuantity.value` is FHIRPath, read leniently).
(define current-root-node (make-thread-cell #f))

;; ready : ast 'strict|'lenient -> (roots [externals] -> items)   an expression made ready to run
;; (fhirpath's `fhirpath-procedure`: what eval-fhirpath does, its arguments checked and the
;; expression compiled once), one per AST and mode. A constraint is evaluated at every element it
;; is stated on, of every resource: the procedure is what is kept. (Ephemeron tables: a procedure
;; refers to its AST.)
(define ready-lenient (make-ephemeron-hasheq))
(define ready-strict (make-ephemeron-hasheq))
(define (ready ast check)
  (define table (if (eq? check 'strict) ready-strict ready-lenient))
  (or (hash-ref table ast #f)
      (let ([run (fhirpath-procedure ast check)]) (hash-set! table ast run) run)))

;; node-at : location|#f -> item | #f   the one item at an instance location of the resource
(define (node-at location)
  (define root (thread-cell-ref current-root-node))
  (and root location
       (let ([items (with-handlers ([exn:fail? (lambda (_) '())])
                      ((ready (parse-fhirpath location) 'lenient) (list root)))])
         (and (pair? items) (null? (cdr items)) (car items)))))

;; constraint-issues-at : ElementDef path location|#f -> (listof Issue)   the element's own
;; constraints on the value at `location`; nothing when the value is not found there
(define (constraint-issues-at ce path location)
  (define cs (filter checked-constraint? (let ([c (hash-ref ce 'constraint '())]) (if (list? c) c '()))))
  (define focus (and (pair? cs) (node-at location)))
  (if focus
      (append-map (lambda (c) (check-constraint c focus path (thread-cell-ref current-root-node))) cs)
      '()))

;; A Disc is a path-string (a value or pattern discriminator), (by-profile path-string): a
;; `profile` discriminator, which tells a slice by the profile its element at the path is typed
;; with, or (by-type path-string): a `type` discriminator, which tells it by that element's type.
(struct by-profile (path) #:transparent)
(struct by-type (path) #:transparent)
;; disc-path : Disc -> path-string
(define (disc-path d) (cond [(by-profile? d) (by-profile-path d)] [(by-type? d) (by-type-path d)] [else d]))
;; the base element's discriminators, but ONLY when every declared discriminator is value, pattern,
;; profile or type (any other kind makes the whole slicing undecidable for us)
;; discriminator-paths : ElementDef -> (listof Disc) | #f
(define (discriminator-paths ce)
  (define slicing (hash-ref ce 'slicing #f))
  (define ds (and (hash? slicing) (hash-ref slicing 'discriminator #f)))
  (and (list? ds) (pair? ds)
       (let ([paths (for/list ([d (in-list ds)])
                      (define p (and (hash? d) (hash-ref d 'path #f)))
                      (and (string? p)
                           (cond [(member (hash-ref d 'type #f) (list (code:discriminator-type "value") (code:discriminator-type "pattern"))) p]
                                 [(equal? (hash-ref d 'type #f) (code:discriminator-type "profile")) (by-profile p)]
                                 [(equal? (hash-ref d 'type #f) (code:discriminator-type "type")) (by-type p)]
                                 [else #f])))])
         (and (andmap values paths) paths))))

;; ---- a datatype profile named by a type ------------------------------------------------------
;; An element, or a slice, may type its values with a PROFILE of a datatype: AU Core's
;; `Practitioner.identifier:hpii` is an Identifier `au-hpii` (a type, a fixed system, a required
;; value, three invariants). Nothing held a value to such a profile, and a slice told by a value
;; the profile pins (its `type`, by pattern) was not told at all (fhir-examples' value
;; experiment J: seventeen records HL7's validator refuses went through).

;; datatype-profile-index : ElementDef -> Index | #f
;; the profile the element's ONE type names, when it names exactly one and the packages in
;; context hold it as a constraint on that complex datatype. An Extension's profile is its
;; definition (extension-issues reads it); several profiles are a choice among them, a profile
;; nothing here defines or whose snapshot cannot be made says nothing (fail-open).
(define datatype-profile-indexes (context-memo make-weak-hasheq))   ; per context: ElementDef -> Index | #f
(define (datatype-profile-index ce)
  (define types (let ([t (hash-ref ce 'type '())]) (if (list? t) t '())))
  (define t (and (pair? types) (null? (cdr types)) (hash? (car types)) (car types)))
  (define ps (if t (let ([ps (hash-ref t 'profile '())]) (if (list? ps) ps '())) '()))
  (and (pair? ps) (null? (cdr ps)) (string? (car ps))
       (hash-ref! (datatype-profile-indexes) ce
                  (lambda ()
                    (define tc (hash-ref t 'code #f))
                    (define sd (and (string? tc) (or (equal? tc "Extension") (not (opaque-type? tc)))
                                    (resolve-sd-raw (canonical-url (car ps)))))
                    (and (hash? sd) (equal? (hash-ref sd 'type #f) tc)
                         (equal? (hash-ref sd 'kind #f) (code:structure-definition-kind "complex-type"))
                         (equal? (hash-ref sd 'derivation #f) (code:type-derivation-rule "constraint"))
                         ;; an Extension's definition is read where the extension is walked, by
                         ;; its url; a PROFILE of an extension (its url is another definition's:
                         ;; CH Core's place of birth is a profile of FHIR's patient-birthPlace)
                         ;; is nobody's but the element's that names it
                         (or (not (equal? tc "Extension"))
                             (not (equal? (extension-profile-url sd) (hash-ref sd 'url #f))))
                         (idx-of sd))))))

;; extension-profile-url : StructureDefinition -> string | #f   the url an extension of this
;; definition carries: what the definition fixes `Extension.url` to, else its own canonical
(define (extension-profile-url sd)
  (define (fixed-url elements)
    (for/or ([e (in-list (if (list? elements) elements '()))])
      (and (hash? e) (equal? (hash-ref e 'id (hash-ref e 'path #f)) "Extension.url")
           (let ([u (hash-ref e 'fixedUri #f)]) (and (string? u) u)))))
  (or (fixed-url (hash-ref (hash-ref sd 'differential (hasheq)) 'element '()))
      (fixed-url (hash-ref (hash-ref sd 'snapshot (hasheq)) 'element '()))
      (hash-ref sd 'url #f)))

;; datatype-profile-issues : ElementDef loc location|#f jsexpr tx -> (listof Issue)
;; what the datatype profile the element's type names says of one value: the profile's own
;; constraints on it, and its elements walked as a type's are (cardinality, fixed and pattern
;; values, bindings, its slices)
(define (datatype-profile-issues ce loc at v tx)
  (define pidx (and (hash? v) (datatype-profile-index ce)))
  (define root (and pidx (index-root pidx)))
  (cond [(not root) '()]
        [else
         (define path (hash-ref root 'path ""))
         (placed loc at
                 (lambda ()
                   (append (constraint-issues-at root loc at)
                           (re-rooted path (lambda () (walk pidx path v tx))))))]))

;; a slice's pinned value per discriminator: fixed[x]/pattern[x] on the slice element itself
;; ("$this") or on its child element at <slice-id>.<disc-path>. #f when the slice pins nothing at
;; any of its discriminators.
;; A discriminator whose path runs through slices of its own has a pin for each (below).
;; slice-pins : Index ElementDef (listof path-string) -> (listof Pin) | #f
(define (slice-pins idx sl discs)
  (define (pin-of elem)
    (and (hash? elem)
         (cond [(choice-value elem "fixed") => (lambda (v) (list 'fixed v))]
               [(choice-value elem "pattern") => (lambda (v) (list 'pattern v))]
               ;; a slice told by the value set its codes come from (US Core's
               ;; `category:us-core`: a value discriminator, a required binding)
               [(required-value-set elem) => (lambda (vs) (list 'binding vs))]
               [else #f])))
  ;; pins-at : Disc -> (listof Pin-value)   what the slice pins at one discriminator
  (define (pins-at disc)
    (cond [(by-profile? disc) (profile-pins-at (by-profile-path disc))]
          [(by-type? disc) (type-pins-at (by-type-path disc))]
          [else (value-pins-at disc)]))
  ;; type-pins-at : path-string -> (listof Pin-value)   the RESOURCE types the slice's element at
  ;; the path may be (`Bundle.entry:patient.resource` is a Patient): an entry is the slice's when
  ;; the resource it holds there is of one of them. A slice by a datatype's type (a choice's
  ;; `value[x]:valueQuantity`) is not told here: type-slice-issues holds those, by their key.
  (define (type-pins-at dp)
    (define id (hash-ref sl 'id #f))
    (define elem (if (equal? dp "$this") sl (and (string? id) (index-by-id idx (string-append id "." dp)))))
    (define codes (if (hash? elem) (filter string? (elem-type-codes elem)) '()))
    (if (and (pair? codes) (andmap concrete-resource-type? codes)) (list (list 'type codes)) '()))
  ;; profile-pins-at : path-string -> (listof Pin-value)   the profiles the slice types its element
  ;; at the path with (`Bundle.entry:Composition.resource` is a Resource, ch-core-composition): an
  ;; entry is the slice's when what it holds there meets one of them
  (define (profile-pins-at dp)
    (define id (hash-ref sl 'id #f))
    (define elem (if (equal? dp "$this") sl (and (string? id) (index-by-id idx (string-append id "." dp)))))
    (define urls
      (if (hash? elem)
          (for*/list ([t (in-list (let ([ts (hash-ref elem 'type '())]) (if (list? ts) ts '())))] #:when (hash? t)
                      [p (in-list (let ([ps (hash-ref t 'profile '())]) (if (list? ps) ps '())))] #:when (string? p))
            (canonical-url p))
          '()))
    (if (pair? urls) (list (list 'profile urls)) '()))
  (define (value-pins-at dp)
    (define id (hash-ref sl 'id #f))
    (define elem (if (equal? dp "$this") sl (and (string? id) (index-by-id idx (string-append id "." dp)))))
    (define direct
      (or (pin-of elem)
          ;; the value the slice's datatype profile pins there (`identifier:hpii`, an
          ;; Identifier `au-hpii`, told by the profile's `Identifier.type`)
          (and (not (equal? dp "$this"))
               (let* ([pidx (datatype-profile-index sl)]
                      [root (and pidx (index-root pidx))])
                 (and root (pin-of (index-by-id pidx (string-append (hash-ref root 'id "") "." dp))))))
          (and (equal? dp "url") (extension-slice-url sl))))
    (cond [direct (list direct)]
          [(and (string? id) (not (equal? dp "$this"))) (nested-pins idx id dp pin-of)]
          [else '()]))
  ;; A slice is told by the discriminators at which it says something, and is undecidable only
  ;; when it says nothing at any (HL7's validator: "None of the discriminators … have fixed value,
  ;; binding or existence assertions"). FR Core slices `Organization.identifier` by `system` and
  ;; `type`; its `finess` slice pins the system and nothing on `type`, and is told by the system.
  (define pins (for/list ([dp (in-list discs)]) (map (lambda (pin) (cons (disc-path dp) pin)) (pins-at dp))))
  ;; … but a slice told by the TYPE of a value that is no resource (an extension's value, a
  ;; choice) is not told here at all, whatever else it pins: two slices of one url that differ by
  ;; their value's type would each be taken for the other
  (and (ormap pair? pins)
       (not (for/or ([dp (in-list discs)] [ps (in-list pins)]) (and (by-type? dp) (null? ps))))
       (append* pins)))

;; nested-pins : Index element-id path (ElementDef -> Pin-value|#f) -> (listof Pin-value)
;; The values pinned at a discriminator's path when the path runs through slices of its own
;; (FHIR's blood pressure profile tells `component` by `code.coding.code`, and fixes the code at
;; `component:SystolicBP.code.coding:SBPCode.code`; AU Core adds `…coding:snomedSBP.code`): the
;; elements below the slice whose ids, their slice names left out, are the path. An entry is the
;; slice's when it holds EVERY value pinned inside a slice that is required all the way down, as
;; HL7's validator decides it (a SystolicBP whose SNOMED code is another is "a matching slice is
;; required, but not found"). A value pinned inside an optional slice tells nothing.
(define (nested-pins idx slice-id dp pin-of)
  (define want (string-append slice-id "." dp))
  (remove-duplicates
   (for*/list ([e (in-list (hash-ref (unsliced-ids idx) (without-slice-names want) '()))]
               [eid (in-value (hash-ref e 'id ""))]
               #:when (and (not (equal? eid want))
                           (string-prefix? eid (string-append slice-id "."))
                           (equal? (without-slice-names (substring eid (string-length slice-id)))
                                   (string-append "." dp))
                           (required-slices? idx slice-id eid))
               [pin (in-value (pin-of e))] #:when (and pin (memq (car pin) '(fixed pattern))))
     pin)))
;; required-slices? : Index element-id element-id -> boolean   is every slice named in `eid`
;; below `slice-id` required (min 1 or more)?
(define (required-slices? idx slice-id eid)
  (for/and ([m (in-list (regexp-match-positions* #rx":[^.:]+" eid (string-length slice-id)))])
    (define nested (index-by-id idx (substring eid 0 (cdr m))))
    (and nested (let ([n (hash-ref nested 'min 0)]) (and (number? n) (>= n 1))))))
;; without-slice-names : element-id -> string   `a.b:x.c` as `a.b.c`
(define (without-slice-names id) (regexp-replace* #rx":[^.:]+" id ""))
;; unsliced-ids : Index -> (hash string (listof ElementDef))   an index's elements by their ids
;; with the slice names left out
(define unsliced-of (make-weak-hasheq))
(define (unsliced-ids idx)
  (hash-ref! unsliced-of idx
             (lambda ()
               (for/fold ([t (hash)]) ([e (in-list (reverse (index-elements idx)))])
                 (define eid (hash-ref e 'id #f))
                 (if (string? eid) (hash-update t (without-slice-names eid) (lambda (l) (cons e l)) '()) t)))))

;; extension-slice-url : ElementDef -> Pin-value | #f
;; A slice of `extension` typed by ONE extension profile holds the entries whose url is that
;; profile's canonical (an extension's url is its definition's address): the pin a differential
;; never writes on `<slice>.url`. Without it a profile's `extension contains X named x 1..1` was
;; met by any extension at all.
(define (extension-slice-url sl)
  (define types (let ([t (hash-ref sl 'type '())]) (if (list? t) t '())))
  (define profiles
    (for*/list ([t (in-list types)] #:when (and (hash? t) (equal? (hash-ref t 'code #f) "Extension"))
                [p (in-list (let ([ps (hash-ref t 'profile '())]) (if (list? ps) ps '())))] #:when (string? p))
      (canonical-url p)))
  ;; the url such an extension carries: the profile's own, or — a profile of another extension —
  ;; the url it fixes (the slice was told by the profile's canonical, which no entry carries)
  (define (carried p)
    (define sd (resolve-sd-raw p))
    (or (and (hash? sd) (equal? (hash-ref sd 'type #f) "Extension") (extension-profile-url sd)) p))
  (and (= (length types) 1) (= (length profiles) 1) (list 'fixed (carried (car profiles)))))

;; required-value-set : ElementDef -> url | #f   the value set an element's codes are REQUIRED from
(define (required-value-set ce)
  (define b (hash-ref ce 'binding #f))
  (and (hash? b) (equal? (hash-ref b 'strength #f) (code:binding-strength "required"))
       (let ([u (hash-ref b 'valueSet #f)]) (and (string? u) (canonical-url u)))))

;; does the instance match EVERY pinned discriminator? fixed -> equality, pattern -> subset (both
;; on pruned values), binding -> one of its codes is in the value set; a dotted path navigates the
;; raw jsexpr (a list step matches any element). 'unknown when a value set cannot say.
;; slice-membership : (listof Pin) jsexpr tx -> Membership
(define (slice-membership pins inst tx)
  (define each
    (for/list ([pin (in-list pins)])
      (define dp (car pin))
      (define kind (cadr pin))
      (define targets (if (equal? dp "$this") (list inst) (json-at inst (string-split dp "."))))
      (case kind
        [(binding) (any-membership (append-map (lambda (t) (map (lambda (c) (member? tx (caddr pin) (cdr c) (car c))) (codes-of t))) targets))]
        ;; what stands there meets one of the profiles: a resource as a resource on its own
        ;; would, a value of a datatype as that datatype's profile is walked
        [(profile) (any-membership (for*/list ([t (in-list targets)] [u (in-list (caddr pin))]) (meets-profile t u tx)))]
        ;; the resource there is of one of the types
        [(type) (any-membership (for/list ([t (in-list targets)])
                                  (define rt (and (hash? t) (hash-ref t 'resourceType #f)))
                                  (cond [(not (string? rt)) 'unknown] [(member rt (caddr pin)) 'yes] [else 'no])))]
        [else
         (define pinned (prune (caddr pin)))
         (if (for/or ([t (in-list targets)])
               (if (eq? kind 'fixed) (equal? pinned (prune t)) (json-contains? pinned (prune t))))
             'yes 'no)])))
  (cond [(memq 'no each) 'no] [(memq 'unknown each) 'unknown] [else 'yes]))

;; any-membership : (listof Membership) -> Membership   is one of them a member?
(define (any-membership ms)
  (cond [(memq 'yes ms) 'yes] [(memq 'unknown ms) 'unknown] [else 'no]))

;; codes-of : jsexpr -> (listof (cons system|#f code))   a code, a Coding's, a CodeableConcept's
(define (codes-of v)
  (cond [(string? v) (list (cons #f v))]
        [(and (hash? v) (list? (hash-ref v 'coding #f)))
         (for/list ([c (in-list (hash-ref v 'coding))] #:when (and (hash? c) (string? (hash-ref c 'code #f))))
           (cons (coding-system c) (hash-ref c 'code)))]
        [(and (hash? v) (string? (hash-ref v 'code #f))) (list (cons (coding-system v) (hash-ref v 'code)))]
        [else '()]))

;; coding-system : Coding -> string | 'none   its system, or 'none when it names none
(define (coding-system c)
  (let ([s (hash-ref c 'system #f)]) (if (string? s) s 'none)))

;; all values at a dotted path within a raw jsexpr (lists fan out — also at the END of the path: a
;; discriminator on a repeating element, `category.coding`, matches when ANY coding does; returning the
;; list itself compared the pattern against the list and rejected every valid instance)
;; json-at : jsexpr (listof string) -> (listof jsexpr)
(define (json-at v segs)
  (cond [(null? segs) (if (list? v) v (list v))]
        [(list? v) (append-map (lambda (x) (json-at x segs)) v)]
        [(hash? v) (let ([nxt (hash-ref v (string->symbol (car segs)) #f)])
                     (if nxt (json-at nxt (cdr segs)) '()))]
        [else '()]))

;; ---- a resource inside a resource ------------------------------------------------------------
;; A Bundle's entry and a contained resource were walked against their base type and no more.
;; Three things say more of one, and HL7's validator holds it to each (fhir-examples'
;; compare/python, CH Core's documents: 20 of the 29 cases this validator passed and HL7's
;; refuses):
;;   - the profiles it claims itself in `meta.profile`;
;;   - the profiles a reference to it takes (`Composition.subject` is a Reference(ch-core-patient)),
;;     when the reference is resolved INSIDE the instance: a contained resource named `#id`, an
;;     entry of the same Bundle found by FHIR's rules for references in a Bundle
;;     (https://hl7.org/fhir/R4/bundle.html#references). A reference that leads out of the
;;     instance decides nothing, as before;
;;   - the profile a slice told by a `profile` discriminator types its element with
;;     (`Bundle.entry:Composition.resource`): the entry is the slice's when its resource meets it.
;; A Scope is where a reference inside a resource is resolved from: the resource whose contained
;; resources a `#id` names and whose entry's fullUrl a relative reference starts from
;; (`current-container`), and the Bundle it is an entry of (`current-bundle`).

;; A BundleContext is (bundle-context by-url url-of): the Bundle's entries' resources by fullUrl
;; (a fullUrl two entries carry names neither), and each resource's fullUrl by the resource itself
(struct bundle-context (by-url url-of))
(define current-container (make-thread-cell #f))
(define current-bundle (make-thread-cell #f))
;; current-verdicts : thread cell of (hasheq resource (hash url Verdict)) | #f   what one
;; validation has decided of a resource against a profile. A Verdict is (cons Membership reason):
;; the reason a sentence when the answer is 'no.
(define current-verdicts (make-thread-cell #f))

;; context-of : Bundle -> BundleContext
(define (context-of bundle)
  (define entries (let ([es (hash-ref bundle 'entry '())]) (if (list? es) es '())))
  (define-values (by-url url-of)
    (for/fold ([by-url (hash)] [url-of (hasheq)])
              ([e (in-list entries)]
               #:when (and (hash? e) (hash? (hash-ref e 'resource #f)) (string? (hash-ref e 'fullUrl #f))))
      (define r (hash-ref e 'resource))
      (values (hash-update by-url (hash-ref e 'fullUrl) (lambda (rs) (cons r rs)) '())
              (hash-set url-of r (hash-ref e 'fullUrl)))))
  (bundle-context by-url url-of))

;; in-scope : jsexpr boolean (-> X) -> X   the thunk with `resource` as the place references are
;; resolved from: a contained resource keeps its container's scope; a Bundle is the Bundle its
;; entries' references are looked up in
(define (in-scope resource contained? thunk)
  (define saved-container (thread-cell-ref current-container))
  (define saved-bundle (thread-cell-ref current-bundle))
  (define saved-verdicts (thread-cell-ref current-verdicts))
  (unless contained? (thread-cell-set! current-container resource))
  (when (equal? (hash-ref resource 'resourceType #f) "Bundle") (thread-cell-set! current-bundle (context-of resource)))
  (unless saved-verdicts (thread-cell-set! current-verdicts (make-hasheq)))
  (begin0 (thunk)
          (thread-cell-set! current-container saved-container)
          (thread-cell-set! current-bundle saved-bundle)
          (thread-cell-set! current-verdicts saved-verdicts)))

;; resolved-here : string -> jsexpr | #f   the resource a reference names, when it is in the
;; instance: `#id` a resource contained in the container; an absolute url or urn the entry of the
;; Bundle with that fullUrl; `Type/id` the entry whose fullUrl is the containing entry's RESTful
;; base and the reference (only when that entry's fullUrl is RESTful: FHIR's rule, and HL7's
;; validator's). Anything else is not resolved here.
(define (resolved-here ref)
  (define container (thread-cell-ref current-container))
  (define ctx (thread-cell-ref current-bundle))
  (cond
    [(and (> (string-length ref) 1) (char=? (string-ref ref 0) #\#))
     (define cs (and (hash? container) (hash-ref container 'contained #f)))
     (define found (for/list ([c (in-list (if (list? cs) cs '()))]
                              #:when (and (hash? c) (equal? (hash-ref c 'id #f) (substring ref 1))
                                          (string? (hash-ref c 'resourceType #f))))
                     c))
     (and (pair? found) (null? (cdr found)) (car found))]
    [(not ctx) #f]
    [else
     (define absolute
       (cond [(regexp-match? #rx"^(urn:uuid:|urn:oid:|https?://)" ref) ref]
             [(regexp-match? #px"^[A-Za-z]+/[A-Za-z0-9.-]{1,64}$" ref)
              (let* ([own (and container (hash-ref (bundle-context-url-of ctx) container #f))]
                     [m (and own (regexp-match #px"^(https?://.*/)[A-Za-z]+/[A-Za-z0-9.-]{1,64}$" own))])
                (and m (string-append (cadr m) ref)))]
             [else #f]))
     (define found (if absolute (hash-ref (bundle-context-by-url ctx) absolute '()) '()))
     (and (pair? found) (null? (cdr found)) (string? (hash-ref (car found) 'resourceType #f)) (car found))]))

;; claimed-indexes : jsexpr -> (listof Index)   the profiles of its own type a resource claims in
;; meta.profile, those the packages hold and an element set can be made of
(define (claimed-indexes resource)
  (define rt (hash-ref resource 'resourceType #f))
  (filter values
          (for/list ([p (in-list (claimed-profiles resource))])
            (define sd (resolve-sd-raw p))
            (and (hash? sd) (equal? (hash-ref sd 'type #f) rt) (idx-of sd)))))

;; held-issues : jsexpr (listof Index) tx [#:contained? boolean] -> (listof Issue)
;; a resource inside another held to profiles, as a resource on its own is: each index walked,
;; and its constraints evaluated with the resource as their root (only when the validation
;; evaluates constraints at all). The issues are placed in the resource itself
;; (`Practitioner.identifier[0]`); `relocated` says where that is in the instance.
(define (held-issues resource indexes tx #:contained? [contained? #f])
  (define rt (hash-ref resource 'resourceType))
  (define invariants? (and (thread-cell-ref current-root-node) #t))
  (define node (and invariants? (let ([r (from-json resource #:lenient? #t)]) (and (ok? r) (ok-value r)))))
  (define saved-root (thread-cell-ref current-root-node))
  (define saved-ids (thread-cell-ref current-contained-ids))
  (define saved-left (thread-cell-ref codes-left?))
  (define saved-binding (thread-cell-ref current-binding))
  (thread-cell-set! current-root-node node)
  (unless contained? (thread-cell-set! current-contained-ids (contained-ids resource)))
  (thread-cell-set! codes-left? #f)
  (thread-cell-set! current-binding #f)
  (begin0
    (in-scope resource contained?
              (lambda ()
                (append-map (lambda (i)
                              (append (at-place rt rt (lambda () (walk i rt resource tx)))
                                      (if node (invariant-issues i rt node) '())))
                            indexes)))
    (thread-cell-set! current-root-node saved-root)
    (thread-cell-set! current-contained-ids saved-ids)
    (thread-cell-set! codes-left? saved-left)
    (thread-cell-set! current-binding saved-binding)))

;; relocated : (listof Issue) type-code location|#f -> (listof Issue)   issues placed in a resource
;; (`Practitioner…`), placed where the resource is in the instance (`Bundle.entry[1].resource…`)
(define (relocated issues rt at)
  (for/list ([i (in-list issues)])
    (define loc (issue-location i))
    (struct-copy issue-info i
                 [location (and at (cond [(and (string? loc) (string-prefix? loc rt))
                                          (string-append at (substring loc (string-length rt)))]
                                         [else at]))])))

;; error? : Issue -> boolean
(define (error? i) (and (member (issue-severity i) (list (code:issue-severity "error") (code:issue-severity "fatal"))) #t))

;; conforms : jsexpr url tx [#:contained? boolean] -> Verdict
;; does a resource in the instance meet a profile (or, named by a type's own canonical, is it of
;; that type)? 'unknown when nothing here defines the profile or no element set can be made of
;; it. Decided once a validation for a resource and a profile; while it is being decided (a
;; reference that leads back to the resource) it holds.
(define (conforms resource url tx #:contained? [contained? #f])
  (define verdicts (or (thread-cell-ref current-verdicts) (make-hasheq)))
  (define of-resource (hash-ref! verdicts resource make-hash))
  (define key (canonical-url url))
  (or (hash-ref of-resource key #f)
      (begin
        (hash-set! of-resource key (cons 'yes #f))
        (let ([v (decided resource key tx contained?)])
          (hash-set! of-resource key v)
          v))))

;; abstract-resource-types : the types every resource (nearly) is of
(define abstract-resource-types '("Resource" "DomainResource"))

;; decided : jsexpr url tx boolean -> Verdict
(define (decided resource url tx contained?)
  (define rt (hash-ref resource 'resourceType #f))
  (define sd (resolve-sd-raw url))
  (cond
    [(not (and (hash? sd) (equal? (hash-ref sd 'kind #f) (code:structure-definition-kind "resource")))) (cons 'unknown #f)]
    [(member (hash-ref sd 'type #f) abstract-resource-types) (cons 'yes #f)]
    [(not (equal? (hash-ref sd 'type #f) rt)) (cons 'no (format "it is a ~a" rt))]
    ;; the type itself (`Reference(Device)`): what the walk already holds the resource to
    [(equal? (hash-ref sd 'derivation #f) (code:type-derivation-rule "specialization")) (cons 'yes #f)]
    [else
     (define idx (idx-of sd))
     (cond [(not idx) (cons 'unknown #f)]
           [else
            (define errors (filter error? (held-issues resource (list idx) tx #:contained? contained?)))
            (if (null? errors)
                (cons 'yes #f)
                (cons 'no (let ([e (car errors)])
                            (format "~a~a" (let ([at (or (issue-location e) (issue-path e))]) (if at (string-append at ": ") ""))
                                    (issue-msg e)))))])]))

;; target-profiles : ElementDef -> (listof url)   the profiles (or types, by their canonicals) a
;; Reference element's target may be
(define (target-profiles ce)
  (for*/list ([t (in-list (let ([ts (hash-ref ce 'type '())]) (if (list? ts) ts '())))]
              #:when (and (hash? t) (equal? (hash-ref t 'code #f) "Reference"))
              [p (in-list (let ([ps (hash-ref t 'targetProfile '())]) (if (list? ps) ps '())))] #:when (string? p))
    (canonical-url p)))

;; reference-target-issues : ElementDef type-code loc jsexpr tx -> (listof Issue)
;; A reference whose resource is IN the instance (resolved-here) is held to what the element says
;; its target may be: an error when the resource meets none of the target profiles and every one
;; of them could be decided. One that leads out of the instance says nothing (HL7's validator,
;; given a record alone, does not hold it either).
(define (reference-target-issues ce tc loc v tx)
  (define ref (and (equal? tc "Reference") (hash? v) (hash-ref v 'reference #f)))
  (define profiles (if (string? ref) (target-profiles ce) '()))
  (define target (and (pair? profiles) (resolved-here ref)))
  (cond
    [(not target) '()]
    [else
     (define contained? (char=? (string-ref ref 0) #\#))
     (define verdicts (for/list ([p (in-list profiles)]) (conforms target p tx #:contained? contained?)))
     (cond
       [(for/or ([v (in-list verdicts)]) (memq (car v) '(yes unknown))) '()]
       [else
        ;; why: the first profile of the resource's own type says what it lacks; with none of
        ;; its type, what it is
        (define reason
          (or (for/first ([v (in-list verdicts)] #:when (and (cdr v) (not (regexp-match? #rx"^it is a " (cdr v))))) (cdr v))
              (for/first ([v (in-list verdicts)] #:when (cdr v)) (cdr v))
              ""))
        (list (issue (code:issue-severity "error") (code:issue-type "structure") loc
                     (format "`~a` is ~a and meets none of what this reference takes (~a): ~a"
                             ref (if contained? "contained here" "an entry of this Bundle")
                             (string-join (map url-leaf profiles) ", ") reason)))])]))

;; concrete-resource-type? : type-code -> boolean   a resource type that resources are of
(define concrete-resource-types (context-memo make-hash))
(define (concrete-resource-type? code)
  (hash-ref! (concrete-resource-types) code
             (lambda ()
               (define sd (and (regexp-match? #px"^[A-Z][A-Za-z]+$" code) (not (member code abstract-resource-types))
                               (with-handlers ([exn:fail? (lambda (_) #f)]) (resolve-sd-raw code))))
               (and (hash? sd) (equal? (hash-ref sd 'kind #f) (code:structure-definition-kind "resource")) (not (eq? (hash-ref sd 'abstract #f) #t))))))

;; url-leaf : url -> string   a canonical's last step
(define (url-leaf u) (regexp-replace #rx"^.*/" u ""))

;; meets-profile : jsexpr url tx -> Membership   what stands at a `profile` discriminator's path,
;; against one of the profiles the slice types it with: a resource as `conforms` decides; a value
;; of a complex datatype by walking that datatype's profile (an Extension by its url, which is
;; its definition's address); anything else cannot be said
(define (meets-profile v url tx)
  (cond
    [(not (hash? v)) 'unknown]
    [(string? (hash-ref v 'resourceType #f)) (car (conforms v url tx))]
    [else
     (define sd (resolve-sd-raw (canonical-url url)))
     (cond
       [(not (and (hash? sd) (equal? (hash-ref sd 'kind #f) (code:structure-definition-kind "complex-type")))) 'unknown]
       [(equal? (hash-ref sd 'type #f) "Extension")
        (if (equal? (hash-ref v 'url #f) (hash-ref sd 'url #f)) 'yes 'no)]
       [(equal? (hash-ref sd 'derivation #f) (code:type-derivation-rule "specialization")) 'unknown]
       [else
        (define pidx (idx-of sd))
        (define root (and pidx (index-root pidx)))
        (cond [(not root) 'unknown]
              [else
               (define path (hash-ref root 'path ""))
               (if (ormap error? (re-rooted path (lambda () (walk pidx path v tx)))) 'no 'yes)])])]))

;; ---- invariants (FHIRPath) -------------------------------------------------------------------
;; An InvariantSite is (site path rel constraints): an element of an index that carries constraints
;; worth evaluating — its path, the path relative to the resource ("" = the root) and its
;; constraints with an expression and not universal. Which elements those are depends only on the
;; index, so the list is built once per index; a resource then evaluates just those sites (it used
;; to re-split and re-filter every element of the index for every resource).
(struct site (path rel constraints))
(define index-sites (make-weak-hasheq))
;; invariant-sites : Index -> (listof InvariantSite)
(define (invariant-sites idx)
  (hash-ref! index-sites idx (lambda () (append (own-sites idx) (referenced-sites idx)))))

;; own-sites : Index -> (listof InvariantSite)   the elements that state constraints themselves
(define index-own-sites (make-weak-hasheq))
(define (own-sites idx)
  (hash-ref! index-own-sites idx
             (lambda ()
               (for*/list ([e (in-list (index-elements idx))]
                           ;; a constraint on a SLICE (id `Organization.identifier:NPI`) binds that
                           ;; slice's members only; evaluated at the element's path it would hold every
                           ;; repetition to it (US Core's us-core-16 "NPI must be 10 digits" on every
                           ;; Organization identifier). Slice membership is not decided here, so slice
                           ;; constraints are left unchecked — fail-open.
                           #:unless (regexp-match? #rx":" (hash-ref e 'id ""))
                           [cs (in-value (filter checked-constraint? (hash-ref e 'constraint '())))]
                           #:when (pair? cs))
                 (site (hash-ref e 'path) (rel-path (hash-ref e 'path)) cs)))))

;; referenced-sites : Index -> (listof InvariantSite)
;; An element defined as another (`contentReference`: a Questionnaire's `item.item` is its `item`)
;; states no constraint of its own, so what the other says — que-12 on an item, que-1 — was
;; evaluated on the outermost items alone. The constraints of the element referred to, and of
;; the elements below it, are evaluated where the referring element stands: at every depth when
;; the element is a child of the one it refers to (`item.repeat(item)`), else at its own path
;; (`ValueSet.compose.exclude` as `include`). They are read in the definition the reference
;; names (referenced-element): the base type's, for a profile that writes the reference so.
(define (referenced-sites idx)
  ;; a Referrer is (list element target-element target-path below?-relative-path|#f)
  (define referrers
    (for*/list ([q (in-list (index-elements idx))]
                #:unless (regexp-match? #rx":" (hash-ref q 'id ""))
                [target (in-value (referenced-element idx q))] #:when target)
      (define tpath (cdr target))
      (define qpath (hash-ref q 'path ""))
      (list q (car target) tpath
            (and (string-prefix? qpath (string-append tpath ".")) (substring qpath (add1 (string-length tpath)))))))
  ;; the elements below a target that are defined as it, together: an item of a
  ;; QuestionnaireResponse is under an item or under an answer, at any depth and in any mix, so
  ;; the constraints are evaluated at `item.repeat(item | answer.item)`
  (define (recursion tpath)
    (define below (remove-duplicates (for/list ([r (in-list referrers)] #:when (and (equal? (caddr r) tpath) (cadddr r))) (cadddr r))))
    (string-append tpath ".repeat(" (string-join below " | ") ")"))
  (define seen (make-hash))
  (for*/list ([r (in-list referrers)]
              [tpath (in-value (caddr r))]
              [qpath (in-value (hash-ref (car r) 'path ""))]
              ;; the referrers below one target make ONE set of sites
              #:unless (and (cadddr r) (hash-ref seen tpath #f))
              [st (in-list (begin (when (cadddr r) (hash-set! seen tpath #t)) (own-sites (cadr r))))]
              #:when (or (equal? (site-path st) tpath) (string-prefix? (site-path st) (string-append tpath "."))))
    (define below (substring (site-path st) (string-length tpath)))          ; "" or ".enableWhen"
    (site (site-path st)
          (rel-path (if (cadddr r)
                        (string-append (recursion tpath) below)
                        (string-append qpath below)))
          (site-constraints st))))

;; checked-constraint? : constraint -> boolean   has an expression and is not a universal invariant
(define (checked-constraint? c)
  (and (hash-ref c 'expression #f) (not (member (hash-ref c 'key #f) universal-invariants)) #t))

;; invariant-issues : index type node|#f -> (listof issue)
(define (invariant-issues idx type node)
  (cond
    [(not node) '()]
    [(ir?) ((ir-hook 1) idx node node #f)]
    [else
     (append-map
      (lambda (st)
        (define foci (focus-items (site-rel st) node))
        (append-map (lambda (c) (append-map (lambda (f) (check-constraint c f (site-path st) node)) foci))
                    (site-constraints st)))
      (invariant-sites idx))]))

;; ---- the invariants of datatypes --------------------------------------------------------------
;; A resource's definition carries its own constraints; those of a DATATYPE (a ContactPoint's
;; cpt-2 "a system is required if a value is provided", a Duration's drt-1) are on the datatype's
;; definition, and an element typed by it does not repeat them. So each value of a complex
;; datatype anywhere in the resource — found by walking the typed node, whose nodes know their
;; types — is held to its type's constraints, at its own place.
;; datatype-invariant-issues : type-code node|#f -> (listof Issue)
(define (datatype-invariant-issues rt node)
  (cond [(not node) '()]
        [(ir?) ((ir-hook 2) rt node)]
        [else (datatype-invariant-issues/walker rt node)]))
;; datatype-invariant-issues/walker : type-code node -> (listof Issue)
(define (datatype-invariant-issues/walker rt node)
  (if node
      (append-map (lambda (c) (below (cdr c) (string-append rt "." (car c)) (root-below node (car c) (cdr c)))) (node-children node))
      '()))

;; root-below : node step node -> node   the resource a constraint on what stands at or below
;; `child` reads as %resource and %rootResource: a resource that is not contained (a Bundle's
;; entry, a Parameters' resource) is its own — a `#id` reference inside it names what IT contains
;; (ref-1), not what the Bundle does; a contained resource and every other value keep the root
;; they stand in
(define (root-below root step child)
  (if (and (not (regexp-match? #rx"^contained(\\[|$)" step))
           (memq 'Resource (with-handlers ([exn:fail? (lambda (_) '())]) (fhir-ancestors (fhir-type child)))))
      child
      root))

;; below : node loc root -> (listof Issue)   the node's own type's constraints, then its children's
(define (below n loc root)
  (append
   (append-map
    (lambda (st)
      (define rel (site-rel st))
      (define here (if (equal? rel "") loc (string-append loc "." rel)))
      (append-map (lambda (c) (append-map (lambda (f) (check-constraint c f here root)) (focus-items rel n)))
                  (site-constraints st)))
    (datatype-sites (fhir-type n)))
   (append-map (lambda (c) (below (cdr c) (string-append loc "." (car c)) (root-below root (car c) (cdr c)))) (node-children n))))

;; node-children : node -> (listof (cons step node))   the nodes directly below a node, each with
;; its step from it (`telecom[0]`, `period`), in the order of the names
(define (node-children n)
  (define fields (fhir-fields n))
  (for*/list ([k (in-list (sort (hash-keys fields) symbol<?))]
              [v (in-value (hash-ref fields k))]
              [c (in-list (cond [(fhir? v) (list (cons (symbol->string k) v))]
                                [(list? v) (for/list ([x (in-list v)] [i (in-naturals)] #:when (fhir? x))
                                             (cons (format "~a[~a]" k i) x))]
                                [else '()]))])
    c))

;; datatype-sites : symbol -> (listof InvariantSite)   the constraint sites of a complex
;; datatype's own definition; none for a resource, a backbone element, an abstract type or a
;; name nothing defines. Once per package context and type.
(define (datatype-sites type-name)
  (define idx (datatype-site-index type-name))
  (if idx (invariant-sites idx) '()))
;; datatype-site-index : symbol -> Index | #f   the index of a complex datatype's own definition,
;; whose sites a value of the type is held to; once per package context and type
(define indexes-of-datatypes (context-memo make-hasheq))   ; per package context: type symbol -> Index | #f
(define (datatype-site-index type-name)
  (hash-ref! (indexes-of-datatypes) type-name
             (lambda ()
               (define type (symbol->string type-name))
               (define sd (and (not (opaque-type? type)) (resolve-sd-raw type)))
               (and (hash? sd) (equal? (hash-ref sd 'kind #f) (code:structure-definition-kind "complex-type")) (type-index type)))))

;; the universal base invariants (Element/DomainResource/Extension) — structural, ubiquitous, and
;; sensitive to exact children()/hasValue() semantics. Our structural checks approximate them; skip
;; them here to stay strictly fail-open (only profile/datatype-specific invariants run).
(define universal-invariants '("ele-1" "ext-1" "dom-1" "dom-2" "dom-3" "dom-4" "dom-5" "dom-6"))

;; the constraint's FHIRPath runs on the focus with %resource/%rootResource = the resource and
;; %context = the focus (sdf-8 compares an element path with %resource.type; without the binding the
;; variable fell to the focus and 593 of the core package's own StructureDefinitions "failed")
;; check-constraint : constraint focus path root -> (listof Issue)
(define (check-constraint c focus path root)
  (if (hash-ref c 'expression #f) (check-planned (constraint-plan c) focus path root) '()))

;; A ConstraintPlan is (cplan expr run key human guide? severity best-practice?): what a constraint
;; says, read once — its expression; `run`, a thunk answering the procedure that evaluates it (it
;; raises when the expression is no FHIRPath, inside the evaluation, as the parse did); the words
;; of its message; whose it is; the severity said. The Core IR route keeps one per constraint.
(struct cplan (expr run key human guide? severity best-practice?))
;; constraint-plan : constraint -> ConstraintPlan   (the constraint has an expression)
(define (constraint-plan c)
  (define expr (hash-ref c 'expression))
  (cplan expr (lambda () (ready (parse-fhirpath expr) 'lenient))
         (hash-ref c 'key "?") (hash-ref c 'human "")
         (not (core-constraint? c)) (constraint-severity c) (best-practice? c)))
;; check-planned : ConstraintPlan focus path root -> (listof Issue)
(define (check-planned p focus path root)
  (define expr (cplan-expr p))
  (let ()
     (define (evaluated)
       (with-handlers ([exn:fail? (lambda (e) (unevaluated (exn-message e) (and (exn:fp? e) (eq? (exn:fp-kind e) 'execution))))])
         ;; read leniently, as HL7's validator reads a constraint: a choice element may be named
         ;; as the JSON names it (`doseNumberPositiveInt <= seriesDosesPositiveInt`)
         (map item->system (((cplan-run p))
                            (list focus)
                            (hash "resource" (list root) "rootResource" (list root) "context" (list focus))))))
     (define result (evaluated))
     (define (said severity why evidence)
       (list (issue severity (code:issue-type "invariant") path
                    (format "~a: ~a~a~a~a" (cplan-key p) (cplan-human p) evidence why
                            (if (cplan-best-practice? p) " (a best practice rule: reported as a warning)" "")))))
     ;; A constraint is met when its expression answers true (or any one value that is no
     ;; Boolean), and not met when it answers false. Two things are read by whose constraint it is.
     ;;
     ;; A GUIDE's own constraint is held as HL7's validator holds it, for that is the judge its
     ;; author writes for. One that answers NOTHING is not met: a rule written `value > 0` says
     ;; nothing of a record without a value, and its author means `value.exists() implies
     ;; value > 0` or has to be told. One that fails WHILE it is evaluated (several values given
     ;; to a function of one, a text function asked of a date, a text compared with a number) is
     ;; not met, and says why: HL7's validator answers nothing or raises there, and reports the
     ;; constraint as failed either way. One this engine does not evaluate at all is said as a
     ;; warning, for it was not checked: this engine refuses, before it runs, `value.ofType(Quantity)`
     ;; asked of a CodeableConcept (US Core's us-core-3, which HL7's engine answers), and it has no
     ;; terminology server for memberOf().
     ;;
     ;; A constraint of the CORE specification is reported only on a plain false, as it always
     ;; was: several of R4's answer nothing where the rule holds (ref-1 of a Reference with no
     ;; `reference`, que-0 of a Questionnaire with no name: R5 rewrote both with `exists()
     ;; implies`), and some are no FHIRPath (eld-11 writes `contains(":")`).
     ;;
     ;; Either way, a false or an empty answer that rests on a reference resolve() could not
     ;; follow is not decided: the resource it names is not in what is being validated (another
     ;; resource of a server, of a package), so `provider.all(resolve() is Practitioner)` is false
     ;; of a reference to a Practitioner. Asked again only for an expression that resolves, with
     ;; the misses recorded.
     (define guide? (cplan-guide? p))
     (cond [(unevaluated? result)
            (cond [(not guide?) '()]
                  [(unevaluated-while-running? result)
                   (said (cplan-severity p) (format " (the expression failed when evaluated, which counts as not met: ~a)" (unevaluated-why result)) "")]
                  [else (said (code:issue-severity "warning") (format " (not checked: the expression could not be evaluated: ~a)" (unevaluated-why result)) "")])]
           [(and (or (equal? result (list #f)) (and guide? (null? result)))
                 (not (rests-on-unresolved? expr evaluated)))
            (if (null? result)
                (said (cplan-severity p) " (the expression gave no answer, which counts as not met)" "")
                (said (cplan-severity p) "" (found-text expr focus root)))]
           [else '()])))

;; core-constraint? : constraint -> boolean   is the constraint the core specification's own, not
;; a guide's? Its `source` says: a definition of FHIR itself, or none (the core package states no
;; source where a constraint is defined; a profile's snapshot, published or generated here, states
;; the profile for each of its own).
(define (core-constraint? c)
  (define source (hash-ref c 'source #f))
  (or (not (string? source)) (string-prefix? source "http://hl7.org/fhir/StructureDefinition/")))

;; An Unevaluated is (unevaluated why while-running?): an expression the engine raised on, and
;; whether it raised while evaluating it (an execution error) or before (it is not FHIRPath here,
;; it names an element the type lacks, it calls a function this engine does not have)
(struct unevaluated (why while-running?))

;; constraint-severity : constraint -> "error" | "warning"   a constraint's own severity, except that
;; one marked best practice (the `elementdefinition-bestpractice` extension: "a rule that
;; implementers may choose to enforce at error level in some or all circumstances") is a warning,
;; as HL7's validator reports it unless told otherwise. SDC's sdcqr-2, which US Core's
;; QuestionnaireResponse profile carries at severity error, is one.
(define (constraint-severity c)
  (if (or (equal? (hash-ref c 'severity #f) (code:constraint-severity "warning")) (best-practice? c)) (code:issue-severity "warning") (code:issue-severity "error")))
;; best-practice? : constraint -> boolean
(define (best-practice? c)
  (eq? (extension-value c ext:elementdefinition-bestpractice) #t))

;; rests-on-unresolved? : string (-> any) -> boolean   does the expression call resolve(), and did
;; evaluating it (again, `evaluate`) look for a reference it could not find?
(define (rests-on-unresolved? expr evaluate)
  (and (regexp-match? #rx"resolve[(]" expr)
       (let ([misses (box '())])
         (parameterize ([current-unresolved-references misses]) (evaluate))
         (pair? (unbox misses)))))

;; ---- what a broken invariant found ---------------------------------------------------------
;; A refusal that quotes only the rule ("A heart rate is between 20 and 250 /min") leaves the reader
;; to find the value. `found-text` says what the rule found, following the rule's own structure
;; (structural recursion over the FHIRPath AST, `evidence`), on the parts that are FALSE:
;;   A implies B           -> B's evidence (A held, or the rule would hold)
;;   A and B               -> the evidence of each part that is false
;;   A or B                -> both
;;   X.where(c).exists()   -> X's values when they are values (`valueQuantity = 300 '/min'`), else
;;   X.exists(c)              "no component matching '8462-4'" (the condition's literals)
;;   X.exists()            -> "no subject"
;;   X[.where(c)].all(p)   -> p's evidence on each item it fails, named by its index when X is an
;;                            element (`component[0].valueQuantity = 20 'kPa'`)
;;   anything else         -> the focus-rooted selections it compares, with their values
;; A selection is named as the JSON names it (`value.ofType(Quantity)` is `valueQuantity`), so the
;; reader — and the stage, tracing the line — finds the rule that wrote it. Nothing is said when
;; nothing is found or the expression does not parse: the rule's own words stand alone.

;; Evidence is a string: "valueQuantity = 300 '/min'" | "no component matching '8462-4'"

;; tests : the calls that test a collection rather than select from it
(define tests '(exists empty all allTrue anyTrue allFalse anyFalse count not hasValue))

;; rooted? : AST -> boolean   a selection from the focus (a chain of steps, calls and indexes)
(define (rooted? a)
  (cond [(fp-invoke? a) (or (not (fp-invoke-target a)) (rooted? (fp-invoke-target a)))]
        [(fp-call? a) (and (fp-call-target a) (rooted? (fp-call-target a)))]
        [(fp-index? a) (rooted? (fp-index-target a))]
        [else #f]))

;; selection : AST -> AST   a rooted chain without its trailing tests (and the where they test)
(define (selection a)
  (cond [(and (fp-call? a) (memq (fp-call-name a) tests) (fp-call-target a))
         (define t (fp-call-target a))
         (if (and (memq (fp-call-name a) '(exists empty)) (null? (fp-call-args a))
                  (fp-call? t) (eq? (fp-call-name t) 'where) (fp-call-target t))
             (selection (fp-call-target t))
             (selection t))]
        [else a]))

;; label : AST -> string   a selection as JSON names it: `value.ofType(Quantity)` -> valueQuantity,
;; `name.family` -> name.family; anything else as FHIRPath prints it
(define (label a)
  (define (step-name a)
    (cond [(and (fp-invoke? a) (not (fp-invoke-target a))) (symbol->string (fp-invoke-name a))]
          [(fp-invoke? a) (let ([t (step-name (fp-invoke-target a))]) (and t (string-append t "." (symbol->string (fp-invoke-name a)))))]
          [(and (fp-call? a) (eq? (fp-call-name a) 'ofType) (= 1 (length (fp-call-args a))))
           (define t (step-name (fp-call-target a)))
           (define ty (let ([x (car (fp-call-args a))]) (and (fp-invoke? x) (not (fp-invoke-target x)) (symbol->string (fp-invoke-name x)))))
           (and t ty (string-append t (string-upcase (substring ty 0 1)) (substring ty 1)))]
          [else #f]))
  (or (step-name a) (fhirpath->string a)))

;; literals : AST -> (listof string)   the string literals of a condition, urls left out when others remain
(define (literals a)
  (define all
    (let walk ([a a])
      (cond [(and (fp-lit? a) (string? (fp-lit-value a))) (list (fp-lit-value a))]
            [(fp-binop? a) (append (walk (fp-binop-lhs a)) (walk (fp-binop-rhs a)))]
            [(fp-unop? a) (walk (fp-unop-operand a))]
            [(fp-call? a) (append (if (fp-call-target a) (walk (fp-call-target a)) '()) (append-map walk (fp-call-args a)))]
            [(fp-invoke? a) (if (fp-invoke-target a) (walk (fp-invoke-target a)) '())]
            [else '()])))
  (define plain (filter (lambda (s) (not (regexp-match? #rx"://" s))) all))
  (remove-duplicates (if (null? plain) all plain)))

;; evidence : AST focus root prefix -> (listof Evidence)
(define (evidence a focus root prefix)
  (define (ev x [f focus]) ((ready x 'strict) (list f) (hash "resource" (list root) "rootResource" (list root) "context" (list f))))
  (define (false? x [f focus]) (equal? (map item->system (ev x f)) (list #f)))
  (define (values-of x vs)
    (format "~a~a = ~a" prefix (label x)
            (clip (string-join (map compact-item (take vs (min 3 (length vs)))) ", ") (if (> (length vs) 3) ", …" ""))))
  (define (leafy? vs) (andmap (lambda (v) (not (regexp-match? #rx"^{" (compact-item v)))) vs))
  ;; X matching c found nothing: X's values when they are values, else "no X matching …"
  (define (none x c)
    (define xs (ev x))
    (cond [(and (pair? xs) (leafy? xs)) (list (values-of x xs))]
          ;; there, but not what c asks: what it holds, not "no X" (a Quantity without its unit was
          ;; reported as missing, at the instance's header rather than at the rule that wrote it)
          [(and (pair? xs) (typed-value? x)) (list (values-of x xs))]
          [else (list (format "no ~a~a~a" prefix (label x)
                              (if c (let ([ls (literals c)])
                                      (if (null? ls) (format " matching ~a" (fhirpath->string c))
                                          (format " matching ~a" (string-join (map (lambda (l) (format "'~a'" l)) ls) ", "))))
                                  "")))]))
  ;; typed-value? : a selection of one typed value (`value.ofType(Quantity)`), not a list of elements
  ;; (`component`), whose items not matching are best said as "no component matching …"
  (define (typed-value? x) (and (fp-call? x) (memq (fp-call-name x) '(ofType as)) #t))
  (cond
    [(and (fp-binop? a) (eq? (fp-binop-op a) 'implies)) (evidence (fp-binop-rhs a) focus root prefix)]
    [(and (fp-binop? a) (eq? (fp-binop-op a) 'and))
     (define parts (filter (lambda (x) (false? x)) (list (fp-binop-lhs a) (fp-binop-rhs a))))
     (append-map (lambda (x) (evidence x focus root prefix)) (if (null? parts) (list (fp-binop-lhs a) (fp-binop-rhs a)) parts))]
    [(and (fp-binop? a) (eq? (fp-binop-op a) 'or))
     (append (evidence (fp-binop-lhs a) focus root prefix) (evidence (fp-binop-rhs a) focus root prefix))]
    ;; X.where(c).exists(), X.exists(c), X.exists()
    [(and (fp-call? a) (eq? (fp-call-name a) 'exists) (fp-call-target a) (rooted? (fp-call-target a)))
     (define t (fp-call-target a))
     (cond [(pair? (fp-call-args a)) (none t (car (fp-call-args a)))]
           [(and (fp-call? t) (eq? (fp-call-name t) 'where) (fp-call-target t) (pair? (fp-call-args t)))
            (none (fp-call-target t) (car (fp-call-args t)))]
           [else (none t #f)])]
    ;; X[.where(c)].all(p): p's evidence on each item that fails it
    [(and (fp-call? a) (eq? (fp-call-name a) 'all) (fp-call-target a) (= 1 (length (fp-call-args a))) (rooted? (fp-call-target a)))
     (define t (fp-call-target a))
     (define-values (base c)
       (if (and (fp-call? t) (eq? (fp-call-name t) 'where) (fp-call-target t) (pair? (fp-call-args t)))
           (values (fp-call-target t) (car (fp-call-args t)))
           (values t #f)))
     (define p (car (fp-call-args a)))
     ;; an element of the focus (`component`) names its items by index, as the JSON does
     (define element? (and (fp-invoke? base) (not (fp-invoke-target base))))
     (define items (ev base))
     (append*
      (for/list ([it (in-list items)] [i (in-naturals)]
                 #:when (or (not c) (equal? (map item->system (ev c it)) (list #t)))
                 #:when (false? p it))
        (evidence p it root (if element? (format "~a~a[~a]." prefix (label base) i) (format "~a~a." prefix (label base))))))]
    [else
     ;; the selections it compares, with what they hold
     (define (paths a)
       (cond [(rooted? a) (list (selection a))]
             [(fp-binop? a) (append (paths (fp-binop-lhs a)) (paths (fp-binop-rhs a)))]
             [(fp-unop? a) (paths (fp-unop-operand a))]
             [(fp-typeop? a) (paths (fp-typeop-operand a))]
             [(and (fp-call? a) (fp-call-target a)) (paths (fp-call-target a))]
             [else '()]))
     (for*/list ([x (in-list (remove-duplicates (paths a)))] [vs (in-value (ev x))] #:when (pair? vs))
       (values-of x vs))]))

;; found-text : expression focus root -> string   "" or " (found p = v; no q matching 'c')"
(define (found-text expr focus root)
  (with-handlers ([exn:fail? (lambda (_) "")])
    (define parts (map (lambda (p) (with-conversion p expr))
                       (remove-duplicates (evidence (parse-fhirpath expr) focus root ""))))
    (if (null? parts) "" (format " (found ~a)" (string-join (take parts (min 4 (length parts))) "; ")))))

;; with-conversion : part expression -> part   a value found in a unit that converts to the one the rule
;; names (`code = 'mm[Hg]'`) says what it is in that unit — `20 'kPa' (= 150 'mm[Hg]')` — so a data
;; steward corrects the unit rather than deleting the reading
(define (with-conversion part expr)
  (define m (regexp-match #px"^(.* = )(-?[0-9]+(?:[.][0-9]+)?) '([^']+)'$" part))
  (define targets (remove-duplicates (map cadr (regexp-match* #px"code\\s*=\\s*'([^']+)'" expr #:match-select values))))
  (or (and m (not (ucum-valid? (cadddr m)))
           ;; a unit that is not UCUM: what UCUM writes, in the refusal itself (it was only in a
           ;; separate warning: `130 'mmHg'` beside "mercury is written mm[Hg]" elsewhere)
           (string-append part (ucum-suggestion (cadddr m))))
      (and m
           (for/or ([t (in-list targets)] #:unless (equal? t (cadddr m)) #:when (ucum-valid? t))
             (define v (with-handlers ([exn:fail? (lambda (_) #f)])
                         (ucum-convert (inexact->exact (string->number (caddr m))) (cadddr m) t)))
             (and v (format "~a (= ~a '~a')" part (~r (exact->inexact v) #:precision 1) t))))
      part))

;; clip : string suffix -> string   at most 100 characters
(define (clip s more) (if (> (string-length s) 100) (string-append (substring s 0 99) "…") (string-append s more)))

;; compact-item : item -> string   a FHIRPath item as a reader writes it
(define (compact-item it)
  (define v (item->system it))
  (cond [(fhir? v) (compact-json (node->jsexpr v))]
        [(fhir? it) (compact-json (node->jsexpr it))]
        [(string? v) v]
        [(boolean? v) (if v "true" "false")]
        [else (let ([o (open-output-string)]) (display (if (number? v) v (compact-system v)) o) (get-output-string o))]))
(define (compact-system v)
  (with-handlers ([exn:fail? (lambda (_) (format "~a" v))])
    ((dynamic-require 'fhirpath/render 'item->text) v)))

;; compact-json : jsexpr -> string   a Quantity `300 '/min'`, a Coding `system#code`, a
;; CodeableConcept its codings (else its text), a Reference `Reference(Type/id)`, an object
;; `{key: value, …}` without ids and extensions
(define (compact-json j)
  (cond
    [(hash? j)
     (define (has k) (hash-ref j k #f))
     (cond
       [(and (has 'value) (or (has 'unit) (has 'code)) (not (has 'coding)) (number-ish? (has 'value)))
        (format "~a '~a'" (compact-json (has 'value)) (or (has 'code) (has 'unit)))]
       ;; a Quantity that is only a number: said so (`{value: 120}` read as nothing in particular)
       [(and (has 'value) (number-ish? (has 'value)) (= (hash-count j) 1))
        (format "~a (no unit)" (compact-json (has 'value)))]
       ;; a UCUM Quantity with its unit and no number (it printed as a Coding, `…unitsofmeasure.org#mm[Hg]`)
       [(and (not (has 'value)) (not (has 'display)) (or (has 'code) (has 'unit))
             (or (has 'unit) (equal? (has 'system) "http://unitsofmeasure.org")))
        (format "'~a' (no number)" (or (has 'code) (has 'unit)))]
       [(and (has 'code) (string? (has 'code)) (or (has 'system) (has 'display)) (not (has 'value)))
        (format "~a#~a" (or (has 'system) "") (has 'code))]
       [(list? (has 'coding)) (string-join (map compact-json (has 'coding)) ", ")]
       [(and (has 'text) (= (hash-count j) 1)) (format "~a" (has 'text))]
       [(string? (has 'reference)) (format "Reference(~a)" (has 'reference))]
       [else (format "{~a}" (string-join (for/list ([k (in-list (sort (hash-keys j) symbol<?))]
                                                    #:unless (memq k '(id extension modifierExtension)))
                                           (format "~a: ~a" k (compact-json (hash-ref j k))))
                                         ", "))])]
    [(list? j) (string-join (map compact-json j) ", ")]
    [(string? j) j]
    [(boolean? j) (if j "true" "false")]
    [(jnum? j) (jnum-lexeme j)]
    [else (format "~a" j)]))
(define (number-ish? v) (or (number? v) (jnum? v)))

;; the focus node(s) for an element's relative path (""=root)
;; focus-items : relative-path node -> (listof node)
(define (focus-items rel node)
  (cond [(equal? rel "") (list node)]
        [else
         (define path (focus-path rel))
         (if path (with-handlers ([exn:fail? (lambda (_) '())]) ((ready path 'strict) (list node))) '())]))

;; focus-path : relative-path -> AST | #f   the path as FHIRPath, #f when it is none. Kept: a path
;; that does not parse is not kept by the parser, and an element named as FHIRPath names an
;; operator is such a path — `div`, a Narrative's, which every resource with a narrative has: it
;; was parsed, and refused, again for every resource (half of validating a published example).
(define focus-paths (make-hash))
(define (focus-path rel)
  (define kept (hash-ref focus-paths rel 'none))
  (cond [(not (eq? kept 'none)) kept]
        [else (define path (with-handlers ([exn:fail? (lambda (_) #f)]) (parse-fhirpath rel)))
              (hash-set! focus-paths rel path)
              path]))

;; ---- terminology helper ----------------------------------------------------------------------
;; -> 'yes | 'no | 'unknown. Fail-open: return 'no ONLY when the ValueSet demonstrably expands to a
;; non-empty set offline (so we truly know its members) and the code is absent; otherwise 'unknown.
;; tx-member? : tx value-set-url code system|#f -> Membership
;; A Tx is a tx-service (fhirpath/terminology: closures answering typed nodes) or a terminology
;; resolver ((url [version]) -> resource | #f, fhir-tx), asked directly.
(define (tx-member? tx vs code system)
  (if (procedure? tx)
      ;; a resolver answers the same for the same question for as long as it lives (it is built
      ;; over what its data source, the registry and the packages held then): the answer is kept
      ;; with it, so a thousand resources with one code ask once
      (hash-ref! (hash-ref! resolver-verdicts tx make-hash) (list vs code system)
                 (lambda () (decide-member tx vs code system)))
      (decide-member tx vs code system)))
(define resolver-verdicts (make-weak-hasheq))     ; resolver -> (hash (list vs code system) -> Membership)

;; decide-member : tx value-set-url code system|#f -> Membership
(define (decide-member tx vs code system)
  (with-handlers ([exn:fail? (lambda (_) 'unknown)])
    ;; the expansion and the verdict as JSON. A resolver is asked at the JSON level, so the answer
    ;; needs no type tower: through the service's typed nodes a program that had loaded no FHIR
    ;; version got nothing back, and `"gender": "florp"` was "All OK"
    (define-values (expansion verdict)
      (if (procedure? tx)
          (values (expand/json tx vs) (lambda () (validate-code/json tx vs code system)))
          (values (let ([e ((tx-service-expand tx) vs)]) (and (pair? e) (node->jsexpr (car e))))
                  (lambda () (let ([o ((tx-service-validate tx) vs code system)]) (and (pair? o) (node->jsexpr (car o))))))))
    (define contains (let ([e (and (hash? expansion) (hash-ref expansion 'expansion #f))])
                       (and (hash? e) (let ([c (hash-ref e 'contains #f)]) (and (list? c) c)))))
    (define members (and contains (length contains)))
    (cond
      [(or (not members) (= members 0)) 'unknown]     ; VS unresolvable/empty -> undecidable
      ;; a code whose system the expansion does not reach (a value set only partly expandable here)
      ;; is undecidable, not absent
      ;; … unless the value set's own definition never names that system: then no code of it is in
      ;; the value set, whatever the expansion could reach (`active` of some other system is not
      ;; Condition's clinical status). A value set that names the system and whose expansion holds
      ;; none of its codes (CARIN's payee types: the guide's own code, and a terminology.hl7.org
      ;; system that is not in context) cannot say.
      [(and system (not (for/or ([c (in-list contains)]) (equal? (hash-ref c 'system #f) system))))
       (if (and (procedure? tx) (eq? (names-system? tx vs system) #f)) 'no 'unknown)]
      [else
       (define out (verdict))
       (define params (let ([p (if (hash? out) (hash-ref out 'parameter '()) '())]) (if (list? p) p '())))
       (define (param name) (for/or ([p (in-list params)]) (and (equal? (hash-ref p 'name #f) name) p)))
       (define result (let ([p (param "result")]) (if p (hash-ref p 'valueBoolean 'none) 'none)))
       (cond [(eq? result #t) 'yes]
             ;; "no" for a code of a system the value set selects from by rule, without that
             ;; system's content, is the service saying it cannot tell
             [(param "x-caused-by-unknown-system") 'unknown]
             [(eq? result #f) 'no]
             [else 'unknown])])))

;; names-system? : resolver value-set-url system -> #t | #f | 'unknown
;; Does the value set's definition name the code system — in an include or exclude of its compose,
;; or of a value set it includes? 'unknown when the definition, or one it includes, is not at hand,
;; or when it has no compose to read (an expansion alone).
(define (names-system? r vs system [seen '()])
  (define d (with-handlers ([exn:fail? (lambda (_) #f)]) (r vs)))
  (define compose (and (hash? d) (hash-ref d 'compose #f)))
  (cond
    [(not (hash? compose)) 'unknown]
    [else
     (define parts (append (let ([i (hash-ref compose 'include '())]) (if (list? i) i '()))
                           (let ([e (hash-ref compose 'exclude '())]) (if (list? e) e '()))))
     (define inner
       (for*/list ([p (in-list parts)] #:when (hash? p)
                   [u (in-list (let ([vs (hash-ref p 'valueSet '())]) (if (list? vs) vs '())))] #:when (string? u))
         (if (member (canonical-url u) seen) #f (names-system? r (canonical-url u) system (cons vs seen)))))
     (cond [(for/or ([p (in-list parts)]) (and (hash? p) (equal? (hash-ref p 'system #f) system))) #t]
           [(memq #t inner) #t]
           [(memq 'unknown inner) 'unknown]
           [else #f])]))

;; ---- small helpers ---------------------------------------------------------------------------
;; elem-leaf : ElementDef parent-path -> leaf   the element's own step ("value[x]")
;; An element is asked this for every object validated against it, under the one parent it has:
;; the answer is kept with the element (and asked again should the parent differ).
(define (elem-leaf ce parent) (vector-ref (leaf-facts ce parent) 1))
;; leaf-key : ElementDef parent-path -> symbol | #f   the JSON key of a leaf that is no choice
;; (`birthDate`), #f for a choice (`value[x]`: its keys are the base and a type)
(define (leaf-key ce parent) (vector-ref (leaf-facts ce parent) 2))
;; leaf-facts : ElementDef parent-path -> (vector parent leaf key|#f underscore-key|#f min max)
;; (min and max as `bounds` reads them)
;; element-slices : Index ElementDef -> (listof ElementDef)   the slices declared at the element's
;; path in this index, kept with the element for the index last asked (an element is nearly always
;; walked under one index; a base element a profile's snapshot shares is asked again for each)
(define slices-kept (make-weak-hasheq))
(define (element-slices idx ce)
  (define kept (hash-ref slices-kept ce #f))
  (cond [(and kept (eq? (car kept) idx)) (cdr kept)]
        [else (define slices (slices-of idx (hash-ref ce 'path)))
              (hash-set! slices-kept ce (cons idx slices))
              slices]))
(define leaves (make-weak-hasheq))
(define (leaf-facts ce parent)
  (define kept (hash-ref leaves ce #f))
  (cond
    [(and kept (let ([p (vector-ref kept 0)]) (or (eq? p parent) (string=? p parent)))) kept]
    [else
     (define p (hash-ref ce 'path))
     (define leaf (if (string-prefix? p (string-append parent ".")) (substring p (add1 (string-length parent))) p))
     (define facts (vector parent leaf
                           (and (not (choice-leaf? leaf)) (string->symbol leaf))
                           (and (not (choice-leaf? leaf)) (string->symbol (string-append "_" leaf)))
                           (car (bounds ce)) (cdr (bounds ce))))
     (hash-set! leaves ce facts)
     facts]))
;; bounds : ElementDef -> (cons min max)   the element's minimum when it is a whole number above 0
;; (else 0), and its maximum as a number, #f when unbounded (`*`) or no number. Kept with the
;; element: the maximum's text was read as a number twice for every element of every object walked.
(define element-bounds (make-weak-hasheq))
(define (bounds ce)
  (or (hash-ref element-bounds ce #f)
      (let ([b (cons (let ([m (hash-ref ce 'min 0)]) (if (and (integer? m) (> m 0)) m 0))
                     (let ([m (hash-ref ce 'max "*")]) (and (not (equal? m "*")) (string->number m))))])
        (hash-set! element-bounds ce b)
        b)))
;; child-loc : path leaf -> path
(define (child-loc path leaf) (string-append path "." leaf))
;; choice-leaf? : leaf -> boolean
(define (choice-leaf? leaf) (string-suffix? leaf "[x]"))
;; does JSON key `key` aim at the element whose leaf is `leaf` (a plain name, or a `value[x]` base +
;; any Capitalized suffix)? This is only the NAME match — variant-type checks the suffix is allowed.
;; key-targets-leaf? : leaf symbol -> boolean
(define (key-targets-leaf? leaf key)
  (define k (symbol->string key))
  (cond [(choice-leaf? leaf)
         (define base (substring leaf 0 (- (string-length leaf) 3)))
         (and (string-prefix? k base) (> (string-length k) (string-length base))
              (char-upper-case? (string-ref k (string-length base))))]
        [else (string=? k leaf)]))

;; for a choice element, the concrete type behind a matched key -> a type-code string (allowed
;; variant), 'any (element declares no types -> accept, fail-open), or #f (suffix not a declared type)
;; variant-type : leaf ElementDef symbol -> type-code | 'any | #f
(define (variant-type leaf ce key)
  (define base (substring leaf 0 (- (string-length leaf) 3)))
  (define suffix (substring (symbol->string key) (string-length base)))
  (define types (filter values (elem-type-codes ce)))
  (cond [(null? types) 'any]
        [else (for/or ([tc (in-list types)]) (and (string=? suffix (capitalize tc)) tc))]))

;; the concrete type for a matched key (choice -> its variant; non-choice -> the single type), or #f
;; matched-type : leaf ElementDef symbol -> type-code | #f
(define (matched-type leaf ce key)
  (cond [(choice-leaf? leaf) (let ([vt (variant-type leaf ce key)]) (and (string? vt) vt))]
        [else (single-type-code ce)]))

;; a key that aims at a choice element but whose suffix is not a declared type is a disallowed variant
;; allowed-key? : leaf ElementDef symbol -> boolean
(define (allowed-key? leaf ce key)
  (and (key-targets-leaf? leaf key) (or (not (choice-leaf? leaf)) (and (variant-type leaf ce key) #t))))

;; capitalize : string -> string   first character upper-cased
(define (capitalize s)
  (if (= 0 (string-length s)) s (string-append (string-upcase (substring s 0 1)) (substring s 1))))
(define instances-of listify)   ; a repeating property read -> always a list (model/leaf)

;; element type codes (from raw SD element.type[].code)
;; elem-type-codes : ElementDef -> (listof type-code|#f)
(define (elem-type-codes ce) (for/list ([t (in-list (hash-ref ce 'type '()))]) (hash-ref t 'code #f)))
;; single-type-code : ElementDef -> type-code | #f   the code when the element declares exactly one
(define (single-type-code ce) (let ([ts (elem-type-codes ce)]) (and (pair? ts) (null? (cdr ts)) (car ts))))
;; primitive-code? : any -> boolean   a FHIR primitive type code (lower-case first letter)
(define (primitive-code? tc) (and (string? tc) (> (string-length tc) 0) (char-lower-case? (string-ref tc 0))))

;; a fixed[x]/pattern[x] value on an element: scan keys prefixed "fixed"/"pattern"
;; choice-value : ElementDef prefix -> jsexpr | #f
(define (choice-value ce prefix)
  (cond [(equal? prefix "fixed") (car (fixed+pattern ce))]
        [(equal? prefix "pattern") (cdr (fixed+pattern ce))]
        [else (choice-value* ce prefix)]))
(define (choice-value* ce prefix)
  (for/or ([(k v) (in-hash ce)])
    (define ks (symbol->string k))
    (and (string-prefix? ks prefix) (> (string-length ks) (string-length prefix))
         (char-upper-case? (string-ref ks (string-length prefix))) v)))
;; fixed+pattern : ElementDef -> (cons fixed|#f pattern|#f)   an element's fixed[x] and pattern[x],
;; found once (every value of the element is held to them)
(define fixed+patterns (make-weak-hasheq))
(define (fixed+pattern ce)
  (hash-ref! fixed+patterns ce (lambda () (cons (choice-value* ce "fixed") (choice-value* ce "pattern")))))

;; coded values for binding: 'code scalar -> (#f . code); Coding -> (system . code); CodeableConcept -> its codings
;; coded-values : ElementDef value -> (listof (cons system|#f|'none code))   #f for a bare code,
;; 'none for a Coding that names no system
(define (coded-values ce v)
  (define tc (single-type-code ce))
  (cond
    [(and (equal? tc "code") (string? v)) (list (cons #f v))]
    [(and (hash? v) (list? (hash-ref v 'coding #f)))       ; CodeableConcept
     (for/list ([c (in-list (hash-ref v 'coding))] #:when (hash? c)) (cons (coding-system c) (hash-ref c 'code #f)))]
    [(and (hash? v) (hash-ref v 'code #f))                 ; Coding
     (list (cons (coding-system v) (hash-ref v 'code)))]
    [else '()]))

;; an element path relative to its resource root ("" = the root itself)
;; rel-path : path -> path
(define (rel-path p)
  ;; a choice element is named `value[x]` in a definition and `value` in FHIRPath (as FHIRPath,
  ;; `value[x]` indexes `value` by a name, which finds nothing: every constraint on a choice
  ;; element — US Core's us-core-3 on Observation.value[x] — went unchecked)
  (define segs (map (lambda (s) (regexp-replace #rx"\\[x\\]$" s "")) (string-split p ".")))
  (if (> (length segs) 1) (string-join (cdr segs) ".") ""))

;; strip JSON nulls and empty arrays (and unwrap jnum -> its number) for fixed/pattern comparison.
;; JSON `false` is a VALUE and must survive — dropping it would make a fixed/pattern boolean false
;; unverifiable.
;; prune : jsexpr -> jsexpr
(define (prune v)
  (cond [(jnum? v) (jnum-value v)]
        [(hash? v) (for/hash ([(k x) (in-hash v)]
                              #:unless (or (eq? x 'null) (null? x)))
                     (values k (prune x)))]
        [(list? v) (map prune v)]
        [else v]))
;; every key/elt of `pat` present+matching in `v` (recursive subset)
;; json-contains? : pattern jsexpr -> boolean
(define (json-contains? pat v)
  (cond [(and (hash? pat) (hash? v)) (for/and ([(k pv) (in-hash pat)]) (and (hash-has-key? v k) (json-contains? pv (hash-ref v k))))]
        [(and (list? pat) (list? v)) (for/and ([p (in-list pat)]) (for/or ([x (in-list v)]) (json-contains? p x)))]
        [else (equal? pat v)]))

;; issues->outcome : (listof Issue) -> OperationOutcome node
(define (issues->outcome issues)
  (ok-or-raise
   (from-json
    (hasheq 'resourceType "OperationOutcome"
            'issue (if (null? issues)
                       (list (hasheq 'severity (code:issue-severity "information") 'code (code:issue-type "informational")
                                     'details (hasheq 'text "All OK")))
                       (for/list ([i (in-list issues)])
                         (drop-false (hasheq 'severity (issue-severity i) 'code (issue-code i)
                                             'diagnostics (issue-msg i)
                                             'expression (let ([e (or (issue-location i) (issue-path i))]) (and e (list e)))))))))))

;; ── living examples: the pure rule helpers + slicing on a synthetic snapshot ─────────────────
(module+ test
  (require rackunit)
  ;; prune: nulls and empty arrays vanish; false SURVIVES (it is a value)
  (check-equal? (prune (hasheq 'a 'null 'b '() 'c #f 'd 1)) (hash 'c #f 'd 1))
  ;; json-contains?: recursive subset — pattern keys must all be present and match
  (check-true  (json-contains? (hash 'code "x") (hash 'code "x" 'display "X")))
  (check-false (json-contains? (hash 'code "x") (hash 'display "X")))
  (check-true  (json-contains? (list (hash 'a 1)) (list (hash 'b 2) (hash 'a 1))))
  ;; choice keys: valueQuantity targets value[x]; valueBad is a disallowed variant
  (check-true  (key-targets-leaf? "value[x]" 'valueQuantity))
  (check-false (key-targets-leaf? "value[x]" 'value))
  (define choice-ce (hasheq 'path "Observation.value[x]"
                            'type (list (hasheq 'code "Quantity") (hasheq 'code "boolean"))))
  (check-equal? (variant-type "value[x]" choice-ce 'valueQuantity) "Quantity")
  (check-false  (variant-type "value[x]" choice-ce 'valueRange))
  (check-true   (allowed-key? "value[x]" choice-ce 'valueBoolean))
  (check-false  (allowed-key? "value[x]" choice-ce 'valueRange))
  ;; coded-values: code scalar / Coding / CodeableConcept all decompose
  (check-equal? (coded-values (hasheq 'type (list (hasheq 'code "code"))) "male") '((#f . "male")))
  (check-equal? (coded-values (hasheq) (hasheq 'system "s" 'code "c")) '(("s" . "c")))
  ;; json-at: dotted navigation over raw jsexpr, lists fan out
  (check-equal? (json-at (hasheq 'coding (list (hasheq 'code "a") (hasheq 'code "b"))) '("coding" "code"))
                '("a" "b"))
  ;; ---- slicing end-to-end on a synthetic snapshot -------------------------------------------
  ;; DemoR.item is sliced by value discriminator on `kind`; slice "alpha" pins kind="A", min 1
  (define snap
    (list (hasheq 'id "DemoR" 'path "DemoR" 'min 0 'max "*")
          (hasheq 'id "DemoR.item" 'path "DemoR.item" 'min 0 'max "*"
                  'slicing (hasheq 'discriminator (list (hasheq 'type "value" 'path "kind"))))
          (hasheq 'id "DemoR.item:alpha" 'path "DemoR.item" 'sliceName "alpha" 'min 1 'max "*")
          (hasheq 'id "DemoR.item:alpha.kind" 'path "DemoR.item.kind" 'fixedString "A")))
  (define idx (make-element-index snap))
  (define base-ce (car (child-elements idx "DemoR")))
  ;; an instance carrying a kind="A" item satisfies the slice -> no issues
  (check-equal? (slice-issues idx "DemoR" base-ce
                              (hasheq 'item (list (hasheq 'kind "A") (hasheq 'kind "B"))))
                '())
  ;; no kind="A" item -> the slice minimum is violated
  (check-equal? (length (slice-issues idx "DemoR" base-ce (hasheq 'item (list (hasheq 'kind "B"))))) 1)
  ;; FAIL-OPEN: an unresolvable discriminator kind (profile) reports nothing
  (define snap2 (list (car snap)
                      (hash-set (cadr snap) 'slicing
                                (hasheq 'discriminator (list (hasheq 'type "profile" 'path "kind"))))
                      (caddr snap) (cadddr snap)))
  (define idx2 (make-element-index snap2))
  (check-equal? (slice-issues idx2 "DemoR" (car (child-elements idx2 "DemoR"))
                              (hasheq 'item (list (hasheq 'kind "B"))))
                '())
  ;; FAIL-OPEN: a slice with no pinned value at the discriminator path reports nothing
  (define snap3 (list (car snap) (cadr snap) (caddr snap)
                      (hasheq 'id "DemoR.item:alpha.kind" 'path "DemoR.item.kind")))
  (define idx3 (make-element-index snap3))
  (check-equal? (slice-issues idx3 "DemoR" (car (child-elements idx3 "DemoR"))
                              (hasheq 'item (list (hasheq 'kind "B"))))
                '())
  ;; a slice that constrains nothing at the discriminator claims no entry: an entry of "alpha" is
  ;; still held to alpha's children (value[x] only Quantity); one whose constraint we cannot read
  ;; (a required binding at kind) leaves the match undecided -> nothing
  (define (snap4 beta-kind)
    (append (list (car snap) (cadr snap) (caddr snap) (cadddr snap)
                  (hasheq 'id "DemoR.item:alpha.value[x]" 'path "DemoR.item.value[x]" 'min 0 'max "1"
                          'type (list (hasheq 'code "Quantity")))
                  (hasheq 'id "DemoR.item:beta" 'path "DemoR.item" 'sliceName "beta" 'min 0 'max "*"))
            beta-kind))
  (define stray-entry (hasheq 'item (list (hasheq 'kind "A" 'valueString "x"))))
  (define idx4 (make-element-index (snap4 '())))
  (check-equal? (map issue-msg (slice-issues idx4 "DemoR" (car (child-elements idx4 "DemoR")) stray-entry))
                '("valueString is not allowed in slice 'alpha' (value[x]: Quantity)"))
  (define idx5 (make-element-index
                (snap4 (list (hasheq 'id "DemoR.item:beta.kind" 'path "DemoR.item.kind"
                                     'binding (hasheq 'strength "required" 'valueSet "http://example.org/vs"))))))
  (check-equal? (slice-issues idx5 "DemoR" (car (child-elements idx5 "DemoR")) stray-entry) '()))

(module+ test
  ;; evidence: a Quantity with a unit and no number is said so, not printed as a Coding
  (check-equal? (compact-json (hasheq 'system "http://unitsofmeasure.org" 'code "mm[Hg]")) "'mm[Hg]' (no number)")
  (check-equal? (compact-json (hasheq 'value 120)) "120 (no unit)")
  ;; a value in a unit that converts to the rule's says what it is in that unit; one that does not, nothing
  (check-equal? (with-conversion "component[0].valueQuantity = 20 'kPa'" "value.where(code = 'mm[Hg]').exists()")
                "component[0].valueQuantity = 20 'kPa' (= 150 'mm[Hg]')")
  (check-equal? (with-conversion "valueQuantity = 4 'mmol/L'" "value.where(code = 'mg/dL').exists()")
                "valueQuantity = 4 'mmol/L'")
  (check-equal? (with-conversion "component[0].valueQuantity = 130 'mmHg'" "value.where(code = 'mm[Hg]').exists()")
                "component[0].valueQuantity = 130 'mmHg' (mercury is written mm[Hg])")
  (check-equal? (compact-json (hasheq 'system "http://loinc.org" 'code "8480-6")) "http://loinc.org#8480-6"))

(module+ test
  ;; a common clinical spelling names the UCUM code it means
  (define (warn code) (issue-msg (car (ucum-issues "Quantity" "x" (hasheq 'value 1 'system "http://unitsofmeasure.org" 'code code)))))
  (check-regexp-match #rx"`msec` is not a UCUM unit [(]did you mean `ms`[?][)]" (warn "msec"))
  (check-regexp-match #rx"`bpm` is not a UCUM unit [(]did you mean `/min`[?][)]" (warn "bpm"))
  (check-regexp-match #rx"mercury is written mm\\[Hg\\]" (warn "mmHg")))

;; ---- what the Core IR route calls (conformance/ir/) -------------------------------------------
;; The rule functions and the walk's own state, for the back ends that run check-programs
;; (fhir/conformance/ir/run): they call these, so an issue is said in the same words, at the same
;; place, by both routes. Not part of the validator's interface.
(module+ rules
  (provide current-validate-engine ir-hooks walk walk/walker root-below
           issue at-place here current-place current-binding
           resource-id-issues contained-id-issues unknown-element-issues
           cardinality-issues array-shape-issues
           empty-object-issues fixed-pattern-issues* range-issues primitive-issues ucum-issues
           unknown-code-issues binding-issues reference-target-issues recurse-issues
           type-slice-issues datatype-profile-issues primitive-element-issues slice-issues
           instances-of leaf-facts fixed+pattern bounds-of elem-type-codes single-type-code
           primitive-code? capitalize quantity-types target-profiles datatype-profile-index
           element-slices discriminator-paths choice-leaf? key-targets-leaf?
           invariant-sites site? site-path site-rel site-constraints focus-items focus-path ready
           (struct-out cplan) check-planned constraint-plan core-constraint? constraint-severity best-practice?
           checked-constraint? datatype-site-index node-children json-shape-issue lexical-issues local-canonical-issues))
