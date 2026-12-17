#lang racket/base
;;; text.rkt — what commonmark-java's parser and renderer ask of a piece of text: its
;;; internal/util/Parsing, Escaping and Html5Entities, in Racket.
;;;
;;; Part of a port of commonmark-java 0.21.0 (github.com/commonmark/commonmark-java, tag
;;; commonmark-parent-0.21.0). Copyright (c) 2015, Atlassian Pty Ltd. All rights reserved.
;;; BSD 2-Clause licence: LICENSE-commonmark-java.txt beside this file.
;;; entities.properties beside this file is commonmark-java's own table, unchanged.
;;;
;;; Java's strings are UTF-16 and Racket's are code points; an index here is a code point's. Java's
;;; character classes are read by their Unicode general categories (char-general-category).

(require racket/string racket/runtime-path racket/promise)

(provide find-char find-line-break blank? has-non-space? letter-at? space-or-tab-at? escapable?
         punctuation-char? whitespace-char? iso-control? prepare-line skip-char skip-char-backwards
         skip-space-tab skip-space-tab-backwards columns-to-next-tab-stop code-block-indent
         escape-html unescape-string normalize-label java-trim entity->string
         opentag closetag)

(define code-block-indent 4)

;; columns-to-next-tab-stop : natural -> natural   a tab stop is every 4 columns
(define (columns-to-next-tab-stop column) (- 4 (modulo column 4)))

;; find-char : char string natural -> integer   the first index of c from start, else -1
(define (find-char c s start)
  (let loop ([i start])
    (cond [(>= i (string-length s)) -1]
          [(char=? (string-ref s i) c) i]
          [else (loop (add1 i))])))

