#lang racket/base
;;; commonmark.rkt — the IG Publisher's own Markdown: what org.hl7.fhir.utilities.MarkDownProcessor
;;; (HL7's org.hl7.fhir.core, tag 7.0.10, the version the IG Publisher 3.0.11 jar carries; Apache
;;; 2.0) answers, on a port of the CommonMark parser and renderer it calls, commonmark-java 0.21.0
;;; with its GFM tables extension (site/commonmark/: node, text, inlines, blocks, html; BSD
;;; 2-Clause, Copyright (c) 2015, Atlassian Pty Ltd).
;;;
;;; The publisher writes Markdown into its pages two ways. Jekyll's kramdown renders the page
;;; content (fhir/site/markdown); this class renders what the publisher writes into _data itself:
;;;   commonmark->safe-html  MarkDownProcessor.markdownToSafeHtml: a resource's description in
;;;                          _data/resources.json (descriptionHtml) and fhir.json's
;;;                          artifactDescriptionsHtml, after the publisher's own preProcessMarkdown
;;;                          (BaseRenderer: `||` as a paragraph break, [[[links]]]), which is not here
;;;   commonmark->html       MarkDownProcessor(COMMON_MARK).process(text, ""): any html escaped first
;;;                          (preProcess), links and images that would run script dropped
;;; Both render CommonMark with tables, any html in the text written as text, and <table> as
;;; <table class="grid">.
;;;
;;; Data: Markdown is a string; HTML is a string.

(require racket/contract racket/string racket/list
         "commonmark/node.rkt" "commonmark/blocks.rkt" "commonmark/html.rkt" "commonmark/text.rkt")

