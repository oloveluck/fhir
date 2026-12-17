#lang racket/base
;;; profile-expansion.rkt — a profile's elements with every profiled type opened (the IG Publisher's
;;; StructureDefinitionRenderer.expansion over HL7's profile model, org.hl7.fhir.services
;;; profilemodel: PEBuilder and its PEDefinitions), drawn as table.rkt's table with its images
;;; inline.
;;;
;;; The profile model reads a profile as what an instance holds: an element a node, each named
;;; slice and each extension a node of its own, the children of a node the children its type's
;;; definition lists (the profile's own snapshot where it states them, else the definition of the
;;; type). The expansion draws a node's row and opens it only where the children are read from a
;;; definition that is not FHIR's own: the guide's profiles, the extensions it defines.
;;;
;;; Data:
;;;   A Profile is a StructureDefinition as a jsexpr, with its snapshot; an Element an
;;;   ElementDefinition of it.
;;;   A Node is (node kind name path profile element extension): kind one of 'resource 'element
;;;     'extension 'type-slice 'slice 'sub-extension; profile the definition its element is read
;;;     from; extension the extension's definition ('extension) or #f; must-value? the node is a
;;;     primitive's value its parent says must be there.
;;;   A Type is (vector name type url): a node's type as the model names it.
;;;   A Structure is a procedure from a canonical to a Profile with its snapshot, or #f.

(require racket/contract racket/list racket/string racket/match
         (only-in fhir/canonical core-definition-url canonical-url)
         (only-in fhir/core/r4/codes code:resource-slicing-rules code:discriminator-type code:structure-definition-kind
                  code:type-derivation-rule)
         (only-in fhir/core/r4/extensions ext:structuredefinition-standards-status)
         fhir/kernel/extension-definition
         fhir/site/table fhir/site/phrases fhir/site/definitions fhir/site/xhtml
         (submod fhir/site/profile-table shared))

