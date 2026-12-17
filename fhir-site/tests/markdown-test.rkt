#lang racket/base
;;; markdown-test.rkt — fhir/site/markdown held to Jekyll's own Markdown converter, text by text.
;;;
;;; markdown-corpus.json holds each text with the HTML Jekyll 4.4.1 (kramdown 2.6.1,
;;; kramdown-parser-gfm 1.1.0, Rouge 4.7.0) wrote for it with the IG Publisher's settings
;;; (kramdown-config.yml); kramdown-oracle.rb wrote it (Ruby is needed only to write it again).
;;; The texts: the 114 IPS 2.0.1 passes through `markdownify`, every test text of kramdown's and of
;;; kramdown-parser-gfm's test suites (SOURCE.txt). Exact equality; floors that only rise.

(require rackunit json racket/runtime-path racket/list racket/string fhir/site/markdown
         (only-in fhir/site/markdown/converter rouge-lexer?))

(define-runtime-path corpus-file "markdown-corpus.json")
(define corpus (call-with-input-file corpus-file read-json))

;; class-of : case string -> (or symbol #f)   why a text may differ, when the cause is named
(define (class-of c ours)
  (define html (hash-ref c 'html))
  (cond
    ;; Rouge's lexers are not ported: the text is the same once Rouge's token spans are taken out
    [(and (regexp-match? #px"<span class=\"[a-z0-9]+\"" html)
          (equal? ours (regexp-replace* #px"<span class=\"[a-z0-9]+\">([^<]*)</span>" html "\\1")))
     'rouge-tokens]
    [(regexp-match? #px"\\{::options" (hash-ref c 'text)) 'options-extension]
    [else #f]))

(define results
  (for/list ([c (in-list corpus)])
    (define name (hash-ref c 'name))
    (define ours (with-handlers ([exn:fail? (lambda (e) (string-append "#<error " (exn-message e) ">"))])
                   (markdown->html (hash-ref c 'text))))
    (list name (equal? ours (hash-ref c 'html)) (class-of c ours) ours)))

(define (count-of prefix)
  (define rs (filter (lambda (r) (string-prefix? (car r) prefix)) results))
  (values (length (filter cadr rs)) (length rs)))
(define-values (ips-same ips-all) (count-of "ips/"))
(define-values (k-same k-all) (count-of "kramdown/"))
(define-values (g-same g-all) (count-of "gfm/"))
(define classed (for/fold ([h (hash)]) ([r (in-list results)] #:unless (cadr r) #:when (caddr r))
                  (hash-update h (caddr r) add1 0)))
(printf "markdown: IPS ~a/~a, kramdown ~a/~a, GFM ~a/~a; classed differences: ~a\n"
        ips-same ips-all k-same k-all g-same g-all classed)
(when (getenv "MARKDOWN_SHOW")
  (for ([r (in-list results)] #:unless (cadr r)) (printf "  differs: ~a~a\n" (car r) (if (caddr r) (format " (~a)" (caddr r)) ""))))

(test-case "every IPS text as Jekyll writes it"
  (check-equal? ips-same ips-all))
(test-case "kramdown's and GFM's own test texts: floors"
  (check-true (>= k-same 197) (format "kramdown ~a" k-same))
  (check-true (>= g-same 11) (format "GFM ~a" g-same)))
(test-case "every text that differs differs for a named cause"
  (check-equal? (for/list ([r (in-list results)] #:unless (or (cadr r) (caddr r))) (car r)) '()))
