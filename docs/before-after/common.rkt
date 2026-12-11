#lang racket/base
;; shared by the before/after scripts: CPU time outside collection, the least of several rounds
(provide cpu least report)
(define (cpu) (- (current-process-milliseconds) (current-gc-milliseconds)))
;; batch-ms : natural (-> any) -> ms   what `reps` runs took
(define (batch-ms reps thunk)
  (collect-garbage 'minor)
  (define t0 (cpu))
  (for ([_ (in-range reps)]) (thunk))
  (- (cpu) t0))
;; least : natural natural (-> any) -> ms a run
;; the least of `rounds` rounds; a round is at least `reps` runs and at least a fifth of a second
;; (the clock counts whole milliseconds)
(define (least rounds reps thunk)
  (thunk)
  (define n (let grow ([n reps]) (if (>= (batch-ms n thunk) 200) n (grow (* 2 n)))))
  (for/fold ([b +inf.0]) ([_ (in-range rounds)])
    (min b (/ (batch-ms n thunk) (exact->inexact n)))))
(define (report name value unit) (printf "~a\t~a\t~a\n" name (real->decimal-string value 3) unit) (flush-output))
