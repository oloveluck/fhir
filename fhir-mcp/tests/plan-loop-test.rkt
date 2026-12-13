#lang racket/base

;;; plan-loop-test.rkt — the loop of a plan, from the workspace's own verbs (the ecosystem plan,
;;; phases H and J): the definitions are written in FSH and committed with the guide; `apply`
;;; applies the plan for a patient and keeps what it proposed as the result `result://apply`;
;;; `stage result=result://apply` stages the proposals — each under an id of its own, validated —
;;; and `commit` writes them with who accepted and why (the Provenance). A second application's
;;; proposals are its own, not updates of the first's.

(require rackunit racket/file racket/list racket/string json
         fhir/mcp/workspace fhir/mcp/verbs fhir/mcp/init
         (only-in fhir/mcp/tools tool-name tool-run))

(define dir (make-temporary-directory "plan-loop-~a"))
(void (init-workspace! dir #:fhir-version "4.0.1"))
(define h (open-hub dir))
(define tools (for/hash ([t (in-list (workspace-tools h))]) (values (tool-name t) t)))
(define (call name args #:ok? [ok? #t])
  (define-values (text err?) ((tool-run (hash-ref tools name)) args))
  (when ok? (check-false err? (format "~a: ~a" name text)))
  (with-handlers ([exn:fail? (lambda (_) text)]) (string->jsexpr text)))

(define guide
  "id: example.loop\ncanonical: http://example.org\nname: Loop\ntitle: Loop\ndescription: The loop.\nversion: 0.1.0\nstatus: draft\nfhirVersion: 4.0.1\n")
(define definitions
  (string-append
   "Instance: follow-up\nInstanceOf: ActivityDefinition\nTitle: \"Follow-up visit\"\nDescription: \"A visit after discharge.\"\nUsage: #definition\n"
   "* url = \"http://example.org/ActivityDefinition/follow-up\"\n* status = #active\n* kind = #ServiceRequest\n* code.text = \"Follow-up visit\"\n\n"
   "Instance: after-admission\nInstanceOf: PlanDefinition\nTitle: \"After an admission\"\nDescription: \"What follows an admission.\"\nUsage: #definition\n"
   "* url = \"http://example.org/PlanDefinition/after-admission\"\n* status = #active\n"
   "* action[0].title = \"Book a follow-up visit\"\n"
   "* action[0].definitionCanonical = \"http://example.org/ActivityDefinition/follow-up\"\n\n"
   "Instance: ann\nInstanceOf: Patient\nUsage: #example\n* name.family = \"Ng\"\n\n"
   "Instance: bob\nInstanceOf: Patient\nUsage: #example\n* name.family = \"Ray\"\n"))

(define (proposed-for patient)
  (call "apply" (hasheq 'operation "PlanDefinition/$apply"
                        'inputs (hasheq 'planDefinition "PlanDefinition/after-admission" 'subject patient))))

(with-hub h
  (lambda ()
    (void (call "write" (hasheq 'path "sushi-config.yaml" 'text guide)))
    (void (call "write" (hasheq 'path "defs.fsh" 'text definitions)))
    (define staged (call "stage" (hasheq 'path "sushi-config.yaml")))
    (check-equal? (hash-ref staged 'errors) 0)
    (void (call "commit" (hasheq 'stage "latest" 'reason "definitions")))

    (test-case "apply: the plan named, its answer kept as a result"
      (define answer (proposed-for "Patient/ann"))
      (check-equal? (hash-ref answer 'resourceType) "CarePlan")
      ;; the answer itself is the operation's: the ids are the definitions'
      (check-equal? (hash-ref (car (hash-ref answer 'contained)) 'id) "after-admission"))

    (test-case "stage the result, commit it with who accepted"
      (define s (call "stage" (hasheq 'result "result://apply")))
      (check-equal? (hash-ref s 'errors) 0)
      (define made (map (lambda (c) (hash-ref c 'resource)) (hash-ref s 'changes)))
      (check-equal? (map (lambda (c) (hash-ref c 'action)) (hash-ref s 'changes)) '("create" "create" "create"))
      (check-equal? (sort (map (lambda (r) (car (string-split r "/"))) made) string<?) '("CarePlan" "RequestGroup" "ServiceRequest"))
      ;; ids of their own, not the definitions'
      (check-false (member "ServiceRequest/follow-up" made))
      (define c (call "commit" (hasheq 'stage "latest" 'reason "accepted the follow-up" 'agent "Practitioner/dr-ng")))
      (check-equal? (hash-ref c 'agent) "Practitioner/dr-ng")
      (check-equal? (hash-ref c 'reason) "accepted the follow-up")
      (check-equal? (length (hash-ref c 'written)) 3)
      ;; the stored request: a draft that names its definition, for the patient asked
      (define request (call "describe" (hasheq 'ref (findf (lambda (r) (regexp-match? #rx"^ServiceRequest/" r)) made))))
      (check-regexp-match #rx"http://example.org/ActivityDefinition/follow-up" (jsexpr->string request))
      (check-regexp-match #rx"Patient/ann" (jsexpr->string request)))

    (test-case "a second application: proposals of its own, and the trail says who accepted each"
      (void (proposed-for "Patient/bob"))
      (define s (call "stage" (hasheq 'result "result://apply")))
      (check-equal? (map (lambda (c) (hash-ref c 'action)) (hash-ref s 'changes)) '("create" "create" "create"))
      (void (call "commit" (hasheq 'stage "latest" 'reason "accepted for bob" 'agent "Practitioner/dr-ray")))
      (define trail (call "query" (hasheq 'language "sql"
                                          'text "SELECT agent, reason, count(*) AS n FROM trail WHERE type = 'ServiceRequest' GROUP BY agent, reason ORDER BY agent")))
      (check-equal? (for/list ([r (in-list (hash-ref trail 'rows))]) (list (hash-ref r 'agent) (hash-ref r 'reason) (hash-ref r 'n)))
                    '(("Practitioner/dr-ng" "accepted the follow-up" 1) ("Practitioner/dr-ray" "accepted for bob" 1))))

    (test-case "an operation that refuses keeps no result"
      (define-values (text err?) ((tool-run (hash-ref tools "apply"))
                                  (hasheq 'operation "PlanDefinition/$apply"
                                          'inputs (hasheq 'planDefinition "PlanDefinition/none" 'subject "Patient/ann"))))
      (check-regexp-match #rx"no PlanDefinition PlanDefinition/none is in the data" text))))

(delete-directory/files dir)
