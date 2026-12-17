#lang racket/base
;;; stubs.rkt — the pages the IG Publisher writes into temp/pages before Jekyll: one file a page,
;;; holding little more than the template's layout with the resource's type and id filled in, or
;;; an include of the page template. The renderer (build.rkt, through Liquid) makes the site from
;;; them.
;;;
;;; What is written, as the IG Publisher writes it (PublisherGenerator: makeTemplates, genWrapper,
;;; applyPageTemplate, makeLangRedirect; IGKnowledgeProvider: findConfiguration, getProperty,
;;; doReplacements):
;;;   - for each narrative page of the guide (its page tree, after the template's final step), the
;;;     page template included: `template-page.html` for a page made from HTML, `template-page-md.html`
;;;     for one made from Markdown (the guide's `template-html` and `template-md` parameters);
;;;   - for each resource, each page its kind's configuration names — the base page, a profile's
;;;     definitions, mappings, testing, examples and history pages, the AI view, the change
;;;     history, and a page for each format — each the named layout with `{{[type]}}`, `{{[id]}}`,
;;;     `{{[lang]}}` … replaced;
;;;   - with a template of the multilingual layout, each page under each language's folder, and
;;;     at the root a redirect that sends a reader to their language's.
;;; The formats are JSON's alone: XML and Turtle are not made by this toolkit.
;;;
;;; Data:
;;;   An IG is an ImplementationGuide as a jsexpr, its page tree finished (pages.rkt's finished-ig).
;;;   Defaults is the template's config.json `defaults`: a configuration name ("Any", "example",
;;;   "StructureDefinition:extension", a type …) -> a Config, property name -> string.
;;;   A Stub is (cons path text): the path relative to temp/pages, "/" between its parts.
;;;   A Layout is (string -> string): a configuration's template path ("template/layouts/x.html")
;;;   to its text.

(require racket/contract racket/list racket/string racket/match
         (only-in fhir/igtools/codes code:ig-parameters)
         (only-in fhir/core/r4/codes code:guide-page-generation code:structure-definition-kind
                  code:type-derivation-rule)
         (only-in fhir/site/template ig-parameter))

(provide (contract-out
          [page-stubs (->* (hash? (listof hash?) hash? (listof string?) (-> string? string?))
                           (#:example? (-> hash? any/c)
                            #:languages (listof string?)
                            #:multilingual? any/c
                            #:formats (listof string?))
                           (listof (cons/c string? string?)))]
          [lang-redirect (-> (listof string?) string?)]
          [narrative-stub (-> string? (or/c string? #f) string?)]
          [replaced (-> string? hash? (hash/c string? string?) (or/c string? #f) string?)]
          [property (-> hash? hash? any/c string? (or/c string? #f))]))

;; ---------------------------------------------------------------------------------------------
;; the texts

;; lang-redirect : (listof string) -> string   the page at the root of a multilingual site, which
;; sends a reader to their language's page (makeLangRedirect)
(define (lang-redirect languages)
  (string-append
   "---\r\n---\r\n"
   "<html lang=\"en\"><head>{% if site.data.fhir.csp %}<meta http-equiv=\"Content-Security-Policy\" "
   "content=\"{{site.data.fhir.csp | escape}}\"/>{% endif %}<title>Redirect File</title></head>"
   "<body data-langs=\"" (xml-escape (string-join languages ",")) "\">\r\n"
   "<!--ReleaseHeader--><p id=\"publish-box\">Publish Box goes here</p><!--EndReleaseHeader-->\r\n"
   "<script type=\"text/javascript\" src=\"{{site.data.info.assets}}assets/js/lang-redirects.js\"></script>\r\n"
   "</body></html>\r\n"))

;; xml-escape : string -> string   (Utilities.escapeXml)
(define (xml-escape s)
  (for/fold ([s s]) ([p (in-list '(("&" . "&amp;") ("<" . "&lt;") (">" . "&gt;") ("\"" . "&quot;") ("'" . "&apos;")))])
    (string-replace s (car p) (cdr p))))

;; narrative-stub : string string|#f -> string   a narrative page: the page template included, in a
;; language's folder (root-path one folder up) or, with no language, at the root
(define (narrative-stub template lang)
  (if lang
      (string-append "---\r\n---\r\n{% assign root-path = '../' %}{% include " template " lang='" lang "' %}")
      (string-append "---\r\n---\r\n{% assign root-path = '' %}{% include " template " %}")))

;; replaced : string Resource (hash string string) string|#f -> string   a layout or a page name
;; with the resource's facts put in (doReplacements). `{{[fmt]}}` is left as it is when there is no
;; format, as the IG Publisher leaves it.
(define (replaced s r vars format)
  (define id (hash-ref r 'id))
  (define type (hash-ref r 'resourceType))
  (let* ([s (string-replace s "{{[title]}}" (resource-title r))]
         [s (string-replace s "{{[name]}}" (string-append id (if format (string-append "-" format) "") "-html"))]
         [s (string-replace s "{{[id]}}" id)]
         [s (if format (string-replace s "{{[fmt]}}" format) s)]
         [s (string-replace s "{{[type]}}" type)]
         [s (string-replace s "{{[uid]}}" (string-append type "=" id))])
    (for/fold ([s s]) ([(n v) (in-hash vars)])
      (string-replace s (string-append "{{[" n "]}}") v))))

;; resource-title : Resource -> string   what the IG Publisher calls the resource (its title, else
;; its name; no layout of the HL7 template asks for it)
(define (resource-title r)
  (define t (or (hash-ref r 'title #f) (hash-ref r 'name #f)))
  (if (string? t) t "?title?"))

;; ---------------------------------------------------------------------------------------------
;; a resource's configuration

;; sd-type : StructureDefinition -> string   its kind for configuration (getSDType): "extension",
;; "resourcedefn" for a resource it defines, else its kind (":abstract" after an abstract one)
(define (sd-type sd)
  (cond
    [(equal? (hash-ref sd 'type #f) "Extension") "extension"]
    [(and (equal? (hash-ref sd 'kind #f) (code:structure-definition-kind "resource"))
          (equal? (hash-ref sd 'derivation #f) (code:type-derivation-rule "specialization")))
     "resourcedefn"]
    [else (string-append (hash-ref sd 'kind "") (if (eq? (hash-ref sd 'abstract #f) #t) ":abstract" ""))]))

(define (structure-definition? r) (equal? (hash-ref r 'resourceType #f) "StructureDefinition"))
(define (guide? r) (equal? (hash-ref r 'resourceType #f) "ImplementationGuide"))

;; own-config : Defaults Resource boolean -> Config|#f   the configuration the resource is given
;; (findConfiguration): a definition's by its kind, the guide's unless it is experimental, an
;; example's. (A configuration for canonical resources, "<type>:canonical", is not looked for: the
;; HL7 template names none.)
(define (own-config defaults r example?)
  (define (named n) (let ([c (hash-ref defaults (string->symbol n) #f)]) (and (hash? c) c)))
  (or (cond
        [(structure-definition? r) (named (string-append "StructureDefinition:" (sd-type r)))]
        [(guide? r) (and (not (eq? (hash-ref r 'experimental #f) #t)) (named "ImplementationGuide:base"))]
        [else #f])
      (and example? (named "example"))))

;; property : Defaults Resource boolean string -> string|#f   a property of the resource's
;; configuration (getProperty): its own, then (unless it is an example) its definition kind's,
;; then its type's, then every resource's ("Any")
(define (property defaults r example? name)
  (define key (string->symbol name))
  (define (in c) (and (hash? c) (let ([v (hash-ref c key #f)]) (and (string? v) v))))
  (define (named n) (hash-ref defaults (string->symbol n) #f))
  (or (in (own-config defaults r example?))
      (and (not example?) (structure-definition? r) (in (named (string-append "StructureDefinition:" (sd-type r)))))
      (in (named (hash-ref r 'resourceType)))
      (in (named "Any"))))

;; ---------------------------------------------------------------------------------------------
;; the stubs

;; page-stubs : IG (listof Resource) Defaults (listof string) Layout -> (listof Stub)
;;   every stub the IG Publisher writes for the guide's pages and resources. `extras` are the
;;   template's extraTemplates names, in order.
(define (page-stubs ig resources defaults extras layout
                    #:example? [example? (lambda (r) #f)]
                    #:languages [languages '("en")]
                    #:multilingual? [multilingual? #t]
                    #:formats [formats '("json")])
  (define langs (if multilingual? languages '(#f)))
  (define redirect (lang-redirect languages))
  ;; at : string string|#f -> string   a page's path, in a language's folder or at the root
  (define (at name lang) (if lang (string-append lang "/" name) name))
  ;; wrapper : … -> (listof Stub)   one page of one resource in every language (genWrapper)
  (define (wrapper r ex? template output format extension)
    (cond
      [(or (not template) (string=? template "")) '()]
      [else
       (define name (output-name r output format extension))
       (cond
         [(regexp-match? #rx"#" name) '()]
         [else
          (append
           (if multilingual? (list (cons name redirect)) '())
           (for/list ([lang (in-list langs)])
             (define vars (if lang (hash "lang" lang "langsuffix" (string-append "-" lang)) (hash "langsuffix" "")))
             (cons (at name lang) (replaced (layout template) r vars format))))])]))
  (define (resource-stubs r)
    (define ex? (and (example? r) #t))
    (define (prop n) (property defaults r ex? n))
    (append
     (wrapper r ex? (or (and (structure-definition? r) (prop (string-append "template-base-" (hash-ref r 'kind ""))))
                        (prop "template-base"))
              (prop "base") #f "")
     (wrapper r ex? (prop "template-defns") (prop "defns") #f "definitions")
     (append* (for/list ([t (in-list extras)] #:unless (member t '("format" "defns")))
                (wrapper r ex? (prop (string-append "template-" t)) (prop t) #f t)))
     (append* (for/list ([f (in-list formats)])
                (wrapper r ex? (prop "template-format") (prop "format") f "")))))
  (append (narrative-stubs ig languages langs multilingual? redirect at)
          (append* (map resource-stubs resources))))

;; output-name : Resource string|#f string|#f string -> string   (determineOutputName)
(define (output-name r output format extension)
  (define name (or output (string-append "{{[type]}}-{{[id]}}"
                                         (if (string=? extension "") "" (string-append "-" extension))
                                         (if format ".{{[fmt]}}" "")
                                         ".html")))
  (if (regexp-match? #rx"[{][{][[]" name) (replaced name r (hash) format) name))

;; narrative-stubs : IG … -> (listof Stub)   each page of the tree made from HTML or Markdown
;; (applyPageTemplate)
(define (narrative-stubs ig languages langs multilingual? redirect at)
  (define html-template (ig-parameter ig (code:ig-parameters "template-html")))
  (define md-template (ig-parameter ig (code:ig-parameters "template-md")))
  (let walk ([page (hash-ref (hash-ref ig 'definition (hasheq)) 'page (hasheq))])
    (define name (or (hash-ref page 'nameUrl #f) (hash-ref page 'name #f)))
    (define template
      (and (string? name) (string-suffix? name ".html")
           (match (hash-ref page 'generation #f)
             [(== (code:guide-page-generation "html")) html-template]
             [(== (code:guide-page-generation "markdown")) md-template]
             [_ #f])))
    (append
     (cond
       [(not template) '()]
       [multilingual? (cons (cons name redirect)
                            (for/list ([l (in-list languages)]) (cons (at name l) (narrative-stub template l))))]
       [else (list (cons name (narrative-stub template #f)))])
     (append* (map walk (hash-ref page 'page '()))))))

(module+ test
  (require rackunit)
  (define layouts (hash "template/layouts/layout-profile.html" "{{[type]}}/{{[id]}} {{[lang]}}{{[langsuffix]}} {{[fmt]}}"
                        "template/layouts/layout-format.html" "{{[name]}} {{[fmt]}}"
                        "template/layouts/layout-ai.html" "ai {{[id]}}"
                        "template/layouts/layout-instance.html" "instance {{[id]}}"))
  (define defaults
    (hasheq 'Any (hasheq 'template-base "template/layouts/layout-instance.html"
                         'template-format "template/layouts/layout-format.html"
                         'template-ai "template/layouts/layout-ai.html"
                         'base "{{[type]}}-{{[id]}}.html" 'format "{{[type]}}-{{[id]}}.{{[fmt]}}.html"
                         'ai "{{[type]}}-{{[id]}}.ai.html")
            'ImplementationGuide:base (hasheq 'template-base "" 'template-format "" 'base "index.html")
            'StructureDefinition (hasheq 'template-base "template/layouts/layout-profile.html"
                                         'format "{{[type]}}-{{[id]}}.profile.{{[fmt]}}.html")
            'example (hasheq 'template-base "template/layouts/layout-instance.html")))
  (define ig (hasheq 'resourceType "ImplementationGuide" 'id "g"
                     'definition (hasheq 'parameter (list (hasheq 'code "template-html" 'value "template-page.html")
                                                          (hasheq 'code "template-md" 'value "template-page-md.html"))
                                         'page (hasheq 'nameUrl "toc.html" 'generation "html"
                                                       'page (list (hasheq 'nameUrl "index.html" 'generation "markdown")
                                                                   (hasheq 'nameUrl "x.html" 'generation "generated"))))))
  (define sd (hasheq 'resourceType "StructureDefinition" 'id "p" 'kind "resource" 'derivation "constraint" 'type "Patient"))
  (define pat (hasheq 'resourceType "Patient" 'id "a"))
  (define stubs (page-stubs ig (list ig sd pat) defaults '("mappings" "format" "ai") (lambda (t) (hash-ref layouts t))
                            #:example? (lambda (r) (eq? r pat))))
  (define (of p) (cdr (assoc p stubs)))
  (check-equal? (of "en/toc.html") "---\r\n---\r\n{% assign root-path = '../' %}{% include template-page.html lang='en' %}")
  (check-equal? (of "en/index.html") "---\r\n---\r\n{% assign root-path = '../' %}{% include template-page-md.html lang='en' %}")
  (check-false (assoc "en/x.html" stubs))
  (check-equal? (of "toc.html") (lang-redirect '("en")))
  (check-equal? (of "en/StructureDefinition-p.html") "StructureDefinition/p en-en {{[fmt]}}")
  (check-equal? (of "en/StructureDefinition-p.profile.json.html") "p-json-html json")
  (check-equal? (of "en/ImplementationGuide-g.ai.html") "ai g")
  (check-false (assoc "en/ImplementationGuide-g.json.html" stubs) "the guide's own config makes no format page")
  (check-equal? (of "en/Patient-a.html") "instance a")
  (check-equal? (of "en/Patient-a.json.html") "a-json-html json")
  (check-equal? (sort (map car stubs) string<?)
                (sort '("toc.html" "en/toc.html" "index.html" "en/index.html"
                        "ImplementationGuide-g.ai.html" "en/ImplementationGuide-g.ai.html"
                        "StructureDefinition-p.html" "en/StructureDefinition-p.html"
                        "StructureDefinition-p.profile.json.html" "en/StructureDefinition-p.profile.json.html"
                        "StructureDefinition-p.ai.html" "en/StructureDefinition-p.ai.html"
                        "Patient-a.html" "en/Patient-a.html" "Patient-a.json.html" "en/Patient-a.json.html"
                        "Patient-a.ai.html" "en/Patient-a.ai.html")
                      string<?))
  (check-true (regexp-match? #rx"data-langs=\"en,fr\"" (lang-redirect '("en" "fr")))))
