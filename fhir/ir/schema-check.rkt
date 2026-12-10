#lang racket/base

;;; ir/schema-check.rkt — type-directed verification of a program's steps against FHIR's types
;;; (ir/check's `#:step-check`), as MLIR's op verifiers hold an op to the types it names.
;;;
;;; A step that names a type says something the type must make true; this module says whether it
;;; does, from the registered types' schemas (fhir/model/registry), worked out again here and not
;;; asked of the pass that made the step (translation validation: the checker is not the compiler).
;;;   (step-field Key Many? T)   T is a registered type; a field of T (its own or an ancestor's, as
;;;                              the schemas list them) is named Key and is no choice member; it
;;;                              repeats (max other than 1) exactly when Many?
;;;   (step-choice Name T Keys)  T's choice element Name has exactly the member keys Keys, in the
;;;                              order the schemas list them
;;;   any other step             names no type: nothing to check
;;; A program carrying a step its type makes impossible is refused before it runs: the language's
;;; lowering verifies what it makes (fhirpath's ir.rkt), and the harness every program it runs.

(require racket/contract racket/list
         "ast.rkt"
         (only-in fhir/model/registry type-schema-of)
         (only-in fhir/model/schema type-schema-parent type-schema-fields
                  schema-field-name schema-field-max schema-field-choice-base))

(provide (contract-out
          [fhir-step-problem (-> any/c (or/c #f string?))]))

;; fields-of : Symbol -> (listof SchemaField) | #f   a type's fields, its own then its ancestors',
;; or #f when no type of that name is registered
(define (fields-of type)
  (and (type-schema-of type)
       (let loop ([t type] [acc '()])
         (define sch (type-schema-of t))
         (if (not sch) acc (loop (type-schema-parent sch) (append acc (type-schema-fields sch)))))))

;; fhir-step-problem : Step -> String | #f   what is wrong with a step, by the types it names
(define (fhir-step-problem s)
  (cond
    [(step-field? s)
     (define-values (key many? type) (values (step-field-key s) (step-field-many? s) (step-field-type s)))
     (define fields (fields-of type))
     (define f (and fields (for/first ([f (in-list fields)]
                                       #:when (and (eq? (schema-field-name f) key) (not (schema-field-choice-base f))))
                             f)))
     (cond [(not fields) (format "step ~a: no type ~a is registered" key type)]
           [(not f) (format "step ~a: ~a has no element ~a" key type key)]
           [(not (eq? many? (not (eqv? (schema-field-max f) 1))))
            (format "step ~a: ~a.~a ~a, the step says it ~a" key type key
                    (if many? "holds one value" "repeats") (if many? "repeats" "holds one value"))]
           [else #f])]
    [(step-choice? s)
     (define-values (name type keys) (values (step-choice-name s) (step-choice-type s) (step-choice-keys s)))
     (define fields (fields-of type))
     (define members (and fields (for/list ([f (in-list fields)] #:when (eq? (schema-field-choice-base f) name))
                                   (schema-field-name f))))
     (cond [(not fields) (format "step ~a: no type ~a is registered" name type)]
           [(null? members) (format "step ~a: ~a has no choice element ~a" name type name)]
           [(not (equal? members keys)) (format "step ~a: ~a's choice element ~a has the members ~a, the step reads ~a"
                                                name type name members keys)]
           [else #f])]
    [else #f]))

(module+ test
  (require rackunit (only-in fhir/r5/schemas))
  (check-false (fhir-step-problem (step-field 'name #t 'Patient)))
  (check-false (fhir-step-problem (step-field 'gender #f 'Patient)))
  (check-false (fhir-step-problem (step-field 'given #t 'HumanName)))
  (check-false (fhir-step-problem (step-dyn 'anything)))
  (check-equal? (fhir-step-problem (step-field 'gendr #f 'Patient)) "step gendr: Patient has no element gendr")
  (check-equal? (fhir-step-problem (step-field 'gender #t 'Patient)) "step gender: Patient.gender holds one value, the step says it repeats")
  (check-equal? (fhir-step-problem (step-field 'name #f 'Patient)) "step name: Patient.name repeats, the step says it holds one value")
  (check-equal? (fhir-step-problem (step-field 'x #f 'NoSuchType)) "step x: no type NoSuchType is registered")
  ;; a choice member is no field of its own here: it is read through its choice element
  (check-equal? (fhir-step-problem (step-field 'valueQuantity #f 'Observation)) "step valueQuantity: Observation has no element valueQuantity")
  (define value-members
    (for/list ([f (in-list (fields-of 'Observation))] #:when (eq? (schema-field-choice-base f) 'value)) (schema-field-name f)))
  (check-not-false (memq 'valueQuantity value-members))
  (check-false (fhir-step-problem (step-choice 'value 'Observation value-members)))
  (check-regexp-match #rx"has the members" (fhir-step-problem (step-choice 'value 'Observation (reverse value-members))))
  (check-equal? (fhir-step-problem (step-choice 'status 'Observation '(statusCode))) "step status: Observation has no choice element status"))
