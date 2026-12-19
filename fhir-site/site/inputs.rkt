#lang racket/base
;;; inputs.rkt — the files of a site's source that come from the guide's own folders and from the
;;; publication pack, made as the IG Publisher makes them before Jekyll runs:
;;;
;;;   - the template's pre-process rules (its config.json, `pre-process`): each rule names a folder
;;;     of the guide (input/includes, input/pagecontent, fsh-generated/includes …), where its files
;;;     go (`_includes`, `_data`), and perhaps a transform. The one transform the HL7 templates name,
;;;     template/scripts/processPages.xslt, is done here (`process-page`): an XHTML page loses its
;;;     schema attributes, a named anchor gets a space so it is no empty element, a heading with no
;;;     anchor gets one numbered by where it stands, a page of several sections gets a table of
;;;     contents, a `DRAFT` comment becomes the work-in-progress note; the result is written as
;;;     an XSLT processor writes XML (an element with nothing in it closes itself, attributes as
;;;     written, `&`, `<`, `>` escaped). Into `_includes` a file goes at the top and once for each
;;;     language (`_includes/en/…`); a transformed page for each language only;
;;;   - the publisher's page keywords in a page (`processCustomLiquid`): `{% lang-fragment x.xhtml %}`
;;;     is the include of x in the page's language, `{%! keyword … %}` the keyword kept as text.
;;;     The others (sql, fragment, json, dataset, multi-map, class-diagram, `[[[…]]]`) are not done
;;;     here and are said;
;;;   - the guide's images (input/images), at the top and in each language's folder;
;;;   - the publication pack's files the pages draw on (hl7.fhir.pubpack `package/other/`: its
;;;     stylesheets and scripts, the table images and icons — the publisher's `needFile` rule), and
;;;     the publisher's own page scripts (publisher/fhir-publisher-scripts.js, from its jar), at the
;;;     top and in each language's folder.
;;;
;;; Data:
;;;   A File is (cons rel content): a path relative to the site's source and its content, bytes or
;;;   the path of a file to copy.
;;;   Findings: (listof string?), said about what was not done.

(require racket/contract racket/file racket/list racket/string racket/path racket/runtime-path
         file/gunzip file/untar (prefix-in x: xml)
         (only-in fhir/package-set [package-file named-package]))

