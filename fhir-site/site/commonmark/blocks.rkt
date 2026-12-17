#lang racket/base
;;; blocks.rkt — commonmark-java's block parsing (internal/DocumentParser and the block parsers of
;;; internal/, internal/LinkReferenceDefinitionParser) with the GFM tables extension's block parser
;;; (commonmark-ext-gfm-tables, internal/TableBlockParser), in Racket. `parse-document` is
;;; Parser.builder().extensions(TablesExtension).build().parse(text).
;;;
;;; Part of a port of commonmark-java 0.21.0 (github.com/commonmark/commonmark-java, tag
;;; commonmark-parent-0.21.0). Copyright (c) 2015, Atlassian Pty Ltd. All rights reserved.
;;; BSD 2-Clause licence: LICENSE-commonmark-java.txt beside this file.
;;;
;;; Data:
;;;   A BlockParser is (bp kind block st): an open block, its node and the parser's own state (a
;;;   mutable hasheq). kind is one of document block-quote heading fenced html thematic list item
;;;   indented paragraph table. Each operation of Java's BlockParser interface is a function here
;;;   that dispatches on the kind (bp-container?, bp-try-continue, bp-add-line ...).
;;;   A Continue is #f (none) or (cont new-index new-column finalize?) (BlockContinueImpl).
;;;   A Start is #f (none) or (start parsers new-index new-column replace?) (BlockStartImpl).
;;;   An Open is (open bp source-index): a parser on the stack and where its line content began.

(require racket/list racket/string "node.rkt" "text.rkt" "inlines.rkt")

(provide parse-document)

