#lang racket/base
;; the mapping language: the tutorial's cases, matchbox's maps over their sources, three maps over large inputs.
;; Each tree's default engine; FML_ENGINE=ir is the opt-in route where the tree has it.
(require "fml-workloads.rkt" "common.rkt")
(for ([w (in-list workloads)])
  (define cases (workload-cases w))
  (for ([c cases]) (prepare! c))
  (define (run) (for ([c (in-list cases)]) (prepare! c) (run-case c)))
  (if (eq? (workload-name w) 'big)
      (for ([c (in-list cases)])
        (prepare! c)
        (report (format "fml ~a" (wcase-name c)) (least 9 1 (lambda () (run-case c))) "ms"))
      (report (format "fml ~a (per case; ~a cases)" (workload-name w) (length cases)) (/ (* 1000 (least 11 3 run)) (length cases)) "µs")))
