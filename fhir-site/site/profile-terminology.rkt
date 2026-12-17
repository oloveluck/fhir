#lang racket/base
;;; profile-terminology.rkt — a profile's terminology bindings as the IG Publisher lists them: its
;;; StructureDefinitionRenderer.tx and txDiff (the `tx`, `tx-key`, `tx-must-support`, `tx-diff` and
;;; `tx-diff-must-support` fragments), with txItemHeadings, txItem, txValueSetCells,
;;; additionalBindings, showVersion (ResourceRenderer.renderVersionReference), getSourcePackageName,
;;; presentVersion and Utilities.insertBreakingSpaces, read from their source.
;;;
;;; Data:
;;;   An Element is an ElementDefinition (jsexpr); a Binding its `binding`.
;;;   A Context (tx) is what the table asks besides the profile: the definitions (a canonical to its
;;;   Def, definitions.rkt), the value sets a terminology server answered (a canonical to the value
;;;   set and its page there, or #f) and the core specification's address (ending in "/").
;;;   An Additional is (additional purpose value-set doco any?): a binding beside the element's own
;;;   (the max and min value set extensions, the additional-binding extension).

(require racket/contract racket/list racket/string
         fhir/kernel/extension-definition
         (only-in fhir/canonical canonical-url)
         (only-in fhir/igtools/extensions ext:additional-binding)
         (only-in fhir/igtools/codes code:additional-binding-purpose)
         (only-in fhir/core/r4/extensions ext:elementdefinition-maxValueSet ext:elementdefinition-minValueSet)
         fhir/site/xhtml fhir/site/phrases fhir/site/definitions
         (only-in fhir/site/commonmark commonmark->html)
         (only-in fhir/site/profile-table purpose-node))

(provide (struct-out tx)
         (contract-out
          [terminology-table (->* (tx? hash? (listof hash?) #:diff? boolean?) (#:headings? boolean?) string?)]
          [insert-breaking-spaces (-> string? string?)]))

(struct tx (defs fetched core))

(define (ref h k [d #f]) (if (hash? h) (hash-ref h k d) d))
(define (str h k) (let ([v (ref h k)]) (and (string? v) v)))
(define (lst h k) (let ([v (ref h k)]) (if (list? v) v '())))

(define prohibited-max "0")

;; in-prohibited? : Element Elements -> boolean   isInProhibited
(define (in-prohibited? e elements)
  (define id (str e 'id))
  (and id (for/or ([p (in-list elements)])
            (and (equal? (str p 'max) prohibited-max) (str p 'id) (string-prefix? id (string-append (str p 'id) "."))))))

;; insert-breaking-spaces : string -> string   a zero-width space after a "." twenty characters or
;; more from the last one written
(define (insert-breaking-spaces s)
  (let loop ([cs (string->list s)] [n 0] [acc '()])
    (cond
      [(null? cs) (list->string (reverse acc))]
      [else
       (define n* (add1 n))
       (if (and (>= n* 20) (char=? (car cs) #\.))
           (loop (cdr cs) 0 (list* #\u200B (car cs) acc))
           (loop (cdr cs) n* (cons (car cs) acc)))])))

;; additionals : Binding -> (listof Additional)   additionalBindings: max and min first, then the
;; additional-binding extensions (an R4 binding has no `additional`)
(struct additional (purpose value-set doco any?))
(define max-vs-url (extension-definition-url ext:elementdefinition-maxValueSet))
(define min-vs-url (extension-definition-url ext:elementdefinition-minValueSet))
(define additional-url (extension-definition-url ext:additional-binding))
(define (ext-value x) (for/or ([(k v) (in-hash x)] #:when (string-prefix? (symbol->string k) "value")) v))
(define (sub-ext x name) (for/or ([y (in-list (lst x 'extension))] #:when (equal? (str y 'url) name)) (ext-value y)))
(define (additionals b)
  (append
   (for/list ([x (in-list (lst b 'extension))] #:when (member (str x 'url) (list max-vs-url min-vs-url)))
     (additional (if (equal? (str x 'url) max-vs-url)
                     (code:additional-binding-purpose "maximum") (code:additional-binding-purpose "minimum"))
                 (ext-value x) #f #f))
   (for/list ([x (in-list (lst b 'extension))] #:when (equal? (str x 'url) additional-url))
     (additional (sub-ext x "purpose") (sub-ext x "valueSet") (sub-ext x "documentation")
                 (equal? (sub-ext x "scope") "any")))))

;; markdown-nodes : string -> (listof Node)   XhtmlNode.markdown: CommonMark's HTML read back
;; inside a div
(define (markdown-nodes md)
  (define html (or (commonmark->html md) ""))
  (list (el "div" '() (or (parse-xhtml-fragment html) (list (txt html))))))

;; terminology-table : tx Profile Elements #:diff? #:headings? -> string   tx / txDiff over the
;; elements given: "" when none is bound
(define (terminology-table cx sd elements #:diff? diff? #:headings? [headings? #t])
  (define prohibiting (if diff? elements (lst (ref sd 'snapshot) 'element)))
  (define bound
    (for/list ([e (in-list elements)]
               #:when (hash? (ref e 'binding))
               #:unless (equal? (str e 'max) prohibited-max)
               #:unless (in-prohibited? e prohibiting))
      e))
  (cond
    [(null? bound) ""]
    [else
     (define desc? (for/or ([e (in-list bound)])
                     (or (and (str (ref e 'binding) 'description) #t)
                         (for/or ([a (in-list (additionals (ref e 'binding)))]) (and (additional-doco a) #t)))))
     (define (td . kids) (el "td" '() kids))
     (define (b text) (el "b" '() (list (txt text))))
     (define header
       (el "tr" '() (append (list (td (b (phrase "STRUC_DEF_PATH"))) (td (b (phrase "GENERAL_STATUS")))
                                  (td (b (phrase "GENERAL_USAGE"))) (td (b (phrase "STRUC_DEF_VALUESET")))
                                  (td (b (phrase "GENERAL_VER"))) (td (b (phrase "GENERAL_SOURCE"))))
                            (if desc? (list (td (b (phrase "GENERAL_DOCUMENTATION")))) '()))))
     ;; a differential's element points at what it derives from (the snapshot's element of its id):
     ;; its value set is drawn in the unchanged style, and a strength it does not state is that one's
     (define base-of
       (and diff? (let ([by-id (for/hash ([x (in-list (lst (ref sd 'snapshot) 'element))] #:when (str x 'id)) (values (str x 'id) x))])
                    (lambda (e) (hash-ref by-id (or (str e 'id) "") #f)))))
     (define rows (append* (for/list ([e (in-list bound)]) (item-rows cx e desc? (and base-of (base-of e))))))
     (compose-xhtml
      (append (if headings? (list (el "h4" '() (list (txt (phrase (if diff? "STRUC_DEF_TERM_BIND" "STRUC_DEF_TERM_BINDS")))))) '())
              (list (el "table" (list (cons "class" "list") (cons "data-fhir" "generated-heirarchy")) (cons header rows))))
      #:pretty? #t)]))

;; item-rows : tx Element boolean Element|#f -> (listof Node)   txItem: the binding's row, then a
;; row an additional binding; `base` is what a differential's element derives from
(define (item-rows cx e desc? base)
  (define bnd (ref e 'binding))
  (define (td . kids) (el "td" '() kids))
  (define inherited? (and base #t))
  (define strength-inherited? (and base (not (str bnd 'strength)) #t))
  (define strength (or (str bnd 'strength) (and base (str (ref base 'binding) 'strength))))
  (define (unchanged on? attrs) (if on? (append attrs (list (cons "class" "unchangedStyle"))) attrs))
  (define path
    (if (and (= (length (lst e 'type)) 1) (equal? (str (car (lst e 'type)) 'code) "Extension"))
        (string-append (str e 'id) "<br/>[" (string-join (lst (car (lst e 'type)) 'profile) ", ") "]")
        (str e 'id)))
  (define vs-td-attrs (if (str bnd 'description) (list (cons "title" (str bnd 'description))) '()))
  (define main
    (el "tr" '()
        (append
         (list (td (txt (insert-breaking-spaces (or path ""))))
               (td (txt "Base"))
               (if strength
                   (td (el "a" (unchanged strength-inherited? (list (cons "href" (string-append (tx-core cx) "terminologies.html#Enumeration[" strength "]"))))
                           (list (txt strength))))
                   (td)))
         (value-set-cells cx vs-td-attrs (str bnd 'valueSet) inherited?)
         (if desc? (list (if (str bnd 'description) (apply td (markdown-nodes (str bnd 'description))) (td))) '()))))
  (cons main
        (for/list ([a (in-list (additionals bnd))])
          (el "tr" '()
              (append
               (list (td) (td (txt (phrase (if (additional-any? a) "ADD_BIND_TX_ANY" "ADD_BIND_TX_ALL"))))
                     (if (additional-purpose a) (td (purpose-node (tx-core cx) (additional-purpose a))) (td)))
               (value-set-cells cx (if (additional-doco a) (list (cons "title" (additional-doco a))) '()) (additional-value-set a) #f)
               (if desc? (list (if (additional-doco a) (apply td (markdown-nodes (additional-doco a))) (td))) '()))))))

;; value-set-cells : tx attrs string|#f boolean -> (listof Node)   txValueSetCells: the value set's
;; cell, its version's and its source's; an inherited value set's link in the unchanged style
(define (value-set-cells cx attrs uri inherited?)
  (define (a href . kids) (el "a" (if inherited? (list (cons "href" href) (cons "class" "unchangedStyle")) (list (cons "href" href))) kids))
  (define u (and uri (string-trim uri)))
  (define d (and u ((tx-defs cx) u)))
  (define fetched (and u (not d) ((tx-fetched cx) (canonical-url u))))
  (define vs (cond [d (def-resource d)] [fetched (car fetched)] [else #f]))
  (define copy (el "button" (list (cons "data-clipboard-text" (or uri "")) (cons "title" (phrase "SDR_CLICK_COPY"))
                                  (cons "class" "btn-copy") (cons "aria-label" "copy"))
                   '()))
  (define stated (and u (let ([i (string-index u #\|)]) (and i (substring u (add1 i))))))
  (cond
    [(not vs)
     (define loinc (and u (string-prefix? u "http://loinc.org/vs/") (substring u 20)))
     (list (el "td" attrs
               (cond
                 [loinc (list (a (string-append "https://loinc.org/" loinc) (txt (string-append "LOINC " loinc))))]
                 [(and u (regexp-match? #rx"^https?://" u)) (list (a u (txt u)) copy)]
                 [else (list (txt (or u "")))]))
           (version-cell #f stated #f #f #f)
           (el "td" '() (list (txt "Unknown"))))]
    [else
     (define page (if d (def-path d) (cdr fetched)))
     (define name (or (str vs 'title) (str vs 'name) ""))
     (define external? (and fetched #t))
     (define this-package? (and d (def-package-id d) (not (and page (regexp-match? #rx"^https?://" page)))))
     (define from-package? (and d (def-package-id d) #t))
     (list (el "td" attrs
               (append (list (if page
                                 (a page (txt name))
                                 (a "??" (txt (string-append name " (" (phrase "STRUC_DEF_MISSING_LINK") ")"))))
                             copy)
                       (if external? (list (el "img" (list (cons "src" "external.png") (cons "alt" "")) '())) '())))
           (version-cell vs stated from-package? this-package? (str vs 'version))
           (source-cell cx d fetched page))]))

;; version-cell : ValueSet|#f string|#f boolean boolean string|#f -> Node   renderVersionReference
(define (version-cell vs stated from-package? this-package? actual)
  (define (cell title . kids) (el "td" (list (cons "title" title)) kids))
  (cond
    [(and stated actual (not (equal? stated actual)) from-package?)
     (cell (phrase "VS_VERSION_WILDCARD_BY_PACKAGE" stated actual) (txt (string-append "\U1F4CD" actual " → " stated)))]
    [stated (cell (phrase "VS_VERSION_STATED" stated) (txt (string-append "\U1F4CD" stated)))]
    [this-package? (cell (phrase "VS_VERSION_THIS_PACKAGE") (txt (string-append "\U1F4E6" (or actual "null"))))]
    [from-package? (cell (phrase "VS_VERSION_BY_PACKAGE" (or actual "null")) (txt (string-append "\U1F4E6" (or actual "null"))))]
    [actual (el "td" (list (cons "title" (phrase "VS_VERSION_FOUND" actual)) (cons "class" "xhtPieceDeEmphasized"))
                (list (txt (string-append "\u23FF" actual))))]
    [vs (cell (phrase "VS_VERSION_NONE" (phrase "GENERAL_VALUESET")) (txt "\u2205null"))]
    [else (cell (phrase "VS_VERSION_NOTHING" (phrase "GENERAL_VALUESET")) (txt (phrase "VS_VERSION_NOTHING_TEXT")))]))

;; source-cell : tx Def|#f Fetched|#f string|#f -> Node   where the value set comes from: the core
;; specification, this guide, another package (by its name and major.minor version), or the server
;; that answered it
(define (source-cell cx d fetched page)
  (define (cell link text) (el "td" '() (list (if link (el "a" (list (cons "href" link)) (list (txt text))) (txt text)))))
  (cond
    [(and d (def-package-id d))
     (cond
       [(core-package? (def-package-id d)) (cell (secure (tx-core cx)) (phrase "SDR_SRC_FHIR"))]
       [(not (and page (regexp-match? #rx"^https?://" page))) (cell #f (phrase "SDR_SRC_IG"))]
       [else
        (define m (def-package d))
        (cell (def-package-web d) (string-append (package-name m (def-package-id d)) " v" (major-minor (or (str m 'version) ""))))])]
    [fetched
     (define base (car (regexp-match #rx"^.*?(?=/ValueSet/|$)" (cdr fetched))))
     (define host (let ([m (regexp-match #rx"^[a-z]+://([^/:]+)" base)]) (if m (cadr m) base)))
     (cell base host)]
    [else (cell #f "unknown?")]))

(define (core-package? id) (regexp-match? #rx"^hl7[.]fhir[.]r[0-9]+b?[.]core$" id))
(define (secure u) (if (string-prefix? u "http://") (string-append "https://" (substring u 7)) u))
(define (major-minor v) (let ([ps (string-split v ".")]) (if (>= (length ps) 2) (string-append (first ps) "." (second ps)) v)))

;; package-name : manifest string -> string   getSourcePackageName: the names it knows by canonical,
;; else the package's title before any parenthesis, else its id
(define package-names
  (hash "http://terminology.hl7.org" "THO" "http://hl7.org/fhir/us/core" "US Core"
        "http://fhir.org/packages/us.nlm.vsac" "VSAC" "http://fhir.org/packages/fhir.dicom" "DICOM"))
(define (package-name m id)
  (define title (str m 'title))
  (cond [(hash-ref package-names (or (str m 'canonical) "") #f)]
        [(not title) id]
        [(string-contains? title "(") (string-replace (car (string-split title "(")) ")" "")]
        [else title]))

(define (string-index s ch) (for/first ([c (in-string s)] [i (in-naturals)] #:when (char=? c ch)) i))

(module+ test
  (require rackunit)
  (check-equal? (insert-breaking-spaces "Observation.language") "Observation.language")
  (check-equal? (insert-breaking-spaces "Observation.subject.type") "Observation.subject.\u200Btype")
  (define cx (tx (lambda (u) #f) (lambda (u) #f) "http://hl7.org/fhir/R4/"))
  (define sd (hasheq 'snapshot (hasheq 'element '())))
  (check-equal? (terminology-table cx sd (list (hasheq 'id "X" 'path "X")) #:diff? #f) "")
  (define html (terminology-table cx sd (list (hasheq 'id "X.a" 'path "X.a" 'binding (hasheq 'strength "required" 'valueSet "http://example.org/vs"))) #:diff? #f))
  (check-true (string-contains? html "terminologies.html#Enumeration[required]"))
  (check-true (string-contains? html "<td>Unknown</td>")))
