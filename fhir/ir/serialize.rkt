#lang racket/base

;;; ir/serialize.rkt — an IR program as bytes, and back (docs/core-ir.md 3.6).
;;;
;;; The IR is prefab structs, so a program is literal data and racket/fasl writes it as it is. What
;;; is written is an ir-unit: the IR's version (ast.rkt `ir-version`), the FHIR release the program
;;; was lowered for, and the program. Reading a unit of another version is an error that says so:
;;; a back end must not run a program whose forms it may read otherwise. (JSON, for back ends
;;; outside Racket, comes later.)

(require racket/contract racket/fasl
         "ast.rkt")

(provide (contract-out
          [ir->bytes (->* (program?) (#:release (or/c #f symbol?)) bytes?)]
          [bytes->ir (-> bytes? ir-unit?)]))

;; ir->bytes : Program [#:release Symbol|#f] -> Bytes
(define (ir->bytes p #:release [release #f])
  (s-exp->fasl (ir-unit ir-version release p)))

;; bytes->ir : Bytes -> IrUnit
(define (bytes->ir b)
  (define u (with-handlers ([exn:fail? (lambda (e) (raise-arguments-error 'bytes->ir "not a serialised IR unit"
                                                                         "reason" (exn-message e)))])
              (fasl->s-exp b)))
  (unless (ir-unit? u) (raise-arguments-error 'bytes->ir "not a serialised IR unit" "read" u))
  (unless (equal? (ir-unit-version u) ir-version)
    (raise-arguments-error 'bytes->ir "the unit is of another IR version"
                           "its version" (ir-unit-version u) "this IR's" ir-version))
  u)

(module+ test
  (require rackunit)
  (define p (expr-program '($focus $this $index $total) (ty-coll 'Any)
                          (ir-each 'filter (ir-nav (ir-var '$focus '(0 . 0) #f) (step-field 'name #t 'Patient) #f) '$this
                                   (ir-call 'fp.op.= (list (ir-nav (ir-var '$this '(0 . 0) #f) (step-dyn 'use) #f)
                                                           (ir-lit (lit-quantity (lit-decimal "1.50") "mg") 'Any
                                                                   (ir-fused (list (ir-loc "a" 1 1 1 2) (ir-loc "a" 1 9 9 3)))))
                                            (ir-loc "a.fhirpath" 1 5 5 10))
                                   #f)))
  ;; the round trip: the same program (every field, positions and slots included), its version and
  ;; release beside it
  (define u (bytes->ir (ir->bytes p #:release 'R4)))
  (check-equal? (ir-unit-program u) p)
  (check-equal? (ir-unit-release u) 'R4)
  (check-equal? (ir-unit-version u) ir-version)
  (check-exn #rx"another IR version" (lambda () (bytes->ir (s-exp->fasl (ir-unit (+ 1 ir-version) #f p)))))
  (check-exn #rx"not a serialised IR unit" (lambda () (bytes->ir #"nonsense")))
  (check-exn #rx"not a serialised IR unit" (lambda () (bytes->ir (s-exp->fasl 42)))))
