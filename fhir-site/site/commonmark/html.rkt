#lang racket/base
;;; html.rkt — commonmark-java's HTML renderer (renderer/html/HtmlRenderer, CoreHtmlNodeRenderer,
;;; HtmlWriter) with the GFM tables extension's (internal/TableHtmlNodeRenderer), in Racket: no
;;; attribute providers, no percent-encoding of urls, a soft break written as "\n".
;;;
;;; Part of a port of commonmark-java 0.21.0 (github.com/commonmark/commonmark-java, tag
;;; commonmark-parent-0.21.0). Copyright (c) 2015, Atlassian Pty Ltd. All rights reserved.
;;; BSD 2-Clause licence: LICENSE-commonmark-java.txt beside this file.

(require racket/string "node.rkt" "text.rkt")

(provide render-html)

;; A Writer is (writer out last): HtmlWriter, which remembers the last character written so that
;; line() adds a newline only where one is not already.
(struct writer (out [last #:mutable]))

(define (raw! w s)
  (write-string s (writer-out w))
  (unless (string=? s "") (set-writer-last! w (string-ref s (sub1 (string-length s))))))
(define (text! w s) (raw! w (escape-html s)))
(define (line! w) (when (and (writer-last w) (not (char=? (writer-last w) #\newline))) (raw! w "\n")))

;; tag! : Writer string (listof (cons string string)) boolean -> void
(define (tag! w name [attrs '()] [void? #f])
  (raw! w "<")
  (raw! w name)
  (for ([a (in-list attrs)])
    (raw! w " ") (raw! w (escape-html (car a))) (raw! w "=\"") (raw! w (escape-html (cdr a))) (raw! w "\""))
  (when void? (raw! w " /"))
  (raw! w ">"))

;; render-html : Node boolean -> string   escape-html? writes html blocks and inline html as text
(define (render-html doc escape-html?)
  (define o (open-output-string))
  (define w (writer o #f))
  (render! w doc escape-html?)
  (get-output-string o))

(define (render-children! w n esc?)
  (let loop ([c (node-first n)])
    (when c (let ([next (node-next c)]) (render! w c esc?) (loop next)))))

(define (in-tight-list? p)
  (define parent (node-parent p))
  (define gramps (and parent (node-parent parent)))
  (and gramps (memq (node-kind gramps) '(bullet-list ordered-list)) (prop gramps 'tight)))

(define (render-list! w n name attrs esc?)
  (line! w) (tag! w name attrs) (line! w)
  (render-children! w n esc?)
  (line! w) (tag! w (string-append "/" name)) (line! w))

(define (render-code-block! w literal attrs)
  (line! w) (tag! w "pre") (tag! w "code" attrs) (text! w literal) (tag! w "/code") (tag! w "/pre") (line! w))

(define (alt-text n)
  (define o (open-output-string))
  (let walk ([n n])
    (case (node-kind n)
      [(text) (write-string (node-literal n) o)]
      [(soft-line-break hard-line-break) (write-string "\n" o)]
      [else (for ([c (in-list (children n))]) (walk c))]))
  (get-output-string o))

;; render! : Writer Node boolean -> void   one node, by kind (a kind with no renderer writes nothing)
(define (render! w n esc?)
  (case (node-kind n)
    [(document) (render-children! w n esc?)]
    [(heading)
     (define h (format "h~a" (prop n 'level)))
     (line! w) (tag! w h) (render-children! w n esc?) (tag! w (string-append "/" h)) (line! w)]
    [(paragraph)
     (define tight? (in-tight-list? n))
     (unless tight? (line! w) (tag! w "p"))
     (render-children! w n esc?)
     (unless tight? (tag! w "/p") (line! w))]
    [(block-quote)
     (line! w) (tag! w "blockquote") (line! w) (render-children! w n esc?) (line! w) (tag! w "/blockquote") (line! w)]
    [(bullet-list) (render-list! w n "ul" '() esc?)]
    [(ordered-list)
     (define start (prop n 'start))
     (render-list! w n "ol" (if (= start 1) '() (list (cons "start" (number->string start)))) esc?)]
    [(list-item) (tag! w "li") (render-children! w n esc?) (tag! w "/li") (line! w)]
    [(fenced-code-block)
     (define info (prop n 'info))
     (define attrs
       (if (and info (not (string=? info "")))
           (let ([space (let loop ([i 0]) (cond [(>= i (string-length info)) #f] [(char=? (string-ref info i) #\space) i] [else (loop (add1 i))]))])
             (list (cons "class" (string-append "language-" (if space (substring info 0 space) info)))))
           '()))
     (render-code-block! w (node-literal n) attrs)]
    [(indented-code-block) (render-code-block! w (node-literal n) '())]
    [(html-block)
     (line! w)
     (if esc? (begin (tag! w "p") (text! w (node-literal n)) (tag! w "/p")) (raw! w (node-literal n)))
     (line! w)]
    [(thematic-break) (line! w) (tag! w "hr" '() #t) (line! w)]
    [(link)
     (define attrs (append (list (cons "href" (prop n 'destination)))
                           (if (prop n 'title) (list (cons "title" (prop n 'title))) '())))
     (tag! w "a" attrs) (render-children! w n esc?) (tag! w "/a")]
    [(image)
     (tag! w "img" (append (list (cons "src" (prop n 'destination)) (cons "alt" (alt-text n)))
                           (if (prop n 'title) (list (cons "title" (prop n 'title))) '()))
           #t)]
    [(emphasis) (tag! w "em") (render-children! w n esc?) (tag! w "/em")]
    [(strong-emphasis) (tag! w "strong") (render-children! w n esc?) (tag! w "/strong")]
    [(text) (text! w (node-literal n))]
    [(code) (tag! w "code") (text! w (node-literal n)) (tag! w "/code")]
    [(html-inline) (if esc? (text! w (node-literal n)) (raw! w (node-literal n)))]
    [(soft-line-break) (raw! w "\n")]
    [(hard-line-break) (tag! w "br" '() #t) (line! w)]
    [(table-block) (line! w) (tag! w "table") (render-children! w n esc?) (tag! w "/table") (line! w)]
    [(table-head) (line! w) (tag! w "thead") (render-children! w n esc?) (tag! w "/thead") (line! w)]
    [(table-body) (line! w) (tag! w "tbody") (render-children! w n esc?) (tag! w "/tbody") (line! w)]
    [(table-row) (line! w) (tag! w "tr") (render-children! w n esc?) (tag! w "/tr") (line! w)]
    [(table-cell)
     (define name (if (prop n 'header) "th" "td"))
     (define align (prop n 'alignment))
     (line! w)
     (tag! w name (if align (list (cons "align" (symbol->string align))) '()))
     (render-children! w n esc?)
     (tag! w (string-append "/" name))
     (line! w)]
    [else (void)]))

(module+ test
  (require rackunit (only-in "blocks.rkt" parse-document))
  (check-equal? (render-html (parse-document "a\nb  \nc\n\n<div>x</div>\n") #f) "<p>a\nb<br />\nc</p>\n<div>x</div>\n")
  (check-equal? (render-html (parse-document "<div>x</div>") #t) "<p>&lt;div&gt;x&lt;/div&gt;</p>\n")
  (check-equal? (render-html (parse-document "1. a\n2. b\n\n3) c") #f)
                "<ol>\n<li>a</li>\n<li>b</li>\n</ol>\n<ol start=\"3\">\n<li>c</li>\n</ol>\n"))
