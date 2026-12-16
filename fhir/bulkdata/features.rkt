#lang racket/base

;;; bulkdata/features.rkt — what of Bulk Data Access 2.0.0 is done: a row for EVERYTHING generated
;;; from its package (bulkdata/guide/): each extension, operation, code set and requirement
;;; statement. `racket -l fhir/bulkdata/features` prints it; the test holds it both ways
;;; (kernel/feature-table.rkt's laws). The behaviour is fhir-server's http/bulk-export.rkt (the
;;; kick-off, status, manifest and files of an export over the store) and store/ig-server.rkt
;;; (`#:bulk-export?`: the guide's statement imported, the exports served and advertised).

(require racket/contract "../kernel/feature-table.rkt")

(provide (struct-out feature)
         (contract-out [features (listof feature?)]))

(define export '("fhir" "http/bulk-export.rkt"))
(define generated-server '("fhir" "store/ig-server.rkt"))
(define plan '("fhir" "store/ig-plan.rkt"))
(define (at file definition) (append file (list definition)))

(define features
  (append
   (rows 'extension 'server 'yes
         (list "capabilitystatement-expectation" (at plan "expectation-of") "SHOULD on each export the guide's statement asks for: what a gap is reported at"))
   (rows 'operation 'export 'yes
         (list "export" (at export "bulk-export-handler") "[base]/$export: every resource of each type the store holds")
         (list "patient-export" (at export "bulk-export-handler") "[base]/Patient/$export: the Patient compartment of every patient, or of those a POST names")
         (list "group-export" (at export "bulk-export-handler") "[base]/Group/[id]/$export: the compartment of the group's active members that are Patients"))
   (rows 'code-set 'export 'no
         "include-associated-data")                            ; refused (or, leniently, said in the error file)
   (rows 'code-set 'export 'yes
         (list "issue-type" (at export "bulk-export-handler") "a refusal's, a failed job's and a lenient request's OperationOutcome")
         (list "issue-severity" (at export "bulk-export-handler") ""))
   (rows 'statement 'server 'yes
         (list "bulk-data" (at generated-server "make-ig-server") "a server asked to export imports it: its three exports are served or are gaps, and the instance statement instantiates it"))))

(module+ main (print-features features "about showing something"))

(module+ test
  (require rackunit "guide/extensions.rkt" "guide/operations.rkt" "guide/codes.rkt" "guide/serving.rkt"
           "../kernel/extension-definition.rkt" "../kernel/code-set.rkt")
  (check-equal? (table-problems features
                                (map extension-definition-name extension-definitions)
                                (map (lambda (od) (hash-ref od 'id)) operation-definitions)
                                3
                                #:more (list (cons 'code-set (map code-set-name code-sets))
                                             (cons 'statement (map (lambda (c) (hash-ref c 'id)) capability-statements))))
                '()))
