#lang racket/base

;;; r6-workspace-test.rkt — a workspace whose FHIR version is R6 (its fourth ballot).
;;;
;;; A workspace reads its data by one FHIR version's types (a process holds one: this test is a
;;; process of its own). Stated as `fhirVersion: 6.0.0-ballot4`, every language of the workspace
;;; works in R6's terms: FSH is compiled and its examples validated against R6's definitions, the
;;; store is searched by R6's search parameters, FHIRPath, views and SQL read R6's elements, a map
;;; writes them, and CQL reads the data through its FHIR 6.0.0-ballot4 model. The one thing the
;;; three versions say differently here is where a MedicationRequest names its medication: R4's
;;; `medicationCodeableConcept` is R6's `medication.concept`.

(require rackunit racket/file racket/string racket/list json
         fhir/mcp/workspace fhir/mcp/verbs fhir/mcp/init
         (only-in fhir/mcp/tools tool-name tool-run)
         (only-in fhir/model/registry type-registered?))

(define ((caller h) name args)
  (define tools (for/hash ([t (in-list (workspace-tools h))]) (values (tool-name t) t)))
  (define-values (text err?) ((tool-run (hash-ref tools name)) args))
  (values (with-handlers ([exn:fail? (lambda (_) text)]) (string->jsexpr text)) err?))

