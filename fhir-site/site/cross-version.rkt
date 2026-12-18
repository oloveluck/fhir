#lang racket/base

;;; site/cross-version.rkt — a resource of a type the guide's release lacks, as the IG Publisher
;;; writes it: R5's own types in an R4 guide (an ActorDefinition, a Requirements …) are Basic
;;; resources there. The version converter (VersionConvertor_40_50, for a type R4 does not have)
;;; keeps what every resource has (id, meta, implicitRules, language, text, contained, its
;;; extensions and modifier extensions), states each other element, in the R5 definition's
;;; order, as a cross-version extension `http://hl7.org/fhir/5.0/StructureDefinition/
;;; extension-<Type>.<element>` (one to a value of a list), and codes the Basic with the type's
;;; name in R5's fhir-types code system. The definitions are R5's core package.
;;;
;;; Measured against the official run's IPS 2.0.1 (its three ActorDefinitions, primitives and
;;; datatypes). A backbone element (none in those) is written as a nested extension whose parts
;;; are named by the child elements: not measured.

(require racket/contract racket/list racket/string
         (only-in fhir/canonical core-definition-url)
         (only-in fhir/release release-named release-core-package release-version)
         (only-in fhir/sd/sd-index resolve-sd-raw resolve-canonical-raw current-sd-packages))

