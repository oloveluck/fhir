#lang racket/base
;;; profile-table.rkt — a profile's tree of elements as the IG Publisher draws it: HL7's
;;; StructureDefinitionRenderer (org.hl7.fhir.r5 7.0.10, renderers/StructureDefinitionRenderer:
;;; generateTable, genElement, genElementNameCell, genElementCells, genCardinality, genTypes,
;;; generateDescription) in its SUMMARY mode, the table table.rkt writes.
;;;
;;; The rules are the renderer's, read from its source; a row an element, in the order of the
;;; snapshot (or of the differential with the elements it implies), slicers and the slices under
;;; them, a choice of types with a row for each type.
;;;
;;; Data:
;;;   An Element is an ElementDefinition as a jsexpr; Elements are a list of them in order.
;;;   A Profile is a StructureDefinition as a jsexpr (as the guide publishes it: canonicals pinned
;;;   where the guide asks).
;;;   A Context (ctx) is what the renderer asks besides the profile: the definitions in reach
;;;   (definitions.rkt: a canonical to its Def, with its web path), the core specification's web
;;;   address (`core`, ending in "/"), the page of the profile's definitions (`defs-file`), and the
;;;   anchors made so far (makeAnchorUnique).

(require racket/contract racket/list racket/string racket/match (only-in json json-null)
         fhir/kernel/extension-definition
         (only-in fhir/canonical core-definition-url core-definition-type canonical-url)
         (only-in fhir/igtools/extensions ext:implied-type-slice ext:additional-binding ext:logical-target ext:snapshot-source
                  ext:type-profile-constraints)
         (only-in fhir/igtools/codes code:additional-binding-purpose code:type-profile-constraints)
         (only-in fhir/core/r4/extensions ext:structuredefinition-standards-status ext:obligation
                  ext:elementdefinition-maxValueSet ext:elementdefinition-minValueSet
                  ext:structuredefinition-fhir-type ext:structuredefinition-type-characteristics)
         (only-in fhir/core/r4/codes code:structure-definition-kind code:type-derivation-rule
                  code:resource-slicing-rules code:discriminator-type code:standards-status
                  code:binding-strength codes:binding-strength code:type-characteristics-code)
         (only-in fhir/kernel/code-set code-set-systems)
         fhir/site/table fhir/site/phrases fhir/site/definitions fhir/site/xhtml
         (only-in fhir/site/profile-mappings mapping-column mapping-key mapping-comment mapping-nodes)
         (only-in fhir/site/commonmark commonmark-safe-document commonmark->html)
         (only-in fhir/site/commonmark/node node-kind node-literal prop children))

