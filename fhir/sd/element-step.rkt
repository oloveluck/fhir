#lang racket/base

;;; element-step.rkt — a path into a resource, a step at a time, by the type's definition: which
;;; JSON key a step is written under, whether it is a list, what it may hold and where its
;;; children are defined. Two things write resources by such paths, from other people's content:
;;; definition-based extraction of a form's answers (SDC: an item's `definition`,
;;; fhir/questionnaire/extract) and the dynamic values of an activity or a plan
;;; (`dynamicValue.path`, fhir/reasoning). Both name a choice element as their authors do — by
;;; `value[x]`, by a member's key, by a type slice, or by its bare name — so the reading is one.
;;;
;;; `write-at` is the pure form: a resource with values put at a path.

(require racket/contract racket/list racket/string
         (only-in "element-index.rkt" type-index child-elements element-index?))

(provide (struct-out element)
         (contract-out
          [step-element (->* (element-index? string? string? (or/c symbol? #f)) (any/c) (or/c element? #f))]
          [member-read-as (-> any/c (listof string?) (or/c string? #f))]
          ;; write-at : resource type-name path values -> (values resource problem|#f)
          ;;   the resource with the values at the path (`status`, `payload.contentString`,
          ;;   `dosageInstruction.doseAndRate.dose`; a leading `<Type>.` is passed over). A step
          ;;   through a list is its first entry (made when there is none). At the path's end a list
          ;;   takes every value and anything else exactly one. A problem is a sentence: a step the
          ;;   type lacks, several values for one, a type whose definition is not at hand — the
          ;;   resource is then as it was.
          [write-at (->* (hash? string? string? list?) (#:convert (-> any/c (or/c string? #f) any/c))
                         (values hash? (or/c string? #f)))]))

(define (listed j key) (let ([v (hash-ref j key '())]) (if (list? v) v '())))

;; An Element is (element key repeats? types index path): how one step of a path is written —
;; its JSON key, whether it is a list, the type codes it may take, and where its children are
;; (an element index and the path they are under)
(struct element (key repeats? types index path))

;; step-element : element-index path step answer-key [value] -> Element | #f   a step under a path:
;; a child by its name, a choice by its member's key (`valueQuantity`), by `value[x]` or by its bare
;; name (`effective`, as the guide's own example writes it: the answer, else the value's shape, says
;; which member) or by `value[x]:valueQuantity`
(define (step-element index path step answer-key [value #f])
  (define children (child-elements index path))
  (define (named e) (last (string-split (hash-ref e 'path "") ".")))
  (define (types-of e) (for/list ([t (in-list (listed e 'type))]) (hash-ref t 'code "")))
  (define (made e key types)
    (define type (and (pair? types) (car types)))
    (define below (and type (not (member type '("BackboneElement" "Element"))) (type-index type)))
    (element (string->symbol key) (not (member (hash-ref e 'max "1") '("0" "1")))
             types (or below index) (if below type (hash-ref e 'path path))))
  (define (capital s) (string-append (string-upcase (substring s 0 1)) (substring s 1)))
  (define sliced (regexp-match #rx"^(.*)\\[x\\]:(.+)$" step))
  (or
   ;; a plain child
   (and (not (regexp-match? #rx"\\[x\\]$" step))
        (for/first ([e (in-list children)] #:when (equal? (named e) step)) (made e step (types-of e))))
   ;; value[x]:valueQuantity
   (and sliced
        (for/first ([e (in-list children)] #:when (equal? (named e) (string-append (cadr sliced) "[x]")))
          (define type (for/first ([t (in-list (types-of e))] #:when (equal? (string-append (cadr sliced) (capital t)) (caddr sliced))) t))
          (made e (caddr sliced) (if type (list type) (types-of e)))))
   ;; value[x], or the choice's bare name: the member the answer is, else the one the value reads as
   (let ([base (if (regexp-match? #rx"\\[x\\]$" step) (substring step 0 (- (string-length step) 3)) step)])
     (for/first ([e (in-list children)] #:when (equal? (named e) (string-append base "[x]")))
       (define type (or (and answer-key
                             (for/first ([t (in-list (types-of e))]
                                         #:when (equal? (string-append "value" (capital t)) (symbol->string answer-key)))
                               t))
                        (member-read-as value (types-of e))
                        (car (append (types-of e) (list "string")))))
       (made e (string-append base (capital type)) (list type))))
   ;; valueQuantity
   (for/first ([e (in-list children)]
               #:when (regexp-match? #rx"\\[x\\]$" (named e))
               [base (in-value (let ([n (named e)]) (substring n 0 (- (string-length n) 3))))]
               #:when (string-prefix? step base)
               [type (in-value (for/first ([t (in-list (types-of e))] #:when (equal? (string-append base (capital t)) step)) t))]
               #:when type)
     (made e step (list type)))))

;; member-read-as : json|#f (listof type-name) -> type-name | #f   the first of a choice's types a
;; value reads as, by its JSON alone (an expression's value arrives as JSON: a date and time is a
;; dateTime where the choice takes one, an object with a `reference` a Reference …); #f when none does
(define (member-read-as v types)
  (define (text-like rx) (and (string? v) (regexp-match? rx v)))
  (define (has . keys) (and (hash? v) (for/or ([k (in-list keys)]) (hash-has-key? v k))))
  (define (reads-as? t)
    (case t
      [("boolean") (boolean? v)]
      [("integer" "positiveInt" "unsignedInt") (exact-integer? v)]
      [("decimal") (real? v)]
      [("dateTime") (text-like #px"^[0-9]{4}(-[0-9]{2}(-[0-9]{2}(T[0-9]{2}:[0-9]{2}.*)?)?)?$")]
      [("instant") (text-like #px"^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}.*(Z|[+-][0-9]{2}:[0-9]{2})$")]
      [("date") (text-like #px"^[0-9]{4}(-[0-9]{2}(-[0-9]{2})?)?$")]
      [("time") (text-like #px"^[0-9]{2}:[0-9]{2}(:[0-9]{2}.*)?$")]
      [("Quantity" "Age" "Duration" "Count" "Distance" "SimpleQuantity") (and (has 'value) (not (has 'coding 'reference)))]
      [("CodeableConcept") (has 'coding 'text)]
      [("Coding") (and (has 'code) (not (has 'value)))]
      [("Reference") (has 'reference)]
      [("Period") (has 'start 'end)]
      [("Range") (has 'low 'high)]
      [("Ratio") (has 'numerator 'denominator)]
      [("Attachment") (has 'contentType 'data 'url)]
      [else #f]))
  (and v
       (or (for/first ([t (in-list types)] #:when (reads-as? t)) t)
           (and (string? v) (for/first ([t (in-list types)] #:when (member t '("string" "markdown" "uri" "code"))) t)))))

;; ---- a value put at a path ------------------------------------------------------------------------------
(define (write-at resource type path given #:convert [convert (lambda (v type) v)])
  (define steps (let ([all (string-split path ".")]) (if (and (pair? all) (equal? (car all) type)) (cdr all) all)))
  (define root (type-index type))
  (define (fail fmt . args) (values resource (apply format fmt args)))
  (cond
    [(not root) (fail "the definition of ~a is not at hand" type)]
    [(null? steps) (fail "the path `~a` names no element" path)]
    [else
     ;; put : json index at steps -> json | string   the object with the values below it, or the problem
     (define (put node index at steps)
       (define e (step-element index at (car steps) #f (and (pair? given) (car given))))
       (cond
         [(not e) (format "~a has no element `~a`" at (car steps))]
         [(null? (cdr steps))
          (define type-here (and (pair? (element-types e)) (car (element-types e))))
          (define vs (for/list ([v (in-list given)]) (convert v type-here)))
          (cond [(element-repeats? e) (hash-set node (element-key e) vs)]
                [(null? vs) (hash-remove node (element-key e))]
                [(pair? (cdr vs)) (format "`~a` holds one value and ~a are given" path (length vs))]
                [else (hash-set node (element-key e) (car vs))])]
         [else
          (define held (hash-ref node (element-key e) #f))
          (define child (cond [(element-repeats? e) (if (and (pair? held) (hash? (car held))) (car held) (hasheq))]
                              [(hash? held) held]
                              [else (hasheq)]))
          (define below (put child (element-index e) (element-path e) (cdr steps)))
          (cond [(string? below) below]
                [(element-repeats? e) (hash-set node (element-key e) (cons below (if (pair? held) (cdr held) '())))]
                [else (hash-set node (element-key e) below)])]))
     (define made (put resource root type steps))
     (if (string? made) (values resource made) (values made #f))]))

(module+ test
  (require rackunit (only-in "sd-index.rkt" current-sd-packages) (only-in "../spec-package.rkt" spec-package-path))
  (define r4 (spec-package-path "hl7.fhir.r4.core.tgz" #:optional? #t))
  (when r4
    (parameterize ([current-sd-packages (list r4)])
      (define request (hasheq 'resourceType "CommunicationRequest"))
      (define (at r type path . values) (let-values ([(made problem) (write-at r type path values)]) (or problem made)))
      (check-equal? (at request "CommunicationRequest" "status" "active") (hasheq 'resourceType "CommunicationRequest" 'status "active"))
      ;; through a list: its first entry, made when there is none; a choice by its member's key
      (check-equal? (at request "CommunicationRequest" "payload.contentString" "Hello")
                    (hasheq 'resourceType "CommunicationRequest" 'payload (list (hasheq 'contentString "Hello"))))
      (check-equal? (at (hasheq 'payload (list (hasheq 'id "p") (hasheq 'id "q"))) "CommunicationRequest" "payload.contentString" "Hello")
                    (hasheq 'payload (list (hasheq 'id "p" 'contentString "Hello") (hasheq 'id "q"))))
      ;; a list at the end takes every value; anything else one
      (check-equal? (at request "CommunicationRequest" "category.coding" (hasheq 'code "alert") (hasheq 'code "b"))
                    (hasheq 'resourceType "CommunicationRequest" 'category (list (hasheq 'coding (list (hasheq 'code "alert") (hasheq 'code "b"))))))
      (check-equal? (at request "CommunicationRequest" "priority" "routine" "urgent") "`priority` holds one value and 2 are given")
      ;; a choice by its bare name: the member the value reads as
      (check-equal? (at (hasheq) "MedicationRequest" "medication" (hasheq 'coding (list (hasheq 'code "x"))))
                    (hasheq 'medicationCodeableConcept (hasheq 'coding (list (hasheq 'code "x")))))
      (check-equal? (at (hasheq) "MedicationRequest" "MedicationRequest.dosageInstruction.doseAndRate.dose" (hasheq 'value 5 'unit "mg"))
                    (hasheq 'dosageInstruction (list (hasheq 'doseAndRate (list (hasheq 'doseQuantity (hasheq 'value 5 'unit "mg")))))))
      ;; what the type lacks
      (check-equal? (at request "CommunicationRequest" "nope.x" 1) "CommunicationRequest has no element `nope`")
      (check-equal? (at request "Nope" "status" 1) "the definition of Nope is not at hand")
      ;; no value: the element is not there
      (check-equal? (at (hasheq 'status "draft") "CommunicationRequest" "status") (hasheq)))))
