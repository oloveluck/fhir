#lang racket/base
;;; converter.rkt — kramdown's element tree to HTML: a port of kramdown 2.6.1's HTML converter
;;; (lib/kramdown/converter/html.rb, converter/base.rb, utils/html.rb), its MathJax math engine and
;;; its Rouge syntax highlighter for plain text, with the options Jekyll 4.4.1 gives kramdown when
;;; the IG Publisher writes Jekyll's configuration: toc_levels 1..3, smart_quotes apos apos quot
;;; quot, typographic_symbols laquo "<<" raquo ">>", entity_output as_char, footnote_nr 1,
;;; syntax_highlighter rouge (default_lang plaintext, guess_lang true).
;;;
;;; kramdown: Copyright (C) 2009-2013 Thomas Leitner <t_leitner@gmx.at>. MIT licence (see base.rkt).
;;;
;;; Rouge is not ported. A code span or block in plain text (no language, or "plaintext", "text")
;;; is written as Rouge writes plain text (the text escaped). A block in a language Rouge has a
;;; lexer for is written the same way, without Rouge's token spans: `rouge-lexer?` says which
;;; languages those are, so that a caller can tell such output from Rouge's.

(require racket/string racket/list racket/runtime-path "base.rkt" "parser.rkt" "regexps.rkt")
(provide convert-html rouge-lexer?)