(provide markdown-pieces
         (contract-out
          [profile-table (->* (hash? (-> string? (or/c def? #f)) string?)
                              (#:diff? boolean? #:prefix (or/c string? #f) #:id-suffix string? #:attribute? boolean?
                               #:mode (or/c 'summary 'bindings 'obligations 'mappings)
                               #:actors (listof string?) #:inner-prefix (or/c string? #f)
                               #:mappings list? #:mapping-spaces hash?
                               #:opaque (-> hash? any/c) #:all-invariants? boolean?
                               #:code-display (-> string? (or/c string? #f) string? (or/c string? #f))
                               #:fetched-value-set (-> string? (or/c (cons/c hash? string?) #f)))
                              any/c)]
          [grid-table (->* (hash? (-> string? (or/c def? #f)) string?)
                           (#:code-display (-> string? (or/c string? #f) string? (or/c string? #f))
                            #:fetched-value-set (-> string? (or/c (cons/c hash? string?) #f)))
                           any/c)]
          [supplemented-differential (-> hash? (listof hash?))]
          [purpose-node (-> string? (or/c string? #f) el?)]))

(struct ctx (sd defs core defs-file prefix anchors constraint-mode? diff? code-display fetched-value-set pointer
             all-invariants? opaque mode columns ob-lists? actors inner-prefix))
;; mode : 'summary | 'bindings | 'obligations   the renderer's StructureDefinitionRendererMode: the
;; summary's flags, cardinality, type and description cells, or a column for each binding purpose,
;; or for each actor an obligation names
;; columns : (listof string)   the bindings and obligations views' column ids (a purpose; an
;; actor's canonical or "$all")
;; ob-lists? : boolean   no element has two obligations for one actor: one obligation is no list
;; actors : (listof string)   the rendering context's actor list (the publisher's actor white list):
;; when it is not empty an obligation is drawn only when it names one of these actors
;; inner-prefix : string|#f   a prefix the renderer's own context puts on an anchor, inside the
;; table's (the publisher's per-actor obligation tables are drawn by a renderer bound to the same
;; prefixed context as the table, so their anchors carry the prefix twice)
;; pointer : Element -> Element|#f   SNAPSHOT_DERIVATION_POINTER: in the differential view, the
;; snapshot element a row's differential element became (what it inherits); #f in the snapshot view

;; ---- reading the definitions ---------------------------------------------------------------------
(define (ref h k [d #f]) (if (hash? h) (hash-ref h k d) d))
(define (str h k) (let ([v (ref h k)]) (and (string? v) v)))
(define (lst h k) (let ([v (ref h k)]) (if (list? v) v '())))
(define (has? h k) (let ([v (ref h k)]) (and v (not (null? v)) (not (equal? v ""))))) 
(define (has-key? h k) (and (hash? h) (hash-has-key? h k)))

;; the element's path, its last step
(define (path-of e) (or (str e 'path) ""))
(define (tail p) (let ([i (last-dot p)]) (if i (substring p (add1 i)) p)))
(define (last-dot p) (for/last ([c (in-string p)] [i (in-naturals)] #:when (char=? c #\.)) i))

;; resolve : ctx string -> Profile|#f   a StructureDefinition (or other definition) by canonical
(define (resolve cx url) (let ([d (and url ((ctx-defs cx) url))]) (and d (def-resource d))))
(define (web-path cx url) (let ([d (and url ((ctx-defs cx) url))]) (and d (def-path d))))

;; the elements of the type a code names
(define fhir-type-url (extension-definition-url ext:structuredefinition-fhir-type))
;; type-code : TypeRef -> string   getWorkingCode: the code, or the FHIR type an extension names for it
(define (type-code t)
  (or (for/or ([x (in-list (lst t 'extension))] #:when (equal? (str x 'url) fhir-type-url))
        (let ([v (ext-value x)]) (and (string? v) v)))
      (str t 'code) ""))
(define (types-of e) (lst e 'type))
(define (first-type e) (let ([ts (types-of e)]) (and (pair? ts) (car ts))))

;; the kind of type a code names, read from its definition
(define (kind-of cx code) (let ([sd (resolve cx (core-definition-url code))]) (and sd (str sd 'kind))))
(define (primitive? cx code) (equal? (kind-of cx code) (code:structure-definition-kind "primitive-type")))
(define (datatype? cx code)
  (and (member (kind-of cx code) (list (code:structure-definition-kind "complex-type")
                                       (code:structure-definition-kind "primitive-type")))
       #t))
(define (resource-name? cx code)
  (let ([sd (resolve cx (core-definition-url code))])
    (and sd (equal? (str sd 'kind) (code:structure-definition-kind "resource"))
         (equal? (str sd 'derivation) (code:type-derivation-rule "specialization")) #t)))

;; children-of : Elements Element -> Elements   getChildren: the direct children, not the type
;; slices the snapshot generator made to round out a slicing
(define (children-of all e)
  (define p (path-of e))
  (define n (string-length p))
  (let loop ([rest (cdr (memq e all))] [acc '()])
    (cond
      [(or (null? rest) (<= (string-length (path-of (car rest))) n)) (reverse acc)]
      [else
       (define q (path-of (car rest)))
       (loop (cdr rest)
             (if (and (string-prefix? q (string-append p "."))
                      (not (string-contains? (substring q (add1 n)) "."))
                      (not (has-extension? (car rest) (extension-definition-url ext:implied-type-slice))))
                 (cons (car rest) acc)
                 acc))])))

(define (has-extension? e url) (for/or ([x (in-list (lst e 'extension))]) (equal? (str x 'url) url)))
(define (extension-string e url)
  (for/or ([x (in-list (lst e 'extension))] #:when (equal? (str x 'url) url))
    (for/or ([(k v) (in-hash x)] #:when (and (string-prefix? (symbol->string k) "value") (string? v))) v)))

;; slices-exist? : Elements Element -> boolean   slicesExist
(define (slices-exist? all e)
  (define p (path-of e))
  (let loop ([rest (memq e all)])
    (cond [(null? rest) #f]
          [(< (string-length (path-of (car rest))) (string-length p)) #f]
          [(and (equal? (path-of (car rest)) p) (has? (car rest) 'sliceName)) #t]
          [else (loop (cdr rest))])))

;; ---- the differential, supplemented ---------------------------------------------------------------
;; supplemented-differential : Profile -> Elements   supplementMissingDiffElements: the differential
;; with a root when it has none, and the ancestors it skips (`Patient.name` before
;; `Patient.name.family`), each made of a path and an id alone (insertMissingSparseElements)
(define (supplemented-differential sd)
  (define tn (type-name sd))
  (define diff (lst (ref sd 'differential) 'element))
  (define rooted
    (if (or (null? diff) (string-contains? (path-of (car diff)) "."))
        (cons (hasheq 'path tn 'id tn) diff)
        diff))
  (let loop ([i 1] [v (list->vector rooted)])
    (cond
      [(>= i (vector-length v)) (vector->list v)]
      [else
       (define cur (string-split (path-of (vector-ref v i)) "."))
       (define last (string-split (path-of (vector-ref v (sub1 i))) "."))
       (define first-diff
         (let count ([k 0]) (if (and (< k (length cur)) (< k (length last)) (equal? (list-ref cur k) (list-ref last k))) (count (add1 k)) k)))
       (define sibling? (and (= (length cur) (length last)) (= first-diff (sub1 (length cur)))))
       (define child? (and (= (length cur) (add1 (length last))) (= first-diff (length last))))
       (cond
         [(or sibling? child?) (loop (add1 i) v)]
         [else
          (define path (path-of (vector-ref v i)))
          (define parent
            (let up ([j i]) (if (and (> j 0) (not (string-prefix? path (string-append (path-of (vector-ref v j)) ".")))) (up (sub1 j)) (vector-ref v j))))
          (define parent-depth (add1 (count-dots (path-of parent))))
          (define child-depth (add1 (count-dots path)))
          (cond
            [(> child-depth (add1 parent-depth))
             (define inserted
               (for/list ([index (in-range parent-depth (sub1 first-diff) -1)])
                 (define mtail (string-join (for/list ([k (in-range parent-depth (add1 index))]) (list-ref cur k)) "."))
                 (hasheq 'path (string-append (path-of parent) "." mtail)
                         'id (string-append (or (str parent 'id) "null") "." mtail))))
             ;; each is added at i in turn, so the last made stands first
             (define l (vector->list v))
             (loop (add1 i) (list->vector (append (take l i) (reverse inserted) (drop l i))))]
            [else (loop (add1 i) v)])])])))

(define (count-dots p) (for/sum ([c (in-string p)]) (if (char=? c #\.) 1 0)))

;; derivation-pointer : Profile Elements -> (Element -> Element|#f)   each row's snapshot element,
;; by id (else path): what the snapshot generator left on a stated element, and what
;; linkInferredDiffElements gives an inserted one (never the inserted root)
(define (derivation-pointer sd elements)
  (define snap (lst (ref sd 'snapshot) 'element))
  (define by-id (for/hash ([e (in-list snap)] #:when (str e 'id)) (values (str e 'id) e)))
  (define stated (for/hasheq ([e (in-list (lst (ref sd 'differential) 'element))]) (values e #t)))
  (define table
    (for/hasheq ([e (in-list elements)] [i (in-naturals)]
                 #:when (or (> i 0) (hash-ref stated e #f)))
      (values e (or (and (str e 'id) (hash-ref by-id (str e 'id) #f))
                    (for/first ([t (in-list snap)] #:when (equal? (path-of t) (path-of e))) t)))))
  (λ (e) (hash-ref table e #f)))

;; ---- the table -----------------------------------------------------------------------------------
;; profile-table : Profile Definitions string #:diff? #:prefix #:id-suffix -> el
(define (profile-table sd defs core #:diff? [diff? #f] #:prefix [prefix #f] #:id-suffix [id-suffix ""]
                       #:attribute? [attribute? #f]
                       #:code-display [code-display (λ (system version code) #f)]
                       #:fetched-value-set [fetched-value-set (λ (url) #f)]
                       #:opaque [opaque (λ (e) #f)]
                       #:all-invariants? [all-invariants? (not diff?)]
                       #:mode [mode 'summary]
                       #:actors [actors '()]
                       #:inner-prefix [inner-prefix #f]
                       #:mappings [mappings '()]
                       #:mapping-spaces [spaces (hash)])
  ;; the elements drawn: the differential (supplemented), or the snapshot (the key-element and
  ;; must-support views give a copy of the profile whose snapshot is their selection of it)
  (define elements (if diff? (supplemented-differential sd) (lst (ref sd 'snapshot) 'element)))
  (define columns
    (case mode
      [(bindings) (if (pair? elements) (binding-columns elements) '())]
      [(obligations) (if (pair? elements) (obligation-columns elements) '())]
      [(mappings) mappings]
      [else '()]))
  (define cx (ctx sd defs core (format "StructureDefinition-~a-definitions.html" (str sd 'id)) prefix (make-hash)
                  (and (equal? (str sd 'derivation) (code:type-derivation-rule "constraint")) (uses-must-support? elements)) diff?
                  code-display fetched-value-set
                  (if diff? (derivation-pointer sd elements) (λ (e) #f))
                  all-invariants? opaque mode columns
                  (and (eq? mode 'obligations) (pair? elements) (obligation-lists? elements))
                  (map canonical-url actors) inner-prefix))
  (define id (string-append (str sd 'id) id-suffix))
  (define m (if (eq? mode 'summary)
                (normal-table id core #:prefix prefix)
                (custom-table id core (for/list ([c (in-list columns)])
                                        (if (eq? mode 'mappings) (mapping-column c spaces) (column-title cx c)))
                              #:prefix prefix)))
  (define comments (if (eq? mode 'mappings) (mapping-comments-row! cx m) '()))
  (when (pair? elements)
    (define rows (box '()))
    (gen-element! cx rows (car elements) elements diff? #t #f)
    (set-model-rows! m (append comments (unbox rows))))
  (if attribute? (generate-attribute m) (generate m)))

;; mapping-toggles? : ctx -> boolean   whether the mapping columns can be hidden (more than one)
(define (mapping-toggles? cx) (> (length (ctx-columns cx)) 1))

;; mapping-comments-row! : ctx Model -> (listof Row)   the mapping columns' headings set (a line on
;; their left; a key and a checkbox above when there are several), and the row of the mappings'
;; comments when one has a comment (addMappingCommentsRow)
(define (mapping-comments-row! cx m)
  (define ms (ctx-columns cx))
  (for ([t (in-list (cdr (model-titles m)))]) (set-cell-left-line?! t #t))
  (when (mapping-toggles? cx)
    (set-column-toggles! m (phrase "STRUC_DEF_SHOW_MAPPINGS")
                         (for/list ([mp (in-list ms)] [t (in-list (cdr (model-titles m)))] #:when (mapping-key mp))
                           (set-cell-attrs! t (append (cell-attrs t) (list (cons "data-col" (mapping-key mp)))))
                           (cons (mapping-key mp) (car (mapping-column mp (hash)))))))
  (cond
    [(for/or ([mp (in-list ms)]) (non-empty-string? (or (mapping-comment mp) "")))
     (define r (make-row))
     (row-add-cell! r (make-cell (bold (make-piece #:text (phrase "STRUC_DEF_MAPPING_COMMENTS")))))
     (for ([mp (in-list ms)])
       (define c (mapping-cell cx mp))
       (row-add-cell! r c)
       (when (non-empty-string? (or (mapping-comment mp) "")) (cell-add-text! c (mapping-comment mp))))
     (list r)]
    [else '()]))

;; mapping-cell : ctx Mapping -> Cell   a cell of a mapping's column (a line on its left, its key)
(define (mapping-cell cx mp)
  (define c (make-cell))
  (set-cell-left-line?! c #t)
  (when (and (mapping-toggles? cx) (mapping-key mp))
    (set-cell-attrs! c (append (cell-attrs c) (list (cons "data-col" (mapping-key mp))))))
  c)

;; mapping-cells! : ctx Row Element -> void   genElementMappings: a cell a mapping, its div
(define (mapping-cells! cx r e)
  (define (resolve* u) (let ([d ((ctx-defs cx) u)]) (and d (cons (def-resource d) (def-path d)))))
  (for ([mp (in-list (ctx-columns cx))])
    (define c (mapping-cell cx mp))
    (row-add-cell! r c)
    (define p (make-piece #:text ""))
    (set-piece-children! p (list (el "div" '() (mapping-nodes mp e resolve*))))
    (cell-add! c p)))

(define (uses-must-support? es) (for/or ([e (in-list es)]) (eq? (ref e 'mustSupport) #t)))

;; ---- the grid -------------------------------------------------------------------------------------
;; grid-table : Profile Definitions string -> el   StructureDefinitionRenderer.generateGrid: the
;; snapshot's root and, below each row, its must-support children, in a bordered table of four
;; columns (name, cardinality, type, constraints and usage); the generator's anchors take `g`. Not
;; read: an element's minimum length and a mapping's table name (extensions no guide compared here
;; uses), an invariant's human words as markdown.
(define (grid-table sd defs core
                    #:code-display [code-display (λ (system version code) #f)]
                    #:fetched-value-set [fetched-value-set (λ (url) #f)])
  (define elements (lst (ref sd 'snapshot) 'element))
  (define cx (ctx sd defs core (format "StructureDefinition-~a-definitions.html" (str sd 'id)) #f (make-hash)
                  #f #f code-display fetched-value-set (λ (e) #f) #t (λ (e) #f) 'summary '() #f '() #f))
  (define (t key desc-key [width 0])
    (title (list (make-piece #:text (phrase key) #:hint (phrase desc-key))) 1 '() #f width #f '()))
  (define m (model (str sd 'id)
                   (list (t "GENERAL_NAME" "SD_GRID_HEAD_NAME_DESC") (t "GENERAL_CARD" "SD_GRID_HEAD_CARD_DESC")
                         (t "GENERAL_TYPE" "SD_GRID_HEAD_TYPE_DESC" 100) (t "SD_GRID_HEAD_DESC" "SD_GRID_HEAD_DESC_DESC"))
                   '() #f #f #f "g" #f " / "))
  (set-model-active?! m #f)
  (define anchors (make-hash))
  (define (grid-row e)
    (define s (tail (path-of e)))
    (define r (make-row))
    (define a (string-append "g-" (unique-grid-anchor anchors (path-of e))))
    (set-row-anchor! r a)
    (set-row-line-color! r (cond [(has? e 'slicing) 1] [(has? e 'sliceName) 2] [else 0]))
    (define types (lst e 'type))
    (define name (make-piece #:ref (string-append (ctx-defs-file cx) "#" (or (str e 'id) ""))
                             #:text (string-append "\u00A0\u00A0" s) #:hint (str e 'definition)))
    (define left (make-cell name))
    (when (has? e 'sliceName)
      (cell-add! left (make-piece #:tag "br"))
      (cell-add-text! left (string-append (make-string (+ 1 (* 2 (length (string-split (path-of e) ".")))) #\u00A0)
                                          "(" (str e 'sliceName) ")")))
    (row-add-cell! r left)
    (define used (box #t))
    (cardinality-cell! cx e r used #f)
    (if (equal? (str e 'max) "0") (row-add-cell! r (make-cell)) (types-cell! cx r e (eq? e (car elements))))
    (grid-description! cx r e (unbox used))
    (for ([c (in-list (children-of elements e))] #:when (eq? (ref c 'mustSupport) #t))
      (row-add-sub! r (grid-row c)))
    r)
  (when (pair? elements) (set-model-rows! m (list (grid-row (car elements)))))
  (generate m #:border? #t))

;; unique-grid-anchor : (hash string -> natural) string -> string   makeAnchorUnique
(define (unique-grid-anchor h a)
  (cond [(hash-ref h a #f) => (lambda (c) (hash-set! h a (add1 c)) (format "~a.~a" a (add1 c)))]
        [else (hash-set! h a 1) a]))

;; grid-description! : ctx Row Element boolean -> void   generateGridDescription: the element's
;; slicing, binding, invariants, fixed value or examples, maximum length, definition and comment
(define (grid-description! cx r e used?)
  (define c (make-cell))
  (row-add-cell! r c)
  (define (br) (unless (null? (cell-pieces c)) (cell-add! c (make-piece #:tag "br"))))
  (when used?
    (cond
      [(and (string-suffix? (path-of e) "url") (fixed-value e))
       (cell-add! c (piece-style-as! (make-piece #:text (format "\"~a\"" (build-json cx (car (fixed-value e)) (cdr (fixed-value e))))) 'dark-green))]
      [else
       (when (has? e 'slicing)
         (br)
         (cell-add! c (bold (make-piece #:text (phrase "STRUC_DEF_SLICES"))))
         (cell-add-text! c (describe-slice (ref e 'slicing))))
       (define b (ref e 'binding))
       (when (and (hash? b) (positive? (hash-count b)))
         (br)
         (define-values (url display uri external?) (resolve-binding cx (or (str b 'valueSet) "")))
         (cell-add! c (bold (make-piece #:text (phrase "STRUC_DEF_BINDINGS"))))
         (define p (make-piece #:ref url #:text display #:hint uri))
         (when external? (set-piece-tag-img! p "external.png"))
         (cell-add! c p)
         (when (str b 'strength)
           (define st (str b 'strength))
           (cell-add-text! c " (")
           (cell-add! c (make-piece #:ref (string-append (ctx-core cx) "terminologies.html#" st) #:text st
                                    #:hint (strength-definition cx st)))
           (cell-add-text! c ")"))
         (define d (str b 'description))
         (when (and d (not (string-contains? d "\n")))
           (cell-add-text! c ": ")
           (for ([p (in-list (paragraph-pieces d))]) (cell-add! c p))))
       (for ([inv (in-list (lst e 'constraint))])
         (br)
         (cell-add! c (bold (make-piece #:text (string-append (or (str inv 'key) "") ": "))))
         (cell-add-text! c (or (str inv 'human) "")))
       (define fp (or (fixed-value e) (pattern-value e)))
       (cond
         [fp (fixed-or-pattern! cx c e fp)]
         [else
          (for ([ex (in-list (lst e 'example))])
            (define v (prefixed-value ex 'value))
            (br)
            (cell-add! c (bold (make-piece #:text (string-append (phrase "GENERAL_EXAMPLE") "' " (or (str ex 'label) "") "': "))))
            (cell-add! c (piece-style-as! (make-piece #:text (if v (build-json cx (car v) (cdr v)) "")) 'dark-green)))])
       (when (and (ref e 'maxLength) (not (eqv? (ref e 'maxLength) 0)))
         (br)
         (cell-add! c (bold (make-piece #:text (phrase "GENERAL_MAX_LENGTH"))))
         (cell-add! c (piece-style-as! (make-piece #:text (number->string (ref e 'maxLength))) 'dark-green)))
       (for ([k (in-list '(definition comment))] [label (in-list '("GENERAL_DEFINITION_COLON" "STRUC_DEF_COMMENT"))]
             #:when (str e k))
         (br)
         (cell-add! c (bold (make-piece #:text (phrase label))))
         (cell-add! c (make-piece #:tag "br"))
         (for ([p (in-list (paragraph-pieces (str e k)))]) (cell-add! c p)))])))

;; paragraph-pieces : string -> (listof Piece)   Cell.addMarkdown: the CommonMark html's nodes as
;; htmlToParagraphPieces reads them — two breaks before each node after the first (the line breaks
;; between blocks are nodes too), a paragraph as its inline pieces, any other block as itself
(define (paragraph-pieces md #:style [style #f])
  (define nodes (or (parse-xhtml-fragment (or (commonmark->html md) "")) '()))
  (define (all-text n) (cond [(txt? n) (txt-content n)] [(el? n) (apply string-append (map all-text (el-children n)))] [else ""]))
  ;; styleIt: the style the caller asks for, on each piece made of the html (not the breaks between blocks)
  (define (styled p) (when style (set-piece-style! p (if (piece-style p) (string-append (piece-style p) "; " style) style))) p)
  (define (inline n)
    (map styled
         (cond
           [(txt? n) (list (make-piece #:text (txt-content n)))]
           [(not (el? n)) '()]
           [else
            (define (attr k) (cond [(assoc k (el-attrs n)) => cdr] [else #f]))
            (match (el-name n)
              ["a" (list (make-piece #:ref (attr "href") #:text (all-text n) #:hint (attr "title")))]
              [(or "b" "em" "strong") (list (bold (make-piece #:text (all-text n))))]
              ["code" (list (piece-style-as! (make-piece #:text (all-text n)) 'code))]
              ["i" (list (piece-style-as! (make-piece #:text (all-text n)) 'italic))]
              ["br" (list (make-piece #:tag "br"))]
              [name (let ([p (make-piece #:tag name)]) (set-piece-children! p (el-children n)) (list p))])])))
  (append*
   (for/list ([n (in-list nodes)] [i (in-naturals)])
     (append (if (zero? i) '() (list (make-piece #:tag "br") (make-piece #:tag "br")))
             (cond [(txt? n) (if (string=? (string-trim (txt-content n)) "") '() (inline n))]
                   [(and (el? n) (equal? (el-name n) "p")) (append-map inline (el-children n))]
                   [(el? n) (let ([p (make-piece #:tag (el-name n))]) (set-piece-children! p (el-children n)) (list (styled p)))]
                   [else '()])))))

(define (prefix-anchor* cx a)
  (define inner (if (non-empty-string? (ctx-inner-prefix cx)) (string-append (ctx-inner-prefix cx) "-" a) a))
  (if (non-empty-string? (ctx-prefix cx)) (string-append (ctx-prefix cx) "-" inner) inner))
(define (unique-anchor! cx a)
  (define h (ctx-anchors cx))
  (cond [(hash-ref h a #f) => (lambda (c) (hash-set! h a (add1 c)) (format "~a.~a" a (add1 c)))]
        [else (hash-set! h a 1) a]))

(define (push! b r) (set-box! b (append (unbox b) (list r))))

;; the holder rows the renderer makes (a slicer's, a choice's) and their cells
(define (holder-row cx anchor icon text cont-key)
  (define r (make-row))
  (define a (prefix-anchor* cx (unique-anchor! cx anchor)))
  (set-row-id! r a) (set-row-anchor! r a) (set-row-line-color! r 1)
  (set-row-icon! r (car icon)) (set-row-hint! r (cdr icon))
  (row-add-cell! r (text-cell #f #f text "" #f))
  (filler-cells! cx r cont-key)
  r)

;; filler-cells! : ctx Row string -> void   a holder row's cells after its name: the summary's three
;; empty cells and the phrase saying what the holder holds, else an empty cell a column
(define (filler-cells! cx r cont-key)
  (cond
    [(eq? (ctx-mode cx) 'summary)
     (row-add-cell! r (make-cell)) (row-add-cell! r (make-cell)) (row-add-cell! r (make-cell))
     (row-add-cell! r (text-cell #f #f (phrase cont-key) "" #f))]
    [else (for ([_ (in-list (ctx-columns cx))]) (row-add-cell! r (make-cell)))]))

(define (icon file key) (cons file (phrase key)))

(define (slicer-icon path)
  (match (tail path)
    ["modifierExtension" (icon "icon_slice_extension_modifier.png" "TEXT_ICON_SLICE_EXTENSION_MODIFIER")]
    ["extension" (icon "icon_slice_extension.png" "TEXT_ICON_SLICE_EXTENSION")]
    [_ (icon "icon_slice.png" "TEXT_ICON_SLICE")]))

;; gen-element! : ctx (boxof (listof Row)) Element Elements boolean boolean Row|#f -> Row|#f
;; genElement: the element's row in `rows`, its children under it; answers the slicing row in force
;; gen-element! : … -> Row|#f   in the obligations view an element with no obligation, itself or
;; below, has no row (elementOrDescendentsHaveObligations)
(define (gen-element! cx rows e all show-missing? root? slicing-row)
  (if (and (eq? (ctx-mode cx) 'obligations) (not (obligations-here-or-below? all e)))
      slicing-row
      (gen-element*! cx rows e all show-missing? root? slicing-row)))

(define (obligations-here-or-below? all e)
  (define below (string-append (path-of e) "."))
  (or (has-obligations? e)
      (let ([after (memq e all)])
        (and after
             (let loop ([es (cdr after)])
               (and (pair? es) (string-prefix? (path-of (car es)) below)
                    (or (has-obligations? (car es)) (loop (cdr es)))))))))

(define (gen-element*! cx rows e all show-missing? root? slicing-row)
  (define original slicing-row)
  (define children (children-of all e))
  (define sd (ctx-sd cx))
  (define r (make-row))
  (define anchor (prefix-anchor* cx (unique-anchor! cx (or (str e 'id) (path-of e)))))
  (set-row-id! r anchor) (set-row-anchor! r anchor)
  (set-row-line-color! r (cond [(has? e 'slicing) 1] [(has? e 'sliceName) 2] [else 0]))
  (define types (types-of e))
  (define t1 (first-type e))
  (define ext? #f)
  (define types-row? #f)
  (define the-icon
    (cond
      [(and (equal? (tail (path-of e)) "extension") (extension-element? e))
       (set! ext? #t)
       (if (and t1 (pair? (lst t1 'profile)) (extension-complex? cx (car (lst t1 'profile))))
           (icon "icon_extension_complex.png" "TEXT_ICON_EXTENSION_COMPLEX")
           (icon "icon_extension_simple.png" "TEXT_ICON_EXTENSION_SIMPLE"))]
      [(equal? (tail (path-of e)) "modifierExtension")
       (set! ext? #t)
       (if (and t1 (pair? (lst t1 'profile)) (extension-complex? cx (car (lst t1 'profile))))
           (icon "icon_modifier_extension_complex.png" "TEXT_ICON_EXTENSION_COMPLEX")
           (icon "icon_modifier_extension_simple.png" "TEXT_ICON_EXTENSION_SIMPLE"))]
      [(null? types)
       (if (and root? (resource-name? cx (or (str sd 'type) "")))
           (icon "icon_resource.png" "GENERAL_RESOURCE")
           (icon "icon_element.gif" "TEXT_ICON_ELEMENT"))]
      [(> (length types) 1)
       (cond [(andmap (lambda (t) (pair? (lst t 'targetProfile))) types) (icon "icon_reference.png" "TEXT_ICON_REFERENCE")]
             [else (set! types-row? #t) (icon "icon_choice.gif" "TEXT_ICON_CHOICE")])]
      [(string-prefix? (type-code t1) "@") (icon "icon_reuse.png" "TEXT_ICON_REUSE")]
      [(primitive? cx (type-code t1)) (icon "icon_primitive.png" "TEXT_ICON_PRIMITIVE")]
      [(pair? (lst t1 'targetProfile)) (icon "icon_reference.png" "TEXT_ICON_REFERENCE")]
      [(datatype? cx (type-code t1)) (icon "icon_datatype.gif" "TEXT_ICON_DATATYPE")]
      [(member (type-code t1) '("Base" "Element" "BackboneElement")) (icon "icon_element.gif" "TEXT_ICON_ELEMENT")]
      [else (icon "icon_resource.png" "GENERAL_RESOURCE")]))
  (set-row-icon! r (car the-icon)) (set-row-hint! r (cdr the-icon))
  (when ((ctx-opaque cx) e) (set-row-transparent?! r #t))
  (define used (box #t))
  (define ref-link (string-append (ctx-defs-file cx) "#" (or (str e 'id) "")))
  (define s-name (if (has? e 'sliceName) (string-append ":" (str e 'sliceName)) (tail (path-of e))))
  (define nc (name-cell cx e all s-name ref-link r))
  (case (ctx-mode cx)
    [(bindings) (binding-cells! cx r e)]
    [(obligations) (obligation-cells! cx r e)]
    [(mappings) (mapping-cells! cx r e)]
    [else (element-cells! cx e r root? used ext? types-row? (pair? children) nc)])
  (define slicing-row*
    (cond
      [(has? e 'slicing)
       (define si (slicer-icon (path-of e)))
       (set-row-icon! r (car si)) (set-row-hint! r (cdr si))
       (unless (standard-extension-slicing? e)
         (for* ([c (in-list (row-cells r))] [p (in-list (cell-pieces c))]) (piece-style-as! p 'italic)))
       r]
      [else
       (when (has? e 'sliceName)
         (set-row-icon! r "icon_slice_item.png") (set-row-hint! r (phrase "TEXT_ICON_SLICE_ITEM")))
       slicing-row]))
  (when (or (unbox used) show-missing?) (push! rows r))
  (cond
    [(and (not (unbox used)) (not (has? e 'slicing)))
     (for* ([c (in-list (row-cells r))] [p (in-list (cell-pieces c))])
       (if (piece-underived? p) (piece-style-as! p 'italic) (piece-style-as! p 'strikeout)))]
    [else
     (define parent-row
       (let* ([pr r]
              [pr (if (and (not (eq? slicing-row* original)) (pair? children))
                      (let ([h (holder-row cx (path-of e) (icon "icon_element.gif" "TEXT_ICON_ELEMENT")
                                           (string-append s-name (phrase "STRUC_DEF_ALL_SLICES")) "STRUC_DEF_CONT_RULE")])
                        (row-add-sub! pr h) h)
                      pr)]
              [pr (if (and types-row? (pair? children))
                      (let ([h (holder-row cx (path-of e) (icon "icon_element.gif" "TEXT_ICON_ELEMENT")
                                           (string-append s-name (phrase "STRUC_DEF_ALL_TYPES")) "STRUC_DEF_CONT_TYPE")])
                        (row-add-sub! pr h) h)
                      pr)])
         pr))
     (unless (equal? (str e 'max) "0")
       (let loop ([cs children] [slicer #f])
         (unless (null? cs)
           (define child (car cs))
           (define-values (parent slicer*)
             (cond
               [(has? child 'sliceName)
                ;; the renderer compares the slicer row's id as its own context prefixed it with the
                ;; bare path: under an inner prefix they never agree, and each slice gets a holder
                (if (and slicer (not (ctx-inner-prefix cx)) (equal? (no-tail (row-id slicer)) (prefix-anchor* cx (path-of child))))
                    (values slicer slicer)
                    (let ([h (make-row)]
                          [a (prefix-anchor* cx (unique-anchor! cx (path-of child)))])
                      (set-row-id! h a) (set-row-anchor! h a) (set-row-line-color! h 1)
                      (define si (slicer-icon (path-of child)))
                      (set-row-icon! h (car si)) (set-row-hint! h (cdr si))
                      (row-add-cell! h (text-cell #f #f (phrase "STRUC_DEF_SLICE_FOR" (tail (path-of child))) "" #f))
                      (filler-cells! cx h "STRUC_DEF_CONT_RULE")
                      (row-add-sub! parent-row h)
                      (values h h)))]
               [else (values parent-row slicer)]))
           (define next-slicer
             (if (or (not (string-suffix? (path-of child) ".id"))
                     (equal? (str sd 'derivation) (code:type-derivation-rule "constraint")))
                 (let ([b (box (row-sub-rows parent))])
                   (define s (gen-element! cx b child all show-missing? #f slicer*))
                   (set-row-sub-rows! parent (unbox b))
                   s)
                 slicer*))
           (loop (cdr cs) next-slicer))))
     (when (and types-row? (not (equal? (str e 'max) "0")) (eq? (ctx-mode cx) 'summary))
       (choice-rows! cx r e))])
  slicing-row*)

;; choice-rows! : ctx Row Element -> void   makeChoiceRows: a row for each type of a choice
(define (choice-rows! cx r e)
  (for ([t (in-list (types-of e))])
    (define tu (type-code t))
    (define ts (if (regexp-match? #rx"^[a-z]+:" tu) (let ([sd (resolve cx tu)]) (if sd (str sd 'type) (tail tu))) tu))
    (define name (string-replace (tail (path-of e)) "[x]" (capitalize ts)))
    (define cr (make-row))
    (set-row-id! cr (prefix-anchor* cx (path-of e)))
    (cond
      [(member tu '("Reference" "canonical"))
       (row-add-cell! cr (text-cell #f #f name #f #f))
       (row-add-cell! cr (make-cell))
       (row-add-cell! cr (text-cell #f #f "" #f #f))
       (set-row-icon! cr "icon_reference.png") (set-row-hint! cr (phrase "TEXT_ICON_REFERENCE"))
       (define c (make-cell))
       (row-add-cell! cr c)
       (if (equal? tu "canonical")
           (cell-add! c (make-piece #:ref (string-append (ctx-core cx) "datatypes.html#canonical") #:text "canonical"))
           (cell-add! c (make-piece #:ref (string-append (ctx-core cx) "references.html#Reference") #:text "Reference")))
       (cell-add-text! c "(")
       (for ([u (in-list (lst t 'targetProfile))] [j (in-naturals)])
         (unless (zero? j) (cell-add-text! c " | "))
         (target-link! cx c u))
       (when (null? (lst t 'targetProfile)) (cell-add-text! c "Any"))
       (cell-add-text! c ")")
       (row-add-cell! cr (make-cell))
       (row-add-sub! r cr)]
      [else
       (define tsd (resolve cx (core-definition-url tu)))
       (when tsd
         (define prim? (equal? (str tsd 'kind) (code:structure-definition-kind "primitive-type")))
         (row-add-cell! cr (text-cell #f #f name (str tsd 'description) #f))
         (row-add-cell! cr (make-cell))
         (row-add-cell! cr (text-cell #f #f "" #f #f))
         (set-row-icon! cr (if prim? "icon_primitive.png" "icon_datatype.gif"))
         (set-row-hint! cr (phrase (if prim? "TEXT_ICON_PRIMITIVE" "TEXT_ICON_DATATYPE")))
         (define c (text-cell #f (if prim? (string-append (ctx-core cx) "datatypes.html#" tu)
                                     (web-path cx (core-definition-url tu)))
                              (str tsd 'type) #f #f))
         (row-add-cell! cr c)
         (when (pair? (lst t 'profile))
           (cell-add-text! c "(")
           (for ([p (in-list (lst t 'profile))] [j (in-naturals)])
             (unless (zero? j) (cell-add-text! c " | "))
             (define psd (resolve cx p))
             (if psd
                 (cell-add! c (make-piece #:ref (web-path cx p) #:text (str psd 'name) #:hint (present psd)))
                 (cell-add-text! c "?gen-e2?")))
           (cell-add-text! c ")"))
         (row-add-cell! cr (make-cell))
         (row-add-sub! r cr))])))

(define (capitalize s) (if (string=? s "") s (string-append (string-upcase (substring s 0 1)) (substring s 1))))

;; no-tail : string -> string   noTail: an id without a last step that is a number
(define (no-tail id)
  (define i (last-dot id))
  (if (and i (regexp-match? #rx"^[0-9]+$" (substring id (add1 i)))) (substring id 0 i) id))

;; the element's name as the renderer's getName gives it (the slice name, else the path's tail)
(define (name-of e) (or (str e 'sliceName) (tail (path-of e))))

(define (extension-element? e)
  (define t (first-type e))
  (or (not t) (equal? (type-code t) "Extension")))

(define (standard-extension-slicing? e)
  (define s (ref e 'slicing))
  (define ds (lst s 'discriminator))
  (and (member (tail (path-of e)) '("extension" "modifierExtension"))
       (not (equal? (str s 'rules) (code:resource-slicing-rules "closed")))
       (= (length ds) 1) (equal? (str (car ds) 'path) "url") (equal? (str (car ds) 'type) (code:discriminator-type "value"))))

;; extension-complex? : ctx string -> boolean   extensionIsComplex
(define (extension-complex? cx url)
  (cond
    [(string-contains? url "#")
     (define ext (resolve cx (car (string-split url "#"))))
     (define name (cadr (string-split url "#")))
     (define es (if ext (lst (ref ext 'snapshot) 'element) '()))
     (define ed (findf (lambda (x) (equal? (str x 'sliceName) name)) es))
     (and ed
          (let loop ([j (add1 (index-of es ed))])
            (if (and (< j (length es)) (not (equal? (path-of (list-ref es j)) (path-of ed))))
                (loop (add1 j))
                (> (- j (index-of es ed)) 5))))]
    [else
     (define ext (resolve cx url))
     (and ext (> (length (lst (ref ext 'snapshot) 'element)) 5))]))

;; ---- the bindings and obligations views ---------------------------------------------------------
;; binding-columns : Elements -> (listof string)   scanBindings: the purposes some element binds for
;; (its strength, the purposes of its additional bindings), in the renderer's fixed order
(define binding-column-order
  (list (code:binding-strength "required") (code:binding-strength "extensible")
        (code:additional-binding-purpose "maximum") (code:additional-binding-purpose "minimum")
        (code:additional-binding-purpose "candidate") (code:additional-binding-purpose "current")
        (code:binding-strength "preferred") (code:additional-binding-purpose "ui")
        (code:additional-binding-purpose "starter") (code:additional-binding-purpose "component")
        (code:binding-strength "example")))
(define (binding-columns all)
  (define seen (make-hash))
  (let scan ([e (car all)])
    (define b (ref e 'binding))
    (when (hash? b)
      (when (and (has? b 'valueSet) (str b 'strength)) (hash-set! seen (str b 'strength) #t))
      (for ([x (in-list (lst b 'extension))] #:when (equal? (str x 'url) additional-url))
        (hash-set! seen (sub-ext x "purpose") #t)))
    (for ([c (in-list (children-of all e))]) (scan c)))
  (filter (lambda (c) (hash-ref seen c #f)) binding-column-order))

;; obligation-extensions : Element -> (listof Extension)
(define (obligation-extensions e) (filter obligation? (lst e 'extension)))
;; obligation-actors : Extension -> (listof string)
(define (obligation-actors x)
  (for/list ([y (in-list (lst x 'extension))] #:when (member (str y 'url) '("actor" "actorId"))) (ext-value y)))

;; obligation-columns : Elements -> (listof string)   scanObligations: "$all" when an obligation names
;; no actor, then each actor named, in the order Java's HashSet gives the whole set
(define (obligation-columns all)
  (define seen (make-hash))
  (let scan ([e (car all)])
    (for ([x (in-list (obligation-extensions e))])
      (define as (obligation-actors x))
      (if (null? as) (hash-set! seen "$all" #t) (for ([a (in-list as)]) (hash-set! seen a #t))))
    (for ([c (in-list (children-of all e))]) (scan c)))
  (define cols (java-hash-order (hash-keys seen)))
  (append (if (member "$all" cols) '("$all") '()) (remove "$all" cols)))

;; obligation-lists? : Elements -> boolean   no element names one actor (or none) in two obligations
(define (obligation-lists? all)
  (let scan ([e (car all)])
    (define names (append* (for/list ([x (in-list (obligation-extensions e))])
                             (let ([as (obligation-actors x)]) (if (null? as) '("$all") as)))))
    (and (= (length names) (length (remove-duplicates names)))
         (for/and ([c (in-list (children-of all e))]) (scan c)))))

;; column-title : ctx string -> (cons string string)   a column's title and hint
(define (column-title cx col)
  (define (t k h) (cons (phrase k) (phrase h)))
  (case (ctx-mode cx)
    [(bindings)
     (match col
       [(code:binding-strength "required") (t "GENERAL_REQUIRED" "STRUC_DEF_CONC_SET")]
       [(code:binding-strength "extensible") (t "STRUC_DEF_EXT" "STRUC_DEF_APPROP_CON")]
       [(code:additional-binding-purpose "maximum") (t "STRUC_DEF_MAX" "STRUC_DEF_REQ_BIND")]
       [(code:additional-binding-purpose "minimum") (t "STRUC_DEF_MIN" "GENERAL_BIND_MIN_ALLOW")]
       [(code:additional-binding-purpose "candidate") (t "STRUC_DEF_CAND" "STRUC_DEF_CAND_SUB")]
       [(code:additional-binding-purpose "current") (t "STRUC_DEF_CURR" "STRUC_DEF_CURR_RULE")]
       [(code:binding-strength "preferred") (t "GENERAL_PREFERRED" "STRUC_DEF_PREF_CONT")]
       [(code:additional-binding-purpose "ui") (t "STRUC_DEF_UI" "STRUC_DEF_UI_CONT")]
       [(code:additional-binding-purpose "starter") (t "GENERAL_STARTER" "ADD_BIND_DESIG_SYS")]
       [(code:additional-binding-purpose "component") (t "GENERAL_COMPONENT" "STRUC_DEF_COMP_DOC")]
       [_ (t "GENERAL_EXAMPLE" "STRUC_DEF_EX_DESC")])]
    [else
     (cond
       [(equal? col "$all") (t "STRUC_DEF_ALL_ACTORS" "STRUC_DEF_OBLIG_ALL")]
       [(resolve cx col)
        => (lambda (actor) (cons (present actor) (string-append (phrase "STRUC_DEF_ACT" (present actor) (or (web-path cx col) "")) " ")))]
       [else (cons (tail-of-url col) (string-append (phrase "STRUC_DEF_UNDEF_ACT" col col) " "))])]))
(define (tail-of-url u) (let ([m (regexp-match #rx"[^/]*$" u)]) (car m)))

;; A Bound is (list valueSet documentation shortDoco any?): one binding drawn in a column
;; collect-bindings : Element string -> (listof Bound)   collectBindings: the element's binding when
;; its strength is the column, its max or min value set for those columns, its additional bindings
;; of the column's purpose
(define (collect-bindings e col)
  (define b (ref e 'binding))
  (if (not (hash? b))
      '()
      (append
       (if (equal? (str b 'strength) col) (list (list (str b 'valueSet) (str b 'description) #f #f)) '())
       (for*/list ([x (in-list (lst b 'extension))]
                   [one (in-value
                         (cond
                           [(and (equal? col (code:additional-binding-purpose "maximum")) (equal? (str x 'url) max-vs-url))
                            (list (ext-value x) #f #f #f)]
                           [(and (equal? col (code:additional-binding-purpose "minimum")) (equal? (str x 'url) min-vs-url))
                            (list (ext-value x) #f #f #f)]
                           [(and (equal? (str x 'url) additional-url) (equal? (sub-ext x "purpose") col))
                            (list (sub-ext x "valueSet") (sub-ext x "documentation") (sub-ext x "shortDoco")
                                  (eq? (sub-ext x "any") #t))]
                           [else #f]))]
                   #:when one)
         one))))

;; binding-cells! : ctx Row Element -> void   genElementBindings: a cell a column
(define (binding-cells! cx r e)
  (for ([col (in-list (ctx-columns cx))])
    (define c (make-cell))
    (row-add-cell! r c)
    (define bs (collect-bindings e col))
    (unless (null? bs)
      (define p (make-piece))
      (set-piece-children!
       p (if (= (length bs) 1)
             (bound-nodes cx (car bs))
             (list (el "ul" '() (for/list ([b (in-list bs)]) (el "li" '() (bound-nodes cx b)))))))
      (cell-add! c p))))

;; bound-nodes : ctx Bound -> (listof Node)   AdditionalBindingsRenderer.render of one binding
(define (bound-nodes cx b)
  (match-define (list vs doco short any?) b)
  (cond
    [(not vs) '()]
    [else
     (define-values (url display uri external?) (resolve-binding cx vs))
     (define title (or doco uri))
     (append
      (list (if url
                (el "a" (append (list (cons "href" url)) (if title (list (cons "title" title)) '())) (list (txt display)))
                (el "code" (if title (list (cons "title" title)) '()) (list (txt display)))))
      (if short (list (txt ": ") (txt short)) '())
      (if any? (list (txt " (") (txt (phrase "ADD_BIND_ANY_REP")) (txt ")")) '()))]))

;; obligation-cells! : ctx Row Element -> void   genElementObligations: a cell a column, the
;; obligations for that actor (every extension of the element, for "$all")
(define (obligation-cells! cx r e)
  (for ([col (in-list (ctx-columns cx))])
    (define c (make-cell))
    (row-add-cell! r c)
    (define (named x) (for/list ([y (in-list (lst x 'extension))] #:when (equal? (str y 'url) "actor")) (ext-value y)))
    (define obs (for/list ([x (in-list (lst e 'extension))]
                           #:when (and (or (equal? col "$all") (member col (named x)))
                                       ;; addObligation: with an actor list, one of the actors named
                                       (or (null? (ctx-actors cx))
                                           (for/or ([a (in-list (named x))]) (member (canonical-url a) (ctx-actors cx))))))
                  x))
    (unless (null? obs)
      (define p (make-piece))
      (set-piece-children!
       p (if (and (= (length obs) 1) (ctx-ob-lists? cx))
             (obligation-li-nodes cx (car obs))
             (list (el "ul" '() (for/list ([x (in-list obs)]) (el "li" '() (obligation-li-nodes cx x)))))))
      (cell-add! c p))))

;; obligation-li-nodes : ctx Extension -> (listof Node)   renderObligationLI: the codes, then the
;; elements, filter and usage it is limited to
(define (obligation-li-nodes cx x)
  (define (subs name) (for/list ([y (in-list (lst x 'extension))] #:when (equal? (str y 'url) name)) (ext-value y)))
  (define (sub name) (let ([v (subs name)]) (and (pair? v) (car v))))
  (define eids (subs "elementId"))
  (define filter-text (sub "filter"))
  (define filter-doc (or (sub "filterDocumentation") (sub "filter-desc")))
  (append
   (obligation-code-nodes cx (subs "code"))
   (if (or filter-text (pair? eids))
       (append
        (list (txt " ("))
        (append* (for/list ([eid (in-list eids)] [i (in-naturals)])
                   (append (if (zero? i) (list (el "span" '() (list (el "i" '() (list (txt "Elements: ")))))) (list (txt ", ")))
                           (list (txt (substring eid (add1 (or (string-index eid #\.) -1))))))))
        (if filter-text
            (list (el "span" (if filter-doc (list (cons "title" filter-doc)) '()) (list (el "code" '() (list (txt filter-text))))))
            '())
        (list (txt ")")))
       '())))

;; ---- the name -------------------------------------------------------------------------------------
;; name-cell : ctx Element Elements string string Row -> Cell   genElementNameCell
(define (name-cell cx e all s-name link r)
  (define hint
    (string-append (if (has? e 'sliceName) (phrase "STRUC_DEF_SLICE_PAR" (str e 'sliceName)) "")
                   (if (has? e 'definition)
                       (string-append (if (has? e 'sliceName) ": " "") (str e 'definition))
                       "")))
  (define name (if (and (has? e 'slicing) (slices-exist? all e)) (phrase "STRUC_DEF_SLICE_FOR" s-name) s-name))
  (define c (text-cell #f link name hint #f))
  (row-add-cell! r c)
  c)

;; ---- the other cells ------------------------------------------------------------------------------
(define red "#B60000")
(define (styled-text! c hint alt fg bg link border?)
  (define p (make-piece #:ref link #:text alt #:hint hint))
  (set-piece-symbol?! p #t)
  (define styles (append (list "padding-left: 3px" "padding-right: 3px")
                         (if border? (list "border: 1px grey solid") '())
                         (if fg (list (string-append "color: " fg) (string-append "background-color: " bg))
                             (list "color: black" (string-append "background-color: " (or bg "white"))))))
  (set-piece-style! p (string-join styles "; "))
  (when border? (piece-style-as! p 'bold))
  (cell-add! c p)
  p)

(define (base-key? k) (and k (for/or ([p '("ele-" "res-" "ext-" "dom-" "dr-")]) (string-prefix? k p))))

;; element-cells! : …   genElementCells: flags, cardinality, types, description
(define (element-cells! cx e r root? used ext? types-row? walks-into? name-cell)
  (define sd (ctx-sd cx))
  (define gc (make-cell))
  (row-add-cell! r gc)
  ;; in the differential view a flag the element does not state is its snapshot element's, faded
  (define inh ((ctx-pointer cx) e))
  (define (source-of stated?) (if (or stated? (not inh)) e inh))
  (define (flag! src p) (unless (eq? src e) (piece-style-as! p 'de-emphasized)))
  (let ([src (source-of (has-key? e 'isModifier))])
    (when (eq? (ref src 'isModifier) #t)
      (flag! src (styled-text! gc (phrase "STRUC_DEF_MOD") "?!" #f #f #f #f))))
  (let* ([src (source-of (or (has-key? e 'mustSupport) (has-obligations? e)))]
         [obligations? (has-obligations? src)])
    (cond
      [(and (eq? (ref src 'mustSupport) #t) obligations?)
       (flag! src (styled-text! gc (phrase "STRUC_DEF_OBLIG_SUPP") "SO" "white" red #f #f))]
      [(eq? (ref src 'mustSupport) #t) (flag! src (styled-text! gc (phrase "STRUC_DEF_ELE_MUST_SUPP") "S" "white" red #f #f))]
      [obligations? (flag! src (styled-text! gc (phrase "STRUC_DEF_OBLIG") "O" "white" red #f #f))]))
  (when (member (or (str (ref e 'base) 'path) (path-of e)) '("Element.id" "Extension.url"))
    (styled-text! gc (phrase "STRUC_DEF_NO_EXT_ID") "NE" #f #f #f #f))
  (let ([src (source-of (has-key? e 'isSummary))])
    (when (eq? (ref src 'isSummary) #t)
      (flag! src (styled-text! gc (phrase "STRUC_DEF_ELE_INCLUDED") "\u03A3" #f #f #f #f))))
  (let ([src (source-of (has-key? e 'mustHaveValue))])
    (when (eq? (ref src 'mustHaveValue) #t)
      (flag! src (styled-text! gc (phrase "STRUC_DEF_ELE") "V" "maroon" #f #f #t))))
  (define keys (constraint-keys e))
  (when (pair? keys)
    (define p (cell-add-text! gc "C"))
    (set-piece-hint! p (phrase "STRUC_DEF_ELE_AFFECTED" (string-join keys ", ") ")"))
    (piece-style-as-named! p "xhtConstraintStyle" "padding-left: 3px; padding-right: 3px; border: 1px maroon solid; font-weight: bold; color: #301212; background-color: #fdf4f4;")
    (set-piece-ref! p (string-append (ctx-core cx) "conformance-rules.html#constraints")))
  (define ss (extension-string e (extension-definition-url ext:structuredefinition-standards-status)))
  (when ss
    (define-values (display abbrev color) (standards-status ss))
    (styled-text! gc (string-append (phrase "STRUC_DEF_STAND_STATUS") display) abbrev (phrase "STRUC_DEF_BLACK") color
                  (string-append (ctx-core cx) "versions.html#std-process") #t))
  (cond
    [ext?
     (define t (first-type e))
     (cond
       [(and (= (length (types-of e)) 1) (pair? (lst t 'profile)))
        (define eurl (car (lst t 'profile)))
        (define ext-sd (resolve cx eurl))
        (cond
          [(not ext-sd)
           (cardinality-cell! cx e r used #f)
           (row-add-cell! r (text-cell #f #f (format "?gen-e1? ~a" (lst t 'profile)) #f #f))
           (description-cell! cx r e inh eurl root? #f)]
          [else
           (define ext-root (car (lst (ref ext-sd 'snapshot) 'element)))
           (set-piece-hint! (car (cell-pieces name-cell)) (phrase "STRUC_DEF_EX_URL" (str ext-sd 'url)))
           (cardinality-cell! cx e r used ext-root)
           (define value-defn (and (not walks-into?) (extension-value-definition ext-sd)))
           (if (and value-defn (not (equal? (str value-defn 'max) "0")))
               (types-cell! cx r value-defn root?)
               (row-add-cell! r (text-cell #f #f (string-append "(" (phrase "STRUC_DEF_COMPLEX") ")") #f #f)))
           (description-cell! cx r e ext-root (str ext-sd 'url) root? value-defn)])]
       [else
        (cardinality-cell! cx e r used #f)
        (if (equal? (str e 'max) "0") (row-add-cell! r (make-cell)) (types-cell! cx r e root?))
        (description-cell! cx r e inh #f root? #f)])]
    [else
     (if (and (equal? (str sd 'kind) (code:structure-definition-kind "logical")) (not (string-contains? (path-of e) ".")))
         (row-add-cell! r (make-cell))
         (cardinality-cell! cx e r used #f))
     (if (and (not (equal? (str e 'max) "0")) (not types-row?))
         (types-cell! cx r e root?)
         (row-add-cell! r (make-cell)))
     (description-cell! cx r e inh #f root? #f)])
  (when (and (ctx-diff? cx) (equal? (str sd 'derivation) (code:type-derivation-rule "constraint")))
    (other-changes! cx (last (row-cells r)) e)))

;; other-changes! : ctx Cell Element -> void   addOtherChanges: in the differential view, what the
;; element changes that the table does not show (its mappings, its documentation), each a link to its
;; definition. Its pieces are underived, so a prohibited element does not strike them through.
(define doc-keys '(definition comment requirements label meaningWhenMissing orderMeaning isModifierReason alias))
(define (other-changes! cx c e)
  (define changes
    (append (if (pair? (lst e 'mapping)) (list (phrase "STRUC_DEF_OTHER_CHANGES_MAPPINGS")) '())
            (if (for/or ([k (in-list doc-keys)]) (has? e k)) (list (phrase "STRUC_DEF_OTHER_CHANGES_DOCUMENTATION")) '())))
  (unless (null? changes)
    (define (underived p) (set-piece-underived?! p #t) (cell-add! c p))
    (unless (null? (cell-pieces c)) (underived (make-piece #:tag "br")))
    (underived (make-piece #:text (string-append (phrase "STRUC_DEF_OTHER_CHANGES") " ")))
    (for ([ch (in-list changes)] [i (in-naturals)])
      (unless (zero? i) (underived (make-piece #:text ", ")))
      (define p (make-piece #:ref (string-append (ctx-defs-file cx) "#" (or (str e 'id) "")) #:text ch
                            #:hint (phrase "STRUC_DEF_OTHER_CHANGES_HINT" ch)))
      (set-piece-style! p "background-color: black; color: white; border-radius: 3px; padding: 0px 3px; text-decoration: none")
      (underived p))))

(define (piece-style-as-named! p clss style)
  (unless (member clss (piece-classes p)) (set-piece-classes! p (append (piece-classes p) (list clss)))))

;; the obligation extension, and the name it had in the tools package before the extensions
;; package took it (no package here holds that older definition)
(define obligation-urls
  (list (extension-definition-url ext:obligation) "http://hl7.org/fhir/tools/StructureDefinition/obligation"))
(define (has-obligations? e) (for/or ([u (in-list obligation-urls)]) (has-extension? e u)))

(define (constraint-keys e)
  (remove-duplicates
   (append (for/list ([c (in-list (lst e 'constraint))] #:unless (base-key? (str c 'key))) (str c 'key))
           (for/list ([c (in-list (lst e 'condition))] #:unless (base-key? c)) c))))

(define (standards-status code)
  (match code
    [(code:standards-status "draft") (values "Draft" "D" "#efefef")]
    [(code:standards-status "normative") (values "Normative" "N" "#e6ffe6")]
    [(code:standards-status "trial-use") (values "Trial Use" "TU" "#fff5e6")]
    [(code:standards-status "informative") (values "Informative" "I" "#ffffe6")]
    [(code:standards-status "deprecated") (values "Deprecated" "XD" "#efefef")]
    [(code:standards-status "external") (values "External" "X" "#e6e6ff")]
    [_ (values code "?" "#efefef")]))

;; extension-value-definition : Profile -> Element|#f   getExtensionValueDefinition: the
;; Extension.value[x] of a simple extension
(define (extension-value-definition ext)
  (for/first ([x (in-list (lst (ref ext 'snapshot) 'element))]
              #:when (and (string-prefix? (path-of x) "Extension.value") (not (string-contains? (substring (path-of x) 10) "."))))
    x))

;; cardinality-cell! : ctx Element Row (boxof boolean) Element|#f -> void   genCardinality
(define (cardinality-cell! cx e r used fallback)
  ;; a bound the differential does not state is its snapshot element's, faded (SNAPSHOT_DERIVATION_EQUALS)
  (define inh ((ctx-pointer cx) e))
  (define min-inherited? (and (not (ref e 'min)) inh (ref inh 'min) #t))
  (define max-inherited? (and (not (str e 'max)) inh (str inh 'max) #t))
  (define min (or (ref e 'min) (and inh (ref inh 'min)) (and fallback (ref fallback 'min))))
  (define max (or (str e 'max) (and inh (str inh 'max)) (and fallback (str fallback 'max))))
  (when max (set-box! used (not (equal? max "0"))))
  (define c (text-cell #f #f #f #f #f))
  (row-add-cell! r c)
  (define (faded p inherited?) (when inherited? (piece-style-as! p 'de-emphasized)))
  (when (or min max)
    (faded (cell-add-text! c (if min (number->string min) "")) min-inherited?)
    (faded (cell-add-text! c "..") (and min-inherited? max-inherited?))
    (faded (cell-add-text! c (or max "")) max-inherited?)))

;; ---- types ----------------------------------------------------------------------------------------
;; split-canonical : string -> (values url version|#f)
(define (split-canonical u)
  (match (string-split u "|")
    [(list a b) (values a b)]
    [_ (values u #f)]))

;; types-cell! : ctx Row Element boolean -> void   genTypes
(define (types-cell! cx r e root?)
  (define sd (ctx-sd cx))
  (define c (make-cell))
  (row-add-cell! r c)
  (cond
    [(has? e 'contentReference)
     ;; getElementByName: a reference with a canonical before `#` names that definition's element
     (define cref (str e 'contentReference))
     (define hash-at (or (string-index cref #\#) 0))
     (define target (substring cref (add1 hash-at)))
     (define src-url (and (> hash-at 0) (substring cref 0 hash-at)))
     (define src (and src-url (resolve cx src-url)))
     (cell-add-text! c (string-append (phrase "STRUC_DEF_SEE") " "))
     (if (and src (not (equal? (str src 'url) (str sd 'url))))
         (cell-add! c (make-piece #:ref (and (web-path cx src-url) (string-append (web-path cx src-url) "#" target))
                                  #:text (format "~a (~a)" (tail target) (type-name src)) #:hint target))
         (cell-add! c (make-piece #:ref (string-append "#" target) #:text (tail target) #:hint target)))]
    [(null? (types-of e))
     (when root?
       (define base-url (str sd 'baseDefinition))
       (define bsd (and base-url (resolve cx base-url)))
       (when bsd
         (define v (if (string-contains? base-url "|")
                       (format "(~a)" (or (str bsd 'version) (cadr (string-split base-url "|"))))
                       ""))
         (define wp (web-path cx base-url))
         (cell-add! c (make-piece #:ref wp #:text (string-append (str bsd 'name) v)))))
     ;; in the differential view an element that states no type shows its snapshot element's, faded
     (define inh (and (not root?) ((ctx-pointer cx) e)))
     (when (and inh (pair? (types-of inh)))
       (type-pieces! cx c (types-of inh) #t))]
    [else (type-pieces! cx c (types-of e) #f)]))

;; type-pieces! : ctx Cell (listof TypeRef) boolean -> void   genTypes' loop over the types; an
;; inherited type's pieces are faded where the renderer asks checkForNoChange of them
(define (type-pieces! cx c types inherited?)
  (define (nc p) (when inherited? (piece-style-as! p 'de-emphasized)) p)
  (let ()
     (for ([t (in-list types)] [i (in-naturals)])
       (unless (zero? i) (nc (cell-add-text! c ", ")))
       (cond
         ;; TypeRefComponent.hasTarget: a reference type, targets or none
         [(member (type-code t) '("Reference" "canonical" "CodeableReference"))
          (cond
            [(pair? (lst t 'profile))
             (define u (car (lst t 'profile)))
             (define tsd (resolve cx u))
             (if tsd
                 (cell-add! c (make-piece #:ref (web-path cx u)
                                          #:text (if (string-contains? u "|") (format "~a(~a)" (str tsd 'name) (str tsd 'version)) (str tsd 'name))
                                          #:hint (present tsd)))
                 (cell-add! c (make-piece #:ref (string-append (ctx-core cx) "references.html") #:text (type-code t))))
             (type-profile-mark! cx c t 0)]
            [else (cell-add! c (make-piece #:ref (string-append (ctx-core cx) "references.html") #:text (type-code t)))])
          (cell-add-text! c "(")
          (for ([u (in-list (lst t 'targetProfile))] [j (in-naturals)])
            (unless (zero? j) (cell-add-text! c " | "))
            (target-link! cx c u nc))
          (cell-add-text! c ")")]
         [(and (pair? (lst t 'profile)) (or (not (equal? (type-code t) "Extension")) #t))
          (for ([p (in-list (lst t 'profile))] [j (in-naturals)])
            (unless (zero? j) (nc (cell-add-text! c ", ")))
            (define psd (resolve cx p))
            (cond
              [psd
               (define-values (u v) (split-canonical p))
               (cell-add! c (nc (make-piece #:ref (web-path cx p)
                                            #:text (if v (format "~a(~a)" (str psd 'name) (str psd 'version)) (str psd 'name))
                                            #:hint (type-code t))))]
              [else (cell-add! c (nc (make-piece #:ref "unknown.html" #:text "?pkp-2?" #:hint (type-code t))))])
            (type-profile-mark! cx c t j))]
         [else
          (define tc (type-code t))
          (cond
            [(regexp-match? #rx"^[a-z]+:" tc)
             (define tsd (resolve cx tc))
             (cell-add! c (nc (make-piece #:ref (web-path cx tc) #:text (if tsd (type-name tsd) tc))))]
            [(linked-type? cx tc)
             (cell-add! c (nc (make-piece #:ref (web-path cx (core-definition-url tc)) #:text tc)))]
            [else (nc (cell-add-text! c tc))])]))))

;; type-name : Profile -> string   getTypeName: a type's name (a logical model's type is its url)
(define (type-name sd)
  (define t (or (str sd 'type) ""))
  (if (regexp-match? #rx"^[a-z]+:" t) (or (str sd 'name) t) t))

(define (string-index s ch) (for/first ([c (in-string s)] [i (in-naturals)] #:when (char=? c ch)) i))
(define (present sd) (or (str sd 'title) (str sd 'name) ""))

;; target-link! : ctx Cell string -> void   genTargetLink
(define (target-link! cx c u [nc values])
  (define sd (resolve cx u))
  (cond
    [(core-definition-type u)
     (if sd
         (cell-add! c (nc (make-piece #:ref (web-path cx u) #:text (or (str sd 'title) (str sd 'name)))))
         (let ([rn (substring u 40)])
           (cell-add! c (nc (make-piece #:ref (web-path cx (core-definition-url rn)) #:text rn)))))]
    [(regexp-match? #rx"^[a-z]+:" u)
     (if sd
         (cell-add! c (nc (make-piece #:ref (web-path cx u)
                                      #:text (string-append (present sd) (if (string-contains? u "|") (format "(~a)" (str sd 'version)) "")))))
         (nc (cell-add-text! c u)))]
    [else (void)]))

;; abstract-core? : ctx string -> boolean   isAbstractBaseProfile
(define (abstract-core? cx u)
  (define sd (resolve cx u))
  (and sd (eq? (ref sd 'abstract) #t) (core-definition-type (or (str sd 'url) "")) #t))

;; linked-type? : ctx string -> boolean   the IG Publisher's hasLinkFor: a data type (an abstract
;; one too: BackboneElement), a resource that is not abstract, a logical model
(define (linked-type? cx code)
  (define sd (resolve cx (core-definition-url code)))
  (and sd (web-path cx (core-definition-url code))
       (match (str sd 'kind)
         ;; IGKnowledgeProvider.hasLinkFor: a data type or resource derived by specialization (not
         ;; Element and Resource, which derive from nothing), or a logical model
         [(or (code:structure-definition-kind "complex-type") (code:structure-definition-kind "primitive-type")
              (code:structure-definition-kind "resource"))
          (equal? (str sd 'derivation) (code:type-derivation-rule "specialization"))]
         [(code:structure-definition-kind "logical") #t]
         [_ #f])))

;; ---- the description -----------------------------------------------------------------------------
(define (br! c) (unless (null? (cell-pieces c)) (cell-add! c (make-piece #:tag "br"))))
(define (role-piece role #:tag [tag #f] #:ref [ref #f] #:text [text #f] #:hint [hint #f])
  (define p (make-piece #:tag tag #:ref ref #:text text #:hint hint))
  (set-piece-attrs! p (list (cons "class" role)))
  p)
(define (bold p) (piece-style-as! p 'bold))

;; description-cell! : ctx Row Element Element|#f string|#f boolean Element|#f -> void   generateDescription
(define (description-cell! cx r e fallback url root? value-defn)
  (define sd (ctx-sd cx))
  (define all-invariants? (ctx-all-invariants? cx))
  (define c (make-cell))
  (row-add-cell! r c)
  (cond
    [(and (string-suffix? (path-of e) "url") (fixed-value e))
     (cell-add! c (piece-style-as! (make-piece #:text (format "\"~a\"" (cdr (fixed-value e)))) 'dark-green))]
    [else
     (cond
       [(has? e 'short) (br! c) (let ([p (make-piece #:text (str e 'short))]) (set-piece-underived?! p #t) (cell-add! c p))]
       [(and fallback (has? fallback 'short))
        (br! c)
        (let ([p (piece-style-as! (make-piece #:text (str fallback 'short)) 'de-emphasized)]) (set-piece-underived?! p #t) (cell-add! c p))])
     (when url
       (br! c)
       (cell-add! c (bold (make-piece #:text (string-append (phrase "GENERAL_URL") ": "))))
       (cell-add! c (make-piece #:ref (web-path cx url) #:text url)))
     (when (has? e 'slicing)
       (br! c)
       (cell-add! c (bold (make-piece #:text (string-append (phrase "STRUC_DEF_SLICE") ": "))))
       (cell-add-text! c (describe-slice (ref e 'slicing))))
     (when (equal? (type-summary e) "Narrative")
       (br! c)
       (cell-add! c (bold (make-piece #:text "This profile does not constrain the narrative in regard to content, language, or traceability to data elements"))))
     (when (and root? (equal? (str sd 'kind) (code:structure-definition-kind "logical")))
       (match (can-be-target? sd)
         [#t (br! c) (cell-add! c (bold (make-piece #:text (phrase "STRUC_DEF_CAN_TARGET"))))]
         [#f (br! c) (cell-add! c (bold (make-piece #:text (phrase "STRUC_DEF_NOT_MARK"))))]
         [_ (void)]))
     (define binding (if (and value-defn (has? value-defn 'binding)) (ref value-defn 'binding) (ref e 'binding)))
     (when (and binding (hash? binding) (positive? (hash-count binding)))
       (binding-pieces! cx c binding))
     (define first? #t)
     (for ([inv (in-list (lst e 'constraint))])
       (when (or (not (has? inv 'source)) (equal? (str inv 'source) (str sd 'url))
                 (and all-invariants?
                      (not (abstract-core? cx (str inv 'source)))
                      (not (member (str inv 'source) (list (core-definition-url "Extension") (core-definition-url "Element"))))))
         (cond [first? (br-role! c "constraint") (cell-add! c (role-piece "constraint" #:text "Constraints: ")) (set! first? #f)]
               [else (cell-add! c (role-piece "constraint" #:text ", "))])
         (cell-add! c (bold (role-piece "constraint" #:text (str inv 'key) #:hint (str inv 'human))))))
     (when (or (equal? (str (ref e 'base) 'max) "*") (equal? (str e 'max) "*"))
       (br! c)
       (when (has? e 'orderMeaning) (cell-add-text! c (phrase "STRUC_DEF_REPEAT_ELE" (str e 'orderMeaning)))))
     (for ([k (in-list '(minValue maxValue))] [label (in-list '("STRUC_DEF_MIN_VALUE" "STRUC_DEF_MAX_VALUE"))])
       (define v (prefixed-value e k))
       (when v
         (br! c)
         (cell-add! c (bold (make-piece #:text (string-append (phrase label) ": "))))
         (cell-add! c (piece-style-as! (make-piece #:text (range-summary (cdr v))) 'dark-green))))
     (define fp (or (fixed-value e) (pattern-value e)))
     (cond
       [fp (fixed-or-pattern! cx c e fp)]
       [else
        (for ([ex (in-list (lst e 'example))])
          (define v (prefixed-value ex 'value))
          (br! c)
          (cell-add! c (bold (make-piece #:text (string-append (phrase "GENERAL_EXAMPLE") " " (or (str ex 'label) "") ": "))))
          (cell-add! c (piece-style-as! (make-piece #:text (if v (build-json cx (car v) (cdr v)) "")) 'dark-green)))])
     (obligations-table! cx c (append (filter obligation? (lst e 'extension))
                                      (if (string-contains? (path-of e) ".") '() (filter obligation? (lst sd 'extension)))))
     (when (and (ref e 'maxLength) (not (eqv? (ref e 'maxLength) 0)))
       (br! c)
       (cell-add! c (bold (make-piece #:text (phrase "GENERAL_MAX_LENGTH"))))
       (cell-add! c (piece-style-as! (make-piece #:text (number->string (ref e 'maxLength))) 'dark-green)))])
  (define notes (if (has? e 'slicing) (slicing-notes cx e) '()))
  (unless (null? notes)
    (br! c)
    (cell-add! c (bold (make-piece #:text (string-append (phrase "STRUC_DEF_SLICING_NOTE") ": "))))
    (cell-add-text! c (string-join notes " ")))
  c)

;; slicing-notes : ctx Element -> (listof string)   slicingNotes: the slicer's rules apply to every
;; slice; type slices with nothing new are not shown
(define (slicing-notes cx slicer)
  (append (if (slicer-has-rules? cx slicer) (list (phrase "STRUC_DEF_SLICER_RULES_APPLY")) '())
          (if (implied-type-slices? cx slicer) (list (phrase "STRUC_DEF_IMPLIED_SLICES_NOT_SHOWN")) '())))

(define (type-slicing? slicer)
  (for/or ([d (in-list (lst (ref slicer 'slicing) 'discriminator))])
    (and (equal? (str d 'type) (code:discriminator-type "type")) (equal? (str d 'path) "$this"))))

;; slicer-has-rules? : ctx Element -> boolean   slicerHasRules: the profile, or a profile it is built
;; on, constrains a child of the slicer or says more of the slicer than its slicing and words
(define slicer-ignored '(id extension modifierExtension path sliceName sliceIsConstraining label code slicing
                          short definition comment requirements alias mapping min max))
(define (slicer-has-rules? cx slicer)
  (define id (str slicer 'id))
  (define typed? (type-slicing? slicer))
  (and id
       (let loop ([sd (ctx-sd cx)] [done '()])
         (and sd (equal? (str sd 'derivation) (code:type-derivation-rule "constraint")) (not (member (str sd 'url) done))
              (or (for/or ([ed (in-list (lst (ref sd 'differential) 'element))] #:when (str ed 'id))
                    (or (string-prefix? (str ed 'id) (string-append id "."))
                        (and (equal? (str ed 'id) id)
                             (for/or ([(k v) (in-hash ed)])
                               (and (not (memq k slicer-ignored)) (not (and typed? (eq? k 'type)))
                                    (not (null? v)) (not (equal? v (hasheq))))))))
                  (loop (and (str sd 'baseDefinition) (resolve cx (str sd 'baseDefinition))) (cons (str sd 'url) done)))))))

;; implied-type-slices? : ctx Element -> boolean   hasImpliedTypeSlices
(define (implied-type-slices? cx slicer)
  (define prefix (string-append (or (str slicer 'id) "") ":"))
  (and (str slicer 'id)
       (for/or ([ed (in-list (lst (ref (ctx-sd cx) 'snapshot) 'element))])
         (define id (or (str ed 'id) ""))
         (and (string-prefix? id prefix) (not (string-contains? (substring id (string-length prefix)) "."))
              (has-extension? ed (extension-definition-url ext:implied-type-slice))))))

(define (obligation? x) (member (str x 'url) obligation-urls))

;; resolve-code : ctx string string -> (values link hint)   DataRenderer.resolveCode: a code's page
;; (its code system's page and the code's anchor) and "system: display"
(define (resolve-code cx system code)
  (define cs (resolve cx system))
  (define concept
    (and cs (let loop ([cs (lst cs 'concept)])
              (for/or ([c (in-list cs)]) (if (equal? (str c 'code) code) c (loop (lst c 'concept)))))))
  (define display (or (and concept (str concept 'display)) code))
  (define link (and cs (web-path cx system) (string-append (web-path cx system) "#" (str cs 'id) "-" code)))
  (values link (string-append (if cs (present cs) system) ": " display) (and cs #t)))

;; obligations-table! : ctx Cell (listof Extension) -> void   ObligationsRenderer.renderTable into a
;; cell: each obligation's codes and actors (documentation, element ids, usage and filters when any
;; has them)
(define (obligations-table! cx c exts)
  (unless (null? exts)
    (define p (role-piece "obligation" #:tag "table"))
    (set-piece-attrs! p (list (cons "class" "obligation grid")))
    (set-piece-children! p (obligation-rows cx exts))
    (cell-add! c p)))

;; obligation-rows : ctx (listof Extension) -> (listof Node)   renderTable's header and a row each
(define (obligation-rows cx exts)
  (cond
   [(null? exts) '()]
   [else
    (define (subs x name) (for/list ([y (in-list (lst x 'extension))] #:when (equal? (str y 'url) name)) (ext-value y)))
    (define (sub x name) (let ([v (subs x name)]) (and (pair? v) (car v))))
    ;; an obligation's source: the definition a snapshot read it from, when not this profile
    (define here (let ([sd (ctx-sd cx)]) (if (str sd 'version) (string-append (str sd 'url) "|" (str sd 'version)) (str sd 'url))))
    (define (source-of x)
      (define s (sub x (extension-definition-url ext:snapshot-source)))
      (and s (not (equal? s here)) s))
    (define obs (for/list ([x (in-list exts)])
                  (hash 'codes (subs x "code") 'actors (subs x "actor") 'doco (sub x "shortDoco")
                        'filter (sub x "filter") 'eids (subs x "elementId") 'source (source-of x))))
    (define (any? k) (for/or ([o (in-list obs)]) (let ([v (hash-ref o k)]) (and v (not (null? v))))))
    (define has-actor? (any? 'actors)) (define has-eid? (any? 'eids))
    (define has-doco? (any? 'doco)) (define has-filter? (any? 'filter)) (define has-source? (any? 'source))
    (define (td . kids) (el "td" (list (cons "style" "font-size: 11px")) kids))
    (define (head key) (td (el "b" '() (list (txt (phrase key))))))
    (define header
      (el "tr" '() (append (list (head "GENERAL_OBLIG"))
                           (if has-actor? (list (head "OBLIG_ACT")) '())
                           (if has-eid? (list (head "OBLIG_ELE")) '())
                           (if has-doco? (list (head "GENERAL_DOCUMENTATION")) '())
                           (if has-filter? (list (head "GENERAL_FILTER")) '())
                           (if has-source? (list (head "GENERAL_SOURCE")) '()))))
    (define (codes-nodes codes) (obligation-code-nodes cx codes))
    (define rows
      (for/list ([o (in-list obs)])
        (el "tr" '()
            (append
             (list (apply td (codes-nodes (hash-ref o 'codes)))
                   (el "td" (list (cons "style" "font-size: 11px") (cons "class" "unchangedStyle"))
                       (add-between
                        (for/list ([a (in-list (hash-ref o 'actors))])
                          (define ad (resolve cx a))
                          (if ad (el "a" (list (cons "href" (web-path cx a))) (list (txt (present ad)))) (txt a)))
                        (el "br" '() '()))))
             (if has-eid? (list (apply td (add-between (for/list ([e (in-list (hash-ref o 'eids))]) (el "code" '() (list (txt (substring e (add1 (or (string-index e #\.) -1))))))) (txt ", ")))) '())
             (if has-doco? (list (if (hash-ref o 'doco) (td (txt (hash-ref o 'doco))) (td))) '())
             (if has-filter? (list (if (hash-ref o 'filter) (td (el "code" '() (list (txt (hash-ref o 'filter))))) (td))) '())
             (if has-source?
                 (list (match (hash-ref o 'source)
                         [#f (td)]
                         [u (let ([d (resolve cx u)])
                              (td (txt "from ") (if d (el "a" (list (cons "href" (web-path cx u))) (list (txt (present d))))
                                                    (el "code" '() (list (txt u))))))]))
                 '())))))
    (cons header rows)]))

;; obligation-code-nodes : ctx (listof string) -> (listof Node)   ObligationsRenderer.renderCodes: each
;; code (its conformance verb in capitals), linked to its concept in the obligation code system
(define (obligation-code-nodes cx codes)
  (if (null? codes)
      (list (el "span" (list (cons "title" "No Obligation Code?")) (list (txt "??"))))
      (append*
       (for/list ([code (in-list codes)] [i (in-naturals)])
         (define m (regexp-match #rx"^([^:]*):(.*)$" code))
         (define lead (if m (list (el "b" '() (list (txt (string-upcase (cadr m))))) (txt ":")) '()))
         (define cd (if m (caddr m) code))
         (define-values (link hint found?)
           (let-values ([(l h f) (resolve-code cx "http://hl7.org/fhir/CodeSystem/obligation" cd)])
             (if f (values l h f) (resolve-code cx "http://hl7.org/fhir/tools/CodeSystem/obligation" cd))))
         (define shown (string-replace (string-replace cd "will-" "") "can-" ""))
         (append (if (zero? i) '() (list (txt " & "))) lead
                 (list (if link
                           (el "a" (list (cons "href" link) (cons "title" hint)) (list (txt shown)))
                           (el "span" (list (cons "title" hint)) (list (txt shown))))))))))

(define (br-role! c role)
  (unless (null? (cell-pieces c)) (cell-add! c (role-piece role #:tag "br"))))

(define (type-summary e) (string-join (map type-code (types-of e)) " | "))

(define (fixed-value e)
  (for/first ([(k v) (in-hash e)] #:when (string-prefix? (symbol->string k) "fixed")) (cons k v)))
(define (pattern-value e)
  (for/first ([(k v) (in-hash e)] #:when (string-prefix? (symbol->string k) "pattern")) (cons k v)))

(define (describe-slice s)
  (phrase "SD_SLICING_INFO"
          (if (eq? (ref s 'ordered) #t) (phrase "STRUC_DEF_ORDERED") (phrase "STRUC_DEF_UNORDERED"))
          (match (str s 'rules)
            [(code:resource-slicing-rules "closed") (phrase "STRUC_DEF_CLOSED")]
            [(code:resource-slicing-rules "open") (phrase "STRUC_DEF_OPEN")]
            [(code:resource-slicing-rules "openAtEnd") (phrase "STRUC_DEF_OPEN_END")] [#f (phrase "STRUC_DEF_UNSPECIFIED")] [_ "?gen-sr?"])
          (string-join (for/list ([d (in-list (lst s 'discriminator))])
                         (format "~a:~a" (or (str d 'type) "??") (str d 'path)))
                       ", ")))

;; resolve-binding : ctx string -> (values url|#f display uri|#f external?)   the IG Publisher's
;; IGKnowledgeProvider.resolveBinding for a value set's canonical; a value set the definitions do not
;; hold may be one a terminology server answered (`ctx-fetched-value-set`: the resource and its page
;; there), which is external
(define (resolve-binding cx ref)
  (define fetched (and (not (resolve cx ref)) ((ctx-fetched-value-set cx) (canonical-url ref))))
  (define vs (or (resolve cx ref) (and fetched (car fetched))))
  (define (path-of-vs) (if fetched (cdr fetched) (web-path cx ref)))
  (define-values (u v) (split-canonical ref))
  (cond
    [(string-prefix? ref "http://hl7.org/fhir/ValueSet/")
     (if vs
         (values (path-of-vs) (str vs 'name) (str vs 'url) (and fetched #t))
         (values #f (string-append (substring u 29) " (??)") #f #f))]
    [vs
     (values (path-of-vs)
             (cond [v (format "~a (~a)" (str vs 'name) (str vs 'version))]
                   [(path-of-vs) (present vs)]
                   [else (str vs 'name)])
             (str vs 'url)
             (and fetched #t))]
    [(string-prefix? ref "http://cts.nlm.nih.gov/fhir/ValueSet/")
     (define oid (substring ref 37))
     (values (format "https://vsac.nlm.nih.gov/valueset/~a/expansion" oid) (string-append "VSAC " oid) ref #t)]
    [(regexp-match? #rx"^https?://" ref) (values ref ref #f #f)]
    [else (values #f ref #f #f)]))

;; binding-pieces! : ctx Cell hash -> void
(define (binding-pieces! cx c b)
  (br-role! c "binding")
  (define vs (str b 'valueSet))
  (cond
    [(not vs) (cell-add! c (bold (role-piece "binding" #:text (string-append (phrase "GENERAL_BINDING_NO_VS_1") ": "))))]
    [else
     (define-values (url display uri external?) (resolve-binding cx vs))
     (cell-add! c (bold (role-piece "binding" #:text (string-append (phrase "GENERAL_BINDING") ": "))))
     (define p (role-piece "binding" #:ref url #:text display #:hint uri))
     ;; checkAddExternalFlag
     (when external? (set-piece-tag-img! p "external.png"))
     (cell-add! c p)])
  (when (str b 'strength)
    (define s (str b 'strength))
    (cell-add! c (role-piece "binding" #:text " ("))
    (cell-add! c (role-piece "binding" #:ref (string-append (ctx-core cx) "terminologies.html#" s) #:text s
                             #:hint (strength-definition cx s)))
    (cell-add! c (role-piece "binding" #:text ")")))
  (define d (str b 'description))
  (define simple? (and d (not (string-contains? d "\n"))))
  (cond
    [(not vs)
     (cell-add! c (role-piece "binding" #:text ": "))
     (for ([p (in-list (markdown-pieces (if simple? d (phrase "GENERAL_BINDING_NO_DESC"))))])
       (cell-add! c (with-role p "binding")))]
    [simple?
     (cell-add! c (role-piece "binding" #:text ": "))
     (for ([p (in-list (markdown-pieces d))]) (cell-add! c (with-role p "binding")))])
  (additional-bindings! cx c b))

;; with-role : Piece string -> Piece
(define (with-role p role) (set-piece-attrs! p (list (cons "class" role))) p)

;; markdown-pieces : string -> (listof Piece)   Cell.addMarkdownNoParaWithRole without the role:
;; the CommonMark document as htmlToParagraphPieces reads its html back — each top-level block
;; after the first after two breaks, a paragraph as its inlines (addNode: text, a link with its
;; text, em and strong as bold, code), trailing breaks dropped. Adjacent text, escaped inline html
;; and soft breaks are one text, as the parsed html holds them.
(define (markdown-pieces md)
  (define (all-text n)
    (if (memq (node-kind n) '(text code html-inline)) (or (node-literal n) "")
        (if (memq (node-kind n) '(soft-line-break hard-line-break)) "\n"
            (apply string-append (map all-text (children n))))))
  (define (inline-pieces ns)
    (let loop ([ns ns] [run #f] [acc '()])
      (define (flush) (if run (cons (make-piece #:text run) acc) acc))
      (cond
        [(null? ns) (reverse (flush))]
        [else
         (define n (car ns))
         (case (node-kind n)
           [(text html-inline soft-line-break)
            (define t (if (eq? (node-kind n) 'soft-line-break) "\n" (or (node-literal n) "")))
            (loop (cdr ns) (string-append (or run "") t) acc)]
           [(link) (loop (cdr ns) #f (cons (make-piece #:ref (prop n 'destination) #:text (all-text n)
                                                       #:hint (prop n 'title))
                                           (flush)))]
           [(emphasis strong-emphasis)
            (loop (cdr ns) #f (cons (piece-style-as! (make-piece #:text (all-text n)) 'bold) (flush)))]
           [(code) (loop (cdr ns) #f (cons (piece-style-as! (make-piece #:text (all-text n)) 'code) (flush)))]
           [(hard-line-break) (loop (cdr ns) #f (cons (make-piece #:tag "br") (flush)))]
           [else (loop (cdr ns) (string-append (or run "") (all-text n)) acc)])])))
  (define blocks (children (commonmark-safe-document md)))
  (define pieces
    (append*
     (for/list ([b (in-list blocks)] [i (in-naturals)])
       (append (if (zero? i) '() (list (make-piece #:tag "br") (make-piece #:tag "br")))
               (if (eq? (node-kind b) 'paragraph)
                   (inline-pieces (children b))
                   (list (make-piece #:text (all-text b))))))))
  (let trim ([ps (reverse pieces)])
    (if (and (pair? ps) (equal? (piece-tag (car ps)) "br")) (trim (cdr ps)) (reverse ps))))

;; additional-bindings! : ctx Cell hash -> void   AdditionalBindingsRenderer.render into a cell: the
;; binding's max and min value sets and its additional bindings, as a table
(define max-vs-url (extension-definition-url ext:elementdefinition-maxValueSet))
(define min-vs-url (extension-definition-url ext:elementdefinition-minValueSet))
(define additional-url (extension-definition-url ext:additional-binding))
(define (ext-value x) (for/or ([(k v) (in-hash x)] #:when (string-prefix? (symbol->string k) "value")) v))
(define (sub-ext x name) (for/or ([y (in-list (lst x 'extension))] #:when (equal? (str y 'url) name)) (ext-value y)))
(define (additional-bindings! cx c b)
  (define rows (additional-binding-rows cx b))
  (unless (null? rows)
    (define p (role-piece "binding" #:tag "table"))
    (set-piece-attrs! p (list (cons "class" "binding grid")))
    (set-piece-children! p rows)
    (cell-add! c p)))

;; additional-binding-rows : ctx hash [#:full-doco (string -> (listof Node))] -> (listof Node)   render's header and
;; a row a binding, or none; with #:full-doco, render(…, fullDoco=true): the any/all column always,
;; and each binding's documentation as the procedure reads it
(define (additional-binding-rows cx b #:full-doco [full-doco #f])
  (define bindings
    (for*/list ([x (in-list (lst b 'extension))]
                [one (in-value
                      (match (str x 'url)
                        [(== max-vs-url) (list (code:additional-binding-purpose "maximum") (ext-value x) #f #f #f)]
                        [(== min-vs-url) (list (code:additional-binding-purpose "minimum") (ext-value x) #f #f #f)]
                        [(== additional-url) (list (sub-ext x "purpose") (sub-ext x "valueSet")
                                                   (sub-ext x (if full-doco "documentation" "shortDoco"))
                                                   (equal? (sub-ext x "scope") "any") #f)]
                        [_ #f]))]
                #:when one)
      one))
  (cond
   [(null? bindings) '()]
   [else
    (define doco? (for/or ([x (in-list bindings)]) (and (caddr x) #t)))
    (define any? (or (and full-doco #t) (for/or ([x (in-list bindings)]) (cadddr x))))
    (define (td . kids) (el "td" (list (cons "style" "font-size: 11px")) kids))
    (define head
      (el "tr" '() (append (list (td (el "b" '() (list (el "a" (list (cons "href" "http://hl7.org/fhir/tools/StructureDefinition-additional-binding.html"))
                                                             (list (txt (phrase "ADD_BIND_ADD_BIND")))))))
                                 (td (el "b" '() (list (txt (phrase "GENERAL_PURPOSE"))))))
                           (if any? (list (td (el "b" '() (list (txt (phrase "ADD_BIND_ANY")))))) '())
                           (if doco? (list (td (el "b" '() (list (txt (phrase "GENERAL_DOCUMENTATION")))))) '()))))
    (define rows
      (for/list ([x (in-list bindings)])
        (define-values (url display uri external?) (resolve-binding cx (cadr x)))
        (el "tr" '()
            (append
             (list (td (if url
                           (el "a" (append (list (cons "href" url)) (if uri (list (cons "title" uri)) '())) (list (txt display)))
                           (el "span" (list (cons "title" (cadr x))) (list (txt display)))))
                   (td (purpose-node (ctx-core cx) (car x))))
             (if any? (list (td (txt (phrase (if (cadddr x) "ADD_BIND_ANY_REP" "ADD_BIND_ALL_REP"))))) '())
             ;; the documentation as innerHTML: parsed inside a div, which stays
             (if doco? (list (cond [(not (caddr x)) (td)]
                                   [full-doco (apply td (full-doco (caddr x)))]
                                   [else (td (el "div" '() (list (txt (caddr x)))))]))
                 '())))))
    (cons head rows)]))

;; purpose-node : string string -> Node   renderPurpose, as an R4 guide writes it
(define (purpose-node core purpose)
  (define (a href title text) (el "a" (list (cons "href" href) (cons "title" title)) (list (txt text))))
  (define (span title text) (el "span" (list (cons "title" title)) (list (txt text))))
  (match purpose
    [(code:additional-binding-purpose "maximum") (a (string-append core "extension-elementdefinition-maxvalueset.html") (phrase "ADD_BIND_EXT_PREF") (phrase "ADD_BIND_MAX"))]
    [(code:additional-binding-purpose "minimum") (a (string-append core "extension-elementdefinition-minvalueset.html") (phrase "GENERAL_BIND_MIN_ALLOW") (phrase "ADD_BIND_MIN"))]
    [(code:binding-strength "required") (a (string-append core "terminologies.html#strength") (phrase "ADD_BIND_VALID_REQ") (phrase "ADD_BIND_REQ_BIND"))]
    [(code:binding-strength "extensible") (a (string-append core "terminologies.html#strength") (phrase "ADD_BIND_VALID_EXT") (phrase "ADD_BIND_EX_BIND"))]
    [(code:binding-strength "preferred") (a (string-append core "terminologies.html#strength") (phrase "ADD_BIND_RECOM_VALUE_SET") (phrase "ADD_BIND_PREF_BIND"))]
    [(code:additional-binding-purpose "current") (span (phrase "ADD_BIND_NEW_REC") (phrase "ADD_BIND_CURR_BIND"))]
    [(code:additional-binding-purpose "ui") (span (phrase "ADD_BIND_GIVEN_CONT") (phrase "ADD_BIND_UI"))]
    [(code:additional-binding-purpose "starter") (span (phrase "ADD_BIND_DESIG_SYS") (phrase "GENERAL_STARTER"))]
    [(code:additional-binding-purpose "component") (span (phrase "ADD_BIND_VALUE_COMP") (phrase "GENERAL_COMPONENT"))]
    [_ (span (phrase "ADD_BIND_UNKNOWN_PUR") (or purpose ""))]))

;; strength-definition : ctx code -> string   BindingStrength.getDefinition: the code's definition
;; in the binding-strength code system the definitions hold
(define (strength-definition cx s)
  (define cs (resolve cx (car (code-set-systems codes:binding-strength))))
  (or (and cs (for/or ([k (in-list (lst cs 'concept))]) (and (equal? (str k 'code) s) (str k 'definition)))) ""))

;; type-profile-mark! : ctx Cell TypeRef index -> void   addTypeProfileMark(typeProfileMark): how
;; much of a type profile's root the snapshot applied here, as the type-profile-constraints mark on
;; the profile says ("full" says nothing; no mark is "unmarked")
(define (type-profile-mark! cx c t i)
  (define under (let ([ps (lst t '_profile)]) (and (< i (length ps)) (list-ref ps i))))
  (define mark (and (hash? under) (extension-value under ext:type-profile-constraints)))
  (define kind
    (cond [(or (ctx-diff? cx) (equal? (type-code t) "Extension")) #f]
          [(equal? mark (code:type-profile-constraints "full")) #f]
          [(member mark (list (code:type-profile-constraints "partial") (code:type-profile-constraints "none"))) mark]
          [else 'unmarked]))
  (when kind
    (define hint (phrase (match kind
                           [(code:type-profile-constraints "partial") "STRUC_DEF_TP_PARTIAL"]
                           [(code:type-profile-constraints "none") "STRUC_DEF_TP_NONE"]
                           [_ "STRUC_DEF_TP_UNMARKED"])))
    (cell-add-text! c " ")
    (define img (make-piece #:tag "img" #:hint hint))
    (set-piece-attrs! img (list (cons "src" (if (equal? kind (code:type-profile-constraints "partial"))
                                                 "icon-tp-partial.svg" "icon-tp-none.svg"))
                                (cons "alt" hint) (cons "aria-label" hint)))
    (piece-style-as! img 'baseline)
    (cell-add! c img)))

;; can-be-target? : SD -> boolean|'unknown   checkCanBeTarget: whether a logical model's instances
;; may be the target of a reference — its logical-target extension's boolean, else whether its type
;; characteristics say can-be-target, else nothing said
(define (can-be-target? sd)
  ;; the values, not extension-value: a false would read as none
  (define lt (extension-values sd ext:logical-target))
  (define tcs (extension-values sd ext:structuredefinition-type-characteristics))
  (cond
    [(and (pair? lt) (boolean? (car lt))) (car lt)]
    [(pair? tcs) (and (member (code:type-characteristics-code "can-be-target") tcs) #t)]
    [else 'unknown]))

;; fixed-or-pattern! : ctx Cell Element (cons symbol any) -> void   addFixedOrPattern
(define (fixed-or-pattern! cx c e kv)
  (define fixed? (string-prefix? (symbol->string (car kv)) "fixed"))
  (br! c)
  (cell-add! c (bold (make-piece #:ref (if fixed? #f (string-append (ctx-core cx) "elementdefinition-definitions.html#ElementDefinition.pattern_x_"))
                                 #:text (string-append (phrase (if fixed? "STRUC_DEF_FIXED" "STRUC_DEF_REQ_PATT")) ": "))))
  (define v (cdr kv))
  (cond
    [(or (string? v) (number? v) (boolean? v))
     (define s (cond [(string? v) v] [(boolean? v) (if v "true" "false")] [else (number->string v)]))
     (cell-add! c (piece-style-as! (make-piece #:text s) 'dark-green))
     (cell-add-text! c (string-append " " (phrase (if fixed? "STRUC_DEF_NO_EXT_ALLOWED" "STRUC_DEF_EXT_ALLOWED"))))]
    [else
     ;; the pre in a div that is not pretty printed
     (define type (value-type cx (car kv)))
     (define p (make-piece))
     (set-piece-children! p (list (not-pretty (el "div" '() (list (el "pre" (list (cons "class" "json"))
                                                         (list (el "code" '() (json-nodes cx (ordered-json cx type v))))))))))
     (cell-add! c p)]))

;; prefixed-value : hash symbol -> (cons symbol any)|#f   a choice element's key and value
(define (prefixed-value h stem)
  (define st (symbol->string stem))
  (for/first ([(k v) (in-hash h)]
              #:when (let ([ks (symbol->string k)])
                       (and (> (string-length ks) (string-length st)) (string-prefix? ks st)
                            (char-upper-case? (string-ref ks (string-length st))))))
    (cons k v)))

;; UCUM's code system, as FHIR's Quantity names it in prose
(define ucum-system "http://unitsofmeasure.org")

;; range-summary : jsexpr -> string   summariseRangeValue: a primitive as it is, a Quantity as
;; "value unit (code)"
(define (range-summary v)
  (cond
    [(hash? v)
     (define code (or (str v 'code) ""))
     (define ucum? (or (not (str v 'system)) (equal? (str v 'system) ucum-system)))
     (string-append (or (str v 'comparator) "") (json-scalar (ref v 'value))
                    (cond [(str v 'unit)
                           (string-append " " (str v 'unit)
                                          (if (and (str v 'code) (not (and ucum? (equal? code (str v 'unit)))))
                                              (format " (~a)" (if ucum? code (string-append (str v 'system) "|" code)))
                                              ""))]
                          [(str v 'code) (string-append " " (if ucum? code (string-append (str v 'system) "|" code)))]
                          [else ""]))]
    [else (json-scalar v)]))

(define (json-scalar v)
  (cond [(string? v) v] [(eq? v #t) "true"] [(eq? v #f) "false"] [(number? v) (number->string v)] [else ""]))

;; build-json : ctx symbol jsexpr -> string   buildJson: a primitive as its text, anything else
;; as compact JSON in its type's order
(define (build-json cx k v)
  (if (hash? v)
      (compact-json (ordered-json cx (value-type cx (string->symbol (regexp-replace #rx"^value" (symbol->string k) "fixed"))) v))
      (json-scalar v)))

;; compact-json : OrderedJson -> string   JsonParser's compact form
(define (compact-json j)
  (match j
    [(cons 'object props)
     (string-append "{" (string-join (for/list ([p (in-list props)])
                                       (string-append "\"" (car p) "\":" (compact-json (cdr p))))
                                     ",") "}")]
    [(cons 'array items) (string-append "[" (string-join (map compact-json items) ",") "]")]
    [(? string? s) (string-append "\"" (escape-json s) "\"")]
    ['null "null"] [#t "true"] [#f "false"]
    [n (number->string n)]))

;; value-type : ctx symbol -> string   the type a fixed[x] or pattern[x] key names (a primitive's
;; code starts in lower case)
(define (value-type cx k)
  (define t (regexp-replace #rx"^(fixed|pattern)" (symbol->string k) ""))
  (define lower (string-append (string-downcase (substring t 0 1)) (substring t 1)))
  (if (primitive? cx lower) lower t))

;; An OrderedJson is one of: (cons 'object (listof (cons string OrderedJson))) | (cons 'array
;; (listof OrderedJson)) | string | number | boolean | 'null — a value in the order the type's
;; definition writes its elements (JsonParser.composeString)

;; ordered-json : ctx string|#f jsexpr -> OrderedJson   a value of a type (#f: unknown) in its
;; definition's order; a key the definition does not name comes after, by name
(define (ordered-json cx type v)
  (cond
    [(hash? v)
     (define sd (and type (resolve cx (core-definition-url type))))
     (ordered-object cx sd (and sd (str sd 'type)) v)]
    [(list? v) (cons 'array (for/list ([x (in-list v)]) (ordered-json cx type x)))]
    [(eq? v (json-null)) 'null]
    [else v]))

;; ordered-object : ctx SD|#f string|#f hash -> OrderedJson   an object at a path of an SD
(define (ordered-object cx sd path v)
  (define children
    (if sd
        (for/list ([e (in-list (lst (ref sd 'snapshot) 'element))]
                   #:when (let ([p (str e 'path)])
                            (and p path (string-prefix? p (string-append path "."))
                                 (not (string-contains? (substring p (add1 (string-length path))) ".")))))
          e)
        '()))
  (define named
    (append*
     (for/list ([e (in-list children)])
       (define name (last (string-split (str e 'path) ".")))
       (define types (for/list ([t (in-list (lst e 'type))]) (str t 'code)))
       (define (child key t)
         (define x (hash-ref v key))
         (define backbone? (member t '("BackboneElement" "Element")))
         (cons (symbol->string key)
               (if backbone?
                   (if (list? x)
                       (cons 'array (for/list ([y (in-list x)]) (ordered-object cx sd (str e 'path) y)))
                       (ordered-object cx sd (str e 'path) x))
                   (ordered-json cx t x))))
       (define (with-sibling key t)
         (define under (string->symbol (string-append "_" (symbol->string key))))
         (append (if (hash-has-key? v key) (list (child key t)) '())
                 (if (hash-has-key? v under) (list (cons (symbol->string under) (ordered-json cx "Element" (hash-ref v under)))) '())))
       (if (string-suffix? name "[x]")
           (let ([stem (substring name 0 (- (string-length name) 3))])
             (append*
              (for/list ([t (in-list types)])
                (with-sibling (string->symbol (string-append stem (string-upcase (substring t 0 1)) (substring t 1))) t))))
           (with-sibling (string->symbol name) (and (pair? types) (car types)))))))
  (define seen (for/hash ([kv (in-list named)]) (values (car kv) #t)))
  (define rest
    (for/list ([k (in-list (sort (hash-keys v) symbol<?))] #:unless (hash-ref seen (symbol->string k) #f))
      (cons (symbol->string k) (ordered-json cx #f (hash-ref v k)))))
  (cons 'object (append named rest)))

;; json-nodes : ctx OrderedJson -> (listof Node)   renderJson: two spaces a level, a code with no
;; display titled with its display when the terminology knows it
(define (json-nodes cx j)
  (define out '())
  (define (tx! s) (set! out (cons (txt s) out)))
  (define (walk j indent parent name)
    (match j
      [(cons 'object props)
       (tx! "{")
       (for ([p (in-list props)] [i (in-naturals)])
         (tx! (string-append (if (zero? i) "\n" ",\n") indent "  \"" (car p) "\" : "))
         (walk (cdr p) (string-append indent "  ") props (car p)))
       (tx! (if (null? props) "}" (string-append "\n" indent "}")))]
      [(cons 'array items)
       (tx! "[")
       (for ([x (in-list items)] [i (in-naturals)])
         (tx! (string-append (if (zero? i) "\n" ",\n") indent "  "))
         (walk x (string-append indent "  ") parent name))
       (tx! (if (null? items) "]" (string-append "\n" indent "]")))]
      [(? string? s)
       (define q (string-append "\"" (escape-json s) "\""))
       (define display (and (equal? name "code") parent (code-display cx parent)))
       (if display
           (set! out (cons (el "span" (list (cons "title" display)) (list (txt q))) out))
           (tx! q))]
      ['null (tx! "null")]
      [#t (tx! "true")]
      [#f (tx! "false")]
      [n (tx! (number->string n))]))
  (walk j "" #f #f)
  (merge-text (reverse out)))

;; code-display : ctx (listof (cons string OrderedJson)) -> string|#f   lookupDisplay: a coding's
;; display from the terminology, when the object is a coding (system and code; no display, value or unit)
(define (code-display cx props)
  (define (get k) (let ([p (assoc k props)]) (and p (string? (cdr p)) (cdr p))))
  (and (get "system") (get "code") (not (assoc "display" props)) (not (assoc "value" props)) (not (assoc "unit" props))
       (or (local-display cx (get "system") (get "code"))
           ((ctx-code-display cx) (get "system") (get "version") (get "code")))))

;; local-display : ctx string string -> string|#f   a code's display in a code system the
;; definitions hold (validateCode answers these without a server)
(define (local-display cx system code)
  (define cs (resolve cx system))
  (and cs (equal? (str cs 'resourceType) "CodeSystem")
       (let find ([concepts (lst cs 'concept)])
         (for/or ([k (in-list concepts)])
           (if (equal? (str k 'code) code) (str k 'display) (find (lst k 'concept)))))))

;; escape-json : string -> string   Utilities.escapeJson
(define (escape-json s)
  (apply string-append
         (for/list ([c (in-string s)])
           (case c
             [(#\") "\\\""] [(#\\) "\\\\"] [(#\newline) "\\n"] [(#\return) "\\r"] [(#\tab) "\\t"]
             [else (string c)]))))

;; merge-text : (listof Node) -> (listof Node)   adjacent texts as one
(define (merge-text ns)
  (let loop ([ns ns] [acc '()])
    (cond [(null? ns) (reverse acc)]
          [(and (txt? (car ns)) (pair? acc) (txt? (car acc)))
           (loop (cdr ns) (cons (txt (string-append (txt-content (car acc)) (txt-content (car ns)))) (cdr acc)))]
          [else (loop (cdr ns) (cons (car ns) acc))])))

;; what the data dictionary (profile-dictionary.rkt) draws with the same readings
(module+ shared
  (provide (struct-out ctx) table-context resolve web-path type-code primitive? present type-name
           datatype? resource-name? extension-complex? extension-element? paragraph-pieces fixed-value
           pattern-value icon tail path-of types-of first-type kind-of
           resolve-binding obligation? obligation-rows additional-binding-rows slicing-notes
           ordered-json json-nodes value-type escape-json split-canonical string-index
           extension-value-definition core-definition-url
           ;; what a profile's expansion (profile-expansion.rkt) draws a row with
           description-cell! styled-text! constraint-keys standards-status has-obligations?))

;; table-context : Profile Definitions string #:code-display #:fetched-value-set -> ctx   a context for
;; reading a profile's snapshot outside the hierarchical table
(define (table-context sd defs core #:code-display [code-display (λ (system version code) #f)]
                       #:fetched-value-set [fetched-value-set (λ (url) #f)])
  (ctx sd defs core (format "StructureDefinition-~a-definitions.html" (str sd 'id)) #f (make-hash) #f #f
       code-display fetched-value-set (λ (e) #f) #t (λ (e) #f) 'summary '() #f '() #f))

(module+ test
  (require rackunit (only-in fhir/site/profile-mappings profile-mappings))
  ;; markdown as the table's pieces: a paragraph's inlines, a link, code, emphasis as bold
  (define ps (markdown-pieces "See [the rfc](http://x.org/a \"t\") and `code` *here*"))
  (check-equal? (map piece-text ps) '("See " "the rfc" " and " "code" " " "here"))
  (check-equal? (piece-ref (second ps)) "http://x.org/a")
  (check-equal? (piece-hint (second ps)) "t")
  (check-equal? (piece-classes (fourth ps)) '("xhtPieceCode"))
  (check-equal? (piece-classes (sixth ps)) '("xhtPieceBold"))
  ;; two paragraphs are two breaks apart; trailing breaks go
  (check-equal? (map piece-tag (markdown-pieces "a\n\nb")) '(#f "br" "br" #f))
  ;; JSON written as JsonParser writes it, compact
  (check-equal? (compact-json '(object ("a" . 1) ("b" . (array "x" #t)))) "{\"a\":1,\"b\":[\"x\",true]}")
  (check-equal? (escape-json "a\"b\\c\n") "a\\\"b\\\\c\\n")
  ;; summariseRangeValue
  (check-equal? (range-summary 5) "5")
  (check-equal? (range-summary (hasheq 'value 5 'unit "mg" 'system ucum-system 'code "mg")) "5 mg")
  (check-equal? (range-summary (hasheq 'value 5 'unit "milligram" 'system ucum-system 'code "mg")) "5 milligram (mg)")
  ;; checkCanBeTarget: the logical-target flag, else the characteristics, else nothing said
  (define (logical . exts) (hasheq 'extension exts))
  (check-equal? (can-be-target? (logical (hasheq 'url (extension-definition-url ext:logical-target) 'valueBoolean #f))) #f)
  (check-equal? (can-be-target? (logical (hasheq 'url (extension-definition-url ext:structuredefinition-type-characteristics)
                                                 'valueCode (code:type-characteristics-code "can-be-target"))))
                #t)
  (check-equal? (can-be-target? (logical)) 'unknown)
  ;; a table drawn with no definitions at hand: the header and the root row
  (define sd (hasheq 'resourceType "StructureDefinition" 'id "x" 'url "http://example.org/x" 'name "X"
                     'kind (code:structure-definition-kind "logical") 'type "http://example.org/x"
                     'snapshot (hasheq 'element (list (hasheq 'id "X" 'path "X" 'min 0 'max "*" 'short "An X")))))
  (define html (compose-xhtml (profile-table sd (λ (u) #f) "http://hl7.org/fhir/R4/")))
  (check-true (string-contains? html "An X"))
  ;; the differential with its skipped ancestors, the last made standing first (insertMissingSparseElements)
  (define d (hasheq 'resourceType "StructureDefinition" 'id "p" 'type "Patient" 'url "http://example.org/p"
                    'differential (hasheq 'element (list (hasheq 'id "Patient.identifier" 'path "Patient.identifier")
                                                         (hasheq 'id "Patient.name.family" 'path "Patient.name.family")
                                                         (hasheq 'id "Patient.contact.name.given" 'path "Patient.contact.name.given")))))
  (check-equal? (map (λ (e) (hash-ref e 'id)) (supplemented-differential d))
                '("Patient" "Patient.identifier" "Patient.name" "Patient.name.family"
                  "Patient.contact" "Patient.contact.name" "Patient.contact.name.given"))
  ;; in the differential view a bound the element does not state is its snapshot element's, faded
  (define p (hash-set d 'snapshot (hasheq 'element (list (hasheq 'id "Patient" 'path "Patient")
                                                         (hasheq 'id "Patient.identifier" 'path "Patient.identifier" 'min 0 'max "*" 'short "An identifier")))))
  (define dh (compose-xhtml (profile-table (hash-set p 'differential (hasheq 'element (list (hasheq 'id "Patient.identifier" 'path "Patient.identifier" 'mustSupport #t))))
                                           (λ (u) #f) "http://hl7.org/fhir/R4/" #:diff? #t #:id-suffix "D")))
  (check-true (string-contains? dh "<span class=\"xhtPieceDeEmphasized\">An identifier</span>"))
  (check-true (string-contains? dh "<span class=\"xhtPieceDeEmphasized\">0</span>"))
  ;; the bindings view: a column for each strength some element binds with, a value set a cell
  (define bound (hasheq 'resourceType "StructureDefinition" 'id "b" 'type "Patient" 'url "http://example.org/b"
                        'snapshot (hasheq 'element (list (hasheq 'id "Patient" 'path "Patient")
                                                         (hasheq 'id "Patient.gender" 'path "Patient.gender"
                                                                 'binding (hasheq 'strength (code:binding-strength "required")
                                                                                  'valueSet "http://example.org/vs" 'description "Genders"))))))
  (check-equal? (binding-columns (lst (ref bound 'snapshot) 'element)) (list (code:binding-strength "required")))
  (define bh (compose-xhtml (profile-table bound (λ (u) #f) "http://hl7.org/fhir/R4/" #:mode 'bindings #:prefix "bs" #:id-suffix "bS")))
  (check-true (string-contains? bh ">Required</a>"))
  (check-true (string-contains? bh "<a href=\"http://example.org/vs\" title=\"Genders\">http://example.org/vs</a>"))
  ;; the grid: the root and its must-support children, bordered, no row actions, names never bold
  (define g (hash-set p 'snapshot (hasheq 'element (list (hasheq 'id "Patient" 'path "Patient" 'min 0 'max "*")
                                                         (hasheq 'id "Patient.gender" 'path "Patient.gender" 'min 0 'max "1"
                                                                 'mustSupport #t 'type (list (hasheq 'code "code"))
                                                                 'definition "One.\n\nTwo.")
                                                         (hasheq 'id "Patient.active" 'path "Patient.active" 'min 0 'max "1")))))
  (define gh (compose-xhtml (grid-table g (λ (u) #f) "http://hl7.org/fhir/R4/")))
  (check-true (string-contains? gh "<table border=\"1\" cellpadding=\"0\" cellspacing=\"0\" class=\"xhtTableBorder1\""))
  (check-true (string-contains? gh "<a name=\"g-Patient.gender\"> </a>"))
  (check-false (string-contains? gh "Patient.active"))
  (check-false (string-contains? gh "xhtPieceBold\">&nbsp;&nbsp;gender"))
  (check-true (string-contains? gh "One.<br/><br/><br/><br/>Two.<br/><br/>"))
  ;; the mappings view: a column a mapping, a line on its left; with two, checkboxes above the table
  ;; and a key on every cell of the column; a row of the mappings' comments when one has one
  (define mapped (hasheq 'resourceType "StructureDefinition" 'id "mp" 'type "Patient" 'url "http://example.org/mp"
                         'mapping (list (hasheq 'identity "rim" 'uri "urn:rim" 'name "RIM" 'comment "Roughly")
                                        (hasheq 'identity "v2" 'uri "urn:v2" 'name "V2"))
                         'snapshot (hasheq 'element (list (hasheq 'id "Patient" 'path "Patient"
                                                                  'mapping (list (hasheq 'identity "rim" 'map "Person")
                                                                                 (hasheq 'identity "v2" 'map "PID")))))))
  (define mps (profile-mappings mapped 'other (λ (u) #f)))
  (define mh (compose-xhtml (profile-table mapped (λ (u) #f) "http://hl7.org/fhir/R4/" #:mode 'mappings #:mappings mps
                                           #:prefix "o" #:id-suffix "Mo")))
  (check-true (string-contains? mh "<legend style=\"float: left; padding: 0 6px 0 0; font-weight: bold\">Show Mappings:</legend>"))
  (check-true (string-contains? mh "data-col=\"map-rim\" class=\"hierarchy xhtCellBorder0 xhtCellLeftLine\""))
  (check-true (string-contains? mh "Mapping Comments"))
  (check-true (string-contains? mh "<div>PID</div>"))
  ;; the obligations view: a column an actor; an element with no obligation, itself or below, no row
  (define (obligation actor code)
    (hasheq 'url (extension-definition-url ext:obligation)
            'extension (list (hasheq 'url "code" 'valueCode code) (hasheq 'url "actor" 'valueCanonical actor))))
  (define obliged (hasheq 'resourceType "StructureDefinition" 'id "o" 'type "Patient" 'url "http://example.org/o"
                          'snapshot (hasheq 'element (list (hasheq 'id "Patient" 'path "Patient")
                                                           (hasheq 'id "Patient.name" 'path "Patient.name"
                                                                   'extension (list (obligation "http://example.org/A" "SHALL:populate")))
                                                           (hasheq 'id "Patient.gender" 'path "Patient.gender")))))
  (define oh (compose-xhtml (profile-table obliged (λ (u) #f) "http://hl7.org/fhir/R4/" #:mode 'obligations #:prefix "os" #:id-suffix "oS")))
  (check-true (string-contains? oh ">A</a>"))
  (check-true (string-contains? oh "<b>SHALL</b>:"))
  (check-false (string-contains? oh "Patient.gender")))
