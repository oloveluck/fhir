#lang racket/base
;;; snapshot.rkt — a profile's snapshot as the IG Publisher writes it.
;;;
;;; This toolkit's generator (fhir/sd/snapshot) answers what validation needs. The IG Publisher's
;;; (org.hl7.fhir.r5 7.0.10, the core library of publisher 3.0.11) does more where a differential
;;; element is laid over its base, and it corrects some published core definitions when it loads
;;; them. Both show in a guide's pages, so a site drawn from this toolkit's own snapshot does them
;;; too, through the generator's one seam (`current-differential-merger`):
;;;
;;; - the root of a datatype profile an element is given (`type.profile`) is merged into it before
;;;   the differential (ProfilePathProcessor.getTypeProfileForRootMerge, TypeProfileRootMerger), and
;;;   each type profile is marked with how much of its root the element carries
;;;   (`type-profile-constraints`: full, partial, none; markTypeProfileConstraints);
;;; - a new slice typed by a resource profile takes that profile's root cardinality, marked partial;
;;; - a relative link in markdown an element takes from its base is made absolute, at the base's
;;;   web root (ProfileUtilities.updateURLs, processRelativeUrls: `](provenance.html#)` in R4's
;;;   Meta.source is `](http://hl7.org/fhir/R4/provenance.html#)` in a profile); what the profile's
;;;   own differential writes is left as written;
;;; - what PackageHackerR5 corrects at load: R4 types `Resource.id` as FHIRPath's String with the
;;;   fhir-type `string` (R4B and R5 say `id`), and old snapshots of SimpleQuantity lack sqty-1.
;;;
;;; A Status is "full" | "partial" | "none" (the tools' type-profile-constraints codes).
;;; A Statuses is (hash url -> Status), urls without their version.

(require racket/contract racket/list racket/string
         (only-in fhir/sd/snapshot generate-snapshot shipped-snapshot current-differential-merger)
         (only-in fhir/sd/sd-index resolve-sd-raw)
         (only-in fhir/canonical canonical-url core-definition-url)
         (only-in fhir/kernel/extension-definition extension-definition-url extension-json)
         (only-in fhir/igtools/extensions ext:type-profile-constraints ext:obligation ext:snapshot-source
                       ext:snapshot-base-version ext:additional-binding)
         (only-in fhir/igtools/codes code:type-profile-constraints)
         (only-in fhir/core/r4/extensions ext:structuredefinition-fhir-type)
         (only-in fhir/core/r4/codes code:structure-definition-kind code:type-derivation-rule code:binding-strength
                  code:discriminator-type code:resource-slicing-rules))

(provide (contract-out
          ;; an SD jsexpr -> its snapshot elements, as the IG Publisher generates them
          ;; with #:base-link, what a relative link in a base's markdown is made (#f: left)
          [published-snapshot (->* (hash?) (#:base-link (or/c #f (-> string? (or/c #f string?)))) list?)]
          ;; an SD jsexpr -> the extensions the publisher puts on the snapshot it generates
          [snapshot-extensions (-> hash? list?)]))

;; published-snapshot : SD [#:base-link (string -> string|#f)] -> (listof Element)
(define (published-snapshot sd #:base-link [base-link #f])
  (define els (with-obligation-sources
                (map loaded-element
                     (on-made-base
                      (parameterize ([current-differential-merger publisher-merge])
                        (generate-snapshot sd))
                      sd))
                sd))
  (if base-link (linked-from-base els sd base-link) els))

;; ---------------------------------------------------------------------------------------------
;; Base, which R4 lacks: the IG Publisher's context makes one when no package has it
;; (BaseWorkerContext.finishLoading, ProfileUtilities.makeBaseDefinition), one element 0..* that is
;; no modifier. A logical model built on Base (directly, or on another built on it) has its root
;; laid over that element, so the root is 0..* with that base where its differential says nothing.

;; made-base-root : Element   the made Base's one element
(define made-base-root (hasheq 'id "Base" 'path "Base" 'min 0 'max "*"
                               'base (hasheq 'path "Base" 'min 0 'max "*") 'isModifier #f))

;; on-made-base : (listof Element) SD -> (listof Element)   the root laid over the made Base's when
;; the definitions it is built on end at a Base nothing here defines
(define (on-made-base els sd)
  (define (ends-at-made-base? s seen)
    (define b (and s (hash-ref s 'baseDefinition #f)))
    (cond
      [(or (not (string? b)) (memq s seen)) #f]
      [(resolve-sd-raw b) => (lambda (p) (ends-at-made-base? p (cons s seen)))]
      [else (equal? (canonical-url b) (core-definition-url "Base"))]))
  (if (and (pair? els) (ends-at-made-base? sd '()))
      (cons (for/fold ([r (car els)]) ([k (in-list '(min max base isModifier))])
              (if (hash-has-key? r k) r (hash-set r k (hash-ref made-base-root k))))
            (cdr els))
      els))

;; snapshot-extensions : SD -> (listof Extension)   what a generated snapshot carries itself
;; (ProfileUtilities.generateSnapshot): the version of the definition it was built on, when that
;; definition has one (the made Base has the context's FHIR version, the definition's own)
(define (snapshot-extensions sd)
  (define b (hash-ref sd 'baseDefinition #f))
  (define base (and (string? b) (resolve-sd-raw b)))
  (define v (cond [base (hash-ref base 'version #f)]
                  [(and (string? b) (equal? (canonical-url b) (core-definition-url "Base"))) (hash-ref sd 'fhirVersion #f)]
                  [else #f]))
  (if (string? v) (list (extension-json ext:snapshot-base-version v)) '()))

;; ---------------------------------------------------------------------------------------------
;; where an obligation came from (ProfileUtilities.markExtensionSource): each obligation the
;; snapshot holds is given, last, a `snapshot-source` naming the versioned canonical of the
;; definition that stated it, unless it names one already

;; with-obligation-sources : (listof Element) SD -> (listof Element)
(define (with-obligation-sources els sd)
  (define obligation-url (extension-definition-url ext:obligation))
  (define source-url (extension-definition-url ext:snapshot-source))
  (define chain (definition-chain sd))
  (define (source-of e x)
    (or (for/first ([s (in-list chain)] #:when (states? (stated-element s (hash-ref e 'id #f)) x)) s)
        (for*/first ([t (in-list (listed e 'type))] [p (in-list (listed t 'profile))]
                     #:when (string? p)
                     [s (in-value (resolve-sd-raw p))]
                     #:when (and s (states? (stated-root s) x)))
          s)
        sd))
  (define (marked-obligation e x)
    (if (and (equal? (hash-ref x 'url #f) obligation-url)
             (not (for/or ([p (in-list (listed x 'extension))]) (equal? (hash-ref p 'url #f) source-url))))
        (hash-set x 'extension (append (listed x 'extension)
                                       (list (extension-json ext:snapshot-source (versioned-url (source-of e x))))))
        x))
  (for/list ([e (in-list els)])
    (if (null? (listed e 'extension))
        e
        (hash-set e 'extension (for/list ([x (in-list (listed e 'extension))]) (marked-obligation e x))))))

;; definition-chain : SD -> (listof SD)   the definition, then each it constrains, up to the first
;; that is not a constraint (a base type)
(define (definition-chain sd)
  (let loop ([s sd] [seen '()])
    (cond
      [(or (not s) (memq s seen)) (reverse seen)]
      [(equal? (hash-ref s 'derivation #f) (code:type-derivation-rule "constraint"))
       (define b (hash-ref s 'baseDefinition #f))
       (loop (and (string? b) (resolve-sd-raw b)) (cons s seen))]
      [else (reverse seen)])))

;; stated-element : SD string|#f -> DiffElement|#f   the element of that id the differential states
(define (stated-element s id)
  (and id (for/first ([d (in-list (listed (hash-ref s 'differential (hasheq)) 'element))]
                      #:when (equal? (hash-ref d 'id #f) id))
            d)))

;; stated-root : SD -> DiffElement|#f   the root element a differential states (a type profile's)
(define (stated-root s)
  (define ds (listed (hash-ref s 'differential (hasheq)) 'element))
  (and (pair? ds) (not (regexp-match? #rx"[.]" (hash-ref (car ds) 'path ""))) (car ds)))

;; states? : DiffElement|#f Extension -> boolean   the element states that extension
(define (states? d x) (and d (member x (listed d 'extension)) #t))

;; versioned-url : SD -> string   its canonical, with `|version` when it has a version
(define (versioned-url s)
  (define v (hash-ref s 'version #f))
  (if (string? v) (string-append (hash-ref s 'url "") "|" v) (hash-ref s 'url "")))

;; ---------------------------------------------------------------------------------------------
;; links in markdown a profile takes from its base

;; markdown-keys : (listof Symbol)   the markdown an element carries (updateURLs)
(define markdown-keys '(definition comment requirements meaningWhenMissing))

;; linked-from-base : (listof Element) SD (string -> string|#f) -> (listof Element)
(define (linked-from-base els sd base-link)
  (define stated (for/hash ([d (in-list (listed (hash-ref sd 'differential (hasheq)) 'element))])
                   (values (hash-ref d 'id (hash-ref d 'path "")) d)))
  (for/list ([e (in-list els)])
    (define d (hash-ref stated (hash-ref e 'id (hash-ref e 'path "")) (hasheq)))
    (define (fix s) (if (string? s) (absolute-links s base-link) s))
    (define e1 (for/fold ([h e]) ([k (in-list markdown-keys)] #:when (and (hash-has-key? h k) (not (hash-has-key? d k))))
                 (hash-set h k (fix (hash-ref h k)))))
    (define b (hash-ref e1 'binding #f))
    (if (and (hash? b) (hash-has-key? b 'description)
             (not (hash-has-key? (let ([db (hash-ref d 'binding #f)]) (if (hash? db) db (hasheq))) 'description)))
        (hash-set e1 'binding (hash-set b 'description (fix (hash-ref b 'description))))
        e1)))

;; absolute-links : string (string -> string|#f) -> string   each `](url)` the procedure answers
;; for, as it answers; the text right-trimmed, as processRelativeUrls returns it
(define (absolute-links md base-link)
  (string-trim
   (regexp-replace* #rx"\\]\\(([^)]*)\\)" md
                    (lambda (all url) (let ([a (base-link url)]) (if a (string-append "](" a ")") all))))
   #:left? #f))

;; ---------------------------------------------------------------------------------------------
;; the merge of a differential element

;; publisher-merge : Element DiffElement Boolean (Element DiffElement -> Element) -> Element
(define (publisher-merge e0 d new-slice? merge)
  (define-values (e statuses0) (resource-slot e0 d))
  (define profile (root-merge-profile d e))
  (define-values (e1 merged0) (if profile (merge-type-root e profile) (values e (hash))))
  (define merged (for/fold ([h merged0]) ([(k v) (in-hash statuses0)]) (hash-set h k v)))
  (define out0 (merge e1 d))
  (define-values (out statuses) (if new-slice? (resource-profile-root out0 merged) (values out0 merged)))
  (marked out e statuses))

;; resource-slot : Element DiffElement -> (values Element Statuses)   the template a slice starts
;; from when its element holds a resource or an extension and the differential names its profile.
;; An element that holds any
;; resource (`Bundle.entry.resource`) given one resource profile: its template is that profile's
;; root, without the root's constraints ("the sense of %resource changes when the root resource is
;; treated as an element"), and the profile is marked partial (ProfilePathProcessor)
(define (resource-slot e d)
  (define ts (listed e 'type))
  (define dts (listed d 'type))
  (define ps (and (= 1 (length dts)) (listed (car dts) 'profile)))
  (define sdt (and (= 1 (length ts)) ps (= 1 (length ps)) (string? (car ps)) (resolve-sd-raw (car ps))))
  (cond
    [(and sdt (equal? (hash-ref (car ts) 'code #f) (resource-type))
          (equal? (hash-ref sdt 'kind #f) (code:structure-definition-kind "resource")))
     (define root (root-of sdt))
     (values (if root
                 (hash-set (hash-remove e 'constraint) 'isSummary (eq? (hash-ref root 'isSummary #f) #t))
                 e)
             (hash (canonical-url (car ps)) (code:type-profile-constraints "partial")))]
    ;; an extension element given one extension: its template is that extension's root
    ;; (ProfilePathProcessor, APPLY_PROPERTIES_FROM_SLICER off); what the generator has not
    ;; already taken from the root is its constraints, in the root's own wording
    [(and sdt (= 1 (length ts)) (extension-type? (hash-ref (car ts) 'code #f))
          (extension-type? (hash-ref sdt 'type #f)))
     (define root (root-of sdt))
     (values (if (and root (pair? (listed root 'constraint))) (hash-set e 'constraint (listed root 'constraint)) e)
             (hash))]
    [else (values e (hash))]))

;; resource-type : -> string   the abstract type every resource is (Resource's own definition names it)
(define (resource-type) (let ([sd (resolve-sd-raw "Resource")]) (and sd (hash-ref sd 'type #f))))

;; root-merge-profile : DiffElement Element -> SD|#f   the datatype profile whose root is merged:
;; the differential's one type with one profile, which the element it starts from lacks
(define (root-merge-profile d e)
  (define ts (hash-ref d 'type '()))
  (define ps (and (list? ts) (= 1 (length ts)) (hash-ref (car ts) 'profile '())))
  (and (list? ps) (= 1 (length ps)) (string? (car ps))
       (not (member (canonical-url (car ps)) (map canonical-url (element-profiles e))))
       (let ([sd (resolve-sd-raw (car ps))])
         (and sd (datatype-profile? sd) sd))))

;; datatype-profile? : SD -> Boolean   a constraint on a datatype other than Extension
(define (datatype-profile? sd)
  (and (member (hash-ref sd 'kind #f) (list (code:structure-definition-kind "complex-type")
                                           (code:structure-definition-kind "primitive-type")))
       (equal? (hash-ref sd 'derivation #f) (code:type-derivation-rule "constraint"))
       (not (extension-type? (hash-ref sd 'type #f)))))

;; extension-type? : string|#f -> Boolean   the Extension type (a type's name)
(define (extension-type? t) (equal? t "Extension"))

;; element-profiles : Element -> (listof string)   every type's profiles
(define (element-profiles e)
  (for*/list ([t (in-list (let ([ts (hash-ref e 'type '())]) (if (list? ts) ts '())))]
              [p (in-list (let ([ps (hash-ref t 'profile '())]) (if (list? ps) ps '())))]
              #:when (string? p))
    p))

;; root-of : SD -> Element|#f   a definition's root element, from its published snapshot or one
;; generated as the publisher would
(define (root-of sd)
  (define els (or (shipped-snapshot sd) (published-snapshot sd)))
  (and (pair? els) (car els)))

;; merge-type-root : Element SD -> (values Element Statuses)   TypeProfileRootMerger.merge: what
;; the profile's root adds over the root of the type it constrains
(define (merge-type-root e profile)
  (define type-root (root-of profile))
  (define core (resolve-sd-raw (hash-ref profile 'type "")))
  (define core-root (or (and core (root-of core)) (hasheq)))
  (define url (canonical-url (hash-ref profile 'url "")))
  (cond
    [(not type-root) (values e (hash))]
    [else
     (define-values (out issues complete?) (merged-root e type-root core-root url))
     (define status
       (cond [(and (null? issues) complete?) (code:type-profile-constraints "full")]
             [(and (null? issues) (equal? out e)) (code:type-profile-constraints "none")]
             [else (code:type-profile-constraints "partial")]))
     (values out (hash url status))]))

;; merged-root : Element Element Element string -> (values Element (listof Symbol) Boolean)
;; the element with the type root's additions, the problems met (a conflict), and whether all of
;; it could be represented (a different required binding cannot)
(define (merged-root e type-root core-root url)
  (define issues '())
  (define complete? #t)
  (define (issue! what) (set! issues (cons what issues)))
  (define h e)
  ;; cardinality: the highest min, the lowest max
  (when (and (hash-has-key? type-root 'min) (or (not (hash-has-key? h 'min)) (> (hash-ref type-root 'min) (hash-ref h 'min))))
    (set! h (hash-set h 'min (hash-ref type-root 'min))))
  (when (and (hash-has-key? type-root 'max) (or (not (hash-has-key? h 'max)) (< (max-int (hash-ref type-root 'max)) (max-int (hash-ref h 'max)))))
    (set! h (hash-set h 'max (hash-ref type-root 'max))))
  ;; fixed or pattern: the type root's when the element has none; a conflict otherwise
  (let ([tv (value-of type-root)] [ev (value-of h)])
    (cond [(not tv) (void)]
          [(not ev) (set! h (hash-set h (car tv) (cdr tv)))]
          [(not (equal? (cdr tv) (cdr ev))) (issue! (quote fixed))]
          [(and (fixed-key? (car tv)) (not (fixed-key? (car ev))))
           (set! h (hash-set (hash-remove h (car ev)) (car tv) (cdr tv)))]))
  ;; ranges and lengths
  (for ([k (in-list (prefixed-keys type-root "minValue"))])
    (cond [(null? (prefixed-keys h "minValue")) (set! h (hash-set h k (hash-ref type-root k)))]
          [else (define c (compare-values (hash-ref type-root k) (hash-ref h (car (prefixed-keys h "minValue")))))
                (cond [(not c) (issue! (quote minValue))]
                      [(> c 0) (set! h (hash-set (hash-remove h (car (prefixed-keys h "minValue"))) k (hash-ref type-root k)))])]))
  (for ([k (in-list (prefixed-keys type-root "maxValue"))])
    (cond [(null? (prefixed-keys h "maxValue")) (set! h (hash-set h k (hash-ref type-root k)))]
          [else (define c (compare-values (hash-ref type-root k) (hash-ref h (car (prefixed-keys h "maxValue")))))
                (cond [(not c) (issue! (quote maxValue))]
                      [(< c 0) (set! h (hash-set (hash-remove h (car (prefixed-keys h "maxValue"))) k (hash-ref type-root k)))])]))
  (when (and (hash-has-key? type-root 'maxLength)
             (or (not (hash-has-key? h 'maxLength)) (< (hash-ref type-root 'maxLength) (hash-ref h 'maxLength))))
    (set! h (hash-set h 'maxLength (hash-ref type-root 'maxLength))))
  ;; constraints the profile added over the type, by key
  (define core-keys (map (lambda (c) (hash-ref c 'key #f)) (listed core-root 'constraint)))
  (for ([c (in-list (listed type-root 'constraint))] #:unless (member (hash-ref c 'key #f) core-keys))
    (define existing (for/first ([x (in-list (listed h 'constraint))] #:when (equal? (hash-ref x 'key #f) (hash-ref c 'key #f))) x))
    (cond [(not existing)
           (set! h (hash-set h 'constraint (append (listed h 'constraint)
                                                   (list (if (hash-has-key? c 'source) c (hash-set c 'source url))))))]
          [(and (hash-has-key? existing 'expression) (hash-has-key? c 'expression)
                (not (equal? (string-trim (hash-ref existing 'expression)) (string-trim (hash-ref c 'expression)))))
           (issue! (quote constraint))]))
  ;; flags
  (for ([k '(mustHaveValue mustSupport)] #:when (eq? (hash-ref type-root k #f) #t))
    (set! h (hash-set h k #t)))
  ;; mappings: what the profile's root maps beyond the type's
  (for ([m (in-list (listed type-root 'mapping))])
    (define map (mapping-delta m core-root))
    (when (and (string? map) (not (for/or ([x (in-list (listed h 'mapping))])
                          (and (equal? (hash-ref x 'identity #f) (hash-ref m 'identity #f)) (equal? (hash-ref x 'map #f) map)))))
      (set! h (hash-set h 'mapping (append (listed h 'mapping) (list (hash-set m 'map map)))))))
  ;; binding: the profile's replaces the element's, unless the element's is required and another
  (define tb (hash-ref type-root 'binding #f))
  (when (and tb (not (equal? tb (hash-ref core-root 'binding #f))))
    (define eb (hash-ref h 'binding #f))
    (cond [(and eb (equal? (hash-ref eb 'strength #f) (code:binding-strength "required")) (not (same-binding? eb tb)))
           (set! complete? #f)]
          [(and eb (same-binding? eb tb))
           (set! h (hash-set h 'binding (hash-set (merged-binding eb tb) 'valueSet (hash-ref eb 'valueSet #f))))]
          [else (set! h (hash-set h 'binding (merged-binding eb tb)))]))
  (values h (reverse issues) complete?))

;; merged-binding : Binding|#f Binding -> Binding   the element's binding with the profile's
;; extensions, strength, description and value set (mergeBinding)
(define (merged-binding eb tb)
  (define nb (hash-remove (hash-remove (or eb (hasheq)) 'extension) 'description))
  (for/fold ([b (if (pair? (listed tb 'extension)) (hash-set nb 'extension (listed tb 'extension)) nb)])
            ([k '(strength description valueSet)] #:when (hash-has-key? tb k))
    (hash-set b k (hash-ref tb k))))

;; same-binding? : Binding Binding -> Boolean   the same strength and value set (a version stated
;; on one side only is taken as the same set)
(define (same-binding? a b)
  (and (equal? (hash-ref a 'strength #f) (hash-ref b 'strength #f))
       (let ([x (hash-ref a 'valueSet #f)] [y (hash-ref b 'valueSet #f)])
         (or (equal? x y)
             (and (string? x) (string? y) (equal? (canonical-url x) (canonical-url y))
                  (not (and (string-contains? x "|") (string-contains? y "|"))))))))

;; mapping-delta : Mapping Element -> string|#f   what a mapping adds over the type's of its
;; identity (maps of one identity are joined with `,`)
(define (mapping-delta m core-root)
  (define map (hash-ref m 'map #f))
  (or (for/or ([cm (in-list (listed core-root 'mapping))]
               #:when (and (equal? (hash-ref cm 'identity #f) (hash-ref m 'identity #f)) (hash-ref cm 'map #f)))
        (define cmap (hash-ref cm 'map))
        ;; ('none: it adds nothing over the type's)
        (cond [(equal? cmap map) 'none]
              [(and (string? map) (string-prefix? map (string-append cmap ",")))
               (substring map (add1 (string-length cmap)))]
              [else #f]))
      map))

;; resource-profile-root : Element Statuses -> (values Element Statuses)   a new slice of one
;; profile of a resource: its root's cardinality, and the mark partial ("only the cardinality")
(define (resource-profile-root out statuses)
  (define ps (element-profiles out))
  (define sdt (and (= 1 (length ps)) (resolve-sd-raw (car ps))))
  (cond
    [(or (not sdt) (datatype-profile? sdt)) (values out statuses)]
    [else
     (define statuses1 (if (equal? (hash-ref sdt 'kind #f) (code:structure-definition-kind "resource"))
                           (hash-set statuses (canonical-url (car ps)) (code:type-profile-constraints "partial"))
                           statuses))
     (define root (root-of sdt))
     (define o1 (if (and root (> (hash-ref root 'min 0) 0) (= (hash-ref out 'min 0) 0)) (hash-set out 'min (hash-ref root 'min)) out))
     (define o2 (if (and root (<= (max-int (hash-ref root 'max "*")) 1) (> (max-int (hash-ref o1 'max "*")) 1))
                    (hash-set o1 'max (hash-ref root 'max)) o1))
     (values o2 statuses1)]))

;; marked : Element Element Statuses -> Element   each type profile but an extension's with how much
;; of its root the element carries: as merged here, else as the element it started from says, else none
(define (marked out e statuses)
  (define (mark-of url)
    (cond [(hash-ref statuses url #f) => values]
          [(for*/first ([t (in-list (listed e 'type))]
                        [(p i) (in-indexed (listed t 'profile))]
                        #:when (and (string? p) (equal? (canonical-url p) url)))
             (cons t i))
           => (lambda (ti) (or (profile-mark (car ti) (cdr ti)) 'unmarked))]
          [else (code:type-profile-constraints "none")]))
  (define ts (listed out 'type))
  (if (null? ts) out
      (hash-set out 'type
                (for/list ([t (in-list ts)])
                  (define ps (listed t 'profile))
                  (if (or (null? ps) (extension-type? (hash-ref t 'code #f))) t
                      (let ([metas (for/list ([(p i) (in-indexed ps)])
                                     (define has (profile-mark t i))
                                     (define m (and (not has) (string? p) (mark-of (canonical-url p))))
                                     (define meta (profile-meta t i))
                                     (cond [(or has (not m) (eq? m 'unmarked)) meta]
                                           [else (hash-set (if (hash? meta) meta (hasheq)) 'extension
                                                           (append (listed (if (hash? meta) meta (hasheq)) 'extension)
                                                                   (list (hasheq 'url (extension-definition-url ext:type-profile-constraints)
                                                                                 'valueCode m))))]))])
                        (if (andmap (lambda (x) (eq? x 'null)) metas) t (hash-set t '_profile metas))))))))

;; profile-meta : Type integer -> json   the `_profile` entry of a type's i-th profile ('null: none)
(define (profile-meta t i)
  (define ms (hash-ref t '_profile '()))
  (if (and (list? ms) (< i (length ms))) (list-ref ms i) 'null))
;; profile-mark : Type integer -> Status|#f
(define (profile-mark t i)
  (define meta (profile-meta t i))
  (and (hash? meta)
       (for/first ([x (in-list (listed meta 'extension))]
                   #:when (equal? (hash-ref x 'url #f) (extension-definition-url ext:type-profile-constraints)))
         (hash-ref x 'valueCode #f))))

;; ---------------------------------------------------------------------------------------------
;; what the publisher corrects in definitions it loads (PackageHackerR5.fixLoadedResource)

;; loaded-element : Element -> Element
(define (loaded-element e)
  (with-additional-bindings
   (with-trimmed-maps (with-corrected-texts (with-closed-type-slicing (with-simple-quantity (with-resource-id-type e)))))))

;; with-additional-bindings : Element -> Element   each additional binding as its parts alone: the
;; publisher holds an R4 definition as R5, where an additional binding is `binding.additional`,
;; which has no value of its own, and writes it back as the extension of its parts (a value SUSHI
;; leaves on it, from the base's binding name, does not survive)
(define (with-additional-bindings e)
  (define b (hash-ref e 'binding #f))
  (define url (extension-definition-url ext:additional-binding))
  (cond
    [(and (hash? b) (pair? (listed b 'extension)))
     (hash-set e 'binding
               (hash-set b 'extension
                         (for/list ([x (in-list (listed b 'extension))])
                           (if (equal? (hash-ref x 'url #f) url)
                               (for/hasheq ([(k v) (in-hash x)]
                                            ;; (its value[x]: `value` and a type's name)
                                            #:unless (regexp-match? #rx"^value[A-Z]" (symbol->string k)))
                                 (values k v))
                               x))))]
    [else e]))

;; with-trimmed-maps : Element -> Element   each mapping's map trimmed (ProfileUtilities: "hack
;; around a problem in R4 definitions"; R4's Observation.focus maps `participation[typeCode=RTGT] `)
(define (with-trimmed-maps e)
  (define ms (listed e 'mapping))
  (if (null? ms) e
      (hash-set e 'mapping (for/list ([m (in-list ms)])
                             (if (string? (hash-ref m 'map #f)) (hash-set m 'map (string-trim (hash-ref m 'map))) m)))))

;; corrected-texts : (listof (list Symbol string string))   texts of published core definitions the
;; publisher corrects as it loads them (PackageHackerR5.fixRegisteredResource), as it writes them:
;; R4's DeviceUseStatement.bodySite links its extension to `null.html`
(define corrected-texts
  '((requirements "[http://hl7.org/fhir/StructureDefinition/bodySite](null.html)"
                  "[http://hl7.org/fhir/StructureDefinition/bodySite](http://hl7.org/fhir/extension-bodysite.html)")))
(define (with-corrected-texts e)
  (for/fold ([h e]) ([c (in-list corrected-texts)])
    (define v (hash-ref h (car c) #f))
    (if (and (string? v) (string-contains? v (cadr c)))
        (hash-set h (car c) (string-replace v (cadr c) (caddr c)))
        h)))

;; with-closed-type-slicing : Element -> Element   a choice sliced by type alone is closed and
;; unordered whatever the differential says (ProfilePathProcessor: "type slicing is always
;; closed; the differential might call it open, but that just means it's not constraining the
;; slices it doesn't mention"). Here, not in fhir/sd/snapshot: the validator reads `closed` as a
;; refusal of every entry no slice holds.
(define (with-closed-type-slicing e)
  (define sl (hash-ref e 'slicing #f))
  (define ds (and (hash? sl) (listed sl 'discriminator)))
  (if (and ds (= 1 (length ds))
           (equal? (hash-ref (car ds) 'type #f) (code:discriminator-type "type"))
           (equal? (hash-ref (car ds) 'path #f) "$this")
           (string-suffix? (hash-ref e 'path "") "[x]"))
      (hash-set e 'slicing (hash-set* sl 'rules (code:resource-slicing-rules "closed") 'ordered #f))
      e))

;; with-resource-id-type : Element -> Element   an element based on Resource.id, typed as R4 types
;; it, says its FHIR type is `id`
(define (with-resource-id-type e)
  (define base (hash-ref e 'base #f))
  (define ts (listed e 'type))
  (cond
    [(and (hash? base) (equal? (hash-ref base 'path #f) (resource-id-path)) (= 1 (length ts))
          (equal? (hash-ref (car ts) 'code #f) (resource-id-code)))
     (define t (car ts))
     (define url (extension-definition-url ext:structuredefinition-fhir-type))
     (define kept (filter (lambda (x) (not (equal? (hash-ref x 'url #f) url))) (listed t 'extension)))
     (hash-set e 'type (list (hash-set t 'extension (append kept (list (hasheq 'url url 'valueUrl (id-type)))))))]
    [else e]))

;; the Resource.id of the core in context: its path, its type's code, and the name of the type it is
;; an instance of (the `id` primitive's own definition names it)
(define (resource-id-element)
  (define r (resolve-sd-raw "Resource"))
  (and r (for/first ([x (in-list (or (shipped-snapshot r) '()))] #:when (regexp-match? #rx"^[^.]+[.]id$" (hash-ref x 'path ""))) x)))
(define (resource-id-path) (let ([x (resource-id-element)]) (and x (hash-ref x 'path #f))))
(define (resource-id-code) (let ([x (resource-id-element)]) (and x (pair? (listed x 'type)) (hash-ref (car (listed x 'type)) 'code #f))))
(define (id-type) (let ([sd (resolve-sd-raw "id")]) (and sd (hash-ref sd 'type #f))))

;; with-simple-quantity : Element -> Element   an element of one type, Quantity, profiled by the core's
;; SimpleQuantity alone, carries SimpleQuantity's sqty-1 and is marked full
(define (with-simple-quantity e)
  (define ts (listed e 'type))
  (define sq (resolve-sd-raw "SimpleQuantity"))
  (cond
    [(and sq (= 1 (length ts))
          (equal? (hash-ref (car ts) 'code #f) (hash-ref sq 'type #f))
          (= 1 (length (listed (car ts) 'profile)))
          (equal? (canonical-url (car (listed (car ts) 'profile))) (hash-ref sq 'url #f))
          (not (profile-mark (car ts) 0)))
     (define root (root-of sq))
     (define core-root (let ([q (resolve-sd-raw (hash-ref sq 'type))]) (or (and q (root-of q)) (hasheq))))
     (define core-keys (map (lambda (c) (hash-ref c 'key #f)) (listed core-root 'constraint)))
     (define added0 (for/list ([c (in-list (if root (listed root 'constraint) '()))]
                              #:unless (member (hash-ref c 'key #f) core-keys)
                              #:unless (for/or ([x (in-list (listed e 'constraint))]) (equal? (hash-ref x 'key #f) (hash-ref c 'key #f))))
                     ;; fixSimpleQuantity writes these and no more (no xpath)
                     (for/hasheq ([k (in-list '(key severity human expression))] #:when (hash-has-key? c k))
                       (values k (hash-ref c k)))))
     (define added (for/list ([c (in-list added0)]) (hash-set c 'source (hash-ref sq 'url))))
     (define t (car ts))
     (define meta (hash-set (hasheq) 'extension (list (hasheq 'url (extension-definition-url ext:type-profile-constraints)
                                                              'valueCode (code:type-profile-constraints "full")))))
     (hash-set (if (null? added) e (hash-set e 'constraint (append (listed e 'constraint) added)))
               'type (list (hash-set t '_profile (list meta))))]
    [else e]))

;; ---------------------------------------------------------------------------------------------
;; small readers

(define (listed h k) (let ([v (hash-ref h k '())]) (if (list? v) v '())))
(define (max-int m) (cond [(equal? m "*") +inf.0] [(string->number (format "~a" m)) => values] [else +inf.0]))
(define (prefixed-keys h prefix)
  (sort (for/list ([k (in-hash-keys h)] #:when (string-prefix? (symbol->string k) prefix)) k) symbol<?))
(define (fixed-key? k) (string-prefix? (symbol->string k) "fixed"))
;; value-of : Element -> (cons key value)|#f   its fixed[x] or pattern[x]
(define (value-of h)
  (for/first ([(k v) (in-hash h)] #:when (or (fixed-key? k) (string-prefix? (symbol->string k) "pattern"))) (cons k v)))
;; compare-values : json json -> integer|#f   numbers compared; anything else not comparable here
(define (compare-values a b)
  (cond [(and (real? a) (real? b)) (cond [(< a b) -1] [(> a b) 1] [else 0])]
        [(and (string? a) (string? b) (equal? a b)) 0]
        [else #f]))
(define (in-indexed l) (in-parallel (in-list l) (in-naturals)))

(module+ test
  (require rackunit)
  (check-equal? (max-int "*") +inf.0)
  (check-equal? (max-int "1") 1)
  (check-equal? (compare-values 1 2) -1)
  (check-false (compare-values "a" 1))
  (check-true (same-binding? (hasheq 'strength "required" 'valueSet "http://x/vs")
                             (hasheq 'strength "required" 'valueSet "http://x/vs|1.0")))
  (check-false (same-binding? (hasheq 'strength "required" 'valueSet "http://x/vs|2.0")
                              (hasheq 'strength "required" 'valueSet "http://x/vs|1.0")))
  (check-equal? (mapping-delta (hasheq 'identity "rim" 'map "n/a,Act,foo") (hasheq 'mapping (list (hasheq 'identity "rim" 'map "n/a,Act"))))
                "foo"))

(module+ test
  (define (core u) (and (regexp-match? #rx"^[a-z-]+[.]html" u) (string-append "http://hl7.org/fhir/R4/" u)))
  (check-equal? (absolute-links "a [P](provenance.html#) b [x](http://e.org/x) " core)
                "a [P](http://hl7.org/fhir/R4/provenance.html#) b [x](http://e.org/x)")
  (check-equal? (hash-ref (car (linked-from-base (list (hasheq 'id "X.a" 'definition "[P](p.html)" 'comment "[Q](q.html)"))
                                                 (hasheq 'differential (hasheq 'element (list (hasheq 'id "X.a" 'comment "[Q](q.html)"))))
                                                 core))
                          'definition)
                "[P](http://hl7.org/fhir/R4/p.html)"))

(module+ test
  ;; a choice sliced by type is closed whatever the differential said; another slicing is left
  (define open-type (hasheq 'path "Observation.value[x]"
                            'slicing (hasheq 'discriminator (list (hasheq 'type "type" 'path "$this")) 'rules "open" 'ordered #t)))
  (check-equal? (hash-ref (hash-ref (with-closed-type-slicing open-type) 'slicing) 'rules) "closed")
  (check-false (hash-ref (hash-ref (with-closed-type-slicing open-type) 'slicing) 'ordered))
  (define by-url (hasheq 'path "Observation.extension"
                         'slicing (hasheq 'discriminator (list (hasheq 'type "value" 'path "url")) 'rules "open")))
  (check-equal? (with-closed-type-slicing by-url) by-url)
  ;; mappings trimmed
  (check-equal? (hash-ref (car (hash-ref (with-trimmed-maps (hasheq 'mapping (list (hasheq 'identity "rim" 'map "x ")))) 'mapping)) 'map) "x"))

(module+ test
  (require (only-in fhir/spec-package spec-package-path) (only-in fhir/sd/sd-index current-sd-packages))
  ;; an additional binding keeps its parts alone
  (define ab (extension-definition-url ext:additional-binding))
  (define parts (list (hasheq 'url "purpose" 'valueCode "candidate")))
  (check-equal? (hash-ref (with-additional-bindings
                           (hasheq 'binding (hasheq 'extension (list (hasheq 'url ab 'valueString "Name" 'extension parts)))))
                          'binding)
                (hasheq 'extension (list (hasheq 'url ab 'extension parts))))
  ;; each obligation is marked with the definition that stated it, unless it names one already
  (define ob (extension-definition-url ext:obligation))
  (define src (extension-definition-url ext:snapshot-source))
  (define stated (hasheq 'url ob 'extension (list (hasheq 'url "code" 'valueCode "SHALL:handle"))))
  (define marked-already (hasheq 'url ob 'extension (list (hasheq 'url src 'valueCanonical "http://x/Other|1"))))
  (define sd (hasheq 'url "http://x/P" 'version "2" 'derivation "constraint" 'baseDefinition "http://nowhere/Q"
                     'differential (hasheq 'element (list (hasheq 'id "X.a" 'extension (list stated))))))
  (define out (car (with-obligation-sources (list (hasheq 'id "X.a" 'extension (list stated marked-already))) sd)))
  (check-equal? (hash-ref out 'extension)
                (list (hash-set stated 'extension (append (hash-ref stated 'extension)
                                                          (list (hasheq 'url src 'valueCanonical "http://x/P|2"))))
                      marked-already))
  ;; a snapshot names its base's version, when the base is found and has one
  (check-equal? (snapshot-extensions (hasheq 'baseDefinition "http://nowhere/Q")) '())
  (define r4 (spec-package-path "hl7.fhir.r4.core.tgz" #:optional? #t))
  (when r4
    (check-equal? (parameterize ([current-sd-packages (list r4)])
                    (snapshot-extensions (hasheq 'baseDefinition "http://hl7.org/fhir/StructureDefinition/Patient")))
                  (list (hasheq 'url (extension-definition-url ext:snapshot-base-version) 'valueString "4.0.1")))))

(module+ test
  ;; a logical model on Base, which R4 lacks: its root laid over the made Base, and the snapshot
  ;; names Base's version, the definition's FHIR version
  (require (only-in fhir/spec-package spec-package-path) (only-in fhir/sd/sd-index current-sd-packages))
  (define lm (hasheq 'resourceType "StructureDefinition" 'url "http://x/StructureDefinition/LM" 'name "LM" 'type "http://x/StructureDefinition/LM"
                     'kind "logical" 'derivation "specialization" 'fhirVersion "4.0.1"
                     'baseDefinition (core-definition-url "Base")
                     'differential (hasheq 'element (list (hasheq 'id "LM" 'path "LM" 'short "LM")
                                                          (hasheq 'id "LM.a" 'path "LM.a" 'min 1 'max "1" 'type (list (hasheq 'code "string")))))))
  (parameterize ([current-sd-packages (list (spec-package-path "hl7.fhir.r4.core.tgz"))])
    (define root (car (published-snapshot lm)))
    (check-equal? (list (hash-ref root 'min #f) (hash-ref root 'max #f) (hash-ref root 'base #f))
                  (list 0 "*" (hasheq 'path "Base" 'min 0 'max "*")))
    (check-equal? (snapshot-extensions lm) (list (extension-json ext:snapshot-base-version "4.0.1")))))