(provide (contract-out
          [profile-expansion (->* (hash? (-> string? (or/c def? #f)) string? (-> (or/c string? #f) (or/c hash? #f)))
                                  (#:code-display (-> string? (or/c string? #f) string? (or/c string? #f))
                                   #:fetched-value-set (-> string? (or/c (cons/c hash? string?) #f)))
                                  string?)]))

(define (ref h k [d #f]) (if (hash? h) (hash-ref h k d) d))
(define (str h k) (let ([v (ref h k)]) (and (string? v) v)))
(define (lst h k) (let ([v (ref h k)]) (if (list? v) v '())))
(define (elements sd) (lst (ref sd 'snapshot) 'element))

(struct node (kind name path profile element extension [must-value? #:auto #:mutable]) #:auto-value #f)

;; An expansion's failure: the publisher draws its message instead of the table
(struct exn:expansion exn:fail ())
(define (fail! fmt . args) (raise (exn:expansion (apply format fmt args) (current-continuation-marks))))

;; ---- the definitions read -------------------------------------------------------------------------
(define current-structure (make-parameter (lambda (u) #f)))
;; structure : string|#f -> Profile|#f   fetchResource(StructureDefinition, url)
(define (structure u) (and u ((current-structure) u)))

;; element-name : Element -> string   ElementDefinition.getName: the path's last step
(define (element-name e) (tail (path-of e)))
;; element-by-path : Profile string -> Element|#f   getElementByPath: the first element of this path,
;; or of this path and "[x]"
(define (element-by-path sd p)
  (for/first ([e (in-list (elements sd))] #:when (member (path-of e) (list p (string-append p "[x]")))) e))
(define (prohibited? e) (equal? (str e 'max) "0"))
(define (required? e) (let ([m (ref e 'min)]) (and (exact-integer? m) (> m 0))))
(define (has-fixed? e)
  (for/or ([k (in-hash-keys e)]) (let ([s (symbol->string k)]) (or (string-prefix? s "fixed") (string-prefix? s "pattern")))))

;; child-list : Profile Element -> Elements   ProfileUtilities.getChildList: the elements a path's
;; step below, after the element (its id) and before the next of the same path; an element that
;; is defined as another (a content reference) has that one's children
(define (child-list sd e)
  (define target
    (let ([cr (str e 'contentReference)])
      (or (and cr (for/last ([t (in-list (elements sd))] #:when (equal? (str t 'id) (substring cr 1))) t)) e)))
  (define p (path-of target))
  (define id (str target 'id))
  (let loop ([es (elements sd)] [capturing? (or (not id) (not (string-contains? p ".")))] [acc '()])
    (cond
      [(null? es) (reverse acc)]
      [else
       (define x (car es))
       (define now? (or capturing? (and id (equal? (str x 'id) id))))
       (cond
         [(and now? (str x 'id) id (not (equal? (str x 'id) id)) (equal? (path-of x) p)) (reverse acc)]
         [now?
          (define q (path-of x))
          (loop (cdr es) #t
                (if (and (string-prefix? q (string-append p ".")) (not (string-contains? (substring q (add1 (string-length p))) ".")))
                    (cons x acc) acc))]
         [else (loop (cdr es) #f acc)])])))

;; slice-list : Profile Element -> Elements   getSliceList: the slices that follow a slicer
(define (slice-list sd e)
  (define p (path-of e))
  (let loop ([es (cdr (or (memq e (elements sd)) (list #f)))] [acc '()])
    (cond
      [(null? es) (reverse acc)]
      [(equal? (path-of (car es)) p) (loop (cdr es) (cons (car es) acc))]
      [(string-prefix? (path-of (car es)) (string-append p ".")) (loop (cdr es) acc)]
      [else (reverse acc)])))

(define (constraint-on-extension? sd)
  (and (equal? (str sd 'derivation) (code:type-derivation-rule "constraint")) (equal? (str sd 'type) "Extension")))
;; complex-extension? : Profile -> boolean   isComplexExtension: an extension with no value
(define (complex-extension? sd)
  (and (constraint-on-extension? sd)
       (let ([v (element-by-path sd "Extension.value")]) (or (not v) (prohibited? v)))))
(define (closed? e) (equal? (str (ref e 'slicing) 'rules) (code:resource-slicing-rules "closed")))

;; ---- types --------------------------------------------------------------------------------------
(define fhirpath-types "http://hl7.org/fhirpath/")
(define (core-type code) (vector code code (core-definition-url code)))
;; profiled-type : TypeRef string -> Type   makeType(t, u): the profile's name, else its url's tail
(define (profiled-type t u)
  (define sd (structure u))
  (vector (if sd (str sd 'name) (tail-of u)) (type-code t) u))
(define (tail-of u) (let ([i (for/last ([c (in-string u)] [i (in-naturals)] #:when (char=? c #\/)) i)]) (if i (substring u (add1 i)) u)))

;; element-types : Element -> (listof Type)   PEDefinitionElement.listTypes
(define (element-types e)
  (append*
   (for/list ([t (in-list (types-of e))])
     (cond [(pair? (lst t 'profile)) (for/list ([u (in-list (lst t 'profile))]) (profiled-type t u))]
           [(string-prefix? (or (str t 'code) "") fhirpath-types) '()]
           [else (list (core-type (type-code t)))]))))
;; value-types : Element -> (listof Type)   an extension's value's types
(define (value-types v)
  (append* (for/list ([t (in-list (types-of v))])
             (if (pair? (lst t 'profile))
                 (for/list ([u (in-list (lst t 'profile))]) (profiled-type t u))
                 (list (core-type (type-code t)))))))

;; extension-parts : Profile -> (values Element Element)   the extension's Extension.extension and
;; Extension.value[x]
(define (extension-parts ext)
  (values (element-by-path ext "Extension.extension") (element-by-path ext "Extension.value[x]")))
(define (sub-parts n)
  (define cs (child-list (node-profile n) (node-element n)))
  (define (named k) (for/first ([c (in-list cs)] #:when (equal? (element-name c) k)) c))
  (values (named "extension") (named "value[x]")))

;; node-types : Node -> (listof Type)   listTypes
(define (node-types n)
  (define e (node-element n))
  (match (node-kind n)
    ['resource (let ([sd (node-profile n)]) (list (vector (str sd 'name) (str sd 'type) (str sd 'url))))]
    ['extension
     (define ext (node-extension n))
     (define-values (eed ved) (extension-parts ext))
     (cond [(or (required? ved) (prohibited? eed)) (value-types ved)]
           [(complex-extension? ext) (list (vector (str ext 'name) (str ext 'name) (str ext 'url)))]
           [else (list (core-type "Extension"))])]
    ['sub-extension
     (define-values (eed ved) (sub-parts n))
     (if (or (required? ved) (prohibited? eed)) (value-types ved) (list (core-type "Extension")))]
    [_ (element-types e)]))

;; ---- children -----------------------------------------------------------------------------------
(define (base-path e) (str (ref e 'base) 'path))
;; kept? : Element boolean -> boolean   passElementPropsCheck under the NONE policy
(define (kept? e in-ext?)
  (if in-ext? (not (equal? (base-path e) "Element.id")) (not (member (base-path e) '("Element.id" "Element.extension")))))

(define (type-slicing? e)
  (define s (ref e 'slicing))
  (define ds (lst s 'discriminator))
  (and (closed? e) (= (length ds) 1) (equal? (str (car ds) 'type) (code:discriminator-type "type")) (equal? (str (car ds) 'path) "$this")))

;; extension-definition : Element -> Profile|#f   getExtensionDefinition: a slice typed by one
;; extension
(define (extension-definition e)
  (define t (first-type e))
  (and t (equal? (type-code t) "Extension") (= (length (lst t 'profile)) 1) (structure (car (lst t 'profile)))))

(define (uniquefy! names n)
  (define name
    (if (hash-ref names n #f)
        (let loop ([i 0]) (if (hash-ref names (format "~a~a" n i) #f) (loop (add1 i)) (format "~a~a" n i)))
        n))
  (hash-set! names name #t)
  name)

(define (primitive-code? cx code) (and code (primitive? cx code)))

;; list-children : ctx Node Profile Element string|#f (listof string) -> (listof Node)   listChildren
(define (list-children cx parent sd0 e url [omit '()])
  (define in-ext? (constraint-on-extension? sd0))
  (define found (child-list sd0 e))
  (unless (or (= (length (types-of e)) 1) (not (string-contains? (path-of e) ".")) (null? found))
    (fail! "not done yet"))
  (define-values (sd items)
    (if (null? found)
        (let ([p (structure url)])
          (unless p (fail! "Unable to resolve profile ~a" (or url "null")))
          (values p (child-list p (car (elements p)))))
        (values sd0 found)))
  (define names (make-hash))
  (define pp (node-path parent))
  (define (at name) (string-append pp "." name))
  (let loop ([items items] [acc '()])
    (cond
      [(null? items) (reverse acc)]
      [else
       (define d (car items))
       (cond
         [(or (prohibited? d) (not (kept? d in-ext?)) (member (element-name d) omit)) (loop (cdr items) acc)]
         [else
          (define name (uniquefy! names (element-name d)))
          (define pe (node 'element name (at name) sd d #f))
          (when (and (primitive-code? cx (let ([t (first-type e)]) (and t (type-code t)))) (equal? name "value"))
            (set-node-must-value?! pe (eq? (ref e 'mustHaveValue) #t)))
          (cond
            [(ref d 'slicing)
             (define slicer (if (closed? d) '() (list pe)))
             (let slices ([rest (cdr items)] [acc (append (reverse slicer) acc)])
               (cond
                 [(and (pair? rest) (equal? (path-of (car rest)) (path-of d)))
                  (define s (car rest))
                  (define ext (extension-definition s))
                  (define made
                    (cond
                      [ext (let ([n (uniquefy! names (str s 'sliceName))]) (node 'extension n (at n) sd s ext))]
                      [(type-slicing? d) (let ([n (uniquefy! names (str s 'sliceName))]) (node 'type-slice n (at n) sd s #f))]
                      [(and (complex-extension? sd) (string-suffix? (path-of d) ".extension"))
                       (node 'sub-extension (str s 'sliceName) (at (str s 'sliceName)) sd s #f)]
                      [else (let ([n (uniquefy! names (str s 'sliceName))]) (node 'slice n (at n) sd s #f))]))
                  (slices (cdr rest) (cons made acc))]
                 [else (loop rest acc)]))]
            [else (loop (cdr items) (cons pe acc))])])])))

;; list-slices : Profile Element Node -> (listof Node)   listSlices
(define (list-slices sd e parent)
  (for/list ([s (in-list (slice-list sd e))])
    (if (constraint-on-extension? sd)
        (node 'sub-extension (str s 'sliceName) (string-append (node-path parent) "." (str s 'sliceName)) sd s #f)
        (node 'element (element-name s) (string-append (node-path parent) "." (element-name s)) sd s #f))))

;; node-children : ctx Node string -> (listof Node)   children(typeUrl)
(define (node-children cx n url)
  (define e (node-element n))
  (define extension-url (core-definition-url "Extension"))
  (match (node-kind n)
    ['resource (list-children cx n (node-profile n) e #f)]
    ['extension
     (define ext (node-extension n))
     (define-values (eed ved) (extension-parts ext))
     (cond [(or (required? ved) (prohibited? eed)) (list-children cx n ext ved url)]
           [else
            (define slices (list-slices ext eed n))
            (append (if (closed? eed) '() (list-children cx n ext eed extension-url '("value[x]" "url"))) slices)])]
    ['sub-extension
     (define-values (eed ved) (sub-parts n))
     (cond [(or (required? ved) (prohibited? eed)) (list-children cx n (node-profile n) ved url)]
           [else
            (append (if (closed? eed) '() (list-children cx n (node-profile n) eed extension-url '("value[x]" "url")))
                    (list-slices (node-profile n) eed n))])]
    [_ (list-children cx n (node-profile n) e url)]))

;; profiled? : Node -> boolean   isProfiled: read from a definition that is not FHIR's own
(define core-structures (let ([u (core-definition-url "")]) (substring u 0 (sub1 (string-length u)))))
(define (profiled? n) (not (string-prefix? (or (str (node-profile n) 'url) "") core-structures)))

;; mode : ctx Node -> symbol   mode(): a resource, an extension, a datatype or an element
(define (mode cx n)
  (cond
    [(memq (node-kind n) '(extension sub-extension)) 'extension]
    [(and (base-path (node-element n)) (resource-name? cx (base-path (node-element n)))) 'resource]
    [else
     (or (for/or ([t (in-list (types-of (node-element n)))])
           (cond [(equal? (type-code t) "Extension") 'extension]
                 [(not (member (type-code t) '("Element" "BackboneElement"))) 'datatype]
                 [else #f]))
         'element)]))

;; ---- the rows -----------------------------------------------------------------------------------
;; gen-element! : ctx Model (Row -> void) Node -> void   genElement
(define (gen-element! cx m add! n)
  (define e (node-element n))
  (define r (make-row))
  (add! r)
  (set-row-anchor! r (prefix-anchor m (node-path n)))
  (define fixed? (has-fixed? e))
  (set-row-color! r (if fixed? "#eeeeee" "#ffffff"))
  (set-row-line-color! r 0)
  (define-values (file hint)
    (cond [fixed? (values "icon_fixed.gif" "Fixed Value")]
          [else (match (mode cx n)
                  ['resource (values "icon_resource.png" (phrase "GENERAL_RESOURCE"))]
                  ['element (values "icon_element.gif" (phrase "TEXT_ICON_ELEMENT"))]
                  ['datatype (values "icon_datatype.gif" (phrase "TEXT_ICON_DATATYPE"))]
                  [_ (values "icon_extension_simple.png" (phrase "TEXT_ICON_EXTENSION_SIMPLE"))])]))
  (set-row-icon! r file) (set-row-hint! r hint)
  ;; name
  (row-add-cell! r (make-cell (make-piece #:text (node-name n))))
  ;; flags
  (define gc (make-cell))
  (row-add-cell! r gc)
  (when (eq? (ref e 'isModifier) #t) (styled-text! gc (phrase "STRUC_DEF_MOD") "?!" #f #f #f #f))
  (when (or (eq? (ref e 'mustSupport) #t) (has-obligations? e))
    (styled-text! gc (phrase "STRUC_DEF_ELE_MUST_SUPP") "S" "white" "red" #f #f))
  (when (eq? (ref e 'isSummary) #t) (styled-text! gc (phrase "STRUC_DEF_ELE_INCLUDED") "\u03A3" #f #f #f #f))
  (define keys (constraint-keys e))
  (when (pair? keys)
    (define p (cell-add-text! gc "C"))
    (set-piece-hint! p (string-append (phrase "STRUC_DEF_AFFECT_CONSTRAINTS") (string-join keys ", ") ")"))
    (piece-style-as-constraint! p)
    (set-piece-ref! p (string-append (ctx-core cx) "conformance-rules.html#constraints")))
  (define ss (for/or ([x (in-list (lst e 'extension))]
                      #:when (equal? (str x 'url) (extension-definition-url ext:structuredefinition-standards-status)))
               (str x 'valueCode)))
  (when ss
    (define-values (display abbrev color) (standards-status ss))
    (styled-text! gc (string-append "Standards Status = " display) abbrev "black" color
                  (string-append (ctx-core cx) "versions.html#std-process") #t))
  ;; cardinality
  (define mx (str e 'max))
  (row-add-cell! r (make-cell (make-piece #:text (format "~a..~a" (if (node-must-value? n) 1 (or (ref e 'min) 0))
                                                         (if (or (not mx) (equal? mx "*")) "*" mx)))))
  ;; type
  (define types (node-types n))
  (define tc (make-cell))
  (row-add-cell! r tc)
  (match types
    [(list t) (cell-add! tc (type-piece cx t))]
    ['()
     ;; no type at all is Java's null working code
     (define code (let ([t (first-type e)]) (and t (type-code t))))
     (cell-add! tc (make-piece #:ref (and code (web-path cx (core-definition-url code))) #:text (format "(~a value)" (or code "null"))
                               #:hint (phrase "SDR_PRIM_VALUE" (or code "null"))))]
    [_ (cell-add-text! tc "(multiple)")])
  ;; description
  (description-cell! cx r e #f #f #f #f)
  ;; children
  (define (sub! x) (row-add-sub! r x))
  (match types
    [(list t) (for ([c (in-list (node-children cx n (vector-ref t 2)))] #:when (profiled? c)) (gen-element! cx m sub! c))]
    [_
     (for ([t (in-list types)])
       (define tr (make-row))
       (sub! tr)
       (set-row-anchor! tr (prefix-anchor m (string-append (node-path n) "-t-" (vector-ref t 0))))
       (set-row-color! tr (if fixed? "#eeeeee" "#ffffff"))
       (set-row-line-color! tr 0)
       (set-row-icon! tr "icon_slice.png") (set-row-hint! tr (phrase "TEXT_ICON_SLICE"))
       (row-add-cell! tr (make-cell (make-piece #:text (vector-ref t 0))))
       (row-add-cell! tr (make-cell))
       (row-add-cell! tr (make-cell))
       (row-add-cell! tr (make-cell (type-piece cx t)))
       (row-add-cell! tr (make-cell))
       (for ([c (in-list (node-children cx n (vector-ref t 2)))] #:when (profiled? c)) (gen-element! cx m sub! c)))]))

;; type-piece : ctx Type -> Piece   a type named, linked to its definition's page when there is one
(define (type-piece cx t)
  (make-piece #:ref (and (structure (vector-ref t 2)) (web-path cx (vector-ref t 2))) #:text (vector-ref t 0) #:hint (vector-ref t 1)))

(define (piece-style-as-constraint! p)
  (unless (member "xhtConstraintStyle" (piece-classes p))
    (set-piece-classes! p (append (piece-classes p) (list "xhtConstraintStyle")))))

;; ---- the table ----------------------------------------------------------------------------------
;; profile-expansion : Profile Definitions string Structure -> string   expansion: the table, or the
;; message of what stopped it
(define (profile-expansion sd defs core structure-of
                           #:code-display [code-display (λ (system version code) #f)]
                           #:fetched-value-set [fetched-value-set (λ (url) #f)])
  (define cx (struct-copy ctx (table-context sd defs core #:code-display code-display #:fetched-value-set fetched-value-set)
                          [prefix "x"]))
  (define m (normal-table (string-append (str sd 'id) "x") core #:prefix "x"))
  (set-model-inline! m)
  (with-handlers ([exn:expansion? (lambda (x) (escape-text (string-append "Error: " (exn-message x))))])
    (parameterize ([current-structure structure-of])
      (define rows '())
      (gen-element! cx m (lambda (r) (set! rows (append rows (list r))))
                    (node 'resource (str sd 'name) (str sd 'name) sd (car (elements sd)) #f))
      (set-model-rows! m rows)
      (compose-xhtml (generate m)))))

(define (escape-text s) (string-replace (string-replace (string-replace s "&" "&amp;") "<" "&lt;") ">" "&gt;"))

(module+ test
  (require rackunit)
  (define (sd-of url name type els)
    (hasheq 'resourceType "StructureDefinition" 'id name 'url url 'name name 'type type
            'derivation (code:type-derivation-rule "constraint") 'snapshot (hasheq 'element els)))
  (define (el* id path [types '()] #:base [base path] #:min [mn 0] #:max [mx "1"])
    (hasheq 'id id 'path path 'min mn 'max mx 'base (hasheq 'path base 'min mn 'max mx)
            'type (for/list ([t types]) (hasheq 'code t))))
  (define code-sd (sd-of (core-definition-url "code") "code" "code" (list (el* "code" "code"))))
  (define x (sd-of "http://example.org/StructureDefinition/X" "X" "Coding"
                   (list (el* "Coding" "Coding" #:max "*") (el* "Coding.id" "Coding.id" '("string") #:base "Element.id")
                         (el* "Coding.code" "Coding.code" '("code")))))
  (define (structure u) (and (equal? u (core-definition-url "code")) code-sd))
  (define (defs u) #f)
  ;; the profile's own elements, Element.id left out; an element of a type FHIR defines is not opened
  (define html (profile-expansion x defs "http://hl7.org/fhir/R4/" structure))
  (check-regexp-match #rx"id=\"Xx\"" html)
  (check-regexp-match #rx"<a name=\"x-X[.]code\">" html)
  (check-false (regexp-match? #rx"x-X[.]id" html))
  ;; the tree's images inline
  (check-regexp-match #rx"background-image: url[(]data:image/png;base64," html)
  ;; a type nothing defines stops the table, and its message is what is drawn
  (check-equal? (profile-expansion x defs "http://hl7.org/fhir/R4/" (lambda (u) #f))
                "Error: Unable to resolve profile http://hl7.org/fhir/StructureDefinition/code")
  ;; a logical model of one element: its root has no children and no type to read them from
  (check-equal? (profile-expansion (sd-of "http://example.org/StructureDefinition/D" "D" "http://example.org/StructureDefinition/D"
                                          (list (el* "D" "D")))
                                   defs "http://hl7.org/fhir/R4/" structure)
                "Error: Unable to resolve profile null"))