(provide publisher-types extension-root
         (contract-out
          ;; r5-definition : string -> StructureDefinition|#f   R5's definition of a resource type
          [r5-definition (-> string? (or/c hash? #f))]
          ;; as-basic : Resource StructureDefinition -> Resource   the resource as a Basic
          [as-basic (-> hash? hash? hash?)]))

;; publisher-types : the resource types the IG Publisher knows in a release that lacks them
;; (SpecialTypeHandler.SPECIAL_TYPES_OTHER: R5's, carried for guides of earlier releases); each is
;; a canonical resource
(define publisher-types '("ActorDefinition" "Requirements" "SubscriptionTopic" "TestPlan"))

;; the elements every resource has, which the Basic keeps as they are
(define kept '(id meta implicitRules language text contained extension modifierExtension))

;; r5 : -> Release
(define (r5) (release-named "R5"))

;; in-r5 : (-> X) -> X   the thunk with R5's core package as the definitions in context
(define (in-r5 thunk)
  (define core (release-core-package (r5)))
  (if core (parameterize ([current-sd-packages (list core)]) (thunk)) #f))

;; r5-definition : string -> StructureDefinition|#f
(define r5-definitions (make-hash))
(define (r5-definition type)
  (hash-ref! r5-definitions type (lambda () (in-r5 (lambda () (resolve-sd-raw (core-definition-url type)))))))

;; types-system : -> string   R5's fhir-types code system's url
(define types-system
  (let ([url #f])
    (lambda ()
      (or url (begin (set! url (in-r5 (lambda () (hash-ref (or (resolve-canonical-raw "CodeSystem" "fhir-types") (hasheq)) 'url #f))))
                     url)))))

;; extension-root : -> string   "http://hl7.org/fhir/5.0/StructureDefinition/extension-": the
;; core definitions' root with R5's major and minor version before its last step
(define (extension-root)
  (define mm (string-join (take (string-split (release-version (r5)) ".") 2) "."))
  (regexp-replace #rx"/StructureDefinition/$" (core-definition-url "")
                  (string-append "/" mm "/StructureDefinition/extension-")))

;; An Element is (element name types backbone-children): a child of the type's root, its
;; types' codes, and its own children when it is a backbone element
(struct element (name types children))

;; children-of : StructureDefinition string -> (listof Element)   the elements directly below
;; `path`, in the definition's order
(define (children-of sd path)
  (define es (hash-ref (hash-ref sd 'snapshot (hasheq)) 'element '()))
  (define prefix (string-append path "."))
  (for/list ([e (in-list es)]
             #:when (let ([p (hash-ref e 'path "")])
                      (and (string-prefix? p prefix) (not (string-contains? (substring p (string-length prefix)) ".")))))
    (define p (hash-ref e 'path))
    (define name (substring p (string-length prefix)))
    (define types (for/list ([t (in-list (hash-ref e 'type '()))]) (hash-ref t 'code "")))
    (element name types
             (and (member "BackboneElement" types) (children-of sd p)))))

;; capitalized : string -> string
(define (capitalized s) (if (string=? s "") s (string-append (string-upcase (substring s 0 1)) (substring s 1))))

;; values-of : Resource Element -> (listof (list Symbol Value Sibling|#f))   each value the
;; resource gives the element: its key (a choice element's member), the value, and its `_` sibling
(define (values-of r e)
  (define name (element-name e))
  (define choice? (string-suffix? name "[x]"))
  (define stem (if choice? (substring name 0 (- (string-length name) 3)) name))
  (define keys
    (if choice?
        (for/list ([t (in-list (element-types e))]) (string->symbol (string-append stem (capitalized t))))
        (list (string->symbol name))))
  (append*
   (for/list ([k (in-list keys)] #:when (or (hash-has-key? r k) (hash-has-key? r (underscored k))))
     (define v (hash-ref r k #f))
     (define u (hash-ref r (underscored k) #f))
     (define type (if choice? (substring (symbol->string k) (string-length stem)) (car (element-types e))))
     (if (or (list? v) (list? u))
         (for/list ([x (in-list (if (list? v) v (make-list (length u) #f)))]
                    [y (in-list (if (list? u) u (make-list (if (list? v) (length v) 0) #f)))])
           (list type x y))
         (list (list type v u))))))

;; underscored : symbol -> symbol
(define (underscored k) (string->symbol (string-append "_" (symbol->string k))))

;; extension-of : string Element (list string Value Sibling) -> Extension
(define (extension-of url e v)
  (define-values (type value sibling) (apply values v))
  (cond
    [(element-children e)
     (hasheq 'url url
             'extension (append* (for/list ([c (in-list (element-children e))])
                                   (for/list ([cv (in-list (values-of (or value (hasheq)) c))])
                                     (extension-of (element-name c) c cv)))))]
    [else
     (define key (string->symbol (string-append "value" (capitalized (if (equal? type "BackboneElement") "" type)))))
     (let* ([x (hasheq 'url url)]
            [x (if value (hash-set x key value) x)]
            [x (if sibling (hash-set x (underscored key) sibling) x)])
       x)]))

;; as-basic : Resource StructureDefinition -> Resource
(define (as-basic r sd)
  (define type (hash-ref r 'resourceType))
  (define root (extension-root))
  (define converted
    (append*
     (for/list ([e (in-list (children-of sd type))]
                #:unless (memq (string->symbol (element-name e)) kept))
       (for/list ([v (in-list (values-of r e))])
         (extension-of (string-append root type "." (element-name e)) e v)))))
  (define base
    (for/fold ([b (hasheq 'resourceType "Basic")]) ([k (in-list kept)] #:when (hash-has-key? r k))
      (hash-set b k (hash-ref r k))))
  (let* ([b (if (null? converted) base (hash-set base 'extension (append (hash-ref r 'extension '()) converted)))]
         [b (hash-set b 'code (hasheq 'coding (list (hasheq 'system (types-system) 'code type))))])
    b))

(module+ test
  (require rackunit)
  (define sd (r5-definition "ActorDefinition"))
  (when sd
    (define b (as-basic (hasheq 'resourceType "ActorDefinition" 'id "a" 'title "T" 'status "active"
                                'jurisdiction (list (hasheq 'text "x") (hasheq 'text "y"))
                                'extension (list (hasheq 'url "u" 'valueCode "pc")))
                        sd))
    (check-equal? (hash-ref b 'resourceType) "Basic")
    (check-equal? (hash-ref b 'id) "a")
    (check-equal? (map (lambda (x) (regexp-replace #rx"^.*/extension-" (hash-ref x 'url) "")) (hash-ref b 'extension))
                  '("u" "ActorDefinition.title" "ActorDefinition.status" "ActorDefinition.jurisdiction" "ActorDefinition.jurisdiction"))
    (check-equal? (hash-ref (cadr (hash-ref b 'extension)) 'valueString) "T")
    (check-equal? (hash-ref (caddr (hash-ref b 'extension)) 'valueCode) "active")
    (check-equal? (hash-ref (list-ref (hash-ref b 'extension) 4) 'valueCodeableConcept) (hasheq 'text "y"))
    (check-equal? (hash-ref (car (hash-ref (hash-ref b 'code) 'coding)) 'code) "ActorDefinition")
    (check-regexp-match #rx"^http://hl7.org/fhir/5.0/StructureDefinition/extension-ActorDefinition.title$"
                        (hash-ref (cadr (hash-ref b 'extension)) 'url))))
