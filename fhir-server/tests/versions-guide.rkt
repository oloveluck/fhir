#lang racket/base

;;; versions-guide.rkt — one FHIR version, end to end, in a process of its own (a process holds one
;;; version's types): a small guide written in FSH for the version, compiled, packed, served by a
;;; generated server, and asked. `racket versions-guide.rkt <4.0.1|5.0.0|6.0.0-ballot4>` prints one
;;; datum, an association list of what happened; versions-test.rkt runs it once a version and
;;; holds the three answers.
;;;
;;; The guide is the same in every version but for the one thing the versions say differently: a
;;; MedicationRequest names its medication as `medicationCodeableConcept` in R4 and as
;;; `medication.concept` in R5 and R6.

(require racket/file racket/list racket/string
         (only-in json bytes->jsexpr jsexpr->string)
         (only-in fhir/http/server answer response-status response-body)
         (only-in fhir/store/fhir-sqlite open-fhir-store close-fhir-store)
         fhir/store/ig-server
         (only-in fhir/diagnostic diagnostic-severity diagnostic-message)
         fsh/project)

(provide run-version)

;; r4? : version -> boolean
(define (r4? version) (regexp-match? #rx"^4[.]" version))

;; guide-config : version -> string   the guide's sushi-config.yaml
(define (guide-config version)
  (string-append "id: example.rx\ncanonical: http://example.org/rx\nname: Rx\nstatus: draft\nversion: 0.1.0\n"
                 "fhirVersion: " version "\n"))

;; guide-fsh : version -> string   a profile (a coded medication, a date, a patient), the server's
;; statement holding every MedicationRequest to it, and one example
(define (guide-fsh version)
  (define medication (if (r4? version) "medicationCodeableConcept" "medication.concept"))
  (string-append
   "Profile: CodedRequest\nParent: MedicationRequest\nId: coded-request\n"
   "* " medication " 1..1\n"
   (if (r4? version) "" "* medication.concept.coding 1..*\n")
   "* authoredOn 1..1\n\n"
   "Instance: rx-server\nInstanceOf: CapabilityStatement\nUsage: #definition\n"
   "* status = #active\n* date = \"2026-12-02\"\n* kind = #requirements\n"
   "* fhirVersion = #" version "\n* format = #json\n* rest.mode = #server\n"
   "* rest.resource[+].type = #Patient\n"
   "* rest.resource[=].interaction[+].code = #read\n* rest.resource[=].interaction[+].code = #update\n"
   "* rest.resource[+].type = #MedicationRequest\n"
   "* rest.resource[=].profile = Canonical(CodedRequest)\n"
   "* rest.resource[=].interaction[+].code = #read\n* rest.resource[=].interaction[+].code = #update\n"
   "* rest.resource[=].interaction[+].code = #search-type\n"
   "* rest.resource[=].searchParam[+].name = \"status\"\n* rest.resource[=].searchParam[=].type = #token\n"
   "* rest.resource[=].searchParam[+].name = \"authoredon\"\n* rest.resource[=].searchParam[=].type = #date\n\n"
   "Instance: rx-example\nInstanceOf: CodedRequest\nUsage: #example\n"
   "* status = #active\n* intent = #order\n"
   "* " medication " = http://www.nlm.nih.gov/research/umls/rxnorm#1049502\n"
   "* subject = Reference(Patient/ann)\n* authoredOn = \"2026-01-05\"\n"))

;; request : id boolean boolean -> string   a MedicationRequest as a client sends it (it claims no
;; profile): its medication in R4's or in R5's words, with or without the date the profile requires
(define (request id r4-shape? dated?)
  (define concept (hasheq 'coding (list (hasheq 'system "http://www.nlm.nih.gov/research/umls/rxnorm" 'code "1049502"))))
  (define base
    (hasheq 'resourceType "MedicationRequest" 'id id 'status "active" 'intent "order"
            'subject (hasheq 'reference "Patient/ann")))
  (define with-medication
    (if r4-shape? (hash-set base 'medicationCodeableConcept concept) (hash-set base 'medication (hasheq 'concept concept))))
  (jsexpr->string (if dated? (hash-set with-medication 'authoredOn "2026-01-05") with-medication)))

;; run-version : version -> (listof (cons symbol any))   the guide built and served, and what the
;; server answered
(define (run-version version)
  (define dir (make-temporary-directory "versions-~a"))
  (define guide (build-path dir "guide"))
  (make-directory* guide)
  (display-to-file (guide-config version) (build-path guide "sushi-config.yaml"))
  (display-to-file (guide-fsh version) (build-path guide "rx.fsh"))
  (define project (compile-project guide))
  (define errors (filter (lambda (d) (eq? (diagnostic-severity d) 'error)) (project-diagnostics project)))
  (define tgz (build-path dir "rx.tgz"))
  (void (pack-project! project tgz))
  (define store (open-fhir-store (build-path dir "rx.db")))
  (define srv (make-ig-server store tgz))
  (define app (ig-server-app srv))
  (define host '(("host" . "localhost:8080") ("content-type" . "application/fhir+json")))
  (define (ask method target [body ""]) (answer app method target host body))
  (define (json r) (bytes->jsexpr (response-body r)))
  (define (said r) (string-join (for/list ([i (in-list (hash-ref (json r) 'issue '()))]) (hash-ref i 'diagnostics "")) " | "))
  (define own? (r4? version))
  (define patient (ask "PUT" "/Patient/ann" "{\"resourceType\":\"Patient\",\"id\":\"ann\"}"))
  (define good (ask "PUT" "/MedicationRequest/good" (request "good" own? #t)))
  (define undated (ask "PUT" "/MedicationRequest/undated" (request "undated" own? #f)))
  (define other (ask "PUT" "/MedicationRequest/other" (request "other" (not own?) #t)))
  (define metadata (json (ask "GET" "/metadata")))
  (define found (json (ask "GET" "/MedicationRequest?status=active&authoredon=ge2026-01-01")))
  (define result
    (list (cons 'compile-errors (map diagnostic-message errors))
          (cons 'gaps (length (ig-server-gaps srv)))
          (cons 'metadata-version (hash-ref metadata 'fhirVersion #f))
          (cons 'patient (response-status patient))
          (cons 'good (response-status good))
          (cons 'undated (response-status undated))
          (cons 'undated-says (said undated))
          (cons 'other (response-status other))
          (cons 'other-says (said other))
          (cons 'found (for/list ([e (in-list (hash-ref found 'entry '()))]) (hash-ref (hash-ref e 'resource) 'id)))))
  (close-fhir-store store)
  (delete-directory/files dir)
  result)

(module+ main
  (write (run-version (vector-ref (current-command-line-arguments) 0)))
  (newline))
