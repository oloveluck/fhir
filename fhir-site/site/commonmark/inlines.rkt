#lang racket/base
;;; inlines.rkt — commonmark-java's inline parser (internal/InlineParserImpl, the inline content
;;; parsers of internal/inline, delimiter and bracket processing, emphasis) and its link scanning
;;; (internal/util/LinkScanner), in Racket.
;;;
;;; Part of a port of commonmark-java 0.21.0 (github.com/commonmark/commonmark-java, tag
;;; commonmark-parent-0.21.0). Copyright (c) 2015, Atlassian Pty Ltd. All rights reserved.
;;; BSD 2-Clause licence: LICENSE-commonmark-java.txt beside this file.
;;;
;;; Data:
;;;   Definitions are a (string -> (cons destination title|#f) | #f): a link reference's target by
;;;   its label (LinkReferenceDefinitions.get).
;;;   A Delimiter is a run of * or _ (internal/Delimiter): its text nodes, still to be used, and
;;;   whether it can open or close emphasis, in a doubly linked list.
;;;   A Bracket is an unclosed [ or ![ (internal/Bracket).

(require racket/list racket/string "node.rkt" "text.rkt")

(provide parse-inlines scan-link-label-content scan-link-destination scan-link-title-content)

(struct delim ([characters #:mutable] char can-open? can-close? original-length
               [previous #:mutable] [next #:mutable]))
(struct bracket (node marker-position content-position image? previous previous-delimiter
                      [allowed? #:mutable] [bracket-after? #:mutable]))

;; An InlineState is the parser's state for one block's text.
(struct state (sc spans? definitions [trailing-spaces #:mutable] [last-delimiter #:mutable]
                  [last-bracket #:mutable]))

(define special-chars (string #\* #\_ #\\ #\` #\& #\< #\[ #\] #\! #\newline))
(define (special? c) (for/or ([s (in-string special-chars)]) (char=? s c)))

;; parse-inlines : SourceLines Node Definitions boolean -> void   InlineParserImpl.parse: the
;; inline content of the lines appended to block
(define (parse-inlines lines block definitions)
  (define st (state (make-scanner lines) (pair? (lines-spans lines)) definitions 0 #f #f))
  (let loop ()
    (define nodes (parse-inline st))
    (when nodes
      (for ([n (in-list nodes)]) (append-child! block n))
      (loop)))
  (process-delimiters! st #f)
  (merge-child-text-nodes! block))

(define (text-node lines)
  (define t (make-node 'text 'literal (lines-content lines)))
  (set-node-spans! t (lines-spans lines))
  t)

;; parse-inline : InlineState -> (listof Node) | #f
(define (parse-inline st)
  (define sc (state-sc st))
  (define c (sc-peek sc))
  (case c
    [(#\[) (list (parse-open-bracket st))]
    [(#\!) (list (parse-bang st))]
    [(#\]) (list (parse-close-bracket st))]
    [(#\newline) (list (parse-line-break st))]
    [(#\nul) #f]
    [else
     (cond
       [(not (special? c)) (list (parse-text st))]
       [else
        (define parsers
          (case c
            [(#\\) (list try-backslash)]
            [(#\`) (list try-backticks)]
            [(#\&) (list try-entity)]
            [(#\<) (list try-autolink try-html-inline)]
            [else '()]))
        (define pos (sc-position sc))
        (define parsed
          (for/or ([p (in-list parsers)])
            (define r (p sc))
            (cond [r (define n (car r))
                     (sc-set-position! sc (cdr r))
                     (when (and (state-spans? st) (null? (node-spans n)))
                       (set-node-spans! n (lines-spans (sc-source sc pos (sc-position sc)))))
                     (list n)]
                  [else (sc-set-position! sc pos) #f])))
        (or parsed
            (and (memv c '(#\* #\_)) (parse-delimiters st c))
            (list (parse-text st)))])]))

;; parse-delimiters : InlineState char -> (listof Node) | #f
(define (parse-delimiters st c)
  (define res (scan-delimiters st c))
  (and res
       (let* ([chars (car res)]
              [d (delim chars c (cadr res) (caddr res) (length chars) (state-last-delimiter st) #f)])
         (set-state-last-delimiter! st d)
         (when (delim-previous d) (set-delim-next! (delim-previous d) d))
         chars)))

(define (parse-open-bracket st)
  (define sc (state-sc st))
  (define start (sc-position sc))
  (sc-next! sc)
  (define content (sc-position sc))
  (define n (text-node (sc-source sc start content)))
  (add-bracket! st (bracket n start content #f (state-last-bracket st) (state-last-delimiter st) #t #f))
  n)

(define (parse-bang st)
  (define sc (state-sc st))
  (define start (sc-position sc))
  (sc-next! sc)
  (cond [(sc-next-char! sc #\[)
         (define content (sc-position sc))
         (define n (text-node (sc-source sc start content)))
         (add-bracket! st (bracket n start content #t (state-last-bracket st) (state-last-delimiter st) #t #f))
         n]
        [else (text-node (sc-source sc start (sc-position sc)))]))

(define (add-bracket! st b)
  (when (state-last-bracket st) (set-bracket-bracket-after?! (state-last-bracket st) #t))
  (set-state-last-bracket! st b))
(define (remove-last-bracket! st) (set-state-last-bracket! st (bracket-previous (state-last-bracket st))))

;; parse-close-bracket : InlineState -> Node
(define (parse-close-bracket st)
  (define sc (state-sc st))
  (define before-close (sc-position sc))
  (sc-next! sc)
  (define after-close (sc-position sc))
  (define opener (state-last-bracket st))
  (cond
    [(not opener) (text-node (sc-source sc before-close after-close))]
    [(not (bracket-allowed? opener))
     (remove-last-bracket! st)
     (text-node (sc-source sc before-close after-close))]
    [else
     (define dest #f)
     (define title #f)
     (when (sc-next-char! sc #\()
       (sc-whitespace! sc)
       (set! dest (parse-link-destination sc))
       (cond
         [(not dest) (sc-set-position! sc after-close)]
         [else
          (when (>= (sc-whitespace! sc) 1)
            (set! title (parse-link-title sc))
            (sc-whitespace! sc))
          (unless (sc-next-char! sc #\))
            (sc-set-position! sc after-close)
            (set! dest #f)
            (set! title #f))]))
     (unless dest
       (define ref (parse-link-label sc))
       (unless ref (sc-set-position! sc after-close))
       (when (and (or (not ref) (string=? ref "")) (not (bracket-bracket-after? opener)))
         (set! ref (lines-content (sc-source sc (bracket-content-position opener) before-close))))
       (when ref
         (define d ((state-definitions st) ref))
         (when d (set! dest (car d)) (set! title (cdr d)))))
     (cond
       [dest
        (define link (make-node (if (bracket-image? opener) 'image 'link) 'destination dest 'title title))
        (let loop ([n (node-next (bracket-node opener))])
          (when n (let ([next (node-next n)]) (append-child! link n) (loop next))))
        (when (state-spans? st)
          (set-node-spans! link (lines-spans (sc-source sc (bracket-marker-position opener) (sc-position sc)))))
        (process-delimiters! st (bracket-previous-delimiter opener))
        (merge-child-text-nodes! link)
        (unlink! (bracket-node opener))
        (remove-last-bracket! st)
        (unless (bracket-image? opener)
          (let loop ([b (state-last-bracket st)])
            (when b
              (unless (bracket-image? b) (set-bracket-allowed?! b #f))
              (loop (bracket-previous b)))))
        link]
       [else
        (remove-last-bracket! st)
        (sc-set-position! sc after-close)
        (text-node (sc-source sc before-close after-close))])]))

;; parse-link-destination : Scanner -> string | #f
(define (parse-link-destination sc)
  (define delimiter (sc-peek sc))
  (define start (sc-position sc))
  (and (scan-link-destination sc)
       (let ([raw (lines-content (sc-source sc start (sc-position sc)))])
         (unescape-string (if (char=? delimiter #\<) (substring raw 1 (sub1 (string-length raw))) raw)))))

(define (parse-link-title sc)
  (define start (sc-position sc))
  (and (scan-link-title sc)
       (let ([raw (lines-content (sc-source sc start (sc-position sc)))])
         (unescape-string (substring raw 1 (sub1 (string-length raw)))))))

;; parse-link-label : Scanner -> string | #f
(define (parse-link-label sc)
  (and (sc-next-char! sc #\[)
       (let ([start (sc-position sc)])
         (and (scan-link-label-content sc)
              (let ([end (sc-position sc)])
                (and (sc-next-char! sc #\])
                     (let ([content (lines-content (sc-source sc start end))])
                       (and (<= (string-length content) 999) content))))))))

(define (parse-line-break st)
  (sc-next! (state-sc st))
  (if (>= (state-trailing-spaces st) 2) (make-node 'hard-line-break) (make-node 'soft-line-break)))

;; parse-text : InlineState -> Node
(define (parse-text st)
  (define sc (state-sc st))
  (define start (sc-position sc))
  (sc-next! sc)
  (define c (let loop () (define c (sc-peek sc)) (if (or (char=? c #\nul) (special? c)) c (begin (sc-next! sc) (loop)))))
  (define source (sc-source sc start (sc-position sc)))
  (define content (lines-content source))
  (define text
    (cond [(char=? c #\newline)
           (define end (add1 (skip-char-backwards #\space content (sub1 (string-length content)) 0)))
           (set-state-trailing-spaces! st (- (string-length content) end))
           (substring content 0 end)]
          [(char=? c #\nul)
           (substring content 0 (add1 (skip-space-tab-backwards content (sub1 (string-length content)) 0)))]
          [else content]))
  (define t (make-node 'text 'literal text))
  (set-node-spans! t (lines-spans source))
  t)

;; scan-delimiters : InlineState char -> (list (listof Node) can-open can-close) | #f
(define (scan-delimiters st c)
  (define sc (state-sc st))
  (define before (sc-peek-previous sc))
  (define start (sc-position sc))
  (sc-match-multiple! sc c)
  (sc-set-position! sc start)
  (define chars
    (let loop ([before-pos start] [acc '()])
      (if (sc-next-char! sc c)
          (loop (sc-position sc) (cons (text-node (sc-source sc before-pos (sc-position sc))) acc))
          (reverse acc))))
  (define after (sc-peek sc))
  (define before-punct (or (char=? before #\nul) (punctuation-char? before)))
  (define before-ws (or (char=? before #\nul) (whitespace-char? before)))
  (define after-punct (or (char=? after #\nul) (punctuation-char? after)))
  (define after-ws (or (char=? after #\nul) (whitespace-char? after)))
  (define left (and (not after-ws) (or (not after-punct) before-ws before-punct)))
  (define right (and (not before-ws) (or (not before-punct) after-ws after-punct)))
  (if (char=? c #\_)
      (list chars (and left (or (not right) before-punct)) (and right (or (not left) after-punct)))
      (list chars left right)))

;; process-delimiters! : InlineState Delimiter|#f -> void
(define (process-delimiters! st stack-bottom)
  (define openers-bottom (make-hasheqv))
  (define closer
    (let loop ([c (state-last-delimiter st)])
      (if (and c (not (eq? (delim-previous c) stack-bottom))) (loop (delim-previous c)) c)))
  (let loop ([closer closer])
    (when closer
      (define c (delim-char closer))
      (cond
        [(not (delim-can-close? closer)) (loop (delim-next closer))]
        [else
         (define-values (opener used potential?)
           (let find ([opener (delim-previous closer)] [potential? #f])
             (cond
               [(or (not opener) (eq? opener stack-bottom) (eq? opener (hash-ref openers-bottom c #f)))
                (values #f 0 potential?)]
               [(and (delim-can-open? opener) (char=? (delim-char opener) c))
                (define used (emphasis-process! opener closer))
                (if (> used 0) (values opener used #t) (find (delim-previous opener) #t))]
               [else (find (delim-previous opener) potential?)])))
         (cond
           [(not opener)
            (unless potential?
              (hash-set! openers-bottom c (delim-previous closer))
              (unless (delim-can-open? closer) (remove-delimiter! st closer)))
            (loop (delim-next closer))]
           [else
            (for ([_ (in-range used)])
              (define cs (delim-characters opener))
              (unlink! (last cs))
              (set-delim-characters! opener (drop-right cs 1)))
            (for ([_ (in-range used)])
              (define cs (delim-characters closer))
              (unlink! (car cs))
              (set-delim-characters! closer (cdr cs)))
            (let between ([d (delim-previous closer)])
              (when (and d (not (eq? d opener)))
                (define p (delim-previous d))
                (remove-delimiter! st d)
                (between p)))
            (when (null? (delim-characters opener)) (remove-delimiter! st opener))
            (cond [(null? (delim-characters closer))
                   (define next (delim-next closer))
                   (remove-delimiter! st closer)
                   (loop next)]
                  [else (loop closer)])])])))
  (let loop ()
    (define d (state-last-delimiter st))
    (when (and d (not (eq? d stack-bottom)))
      (remove-delimiter! st d)
      (loop))))

(define (remove-delimiter! st d)
  (when (delim-previous d) (set-delim-next! (delim-previous d) (delim-next d)))
  (if (delim-next d)
      (set-delim-previous! (delim-next d) (delim-previous d))
      (set-state-last-delimiter! st (delim-previous d))))

;; emphasis-process! : Delimiter Delimiter -> natural   EmphasisDelimiterProcessor.process
(define (emphasis-process! opening closing)
  (cond
    [(and (or (delim-can-close? opening) (delim-can-open? closing))
          (not (zero? (modulo (delim-original-length closing) 3)))
          (zero? (modulo (+ (delim-original-length opening) (delim-original-length closing)) 3)))
     0]
    [else
     (define strong? (and (>= (length (delim-characters opening)) 2) (>= (length (delim-characters closing)) 2)))
     (define used (if strong? 2 1))
     (define c (string (delim-char opening)))
     (define emphasis (if strong? (make-node 'strong-emphasis 'delimiter (string-append c c))
                          (make-node 'emphasis 'delimiter c)))
     (define opener (last (delim-characters opening)))
     (define closer-node (car (delim-characters closing)))
     (define spans (for/fold ([s '()]) ([n (in-list (take-right (delim-characters opening) used))]) (add-all-spans s (node-spans n))))
     (define spans*
       (let loop ([n (node-next opener)] [s spans])
         (if (and n (not (eq? n closer-node)))
             (let ([next (node-next n)]) (append-child! emphasis n) (loop next (add-all-spans s (node-spans n))))
             s)))
     (set-node-spans! emphasis (for/fold ([s spans*]) ([n (in-list (take (delim-characters closing) used))]) (add-all-spans s (node-spans n))))
     (insert-after! opener emphasis)
     used]))

;; merge-child-text-nodes! : Node -> void   adjacent text nodes joined, at every depth
(define (merge-child-text-nodes! n)
  (when (node-first n)
    (let loop ([x (node-first n)] [first #f] [last #f])
      (cond
        [(not x) (merge-if-needed! first last)]
        [(eq? (node-kind x) 'text)
         (define next (node-next x))
         (loop next (or first x) x)]
        [else
         (merge-if-needed! first last)
         (merge-child-text-nodes! x)
         (loop (node-next x) #f #f)]))))

(define (merge-if-needed! first last)
  (when (and first last (not (eq? first last)))
    (define stop (node-next last))
    (let loop ([x (node-next first)] [parts (list (node-literal first))] [spans (node-spans first)])
      (cond
        [(eq? x stop)
         (prop! first 'literal (apply string-append (reverse parts)))
         (set-node-spans! first spans)]
        [else
         (define next (node-next x))
         (unlink! x)
         (loop next (cons (node-literal x) parts) (add-all-spans spans (node-spans x)))]))))

;; ---------------------------------------------------------------------------------------------
;; inline content parsers: Scanner -> (cons Node Position) | #f   (the scanner at the first char)

(define (try-backslash sc)
  (sc-next! sc)
  (define next (sc-peek sc))
  (cond [(char=? next #\newline) (sc-next! sc) (cons (make-node 'hard-line-break) (sc-position sc))]
        [(escapable? next) (sc-next! sc) (cons (make-node 'text 'literal (string next)) (sc-position sc))]
        [else (cons (make-node 'text 'literal "\\") (sc-position sc))]))

(define (try-backticks sc)
  (define start (sc-position sc))
  (define opening (sc-match-multiple! sc #\`))
  (define after-opening (sc-position sc))
  (let loop ()
    (cond
      [(> (sc-find-char! sc #\`) 0)
       (define before-closing (sc-position sc))
       (define count (sc-match-multiple! sc #\`))
       (cond
         [(= count opening)
          (define content (string-replace (lines-content (sc-source sc after-opening before-closing)) "\n" " "))
          (define literal
            (if (and (>= (string-length content) 3) (char=? (string-ref content 0) #\space)
                     (char=? (string-ref content (sub1 (string-length content))) #\space)
                     (has-non-space? content))
                (substring content 1 (sub1 (string-length content)))
                content))
          (cons (make-node 'code 'literal literal) (sc-position sc))]
         [else (loop)])]
      [else (cons (make-node 'text 'literal (lines-content (sc-source sc start after-opening))) after-opening)])))

(define (hex? c) (or (char<=? #\0 c #\9) (char<=? #\a c #\f) (char<=? #\A c #\F)))
(define (dec? c) (char<=? #\0 c #\9))
(define (ascii-letter? c) (or (char<=? #\a c #\z) (char<=? #\A c #\Z)))

(define (try-entity sc)
  (define start (sc-position sc))
  (sc-next! sc)
  (define c (sc-peek sc))
  (define (entity) (cons (make-node 'text 'literal (entity->string (lines-content (sc-source sc start (sc-position sc)))))
                         (sc-position sc)))
  (cond
    [(char=? c #\#)
     (sc-next! sc)
     (cond [(or (sc-next-char! sc #\x) (sc-next-char! sc #\X))
            (define digits (sc-match! sc hex?))
            (and (<= 1 digits 6) (sc-next-char! sc #\;) (entity))]
           [else
            (define digits (sc-match! sc dec?))
            (and (<= 1 digits 7) (sc-next-char! sc #\;) (entity))])]
    [(ascii-letter? c)
     (sc-match! sc (lambda (c) (or (ascii-letter? c) (dec? c))))
     (and (sc-next-char! sc #\;) (entity))]
    [else #f]))

(define uri-rx #px"^[a-zA-Z][a-zA-Z0-9.+-]{1,31}:[^<>\u0000- ]*$")
(define email-rx #px"^([a-zA-Z0-9.!#$%&'*+/=?^_`{|}~-]+@[a-zA-Z0-9](?:[a-zA-Z0-9-]{0,61}[a-zA-Z0-9])?(?:\\.[a-zA-Z0-9](?:[a-zA-Z0-9-]{0,61}[a-zA-Z0-9])?)*)$")

(define (try-autolink sc)
  (sc-next! sc)
  (define text-start (sc-position sc))
  (and (> (sc-find-char! sc #\>) 0)
       (let* ([source (sc-source sc text-start (sc-position sc))]
              [content (lines-content source)])
         (sc-next! sc)
         (define dest (cond [(regexp-match? uri-rx content) content]
                            [(regexp-match? email-rx content) (string-append "mailto:" content)]
                            [else #f]))
         (and dest
              (let ([link (make-node 'link 'destination dest 'title #f)]
                    [t (make-node 'text 'literal content)])
                (set-node-spans! t (lines-spans source))
                (append-child! link t)
                (cons link (sc-position sc)))))))

(define (tag-name-continue? c) (or (ascii-letter? c) (dec? c) (char=? c #\-)))
(define (attribute-start? c) (or (ascii-letter? c) (char=? c #\_) (char=? c #\:)))
(define (attribute-continue? c) (or (attribute-start? c) (dec? c) (char=? c #\.) (char=? c #\-)))
(define (attribute-value-end? c) (and (memv c '(#\space #\tab #\newline #\vtab #\page #\return #\" #\' #\= #\< #\> #\`)) #t))

(define (try-html-inline sc)
  (define start (sc-position sc))
  (sc-next! sc)
  (define c (sc-peek sc))
  (define ok?
    (cond [(ascii-letter? c) (try-open-tag sc)]
          [(char=? c #\/) (try-closing-tag sc)]
          [(char=? c #\?) (try-processing-instruction sc)]
          [(char=? c #\!)
           (sc-next! sc)
           (define c2 (sc-peek sc))
           (cond [(char=? c2 #\-) (try-comment sc)]
                 [(char=? c2 #\[) (try-cdata sc)]
                 [(ascii-letter? c2) (try-declaration sc)]
                 [else #f])]
          [else #f]))
  (and ok? (cons (make-node 'html-inline 'literal (lines-content (sc-source sc start (sc-position sc)))) (sc-position sc))))

(define (try-open-tag sc)
  (sc-next! sc)
  (sc-match! sc tag-name-continue?)
  (let loop ([ws? (>= (sc-whitespace! sc) 1)])
    (cond
      [(and ws? (>= (sc-match! sc attribute-start?) 1))
       (sc-match! sc attribute-continue?)
       (define ws2? (>= (sc-whitespace! sc) 1))
       (cond
         [(sc-next-char! sc #\=)
          (sc-whitespace! sc)
          (define v (sc-peek sc))
          (define ok?
            (cond [(char=? v #\') (sc-next! sc) (and (>= (sc-find-char! sc #\') 0) (begin (sc-next! sc) #t))]
                  [(char=? v #\") (sc-next! sc) (and (>= (sc-find-char! sc #\") 0) (begin (sc-next! sc) #t))]
                  [else (> (sc-find! sc attribute-value-end?) 0)]))
          (and ok? (loop (>= (sc-whitespace! sc) 1)))]
         [else (loop ws2?)])]
      [else (sc-next-char! sc #\/) (sc-next-char! sc #\>)])))

(define (try-closing-tag sc)
  (sc-next! sc)
  (and (>= (sc-match! sc ascii-letter?) 1)
       (begin (sc-match! sc tag-name-continue?) (sc-whitespace! sc) (sc-next-char! sc #\>))))

(define (try-processing-instruction sc)
  (sc-next! sc)
  (let loop ()
    (and (> (sc-find-char! sc #\?) 0)
         (begin (sc-next! sc) (or (sc-next-char! sc #\>) (loop))))))

(define (try-comment sc)
  (sc-next! sc)
  (and (sc-next-char! sc #\-)
       (not (or (sc-next-char! sc #\>) (sc-next-string! sc "->")))
       (let loop ()
         (and (>= (sc-find-char! sc #\-) 0)
              (if (sc-next-string! sc "--") (sc-next-char! sc #\>) (begin (sc-next! sc) (loop)))))))

(define (try-cdata sc)
  (sc-next! sc)
  (and (sc-next-string! sc "CDATA[")
       (let loop ()
         (and (>= (sc-find-char! sc #\]) 0)
              (or (sc-next-string! sc "]]>") (begin (sc-next! sc) (loop)))))))

(define (try-declaration sc)
  (sc-match! sc ascii-letter?)
  (and (> (sc-whitespace! sc) 0)
       (>= (sc-find-char! sc #\>) 0)
       (begin (sc-next! sc) #t)))

;; ---------------------------------------------------------------------------------------------
;; LinkScanner

(define (skip-escape! sc)
  (sc-next! sc)
  (when (escapable? (sc-peek sc)) (sc-next! sc)))

;; scan-link-label-content : Scanner -> boolean
(define (scan-link-label-content sc)
  (let loop ()
    (if (sc-has-next? sc)
        (case (sc-peek sc)
          [(#\\) (skip-escape! sc) (loop)]
          [(#\]) #t]
          [(#\[) #f]
          [else (sc-next! sc) (loop)])
        #t)))

;; scan-link-destination : Scanner -> boolean
(define (scan-link-destination sc)
  (cond
    [(not (sc-has-next? sc)) #f]
    [(sc-next-char! sc #\<)
     (let loop ()
       (if (sc-has-next? sc)
           (case (sc-peek sc)
             [(#\\) (skip-escape! sc) (loop)]
             [(#\newline #\<) #f]
             [(#\>) (sc-next! sc) #t]
             [else (sc-next! sc) (loop)])
           #f))]
    [else
     (let loop ([parens 0] [empty? #t])
       (if (sc-has-next? sc)
           (let ([c (sc-peek sc)])
             (case c
               [(#\space) (not empty?)]
               [(#\\) (skip-escape! sc) (loop parens #f)]
               [(#\() (if (> (add1 parens) 32) #f (begin (sc-next! sc) (loop (add1 parens) #f)))]
               [(#\)) (if (= parens 0) #t (begin (sc-next! sc) (loop (sub1 parens) #f)))]
               [else (if (iso-control? c) (not empty?) (begin (sc-next! sc) (loop parens #f)))]))
           #t))]))

;; scan-link-title : Scanner -> boolean
(define (scan-link-title sc)
  (and (sc-has-next? sc)
       (let ([end (case (sc-peek sc) [(#\") #\"] [(#\') #\'] [(#\() #\)] [else #f])])
         (and end
              (begin (sc-next! sc) #t)
              (scan-link-title-content sc end)
              (sc-has-next? sc)
              (begin (sc-next! sc) #t)))))

;; scan-link-title-content : Scanner char -> boolean
(define (scan-link-title-content sc end)
  (let loop ()
    (if (sc-has-next? sc)
        (let ([c (sc-peek sc)])
          (cond [(char=? c #\\) (skip-escape! sc) (loop)]
                [(char=? c end) #t]
                [(and (char=? end #\)) (char=? c #\()) #f]
                [else (sc-next! sc) (loop)]))
        #t)))

(module+ test
  (require rackunit)
  (define (kinds n) (cons (node-kind n) (map kinds (children n))))
  (define (inline s) (let ([p (make-node 'paragraph)]) (parse-inlines (list (sline s #f)) p (lambda (l) #f)) p))
  (check-equal? (kinds (inline "*a* **b** _c_")) '(paragraph (emphasis (text)) (text) (strong-emphasis (text)) (text) (emphasis (text))))
  (check-equal? (kinds (inline "[a](/u \"t\") <http://x> `c` &amp;")) '(paragraph (link (text)) (text) (link (text)) (text) (code) (text)))
  (check-equal? (node-literal (node-first (inline "&amp; &#65; \\*"))) "& A *"))
