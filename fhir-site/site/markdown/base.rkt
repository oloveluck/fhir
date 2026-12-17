#lang racket/base
;;; base.rkt — what the Markdown port is built on: Ruby-style regular expressions, a scanner that
;;; behaves as Ruby's StringScanner does, kramdown's element tree, and its entity table.
;;;
;;; Part of a port of kramdown 2.6.1 and kramdown-parser-gfm 1.1.0 to Racket.
;;; kramdown: Copyright (C) 2009-2013 Thomas Leitner <t_leitner@gmx.at>; kramdown-parser-gfm:
;;; Copyright (C) 2019 Thomas Leitner and contributors. Both under the MIT licence: "Permission is
;;; hereby granted, free of charge, to any person obtaining a copy of this software and associated
;;; documentation files (the "Software"), to deal in the Software without restriction ... THE
;;; SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND."
;;;
;;; Regular expressions. kramdown writes Ruby regexps, where ^ and $ are line anchors and . does not
;;; match a newline: Racket's (?m:...) mode. A pattern here is written as Ruby writes it with three
;;; spellings changed by hand where they occur: \A is (?-m:^), \z is (?-m:$), \Z is
;;; (?=\n?(?-m:$)); a dot under Ruby's /m flag is (?:.|\n); Unicode classes ([[:alpha:]], \p{Word})
;;; are spelt with \p{..} alternatives, since Racket allows \p only outside brackets.
;;;
;;; A Ruby StringScanner treats its position as the start of the string: ^ matches there and a
;;; lookbehind sees nothing before it. Racket's matcher given a start offset does the same, so
;;; the scanner below needs no adjustment.

(require racket/string racket/list racket/runtime-path racket/file)

(provide (struct-out rx) rx-source make-rx rx-union
         (struct-out scanner) make-scanner sc-eos? sc-match? sc-scan sc-check sc-scan-until sc-skip
         sc-exist? sc-getch sc-rest sc-terminate! sc-group sc-matched sc-matched-size sc-pre-match
         sc-pos set-sc-pos! sc-substring
         (struct-out el) new-el el-opt el-opt! el-opt-remove! attr-ref attr-set! attr-has?
         attr-remove! attr-copy el-push! el-last-child
         (struct-out entity) entity-by-name entity-by-code entity-char
         rb-split rb-split-lines rb-strip rb-lstrip rb-rstrip)

;; ---------------------------------------------------------------------------------------------
;; Regular expressions

