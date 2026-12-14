#lang racket/base

;;; primitives.rkt — the FHIR primitive type system, declared via define-fhir-primitive.
;;;
;;; This is the catalogue. Each entry links to its FHIR spec definition; the macro turns it into a
;;; struct + validating constructor + JSON read/write + registry entry. See
;;; https://build.fhir.org/datatypes.html#primitive
;;;
;;; Underlying representations:
;;;   string-like -> string ;  numeric -> exact integer / real ;  temporal -> t-* struct.

(require racket/contract
         "define-primitive.rkt"
         "patterns.rkt"
         "temporal.rkt"
         ;; the parsers handed to the constructors without their contracts: a constructor calls
         ;; one for every date and time read, and checks the string itself (define-primitive.rkt)
         (prefix-in u: (only-in (submod "temporal.rkt" unchecked)
                                parse-t-date parse-t-time parse-t-datetime parse-fhir-instant))
         fhir/result/result
         fhir/model/registry
         fhir/model/base
         (only-in "absent.rkt" absent?))

;; Re-export the Result type, the spec-linking API, and the precision-aware temporal values, so a
;; single (require fhir/primitives/primitives) is enough to construct and inspect values.
(provide (all-from-out fhir/result/result)
         (all-from-out fhir/model/registry)
         (all-from-out "temporal.rkt")
         (contract-out
          ;; 'null for an extension-only primitive (no value — only `_field` extensions)
          [primitive->jsexpr (-> primitive-type? (or/c string? boolean? real? 'null))]))

;; --- string-like --------------------------------------------------------------------
(define-fhir-primitive string #:pattern px:string #:length 1048576
  #:spec-url "https://build.fhir.org/datatypes.html#string")
(define-fhir-primitive id #:pattern px:id
  #:spec-url "https://build.fhir.org/datatypes.html#id")
(define-fhir-primitive code #:pattern px:code
  #:spec-url "https://build.fhir.org/datatypes.html#code")
(define-fhir-primitive markdown #:pattern px:markdown #:length 1048576
  #:spec-url "https://build.fhir.org/datatypes.html#markdown")
(define-fhir-primitive uri #:pattern px:uri
  #:spec-url "https://build.fhir.org/datatypes.html#uri")
(define-fhir-primitive url #:pattern px:url
  #:spec-url "https://build.fhir.org/datatypes.html#url")
(define-fhir-primitive canonical #:pattern px:canonical
  #:spec-url "https://build.fhir.org/datatypes.html#canonical")
(define-fhir-primitive oid #:pattern px:oid
  #:spec-url "https://build.fhir.org/datatypes.html#oid")
(define-fhir-primitive uuid #:pattern px:uuid
  #:spec-url "https://build.fhir.org/datatypes.html#uuid")
(define-fhir-primitive base64Binary #:pattern px:base64Binary
  #:spec-url "https://build.fhir.org/datatypes.html#base64Binary")
(define-fhir-primitive xhtml #:pattern px:xhtml
  #:spec-url "https://build.fhir.org/datatypes.html#xhtml")

;; --- numeric ------------------------------------------------------------------------
(define-fhir-primitive boolean #:base boolean?
  #:spec-url "https://build.fhir.org/datatypes.html#boolean")
(define-fhir-primitive integer #:range [-2147483648 2147483647]
  #:spec-url "https://build.fhir.org/datatypes.html#integer")
(define-fhir-primitive integer64 #:range [-9223372036854775808 9223372036854775807]
  #:spec-url "https://build.fhir.org/datatypes.html#integer64")
(define-fhir-primitive positiveInt #:range [1 2147483647]
  #:spec-url "https://build.fhir.org/datatypes.html#positiveInt")
(define-fhir-primitive unsignedInt #:range [0 2147483647]
  #:spec-url "https://build.fhir.org/datatypes.html#unsignedInt")
;; decimal-lexeme : any -> any   a Racket real as a decimal's lexeme (57.5 -> "57.5", 58 -> "58",
;; 1/2 -> "0.5"); anything else unchanged, for the pattern to judge. A handler computing a value
;; wrote `(real->decimal-string v 0)` = "58.", which FHIR's decimal refuses, and the form refused 57.5.
(define (decimal-lexeme raw)
  (cond [(exact-integer? raw) (number->string raw)]
        [(and (real? raw) (rational? raw)) (number->string (exact->inexact raw))]
        [else raw]))
;; decimal is STRING-backed to preserve precision/trailing zeros (Racket reals lose "1.50" -> 1.5).
;; The lexical form is validated against the spec regex and kept verbatim; the serializer emits it as
;; a raw JSON number token (serialize/to-json.rkt), so precision survives the write path.
(define-fhir-primitive decimal #:pattern px:decimal #:coerce decimal-lexeme
  #:spec-url "https://build.fhir.org/datatypes.html#decimal")

;; --- temporal (variable precision) --------------------------------------------------
(define-fhir-primitive date #:parse u:parse-t-date
  #:spec-url "https://build.fhir.org/datatypes.html#date")
(define-fhir-primitive time #:parse u:parse-t-time
  #:spec-url "https://build.fhir.org/datatypes.html#time")
(define-fhir-primitive dateTime #:parse u:parse-t-datetime
  #:spec-url "https://build.fhir.org/datatypes.html#dateTime")
(define-fhir-primitive instant #:parse u:parse-fhir-instant
  #:spec-url "https://build.fhir.org/datatypes.html#instant")

;; primitive->jsexpr : any primitive-type instance -> its JSON scalar (the structured view).
;; Temporal values render to their lexical form; a decimal (string-backed) becomes a Racket number
;; here (the structured view is lossy on trailing zeros — the precise view is node->json-string);
;; everything else is its scalar value. Dispatches on the value/type, not on a schema.
(define (primitive->jsexpr p)
  (define v (primitive-type-value p))
  (cond
    [(absent? v) 'null]                                 ; extension-only: there is no JSON value
    [(fhir-decimal? p) (string->number v)]
    [(or (t-date? v) (t-time? v) (t-datetime? v)) (temporal->string v)]
    [else v]))

(module+ test
  (require rackunit)
  (check-equal? (make-id "abc") (ok (fhir-id #f '() "abc")))
  (check-true   (err? (make-id "not valid id!")))
  (check-equal? (make-code "male") (ok (fhir-code #f '() "male")))
  (check-true   (err? (make-positiveInt 0)))
  (check-equal? (make-positiveInt 3) (ok (fhir-positiveInt #f '() 3)))
  (check-true   (err? (make-date "1974-13-40")))
  ;; a temporal value given as something other than a string is an invalid encoding, never a
  ;; contract violation (a lenient read of `"birthDate": 1990` raised until 2026-12-11)
  (for ([make (list make-date make-dateTime make-instant make-time)])
    (check-true (err? (make 1990)))
    (check-true (err? (make #t)))
    (check-true (err? (make (hasheq)))))
  ;; primitive->jsexpr dispatches on the value
  (check-equal? (primitive->jsexpr (ok-or-raise (make-id "abc"))) "abc")
  (check-equal? (primitive->jsexpr (ok-or-raise (make-boolean #t))) #t)
  (check-equal? (primitive->jsexpr (ok-or-raise (make-date "1974-12-25"))) "1974-12-25")
  (check-equal? (primitive->jsexpr (ok-or-raise (make-date "1974"))) "1974")
  ;; registry wiring
  (check-true (procedure? (constructor-of 'code)))
  (check-true (primitive-name? 'dateTime))
  (check-false (primitive-name? 'Patient)))
