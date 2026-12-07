#lang racket/base

;;; runtime.rkt — what a built `#lang fhir/ig` module runs: nothing for a form whose values are
;;; all written (it was built and held to the guide when the module was compiled, and is a
;;; literal); for a form with computed values (,expression), the build when the form is reached.
;;; The guide's reader, the builder and the validator are loaded then, and only then.

(require racket/lazy-require)
(lazy-require [fhir/ig/guide (open-guide guide-resource)]
              [fhir/serialize/fhir-json (write-fhir-json)]
              [fhir/release (load-release-types! release-named)])

(provide (struct-out given) build-open top-level-value print-resources)

;; A Given is (given value): the value a form computed, where the form wrote ,expression
(struct given (value))

;; build-open : string directory|#f Form string -> object   the resource a form with computed
;; values states, valid in the guide, or an error that names the form's place and every problem.
;; In the form each ,expression stands as (unquote <Given>).
(define (build-open spec dir form where)
  (guide-resource (open-guide spec #:relative-to dir) form
                  #:escape (lambda (item) (given-value (cadr item)))
                  #:where where))

;; top-level-value : any -> (listof object)   what an expression at a module's top level adds to
;; the module's resources: its value when that is a resource, or the resources of a list; any
;; other value is printed as Racket prints a module's values
(define (top-level-value v)
  (define (resource? x) (and (hash? x) (string? (hash-ref x 'resourceType #f))))
  (cond [(resource? v) (list v)]
        [(and (pair? v) (list? v) (andmap resource? v)) v]
        [else ((current-print) v) '()]))

;; print-resources : (listof object) string -> void   each as FHIR writes it: its elements in the
;; order the guide's FHIR version defines them (its types are loaded to print, if they are not)
(define (print-resources resources version)
  (load-release-types! (release-named version))
  (for ([r (in-list resources)])
    (write-fhir-json r (current-output-port) #:indent 2)
    (newline)))
