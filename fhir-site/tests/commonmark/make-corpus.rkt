#lang racket/base
;;; make-corpus.rkt — writes tests/commonmark-corpus.json: the texts fhir/site/commonmark is held to.
;;; The expected HTML is NOT written here: Oracle.java (the IG Publisher's own MarkDownProcessor)
;;; adds it to each case afterwards (tests/commonmark-SOURCE.txt says how).
;;;
;;;   racket make-corpus.rkt <commonmark-java checkout> <ips-descriptions.json> <out.json>
;;;
;;; <commonmark-java checkout>: github.com/commonmark/commonmark-java at tag
;;; commonmark-parent-0.21.0 (its commonmark-test-util resources: spec.txt, gfm-spec.txt and the two
;;; regression files, read as its own ExampleReader reads them). <ips-descriptions.json>: a JSON
;;; array of {k, md} (a resource of IPS 2.0.1 and its description, as the IG Publisher wrote them
;;; into _data/resources.json).
;;;
;;; A Case is {name, text}: names are ips/<resource>, spec/<n>, gfm-table/<n>, regression/<file>/<n>.

(require racket/list racket/string racket/file json)

;; examples : path -> (listof (list section info source))   ExampleReader.read, in Racket
(define marker "```````````````````````````````` example")
(define (examples file)
  (define-values (out state src)
    (for/fold ([out '()] [state 'before] [src '()]) ([line (in-list (file->lines file))])
      (case state
        [(before) (if (string-prefix? line marker)
                      (values out (cons 'source (string-trim (substring line (string-length marker)))) '())
                      (values out 'before src))]
        [else
         (match-state out state src line)])))
  (reverse out))

;; the states after the marker: ('source . info) reading the text, ('html . info) skipping the html
(define (match-state out state src line)
  (cond
    [(eq? (car state) 'source)
     (if (equal? line ".")
         (values out (cons 'html (cdr state)) src)
         (values out state (cons (string-append (string-replace line "\u2192" "\t") "\n") src)))]
    [else
     (if (equal? line "````````````````````````````````")
         (values (cons (list (cdr state) (apply string-append (reverse src))) out) 'before '())
         (values out state src))]))

(module+ main
  (define args (current-command-line-arguments))
  (define root (build-path (vector-ref args 0) "commonmark-test-util" "src" "main" "resources"))
  (define ips (call-with-input-file (vector-ref args 1) read-json))
  (define (cases prefix exs [keep (lambda (info) #t)])
    (for/list ([e (in-list exs)] [i (in-naturals 1)] #:when (keep (car e)))
      (hasheq 'name (format "~a/~a" prefix i) 'text (cadr e))))
  (define corpus
    (append
     (for/list ([c (in-list ips)]) (hasheq 'name (string-append "ips/" (hash-ref c 'k)) 'text (hash-ref c 'md)))
     (cases "spec" (examples (build-path root "spec.txt")))
     (cases "gfm-table" (examples (build-path root "gfm-spec.txt")) (lambda (info) (string-contains? info "table")))
     (cases "regression/cmark" (examples (build-path root "cmark-regression.txt")))
     (cases "regression/commonmark.js" (examples (build-path root "commonmark.js-regression.txt")))))
  (call-with-output-file (vector-ref args 2) #:exists 'truncate
    (lambda (o) (write-json corpus o)))
  (printf "~a cases\n" (length corpus)))
