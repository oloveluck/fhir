#lang racket/base

;;; versions-session.rkt — one workspace session under ONE FHIR version, named on the command line
;;; (`racket versions-session.rkt 5.0.0`); versions-workspace-test.rkt runs it for R4, R5 and R6.
;;;
;;; A workspace reads its data by one FHIR version's types (a process holds one: each version is a
;;; process of its own). Whatever the version, every language of the workspace works in that
;;; version's terms: FSH is compiled and its examples validated against its definitions, the store
;;; is searched by its search parameters, FHIRPath, views and SQL read its elements, the trail is
;;; written in its shapes, a map writes its elements, and CQL reads the data through its FHIR
;;; model. The one thing the versions say differently here is where a MedicationRequest names its
;;; medication: R4's `medicationCodeableConcept` is R5's and R6's `medication.concept`.
;;; With no version named (as `raco test` runs every file) it does nothing.

(require rackunit rackunit/log racket/file racket/string racket/list json
         fhir/mcp/workspace fhir/mcp/verbs fhir/mcp/init
         (only-in fhir/mcp/tools tool-name tool-run)
         (only-in fhir/model/registry type-registered?))

;; the version asked for, or #f
(define version
  (let ([args (current-command-line-arguments)])
    (and (= (vector-length args) 1) (vector-ref args 0))))
