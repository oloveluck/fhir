#lang racket/base

;;; versions-test.rkt — FHIR R4, R5 and R6, each end to end: a small guide written in FSH for the
;;; version is compiled, packed and served by a generated server, which validates what is written
;;; to it BY THAT VERSION's definitions. One process a version (versions-guide.rkt): a process
;;; holds one version's types.
;;;
;;; What each must show: the guide compiles; the server meets every requirement of its statement
;;; and says the version at /metadata; a request in the version's own words is stored and found by
;;; search; one without the date the guide's profile requires is refused, naming the profile; one
;;; in ANOTHER version's words (R4's medicationCodeableConcept under R5 or R6, R5's
;;; medication.concept under R4) is refused, naming the element that version does not have.
;;; R6 is the fourth ballot (6.0.0-ballot4), the newest core package this toolkit ships.

(require rackunit racket/port racket/runtime-path racket/system)

(define-runtime-path guide-module "versions-guide.rkt")

;; answers : version -> (listof (cons symbol any))   versions-guide.rkt's datum for the version
(define (answers version)
  (define out (open-output-string))
  (define err (open-output-string))
  (define ok?
    (parameterize ([current-output-port out] [current-error-port err])
      (system* (find-executable-path (find-system-path 'exec-file)) (path->string guide-module) version)))
  (unless ok? (error 'versions-test "~a: ~a" version (get-output-string err)))
  (read (open-input-string (get-output-string out))))

(for ([version (in-list '("4.0.1" "5.0.0" "6.0.0-ballot4"))]
      [foreign (in-list '("medication" "medicationCodeableConcept" "medicationCodeableConcept"))])
  (test-case (string-append "FHIR " version ": a guide in FSH, its server, its validation")
    (define a (answers version))
    (define (the key) (cdr (assq key a)))
    (check-equal? (the 'compile-errors) '())
    (check-equal? (the 'gaps) 0)
    (check-equal? (the 'metadata-version) version)
    (check-equal? (list (the 'patient) (the 'good)) '(201 201))
    (check-equal? (the 'found) '("good"))
    (check-equal? (the 'undated) 422)
    (check-regexp-match #rx"does not conform to http://example.org/rx/StructureDefinition/coded-request" (the 'undated-says))
    (check-equal? (the 'other) 422)
    (check-regexp-match (regexp (string-append "element '" foreign "' is not defined at MedicationRequest")) (the 'other-says))))
