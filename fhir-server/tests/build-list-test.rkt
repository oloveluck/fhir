#lang racket/base

;;; tests/build-list-test.rkt — `raco fhir-server build <guide> --list`: what of two published guides
;;; fhir-spec vendors is compiled by code, because the server generated from the guide does not
;;; enforce it. US Core 8.0.0 says it as prose, in its server statement and its profiles; IPS 2.0.1
;;; as obligations, nearly all of actors that are not a server (a document's creator and its
;;; consumer), which are said and not compiled. The counts are floors: a newer reading may find more.

(module+ test
  (require rackunit racket/list racket/string racket/system racket/port json
           fhir/spec-package)

  ;; listed : package-file -> (values statements stderr)   the command's --json answer
  (define (listed file)
    (define out (open-output-string))
    (define err (open-output-string))
    (parameterize ([current-output-port out] [current-error-port err])
      (system* (find-executable-path "racket") "-l-" "fhir/server-cli" "build" file "--list" "--json"))
    (values (string->jsexpr (get-output-string out)) (get-output-string err)))

  (define us-core (spec-package-path "hl7.fhir.us.core-8.0.0.tgz" #:optional? #t))
  (define ips (spec-package-path "hl7.fhir.uv.ips.tgz" #:optional? #t))

  (when us-core
    (test-case "US Core 8.0.0: the prose of its statement and its profiles, by resource type"
      (define-values (ss _err) (listed (path->string us-core)))
      (check-true (>= (length ss) 340) (format "~a statements" (length ss)))
      (check-true (>= (count (lambda (s) (equal? (hash-ref s 'unit) "Observation")) ss) 40))
      ;; each quoted where it stands: a search parameter by its name
      (check-not-false
       (findf (lambda (s) (string-suffix? (hash-ref s 'where) "rest.resource[Condition].searchParam[patient].documentation")) ss))
      ;; a constraint that follows a reference is enforced by the validator only in part
      (check-not-false (findf (lambda (s) (regexp-match? #rx"^provenance-1: .*resolve[(][)] finds only" (hash-ref s 'text))) ss))
      ;; $docref is built by the generated server itself: no code is asked for it
      (check-false (findf (lambda (s) (equal? (hash-ref s 'unit) "$docref")) ss))))

  (when ips
    (test-case "IPS 2.0.1: its operation and its server-side sentence; the obligations of other actors said"
      (define-values (ss err) (listed (path->string ips)))
      (check-equal? (sort (map (lambda (s) (hash-ref s 'unit)) ss) string<?) '("$summary" "Patient"))
      (check-regexp-match #rx"note: 5[0-9][0-9] obligations of other actors [(]Consumer; Creator[)]" err))))
