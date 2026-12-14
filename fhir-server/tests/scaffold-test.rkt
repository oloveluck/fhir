#lang racket/base

;;; tests/scaffold-test.rkt — `raco fhir-server scaffold` over two published guides fhir-spec
;;; vendors: US Core 8.0.0 (what it says beyond its formal parts is prose, in its server statement
;;; and its profiles) and IPS 2.0.1 (it says it as obligation extensions, for two actors it
;;; defines). The counts are floors: a newer reading may find more, never less.

(module+ test
  (require rackunit racket/list racket/string racket/system racket/port racket/file json
           fhir/spec-package)

  ;; scaffold : package-file -> jsexpr   the command's --json answer
  (define (scaffold file)
    (define out (open-output-string))
    (parameterize ([current-output-port out] [current-error-port (open-output-nowhere)])
      (system* (find-executable-path "racket") "-l-" "fhir/server-cli" "scaffold" file "--json"))
    (string->jsexpr (get-output-string out)))
  (define (of kind gaps) (filter (lambda (g) (equal? (hash-ref g 'kind) kind)) gaps))

  (define us-core (spec-package-path "hl7.fhir.us.core-8.0.0.tgz" #:optional? #t))
  (define ips (spec-package-path "hl7.fhir.uv.ips.tgz" #:optional? #t))

  (when us-core
    (test-case "US Core 8.0.0: served whole; the rest is prose"
      (define gaps (hash-ref (scaffold (path->string us-core)) 'gaps))
      ;; every requirement of its server statement runs
      (check-equal? (of "capability" gaps) '())
      (define prose (of "prose" gaps))
      (check-true (>= (length prose) 340) (format "~a prose gaps" (length prose)))
      ;; each quoted where it stands: a search parameter by its name
      (check-not-false
       (findf (lambda (g) (equal? (hash-ref (hash-ref g 'source) 'path #f)
                                  "rest.resource[Condition].searchParam[patient].documentation"))
              prose))
      ;; a constraint that follows a reference is enforced only in part
      (define c (of "constraint" gaps))
      (check-equal? (map (lambda (g) (hash-ref (hash-ref g 'source) 'field)) c) '("provenance-1"))
      (check-equal? (hash-ref (car c) 'state) "partly")))

  (when ips
    (test-case "IPS 2.0.1: obligations of two actors; $summary has no logic"
      (define gaps (hash-ref (scaffold (path->string ips)) 'gaps))
      (define obligations (of "obligation" gaps))
      (check-true (>= (length obligations) 580) (format "~a obligation gaps" (length obligations)))
      (check-equal? (sort (remove-duplicates (map (lambda (g) (car (string-split (hash-ref g 'actor) " ")))
                                                  obligations))
                          string<?)
                    '("Consumer" "Creator"))
      (check-not-false (findf (lambda (g) (regexp-match? #rx"^SHALL:populate-if-known Practitioner.name" (hash-ref g 'text)))
                              obligations))
      (check-equal? (map (lambda (g) (hash-ref g 'text)) (of "capability" gaps))
                    '("Patient operation summary: operation not implemented")))
    (test-case "IPS 2.0.1: --out writes a place to fill each gap, --check says where each stands"
      (define dir (make-temporary-directory "scaffold-~a"))
      (define (run . args)
        (define out (open-output-string))
        (define ok? (parameterize ([current-output-port out] [current-error-port (open-output-nowhere)])
                      (apply system* (find-executable-path "racket") "-l-" "fhir/server-cli" "scaffold" (path->string ips) args)))
        (values ok? (get-output-string out)))
      (define-values (_w wrote) (run "--out" (path->string dir)))
      (check-regexp-match #rx"rules/PatientRules[.]cql" wrote)
      (check-regexp-match #rx"operations/SummaryOperation[.]cql" wrote)
      (define-values (ok? report) (run "--check" (path->string dir)))
      (check-true ok?)
      (check-regexp-match #rx"582 gaps: 0 filled, 0 failing, 0 declined, 582 open" report)
      ;; a rule that refuses the guide's own examples fails the check (exit 1)
      (define rules (build-path dir "rules" "PatientRules.cql"))
      (display-to-file (regexp-replace #rx"define \"prose-1\": null" (file->string rules) "define \"prose-1\": target.birthDate is null")
                       rules #:exists 'truncate)
      (define-values (ok2? report2) (run "--check" (path->string dir)))
      (check-false ok2?)
      (check-regexp-match #rx"failing prose-1: refuses the guide's own examples" report2))))