(provide (contract-out
          [commonmark->html (-> (or/c string? #f) (or/c string? #f))]
          [commonmark->safe-html (-> (or/c string? #f) string?)]
          [commonmark-pre-process (-> string? string?)]
          [commonmark-safe-document (-> string? node?)]))

;; commonmark->html : string|#f -> string|#f   MarkDownProcessor.process
(define (commonmark->html source)
  (cond [(not source) #f]
        [(string=? source "") ""]
        [else (render (commonmark-pre-process source) script-link-url script-image-url)]))

;; commonmark->safe-html : string|#f -> string   MarkDownProcessor.markdownToSafeHtml
(define (commonmark->safe-html source)
  (if source
      (java-trim (render source safe-url safe-url))
      ""))

;; commonmark-safe-document : string -> Node   the document HierarchicalTableGenerator's Cell
;; renders (addMarkdown…: HtmlRenderer with sanitizeUrls): links and images through safe-url
(define (commonmark-safe-document source)
  (sanitized (parse-document source) safe-url safe-url))

;; sanitized : Node (string -> string) (string -> string) -> Node   its links' and images' urls
(define (sanitized doc link-url image-url)
  (let walk ([n doc])
    (case (node-kind n)
      [(link) (prop! n 'destination (link-url (prop n 'destination)))]
      [(image) (prop! n 'destination (image-url (prop n 'destination)))]
      [else (void)])
    (for ([c (in-list (children n))]) (walk c)))
  doc)

;; render : string (string -> string) (string -> string) -> string   renderCommonMark
(define (render source link-url image-url)
  (define doc (sanitized (parse-document source) link-url image-url))
  (string-replace (render-html doc #t) "<table>" "<table class=\"grid\">"))

;; ---------------------------------------------------------------------------------------------
;; url sanitizers

(define (ascii-letter? c) (or (char<=? #\a c #\z) (char<=? #\A c #\Z)))
(define (ascii-lower c) (if (char<=? #\A c #\Z) (char-downcase c) c))

;; scheme : string -> string|#f   a url's scheme as a browser reads it (case, and characters up to
;; a space, ignored); #f when a / ? or # comes first (relative)
(define (scheme url)
  (let loop ([i 0] [acc '()])
    (cond
      [(>= i (string-length url)) #f]
      [else
       (define c (string-ref url i))
       (cond [(char=? c #\:) (list->string (reverse acc))]
             [(char>? c #\space)
              (if (or (ascii-letter? c) (char<=? #\0 c #\9) (memv c '(#\+ #\- #\.)))
                  (loop (add1 i) (cons (ascii-lower c) acc))
                  #f)]
             [else (loop (add1 i) acc)])])))

;; raster-image-data? : string -> boolean   a data: url of an image that is no svg
(define (raster-image-data? url)
  (define type
    (let loop ([i 0] [after? #f] [acc '()])
      (cond [(>= i (string-length url)) (list->string (reverse acc))]
            [else
             (define c (string-ref url i))
             (cond [(not after?) (loop (add1 i) (char=? c #\:) acc)]
                   [(memv c '(#\; #\,)) (list->string (reverse acc))]
                   [(char>? c #\space) (loop (add1 i) #t (cons (ascii-lower c) acc))]
                   [else (loop (add1 i) #t acc)])])))
  (and (string-prefix? type "image/") (not (string-prefix? type "image/svg"))))

(define (script-link-url url)
  (define s (scheme url))
  (cond [(equal? s "data") (if (raster-image-data? url) url "")]
        [(member s '("javascript" "vbscript")) ""]
        [else url]))

(define (script-image-url url)
  (if (member (scheme url) '("javascript" "vbscript")) "" url))

;; safe-url : string -> string   DefaultUrlSanitizer(http, https, mailto, ftp)
(define (safe-url url0)
  (define url (strip-html-spaces url0))
  (let loop ([i 0])
    (cond [(>= i (string-length url)) url]
          [else
           (case (string-ref url i)
             [(#\/ #\# #\?) url]
             [(#\:) (if (member (string-downcase (substring url 0 i)) '("http" "https" "mailto" "ftp")) url "")]
             [else (loop (add1 i))])])))

(define (html-space? c) (and (memv c '(#\space #\tab #\newline #\page #\return)) #t))
(define (strip-html-spaces s)
  (define n (let loop ([n (string-length s)]) (if (and (> n 0) (html-space? (string-ref s (sub1 n)))) (loop (sub1 n)) n)))
  (define i (let loop ([i 0]) (if (and (< i n) (html-space? (string-ref s i))) (loop (add1 i)) i)))
  (substring s i n))

;; ---------------------------------------------------------------------------------------------
;; preProcess: every < that starts a tag (as a browser reads one) escaped, except in code

;; commonmark-pre-process : string -> string   MarkDownProcessor.preProcess
(define (commonmark-pre-process source)
  (define n (string-length source))
  (define last-end
    (let loop ([i (sub1 n)])
      (cond [(< i 0) -1]
            [(let ([c (string-ref source i)]) (or (html-whitespace? c) (char=? c #\/) (char=? c #\>))) i]
            [else (loop (sub1 i))])))
  (define o (open-output-string))
  (define added
    (let loop ([i 0] [backslashes 0] [added '()] [len 0])
      (cond
        [(>= i n) (reverse added)]
        [else
         (define c (string-ref source i))
         (define escape? (and (char=? c #\<) (even? backslashes) (starts-html? source i last-end) (not (autolink? source i))))
         (when escape? (write-char #\\ o))
         (write-char c o)
         (loop (add1 i) (if (char=? c #\\) (add1 backslashes) 0)
               (if escape? (cons len added) added)
               (+ len (if escape? 2 1)))])))
  (cond
    [(null? added) source]
    [else
     (define escaped (get-output-string o))
     (define in-code (code-characters escaped))
     (define r (open-output-string))
     (define last
       (for/fold ([last 0]) ([i (in-list added)])
         (write-string (substring escaped last i) r)
         (unless (vector-ref in-code i) (write-char #\\ r))
         (add1 i)))
     (write-string (substring escaped last) r)
     (define result (get-output-string r))
     (if (has-html? result) escaped result)]))

(define (html-whitespace? c) (and (memv c '(#\space #\tab #\newline #\page #\return)) #t))

;; starts-html? : string natural integer -> boolean
(define (starts-html? s i last-end)
  (define n (string-length s))
  (define j (add1 i))
  (cond [(and (< j n) (memv (string-ref s j) '(#\! #\?))) #t]
        [else
         (define k (if (and (< j n) (char=? (string-ref s j) #\/)) (add1 j) j))
         (and (< k n) (ascii-letter? (string-ref s k)) (> last-end k))]))

;; autolink? : string natural -> boolean   a CommonMark autolink at i: <scheme:...> or <local@domain>
(define (autolink? s i)
  (define n (string-length s))
  (define end
    (let loop ([k (add1 i)])
      (cond [(>= k n) #f]
            [(char=? (string-ref s k) #\>) k]
            [(let ([c (string-ref s k)]) (or (char<=? c #\space) (char=? c #\<) (char=? c #\rubout))) 'no]
            [else (loop (add1 k))])))
  (cond
    [(or (not end) (eq? end 'no)) #f]
    [else
     (define content (substring s (add1 i) end))
     (cond
       [(and (string-contains? content "/") (not (common-scheme? content))) #f]
       [else
        (define colon (let loop ([k 0]) (cond [(>= k (string-length content)) #f] [(char=? (string-ref content k) #\:) k] [else (loop (add1 k))])))
        (cond
          [(and colon (<= 2 colon 32) (ascii-letter? (string-ref content 0))
                (for/and ([k (in-range 1 colon)])
                  (define c (string-ref content k))
                  (or (ascii-letter? c) (char<=? #\0 c #\9) (memv c '(#\+ #\. #\-)))))
           #t]
          [else
           (define at (let loop ([k 0]) (cond [(>= k (string-length content)) #f] [(char=? (string-ref content k) #\@) k] [else (loop (add1 k))])))
           (and at (> at 0) (< at (sub1 (string-length content)))
                (for/and ([k (in-range (string-length content))] #:unless (= k at))
                  (define c (string-ref content k))
                  (if (< k at)
                      (or (ascii-letter? c) (char<=? #\0 c #\9) (and (for/or ([x (in-string ".!#$%&'*+/=?^_`{|}~-")]) (char=? x c)) #t))
                      (or (ascii-letter? c) (char<=? #\0 c #\9) (char=? c #\-) (char=? c #\.)))))])])]))

(define (common-scheme? url)
  (define u (string-downcase url))
  (for/or ([p (in-list '("http:" "https:" "ftp:" "ftps:" "mailto:"))]) (string-prefix? u p)))

;; code-characters : string -> (vectorof boolean)   which characters are in code (spans, fenced and
;; indented blocks), as the parser places them
(define (code-characters markdown)
  (define n (string-length markdown))
  (define result (make-vector n #f))
  (define line-starts
    (list->vector
     (cons 0 (for/list ([i (in-range n)]
                        #:when (let ([c (string-ref markdown i)])
                                 (or (char=? c #\newline)
                                     (and (char=? c #\return) (or (= (add1 i) n) (not (char=? (string-ref markdown (add1 i)) #\newline)))))))
               (add1 i)))))
  (let walk ([nd (parse-document markdown #t)])
    (when (memq (node-kind nd) '(code fenced-code-block indented-code-block))
      (for ([s (in-list (node-spans nd))])
        (when (< (span-line s) (vector-length line-starts))
          (define start (+ (vector-ref line-starts (span-line s)) (span-column s)))
          (for ([k (in-range start (min n (+ start (span-length s))))]) (vector-set! result k #t)))))
    (for ([c (in-list (children nd))]) (walk c)))
  result)

;; has-html? : string -> boolean   an html block or inline html, as CommonMark reads it
(define (has-html? markdown)
  (let walk ([nd (parse-document markdown)])
    (or (and (memq (node-kind nd) '(html-block html-inline)) #t)
        (for/or ([c (in-list (children nd))]) (walk c)))))

(module+ test
  (require rackunit)
  (check-equal? (commonmark->safe-html "a \"b\"\n\nc  \nd") "<p>a &quot;b&quot;</p>\n<p>c<br />\nd</p>")
  (check-equal? (commonmark->html "x <b>y</b> `<i>`") "<p>x &lt;b&gt;y&lt;/b&gt; <code>&lt;i&gt;</code></p>\n")
  (check-equal? (commonmark->safe-html "[a](javascript:alert(1)) [b](http://x)") "<p><a href=\"\">a</a> <a href=\"http://x\">b</a></p>")
  (check-equal? (commonmark->html "| a | b |\n|---|:-:|\n| 1 | 2 |")
                "<table class=\"grid\">\n<thead>\n<tr>\n<th>a</th>\n<th align=\"center\">b</th>\n</tr>\n</thead>\n<tbody>\n<tr>\n<td>1</td>\n<td align=\"center\">2</td>\n</tr>\n</tbody>\n</table>\n")
  (check-equal? (commonmark->html "") "")
  (check-false (commonmark->html #f))
  (check-equal? (commonmark->safe-html #f) ""))
