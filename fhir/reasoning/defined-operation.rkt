#lang racket/base

;;; reasoning/defined-operation.rkt — an operation a guide defines, answered by the guide's logic.
;;;
;;; An OperationDefinition says what an operation takes and answers. FHIR's `cqf-library` extension
;;; (generated: reasoning/cpg/extensions.rkt) is "a reference to a Library containing the formal
;;; logic used by the artifact": an OperationDefinition that carries it says where its answers come
;;; from, and this module makes the operation from the two — no handler is written.
;;;
;;;   - each `out` parameter is the value of an Expression read in that Library through the
;;;     Expression seam: the `cqf-expression` the parameter carries ("an expression that, when
;;;     evaluated, provides the value for the element on which it appears" — read, for a
;;;     parameter, as the value the operation answers for it), else the Library's definition of
;;;     the parameter's own name, as `Library/$evaluate` names its answers;
;;;   - each `in` parameter given is the Library's parameter of that name, as `$evaluate` takes
;;;     its `parameters`;
;;;   - the subject is the resource an instance-level call is made on (a Patient), else the `in`
;;;     parameter `subject`.
;;; The answer is a Parameters resource of the `out` parameters (a value under the key its
;;; declared type names; a resource as `resource`; several values, the parameter repeated), or,
;;; by FHIR's own rule, the resource itself when the one output is named `return`.

(require racket/contract racket/list racket/string
         "../kernel/extension-definition.rkt" "../kernel/code-set.rkt"
         "cpg/extensions.rkt" "cpg/codes.rkt"
         "../operation.rkt" "../expression.rkt" "../context.rkt" "../data-source.rkt")

(provide (contract-out
          ;; logic-defined? : OperationDefinition -> boolean   it names the Library its logic is in
          [logic-defined? (-> any/c boolean?)]
          ;; defined-operation : OperationDefinition -> operation
          [defined-operation (-> hash? operation?)]))

(define use:in (code:operation-parameter-use "in"))
(define use:out (code:operation-parameter-use "out"))

(define (libraries-of od) (filter string? (extension-values od ext:cqf-library)))
(define (logic-defined? od)
  (and (hash? od) (equal? (hash-ref od 'resourceType #f) "OperationDefinition") (pair? (libraries-of od))))

(define (parameters-of od use)
  (filter (lambda (p) (and (hash? p) (equal? (hash-ref p 'use #f) use) (string? (hash-ref p 'name #f))))
          (let ([ps (hash-ref od 'parameter '())]) (if (list? ps) ps '()))))

;; value-key : type-code -> symbol   where a Parameters entry holds a value of that type
(define (value-key type)
  (if (and (string? type) (char-lower-case? (string-ref type 0)))
      (string->symbol (string-append "value" (string-upcase (substring type 0 1)) (substring type 1)))
      (if (and (string? type) (memq (string->symbol type) datatypes))
          (string->symbol (string-append "value" type))
          'resource)))
;; the complex types a Parameters value may be (FHIR's `Parameters.parameter.value[x]`); any other
;; capitalised type is a resource
(define datatypes
  '(Address Age Annotation Attachment CodeableConcept Coding ContactPoint Count Distance Duration HumanName
    Identifier Money Period Quantity Range Ratio Reference SampledData Signature Timing ContactDetail
    Contributor DataRequirement Expression ParameterDefinition RelatedArtifact TriggerDefinition
    UsageContext Dosage Meta))

(define (entry name type value)
  (hasheq 'name name (value-key type) value))

;; expression-of : out-parameter -> Expression
(define (expression-of p)
  (or (let ([e (extension-value p ext:cqf-expression)]) (and (hash? e) e))
      (hasheq 'language "text/cql-identifier" 'expression (hash-ref p 'name))))

(define (defined-operation od)
  (define libraries (libraries-of od))
  (define ins (parameters-of od use:in))
  (define outs (parameters-of od use:out))
  (define code (hash-ref od 'code "operation"))
  (define (run inputs subject)
    (define (given name) (hash-ref inputs name '()))
    (define patient
      (cond [(and (hash? subject) (string? (hash-ref subject 'id #f)))
             (format "~a/~a" (hash-ref subject 'resourceType "") (hash-ref subject 'id))]
            [(pair? (given "subject"))
             (let ([s (car (given "subject"))]) (if (hash? s) (hash-ref s 'reference #f) s))]
            [else #f]))
    ;; the inputs given, as the Library's parameters of those names
    (define library-parameters
      (let ([entries (for*/list ([p (in-list ins)] #:unless (equal? (hash-ref p 'name) "subject")
                                 [v (in-list (given (hash-ref p 'name)))])
                       (entry (hash-ref p 'name) (hash-ref p 'type #f) v))])
        (if (null? entries)
            (hash)
            ((dynamic-require 'cql/fhir-values 'parameters->values
                              (lambda () (operation-error "not-supported" "$~a: its inputs are a Library's parameters, which needs the cql package" code)))
             (hasheq 'resourceType "Parameters" 'parameter entries)))))
    (define source (current-data-source))
    (define ctx (make-context #:subject patient #:parameters library-parameters #:data source #:content source))
    (define answered
      (append*
       (for/list ([p (in-list outs)])
         (define values
           (with-handlers ([exn:fail:expression?
                            (lambda (e) (operation-error "exception" "$~a: `~a` could not be computed: ~a" code (hash-ref p 'name) (exn-message e)))])
             (expression-json (prepare-expression (expression-of p) (scope libraries #f) ctx) ctx)))
         (for/list ([v (in-list values)]) (entry (hash-ref p 'name) (hash-ref p 'type #f) v)))))
    (cond
      ;; FHIR: an operation whose one output is a resource named `return` answers the resource
      [(and (= (length outs) 1) (equal? (hash-ref (car outs) 'name) "return")
            (= (length answered) 1) (hash-ref (car answered) 'resource #f))
       => values]
      [else (hasheq 'resourceType "Parameters" 'parameter answered)]))
  (make-operation od run #:subject #f))

(module+ test
  (require rackunit)
  (define od
    (hasheq 'resourceType "OperationDefinition" 'url "http://example.org/OperationDefinition/double" 'name "Double" 'status "active"
            'kind "operation" 'code "double" 'system #t 'type #f 'instance #f
            'extension (list (extension-json ext:cqf-library "http://example.org/Library/none"))
            'parameter (list (hasheq 'name "n" 'use "in" 'min 0 'max "1" 'type "integer")
                             (hasheq 'name "twice" 'use "out" 'min 1 'max "1" 'type "integer"
                                     ;; FHIRPath needs no Library: the seam evaluates it as it stands
                                     'extension (list (extension-json ext:cqf-expression
                                                                      (hasheq 'language "text/fhirpath" 'expression "2 * 21"))))
                             (hasheq 'name "label" 'use "out" 'min 0 'max "1" 'type "string"
                                     'extension (list (extension-json ext:cqf-expression
                                                                      (hasheq 'language "text/fhirpath" 'expression "'forty-' & 'two'")))))))
  (check-true (logic-defined? od))
  (check-false (logic-defined? (hash-remove od 'extension)))
  (check-false (logic-defined? "x"))
  (check-equal? (value-key "integer") 'valueInteger)
  (check-equal? (value-key "Quantity") 'valueQuantity)
  (check-equal? (value-key "Patient") 'resource)
  (parameterize ([current-data-source (resources->data-source '())])
    (check-equal? (apply-operation (defined-operation od))
                  (hasheq 'resourceType "Parameters"
                          'parameter (list (hasheq 'name "twice" 'valueInteger 42)
                                           (hasheq 'name "label" 'valueString "forty-two"))))))
