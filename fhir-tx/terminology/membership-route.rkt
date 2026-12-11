#lang racket/base

;;; membership-route.rkt — which route $validate-code takes to a value set's members. A module of its
;;; own so that the service can ask without loading the Core IR's route (membership.rkt), which it
;;; loads the first time the answer is not #f.

(require racket/contract)
(provide (contract-out [current-membership (parameter/c (or/c #f 'ir 'ir-scan))]))

;; current-membership : (parameter #f | 'ir | 'ir-scan)   FHIR_TX_MEMBERSHIP, else #f: the service's
;; own scan over the Members (the default); 'ir — the membership-program on membership-index;
;; 'ir-scan — on membership-scan
(define current-membership
  (make-parameter (case (getenv "FHIR_TX_MEMBERSHIP")
                    [("ir") 'ir] [("ir-scan") 'ir-scan] [else #f])))

(module+ test
  (require rackunit)
  (check-true (and (memq (current-membership) '(#f ir ir-scan)) #t))
  (check-equal? (parameterize ([current-membership 'ir-scan]) (current-membership)) 'ir-scan))