(define r4? (and version (regexp-match? #rx"^4[.]" version)))
(define r6? (and version (regexp-match? #rx"^6[.]" version)))
(define release (cond [r4? "r4"] [r6? "r6"] [else "r5"]))

;; where this version's MedicationRequest names a coded medication: in FSH, as FHIRPath, in CQL
(define med-rule (if r4? "medicationCodeableConcept" "medication.concept"))
(define med-path (if r4? "medication.ofType(CodeableConcept)" "medication.concept"))
(define med-cql (if r4? "M.medication" "M.medication.concept"))
;; … and how another version names it, which this one must refuse
(define foreign-rule (if r4? "medication.concept" "medicationCodeableConcept"))
(define foreign-says (if r4? "element 'medication' is not defined at MedicationRequest" "`medicationCodeableConcept` is not an element of MedicationRequest"))
;; an element of MedicationRequest another version has and this one does not
(define dropped-element (if r4? "reason" "reasonCode"))

(define ((caller h) name args)
  (define tools (for/hash ([t (in-list (workspace-tools h))]) (values (tool-name t) t)))
  (define-values (text err?) ((tool-run (hash-ref tools name)) args))
  (values (with-handlers ([exn:fail? (lambda (_) text)]) (string->jsexpr text)) err?))

(define dir (make-temporary-directory "versions-workspace-~a"))
(define h (and version (begin (init-workspace! dir #:fhir-version version) (open-hub dir))))
(define call* (and h (caller h)))
(define (call name args) (let-values ([(a err?) (call* name args)]) (check-false err? (format "~a: ~a" name a)) a))
(define (refused name args) (let-values ([(a err?) (call* name args)]) (check-true err? (format "~a: ~a" name a)) a))
(define (rows answer) (hash-ref answer 'rows))

(define fsh
  (string-append
   "Profile: CodedRequest\nParent: MedicationRequest\n* authoredOn 1..1\n\n"
   "Instance: ann\nInstanceOf: Patient\n* name.family = \"Lee\"\n* gender = #female\n* birthDate = \"1980-02-28\"\n\n"
   "Instance: rx1\nInstanceOf: CodedRequest\n* status = #active\n* intent = #order\n"
   "* " med-rule " = http://www.nlm.nih.gov/research/umls/rxnorm#1049502 \"Oxycodone\"\n"
   "* subject = Reference(ann)\n* authoredOn = \"2026-01-05\"\n"))

(define order-map
  (string-append
   "/// url = \"http://example.org/fhir/StructureMap/order\"\n/// name = \"Order\"\n\n"
   "uses \"http://hl7.org/fhir/StructureDefinition/QuestionnaireResponse\" alias QR as source\n"
   "uses \"http://hl7.org/fhir/StructureDefinition/MedicationRequest\" alias MR as target\n\n"
   "group Order(source src : QR, target tgt : MR) {\n"
   "  src -> tgt.status = 'active', tgt.intent = 'order' \"fixed\";\n"
   "  src.subject as s -> tgt.subject = s \"subject\";\n"
   "  src.authored as a -> tgt.authoredOn = a \"when\";\n"
   (if r4?
       (string-append
        "  src.item as item where (linkId = 'drug') then {\n"
        "    item.answer as ans -> tgt.medication = create('CodeableConcept') as c then {\n"
        "      ans.value as v -> c.coding = v \"coding\";\n"
        "    } \"answer\";\n"
        "  } \"drug\";\n")
       (string-append
        "  src.item as item where (linkId = 'drug') -> tgt.medication as m then {\n"
        "    item.answer as ans -> m.concept as c then {\n"
        "      ans.value as v -> c.coding = v \"coding\";\n"
        "    } \"answer\";\n"
        "  } \"drug\";\n"))
   "}\n"))

(define form
  (string-append
   "{\"resourceType\":\"QuestionnaireResponse\",\"id\":\"q1\",\"questionnaire\":\"http://example.org/Questionnaire/order\","
   "\"status\":\"completed\",\"subject\":{\"reference\":\"Patient/ann\"},\"authored\":\"2026-01-05T10:00:00Z\","
   "\"item\":[{\"linkId\":\"drug\",\"answer\":[{\"valueCoding\":{\"system\":\"http://www.nlm.nih.gov/research/umls/rxnorm\",\"code\":\"1049502\"}}]}]}"))

(define library
  (string-append
   "library Rx version '1.0.0'\nusing FHIR version '" (or version "") "'\ninclude FHIRHelpers version '" (or version "") "'\n"
   "codesystem \"RxNorm\": 'http://www.nlm.nih.gov/research/umls/rxnorm'\ncode \"Oxycodone\": '1049502' from \"RxNorm\"\n"
   "context Patient\n"
   "define \"Female\": Patient.gender = 'female'\n"
   "define \"Orders\": [MedicationRequest: \"Oxycodone\"]\n"
   "define \"Has Active Order\": exists (\"Orders\" O where O.status = 'active')\n"))

(when version
 (with-hub h
  (lambda ()
    (test-case "the workspace is of its version: its types, its core package, no warning"
      (define checked (call "check" (hasheq)))
      (define ws (hash-ref checked 'workspace))
      (check-equal? (hash-ref ws 'fhirVersion) version)
      (check-equal? (hash-ref ws 'warnings) '())
      (check-true (ormap (lambda (p) (regexp-match? (regexp (format "hl7[.]fhir[.]~a[.]core" release)) p)) (hash-ref ws 'packages)))
      ;; a resource R6 has and no earlier version does
      (check-equal? (type-registered? 'InsuranceProduct) (and r6? #t)))

    (test-case "FSH: compiled, validated and committed by the version's definitions"
      (check-equal? (hash-ref (call "write" (hasheq 'path "rx.fsh" 'text fsh)) 'problems) '())
      (define staged (call "stage" (hasheq 'path "rx.fsh")))
      (check-equal? (hash-ref staged 'errors) 0)
      (define committed (call "commit" (hasheq 'stage (hash-ref staged 'stage) 'reason "first load")))
      (check-equal? (map (lambda (w) (hash-ref w 'resource)) (hash-ref committed 'written)) '("Patient/ann" "MedicationRequest/rx1")))

    (test-case "an element of another version, or a broken rule of the profile, is refused"
      ;; another version's way of naming the medication is no element of this one's MedicationRequest
      ;; (said when the FSH is compiled, or when what it compiled to is validated: either way the
      ;; stage cannot be committed)
      (define-values (foreign refused?)
        (call* "stage" (hasheq 'keep #f
                               'fsh (string-append "Instance: old\nInstanceOf: MedicationRequest\n* status = #active\n* intent = #order\n"
                                                   "* " foreign-rule " = http://example.org#x\n* subject = Reference(Patient/ann)\n"))))
      (check-true (or refused? (positive? (hash-ref foreign 'errors 0))) (format "~a" foreign))
      (check-regexp-match (regexp foreign-says) (format "~a" foreign))
      (define undated
        (call "stage" (hasheq 'keep #f
                              'fsh (string-append "Instance: undated\nInstanceOf: CodedRequest\n* status = #active\n* intent = #order\n"
                                                  "* " med-rule " = http://example.org#x\n* subject = Reference(Patient/ann)\n"))))
      (check-equal? (hash-ref undated 'errors) 1)
      (check-regexp-match #rx"MedicationRequest.authoredOn: minimum required = 1" (format "~a" (hash-ref undated 'changes))))

    (test-case "search, FHIRPath, a view and SQL read the version's elements"
      (define found (call "query" (hasheq 'language "search" 'text "MedicationRequest?status=active&authoredon=ge2026-01-01")))
      (check-equal? (map (lambda (r) (hash-ref r 'resource)) (rows found)) '("MedicationRequest/rx1"))
      (check-equal? (hash-ref (car (rows found)) 'medication) "Oxycodone")
      (define path (call "query" (hasheq 'language "fhirpath" 'text (format "MedicationRequest.~a.coding.code" med-path))))
      (check-equal? (hash-ref (car (rows path)) 'value) '("1049502"))
      (define view (call "query" (hasheq 'language "view" 'name "orders"
                                         'text (format "SELECT id, ~a.coding.code.first() AS code, authoredOn FROM MedicationRequest" med-path))))
      (check-equal? (rows view) (list (hasheq 'id "rx1" 'code "1049502" 'authoredOn "2026-01-05")))
      (define trail (call "query" (hasheq 'language "sql" 'text "SELECT type, id, reason FROM trail ORDER BY type")))
      (check-equal? (rows trail) (list (hasheq 'type "MedicationRequest" 'id "rx1" 'reason "first load")
                                       (hasheq 'type "Patient" 'id "ann" 'reason "first load"))))

    (test-case "the trail's own records are valid in the version"
      (define checked (hash-ref (call "check" (hasheq 'data #t)) 'data))
      (check-equal? (hash-ref checked 'invalid) 0)
      (check-equal? (hash-ref (hash-ref (hash-ref checked 'byType) 'AuditEvent) 'checked) 1)
      (check-equal? (hash-ref (hash-ref (hash-ref checked 'byType) 'Provenance) 'checked) 1))

    (test-case "a change stated as the rules that change, and its history"
      (define staged (call "stage" (hasheq 'fsh "Instance: MedicationRequest/rx1\n* note.text = \"reviewed\"\n")))
      (call "commit" (hasheq 'stage (hash-ref staged 'stage) 'reason "review"))
      (define history (call "describe" (hasheq 'ref "MedicationRequest/rx1/_history")))
      (check-equal? (map (lambda (v) (hash-ref v 'reason)) (hash-ref history 'versions)) '("review" "first load")))

    (test-case "the mapping language writes the version's elements"
      (check-equal? (hash-ref (call "write" (hasheq 'path "order.map" 'text order-map)) 'problems) '())
      (make-directory* (build-path dir "incoming"))
      (display-to-file form (build-path dir "incoming" "q1.json"))
      (define staged (call "stage" (hasheq 'path "incoming/q1.json")))
      (call "commit" (hasheq 'stage (hash-ref staged 'stage) 'reason "an order form"))
      (define ran (call "run" (hasheq 'path "order.map")))
      (check-equal? (hash-ref (hash-ref ran 'summary) 'invalid) 0)
      (define made (hash-ref (car (rows ran)) 'resource))
      (define concept (if r4? (hash-ref made 'medicationCodeableConcept) (hash-ref (hash-ref made 'medication) 'concept)))
      (check-equal? (hash-ref (car (hash-ref concept 'coding)) 'code) "1049502")
      ;; a target element the version does not have is a finding at its rule
      (define bad (call "write" (hasheq 'path "bad.map" 'text (string-replace (string-replace order-map "tgt.authoredOn" "tgt.authoredOnn")
                                                                               "StructureMap/order" "StructureMap/bad"))))
      (check-regexp-match #rx"`authoredOnn` is not an element of MedicationRequest" (format "~a" (hash-ref bad 'problems)))
      (delete-file (build-path dir "bad.map")))

    (test-case "CQL reads the data through the version's FHIR model"
      (check-equal? (hash-ref (call "write" (hasheq 'path "Rx.cql" 'text library)) 'problems) '())
      (define ran (call "run" (hasheq 'path "Rx.cql")))
      (check-equal? (rows ran) (list (hasheq 'patient "ann" 'Female #t 'Orders '("MedicationRequest/rx1") '|Has Active Order| #t)))
      ;; asked without a file: the workspace's model, and the workspace's library by its name
      (define asked (call "query" (hasheq 'language "cql" 'text (format "Rx.\"Has Active Order\" and exists [MedicationRequest] M where ~a is not null" med-cql))))
      (check-equal? (hash-ref (car (rows asked)) 'Query) #t)
      ;; an element another version has is no element; a library written for another version is told
      ;; which model reads this workspace
      (define dropped (refused "query" (hasheq 'language "cql" 'text (format "[MedicationRequest] M return M.~a" dropped-element))))
      (check-regexp-match (regexp (format "MedicationRequest has no element '~a'" dropped-element)) (format "~a" dropped))
      (define other (if r4? "5.0.0" "4.0.1"))
      (define other-library (call "write" (hasheq 'path "Other.cql" 'text (format "library Other\nusing FHIR version '~a'\ncontext Patient\ndefine X: 1\n" other))))
      (check-regexp-match (regexp (regexp-quote (format "the workspace is FHIR ~a, which CQL reads with `using FHIR version '~a'`" version version)))
                          (format "~a" (hash-ref other-library 'problems)))))))

(delete-directory/files dir)
;; a failed check is this process's exit status (the test that runs it reads that)
(when version (void (test-log #:display? #t #:exit? #t)))
