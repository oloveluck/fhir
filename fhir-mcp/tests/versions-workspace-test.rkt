#lang racket/base

;;; versions-workspace-test.rkt — the agent workspace under FHIR R4, R5 and R6: the same session
;;; (versions-session.rkt) in each, one process a version (a process holds one version's types).
;;;
;;; The session is every language of the workspace over one small store: FSH written, staged and
;;; committed; another version's element and a broken profile rule refused; search, FHIRPath, a
;;; view and SQL's `trail`; the trail's own records valid in the version; a change stated as rules
;;; and its history; a map; a CQL library and an ad-hoc CQL query. It is how the R5 trail's reason
;;; (written as R6's `why`, which R5 does not define) was found: R4 and R6 each had a test.

(require rackunit racket/port racket/runtime-path racket/system)

(define-runtime-path session "versions-session.rkt")

;; run : version -> (values boolean string)   did every check of the session hold, and what it printed
(define (run version)
  (define out (open-output-string))
  (define ok?
    (parameterize ([current-output-port out] [current-error-port out])
      (system* (find-executable-path (find-system-path 'exec-file)) (path->string session) version)))
  (values ok? (get-output-string out)))

(for ([version (in-list '("4.0.1" "5.0.0" "6.0.0-ballot4"))])
  (test-case (string-append "a workspace of FHIR " version ": every language, in that version's terms")
    (define-values (ok? printed) (run version))
    (check-true ok? printed)
    (check-regexp-match #rx"8 tests passed" printed)))
