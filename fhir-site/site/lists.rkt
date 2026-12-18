#lang racket/base
;;; fhir-site/site/lists — the guide's lists of its resources, as the IG Publisher writes them
;;; (PublisherGenerator.generateResourceReferences, genResourceReferencesList, genEntryItem,
;;; genResourceReferencesGrid, generateProfiles/Extensions/Logicals, generateConstants).
;;;
;;; For every resource type the guide's FHIR version knows, nine lists of the guide's resources
;;; of that type: `list-<types>` (a link and a description to an item), `list-simple-<types>`
;;; (the link alone) and `table-<types>` (a row to an item), each in the guide's file order, by id
;;; (`-byid-`) and by name (`-name-`), and each also linking the resource's JSON and XML views
;;; (`-json`, `-xml`). A canonical type has a filterable grid besides (`table-grid-<types>`). The
;;; guide's profiles, extensions and logical models have lists of their own (with `-mm` variants
;;; that add a maturity level), and eight constants open and close lists and tables.
;;;
;;; Data definitions:
;;;   A File is (cons source Resource): a resource as the guide publishes it (data.rkt's
;;;     published-resource) and the path it was read from, in the guide's order (the
;;;     ImplementationGuide first, then by path).
;;;   An Item is (item file resource sort): the resource as listed and the text it sorts by.
;;;   A Fragment is (cons name string): an include's file name and its content, wrapped for Liquid.
;;;
;;; Two departures, on purpose: an item with no title or description is described by its file's
;;; path relative to the guide (the publisher writes the absolute path of the machine it ran on);
;;; the -mm lists say a maturity only where the resource states one, as the publisher does.

(require racket/contract racket/list racket/string
         fhir/kernel/extension-definition
         (only-in fhir/core/r4/extensions ext:structuredefinition-standards-status ext:structuredefinition-wg)
         (only-in fhir/igtools/extensions ext:structuredefinition-fmm)
         (only-in fhir/core/r4/codes code:type-derivation-rule code:structure-definition-kind
                  code:contact-point-system)
         (only-in fhir/site/commonmark commonmark->safe-html)
         (only-in fhir/site/data published-fmm published-ss)
         (only-in fhir/site/xhtml el txt compose-xhtml parse-xhtml-fragment))

(provide (contract-out
          [resource-lists (->* ((listof (cons/c string? hash?)) (listof string?))
                               (#:languages (listof string?) #:canonical-types (listof string?)
                                #:work-group-url (-> string? (or/c string? #f))
                                #:converted-types (listof string?))
                               (listof (cons/c string? string?)))]
          [list-constants (-> (listof (cons/c string? string?)))]
          [plural (-> string? string?)]))

(struct item (file r sort) #:transparent)

;; ---- names -------------------------------------------------------------------------------------
;; plural : string -> string   Utilities.pluralizeMe, the publisher's Inflector (Rails' rules):
;; a word it cannot count is itself; else the last rule added that matches (any case) rewrites it
(define (plural word)
  (define w (string-trim word))
  (cond
    [(member (string-downcase w) uncountables) w]
    [else
     (or (for/first ([rule (in-list plural-rules)]
                     #:when (regexp-match? (car rule) w))
           (regexp-replace* (car rule) w (cdr rule)))
         w)]))

;; plural-rules : (listof (cons regexp replacement)), the latest added first (Inflector.initialize)
(define plural-rules
  (let ([added
         (append
          '(("$" . "s") ("s$" . "s") ("(ax|test)is$" . "\\1es") ("(octop|vir)us$" . "\\1i")
            ("(octop|vir)i$" . "\\1i") ("(alias|status)$" . "\\1es") ("(bu)s$" . "\\1ses")
            ("(buffal|tomat)o$" . "\\1oes") ("([ti])um$" . "\\1a") ("([ti])a$" . "\\1a") ("sis$" . "ses")
            ("(?:([^f])fe|([lr])f)$" . "\\1\\2ves") ("(hive)$" . "\\1s") ("([^aeiouy]|qu)y$" . "\\1ies")
            ("(x|ch|ss|sh)$" . "\\1es") ("(matr|vert|ind)ix|ex$" . "\\1ices") ("([m|l])ouse$" . "\\1ice")
            ("([m|l])ice$" . "\\1ice") ("^(ox)$" . "\\1en") ("(quiz)$" . "\\1zes")
            ("(people|men|children|sexes|moves|stadiums)$" . "\\1") ("(oxen|octopi|viri|aliases|quizzes)$" . "\\1"))
          ;; irregulars: (first letter)rest$ -> first letter, the plural's rest
          (for/list ([ir (in-list '(("person" . "people") ("man" . "men") ("child" . "children")
                                    ("sex" . "sexes") ("move" . "moves") ("stadium" . "stadiums")))])
            (cons (format "(~a)~a$" (string-ref (car ir) 0) (substring (car ir) 1))
                  (string-append "\\1" (substring (cdr ir) 1)))))])
    (for/list ([r (in-list (reverse added))])
      (cons (pregexp (string-append "(?i:" (car r) ")")) (cdr r)))))