;; An Rx is a Ruby-style pattern compiled twice: anchored at the start offset (what a
;; StringScanner's match?, scan and check use) and unanchored (scan_until, exist?, String#=~).
;;   (rx source anchored unanchored)   source : string, the pattern as written here
(struct rx (source anchored unanchored))

;; make-rx : (string | Rx) ... -> Rx   the parts concatenated; an Rx part is grouped, as Ruby
;; interpolates a regexp (#{re} is (?-mix:re))
(define (make-rx . parts)
  (define src (control-escapes (rx-source* parts)))
  (hash-ref! rx-cache src
             (lambda () (rx src (pregexp (string-append "(?-m:^)(?m:" src ")")) (pregexp (string-append "(?m:" src ")"))))))
(define rx-cache (make-hash))

(define (rx-source* parts)
  (apply string-append
         (for/list ([p (in-list parts)]) (if (rx? p) (string-append "(?:" (rx-source p) ")") p))))

;; control-escapes : string -> string   \t \n \r \f \v as the characters (Racket's regexps have no
;; such escapes); every other escape kept
(define (control-escapes s)
  (define n (string-length s))
  (let loop ([i 0] [acc '()])
    (cond
      [(>= i n) (list->string (reverse acc))]
      [(and (char=? (string-ref s i) #\\) (< (add1 i) n))
       (define c (string-ref s (add1 i)))
       (define lit (case c [(#\t) #\tab] [(#\n) #\newline] [(#\r) #\return] [(#\f) #\page] [(#\v) #\vtab] [else #f]))
       (if lit (loop (+ i 2) (cons lit acc)) (loop (+ i 2) (list* c #\\ acc)))]
      [else (loop (add1 i) (cons (string-ref s i) acc))])))

;; rx-union : Rx ... -> Rx   Regexp.union
(define (rx-union . rs)
  (make-rx (string-join (for/list ([r (in-list rs)]) (string-append "(?:" (rx-source r) ")")) "|")))

;; ---------------------------------------------------------------------------------------------
;; The scanner (Ruby's StringScanner, by character positions)

;; A Scanner is a text as UTF-8 bytes (Racket matches a character regexp against bytes as their
;; UTF-8 characters, and does not decode the rest of a string for each match), a byte position,
;; and the last match: its groups' byte positions (a list of (start . end) or #f, the whole
;; match first) or #f when the last attempt failed. A position is always at a character's start.
(struct scanner (bytes [pos #:mutable] [m #:mutable]))

;; make-scanner : string -> Scanner
(define (make-scanner s) (scanner (string->bytes/utf-8 s) 0 #f))

(define (sc-pos s) (scanner-pos s))
(define (set-sc-pos! s p) (set-scanner-pos! s p))
(define (sc-eos? s) (>= (scanner-pos s) (bytes-length (scanner-bytes s))))
;; sc-substring : Scanner natural natural -> string
(define (sc-substring s a b) (bytes->string/utf-8 (subbytes (scanner-bytes s) a b) #\uFFFD))

;; anchored : Scanner Rx -> positions or #f   (sets the last match)
(define (anchored s r)
  (define m (regexp-match-positions (rx-anchored r) (scanner-bytes s) (scanner-pos s)))
  (set-scanner-m! s m)
  m)

;; sc-match? : Scanner Rx -> (or natural #f)   the length (in bytes) of a match at the position
(define (sc-match? s r)
  (define m (anchored s r))
  (and m (- (cdar m) (caar m))))

;; sc-scan : Scanner Rx -> (or string #f)   a match at the position, passed over
(define (sc-scan s r)
  (define m (anchored s r))
  (and m (begin0 (sc-substring s (caar m) (cdar m)) (set-scanner-pos! s (cdar m)))))

;; sc-check : Scanner Rx -> (or string #f)   a match at the position, not passed over
(define (sc-check s r)
  (define m (anchored s r))
  (and m (sc-substring s (caar m) (cdar m))))

;; sc-skip : Scanner Rx -> (or natural #f)
(define (sc-skip s r)
  (define m (anchored s r))
  (and m (begin0 (- (cdar m) (caar m)) (set-scanner-pos! s (cdar m)))))

;; sc-scan-until : Scanner Rx -> (or string #f)   the text up to and with the next match
(define (sc-scan-until s r)
  (define start (scanner-pos s))
  (define m (regexp-match-positions (rx-unanchored r) (scanner-bytes s) start))
  (set-scanner-m! s m)
  (and m (begin0 (sc-substring s start (cdar m)) (set-scanner-pos! s (cdar m)))))

;; sc-exist? : Scanner Rx -> (or natural #f)   how far the end of the next match is; no move
(define (sc-exist? s r)
  (define start (scanner-pos s))
  (define m (regexp-match-positions (rx-unanchored r) (scanner-bytes s) start))
  (set-scanner-m! s m)
  (and m (- (cdar m) start)))

;; sc-getch : Scanner -> (or string #f)   one character
(define (sc-getch s)
  (cond [(sc-eos? s) #f]
        [else (define p (scanner-pos s))
              (define b (bytes-ref (scanner-bytes s) p))
              (define n (cond [(< b #x80) 1] [(< b #xE0) 2] [(< b #xF0) 3] [else 4]))
              (define e (min (+ p n) (bytes-length (scanner-bytes s))))
              (set-scanner-m! s (list (cons p e)))
              (set-scanner-pos! s e)
              (sc-substring s p e)]))

(define (sc-rest s) (let ([b (scanner-bytes s)]) (sc-substring s (min (scanner-pos s) (bytes-length b)) (bytes-length b))))
(define (sc-terminate! s) (set-scanner-pos! s (bytes-length (scanner-bytes s))))

;; sc-group : Scanner natural -> (or string #f)
(define (sc-group s i)
  (define m (scanner-m s))
  (and m (< i (length m)) (let ([g (list-ref m i)]) (and g (sc-substring s (car g) (cdr g))))))
(define (sc-matched s) (sc-group s 0))
(define (sc-matched-size s) (let ([m (scanner-m s)]) (and m (- (cdar m) (caar m)))))
;; sc-pre-match : Scanner -> (or string #f)   the string before the last match
(define (sc-pre-match s) (let ([m (scanner-m s)]) (and m (sc-substring s 0 (caar m)))))

;; ---------------------------------------------------------------------------------------------
;; The element tree

;; An El is kramdown's Element: a type (symbol), a value (a string, a symbol, an element, or #f),
;; attributes in the order they were set (an association list of string to string), options (a
;; mutable hasheq), and children (a list, built in order).
(struct el (type value attr options children) #:mutable)

;; new-el : symbol [any] [(listof (cons string string))] [hash] -> El
(define (new-el type [value #f] [attr '()] [options #f])
  (el type value attr (or options (make-hasheq)) '()))

(define (el-opt e k [default #f]) (hash-ref (el-options e) k default))
(define (el-opt! e k v) (hash-set! (el-options e) k v))
(define (el-opt-remove! e k) (begin0 (hash-ref (el-options e) k #f) (hash-remove! (el-options e) k)))

(define (attr-ref e k) (let ([p (assoc k (el-attr e))]) (and p (cdr p))))
(define (attr-has? e k) (and (assoc k (el-attr e)) #t))
;; attr-set! : El string string -> void   in place when the key is there, else last (a Ruby Hash)
(define (attr-set! e k v)
  (set-el-attr! e (if (assoc k (el-attr e))
                      (for/list ([p (in-list (el-attr e))]) (if (equal? (car p) k) (cons k v) p))
                      (append (el-attr e) (list (cons k v))))))
(define (attr-remove! e k)
  (define v (attr-ref e k))
  (set-el-attr! e (filter (lambda (p) (not (equal? (car p) k))) (el-attr e)))
  v)
(define (attr-copy e) (el-attr e))

(define (el-push! e c) (set-el-children! e (append (el-children e) (list c))))
(define (el-last-child e) (let ([cs (el-children e)]) (and (pair? cs) (last cs))))

;; ---------------------------------------------------------------------------------------------
;; Entities (kramdown's table, as data)

;; An Entity is a code point and a name (or #f).
(struct entity (code name) #:transparent)

(define-runtime-path entities-file "entities.rktd")
(define table (call-with-input-file entities-file read))
(define by-name (for/hash ([p (in-list (cdr (assq 'names table)))]) (values (car p) (entity (cdr p) (car p)))))
(define by-code (for/hash ([p (in-list (cdr (assq 'codes table)))]) (values (car p) (entity (car p) (cdr p)))))

;; entity-by-name : string -> (or Entity #f)
(define (entity-by-name n) (hash-ref by-name n #f))
;; entity-by-code : natural -> Entity   any code point is an entity (named when the table names it)
(define (entity-by-code c) (hash-ref by-code c (lambda () (entity c #f))))
;; entity-char : Entity -> (or string #f)
(define (entity-char e)
  (define c (entity-code e))
  (and (or (< c #xD800) (< #xDFFF c #x110000)) (string (integer->char c))))

;; ---------------------------------------------------------------------------------------------
;; Ruby string operations the port needs

;; rb-split : string regexp [#:limit -1|0] -> (listof string)   String#split by a regexp; groups
;; in the pattern are kept between the pieces; with limit 0 (Ruby's default) trailing empty
;; strings are dropped
(define (rb-split s re #:limit [limit 0])
  (define n (string-length s))
  (let loop ([start 0] [search 0] [acc '()])
    (define m (and (<= search n) (regexp-match-positions re s search #f #f
                                                          (if (> search 0) (string->bytes/utf-8 (substring s (sub1 search) search)) #""))))
    (cond
      [(or (not m) (= (caar m) n) (and (= (caar m) (cdar m)) (= (caar m) n)))
       (finish (reverse (cons (substring s start) acc)) limit)]
      [(= (caar m) (cdar m))
       ;; an empty match: Ruby splits between characters
       (if (= (caar m) start)
           (loop start (add1 search) acc)
           (loop (caar m) (add1 (caar m)) (cons (substring s start (caar m)) acc)))]
      [else
       (define groups (for/list ([g (in-list (cdr m))] #:when g) (substring s (car g) (cdr g))))
       (loop (cdar m) (cdar m) (append (reverse groups) (cons (substring s start (caar m)) acc)))])))

(define (finish parts limit)
  (if (= limit 0)
      (let drop ([ps (reverse parts)]) (if (and (pair? ps) (equal? (car ps) "")) (drop (cdr ps)) (reverse ps)))
      parts))

;; rb-split-lines : string -> (listof string)   String#split("\n")
(define (rb-split-lines s) (finish (string-split s "\n" #:trim? #f) 0))

(define ws-rx #px"^[ \t\n\v\f\r\u0000]+")
(define (rb-lstrip s) (regexp-replace #px"^[ \t\n\v\f\r]+" s ""))
(define (rb-rstrip s) (regexp-replace #px"[ \t\n\v\f\r\u0000]+$" s ""))
(define (rb-strip s) (rb-rstrip (rb-lstrip s)))

(module+ test
  (require rackunit)
  (define r (make-rx "b+"))
  (define s (make-scanner "abbc"))
  (check-false (sc-match? s r))
  (check-equal? (sc-scan-until s r) "abb")
  (check-equal? (sc-pre-match s) "a")
  (check-equal? (sc-pos s) 3)
  (set-sc-pos! s 1)
  (check-equal? (sc-scan s (make-rx "^b")) "b") ; the position is a line start, as in Ruby
  (check-equal? (sc-getch s) "b")
  (check-equal? (sc-rest s) "c")
  (check-equal? (rb-split "a|b||" #px"\\|") '("a" "b"))
  (check-equal? (rb-split "a|b||" #px"\\|" #:limit -1) '("a" "b" "" ""))
  (check-equal? (rb-split "x<c>y</c>z" #px"(<c>y</c>)") '("x" "<c>y</c>" "z"))
  (check-equal? (rb-split-lines "a\n\nb\n\n") '("a" "" "b"))
  (check-equal? (entity-char (entity-by-name "mdash")) "\u2014")
  (check-equal? (entity-name (entity-by-code 60)) "nvlt")) ; as kramdown's table has it
