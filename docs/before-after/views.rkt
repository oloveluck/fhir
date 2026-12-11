#lang racket/base
;; SQL on FHIR: five views over the eCQM patients' resources, and two wide views over US Core's examples twenty times.
;; Each tree's default engine.
(require racket/list (only-in fhir/model/registry pin-registered-types!) (only-in fhir/r4/schemas)
         (only-in fhir/serialize/from-json from-json) (only-in fhir/result/result ok? ok-value)
         "views-material.rkt" "common.rkt")
(pin-registered-types!)
(define eval-view (dynamic-require 'sql-on-fhir/view 'eval-view))
(define (typed js) (let ([r (from-json js #:lenient? #t)]) (and (ok? r) (ok-value r))))
(define read-view (dynamic-require 'sql-on-fhir/definition 'read-view))
(define (strict js) (let ([v (read-view js)]) (if (list? v) (error 'view "~a" v) v)))
(define (jobs views json) (for/list ([v (in-list views)]) (cons (strict v) (filter values (map typed (of-type json (hash-ref v 'resource)))))))
(define ecqm (jobs ecqm-views ecqm-json))
(define wide (jobs wide-views (append* (for/list ([i 20]) us-core-json))))
(define (rows js) (for/sum ([j (in-list js)]) (length (eval-view (car j) (cdr j)))))
(report (format "views: five over the eCQM data (~a resources, ~a rows)" (for/sum ([j ecqm]) (length (cdr j))) (rows ecqm)) (least 15 20 (lambda () (rows ecqm))) "ms")
(report (format "views: two wide ones over US Core x20 (~a resources, ~a rows)" (for/sum ([j wide]) (length (cdr j))) (rows wide)) (least 15 3 (lambda () (rows wide))) "ms")
