#lang racket/base
;;; reader-contracts-test.rkt — the reader calls result-traverse and the temporal parsers without
;;; their contracts (their `unchecked` submodules: docs/ir-optimization-plan.md section 9); a caller
;;; OUTSIDE still gets the contracts, and a bad argument blames the caller.
(require rackunit racket/contract racket/string
         fhir/serialize/from-json
         fhir/result/result
         fhir/primitives/temporal)

;; refused-blaming-us? : thunk -> boolean   raised a contract error that names this module as blamed
(define (refused-blaming-us? thunk)
  (with-handlers ([exn:fail:contract:blame?
                   (lambda (e) (string-contains? (format "~a" (blame-positive (exn:fail:contract:blame-object e)))
                                                 "reader-contracts-test"))])
    (thunk)
    #f))

(test-case "the exported functions keep their contracts"
  (check-true (refused-blaming-us? (lambda () (from-json (hasheq) #:type "Patient"))))
  (check-true (refused-blaming-us? (lambda () (result-traverse (list 1 2)))))
  (check-true (refused-blaming-us? (lambda () (parse-t-datetime 2020 "u"))))
  (check-true (refused-blaming-us? (lambda () (parse-fhir-instant "2020-01-01T00:00:00Z" 'u))))
  (check-true (refused-blaming-us? (lambda () (parse-t-date "2020" #f))))
  (check-true (refused-blaming-us? (lambda () (parse-t-time #f "u")))))

(test-case "the unchecked forms are the same functions"
  (define-values (u:traverse u:datetime)
    (values (dynamic-require '(submod fhir/result/result unchecked) 'result-traverse)
            (dynamic-require '(submod fhir/primitives/temporal unchecked) 'parse-t-datetime)))
  (check-equal? (u:traverse (list (ok 1) (ok 2))) (result-traverse (list (ok 1) (ok 2))))
  (check-equal? (u:datetime "2020-02-29T10:00:00Z" "u") (parse-t-datetime "2020-02-29T10:00:00Z" "u"))
  (check-true (err? (u:datetime "2021-02-29T10:00:00Z" "u"))))
