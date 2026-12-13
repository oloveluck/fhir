#lang racket/base

;;; canonical.rkt — a canonical reference's two parts. A Canonical is a string `url` or `url|version`
;;; (FHIR's canonical datatype: the version after the first `|`). Every resolver keys its tables by
;;; the url alone; this is the one definition of "the url alone" (it was written ten ways, and the
;;; `string-split` ones failed on "" and read "|v" as the url "v").

(require racket/contract)

(provide
 (contract-out
  ;; canonical-url : Canonical -> string   the part before the first `|` (all of it when none)
  [canonical-url (-> string? string?)]
  ;; canonical-version : Canonical -> string | #f   the part after the first `|`, #f when none
  [canonical-version (-> string? (or/c string? #f))]
  ;; core-definition-url : type-name -> canonical   the definition of a type FHIR itself defines.
  ;; FHIR (ElementDefinition.type.code): a type named by a relative URL is "relative to the
  ;; StructureDefinition root of the implemented FHIR version" — this is that root, written once
  [core-definition-url (-> string? string?)]
  ;; core-definition-type : canonical -> type-name | #f   the reverse: the type such a canonical names
  [core-definition-type (-> string? (or/c string? #f))]))

(define core-definition-root "http://hl7.org/fhir/StructureDefinition/")
(define (core-definition-url type) (string-append core-definition-root type))
(define (core-definition-type canonical)
  (define url (canonical-url canonical))
  (define n (string-length core-definition-root))
  (and (> (string-length url) n)
       (string=? (substring url 0 n) core-definition-root)
       (not (for/or ([c (in-string (substring url n))]) (char=? c #\/)))
       (substring url n)))

(define (canonical-url c)
  (define i (bar-index c))
  (if i (substring c 0 i) c))

(define (canonical-version c)
  (define i (bar-index c))
  (and i (substring c (add1 i))))

;; bar-index : string -> index | #f   the first `|`
(define (bar-index c)
  (define n (string-length c))
  (let loop ([i 0]) (cond [(= i n) #f] [(char=? (string-ref c i) #\|) i] [else (loop (add1 i))])))

(module+ test
  (require rackunit)
  (check-equal? (core-definition-url "Patient") "http://hl7.org/fhir/StructureDefinition/Patient")
  (check-equal? (core-definition-type "http://hl7.org/fhir/StructureDefinition/Patient|4.0.1") "Patient")
  (check-false (core-definition-type "http://hl7.org/fhir/us/core/StructureDefinition/us-core-patient"))
  (check-false (core-definition-type "http://hl7.org/fhir/StructureDefinition/"))
  (check-equal? (canonical-url "http://hl7.org/fhir/ValueSet/x|4.0.1") "http://hl7.org/fhir/ValueSet/x")
  (check-equal? (canonical-version "http://hl7.org/fhir/ValueSet/x|4.0.1") "4.0.1")
  (check-equal? (canonical-url "http://x") "http://x")
  (check-false (canonical-version "http://x"))
  ;; the edges the string-split spellings got wrong
  (check-equal? (canonical-url "") "")
  (check-equal? (canonical-url "|v") "")
  (check-equal? (canonical-version "|v") "v")
  (check-equal? (canonical-url "u|") "u")
  (check-equal? (canonical-version "u|") "")
  (check-equal? (canonical-url "u|1|2") "u")
  (check-equal? (canonical-version "u|1|2") "1|2"))
