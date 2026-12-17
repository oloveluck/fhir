#lang racket/base
;;; profile-views.rkt — which of a profile's snapshot elements the IG Publisher's key-element and
;;; must-support views show, and how it edits them first (its StructureDefinitionRenderer:
;;; getKeyElements, scanForKeyElements, getMustSupportElements, scanForMustSupport, isMustSupport,
;;; getDifferential, getNarrativeElements, findBaseElement, bindingChanged). profile-table.rkt draws
;;; them.
;;;
;;; Data:
;;;   A Profile is a StructureDefinition (jsexpr) with a snapshot; an Element is one of its
;;;   ElementDefinitions; an Elements is a list of them, in the snapshot's order.
;;;   A View is (view elements opaque): the elements to draw, and those whose rows are greyed out
;;;   (the publisher's render_opaque: an ancestor shown only for what it holds).

(require racket/contract racket/list racket/string
         fhir/kernel/extension-definition
         (only-in fhir/canonical core-definition-url canonical-url)
         (only-in fhir/core/r4/extensions ext:elementdefinition-allowedUnits ext:elementdefinition-graphConstraint)
         (only-in fhir/core/r4/codes code:structure-definition-kind code:type-derivation-rule code:binding-strength)
         (only-in fhir/igtools/codes code:additional-binding-purpose))

(provide (struct-out view)
         (contract-out
          [key-elements (-> hash? (-> string? (or/c hash? #f)) view?)]
          [must-support-elements (-> hash? view?)]
          [must-support-element? (-> hash? hash? boolean?)]))

(struct view (elements opaque) #:transparent)

(define (ref h k [d #f]) (if (hash? h) (hash-ref h k d) d))
(define (str h k) (let ([v (ref h k)]) (and (string? v) v)))
(define (lst h k) (let ([v (ref h k)]) (if (list? v) v '())))
(define (path-of e) (or (str e 'path) ""))
(define (snapshot-of sd) (lst (ref sd 'snapshot) 'element))

;; children-of : Elements Element -> Elements   getChildren (the publisher's own): the elements
;; one step below, until the first that is not below at all
(define (children-of all e)
  (define p (string-append (path-of e) "."))
  (let loop ([rest (cdr (or (memq e all) (list e)))] [acc '()])
    (cond
      [(or (null? rest) (not (string-prefix? (path-of (car rest)) p))) (reverse acc)]
      [else (loop (cdr rest)
                  (if (string-contains? (substring (path-of (car rest)) (string-length p)) ".") acc (cons (car rest) acc)))])))

;; must-support-element? : Profile Element -> boolean   isMustSupport: marked so, or an element of a
;; slice whose element on the slicer is (the slicer's rules apply to every slice)
(define (must-support-element? sd e)
  (define by-id (ids-of sd))
  (let ms? ([e e])
    (cond
      [(eq? (ref e 'mustSupport) #t) #t]
      [(not (and (str e 'id) (string-contains? (str e 'id) ":"))) #f]
      [else
       (define parts (string-split (str e 'id) "." #:trim? #f))
       (for/or ([i (in-range (sub1 (length parts)) -1 -1)] #:when (string-contains? (list-ref parts i) ":"))
         (define np (list-set parts i (car (string-split (list-ref parts i) ":" #:trim? #f))))
         (define sed (hash-ref by-id (string-join np ".") #f))
         (and sed (not (eq? sed e)) (ms? sed)))])))

;; ids-of : Profile -> (hash string -> Element)   its snapshot by id, made once a profile
(define id-tables (make-weak-hasheq))
(define (ids-of sd)
  (hash-ref! id-tables sd (λ () (for/hash ([t (in-list (snapshot-of sd))] #:when (str t 'id)) (values (str t 'id) t)))))

;; must-support-ids : Profile -> (hash string -> #t)   getMustSupport (scanForMustSupport): the root,
;; each must-support element and its ancestors
(define (must-support-ids sd)
  (define all (snapshot-of sd))
  (define found (make-hash))
  (unless (null? all)
    (let scan ([e (car all)] [parents '()])
      (when (or (null? parents) (must-support-element? sd e))
        (hash-set! found (str e 'id) #t)
        (for ([p (in-list parents)]) (hash-set! found (str p 'id) #t)))
      (for ([c (in-list (children-of all e))]) (scan c (append parents (list e))))))
  found)

;; must-support-elements : Profile -> View   getMustSupportElements: the must-support elements and
;; their ancestors, with no examples and none marked must-support; an ancestor shown only for what
;; it holds keeps no binding and no constraint, and its row is greyed out
(define (must-support-elements sd)
  (define ms (must-support-ids sd))
  (define opaque (make-hasheq))
  (define elements
    (for/list ([e (in-list (snapshot-of sd))] #:when (hash-ref ms (str e 'id) #f))
      (define c (hash-remove (hash-set e 'mustSupport #f) 'example))
      (cond
        [(must-support-element? sd e) c]
        [else
         (define c* (hash-remove (hash-remove c 'binding) 'constraint))
         (when (string-contains? (path-of e) ".") (hash-set! opaque c* #t))
         c*])))
  (view elements (λ (e) (hash-ref opaque e #f))))

;; key-elements : Profile Definitions -> View   getKeyElements: a constraint's elements that say
;; something about the profile (scanForKeyElements); every element of anything else
(define (key-elements sd resolve)
  (define all (snapshot-of sd))
  (define eligible?
    (and (equal? (str sd 'derivation) (code:type-derivation-rule "constraint"))
         (not (equal? (str sd 'kind) (code:structure-definition-kind "logical")))))
  (define ms (must-support-ids sd))
  (define diff (differential-ids sd))
  (define narrative (narrative-ids all))
  (define keep (make-hasheq))
  (when (and eligible? (pair? all))
    (let scan ([e (car all)])
      (hash-set! keep e #t)
      (for ([c (in-list (children-of all e))])
        (when (key-child? c ms diff narrative (base-element c resolve)) (scan c)))))
  (view (if eligible? (filter (λ (e) (hash-ref keep e #f)) all) all) (λ (e) #f)))

;; the extensions that make an element key (the publisher's SIGNIFICANT_EXTENSIONS, those of them
;; that name a published extension)
(define significant
  (map extension-definition-url (list ext:elementdefinition-allowedUnits ext:elementdefinition-graphConstraint)))

;; key-child? : Element ... -> boolean   what scanForKeyElements asks of a child
(define (key-child? c ms diff narrative base)
  (define base-card (ref c 'base))
  (define urls (remove-duplicates (filter string? (map (λ (x) (str x 'url)) (lst c 'extension)))))
  (or (hash-ref ms (str c 'id) #f)
      (not (eqv? (or (ref c 'min) 0) 0))
      (> (length (lst c 'condition)) 1)
      (eq? (ref c 'isModifier) #t)
      (and (ref c 'slicing) (not (string-suffix? (path-of c) ".extension")) (not (string-suffix? (path-of c) ".modifierExtension")))
      (and (str c 'sliceName) #t)
      (hash-has-key? diff (str c 'id))
      (hash-ref narrative (str c 'id) #f)
      (not (equal? (str c 'max) (str base-card 'max)))
      (not (eqv? (or (ref c 'min) 0) (ref base-card 'min)))
      (prefixed? c "fixed") (prefixed? c "pattern")
      (bound-changed? c base "minValue") (bound-changed? c base "maxValue")
      (and (ref c 'maxLength) (or (not base) (not (equal? (ref c 'maxLength) (ref base 'maxLength)))))
      (and (ref c 'mustHaveValue) #t)
      (pair? (lst c 'valueAlternatives))
      (and (ref c 'binding) base (binding-changed? (ref c 'binding) (ref base 'binding)))
      (for/or ([u (in-list urls)]) (member u significant))))

(define (prefixed? e stem) (for/or ([k (in-hash-keys e)]) (string-prefix? (symbol->string k) stem)))
(define (prefixed-value e stem)
  (for/or ([(k v) (in-hash e)] #:when (string-prefix? (symbol->string k) stem)) v))
(define (bound-changed? c base stem)
  (and (prefixed? c stem)
       (or (not base) (not (prefixed? base stem)) (not (equal? (prefixed-value c stem) (prefixed-value base stem))))))

;; binding-changed? : Binding Binding|#f -> boolean   bindingChanged
(define (binding-changed? b base)
  (define strength (str b 'strength))
  (or (and (str b 'valueSet) strength
           (member strength (list (code:binding-strength "required") (code:binding-strength "extensible")))
           (or (not base) (not (equal? (str base 'strength) strength))
               (not (equal? (str base 'valueSet) (str b 'valueSet)))))
      (not (equal? (additional-key b) (if base (additional-key base) "")))))

;; additional-key : Binding -> string   getAdditional: R5's binding.additional (R4 has none)
(define (additional-key b)
  (apply string-append
         (for/list ([a (in-list (lst b 'additional))]
                    #:when (member (str a 'purpose) significant-purposes))
           (string-append (str a 'purpose) ":" (or (str a 'valueSet) "null") ";"))))
(define significant-purposes
  (list (code:additional-binding-purpose "required") (code:additional-binding-purpose "extensible")
        (code:additional-binding-purpose "maximum") (code:additional-binding-purpose "minimum")
        (code:additional-binding-purpose "current")))

;; base-element : Element Definitions -> Element|#f   findBaseElement: the element of the core type
;; the element's base path names, as the publisher holds it: the core package's loader pins a
;; binding to one of the core specification's own value sets to the core's version (a published
;; profile's `…/ValueSet/device-status-reason|4.0.1` is the core element's binding; a
;; terminology.hl7.org value set the core names stays unpinned, and a profile's pinned copy of it
;; counts as a change)
(define (base-element e resolve)
  (define bp (str (ref e 'base) 'path))
  (and bp (string-contains? bp ".")
       (let* ([sd (resolve (core-definition-url (car (string-split bp "."))))]
              [x (and sd (for/first ([x (in-list (snapshot-of sd))] #:when (equal? (path-of x) bp)) x))])
         (and x (pinned-to-core x (str sd 'version))))))

;; the core specification's own canonicals: those of its type definitions' namespace
(define core-namespace (let ([u (core-definition-url "Base")]) (substring u 0 (- (string-length u) (string-length "StructureDefinition/Base")))))
(define (pinned-to-core e version)
  (define b (ref e 'binding))
  (define u (and b (str b 'valueSet)))
  (if (and u version (not (string-contains? u "|")) (string-prefix? u core-namespace))
      (hash-set e 'binding (hash-set b 'valueSet (string-append u "|" version)))
      e))

;; differential-ids : Profile -> (hash string -> #t)   getDifferential: the differential's ids and
;; their ancestors' (by id)
(define (differential-ids sd)
  (define h (make-hash))
  (for ([e (in-list (lst (ref sd 'differential) 'element))] #:when (str e 'id))
    (hash-set! h (str e 'id) #t)
    (let up ([id (str e 'id)])
      (define i (for/last ([c (in-string id)] [k (in-naturals)] #:when (char=? c #\.)) k))
      (when i
        (define p (substring id 0 i))
        (unless (hash-has-key? h p) (hash-set! h p #t) (up p)))))
  h)

;; narrative-ids : Elements -> (hash string -> #t)   getNarrativeElements: an element of type
;; Narrative that is allowed, and its ancestors (by id)
(define (narrative-ids all)
  (define h (make-hash))
  (for ([e (in-list all)]
        #:when (and (= (length (lst e 'type)) 1) (equal? (str (car (lst e 'type)) 'code) "Narrative")
                    (not (equal? (str e 'max) "0")) (str e 'id)))
    (let up ([id (str e 'id)])
      (hash-set! h id #t)
      (define i (for/last ([c (in-string id)] [k (in-naturals)] #:when (char=? c #\.)) k))
      (when i (up (substring id 0 i)))))
  h)

(module+ test
  (require rackunit)
  (define sd (hasheq 'derivation "constraint" 'kind "resource"
                     'differential (hasheq 'element (list (hasheq 'id "P.name.family" 'path "P.name.family")))
                     'snapshot (hasheq 'element
                                       (list (hasheq 'id "P" 'path "P" 'min 0 'max "*" 'base (hasheq 'min 0 'max "*"))
                                             (hasheq 'id "P.id" 'path "P.id" 'min 0 'max "1" 'base (hasheq 'min 0 'max "1"))
                                             (hasheq 'id "P.name" 'path "P.name" 'min 0 'max "*" 'base (hasheq 'min 0 'max "*"))
                                             (hasheq 'id "P.name.family" 'path "P.name.family" 'min 0 'max "1" 'mustSupport #t
                                                     'binding (hasheq 'strength "example") 'base (hasheq 'min 0 'max "1"))
                                             (hasheq 'id "P.gender" 'path "P.gender" 'min 1 'max "1" 'base (hasheq 'min 0 'max "1"))))))
  (define k (key-elements sd (λ (u) #f)))
  (check-equal? (map (λ (e) (hash-ref e 'id)) (view-elements k)) '("P" "P.name" "P.name.family" "P.gender"))
  (define m (must-support-elements sd))
  (check-equal? (map (λ (e) (hash-ref e 'id)) (view-elements m)) '("P" "P.name" "P.name.family"))
  (check-true ((view-opaque m) (cadr (view-elements m))))
  (check-false (hash-ref (caddr (view-elements m)) 'mustSupport))
  (check-true (hash-has-key? (caddr (view-elements m)) 'binding)))