;; find-line-break : string natural -> integer   the first \n or \r from start, else -1
(define (find-line-break s start)
  (let loop ([i start])
    (cond [(>= i (string-length s)) -1]
          [(memv (string-ref s i) '(#\newline #\return)) i]
          [else (loop (add1 i))])))

;; blank? : string -> boolean   nothing but space, tab, \n, \v, \f, \r
(define (blank? s)
  (for/and ([c (in-string s)]) (memv c '(#\space #\tab #\newline #\vtab #\page #\return))))

;; has-non-space? : string -> boolean   a character other than a space
(define (has-non-space? s) (for/or ([c (in-string s)]) (not (char=? c #\space))))

;; letter-at? : string natural -> boolean   Java's Character.isLetter (categories L*)
(define (letter-at? s i)
  (and (< i (string-length s)) (memq (char-general-category (string-ref s i)) '(lu ll lt lm lo)) #t))

;; space-or-tab-at? : string integer -> boolean
(define (space-or-tab-at? s i)
  (and (< i (string-length s)) (memv (string-ref s i) '(#\space #\tab)) #t))

(define escapable-chars "!\"#$%&'()*+,-./:;<=>?@[\\]^_`{|}~")
;; escapable? : char -> boolean   an ASCII punctuation character a backslash escapes
(define (escapable? c) (and (char? c) (for/or ([e (in-string escapable-chars)]) (char=? e c))))

;; punctuation-char? : char -> boolean   Parsing.isPunctuationCodePoint
(define (punctuation-char? c)
  (or (and (memq (char-general-category c) '(pc pd pe pf pi po ps)) #t)
      (and (memv c '(#\$ #\+ #\< #\= #\> #\^ #\` #\| #\~)) #t)))

;; whitespace-char? : char -> boolean   Parsing.isWhitespaceCodePoint
(define (whitespace-char? c)
  (or (and (memv c '(#\space #\tab #\return #\newline #\page)) #t)
      (eq? (char-general-category c) 'zs)))

;; iso-control? : char -> boolean   Java's Character.isISOControl
(define (iso-control? c)
  (let ([n (char->integer c)]) (or (<= n #x1F) (<= #x7F n #x9F))))

;; prepare-line : string -> string   \0 replaced by U+FFFD
(define (prepare-line s) (if (for/or ([c (in-string s)]) (char=? c #\nul)) (string-replace s "\u0000" "\uFFFD") s))

;; skip-char : char string natural natural -> natural   the first index in [start, end) not c, else end
(define (skip-char c s start end)
  (let loop ([i start]) (cond [(>= i end) end] [(char=? (string-ref s i) c) (loop (add1 i))] [else i])))

;; skip-char-backwards : char string integer integer -> integer   from start down to last; last-1
(define (skip-char-backwards c s start last)
  (let loop ([i start]) (cond [(< i last) (sub1 last)] [(char=? (string-ref s i) c) (loop (sub1 i))] [else i])))

;; skip-space-tab : string natural natural -> natural
(define (skip-space-tab s start end)
  (let loop ([i start]) (cond [(>= i end) end] [(memv (string-ref s i) '(#\space #\tab)) (loop (add1 i))] [else i])))

;; skip-space-tab-backwards : string integer integer -> integer
(define (skip-space-tab-backwards s start last)
  (let loop ([i start]) (cond [(< i last) (sub1 last)] [(memv (string-ref s i) '(#\space #\tab)) (loop (sub1 i))] [else i])))

;; java-trim : string -> string   Java's String.trim: every character up to U+0020 off both ends
(define (java-trim s)
  (define n (string-length s))
  (define start (let loop ([i 0]) (if (and (< i n) (char<=? (string-ref s i) #\space)) (loop (add1 i)) i)))
  (define end (let loop ([i n]) (if (and (> i start) (char<=? (string-ref s (sub1 i)) #\space)) (loop (sub1 i)) i)))
  (if (and (= start 0) (= end n)) s (substring s start end)))

;; ---------------------------------------------------------------------------------------------
;; HTML tags, as Parsing writes them (Java regular expressions; \s is [ \t\n\x0B\f\r] in both)

(define tagname "[A-Za-z][A-Za-z0-9-]*")
(define attributename "[a-zA-Z_:][a-zA-Z0-9:._-]*")
(define unquotedvalue "[^\"'=<>`\u0000- ]+")
(define attributevalue (string-append "(?:" unquotedvalue "|'[^']*'|\"[^\"]*\")"))
(define attributevaluespec (string-append "(?:\\s*=\\s*" attributevalue ")"))
(define attribute (string-append "(?:\\s+" attributename attributevaluespec "?)"))
(define opentag (string-append "<" tagname attribute "*\\s*/?>"))
(define closetag (string-append "</" tagname "\\s*[>]"))

;; ---------------------------------------------------------------------------------------------
;; Escaping

;; escape-html : string -> string   & < > " as their entities
(define (escape-html s)
  (if (for/or ([c (in-string s)]) (memv c '(#\& #\< #\> #\")))
      (let ([o (open-output-string)])
        (for ([c (in-string s)])
          (case c
            [(#\&) (write-string "&amp;" o)]
            [(#\<) (write-string "&lt;" o)]
            [(#\>) (write-string "&gt;" o)]
            [(#\") (write-string "&quot;" o)]
            [else (write-char c o)]))
        (get-output-string o))
      s))

(define entity-or-escaped
  (pregexp (string-append "(?i:\\\\[!\"#$%&'()*+,./:;<=>?@\\[\\\\\\]^_`{|}~-]"
                          "|&(?:#x[a-f0-9]{1,6}|#[0-9]{1,7}|[a-z][a-z0-9]{1,31});)")))

;; unescape-string : string -> string   backslash escapes and entities replaced by what they stand for
(define (unescape-string s)
  (if (for/or ([c (in-string s)]) (memv c '(#\\ #\&)))
      (regexp-replace* entity-or-escaped s
                       (lambda (m) (if (char=? (string-ref m 0) #\\) (substring m 1) (entity->string m))))
      s))

;; normalize-label : string -> string   Escaping.normalizeLabelContent: trimmed, case folded as
;; lower case then upper case, runs of [ \t\r\n] one space
(define (normalize-label s)
  (regexp-replace* #px"[ \t\r\n]+" (string-upcase (string-downcase (java-trim s))) " "))

;; ---------------------------------------------------------------------------------------------
;; Html5Entities

(define-runtime-path entities-file "entities.properties")
(define entities
  (delay
    (let ([h (make-hash)])
      (call-with-input-file entities-file
        (lambda (in)
          (for ([line (in-lines in)] #:unless (string=? line ""))
            (define eq (find-char #\= line 0))
            (hash-set! h (substring line 0 eq) (substring line (add1 eq))))))
      (hash-set! h "NewLine" "\n")
      h)))

;; entity->string : string -> string   "&name;", "&#n;" or "&#xh;" as the text it stands for; a
;; name not in the table as it was written. A code point of 0, a surrogate or beyond U+10FFFF is
;; U+FFFD (Java writes a lone surrogate; a Racket string holds none).
(define (entity->string input)
  (cond
    [(not (and (string-prefix? input "&") (string-suffix? input ";"))) input]
    [else
     (define value (substring input 1 (sub1 (string-length input))))
     (cond
       [(string-prefix? value "#")
        (define v (substring value 1))
        (define-values (digits base)
          (if (and (> (string-length v) 0) (memv (string-ref v 0) '(#\x #\X)))
              (values (substring v 1) 16) (values v 10)))
        (define n (string->number digits base))
        (cond [(or (not n) (not (exact-nonnegative-integer? n)) (= n 0) (> n #x10FFFF) (<= #xD800 n #xDFFF)) "\uFFFD"]
              [else (string (integer->char n))])]
       [else (hash-ref (force entities) value input)])]))

(module+ test
  (require rackunit)
  (check-equal? (escape-html "a<b&\"c\">") "a&lt;b&amp;&quot;c&quot;&gt;")
  (check-equal? (unescape-string "a\\*b &amp; &#65; &#x42; &nope; \\q") "a*b & A B &nope; \\q")
  (check-equal? (normalize-label "  Foo\t BAR ẞ ") "FOO BAR SS")
  (check-equal? (entity->string "&#0;") "\uFFFD")
  (check-equal? (java-trim "\u0001 a b\n") "a b")
  (check-true (punctuation-char? #\!))
  (check-false (punctuation-char? #\a))
  (check-equal? (skip-space-tab-backwards "a  " 2 0) 0))
