#lang racket/base

;;; snapshot.rkt — generate a StructureDefinition snapshot from its differential + parent.
;;;
;;; A port of FHIR's ProfileUtilities-style algorithm (build.fhir.org/profiling.html):
;;;   - base = the parent's snapshot, re-rooted from the parent's type to this type;
;;;   - each differential element is matched to a base element by (path, sliceName) and merged
;;;     (the differential's set keys win); unmatched differential elements (specialization-added
;;;     children, or slices) are inserted in order under their parent;
;;;   - choice [x] constraints set `type` (the path stays value[x]); contentReference expands;
;;;   - each element gets `id` and `base` (origin path/min/max).
;;; Maximal-faithful is the target; residual fields are documented by the comparison test.
;;;
;;; An Element is an ElementDefinition jsexpr; a Result is the (listof Element) under construction,
;;; in snapshot order. Elements are found by id (`element-id`: the id, else the path — ids encode
;;; slices, `component:systolic.code`) or by (path, sliceName) (`find-elem`), and inserted after the
;;; last element of their parent's subtree (`insert-after-subtree`), so order is kept.

(require racket/list
         racket/string
         racket/contract
         fhir/kernel/extension-definition
         (only-in fhir/igtools/extensions ext:implied-type-slice ext:obligation-profile ext:structuredefinition-fmm
                  ext:binding-definition ext:no-binding)
         (prefix-in r4: (only-in fhir/core/r4/extensions
                                 ext:elementdefinition-isCommonBinding ext:structuredefinition-standards-status
                                 ext:structuredefinition-category
                                 ext:structuredefinition-explicit-type-name ext:structuredefinition-security-category
                                 ext:structuredefinition-wg ext:structuredefinition-normative-version
                                 ext:structuredefinition-standards-status-reason ext:structuredefinition-summary))
         fhir/canonical
         "sd-index.rkt")

