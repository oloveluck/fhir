#lang racket/base

;;; kernel/smart-definition.rkt — SMART App Launch as data: what fhir/smart/spec.rkt is made of.
;;;
;;; fhir/smart/spec.rkt is GENERATED (codegen/smart-spec.rkt, `raco fhir regen smart`) from the
;;; lists and tables of SMART App Launch's Markdown source. These are its shapes, and the few
;;; questions asked of them.
;;;
;;; A Capability is (smart-capability name group experimental?)
;;;   name : string   `launch-ehr`, `client-confidential-asymmetric`, `permission-v2` …
;;;   group : string  the heading it is listed under ("Launch Modes", "Client Types", "Permissions" …)
;;; A Field is (smart-field name obligation)   a `.well-known/smart-configuration` member
;;;   obligation : 'required | 'conditional | 'recommended | 'optional
;;; A Permission is (smart-permission letter name interactions)
;;;   letter : char   #\c #\r #\u #\d #\s, in the specification's order
;;;   name : string   "create", "read" …
;;;   interactions : (listof (cons level interaction))   e.g. ("instance" . "vread")
;;; A V1 is (smart-v1 suffix permissions)   v1's `.read` as v2's "rs"
;;; A Table is (smart-table name rows)
;;; A Row is (smart-row name required? fixed)   fixed : string | #f (a "Fixed value:")

(require racket/contract racket/list)

(provide
 (struct-out smart-capability) (struct-out smart-field) (struct-out smart-permission)
 (struct-out smart-v1) (struct-out smart-table) (struct-out smart-row)
 (contract-out
  ;; table-names : Table -> (listof string)   its rows' names, in order
  [table-names (-> smart-table? (listof string?))]
  ;; table-required : Table -> (listof string)   the names of its required rows
  [table-required (-> smart-table? (listof string?))]
  ;; table-fixed : Table string -> string | #f   the fixed value of a row (#f: none, or no such row)
  [table-fixed (-> smart-table? string? (or/c string? #f))]
  ;; field-names : (listof Field) [obligation] -> (listof string)
  [field-names (->* ((listof smart-field?)) ((or/c #f symbol?)) (listof string?))]))

(struct smart-capability (name group experimental?) #:prefab)
(struct smart-field (name obligation) #:prefab)
(struct smart-permission (letter name interactions) #:prefab)
(struct smart-v1 (suffix permissions) #:prefab)
(struct smart-table (name rows) #:prefab)
(struct smart-row (name required? fixed) #:prefab)

(define (table-names t) (map smart-row-name (smart-table-rows t)))
(define (table-required t) (for/list ([r (in-list (smart-table-rows t))] #:when (smart-row-required? r)) (smart-row-name r)))
(define (table-fixed t name)
  (for/first ([r (in-list (smart-table-rows t))] #:when (equal? (smart-row-name r) name)) (smart-row-fixed r)))
(define (field-names fields [obligation #f])
  (for/list ([f (in-list fields)] #:when (or (not obligation) (eq? obligation (smart-field-obligation f))))
    (smart-field-name f)))

(module+ test
  (require rackunit)
  (define t (smart-table "x" (list (smart-row "a" #t "v") (smart-row "b" #f #f))))
  (check-equal? (table-names t) '("a" "b"))
  (check-equal? (table-required t) '("a"))
  (check-equal? (table-fixed t "a") "v")
  (check-false (table-fixed t "c"))
  (check-equal? (field-names (list (smart-field "x" 'required) (smart-field "y" 'optional)) 'required) '("x")))