(define dir (make-temporary-directory "r6-workspace-~a"))
(void (init-workspace! dir #:fhir-version "6.0.0-ballot4"))
(define h (open-hub dir))
(define call* (caller h))
(define (call name args) (let-values ([(a err?) (call* name args)]) (check-false err? (format "~a: ~a" name a)) a))
(define (refused name args) (let-values ([(a err?) (call* name args)]) (check-true err? (format "~a: ~a" name a)) a))
(define (rows answer) (hash-ref answer 'rows))

(define fsh
  (string-append
   "Profile: CodedRequest\nParent: MedicationRequest\n* medication.concept 1..1\n* authoredOn 1..1\n\n"
   "Instance: ann\nInstanceOf: Patient\n* name.family = \"Lee\"\n* gender = #female\n* birthDate = \"1980-02-28\"\n\n"
   "Instance: rx1\nInstanceOf: CodedRequest\n* status = #active\n* intent = #order\n"
   "* medication.concept = http://www.nlm.nih.gov/research/umls/rxnorm#1049502 \"Oxycodone\"\n"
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
   "  src.item as item where (linkId = 'drug') -> tgt.medication as m then {\n"
   "    item.answer as ans -> m.concept as c then {\n"
   "      ans.value as v -> c.coding = v \"coding\";\n"
   "    } \"answer\";\n"
   "  } \"drug\";\n"
   "}\n"))

(define form
  (string-append
   "{\"resourceType\":\"QuestionnaireResponse\",\"id\":\"q1\",\"questionnaire\":\"http://example.org/Questionnaire/order\","
   "\"status\":\"completed\",\"subject\":{\"reference\":\"Patient/ann\"},\"authored\":\"2026-01-05T10:00:00Z\","
   "\"item\":[{\"linkId\":\"drug\",\"answer\":[{\"valueCoding\":{\"system\":\"http://www.nlm.nih.gov/research/umls/rxnorm\",\"code\":\"1049502\"}}]}]}"))

(define library
  (string-append
   "library Rx version '1.0.0'\nusing FHIR version '6.0.0-ballot4'\ninclude FHIRHelpers version '6.0.0-ballot4'\n"
   "codesystem \"RxNorm\": 'http://www.nlm.nih.gov/research/umls/rxnorm'\ncode \"Oxycodone\": '1049502' from \"RxNorm\"\n"
   "context Patient\n"
   "define \"Female\": Patient.gender = 'female'\n"
   "define \"Orders\": [MedicationRequest: \"Oxycodone\"]\n"
   "define \"Has Active Order\": exists (\"Orders\" O where O.status = 'active')\n"))

(with-hub h
  (lambda ()
    (test-case "the workspace is R6: its types, its core package, no warning"
      (define checked (call "check" (hasheq)))
      (define ws (hash-ref checked 'workspace))
      (check-equal? (hash-ref ws 'fhirVersion) "6.0.0-ballot4")
      (check-equal? (hash-ref ws 'warnings) '())
      (check-true (ormap (lambda (p) (regexp-match? #rx"hl7[.]fhir[.]r6[.]core" p)) (hash-ref ws 'packages)))
      ;; a resource R6 has and R5 does not
      (check-true (type-registered? 'InsuranceProduct)))

    (test-case "FSH: compiled, validated and committed as R6"
      (check-equal? (hash-ref (call "write" (hasheq 'path "rx.fsh" 'text fsh)) 'problems) '())
      (define staged (call "stage" (hasheq 'path "rx.fsh")))
      (check-equal? (hash-ref staged 'errors) 0)
      (define committed (call "commit" (hasheq 'stage (hash-ref staged 'stage) 'reason "first load")))
      (check-equal? (map (lambda (w) (hash-ref w 'resource)) (hash-ref committed 'written)) '("Patient/ann" "MedicationRequest/rx1")))

    (test-case "an element of another version, or a broken rule of the profile, is refused"
      ;; R4's way of naming the medication is no element of R6's MedicationRequest
      (define r4-shaped
        (refused "stage" (hasheq 'fsh (string-append "Instance: old\nInstanceOf: MedicationRequest\n* status = #active\n* intent = #order\n"
                                                     "* medicationCodeableConcept = http://example.org#x\n* subject = Reference(Patient/ann)\n"))))
      (check-regexp-match #rx"`medicationCodeableConcept` is not an element of MedicationRequest" (format "~a" r4-shaped))
      (define undated
        (call "stage" (hasheq 'keep #f
                              'fsh (string-append "Instance: undated\nInstanceOf: CodedRequest\n* status = #active\n* intent = #order\n"
                                                  "* medication.concept = http://example.org#x\n* subject = Reference(Patient/ann)\n"))))
      (check-equal? (hash-ref undated 'errors) 1)
      (check-regexp-match #rx"MedicationRequest.authoredOn: minimum required = 1" (format "~a" (hash-ref undated 'changes))))

    (test-case "search, FHIRPath, a view and SQL read R6's elements"
      (define found (call "query" (hasheq 'language "search" 'text "MedicationRequest?status=active&authoredon=ge2026-01-01")))
      (check-equal? (map (lambda (r) (hash-ref r 'resource)) (rows found)) '("MedicationRequest/rx1"))
      (check-equal? (hash-ref (car (rows found)) 'medication) "Oxycodone")
      (define path (call "query" (hasheq 'language "fhirpath" 'text "MedicationRequest.medication.concept.coding.code")))
      (check-equal? (hash-ref (car (rows path)) 'value) '("1049502"))
      (define view (call "query" (hasheq 'language "view" 'name "orders"
                                         'text "SELECT id, medication.concept.coding.code.first() AS code, authoredOn FROM MedicationRequest")))
      (check-equal? (rows view) (list (hasheq 'id "rx1" 'code "1049502" 'authoredOn "2026-01-05")))
      (define trail (call "query" (hasheq 'language "sql" 'text "SELECT type, id, reason FROM trail ORDER BY type")))
      (check-equal? (rows trail) (list (hasheq 'type "MedicationRequest" 'id "rx1" 'reason "first load")
                                       (hasheq 'type "Patient" 'id "ann" 'reason "first load"))))

    (test-case "the trail's own records are valid R6"
      (define checked (hash-ref (call "check" (hasheq 'data #t)) 'data))
      (check-equal? (hash-ref checked 'invalid) 0)
      (check-equal? (hash-ref (hash-ref (hash-ref checked 'byType) 'AuditEvent) 'checked) 1)
      (check-equal? (hash-ref (hash-ref (hash-ref checked 'byType) 'Provenance) 'checked) 1))

    (test-case "a change stated as the rules that change, and its history"
      (define staged (call "stage" (hasheq 'fsh "Instance: MedicationRequest/rx1\n* note.text = \"reviewed\"\n")))
      (call "commit" (hasheq 'stage (hash-ref staged 'stage) 'reason "review"))
      (define history (call "describe" (hasheq 'ref "MedicationRequest/rx1/_history")))
      (check-equal? (map (lambda (v) (hash-ref v 'reason)) (hash-ref history 'versions)) '("review" "first load")))

    (test-case "the mapping language writes R6's elements"
      (check-equal? (hash-ref (call "write" (hasheq 'path "order.map" 'text order-map)) 'problems) '())
      (make-directory* (build-path dir "incoming"))
      (display-to-file form (build-path dir "incoming" "q1.json"))
      (define staged (call "stage" (hasheq 'path "incoming/q1.json")))
      (call "commit" (hasheq 'stage (hash-ref staged 'stage) 'reason "an order form"))
      (define ran (call "run" (hasheq 'path "order.map")))
      (check-equal? (hash-ref (hash-ref ran 'summary) 'invalid) 0)
      (define made (hash-ref (car (rows ran)) 'resource))
      (check-equal? (hash-ref (car (hash-ref (hash-ref (hash-ref made 'medication) 'concept) 'coding)) 'code) "1049502")
      ;; a target element R6 does not have is a finding at its rule
      (define bad (call "write" (hasheq 'path "bad.map" 'text (string-replace (string-replace order-map "tgt.authoredOn" "tgt.authoredOnn")
                                                                               "StructureMap/order" "StructureMap/bad"))))
      (check-regexp-match #rx"`authoredOnn` is not an element of MedicationRequest" (format "~a" (hash-ref bad 'problems)))
      (delete-file (build-path dir "bad.map")))

    (test-case "CQL reads the data through its FHIR 6.0.0-ballot4 model"
      (check-equal? (hash-ref (call "write" (hasheq 'path "Rx.cql" 'text library)) 'problems) '())
      (define ran (call "run" (hasheq 'path "Rx.cql")))
      (check-equal? (rows ran) (list (hasheq 'patient "ann" 'Female #t 'Orders '("MedicationRequest/rx1") '|Has Active Order| #t)))
      ;; asked without a file: the workspace's model, and the workspace's library by its name
      (define asked (call "query" (hasheq 'language "cql" 'text "Rx.\"Has Active Order\" and exists [MedicationRequest] M where M.medication.concept is not null")))
      (check-equal? (hash-ref (car (rows asked)) 'Query) #t)
      ;; an element R6 dropped is no element; a library written for R4 is told which model reads this workspace
      (define dropped (refused "query" (hasheq 'language "cql" 'text "[MedicationRequest] M return M.reasonCode")))
      (check-regexp-match #rx"MedicationRequest has no element 'reasonCode'" (format "~a" dropped))
      (define r4-library (call "write" (hasheq 'path "Old.cql" 'text "library Old\nusing FHIR version '4.0.1'\ncontext Patient\ndefine X: 1\n")))
      (check-regexp-match #rx"the workspace is FHIR 6.0.0-ballot4, which CQL reads with `using FHIR version '6.0.0-ballot4'`"
                          (format "~a" (hash-ref r4-library 'problems))))))

(delete-directory/files dir)
