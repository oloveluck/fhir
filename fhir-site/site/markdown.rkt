#lang racket/base
;;; markdown.rkt — Markdown as Jekyll writes it for the IG Publisher: kramdown 2.6.1 with its GFM
;;; parser (kramdown-parser-gfm 1.1.0) and the options the IG Publisher gives Jekyll, ported to
;;; Racket (site/markdown/: base.rkt, regexps.rkt, parser.rkt, converter.rkt). kramdown is
;;; Copyright (C) 2009-2013 Thomas Leitner and contributors, MIT licence.
;;;
;;; Held to Jekyll's own converter on kramdown's and kramdown-parser-gfm's test texts and on the
;;; texts IPS 2.0.1's pages pass through `markdownify` (tests/markdown-test.rkt).

(require racket/contract "markdown/parser.rkt" "markdown/converter.rkt")
(provide (contract-out [markdown->html (-> string? string?)]))

;; markdown->html : string -> string
(define (markdown->html s) (convert-html (parse-markdown s)))

(module+ test
  (require rackunit)
  (check-equal? (markdown->html "*Copyright/Legal*: ok") "<p><em>Copyright/Legal</em>: ok</p>\n")
  (check-equal? (markdown->html "### A & B\n\ntext `x`")
                "<h3 id=\"a--b\">A &amp; B</h3>\n\n<p>text <code class=\"language-plaintext highlighter-rouge\">x</code></p>\n"))
