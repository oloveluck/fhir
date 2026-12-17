#lang racket/base
;;; node.rkt — commonmark-java's node tree (org.commonmark.node.Node and its kinds), source spans,
;;; source lines and the inline Scanner, in Racket.
;;;
;;; Part of a port of commonmark-java 0.21.0 (github.com/commonmark/commonmark-java, tag
;;; commonmark-parent-0.21.0). Copyright (c) 2015, Atlassian Pty Ltd. All rights reserved.
;;; BSD 2-Clause licence: LICENSE-commonmark-java.txt beside this file.
;;;
;;; Data:
;;;   A Node is (node kind props parent first last prev next spans), mutable as Java's is: a
;;;   doubly linked tree. kind is one of document heading paragraph block-quote bullet-list
;;;   ordered-list list-item fenced-code-block indented-code-block html-block thematic-break
;;;   link-reference-definition text code emphasis strong-emphasis link image html-inline
;;;   soft-line-break hard-line-break table-block table-head table-body table-row table-cell.
;;;   props holds what a kind has (literal, level, destination, title, info, tight, ...).
;;;   A Span is (span line column length): where a node's text is in the source.
;;;   A SourceLine is (sline content span): a line, or part of one, and where it is (or #f).
;;;   SourceLines are a list of SourceLine.
;;;   A Position is (cons line-index index), a place in a Scanner's lines.

(require racket/list racket/string)

(provide (struct-out node) make-node prop prop! node-literal append-child! prepend-child! unlink!
         insert-after! insert-before! add-node-span! children
         (struct-out span) (struct-out sline) sline-substring
         lines-content lines-spans
         (struct-out scanner) make-scanner sc-peek sc-peek-previous sc-has-next? sc-next! sc-next-char!
         sc-next-string! sc-match-multiple! sc-match! sc-whitespace! sc-find-char! sc-find!
         sc-position sc-set-position! sc-source
         add-all-spans)

(struct node (kind props [parent #:mutable] [first #:mutable] [last #:mutable] [prev #:mutable]
                   [next #:mutable] [spans #:mutable]))

;; make-node : symbol (key value) ... -> Node
(define (make-node kind . kvs)
  (define h (make-hasheq))
  (let loop ([kvs kvs]) (unless (null? kvs) (hash-set! h (car kvs) (cadr kvs)) (loop (cddr kvs))))
  (node kind h #f #f #f #f #f '()))

(define (prop n k [default #f]) (hash-ref (node-props n) k default))
(define (prop! n k v) (hash-set! (node-props n) k v))
(define (node-literal n) (prop n 'literal ""))

;; children : Node -> (listof Node)
(define (children n)
  (let loop ([c (node-first n)] [acc '()]) (if c (loop (node-next c) (cons c acc)) (reverse acc))))

;; unlink! : Node -> void   Node.unlink
(define (unlink! n)
  (cond [(node-prev n) (set-node-next! (node-prev n) (node-next n))]
        [(node-parent n) (set-node-first! (node-parent n) (node-next n))])
  (cond [(node-next n) (set-node-prev! (node-next n) (node-prev n))]
        [(node-parent n) (set-node-last! (node-parent n) (node-prev n))])
  (set-node-parent! n #f) (set-node-next! n #f) (set-node-prev! n #f))

;; append-child! : Node Node -> void
(define (append-child! parent child)
  (unlink! child)
  (set-node-parent! child parent)
  (cond [(node-last parent) (set-node-next! (node-last parent) child)
                            (set-node-prev! child (node-last parent))
                            (set-node-last! parent child)]
        [else (set-node-first! parent child) (set-node-last! parent child)]))

;; prepend-child! : Node Node -> void
(define (prepend-child! parent child)
  (unlink! child)
  (set-node-parent! child parent)
  (cond [(node-first parent) (set-node-prev! (node-first parent) child)
                             (set-node-next! child (node-first parent))
                             (set-node-first! parent child)]
        [else (set-node-first! parent child) (set-node-last! parent child)]))

;; insert-after! : Node Node -> void   sibling put after n
(define (insert-after! n sibling)
  (unlink! sibling)
  (set-node-next! sibling (node-next n))
  (when (node-next sibling) (set-node-prev! (node-next sibling) sibling))
  (set-node-prev! sibling n)
  (set-node-next! n sibling)
  (set-node-parent! sibling (node-parent n))
  (unless (node-next sibling) (set-node-last! (node-parent sibling) sibling)))

;; insert-before! : Node Node -> void   sibling put before n
(define (insert-before! n sibling)
  (unlink! sibling)
  (set-node-prev! sibling (node-prev n))
  (when (node-prev sibling) (set-node-next! (node-prev sibling) sibling))
  (set-node-next! sibling n)
  (set-node-prev! n sibling)
  (set-node-parent! sibling (node-parent n))
  (unless (node-prev sibling) (set-node-first! (node-parent sibling) sibling)))

(define (add-node-span! n s) (set-node-spans! n (append (node-spans n) (list s))))

;; ---------------------------------------------------------------------------------------------
;; Spans and source lines

(struct span (line column length) #:transparent)
(struct sline (content span) #:transparent)

;; sline-substring : SourceLine natural natural -> SourceLine
(define (sline-substring l begin end)
  (define sp (sline-span l))
  (sline (substring (sline-content l) begin end)
         (and sp (not (= end begin)) (span (span-line sp) (+ (span-column sp) begin) (- end begin)))))

;; lines-content : SourceLines -> string   the lines joined by \n
(define (lines-content ls) (string-join (map sline-content ls) "\n"))
;; lines-spans : SourceLines -> (listof Span)
(define (lines-spans ls) (filter values (map sline-span ls)))

;; add-all-spans : (listof Span) (listof Span) -> (listof Span)   SourceSpans.addAll: a span that
;; continues the last one on its line is joined to it
(define (add-all-spans spans other)
  (cond [(null? other) spans]
        [(null? spans) other]
        [else
         (define a (last spans))
         (define b (car other))
         (if (and (= (span-line a) (span-line b)) (= (+ (span-column a) (span-length a)) (span-column b)))
             (append (drop-right spans 1) (list (span (span-line a) (span-column a) (+ (span-length a) (span-length b))))
                     (cdr other))
             (append spans other))]))

;; ---------------------------------------------------------------------------------------------
;; Scanner (internal/inline/Scanner): a cursor over source lines; END is #\nul

(struct scanner (lines count [line-index #:mutable] [index #:mutable] [line #:mutable] [line-length #:mutable]))

;; make-scanner : SourceLines -> Scanner
(define (make-scanner lines)
  (define v (list->vector lines))
  (define first-line (if (zero? (vector-length v)) (sline "" #f) (vector-ref v 0)))
  (scanner v (vector-length v) 0 0 first-line (string-length (sline-content first-line))))

(define (sc-set-line! sc l) (set-scanner-line! sc l) (set-scanner-line-length! sc (string-length (sline-content l))))

;; sc-peek : Scanner -> char   the next character, #\newline between lines, #\nul at the end
(define (sc-peek sc)
  (cond [(< (scanner-index sc) (scanner-line-length sc)) (string-ref (sline-content (scanner-line sc)) (scanner-index sc))]
        [(< (scanner-line-index sc) (sub1 (scanner-count sc))) #\newline]
        [else #\nul]))

;; sc-peek-previous : Scanner -> char
(define (sc-peek-previous sc)
  (cond [(> (scanner-index sc) 0) (string-ref (sline-content (scanner-line sc)) (sub1 (scanner-index sc)))]
        [(> (scanner-line-index sc) 0) #\newline]
        [else #\nul]))

(define (sc-has-next? sc)
  (or (< (scanner-index sc) (scanner-line-length sc)) (< (scanner-line-index sc) (sub1 (scanner-count sc)))))

;; sc-next! : Scanner -> void
(define (sc-next! sc)
  (set-scanner-index! sc (add1 (scanner-index sc)))
  (when (> (scanner-index sc) (scanner-line-length sc))
    (set-scanner-line-index! sc (add1 (scanner-line-index sc)))
    (sc-set-line! sc (if (< (scanner-line-index sc) (scanner-count sc)) (vector-ref (scanner-lines sc) (scanner-line-index sc)) (sline "" #f)))
    (set-scanner-index! sc 0)))

;; sc-next-char! : Scanner char -> boolean
(define (sc-next-char! sc c) (and (char=? (sc-peek sc) c) (begin (sc-next! sc) #t)))

;; sc-next-string! : Scanner string -> boolean   (within the current line only)
(define (sc-next-string! sc s)
  (define i (scanner-index sc))
  (define n (string-length s))
  (cond [(and (< i (scanner-line-length sc)) (<= (+ i n) (scanner-line-length sc))
              (string=? (substring (sline-content (scanner-line sc)) i (+ i n)) s))
         (set-scanner-index! sc (+ i n)) #t]
        [else #f]))

(define (sc-match-multiple! sc c)
  (let loop ([n 0]) (if (char=? (sc-peek sc) c) (begin (sc-next! sc) (loop (add1 n))) n)))

;; sc-match! : Scanner (char -> boolean) -> natural
(define (sc-match! sc pred)
  (let loop ([n 0]) (if (pred (sc-peek sc)) (begin (sc-next! sc) (loop (add1 n))) n)))

(define (sc-whitespace! sc)
  (sc-match! sc (lambda (c) (and (memv c '(#\space #\tab #\newline #\vtab #\page #\return)) #t))))

;; sc-find-char! : Scanner char -> integer   characters passed before c, or -1 at the end
(define (sc-find-char! sc c) (sc-find! sc (lambda (x) (char=? x c))))
(define (sc-find! sc pred)
  (let loop ([n 0])
    (define x (sc-peek sc))
    (cond [(char=? x #\nul) -1] [(pred x) n] [else (sc-next! sc) (loop (add1 n))])))

(define (sc-position sc) (cons (scanner-line-index sc) (scanner-index sc)))
(define (sc-set-position! sc p)
  (set-scanner-line-index! sc (car p))
  (set-scanner-index! sc (cdr p))
  (sc-set-line! sc (vector-ref (scanner-lines sc) (car p))))

;; sc-source : Scanner Position Position -> SourceLines   the text between two positions
(define (sc-source sc b e)
  (define lines (scanner-lines sc))
  (cond
    [(= (car b) (car e))
     (define l (vector-ref lines (car b)))
     (define content (substring (sline-content l) (cdr b) (cdr e)))
     (define sp (sline-span l))
     (list (sline content (and sp (span (span-line sp) (+ (span-column sp) (cdr b)) (string-length content)))))]
    [else
     (define first-line (vector-ref lines (car b)))
     (define last-line (vector-ref lines (car e)))
     (append (list (sline-substring first-line (cdr b) (string-length (sline-content first-line))))
             (for/list ([i (in-range (add1 (car b)) (car e))]) (vector-ref lines i))
             (list (sline-substring last-line 0 (cdr e))))]))

(module+ test
  (require rackunit)
  (define p (make-node 'paragraph))
  (define a (make-node 'text 'literal "a"))
  (define b (make-node 'text 'literal "b"))
  (append-child! p a)
  (insert-after! a b)
  (check-equal? (map node-literal (children p)) '("a" "b"))
  (unlink! a)
  (check-eq? (node-first p) b)
  (check-equal? (add-all-spans (list (span 0 0 2)) (list (span 0 2 3) (span 1 0 1))) (list (span 0 0 5) (span 1 0 1)))
  (define sc (make-scanner (list (sline "ab" #f) (sline "c" #f))))
  (sc-next! sc) (sc-next! sc)
  (check-equal? (sc-peek sc) #\newline)
  (sc-next! sc)
  (check-equal? (sc-peek sc) #\c)
  (check-equal? (lines-content (sc-source sc (cons 0 1) (cons 1 1))) "b\nc"))
