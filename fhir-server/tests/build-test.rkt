#lang racket/base

;;; tests/build-test.rkt — `raco fhir-server build`: a small guide written here compiled whole. Its
;;; profiles say three things in English the generated server cannot enforce (a pupil has a birth
;;; date; no second completed dose of one vaccine; a completed dose says when) and it defines an
;;; operation with no logic. A stand-in agent (tests/build-agent.rkt) writes Racket and CQL for
;;; them; the build checks the code against the guide's example and the tests the agent wrote,
;;; gives a failure back to the agent, keeps the result with a lock, builds an unchanged guide again
;;; without the agent, and the server it links refuses what the code refuses.

(module+ test
  (require rackunit racket/file racket/string racket/list racket/port racket/system racket/runtime-path json
           fhir/r4/schemas fhir/package fhir/operation
           fhir/store/fhir-sqlite fhir/store/ig-server fhir/store/build
           (only-in fhir/http/server answer response-status response-body))

  (define-runtime-path agent-file "build-agent.rkt")
  (define dir (make-temporary-directory "build-~a"))
  (define guide (build-path dir "guide"))
  (make-directory* guide)
  (display-to-file "id: example.school\ncanonical: http://example.org/school\nname: School\nversion: 0.1.0\nfhirVersion: 4.0.1\nstatus: draft\n"
                   (build-path guide "sushi-config.yaml"))
  (define (write-guide! dose-description)
    (display-to-file (string-append #<<FSH
Profile: Pupil
Parent: Patient
Id: pupil
Description: "A pupil of the school. A pupil SHALL have a birth date."

Profile: Dose
Parent: Immunization
Id: dose
FSH
                                    "\nDescription: \"" dose-description "\"\n\n" #<<FSH
Instance: dose-count
InstanceOf: OperationDefinition
Usage: #definition
* url = "http://example.org/school/OperationDefinition/dose-count"
* name = "DoseCount"
* status = #draft
* kind = #operation
* code = #dose-count
* description = "How many doses a pupil has had."
* resource = #Patient
* system = false
* type = false
* instance = true
* parameter[0].name = #count
* parameter[0].use = #out
* parameter[0].min = 1
* parameter[0].max = "1"
* parameter[0].type = #integer

Instance: ann
InstanceOf: Pupil
Usage: #example
* name.family = "Ng"
* birthDate = "2015-03-01"

Instance: d1
InstanceOf: Dose
Usage: #example
* status = #completed
* vaccineCode = http://hl7.org/fhir/sid/cvx#03
* patient = Reference(Patient/ann)
* occurrenceDateTime = "2021-09-01"
FSH
                                    )
                     (build-path guide "guide.fsh") #:exists 'truncate))
  (define dose-words (string-append "A vaccination given at school. A pupil SHALL NOT have two completed doses of one vaccine. "
                                    "A completed dose SHALL state when it was given. The server SHALL find a pupil's doses by patient. "
                                    "A client SHALL send each dose once. A dose SHOULD record its lot number."))
  (write-guide! dose-words)
  (define app (build-path dir "app"))

  ;; build! : extra-args -> (values exit-code stdout)
  (define (build! . extra)
    (define out (open-output-string))
    (define code
      (parameterize ([current-output-port out] [current-error-port (open-output-nowhere)])
        (apply system*/exit-code (find-executable-path "racket") "-l-" "fhir/server-cli" "build" (path->string guide)
               "-o" (path->string app) extra)))
    (values code (get-output-string out)))
  (define agent (format "racket ~a careless" (path->string agent-file)))
  (define (calls) (string-length (file->string (build-path app ".build" "agent-calls"))))
  (define (lock-statuses) (for/hash ([(k v) (in-hash (hash-ref (build-lock app) 'statements))]) (values (hash-ref v 'text) (hash-ref v 'status))))

  (test-case "the guide's English compiled: tests and code by separate passes, failures given back, every statement implemented"
    (define-values (code out) (build! "--agent" agent))
    (check-equal? code 0 out)
    ;; one session a pass, every unit together; then the units that failed: the disputed test back
    ;; to the test pass, the code that failed (and the test file it deleted, put back) to the code pass
    (check-regexp-match #rx"agent round 1 [(]tests, code[)]: [$]dose-count, Immunization, Patient [(]5 statements[)]: 3 implemented, 2 failing\nagent round 2 [(]tests, code[)]: Immunization, Patient [(]4 statements[)]: 4 implemented" out)
    ;; the client's statement and the advice are set aside by the compiler, not given to the agent
    (check-regexp-match #rx"example.school 0.1.0: 7 statements: 5 implemented, 2 set-aside" out)
    (check-false (regexp-match? #rx"A client SHALL|SHOULD record" (file->string (build-path app ".build" "round-1-session-1.prompt.md"))))
    (check-equal? (calls) 4)
    (define r2-tests (file->string (build-path app ".build" "round-2-session-1-tests.prompt.md")))
    (check-regexp-match #rx"Tests the code pass disputes.*tests/doses.json" r2-tests)
    (define r2-code (file->string (build-path app ".build" "round-2-session-1.prompt.md")))
    (check-regexp-match #rx"tests/when.json is the test pass's and was changed here: it was put back" r2-code)
    (check-true (file-exists? (build-path app "tests" "when.json")))
    (check-false (file-exists? (build-path app "disputes.json")))
    (check-equal? (sort (map symbol->string (hash-keys (hash-ref (build-lock app) 'tests))) string<?)
                  '("tests/count.json" "tests/doses.json" "tests/found.json" "tests/pupil.json" "tests/when.json"))
    (check-equal? (lock-statuses)
                  (hash "A pupil SHALL have a birth date." "implemented"
                        "A pupil SHALL NOT have two completed doses of one vaccine." "implemented"
                        "A completed dose SHALL state when it was given." "implemented"
                        "The server SHALL find a pupil's doses by patient." "implemented"
                        "A client SHALL send each dose once." "set-aside"
                        "A dose SHOULD record its lot number." "set-aside"
                        "$dose-count: How many doses a pupil has had." "implemented"))
    ;; which code implements what, in Racket and CQL (the rule that reads other records is CQL);
    ;; what the generated server holds, by its tests
    (check-equal? (sort (for/list ([(k v) (in-hash (hash-ref (build-lock app) 'statements))] #:when (pair? (hash-ref v 'by))) (car (hash-ref v 'by))) string<?)
                  '("operations/dose_count.rkt" "rules/ImmunizationRules.cql" "rules/pupil.rkt"
                    "the generated server (tests/found.json)" "the generated server (tests/when.json)"))
    (check-true (file-exists? (build-path app "README.md"))))

  (test-case "an unchanged guide builds again without the agent, to the same lock"
    (define before (file->string (build-path app "build.lock")))
    (define-values (code out) (build! "--agent" agent))
    (check-equal? code 0)
    (check-equal? (calls) 4)
    (check-equal? (length (regexp-match* #rx"up to date" out)) 3)
    (check-equal? (file->string (build-path app "build.lock")) before))

  (test-case "a changed statement: only its unit goes to the agent; a decline the review disagrees with goes back"
    (write-guide! (string-append dose-words " A dose SHALL be recorded by a nurse."))
    (define-values (code out) (build! "--agent" agent))
    (check-equal? code 0 out)
    (check-equal? (calls) 9)
    (check-regexp-match #rx"Patient: 1 statement, up to date" out)
    (check-regexp-match #rx"agent round 1 [(]tests, code[)]: Immunization [(]4 statements[)]: 3 implemented, 1 declined\nagent round 1 [(]review[)]: 1 decline: 0 agreed, 1 disagreed\nagent round 2 [(]code[)]: Immunization [(]4 statements[)]: 3 implemented, 1 declined\nagent round 2 [(]review[)]: 1 decline: 1 agreed, 0 disagreed" out)
    (check-false (regexp-match? #rx"SHALL have a birth date" (file->string (build-path app ".build" "round-1-session-1.prompt.md"))))
    (check-regexp-match #rx"the review disagrees: who gave a dose" (file->string (build-path app ".build" "round-2-session-1.prompt.md")))
    (check-equal? (hash-ref (lock-statuses) "A dose SHALL be recorded by a nurse.") "declined")
    ;; a review that disagrees, standing, is said
    (define b (open-build app))
    (define nurse (for/first ([(k v) (in-hash (hash-ref (build-lock app) 'statements))] #:when (regexp-match? #rx"nurse" (hash-ref v 'text))) (symbol->string k)))
    (define reviewed (build-path app "reviewed.json"))
    (define kept (file->string reviewed))
    (call-with-output-file reviewed #:exists 'truncate
      (lambda (o) (write-json (hasheq (string->symbol nurse) (hasheq 'declined (hash-ref (build-declined b) nurse) 'verdict "disagree: a nurse is a role a Practitioner states")) o)))
    (define-values (code2 out2) (build!))
    (check-equal? code2 0)
    (check-regexp-match #rx"warning: [^\n]*nurse[^\n]*declined, a dose records no role [^\n]* the review disagrees: a nurse is a role a Practitioner states" out2)
    (check-regexp-match #rx"1 disputed" out2)
    (display-to-file kept reviewed #:exists 'truncate)
    (write-guide! dose-words))

  (test-case "code broken by hand fails the build at its statement"
    (define f (build-path app "rules" "pupil.rkt"))
    (define good (file->string f))
    (display-to-file (string-replace good "'birthDate" "'gender") f #:exists 'truncate)
    (define-values (code out) (build!))
    (check-equal? code 1)
    (check-regexp-match #rx"error: StructureDefinition/pupil description: \"A pupil SHALL have a birth date.\" [(]s[0-9a-f]+[)]: pupil.rkt: refuses the guide's own example Patient/ann" out)
    (display-to-file "#lang racket/base\n(provide type)\n(define type \"Patient\")\n" f #:exists 'truncate)
    (define-values (code2 out2) (build!))
    (check-equal? code2 1)
    (check-regexp-match #rx"error: rules/pupil.rkt: does not load: provides no `satisfies`" out2)
    (display-to-file good f #:exists 'truncate)
    ;; code in a language the build does not run is said, not passed over
    (define py (build-path app "rules" "doses.py"))
    (display-to-file "TYPE = 'Immunization'\n" py #:exists 'truncate)
    (define-values (code4 out4) (build!))
    (check-equal? code4 1)
    (check-regexp-match #rx"error: rules/doses.py: is not code the build runs: write it in Racket [(][.]rkt[)] or CQL [(][.]cql[)]" out4)
    (delete-file py)
    (define-values (code3 _out3) (build!))
    (check-equal? code3 0))

  (test-case "the server linked from the build refuses what the code refuses, and answers the operation"
    (define b (open-build app))
    (define tgz (build-path dir "school.tgz"))
    (void ((dynamic-require 'fsh/project 'pack-project!) ((dynamic-require 'fsh/project 'compile-project) guide) tgz))
    (define-values (_m resources _e) (read-package tgz))
    (for ([o (in-list (build-operations b (filter (lambda (r) (equal? (hash-ref r 'resourceType #f) "OperationDefinition")) (map cdr resources))))])
      (register-operation! o))
    (define srv (make-ig-server (open-fhir-store (build-path dir "school.db")) tgz #:url "http://example.org/fhir"
                                #:rules (lambda (js previous data) (build-refusals b js previous data))))
    (let-values ([(loaded listed) (load-ig-examples! srv)]) (check-equal? listed '()))
    (define host '(("host" . "example.org") ("content-type" . "application/fhir+json")))
    (define (call method path [body #f])
      (define r (answer (ig-server-app srv) method path host (if body (jsexpr->string body) "")))
      (values (response-status r) (bytes->string/utf-8 (response-body r))))
    (define-values (s1 b1) (call "PUT" "/Patient/bob" (hasheq 'resourceType "Patient" 'id "bob")))
    (check-equal? s1 422)
    (check-regexp-match #rx"A pupil SHALL have a birth date. [(]s[0-9a-f]+[)]" b1)
    (define (dose id code [when "2022-09-01"])
      (define d (hasheq 'resourceType "Immunization" 'id id 'status "completed"
                        'vaccineCode (hasheq 'coding (list (hasheq 'system "http://hl7.org/fhir/sid/cvx" 'code code)))
                        'patient (hasheq 'reference "Patient/ann")))
      (if when (hash-set d 'occurrenceDateTime when) d))
    (define-values (s2 b2) (call "PUT" "/Immunization/d2" (dose "d2" "03")))
    (check-equal? s2 422)
    (check-regexp-match #rx"two completed doses" b2)
    (define-values (s3 b3) (call "PUT" "/Immunization/d3" (dose "d3" "08" #f)))
    (check-equal? s3 422)
    ;; held by the generated server itself: R4 requires a dose's occurrence (no rule was written)
    (check-regexp-match #rx"Immunization[.]occurrence\\[x\\]" b3)
    (define-values (s4 _b4) (call "PUT" "/Immunization/d4" (dose "d4" "08")))
    (check-equal? s4 201)
    (define-values (s5 b5) (call "GET" "/Patient/ann/$dose-count"))
    (check-equal? s5 200)
    (check-equal? (hash-ref (car (hash-ref (string->jsexpr b5) 'parameter)) 'valueInteger) 2))

  (delete-directory/files dir))
