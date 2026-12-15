#lang racket/base

;;; implied-system.rkt — the code system of a `code` element, from its required binding.
;;;
;;; FHIR's token search reads a `code` element as a code whose system is implicit: "the system is
;;; defined in the value set" its binding names (R4 search.html#token, the `code` row of the token
;;; table). So `Observation?status=http://hl7.org/fhir/observation-status|final` is asked of
;;; `Observation.status`, whose required binding is the value set observation-status, whose codes
;;; are the code system's. Nothing here is typed: the element and its binding are read from the
;;; type's snapshot (fhir/sd), the value set expanded by the terminology service over the same
;;; packages (fhir-tx), and each code answered with the system the expansion lists it under.
;;;
;;; A Systems is (hash code -> system): the codes an element's binding holds, each with its one
;;; system. A code the expansion lists under two systems is left out (which one a record means
;;; is not said); an element that is no `code`, has no required binding, or whose value set does
;;; not expand here has no Systems (#f) and its codes are indexed with none, as before.

(require racket/contract racket/list racket/string racket/lazy-require
         (only-in fhir/sd/sd-index sd-context context-memo)
         (only-in fhir/sd/element-index type-index index-by-id)
         (only-in fhir/canonical canonical-url)
         (only-in fhirpath/parser/ast fp-invoke? fp-invoke-target fp-invoke-name
                  fp-call? fp-call-target fp-call-name fp-call-args))

(lazy-require [fhir/terminology/service (packages->resolver expand/json)])

(provide
 (contract-out
  [branch-systems  (-> any/c (or/c #f symbol? string?) (or/c #f (hash/c string? string?)))]
  [element-binding (-> string? (listof string?) (or/c #f string?))]
  [binding-systems (-> string? (or/c #f (hash/c string? string?)))]))

;; path-steps : AST -> (listof name) | #f   the element names a plain path walks: steps from the
;; resource (its first step a type's name, which is the resource), through the functions that
;; keep the element they are given (`where`, `first`, …); anything else is no plain path
(define keeping '(where first last single distinct))
(define (path-steps ast)
  (cond
    [(fp-invoke? ast)
     (define name (symbol->string (fp-invoke-name ast)))
     (define target (fp-invoke-target ast))
     (cond
       [(not target) (if (char-upper-case? (string-ref name 0)) '() (list name))]
       [else (let ([before (path-steps target)]) (and before (append before (list name))))])]
    [(and (fp-call? ast) (memq (fp-call-name ast) keeping) (fp-call-target ast))
     (path-steps (fp-call-target ast))]
    [else #f]))

;; element-binding : type steps -> value-set-url | #f   the value set a `code` element at the end
;; of the steps is required to be from. Steps go through backbone elements (ids under the same
;; type) and into datatypes (their own snapshot); a choice, a content reference, an element of
;; several types decides nothing.
(define (element-binding type steps)
  (let loop ([idx (type-index type)] [path type] [steps steps])
    (cond
      [(or (not idx) (null? steps)) #f]
      [else
       (define e (index-by-id idx (string-append path "." (car steps))))
       (define types (and e (hash-ref e 'type '())))
       (define code (and (list? types) (= 1 (length types)) (hash-ref (car types) 'code #f)))
       (cond
         [(not (string? code)) #f]
         [(null? (cdr steps))
          (define b (hash-ref e 'binding #f))
          (and (equal? code "code") (hash? b) (equal? (hash-ref b 'strength #f) "required")
               (string? (hash-ref b 'valueSet #f))
               (canonical-url (hash-ref b 'valueSet)))]
         [(member code '("BackboneElement" "Element"))
          (loop idx (string-append path "." (car steps)) (cdr steps))]
         [else (loop (type-index code) code (cdr steps))])])))

;; binding-systems : value-set-url -> Systems | #f   each code of the value set's expansion here
;; with the system it is listed under (remembered per value set, once a package context)
(define systems-by-url (context-memo make-hash))
(define (binding-systems url)
  (hash-ref! (systems-by-url) url
             (lambda ()
               (with-handlers ([exn:fail? (lambda (_) #f)])
                 (define vs (expand/json (packages->resolver (sd-context)) url))
                 (define pairs (contained-codes (hash-ref (hash-ref vs 'expansion (hash)) 'contains '())))
                 (define by-code (for/fold ([h (hash)]) ([p (in-list pairs)])
                                   (hash-update h (car p) (lambda (ss) (remove-duplicates (cons (cdr p) ss))) '())))
                 (define one (for/hash ([(c ss) (in-hash by-code)] #:when (= 1 (length ss))) (values c (car ss))))
                 (and (positive? (hash-count one)) one)))))

;; contained-codes : (listof contains) -> (listof (cons code system))   nested entries too
(define (contained-codes cs)
  (append*
   (for/list ([c (in-list cs)] #:when (hash? c))
     (define here (let ([code (hash-ref c 'code #f)] [sys (hash-ref c 'system #f)])
                    (if (and (string? code) (string? sys)) (list (cons code sys)) '())))
     (append here (contained-codes (hash-ref c 'contains '()))))))

;; branch-systems : AST type -> Systems | #f   the codes a search parameter's branch selects, each
;; with the system its element's binding implies
(define (branch-systems ast type)
  (with-handlers ([exn:fail? (lambda (_) #f)])
    (define steps (and type (path-steps ast)))
    (define url (and steps (pair? steps) (element-binding (if (symbol? type) (symbol->string type) type) steps)))
    (and url (binding-systems url))))

(module+ test
  (require rackunit (only-in fhir/r4/schemas) (only-in fhirpath/parser/parse parse-fhirpath))
  (define (systems text type) (branch-systems (parse-fhirpath text) type))
  (define (system-of text type code) (let ([s (systems text type)]) (and s (hash-ref s code #f))))
  ;; read from R4's own definitions: the binding of each element, the code system of its codes
  (check-equal? (system-of "Observation.status" 'Observation "final") "http://hl7.org/fhir/observation-status")
  (check-equal? (system-of "Patient.gender" 'Patient "female") "http://hl7.org/fhir/administrative-gender")
  (check-equal? (system-of "Patient.address.use" 'Patient "home") "http://hl7.org/fhir/address-use")     ; a datatype
  (check-equal? (system-of "Patient.link.type" 'Patient "seealso") "http://hl7.org/fhir/link-type")      ; a backbone
  (check-equal? (system-of "Patient.telecom.where(system='phone')" 'Patient "x") #f)                    ; no code element
  (check-false (systems "Observation.code" 'Observation))          ; a CodeableConcept: its codings say their systems
  (check-false (systems "Observation.value.ofType(Quantity)" 'Observation))
  (check-equal? (path-steps (parse-fhirpath "Encounter.status")) '("status"))
  (check-equal? (path-steps (parse-fhirpath "Patient.name.where(use='official').first().family")) '("name" "family"))
  (check-false (path-steps (parse-fhirpath "(start | end).first()"))))
