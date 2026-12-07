#lang racket/base

;;; ig-language-test.rkt — the language derived from a guide (fhir/ig), held to the guides
;;; fhir-spec vendors: every published resource that claims one of the guide's profiles is stated
;;; as a form in the guide's words, that form built again is the resource, and it compiles with no
;;; error. Floors: a count only rises.

(module+ test
  (require rackunit racket/list
           (only-in fhir/package-set find-package package-file)
           "ig-language-harness.rkt")

  ;; (guide claiming differ): every resource claiming a profile is stated in the guide's words and
  ;; compiles; `differ` of them are written otherwise than element by element (a slice by its
  ;; name, a settled value left out)
  (define guides
    '(("hl7.fhir.us.core 9.0.0" 216 32)
      ("hl7.fhir.us.core 6.1.0" 174 28)
      ("hl7.fhir.uv.ips 2.0.1" 44 7)
      ("hl7.fhir.us.mcode 4.0.0" 121 79)))

  (for ([row (in-list guides)])
    (define spec (car row))
    (define words (regexp-split #rx" " spec))
    (cond
      [(not (find-package (car words) (cadr words))) (printf "~a is not installed: skipped\n" spec)]
      [else
       (define t (language-law spec))
       (report-law t)
       (check-equal? (hash-ref t 'claiming) (cadr row) spec)
       (check-equal? (hash-ref t 'words) (hash-ref t 'claiming) (format "~a: every resource in the guide's words" spec))
       (check-equal? (hash-ref t 'unstated) '() spec)
       (check-equal? (hash-ref t 'invalid) '() (format "~a: every form compiles" spec))
       (check-true (>= (hash-ref t 'differ) (caddr row)) (format "~a: forms the guide's words write otherwise" spec))])))
