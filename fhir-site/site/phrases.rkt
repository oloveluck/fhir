#lang racket/base
;;; phrases.rkt — the IG Publisher's words: the phrases its renderers write (`rendering-phrases`
;;; of HL7's FHIR core library, `org.hl7.fhir.utilities` 7.0.10, the version the publisher's jar
;;; carries; Apache-2.0, `phrases/SOURCE.txt`), and how a phrase is filled in.
;;;
;;; A phrase is filled in as the library does it (I18nBase.formatMessageForLocale): the text
;;; trimmed, then given to Java's MessageFormat with the arguments — `{n}` is the n-th argument,
;;; `''` a quote, and a single quote begins text read as it is up to the next single quote (or to
;;; the end: "it's type: {0}" leaves `{0}` as it stands, as Java does). A phrase of no argument is
;;; filled in with one null argument, so a `{0}` in it reads "null".
;;;
;;; Data:
;;;   A Phrases is (hash string -> string): key -> text, a properties file read.
;;;   An Argument is a string, an exact integer (written with a grouping comma every three digits,
;;;   as MessageFormat writes a number in English), or #f (null).

(require racket/contract racket/runtime-path racket/string racket/list racket/file)

(provide (contract-out
          [read-properties (-> string? (hash/c string? string?))]
          [phrases (-> (hash/c string? string?))]
          [phrase (->* (string?) () #:rest (listof (or/c string? exact-integer? #f)) string?)]
          [message-format (-> string? (listof (or/c string? exact-integer? #f)) string?)]))

(define-runtime-path english "phrases/rendering-phrases.properties")

;; read-properties : string -> Phrases   a properties file's text, as the files of this kind are
;; written (one `key = value` a line, `#` comments; no line continues and nothing is escaped)
(define (read-properties text)
  (for*/fold ([h (hash)]) ([line (in-list (string-split text "\n"))]
                           [line (in-value (string-trim line #:right? #f))]
                           #:unless (or (string=? (string-trim line) "")
                                        (regexp-match? #rx"^[ \t]*[#!]" line)))
    (define m (regexp-match #px"^[ \t]*([^=: \t]+)[ \t]*[=:]?[ \t]*(.*)$" line))
    (if m (hash-set h (cadr m) (string-trim (caddr m) #:left? #f #:right? #t)) h)))

(define the-phrases #f)
;; phrases : -> Phrases   the English phrases, read once
(define (phrases)
  (unless the-phrases (set! the-phrases (read-properties (file->string english))))
  the-phrases)

;; phrase : string Argument ... -> string   a phrase filled in; a key the file lacks is itself
(define (phrase key . args)
  (define text (hash-ref (phrases) key #f))
  (if text
      (message-format (string-trim text) (if (null? args) (list #f) args))
      key))

;; message-format : string (listof Argument) -> string   (java.text.MessageFormat.format)
(define (message-format pattern args)
  (define n (string-length pattern))
  (define out (open-output-string))
  (let loop ([i 0] [quoted? #f])
    (when (< i n)
      (define c (string-ref pattern i))
      (cond
        [(char=? c #\')
         (if (and (< (add1 i) n) (char=? (string-ref pattern (add1 i)) #\'))
             (begin (write-char #\' out) (loop (+ i 2) quoted?))
             (loop (add1 i) (not quoted?)))]
        [quoted? (write-char c out) (loop (add1 i) quoted?)]
        [(char=? c #\{)
         (define close (let find ([j (add1 i)]) (cond [(>= j n) #f] [(char=? (string-ref pattern j) #\}) j] [else (find (add1 j))])))
         (define inside (and close (substring pattern (add1 i) close)))
         (define index (and inside (string->number (string-trim (car (string-split inside "," #:trim? #f))))))
         (cond
           [(and index (exact-nonnegative-integer? index) (< index (length args)))
            (write-string (argument-text (list-ref args index)) out)
            (loop (add1 close) #f)]
           [(and index close)
            (write-string (string-append "{" (number->string index) "}") out)
            (loop (add1 close) #f)]
           [else (write-char c out) (loop (add1 i) #f)])]
        [else (write-char c out) (loop (add1 i) quoted?)])))
  (get-output-string out))

;; argument-text : Argument -> string
(define (argument-text a)
  (cond
    [(string? a) a]
    [(exact-integer? a) (grouped a)]
    [else "null"]))

;; grouped : integer -> string   "1,234,567"
(define (grouped k)
  (define digits (number->string (abs k)))
  (define parts
    (let loop ([s digits] [acc '()])
      (if (<= (string-length s) 3)
          (cons s acc)
          (loop (substring s 0 (- (string-length s) 3)) (cons (substring s (- (string-length s) 3)) acc)))))
  (string-append (if (negative? k) "-" "") (string-join parts ",")))

(module+ test
  (require rackunit)
  (check-equal? (message-format "Publisher: {0}" '("HL7")) "Publisher: HL7")
  (check-equal? (message-format "Status" '(#f)) "Status")
  (check-equal? (message-format "has profiles on it's type: {0}" '("x")) "has profiles on its type: {0}")
  (check-equal? (message-format "a <a href=''{3}''>{3}</a>" '("a" "b" "c" "u")) "a <a href='u'>u</a>")
  (check-equal? (message-format "{0} and {1}" '("x")) "x and {1}")
  (check-equal? (message-format "{0} items" '(12345)) "12,345 items")
  (check-equal? (message-format "{0}" '(#f)) "null")
  (check-equal? (phrase "MATURITY_PUBLISHER" "HL7") "Publisher: HL7")
  (check-equal? (phrase "_NA") "n/a")
  (check-equal? (phrase "NO_SUCH_KEY_HERE") "NO_SUCH_KEY_HERE")
  (check-equal? (hash-ref (read-properties "# c\nA = x y \nB=2\n\nC  =  three") "A") "x y")
  (check-equal? (hash-ref (read-properties "B=2") "B") "2"))
