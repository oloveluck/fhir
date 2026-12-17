#lang racket/base
;;; pages.rkt — a guide's pages: the tree the IG Publisher renders and `_data/pages.json`.
;;;
;;; The pages are the ImplementationGuide's page tree after the template's final step (the root is
;;; the table of contents, and an "Artifacts Summary" page holds a page for each resource, in
;;; grouping order: onGenerate.final.xslt, `finished-ig`). Each resource page is followed by its
;;; variants: the template's defaults for the resource's kind (config.json) name them — the
;;; definitions, mappings, testing and examples pages of a profile, the testing page of a
;;; definition, and a page for each format the guide is shown in. `pages-json` is what the IG
;;; Publisher writes about each page, in reading order: its title, its number in the table of
;;; contents, its breadcrumb, the page before and after it, its status, and for a resource page the
;;; examples of it.
;;;
;;; Data:
;;;   An IG is an ImplementationGuide as a jsexpr, grouped (template.rkt's grouped-ig).
;;;   Defaults is the template's config.json `defaults`: a kind ("StructureDefinition", "example",
;;;   "Any" …) -> its page names ("{{[type]}}-{{[id]}}-definitions.html").
;;;   A Page (page url title titles label crumbs extra) is one entry of pages.json before its
;;;   neighbours are known: `extra` the keys the page has beyond those (status, examples …).

(require racket/contract racket/list racket/string racket/match
         (only-in fhir/core/r4/extensions ext:structuredefinition-standards-status)
         (only-in fhir/core/r4/codes code:standards-status code:guide-page-generation)
         fhir/kernel/extension-definition)

