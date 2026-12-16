#lang racket/base

;;; auth/names.rkt — SMART's names, checked when a module compiles.
;;;
;;; As `(code:<set> "x")` is a code its set holds, `(config-field "token_endpoint")` is a member of
;;; `.well-known/smart-configuration` the specification lists, `(capability "permission-v2")` one
;;; of its capabilities, and `(row table:… "grant_type")` a row of one of its tables — each the
;;; string, and a syntax error naming the ones there are when it is not one (fhir/smart/spec,
;;; generated). `(row-fixed table:… "grant_type")` is the row's "Fixed value:". A table may be
;;; named by a shorter name it was imported as (`rename-in`).

(require (for-syntax racket/base racket/string fhir/smart/spec fhir/kernel/smart-definition)
         fhir/kernel/smart-definition)

(provide config-field capability row row-fixed)

(begin-for-syntax
  (define (checked stx name known what)
    (unless (member name known)
      (raise-syntax-error #f (format "~s is not ~a; there are: ~a" name what (string-join known ", ")) stx))
    name)
  ;; a table named by its generated identifier, or by any name it was imported as (rename-in)
  (define (table-of stx id)
    (define b (identifier-binding id))
    (define v (assq (if (list? b) (cadr b) (syntax-e id)) tables))
    (unless v (raise-syntax-error #f "not one of fhir/smart/spec's tables" stx id))
    (cdr v)))

(define-syntax (config-field stx)
  (syntax-case stx ()
    [(_ name) (string? (syntax-e #'name))
     (datum->syntax stx (checked stx (syntax-e #'name) (field-names configuration-fields)
                                 "a .well-known/smart-configuration field"))]))

(define-syntax (capability stx)
  (syntax-case stx ()
    [(_ name) (string? (syntax-e #'name))
     (datum->syntax stx (checked stx (syntax-e #'name) (map smart-capability-name capabilities) "a SMART capability"))]))

(define-syntax (row stx)
  (syntax-case stx ()
    [(_ table name) (and (identifier? #'table) (string? (syntax-e #'name)))
     (datum->syntax stx (checked stx (syntax-e #'name) (table-names (table-of stx #'table))
                                 (format "a row of ~a" (syntax-e #'table))))]))

(define-syntax (row-fixed stx)
  (syntax-case stx ()
    [(_ table name) (and (identifier? #'table) (string? (syntax-e #'name)))
     (let* ([t (table-of stx #'table)]
            [n (checked stx (syntax-e #'name) (table-names t) (format "a row of ~a" (syntax-e #'table)))]
            [v (table-fixed t n)])
       (unless v (raise-syntax-error #f (format "row ~s of ~a has no fixed value" n (syntax-e #'table)) stx))
       (datum->syntax stx v))]))

(module+ test
  (require rackunit)
  (check-equal? (config-field "token_endpoint") "token_endpoint")
  (check-equal? (capability "permission-v2") "permission-v2")
  (check-equal? (row table:backend-services/obtain-access-token/request "grant_type") "grant_type")
  (check-equal? (row-fixed table:backend-services/obtain-access-token/request "grant_type") "client_credentials")
  (check-exn #rx"is not a SMART capability"
             (lambda () (expand #'(capability "permission-v3")))))
