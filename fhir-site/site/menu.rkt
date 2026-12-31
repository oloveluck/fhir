#lang racket/base
;;; menu.rkt — the pages' menu, from the `menu` of the guide's sushi-config.yaml.
;;;
;;; Every page includes `menu.xml`. SUSHI writes it into fsh-generated/includes; this toolkit's own
;;; FSH compiler writes resources only, so a guide compiled by it has none. It is made here as SUSHI
;;; makes it: a list of links, a nested mapping a drop-down. A guide that brings its own menu.xml
;;; (either folder below) keeps it.
;;;
;;; Data:
;;;   A Menu is a (listof (cons label Target)); a Target is a url (string) or a Menu.

(require racket/contract racket/list racket/match racket/string
         (only-in fhir/ig-config read-ig-config ig-config-yaml)
         (only-in fhir/yaml ymap ymap?))

(provide (contract-out
          ;; menu-files : guide-folder languages -> (listof (cons rel bytes))   the include, for the
          ;; site and for each language; none when the guide has its own or no sushi-config.yaml
          [menu-files (-> path-string? (listof string?) (listof (cons/c string? bytes?)))]
          [menu-xml (-> list? string?)]))

(define own-menus '("fsh-generated/includes/menu.xml" "input/includes/menu.xml"))

(define (menu-files dir languages)
  (define config (build-path dir "sushi-config.yaml"))
  (cond
    [(or (not (file-exists? config)) (for/or ([f (in-list own-menus)]) (file-exists? (build-path dir f)))) '()]
    [else
     (define xml (string->bytes/utf-8 (menu-xml (menu-of (ig-config-yaml (read-ig-config config))))))
     (for/list ([where (in-list (cons #f languages))])
       (cons (if where (string-append "_includes/" where "/menu.xml") "_includes/menu.xml") xml))]))

;; menu-of : YamlValue -> Menu   the file's `menu`, empty when it states none
(define (menu-of y)
  (define (read v)
    (match v
      [(ymap entries) (for/list ([e (in-list entries)] #:when (or (string? (cdr e)) (ymap? (cdr e))))
                        (cons (car e) (if (string? (cdr e)) (cdr e) (read (cdr e)))))]
      [_ '()]))
  (match y
    [(ymap entries) (read (cond [(assoc "menu" entries) => cdr] [else #f]))]
    [_ '()]))

;; menu-xml : Menu -> string
(define (menu-xml menu)
  (define (item e)
    (match e
      [(cons label (? string? url))
       ;; SUSHI's own mark for a link that opens in a new tab: `new-tab https://…`
       (define m (regexp-match #px"^new-tab\\s+(\\S+)$" url))
       (format "<li><a ~ahref=\"~a\">~a</a></li>" (if m "target=\"_blank\" " "") (escaped (if m (cadr m) url)) (escaped label))]
      [(cons label sub)
       (format "<li class=\"dropdown\"><a data-toggle=\"dropdown\" href=\"#\" class=\"dropdown-toggle\">~a<b class=\"caret\"></b></a><ul class=\"dropdown-menu\">~a</ul></li>"
               (escaped label) (string-append* (map item sub)))]))
  (format "<ul xmlns=\"http://www.w3.org/1999/xhtml\" class=\"nav navbar-nav\">~a</ul>\n" (string-append* (map item menu))))

;; escaped : string -> string
(define (escaped s)
  (for/fold ([s s]) ([r (in-list '(("&" . "&amp;") ("<" . "&lt;") (">" . "&gt;") ("\"" . "&quot;")))])
    (string-replace s (car r) (cdr r))))

(module+ test
  (require rackunit racket/file)
  (check-equal? (menu-xml '()) "<ul xmlns=\"http://www.w3.org/1999/xhtml\" class=\"nav navbar-nav\"></ul>\n")
  (define dir (make-temporary-file "menu~a" 'directory))
  (check-equal? (menu-files dir '("en")) '())
  (display-to-file "id: a\nmenu:\n  Home: index.html\n  More & more:\n    Spec: new-tab http://hl7.org/fhir\n" (build-path dir "sushi-config.yaml"))
  (define made (menu-files dir '("en")))
  (check-equal? (map car made) '("_includes/menu.xml" "_includes/en/menu.xml"))
  (define xml (bytes->string/utf-8 (cdr (first made))))
  (check-true (string-contains? xml "<li><a href=\"index.html\">Home</a></li>"))
  (check-true (string-contains? xml "class=\"dropdown-toggle\">More &amp; more<b"))
  (check-true (string-contains? xml "<ul class=\"dropdown-menu\"><li><a target=\"_blank\" href=\"http://hl7.org/fhir\">Spec</a></li></ul>"))
  ;; the guide's own menu is kept
  (make-directory* (build-path dir "input" "includes"))
  (call-with-output-file (build-path dir "input" "includes" "menu.xml") void)
  (check-equal? (menu-files dir '("en")) '())
  (delete-directory/files dir))