;; uncountables : the words the Inflector leaves as they are
(define uncountables '("equipment" "information" "rice" "money" "species" "series" "fish" "sheep"))

;; str : json symbol -> string|#f
(define (str r k) (let ([v (hash-ref r k #f)]) (and (string? v) v)))

;; canonical? : Resource -> boolean   a resource with a canonical url (CanonicalResource)
(define (canonical? r) (and (str r 'url) #t))

;; title-of : Resource -> string|#f   FetchedResource.title: an element named `name` that holds text
(define (title-of r) (str r 'name))

;; fetched-title : Resource -> string   FetchedResource.getTitle: the title, else Type/id
(define (fetched-title r)
  (or (title-of r) (format "~a/~a" (hash-ref r 'resourceType) (hash-ref r 'id ""))))

;; present : Resource -> string   CanonicalResource.present: its title, else its name
(define (present r) (or (str r 'title) (str r 'name) (fetched-title r)))

;; sort-text : Resource -> string   what a resource is sorted by among its type's
(define (sort-text r)
  (cond [(canonical? r) (or (str r 'title) (str r 'name) (fetched-title r))]
        [else (let ([t (fetched-title r)]) (if (string=? t "") (hash-ref r 'id "") t))]))

;; link : Resource (or/c #f string) -> string   the resource's page, or a view of it
(define (link r view)
  (define page (if (equal? (hash-ref r 'resourceType) "ImplementationGuide")
                   "index.html"
                   (format "~a-~a.html" (hash-ref r 'resourceType) (hash-ref r 'id))))
  (if view (string-append (substring page 0 (- (string-length page) 5)) "." view ".html") page))

;; escape : string -> string   Utilities.escapeXml
(define (escape s)
  (regexp-replace* #rx"[<>&\"']" s
                   (lambda (c) (case c [("<") "&lt;"] [(">") "&gt;"] [("&") "&amp;"] [("\"") "&quot;"] [else "&apos;"]))))

;; markdown : string -> string   the publisher's markdown engine (commonmark-java: each block
;; ends its line)
(define (markdown s)
  (define h (commonmark->safe-html s))
  (if (or (string=? h "") (string-suffix? h "\n")) h (string-append h "\n")))

;; description : File -> string   what an item is described by
(define (description f)
  (define r (cdr f))
  (define d (str r 'description))
  (cond [d (markdown d)]
        [(title-of r) (title-of r)]
        [else (regexp-replace #rx"[.][^./]*$" (car f) "")]))

;; maturity : Resource -> string   the -mm lists' maturity link, or nothing
(define (maturity r)
  (define fmm (published-fmm r))
  (if fmm
      (format " <a class=\"fmm\" href=\"http://hl7.org/fhir/versions.html#maturity\" title=\"Maturity Level\">~a</a>" fmm)
      ""))

;; ---- the lists ---------------------------------------------------------------------------------
;; entries : (listof Item) (or/c #f string) boolean -> (values string string string string string string)
;; genEntryItem over the items: the list, the simple list, the table and their -mm forms
(define (entries items view)
  (define (lines f) (apply string-append (map f items)))
  (define (name-of i) (escape (if (canonical? (item-r i)) (present (item-r i)) (item-sort i))))
  (define (a i) (format "<a href=\"~a\">~a</a>" (link (item-r i) view) (name-of i)))
  (define (d i) (description (item-file i)))
  (values (lines (lambda (i) (format " <li>~a ~a</li>\r\n" (a i) (d i))))
          (lines (lambda (i) (format " <li>~a</li>\r\n" (a i))))
          (lines (lambda (i) (format " <tr><td>~a </td><td>~a</td></tr>\r\n" (a i) (d i))))
          (lines (lambda (i) (format " <li>~a~a ~a</li>\r\n" (a i) (maturity (item-r i)) (d i))))
          (lines (lambda (i) (format " <li>~a~a</li>\r\n" (a i) (maturity (item-r i)))))
          (lines (lambda (i) (format " <tr><td>~a </td><td>~a</td><td>~a</td></tr>\r\n" (a i) (d i) (maturity (item-r i)))))))

;; type-lists : string (listof Item) string -> (listof (cons string string))   the nine lists of a
;; type, for one ordering (`ext`: "", "byid-" or "name-")
(define (type-lists type items ext)
  (define pm (plural (string-downcase type)))
  (append*
   (for/list ([view (in-list (list #f "json" "xml"))])
     (define-values (l ls t lm lsm tm) (entries items view))
     (define suffix (if view (string-append "-" view) ""))
     (list (cons (string-append "list-" ext pm suffix) l)
           (cons (string-append "list-simple-" ext pm suffix) ls)
           (cons (string-append "table-" ext pm suffix) t)))))

;; java<? : string string -> boolean   String.compareTo: by UTF-16 code units
(define (java<? a b)
  (define (units s) (for*/list ([c (in-string s)]
                                [u (in-list (let ([n (char->integer c)])
                                              (if (< n #x10000) (list n)
                                                  (list (+ #xD800 (arithmetic-shift (- n #x10000) -10))
                                                        (+ #xDC00 (bitwise-and (- n #x10000) #x3FF))))))])
                      u))
  (let loop ([x (units a)] [y (units b)])
    (cond [(null? x) (pair? y)] [(null? y) #f]
          [(= (car x) (car y)) (loop (cdr x) (cdr y))]
          [else (< (car x) (car y))])))

;; resource-lists : (listof File) (listof string) #:languages #:canonical-types -> (listof Fragment)
(define (resource-lists files types #:languages [languages '("en")] #:canonical-types [canonical-types '()]
                        #:work-group-url [work-group-url (lambda (wg) #f)]
                        #:converted-types [converted-types '()])
  (define (items-of type)
    (for/list ([f (in-list files)] #:when (equal? (hash-ref (cdr f) 'resourceType) type))
      (item f (cdr f) (sort-text (cdr f)))))
  (define per-type
    (append*
     (for/list ([type (in-list types)])
       (define items (items-of type))
       (define by-id (sort items java<? #:key (lambda (i) (hash-ref (item-r i) 'id ""))))
       (append (type-lists type items "")
               (if (member type canonical-types)
                   (list (grid type (if (member type converted-types) '() by-id) work-group-url))
                   '())
               (type-lists type by-id "byid-")
               (type-lists type (sort by-id java<? #:key (lambda (i) (fetched-title (item-r i)))) "name-")))))
  (define sds (for/list ([f (in-list files)] #:when (equal? (hash-ref (cdr f) 'resourceType) "StructureDefinition")) f))
  (define (sd-items keep) (for/list ([f (in-list sds)] #:when (keep (cdr f))) (item f (cdr f) (sort-text (cdr f)))))
  (define profiles
    (sort (sd-items (lambda (sd) (and (equal? (str sd 'derivation) (code:type-derivation-rule "constraint"))
                                      (equal? (str sd 'kind) (code:structure-definition-kind "resource")))))
          java<? #:key item-sort))
  (define (named-lists stem items)
    (define-values (l ls t lm lsm tm) (entries items #f))
    (list (cons (format "list-~a" stem) l) (cons (format "list-simple-~a" stem) ls) (cons (format "table-~a" stem) t)
          (cons (format "list-~a-mm" stem) lm) (cons (format "list-simple-~a-mm" stem) lsm) (cons (format "table-~a-mm" stem) tm)))
  (define all
    (append per-type
            (if (null? profiles) '() (named-lists "profiles" profiles))
            (named-lists "extensions" (sd-items (lambda (sd) (and (equal? (str sd 'type) "Extension")
                                                                  (equal? (str sd 'derivation) (code:type-derivation-rule "constraint"))))))
            (named-lists "logicals" (sd-items (lambda (sd) (equal? (str sd 'kind) (code:structure-definition-kind "logical")))))))
  (in-languages all languages))

;; in-languages : (listof (cons name content)) (listof string) -> (listof Fragment)   each in every
;; language, the first language's also without its suffix
(define (in-languages frags languages)
  (append*
   (for/list ([fr (in-list frags)])
     (define body (wrap (cdr fr)))
     (append (for/list ([l (in-list languages)]) (cons (format "~a-~a.xhtml" (car fr) l) body))
             (if (pair? languages) (list (cons (format "~a.xhtml" (car fr)) body)) '())))))

;; wrap : string -> string
(define (wrap s) (string-append "{% raw %}" s "{% endraw %}"))

;; list-constants : -> (listof Fragment)   generateConstants: no language
(define (list-constants)
  (for/list ([c (in-list '(("ul-open" . "<ul>") ("ul-close" . "</ul>") ("ol-open" . "<ol>") ("ol-close" . "</ol>")
                           ("table-grid-open" . "<table class=\"grid\">") ("table-grid-close" . "</table>")
                           ("table-list-open" . "<table class=\"list\">") ("table-list-close" . "</table>")))])
    (cons (string-append (car c) ".xhtml") (wrap (cdr c)))))

;; ---- the grid of a canonical type -------------------------------------------------------------------
;; grid : string (listof Item) (string -> string|#f) -> (cons string string)   genResourceReferencesGrid
(define (grid type items work-group-url)
  (define cs? (equal? type "CodeSystem"))
  (define (th s) (el "th" '() (list (txt s))))
  (define (filter-cell name size id)
    (el "td" '() (list (el "input" `(("size" . ,(number->string size)) ("id" . ,id) ("type" . "text") ("class" . "filter-input")
                                     ("aria-label" . ,name)) '()))))
  (define header
    (el "tr" '() (map th (append '("Identity" "Name" "Version" "Status") (if cs? '("Content") '())
                                '("Owner" "Copyright" "Date" "Description")))))
  (define filters
    (el "tr" '() (append (list (filter-cell "identity" 10 "filter-identity") (filter-cell "name" 30 "filter-name")
                              (filter-cell "version" 4 "filter-version") (filter-cell "status" 4 "filter-status"))
                        (if cs? (list (filter-cell "content" 6 "filter-content")) '())
                        (list (filter-cell "owner" 5 "filter-owner") (filter-cell "copyright" 5 "filter-copyright")
                              (filter-cell "date" 6 "filter-date") (filter-cell "description" 30 "filter-desc")))))
  (define (td . kids) (el "td" '() kids))
  (define (text-td s) (if s (td (txt s)) (td)))
  (define rows
    (for/list ([i (in-list items)])
      (define r (item-r i))
      (define id (hash-ref r 'id ""))
      (el "tr" '(("class" . "data-row"))
          (append
           (list (td (el "a" `(("href" . ,(format "~a/~a" type id)) ("title" . ,id)) (list (txt (trunc id)))))
                 (text-td (or (str r 'title) (str r 'name)))
                 (text-td (str r 'version))
                 (text-td (or (published-ss r) (str r 'status))))
           (if cs? (list (text-td (str r 'content))) '())
           (list (owner-cell r work-group-url)
                 (td (txt (copyright-label (str r 'copyright) (str r 'copyrightLabel))))
                 (td (txt (date-only (str r 'date))))
                 (description-cell (str r 'description)))))))
  (define table (el "table" `(("data-resource-type" . ,type) ("class" . "grid filtered-table")) (list* header filters rows)))
  (define summary (el "p" '(("class" . "table-filter-summary")) (list (txt (format "Showing ~a of ~a entries" (length items) (length items))))))
  (define script (el "script" '(("src" . "assets/js/table.js")) (list (txt " "))))
  (cons (format "table-grid-~a" (plural (string-downcase type)))
        (apply string-append
               (for/list ([n (in-list (list table summary script))])
                 (compose-xhtml n #:pretty? #t)))))

;; trunc : string -> string   an id after its first slash, at most 20 characters
(define (trunc n)
  (define s (let ([m (regexp-match-positions #rx"/" n)]) (if m (substring n (cdar m)) n)))
  (if (> (string-length s) 20) (string-append (substring s 0 19) "\u2026") s))

;; date-only : string|#f -> string
(define (date-only n) (cond [(not n) "n/a"] [(> (string-length n) 10) (substring n 0 10)] [else n]))

;; owner-cell : Resource (string -> string|#f) -> Node   describeOwner: the work group (linked to
;; its page when its code system says where that is), else the publisher by kind
(define (owner-cell r work-group-url)
  (define wg (for/first ([v (in-list (extension-values r ext:structuredefinition-wg))]) v))
  (define (td . kids) (el "td" '() kids))
  (cond
    [wg (let ([u (work-group-url wg)]) (td (if u (el "a" `(("href" . ,u)) (list (txt wg))) (txt (string-append wg "?")))))]
    [else
     (define url (for*/last ([c (in-list (hash-ref r 'contact '()))]
                             [t (in-list (hash-ref c 'telecom '()))]
                             #:when (equal? (str t 'system) (code:contact-point-system "url")))
                   (str t 'value)))
     (define pub (str r 'publisher))
     (define (maybe-link title text)
       (if url (el "a" `(("href" . ,url) ,@(if title `(("title" . ,title)) '())) (list (txt text))) (txt text)))
     (if (not pub)
         (td (maybe-link #f "n/a"))
         (let* ([p (string-downcase pub)]
                [n (cond [(ormap (lambda (s) (string-contains? p s)) '("health level seven" "health level 7" "hl7")) "HL7"]
                         [(ormap (lambda (s) (string-contains? p s)) '("international organization for standardization" "(iso)")) "ISO"]
                         [(string-contains? p "iana") "IANA"]
                         [(string-contains? p "world health") "WHO"]
                         [(string-contains? p "cdc") "CDC"]
                         [(string-contains? p "national library of medicine") "NLM"]
                         [(string-contains? p "x12") "X12"]
                         [(string-contains? p "national council for prescription drug programs") "NCPDP"]
                         [(ormap (lambda (s) (string-contains? p s)) '("national cancer institute" "(nci)")) "NCI"]
                         [(string-contains? p "national institute of standards and technology") "NIST"]
                         [(string-contains? p "medicaid") "CMS"]
                         [else "external"])])
           (td (maybe-link p n))))]))

;; copyright-label : string|#f string|#f -> string   describeCopyRight
(define (copyright-label copyright label)
  (cond
    [label label]
    [(not copyright) "n/a"]
    [else
     (define c (string-downcase copyright))
     (define labels
       (filter values
               (list (and (or (string-contains? c "(tho)") (string-contains? c "hl7 terminology") (string-contains? c "terminology.hl7")) "THO")
                     (and (string-contains? c "dicom") "DICOM")
                     (and (string-contains? c "loinc") "LOINC")
                     (and (string-contains? c "snomed") "SCT")
                     (and (string-contains? c "iso.org") "ISO")
                     (and (string-contains? c "creative commons public domain") "CC0"))))
     (if (null? labels) "other" (string-join (sort labels string<?) ","))]))

;; description-cell : string|#f -> Node   describeDescription: the first 99 characters as markdown,
;; the whole as the cell's title
(define (description-cell md)
  (cond
    [(not md) (el "td" '() '())]
    [else
     (define mds (if (> (string-length md) 100) (string-append (substring md 0 99) "\u2026") md))
     (el "td" `(("title" . ,md)) (markdown-simple mds))]))

;; markdown-simple : string -> (listof Node)   XhtmlNode.markdownSimple: the markdown as XHTML, a
;; lone paragraph's tags left out
(define (markdown-simple s)
  (define h (markdown s))
  (define inner
    (if (and (string-prefix? h "<p>") (string-suffix? h "</p>\n") (not (string-contains? (substring h 3) "<p>")))
        (string-append (substring h 3 (- (string-length h) 5)) "\n")
        h))
  (or (parse-xhtml-fragment inner) (list (txt inner))))

(module+ test
  (require rackunit)
  (check-equal? (map plural '("patient" "specimen" "media" "library" "person" "relatedperson" "bundle" "biologicallyderivedproduct" "medicinalproductpackaged"))
                '("patients" "specimen" "media" "libraries" "people" "relatedpeople" "bundles" "biologicallyderivedproducts" "medicinalproductpackageds"))
  (check-true (java<? "B" "a"))
  (define files (list (cons "fsh-generated/resources/Organization-b.json" (hasheq 'resourceType "Organization" 'id "b" 'name "Zed"))
                      (cons "fsh-generated/resources/Organization-a.json" (hasheq 'resourceType "Organization" 'id "a"))))
  (define fr (resource-lists files '("Organization")))
  (check-equal? (cdr (assoc "list-simple-organizations-en.xhtml" fr))
                "{% raw %} <li><a href=\"Organization-b.html\">Zed</a></li>\r\n <li><a href=\"Organization-a.html\">Organization/a</a></li>\r\n{% endraw %}")
  (check-equal? (cdr (assoc "list-simple-name-organizations.xhtml" fr))
                "{% raw %} <li><a href=\"Organization-a.html\">Organization/a</a></li>\r\n <li><a href=\"Organization-b.html\">Zed</a></li>\r\n{% endraw %}")
  (check-equal? (cdr (assoc "list-organizations-json-en.xhtml" fr))
                "{% raw %} <li><a href=\"Organization-b.json.html\">Zed</a> Zed</li>\r\n <li><a href=\"Organization-a.json.html\">Organization/a</a> fsh-generated/resources/Organization-a</li>\r\n{% endraw %}"))