(provide (contract-out
          [finished-ig (-> hash? hash?)]
          [pages-json (->* (hash? hash?) (#:formats (listof string?) #:intros (listof string?)
                                          #:languages (listof string?))
                           (listof (cons/c string? hash?)))]))

(define page-url "http://hl7.org/fhir/StructureDefinition/implementationguide-page")
(define information-url "http://hl7.org/fhir/tools/StructureDefinition/resource-information")

(define (plain-extension j url)
  (for/first ([e (in-list (hash-ref j 'extension '()))] #:when (equal? (hash-ref e 'url #f) url))
    (for/first ([(k v) (in-hash e)] #:when (regexp-match? #rx"^value" (symbol->string k))) v)))
(define (resource-page r) (plain-extension r page-url))
(define (resource-reference r) (hash-ref (hash-ref r 'reference (hasheq)) 'reference ""))

;; ---------------------------------------------------------------------------------------------
;; the template's last step (onGenerate.final.xslt): the artifacts page and its children

;; finished-ig : IG -> IG   the page tree rooted at the table of contents, with the artifacts page
;; (the IG's own, else one added last under the root) holding a page for each grouped resource
(define (finished-ig ig)
  (define def (hash-ref ig 'definition))
  (define root (hash-ref def 'page))
  (define rooted
    (if (and (equal? (hash-ref root 'nameUrl #f) "toc.html") (equal? (hash-ref root 'generation #f) (code:guide-page-generation "html")))
        root
        (hasheq 'nameUrl "toc.html" 'title "Table of Contents" 'generation (code:guide-page-generation "html")
                'page (cons (hash-remove root 'page) (hash-ref root 'page '())))))
  ;; within a template grouping the pages are in the order of their titles, case ignored (the
  ;; IG's own resource order is the stylesheet's, by code point)
  (define artifact-pages
    (append*
     (for/list ([g (in-list (hash-ref def 'grouping '()))])
       (define pages
         (for/list ([r (in-list (hash-ref def 'resource '()))]
                    #:when (and (resource-page r) (equal? (hash-ref r 'groupingId #f) (hash-ref g 'id))))
           (hasheq 'nameUrl (resource-page r) 'title (hash-ref r 'name "") 'generation (code:guide-page-generation "generated"))))
       (if (regexp-match? #rx"^-" (hash-ref g 'id))
           (sort pages string-ci<? #:key (lambda (p) (hash-ref p 'title)) #:cache-keys? #t)
           pages))))
  (define (has-artifacts? p)
    (or (equal? (hash-ref p 'nameUrl #f) "artifacts.html") (ormap has-artifacts? (hash-ref p 'page '()))))
  (define (fill p)
    (define kids (map fill (hash-ref p 'page '())))
    (define p1 (if (null? kids) p (hash-set p 'page kids)))
    (if (equal? (hash-ref p 'nameUrl #f) "artifacts.html")
        (hash-set p1 'page (append kids artifact-pages))
        p1))
  (define finished
    (if (has-artifacts? rooted)
        (fill rooted)
        (hash-set rooted 'page (append (hash-ref rooted 'page '())
                                       (list (hasheq 'nameUrl "artifacts.html" 'title "Artifacts Summary"
                                                     'generation (code:guide-page-generation "html") 'page artifact-pages))))))
  (hash-set ig 'definition (hash-set def 'page finished)))

;; ---------------------------------------------------------------------------------------------
;; pages.json

;; A Node is (node page title label crumbs)   one page in reading order, before its neighbours
(struct node (url title label crumbs entry) #:transparent)

;; kind-of : Resource -> (listof string)   the keys of the template's defaults that apply, most
;; particular first: "StructureDefinition:extension", "StructureDefinition", "example", "Any"
(define (kinds-of r)
  (define info (or (plain-extension r information-url) ""))
  (define type (car (string-split (string-append (resource-reference r) "/") "/")))
  (define example? (or (eq? (hash-ref r 'exampleBoolean #f) #t) (hash-has-key? r 'exampleCanonical)))
  (append (if example? '("example") '())
          (if (regexp-match? #rx":" info) (list (car (regexp-split #rx":abstract$" info))) '())
          (list type "Any")))

;; variant : Defaults (listof string) string -> string|#f   a page name the kind's defaults give
(define (variant defaults kinds key)
  (for/or ([k (in-list kinds)])
    (define d (hash-ref defaults (string->symbol k) #f))
    (and d (hash-has-key? d (string->symbol key)) (let ([v (hash-ref d (string->symbol key))]) (and (not (equal? v "")) v)))))

(define (fill-name pattern type id [fmt ""])
  (string-replace (string-replace (string-replace pattern "{{[type]}}" type) "{{[id]}}" id) "{{[fmt]}}" fmt))

(define format-names (hash "xml" "XML" "json" "JSON" "ttl" "TTL"))

;; pages-json : IG Defaults #:formats #:intros #:languages -> (listof (cons page hasheq))
(define (pages-json ig defaults #:formats [formats '("xml" "json" "ttl")] #:intros [intros '()]
                    #:languages [langs '("en")])
  (define def (hash-ref ig 'definition))
  (define resources (hash-ref def 'resource '()))
  (define by-page (for/hash ([r (in-list resources)] #:when (resource-page r)) (values (resource-page r) r)))
  (define (lang-map v) (for/hasheq ([l (in-list langs)]) (values (string->symbol l) v)))
  (define (crumb-html crumbs)
    (string-append*
     (for/list ([c (in-list crumbs)] [i (in-naturals)])
       (if (= i (sub1 (length crumbs)))
           (format "<li><b>~a</b></li>" (html-escape (cdr c)))
           (format "<li><a href='~a'><b>~a</b></a></li>" (car c) (html-escape (cdr c)))))))
  (define base (car (regexp-split #rx"ImplementationGuide" (hash-ref ig 'url ""))))
  ;; examples-of : Resource -> (listof hasheq)   the examples that name it as their profile
  (define (examples-of r)
    (define url (string-append base (resource-reference r)))
    (sort (for/list ([e (in-list resources)]
                     #:when (and url (resource-page e)
                                 (equal? (regexp-replace #rx"[|].*$" (hash-ref e 'exampleCanonical "") "") url)))
            (hasheq 'url (resource-page e) 'title (hash-ref e 'name "") 'titlelang (lang-map (hash-ref e 'name ""))))
          string<? #:key (lambda (h) (hash-ref h 'url))))
  (define (intro-of page)
    (define stem (regexp-replace #rx"[.]html$" page ""))
    (for/first ([f (in-list intros)] #:when (regexp-match? (regexp (string-append "^" (regexp-quote stem) "-intro[.]")) f))
      (hasheq 'intro f '|intro-type| (cadr (regexp-match #rx"[.]([a-z]+)$" f)))))
  ;; walk : page-json label crumbs -> (listof Node)
  (define (walk p label crumbs root?)
    (define url (hash-ref p 'nameUrl))
    (define title (hash-ref p 'title ""))
    (define kids (hash-ref p 'page '()))
    (define label* (if (null? kids) label (string-append label ".0")))
    (define crumbs* (append crumbs (list (cons url title))))
    (define r (or (hash-ref by-page url #f) (and (equal? url "index.html") ig)))
    (define status (and (not r) (extension-value p ext:structuredefinition-standards-status)))
    (define base
      (append
       (if status (list (cons 'status status) (cons 'statusclass (status-class status))) '())
       (if r (list (cons 'examples (if (eq? r ig) '() (examples-of r))) (cons 'testplans '()) (cons 'testscripts '())) '())
       (if (and (not root?) (or (member (hash-ref p 'generation #f) (list (code:guide-page-generation "markdown"))) (equal? url "artifacts.html") (equal? url "index.html")))
           (list (cons 'translated (lang-map #t)))
           '())
       (let ([i (intro-of url)]) (if i (hash->list i) '()))))
    (append
     (list (node url title label* crumbs* base))
     (if (and r (not (eq? r ig))) (variants r title label* crumbs*) '())
     (append* (for/list ([k (in-list kids)] [i (in-naturals 1)])
                (walk k (if root? (number->string i) (string-append label "." (number->string i))) crumbs* #f)))))
  ;; variants : Resource title label crumbs -> (listof Node)
  (define (variants r title label crumbs)
    (define kinds (kinds-of r))
    (define ref (string-split (resource-reference r) "/"))
    (define type (car ref))
    (define id (cadr ref))
    (define named
      (for/list ([key (in-list '("defns" "mappings" "testing" "examples"))]
                 [suffix (in-list '(" - Definitions" " - Mappings" " - Testing" " - Examples"))]
                 #:when (and (variant defaults kinds key)
                             (not (member "example" kinds))
                             (or (not (equal? key "examples")) (pair? (examples-of r)))))
        (define url (fill-name (variant defaults kinds key) type id))
        (node url (string-append title suffix) label crumbs
              (let ([i (intro-of url)]) (if i (hash->list i) '())))))
    (define formatted
      (for/list ([fmt (in-list formats)] #:when (variant defaults kinds "format"))
        (node (fill-name (variant defaults kinds "format") type id fmt)
              (format "~a - ~a Representation" title (hash-ref format-names fmt fmt))
              label crumbs '(formatted))))
    (append named formatted))
  (define nodes (walk (hash-ref def 'page) "0" '() #t))
  (for/list ([n (in-list nodes)] [i (in-naturals)])
    (define prev (and (> i 0) (node-url (list-ref nodes (sub1 i)))))
    (define next (and (< (add1 i) (length nodes)) (node-url (list-ref nodes (add1 i)))))
    (define formatted? (equal? (node-entry n) '(formatted)))
    (define title (node-title n))
    (define base-title (cdr (last (node-crumbs n))))
    (cons (node-url n)
          (for/fold ([h (hasheq 'title title
                                'titlelang (lang-map (if (or formatted? (equal? title base-title) (not (regexp-match? #rx" - (Definitions|Mappings|Testing|Examples)$" title))) title base-title))
                                'label (node-label n)
                                'breadcrumb (crumb-html (node-crumbs n))
                                'breadcrumblang (lang-map (crumb-html (node-crumbs n))))])
                    ([kv (in-list (append (if formatted? '() (node-entry n))
                                          (if prev (list (cons 'previous prev)) '())
                                          (if next (list (cons 'next next)) '())))])
            (hash-set h (car kv) (cdr kv))))))

;; html-escape : string -> string   a title as text in HTML
(define (html-escape s)
  (let* ([s (string-replace s "&" "&amp;")] [s (string-replace s "<" "&lt;")]) (string-replace s ">" "&gt;")))

;; status-class : string -> string   the template's style for a standards status
(define (status-class s)
  (match s
    [(code:standards-status "informative") "colsi"] [(code:standards-status "trial-use") "colstu"]
    [(code:standards-status "normative") "colsn"] [(code:standards-status "draft") "colsd"]
    [(code:standards-status "deprecated") "colsdp"] [_ "colsi"]))

(module+ test
  (require rackunit)
  (define (res ref info name)
    (hasheq 'reference (hasheq 'reference ref) 'name name 'groupingId "-g"
            'extension (list (hasheq 'url page-url 'valueUri (string-append (string-replace ref "/" "-") ".html"))
                             (hasheq 'url information-url 'valueString info))))
  (define ig
    (hasheq 'url "http://x.org/ImplementationGuide/x"
            'definition
            (hasheq 'grouping (list (hasheq 'id "-g" 'name "G"))
                    'resource (list (res "ValueSet/v" "ValueSet" "b & c") (res "StructureDefinition/p" "StructureDefinition:resource" "A"))
                    'page (hasheq 'nameUrl "toc.html" 'title "Table of Contents" 'generation "html"
                                  'page (list (hasheq 'nameUrl "index.html" 'title "Home" 'generation "markdown"))))))
  (define defaults
    (hasheq 'Any (hasheq 'base "{{[type]}}-{{[id]}}.html" 'format "{{[type]}}-{{[id]}}.{{[fmt]}}.html")
            'ValueSet (hasheq 'testing "{{[type]}}-{{[id]}}-testing.html")
            'StructureDefinition (hasheq 'defns "{{[type]}}-{{[id]}}-definitions.html"
                                         'format "{{[type]}}-{{[id]}}.profile.{{[fmt]}}.html")))
  (define pages (pages-json (finished-ig ig) defaults #:formats '("json")))
  ;; reading order: the root, its pages, the artifacts page, each resource (titles case ignored)
  ;; and its variants
  (check-equal? (map car pages)
                '("toc.html" "index.html" "artifacts.html" "StructureDefinition-p.html"
                  "StructureDefinition-p-definitions.html" "StructureDefinition-p.profile.json.html"
                  "ValueSet-v.html" "ValueSet-v-testing.html" "ValueSet-v.json.html"))
  (define (page u) (cdr (assoc u pages)))
  (check-equal? (map (lambda (u) (hash-ref (page u) 'label)) '("toc.html" "index.html" "artifacts.html" "ValueSet-v.html"))
                '("0.0" "1" "2.0" "2.2"))
  (check-equal? (hash-ref (page "ValueSet-v.html") 'breadcrumb)
                "<li><a href='toc.html'><b>Table of Contents</b></a></li><li><a href='artifacts.html'><b>Artifacts Summary</b></a></li><li><b>b &amp; c</b></li>")
  (check-equal? (hash-ref (page "ValueSet-v-testing.html") 'title) "b & c - Testing")
  (check-equal? (hash-ref (page "toc.html") 'next) "index.html")
  (check-false (hash-ref (page "toc.html") 'previous #f)))