(provide
 (contract-out
  [generate-snapshot (-> hash? list?)]      ; an SD jsexpr -> its snapshot elements
  ;; the snapshot elements an SD carries (#f when it carries none: generate one)
  [shipped-snapshot  (-> hash? (or/c #f (listof hash?)))]
  ;; the framework types no snapshot describes usefully (Resource, Element, Extension, …)
  [opaque-type?      (-> string? boolean?)]
  [snapshot-paths    (-> list? list?)]     ; elements -> their paths
  ;; how a differential element is laid over the element it starts from (below)
  [current-differential-merger (parameter/c (-> hash? hash? boolean? (-> hash? hash? hash?) hash?))]))

;; sd-jsexpr -> (listof element-jsexpr)
(define (generate-snapshot sd)
  (define my-type (hash-ref sd 'type))
  (define base-url (hash-ref sd 'baseDefinition #f))
  (define diff (sourced (elements-of sd 'differential) (hash-ref sd 'url #f)))
  (cond
    [(not base-url) diff]                       ; no parent (Base) -> differential is the snapshot
    [else
     (define parent (resolve-sd-raw base-url))
     (cond
       [(not parent) diff]                      ; parent unresolvable -> best effort
       [else
        ;; rerooted by the root elements' paths: a logical model's type is its url, while its
        ;; elements' paths begin with its name
        (define parent-snapshot (snapshot-of parent))
        (define from (if (pair? parent-snapshot) (hash-ref (car parent-snapshot) 'path) (hash-ref parent 'type)))
        (define to (let ([d0 (elements-of sd 'differential)])
                     (if (and (pair? d0) (not (string-contains? (hash-ref (car d0) 'path "") ".")))
                         (hash-ref (car d0) 'path)
                         my-type)))
        (define base (inherited (reroot parent-snapshot from to)
                                (hash-ref parent 'url base-url)))
        (with-implied-type-slices
         (in-definition-order
          (expand-dived-datatypes (with-slice-children (apply-differential base (typed-choices diff base)) base))
          base)
         base)])]))

;; with-slice-children : Result Result -> Result
;; A slice of an element that has children in the base (a backbone element: Bundle.entry,
;; Composition.section) has those children too, each under the slice's id (ProfilePathProcessor
;; walks the base's children for every slice the differential names): what the differential says
;; of them is already there; the rest come from the base's definition, not from what this profile
;; says of the unsliced element. A slice of a datatype has no children in the base: it gets them
;; only when the profile dives into it (expand-dived-datatypes).
(define (with-slice-children result base)
  (for/fold ([r result]) ([e (in-list result)] #:when (hash-ref e 'sliceName #f))
    (define sid (element-id e))
    (define m (regexp-match #rx"^(.*):[^.:]+$" sid))
    (define unsliced (and m (cadr m)))
    (cond
      [(not unsliced) r]
      [else
       (define prefix (string-append unsliced "."))
       (for/fold ([r r]) ([b (in-list base)]
                          #:when (string-prefix? (element-id b) prefix)
                          #:unless (string-contains? (substring (element-id b) (string-length prefix)) ":"))
         (define kid-id (string-append sid "." (substring (element-id b) (string-length prefix))))
         (define kid (hash-set b 'id kid-id))
         (cond
           [(index-of-id r kid-id) r]
           ;; an element of extensions with a slice the differential names is sliced as every
           ;; extension element is (ProfilePathProcessor's makeExtensionSlicing), and documented
           ;; as one (`documented`)
           [(and (extension-element? kid)
                 (for/or ([x (in-list r)]) (string-prefix? (element-id x) (string-append kid-id ":"))))
            (insert-under r (drop-last-segment kid-id) (hash-set (as-an-extension kid) 'slicing extension-slicing))]
           [else (insert-under r (drop-last-segment kid-id) kid)]))])))

;; with-implied-type-slices : Result Result -> Result
;; A choice sliced by type has a slice for every type it allows (ProfilePathProcessor's
;; addImpliedTypeSlices): each type no slice of one type names gets one, made from the base's
;; element (not from the slicer), named `<element><Type>`, min 0, that one type, without a binding
;; its type cannot take, and marked with the tools' implied-type-slice extension — after the
;; slices the differential made. They are not inherited: a parent's are dropped and made again for
;; the types still uncovered.
(define (with-implied-type-slices result base)
  (define implied? (lambda (e) (for/or ([x (in-list (hash-ref e 'extension '()))])
                                 (equal? (hash-ref x 'url #f) (extension-definition-url ext:implied-type-slice)))))
  (define kept (filter (lambda (e) (not (implied? e))) result))
  (define base-by-id (for/hash ([e (in-list base)]) (values (element-id e) e)))
  (let loop ([es kept] [out '()])
    (cond
      [(null? es) (reverse out)]
      [(type-slicer? (car es))
       (define slicer (car es))
       (define id (element-id slicer))
       (define-values (subtree rest)
         (splitf-at (cdr es) (lambda (e) (let ([i (element-id e)])
                                           (or (string-prefix? i (string-append id "."))
                                               (string-prefix? i (string-append id ":")))))))
       (define named (for/list ([e (in-list subtree)]
                                #:when (regexp-match? (regexp (string-append "^" (regexp-quote id) ":[^.:]+$"))
                                                      (element-id e))
                                #:when (= 1 (length (hash-ref e 'type '()))))
                       (hash-ref (car (hash-ref e 'type)) 'code #f)))
       (define template (hash-ref base-by-id id slicer))
       (define made
         (for/list ([t (in-list (hash-ref slicer 'type '()))]
                    #:unless (member (hash-ref t 'code #f) named))
           (implied-type-slice slicer template t)))
       ;; the subtree is walked too (a slicer may stand inside it); the made slices follow it
       (loop rest (append (reverse made) (reverse (with-implied-type-slices subtree base)) (list slicer) out))]
      [else (loop (cdr es) (cons (car es) out))])))

;; type-slicer? : Element -> Boolean   sliced by type, by `$this`, and not prohibited
(define (type-slicer? e)
  (define slicing (hash-ref e 'slicing #f))
  (define ds (and slicing (hash-ref slicing 'discriminator '())))
  (and (pair? ds) (null? (cdr ds))
       (equal? (hash-ref (car ds) 'type #f) "type")
       (equal? (hash-ref (car ds) 'path #f) "$this")
       (not (equal? (hash-ref e 'max #f) "0"))))

;; implied-type-slice : Element Element TypeRef -> Element
(define (implied-type-slice slicer template t)
  (define code (hash-ref t 'code))
  (define root (regexp-replace #rx"\\[x\\]$" (last (string-split (hash-ref slicer 'path) ".")) ""))
  (define name (string-append root (string-upcase (substring code 0 1)) (substring code 1)))
  (define e0 (for/fold ([e template]) ([k '(slicing sliceName)]) (hash-remove e k)))
  (define e1 (if (and (hash-has-key? e0 'binding) (not (bindable-type? code))) (hash-remove e0 'binding) e0))
  (hash-set* e1
             'id (string-append (element-id slicer) ":" name)
             'path (hash-ref slicer 'path)
             'sliceName name
             'min 0
             'type (list t)
             'extension (append (hash-ref e1 'extension '())
                                (list (hasheq 'url (extension-definition-url ext:implied-type-slice)
                                              'valueBoolean #t)))))

;; bindable-type? : String -> Boolean   the types the reference keeps a binding on (hasBindableType)
(define (bindable-type? code)
  (and (member code '("Coding" "CodeableConcept" "Quantity" "uri" "string" "code" "CodeableReference")) #t))

;; in-definition-order : Result Result -> Result   the snapshot in the order the reference writes it
;; (ProfileUtilities walks the base and the differential in step): an element, then its children in
;; their definition's order — the base's for what the base has, the datatype's for the children of
;; an element dived into —, then its slices in the order they were made, each followed by its own
;; children. Elements were placed after their parent's subtree as they were met, so an extension
;; slice the differential states after `identifier` came after it, and `subject.reference` before
;; `subject.id`. Elements whose place nothing says (a logical model's own) keep their order.
(define (in-definition-order result base)
  (define base-rank (for/hash ([e (in-list base)] [i (in-naturals)]) (values (hash-ref e 'path) i)))
  (define by-id (for/hash ([e (in-list result)]) (values (element-id e) e)))
  (define position (for/hash ([e (in-list result)] [i (in-naturals)]) (values (element-id e) i)))
  ;; an id's parent (its last segment taken off) and the element it slices (its last ":name" off)
  (define (last-segment id) (last (string-split id ".")))
  (define (slice-of id)
    (define seg (last-segment id))
    (define m (regexp-match #rx"^(.*)[:/][^:/]+$" seg))
    (and m (string-append (let ([p (drop-last-segment id)]) (if (equal? p id) "" (string-append p "."))) (cadr m))))
  (define children (make-hash)) (define slices (make-hash))
  (for ([e (in-list result)])
    (define id (element-id e))
    (cond
      [(slice-of id) => (lambda (s) (hash-update! slices s (lambda (l) (cons id l)) '()))]
      [(string-contains? id ".") (hash-update! children (drop-last-segment id) (lambda (l) (cons id l)) '())]))
  (define (child-rank parent-id id)
    (define e (hash-ref by-id id))
    (define path (hash-ref e 'path))
    (cond
      [(hash-ref base-rank path #f) => values]
      [else
       (define parent (hash-ref by-id parent-id #f))
       (define t (and parent (element-type-code parent)))
       (define seg (car (string-split (last-segment id) ":")))
       (define defs (if t (base-type-snapshot t) '()))
       (or (for/first ([k (in-list defs)] [i (in-naturals)]
                       #:when (equal? (hash-ref k 'path #f) (string-append t "." seg)))
             i)
           (+ 1000000 (hash-ref position id)))]))
  (define (emit id)
    (cons (hash-ref by-id id)
          (append
           (append* (map emit (sort (reverse (hash-ref children id '())) < #:key (lambda (c) (child-rank id c)))))
           (append* (map emit (reverse (hash-ref slices id '())))))))
  (define roots (for/list ([e (in-list result)] #:unless (string-contains? (element-id e) ".")) (element-id e)))
  (define ordered (append* (map emit roots)))
  ;; anything the tree did not reach (an id whose parent is missing) keeps its place at the end
  (if (= (length ordered) (length result)) ordered
      (append ordered (remove* ordered result))))

;; typed-choices : (listof Element) Result -> (listof Element)
;; A differential may name a choice element by one of its types — `Observation.valueQuantity`,
;; and elements below it — where the base has `Observation.value[x]`: a profile written by hand
;; does, and the reference reads it as the type slice `value[x]:valueQuantity`. Each such element
;; is rewritten to that slice's path and id (the slice's own element with its sliceName and its
;; one type), so that it is merged, expanded and validated as a type slice is. Taken as written
;; it was a new element with only the children the differential named, and a validation against
;; the snapshot refused every other child of the datatype (`coding.display` "is not defined").
;; A path the base has as written, and an id that already names a slice there, are left alone.
;; And as the reference does, the choice element itself is then sliced by type, CLOSED: it takes
;; the named types only, and is required when a named type is (unless the differential states the
;; choice element itself, which is then the author's word).
(define (typed-choices diff base)
  (define-values (moved heads)
    (for/fold ([moved '()] [heads '()] #:result (values (reverse moved) (reverse heads)))
              ([d (in-list (typed-choice-elements diff base))])
      (values (cons (car d) moved) (if (cdr d) (cons (cdr d) heads) heads))))
  (define stated (for/hash ([d (in-list diff)]) (values (hash-ref d 'id (hash-ref d 'path "")) #t)))
  ;; the choice elements to state, each once, before the first slice of it
  (define choices (remove-duplicates (for/list ([h (in-list heads)] #:unless (hash-has-key? stated (car h))) (car h))))
  (define (choice-element id)
    (define mine (filter (lambda (h) (equal? (car h) id)) heads))
    (define required (for/sum ([h (in-list mine)]) (cadddr h)))
    (define el
      (hasheq 'id id 'path (cadr (car mine))
              'slicing (hasheq 'discriminator (list (hasheq 'type "type" 'path "$this")) 'ordered #f 'rules "closed")
              'type (for/list ([c (in-list (remove-duplicates (map caddr mine)))]) (hasheq 'code c))))
    (if (positive? required) (hash-set el 'min 1) el))
  (let loop ([ds moved] [todo choices])
    (cond [(null? ds) '()]
          [(for/first ([id (in-list todo)] #:when (string-prefix? (hash-ref (car ds) 'id "") (string-append id ":"))) id)
           => (lambda (id) (cons (choice-element id) (loop ds (remove id todo))))]
          [else (cons (car ds) (loop (cdr ds) todo))])))

;; typed-choice-elements : (listof Element) Result -> (listof (cons Element (or/c #f Head)))
;; each differential element, rewritten when it names a choice by a type; with it, for the slice's
;; own element, a Head: (list choice-id choice-path type-code min)
(define (typed-choice-elements diff base)
  (define by-path (for/hash ([e (in-list base)]) (values (hash-ref e 'path "") e)))
  ;; typed : parent-path segment -> (cons stem type-code) | #f   `valueQuantity` under a parent
  ;; whose `value[x]` takes Quantity
  (define (typed parent seg)
    (for/or ([i (in-range 1 (string-length seg))] #:when (char-upper-case? (string-ref seg i)))
      (define stem (substring seg 0 i))
      (define choice (hash-ref by-path (string-append parent "." stem "[x]") #f))
      (define code
        (and choice
             (for/or ([t (in-list (let ([ts (hash-ref choice 'type '())]) (if (list? ts) ts '())))])
               (define c (and (hash? t) (hash-ref t 'code #f)))
               (and (string? c) (positive? (string-length c))
                    (equal? (string-append (string-upcase (substring c 0 1)) (substring c 1)) (substring seg i))
                    c))))
      (and code (cons stem code))))
  (define (rewritten d)
    (define path (hash-ref d 'path ""))
    (define segs (string-split path "."))
    (define id-segs (string-split (hash-ref d 'id path) "."))
    (define at        ; the first segment that names a choice by its type, with what it names
      (and (= (length segs) (length id-segs))
           (let loop ([k 1])
             (cond [(>= k (length segs)) #f]
                   [(hash-has-key? by-path (string-join (take segs (add1 k)) ".")) (loop (add1 k))]
                   [(typed (string-join (take segs k) ".") (list-ref segs k)) => (lambda (found) (cons k found))]
                   [else #f]))))
    (cond
      [(not at) (cons d #f)]
      [(not (equal? (list-ref id-segs (car at)) (list-ref segs (car at)))) (cons d #f)]   ; the id says more there already
      [else
       (define k (car at))
       (define stem (cadr at))
       (define seg (list-ref segs k))
       (define moved
         (hash-set* d
                    'path (string-join (list-set segs k (string-append stem "[x]")) ".")
                    'id (string-join (list-set id-segs k (string-append stem "[x]:" seg)) ".")))
       (define choice-id (string-join (append (take id-segs k) (list (string-append stem "[x]"))) "."))
       (define choice-path (string-join (append (take segs k) (list (string-append stem "[x]"))) "."))
       (if (= k (sub1 (length segs)))
           (cons (hash-set* moved
                            'sliceName (hash-ref d 'sliceName seg)
                            'type (hash-ref d 'type (list (hasheq 'code (cddr at)))))
                 (list choice-id choice-path (cddr at) (let ([m (hash-ref d 'min 0)]) (if (exact-nonnegative-integer? m) m 0))))
           (cons moved #f))]))
  (map rewritten diff))

;; sourced : (listof Element) url|#f -> (listof Element)   a constraint the differential states
;; without its `source` is the profile's own: it is written with the profile's url, as the
;; reference's snapshot generation writes it. A snapshot then says of every constraint where it
;; is from (a guide's compiler writes it; a profile written by hand need not).
(define (sourced elements url)
  (define (own c) (if (and (hash? c) (not (hash-ref c 'source #f))) (hash-set c 'source url) c))
  (if (string? url)
      (for/list ([e (in-list elements)])
        (define cs (hash-ref e 'constraint #f))
        (if (and (list? cs) (pair? cs)) (hash-set e 'constraint (map own cs)) e))
      elements))

;; ---- datatype expansion (ProfileUtilities' "walk into the datatype") ------------------------
;; Where a profile DIVES INTO a complex-typed element (constrains `Provenance.meta.profile`), the
;; reference snapshot carries that datatype's WHOLE element set re-rooted under the path
;; (Provenance.meta.id/.extension/.versionId/…), not just the constrained child. For every element
;; that (a) has exactly one complex type and (b) has at least one descendant in the result, fill in
;; the datatype's missing children. Fail-open: an unresolvable type expands to nothing.
;; iterated to a FIXED POINT: expanding `agent.who` (a Reference) exposes `agent.who.identifier`,
;; which the profile may itself have dived into and which must then expand as an Identifier
(define (expand-dived-datatypes elements0)
  (let loop ([elements elements0] [fuel 8])
    (define next (expand-once elements))
    (if (or (zero? fuel) (= (length next) (length elements))) next (loop next (sub1 fuel)))))

;; expand-once : Result -> Result   one round of the datatype expansion
(define (expand-once elements)
  ;; by ID, so a slice's children (`agent:X.role.coding`) expand under the slice, not the base
  (define dived                     ; ids the profile has descended into
    (for/fold ([s (hash)]) ([e (in-list elements)] #:when (string-contains? (element-id e) "."))
      (hash-set s (drop-last-segment (element-id e)) #t)))
  (for/fold ([result elements])
            ([e (in-list elements)]
             #:when (hash-ref dived (element-id e) #f))
    (define t (element-type-code e))
    (cond
      [(or (not t) (not (expandable-type? t))) result]
      [else
       (define path (hash-ref e 'path))
       (define id (element-id e))
       ;; every element the type defines: its children, and the children of its backbone
       ;; elements (Dosage.doseAndRate.dose[x]) — a type's snapshot holds no deeper datatype, so
       ;; a datatype child stays unexpanded until the profile dives into it too
       ;; (what a datatype's elements do not pass on is left out, as for a parent's: `inherited`)
       (for/fold ([r result]) ([k (in-list (inherited (cdr (base-type-snapshot t)) #f))]   ; cdr drops the type's root
                               #:unless (string-contains? (hash-ref k 'id (hash-ref k 'path "")) ":"))
         (define seg (substring (hash-ref k 'path) (add1 (string-length t))))
         (define kid (hash-set* k 'path (string-append path "." seg) 'id (string-append id "." seg)))
         (define at (index-of-id r (hash-ref kid 'id)))
         (cond
           ;; the profile already constrains this child, but a DIFFERENTIAL element states only
           ;; what it changes — fill in the datatype's definition for every key it omits (notably
           ;; `type`, without which we could not dive further)
           ;; (an element of extensions says nothing of extensions in general: `documented`)
           [at (sliced-from (list-set r at (fill-missing (based-on-definition (list-ref r at) k)
                                                        (if (extension-element? kid) (as-an-extension kid) kid)))
                            kid k)]
           [else (insert-under r (drop-last-segment (hash-ref kid 'id)) (with-base kid))]))])))

;; sliced-from : Result Element Element -> Result   the slices the differential names of an element
;; inside a datatype (`Coding.display.extension:translation`) were placed before the datatype was
;; read, from the differential alone: each is the datatype's element as its slice documents it
;; (`documented`: an extension's root words), with what it does not state filled from there, and
;; the conditions of the definition it is typed by
(define (sliced-from r kid defn)
  (define prefix (string-append (hash-ref kid 'id) ":"))
  (for/list ([e (in-list r)])
    (define id (element-id e))
    (cond
      [(and (string-prefix? id prefix) (not (string-contains? (substring id (string-length prefix)) ".")))
       (define template (documented (hash-remove (hash-remove kid 'slicing) 'id) e))
       (define filled (fill-missing (based-on-definition e defn) (hash-remove template 'min)))
       (define profile (typed-profile filled e))
       (define root (and profile (definition-root profile)))
       (if (and root (pair? (hash-ref root 'condition '())) (not (hash-has-key? filled 'condition)))
           (hash-set filled 'condition (hash-ref root 'condition))
           filled)]
      [else e])))

;; apply-slice-stub : result slice-id path -> result   a slice named only through its children
;; (`c:b.code` without `c:b`): the unsliced element's definition, optional, after the sliced element
(define (apply-slice-stub result id path)
  (define sliced (regexp-replace #rx":[^.:]+$" id ""))
  (define template (or (element-by-id result sliced) (hasheq)))
  (define el (hash-set* (hash-remove template 'slicing)
                        'id id 'path path 'sliceName (cadr (regexp-match #rx":([^.:]+)$" id)) 'min 0))
  (insert-under result sliced el))

;; ---- finding and placing elements -------------------------------------------------------------
;; element-id : Element -> String   the id, else the path (ids encode slices)
(define (element-id e) (hash-ref e 'id (lambda () (hash-ref e 'path ""))))
;; index-of-id : Result String -> Nat | #f ; element-by-id : Result String -> Element | #f
(define (index-of-id result id)
  (for/or ([e (in-list result)] [i (in-naturals)]) (and (equal? (element-id e) id) i)))
(define (element-by-id result id)
  (for/or ([e (in-list result)]) (and (equal? (hash-ref e 'id #f) id) e)))
;; drop-last-segment : String -> String   "A.b.c" -> "A.b" (an id or a path); a bare name stays
(define (drop-last-segment s)
  (define segs (string-split s "."))
  (if (> (length segs) 1) (string-join (drop-right segs 1) ".") s))

;; insert-after-subtree : Result (Element -> Boolean) Element -> Result
;; after the last element of the subtree `in?` recognises; at the end when there is none
(define (insert-after-subtree result in? el)
  (define pos (for/fold ([pos #f]) ([e (in-list result)] [i (in-naturals)]) (if (in? e) (add1 i) pos)))
  (if pos (append (take result pos) (list el) (drop result pos)) (append result (list el))))
;; insert-under : Result parent-id Element -> Result   under the parent's subtree BY ID (its
;; children and its slices)
(define (insert-under result parent el)
  (insert-after-subtree result
                        (lambda (e) (let ([x (element-id e)])
                                      (or (equal? x parent) (string-prefix? x (string-append parent "."))
                                          (string-prefix? x (string-append parent ":")))))
                        el))
;; insert-element : Result Element -> Result   under its parent's subtree BY PATH
(define (insert-element result d)
  (define parent (drop-last-segment (hash-ref d 'path)))
  (insert-after-subtree result
                        (lambda (e) (let ([p (hash-ref e 'path)])
                                      (or (string=? p parent) (string-prefix? p (string-append parent ".")))))
                        d))

;; based-on-definition : Element Element -> Element   an element the differential states inside a
;; datatype (`Patient.name.family 1..1`) was given a base of its own path and its own cardinality
;; when it was placed (`with-base`), before its datatype was read: its base is the datatype's
;; element (HumanName.family 0..1). Read as its own, a profile that requires a family name made
;; `family` an element that repeats (base.max "*"), and a list of names passed for one.
(define (based-on-definition e defn)
  (define b (hash-ref e 'base #f))
  (if (and (hash? b) (equal? (hash-ref b 'path #f) (hash-ref e 'path #f)))
      (hash-set e 'base (or (hash-ref defn 'base #f)
                            (hasheq 'path (hash-ref defn 'path) 'min (hash-ref defn 'min 0) 'max (hash-ref defn 'max "*"))))
      e))

;; fill-missing : Element Element -> Element   existing keys win; the datatype definition supplies the rest
(define (fill-missing e defn)
  (for/fold ([h e]) ([(k v) (in-hash defn)])
    (if (hash-has-key? h k) h (hash-set h k v))))

;; direct-child? : String String -> Boolean   is p one segment below parent?
(define (direct-child? parent p)
  (and (string-prefix? p (string-append parent "."))
       (not (string-contains? (substring p (add1 (string-length parent))) "."))))

;; expandable-type? : type-code -> Boolean   a type the profile may dive into: a datatype or a
;; primitive (`text.extension` brings `text.id` and `text.value` with it, as the reference writes
;; it) whose snapshot has elements; not a framework type
(define (expandable-type? t)
  (and (not (opaque-type? t))
       (pair? (base-type-snapshot t))
       (pair? (cdr (base-type-snapshot t)))))

;; opaque-type? : type-code -> boolean   a framework type: a jump into it finds nothing to check
(define opaque-types '("Resource" "DomainResource" "Element" "BackboneElement" "Extension"))
;; (asked for every complex value a validation walks: the lengths differ, so the length decides
;; nearly every "no" before a name is compared)
(define (opaque-type? code)
  (define n (string-length code))
  (and (or (= n 8) (= n 14) (= n 7) (= n 15) (= n 9))
       (member code opaque-types)
       #t))

;; shipped-snapshot : SD -> (listof Element) | #f   the snapshot the SD carries, when it has elements
(define (shipped-snapshot sd)
  (define s (hash-ref sd 'snapshot #f))
  (define es (and (hash? s) (hash-ref s 'element #f)))
  (and (list? es) (pair? es) es))

;; snapshot-of : SD -> (listof Element)   a parent's snapshot, generated (recursively) when it ships none
(define (snapshot-of sd) (or (shipped-snapshot sd) (generate-snapshot sd)))

;; elements-of : SD 'snapshot|'differential -> (listof Element)
(define (elements-of sd key)
  (define o (hash-ref sd key #f))
  (if (hash? o) (hash-ref o 'element '()) '()))

;; -------------------------------------------------------------------
;; re-rooting (parent type prefix -> this type prefix)
;; -------------------------------------------------------------------
;; reroot : (listof Element) String String -> (listof Element)   the type prefix of path and id rewritten
(define (reroot elements from to)
  (for/list ([e (in-list elements)])
    (define e1 (hash-set e 'path (reroot-path (hash-ref e 'path) from to)))
    (if (hash-has-key? e1 'id)
        (hash-set e1 'id (reroot-path (hash-ref e1 'id) from to))
        e1)))

(define (reroot-path p from to)
  (cond [(string=? p from) to]
        [(string-prefix? p (string-append from ".")) (string-append to (substring p (string-length from)))]
        [else p]))

;; -------------------------------------------------------------------
;; apply the differential onto the (re-rooted) base snapshot
;; -------------------------------------------------------------------
;; apply-differential : Result (listof Element) -> Result   each differential element merged in or placed
(define (apply-differential base diff)
  (for/fold ([result base]) ([d (in-list diff)])
    (define idx (find-elem result (hash-ref d 'path) (hash-ref d 'sliceName #f)))
    (define id (hash-ref d 'id #f))
    (cond
      ;; an element INSIDE a slice (`component:a.code`) shares its path with the unsliced element
      ;; (`component.code`): it is matched by id, and a new one is the unsliced element's definition
      ;; overlaid by the diff, placed under its slice — never merged into the unsliced element
      [(and id (inside-slice? id)) (apply-in-slice result d id base)]
      [idx (list-set result idx (merge-differential (documented (list-ref result idx) d) d))]
      ;; a named slice with no existing match: re-root from the base element at the same path so the
      ;; slice inherits the full base datatype definition (type/short/constraint), then overlay the diff
      ;; (the base's element, not what this profile says of the unsliced one: ProfilePathProcessor
      ;; builds each slice from the base cursor)
      [(and (hash-ref d 'sliceName #f)
            (or (base-elem-at base (hash-ref d 'path)) (base-elem-at result (hash-ref d 'path))))
       => (lambda (template)
            ;; a slice inherits the base element's definition, but NOT its min: a slice is
            ;; optional unless the differential says otherwise (the base's min constrains the
            ;; SUM over slices, not each one). Without this a slice of a required element would
            ;; be reported as itself required.
            ;; nor its slicing: a slice is resliced only when the differential says so
            (define merged (merge-differential (documented (hash-remove template 'slicing) d) d #t))
            (define sliced (if (hash-has-key? d 'min) merged (hash-set merged 'min 0)))
            (insert-element result (with-id sliced)))]
      [else
       ;; new element: insert it, then expand the inherited children of a BackboneElement/Element
       (define r1 (insert-element result (with-id (with-base d))))
       (for/fold ([r r1]) ([kid (in-list (backbone-children (hash-ref d 'path) (element-type-code d)))])
         (insert-element r (with-id (with-base kid))))])))

;; documented : Element DiffElement -> Element
;; What an element the differential states starts from, before the differential is laid over it
;; (ProfileUtilities' updateFromDefinition): an element of extensions says nothing of
;; extensions in general (checkExtensionDoco: "there's no point copying across all the
;; underlying definitional stuff"), and an element typed by one extension, or by a profile of a
;; resource, takes that definition's own words (its root element's definition, short, comment,
;; requirements, aliases and mappings).
(define (documented e d)
  (define e1 (if (extension-element? e) (as-an-extension e) e))
  (define profile (typed-profile e1 d))
  (define root (and profile (definition-root profile)))
  (cond
    [(not root) e1]
    [else
     (define (take h k) (if (hash-has-key? root k) (hash-set h k (hash-ref root k)) h))
     (let* ([h (take e1 'definition)]
            [h (if (hash-has-key? root 'short) (hash-set h 'short (hash-ref root 'short)) (hash-remove h 'short))]
            [h (take h 'comment)]
            [h (take h 'requirements)]
            [h (if (pair? (hash-ref root 'alias '())) (hash-set h 'alias (hash-ref root 'alias)) (hash-remove h 'alias))]
            [h (if (pair? (hash-ref root 'mapping '())) (hash-set h 'mapping (hash-ref root 'mapping)) (hash-remove h 'mapping))]
            ;; and the conditions its root is under (the root is the slice's template there)
            [h (let ([mine (hash-ref h 'condition '())] [theirs (hash-ref root 'condition '())])
                 (define both (remove-duplicates (append (if (list? mine) mine '()) (if (list? theirs) theirs '()))))
                 (if (pair? both) (hash-set h 'condition both) h))])
       h)]))

;; extension-slicing : Slicing   how an element of extensions is sliced when a slice is named
;; and nothing states its slicing
(define extension-slicing
  (hasheq 'discriminator (list (hasheq 'type "value" 'path "url")) 'ordered #f 'rules "open"))

;; extension-element? : Element -> Boolean   `Extension`, or an element `extension`/`modifierExtension`
(define (extension-element? e)
  (define p (hash-ref e 'path ""))
  (or (equal? p "Extension") (string-suffix? p ".extension") (string-suffix? p ".modifierExtension")))
(define (as-an-extension e)
  (for/fold ([h (hash-set* e 'definition "An Extension" 'short "Extension")])
            ([k '(comment requirements alias mapping)])
    (hash-remove h k)))

;; typed-profile : Element DiffElement -> SD | #f   the definition a slice's one profile, else the
;; differential's, names, when it is an extension's or a resource's
(define (typed-profile e d)
  (define (one-profile x)
    (define ts (hash-ref x 'type '()))
    (and (list? ts) (= 1 (length ts))
         (let ([ps (hash-ref (car ts) 'profile '())]) (and (list? ps) (pair? ps) (car ps)))))
  (define url (or (and (hash-ref e 'sliceName #f) (one-profile e)) (one-profile d)))
  (define sd (and (string? url) (resolve-sd-raw url)))
  (and sd (or (equal? (hash-ref sd 'type #f) "Extension") (equal? (hash-ref sd 'kind #f) "resource")) sd))
;; definition-root : SD -> Element | #f
(define (definition-root sd)
  (define url (hash-ref sd 'url #f))
  (define es
    (cond
      [(pair? (elements-of sd 'snapshot)) (elements-of sd 'snapshot)]
      ;; a profile with no snapshot (a guide's own, as compiled) is read as its snapshot would
      ;; be: its root's comment and mappings are its base's; one being made already is not
      ;; made again (a profile that names itself, through a slice)
      [(and url (not (member url (current-making))))
       (parameterize ([current-making (cons url (current-making))]) (generate-snapshot sd))]
      [else (elements-of sd 'differential)]))
  (and (pair? es) (car es)))
;; the profiles whose snapshot is being made (a guard against a profile that names itself)
(define current-making (make-parameter '()))

;; inherited : Result String -> Result
;; The base as a profile inherits it: the extensions an element does not pass on removed
;; (ProfileUtilities' NON_INHERITED_ED_URLS: a definition's standards status, maturity, work
;; group …, and a binding's common-binding mark), a constraint with no source given its
;; definition's url, and a `contentReference` to an element of the parent made absolute.
(define (inherited elements parent-url)
  (define (keep exts) (filter (lambda (x) (not (member (hash-ref x 'url #f) non-inherited-urls))) exts))
  (for/list ([e (in-list elements)])
    (let* ([e (if (pair? (hash-ref e 'extension '()))
                  (let ([k (keep (hash-ref e 'extension))]) (if (null? k) (hash-remove e 'extension) (hash-set e 'extension k)))
                  e)]
           [b (hash-ref e 'binding #f)]
           [e (if (and (hash? b) (pair? (hash-ref b 'extension '())))
                  (let ([k (keep (hash-ref b 'extension))])
                    (hash-set e 'binding (if (null? k) (hash-remove b 'extension) (hash-set b 'extension k))))
                  e)]
           [cs (hash-ref e 'constraint #f)]
           [e (if (and (list? cs) parent-url)
                  (hash-set e 'constraint (for/list ([c (in-list cs)])
                                            (if (and (hash? c) (not (hash-has-key? c 'source))) (hash-set c 'source parent-url) c)))
                  e)]
           [cr (hash-ref e 'contentReference #f)]
           [e (if (and (string? cr) (string-prefix? cr "#") parent-url)
                  (hash-set e 'contentReference (string-append (canonical-url parent-url) cr))
                  e)])
      e)))

;; the extensions an element does not pass on to a profile of it
(define non-inherited-urls
  (map extension-definition-url
       (list r4:ext:elementdefinition-isCommonBinding r4:ext:structuredefinition-standards-status
             r4:ext:structuredefinition-category ext:structuredefinition-fmm
             r4:ext:structuredefinition-explicit-type-name r4:ext:structuredefinition-security-category
             r4:ext:structuredefinition-wg r4:ext:structuredefinition-normative-version
             r4:ext:structuredefinition-standards-status-reason r4:ext:structuredefinition-summary
             ext:obligation-profile ext:binding-definition ext:no-binding)))

;; inside-slice? : id -> boolean   an ancestor segment of the id names a slice
(define (inside-slice? id)
  (define segs (string-split id "."))
  (for/or ([seg (in-list (drop-right segs 1))]) (regexp-match? #rx":" seg)))
(define (strip-slices id) (regexp-replace* #rx":[^.]+" id ""))

;; apply-in-slice : result diff-element id -> result
;; a differential may skip ancestors (`agent:X.who.identifier` without `agent:X.who`): those inside
;; the slice are created first, from the unsliced element, so the datatype expansion can descend
(define (apply-in-slice result0 d id [base '()])
  (define parent-id (drop-last-segment id))
  (define result
    (if (and (regexp-match? #rx":" parent-id) (not (element-by-id result0 parent-id)))
        (let ([pp (drop-last-segment (hash-ref d 'path))])
          (if (inside-slice? parent-id)
              (apply-in-slice result0 (hasheq 'id parent-id 'path pp) parent-id base)
              (apply-slice-stub result0 parent-id pp)))
        result0))
  (define at (for/or ([e (in-list result)] [i (in-naturals)]) (and (equal? (hash-ref e 'id #f) id) i)))
  (cond
    [at (list-set result at (merge-differential (documented (list-ref result at) d) d))]
    [else
     ;; the base's element (a slice's children are the base's: what this profile says of the
     ;; unsliced element is not said of a slice), else this profile's, else the differential's
     (define template (or (element-by-id base (strip-slices id)) (element-by-id result (strip-slices id)) (with-base d)))
     (define merged (merge-differential (documented template d) d (and (hash-ref d 'sliceName #f) #t)))
     ;; a slice (of a choice, a reslice) is optional unless the diff says otherwise
     (define el (if (and (hash-ref d 'sliceName #f) (not (hash-has-key? d 'min))) (hash-set merged 'min 0) merged))
     (insert-under result parent-id el)]))

;; the base (non-slice) element at `path` in the current result, or #f
(define (base-elem-at result path)
  (for/or ([e (in-list result)])
    (and (equal? (hash-ref e 'path) path) (not (hash-ref e 'sliceName #f)) e)))

;; the single FHIR type code of a differential element (or #f)
(define (element-type-code d)
  (define ts (hash-ref d 'type #f))
  (and (list? ts) (pair? ts) (hash-ref (car ts) 'code #f)))

;; the inherited child elements (id/extension[/modifierExtension]) for a BackboneElement or
;; Element-typed element, re-rooted under `path`
(define (backbone-children path type-code)
  (define base-type
    (cond [(equal? type-code "BackboneElement") "BackboneElement"]
          [(equal? type-code "Element") "Element"]
          [else #f]))
  (cond
    [(not base-type) '()]
    [else (reroot (cdr (base-type-snapshot base-type)) base-type path)]))   ; cdr drops the root

;; base-type-snapshot : type-code -> elements   the type's snapshot in the current package context
;; (keyed by the context too: R4 and R5 define the same codes differently, and a process — a server,
;; fhir-mcp, `fsh check` — can change packages between calls; keyed by the code alone, the first
;; context's snapshot was served to every later one)
(define base-type-cache (make-hash))
(define (base-type-snapshot t)
  (hash-ref! base-type-cache (cons (sd-context) t)
             (lambda ()
               (define sd (resolve-sd-raw t))
               (if sd (snapshot-of sd) '()))))

;; index of the element matching (path, sliceName), or #f
(define (find-elem result path slice)
  (for/or ([e (in-list result)] [i (in-naturals)])
    (and (string=? (hash-ref e 'path) path)
         (equal? (hash-ref e 'sliceName #f) slice)
         i)))

;; differential overrides the base for every key it sets; base keeps the rest. `constraint` is the
;; exception — a differential may add invariants without restating inherited ones, so it ACCUMULATES
;; (base ++ diff, order-preserving) rather than replacing.
;; current-differential-merger : (parameter (Element DiffElement Boolean Merge -> Element))
;; Where a differential element is laid over the element it starts from (its base's, or for a new
;; slice the base's template), with whether it makes a new slice and the merge itself
;; (`merge-element`). By default the merge alone: what this generator answers for validation. A
;; publisher's snapshot does more there (the IG Publisher merges the root of a datatype profile
;; first, and marks how much of it it merged: fhir/site/snapshot), which is a caller's to give.
(define current-differential-merger (make-parameter (lambda (e d new-slice? merge) (merge e d))))
(define (merge-differential e d [new-slice? #f])
  ((current-differential-merger) e d new-slice? merge-element))

(define (merge-element base diff)
  (for/fold ([b base]) ([(k v) (in-hash diff)])
    (if (and (eq? k 'constraint) (list? (hash-ref base 'constraint #f)))
        (hash-set b 'constraint (append (hash-ref base 'constraint) (if (list? v) v (list v))))
        (hash-set b k v))))

;; id defaults to the path (slices append :sliceName); base records the origin cardinality
;; with-id / with-base : Element -> Element
(define (with-id d)
  (if (hash-has-key? d 'id) d
      (hash-set d 'id (let ([p (hash-ref d 'path)] [s (hash-ref d 'sliceName #f)])
                        (if s (string-append p ":" s) p)))))
(define (with-base d)
  (if (hash-has-key? d 'base) d
      (hash-set d 'base (hasheq 'path (hash-ref d 'path)
                                'min (hash-ref d 'min 0) 'max (hash-ref d 'max "*")))))

;; -------------------------------------------------------------------
;; convenience: the ordered list of element paths (for tests/inspection)
;; -------------------------------------------------------------------
(define (snapshot-paths elements) (map (lambda (e) (hash-ref e 'path)) elements))

;; ── living examples: the pure merge mechanics on synthetic elements ──────────────────────────
(module+ test
  (require rackunit)
  ;; re-rooting rewrites the type prefix on path and id, and nothing else
  (check-equal? (reroot-path "Base" "Base" "MyProfile") "MyProfile")
  (check-equal? (reroot-path "Base.field" "Base" "MyProfile") "MyProfile.field")
  (check-equal? (reroot-path "Other.field" "Base" "MyProfile") "Other.field")
  ;; merge: differential keys WIN, base keeps the rest...
  (check-equal? (merge-element (hasheq 'path "T.a" 'min 0 'short "base")
                               (hasheq 'min 1))
                (hasheq 'path "T.a" 'min 1 'short "base"))
  ;; ...except constraint, which ACCUMULATES (inherited invariants are never lost)
  (check-equal? (hash-ref (merge-element (hasheq 'constraint (list (hasheq 'key "b-1")))
                                         (hasheq 'constraint (list (hasheq 'key "d-1"))))
                          'constraint)
                (list (hasheq 'key "b-1") (hasheq 'key "d-1")))
  ;; find-elem matches on (path, sliceName) — a slice never shadows its base element
  (define elems (list (hasheq 'path "T") (hasheq 'path "T.x")
                      (hasheq 'path "T.x" 'sliceName "s1")))
  (check-equal? (find-elem elems "T.x" #f) 1)
  (check-equal? (find-elem elems "T.x" "s1") 2)
  (check-false (find-elem elems "T.x" "s2"))
  ;; insertion lands AFTER the last element under the parent (snapshot order preserved)
  (check-equal? (snapshot-paths
                 (insert-element (list (hasheq 'path "T") (hasheq 'path "T.a") (hasheq 'path "T.z"))
                                 (hasheq 'path "T.a.kid")))
                '("T" "T.a" "T.a.kid" "T.z"))
  ;; ids default to path, slices to path:sliceName
  (check-equal? (hash-ref (with-id (hasheq 'path "T.x" 'sliceName "mrn")) 'id) "T.x:mrn")
  ;; an element stated inside a datatype is based on the datatype's element, not on itself
  (check-equal? (hash-ref (based-on-definition (hasheq 'path "Patient.name.family" 'min 1 'base (hasheq 'path "Patient.name.family" 'min 1 'max "*"))
                                               (hasheq 'path "HumanName.family" 'min 0 'max "1" 'base (hasheq 'path "HumanName.family" 'min 0 'max "1")))
                          'base)
                (hasheq 'path "HumanName.family" 'min 0 'max "1"))
  (check-equal? (hash-ref (based-on-definition (hasheq 'path "Patient.name.use" 'base (hasheq 'path "HumanName.use" 'min 0 'max "1"))
                                               (hasheq 'path "HumanName.use" 'min 0 'max "1"))
                          'base)
                (hasheq 'path "HumanName.use" 'min 0 'max "1"))
  ;; end-to-end on a synthetic pair: re-root + override + slice inheriting the base template
  (define base-sd
    (hasheq 'type "T" 'url "urn:T"
            'snapshot (hasheq 'element (list (hasheq 'path "T" 'min 0 'max "*")
                                             (hasheq 'path "T.x" 'min 0 'max "*" 'short "the x")))))
  (define snap (apply-differential
                (reroot (hash-ref (hash-ref base-sd 'snapshot) 'element) "T" "P")
                (list (hasheq 'path "P.x" 'min 1)
                      (hasheq 'path "P.x" 'sliceName "s1" 'min 1))))
  (check-equal? (snapshot-paths snap) '("P" "P.x" "P.x"))
  ;; an element INSIDE a slice shares its path with the unsliced element but is its own element:
  ;; matched by id, built from the unsliced definition, placed under the slice (a missing in-slice
  ;; ancestor is created first) — the unsliced element is left alone
  (define in-slice
    (apply-differential
     (list (hasheq 'id "P" 'path "P") (hasheq 'id "P.c" 'path "P.c" 'max "*")
           (hasheq 'id "P.c.code" 'path "P.c.code" 'min 1 'max "1") (hasheq 'id "P.c.v" 'path "P.c.v" 'max "1"))
     (list (hasheq 'id "P.c:a" 'path "P.c" 'sliceName "a")
           (hasheq 'id "P.c:a.code" 'path "P.c.code" 'patternCode "x")
           (hasheq 'id "P.c:b.code" 'path "P.c.code" 'patternCode "y"))))
  (check-equal? (map (lambda (e) (hash-ref e 'id)) in-slice)
                '("P" "P.c" "P.c.code" "P.c.v" "P.c:a" "P.c:a.code" "P.c:b" "P.c:b.code"))
  (check-false (hash-ref (list-ref in-slice 2) 'patternCode #f))    ; the unsliced code is untouched
  (check-equal? (hash-ref (list-ref in-slice 5) 'min) 1)             ; inherited from P.c.code
  (check-equal? (hash-ref (cadr snap) 'min) 1)                      ; narrowed
  (check-equal? (hash-ref (cadr snap) 'short) "the x")              ; inherited
  (check-equal? (hash-ref (caddr snap) 'sliceName) "s1")
  (check-equal? (hash-ref (caddr snap) 'short) "the x")             ; slice inherits the base template
  ;; a datatype a profile dives into is expanded from the CURRENT package context: R5's Attachment
  ;; has `height`, R4's does not (the cache was keyed by the type code alone, so whichever version
  ;; came first was served to both)
  (define r4 ((dynamic-require 'fhir/spec-package 'spec-package-path) "hl7.fhir.r4.core.tgz" #:optional? #t))
  (define r5 ((dynamic-require 'fhir/spec-package 'spec-package-path) "hl7.fhir.r5.core.tgz" #:optional? #t))
  (when (and r4 r5)
    (define dives (hasheq 'resourceType "StructureDefinition" 'type "DocumentReference" 'derivation "constraint"
                          'baseDefinition "http://hl7.org/fhir/StructureDefinition/DocumentReference"
                          'differential (hasheq 'element (list (hasheq 'id "DocumentReference.content.attachment.url"
                                                                       'path "DocumentReference.content.attachment.url" 'min 1)))))
    (define (has-height? pkg)
      (parameterize ([current-sd-packages (list pkg)])
        (and (member "DocumentReference.content.attachment.height" (snapshot-paths (generate-snapshot dives))) #t)))
    (check-true (has-height? r5))
    (check-false (has-height? r4))
    (check-true (has-height? r5)))
  (when r4
    (define (profile type els)
      (hasheq 'resourceType "StructureDefinition" 'type type 'derivation "constraint" 'url (string-append "http://x/" type)
              'baseDefinition (string-append "http://hl7.org/fhir/StructureDefinition/" type)
              'differential (hasheq 'element els)))
    (define (by-id els id) (for/first ([e (in-list els)] #:when (equal? (hash-ref e 'id #f) id)) e))
    (parameterize ([current-sd-packages (list r4)])
      ;; a slice inside a dived datatype is the datatype's element as its extension documents it:
      ;; it keeps the element's constraints (it had none: its template was the differential)
      (define coding
        (generate-snapshot
         (profile "Coding"
                  (list (hasheq 'id "Coding.display.extension" 'path "Coding.display.extension"
                                'slicing (hasheq 'discriminator (list (hasheq 'type "value" 'path "url")) 'rules "open"))
                        (hasheq 'id "Coding.display.extension:translation" 'path "Coding.display.extension"
                                'sliceName "translation"
                                'type (list (hasheq 'code "Extension" 'profile (list "http://hl7.org/fhir/StructureDefinition/translation"))))))))
      (define tr (by-id coding "Coding.display.extension:translation"))
      (check-true (pair? (hash-ref tr 'constraint '())))
      (check-equal? (hash-ref (by-id coding "Coding.display.extension") 'short) "Extension")
      ;; the element of extensions of a backbone slice, whose slice alone the differential names, is
      ;; sliced by url and documented as an extension
      (define comp
        (generate-snapshot
         (profile "Composition"
                  (list (hasheq 'id "Composition.section" 'path "Composition.section"
                                'slicing (hasheq 'discriminator (list (hasheq 'type "pattern" 'path "code")) 'rules "open"))
                        (hasheq 'id "Composition.section:s" 'path "Composition.section" 'sliceName "s")
                        (hasheq 'id "Composition.section:s.extension:note" 'path "Composition.section.extension" 'sliceName "note"
                                'type (list (hasheq 'code "Extension" 'profile (list "http://hl7.org/fhir/StructureDefinition/narrativeLink"))))))))
      (define slicer (by-id comp "Composition.section:s.extension"))
      (check-equal? (hash-ref (car (hash-ref (hash-ref slicer 'slicing) 'discriminator)) 'path) "url")
      (check-equal? (hash-ref slicer 'definition) "An Extension"))))
