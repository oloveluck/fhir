#lang racket/base
;;; commonmark-test.rkt — fhir/site/commonmark held to the IG Publisher's own MarkDownProcessor:
;;; every case of commonmark-corpus.json (IPS 2.0.1's resource descriptions, the CommonMark spec
;;; examples commonmark-java 0.21.0 is tested with, the GFM table examples, its regression files)
;;; with what process(text, "") and markdownToSafeHtml(text) answered, written by
;;; commonmark/Oracle.java with the publisher's jar (commonmark-SOURCE.txt says how). Each answer
;;; ours must equal, or the case is under a named class below with its count; a difference under no
;;; class fails. Floors only rise.

(require rackunit racket/runtime-path racket/list racket/string json fhir/site/commonmark)

(define-runtime-path corpus-file "commonmark-corpus.json")
(define corpus (call-with-input-file corpus-file read-json))

;; classes : (listof (cons symbol (string string string -> boolean)))   name, and whether a
;; difference (the case's name, ours, theirs) is of it
(define classes '())

;; group : string -> string   the part of a case's name before its number
(define (group name) (let ([parts (string-split name "/")]) (string-join (drop-right parts 1) "/")))

(define (judge entry key ours)
  (define theirs (hash-ref entry key))
  (cond [(equal? ours theirs) 'same]
        [(for/first ([c (in-list classes)] #:when ((cdr c) (hash-ref entry 'name) ours theirs)) (car c))]
        [else 'unclassed]))

(define results
  (for*/list ([entry (in-list corpus)]
              [key (in-list '(process safe))])
    (define text (hash-ref entry 'text))
    (define ours (with-handlers ([exn:fail? (lambda (e) (format "raised: ~a" (exn-message e)))])
                   (if (eq? key 'process) (commonmark->html text) (commonmark->safe-html text))))
    (list (hash-ref entry 'name) key (judge entry key ours) ours (hash-ref entry key))))

(define (count-of pred) (length (filter pred results)))
(define (same-in prefix key)
  (count-of (lambda (r) (and (string-prefix? (first r) prefix) (eq? (second r) key) (eq? (third r) 'same)))))
(define (total-in prefix key)
  (count-of (lambda (r) (and (string-prefix? (first r) prefix) (eq? (second r) key)))))

(printf "commonmark: ~a\n"
        (string-join
         (for*/list ([prefix (in-list '("ips/" "spec/" "gfm-table/" "regression/"))]
                     [key (in-list '(safe process))])
           (format "~a~a ~a/~a" prefix key (same-in prefix key) (total-in prefix key)))
         ", "))

(test-case "nothing under no class"
  (define unclassed (filter (lambda (r) (eq? (third r) 'unclassed)) results))
  (for ([r (in-list (take unclassed (min 5 (length unclassed))))])
    (printf "~a (~a)\n  ours:   ~s\n  theirs: ~s\n" (first r) (second r) (fourth r) (fifth r)))
  (check-equal? (length unclassed) 0))

(test-case "IPS's descriptions, both entries, all"
  (check-equal? (same-in "ips/" 'safe) 73)
  (check-equal? (same-in "ips/" 'process) 73))

(test-case "floors: every case of each group, both entries"
  (for ([g (in-list '(("spec/" . 652) ("gfm-table/" . 8) ("regression/" . 35)))])
    (for ([key (in-list '(safe process))])
      (check-true (>= (same-in (car g) key) (cdr g)) (format "~a~a" (car g) key)))))
