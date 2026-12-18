#lang racket/base
;;; profile-dictionary.rkt — a profile's data dictionary as the IG Publisher writes it: its
;;; StructureDefinitionRenderer.dict over the renderer's renderDict, generateElementInner and the
;;; functions they call (compareString, compareMarkdown, describeCardinality, describeTypes,
;;; describeBinding, renderValueDetail, invariants, getMapping, renderDictMappings, generateSlicing,
;;; describeObligations, describeXml), read from their source. The `dict`, `dict-active`,
;;; `dict-diff`, `dict-key` and `dict-ms` fragments; and, sharing its reading of mapping spaces, the
;;; publisher's mappingsClassic (`maps-classic`, `-all`, `-diff`, `-diff-all`).
;;;
;;; Data:
;;;   A Mode is the renderer's number, kept because the renderer reuses it: 1 the snapshot, 2 the
;;;   differential, 3 the must-support elements, 4 the key elements. A profiled extension is drawn
;;;   under 2 or 3 (its value's kind), which the renderer then reads as a mode.
;;;   A Content is (listof Node) | #f: what a row holds, #f (or nothing) for no row.
;;;   A Space is (cons link title): a mapping space of the core package (`other/mappingSpaces.details`)

(require racket/contract racket/list racket/string racket/match racket/port racket/runtime-path racket/set json
         (only-in xml read-xml document-element element? element-content pcdata? pcdata-string [element-name xml-element-name])
         file/untar file/gunzip
         fhir/kernel/extension-definition
         (only-in fhir/release release-of release-core-package)
         (only-in fhir/core/r4/extensions ext:elementdefinition-type-must-support ext:obligation-profile-flag)
         (only-in fhir/igtools/extensions ext:implied-type-slice ext:logical-target ext:type-profile-constraints)
         (only-in fhir/igtools/codes code:type-profile-constraints)
         (only-in fhir/core/r4/codes code:structure-definition-kind code:property-representation
                  code:binding-strength code:resource-slicing-rules)
         fhir/site/xhtml fhir/site/phrases fhir/site/definitions
         (only-in fhir/site/table java-hash-order)
         (only-in fhir/site/commonmark commonmark->html)
         (submod fhir/site/profile-table shared))

(provide (contract-out
          [dictionary (->* (ctx? hash? (listof hash?) (integer-in 1 4) string?) (#:profiled-out? boolean?) string?)]
          [classic-mappings (-> string? hash? boolean? boolean? string?)]
          [package-file (-> path-string? (listof string?) (or/c string? #f))]
          [spec-links (-> string? set? (-> string? string?))]
          [spec-targets (-> hash? set?)]
          [mapping-spaces (-> hash? hash?)]))

(define (ref h k [d #f]) (if (hash? h) (hash-ref h k d) d))
(define (str h k) (let ([v (ref h k)]) (and (string? v) v)))
(define (lst h k) (let ([v (ref h k)]) (if (list? v) v '())))
(define (has? h k) (let ([v (ref h k)]) (and v (not (null? v)) (not (equal? v "")))))
(define (path-of e) (or (str e 'path) ""))
(define (id-of e) (or (str e 'id) (path-of e)))
(define (tail p)   ; what follows the last dot
  (let loop ([i (string-length p)])
    (cond [(zero? i) p] [(char=? (string-ref p (sub1 i)) #\.) (substring p i)] [else (loop (sub1 i))])))
(define (capitalize s) (if (string=? s "") s (string-append (string-upcase (substring s 0 1)) (substring s 1))))
(define (has-extension? h url) (for/or ([x (in-list (lst h 'extension))]) (equal? (str x 'url) url)))
(define (ext-url d) (extension-definition-url d))
(define (prohibited? e) (equal? (str e 'max) "0"))

(define snap 1) (define diff 2) (define ms 3) (define key 4)

;; ---- nodes ------------------------------------------------------------------------------------
(define (a href . kids) (el "a" (list (cons "href" href)) kids))
(define (b . kids) (el "b" '() kids))
(define (span clss . kids) (el "span" (list (cons "class" clss)) kids))
(define (code-el s) (el "code" '() (list (txt s))))
(define br (el "br" '() '()))
(define (unchanged . kids) (el "span" (list (cons "class" "unchangedStyle")) kids))
(define (removed . kids) (el "span" (list (cons "class" "removedStyle")) kids))

;; linked : string|#f (listof Node) -> (listof Node)   XhtmlNode.ah: an anchor, or (no href) the
;; content where it stands
(define (linked href content) (if href (list (el "a" (list (cons "href" href)) content)) content))

;; text-or-code : boolean string -> (listof Node)   txOrCode: code shows each line, spaces kept
(define (text-or-code code? s)
  (if code?
      (list (el "code" '() (add-between (for/list ([l (in-list (regexp-split #rx"\r?\n" s))])
                                          (txt (string-replace l " " "\u00A0")))
                                        br)))
      (list (txt s))))

;; one-value : string|#f boolean string boolean -> (listof Node)   `ah(link).txOrCode(...)` and the
;; external image after it when asked
(define (one-value link code? s external?)
  (linked link (append (text-or-code code? s)
                       (if external? (list (txt " ") (el "img" (list (cons "src" "external.png") (cons "alt" "")) '())) '()))))

;; compare-string : string|#f string|#f string|#f string|#f Mode ... -> Content   compareString
(define (compare-string new nlink old olink mode #:external-new? [ext-n #f] #:external-old? [ext-o #f] #:code? [code? #f])
  (define (blank? s) (or (not s) (string=? s "")))
  (cond
    [(not (= mode key)) (and new (one-value nlink code? new ext-n))]
    [(blank? old) (if (blank? new) #f (one-value nlink code? new ext-n))]
    [(blank? new) (list (apply removed (one-value olink code? old ext-o)))]
    [(string=? old new) (list (apply unchanged (one-value nlink code? new ext-n)))]
    [(string-prefix? new old)
     (append (list (apply unchanged (one-value olink code? old ext-o)))
             (linked nlink (append (list (txt (substring new (string-length old))))
                                   (if ext-n (list (txt " ") (el "img" (list (cons "src" "external.png") (cons "alt" "")) '())) '()))))]
    [else (append (one-value nlink code? new ext-n) (list (apply removed (one-value olink code? old ext-o))))]))

;; ---- markdown ---------------------------------------------------------------------------------
;; current-spec-links : (parameter (string -> string))   what preProcessMarkdown does to links: set
;; by `dictionary` to the core package's (spec-links), the identity otherwise
(define current-spec-links (make-parameter values))

;; spec-links : string (setof string) -> (string -> string)   processRelativeUrls as preProcessMarkdown
;; calls it: an inline link `](page…)` that is relative (not absolute, not `..`) and to a page the
;; specification publishes (its spec.internals targets), or else one the publisher's list names
;; (isLikelySourceURLReference), is made absolute under the specification's path
(define (spec-links core targets)
  (lambda (md)
    (regexp-replace* #rx"\\]\\(([^)]*)\\)" md
                     (lambda (all url)
                       (define file (car (string-split (string-append url " ") "#")))
                       (define page (let ([m (regexp-match #rx"^(.*?)\\.html" url)]) (and m (cadr m))))
                       (if (and (not (regexp-match? #rx"^[a-z]+:" url)) (not (string-prefix? url ".."))
                                (or (set-member? targets (string-trim file))
                                    (and page (or (member page (base-pages)) (string-prefix? url "extension-")))))
                           (string-append "](" core url ")")
                           all)))))
;; markdown-nodes : string -> (listof Node)   processMarkdown read back by parseMDFragment; its
;; relative links to the specification's pages made absolute first (preProcessMarkdown)
;; (a description is rendered for every table of a profile that shows it: its HTML is kept by its text)
(define markdown-html (make-weak-hash))
(define (markdown-nodes md)
  (define html (let ([text ((current-spec-links) md)])
                 (hash-ref! markdown-html text (lambda () (or (commonmark->html text) "")))))
  (or (parse-xhtml-fragment html) (list (txt html))))

;; font-fixed : (listof Node) -> (listof Node)   fixFontSizes: p and li with no style take 11px
(define (font-fixed ns)
  (for/list ([n (in-list ns)])
    (cond
      [(el? n)
       (define attrs (el-attrs n))
       (define attrs* (if (and (member (el-name n) '("p" "li")) (not (assoc "style" attrs)))
                          (append attrs (list (cons "style" "font-size: 11px")))
                          attrs))
       (el (el-name n) attrs* (font-fixed (el-children n)))]
      [else n])))

;; with-class : (listof Node) string -> (listof Node)   each element given a class (clss)
(define (with-class ns clss)
  (for/list ([n (in-list ns)])
    (if (el? n) (el (el-name n) (append (filter (lambda (p) (not (equal? (car p) "class"))) (el-attrs n)) (list (cons "class" clss))) (el-children n)) n)))

;; compare-markdown : string|#f (string|'none|#f) Mode -> Content   compareMarkdown; 'none: the compare
;; element is there and this element of it is empty (a primitive Java holds, with no value)
(define (compare-markdown md old mode)
  (define old-value (and (string? old) old))
  (cond
    [(or (not old) (= mode diff))
     (and md (let ([ns (markdown-nodes md)]) (and (pair? ns) (font-fixed ns))))]
    [(equal? old-value md) (and md (with-class (markdown-nodes md) "unchangedStyle"))]
    [else
     (append (if md (markdown-nodes md) '())
             (if old-value
                 (list br (el "div" (list (cons "class" "removedStyle")) (markdown-nodes old-value)))
                 '()))]))

;; ---- the elements -----------------------------------------------------------------------------
;; anchor-lists : Elements -> (values (vectorof (listof string)) (vectorof boolean))   generateAnchors
;; and checkInScope over the elements in order: each element's anchors (a later element takes an
;; anchor an earlier one had), and which are out of scope (under an element that is, or is
;; prohibited)
(define (anchor-lists elements)
  (define n (length elements))
  (define lists (make-vector n '()))
  (define excluded (make-vector n #f))
  (define all (make-hash))
  (for/fold ([stack '()]) ([e (in-list elements)] [i (in-naturals)])
    ;; the stack: indices of the element and its ancestors, the element last
    (define kept (let pop ([s stack])
                   (if (and (pair? s) (not (string-prefix? (path-of e) (string-append (path-of (list-ref elements (car s))) "."))))
                       (pop (cdr s)) s)))
    (define st (cons i kept))
    (define chain (reverse st))
    (define names
      (for/fold ([names (list (id-of (list-ref elements (car chain))))]) ([j (in-list (cdr chain))])
        (define ed (list-ref elements j))
        (define name (tail (path-of ed)))
        (define aliases
          (cond
            [(string-suffix? name "[x]")
             (cons name
                   (append*
                    (for/list ([tc (in-list (remove-duplicates (map type-code (lst ed 'type))))])
                      (define c (string-replace name "[x]" (capitalize tc)))
                      (list c (string-append name ":" c) (string-append c ":" c)))))]
            [(has? ed 'sliceName) (list (string-append name ":" (str ed 'sliceName)))]
            [else (list name)]))
        (for*/list ([l (in-list names)] [al (in-list aliases)]) (string-append l "." al))))
    (define own
      (for/fold ([acc '()] #:result (reverse acc)) ([s (in-list names)])
        (define prev (hash-ref all s #f))
        (cond
          [(not prev) (hash-set! all s i) (cons s acc)]
          [(string-suffix? s "[x]") acc]
          [else (vector-set! lists prev (remove s (vector-ref lists prev)))
                (hash-set! all s i) (cons s acc)])))
    (vector-set! lists i own)
    (when (>= (length st) 3)
      (define parent (cadr st))
      (when (or (vector-ref excluded parent) (prohibited? (list-ref elements parent)))
        (vector-set! excluded i #t)))
    st)
  (values lists excluded))

;; the self link's icon
(define link-icon-path "M1520 1216q0-40-28-68l-208-208q-28-28-68-28-42 0-72 32 3 3 19 18.5t21.5 21.5 15 19 13 25.5 3.5 27.5q0 40-28 68t-68 28q-15 0-27.5-3.5t-25.5-13-19-15-21.5-21.5-18.5-19q-33 31-33 73 0 40 28 68l206 207q27 27 68 27 40 0 68-26l147-146q28-28 28-67zm-703-705q0-40-28-68l-206-207q-28-28-68-28-39 0-68 27l-147 146q-28 28-28 67 0 40 28 68l208 208q27 27 68 27 42 0 72-31-3-3-19-18.5t-21.5-21.5-15-19-13-25.5-3.5-27.5q0-40 28-68t68-28q15 0 27.5 3.5t25.5 13 19 15 21.5 21.5 18.5 19q33-31 33-73zm895 705q0 120-85 203l-147 146q-83 83-203 83-121 0-204-85l-206-207q-83-83-83-203 0-123 88-209l-88-88q-86 88-208 88-120 0-204-84l-208-208q-84-84-84-204t85-203l147-146q83-83 203-83 121 0 204 85l206 207q83 83 83 203 0 123-88 209l88 88q86-88 208-88 120 0 204 84l208 208q84 84 84 204z")

;; self-link : string -> Node   link: the anchor to the element, with the link icon
(define (self-link href)
  (el "a" (list (cons "href" href) (cons "title" "link to here") (cons "class" "self-link"))
      (list (el "svg" (list (cons "xmlns" "http://www.w3.org/2000/svg") (cons "viewBox" "0 0 1792 1792")
                            (cons "xmlns:xlink" "http://www.w3.org/1999/xlink")
                            (cons "width" "16") (cons "height" "16") (cons "class" "self-link"))
                (list (el "path" (list (cons "d" link-icon-path)) '()))))))

;; dictionary : ctx Profile Elements Mode string #:profiled-out? -> string   dict: the guidance
;; paragraph and the table of the elements given
(define (dictionary cx sd elements mode prefix #:profiled-out? [profiled-out? #t])
  (parameterize ([current-spec-links (spec-links (ctx-core cx) (spec-targets sd))])
    (dictionary* cx sd elements mode prefix profiled-out?)))
(define (dictionary* cx sd elements mode prefix profiled-out?)
  (define-values (lists excluded) (anchor-lists elements))
  (define spaces (mapping-spaces sd))
  (define base-sd (and (= mode diff) (str sd 'baseDefinition) (resolve cx (str sd 'baseDefinition))))
  (define (by-id sd* id) (and sd* (for/first ([x (in-list (lst (ref sd* 'snapshot) 'element))] #:when (equal? (str x 'id) id)) x)))
  (define implied-url (ext-url ext:implied-type-slice))
  (define rows
    (let loop ([es elements] [i 0] [idx 0] [acc '()])
      (cond
        [(null? es) (reverse acc)]
        [else
         (define ec (car es))
         (define shown? (and (or profiled-out? (not (prohibited? ec)))
                             (not (vector-ref excluded idx))
                             (not (has-extension? ec implied-url))))
         (define out
           (cond
             [(not shown?) '()]
             [else
              (define compare
                (cond [(= mode diff) (by-id base-sd (str ec 'id))]
                      [(= mode key)
                       (define bp (str (ref ec 'base) 'path))
                       (define core-sd (and bp (resolve cx (core-definition-url (car (string-split bp "."))))))
                       (define e (and core-sd (by-id core-sd bp)))
                       (and e (as-loaded e (str core-sd 'version) (ctx-core cx)
                                         (car (regexp-match #rx"^.*/" (car (string-split (str core-sd 'url) "StructureDefinition/"))))))]
                      [else #f]))
              (define anchors (cons (string-append prefix (id-of ec))
                                    (for/list ([s (in-list (vector-ref lists idx))] #:unless (equal? s (id-of ec)))
                                      (string-append prefix s))))
              (define head
                (el "tr" '()
                    (list (el "td" (list (cons "colspan" "2") (cons "class" "structure"))
                              (list (apply span "self-link-parent"
                                          (append (for/list ([s (in-list anchors)]) (el "a" (list (cons "name" s)) (list (txt "  "))))
                                                  (list (el "span" (list (cons "style" "color: grey")) (list (txt (number->string i))))
                                                        (b (txt (string-append ". " (id-of ec))))
                                                        (self-link (string-append "#" prefix (id-of ec)))))))))))
              (cons head
                    (cond
                      [(profiled-extension? ec)
                       (define ext (resolve cx (car (lst (car (lst ec 'type)) 'profile))))
                       (cond
                         [(not ext) (element-rows cx sd ec 1 #f compare #f spaces elements)]
                         [else
                          (define value (extension-value-definition ext))
                          (element-rows cx sd ec (if (or (not value) (prohibited? value)) 2 3) value compare value spaces elements)])]
                      [else
                       (append (element-rows cx sd ec mode #f compare #f spaces elements)
                               (if (has? ec 'slicing) (slicing-rows cx ec compare mode) '()))]))]))
         (loop (cdr es) (+ i (if shown? 2 1)) (add1 idx) (append (reverse (append out (list (txt "\r\n")))) acc))])))
  (compose-xhtml
   (list (el "p" '() (list (txt (string-append (phrase "SDR_GUIDANCE_PFX") " "))
                           (a "https://build.fhir.org/ig/FHIR/ig-guidance/readingIgs.html#data-dictionaries" (txt (phrase "SDR_GUIDANCE_HERE")))
                           (txt (string-append " " (phrase "SDR_GUIDANCE_SFX")))))
         (el "table" (list (cons "class" "dict") (cons "data-fhir" "generated")) rows))
   #:breaks? #f))

;; as-loaded : Element string|#f string string -> Element   a core element as the publisher's context
;; holds it: the canonicals of the specification's own (under `base`) it binds or types with pinned
;; to the release's version, and the links of its markdown that are relative to the specification
;; (processRelativeUrls: `](x.html…)` with x one of the specification's pages the publisher's
;; list names, or an `extension-` page) made absolute under its path
(define (as-loaded e version core base)
  (define (pin u) (if (and version (string? u) (string-prefix? u base) (not (string-contains? u "|"))) (string-append u "|" version) u))
  (define (absolute md)
    (regexp-replace* #rx"\\]\\(([^)]*)\\)" md
                     (lambda (all url)
                       (define page (let ([m (regexp-match #rx"^(.*?)\\.html" url)]) (and m (cadr m))))
                       (if (and page (not (regexp-match? #rx"^[a-z]+:" url)) (not (string-prefix? url ".."))
                                (or (member page (base-pages)) (string-prefix? url "extension-")))
                           (string-append "](" core url ")")
                           all))))
  (define b (ref e 'binding))
  (define e1 (if (and (hash? b) (str b 'valueSet)) (hash-set e 'binding (hash-set b 'valueSet (pin (str b 'valueSet)))) e))
  (define e2 (if (pair? (lst e1 'type))
                 (hash-set e1 'type (for/list ([t (in-list (lst e1 'type))])
                                      (for/fold ([t t]) ([k (in-list '(profile targetProfile))] #:when (pair? (lst t k)))
                                        (hash-set t k (map pin (lst t k))))))
                 e1))
  (for/fold ([e e2]) ([k (in-list '(definition comment requirements))] #:when (str e2 k))
    (hash-set e k (absolute (str e k)))))

;; base-pages : -> (listof string)   the specification's pages the publisher makes links absolute to
(define-runtime-path base-pages-file "publisher-base-pages.rktd")
(define base-pages-list #f)
(define (base-pages)
  (unless base-pages-list (set! base-pages-list (call-with-input-file base-pages-file read)))
  base-pages-list)

;; profiled-extension? : Element -> boolean   isProfiledExtension
(define (profiled-extension? e)
  (define ts (lst e 'type))
  (and (= (length ts) 1) (equal? (type-code (car ts)) "Extension") (pair? (lst (car ts) 'profile))))

;; ---- a row ------------------------------------------------------------------------------------
;; first-cell : ctx string string|#f -> Node   addFirstCell
(define (first-cell cx name def-ref)
  (el "td" (if (<= (string-length name) 16) (list (cons "style" "white-space: nowrap")) '())
      (list (if def-ref
                (a (if (regexp-match? #rx"^[a-z]+:" def-ref) def-ref (string-append (ctx-core cx) def-ref)) (txt name))
                (txt name)))))

;; row : ctx string string|#f Content -> (listof Node)   tableRow: a row when there is content
(define (row cx name def-ref content)
  (cond
    [(not content) '()]
    [(string? content) (if (string=? content "") '() (list (el "tr" '() (list (first-cell cx name def-ref) (el "td" '() (list (txt content)))))))]
    [(null? content) '()]
    [else (list (el "tr" '() (list (first-cell cx name def-ref) (el "td" '() content))))]))

;; ---- generateElementInner ---------------------------------------------------------------------
(define (element-rows cx sd d mode value compare compare-value spaces elements)
  (define root? (not (string-contains? (path-of d) ".")))
  (define sliced-extension? (and (has? d 'sliceName) (regexp-match? #rx"[.](extension|modifierExtension)$" (path-of d))))
  (define cmp (and compare (not sliced-extension?) compare))
  (define (r name def-ref content) (row cx name def-ref content))
  (append
   (if (has? d 'sliceName)
       (append (r (phrase "STRUC_DEF_SLICE_NAME") "profiling.html#slicing"
                  (compare-string (str d 'sliceName) #f (and compare (str compare 'sliceName)) #f mode))
               (r (phrase "STRUC_DEF_CONSTRAINING") "profiling.html#slicing"
                  (let ([v (ref d 'sliceIsConstraining 'absent)]) (compare-string (and (boolean? v) (if v "true" "false")) #f #f #f mode))))
       '())
   (r (phrase "GENERAL_DEFINITION") #f (compare-markdown (str d 'definition) (and cmp (or (str cmp 'definition) 'none)) mode))
   (r (phrase "STRUC_DEF_SHORT") #f (compare-string (str d 'short) #f (and compare (str compare 'short)) #f mode))
   (r (phrase "GENERAL_COMMENTS") #f (compare-markdown (str d 'comment) (and cmp (or (str cmp 'comment) 'none)) mode))
   (r (phrase "GENERAL_NOTE") #f (business-id-warning cx (tail (path-of d))))
   (r (phrase "STRUC_DEF_CONTROL") "conformance-rules.html#conformance" (describe-cardinality d compare mode))
   (r (phrase "GENERAL_BINDING") "terminologies.html" (describe-binding cx d compare mode))
   (if (has? d 'contentReference)
       (r (phrase "GENERAL_TYPE") #f (string-append (phrase "STRUC_DEF_SEE") (substring (str d 'contentReference) 1)))
       (r (phrase "GENERAL_TYPE") "datatypes.html" (describe-types cx (lst d 'type) #f compare mode value compare-value)))
   (r (phrase "STRUC_DEF_AGGREGATION") "elementdefinition-definitions.html#ElementDefinition.type.aggregation" (describe-aggregation d))
   (if (and (string-suffix? (path-of d) "[x]") (not (prohibited? d)))
       (list (el "tr" '() (list (first-cell cx (phrase "STRUC_DEF_NOTE_X") #f)
                                (el "td" '() (list (txt (string-append (phrase "STRUC_DEF_SEE") " "))
                                                   (a (string-append (ctx-core cx) "formats.html#choice") (txt (phrase "STRUC_DEF_CHOICE_DATA_TYPE")))
                                                   (txt (string-append " " (phrase "STRUC_DEF_FURTHER_INFO"))))))))
       '())
   (r (phrase "STRUC_DEF_MODIFIER") "conformance-rules.html#ismodifier" (present-modifier d compare mode))
   (if (for/or ([t (in-list (lst d 'type))]) (let ([c (str t 'code)]) (and c (primitive? cx c))))
       (r (phrase "STRUC_DEF_PRIMITIVE") "elementdefinition.html#primitives" (phrase "STRUC_DEF_PRIM_ELE"))
       '())
   (r (phrase "STRUC_DEF_MUST_SUPPORT") "conformance-rules.html#mustSupport"
      (let ([v (hash-ref d 'mustSupport 'absent)])
        (compare-string (cond [(eq? v #t) "true"] [(eq? v #f) "false"] [else #f]) #f
                        (and compare (eq? (ref compare 'mustSupport) #t) "true") #f mode)))
   (if (eq? (ref d 'mustSupport) #t)
       (cond
         [(for/or ([t (in-list (lst d 'type))]) (type-must-support? t))
          (r (phrase "STRUC_DEF_MUST_SUPPORT_TYPES") "datatypes.html" (describe-types cx (lst d 'type) #t compare mode #f #f))]
         [(has-choices? (lst d 'type)) (r (phrase "STRUC_DEF_MUST_SUPPORT_TYPES") "datatypes.html" (phrase "STRUC_DEF_NO_MUST_SUPPORT"))]
         [else '()])
       '())
   (if (and root? (equal? (str sd 'kind) (code:structure-definition-kind "logical")))
       (r (phrase "STRUC_DEF_LOGICAL") #f
          (let ([lt (for/first ([x (in-list (lst sd 'extension))] #:when (equal? (str x 'url) (ext-url ext:logical-target))) x)])
            (cond [(not lt) (phrase "STRUC_DEF_NOT_MARK")]
                  [(not (hash-has-key? lt 'valueBoolean)) (phrase "STRUC_DEF_NOT_MARK")]
                  [else (phrase "STRUC_DEF_NOT_MARK")])))
       '())
   (r (phrase "GENERAL_OBLIG") #f (describe-obligations cx sd d root?))
   (r (phrase "STRUC_DEF_XML_FORM") #f (describe-xml d))
   (if (and (not (= mode diff)) (boolean? (ref d 'isSummary 'absent)))
       (r (phrase "GENERAL_SUMM") "search.html#summary" (if (ref d 'isSummary) "true" "false"))
       '())
   (r (phrase "STRUC_DEF_REQUIREMENTS") #f (compare-markdown (str d 'requirements) (and cmp (or (str cmp 'requirements) 'none)) mode))
   (r (phrase "STRUC_DEF_LABEL") #f (compare-string (str d 'label) #f (and compare (str compare 'label)) #f mode))
   (r (phrase "STRUC_DEF_ALT_NAME") #f (compare-list (lst d 'alias) (and cmp (lst cmp 'alias)) mode))
   (r (phrase "STRUC_DEF_MIN_VALUE") #f (value-detail cx d 'minValue compare mode))
   (r (phrase "STRUC_DEF_MAX_VALUE") #f (value-detail cx d 'maxValue compare mode))
   (r (phrase "GENERAL_MAX_LENGTH") #f
      (compare-string (let ([m (ref d 'maxLength)]) (and (exact-integer? m) (number->string m))) #f
                      (and compare (exact-integer? (ref compare 'maxLength)) (number->string (ref compare 'maxLength))) #f mode))
   (r (phrase "STRUC_DEF_MEAN_MISS") #f (or (str d 'meaningWhenMissing) ""))
   (r (phrase "STRUC_DEF_FIXED") #f (value-detail cx d 'fixed compare mode))
   (r (phrase "STRUC_DEF_PATT_VALUE") "elementdefinition-definitions.html#ElementDefinition.pattern_x_" (value-detail cx d 'pattern compare mode))
   (r (phrase "GENERAL_EXAMPLE") #f (examples cx d))
   (r (phrase "STRUC_DEF_INVAR") #f (invariants (lst d 'constraint) (and compare (lst compare 'constraint)) mode))
   (r (phrase "STRUC_DEF_LOINC") #f (mapping-of sd d loinc-mapping compare mode))
   (r (phrase "STRUC_DEF_SNOMED") #f (mapping-of sd d snomed-mapping compare mode))
   (r (phrase "STRUC_DEF_MAPPINGS") #f (dict-mappings cx sd d spaces))
   (list (txt "\r\n"))))

;; business-id-warning : ctx string -> Content
(define (business-id-warning cx name)
  (define (warn k anchor)
    (list (txt (string-append (phrase k) " ")) (a (string-append (ctx-core cx) "resource.html#" anchor) (txt (phrase "STRUC_DEF_DISCUSSION"))) (txt ")")))
  (cond [(equal? name "identifier") (warn "STRUC_DEF_BUSINESS_ID" "identifiers")]
        [(equal? name "version") (warn "STRUC_DEF_BUSINESS_VERID" "versions")]
        [else #f]))

;; describe-cardinality : Element Element|#f Mode -> Content
(define (describe-cardinality d compare mode)
  (define min (ref d 'min)) (define max (str d 'max))
  (define min-s (number->string (if (exact-integer? min) min 0)))
  (define head
    (cond
      [(or (not compare) (= mode diff))
       (cond [(and (not max) (not (exact-integer? min))) #f]
             [(not max) (list (txt min-s) (txt "..?"))]
             [else (list (txt min-s) (txt "..") (txt max))])]
      [else
       (append (or (compare-string min-s #f (number->string (let ([m (ref compare 'min)]) (if (exact-integer? m) m 0))) #f mode) '())
               (list (txt ".."))
               (or (compare-string max #f (str compare 'max) #f mode) '()))]))
  (define conds (compare-list (lst d 'condition) (and compare (lst compare 'condition)) mode))
  (and head (append head (if conds (append (list br (txt (string-append (phrase "STRUC_DEF_INVARIANT") " "))) conds) '()))))

;; compare-list : (listof string) (listof string)|#f Mode [string] -> Content   compareSimpleTypeLists
(define (compare-list items old mode [sep ", "] #:link [link #f])
  (define tagged (status-list items old mode equal?))
  (and (pair? tagged)
       (add-between* (for/list ([t (in-list tagged)])
                       (with-status (car t) (linked link (list (txt (cdr t))))))
                     (txt sep))))

;; status-list : (listof X) (listof X)|#f Mode (X X -> boolean) -> (listof (cons Status X))
;; StatusList: each item new, then the compared list merged (a match unchanged, else removed)
(define (status-list items old mode same?)
  (define base (for/list ([x (in-list items)]) (mcons 'new x)))
  (define extra
    (if (and old (not (= mode diff)))
        (for/fold ([acc '()] #:result (reverse acc)) ([o (in-list old)])
          (define found? (for/fold ([f #f]) ([p (in-list base)])
                           (if (same? (mcdr p) o) (begin (set-mcar! p 'unchanged) #t) f)))
          (if found? acc (cons (mcons 'removed o) acc)))
        '()))
  (for/list ([p (in-list (append base extra))]) (cons (mcar p) (mcdr p))))

(define (with-status status nodes)
  (case status
    [(unchanged) (list (apply unchanged nodes))]
    [(removed) (list (apply removed nodes))]
    [else nodes]))
(define (add-between* lists sep) (append* (add-between lists (list sep))))

;; present-modifier : Element Element|#f Mode -> Content
(define (present-modifier d compare mode)
  (define (bool h k) (let ([v (ref h k 'absent)]) (and (boolean? v) (if v "true" "false"))))
  (define x1 (compare-string (bool d 'isModifier) #f (and compare (bool compare 'isModifier)) #f mode))
  (define x2 (and x1 (compare-string (str d 'isModifierReason) #f (and compare (str compare 'isModifierReason)) #f mode)))
  (and x1 (if x2 (append x1 (list (txt (string-append " " (phrase "STRUC_DEF_BECAUSE") " "))) x2) x1)))

;; describe-aggregation : Element -> string
(define (describe-aggregation d)
  (define with (filter (lambda (t) (pair? (lst t 'aggregation))) (lst d 'type)))
  (string-join (for/list ([t (in-list with)])
                 (string-append (if (> (length with) 1) (string-append (type-code t) ": ") "") (string-join (lst t 'aggregation) ", ")))
               "; "))

;; ---- types ------------------------------------------------------------------------------------
(define type-ms-url (ext-url ext:elementdefinition-type-must-support))
(define (ms-flag? h) (for/or ([x (in-list (lst h 'extension))]) (and (equal? (str x 'url) type-ms-url) (eq? (ref x 'valueBoolean) #t))))
;; type-must-support? : TypeRef -> boolean   isMustSupport of a type
(define (type-must-support? t) (ms-flag? t))
;; canonicals-must-support? : TypeRef symbol -> boolean   isMustSupport of a type's profile list
(define (canonicals-must-support? t k)
  (for/or ([u (in-list (lst t (string->symbol (string-append "_" (symbol->string k)))))]) (and (hash? u) (ms-flag? u))))
(define (canonical-must-support? t k i)
  (define us (lst t (string->symbol (string-append "_" (symbol->string k)))))
  (and (< i (length us)) (hash? (list-ref us i)) (ms-flag? (list-ref us i))))

(define (has-choices? types)
  (or (> (length types) 1)
      (for/or ([t (in-list types)]) (or (> (length (lst t 'profile)) 1) (> (length (lst t 'targetProfile)) 1)))))

;; describe-types : ctx (listof TypeRef) boolean Element|#f Mode Element|#f Element|#f -> Content
(define (describe-types cx types ms-only? compare mode value compare-value)
  (cond
    [(null? types) #f]
    [else
     (define ctypes (if compare (lst compare 'type) '()))
     (define ms-count (length (filter type-must-support? types)))
     (define main
       (cond
         [(or (and (not ms-only?) (= (length types) 1) (<= (length ctypes) 1)) (and ms-only? (= ms-count 1)))
          (if (or (not ms-only?) (type-must-support? (car types)))
              (describe-type cx (car types) ms-only? (and (pair? ctypes) (car ctypes)) mode)
              '())]
         [else
          (define by-code (for/fold ([h (hash)]) ([t (in-list ctypes)]) (hash-set h (str t 'code) t)))
          (define-values (parts left)
            (for/fold ([parts '()] [left by-code]) ([t (in-list types)])
              (define ct (hash-ref left (str t 'code) #f))
              (values (if (or (not ms-only?) (type-must-support? t)) (cons (describe-type cx t ms-only? ct mode) parts) parts)
                      (hash-remove left (str t 'code)))))
          (append (if (> (length types) 1) (list (txt (string-append (phrase "STRUC_DEF_CHOICE_OF") " "))) '())
                  (add-between* (reverse parts) (txt ", "))
                  (append* (for/list ([t (in-list (for/list ([c (in-list (java-hash-order (for/list ([t (in-list ctypes)] #:when (hash-has-key? left (str t 'code))) (str t 'code))))]) (hash-ref left c)))])
                             (list (txt ", ") (apply removed (describe-type cx t ms-only? #f mode))))))]))
     (define secondary
       (and value
            (case mode
              [(2) (list (txt (string-append " " (phrase "STRUC_DEF_COMP_EX"))))]
              [(3) (append (list (txt (string-append " " (phrase "STRUC_DEF_EX_TYPE") " ")))
                           (or (describe-types cx (lst value 'type) #f compare-value mode #f #f) '())
                           (list (txt ")")))]
              [else #f])))
     (append main (or secondary '()))]))

;; type-link : ctx TypeRef -> string|#f   getLinkFor: the page of a type
;; type-link : ctx TypeRef -> string|#f   getLinkFor: a type's page (a type named by its url, a logical
;; model's, is found by that url)
(define (type-link cx t)
  (define tc (type-code t))
  (and tc (web-path cx (if (regexp-match? #rx"^[a-z]+://" tc) tc (core-definition-url tc)))))

;; describe-type : ctx TypeRef boolean TypeRef|#f Mode -> (listof Node)
(define (describe-type cx t ms-only? compare mode)
  (define tc (type-code t))
  (cond
    [(or (not tc) (string-prefix? tc "=")) '()]
    [else
     (define head
       (if (string-prefix? tc "xs:")
           (compare-string tc #f (and compare (type-code compare)) #f mode)
           (compare-string tc (type-link cx t) (and compare (type-code compare)) (and compare (type-link cx compare)) mode)))
     (define (linked-type) (list (unchanged (if (type-link cx t) (a (type-link cx t) (txt tc)) (code-el tc)))))
     (define profiles
       (if (or (and (not ms-only?) (or (pair? (lst t 'profile)) (and compare (pair? (lst compare 'profile)))))
               (canonicals-must-support? t 'profile))
           (canonicals cx t 'profile (and compare (lst compare 'profile)) ms-only? mode #t)
           '()))
     (define head* (or head '()))
     (define with-profiles
       (if (pair? profiles)
           (append (if head head* (linked-type)) (list (txt "(")) (add-between* profiles (txt ", ")) (list (txt ")")))
           head*))
     (define targets
       (if (or (and (not ms-only?) (or (pair? (lst t 'targetProfile)) (and compare (pair? (lst compare 'targetProfile)))))
               (canonicals-must-support? t 'targetProfile))
           (canonicals cx t 'targetProfile (and compare (lst compare 'targetProfile)) ms-only? mode #f)
           '()))
     (define shown? (or head (pair? profiles)))
     (append with-profiles
             (if (pair? targets)
                 (append (if shown? '() (linked-type)) (list (txt "(")) (add-between* targets (txt ", ")) (list (txt ")")))
                 '())
             (if (and (or (pair? (lst t 'targetProfile)) (and compare (pair? (lst compare 'targetProfile))))
                      (or (pair? (lst t 'aggregation)) (and compare (pair? (lst compare 'aggregation)))))
                 (or (compare-list (lst t 'aggregation) (and compare (lst compare 'aggregation)) mode
                                   #:link (string-append (ctx-core cx) "codesystem-resource-aggregation-mode.html#content"))
                     '())
                 '()))]))

;; canonicals : ctx TypeRef symbol (listof string)|#f boolean Mode boolean -> (listof (listof Node))
;; analyseProfiles and ResolvedCanonical.render: each profile linked to its page (else its url as
;; code), with the type-profile mark where the snapshot view asks for one
(define (canonicals cx t k old ms-only? mode mark?)
  (define items
    (for/list ([u (in-list (lst t k))] [i (in-naturals)] #:when (or (not ms-only?) (canonical-must-support? t k i)))
      (cons u i)))
  (define tagged (status-list items (and old (for/list ([u (in-list old)]) (cons u #f))) mode (lambda (x y) (equal? (car x) (car y)))))
  (for/list ([p (in-list tagged)])
    (define u (car (cdr p)))
    (define cr (resolve cx u))
    (define page (and cr (web-path cx u)))
    (with-status (car p)
                 (append (if page (list (a page (txt (present cr)))) (list (code-el u)))
                         (if (and mark? (not (= mode diff)) (not (eq? (car p) 'removed)) (cdr (cdr p)))
                             (type-profile-mark t (cdr (cdr p)))
                             '())))))

;; type-profile-mark : TypeRef index -> (listof Node)   renderTypeProfileMark(typeProfileMark)
(define (type-profile-mark t i)
  (define under (let ([ps (lst t '_profile)]) (and (< i (length ps)) (list-ref ps i))))
  (define mark (and (hash? under) (extension-value under ext:type-profile-constraints)))
  (define kind (cond [(equal? (type-code t) "Extension") #f]
                     [(equal? mark (code:type-profile-constraints "full")) #f]
                     [(member mark (list (code:type-profile-constraints "partial") (code:type-profile-constraints "none"))) mark]
                     [else (quote unmarked)]))
  (cond
    [(not kind) '()]
    [else
     (define hint (phrase (match kind
                            [(code:type-profile-constraints "partial") "STRUC_DEF_TP_PARTIAL"]
                            [(code:type-profile-constraints "none") "STRUC_DEF_TP_NONE"]
                            [_ "STRUC_DEF_TP_UNMARKED"])))
     (list (txt " ")
           (el "img" (list (cons "src" (if (equal? kind (code:type-profile-constraints "partial")) "icon-tp-partial.svg" "icon-tp-none.svg")) (cons "alt" hint)
                           (cons "title" hint) (cons "aria-label" hint) (cons "style" "vertical-align: baseline"))
               '()))]))

;; ---- binding ----------------------------------------------------------------------------------
;; conf : Binding -> string
(define (conf bnd)
  (string-append
   (match (str bnd 'strength)
     [#f (phrase "STRUC_DEF_FOR_CODE")]
     [(== (code:binding-strength "example")) (phrase "STRUC_DEF_EX_CODE")]
     [(== (code:binding-strength "preferred")) (phrase "STRUC_DEF_SHOULD_CODE")]
     [(== (code:binding-strength "extensible")) (phrase "STRUC_DEF_SUIT_SHALL_CODE")]
     [(== (code:binding-strength "required")) (phrase "STRUC_DEF_SHALL_CODE")]
     [_ "?sd-conf?"])
   " "))

;; describe-binding : ctx Element Element|#f Mode -> Content
(define (describe-binding cx d compare mode)
  (define bnd (ref d 'binding))
  (cond
    [(not (hash? bnd)) #f]
    [else
     (define cb (and compare (let ([b (ref compare 'binding)]) (if (hash? b) b (hasheq)))))   ; compare.getBinding(): made when absent
     (define desc
       (and (str bnd 'description)
            (if (memv mode (list snap ms))
                (markdown-nodes (str bnd 'description))
                (compare-markdown (str bnd 'description) (and (hash? cb) (str cb 'description)) mode))))
     (define extra (additional-binding-rows cx bnd #:full-doco (lambda (md) (list (el "div" (quote ()) (markdown-nodes md))))))
     (define grid (if (null? extra) '() (list (el "table" (list (cons "class" "grid") (cons "data-fhir" "generated")) extra))))
     (cond
       [(not (str bnd 'valueSet)) (if (null? extra) desc (append (or desc '()) grid))]
       [else
        (define vs (str bnd 'valueSet))
        (define-values (url display uri external?) (resolve-binding cx vs))
        (define span-kids
          (append (or (compare-string (conf bnd) #f (and (hash? cb) (conf cb)) #f mode) '())
                  (list (txt " "))
                  (or (compare-string display url (and (hash? cb) (str cb 'valueSet)) #f mode #:external-new? external?) '())
                  (if (or (str bnd 'strength) vs)
                      (append (list br (txt "("))
                              (if (str bnd 'strength)
                                  (list (a (string-append (ctx-core cx) "terminologies.html#" (str bnd 'strength)) (txt (str bnd 'strength))))
                                  '())
                              (if (and (str bnd 'strength) vs) (list (txt " ")) '())
                              (list (txt "to ")
                                    (span "copy-text-inline" (code-el vs)
                                          (el "button" (list (cons "class" "btn-copy") (cons "aria-label" "copy")
                                                             (cons "title" (phrase "STRUC_DEF_COPY_URL")) (cons "data-clipboard-text" vs))
                                              '()))
                                    (txt ")")))
                      '())))
        (append (list (el "span" '() span-kids))
                (cond
                  [(not desc) '()]
                  [(and (= (length desc) 1) (el? (car desc)) (equal? (el-name (car desc)) "p")) (cons (txt ": ") (el-children (car desc)))]
                  [else (cons br desc)])
                grid)])]))

;; ---- values -----------------------------------------------------------------------------------
;; value-of : Element symbol -> (cons symbol jsexpr)|#f   a choice's key (fixed, pattern, minValue…)
(define (value-of e stem)
  (define st (symbol->string stem))
  (for/first ([(k v) (in-hash e)]
              #:when (let ([ks (symbol->string k)])
                       (and (> (string-length ks) (string-length st)) (string-prefix? ks st)
                            (char-upper-case? (string-ref ks (string-length st))))))
    (cons k v)))

;; value-detail : ctx Element symbol Element|#f Mode -> Content   renderValueDetail
(define (value-detail cx d stem compare mode)
  (define v (value-of d stem))
  (define o (and compare (value-of compare stem)))
  (define name (element-name d v (if (memq stem '(fixed pattern)) #f (symbol->string stem))))
  (define (detail kv) (value-nodes cx kv name))
  (cond
    [(or (not (= mode key)) (not o)) (and v (detail v))]
    [(not v) (list (el "div" (list (cons "class" "removedStyle")) (detail o)))]
    [(equal? v o) (list (el "div" (list (cons "class" "unchangedStyle")) (detail v)))]
    [else (append (detail v) (list (el "div" (list (cons "class" "removedStyle")) (detail o))))]))

;; element-name : Element (cons symbol jsexpr)|#f string|#f -> string   valueElementName
(define (element-name d kv default)
  (define p (path-of d))
  (define name (or (if (string-contains? p ".") (tail p) default) "value"))
  (if (and (string-suffix? name "[x]") kv)
      (string-append (substring name 0 (- (string-length name) 3)) (value-type-name kv))
      name))

;; value-type-name : (cons symbol jsexpr) -> string   the type a key names, capitalised
(define (value-type-name kv)
  (regexp-replace #rx"^(fixed|pattern|minValue|maxValue|value|defaultValue)" (symbol->string (car kv)) ""))

;; value-nodes : ctx (cons symbol jsexpr) string -> (listof Node)   addValueDetail: JSON, then XML
(define (value-nodes cx kv name)
  (define v (cdr kv))
  (define oj
    (if (hash? v)
        (ordered-json cx (value-type cx (car kv)) v)
        (cons 'object (list (cons name v)))))
  (list (not-pretty (el "div" '() (list (el "pre" (list (cons "class" "json")) (list (el "code" '() (json-nodes cx oj))))
                            (el "pre" (list (cons "class" "xml")) (list (code-el (xml-text name (if (hash? v) oj v))))))))))

;; xml-text : string OrderedJson|scalar -> string   XmlParser's pretty form of a value, its root named
(define (xml-text name v)
  (define (scalar s) (cond [(string? s) s] [(eq? s #t) "true"] [(eq? s #f) "false"] [(number? s) (number->string s)] [else ""]))
  (define (esc s) (let* ([s (string-replace s "&" "&amp;")] [s (string-replace s "<" "&lt;")] [s (string-replace s "\"" "&quot;")]) s))
  (define (prop-ref props k) (let ([p (assoc k props)]) (and p (cdr p))))
  (define (elem name v indent)
    (match v
      [(cons 'array items) (append* (for/list ([x (in-list items)]) (elem name x indent)))]
      [(cons 'object props)
       (define attrs (string-append (if (prop-ref props "id") (format " id=\"~a\"" (esc (scalar (prop-ref props "id")))) "")
                                    (if (and (equal? name "extension") (prop-ref props "url")) (format " url=\"~a\"" (esc (scalar (prop-ref props "url")))) "")
                                    (if (and (equal? name "modifierExtension") (prop-ref props "url")) (format " url=\"~a\"" (esc (scalar (prop-ref props "url")))) "")))
       (define kids (for/list ([p (in-list props)]
                               #:unless (or (equal? (car p) "id") (and (member name '("extension" "modifierExtension")) (equal? (car p) "url"))
                                            (string-prefix? (car p) "_")))
                      p))
       (define lines
         (append* (for/list ([p (in-list kids)])
                    (define under (prop-ref props (string-append "_" (car p))))
                    (child (car p) (cdr p) under (string-append indent "  ")))))
       (if (null? lines)
           (list (format "~a<~a~a/>" indent name attrs))
           (append (list (format "~a<~a~a>" indent name attrs)) lines (list (format "~a</~a>" indent name))))]
      [_ (prim name v #f indent)]))
  (define (child name v under indent)
    (match v
      [(cons 'array items) (append* (for/list ([x (in-list items)]) (child name x #f indent)))]
      [(cons 'object _) (elem name v indent)]
      [_ (prim name v under indent)]))
  (define (prim name v under indent)
    (list (format "~a<~a value=\"~a\"/>" indent name (esc (scalar v)))))
  (string-join (elem name v "") "\n"))

;; examples : ctx Element -> Content   encodeValues
(define (examples cx d)
  (define exs (lst d 'example))
  (and (pair? exs)
       (add-between* (for/list ([ex (in-list exs)])
                       (define v (value-of ex 'value))
                       (list (b (txt (or (str ex 'label) "")) (txt ": "))
                             (txt (cond [(not v) ""]
                                        [(hash? (cdr v)) (pretty-json (ordered-json cx (value-type cx (string->symbol (regexp-replace #rx"^value" (symbol->string (car v)) "fixed"))) (cdr v)) "")]
                                        [(string? (cdr v)) (cdr v)]
                                        [(eq? (cdr v) #t) "true"] [(eq? (cdr v) #f) "false"]
                                        [else (number->string (cdr v))]))))
                     br)))

;; pretty-json : OrderedJson string -> string   JsonParser's pretty form
(define (pretty-json j indent)
  (match j
    [(cons 'object props)
     (if (null? props) "{}"
         (string-append "{\n" (string-join (for/list ([p (in-list props)])
                                            (string-append indent "  \"" (car p) "\" : " (pretty-json (cdr p) (string-append indent "  "))))
                                          ",\n")
                        "\n" indent "}"))]
    [(cons 'array items) (string-append "[" (string-join (for/list ([x (in-list items)]) (pretty-json x indent)) ", ") "]")]
    [(? string? s) (string-append "\"" (escape-json s) "\"")]
    [#t "true"] [#f "false"] ['null "null"]
    [n (number->string n)]))

;; ---- invariants -------------------------------------------------------------------------------
;; invariants : (listof Constraint) (listof Constraint)|#f Mode -> Content
(define (invariants items old mode)
  (define tagged (status-list (filter (lambda (c) (and (hash? c) (positive? (hash-count c)))) items) old mode equal?))
  (and (pair? tagged)
       (add-between*
        (for/list ([t (in-list tagged)])
          (define c (cdr t))
          (with-status (car t)
                       (append (list (el "b" (list (cons "title" (phrase "STRUC_DEF_FII"))) (list (txt (or (str c 'key) ""))))
                                     (txt ": "))
                               (if (str c 'human) (list (txt (str c 'human))) '())
                               (list (txt " ("))
                               (if (str c 'expression)
                                   (if (eq? (car t) 'new) (list (code-el (str c 'expression))) (list (txt (str c 'expression))))
                                   '())
                               (list (txt ")")))))
        br)))

;; ---- mappings ---------------------------------------------------------------------------------
(define loinc-mapping "http://loinc.org")
(define snomed-mapping "http://snomed.info")

;; mapping-of : Profile Element string Element|#f Mode -> Content   getMapping
(define (mapping-of sd d uri compare mode)
  (define id (for/last ([m (in-list (lst sd 'mapping))] #:when (equal? (str m 'uri) uri)) (str m 'identity)))
  (define (map-in e) (for/first ([m (in-list (lst e 'mapping))] #:when (equal? (str m 'identity) id)) (str m 'map)))
  (cond
    [(not id) #f]
    [else
     (define new (map-in d))
     (define blank? (lambda (s) (or (not s) (string=? s ""))))
     (cond
       [(and (blank? new) (not compare)) #f]
       [(not compare) (list (txt new))]
       [else
        (define old (map-in compare))
        (if (and (blank? new) (blank? old)) #f
            ;; Utilities.escapeXml of nothing is the empty string: the row is drawn, empty
            (compare-string (escape-xml (or new "")) #f (and old (escape-xml old)) #f mode))])]))

(define (escape-xml s)
  (if (for/or ([c (in-string s)]) (memv c '(#\& #\< #\> #\"))) (let* ([s (string-replace s "&" "&amp;")] [s (string-replace s "<" "&lt;")] [s (string-replace s ">" "&gt;")] [s (string-replace s "\"" "&quot;")]) s) s))

;; dict-mappings : ctx Profile Element (hash string -> Space) -> Content   renderDictMappings
(define (dict-mappings cx sd d spaces)
  (define picked
    (for*/list ([m (in-list (lst d 'mapping))]
                #:when (and (str m 'identity) (or (str m 'map) (str m 'comment)))
                [decl (in-value (for/last ([t (in-list (lst sd 'mapping))] #:when (equal? (str t 'identity) (str m 'identity))) t))]
                #:unless (and decl (member (str decl 'uri) (list loinc-mapping snomed-mapping))))
      (cons m decl)))
  (cond
    [(null? picked) '()]
    [else
     (define comments? (for/or ([p (in-list picked)]) (and (str (car p) 'comment) #t)))
     (list
      (el "table" (list (cons "class" "grid"))
          (for/list ([p (in-list picked)])
            (define m (car p)) (define decl (cdr p))
            (define name (if (and decl (str decl 'name)) (str decl 'name) (str m 'identity)))
            (define link
              (and decl
                   (let* ([u (str decl 'uri)] [dest (and u (resolve cx u))])
                     (if (and dest (web-path cx u)) (web-path cx u) (mapping-link decl spaces)))))
            (el "tr" '()
                (append
                 (list (el "td" '() (append (linked link (list (txt name)))
                                            (if (and decl (str decl 'name)) (list (txt (string-append " (" (str m 'identity) ")"))) '())))
                       (el "td" '() (if (str m 'map) (add-between (for/list ([l (in-list (regexp-split #rx"\r\n|\r|\n" (str m 'map)))]) (txt l)) br) '())))
                 (if comments? (list (el "td" '() (if (str m 'comment) (markdown-nodes (str m 'comment)) '()))) '()))))))]))

;; mapping-link : Mapping (hash string -> Space) -> string|#f   mappingLink: the mapping space's
;; link, else the uri when it can be followed
(define (mapping-link decl spaces)
  (define u (str decl 'uri))
  (define sp (and u (hash-ref spaces u #f)))
  (cond [(and sp (car sp) (linkable? (car sp))) (car sp)]
        [(and u (linkable? u)) u]
        [else #f]))
(define (linkable? u) (regexp-match? #rx"^(https?|ftp)://" u))

;; ---- mappingsClassic -------------------------------------------------------------------------
;; classic-mappings : string Profile boolean boolean -> string   the publisher's mappingsClassic: a
;; table for each mapping the profile declares that some element maps or comments on, its elements
;; in order (an element no map reaches, or that the profile prohibits, left out with what is below
;; it, unless `complete`); the differential's elements when `diff`
(define (classic-mappings core sd complete? diff?)
  (define snapshot (lst (ref sd 'snapshot) 'element))
  (define elements (if diff? (lst (ref sd 'differential) 'element) snapshot))
  (define spaces (mapping-spaces sd))
  (define md (spec-links core (spec-targets sd)))
  (define (maps-of e id) (for/list ([m (in-list (lst e 'mapping))] #:when (equal? (str m 'identity) id)) m))
  ;; hasMappings: the element or one after it in the snapshot below its path (indexOf, -1 for an
  ;; element the snapshot does not hold, so every element from the first)
  (define (has-mappings? e id)
    (or (pair? (maps-of e id))
        (let ([after (let loop ([xs snapshot]) (cond [(null? xs) snapshot] [(eq? (car xs) e) (cdr xs)] [else (loop (cdr xs))]))])
          (for/or ([t (in-list after)])
            (and (string-prefix? (path-of t) (string-append (path-of e) ".")) (pair? (maps-of t id)))))))
  ;; walk : string (Element -> void) -> void   the elements the table shows, in order
  (define (shown id visit)
    (for/fold ([skip #f]) ([e (in-list elements)])
      (cond
        [(and skip (string-prefix? (path-of e) skip)) skip]
        [(or (equal? (str e 'max) "0") (not (or complete? (has-mappings? e id)))) (string-append (path-of e) ".")]
        [else (visit e) #f]))
    (void))
  (define (esc s) (escape-xml-text s))
  (cond
    [(null? (lst sd 'mapping)) (string-append "<p>" (phrase "STRUC_DEF_NO_MAPPINGS") "</p>")]
    [else
     (define out (open-output-string))
     (define any?
       (for/fold ([any? #f]) ([map (in-list (lst sd 'mapping))])
         (define id (str map 'identity))
         ;; whether any element shown (or skipped at its head) maps or comments
         (define-values (comments? maps?)
           (for/fold ([c? #f] [m? #f] [skip #f] #:result (values c? m?)) ([e (in-list elements)])
             (cond
               [(and skip (string-prefix? (path-of e) skip)) (values c? m? skip)]
               [else
                (define skip* (and (or (equal? (str e 'max) "0") (not (or complete? (has-mappings? e id))))
                                   (string-append (path-of e) ".")))
                (values (if skip* c? (or (for/or ([m (in-list (maps-of e id))]) (has? m 'comment)) c?))
                        (or (for/or ([m (in-list (maps-of e id))]) (has? m 'map)) m?)
                        skip*)])))
         (cond
           [(not (or maps? comments?)) any?]
           [else
            (define url (mapping-link map spaces))
            (define name (esc (or (str map 'name) "")))
            (define uri (esc (or (str map 'uri) "")))
            (write-string (string-append "<a name=\"" id "\"> </a><h3>"
                                         (if url
                                             (phrase "SD_SUMMARY_MAPPINGS" name uri (string-append "<a href=\"" (esc url) "\">") "</a>")
                                             (phrase "SD_SUMMARY_MAPPINGS" name uri "" ""))
                                         "</h3>")
                          out)
            (when (has? map 'comment) (write-string (string-append "<p>" (esc (str map 'comment)) "</p>") out))
            (write-string "<table class=\"grid\">\r\n" out)
            (write-string (string-append " <tr><td colspan=\"3\"><b>" (esc (or (str sd 'name) "")) "</b></td></tr>\r\n") out)
            (shown id
                   (lambda (e)
                     (define p (path-of e))
                     (define dots (for/sum ([c (in-string p)]) (if (char=? c #\.) 1 0)))
                     (define ms (maps-of e id))
                     (write-string
                      (string-append
                       " <tr><td>"
                       (apply string-append (for/list ([_ (in-range dots)]) "&nbsp;&nbsp;&nbsp;"))
                       (if (zero? dots) p (tail p))
                       (if (has? e 'sliceName) (string-append " (" (esc (str e 'sliceName)) ")") "")
                       "</td>"
                       (if (null? ms) "<td></td>"
                           (string-append "<td>" (string-join (for/list ([m (in-list ms)]) (esc (or (str m 'map) ""))) ", ") "</td>"))
                       (if comments?
                           (if (null? ms) "<td></td>"
                               (string-append "<td>" (string-join (for/list ([m (in-list ms)])
                                                                    (if (str m 'comment) (or (commonmark->html (md (str m 'comment))) "") ""))
                                                                  ", ")
                                              "</td>"))
                           "")
                       " </tr>\r\n")
                      out)))
            (write-string "</table>\r\n" out)
            #t])))
     (unless any? (write-string (string-append "<p>" (phrase "STRUC_DEF_ALL_MAP_KEY") "</p>") out))
     (get-output-string out)]))

;; escape-xml-text : string -> string   Utilities.escapeXml (an apostrophe stays)
(define (escape-xml-text s) (escape-xml s))

;; spec-targets : Profile -> (setof string)   the pages the core package's spec.internals lists
(define targets-cache (make-hash))
(define (spec-targets sd)
  (define rel (release-of (or (str sd 'fhirVersion) "4.0.1")))
  (define pkg (and rel (release-core-package rel)))
  (if (not pkg) (set)
      (hash-ref! targets-cache pkg
                 (lambda ()
                   (define text (package-file pkg (list "other/spec.internals" "package/other/spec.internals")))
                   (define j (and text (with-handlers ([exn:fail? (lambda (_) #f)])
                                         (string->jsexpr (regexp-replace #rx"^\uFEFF" text "")))))
                   (if (hash? j) (list->set (ref j 'targets '())) (set))))))

;; mapping-spaces : Profile -> (hash string -> Space)   the core package's mapping spaces, by url
(define spaces-cache (make-hash))
(define (mapping-spaces sd)
  (define rel (release-of (or (str sd 'fhirVersion) "4.0.1")))
  (define pkg (and rel (release-core-package rel)))
  (if (not pkg) (hash)
      (hash-ref! spaces-cache pkg
                 (lambda ()
                   (define text (package-file pkg (list "other/mappingSpaces.details" "package/other/mappingSpaces.details")))
                   (if text (read-spaces text) (hash))))))

;; package-file : path (listof string) -> string|#f   the first of these files a package's archive holds
;; (an archive's end may be read short: what was found before it stands)
(define (package-file pkg names)
  (define found #f)
  (with-handlers ([exn:fail? (lambda (_) (void))])
    (call-with-input-file pkg
      (lambda (in)
        (define-values (pin pout) (make-pipe))
        (thread (lambda () (gunzip-through-ports in pout) (close-output-port pout)))
        (untar pin #:filter (lambda (path . _) (and (not found) (member (path->string path) names) #t))
               #:handle-entry (lambda (kind path content size attribs)
                                (when (eq? kind 'file) (set! found (bytes->string/utf-8 (read-bytes size content) #\?)))
                                '())))))
  found)

;; read-spaces : string -> (hash string -> Space)
(define (read-spaces text)
  (define root (document-element (read-xml (open-input-string text))))
  (define (kids e) (filter element? (element-content e)))
  (define (text-of e) (apply string-append (for/list ([c (in-list (element-content e))] #:when (pcdata? c)) (pcdata-string c))))
  (for/fold ([h (hash)]) ([sp (in-list (kids root))] #:when (eq? (xml-element-name sp) 'space))
    (define fields (for/hash ([f (in-list (kids sp))]) (values (xml-element-name f) (string-trim (text-of f)))))
    (if (hash-ref fields 'url #f)
        (hash-set h (hash-ref fields 'url) (cons (hash-ref fields 'link #f) (hash-ref fields 'title #f)))
        h)))

;; ---- obligations, XML, slicing ----------------------------------------------------------------
;; describe-obligations : ctx Profile Element boolean -> Content
(define (describe-obligations cx sd d root?)
  (define own (filter obligation? (lst d 'extension)))
  (define (element-ids x) (for/list ([y (in-list (lst x 'extension))] #:when (equal? (str y 'url) "elementId")) (str y 'valueString)))
  (define rooted (for/list ([x (in-list (lst sd 'extension))] #:when (and (obligation? x) (member (id-of d) (element-ids x)))) x))
  (define exts (append own rooted))
  (define flag? (has-extension? sd (ext-url ext:obligation-profile-flag)))
  (cond
    [(or (pair? exts) (and root? flag?))
     (define lis (if (and root? flag?) (list (el "li" '() (list (txt (phrase "STRUC_DEF_OBLIG_ADD"))))) '()))
     (define ul (if (and root? (null? lis)) '() (list (el "ul" '() lis))))
     (define tbl (let ([rows (obligation-rows cx exts)])
                   (if (null? rows) '() (list (el "table" (list (cons "class" "grid") (cons "data-fhir" "generated")) rows)))))
     (let ([all (append ul tbl)]) (and (pair? all) all))]
    [else #f]))

;; describe-xml : Element -> Content   describeXml: the representations FHIR's XML gives the element
(define (describe-xml d)
  (define reps (lst d 'representation))
  (cond
    [(null? reps) #f]
    [else
     (append*
      (for/list ([pr (in-list (list (code:property-representation "xmlAttr") (code:property-representation "xmlText")
                                    (code:property-representation "typeAttr") (code:property-representation "cdaText")
                                    (code:property-representation "xhtml")))]
                 #:when (member pr reps))
        (match pr
          [(== (code:property-representation "xmlAttr")) (list (txt (phrase "STRUC_DEF_XML_ATTRIBUTE")))]
          [(== (code:property-representation "xmlText")) (list (txt (phrase "STRUC_DEF_UNADORNED")))]
          [(== (code:property-representation "typeAttr")) (list (txt (string-append (phrase "STRUC_DEF_XSI") " ")) (code-el "xsi:type") (txt "attribute."))]
          [(== (code:property-representation "cdaText")) (list (txt (phrase "STRUC_DEF_CDA")))]
          [_ (list (txt (phrase "STRUC_DEF_XHTML")))])))]))

;; slicing-rows : ctx Element Element|#f Mode -> (listof Node)   generateSlicing
(define (slicing-rows cx ed compare mode)
  (define sl (ref ed 'slicing))
  (define csl (and compare (ref compare 'slicing)))
  (define (order s) (phrase (if (eq? (ref s 'ordered) #t) "STRUC_DEF_ORDERED" "STRUC_DEF_UNORDERED")))
  (define (rules s) (match (str s 'rules)
                      [(== (code:resource-slicing-rules "closed")) "Closed"]
                      [(== (code:resource-slicing-rules "open")) "Open"]
                      [(== (code:resource-slicing-rules "openAtEnd")) "Open at End"]
                      [_ #f]))
  (define discs (lst sl 'discriminator))
  (define x
    (append (list (txt (string-append (phrase "STRUC_DEF_SET_SLICES") " ")) (code-el (path-of ed)) (txt (string-append (phrase "STRUC_DEF_SET_ARE") " ")))
            (or (compare-string (order sl) #f (and (hash? csl) (order csl)) #f mode) '())
            (list (txt (string-append " " (phrase "STRUC_DEF_AND") " ")))
            (or (compare-string (rules sl) #f (and (hash? csl) (rules csl)) #f mode) '())
            (if (pair? discs)
                (list (txt (phrase "STRUC_DEF_DESCRIM"))
                      (el "ul" '() (for/list ([d (in-list discs)])
                                     (define item (list (txt (str d 'type)) (txt " @ ") (txt (str d 'path))))
                                     ;; the renderer merges the slicing's own discriminators when there is
                                     ;; something to compare with: each is then unchanged
                                     (el "li" '() (if compare (list (apply unchanged item)) item)))))
                (list (txt (phrase "STRUC_DEF_NO_DESCRIM"))))
            (let ([notes (slicing-notes cx ed)])
              (if (null? notes) '()
                  (list (el "p" '() (list (b (txt (string-append (phrase "STRUC_DEF_SLICING_NOTE") ": "))) (txt (string-join notes " ")))))))))
  (append (row cx "Slicing" "profiling.html#slicing" x) (list (txt "\r\n"))))
