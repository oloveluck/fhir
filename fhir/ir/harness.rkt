#lang racket/base

;;; ir/harness.rkt — the differential harness: the same programs, on the same inputs, by several
;;; back ends; every difference reported (docs/core-ir.md section 7).
;;;
;;; Generalised from fhirpath's tests/evaluator-harness.rkt and cql's tests/evaluator-test.rkt,
;;; which hold two evaluators equal by comparing WHOLE outcomes, errors included, not pass counts.
;;;   An Outcome is (list 'value V) | (list 'error Message): what running gave, or the message of
;;;   what it raised (`outcome`).
;;;   A Case is (ir-case Label Program Input): Label names it in a report, Input is the list of
;;;   arguments a Compiled's run takes.
;;;   An Arm is a Symbol: a registered back end's name, or any name the caller's `run` knows (an
;;;   evaluator that is not an IR back end, brought in through an adapter).
;;;   A Difference is (difference Label Arm Reference Got): the first arm's outcome and another's.
;;;   A Report is (report Cases Arms (listof Difference)).
;;; The first arm is the reference. `differential` takes the procedure that runs one case on one
;;; arm; `backend-runner` is that procedure for registered back ends.

(require racket/contract racket/list
         "backend.rkt")

(provide (struct-out ir-case) (struct-out difference) (struct-out report)
         (contract-out
          [outcome        (-> (-> any) (list/c (or/c 'value 'error) any/c))]
          [backend-runner (-> symbol? any/c list? any/c)]
          [differential   (->* ((listof ir-case?) (non-empty-listof symbol?))
                               (#:run (-> symbol? any/c list? any/c) #:same? (-> any/c any/c boolean?))
                               report?)]
          [report-ok?     (-> report? boolean?)]
          [report-text    (->* (report?) (#:show exact-nonnegative-integer?) string?)]))

(struct ir-case (label program input) #:transparent)
(struct difference (label arm reference got) #:transparent)
(struct report (cases arms differences) #:transparent)

;; outcome : (-> Any) -> Outcome
(define (outcome thunk)
  (with-handlers ([exn:fail? (lambda (e) (list 'error (exn-message e)))])
    (list 'value (thunk))))

;; backend-runner : Symbol Program (listof Any) -> Outcome   the program compiled by the back end
;; of this name (or by the reference, when it does not support it) and run on the input
(define (backend-runner arm program input)
  (outcome (lambda ()
             (define-values (c _by) (compile-program program arm))
             (apply (compiled-run c) input))))

;; differential : (listof Case) (listof Arm) [#:run …] [#:same? …] -> Report
;; every case on every arm, each outcome compared with the first arm's
(define (differential cases arms #:run [run backend-runner] #:same? [same? equal?])
  (define diffs
    (for*/list ([c (in-list cases)]
                [ref (in-value (run (car arms) (ir-case-program c) (ir-case-input c)))]
                [arm (in-list (cdr arms))]
                [got (in-value (run arm (ir-case-program c) (ir-case-input c)))]
                #:unless (same? ref got))
      (difference (ir-case-label c) arm ref got)))
  (report (length cases) arms diffs))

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
  (register-backend! (backend 'harness-ref (lambda (p) #t) (lambda (p) (compiled (lambda (x) (+ x p)) #f))) #:reference? #t)
  (register-backend! (backend 'harness-good (lambda (p) #t)
                              (lambda (p) (compiled (lambda (x) (if (zero? x) (error 'add "zero") (+ p x))) #f))))
  (register-backend! (backend 'harness-bad (lambda (p) #t)
                              (lambda (p) (compiled (lambda (x) (if (negative? x) (- x p) (+ x p))) #f))))
  (define cases (for/list ([x '(-2 1 3)]) (ir-case x 10 (list x))))
  (define r (differential cases '(harness-ref harness-good harness-bad)))
  (check-equal? (report-cases r) 3)
  (check-false (report-ok? r))
  (check-equal? (map difference-arm (report-differences r)) '(harness-bad))
  (check-equal? (difference-reference (car (report-differences r))) '(value 8))
  (check-equal? (difference-got (car (report-differences r))) '(value -12))
  ;; errors are outcomes too: compared by message
  (define r0 (differential (list (ir-case 'zero 10 '(0))) '(harness-ref harness-good)))
  (check-equal? (difference-got (car (report-differences r0))) '(error "add: zero"))
  (check-true (report-ok? (differential cases '(harness-ref harness-good))))
  ;; an arm that is no back end, through the caller's run
  (define (run arm p input) (outcome (lambda () (if (eq? arm 'by-hand) (+ p (car input)) (+ (car input) p)))))
  (check-true (report-ok? (differential cases '(by-hand by-hand-too) #:run run)))
  (check-true (regexp-match? #rx"3 cases on 3 arms [(]harness-ref the reference[)]: 1 differ" (report-text r))))
