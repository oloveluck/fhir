#lang racket/base
;;; element-table.rkt — a profile's elements by group (the IG Publisher's eview: core
;;; StructureDefinitionRenderer.buildElementTable and ElementTable.build). The groups are the
;;; publisher's own for the profile's type (its package's resource-groupings.json: a group names the
;;; elements in it, or takes all the rest). Each group's elements are those the profile says
;;; something of (its differential has definitional material for them, or below them), each a row:
;;; its short description, cardinality and type; its definition and comment; and what the profile
;;; constrains of its values (types, profiles, targets, bindings with their codes, fixed and pattern
;;; values, ranges, lengths, the cardinalities of its children).
;;;
;;; Data:
;;;   A GroupSpec is a hash from the groupings file: 'name, and 'elements (names) or 'all #t.
;;;   A Grouping is (grouping key name priority): which group an element is in.
;;;   A Group is (group name priority counter key elements), elements a mutable list of TElements.
;;;   A TElement is (telement path name min max type-name type-link type-hint type-icon definitions
;;;     constraints children): definitions a list of (cons 'definition|'comment|'requirements md),
;;;     constraints a list of Constraints, children TElements.
;;;   A Constraint is (constraint kind path value value2 strength value-set types list):
;;;     kind one of 'choice 'profile 'target 'binding 'range 'fixed 'pattern 'maxlength
;;;     'cardinality (TableElementConstraintType, in its order); value a (cons key json) or #f.
;;;   An Expansion is (listof Contains) or (cons 'error message) (expansions.rkt).

(require racket/contract racket/list racket/string racket/match
         fhir/site/table fhir/site/phrases fhir/site/definitions fhir/site/xhtml
         (only-in fhir/canonical core-definition-url canonical-url)
         (only-in fhir/kernel/extension-definition extension-definition-url)
         (only-in fhir/igtools/extensions ext:view-hint)
         (only-in fhir/core/r4/codes code:type-derivation-rule)
         (submod fhir/site/profile-table shared))

(provide (contract-out
          [element-table (->* (hash? (-> string? (or/c def? #f)) string? (listof hash?))
                              (#:prefix string?
                               #:expand (-> string? (or/c (listof hash?) (cons/c 'error string?)))
                               #:code-display (-> string? (or/c string? #f) string? (or/c string? #f))
                               #:fetched-value-set (-> string? (or/c (cons/c hash? string?) #f)))
                              any/c)]))

(define (ref h k [d #f]) (if (hash? h) (hash-ref h k d) d))
(define (str h k) (let ([v (ref h k)]) (and (string? v) v)))
(define (lst h k) (let ([v (ref h k)]) (if (list? v) v '())))

(struct grouping (key name priority))
(struct group (name priority counter key [elements #:mutable]))
(struct telement (path name min max [type-name #:mutable] [type-link #:mutable] [type-hint #:mutable]
                  [type-icon #:mutable] [definitions #:mutable] [constraints #:mutable] [children #:mutable]))
(struct constraint (kind path value value2 strength value-set types list))

(define kinds '(choice profile target binding range fixed pattern maxlength cardinality))

;; ---- the groups (JsonDrivenGroupingEngine) ----------------------------------------------------
;; name-matches? : string string -> boolean   nameMatches: the name, or a choice's name begun
(define (name-matches? name test)
  (or (equal? test name)
      (and (string-suffix? test "[x]") (string-prefix? name (substring test 0 (- (string-length test) 3))))))
(define (in-elements? name spec) (for/or ([t (in-list (lst spec 'elements))]) (and (string? t) (name-matches? name t))))
(define (all? spec) (eq? (ref spec 'all) #t))

;; grouping-of : (listof GroupSpec) Element -> Grouping|#f   getGroup
(define (grouping-of specs e)
  (define name (tail (path-of e)))
  (define n (length specs))
  (or (for/first ([s (in-list specs)] [c (in-naturals 1)] #:when (in-elements? name s))
        (grouping c (str s 'name) (- n c)))
      (for/first ([s (in-list specs)] [c (in-naturals 1)] #:when (all? s))
        (grouping c (str s 'name) (- n c)))))

;; ---- the profile's elements -------------------------------------------------------------------
;; child-list : Elements string string|#f -> Elements   ProfileUtilities.getChildList: the
;; elements just below the element with this id, up to the next element of the same path
(define (child-list all path id)
  (let loop ([es all] [capturing? (or (not id) (not (string-contains? path ".")))] [acc '()])
    (cond
      [(null? es) (reverse acc)]
      [else
       (define e (car es))
       (define capturing (or capturing? (and id (equal? (str e 'id) id))))
       (cond
         [(and capturing id (str e 'id) (not (equal? (str e 'id) id)) (equal? (path-of e) path)) (reverse acc)]
         [(and capturing (string-prefix? (path-of e) (string-append path "."))
               (not (string-contains? (substring (path-of e) (add1 (string-length path))) ".")))
          (loop (cdr es) capturing (cons e acc))]
         [else (loop (cdr es) capturing acc)])])))

;; children : Elements Element -> Elements   getChildList(structure, element): a content reference
;; is the children of the element it names
(define (children all e)
  (define cr (str e 'contentReference))
  (define target (and cr (string-prefix? cr "#")
                      (for/first ([t (in-list all)] #:when (equal? (str t 'id) (substring cr 1))) t)))
  (if target
      (child-list all (path-of target) (str target 'id))
      (child-list all (path-of e) (str e 'id))))

(define (prohibited? e) (equal? (str e 'max) "0"))

;; diff-of : Profile -> (Element -> Element|#f)   SNAPSHOT_DERIVATION_DIFF: the differential's
;; element of the same id
(define (diff-of sd)
  (define by-id (for/hash ([d (in-list (lst (ref sd 'differential) 'element))] #:when (str d 'id)) (values (str d 'id) d)))
  (lambda (e) (and (str e 'id) (hash-ref by-id (str e 'id) #f))))

;; definitional? : Element -> boolean   hasDefinitionalMaterial
(define (definitional? d)
  (for/or ([(k v) (in-hash d)])
    (define s (symbol->string k))
    (or (memq k '(short definition comment requirements binding min max constraint type maxLength))
        (regexp-match? #rx"^(fixed|pattern|minValue|maxValue)" s))))

;; view-hint? : ctx string string -> boolean   a type's definition carries this view hint
(define view-hint-url (extension-definition-url ext:view-hint))
(define (view-hint? cx code v)
  (define sd (resolve cx (core-definition-url code)))
  (for/or ([x (in-list (lst sd 'extension))])
    (and (equal? (str x 'url) view-hint-url) (equal? (for/or ([(k w) (in-hash x)] #:when (string-prefix? (symbol->string k) "value")) w) v))))

;; leaf? : ctx Element -> boolean   isLeaf: of a datatype other than Element and BackboneElement
(define (leaf? cx e)
  (for/or ([t (in-list (types-of e))])
    (define code (type-code t))
    (or (and (datatype? cx code) (not (member code '("Element" "BackboneElement"))))
        (view-hint? cx code "element-view-as-leaf"))))

;; ---- making the rows (buildElementTableRows, makeElement) --------------------------------------
(define (element-rows cx sd specs)
  (define all (lst (ref sd 'snapshot) 'element))
  (define diff (diff-of sd))
  (define groups '())
  (define (any-diff? e)
    (cond [(diff e) => definitional?]
          [else (for/or ([c (in-list (child-list all (path-of e) (str e 'id)))]) (any-diff? c))]))
  (define (group-for e)
    (define g (grouping-of specs e))
    (and g
         (or (for/first ([x (in-list groups)] #:when (= (group-key x) (grouping-key g))) x)
             (let ([x (group (grouping-name g) (grouping-priority g) (add1 (length groups)) (grouping-key g) '())])
               (set! groups (append groups (list x)))
               x))))
  (define (add! g x) (set-group-elements! g (append (group-elements g) (list x))))
  (define (add-child! p x) (set-telement-children! p (append (telement-children p) (list x))))
  (define (make e look?) (make-element cx sd all diff #f e look?))
  (define (under-element! p es)
    (for ([e (in-list es)] #:when (and (any-diff? e) (not (prohibited? e))))
      (cond [(leaf? cx e) (add-child! p (make e #t))]
            [else (define x (make e #f)) (add-child! p x) (under-element! x (children all e))])))
  (define (top! es)
    (for ([e (in-list es)])
      (define g (group-for e))
      (cond
        [g
         (cond [(leaf? cx e) (when (and (any-diff? e) (not (prohibited? e))) (add! g (make e #t)))]
               [(and (any-diff? e) (not (prohibited? e)))
                (define x (make e #f)) (add! g x) (under-element! x (children all e))])]
        [(not (prohibited? e)) (top! (children all e))])))
  (when (pair? all) (top! (children all (car all))))
  (sort groups (lambda (a b) (if (= (group-priority a) (group-priority b))
                                 (< (group-counter a) (group-counter b))
                                 (> (group-priority a) (group-priority b))))))

;; make-element : ctx Profile Elements (Element -> Element|#f) Element|#f Element boolean -> TElement
(define (make-element cx sd all diff parent snap look?)
  (define working (or parent snap))
  (define d (diff snap))
  (define working-diff (or (and parent (diff parent)) d))
  (define x (telement (path-of working) (str working 'short) (format "~a" (ref working 'min 0)) (or (str working 'max) "")
                      #f #f #f #f '() '() '()))
  (define (add-constraint! c) (set-telement-constraints! x (append (telement-constraints x) (list c))))
  (define (set-type! name link hint ico)
    (set-telement-type-name! x name) (set-telement-type-link! x link) (set-telement-type-hint! x hint) (set-telement-type-icon! x ico))
  (define types (types-of snap))
  (cond
    [(> (length types) 1)
     (define names (for/list ([t (in-list types)])
                     (define tsd (resolve cx (core-definition-url (type-code t))))
                     (if tsd (present tsd) (type-code t))))
     (set-type! "Choice" #f (string-append "Choice of " (string-join names ",")) "icon_choice.gif")
     (add-constraint! (constraint 'choice #f #f #f #f #f types #f))]
    [else
     (define t (if (pair? types) (car types) (hasheq)))
     (define code (and (pair? types) (type-code t)))
     (define tsd (and code (resolve cx (core-definition-url code))))
     (cond
       [(not tsd) (set-type! code #f "Unknown Type" "icon_element.gif")]
       [(member (str tsd 'type) '("Element" "BackboneElement"))
        (set-type! "Group" (web-path cx (str tsd 'url)) (present tsd) (choose-icon cx sd snap))]
       [else (set-type! (present tsd) (web-path cx (str tsd 'url)) (present tsd) (choose-icon cx sd snap))])
     (when (pair? (lst t 'profile)) (add-constraint! (constraint 'profile #f #f #f #f #f #f (lst t 'profile))))
     (when (pair? (lst t 'targetProfile)) (add-constraint! (constraint 'target #f #f #f #f #f #f (lst t 'targetProfile))))])
  (define (defn! k md) (set-telement-definitions! x (append (telement-definitions x) (list (cons k md)))))
  (cond [(str working 'definition) => (lambda (m) (defn! 'definition m))]
        [(str snap 'definition) => (lambda (m) (defn! 'definition m))])
  (cond [(and working-diff (str working-diff 'comment)) => (lambda (m) (defn! 'comment m))]
        [(and d (str d 'comment)) => (lambda (m) (defn! 'comment m))])
  (cond [(and working-diff (str working-diff 'requirements)) => (lambda (m) (defn! 'requirements m))]
        [(and d (str d 'requirements)) => (lambda (m) (defn! 'requirements m))])
  (value-domain! snap d #f add-constraint! #f)
  (when look?
    (for ([c (in-list (children all snap))])
      (value-domain! c (diff c) (tail (path-of c)) add-constraint! #t)))
  x)

;; value-domain! : Element Element|#f string|#f (Constraint -> void) boolean -> void
;; checkValueDomainConstraints
(define (value-domain! e d path add! cardinality?)
  (define b (ref e 'binding))
  (when cardinality?
    (define base (ref e 'base))
    (unless (and (equal? (ref base 'min) (ref e 'min)) (equal? (str base 'max) (str e 'max)))
      (add! (constraint 'cardinality path (ref e 'min) (str e 'max) #f #f #f #f))))
  (define fixed (fixed-value e))
  (define pattern (pattern-value e))
  (when fixed (add! (constraint 'fixed path fixed #f (str b 'strength) (str b 'valueSet) #f #f)))
  (when pattern (add! (constraint 'pattern path pattern #f (str b 'strength) (str b 'valueSet) #f #f)))
  (define (prefixed p) (for/first ([(k v) (in-hash e)] #:when (string-prefix? (symbol->string k) p)) (cons k v)))
  (define lo (prefixed "minValue")) (define hi (prefixed "maxValue"))
  (when (or lo hi) (add! (constraint 'range path lo hi #f #f #f #f)))
  (when (ref e 'maxLength) (add! (constraint 'maxlength path (cons 'valueInteger (ref e 'maxLength)) #f #f #f #f #f)))
  (when (and (str b 'valueSet) (or (not cardinality?) (and d (ref d 'binding))) (not fixed) (not pattern))
    (add! (constraint 'binding path #f #f (str b 'strength) (str b 'valueSet) #f #f))))

;; choose-icon : ctx Profile Element -> string   StructureDefinitionRenderer.chooseIcon
(define (choose-icon cx sd e)
  (define types (types-of e))
  (define t1 (first-type e))
  (define (complex? t) (and t (pair? (lst t 'profile)) (extension-complex? cx (car (lst t 'profile)))))
  (cond
    [(and (equal? (tail (path-of e)) "extension") (extension-element? e))
     (if (complex? t1) "icon_extension_complex.png" "icon_extension_simple.png")]
    [(equal? (tail (path-of e)) "modifierExtension")
     (if (complex? t1) "icon_modifier_extension_complex.png" "icon_modifier_extension_simple.png")]
    [(null? types) (if (resource-name? cx (or (str sd 'type) "")) "icon_resource.png" "icon_element.gif")]
    [(> (length types) 1)
     (if (andmap (lambda (t) (pair? (lst t 'targetProfile))) types) "icon_reference.png" "icon_choice.gif")]
    [(string-prefix? (type-code t1) "@") "icon_reuse.png"]
    [(primitive? cx (type-code t1)) "icon_primitive.png"]
    [(pair? (lst t1 'targetProfile)) "icon_reference.png"]
    [(member (type-code t1) '("Element" "BackboneElement")) "icon_group.png"]
    [(datatype? cx (type-code t1)) "icon_datatype.gif"]
    [else "icon_resource.png"]))

;; ---- drawing it (ElementTable.build) -----------------------------------------------------------
(define (element-table sd defs core specs
                       #:prefix [prefix "e"]
                       #:expand [expand (lambda (u) (cons 'error "no expansion"))]
                       #:code-display [code-display (λ (system version code) #f)]
                       #:fetched-value-set [fetched (λ (url) #f)])
  (define cx (table-context sd defs core #:code-display code-display #:fetched-value-set fetched))
  (define groups (element-rows cx sd specs))
  (define (t key desc-key)
    (title (list (make-piece #:ref doco #:text (phrase key) #:hint (phrase desc-key))) 1 '() #f 0 #f '()))
  (define m (model (string-append (or (str sd 'id) "") "e")
                   (list (t "GENERAL_NAME" "GENERAL_LOGICAL_NAME") (t "GENERAL_DESC_CONST" "SD_HEAD_DESC_DESC")
                         (t "GENERAL_TYPE" "SD_GRID_HEAD_TYPE_DESC"))
                   '() doco (string-append core (if (string-suffix? core "/") "" "/") "help16.png") #t prefix #f " / "))
  (set-model-layout! m #:border2? #t #:headings? #f #:treelines? #f)
  (define draw (drawer cx expand))
  (set-model-rows!
   m
   (for/list ([g (in-list groups)] #:when (pair? (group-elements g)))
     (define r (make-row))
     (define c (make-cell (make-piece #:text (group-name g))))
     (set-cell-span! c 3)
     (set-row-color! r "#dfdfdf")
     (for ([p (in-list (cell-pieces c))])
       (set-piece-style! p "vertical-align: middle; font-weight: bold; font-size: 14px; padding-top: 10px; padding-bottom: 10px"))
     (row-add-cell! r c)
     (for ([x (in-list (group-elements g))] [i (in-naturals)])
       (row-add-sub! r (element-row draw x (zero? i))))
     r))
  (generate m))

(define doco "https://build.fhir.org/ig/FHIR/ig-guidance/readingIgs.html#table-views")

;; element-row : Drawer TElement boolean -> Row   renderElement
(define (element-row draw x first?)
  (define r (make-row))
  (unless first? (set-row-top-line-silver?! r #t))
  ;; the identity: name, cardinality, type
  (define id (make-cell))
  (set-cell-min-width! id "220px") (set-cell-inner-table?! id #t)
  (piece-style-as! (cell-add-text! id (telement-name x)) 'bold)
  (cell-add! id (make-piece #:tag "br"))
  (cell-add-text! id (format "Cardinality: ~a..~a" (telement-min x) (telement-max x)))
  (cell-add! id (make-piece #:tag "br"))
  (define img (make-piece #:tag "img" #:hint (telement-type-hint x)))
  (set-piece-attrs! img (list (cons "src" (telement-type-icon x))))
  (cell-add! id img)
  (cell-add! id (make-piece #:ref (telement-type-link x) #:text (format " ~a" (telement-type-name x)) #:hint (telement-type-hint x)))
  (row-add-cell! r id)
  ;; the definition and comment
  (define dc (make-cell))
  (for ([d (in-list (telement-definitions x))])
    (case (car d)
      [(definition) (for ([p (in-list (paragraph-pieces (cdr d)))]) (cell-add! dc p))]
      [(comment) (for ([p (in-list (paragraph-pieces (string-append "Comment: " (cdr d)) #:style "font-style: italic"))]) (cell-add! dc p))]
      [else (void)]))
  (row-add-cell! r dc)
  ;; the constraints
  (define cc (make-cell))
  (set-cell-min-width! cc "300px")
  (define nodes (draw (sort-constraints (telement-constraints x))))
  (define holder (make-piece))
  (set-piece-children! holder nodes)
  (cell-add! cc holder)
  (row-add-cell! r cc)
  (for ([c (in-list (telement-children x))]) (row-add-sub! r (element-row draw c #f)))
  r)

;; sort-constraints : (listof Constraint) -> (listof Constraint)   ConstraintsSorter: by path (none
;; first), then kind; stable
(define (sort-constraints cs)
  (define (kind-index c) (index-of kinds (constraint-kind c)))
  (sort cs (lambda (a b)
             (define pa (constraint-path a)) (define pb (constraint-path b))
             (cond [(equal? pa pb) (< (kind-index a) (kind-index b))]
                   [(not pa) #t] [(not pb) #f]
                   [else (string<? pa pb)]))))

;; A Drawer is ((listof Constraint) -> (listof Node)): the constraints, a break between each
(define (drawer cx expand)
  (define (code . kids) (el "code" '() kids))
  (define (a href . kids) (el "a" (list (cons "href" href)) kids))
  (define (a-or-not href . kids) (if href (list (apply a href kids)) kids))
  (define (name-of c) (or (constraint-path c) "value"))
  (define (present-link u)
    (define d ((ctx-defs cx) u))
    (define r (and d (def-resource d)))
    (if (and r (def-path d)) (a (def-path d) (txt (or (str r 'title) (str r 'name) u))) (a u (txt u))))
  (define (type-list us)
    (append (list (txt (if (= (length us) 1) "a " "one of ")))
            (append* (for/list ([u (in-list us)] [i (in-naturals)])
                       (append (cond [(zero? i) '()] [(= i (sub1 (length us))) (list (txt " or "))] [else (list (txt ", "))])
                               (list (present-link u)))))))
  (define (binding c phrase-text)
    (define u (constraint-value-set c))
    (define d ((ctx-defs cx) u))
    (define fetched (and (not d) ((ctx-fetched-value-set cx) (canonical-url u))))
    (define vs (cond [d (def-resource d)] [fetched (car fetched)] [else #f]))
    (define page (cond [d (def-path d)] [fetched (cdr fetched)] [else #f]))
    (cond
      [(not vs) (list (txt (string-append phrase-text "an unknown valueset ")) (code (txt u)))]
      [else
       (define ex (expand u))
       (append
        (list (txt phrase-text) (a page (txt (present vs))))
        (cond
          [(and (pair? ex) (eq? (car ex) 'error)) (list (el "span" (list (cons "title" (cdr ex))) (list (txt " (??)"))))]
          [(= (length ex) 1000) (list (txt " (>1000 codes)"))]
          [(> (length ex) 6) (list (txt (format " (~a codes)" (length ex))))]
          [else
           (list (txt ".  Codes:")
                 (el "ul" '()
                     (for/list ([c (in-list ex)])
                       (define system (str c 'system)) (define cd (str c 'code))
                       (define link (and system cd (code-link cx system cd)))
                       (el "li" '()
                           (append (a-or-not link (txt (string-append (code-source cx system (str c 'version)) ": " (or cd ""))))
                                   (if (str c 'display) (list (txt (format " \"~a\"" (str c 'display)))) '()))))))]))]))
  (define (value v)
    (match-define (cons k j) v)
    (cond
      [(not (hash? j))
       (define s (if (string? j) j (scalar-text j)))
       (cond
         [(absolute-url? s)
          (define d ((ctx-defs cx) s))
          (define r (and d (def-resource d)))
          (cond [(and r (def-path d)) (list (a (def-path d) (txt (or (str r 'title) (str r 'name) s))))]
                [(regexp-match? #rx"^https?://" s) (list (a s (code (txt s))))]
                [else (list (code (txt s)))])]
         [else (list (code (txt s)))])]
      [(regexp-match? #rx"Quantity$" (symbol->string k))
       (define link (and (str j 'system) (str j 'unit) (code-link cx (str j 'system) (str j 'code))))
       (list (code (txt (string-append (or (str j 'comparator) "") (scalar-text (ref j 'value ""))))
                   (if link (a link (txt (or (str j 'unit) ""))) (txt (or (str j 'unit) "")))))]
      [(regexp-match? #rx"Coding$" (symbol->string k)) (coding j)]
      [(regexp-match? #rx"CodeableConcept$" (symbol->string k))
       (append (append* (for/list ([c (in-list (lst j 'coding))] [i (in-naturals)])
                          (append (if (zero? i) '() (list (txt ","))) (coding c))))
               (if (str j 'text) (list (code (txt (format " \"~a\"" (str j 'text))))) '()))]
      [else (list (code (txt (scalar-text j))))]))
  (define (coding c)
    (define system (str c 'system)) (define cd (str c 'code))
    (define link (and system cd (code-link cx system cd)))
    (define head (txt (string-append (code-source cx system (str c 'version)) ": " (or cd ""))))
    (cond
      [(str c 'display) (list (code (if link (a link head) head) (txt (format " \"~a\"" (str c 'display)))))]
      [else
       (define s (or (and system cd (or ((ctx-code-display cx) system (str c 'version) cd) (concept-display cx system cd))) cd))
       (append (list (code (if link (a link head) head)))
               (if s (list (el "span" (list (cons "class" "xhtPieceDeEmphasized")) (list (txt (format "(\"~a\")" s))))) '()))]))
  (define (one c)
    (define nm (code (txt (name-of c))))
    (match (constraint-kind c)
      ['binding (cons nm (binding c " is bound to "))]
      ['choice
       (define after '())
       (define items
         (append*
          (for/list ([t (in-list (constraint-types c))])
            (cond
              [(pair? (lst t 'profile))
               (for/list ([p (in-list (lst t 'profile))])
                 (define tsd (resolve cx p))
                 (if (and tsd (web-path cx p)) (el "li" '() (list (a (web-path cx p) (txt (present tsd))))) (el "li" '() (list (a p (txt p))))))]
              [(pair? (lst t 'targetProfile))
               (define u (core-definition-url (type-code t)))
               (define tsd (resolve cx u))
               (set! after (append after (type-list (lst t 'targetProfile))))
               (list (el "li" '() (list (a (or (web-path cx u) "") (txt (if tsd (present tsd) ""))) (txt " pointing to "))))]
              [else
               (define u (core-definition-url (type-code t)))
               (define tsd (resolve cx u))
               (list (if (and tsd (web-path cx u))
                         (el "li" '() (list (a (web-path cx u) (txt (present tsd)))))
                         (el "li" '() (list (code (txt (type-code t)))))))]))))
       (append (list nm (txt " is a choice of:") (el "ul" '() items)) after)]
      [(or 'fixed 'maxlength 'pattern)
       (define v (constraint-value c))
       (append (list nm (txt (match (constraint-kind c)
                               ['fixed " is fixed to "]
                               ['maxlength " is limited  in length to "]
                               [_ (if (hash? (cdr v)) " must match " " is fixed to ")])))
               (value v)
               (if (and (constraint-strength c) (constraint-value-set c)) (binding c " from ") '()))]
      [(or 'profile 'target)
       (append (list nm (txt (if (eq? (constraint-kind c) 'profile) " must be " " must point to ")))
               (type-list (constraint-list c)))]
      ['range
       (define lo (constraint-value c)) (define hi (constraint-value2 c))
       (cond [(and lo hi) (append (list (txt (string-append (name-of c) " between "))) (value lo) (list (txt " and ")) (value hi))]
             [lo (append (list (txt (string-append (name-of c) " more than "))) (value lo))]
             [else (append (list (txt (string-append (name-of c) " less than "))) (value hi))])]
      ['cardinality
       (list nm (txt (format "has cardinality: ~a..~a" (constraint-value c) (constraint-value2 c))))]))
  (lambda (cs)
    (append* (for/list ([c (in-list cs)] [i (in-naturals)])
               (append (if (zero? i) '() (list (el "br" '() '()))) (one c))))))

;; scalar-text : json -> string   a primitive's value as the publisher prints it
(define (scalar-text v)
  (cond [(string? v) v] [(eq? v #t) "true"] [(eq? v #f) "false"]
        [(and (rational? v) (exact? v) (integer? v)) (number->string v)]
        [(real? v) (number->string v)]
        [else (format "~a" v)]))

;; absolute-url? : string -> boolean   Utilities.isAbsoluteUrl: a scheme and a colon
(define (absolute-url? s)
  (and (regexp-match? #rx"^[a-zA-Z][a-zA-Z0-9+.-]*:" s)
       (or (regexp-match? #rx"^(urn|https?|ftp|mailto|ldap|ws|wss|tel|file):" s))))

;; code-source : ctx string|#f string|#f -> string   displayCodeSource: the system's name, and the
;; version in brackets
(define (code-source cx system version)
  (define s (system-name cx system))
  (if version (string-append s "[" version "]") s))

;; system-name : ctx string|#f -> string   displaySystem
(define (system-name cx system)
  (cond
    [(not system) (phrase "DATA_REND_NOT_STAT")]
    [(equal? system "http://loinc.org") (phrase "DATA_REND_LOINC")]
    [(string-prefix? system "http://snomed.info") (phrase "DATA_REND_SNOMED")]
    [(equal? system "http://www.nlm.nih.gov/research/umls/rxnorm") (phrase "DATA_REND_RXNORM")]
    [(equal? system "http://hl7.org/fhir/sid/icd-9") (phrase "DATA_REND_ICD")]
    [(equal? system "http://dicom.nema.org/resources/ontology/DCM") (phrase "DATA_REND_DICOM")]
    [(equal? system "http://unitsofmeasure.org") (phrase "GENERAL_UCUM")]
    [(equal? system "http://ncicb.nci.nih.gov/xml/owl/EVS/Thesaurus.owl") (phrase "GENERAL_NCI_THES")]
    [(equal? system "urn:iso:std:iso:3166") (phrase "DATA_REND_ISO_COUNTRY")]
    [(equal? system "http://unstats.un.org/unsd/methods/m49/m49.htm") (phrase "DATA_REND_UN_REGIONS")]
    [(resolve cx system) => present]
    [(string-prefix? system "urn:iso:std:iso:") (string-append "ISO " (substring system 16))]
    [(string-prefix? system "urn:ietf:bcp:") (string-append "IETF BCP " (substring system 13))]
    [(string-prefix? system "urn:ietf:rfc:") (string-append "IETF RFC " (substring system 13))]
    [(string-prefix? system "urn:oid:") (string-append "OID " (substring system 8))]
    [(string-prefix? system "urn:uuid:") (string-append "UUID " (substring system 9))]
    [(string-contains? system "/") (tail-of system)]
    [else (phrase "DATA_REND_UNKNWN")]))
(define (tail-of s) (car (regexp-match #rx"[^/]*$" s)))

;; code-link : ctx string string|#f -> string|#f   getLinkForCode: a code's page
(define (code-link cx system code)
  (define has? (and code (not (string=? code ""))))
  (cond
    [(equal? system "http://snomed.info/sct") (and has? (string-append "http://snomed.info/id/" code))]
    [(equal? system "http://loinc.org") (if has? (string-append "https://loinc.org/" code) "https://loinc.org/")]
    [(equal? system "http://www.nlm.nih.gov/research/umls/rxnorm")
     (if has? (string-append "https://mor.nlm.nih.gov/RxNav/search?searchBy=RXCUI&searchTerm=" code)
         "https://www.nlm.nih.gov/research/umls/rxnorm/index.html")]
    [(equal? system "http://ncicb.nci.nih.gov/xml/owl/EVS/Thesaurus.owl")
     (if has? (string-append "https://ncit.nci.nih.gov/ncitbrowser/ConceptReport.jsp?code=" code)
         "https://ncit.nci.nih.gov/ncitbrowser/pages/home.jsf")]
    [(equal? system "urn:iso:std:iso:3166")
     (if has? (string-append "https://en.wikipedia.org/wiki/ISO_3166-2:" code) "https://en.wikipedia.org/wiki/ISO_3166-2")]
    [else
     (define cs (resolve cx system))
     (define page (web-path cx system))
     (and cs page (if has? (string-append page "#" (or (str cs 'id) "") "-" (nmtokenize code)) page))]))

;; concept-display : ctx string string -> string|#f   lookupCode, where the code system is here:
;; its concept's display
(define (concept-display cx system code)
  (define cs (resolve cx system))
  (and cs (let loop ([cs (lst cs 'concept)])
            (for/or ([c (in-list cs)]) (if (equal? (str c 'code) code) (str c 'display) (loop (lst c 'concept)))))))

;; nmtokenize : string -> string   Utilities.nmtokenize: a character no NMTOKEN takes as "."
(define (nmtokenize s)
  (list->string (for/list ([c (in-string s)])
                  (if (or (char-alphabetic? c) (char-numeric? c) (memv c '(#\- #\_ #\. #\:))) c #\.))))

(module+ test
  (require rackunit)
  (check-true (name-matches? "valueQuantity" "value[x]"))
  (check-false (name-matches? "status" "statusReason"))
  (define specs (list (hasheq 'name "Data" 'elements '("code" "value[x]")) (hasheq 'name "Other" 'all #t)))
  (define e (hasheq 'path "Observation.code"))
  (check-equal? (grouping-name (grouping-of specs e)) "Data")
  (check-equal? (grouping-priority (grouping-of specs e)) 1)
  (check-equal? (grouping-name (grouping-of specs (hasheq 'path "Observation.note"))) "Other")
  ;; children: the next element of the same path (a slice) ends them
  (define all (list (hasheq 'path "O" 'id "O") (hasheq 'path "O.c" 'id "O.c") (hasheq 'path "O.c.x" 'id "O.c.x")
                    (hasheq 'path "O.c" 'id "O.c:s") (hasheq 'path "O.c.x" 'id "O.c:s.x")))
  (check-equal? (map (lambda (e) (hash-ref e 'id)) (child-list all "O.c" "O.c")) '("O.c.x"))
  (check-equal? (map (lambda (e) (hash-ref e 'id)) (child-list all "O.c" "O.c:s")) '("O.c:s.x"))
  ;; constraints by path, then kind
  (define cs (list (constraint 'binding #f #f #f #f "u" #f #f) (constraint 'cardinality "a" 1 "1" #f #f #f #f)
                   (constraint 'profile #f #f #f #f #f #f '())))
  (check-equal? (map constraint-kind (sort-constraints cs)) '(profile binding cardinality))
  (check-equal? (nmtokenize "a b") "a.b"))