(provide (contract-out
          [input-files (-> path-string? hash? (listof string?) (values (listof (cons/c string? (or/c bytes? path?))) (listof string?)))]
          [pubpack-files (-> (listof string?) (listof (cons/c string? bytes?)))]
          [process-page (-> string? (values (or/c string? #f) (listof string?)))]
          [page-keywords (-> string? (or/c string? #f) (values string? (listof string?)))]
          [publisher-file? (-> string? boolean?)]))

(define-runtime-path publisher-scripts "publisher/fhir-publisher-scripts.js")

;; ---- the template's pre-process rules ------------------------------------------------------------
;; input-files : path hash (listof lang) -> (values (listof File) Findings)   what the rules of the
;; template's config, the guide's images, put in the source
(define (input-files dir config languages)
  (define findings '())
  (define (say! s) (set! findings (cons s findings)))
  (define (folder-files folder)
    (define d (build-path dir folder))
    (if (directory-exists? d)
        (sort (for/list ([f (in-directory d (lambda (p) (not (hidden? p))))]
                         #:when (and (file-exists? f) (not (hidden? f))))
                (path->string (find-relative-path (simple-form-path d) (simple-form-path f))))
              string<?)
        '()))
  (define ruled
    (for*/list ([rule (in-list (hash-ref config 'pre-process '()))]
                [folder (in-value (hash-ref rule 'folder #f))]
                #:when folder
                [rel (in-list (folder-files folder))])
      (define to (hash-ref rule 'relativePath ""))
      (define transform (hash-ref rule 'transform #f))
      (define src (build-path dir folder rel))
      (define pages? (equal? to "_includes"))
      (define (at lang) (string-join (filter (lambda (s) (not (string=? s ""))) (list to (or lang "") rel)) "/"))
      (define page-text? (regexp-match? #rx"[.](html|md|xml)$" rel))
      (cond
        [(and transform (regexp-match? #rx"[.]xml$" rel))
         (unless (regexp-match? #rx"processPages[.]xslt$" transform)
           (say! (format "~a/~a: the transform ~a is not done here" folder rel transform)))
         (define-values (out said) (process-page (file->string src)))
         (for-each (lambda (s) (say! (format "~a/~a: ~a" folder rel s))) said)
         (if out
             (for/list ([lang (in-list languages)])
               (define-values (text said) (page-keywords out lang))
               (for-each (lambda (s) (say! (format "~a/~a: ~a" folder rel s))) said)
               (cons (at lang) (string->bytes/utf-8 text)))
             '())]
        [page-text?
         (define-values (text said) (page-keywords (file->string src) #f))
         (for-each (lambda (s) (say! (format "~a/~a: ~a" folder rel s))) said)
         (define bs (string->bytes/utf-8 text))
         (cons (cons (at #f) bs)
               (if pages? (for/list ([lang (in-list languages)]) (cons (at lang) bs)) '()))]
        [else
         (cons (cons (at #f) src)
               (if pages? (for/list ([lang (in-list languages)]) (cons (at lang) src)) '()))])))
  (define images
    (for*/list ([rel (in-list (folder-files "input/images"))]
                [where (in-list (cons #f languages))])
      (cons (if where (string-append where "/" rel) rel) (build-path dir "input" "images" rel))))
  (values (append (flatten-files ruled) images) (reverse findings)))

;; flatten-files : (listof (or/c File (listof File))) -> (listof File)
(define (flatten-files xs)
  (append* (for/list ([x (in-list xs)]) (if (and (pair? x) (string? (car x))) (list x) x))))

;; hidden? : path -> boolean   a file or folder whose name begins with a dot
(define (hidden? p)
  (define-values (_ name __) (split-path p))
  (and (path? name) (regexp-match? #rx"^[.]" (path->string name))))

;; ---- the publisher's page keywords ---------------------------------------------------------------
(define keywords '("sql" "fragment" "json" "class-diagram" "uml" "multi-map" "lang-fragment" "dataset"))

;; page-keywords : string lang|#f -> (values string Findings)   processCustomLiquid: `lang-fragment`
;; and `{%!` done; any other keyword said, and shown in its place as written
(define (page-keywords src lang)
  (define said '())
  (define text
    (for/fold ([s src]) ([k (in-list keywords)])
      (define s1
        (regexp-replace* (pregexp (string-append "\\{% " k "([^%]*)%\\}")) s
                         (lambda (all args)
                           (cond
                             [(equal? k "lang-fragment")
                              (string-append "{% include " (string-replace (string-trim args) ".xhtml" "")
                                             "-" (or lang "en") ".xhtml %}")]
                             ;; shown in its place, as written, so the rest of the page is
                             ;; rendered (left as it stood, Liquid refused the whole page: CRD's
                             ;; cards page came out empty)
                             [else (set! said (cons (format "the page keyword {% ~a %} is not done here" k) said))
                                   (string-append "<pre class=\"not-made\" title=\"not made by this build\">{% raw %}"
                                                  all "{% endraw %}</pre>")]))))
      (regexp-replace* (pregexp (string-append "\\{%! (" k "[^%]*)%\\}")) s1
                       (lambda (all body) (string-append "{% raw %}{% " body "%}{% endraw %}")))))
  (when (regexp-match? #rx"\\[\\[\\[" text)
    (set! said (cons "a reference written [[[…]]] is not done here" said)))
  (values text (reverse (remove-duplicates said))))

;; ---- processPages.xslt ---------------------------------------------------------------------------
(define xhtml-ns "http://www.w3.org/1999/xhtml")
(define stu-note
  (string-append "<blockquote class=\"stu-note\"><table><tbody><tr><td><img src=\"work-98936_640.png\" alt=\"Work in Progress icon\" height=\"30\" width=\"30\"/></td>"
                 "<td>{{site.data.stringsBase[lang]['WorkInProgress']}}</td></tr></tbody></table></blockquote>"))

;; process-page : string -> (values string|#f Findings)   the page as the template's transform writes
;; it (#f when the transform would stop: no XHTML, an h1 or h2, not well-formed)
(define (process-page text)
  (define doc
    (with-handlers ([exn:fail? (lambda (e) #f)])
      (parameterize ([x:collapse-whitespace #f] [x:read-comments #t] [x:xml-count-bytes #f])
        (x:read-xml (open-input-string text)))))
  (define root (and doc (x:document-element doc)))
  (define said '())
  (define (say! s) (set! said (cons s said)))
  (cond
    [(not root) (values #f (list "it is not well-formed XML"))]
    [(not (equal? (attr-value root 'xmlns) xhtml-ns)) (values #f (list "only XHTML-namespaced content is permitted"))]
    [(has-heading? root '(h1 h2)) (values #f (list "\"h1\" and \"h2\" elements are not permitted"))]
    [else
     (define headings (all-headings root))
     (define out (open-output-string))
     (define (hierarchy h) (find-hierarchy headings h))
     ;; the root, a div
     (define root? (eq? (x:element-name root) 'div))
     (write-element root out hierarchy say! #t
                    (and root?
                         (let ([h3s (filter (lambda (c) (and (x:element? c) (eq? (x:element-name c) 'h3))) (x:element-content root))])
                           (and (> (length h3s) 1) (toc root h3s hierarchy)))))
     (values (get-output-string out) (reverse said))]))

;; attr-value : element symbol -> string|#f
(define (attr-value e name)
  (for/first ([a (in-list (x:element-attributes e))] #:when (eq? (x:attribute-name a) name))
    (x:attribute-value a)))

;; has-heading? : element (listof symbol) -> boolean
(define (has-heading? e names)
  (or (memq (x:element-name e) names)
      (for/or ([c (in-list (x:element-content e))]) (and (x:element? c) (has-heading? c names)))))

;; all-headings : element -> (listof element)   h1…h5 in document order
(define (all-headings e)
  (append (if (memq (x:element-name e) '(h1 h2 h3 h4 h5)) (list e) '())
          (append* (for/list ([c (in-list (x:element-content e))] #:when (x:element? c)) (all-headings c)))))

;; level : element -> natural
(define (level h) (string->number (substring (symbol->string (x:element-name h)) 1)))

;; find-hierarchy : (listof element) element -> string   the template's findHierarchy: the heading's
;; number among the headings before it (1.2.3), walked back one heading at a time
(define (find-hierarchy headings h)
  (define before (reverse (take headings (index-of headings h eq?))))
  (let loop ([h h] [before before] [hs ""] [prev-count 0] [prev-level (level h)])
    (define lv (level h))
    (define count (if (= prev-level lv) (add1 prev-count) prev-count))
    (define new-hs (if (string=? hs "") (number->string count) (format "~a.~a" count hs)))
    (cond
      [(null? before) new-hs]
      [(< lv prev-level) (loop (car before) (cdr before) new-hs 1 lv)]
      [else (loop (car before) (cdr before) hs count prev-level)])))

;; toc : element (listof element) (element -> string) -> string   the contents of a page of sections
(define (toc root h3s hierarchy)
  (string-append
   "<div class=\"markdown-toc\" data-fhir=\"generated\"><p>{% assign lang = page.path | split: \"/\" | first %}{{site.data.stringsBase[lang]['Contents']}}:</p><ul>"
   (apply string-append
          (for/list ([h (in-list h3s)])
            (define link (or (anchor-before root h) (hierarchy h)))
            (format "<li><a href=\"#~a\">~a</a></li>" (escape-attr link) (escape-text (string-value h)))))
   "</ul></div>"))

;; anchor-before : element element -> string|#f   the name of an `a` with a name just before h
(define (anchor-before parent h)
  (define els (filter x:element? (x:element-content parent)))
  (define i (index-of els h eq?))
  (and i (> i 0)
       (let ([p (list-ref els (sub1 i))])
         (and (eq? (x:element-name p) 'a) (attr-value p 'name)))))

;; string-value : element -> string   the text in it
(define (string-value e)
  (apply string-append
         (for/list ([c (in-list (x:element-content e))])
           (cond [(x:element? c) (string-value c)] [else (text-of c)]))))

;; text-of : content -> string   a text node's characters ("" for a comment or an instruction)
(define (text-of c)
  (cond [(x:pcdata? c) (x:pcdata-string c)]
        [(x:cdata? c) (let ([s (x:cdata-string c)]) (substring s 9 (- (string-length s) 3)))]
        [(x:entity? c) (entity-string c)]
        [else ""]))

;; entity-string : entity -> string
(define (entity-string c)
  (define t (x:entity-text c))
  (if (number? t) (string (integer->char t))
      (case t [(amp) "&"] [(lt) "<"] [(gt) ">"] [(quot) "\""] [(apos) "'"] [else (format "&~a;" t)])))

;; write-element : element port (element -> string) (string -> void) boolean (string|#f) -> void
(define (write-element e out hierarchy say! root? contents)
  (define name (symbol->string (x:element-name e)))
  (define attrs
    (for/list ([a (in-list (x:element-attributes e))]
               #:unless (let ([n (symbol->string (x:attribute-name a))])
                          (or (string-prefix? n "xmlns:") (equal? n "xsi:schemaLocation")
                              (and (equal? n "xmlns") (not root?)))))
      a))
  (define kids
    (append (if contents (list contents) '())
            (content-of e out hierarchy say!)
            (if (and (equal? name "a") (attr-value e 'name)) (list " ") '())))
  (write-string (string-append "<" name) out)
  (for ([a (in-list attrs)])
    (write-string (format " ~a=\"~a\"" (x:attribute-name a) (escape-attr (normalize-attr (x:attribute-value a)))) out))
  (cond
    [(null? kids) (write-string "/>" out)]
    [else (write-string ">" out)
          (for ([k (in-list kids)]) (if (procedure? k) (k) (write-string k out)))
          (write-string (string-append "</" name ">") out)]))

;; content-of : element port … -> (listof (or/c string (-> void)))   the children, each written when
;; its turn comes (a string is already written XML)
(define (content-of e out hierarchy say!)
  (define els (filter x:element? (x:element-content e)))
  (for/fold ([acc '()] #:result (reverse acc)) ([c (in-list (x:element-content e))])
    (cond
      [(x:element? c)
       (define name (x:element-name c))
       (define anchored
         (and (memq name '(h3 h4 h5))
              (let* ([i (index-of els c eq?)]
                     [p (and (> i 0) (list-ref els (sub1 i)))])
                (and p (eq? (x:element-name p) 'a) (attr-value p 'name)))))
       (define pre
         (cond
           [(and (memq name '(h3 h4 h5)) (not anchored))
            (define h (hierarchy c))
            (say! (format "No permalink anchor for heading ~a - ~a" name (string-value c)))
            (list (format "<a name=\"~a\"> </a>" (escape-attr h)))]
           [else '()]))
       (append (list (lambda () (write-element c out hierarchy say! #f #f))) (reverse pre) acc)]
      [(x:comment? c)
       (define t (x:comment-text c))
       (cons (if (string=? (string-downcase (normalize-space t)) "draft")
                 stu-note
                 (string-append "<!--" t "-->"))
             acc)]
      [(x:p-i? c) acc]
      [else (cons (escape-text (text-of c)) acc)])))

;; normalize-space : string -> string
(define (normalize-space s) (string-normalize-spaces s))

;; normalize-attr : string -> string   an attribute's line breaks and tabs as spaces (XML's rule)
(define (normalize-attr s) (regexp-replace* #rx"[\t\r\n]" s " "))

;; escape-text : string -> string
(define (escape-text s)
  (regexp-replace* #rx"[&<>]" s (lambda (c) (case c [("&") "&amp;"] [("<") "&lt;"] [else "&gt;"]))))

;; escape-attr : string -> string
(define (escape-attr s)
  (regexp-replace* #rx"[&<>\"]" s (lambda (c) (case c [("&") "&amp;"] [("<") "&lt;"] [(">") "&gt;"] [else "&quot;"]))))

;; ---- the publication pack -------------------------------------------------------------------------
;; publisher-file? : string -> boolean   needFile: what of the pack the pages may draw on
(define (publisher-file? s)
  (or (string-suffix? s ".css") (string-prefix? s "tbl") (string-suffix? s ".js") (string-prefix? s "icon")
      (string-prefix? s "conf-")
      (and (member s '("modifier.png" "alert.jpg" "tree-filter.png" "mustsupport.png" "information.png"
                       "summary.png" "help.png" "new.png" "lock.png" "external.png" "cc0.png" "target.png" "link.svg"))
           #t)))

;; pack-files : -> (listof (cons name bytes))   the pack's files the pages need, read once
(define pack-files
  (let ([kept #f])
    (lambda ()
      (unless kept
        (define pkg (named-package "hl7.fhir.pubpack"))
        (define found '())
        (when pkg
          (call-with-input-file pkg
            (lambda (in)
              (define-values (pin pout) (make-pipe))
              (thread (lambda () (gunzip-through-ports in pout) (close-output-port pout)))
              (untar pin
                     #:filter (lambda (path . _)
                                (define m (regexp-match #rx"^package/other/([^/]+)$" (path->string path)))
                                (and m (publisher-file? (cadr m))))
                     #:handle-entry (lambda (kind path content size attribs)
                                      (when (eq? kind 'file)
                                        (set! found (cons (cons (cadr (regexp-match #rx"([^/]+)$" (path->string path)))
                                                                (read-bytes size content))
                                                          found)))
                                      '())))))
        (set! kept (sort found string<? #:key car)))
      kept)))

;; fill-lang : bytes lang -> bytes   fillLangTemplate: a file that begins `--` with its {{lang}} filled
(define (fill-lang bs lang)
  (if (and (>= (bytes-length bs) 2) (equal? (subbytes bs 0 2) #"--"))
      (regexp-replace* #rx#"{{lang}}" bs (string->bytes/utf-8 lang))
      bs))

;; pubpack-files : (listof lang) -> (listof (cons rel bytes))   the pack's files and the publisher's
;; scripts, at the top and in each language's folder
(define (pubpack-files languages)
  (define all (append (pack-files) (list (cons "fhir-publisher-scripts.js" (file->bytes publisher-scripts)))))
  (append all
          (for*/list ([lang (in-list languages)] [f (in-list all)])
            (cons (string-append lang "/" (car f)) (fill-lang (cdr f) lang)))))

(module+ test
  (require rackunit)
  (define-values (t said) (page-keywords "a {% lang-fragment dependency-table.xhtml %} b {%! sql x %}" "en"))
  (check-equal? t "a {% include dependency-table-en.xhtml %} b {% raw %}{% sql x %}{% endraw %}")
  (check-equal? said '())
  (define-values (t2 said2) (page-keywords "{% sql select 1 %}" "en"))
  (check-equal? t2 "<pre class=\"not-made\" title=\"not made by this build\">{% raw %}{% sql select 1 %}{% endraw %}</pre>")
  (check-equal? (length said2) 1)
  (define-values (p ps) (process-page "<div xmlns=\"http://www.w3.org/1999/xhtml\" xmlns:xsi=\"http://www.w3.org/2001/XMLSchema-instance\">\n<a name=\"x\"></a><h3>One</h3><h3>Two &amp; <b>2</b></h3><img src=\"a\"\n  alt=\"b\"></img><!-- DRAFT --></div>\n"))
  (check-equal? p (string-append "<div xmlns=\"http://www.w3.org/1999/xhtml\">"
                                 "<div class=\"markdown-toc\" data-fhir=\"generated\"><p>{% assign lang = page.path | split: \"/\" | first %}{{site.data.stringsBase[lang]['Contents']}}:</p><ul><li><a href=\"#x\">One</a></li><li><a href=\"#2\">Two &amp; 2</a></li></ul></div>"
                                 "\n<a name=\"x\"> </a><h3>One</h3><a name=\"2\"> </a><h3>Two &amp; <b>2</b></h3><img src=\"a\" alt=\"b\"/>"
                                 stu-note "</div>"))
  (check-equal? ps '("No permalink anchor for heading h3 - Two & 2"))
  (define-values (bad _) (process-page "<div xmlns=\"http://www.w3.org/1999/xhtml\"><h2>x</h2></div>"))
  (check-false bad)
  (check-true (publisher-file? "tbl_bck0.png"))
  (check-false (publisher-file? "dragon.png"))
  (check-equal? (fill-lang #"--x {{lang}}" "de") #"--x de"))
