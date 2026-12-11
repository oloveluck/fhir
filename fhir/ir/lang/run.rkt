#lang racket/base

;;; run.rkt — `racket file.ir [--backend b] [input.json]`: a `#lang fhir/ir` module's main
;;; (docs/core-ir.md 3.6).
;;;
;;; With an input (a file of FHIR JSON — a resource, a Bundle, a list of resources — or `-` for
;;; standard input), the program is run on the back end named (its dialect's first, by default)
;;; and its answer printed as JSON (FHIR's element order, indented); with none, the program's
;;; canonical text (fhir/ir/print `ir->text`) is printed: what the file says, as the IR writes it.

(require racket/cmdline racket/contract json
         (only-in fhir/ir/ast ir-unit-release ir-unit-program)
         (only-in fhir/ir/print ir->text)
         (only-in fhir/serialize/fhir-json write-fhir-json)
         fhir/ir/lang/dialect)

(provide (contract-out [run-main (->* (symbol? any/c) ((vectorof string?)) void?)]
                       [run-unit (-> symbol? any/c (or/c #f symbol?) jsexpr? jsexpr?)]))

;; run-main : Symbol Unit [(vectorof String)] -> Void
(define (run-main name unit [argv (current-command-line-arguments)])
  (define backend #f)
  (define input
    (command-line
     #:program "fhir/ir"
     #:argv argv
     #:once-each
     [("--backend" "-b") b "the back end to run on (the dialect's first by default)" (set! backend (string->symbol b))]
     #:args ([input #f]) input))
  (cond
    [(not input) (display (ir->text unit))]
    [else
     (define json (if (equal? input "-") (read-json) (call-with-input-file input read-json)))
     (write-fhir-json (run-unit name unit backend json) #:indent 2)
     (newline)]))

;; run-unit : Symbol Unit Symbol|#f JSON -> JSON   the unit's program run by its dialect on a back end
(define (run-unit name unit backend json)
  (define d (dialect-named name))
  (define run (ir-dialect-run d))
  (unless run (raise-user-error 'fhir/ir "a ~a program cannot be run from its text alone (the dialect verifies it; its language runs it)" name))
  (define b (or backend (car (ir-dialect-backends d))))
  (unless (memq b (ir-dialect-backends d))
    (raise-user-error 'fhir/ir "the dialect ~a has no back end ~a: it runs on ~a" name b (ir-dialect-backends d)))
  ((ir-dialect-prepare! d) (ir-unit-release unit))
  (run ((ir-dialect-ready d) (ir-unit-program unit)) b json))
