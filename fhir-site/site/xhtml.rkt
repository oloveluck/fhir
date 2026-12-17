#lang racket/base
;;; xhtml.rkt — HTML as the IG Publisher's renderers build it: a tree of nodes, written as HL7's
;;; XhtmlComposer writes it (org.hl7.fhir.utilities 7.0.10, xhtml/XhtmlComposer), in its XML or
;;; HTML form, pretty or not.
;;;
;;; What the composer does, and so what this does:
;;;   - text: `&`, `<`, `>` escaped; in XML `"` too; in HTML a no-break space as `&nbsp;` and
;;;     § © ™ μ ® by name; a character outside the basic plane as `&#xHEX;`;
;;;   - an attribute's value: `<`, `>`, `"`, `&` escaped; an attribute whose value is #f is not
;;;     written; attributes in the order they were set;
;;;   - an element with no children: `<x/>` in XML; in HTML only the void elements (br, img …) close
;;;     themselves, the others are `<x></x>`;
;;;   - in HTML that is not pretty, a line break (CR LF) before a block element (li ul ol tr td th
;;;     div table) that does not follow text ending in one (breakBlocksWithLines);
;;;   - pretty: each element on its own line, indented by two spaces a level, unless all its
;;;     children are text.
;;;
;;; Data:
;;;   A Node is (el name attrs children) | (txt string) | (comment string).
;;;   attrs: (listof (cons string (or/c string #f))), in order; children: (listof Node).

(require racket/contract racket/list racket/string)

(provide (struct-out el) (struct-out txt) (struct-out comment)
         (contract-out
          [compose-xhtml (->* ((or/c el? txt? comment? (listof (or/c el? txt? comment?)))) (#:xml? any/c #:pretty? any/c) string?)]
          [attr (-> el? string? (or/c string? #f) el?)]
          [add (-> el? (or/c el? txt? comment?) el?)]))

(struct el (name attrs children) #:transparent)
(struct txt (content) #:transparent)
(struct comment (content) #:transparent)

;; attr : el string string|#f -> el   the attribute set (in place if it is there, else last)
(define (attr e n v)
  (define as (el-attrs e))
  (el (el-name e)
      (if (assoc n as) (map (lambda (p) (if (equal? (car p) n) (cons n v) p)) as) (append as (list (cons n v))))
      (el-children e)))
;; add : el Node -> el   a child added last
(define (add e c) (el (el-name e) (el-attrs e) (append (el-children e) (list c))))

(define block-names '("li" "ul" "ol" "tr" "td" "th" "div" "table"))
(define void-names '("area" "base" "br" "col" "command" "embed" "hr" "img" "input" "keygen" "link"
                     "menuitem" "meta" "param" "source" "track" "wbr"))

;; broken : (listof Node) -> (listof Node)   breakBlocksWithLines over a list and below it
(define (broken nodes)
  (define v (list->vector (map broken-node nodes)))
  (let loop ([i (sub1 (vector-length v))] [acc '()])
    (cond
      [(< i 0) acc]
      [(zero? i) (cons (vector-ref v 0) acc)]
      [else
       (define node (vector-ref v i))
       (define prev (vector-ref v (sub1 i)))
       (if (and (el? node) (member (el-name node) block-names)
                (not (and (txt? prev) (regexp-match? #rx"[\r\n]$" (txt-content prev)))))
           (loop (sub1 i) (list* (txt "\r\n") node acc))
           (loop (sub1 i) (cons node acc)))])))
(define (broken-node n) (if (el? n) (el (el-name n) (el-attrs n) (broken (el-children n))) n))

;; compose-xhtml : Node|(listof Node) #:xml? #:pretty? -> string
(define (compose-xhtml node #:xml? [xml? #f] #:pretty? [pretty? #f])
  (define nodes (if (list? node) node (list node)))
  (define nodes* (if (and (not xml?) (not pretty?)) (broken nodes) nodes))
  (define out (open-output-string))
  (for ([n (in-list nodes*)]) (write-node n "" xml? pretty? out))
  (get-output-string out))

(define (write-node n indent xml? pretty? out)
  (cond
    [(txt? n) (write-text (txt-content n) xml? out)]
    [(comment? n)
     (write-string (string-append (if pretty? indent "") "<!-- " (string-trim (comment-content n)) " -->" (if pretty? "\r\n" "")) out)]
    [else (write-element n indent xml? pretty? out)]))

(define (write-text s xml? out)
  (for ([c (in-string s)])
    (define ci (char->integer c))
    (cond
      [(> ci 65535) (write-string (string-append "&#x" (string-upcase (number->string ci 16)) ";") out)]
      [(char=? c #\&) (write-string "&amp;" out)]
      [(char=? c #\<) (write-string "&lt;" out)]
      [(char=? c #\>) (write-string "&gt;" out)]
      [xml? (if (char=? c #\") (write-string "&quot;" out) (write-char c out))]
      [else
       (write-string
        (case ci
          [(#xA0) "&nbsp;"] [(#xA7) "&sect;"] [(169) "&copy;"] [(8482) "&trade;"] [(956) "&mu;"] [(174) "&reg;"]
          [else (string c)])
        out)])))

(define (escape-attribute s)
  (for/fold ([o ""]) ([c (in-string s)])
    (string-append o (case c [(#\<) "&lt;"] [(#\>) "&gt;"] [(#\") "&quot;"] [(#\&) "&amp;"] [else (string c)]))))

(define (attributes e)
  (apply string-append
         (for/list ([a (in-list (el-attrs e))] #:when (cdr a))
           (string-append " " (car a) "=\"" (escape-attribute (cdr a)) "\""))))

(define (write-element e indent xml? pretty? out)
  (define ind (if pretty? indent ""))
  (define nl (if pretty? "\r\n" ""))
  (define children (el-children e))
  (define name (el-name e))
  (cond
    [(and (null? children) (or xml? (member name void-names)))
     (write-string (string-append ind "<" name (attributes e) "/>" nl) out)]
    [else
     (define all-text? (andmap txt? children))
     (write-string (string-append ind "<" name (attributes e) ">" (if (or all-text? (not pretty?)) "" "\r\n")) out)
     (if (and all-text? (member name '("script" "style")))
         (write-string (apply string-append (map txt-content children)) out)
         (for ([c (in-list children)]) (write-node c (string-append ind "  ") xml? pretty? out)))
     (write-string
      (cond
        [all-text? (string-append "</" name ">" nl)]
        [(txt? (last children)) (string-append (if pretty? (string-append "\r\n" ind) "") "</" name ">" nl)]
        [else (string-append ind "</" name ">" nl)])
      out)]))

(module+ test
  (require rackunit)
  (check-equal? (compose-xhtml (el "ul" '() '())) "<ul></ul>")
  (check-equal? (compose-xhtml (el "ul" '() '()) #:xml? #t) "<ul/>")
  (check-equal? (compose-xhtml (el "br" '() '())) "<br/>")
  (check-equal? (compose-xhtml (el "p" '(("class" . "a\"b") ("x" . #f)) (list (txt "a<b & \"c\"\u00A0")))) "<p class=\"a&quot;b\">a&lt;b &amp; \"c\"&nbsp;</p>")
  (check-equal? (compose-xhtml (el "p" '() (list (txt "\"q\""))) #:xml? #t) "<p>&quot;q&quot;</p>")
  (check-equal? (compose-xhtml (el "div" '() (list (el "p" '() (list (txt "a"))) (el "ul" '() (list (el "li" '() (list (txt "x"))) (el "li" '() (list (txt "y"))))))))
                "<div><p>a</p>\r\n<ul><li>x</li>\r\n<li>y</li></ul></div>")
  (check-equal? (compose-xhtml (el "p" '() (list (txt "\U1F600")))) "<p>&#x1F600;</p>"))
