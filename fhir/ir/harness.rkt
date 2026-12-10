#lang racket/base

;;; ir/harness.rkt — the differential harness: the same programs, on the same inputs, by several
;;; back ends; every difference reported (docs/core-ir.md section 7).
;;;
;;; Generalised from fhirpath's tests/evaluator-harness.rkt and cql's tests/evaluator-test.rkt,
;;; which hold two evaluators equal by comparing WHOLE outcomes, errors included, not pass counts.
;;;   An Outcome is (list 'value V) | (list 'error Message): what running gave, or the message of
;;;   what it raised (`outcome`).
;;;   A Case is (ir-case Label Program Input): Label names it in a report, Input what a
;;;   Compiled's run takes (ir/backend: the results are pushed to a sink and collected).
;;;   An Arm is a Symbol: a registered back end's name, or any name the caller's `run` knows (an
;;;   evaluator that is not an IR back end, brought in through an adapter).
;;;   A Difference is (difference Label Arm Reference Got): the first arm's outcome and another's.
;;;   A Report is (report Cases Arms (listof Difference)).
;;; The first arm is the reference. `differential` takes the procedure that runs one case on one
;;; arm; `backend-runner` is that procedure for registered back ends. Cases come from corpora or
;;; from a generator (a procedure answering the cases). With `#:verify`, every program is verified
;;; first (ir/check's `verify`, or a pass's checker): a program with problems is a Difference of
;;; the arm 'verify, whose Got is the problems.
;;;
;;; `shrink` is delta debugging's greedy half (Zeller & Hildebrandt 2002, as QuickCheck shrinks): a
;;; failing value is replaced by the first of its candidates (smaller values, the caller's to say)
;;; that still fails, until none does — what a generated difference is reported as.
;;;
;;; `tlp-partition` is ternary logic partitioning (no expected answers needed): for a collection C
;;; and a test p, C.where(p), C.where(p.not()) and C.where(p.empty()) hold C's items between them,
;;; each exactly once and each part in C's order.

(require racket/contract racket/list
         "backend.rkt")

(provide (struct-out ir-case) (struct-out difference) (struct-out report)
         (contract-out
          [outcome        (-> (-> any) (list/c (or/c 'value 'error) any/c))]
          [backend-runner (-> symbol? any/c any/c any/c)]
          [differential   (->* ((or/c (listof ir-case?) (-> (listof ir-case?))) (non-empty-listof symbol?))
                               (#:run (-> symbol? any/c any/c any/c) #:same? (-> any/c any/c boolean?)
                                #:verify (or/c #f (-> any/c list?)))
                               report?)]
          [tlp-partition  (-> list? (list/c list? list? list?) (or/c #f string?))]
          [shrink         (->* (any/c (-> any/c list?) (-> any/c any/c)) (#:limit exact-nonnegative-integer?) any/c)]
          [report-ok?     (-> report? boolean?)]
          [report-text    (->* (report?) (#:show exact-nonnegative-integer?) string?)]))

(struct ir-case (label program input) #:transparent)
(struct difference (label arm reference got) #:transparent)
(struct report (cases arms differences) #:transparent)

;; outcome : (-> Any) -> Outcome
(define (outcome thunk)
  (with-handlers ([exn:fail? (lambda (e) (list 'error (exn-message e)))])
    (list 'value (thunk))))

;; backend-runner : Symbol Program Input -> Outcome   the program compiled by the back end of this
;; name (or by the reference, when it does not support it) and run on the input, its results
;; collected from the sink
(define (backend-runner arm program input)
  (outcome (lambda ()
             (define-values (c _by) (compile-program program arm))
             (run-to-list c input))))

;; differential : (listof Case) (listof Arm) [#:run …] [#:same? …] -> Report
;; every case on every arm, each outcome compared with the first arm's
(define (differential cases* arms #:run [run backend-runner] #:same? [same? equal?] #:verify [verify #f])
  (define cases (if (procedure? cases*) (cases*) cases*))
  (define unverified
    (if verify
        (for*/list ([c (in-list cases)] [ps (in-value (verify (ir-case-program c)))] #:when (pair? ps))
          (difference (ir-case-label c) 'verify '() ps))
        '()))
  (define diffs
    (for*/list ([c (in-list cases)]
                [ref (in-value (run (car arms) (ir-case-program c) (ir-case-input c)))]
                [arm (in-list (cdr arms))]
                [got (in-value (run arm (ir-case-program c) (ir-case-input c)))]
                #:unless (same? ref got))
      (difference (ir-case-label c) arm ref got)))
  (report (length cases) arms (append unverified diffs)))

;; tlp-partition : (listof Item) (list Part Part Part) -> #f | String
;; #f when the three parts hold the whole's items between them, each exactly once (items told
;; apart by identity, as a filter keeps them), each part in the whole's order; else what is wrong
(define (tlp-partition whole parts)
  (define (subsequence? part)
    (let loop ([p part] [w whole])
      (cond [(null? p) #t] [(null? w) #f]
            [(eq? (car p) (car w)) (loop (cdr p) (cdr w))]
            [else (loop p (cdr w))])))
  (define (count-in xs x) (for/sum ([y (in-list xs)]) (if (eq? x y) 1 0)))
  (define together (apply append parts))
  (cond
    [(for/or ([p (in-list parts)] [i (in-naturals)]) (and (not (subsequence? p)) i))
     => (lambda (i) (format "part ~a is not in the collection's order (or holds an item it lacks)" i))]
    [(not (= (length together) (length whole)))
     (format "the parts hold ~a items, the collection ~a" (length together) (length whole))]
    [(for/or ([x (in-list whole)]) (and (not (= (count-in whole x) (count-in together x))) x))
     => (lambda (x) (format "~s is not held exactly as often as in the collection" x))]
    [else #f]))

;; shrink : X (X -> (listof X)) (X -> Boolean) [#:limit Natural] -> X
;; a value that fails, made smaller while it still fails: each step takes the first candidate that
;; fails (`fails?` is asked of candidates only; a candidate that raises does not fail), at most
;; `limit` steps (each candidate should be smaller, so the steps end anyway)
(define (shrink x candidates fails? #:limit [limit 1000])
  (let loop ([x x] [n 0])
    (define smaller
      (and (< n limit)
           (for/first ([c (in-list (candidates x))]
                       #:when (with-handlers ([exn:fail? (lambda (_) #f)]) (fails? c)))
             c)))
    (if smaller (loop smaller (add1 n)) x)))

;; report-ok? : Report -> Boolean   no difference
(define (report-ok? r) (null? (report-differences r)))

;; report-text : Report [#:show Natural] -> String   a line of counts, then the first differences
(define (report-text r #:show [show 5])
  (define ds (report-differences r))
  (apply string-append
         (format "~a cases on ~a arms (~a the reference): ~a differ\n"
                 (report-cases r) (length (report-arms r)) (car (report-arms r)) (length ds))
         (for/list ([d (in-list (take ds (min show (length ds))))])
           (format "  ~a ~s\n    ~a: ~s\n    got: ~s\n"
                   (difference-arm d) (difference-label d) (car (report-arms r))
                   (difference-reference d) (difference-got d)))))

(module+ test
  (require rackunit)
  ;; two back ends over a toy program (a number added to the input), one of them wrong on purpose
  ;; for negative numbers, and one that raises for zero
  (define (one f) (lambda (p) (make-compiled (lambda (x sink) (sink (f p x))))))
  (register-backend! (backend 'harness-ref (lambda (p) #t) (one (lambda (p x) (+ x p)))) #:reference? #t)
  (register-backend! (backend 'harness-good (lambda (p) #t) (one (lambda (p x) (if (zero? x) (error 'add "zero") (+ p x))))))
  (register-backend! (backend 'harness-bad (lambda (p) #t) (one (lambda (p x) (if (negative? x) (- x p) (+ x p))))))
  (define cases (for/list ([x '(-2 1 3)]) (ir-case x 10 x)))
  (define r (differential cases '(harness-ref harness-good harness-bad)))
  (check-equal? (report-cases r) 3)
  (check-false (report-ok? r))
  (check-equal? (map difference-arm (report-differences r)) '(harness-bad))
  (check-equal? (difference-reference (car (report-differences r))) '(value (8)))
  (check-equal? (difference-got (car (report-differences r))) '(value (-12)))
  ;; errors are outcomes too: compared by message
  (define r0 (differential (list (ir-case 'zero 10 0)) '(harness-ref harness-good)))
  (check-equal? (difference-got (car (report-differences r0))) '(error "add: zero"))
  (check-true (report-ok? (differential cases '(harness-ref harness-good))))
  ;; an arm that is no back end, through the caller's run
  (define (run arm p input) (outcome (lambda () (if (eq? arm 'by-hand) (+ p input) (+ input p)))))
  (check-true (report-ok? (differential cases '(by-hand by-hand-too) #:run run)))
  (check-true (regexp-match? #rx"3 cases on 3 arms [(]harness-ref the reference[)]: 1 differ" (report-text r)))
  ;; generated cases, and a verifier: a program it refuses is a difference of the arm 'verify
  (define (gen) (for/list ([x (in-range 5)]) (ir-case x (* 2 x) x)))
  (define rv (differential gen '(harness-ref harness-good) #:verify (lambda (p) (if (= p 4) '(too-big) '()))))
  (check-equal? (map difference-arm (report-differences rv)) '(verify harness-good))
  (check-equal? (difference-got (car (report-differences rv))) '(too-big))
  ;; shrinking: the smallest list (by dropping one element) that still sums past 10
  (define (drops xs) (for/list ([i (in-range (length xs))]) (append (take xs i) (drop xs (add1 i)))))
  (check-equal? (shrink '(1 9 3 8 2) drops (lambda (xs) (> (apply + xs) 10))) '(3 8))
  (check-equal? (shrink '(1 2) drops (lambda (xs) (> (apply + xs) 10))) '(1 2) "nothing smaller fails: itself")
  (check-equal? (shrink 5 (lambda (n) (list (sub1 n))) (lambda (n) (> n 0)) #:limit 2) 3)
  (check-equal? (shrink '(1 9 3) drops (lambda (xs) (if (null? xs) (error "no") (> (apply + xs) 8)))) '(9))
  ;; ternary logic partitioning
  (define a (string #\a)) (define b (string #\b)) (define c (string #\c))
  (check-false (tlp-partition (list a b c) (list (list a c) (list b) '())))
  (check-false (tlp-partition (list a a) (list (list a) '() (list a))))
  (check-equal? (tlp-partition (list a b c) (list (list c a) (list b) '()))
                "part 0 is not in the collection's order (or holds an item it lacks)")
  (check-equal? (tlp-partition (list a b c) (list (list a) (list b) '())) "the parts hold 2 items, the collection 3")
  (check-equal? (tlp-partition (list a b) (list (list a) (list a) '()))
                "\"a\" is not held exactly as often as in the collection"))
