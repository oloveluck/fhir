#lang racket/base

;;; tests/fills-test.rkt — a guide's gaps filled, checked and enforced (store/fills.rkt): a small
;;; guide written here says two things its profiles cannot (a pupil has a birth date; no two
;;; completed doses of one vaccine for a pupil), `scaffold` lists them with a place to fill each,
;;; the fills are written in CQL, the check holds them to the guide's own examples and to tests,
;;; and a server given the fills refuses the writes they refuse.

(module+ test
  (require rackunit racket/file racket/string racket/list racket/path json
           fhir/r4/schemas
           fhir/package fhir/data-source
           fhir/store/fhir-sqlite fhir/store/ig-server fhir/store/scaffold fhir/store/fills
           (only-in fhir/http/server answer response-status response-body)
           fsh/project)

  (define dir (make-temporary-directory "fills-~a"))
  (define guide (build-path dir "guide"))
  (make-directory* guide)
  (display-to-file "id: example.school\ncanonical: http://example.org/school\nname: School\nversion: 0.1.0\nfhirVersion: 4.0.1\nstatus: draft\n"
                   (build-path guide "sushi-config.yaml"))
  (display-to-file #<<FSH
Profile: Pupil
Parent: Patient
Id: pupil
Description: "A pupil of the school. A pupil SHALL have a birth date."

Profile: Dose
Parent: Immunization
Id: dose
Description: "A vaccination given at school. A pupil SHALL NOT have two completed doses of one vaccine."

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
                   (build-path guide "guide.fsh"))
  (define tgz (build-path dir "school.tgz"))
  (void (pack-project! (compile-project guide) tgz))
  (define-values (_m resources examples) (read-package tgz))

  ;; ---- the gaps, and a place to fill each ----
  (define gaps (map gap->jsexpr (guide-gaps resources #f '() (lambda (_) #f))))
  (define prose (filter (lambda (g) (equal? (hash-ref g 'kind) "prose")) gaps))
  (check-equal? (sort (map (lambda (g) (hash-ref (hash-ref g 'source) 'type)) prose) string<?) '("Immunization" "Patient"))
  (define fills-dir (build-path dir "fills"))
  (make-directory* fills-dir)
  (call-with-output-file (build-path fills-dir "gaps.json") (lambda (o) (write-json (hasheq 'gaps gaps) o)))
  (define written (write-fills! fills-dir gaps "4.0.1" '()))
  (check-equal? (sort (map (lambda (p) (path->string (file-name-from-path p))) written) string<?)
                '("ImmunizationRules.cql" "PatientRules.cql" "declined.json"))
  ;; a second scaffold adds nothing where a define is there already
  (check-equal? (write-fills! fills-dir gaps "4.0.1" '()) '())

  (define (gap-of type) (hash-ref (findf (lambda (g) (equal? (hash-ref (hash-ref g 'source) 'type) type)) prose) 'id))
  (define (fill! type body)
    (define f (build-path fills-dir "rules" (format "~aRules.cql" type)))
    (define id (gap-of type))
    (display-to-file (string-replace (file->string f) (format "define \"~a\": null" id) (format "define \"~a\": ~a" id body))
                     f #:exists 'truncate))

  (test-case "open until filled"
    (define states (check-fills (read-fills fills-dir) (map cdr examples)))
    (check-equal? (remove-duplicates (map state-status states)) '(open)))

  (fill! "Patient" "target.birthDate is not null")
  (fill! "Immunization"
         (string-append "target.status != 'completed' or not exists ([Immunization] I where I.id != target.id "
                        "and I.status = 'completed' and I.vaccineCode ~ target.vaccineCode)"))

  (test-case "filled, held to the guide's examples"
    (define fs (read-fills fills-dir))
    (define states (check-fills fs (map cdr examples)))
    (check-equal? (map state-status states) '(filled filled))
    ;; a rule asked of a record and the records as they would stand
    (define ann (hasheq 'resourceType "Patient" 'id "ann" 'birthDate "2015-03-01"))
    (define (dose id code) (hasheq 'resourceType "Immunization" 'id id 'status "completed"
                                   'vaccineCode (hasheq 'coding (list (hasheq 'system "http://hl7.org/fhir/sid/cvx" 'code code)))
                                   'patient (hasheq 'reference "Patient/ann") 'occurrenceDateTime "2022-09-01"))
    (define data (resources->data-source (list ann (dose "d1" "03"))))
    (check-equal? (map cdr (write-refusals fs (dose "d2" "03") #f data))
                  '("A pupil SHALL NOT have two completed doses of one vaccine."))
    (check-equal? (write-refusals fs (dose "d2" "08") #f data) '())
    (check-equal? (map cdr (write-refusals fs (hasheq 'resourceType "Patient" 'id "bob") #f data))
                  '("A pupil SHALL have a birth date.")))

  (test-case "failing: a test answered otherwise, a rule that refuses an example, CQL that does not translate"
    (define tests (build-path fills-dir "tests"))
    (make-directory* tests)
    (call-with-output-file (build-path tests "t.json") #:exists 'truncate
      (lambda (o) (write-json (list (hasheq 'gap (gap-of "Patient") 'write (hasheq 'resourceType "Patient" 'id "x") 'expect "accept")) o)))
    (define s1 (findf (lambda (s) (equal? (state-gap s) (gap-of "Patient"))) (check-fills (read-fills fills-dir) (map cdr examples))))
    (check-eq? (state-status s1) 'failing)
    (check-regexp-match #rx"expecting accept: refuse" (state-detail s1))
    (delete-file (build-path tests "t.json"))
    (fill! "Patient" "target.birthDate is not null") ; unchanged
    (define f (build-path fills-dir "rules" "PatientRules.cql"))
    (define good (file->string f))
    (display-to-file (string-replace good "target.birthDate is not null" "target.birthDate is null") f #:exists 'truncate)
    (define s2 (findf (lambda (s) (equal? (state-gap s) (gap-of "Patient"))) (check-fills (read-fills fills-dir) (map cdr examples))))
    (check-regexp-match #rx"refuses the guide's own example Patient/ann" (state-detail s2))
    (display-to-file (string-replace good "target.birthDate is not null" "target.birthDat is not null") f #:exists 'truncate)
    (define s3 (findf (lambda (s) (equal? (state-gap s) (gap-of "Patient"))) (check-fills (read-fills fills-dir) (map cdr examples))))
    (check-regexp-match #rx"does not run: .*no element 'birthDat'" (state-detail s3))
    (display-to-file good f #:exists 'truncate))

  (test-case "declined"
    (call-with-output-file (build-path fills-dir "declined.json") #:exists 'truncate
      (lambda (o) (write-json (hasheq (string->symbol (gap-of "Patient")) "the register keeps pupils without a date") o)))
    (define fs (read-fills fills-dir))
    (define states (check-fills fs (map cdr examples)))
    (check-equal? (state-status (findf (lambda (s) (equal? (state-gap s) (gap-of "Patient"))) states)) 'declined)
    (check-equal? (state-status (findf (lambda (s) (equal? (state-gap s) (gap-of "Immunization"))) states)) 'filled)
    ;; a declined gap's rule holds nothing
    (check-equal? (write-refusals fs (hasheq 'resourceType "Patient" 'id "bob") #f (resources->data-source '())) '())
    (void (call-with-output-file (build-path fills-dir "declined.json") #:exists 'truncate (lambda (o) (write-string "{}" o)))))

  (test-case "a server given the fills refuses what they refuse"
    (define fs (read-fills fills-dir))
    (define store (open-fhir-store (build-path dir "school.db")))
    (define srv (make-ig-server store tgz #:url "http://example.org/fhir"
                                #:rules (lambda (js previous data)
                                          (for/list ([x (in-list (write-refusals fs js previous data))]) (cdr x)))))
    (let-values ([(loaded listed) (load-ig-examples! srv)]) (check-equal? listed '()))
    (define app (ig-server-app srv))
    (define host '(("host" . "example.org") ("content-type" . "application/fhir+json")))
    (define (put! type id body)
      (define r (answer app "PUT" (format "/~a/~a" type id) host (jsexpr->string (hash-set body 'id id))))
      (values (response-status r) (bytes->string/utf-8 (response-body r))))
    (define-values (s1 b1) (put! "Patient" "bob" (hasheq 'resourceType "Patient" 'name (list (hasheq 'family "Oduya")))))
    (check-equal? s1 422)
    (check-regexp-match #rx"A pupil SHALL have a birth date" b1)
    (define (dose code) (hasheq 'resourceType "Immunization" 'status "completed"
                                'vaccineCode (hasheq 'coding (list (hasheq 'system "http://hl7.org/fhir/sid/cvx" 'code code)))
                                'patient (hasheq 'reference "Patient/ann") 'occurrenceDateTime "2022-09-01"))
    (define-values (s2 b2) (put! "Immunization" "d2" (dose "03")))
    (check-equal? s2 422)
    (check-regexp-match #rx"two completed doses" b2)
    (define-values (s3 _b3) (put! "Immunization" "d3" (dose "08")))
    (check-equal? s3 201)
    ;; the stored dose may be updated: it is not compared with its own earlier version
    (define-values (s4 _b4) (put! "Immunization" "d1" (hash-set (dose "03") 'occurrenceDateTime "2021-09-02")))
    (check-equal? s4 200))

  (test-case "an operation with no logic, given it"
    (define od (hasheq 'resourceType "OperationDefinition" 'id "count" 'url "http://example.org/school/OperationDefinition/count"
                       'code "dose-count" 'name "DoseCount" 'status "draft" 'kind "operation" 'system #f 'type #f 'instance #t
                       'resource (list "Patient")
                       'parameter (list (hasheq 'name "count" 'use "out" 'min 1 'max "1" 'type "integer"))))
    (define ops (build-path dir "ops"))
    (make-directory* ops)
    (define g (hasheq 'id "operation-1" 'kind "operation" 'text "$dose-count: doses of a pupil" 'source (hasheq 'artifact "OperationDefinition/count")))
    (call-with-output-file (build-path ops "gaps.json") (lambda (o) (write-json (hasheq 'gaps (list g)) o)))
    (define stubs (write-fills! ops (list g) "4.0.1" (list od)))
    (check-not-false (member "DoseCountOperation.cql" (map (lambda (p) (path->string (file-name-from-path p))) stubs)))
    (check-false (operation-with-logic (read-fills ops) od))   ; still null
    (define f (build-path ops "operations" "DoseCountOperation.cql"))
    (display-to-file (string-replace (file->string f) "define \"count\": null" "define \"count\": Count([Immunization])") f #:exists 'truncate)
    (define fs (read-fills ops))
    (check-equal? (map state-status (check-fills fs '())) '(filled))
    (check-not-false (operation-with-logic fs od))))
