#lang racket/base

;;; example-roundtrip-r6.rkt — round-trip the R6 core package (the fourth ballot, 6.0.0-ballot4)
;;; against the R6 types: every resource it holds read, written and read again the same. HL7's
;;; example corpus is vendored for R4 and R5 only, so R6 has the package alone.
;;; A process of its own: a process holds one FHIR version's types.

(require (only-in fhir/spec-package spec-package-path))
(require rackunit
         (only-in fhir/r6/types)                         ; register the R6 types
         (only-in fhir/tests/example-harness run-package))

(define r6-tgz (spec-package-path "hl7.fhir.r6.core.tgz"))

(define (report)
  (define-values (pp pf) (run-package r6-tgz #:tower 'fhir/r6/types))
  (printf "R6 core pkg : ~a/~a round-trip\n" pp (+ pp (length pf)))
  (for ([f (in-list (if (> (length pf) 20) (list-tail pf (- (length pf) 20)) pf))]) (printf "  FAIL ~a (~a)\n" (car f) (cdr f)))
  (values pp pf))

(module+ main
  (define-values (_passed failures) (report))
  (unless (null? failures) (exit 1)))

(module+ test
  (define-values (pp pf) (report))
  (check-true (>= pp 2805) "fewer R6 core-package resources round-trip")
  (check-equal? (length pf) 0 "R6 core-package round-trip failures"))
