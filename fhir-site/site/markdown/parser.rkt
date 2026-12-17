#lang racket/base
;;; parser.rkt — Markdown to kramdown's element tree: a port of kramdown 2.6.1's kramdown parser
;;; (lib/kramdown/parser/kramdown.rb and parser/kramdown/*.rb), the HTML parts of its HTML parser
;;; (parser/html.rb) and kramdown-parser-gfm 1.1.0 (lib/kramdown/parser/gfm.rb), with the options
;;; Jekyll 4.4.1 gives it when the IG Publisher has written Jekyll's configuration (input GFM,
;;; hard_wrap false, gfm_quirks paragraph_end, auto_ids true, parse_block_html false,
;;; parse_span_html true, html_to_native false).
;;;
;;; kramdown: Copyright (C) 2009-2013 Thomas Leitner <t_leitner@gmx.at>; kramdown-parser-gfm:
;;; Copyright (C) 2019 Thomas Leitner and contributors. MIT licence (see base.rkt).
;;;
;;; The Ruby parser is an object whose instance variables are the parse's state; here the parse is
;;; one closure (`parse-markdown`) whose local variables are those instance variables, and each
;;; Ruby method is a local function of the same name. The block parsers run in GFM's order, the
;;; span parsers likewise; each is headed by the Ruby file it comes from.
;;;
;;; Not ported: the `options` extension (`{::options …/}` sets nothing here; the IG Publisher's
;;; pages do not use it), warnings, line numbers (no output depends on them).

(require racket/string racket/list "base.rkt" "regexps.rkt")
(provide parse-markdown element-category (struct-out ial))

;; An El's category: kramdown's Element.category
(define block-types '(blank p header blockquote codeblock ul ol li dl dt dd table td hr))
(define span-types '(text a br img codespan footnote em strong entity typographic_sym smart_quote abbreviation))
;; element-category : El -> (or 'block 'span #f)
(define (element-category e)
  (cond [(memq (el-type e) block-types) 'block]
        [(memq (el-type e) span-types) 'span]
        [else (el-opt e 'category)]))

(define BLOCK-PARSERS
  '(blank_line codeblock codeblock_fenced_gfm blockquote atx_header_gfm_quirk horizontal_rule list
    definition_list block_html setext_header block_math table footnote_definition link_definition
    abbrev_definition block_extensions eob_marker paragraph))
(define SPAN-PARSERS
  '(emphasis codespan autolink span_html footnote_marker link smart_quotes inline_math
    span_extensions html_entity typographic_syms line_break escaped_chars_gfm strikethrough_gfm))

;; the start regexp of each parser
(define START-RE
  (hasheq 'blank_line BLANK_LINE 'codeblock INDENT 'codeblock_fenced_gfm FENCED_CODEBLOCK_START
          'blockquote BLOCKQUOTE_START 'atx_header_gfm_quirk ATX_HEADER_START 'horizontal_rule HR_START
          'list LIST_START 'definition_list DEFINITION_LIST_START 'block_html HTML_BLOCK_START
          'setext_header SETEXT_HEADER_START 'block_math BLOCK_MATH_START 'table TABLE_START
          'footnote_definition FOOTNOTE_DEFINITION_START 'link_definition LINK_DEFINITION_START
          'abbrev_definition ABBREV_DEFINITION_START 'block_extensions BLOCK_EXTENSIONS_START
          'eob_marker EOB_MARKER 'paragraph PARAGRAPH_START
          'emphasis EMPHASIS_START 'codespan CODESPAN_DELIMITER 'autolink AUTOLINK_START
          'span_html HTML_SPAN_START 'footnote_marker FOOTNOTE_MARKER_START 'link LINK_START
          'smart_quotes SMART_QUOTES_RE 'inline_math INLINE_MATH_START
          'span_extensions SPAN_EXTENSIONS_START 'html_entity HTML_ENTITY_RE
          'typographic_syms TYPOGRAPHIC_SYMS_RE 'line_break LINE_BREAK
          'escaped_chars_gfm ESCAPED_CHARS_GFM 'strikethrough_gfm STRIKETHROUGH_MATCH))

;; span-start-rx : (listof symbol) -> Rx   the span parsers' starts, as a lookahead
(define span-start-cache (make-hash))
(define (span-start-source parsers)
  (string-join (for/list ([p (in-list parsers)]) (cdr (assq p SPAN_STARTS))) "|"))
(define (span-start-rx parsers [stop #f])
  (hash-ref! span-start-cache (cons parsers (and stop (rx-source stop)))
             (lambda ()
               (if stop
                   (make-rx "(?=" (rx-source stop) "|" (span-start-source parsers) ")")
                   (make-rx "(?=" (span-start-source parsers) ")")))))

(define IAL_CLASS_ATTR "class")
(define HTML_MARKDOWN_ATTR_MAP (hash "0" 'raw "1" 'default "span" 'span "block" 'block))

;; parse-markdown : string -> El   the root of kramdown's tree for a Markdown text
(define (parse-markdown source)
  ;; ---- state (the Ruby parser's instance variables)
  (define root (new-el 'root #f '() (make-hasheq (list (cons 'abbrev_defs (make-hash))
                                                       (cons 'abbrev_attr (make-hash))))))
  (define src #f)
  (define tree #f)
  (define block-ial #f)
  (define stack '())
  (define text-type 'raw_text)
  (define alds (make-hash))
  (define footnotes (make-hash))       ; name -> mutable hash
  (define footnote-order '())          ; names in definition order (a Ruby Hash keeps it)
  (define link-defs (make-hash))
  (define stack-counter 0)
  (define link-scan-failures-src #f)
  (define link-scan-failures (make-hash))
  (define id-counter (make-hash))

  (define (reset-env! #:src [s #f] #:tree [t #f] #:text-type [tt 'raw_text])
    (set! src s) (set! tree t) (set! block-ial #f) (set! stack '()) (set! text-type tt))
  (define (save-env) (vector src tree block-ial stack text-type))
  (define (restore-env! v)
    (set! src (vector-ref v 0)) (set! tree (vector-ref v 1)) (set! block-ial (vector-ref v 2))
    (set! stack (vector-ref v 3)) (set! text-type (vector-ref v 4)))

  ;; ---- base.rb
  (define (add-text text [t tree] [type text-type])
    (define last-c (el-last-child t))
    (cond [(and last-c (eq? (el-type last-c) type))
           (set-el-value! last-c (string-append (el-value last-c) text))]
          [(not (string=? text "")) (el-push! t (new-el type text))]))

  (define (new-block-el type [value #f] [attr '()] [opts #f])
    (define e (new-el type value attr opts))
    (when block-ial (el-opt! e 'ial block-ial) (set! block-ial #f))
    e)

  (define (g i) (sc-group src i))

  ;; ---- extensions.rb: attribute lists
  (define (parse-attribute-list str opts)
    (unless (or (string=? (rb-strip str) "") (string=? (rb-strip str) ":"))
      (for ([m (in-list (regexp-match* (rx-unanchored ALD_TYPE_ANY) str #:match-select values))])
        (define-values (key sep val ref idc unmatched)
          (values (list-ref m 1) (list-ref m 2) (list-ref m 3) (list-ref m 4) (list-ref m 5) (list-ref m 8)))
        (cond
          [ref (ial-add-refs! opts (list ref))]
          [idc (for ([im (in-list (regexp-match* (rx-unanchored ALD_TYPE_ID_OR_CLASS) idc #:match-select values))])
                 (define id-attr (list-ref im 1))
                 (define class-attr (list-ref im 2))
                 (if class-attr
                     (ial-set! opts IAL_CLASS_ATTR (rb-lstrip (string-append (ial-ref opts IAL_CLASS_ATTR "") " " class-attr)))
                     (ial-set! opts "id" id-attr)))]
          [unmatched (void)]
          [key (ial-set! opts key (regexp-replace* (pregexp (string-append "\\\\(\\}|" (regexp-quote sep) ")")) val "\\1"))]))))

  (define (update-ial-with-ial! i opts)
    (when (ial-refs opts) (ial-add-refs! i (ial-refs opts)))
    (for ([p (in-list (ial-attrs opts))])
      (if (equal? (car p) IAL_CLASS_ATTR)
          (ial-set! i (car p) (rb-lstrip (string-append (ial-ref i (car p) "") " " (cdr p))))
          (ial-set! i (car p) (cdr p)))))

  ;; update-attr-with-ial! : El ial -> void   (ial keys are kept in insertion order by `ial-keys`)
  (define (update-attr-with-ial! e i)
    (for ([r (in-list (or (ial-refs i) '()))])
      (define ald (hash-ref alds r #f))
      (when ald (update-attr-with-ial! e ald)))
    (for ([p (in-list (ial-attrs i))])
      (define k (car p)) (define v (cdr p))
      (if (equal? k IAL_CLASS_ATTR)
          (attr-set! e k (rb-lstrip (string-append (or (attr-ref e k) "") " " v)))
          (attr-set! e k v))))

  ;; ---- parse_blocks
  (define (parse-blocks e [text #f])
    (set! stack-counter (add1 stack-counter))
    (set! stack (cons (vector tree src block-ial) stack))
    (set! tree e)
    (set! block-ial #f)
    (when text (set! src (make-scanner text)))
    (define status
      (let/ec stop
        (parameterize ([current-stop stop])
          (let loop ()
            (unless (sc-eos? src)
              (unless (for/or ([name (in-list BLOCK-PARSERS)])
                        (and (may-start? src name) (sc-match? src (hash-ref START-RE name)) (run-block-parser name)))
                (add-text (sc-scan src (make-rx ".*\\n"))))
              (loop))))
        #f))
    (define top (car stack))
    (set! stack (cdr stack))
    (set! tree (vector-ref top 0)) (set! src (vector-ref top 1)) (set! block-ial (vector-ref top 2))
    (set! stack-counter (sub1 stack-counter))
    status)

  (define (run-block-parser name)
    (case name
      [(blank_line) (parse-blank-line)]
      [(codeblock) (parse-codeblock)]
      [(codeblock_fenced_gfm) (parse-codeblock-fenced)]
      [(blockquote) (parse-blockquote)]
      [(atx_header_gfm_quirk) (parse-atx-header-gfm-quirk)]
      [(horizontal_rule) (parse-horizontal-rule)]
      [(list) (parse-list)]
      [(definition_list) (parse-definition-list)]
      [(block_html) (parse-block-html)]
      [(setext_header) (parse-setext-header)]
      [(block_math) (parse-block-math)]
      [(table) (parse-table)]
      [(footnote_definition) (parse-footnote-definition)]
      [(link_definition) (parse-link-definition)]
      [(abbrev_definition) (parse-abbrev-definition)]
      [(block_extensions) (parse-block-extensions)]
      [(eob_marker) (parse-eob-marker)]
      [(paragraph) (parse-paragraph)]))

  ;; ---- update_tree
  (define (update-tree! e)
    (define last-blank #f)
    (set-el-children!
     e
     (append*
      (for/list ([child (in-list (el-children e))])
        (case (el-type child)
          [(raw_text)
           (set! last-blank #f)
           (reset-env! #:src (make-scanner (el-value child)) #:text-type 'text)
           (parse-spans child)
           (el-children child)]
          [(eob)
           (when (el-opt child 'ial) (update-attr-with-ial! child (el-opt child 'ial)))
           '()]
          [(blank)
           (cond [last-blank (set-el-value! last-blank (string-append (el-value last-blank) (el-value child))) '()]
                 [else (set! last-blank child) (list child)])]
          [else
           (set! last-blank #f)
           (update-tree! child)
           (when (el-opt child 'ial) (update-attr-with-ial! child (el-opt child 'ial)))
           (when (memq (el-type child) '(dt header)) (update-raw-text! child))
           (list child)])))))

  ;; ---- parse_spans
  (define (parse-spans e [stop-re #f] [parsers #f] [tt text-type] #:stop? [stop? #f])
    (set! stack-counter (add1 stack-counter))
    (define pushed (and tree #t))
    (when pushed (set! stack (cons (vector tree text-type) stack)))
    (set! tree e)
    (set! text-type tt)
    (define ps (or parsers SPAN-PARSERS))
    (define used-re (span-start-rx ps stop-re))
    (define stop-found
      (let loop ()
        (cond
          [(sc-eos? src) #f]
          [else
           (define result (sc-scan-until src used-re))
           (cond
             [result
              (add-text result)
              (define found (and stop-re (sc-match? src stop-re) (if stop? (stop?) #t)))
              (unless found
                (define processed
                  (for/or ([name (in-list ps)])
                    (and (sc-match? src (hash-ref START-RE name)) (begin (run-span-parser name) #t))))
                (unless processed (add-text (sc-getch src))))
              (if found #t (loop))]
             [else
              (unless stop-re (add-text (sc-rest src)) (sc-terminate! src))
              #f])])))
    (cond [pushed (define top (car stack))
                  (set! tree (vector-ref top 0)) (set! text-type (vector-ref top 1)) (set! stack (cdr stack))]
          [else (set! tree #f) (set! text-type 'raw_text)])
    (set! stack-counter (sub1 stack-counter))
    stop-found)

  (define (run-span-parser name)
    (case name
      [(emphasis) (parse-emphasis)]
      [(codespan) (parse-codespan)]
      [(autolink) (parse-autolink)]
      [(span_html) (parse-span-html)]
      [(footnote_marker) (parse-footnote-marker)]
      [(link) (parse-link)]
      [(smart_quotes) (parse-smart-quotes)]
      [(inline_math) (parse-inline-math)]
      [(span_extensions) (parse-span-extensions)]
      [(html_entity) (parse-html-entity)]
      [(typographic_syms) (parse-typographic-syms)]
      [(line_break) (parse-line-break)]
      [(escaped_chars_gfm) (parse-escaped-chars)]
      [(strikethrough_gfm) (parse-strikethrough-gfm)]))

  (define (stack-trees) (for/list ([v (in-list stack)]) (vector-ref v 0)))

  ;; ---- blank_line.rb, eob.rb
  (define (parse-blank-line)
    (define m (sc-scan src BLANK_LINE))
    (define last-c (el-last-child tree))
    (if (and last-c (eq? (el-type last-c) 'blank))
        (set-el-value! last-c (string-append (el-value last-c) m))
        (el-push! tree (new-block-el 'blank m)))
    #t)
  (define (parse-eob-marker)
    (sc-scan src EOB_MARKER)
    (el-push! tree (new-block-el 'eob))
    #t)

  ;; ---- paragraph.rb
  (define (parse-paragraph)
    (define pos (sc-pos src))
    (define result
      (let loop ([acc (sc-scan src PARAGRAPH_MATCH)])
        (if (sc-match? src PARAGRAPH_END_GFM) acc (loop (string-append acc (sc-scan src PARAGRAPH_MATCH))))))
    (define r (rb-rstrip result))
    (define last-c (el-last-child tree))
    (cond
      [(and last-c (eq? (el-type last-c) 'p))
       (define last-item (el-last-child last-c))
       (cond
         [(and last-item (eq? (el-type last-item) text-type))
          (define joiner (if (and (>= pos 3) (string=? (sc-substring src (- pos 3) pos) "  \n")) "  \n" "\n"))
          (set-el-value! last-item (string-append (el-value last-item) joiner r))]
         [else (add-text r last-c)])]
      [else
       (el-push! tree (new-block-el 'p))
       (add-text (rb-lstrip r) (el-last-child tree))])
    #t)

  ;; ---- header.rb, gfm.rb
  (define (after-block-boundary?)
    (define last-c (el-last-child tree))
    (or (not last-c) (eq? (el-type last-c) 'blank)
        (and (eq? (el-type last-c) 'eob) (not (el-value last-c))) block-ial))
  (define (before-block-boundary?) (sc-match? src BLOCK_BOUNDARY))

  (define (parse-header-contents contents)
    (define text (rb-rstrip contents))
    (define m (regexp-match-positions (rx-unanchored HEADER_ID) text))
    (if m
        (values (rb-rstrip (substring text 0 (caar m))) (substring text (car (cadr m)) (cdr (cadr m))))
        (values text #f)))
  (define (header! level text id matched-size)
    (set-sc-pos! src (+ (sc-pos src) matched-size))
    (define e (new-block-el 'header #f '() (make-hasheq (list (cons 'level level) (cons 'raw_text text)))))
    (add-text text e)
    (when id (attr-set! e "id" id))
    (el-push! tree e))
  (define (parse-setext-header)
    (cond
      [(not (after-block-boundary?)) #f]
      [else
       (define size (sc-matched-size src))
       (define level (if (equal? (g 2) "-") 2 1))
       (define-values (text id) (parse-header-contents (g 1)))
       (cond [(string=? text "") #f]
             [else (header! level text id size) #t])]))
  (define (parse-atx-header-gfm-quirk)
    (define size (sc-matched-size src))
    (define level (string-length (g 1)))
    (define-values (text0 id) (parse-header-contents (g 2)))
    (define text (let ([m (regexp-match-positions #px"[\t ]#+$" text0)])
                   (if m (rb-rstrip (substring text0 0 (caar m))) text0)))
    (cond [(string=? text "") #f]
          [else (header! level text id size) #t]))

  ;; ---- blockquote.rb
  (define (parse-blockquote)
    (define result
      (let loop ([acc (sc-scan src PARAGRAPH_MATCH)])
        (if (sc-match? src LAZY_END) acc (loop (string-append acc (sc-scan src PARAGRAPH_MATCH))))))
    (define text (regexp-replace* (rx-unanchored BLOCKQUOTE_START) result ""))
    (define e (new-block-el 'blockquote))
    (el-push! tree e)
    (parse-blocks e text)
    #t)

  ;; ---- codeblock.rb, gfm.rb
  (define (parse-codeblock)
    (define data0 (sc-scan src CODEBLOCK_MATCH))
    (define data1 (regexp-replace* #px"\n( {0,3}\\S)" data0 " \\1"))
    (define data (regexp-replace* (rx-unanchored INDENT) data1 ""))
    (el-push! tree (new-block-el 'codeblock data))
    #t)
  (define (parse-codeblock-fenced)
    (cond
      [(sc-match? src FENCED_CODEBLOCK_MATCH)
       (define size (sc-matched-size src))
       (define body (g 5)) (define lang-full (g 3)) (define lang (g 4))
       (set-sc-pos! src (+ (sc-pos src) size))
       (define e (new-block-el 'codeblock body #f (make-hasheq (list (cons 'fenced #t)))))
       (set-el-attr! e '())
       (define l (rb-strip (or lang-full "")))
       (unless (string=? l "")
         (el-opt! e 'lang l)
         (attr-set! e "class" (string-append "language-" lang)))
       (el-push! tree e)
       #t]
      [else #f]))

  ;; ---- horizontal_rule.rb
  (define (parse-horizontal-rule)
    (sc-scan src HR_START)
    (el-push! tree (new-block-el 'hr))
    #t)

  ;; ---- list.rb
  (define first-line-cache (make-hash))
  (define (list-line-regexps indentation)
    (hash-ref! first-line-cache indentation
               (lambda ()
                 (define q (quotient indentation 4)) (define r (remainder indentation 4))
                 (list (make-rx (format "^(?:(?:\\t| {4}){~a} {~a}|(?:\\t| {4}){~a}).*\\S.*\\n" q r (add1 q)))
                       (make-rx (format "(?!^ {0,~a}(?:" (min indentation 3)) IAL_BLOCK "|" LAZY_END_HTML_STOP "|" LAZY_END_HTML_START ")).*\\S.*\\n")
                       (make-rx (format "^ {~a}" indentation))))))
  (define (parse-first-list-line indentation content)
    (define-values (c ind)
      (cond
        [(regexp-match? (rx-anchored LIST_ITEM_IAL_CHECK) content) (values content 4)]
        [else
         (let loop ([c content])
           (cond
             [(regexp-match? #px"^ *\t" c)
              (define temp (+ (string-length (car (regexp-match #px"^ *" c))) indentation))
              (loop (regexp-replace #px"^( *)(\t+)" c
                                    (lambda (all sp tabs)
                                      (string-append sp (make-string (+ (- 4 (modulo temp 4)) (* (sub1 (string-length tabs)) 4)) #\space)))))]
             [else (values c (+ indentation (string-length (car (regexp-match #px"^ *" c)))))]))]))
    (define c2 (regexp-replace #px"^\\s*" c ""))
    (apply values c2 ind (list-line-regexps ind)))

  (define (fetch-pattern type indentation)
    (define n (case indentation [(1) "0"] [(2) "0,1"] [(3) "0,2"] [else "0,3"]))
    (case type
      [(ul) (make-rx (format "^( {~a}[+*-])(" n) PATTERN_TAIL ")")]
      [(ol) (make-rx (format "^( {~a}\\d+\\.)(" n) PATTERN_TAIL ")")]
      [(dl) (make-rx (format "^( {~a}:)(" n) PATTERN_TAIL ")")]))

  ;; item-ial! : El string -> string   LIST_ITEM_IAL taken off a first line, into the item's IAL
  (define (item-ial! item value)
    (define m (regexp-match (rx-anchored LIST_ITEM_IAL) value))
    (cond [m (define ial (or (el-opt item 'ial) (let ([h (make-ial)]) (el-opt! item 'ial h) h)))
             (parse-attribute-list (cadr m) ial)
             (substring value (string-length (car m)))]
          [else value]))

  (define (parse-list)
    (define type (if (sc-match? src LIST_START_UL) 'ul 'ol))
    (define list-start-re (if (eq? type 'ul) LIST_START_UL LIST_START_OL))
    (define lst (new-block-el type))
    (define item #f)
    (define content-re #f) (define lazy-re #f) (define indent-re #f)
    (define eob-found #f)
    (define nested-list-found #f)
    (define last-is-blank #f)
    (define indentation 0)
    (define values-of (make-hasheq)) ; item -> list of strings (built reversed? no: in order)
    (let loop ()
      (unless (sc-eos? src)
        (cond
          [(and last-is-blank (sc-match? src HR_START)) (void)]
          [(sc-scan src EOB_MARKER) (set! eob-found #t)]
          [(sc-scan src list-start-re)
           (unless (el-opt lst 'first_list_marker) (el-opt! lst 'first_list_marker (rb-strip (g 1))))
           (set! item (new-el 'li))
           (define-values (v ind cre lre ire) (parse-first-list-line (string-length (g 1)) (g 2)))
           (set! indentation ind) (set! content-re cre) (set! lazy-re lre) (set! indent-re ire)
           (el-push! lst item)
           (define v2 (item-ial! item v))
           (set! list-start-re (fetch-pattern type indentation))
           (set! nested-list-found (regexp-match? (rx-unanchored LIST_START) v2))
           (set! last-is-blank #f)
           (hash-set! values-of item (list v2))
           (loop)]
          [(let ([r (or (sc-scan src content-re) (and (not last-is-blank) (sc-scan src lazy-re)))])
             (and r (begin
                      (let* ([r1 (regexp-replace #px"^(\t+)" r (lambda (a t) (make-string (* 4 (string-length t)) #\space)))]
                             [m (regexp-match-positions (rx-anchored indent-re) r1)]
                             [indentation-found (and m #t)]
                             [r2 (if m (string-append (substring r1 0 (caar m)) (substring r1 (cdar m))) r1)])
                        (define vals (hash-ref values-of item))
                        (cond
                          [(and (not nested-list-found) indentation-found (regexp-match? (rx-unanchored LIST_START) r2))
                           (hash-set! values-of item (append vals (list r2)))
                           (set! nested-list-found #t)]
                          [(and nested-list-found (not indentation-found) (regexp-match? (rx-unanchored LIST_START) r2))
                           (hash-set! values-of item (append-last vals (string-append (make-string (+ indentation 4) #\space) r2)))]
                          [else (hash-set! values-of item (append-last vals r2))])
                        (set! last-is-blank #f))
                      #t)))
           (loop)]
          [(sc-scan src BLANK_LINE)
           => (lambda (r)
                (set! nested-list-found #t)
                (set! last-is-blank #t)
                (hash-set! values-of item (append-last (hash-ref values-of item) r))
                (loop))]
          [else (void)])))
    (el-push! tree lst)
    (define last-blank #f)
    (define items (el-children lst))
    (for ([it (in-list items)])
      (define temp (new-el 'temp))
      (define env (save-env))
      (for ([val (in-list (hash-ref values-of it))])
        (set! src (make-scanner val))
        (parse-blocks temp))
      (restore-env! env)
      (set-el-children! it (el-children temp))
      (define cs (el-children it))
      (unless (null? cs)
        (when (and (eq? (el-type (car cs)) 'p) (>= (length cs) 2) (eq? (el-type (cadr cs)) 'eob)
                   (el-opt (car cs) 'ial))
          (set-el-children! it (cons (car cs) (cddr cs))))
        (let ([cs (el-children it)])
          (when (and (eq? (el-type (car cs)) 'p)
                     (or (< (length cs) 2) (not (eq? (el-type (cadr cs)) 'blank))
                         (and (eq? it (last items)) (= (length cs) 2) (not eob-found)))
                     (or (not (eq? (last items) it)) (= (length items) 1)
                         (for/or ([cit (in-list (drop-right items 1))])
                           (define f (and (pair? (el-children cit)) (car (el-children cit))))
                           (or (not f) (not (eq? (el-type f) 'p)) (el-opt f 'transparent)))))
            (when (and (> (length cs) 1) (not (eq? (el-type (cadr cs)) 'blank)))
              (define t (car (el-children (car cs))))
              (set-el-value! t (string-append (el-value t) "\n")))
            (el-opt! (car cs) 'transparent #t)))
        (let ([cs (el-children it)])
          (set! last-blank (and (eq? (el-type (last cs)) 'blank) (last cs)))
          (when last-blank (set-el-children! it (drop-right cs 1))))))
    (when (and last-blank (not eob-found)) (el-push! tree last-blank))
    ;; gfm.rb: task lists
    (define current-list (for/last ([e (in-list (el-children tree))] #:when (memq (el-type e) '(ul ol))) e))
    (define is-tasklist #f)
    (for ([li (in-list (el-children current-list))])
      (define its (el-children li))
      (when (and (pair? its) (eq? (el-type (car its)) 'p) (pair? (el-children (car its))))
        (define d (car (el-children (car its))))
        (define v (el-value d))
        (when (string? v)
          (define checked (regexp-match? #px"^\\s*\\[ \\]\\s+" v))
          (define v1 (regexp-replace* #px"^\\s*\\[ \\]\\s+" v "<input type=\"checkbox\" class=\"task-list-item-checkbox\" disabled=\"disabled\" />"))
          (define unchecked (regexp-match? #px"^\\s*\\[[xX]\\]\\s+" v1))
          (define v2 (regexp-replace* #px"^\\s*\\[[xX]\\]\\s+" v1 "<input type=\"checkbox\" class=\"task-list-item-checkbox\" disabled=\"disabled\" checked=\"checked\" />"))
          (set-el-value! d v2)
          (set! is-tasklist (or is-tasklist checked unchecked))
          (when is-tasklist (attr-set! li "class" "task-list-item")))))
    (when is-tasklist (attr-set! current-list "class" "task-list"))
    #t)

  (define (parse-definition-list)
    (define children (el-children tree))
    (cond
      [(or (null? children)
           (and (= (length children) 1) (not (eq? (el-type (last children)) 'p)))
           (and (>= (length children) 2) (not (eq? (el-type (last children)) 'p))
                (or (not (eq? (el-type (last children)) 'blank))
                    (not (equal? (el-value (last children)) "\n"))
                    (not (eq? (el-type (list-ref children (- (length children) 2))) 'p)))))
       #f]
      [else
       (define first-as-para #f)
       (define deflist (new-block-el 'dl))
       (define para (last children))
       (set-el-children! tree (drop-right children 1))
       (when (eq? (el-type para) 'blank)
         (set! para (last (el-children tree)))
         (set-el-children! tree (drop-right (el-children tree) 1))
         (set! first-as-para #t))
       (for ([term (in-list (rb-split-lines (el-value (car (el-children para)))))])
         (define e (new-el 'dt))
         (define t2 (item-ial! e term))
         (el-opt! e 'raw_text t2)
         (el-push! e (new-el 'raw_text t2))
         (el-push! deflist e))
       (el-opt! deflist 'ial (el-opt para 'ial))
       (define item #f)
       (define content-re #f) (define lazy-re #f) (define indent-re #f)
       (define def-start-re DEFINITION_LIST_START)
       (define last-is-blank #f)
       (define vals (make-hasheq))
       (let loop ()
         (unless (sc-eos? src)
           (cond
             [(sc-scan src def-start-re)
              (set! item (new-el 'dd))
              (el-opt! item 'first_as_para first-as-para)
              (define-values (v ind cre lre ire) (parse-first-list-line (string-length (g 1)) (g 2)))
              (set! content-re cre) (set! lazy-re lre) (set! indent-re ire)
              (el-push! deflist item)
              (hash-set! vals item (item-ial! item v))
              (set! def-start-re (fetch-pattern 'dl ind))
              (set! first-as-para #f)
              (set! last-is-blank #f)
              (loop)]
             [(sc-match? src EOB_MARKER) (void)]
             [(or (sc-scan src content-re) (and (not last-is-blank) (sc-scan src lazy-re)))
              => (lambda (r)
                   (define r1 (regexp-replace #px"^(\t+)" r (lambda (a t) (make-string (* 4 (string-length t)) #\space))))
                   (define r2 (regexp-replace (rx-anchored indent-re) r1 ""))
                   (hash-set! vals item (string-append (hash-ref vals item) r2))
                   (set! first-as-para #f)
                   (set! last-is-blank #f)
                   (loop))]
             [(sc-scan src BLANK_LINE)
              => (lambda (r)
                   (set! first-as-para #t)
                   (hash-set! vals item (string-append (hash-ref vals item) r))
                   (set! last-is-blank #t)
                   (loop))]
             [else (void)])))
       (define last-blank #f)
       (for ([it (in-list (el-children deflist))] #:unless (eq? (el-type it) 'dt))
         (parse-blocks it (hash-ref vals it))
         (define cs (el-children it))
         (unless (null? cs)
           (set! last-blank (and (eq? (el-type (last cs)) 'blank) (last cs)))
           (when last-blank (set-el-children! it (drop-right cs 1)))
           (define cs2 (el-children it))
           (define fap (el-opt-remove! it 'first_as_para))
           (when (and (pair? cs2) (eq? (el-type (car cs2)) 'p) (not fap))
             (when (> (length cs2) 1)
               (define t (car (el-children (car cs2))))
               (set-el-value! t (string-append (el-value t) "\n")))
             (el-opt! (car cs2) 'transparent #t))))
       (define ch (el-children tree))
       (cond
         [(and (>= (length ch) 1) (eq? (el-type (last ch)) 'dl))
          (set-el-children! (last ch) (append (el-children (last ch)) (el-children deflist)))]
         [(and (>= (length ch) 2) (eq? (el-type (last ch)) 'blank) (eq? (el-type (list-ref ch (- (length ch) 2))) 'dl))
          (set-el-children! tree (drop-right ch 1))
          (define dl (last (el-children tree)))
          (set-el-children! dl (append (el-children dl) (el-children deflist)))]
         [else (el-push! tree deflist)])
       (when last-blank (el-push! tree last-blank))
       #t]))

  ;; ---- table.rb
  (define (parse-table)
    (cond
      [(not (after-block-boundary?)) #f]
      [else
       (define saved-pos (sc-pos src))
       (define orig-pos (sc-pos src))
       (define table (new-block-el 'table #f '() (make-hasheq (list (cons 'alignment '())))))
       (define leading-pipe (regexp-match? #px"^\\s*\\|" (or (sc-check src TABLE_LINE) "")))
       (sc-scan src TABLE_SEP_LINE)
       (define rows '())
       (define has-footer #f)
       (define columns 0)
       (define (add-container! type force)
         (when (or (not has-footer) (not (eq? type 'tbody)) force)
           (define cont (new-el type))
           (set-el-children! cont (reverse rows))
           (set! rows '())
           (el-push! table cont)))
       (let loop ()
         (when (and (not (sc-eos? src)) (sc-match? src TABLE_LINE))
           (cond
             [(sc-scan src TABLE_SEP_LINE)
              (define sep (g 1))
              (cond
                [(null? rows) (void)]
                [(and (null? (el-opt table 'alignment)) (not has-footer))
                 (add-container! 'thead #f)
                 (el-opt! table 'alignment
                          (for/list ([m (in-list (regexp-match* (rx-unanchored TABLE_HSEP_ALIGN) sep #:match-select cdr))])
                            (define l (car m)) (define r (cadr m))
                            (cond [(and (string=? l "") (string=? r "")) 'default]
                                  [(string=? r "") 'left]
                                  [(string=? l "") 'right]
                                  [else 'center])))]
                [else (add-container! 'tbody #f)])
              (loop)]
             [(sc-scan src TABLE_FSEP_LINE)
              (unless (null? rows) (add-container! 'tbody #t))
              (set! has-footer #t)
              (loop)]
             [(sc-scan src TABLE_ROW_LINE)
              (define line (g 1))
              (define trow (new-el 'tr))
              (define env (save-env))
              (define cells '()) ; reversed; each a string
              (define (append-to-last! s)
                (set! cells (if (null? cells) (list s) (cons (string-append (car cells) s) (cdr cells)))))
              (for ([str (in-list (rb-split line #px"(<code.*?>.*?</code>)"))] [i (in-naturals)])
                (cond
                  [(odd? i) (append-to-last! str)]
                  [else
                   (reset-env! #:src (make-scanner str))
                   (define r (new-el 'root))
                   (parse-spans r #f '(codespan))
                   (for ([c (in-list (el-children r))])
                     (cond
                       [(eq? (el-type c) 'raw_text)
                        (define parts (for/list ([t (in-list (rb-split (el-value c) #px"(?<!\\\\)\\|" #:limit -1))])
                                        (regexp-replace* #px"\\\\\\|" t "|")))
                        (append-to-last! (car parts))
                        (set! cells (append (reverse (cdr parts)) cells))]
                       [else
                        (define ticks (regexp-match* #px"`+" (el-value c)))
                        (define delim (string-append (if (null? ticks) "" (argmax string-length ticks)) "`"))
                        (define sp (if (> (string-length delim) 1) " " ""))
                        (append-to-last! (string-append delim sp (el-value c) sp delim))]))]))
              (restore-env! env)
              (define cs0 (reverse cells))
              (define cs1 (if (and leading-pipe (pair? cs0) (string=? (rb-strip (car cs0)) "")) (cdr cs0) cs0))
              (define cs2 (if (and (pair? cs1) (string=? (rb-strip (last cs1)) "")) (drop-right cs1 1) cs1))
              (for ([ct (in-list cs2)])
                (define td (new-el 'td))
                (el-push! td (new-el 'raw_text (rb-strip ct)))
                (el-push! trow td))
              (set! columns (max columns (length cs2)))
              (set! rows (cons trow rows))
              (loop)]
             [else (void)])))
       (cond
         [(not (before-block-boundary?)) (set-sc-pos! src saved-pos) #f]
         [else
          (define env (save-env))
          (reset-env! #:src (make-scanner (sc-substring src orig-pos (sub1 (sc-pos src)))))
          (define r (new-el 'root))
          (parse-spans r #f '(codespan span_html))
          (restore-env! env)
          (define pipe-on-line
            (let loop ([cs (el-children r)] [pipe #f])
              (cond
                [(null? cs) pipe]
                [else
                 (define c (car cs))
                 (define v (el-value c))
                 (cond
                   [(not (string? v)) (loop (cdr cs) pipe)]
                   [else
                    (define lines (rb-split-lines v))
                    (cond
                      [(eq? (el-type c) 'codespan)
                       (cond [(or (> (length lines) 2) (and (= (length lines) 2) (not pipe))) pipe]
                             [(and (= (length lines) 2) pipe) (loop (cdr cs) #f)]
                             [else (loop (cdr cs) pipe)])]
                      [(and (> (length lines) 1) (not pipe)
                            (not (regexp-match? (rx-anchored TABLE_PIPE_LINE) (car lines))))
                       pipe]
                      [else
                       (loop (cdr cs)
                             (or (if (> (length lines) 1) #f pipe)
                                 (and (pair? lines) (regexp-match? (rx-unanchored TABLE_PIPE_LINE) (last lines)))))])])])))
          (cond
            [(not pipe-on-line) (set-sc-pos! src saved-pos) #f]
            [else
             (unless (null? rows) (add-container! (if has-footer 'tfoot 'tbody) #f))
             (cond
               [(not (for/or ([e (in-list (el-children table))]) (eq? (el-type e) 'tbody)))
                (set-sc-pos! src saved-pos) #f]
               [else
                (for* ([kind (in-list (el-children table))] [row (in-list (el-children kind))])
                  (for ([_ (in-range (- columns (length (el-children row))))]) (el-push! row (new-el 'td))))
                (define al (el-opt table 'alignment))
                (el-opt! table 'alignment
                         (if (> (length al) columns) (take al columns) (append al (make-list (- columns (length al)) 'default))))
                (el-push! tree table)
                #t])])])]))

  ;; ---- math.rb
  (define (parse-block-math)
    (cond
      [(not (after-block-boundary?)) #f]
      [(g 1) (when (g 3) (sc-scan src (make-rx "^" OPT_SPACE "\\\\"))) #f]
      [else
       (define saved (sc-pos src))
       (define data (rb-strip (g 2)))
       (set-sc-pos! src (+ (sc-pos src) (sc-matched-size src)))
       (cond [(before-block-boundary?)
              (el-push! tree (new-block-el 'math data '() (make-hasheq (list (cons 'category 'block)))))
              #t]
             [else (set-sc-pos! src saved) #f])]))
  (define (parse-inline-math)
    (define size (sc-matched-size src)) (define v (rb-strip (g 1)))
    (set-sc-pos! src (+ (sc-pos src) size))
    (el-push! tree (new-el 'math v '() (make-hasheq (list (cons 'category 'span))))))

  ;; ---- footnote.rb
  (define (parse-footnote-definition)
    (define size (sc-matched-size src))
    (define name (g 1)) (define body (g 2))
    (set-sc-pos! src (+ (sc-pos src) size))
    (define e (new-el 'footnote_def))
    (parse-blocks e (regexp-replace* (rx-unanchored INDENT) body ""))
    (el-push! tree (new-block-el 'eob 'footnote_def))
    (unless (hash-has-key? footnotes name) (set! footnote-order (append footnote-order (list name))))
    (define fd (make-hasheq))
    (hash-set! fd 'content e)
    (hash-set! fd 'eob (el-last-child tree))
    (hash-set! footnotes name fd)
    #t)
  (define (parse-footnote-marker)
    (define size (sc-matched-size src)) (define name (g 1)) (define matched (sc-matched src))
    (set-sc-pos! src (+ (sc-pos src) size))
    (define fd (hash-ref footnotes name #f))
    (cond
      [fd
       (when (hash-ref fd 'eob #f)
         (define eob (hash-ref fd 'eob))
         (update-attr-with-ial! eob (or (el-opt eob 'ial) (make-ial)))
         (hash-set! fd 'attr (el-attr eob))
         (hash-set! fd 'options (el-options eob))
         (hash-remove! fd 'eob))
       (define opts (hash-copy (hash-ref fd 'options)))
       (hash-set! opts 'name name)
       (define m (new-el 'footnote (hash-ref fd 'content) (hash-ref fd 'attr) opts))
       (hash-set! fd 'marker (append (hash-ref fd 'marker '()) (list m)))
       (el-push! tree m)]
      [else (add-text matched)]))

  ;; ---- link.rb
  (define (normalize-link-id id) (string-downcase (regexp-replace* #px"\\s+" id " ")))
  (define (parse-link-definition)
    (cond
      [(regexp-match? #px"[ \t]+[\"']" (or (g 3) "")) #f]
      [else
       (define size (sc-matched-size src))
       (define id (normalize-link-id (g 1))) (define url (or (g 2) (g 3))) (define title (g 5))
       (set-sc-pos! src (+ (sc-pos src) size))
       (el-push! tree (new-block-el 'eob 'link_def))
       (hash-set! link-defs id (list url title (el-last-child tree)))
       #t]))

  (define (add-link e href title [alt-text #f] [ial #f])
    (el-opt! e 'ial ial)
    (when ial (update-attr-with-ial! e ial))
    (cond [(eq? (el-type e) 'a) (attr-set! e "href" href)]
          [else (attr-set! e "src" href)
                (unless (attr-ref e "alt") (attr-set! e "alt" alt-text))
                (set-el-children! e '())])
    (when title (attr-set! e "title" title))
    (el-push! tree e))

  (define (emphasis-context t) (case (and t (el-type t)) [(em) 1] [(strong) 2] [else 0]))

  (define (parse-link)
    (define start-pos (sc-pos src))
    (define result (sc-scan src LINK_START))
    (define cur-pos (sc-pos src))
    (define saved-pos (sc-pos src))
    (define link-type (if (regexp-match? #px"^!" result) 'img 'a))
    (cond
      [(and (eq? link-type 'a)
            (or (memq (el-type tree) '(img a))
                (for/or ([t (in-list (stack-trees))]) (and t (memq (el-type t) '(img a))))))
       (add-text result)]
      [else
       (unless (eq? link-scan-failures-src src)
         (set! link-scan-failures-src src) (set! link-scan-failures (make-hash)))
       (define context (for/fold ([m (emphasis-context tree)]) ([t (in-list (stack-trees))]) (bitwise-ior m (emphasis-context t))))
       (define start-key (bitwise-ior (arithmetic-shift start-pos 2) context))
       (cond
         [(hash-ref link-scan-failures start-key #f)
          (when (memq (el-type tree) '(a img)) (sc-terminate! src))
          (add-text result)]
         [else
          (define e (new-el link-type))
          (define count 1)
          (define brackets '())
          (define found
            (parse-spans e LINK_BRACKET_STOP_RE
                         #:stop? (lambda ()
                                   (define closing (g 1))
                                   (set! count (+ count (if closing -1 1)))
                                   (define level (- count (for/sum ([c (in-list (el-children e))]) (if (eq? (el-type c) 'img) 1 0))))
                                   (set! brackets (cons (list (if (or closing (= (sc-matched-size src) 2)) #f (sc-pos src)) level) brackets))
                                   (= level 0))))
          (cond
            [(not found)
             (define levels (make-hash))
             (for ([b (in-list brackets)]) ; reverse_each over the Ruby array: newest first
               (define p (car b)) (define level (cadr b))
               (when (and p (not (hash-ref levels (sub1 level) #f)))
                 (hash-set! link-scan-failures (bitwise-ior (arithmetic-shift p 2) context) #t))
               (hash-set! levels level #t))
             (hash-set! link-scan-failures start-key #t)
             (set-sc-pos! src saved-pos)
             (when (memq (el-type tree) '(a img)) (sc-terminate! src))
             (add-text result)]
            [else
             (define alt-text (regexp-replace* (rx-unanchored ESCAPED_CHARS) (sc-substring src cur-pos (sc-pos src)) "\\1"))
             (sc-scan src LINK_BRACKET_STOP_RE)
             (cond
               [(or (sc-scan src LINK_INLINE_ID_RE) (not (sc-match? src (make-rx "\\("))))
                (define link-id (normalize-link-id (or (g 1) alt-text)))
                (cond
                  [(hash-ref link-defs link-id #f)
                   => (lambda (ld) (add-link e (car ld) (cadr ld) alt-text (and (caddr ld) (el-opt (caddr ld) 'ial))))]
                  [else (set-sc-pos! src saved-pos) (add-text result)])]
               [(sc-scan src (make-rx "\\(<(.*?)>"))
                (define url (g 1))
                (cond
                  [(sc-scan src (make-rx "\\)")) (add-link e url #f alt-text)]
                  [else (title-or-text e url alt-text saved-pos result)])]
               [else
                (define-values (url nr)
                  (let loop ([acc ""] [n 0])
                    (define temp (sc-scan-until src LINK_PAREN_STOP_RE))
                    (cond
                      [(not temp) (values acc n)]
                      [(g 2) (let ([n2 (sub1 n)]) (if (= n2 0) (values (string-append acc temp) 0) (loop (string-append acc temp) n2)))]
                      [(g 1) (loop (string-append acc temp) (add1 n))]
                      [else (values (string-append acc temp) n)])))
                (define u (rb-strip (if (>= (string-length url) 2) (substring url 1 (sub1 (string-length url))) "")))
                (if (= nr 0) (add-link e u #f alt-text) (title-or-text e u alt-text saved-pos result))])])])]))
  (define (title-or-text e url alt-text saved-pos result)
    (cond [(sc-scan src LINK_INLINE_TITLE_RE) (add-link e url (g 2) alt-text)]
          [else (set-sc-pos! src saved-pos) (add-text result)]))

  ;; ---- extensions.rb
  (define (parse-extension-start-tag type)
    (define saved (sc-pos src))
    (define size (sc-matched-size src))
    (define g1 (g 1)) (define g2 (g 2)) (define g3 (g 3)) (define g4 (g 4)) (define matched (sc-matched src))
    (set-sc-pos! src (+ (sc-pos src) size))
    (define (error-block)
      (set-sc-pos! src saved)
      (when (eq? type 'span) (add-text (sc-getch src)))
      #f)
    (cond
      [(or g4 (equal? matched "{:/}")) (error-block)]
      [else
       (define ext g1)
       (define opts (make-ial))
       (parse-attribute-list (or g2 "") opts)
       (define body
         (cond [g3 'none]
               [else
                (define stop-re (if (eq? type 'block) (EXT_BLOCK_STOP ext) (EXT_SPAN_STOP ext)))
                (define r (sc-scan-until src stop-re))
                (and r (let ([b (regexp-replace (rx-unanchored stop-re) r "")])
                         (if (eq? type 'block) (regexp-replace #px"\n$" b "") b)))]))
       (cond
         [(not body) (error-block)]
         [(handle-extension ext opts (and (string? body) body) type) #t]
         [else (error-block)])]))
  (define (handle-extension name opts body type)
    (case name
      [("comment") (when body (el-push! tree (new-el 'comment body '() (make-hasheq (list (cons 'category type)))))) #t]
      [("nomarkdown")
       (when body (el-push! tree (new-el 'raw body '() (make-hasheq (list (cons 'category type) (cons 'type (string-split (ial-ref opts "type" ""))))))))
       #t]
      [("options") (when (eq? type 'block) (el-push! tree (new-block-el 'eob 'extension))) #t]
      [else #f]))
  (define (parse-block-extensions)
    (cond
      [(sc-scan src ALD_START)
       (define id (g 1)) (define body (g 2))
       (parse-attribute-list body (hash-ref! alds id make-ial))
       (el-push! tree (new-block-el 'eob 'ald))
       #t]
      [(sc-match? src EXT_BLOCK_START) (parse-extension-start-tag 'block)]
      [(sc-scan src IAL_BLOCK_START)
       (define body (g 1))
       (define last-c (el-last-child tree))
       (cond
         [(and last-c (not (eq? (el-type last-c) 'blank))
               (or (not (eq? (el-type last-c) 'eob)) (memq (el-value last-c) '(link_def abbrev_def footnote_def))))
          (define ial (or (el-opt last-c 'ial) (let ([h (make-ial)]) (el-opt! last-c 'ial h) h)))
          (parse-attribute-list body ial)
          (unless (sc-match? src IAL_BLOCK_START) (el-push! tree (new-block-el 'eob 'ial)))]
         [else (unless block-ial (set! block-ial (make-ial))) (parse-attribute-list body block-ial)])
       #t]
      [else #f]))
  (define (parse-span-extensions)
    (cond
      [(sc-match? src EXT_SPAN_START) (parse-extension-start-tag 'span)]
      [(sc-match? src IAL_SPAN_START)
       (define last-c (el-last-child tree))
       (cond
         [(and last-c (not (eq? (el-type last-c) 'text)))
          (define body (g 1))
          (set-sc-pos! src (+ (sc-pos src) (sc-matched-size src)))
          (define a (make-ial))
          (parse-attribute-list body a)
          (update-ial-with-ial! (or (el-opt last-c 'ial) (let ([h (make-ial)]) (el-opt! last-c 'ial h) h)) a)
          (update-attr-with-ial! last-c a)]
         [else (add-text (sc-getch src))])]
      [else (add-text (sc-getch src))]))

  ;; ---- abbreviation.rb
  (define (parse-abbrev-definition)
    (define size (sc-matched-size src)) (define id (g 1)) (define text (rb-strip (g 2)))
    (set-sc-pos! src (+ (sc-pos src) size))
    (el-push! tree (new-block-el 'eob 'abbrev_def))
    (hash-set! (el-opt root 'abbrev_defs) id text)
    (hash-set! (el-opt root 'abbrev_attr) id (el-last-child tree))
    #t)

  ;; ---- html.rb (block and span HTML; parser/html.rb's Parser)
  (define (parse-html-attributes str in-html-tag)
    (for/fold ([attrs '()]) ([m (in-list (regexp-match* (rx-unanchored HTML_ATTRIBUTE_RE) str #:match-select values))])
      (define name (if in-html-tag (string-downcase (list-ref m 1)) (list-ref m 1)))
      (define v (or (list-ref m 2) (list-ref m 4) ""))
      (if (assoc name attrs)
          (for/list ([p (in-list attrs)]) (if (equal? (car p) name) (cons name v) p))
          (append attrs (list (cons name v))))))

  (define (handle-html-start-tag handler)
    (define name0 (g 1))
    (define name (if (html-element? (string-downcase name0)) (string-downcase name0) name0))
    (define closed0 (and (g 4) #t))
    (define attrs (parse-html-attributes (or (g 2) "") (html-element? name)))
    (define e (new-el 'html_element name attrs (make-hasheq (list (cons 'category 'block)))))
    (el-push! tree e)
    (define closed (or closed0 (and (member name HTML_ELEMENTS_WITHOUT_BODY) #t)))
    (cond
      [(member name '("script" "style")) (handle-raw-html-tag name) (handler e #f #f)]
      [else (handler e closed #t)]))

  (define (close-tag-rx name) (make-rx "<\\/" (regexp-quote name) "\\s*>"))
  (define (handle-raw-html-tag name)
    (define cur (sc-pos src))
    (cond
      [(sc-scan-until src (make-rx "(?i:(?=<\\/" (regexp-quote name) "\\s*>))"))
       (add-text (sc-substring src cur (sc-pos src)) (el-last-child tree) 'raw)
       (sc-scan src HTML_TAG_CLOSE_RE)]
      [else
       (add-text (sc-rest src) (el-last-child tree) 'raw)
       (sc-terminate! src)]))

  (define (parse-raw-html e handler)
    (set! stack-counter (add1 stack-counter))
    (set! stack (cons (vector tree) stack))
    (set! tree e)
    (let loop ()
      (unless (sc-eos? src)
        (define result (sc-scan-until src HTML_RAW_START))
        (cond
          [result
           (add-text result tree 'text)
           (cond
             [(and (sc-skip src COMMENT_OPEN) (let ([r (sc-exist? src COMMENT_CLOSE)]) (set-sc-pos! src (- (sc-pos src) 4)) r))
              (define r (sc-scan src HTML_COMMENT_RE))
              (el-push! tree (new-el 'xml_comment r '() (make-hasheq (list (cons 'category 'block)))))
              (loop)]
             [(and (sc-skip src PI_OPEN) (let ([r (sc-exist? src PI_CLOSE)]) (set-sc-pos! src (- (sc-pos src) 2)) r))
              (define r (sc-scan src HTML_INSTRUCTION_RE))
              (el-push! tree (new-el 'xml_pi r '() (make-hasheq (list (cons 'category 'block)))))
              (loop)]
             [(and (sc-skip src CDATA_OPEN) (let ([r (sc-exist? src CDATA_CLOSE)]) (set-sc-pos! src (- (sc-pos src) 9)) r))
              (sc-scan src HTML_CDATA_RE)
              (el-push! tree (new-el 'text (g 1) '() (make-hasheq (list (cons 'cdata #t)))))
              (loop)]
             [(sc-scan src HTML_TAG_RE) (handle-html-start-tag handler) (loop)]
             [(sc-scan src HTML_TAG_CLOSE_RE)
              (define n (g 1))
              (cond [(equal? (el-value tree) (if (html-element? (el-value tree)) (string-downcase n) n)) (void)]
                    [else (add-text (sc-matched src) tree 'text) (loop)])]
             [else (add-text (sc-getch src) tree 'text) (loop)])]
          [else (add-text (sc-rest src) tree 'text) (sc-terminate! src)])))
    (set! stack-counter (sub1 stack-counter))
    (set! tree (vector-ref (car stack) 0))
    (set! stack (cdr stack)))

  (define (handle-kramdown-html-tag e closed handle-body)
    (when block-ial (el-opt! e 'ial block-ial) (set! block-ial #f))
    (define cm0 (if (or (not (eq? (el-type tree) 'html_element)) (not (eq? (el-opt tree 'content_model) 'raw)))
                    'raw   ; parse_block_html is false
                    'raw))
    (define md (attr-remove! e "markdown"))
    (define val (and md (hash-ref HTML_MARKDOWN_ATTR_MAP md #f)))
    (define cm (if val (if (eq? val 'default) (html-content-model (el-value e)) val) cm0))
    (when (eq? cm 'block) (sc-scan src TRAILING_WHITESPACE))
    (el-opt! e 'content_model cm)
    (el-opt! e 'is_closed closed)
    (when (and (not closed) handle-body)
      (case cm
        [(block) (parse-blocks e)]
        [(span)
         (define cur (sc-pos src))
         (cond
           [(sc-scan-until src (make-rx "(?i:(?=<\\/" (regexp-quote (el-value e)) "\\s*>))"))
            (add-text (sc-substring src cur (sc-pos src)) e)
            (sc-scan src HTML_TAG_CLOSE_RE)]
           [else (add-text (sc-rest src) e) (sc-terminate! src)])]
        [else (parse-raw-html e handle-kramdown-html-tag)])
      (unless (and (eq? (el-type tree) 'html_element) (eq? (el-opt tree 'content_model) 'raw))
        (sc-scan src TRAILING_WHITESPACE))))

  (define (parse-block-html)
    (cond
      [(and (sc-skip src COMMENT_OPEN) (let ([r (sc-exist? src COMMENT_CLOSE)]) (set-sc-pos! src (- (sc-pos src) 4)) r))
       (define r (sc-scan src HTML_COMMENT_RE))
       (el-push! tree (new-el 'xml_comment r '() (make-hasheq (list (cons 'category 'block)))))
       (sc-scan src TRAILING_WHITESPACE)
       #t]
      [(and (sc-match? src HTML_BLOCK_TAG) (not (member (string-downcase (g 1)) HTML_SPAN_ELEMENTS)))
       (define size (sc-matched-size src))
       ;; the groups are the tag's: the position moves, the match data stays (as in Ruby)
       (set-sc-pos! src (+ (sc-pos src) size))
       (handle-html-start-tag handle-kramdown-html-tag)
       #t]
      [(and (sc-match? src HTML_BLOCK_CLOSE) (not (member (string-downcase (g 1)) HTML_SPAN_ELEMENTS)))
       (define name (string-downcase (g 1)))
       (cond [(and (eq? (el-type tree) 'html_element) (equal? (el-value tree) name))
              (set-sc-pos! src (+ (sc-pos src) (sc-matched-size src)))
              ((current-stop) 'found)]
             [else #f])]
      [else #f]))

  (define (parse-span-html)
    (cond
      [(and (sc-skip src COMMENT_OPEN) (let ([r (sc-exist? src COMMENT_CLOSE)]) (set-sc-pos! src (- (sc-pos src) 4)) r))
       (define r (sc-scan src HTML_COMMENT_RE))
       (el-push! tree (new-el 'xml_comment r '() (make-hasheq (list (cons 'category 'span)))))]
      [(and (sc-skip src CDATA_OPEN) (let ([r (sc-exist? src CDATA_CLOSE)]) (set-sc-pos! src (- (sc-pos src) 9)) r))
       (sc-scan src HTML_CDATA_RE)
       (add-text (escape-html (g 1)))]
      [(sc-scan src HTML_TAG_CLOSE_RE) => (lambda (r) (add-text r))]
      [(sc-scan src HTML_TAG_RE)
       => (lambda (result)
            (define name0 (g 1))
            (define tag-name (if (html-element? (string-downcase name0)) (string-downcase name0) name0))
            (define slash (g 4)) (define attr-str (g 2))
            (cond
              [(member tag-name HTML_BLOCK_ELEMENTS) (add-text result)]
              [else
               (define attrs0 (parse-html-attributes (or attr-str "") (html-element? tag-name)))
               (define attrs (for/list ([p (in-list attrs0)])
                               (cons (car p) (if (string=? (cdr p) "") "" (regexp-replace* #px"\n+" (cdr p) " ")))))
               (define do-parsing0 (not (or (eq? (html-content-model tag-name) 'raw) (eq? (el-opt tree 'content_model) 'raw))))
               (define md (let ([p (assoc "markdown" attrs)]) (and p (cdr p))))
               (define attrs2 (filter (lambda (p) (not (equal? (car p) "markdown"))) attrs))
               (define val (and md (hash-ref HTML_MARKDOWN_ATTR_MAP md #f)))
               (define do-parsing
                 (case val
                   [(span) #t]
                   [(default) (not (eq? (html-content-model tag-name) 'raw))]
                   [(raw) #f]
                   [else do-parsing0]))
               (define e (new-el 'html_element tag-name attrs2
                                 (make-hasheq (list (cons 'category 'span) (cons 'content_model (if do-parsing 'span 'raw))
                                                    (cons 'is_closed (and slash #t))))))
               (el-push! tree e)
               (define stop-re
                 (if (html-element? tag-name)
                     (make-rx "(?i:<\\/" (regexp-quote tag-name) "\\s*>)")
                     (make-rx "<\\/" (regexp-quote tag-name) "\\s*>")))
               (when (and (not slash) (not (member (el-value e) HTML_ELEMENTS_WITHOUT_BODY)))
                 (if (parse-spans e stop-re (if do-parsing #f '(span_html)))
                     (sc-scan src stop-re)
                     (begin (add-text (sc-rest src) e) (sc-terminate! src))))]))]
      [else (add-text (sc-getch src))]))

  ;; ---- escaped_chars.rb, html_entity.rb, line_break.rb, typographic_symbol.rb, autolink.rb
  (define (parse-escaped-chars)
    (define c (g 1))
    (set-sc-pos! src (+ (sc-pos src) (sc-matched-size src)))
    (add-text c))
  (define (parse-html-entity)
    (define size (sc-matched-size src)) (define matched (sc-matched src))
    (define g1 (g 1)) (define g2 (g 2)) (define g3 (g 3))
    (set-sc-pos! src (+ (sc-pos src) size))
    (define ent (cond [g1 (entity-by-name g1)]
                      [g2 (entity-by-code (string->number g2))]
                      [else (entity-by-code (string->number g3 16))]))
    (cond
      [ent (el-push! tree (new-el 'entity ent '() (make-hasheq (list (cons 'original matched)))))]
      [else (el-push! tree (new-el 'entity (entity-by-name "amp")))
            (add-text (substring matched 1))]))
  (define (parse-line-break)
    (set-sc-pos! src (+ (sc-pos src) (sc-matched-size src)))
    (el-push! tree (new-el 'br)))
  (define (parse-typographic-syms)
    (define m (sc-matched src))
    (set-sc-pos! src (+ (sc-pos src) (sc-matched-size src)))
    (define val (cdr (assoc m TYPOGRAPHIC_SYMS)))
    (cond
      [(symbol? val) (el-push! tree (new-el 'typographic_sym val))]
      [(equal? m "\\<<") (el-push! tree (new-el 'entity (entity-by-name "lt"))) (el-push! tree (new-el 'entity (entity-by-name "lt")))]
      [else (el-push! tree (new-el 'entity (entity-by-name "gt"))) (el-push! tree (new-el 'entity (entity-by-name "gt")))]))
  (define (parse-autolink)
    (define g1 (g 1)) (define g2 (g 2))
    (set-sc-pos! src (+ (sc-pos src) (sc-matched-size src)))
    (define href (if g2 g1 (string-append "mailto:" g1)))
    (define e (new-el 'a #f (list (cons "href" href))))
    (add-text (regexp-replace #px"^mailto:" g1 "") e)
    (el-push! tree e))

  ;; ---- codespan.rb
  (define (parse-codespan)
    (define result (sc-scan src CODESPAN_DELIMITER))
    (define simple (= (string-length result) 1))
    (define saved (sc-pos src))
    (define pre (sc-pre-match src))
    (cond
      [(and simple (or (regexp-match? #px"\\s\n?$" pre) (regexp-match? #px"^\n?$" pre))
            (sc-match? src (make-rx "\\s")))
       (add-text result)]
      [else
       (define scan-pattern (make-rx (regexp-quote result)))
       (define text (sc-scan-until src scan-pattern))
       (cond
         [text
          (define t0 (substring text 0 (- (string-length text) (string-length result))))
          (define t (if simple t0
                        (let* ([a (if (and (> (string-length t0) 0) (char=? (string-ref t0 0) #\space)) (substring t0 1) t0)]
                               [b (if (and (> (string-length a) 0) (char=? (string-ref a (sub1 (string-length a))) #\space)) (substring a 0 (sub1 (string-length a))) a)])
                          b)))
          (el-push! tree (new-el 'codespan t '() (make-hasheq (list (cons 'codespan_delimiter result)))))]
         [else (set-sc-pos! src saved) (add-text result)])]))

  ;; ---- emphasis.rb
  (define (parse-emphasis)
    (define saved (sc-pos src))
    (define result (sc-scan src EMPHASIS_START))
    (define element (if (= (string-length result) 2) 'strong 'em))
    (define type (substring result 0 1))
    (define pre (sc-pre-match src))
    (cond
      [(or (and (equal? type "_")
                (regexp-match? #px"(?:\\p{L}|\\p{N})-?(?:\\p{L}|\\p{N})*_*$" (substring pre (max 0 (- (string-length pre) 50)))))
           (sc-match? src (make-rx "\\s"))
           (eq? (el-type tree) element)
           (for/or ([t (in-list (stack-trees))]) (and t (eq? (el-type t) element))))
       (add-text result)]
      [else
       (define (sub-parse delim elem)
         (define e (new-el elem))
         (define stop-re (make-rx (regexp-quote delim)))
         (define found
           (parse-spans e stop-re
                        #:stop? (lambda ()
                                  (define pm (sc-pre-match src))
                                  (and (not (and (> (string-length pm) 0) (char-whitespace?* (string-ref pm (sub1 (string-length pm))))))
                                       (or (not (eq? elem 'em))
                                           (not (sc-match? src (make-rx (regexp-quote (string-append delim delim)) "(?!" (regexp-quote delim) ")"))))
                                       (or (not (equal? type "_"))
                                           (not (sc-match? src (make-rx (regexp-quote delim) "(?:\\p{L}|\\p{N})"))))
                                       (pair? (el-children e))))))
         (values found e stop-re))
       (define-values (found e stop-re)
         (let-values ([(f e s) (sub-parse result element)])
           (if (and (not f) (eq? element 'strong) (not (eq? (el-type tree) 'em)))
               (begin (set-sc-pos! src (add1 saved)) (sub-parse type 'em))
               (values f e s))))
       (cond
         [found (el-opt! e 'char type) (sc-scan src stop-re) (el-push! tree e)]
         [else (set-sc-pos! src (+ saved (string-length result))) (add-text result)])]))

  ;; ---- smart_quotes.rb
  (define (parse-smart-quotes)
    (define rule (for/first ([r (in-list SQ_RULES)] #:when (sc-scan src (car r))) r))
    (for ([subst (in-list (cdr rule))])
      (cond
        [(integer? subst) (add-text (or (g subst) ""))]
        [else
         (define s (symbol->string subst))
         (define idx (or (string->number (substring s (sub1 (string-length s)))) 0))
         (define q (g idx))
         (define val (case subst
                       [(rquote1 rquote2) (if (equal? q "\"") 'rdquo (if (equal? q "'") 'rsquo subst))]
                       [(lquote1 lquote2) (if (equal? q "\"") 'ldquo (if (equal? q "'") 'lsquo subst))]
                       [else subst]))
         (el-push! tree (new-el 'smart_quote val))])))

  ;; ---- gfm.rb: strikethrough
  (define (parse-strikethrough-gfm)
    (define matched (sc-matched src))
    (set-sc-pos! src (+ (sc-pos src) (sc-matched-size src)))
    (define e (new-el 'html_element "del" '() (make-hasheq (list (cons 'category 'span)))))
    (el-push! tree e)
    (define env (save-env))
    (reset-env! #:src (make-scanner (substring matched 2 (- (string-length matched) 2))) #:text-type 'text)
    (parse-spans e)
    (restore-env! env))

  ;; ---- gfm.rb: update_raw_text, update_elements, generate_gfm_header_id
  (define (update-raw-text! item)
    (define out (open-output-string))
    (let walk ([c item])
      (case (el-type c)
        [(text codespan math) (write-string (el-value c) out)]
        [(entity) (write-string (or (entity-char (el-value c)) "") out)]
        [(smart_quote) (write-string (or (entity-char (entity-by-name (symbol->string (el-value c)))) "") out)]
        [(typographic_sym)
         (write-string (case (el-value c)
                         [(laquo_space) "\u00AB\u00A0"]
                         [(raquo_space) "\u00A0\u00BB"]
                         [else (or (entity-char (entity-by-name (symbol->string (el-value c)))) "")])
                       out)]
        [else (for ([x (in-list (el-children c))]) (walk x))]))
    (el-opt! item 'raw_text (get-output-string out)))

  (define (generate-gfm-header-id text)
    (define kept (list->string (for/list ([c (in-string (string-downcase text))]
                                          #:when (or (word-char? c) (memv c '(#\- #\space #\tab))))
                                 c)))
    (define result (regexp-replace* #px"[ \t]" kept "-"))
    (define n (add1 (hash-ref id-counter result -1)))
    (hash-set! id-counter result n)
    (if (> n 0) (format "~a-~a" result n) result))

  (define (update-elements! e)
    (set-el-children!
     e
     (append*
      (for/list ([child (in-list (el-children e))])
        (cond
          [(and (eq? (el-type child) 'text) (string-contains? (el-value child) "\\\n"))
           (update-text-type e child)]
          [(eq? (el-type child) 'html_element) (list child)]
          [(and (eq? (el-type child) 'header) (not (attr-has? child "id")))
           (attr-set! child "id" (generate-gfm-header-id (el-opt child 'raw_text)))
           (list child)]
          [else (update-elements! child) (list child)])))))
  (define (update-text-type e child)
    (define lines (string-split (el-value child) "\\\n" #:trim? #f))
    (define omit-trailing-br (and (string=? (last lines) "") (eq? (element-category e) 'block)
                                  (eq? (last (el-children e)) child)))
    (define n (length lines))
    (append*
     (for/list ([line (in-list lines)] [i (in-naturals)])
       (append (list (new-el 'text (if (> i 0) (string-append "\n" line) line)))
               (if (or (< i (- n 2)) (and (= i (- n 2)) (not omit-trailing-br))) (list (new-el 'br)) '())))))

  ;; ---- abbreviations (abbreviation.rb: replace_abbreviations)
  (define (replace-abbreviations! e [regexps #f])
    (define defs (el-opt root 'abbrev_defs))
    (unless (zero? (hash-count defs))
      (define rs
        (or regexps
            (let* ([sorted (sort (hash-keys defs) > #:key string-length)]
                   [union (string-join (for/list ([k (in-list sorted)])
                                         (regexp-replace* #px"\\\\ " (regexp-quote* k) (lambda (_) "(?:[\t\r\n\f\v]|\\p{Z})+")))
                                       "|")])
              (list (make-rx union) (make-rx "(?=(?:\\W|^)(?:" union ")(?!\\w))")))))
      (set-el-children!
       e
       (append*
        (for/list ([child (in-list (el-children e))])
          (cond
            [(and (eq? (el-type child) 'text) (not (eq? (el-opt e 'content_model) 'raw)))
             (cond
               [(regexp-match? (rx-unanchored (car rs)) (el-value child))
                (define s (make-scanner (el-value child)))
                (let loop ([acc '()])
                  (define temp (sc-scan-until s (cadr rs)))
                  (cond
                    [temp
                     (define abbr (sc-scan s (car rs)))
                     (define-values (t a)
                       (if abbr (values temp abbr)
                           (let ([w (or (sc-scan s (make-rx "\\W|^")) "")])
                             (values (string-append temp w) (sc-scan s (car rs))))))
                     (loop (list* (new-el 'abbreviation a) (new-el 'text t) acc))]
                    [else (reverse (cons (new-el 'text (sc-rest s)) acc))]))]
               [else (list child)])]
            [else (replace-abbreviations! child rs) (list child)]))))))

  ;; ---- parse
  (define text (let* ([s (regexp-replace* #px"\r\n?" source "\n")]
                      [s (if (and (> (string-length s) 0) (char=? (string-ref s (sub1 (string-length s))) #\newline))
                             (substring s 0 (sub1 (string-length s))) s)])
                 (string-append s "\n")))
  (reset-env!)
  (parse-blocks root text)
  (update-tree! root)
  ;; correct_abbreviations_attributes
  (define aattr (el-opt root 'abbrev_attr))
  (for ([k (in-list (hash-keys aattr))]) (hash-set! aattr k (el-attr (hash-ref aattr k))))
  (replace-abbreviations! root)
  (for ([name (in-list footnote-order)])
    (define fd (hash-ref footnotes name))
    (update-tree! (hash-ref fd 'content))
    (replace-abbreviations! (hash-ref fd 'content)))
  (el-opt! root 'footnote_count (for/sum ([n (in-list footnote-order)]) (if (hash-ref (hash-ref footnotes n) 'marker #f) 1 0)))
  (update-elements! root)
  root)

;; may-start? : Scanner symbol -> boolean   #f only when the parser's start regexp cannot match: a
;; setext header needs its next line to begin with - or =, a table a | on its line (both regexps
;; read the line with .*, which a long line of HTML makes slow)
(define (may-start? s name)
  (case name
    [(setext_header)
     (define b (scanner-bytes s))
     (define nl (for/first ([i (in-range (scanner-pos s) (bytes-length b))] #:when (= (bytes-ref b i) 10)) i))
     (and nl (< (add1 nl) (bytes-length b)) (memv (bytes-ref b (add1 nl)) '(45 61)) #t)]
    [(table)
     (define b (scanner-bytes s))
     (for/or ([i (in-range (scanner-pos s) (bytes-length b))]) #:break (= (bytes-ref b i) 10) (= (bytes-ref b i) 124))]
    [else #t]))

;; the stop continuation of the innermost parse_blocks (Ruby's catch(:stop_block_parsing))
(define current-stop (make-parameter (lambda (v) (void))))

;; An ial is a mutable hash of string keys to strings (and 'refs to a list of names) whose
;; string keys keep the order they were first set in, as a Ruby Hash does.
;; An Ial is an inline attribute list: attributes in the order first set (an association list of
;; string to string) and the references to attribute list definitions (#f when none were named).
(struct ial (attrs refs) #:mutable)
(define (make-ial) (ial '() #f))
(define (ial-ref i k [d #f]) (let ([p (assoc k (ial-attrs i))]) (if p (cdr p) d)))
(define (ial-set! i k v)
  (set-ial-attrs! i (if (assoc k (ial-attrs i))
                        (for/list ([p (in-list (ial-attrs i))]) (if (equal? (car p) k) (cons k v) p))
                        (append (ial-attrs i) (list (cons k v))))))
(define (ial-add-refs! i rs) (set-ial-refs! i (append (or (ial-refs i) '()) rs)))

(define (char-whitespace?* c) (memv c '(#\space #\tab #\newline #\return #\page #\vtab)))
(define (word-char? c)
  (or (char-alphabetic? c)
      (memq (char-general-category c) '(lu ll lt lm lo mn mc me nd pc))))
(define (escape-html s)
  (regexp-replace* #px"[<>&]" s (lambda (m) (case m [("<") "&lt;"] [(">") "&gt;"] [else "&amp;"]))))
(define (regexp-quote* s)
  (apply string-append (for/list ([c (in-string s)])
                         (if (memv c '(#\\ #\. #\* #\+ #\? #\( #\) #\[ #\] #\{ #\} #\| #\^ #\$ #\space))
                             (string #\\ c) (string c)))))
(define (append-last vals s) (append (drop-right vals 1) (list (string-append (last vals) s))))

(module+ test
  (require rackunit)
  (define (shape e) (cons (el-type e) (map shape (el-children e))))
  (check-equal? (shape (parse-markdown "# A\n\n* b\n* c\n"))
                '(root (header (text)) (blank) (ul (li (p (text))) (li (p (text))))))
  (check-equal? (attr-ref (car (el-children (parse-markdown "### Généré & ok\n"))) "id") "généré--ok")
  (check-equal? (shape (parse-markdown "<div markdown=\"1\">\n*x*\n</div>\n"))
                '(root (html_element (p (em (text)))))))