(struct bp (kind block st))
(struct cont (new-index new-column finalize?))
(struct start (parsers [new-index #:mutable] [new-column #:mutable] [replace? #:mutable]))
(struct open (bp [source-index #:mutable]))

(define (at-index i) (cont i -1 #f))
(define (at-column c) (cont -1 c #f))
(define finished (cont -1 -1 #t))

(define (st bp k [d #f]) (hash-ref (bp-st bp) k d))
(define (st! bp k v) (hash-set! (bp-st bp) k v))
(define (make-bp kind block . kvs)
  (define h (make-hasheq))
  (let loop ([kvs kvs]) (unless (null? kvs) (hash-set! h (car kvs) (cadr kvs)) (loop (cddr kvs))))
  (bp kind block h))

;; ---------------------------------------------------------------------------------------------
;; The parser's state (DocumentParser's fields); `ps` below is ParserState

(struct dp (spans? [line #:mutable] [line-index #:mutable] [index #:mutable] [column #:mutable]
                   [in-tab? #:mutable] [next-non-space #:mutable] [next-non-space-column #:mutable]
                   [indent #:mutable] [blank? #:mutable] [opens #:mutable] [all #:mutable]
                   definitions))

(define (line-content d) (sline-content (dp-line d)))
(define (active d) (open-bp (last (dp-opens d))))

;; parse-document : string boolean -> Node   the document; spans? records where each block and
;; inline is (IncludeSourceSpans.BLOCKS_AND_INLINES), else none
(define (parse-document input [spans? #f])
  (define doc (make-node 'document))
  (define d (dp spans? #f -1 0 0 #f 0 0 0 #f (list (open (make-bp 'document doc) 0)) '() (make-hash)))
  (define n (string-length input))
  (let loop ([line-start 0])
    (define brk (find-line-break input line-start))
    (cond
      [(not (= brk -1))
       (parse-line! d (substring input line-start brk))
       (loop (if (and (< (add1 brk) n) (char=? (string-ref input brk) #\return) (char=? (string-ref input (add1 brk)) #\newline))
                 (+ brk 2) (add1 brk)))]
      [else
       (when (and (> n 0) (or (= line-start 0) (< line-start n)))
         (parse-line! d (substring input line-start)))]))
  (close-block-parsers! d (length (dp-opens d)))
  (define defs (dp-definitions d))
  (define (definition label) (hash-ref defs (normalize-label label) #f))
  (for ([p (in-list (reverse (dp-all d)))]) (bp-parse-inlines p definition))
  doc)

;; parse-line! : DocumentParser string -> void
(define (parse-line! d ln)
  (set-line! d ln)
  (let/ec return
    (define opens (dp-opens d))
    (define matches
      (let loop ([i 1] [matches 1])
        (cond
          [(>= i (length opens)) matches]
          [else
           (define o (list-ref opens i))
           (find-next-non-space! d)
           (define result (bp-try-continue (open-bp o) d))
           (cond
             [result
              (set-open-source-index! o (dp-index d))
              (cond
                [(cont-finalize? result)
                 (add-source-spans! d)
                 (close-block-parsers! d (- (length (dp-opens d)) i))
                 (return (void))]
                [else
                 (cond [(not (= (cont-new-index result) -1)) (set-new-index! d (cont-new-index result))]
                       [(not (= (cont-new-column result) -1)) (set-new-column! d (cont-new-column result))])
                 (loop (add1 i) (add1 matches))])]
             [else matches])])))
    (define unmatched (- (length (dp-opens d)) matches))
    (define block-parser (open-bp (list-ref (dp-opens d) (sub1 matches))))
    (define started? #f)
    (define last-index (dp-index d))
    (let loop ([try? (or (eq? (node-kind (bp-block block-parser)) 'paragraph) (bp-container? block-parser))])
      (when try?
        (set! last-index (dp-index d))
        (find-next-non-space! d)
        (cond
          [(or (dp-blank? d)
               (and (< (dp-indent d) code-block-indent) (letter-at? (line-content d) (dp-next-non-space d))))
           (set-new-index! d (dp-next-non-space d))]
          [else
           (define bs (find-block-start d block-parser))
           (cond
             [(not bs) (set-new-index! d (dp-next-non-space d))]
             [else
              (set! started? #t)
              (define source-index (dp-index d))
              (when (> unmatched 0) (close-block-parsers! d unmatched) (set! unmatched 0))
              (cond [(not (= (start-new-index bs) -1)) (set-new-index! d (start-new-index bs))]
                    [(not (= (start-new-column bs) -1)) (set-new-column! d (start-new-column bs))])
              (define replaced-spans
                (and (start-replace? bs) (node-spans (prepare-active-for-replacement! d))))
              (define next-try
                (for/last ([p (in-list (start-parsers bs))])
                  (add-child! d (open p source-index))
                  (when replaced-spans (set-node-spans! (bp-block p) replaced-spans))
                  (set! block-parser p)
                  (bp-container? p)))
              (loop next-try)])])))
    (cond
      [(and (not started?) (not (dp-blank? d)) (bp-lazy? (active d)))
       (set-open-source-index! (last (dp-opens d)) last-index)
       (add-line! d)]
      [else
       (when (> unmatched 0) (close-block-parsers! d unmatched))
       (cond [(not (bp-container? block-parser)) (add-line! d)]
             [(not (dp-blank? d))
              (add-child! d (open (make-paragraph-parser) last-index))
              (add-line! d)]
             [else (add-source-spans! d)])])))

(define (set-line! d ln)
  (set-dp-line-index! d (add1 (dp-line-index d)))
  (set-dp-index! d 0)
  (set-dp-column! d 0)
  (set-dp-in-tab?! d #f)
  (define content (prepare-line ln))
  (set-dp-line! d (sline content (and (dp-spans? d) (span (dp-line-index d) 0 (string-length content))))))

(define (find-next-non-space! d)
  (define s (line-content d))
  (define n (string-length s))
  (let loop ([i (dp-index d)] [cols (dp-column d)])
    (define c (and (< i n) (string-ref s i)))
    (cond [(eqv? c #\space) (loop (add1 i) (add1 cols))]
          [(eqv? c #\tab) (loop (add1 i) (+ cols (- 4 (modulo cols 4))))]
          [else
           (set-dp-blank?! d (not c))
           (set-dp-next-non-space! d i)
           (set-dp-next-non-space-column! d cols)
           (set-dp-indent! d (- cols (dp-column d)))])))

(define (set-new-index! d new-index)
  (when (>= new-index (dp-next-non-space d))
    (set-dp-index! d (dp-next-non-space d))
    (set-dp-column! d (dp-next-non-space-column d)))
  (define n (string-length (line-content d)))
  (let loop () (when (and (< (dp-index d) new-index) (not (= (dp-index d) n))) (advance! d) (loop)))
  (set-dp-in-tab?! d #f))

(define (set-new-column! d new-column)
  (when (>= new-column (dp-next-non-space-column d))
    (set-dp-index! d (dp-next-non-space d))
    (set-dp-column! d (dp-next-non-space-column d)))
  (define n (string-length (line-content d)))
  (let loop () (when (and (< (dp-column d) new-column) (not (= (dp-index d) n))) (advance! d) (loop)))
  (cond [(> (dp-column d) new-column)
         (set-dp-index! d (sub1 (dp-index d)))
         (set-dp-column! d new-column)
         (set-dp-in-tab?! d #t)]
        [else (set-dp-in-tab?! d #f)]))

(define (advance! d)
  (define c (string-ref (line-content d) (dp-index d)))
  (set-dp-index! d (add1 (dp-index d)))
  (set-dp-column! d (if (char=? c #\tab) (+ (dp-column d) (columns-to-next-tab-stop (dp-column d))) (add1 (dp-column d)))))

(define (add-line! d)
  (define s (line-content d))
  (define content
    (cond [(dp-in-tab? d)
           (string-append (make-string (columns-to-next-tab-stop (dp-column d)) #\space)
                          (substring s (add1 (dp-index d))))]
          [(= (dp-index d) 0) s]
          [else (substring s (dp-index d))]))
  (bp-add-line! (active d) (sline content (and (dp-spans? d) (span (dp-line-index d) (dp-index d) (string-length content)))))
  (add-source-spans! d))

(define (add-source-spans! d)
  (when (dp-spans? d)
    (for ([o (in-list (cdr (dp-opens d)))])
      (define len (- (string-length (line-content d)) (open-source-index o)))
      (unless (= len 0)
        (bp-add-span! (open-bp o) (span (dp-line-index d) (open-source-index o) len))))))

;; find-block-start : DocumentParser BlockParser -> Start | #f   the factories in their order
(define (find-block-start d matched)
  (for/or ([f (in-list (list table-start block-quote-start heading-start fenced-start html-start
                             thematic-start list-start indented-start))])
    (f d matched)))

(define (finalize! d p)
  (when (eq? (bp-kind p) 'paragraph) (add-definitions-from! d p))
  (bp-close! p))

(define (add-definitions-from! d p)
  (for ([def (in-list (lrd-definitions! (st p 'lrd)))])
    (insert-before! (bp-block p) def)
    (define key (normalize-label (prop def 'label)))
    (unless (hash-has-key? (dp-definitions d) key)
      (hash-set! (dp-definitions d) key (cons (prop def 'destination) (prop def 'title))))))

(define (add-child! d o)
  (let loop () (unless (bp-can-contain? (active d) (bp-block (open-bp o))) (close-block-parsers! d 1) (loop)))
  (append-child! (bp-block (active d)) (bp-block (open-bp o)))
  (set-dp-opens! d (append (dp-opens d) (list o))))

(define (deactivate! d)
  (define o (last (dp-opens d)))
  (set-dp-opens! d (drop-right (dp-opens d) 1))
  o)

(define (prepare-active-for-replacement! d)
  (define old (open-bp (deactivate! d)))
  (when (eq? (bp-kind old) 'paragraph) (add-definitions-from! d old))
  (bp-close! old)
  (unlink! (bp-block old))
  (bp-block old))

(define (close-block-parsers! d count)
  (for ([_ (in-range count)])
    (define p (open-bp (deactivate! d)))
    (finalize! d p)
    (set-dp-all! d (cons p (dp-all d)))))

;; paragraph-lines : BlockParser -> SourceLines   MatchedBlockParser.getParagraphLines
(define (paragraph-lines p) (if (eq? (bp-kind p) 'paragraph) (lrd-paragraph-lines (st p 'lrd)) '()))

;; ---------------------------------------------------------------------------------------------
;; The BlockParser interface, by kind

(define (bp-container? p) (and (memq (bp-kind p) '(document block-quote list item)) #t))

(define (bp-lazy? p)
  (case (bp-kind p) [(paragraph) #t] [(table) (st p 'lazy?)] [else #f]))

(define (bp-can-contain? p child)
  (case (bp-kind p)
    [(document block-quote) #t]
    [(list)
     (cond [(eq? (node-kind child) 'list-item)
            (when (and (st p 'had-blank?) (= (st p 'lines-after-blank) 1))
              (prop! (bp-block p) 'tight #f)
              (st! p 'had-blank? #f))
            #t]
           [else #f])]
    [(item)
     (when (st p 'had-blank?)
       (define parent (node-parent (bp-block p)))
       (when (and parent (memq (node-kind parent) '(bullet-list ordered-list))) (prop! parent 'tight #f)))
     #t]
    [else #f]))

(define (bp-add-span! p s)
  (if (eq? (bp-kind p) 'paragraph)
      (lrd-add-span! (st p 'lrd) s)
      (add-node-span! (bp-block p) s)))

;; bp-try-continue : BlockParser DocumentParser -> Continue | #f
(define (bp-try-continue p d)
  (define s (line-content d))
  (case (bp-kind p)
    [(document) (at-index (dp-index d))]
    [(block-quote)
     (define nns (dp-next-non-space d))
     (if (block-quote-marker? d nns)
         (at-column (+ (dp-column d) (dp-indent d) 1 (if (space-or-tab-at? s (add1 nns)) 1 0)))
         #f)]
    [(heading thematic) #f]
    [(fenced)
     (define nns (dp-next-non-space d))
     (cond
       [(and (< (dp-indent d) code-block-indent) (< nns (string-length s))
             (char=? (string-ref s nns) (st p 'fence-char)) (fence-closing? p s nns))
        finished]
       [else
        (let loop ([i (st p 'fence-indent)] [new-index (dp-index d)])
          (if (and (> i 0) (< new-index (string-length s)) (char=? (string-ref s new-index) #\space))
              (loop (sub1 i) (add1 new-index))
              (at-index new-index)))])]
    [(html)
     (cond [(st p 'finished?) #f]
           [(and (dp-blank? d) (not (st p 'closing))) #f]
           [else (at-index (dp-index d))])]
    [(list)
     (cond [(dp-blank? d) (st! p 'had-blank? #t) (st! p 'lines-after-blank 0)]
           [(st p 'had-blank?) (st! p 'lines-after-blank (add1 (st p 'lines-after-blank)))])
     (at-index (dp-index d))]
    [(item)
     (cond
       [(dp-blank? d)
        (cond [(not (node-first (bp-block p))) #f]
              [else
               (define ab (bp-block (active d)))
               (st! p 'had-blank? (and (memq (node-kind ab) '(paragraph list-item)) #t))
               (at-index (dp-next-non-space d))])]
       [(>= (dp-indent d) (st p 'content-indent)) (at-column (+ (dp-column d) (st p 'content-indent)))]
       [else #f])]
    [(indented)
     (cond [(>= (dp-indent d) code-block-indent) (at-column (+ (dp-column d) code-block-indent))]
           [(dp-blank? d) (at-index (dp-next-non-space d))]
           [else #f])]
    [(paragraph) (if (dp-blank? d) #f (at-index (dp-index d)))]
    [(table)
     (define nns (dp-next-non-space d))
     (define pipe (find-char #\| s nns))
     (cond
       [(not (= pipe -1))
        (cond [(and (= pipe nns) (= (skip-space-tab s (add1 pipe) (string-length s)) (string-length s)))
               (st! p 'lazy? #f)
               #f]
              [else (at-index (dp-index d))])]
       [else #f])]))

;; bp-add-line! : BlockParser SourceLine -> void
(define (bp-add-line! p l)
  (case (bp-kind p)
    [(fenced)
     (if (st p 'first-line)
         (st! p 'other (cons (string-append (sline-content l) "\n") (st p 'other)))
         (st! p 'first-line (sline-content l)))]
    [(html)
     (st! p 'content (cons (sline-content l) (st p 'content)))
     (define closing (st p 'closing))
     (when (and closing (regexp-match? closing (sline-content l))) (st! p 'finished? #t))]
    [(indented) (st! p 'lines (cons (sline-content l) (st p 'lines)))]
    [(paragraph) (lrd-parse! (st p 'lrd) l)]
    [(table) (st! p 'rows (cons l (st p 'rows)))]
    [else (void)]))

;; bp-close! : BlockParser -> void
(define (bp-close! p)
  (define b (bp-block p))
  (case (bp-kind p)
    [(fenced)
     (prop! b 'info (unescape-string (java-trim (st p 'first-line))))
     (prop! b 'literal (apply string-append (reverse (st p 'other))))]
    [(html) (prop! b 'literal (string-join (reverse (st p 'content)) "\n"))]
    [(indented)
     (define lines (reverse (st p 'lines)))
     (define last-non-blank
       (let loop ([i (sub1 (length lines))]) (if (and (>= i 0) (blank? (list-ref lines i))) (loop (sub1 i)) i)))
     (prop! b 'literal (apply string-append (for/list ([l (in-list (take lines (add1 last-non-blank)))]) (string-append l "\n"))))]
    [(paragraph)
     (define lrd (st p 'lrd))
     (if (null? (lrd-paragraph-lines lrd)) (unlink! b) (set-node-spans! b (lrd-spans lrd)))]
    [else (void)]))

;; bp-parse-inlines : BlockParser Definitions -> void
(define (bp-parse-inlines p definitions)
  (case (bp-kind p)
    [(heading) (parse-inlines (st p 'content) (bp-block p) definitions)]
    [(paragraph)
     (define lines (lrd-paragraph-lines (st p 'lrd)))
     (unless (null? lines) (parse-inlines lines (bp-block p) definitions))]
    [(table) (table-parse-inlines! p definitions)]
    [else (void)]))

;; ---------------------------------------------------------------------------------------------
;; The factories: DocumentParser MatchedParser -> Start | #f

(define (block-quote-marker? d i)
  (define s (line-content d))
  (and (< (dp-indent d) code-block-indent) (< i (string-length s)) (char=? (string-ref s i) #\>)))

(define (block-quote-start d matched)
  (define nns (dp-next-non-space d))
  (and (block-quote-marker? d nns)
       (start (list (make-bp 'block-quote (make-node 'block-quote))) -1
              (+ (dp-column d) (dp-indent d) 1 (if (space-or-tab-at? (line-content d) (add1 nns)) 1 0)) #f)))

(define (heading-start d matched)
  (cond
    [(>= (dp-indent d) code-block-indent) #f]
    [else
     (define l (dp-line d))
     (define s (sline-content l))
     (define nns (dp-next-non-space d))
     (define atx (and (char=? (string-ref s nns) #\#) (atx-heading (sline-substring l nns (string-length s)))))
     (cond
       [atx (start (list atx) (string-length s) -1 #f)]
       [else
        (define level (setext-level s nns))
        (define para (paragraph-lines matched))
        (and (> level 0) (pair? para)
             (start (list (make-heading-parser level para)) (string-length s) -1 #t))])]))

(define (make-heading-parser level content)
  (make-bp 'heading (make-node 'heading 'level level) 'content content))

;; atx-heading : SourceLine -> BlockParser | #f
(define (atx-heading l)
  (define sc (make-scanner (list l)))
  (define level (sc-match-multiple! sc #\#))
  (cond
    [(or (= level 0) (> level 6)) #f]
    [(not (sc-has-next? sc)) (make-heading-parser level '())]
    [(not (memv (sc-peek sc) '(#\space #\tab))) #f]
    [else
     (sc-whitespace! sc)
     (define start-pos (sc-position sc))
     (define end
       (let loop ([end start-pos] [hash-can-end? #t])
         (cond
           [(not (sc-has-next? sc)) end]
           [else
            (case (sc-peek sc)
              [(#\#)
               (cond [hash-can-end?
                      (sc-match-multiple! sc #\#)
                      (define ws (sc-whitespace! sc))
                      (loop (if (sc-has-next? sc) (sc-position sc) end) (> ws 0))]
                     [else (sc-next! sc) (loop (sc-position sc) hash-can-end?)])]
              [(#\space #\tab) (sc-next! sc) (loop end #t)]
              [else (sc-next! sc) (loop (sc-position sc) #f)])])))
     (define source (sc-source sc start-pos end))
     (make-heading-parser level (if (string=? (lines-content source) "") '() source))]))

(define (setext-level s i)
  (define (rest? m) (let ([after (skip-char m s (add1 i) (string-length s))])
                      (>= (skip-space-tab s after (string-length s)) (string-length s))))
  (case (string-ref s i)
    [(#\=) (cond [(rest? #\=) 1] [(rest? #\-) 2] [else 0])]
    [(#\-) (if (rest? #\-) 2 0)]
    [else 0]))

(define (fenced-start d matched)
  (define indent (dp-indent d))
  (cond
    [(>= indent code-block-indent) #f]
    [else
     (define nns (dp-next-non-space d))
     (define p (fence-opener (line-content d) nns indent))
     (and p (start (list p) (+ nns (st p 'fence-length)) -1 #f))]))

(define (fence-opener s i indent)
  (define n (string-length s))
  (define-values (ticks tildes)
    (let loop ([j i] [b 0] [t 0])
      (cond [(>= j n) (values b t)]
            [(char=? (string-ref s j) #\`) (loop (add1 j) (add1 b) t)]
            [(char=? (string-ref s j) #\~) (loop (add1 j) b (add1 t))]
            [else (values b t)])))
  (define (make c len)
    (make-bp 'fenced (make-node 'fenced-code-block 'fence-char c 'fence-length len 'fence-indent indent)
             'fence-char c 'fence-length len 'fence-indent indent 'first-line #f 'other '()))
  (cond [(and (>= ticks 3) (= tildes 0)) (and (= (find-char #\` s (+ i ticks)) -1) (make #\` ticks))]
        [(and (>= tildes 3) (= ticks 0)) (make #\~ tildes)]
        [else #f]))

(define (fence-closing? p s i)
  (define fences (- (skip-char (st p 'fence-char) s i (string-length s)) i))
  (and (>= fences (st p 'fence-length))
       (= (skip-space-tab s (+ i fences) (string-length s)) (string-length s))))

(define html-block-patterns
  (vector #f
          (cons #px"^(?i:<(?:script|pre|style|textarea)(?:\\s|>|$))" #px"(?i:</(?:script|pre|style|textarea)>)")
          (cons #px"^<!--" #px"-->")
          (cons #px"^<[?]" #px"\\?>")
          (cons #px"^<![A-Z]" #px">")
          (cons #px"^<!\\[CDATA\\[" #px"\\]\\]>")
          (cons (pregexp (string-append
                          "^(?i:</?(?:address|article|aside|base|basefont|blockquote|body|caption|center|col|colgroup|"
                          "dd|details|dialog|dir|div|dl|dt|fieldset|figcaption|figure|footer|form|frame|frameset|"
                          "h1|h2|h3|h4|h5|h6|head|header|hr|html|iframe|legend|li|link|main|menu|menuitem|"
                          "nav|noframes|ol|optgroup|option|p|param|section|source|summary|"
                          "table|tbody|td|tfoot|th|thead|title|tr|track|ul)(?:\\s|[/]?[>]|$))"))
                #f)
          (cons (pregexp (string-append "^(?i:(?:" opentag "|" closetag ")\\s*$)")) #f)))

(define (html-start d matched)
  (define s (line-content d))
  (define nns (dp-next-non-space d))
  (and (< (dp-indent d) 4) (char=? (string-ref s nns) #\<)
       (for/or ([type (in-range 1 8)])
         (and (not (and (= type 7)
                        (or (eq? (node-kind (bp-block matched)) 'paragraph) (bp-lazy? (active d)))))
              (let ([pat (vector-ref html-block-patterns type)])
                (and (regexp-match? (car pat) (substring s nns))
                     (start (list (make-bp 'html (make-node 'html-block) 'closing (cdr pat) 'finished? #f 'content '()))
                            (dp-index d) -1 #f)))))))

(define (thematic-start d matched)
  (and (< (dp-indent d) 4)
       (thematic-break? (line-content d) (dp-next-non-space d))
       (start (list (make-bp 'thematic (make-node 'thematic-break))) (string-length (line-content d)) -1 #f)))

(define (thematic-break? s i)
  (let loop ([j i] [dashes 0] [unders 0] [stars 0])
    (cond
      [(>= j (string-length s))
       (or (and (>= dashes 3) (= unders 0) (= stars 0))
           (and (>= unders 3) (= dashes 0) (= stars 0))
           (and (>= stars 3) (= dashes 0) (= unders 0)))]
      [else
       (case (string-ref s j)
         [(#\-) (loop (add1 j) (add1 dashes) unders stars)]
         [(#\_) (loop (add1 j) dashes (add1 unders) stars)]
         [(#\*) (loop (add1 j) dashes unders (add1 stars))]
         [(#\space #\tab) (loop (add1 j) dashes unders stars)]
         [else #f])])))

;; list-start : the list block parser's factory
(define (list-start d matched)
  (cond
    [(>= (dp-indent d) code-block-indent) #f]
    [else
     (define marker-index (dp-next-non-space d))
     (define marker-column (+ (dp-column d) (dp-indent d)))
     (define in-paragraph? (pair? (paragraph-lines matched)))
     (define data (parse-list (line-content d) marker-index marker-column in-paragraph?))
     (cond
       [(not data) #f]
       [else
        (define list-node (car data))
        (define new-column (cdr data))
        (define item (make-bp 'item (make-node 'list-item) 'content-indent (- new-column (dp-column d)) 'had-blank? #f))
        (cond
          [(or (not (eq? (bp-kind matched) 'list)) (not (lists-match? (bp-block matched) list-node)))
           (prop! list-node 'tight #t)
           (start (list (make-bp 'list list-node 'had-blank? #f 'lines-after-blank 0) item) -1 new-column #f)]
          [else (start (list item) -1 new-column #f)])])]))

;; parse-list : string natural natural boolean -> (cons Node content-column) | #f
(define (parse-list s marker-index marker-column in-paragraph?)
  (define marker (parse-list-marker s marker-index))
  (cond
    [(not marker) #f]
    [else
     (define list-node (car marker))
     (define after (cdr marker))
     (define column-after (+ marker-column (- after marker-index)))
     (define-values (content-column has-content?)
       (let loop ([i after] [col column-after])
         (cond [(>= i (string-length s)) (values col #f)]
               [(char=? (string-ref s i) #\tab) (loop (add1 i) (+ col (columns-to-next-tab-stop col)))]
               [(char=? (string-ref s i) #\space) (loop (add1 i) (add1 col))]
               [else (values col #t)])))
     (cond
       [(and in-paragraph? (or (and (eq? (node-kind list-node) 'ordered-list) (not (= (prop list-node 'start) 1)))
                               (not has-content?)))
        #f]
       [else
        (cons list-node (if (or (not has-content?) (> (- content-column column-after) code-block-indent))
                            (add1 column-after) content-column))])]))

(define (space-tab-or-end? s i) (or (>= i (string-length s)) (and (memv (string-ref s i) '(#\space #\tab)) #t)))

(define (parse-list-marker s i)
  (define c (string-ref s i))
  (case c
    [(#\- #\+ #\*) (and (space-tab-or-end? s (add1 i)) (cons (make-node 'bullet-list 'marker c) (add1 i)))]
    [else
     (let loop ([j i] [digits 0])
       (cond
         [(>= j (string-length s)) #f]
         [else
          (define x (string-ref s j))
          (cond
            [(char<=? #\0 x #\9) (if (> (add1 digits) 9) #f (loop (add1 j) (add1 digits)))]
            [(memv x '(#\. #\)))
             (and (>= digits 1) (space-tab-or-end? s (add1 j))
                  (cons (make-node 'ordered-list 'start (string->number (substring s i j)) 'delimiter x) (add1 j)))]
            [else #f])]))]))

(define (lists-match? a b)
  (cond [(and (eq? (node-kind a) 'bullet-list) (eq? (node-kind b) 'bullet-list)) (eqv? (prop a 'marker) (prop b 'marker))]
        [(and (eq? (node-kind a) 'ordered-list) (eq? (node-kind b) 'ordered-list)) (eqv? (prop a 'delimiter) (prop b 'delimiter))]
        [else #f]))

(define (indented-start d matched)
  (and (>= (dp-indent d) code-block-indent) (not (dp-blank? d))
       (not (eq? (node-kind (bp-block (active d))) 'paragraph))
       (start (list (make-bp 'indented (make-node 'indented-code-block) 'lines '())) -1 (+ (dp-column d) code-block-indent) #f)))

(define (make-paragraph-parser) (make-bp 'paragraph (make-node 'paragraph) 'lrd (make-lrd)))

;; ---------------------------------------------------------------------------------------------
;; GFM tables (TableBlockParser)

(define (table-start d matched)
  (define para (paragraph-lines matched))
  (and (= (length para) 1) (not (= (find-char #\| (sline-content (car para)) 0) -1))
       (let* ([l (dp-line d)]
              [sep (sline-substring l (dp-index d) (string-length (sline-content l)))]
              [columns (parse-separator (sline-content sep))])
         (and columns (pair? columns)
              (>= (length columns) (length (split-row (car para))))
              (start (list (make-bp 'table (make-node 'table-block) 'columns columns 'rows (list (car para)) 'lazy? #t))
                     (dp-index d) -1 #t)))))

;; split-row : SourceLine -> (listof SourceLine)   a row's cells
(define (split-row l)
  (define row (sline-content l))
  (define n (string-length row))
  (define non-space (skip-space-tab row 0 n))
  (define-values (cell-start cell-end)
    (if (char=? (string-ref row non-space) #\|)
        (values (add1 non-space) (add1 (skip-space-tab-backwards row (sub1 n) (add1 non-space))))
        (values non-space n)))
  (let loop ([i cell-start] [cs cell-start] [sb '()] [cells '()])
    (cond
      [(>= i cell-end)
       (reverse (if (pair? sb)
                    (cons (sline (list->string (reverse sb)) (sline-span (sline-substring l cs n))) cells)
                    cells))]
      [else
       (define c (string-ref row i))
       (case c
         [(#\\) (if (and (< (add1 i) cell-end) (char=? (string-ref row (add1 i)) #\|))
                    (loop (+ i 2) cs (cons #\| sb) cells)
                    (loop (add1 i) cs (cons #\\ sb) cells))]
         [(#\|) (loop (add1 i) (add1 i) '()
                      (cons (sline (list->string (reverse sb)) (sline-span (sline-substring l cs i))) cells))]
         [else (loop (add1 i) cs (cons c sb) cells)])])))

;; parse-separator : string -> (listof alignment) | #f   alignment: 'left 'right 'center #f
(define (parse-separator s)
  (define n (string-length s))
  (let loop ([i 0] [pipes 0] [valid? #f] [columns '()])
    (cond
      [(>= i n) (and valid? (reverse columns))]
      [else
       (define c (string-ref s i))
       (case c
         [(#\|) (if (> (add1 pipes) 1) #f (loop (add1 i) (add1 pipes) #t columns))]
         [(#\- #\:)
          (cond
            [(and (= pipes 0) (pair? columns)) #f]
            [else
             (define left? (char=? c #\:))
             (define j0 (if left? (add1 i) i))
             (define j1 (let dash ([j j0]) (if (and (< j n) (char=? (string-ref s j) #\-)) (dash (add1 j)) j)))
             (cond
               [(= j1 j0) #f]
               [else
                (define right? (and (< j1 n) (char=? (string-ref s j1) #\:)))
                (loop (if right? (add1 j1) j1) 0 valid?
                      (cons (cond [(and left? right?) 'center] [left? 'left] [right? 'right] [else #f]) columns))])])]
         [(#\space #\tab) (loop (add1 i) pipes valid? columns)]
         [else #f])])))

(define (table-parse-inlines! p definitions)
  (define block (bp-block p))
  (define rows (reverse (st p 'rows)))
  (define columns (st p 'columns))
  (define spans (node-spans block))
  (define head (make-node 'table-head))
  (when (pair? spans) (add-node-span! head (car spans)))
  (append-child! block head)
  (define header-row (make-node 'table-row))
  (set-node-spans! header-row (node-spans head))
  (append-child! head header-row)
  (define header-cells (split-row (car rows)))
  (define header-columns (length header-cells))
  (for ([cell (in-list header-cells)] [i (in-naturals)])
    (define tc (parse-cell cell i columns definitions))
    (prop! tc 'header #t)
    (append-child! header-row tc))
  (define body #f)
  (for ([row (in-list (if (>= (length rows) 2) (cddr rows) '()))] [k (in-naturals 2)])
    (define sp (and (< k (length spans)) (list-ref spans k)))
    (define cells (split-row row))
    (define tr (make-node 'table-row))
    (when sp (add-node-span! tr sp))
    (for ([i (in-range header-columns)])
      (append-child! tr (parse-cell (if (< i (length cells)) (list-ref cells i) (sline "" #f)) i columns definitions)))
    (unless body (set! body (make-node 'table-body)) (append-child! block body))
    (append-child! body tr)
    (when sp (add-node-span! body sp))))

(define (parse-cell cell column columns definitions)
  (define tc (make-node 'table-cell 'header #f 'alignment (and (< column (length columns)) (list-ref columns column))))
  (when (sline-span cell) (add-node-span! tc (sline-span cell)))
  (define content (sline-content cell))
  (define s (skip-space-tab content 0 (string-length content)))
  (define e (skip-space-tab-backwards content (sub1 (string-length content)) s))
  (parse-inlines (list (sline-substring cell s (add1 e))) tc definitions)
  tc)

;; ---------------------------------------------------------------------------------------------
;; LinkReferenceDefinitionParser

(struct lrd ([state #:mutable] [lines #:mutable] [definitions #:mutable] [spans #:mutable]
             [label #:mutable] [destination #:mutable] [title-delimiter #:mutable] [title #:mutable]
             [valid? #:mutable]))

(define (make-lrd) (lrd 'start '() '() '() #f #f #f #f #f))
(define (lrd-paragraph-lines l) (reverse (lrd-lines l)))
(define (lrd-add-span! l s) (set-lrd-spans! l (append (lrd-spans l) (list s))))

;; lrd-parse! : LRD SourceLine -> void
(define (lrd-parse! l line)
  (set-lrd-lines! l (cons line (lrd-lines l)))
  (unless (eq? (lrd-state l) 'paragraph)
    (define sc (make-scanner (list line)))
    (let loop ()
      (when (sc-has-next? sc)
        (define ok?
          (case (lrd-state l)
            [(start) (lrd-start-definition! l sc)]
            [(label) (lrd-label! l sc)]
            [(destination) (lrd-destination! l sc)]
            [(start-title) (lrd-start-title! l sc)]
            [(title) (lrd-title! l sc)]))
        (if ok? (loop) (set-lrd-state! l 'paragraph))))))

(define (lrd-start-definition! l sc)
  (sc-whitespace! sc)
  (and (sc-next-char! sc #\[)
       (begin (set-lrd-state! l 'label)
              (set-lrd-label! l (if (sc-has-next? sc) "" "\n"))
              #t)))

(define (lrd-label! l sc)
  (define start-pos (sc-position sc))
  (and (scan-link-label-content sc)
       (begin
         (set-lrd-label! l (string-append (lrd-label l) (lines-content (sc-source sc start-pos (sc-position sc)))))
         (cond
           [(not (sc-has-next? sc)) (set-lrd-label! l (string-append (lrd-label l) "\n")) #t]
           [(sc-next-char! sc #\])
            (and (sc-next-char! sc #\:)
                 (<= (string-length (lrd-label l)) 999)
                 (not (string=? (normalize-label (lrd-label l)) ""))
                 (begin (set-lrd-state! l 'destination) (sc-whitespace! sc) #t))]
           [else #f]))))

(define (lrd-destination! l sc)
  (sc-whitespace! sc)
  (define start-pos (sc-position sc))
  (and (scan-link-destination sc)
       (let ([raw (lines-content (sc-source sc start-pos (sc-position sc)))])
         (set-lrd-destination! l (if (string-prefix? raw "<") (substring raw 1 (sub1 (string-length raw))) raw))
         (define ws (sc-whitespace! sc))
         (cond [(not (sc-has-next? sc)) (set-lrd-valid?! l #t) (set-lrd-lines! l '())
                                        (set-lrd-state! l 'start-title) #t]
               [(= ws 0) #f]
               [else (set-lrd-state! l 'start-title) #t]))))

(define (lrd-start-title! l sc)
  (sc-whitespace! sc)
  (cond
    [(not (sc-has-next? sc)) (set-lrd-state! l 'start) #t]
    [else
     (define delim (case (sc-peek sc) [(#\") #\"] [(#\') #\'] [(#\() #\)] [else #f]))
     (cond [delim
            (set-lrd-title-delimiter! l delim)
            (set-lrd-state! l 'title)
            (sc-next! sc)
            (set-lrd-title! l (if (sc-has-next? sc) "" "\n"))]
           [else (finish-reference! l) (set-lrd-state! l 'start)])
     #t]))

(define (lrd-title! l sc)
  (define start-pos (sc-position sc))
  (and (scan-link-title-content sc (lrd-title-delimiter l))
       (begin
         (set-lrd-title! l (string-append (lrd-title l) (lines-content (sc-source sc start-pos (sc-position sc)))))
         (cond
           [(not (sc-has-next? sc)) (set-lrd-title! l (string-append (lrd-title l) "\n")) #t]
           [else
            (sc-next! sc)
            (sc-whitespace! sc)
            (and (not (sc-has-next? sc))
                 (begin (set-lrd-valid?! l #t)
                        (finish-reference! l)
                        (set-lrd-lines! l '())
                        (set-lrd-state! l 'start)
                        #t))]))))

(define (finish-reference! l)
  (when (lrd-valid? l)
    (define def (make-node 'link-reference-definition 'label (lrd-label l)
                           'destination (unescape-string (lrd-destination l))
                           'title (and (lrd-title l) (unescape-string (lrd-title l)))))
    (set-node-spans! def (lrd-spans l))
    (set-lrd-spans! l '())
    (set-lrd-definitions! l (append (lrd-definitions l) (list def)))
    (set-lrd-label! l #f)
    (set-lrd-valid?! l #f)
    (set-lrd-destination! l #f)
    (set-lrd-title! l #f)))

;; lrd-definitions! : LRD -> (listof Node)   getDefinitions: the reference in hand finished first
(define (lrd-definitions! l) (finish-reference! l) (lrd-definitions l))

(module+ test
  (require rackunit)
  (define (kinds n) (cons (node-kind n) (map kinds (children n))))
  (check-equal? (kinds (parse-document "# a\n\n- b\n- c\n\n```x\ny\n```\n"))
                '(document (heading (text)) (bullet-list (list-item (paragraph (text))) (list-item (paragraph (text))))
                           (fenced-code-block)))
  (check-equal? (kinds (parse-document "[x]: /u\n\n|a|\n|-|\n|b|\n"))
                '(document (link-reference-definition) (table-block (table-head (table-row (table-cell (text))))
                                                                     (table-body (table-row (table-cell (text)))))))
  (define code (node-first (node-first (parse-document "a `b` c" #t))))
  (check-equal? (node-spans (node-next code)) (list (span 0 2 3))))