(define TOC-LEVELS '(1 2 3))
(define SMART-QUOTES (hasheq 'lsquo "apos" 'rsquo "apos" 'ldquo "quot" 'rdquo "quot"))
(define TYPOGRAPHIC-OPTION (hasheq 'laquo "<<" 'raquo ">>"))
(define FOOTNOTE-BACKLINK "&#8617;")
(define HIGHLIGHTER-CLASS " highlighter-rouge")

;; the names Rouge 4.7.0 finds a lexer by (tags and aliases), as data
(define-runtime-path rouge-file "rouge-lexers.rktd")
(define rouge-names (for/hash ([n (in-list (call-with-input-file rouge-file read))]) (values n #t)))
(define (rouge-lexer? name) (hash-ref rouge-names (string-downcase name) #f))
(define (plaintext-lexer? name) (member (string-downcase name) '("plaintext" "text" "plain")))

;; ---- utils/html.rb
(define ESCAPE-MAP (hash "<" "&lt;" ">" "&gt;" "&" "&amp;" "\"" "&quot;"))
(define NAME-START ":A-Z_a-z\u00C0-\u00D6\u00D8-\u00F6\u00F8-\u02FF\u0370-\u037D\u037F-\u1FFF\u200C-\u200D\u2070-\u218F\u2C00-\u2FEF\u3001-\uD7FF\uF900-\uFDCF\uFDF0-\uFFFD")
(define REFERENCE (string-append "&(?:[" NAME-START "][" NAME-START "\\-.0-9\u00B7\u0300-\u036F\u203F-\u2040]*;|#[0-9]+;|#x[0-9a-fA-F]+;)"))
(define ESCAPE-ALL #px"<|>|&")
(define ESCAPE-TEXT (pregexp (string-append REFERENCE "|<|>|&")))
(define ESCAPE-ATTRIBUTE (pregexp (string-append REFERENCE "|<|>|&|\"")))
;; escape-html : string ['all|'text|'attribute] -> string
(define (escape-html s [type 'all])
  (regexp-replace* (case type [(all) ESCAPE-ALL] [(text) ESCAPE-TEXT] [else ESCAPE-ATTRIBUTE]) s
                   (lambda (m) (hash-ref ESCAPE-MAP m m))))

;; entity-to-str : Entity [string] -> string   entity_output as_char
(define (entity-to-str e [original #f])
  (define c (entity-char e))
  (cond
    [(and c (or (equal? c "\"") (not (hash-has-key? ESCAPE-MAP c)))) c]
    [original original]
    [(and c (hash-has-key? ESCAPE-MAP c) (entity-name e)) (string-append "&" (entity-name e) ";")]
    [else (format "&#~a;" (entity-code e))]))

;; html-attributes : (listof (cons string string)) -> string
(define (html-attributes attr)
  (apply string-append
         (for/list ([p (in-list attr)])
           (define k (car p)) (define v (cdr p))
           (if (or (not v) (and (equal? k "id") (string=? (rb-strip v) "")))
               ""
               (format " ~a=\"~a\"" k (escape-html (if (string? v) v (format "~a" v)) 'attribute))))))

(define (spaces n) (make-string (max 0 n) #\space))
(define (format-as-span-html name attr body) (format "<~a~a>~a</~a>" name (html-attributes attr) body name))
(define (format-as-block-html name attr body indent)
  (format "~a<~a~a>~a</~a>\n" (spaces indent) name (html-attributes attr) body name))
(define (format-as-indented-block-html name attr body indent)
  (format "~a<~a~a>\n~a~a</~a>\n" (spaces indent) name (html-attributes attr) body (spaces indent) name))

;; convert-html : El -> string   the HTML of a parsed document
(define (convert-html root)
  (define footnote-counter 1)
  (define footnote-start 1)
  (define footnotes '())        ; vectors: name content number repeat (mutable)
  (define footnotes-by-name (make-hash))
  (define footnote-location #f)
  (define toc '())              ; (list level id children), in order
  (define toc-code #f)
  (define stack '())
  (define used-ids (make-hash))

  (define (convert e [indent -2])
    (case (el-type e)
      [(root) (convert-root e indent)]
      [(blank) "\n"]
      [(text raw_text) (escape-html (el-value e) 'text)]
      [(p) (convert-p e indent)]
      [(codeblock) (convert-codeblock e indent)]
      [(blockquote) (format-as-indented-block-html "blockquote" (el-attr e) (inner e indent) indent)]
      [(header) (convert-header e indent)]
      [(hr) (format "~a<hr~a />\n" (spaces indent) (html-attributes (el-attr e)))]
      [(ul ol) (convert-ul e indent)]
      [(dl) (format-as-indented-block-html "dl" (el-attr e) (inner e indent) indent)]
      [(li dd) (convert-li e indent)]
      [(dt) (convert-dt e indent)]
      [(html_element) (convert-html-element e indent)]
      [(xml_comment xml_pi) (convert-xml-comment e indent)]
      [(table thead tbody tfoot tr) (format-as-indented-block-html (symbol->string (el-type e)) (el-attr e) (inner e indent) indent)]
      [(td) (convert-td e indent)]
      [(comment) (if (eq? (el-opt e 'category) 'block)
                     (format "~a<!-- ~a -->\n" (spaces indent) (el-value e))
                     (format "<!-- ~a -->" (el-value e)))]
      [(br) "<br />"]
      [(a) (format-as-span-html "a" (el-attr e) (inner e indent))]
      [(img) (format "<img~a />" (html-attributes (el-attr e)))]
      [(codespan) (convert-codespan e)]
      [(footnote) (convert-footnote e)]
      [(raw) (convert-raw e)]
      [(em strong) (format-as-span-html (symbol->string (el-type e)) (el-attr e) (inner e indent))]
      [(entity) (entity-to-str (el-value e) (el-opt e 'original))]
      [(typographic_sym) (convert-typographic-sym e)]
      [(smart_quote) (entity-to-str (entity-by-name (hash-ref SMART-QUOTES (el-value e))))]
      [(math) (convert-math e indent)]
      [(abbreviation) (convert-abbreviation e)]
      [else ""]))

  (define (inner e indent)
    (define out (open-output-string))
    (set! stack (cons e stack))
    (for ([c (in-list (el-children e))]) (write-string (convert c (+ indent 2)) out))
    (set! stack (cdr stack))
    (get-output-string out))
  (define (parent) (and (pair? stack) (car stack)))

  (define (convert-p e indent)
    (cond
      [(el-opt e 'transparent) (inner e indent)]
      [(and (= (length (el-children e)) 1) (eq? (el-type (car (el-children e))) 'img)
            (let ([i (el-opt (car (el-children e)) 'ial)]) (and i (ial-has-ref? i "standalone"))))
       (convert-standalone-image e indent)]
      [else (format-as-block-html "p" (el-attr e) (inner e indent) indent)]))
  (define (convert-standalone-image e indent)
    (define img (car (el-children e)))
    (define fig (el-attr e))
    (define ia (el-attr img))
    (define-values (fig2 ia2)
      (for/fold ([f fig] [i ia]) ([k (in-list '("class" "id"))])
        (if (and (assoc k i) (not (assoc k f)))
            (values (append f (list (assoc k i))) (filter (lambda (p) (not (equal? (car p) k))) i))
            (values f i))))
    (define body (format "~a<img~a />\n~a<figcaption>~a</figcaption>\n" (spaces (+ indent 2)) (html-attributes ia2)
                         (spaces (+ indent 2)) (let ([p (assoc "alt" ia2)]) (if p (cdr p) ""))))
    (format-as-indented-block-html "figure" fig2 body indent))

  (define (convert-codeblock e indent)
    (define attr (el-attr e))
    (define-values (lang attr2) (extract-code-language! attr))
    (define l (or (el-opt e 'lang) lang))
    (define hl (highlight (el-value e) l))
    (cond
      [hl
       (define a3 (add-highlighter-class attr2 (or lang "plaintext")))
       (format "~a<div~a>~a~a</div>\n" (spaces indent) (html-attributes a3) hl (spaces indent))]
      [else
       (define result (regexp-replace #px"\n$" (escape-html (el-value e)) ""))
       (define code-attr (if lang (list (cons "class" (string-append "language-" lang))) '()))
       (format "~a<pre~a><code~a>~a\n</code></pre>\n" (spaces indent) (html-attributes attr2) (html-attributes code-attr) result)]))

  ;; highlight : string (or string #f) -> (or string #f)   Rouge's HTMLLegacy formatter on plain text
  (define (highlight text lang)
    (define name (or lang "plaintext"))
    (define base (car (string-split (string-append name "?") "?")))
    (and (or (plaintext-lexer? base) (rouge-lexer? base))
         (format "<div class=\"highlight\"><pre class=\"highlight\"><code>~a</code></pre></div>" (rouge-escape text))))

  (define (convert-header e indent)
    (define attr (el-attr e))
    (define id (let ([p (assoc "id" attr)]) (and p (cdr p))))
    (define attr2 (if id attr (append attr (list (cons "id" (generate-id (el-opt e 'raw_text)))))))
    (define id2 (cdr (assoc "id" attr2)))
    (when (and id2 (in-toc? e)) (set! toc (append toc (list (list (el-opt e 'level) id2 (el-children e))))))
    (format-as-block-html (format "h~a" (max 1 (min 6 (el-opt e 'level)))) attr2 (inner e indent) indent))
  (define (in-toc? e)
    (and (memv (el-opt e 'level) TOC-LEVELS)
         (not (regexp-match? #px"\\bno_toc\\b" (or (attr-ref e "class") "")))))
  (define (generate-id str)
    (define g0 (basic-generate-id str))
    (define g1 (if (string=? g0 "") "section" g0))
    (cond [(hash-has-key? used-ids g1)
           (hash-update! used-ids g1 add1)
           (format "~a-~a" g1 (hash-ref used-ids g1))]
          [else (hash-set! used-ids g1 0) g1]))

  (define (convert-ul e indent)
    (define i (el-opt e 'ial))
    (cond
      [(and (not toc-code) i (ial-has-ref? i "toc"))
       (set! toc-code (list (el-type e) (el-attr e) "\u0001kramdown-toc\u0001"))
       (caddr toc-code)]
      [(and (not footnote-location) i (ial-has-ref? i "footnotes"))
       (set! footnote-location "\u0001kramdown-footnotes\u0001")
       footnote-location]
      [else (format-as-indented-block-html (symbol->string (el-type e)) (el-attr e) (inner e indent) indent)]))

  (define (convert-li e indent)
    (define res (inner e indent))
    (define open (format "~a<~a~a>" (spaces indent) (el-type e) (html-attributes (el-attr e))))
    (define cs (el-children e))
    (string-append
     open
     (if (or (null? cs) (and (eq? (el-type (car cs)) 'p) (el-opt (car cs) 'transparent)))
         (string-append res (if (regexp-match? #px"\n$" res) (spaces indent) ""))
         (string-append "\n" res (spaces indent)))
     (format "</~a>\n" (el-type e))))

  (define (convert-dt e indent)
    (define attr (el-attr e))
    (define p (parent))
    (define pi (and p (el-opt p 'ial)))
    (define attr2
      (or (and (not (assoc "id" attr)) pi (ial-refs* pi)
               (for/or ([ref (in-list (ial-refs* pi))])
                 (define m (regexp-match #px"^auto_ids(?:-([\\w-]+))?" ref))
                 (and m (append attr (list (cons "id" (rb-lstrip (string-append (or (cadr m) "") (basic-generate-id (el-opt e 'raw_text))))))))))
          attr))
    (format-as-block-html "dt" attr2 (inner e indent) indent))

  (define (convert-html-element e indent)
    (define res (inner e indent))
    (define p (parent))
    (define parent-raw (and p (eq? (el-type p) 'html_element) (eq? (el-opt p 'content_model) 'raw)))
    (cond
      [(eq? (el-opt e 'category) 'span)
       (string-append (format "<~a~a" (el-value e) (html-attributes (el-attr e)))
                      (if (and (string=? res "") (member (el-value e) HTML_ELEMENTS_WITHOUT_BODY))
                          " />"
                          (format ">~a</~a>" res (el-value e))))]
      [else
       (string-append
        (if parent-raw "" (spaces indent))
        (format "<~a~a" (el-value e) (html-attributes (el-attr e)))
        (cond
          [(and (el-opt e 'is_closed) (eq? (el-opt e 'content_model) 'raw)) " />"]
          [(and (not (string=? res "")) (not (eq? (el-opt e 'content_model) 'block))) (format ">~a</~a>" res (el-value e))]
          [(not (string=? res "")) (format ">\n~a\n~a</~a>" (chomp res) (spaces indent) (el-value e))]
          [(member (el-value e) HTML_ELEMENTS_WITHOUT_BODY) " />"]
          [else (format "></~a>" (el-value e))])
        (if parent-raw "" "\n"))]))

  (define (convert-xml-comment e indent)
    (define p (parent))
    (if (and (eq? (el-opt e 'category) 'block)
             (not (and p (eq? (el-type p) 'html_element) (eq? (el-opt p 'content_model) 'raw))))
        (string-append (spaces indent) (el-value e) "\n")
        (el-value e)))

  (define (convert-td e indent)
    (define res (inner e indent))
    (define tr (car stack))
    (define section (cadr stack))
    (define table (caddr stack))
    (define type (if (eq? (el-type section) 'thead) "th" "td"))
    (define idx (index-of (el-children tr) e eq?))
    (define alignment (list-ref (el-opt table 'alignment) idx))
    (define attr (if (eq? alignment 'default)
                     (el-attr e)
                     (let ([style (assoc "style" (el-attr e))])
                       (define v (string-append (if style (string-append (cdr style) "; ") "") "text-align: " (symbol->string alignment)))
                       (if style
                           (for/list ([p (in-list (el-attr e))]) (if (equal? (car p) "style") (cons "style" v) p))
                           (append (el-attr e) (list (cons "style" v)))))))
    (format-as-block-html type attr (if (string=? res "") (entity-to-str (entity-by-name "nbsp")) res) indent))

  (define (convert-codespan e)
    (define attr (el-attr e))
    (define lang (extract-code-language attr))
    (define hl (highlight-span (el-value e) lang))
    (cond
      [hl (format-as-span-html "code" (add-highlighter-class attr (or lang "plaintext")) hl)]
      [else (format-as-span-html "code" attr (escape-html (el-value e)))]))
  (define (highlight-span text lang)
    (define base (car (string-split (string-append (or lang "plaintext") "?") "?")))
    (and (or (plaintext-lexer? base) (rouge-lexer? base)) (rouge-escape text)))

  (define (convert-footnote e)
    (define name (el-opt e 'name))
    (define-values (number repeat)
      (cond
        [(hash-ref footnotes-by-name name #f)
         => (lambda (f) (vector-set! f 3 (add1 (vector-ref f 3))) (values (vector-ref f 2) (format ":~a" (vector-ref f 3))))]
        [else
         (define f (vector name (el-value e) footnote-counter 0))
         (set! footnote-counter (add1 footnote-counter))
         (set! footnotes (append footnotes (list f)))
         (hash-set! footnotes-by-name name f)
         (values (vector-ref f 2) "")]))
    (format "<sup id=\"fnref:~a~a\"><a href=\"#fn:~a\" class=\"footnote\" rel=\"footnote\" role=\"doc-noteref\">~a</a></sup>"
            name repeat name number))

  (define (convert-raw e)
    (define t (el-opt e 'type))
    (if (or (not t) (null? t) (member "html" t))
        (string-append (el-value e) (if (eq? (el-opt e 'category) 'block) "\n" ""))
        ""))

  (define (convert-typographic-sym e)
    (define v (el-value e))
    (cond
      [(hash-ref TYPOGRAPHIC-OPTION v #f) => (lambda (r) (escape-html r 'text))]
      [else
       (define names (case v
                       [(laquo_space) '("laquo" "nbsp")]
                       [(raquo_space) '("nbsp" "raquo")]
                       [else (list (symbol->string v))]))
       (apply string-append (for/list ([n (in-list names)]) (entity-to-str (entity-by-name n))))]))

  (define (convert-math e indent)
    (define value (escape-html (el-value e)))
    (define block? (eq? (el-opt e 'category) 'block))
    (define result (if block? (format "\\[~a\\]\n" value) (format "\\(~a\\)" value)))
    (cond [(null? (el-attr e)) result]
          [block? (format-as-block-html "div" (el-attr e) result indent)]
          [else (format-as-span-html "span" (el-attr e) (format "$~a$" (el-value e)))]))

  (define (convert-abbreviation e)
    (define defs (el-opt root 'abbrev_defs))
    (define attrs (el-opt root 'abbrev_attr))
    (define (lookup h k)
      (hash-ref h k (lambda ()
                      (define k2 (regexp-replace* #px"(?:[\t\r\n\f\v]|\\p{Z})+" k " "))
                      (if (equal? k k2) #f (hash-ref h k2 #f)))))
    (define title (lookup defs (el-value e)))
    (define attr (or (lookup attrs (el-value e)) '()))
    (define attr2 (if (and title (not (string=? title ""))) (set-attr attr "title" title) attr))
    (format-as-span-html "abbr" attr2 (el-value e)))

  (define (convert-root e indent)
    (define result0 (inner e indent))
    (define result1
      (if footnote-location
          (string-replace result0 footnote-location (footnote-content) #:all? #f)
          (string-append result0 (footnote-content))))
    (cond
      [toc-code
       (define tree (generate-toc-tree toc (car toc-code) (cadr toc-code)))
       (define text (if (null? (el-children tree)) "" (convert tree 0)))
       (string-replace result1 (caddr toc-code) text #:all? #f)]
      [else result1]))

  (define (generate-toc-tree toc type attr)
    (define sections (new-el type #f attr))
    (unless (attr-ref sections "id") (attr-set! sections "id" "markdown-toc"))
    (define stack '())
    (for ([entry (in-list toc)])
      (define level (car entry)) (define id (cadr entry)) (define children (caddr entry))
      (define li (new-el 'li #f '() (make-hasheq (list (cons 'level level)))))
      (define p (new-el 'p #f '() (make-hasheq (list (cons 'transparent #t)))))
      (el-push! li p)
      (define a (new-el 'a #f (list (cons "href" (string-append "#" id))
                                    (cons "id" (string-append (attr-ref sections "id") "-" id)))))
      (set-el-children! a (fix-for-toc-entry children))
      (el-push! p a)
      (el-push! li (new-el type))
      (let loop ()
        (cond
          [(null? stack) (el-push! sections li) (set! stack (list li))]
          [(< (el-opt (car stack) 'level) level)
           (el-push! (el-last-child (car stack)) li)
           (set! stack (cons li stack))]
          [else
           (define item (car stack))
           (set! stack (cdr stack))
           (when (null? (el-children (el-last-child item))) (set-el-children! item (drop-right (el-children item) 1)))
           (loop)])))
    (for ([item (in-list stack)])
      (when (null? (el-children (el-last-child item))) (set-el-children! item (drop-right (el-children item) 1))))
    sections)

  (define (fix-for-toc-entry els)
    (let walk ([els els])
      (append*
       (for/list ([c (in-list els)] #:unless (eq? (el-type c) 'footnote))
         (define kids (walk (el-children c)))
         (if (eq? (el-type c) 'a)
             kids
             (list (el (el-type c) (el-value c) (el-attr c) (el-options c) kids)))))))

  (define (footnote-content)
    (define ol (new-el 'ol))
    (unless (= footnote-start 1) (attr-set! ol "start" (number->string footnote-start)))
    (define backlink-text (escape-html FOOTNOTE-BACKLINK 'text))
    (for ([i (in-naturals)] #:break (>= i (length footnotes))) ; the list grows as footnotes convert
      (define f (list-ref footnotes i))
      (define name (vector-ref f 0)) (define data (vector-ref f 1)) (define repeat (vector-ref f 3))
      (define li (new-el 'li #f (list (cons "id" (string-append "fn:" name)))))
      (set-el-children! li (deep-copy (el-children data)))
      (define-values (para insert-space)
        (cond
          [(and (pair? (el-children li)) (eq? (el-type (last (el-children li))) 'p))
           (let loop ([parent li])
             (if (and (pair? (el-children parent)) (not (memq (el-type (last (el-children parent))) '(p header))))
                 (loop (last (el-children parent)))
                 (values (last (el-children parent)) #t)))]
          [else (define p (new-el 'p)) (el-push! li p) (values p #f)]))
      (define nbsp (entity-to-str (entity-by-name "nbsp")))
      (el-push! para (new-el 'raw (format "~a<a href=\"#fnref:~a\" class=\"reversefootnote\" role=\"doc-backlink\">~a</a>"
                                         (if insert-space nbsp "") name backlink-text)))
      (for ([index (in-range 1 (add1 repeat))])
        (el-push! para (new-el 'raw (format "~a<a href=\"#fnref:~a:~a\" class=\"reversefootnote\" role=\"doc-backlink\">~a<sup>~a</sup></a>"
                                           nbsp name index backlink-text (add1 index)))))
      (el-push! ol (new-el 'raw (convert li 4))))
    (if (null? (el-children ol))
        ""
        (format-as-indented-block-html "div" (list (cons "class" "footnotes") (cons "role" "doc-endnotes")) (convert ol 2) 0)))

  (convert root))

;; ---- helpers
(define (ial-has-ref? i name) (and (member name (ial-refs* i)) #t))
(define (ial-refs* i) (or (and (ial? i) (ial-refs i)) '()))

(define (extract-code-language attr)
  (define c (let ([p (assoc "class" attr)]) (and p (cdr p))))
  (and c (let ([m (regexp-match #px"\\blanguage-(\\S+)" c)]) (and m (cadr m)))))
(define (extract-code-language! attr)
  (define lang (extract-code-language attr))
  (cond
    [lang
     (define c (rb-strip (regexp-replace #px"\\blanguage-\\S+" (cdr (assoc "class" attr)) "")))
     (values lang (if (string=? c "") (filter (lambda (p) (not (equal? (car p) "class"))) attr)
                      (set-attr attr "class" c)))]
    [else (values #f attr)]))
(define (add-highlighter-class attr lang)
  (define c0 (rb-lstrip (string-append (let ([p (assoc "class" attr)]) (if p (cdr p) "")) HIGHLIGHTER-CLASS)))
  (define c1 (if lang
                 (let ([m (regexp-match-positions #px"\\blanguage-\\S+" c0)])
                   (if m
                       (string-append (substring c0 0 (caar m)) "language-" lang (substring c0 (cdar m)))
                       (string-append "language-" lang " " c0)))
                 c0))
  (set-attr attr "class" c1))
(define (set-attr attr k v)
  (if (assoc k attr)
      (for/list ([p (in-list attr)]) (if (equal? (car p) k) (cons k v) p))
      (append attr (list (cons k v)))))
(define (basic-generate-id str)
  (let* ([s (regexp-replace #px"^[^a-zA-Z]+" str "")]
         [s (list->string (for/list ([c (in-string s)] #:when (or (char<=? #\a c #\z) (char<=? #\A c #\Z) (char<=? #\0 c #\9) (memv c '(#\space #\-)))) c))]
         [s (string-replace s " " "-")])
    (string-downcase s)))
(define (rouge-escape s) (regexp-replace* #px"[&<>]" s (lambda (m) (case m [("&") "&amp;"] [("<") "&lt;"] [else "&gt;"]))))
(define (chomp s) (regexp-replace #px"(?:\r\n|\n|\r)$" s ""))
(define (deep-copy els)
  (for/list ([e (in-list els)])
    (el (el-type e) (el-value e) (el-attr e) (hash-copy (el-options e)) (deep-copy (el-children e)))))

(module+ test
  (require rackunit)
  (check-equal? (escape-html "a < b &amp; c & d" 'text) "a &lt; b &amp; c &amp; d")
  (check-equal? (escape-html "\"x\"" 'attribute) "&quot;x&quot;")
  (check-equal? (entity-to-str (entity-by-name "mdash")) "\u2014")
  (check-equal? (entity-to-str (entity-by-name "lt") "&lt;") "&lt;")
  (check-equal? (basic-generate-id "1. Hello World!") "hello-world")
  (check-true (rouge-lexer? "json"))
  (check-false (rouge-lexer? "no-such-language")))
