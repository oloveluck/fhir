#lang racket/base
;;; xhtml.rkt — HTML as the IG Publisher's renderers build it: a tree of nodes, written as HL7's
;;; XhtmlComposer writes it (org.hl7.fhir.utilities 7.0.10, xhtml/XhtmlComposer), in its XML or
;;; HTML form, pretty or not.
;;;
;;; What the composer does, and so what this does:
;;;   - text: `&`, `<`, `>` escaped; in XML `"` too; in HTML a no-break space as `&nbsp;` and
;;;     § © ™ μ ® by name; a character outside the basic plane as `&#xHEX;`;
;;;   - an attribute's value: `<`, `>`, `"`, `&` escaped; an attribute whose value is #f is not
;;;     written; attributes in the order a Java HashMap iterates them (XhtmlNode keeps them in one):
;;;     by the bucket of the name's String.hashCode, spread, over a table of 16 doubled while more
;;;     than three quarters full, and in the order they were set within a bucket;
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

(require (prefix-in x: xml) racket/contract racket/list racket/string)

(provide not-pretty empty-text (struct-out el) (struct-out txt) (struct-out comment) hash-map-order
         (contract-out
          [compose-xhtml (->* ((or/c el? txt? comment? (listof (or/c el? txt? comment?)))) (#:xml? any/c #:pretty? any/c #:breaks? any/c) string?)]
          [attr (-> el? string? (or/c string? #f) el?)]
          [add (-> el? (or/c el? txt? comment?) el?)]
          [parse-xhtml-fragment (-> string? (or/c (listof (or/c el? txt? comment?)) #f))]
          [rewritten-xhtml (-> string? (or/c string? #f))]))

(struct el (name attrs children) #:transparent)
;; parse-xhtml-fragment : string -> (listof Node)|#f   XhtmlParser over "<div>…</div>": the nodes
;; inside, whitespace kept; #f when the text is not well-formed
(define (parse-xhtml-fragment s)
  (define doc
    (with-handlers ([exn:fail? (lambda (e) #f)])
      (parameterize ([x:collapse-whitespace #f] [x:read-comments #t])
        (x:read-xml (open-input-string (string-append "<div>" s "</div>"))))))
  (and doc (merge-text (map from-xml (x:element-content (x:document-element doc))))))
(define named-entities (hash 'nbsp "\u00A0" 'amp "&" 'lt "<" 'gt ">" 'quot "\"" 'apos "'"))
(define (from-xml n)
  (cond
    [(x:element? n)
     (el (symbol->string (x:element-name n))
         (for/list ([a (in-list (x:element-attributes n))]) (cons (symbol->string (x:attribute-name a)) (x:attribute-value a)))
         (merge-text (map from-xml (x:element-content n))))]
    [(x:pcdata? n) (txt (x:pcdata-string n))]
    [(x:cdata? n) (txt (x:cdata-string n))]
    [(x:entity? n)
     (define v (x:entity-text n))
     (txt (if (number? v) (string (integer->char v)) (hash-ref named-entities v (format "&~a;" v))))]
    [(x:comment? n) (comment (x:comment-text n))]
    [else (txt "")]))
;; rewritten-xhtml : string -> string|#f   a narrative's div parsed by XhtmlParser and written
;; again by XhtmlComposer (what a resource read and written again holds, as a language copy of
;; it does): an element with no content closed in its tag, attributes in the order its HashMap
;; keeps them, the namespace put after the attributes the parser read before it; #f when the text
;; is not well-formed
(define (rewritten-xhtml s)
  (define doc
    (with-handlers ([exn:fail? (lambda (e) #f)])
      (parameterize ([x:collapse-whitespace #f] [x:read-comments #t])
        (x:read-xml (open-input-string s)))))
  (and doc
       (let* ([root (from-xml (x:document-element doc))]
              [ns (assoc "xmlns" (el-attrs root))]
              [root (if ns (el (el-name root) (append (remove ns (el-attrs root)) (list ns)) (el-children root)) root)]
              [root (el (el-name root) (el-attrs root) (map (inner-namespace (and ns (cdr ns))) (el-children root)))])
         (compose-xhtml root #:xml? #t))))

;; inner-namespace : string|#f -> (Node -> Node)   a node below the root without an `xmlns` that
;; says the namespace it is already in (the publisher's parser keeps a node's namespace apart, and
;; its writer says it only where it changes)
(define ((inner-namespace ns) n)
  (cond
    [(el? n)
     (define own (assoc "xmlns" (el-attrs n)))
     (define here (if own (cdr own) ns))
     (el (el-name n)
         (if (and own (equal? (cdr own) ns)) (remove own (el-attrs n)) (el-attrs n))
         (map (inner-namespace here) (el-children n)))]
    [else n]))

;; merge-text : (listof Node) -> (listof Node)   adjacent text as one node, as the parser keeps it
(define (merge-text ns)
  (let loop ([ns ns] [acc '()])
    (cond [(null? ns) (reverse acc)]
          [(and (txt? (car ns)) (pair? acc) (txt? (car acc)))
           (loop (cdr ns) (cons (txt (string-append (txt-content (car acc)) (txt-content (car ns)))) (cdr acc)))]
          [else (loop (cdr ns) (cons (car ns) acc))])))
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

;; broken : (listof Node) -> (listof Node)   breakBlocksWithLines over a list and below it: as
;; the Java, the first node of a list is not looked into (its loop stops at index 1)
(define (broken nodes)
  (define v (list->vector (for/list ([n (in-list nodes)] [i (in-naturals)]) (if (zero? i) n (broken-node n)))))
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

;; compose-xhtml : Node|(listof Node) #:xml? #:pretty? #:breaks? -> string   (#:breaks? #f: no line break put before a block element)
(define (compose-xhtml node #:xml? [xml? #f] #:pretty? [pretty? #f] #:breaks? [breaks? #t])
  (define nodes (if (list? node) node (list node)))
  (define nodes* (if (and breaks? (not xml?) (not pretty?)) (map broken-node nodes) nodes))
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
  (if (for/and ([c (in-string s)])
        (let ([ci (char->integer c)])
          (and (< ci #xA0) (not (memv c '(#\& #\< #\>))) (not (and xml? (char=? c #\"))))))
      (write-string s out)
      (write-text/escaped s xml? out)))

(define (write-text/escaped s xml? out)
  (for ([c (in-string s)])
    (define ci (char->integer c))
    (cond
      [(> ci 65535) (write-string (string-append "&#x" (string-upcase (number->string ci 16)) ";") out)]
      [(char=? c #\&) (write-string "&amp;" out)]
      [(char=? c #\<) (write-string "&lt;" out)]
      [(char=? c #\>) (write-string "&gt;" out)]
      [xml? (if (char=? c #\") (write-string "&quot;" out) (write-char c out))]
      [else
       (case ci
         [(#xA0) (write-string "&nbsp;" out)] [(#xA7) (write-string "&sect;" out)] [(169) (write-string "&copy;" out)]
         [(8482) (write-string "&trade;" out)] [(956) (write-string "&mu;" out)] [(174) (write-string "&reg;" out)]
         [else (write-char c out)])])))

;; write-attribute-value : string port -> void   an attribute's value, escaped
(define (write-attribute-value s o)
  (define n (string-length s))
  (let loop ([i 0] [from 0])
    (cond
      [(= i n) (write-string s o from n)]
      [else
       (define r (case (string-ref s i) [(#\<) "&lt;"] [(#\>) "&gt;"] [(#\") "&quot;"] [(#\&) "&amp;"] [else #f]))
       (if r
           (begin (write-string s o from i) (write-string r o) (loop (add1 i) (add1 i)))
           (loop (add1 i) from))])))

;; write-attributes : el port -> void   an element's attributes, in the order a Java HashMap gives them
(define (write-attributes e o)
  (define as (el-attrs e))
  (unless (null? as)
    (define given (filter cdr as))
    (for ([a (in-list (if (or (null? given) (null? (cdr given))) given (hash-map-order given)))])
      (write-char #\space o) (write-string (car a) o) (write-string "=\"" o)
      (write-attribute-value (cdr a) o) (write-char #\" o))))

;; hash-map-order : (listof (cons string any)) -> (listof (cons string any))
;; the pairs as java.util.HashMap iterates its keys (none removed): bucket by bucket
(define (hash-map-order pairs)
  (define n (length pairs))
  (define capacity (let loop ([c 16]) (if (> n (* c 3/4)) (loop (* c 2)) c)))
  (define (bucket name)
    (define h (java-string-hash name))
    (bitwise-and (bitwise-xor h (arithmetic-shift h -16)) (sub1 capacity)))
  (define keyed (for/list ([p (in-list pairs)] [i (in-naturals)]) (list (bucket (car p)) i p)))
  (map caddr (sort keyed (lambda (a b) (or (< (car a) (car b)) (and (= (car a) (car b)) (< (cadr a) (cadr b))))))))

;; java-string-hash : string -> exact-nonnegative-integer   String.hashCode as an unsigned 32-bit value
(define java-hashes (make-weak-hash))   ; attribute names: a few, asked for every element
(define (java-string-hash s)
  (hash-ref! java-hashes s
             (lambda ()
               (for/fold ([h 0]) ([c (in-string s)])
                 (bitwise-and (+ (* 31 h) (char->integer c)) #xFFFFFFFF)))))

;; not-pretty : el -> el   marks an element whose children are written without layout (XhtmlNode.notPretty:
;; the publisher marks the div around a value's pre so)
(define marked (make-weak-hasheq))
(define (not-pretty e) (hash-set! marked e #t) e)
(define (not-pretty? e) (or (hash-ref marked e #f) (and (member (el-name e) not-pretty-names) #t)))

;; empty-text : -> txt   text with nothing in it that the element holding it keeps, as a Java
;; renderer's addText("") is kept: such an element is written open and closed (`<td></td>`)
(define kept (make-weak-hasheq))
(define (empty-text) (let ([t (txt "")]) (hash-set! kept t #t) t))

;; the inline elements XhtmlNode.makeTag writes without layout inside them
(define not-pretty-names
  '("b" "big" "i" "small" "tt" "abbr" "acronym" "cite" "code" "dfn" "em" "kbd" "strong" "samp" "var" "a" "bdo"
    "br" "img" "map" "object" "q" "script" "span" "sub" "sup" "input" "label" "select" "textarea" "style"))

(define (write-element e indent xml? pretty? out)
  (define ind (if pretty? indent ""))
  (define nl (if pretty? "\r\n" ""))
  (define children (el-children e))
  (define name (el-name e))
  (cond
    ;; in XML an element holding nothing but empty text closes itself, as the publisher's output has it
    [(or (and (null? children) (member name void-names))
         (and xml? (andmap (lambda (c) (and (txt? c) (equal? (txt-content c) "") (not (hash-ref kept c #f)))) children)))
     (write-string ind out) (write-char #\< out) (write-string name out) (write-attributes e out) (write-string "/>" out) (write-string nl out)]
    [else
     (define all-text? (andmap txt? children))
     (write-string ind out) (write-char #\< out) (write-string name out) (write-attributes e out) (write-char #\> out)
     (unless (or all-text? (not pretty?)) (write-string "\r\n" out))
     (if (and all-text? (member name '("script" "style")))
         (write-string (apply string-append (map txt-content children)) out)
         ;; XhtmlNode.makeTag marks an inline element "not pretty": its children are written on
         ;; one line, unindented (it is itself still placed as its parent places it)
         (let ([pretty?* (and pretty? (not (not-pretty? e)))])
           (for ([c (in-list children)]) (write-node c (if pretty?* (string-append ind "  ") "") xml? pretty?* out))))
     (write-string
      (cond
        [all-text? (string-append "</" name ">" nl)]
        [(txt? (last children)) (string-append (if pretty? (string-append "\r\n" ind) "") "</" name ">" nl)]
        [else (string-append ind "</" name ">" nl)])
      out)]))

(module+ test
  (require rackunit)
  ;; markdown's HTML read back: elements, an entity, the text between them
  (check-equal? (parse-xhtml-fragment "<p>a <code>b[x]</code> &quot;c&quot;.</p>\n")
                (list (el "p" '() (list (txt "a ") (el "code" '() (list (txt "b[x]"))) (txt " \"c\"."))) (txt "\n")))
  (check-false (parse-xhtml-fragment "<p>unclosed"))
  (check-equal? (compose-xhtml (el "ul" '() '())) "<ul></ul>")
  (check-equal? (compose-xhtml (el "ul" '() '()) #:xml? #t) "<ul/>")
  (check-equal? (compose-xhtml (el "br" '() '())) "<br/>")
  ;; attributes as a HashMap holds them (the IG Publisher's own table of IPS's Flag profile)
  (check-equal? (compose-xhtml (el "img" '(("src" . "a") ("style" . "b") ("class" . "c") ("alt" . "") ("title" . "t")) '()))
                "<img src=\"a\" alt=\"\" style=\"b\" title=\"t\" class=\"c\"/>")
  (check-equal? (map car (hash-map-order (map (lambda (n) (cons n "")) '("border" "cellspacing" "cellpadding" "fhir" "data-fhir" "id" "class" "data-fhir-ht-table" "data-fhir-ht-filters"))))
                '("border" "fhir" "cellpadding" "cellspacing" "data-fhir-ht-filters" "id" "class" "data-fhir" "data-fhir-ht-table"))
  (check-equal? (compose-xhtml (el "p" '(("class" . "a\"b") ("x" . #f)) (list (txt "a<b & \"c\"\u00A0")))) "<p class=\"a&quot;b\">a&lt;b &amp; \"c\"&nbsp;</p>")
  (check-equal? (compose-xhtml (el "p" '() (list (txt "\"q\""))) #:xml? #t) "<p>&quot;q&quot;</p>")
  (check-equal? (compose-xhtml (el "div" '() (list (el "p" '() (list (txt "a"))) (el "ul" '() (list (el "li" '() (list (txt "x"))) (el "li" '() (list (txt "y"))))))))
                "<div><p>a</p>\r\n<ul><li>x</li>\r\n<li>y</li></ul></div>")
  (check-equal? (compose-xhtml (el "p" '() (list (txt "\U1F600")))) "<p>&#x1F600;</p>")
  (check-equal? (rewritten-xhtml "<div xmlns=\"http://www.w3.org/1999/xhtml\" lang=\"en\" xml:lang=\"en\"><td></td><p>a</p></div>")
                "<div xml:lang=\"en\" xmlns=\"http://www.w3.org/1999/xhtml\" lang=\"en\"><td/><p>a</p></div>")
  (check-false (rewritten-xhtml "<div><p></div>"))
  ;; an inner element's namespace, the same as its parent's, is not said again
  (check-equal? (rewritten-xhtml "<div xmlns=\"http://www.w3.org/1999/xhtml\"><table xmlns=\"http://www.w3.org/1999/xhtml\"><tr/></table></div>")
                "<div xmlns=\"http://www.w3.org/1999/xhtml\"><table><tr/></table></div>"))
