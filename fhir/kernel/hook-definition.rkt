#lang racket/base

;;; kernel/hook-definition.rkt — what the CDS Hooks specification defines, as data: the objects
;;; that cross the wire (a request, a response, a card …) and the hooks. The values are GENERATED
;;; from the specification's own tables (fhir/reasoning/hooks/spec.rkt, by
;;; fhir/codegen/hooks-spec.rkt); this module is the structs they are made of and the one
;;; question asked of them: what is wrong with a JSON value that claims to be such an object.
;;;
;;; A WireField is (wire-field name optionality kind ref)
;;;   name        : string
;;;   optionality : symbol   'required | 'optional | 'recommended | 'conditional — the table's word
;;;   kind        : symbol   'string | 'url | 'array | 'object | 'boolean | 'number | 'any — the
;;;                          first word of the table's Type
;;;   ref         : string | #f   the object the Type links to (an array's items, or the value)
;;; A WireObject is (wire-object name fields)     name: the heading the table stands under
;;; A ContextField is (context-field name optionality prefetch-token? kind)
;;; A HookDefinition is (hook-definition name version maturity context)
;;;   version  : string | #f   the page's hookVersion
;;;   maturity : string | #f   the page's maturity ("5 - Mature")
;;;   context  : (listof ContextField)

(require racket/contract racket/list racket/string)

(provide (struct-out wire-field) (struct-out wire-object)
         (struct-out context-field) (struct-out hook-definition)
         (contract-out
          ;; wire-problems : (listof WireObject) name JSON [where] -> (listof string)   what the
          ;; object's table refuses: a REQUIRED field that is not there, a value of another kind
          ;; than its Type, the same of every object a field's Type links to. A field the table
          ;; does not list is no problem (the specification allows extensions)
          [wire-problems (->* ((listof wire-object?) string? any/c) (string?) (listof string?))]
          ;; context-problems : HookDefinition JSON -> (listof string)   the same of a request's context
          [context-problems (-> hook-definition? any/c (listof string?))]))

(struct wire-field (name optionality kind ref) #:transparent)
(struct wire-object (name fields) #:transparent)
(struct context-field (name optionality prefetch-token? kind) #:transparent)
(struct hook-definition (name version maturity context) #:transparent)

;; of-kind? : symbol JSON -> boolean
(define (of-kind? kind v)
  (case kind
    [(string url) (string? v)]
    [(array) (list? v)]
    [(object) (hash? v)]
    [(boolean) (boolean? v)]
    [(number) (real? v)]
    [else #t]))

(define (kind-word v)
  (cond [(string? v) "a string"] [(list? v) "an array"] [(hash? v) "an object"] [(boolean? v) "a boolean"]
        [(real? v) "a number"] [(eq? v 'null) "null"] [else "no JSON value"]))

(define (wire-problems objects name v [where name])
  (define object (findf (lambda (o) (equal? (wire-object-name o) name)) objects))
  (cond
    [(not object) (list (format "~a: the specification defines no object `~a`" where name))]
    [(not (hash? v)) (list (format "~a is ~a where an object is expected" where (kind-word v)))]
    [else
     (append*
      (for/list ([f (in-list (wire-object-fields object))])
        (define key (string->symbol (wire-field-name f)))
        (define at (format "~a.~a" where (wire-field-name f)))
        (cond
          [(not (hash-has-key? v key))
           (if (eq? (wire-field-optionality f) 'required) (list (format "~a is REQUIRED and is not there" at)) '())]
          [else
           (define x (hash-ref v key))
           (define ref (wire-field-ref f))
           (cond
             [(not (of-kind? (wire-field-kind f) x))
              (list (format "~a is ~a where the specification has ~a" at (kind-word x) (wire-field-kind f)))]
             [(and ref (list? x))
              (append* (for/list ([item (in-list x)] [i (in-naturals)])
                         (wire-problems objects ref item (format "~a[~a]" at i))))]
             [(and ref (hash? x)) (wire-problems objects ref x at)]
             [else '()])])))]))

(define (context-problems hook v)
  (cond
    [(not (hash? v)) (list (format "context is ~a where an object is expected" (kind-word v)))]
    [else
     (append*
      (for/list ([f (in-list (hook-definition-context hook))])
        (define key (string->symbol (context-field-name f)))
        (cond
          [(not (hash-has-key? v key))
           (if (eq? (context-field-optionality f) 'required)
               (list (format "context.~a is REQUIRED by the hook `~a` and is not there" (context-field-name f) (hook-definition-name hook)))
               '())]
          [(not (of-kind? (context-field-kind f) (hash-ref v key)))
           (list (format "context.~a is ~a where the hook `~a` has ~a" (context-field-name f) (kind-word (hash-ref v key))
                         (hook-definition-name hook) (context-field-kind f)))]
          [else '()])))]))

(module+ test
  (require rackunit)
  (define objects
    (list (wire-object "Response" (list (wire-field "cards" 'required 'array "Card")))
          (wire-object "Card" (list (wire-field "summary" 'required 'string #f)
                                    (wire-field "detail" 'optional 'string #f)
                                    (wire-field "source" 'required 'object "Source")))
          (wire-object "Source" (list (wire-field "label" 'required 'string #f) (wire-field "url" 'optional 'url #f)))))
  (check-equal? (wire-problems objects "Response" (hasheq 'cards (list (hasheq 'summary "s" 'source (hasheq 'label "l")))))
                '())
  (check-equal? (wire-problems objects "Response" (hasheq 'cards (list (hasheq 'detail 3 'source (hasheq) 'more 1))))
                '("Response.cards[0].summary is REQUIRED and is not there"
                  "Response.cards[0].detail is a number where the specification has string"
                  "Response.cards[0].source.label is REQUIRED and is not there"))
  (check-equal? (wire-problems objects "Response" (hasheq)) '("Response.cards is REQUIRED and is not there"))
  (check-equal? (wire-problems objects "Response" "x") '("Response is a string where an object is expected"))
  (check-equal? (wire-problems objects "Nothing" (hasheq)) '("Nothing: the specification defines no object `Nothing`"))
  (define hook (hook-definition "patient-view" "1.0" "5 - Mature"
                                (list (context-field "userId" 'required #t 'string)
                                      (context-field "encounterId" 'optional #t 'string))))
  (check-equal? (context-problems hook (hasheq 'userId "Practitioner/1")) '())
  (check-equal? (context-problems hook (hasheq 'encounterId 5))
                '("context.userId is REQUIRED by the hook `patient-view` and is not there"
                  "context.encounterId is a number where the hook `patient-view` has string")))
