#lang racket/base

;;; tests/cds-hooks-http-test.rkt — CDS Hooks over HTTP: an app that holds a 'cds-services handler
;;; answers discovery and hook calls as CDS Hooks JSON (http/server's `answer`, no socket), and an
;;; app that holds none answers /cds-services as any unknown path.

(module+ test
  (require rackunit json racket/list
           fhir/r4/schemas fhir/data-source fhir/spec-package
           (only-in fhir/capability/runtime app app-metadata)
           (only-in fhir/capability/operations operations-app)
           (only-in fhir/http/server answer response-status response-body response-content-type)
           (only-in fhir/http/cds-hooks cds-services-handler))

  (define plan
    (hasheq 'resourceType "PlanDefinition" 'id "greet" 'url "http://example.org/PlanDefinition/greet" 'title "Greeting"
            'action (list (hasheq 'title "Say hello" 'priority "urgent"
                                  'trigger (list (hasheq 'type "named-event" 'name "patient-view"))))))
  (define data (resources->data-source (list plan (hasheq 'resourceType "Patient" 'id "ann"))))
  (define plain (operations-app '()))
  (define with-hooks
    (struct-copy app plain
                 [metadata (hash-set (app-metadata plain) 'cds-services
                                     (cds-services-handler data (list (spec-package-path "hl7.fhir.r4.core.tgz"))))]))
  (define (json r) (bytes->jsexpr (response-body r)))

  (test-case "discovery"
    (define r (answer with-hooks "GET" "/cds-services" '() ""))
    (check-equal? (response-status r) 200)
    (check-equal? (response-content-type r) "application/json")
    (check-equal? (map (lambda (s) (hash-ref s 'hook)) (hash-ref (json r) 'services)) '("patient-view")))

  (test-case "a hook call answers cards"
    (define body
      (jsexpr->string (hasheq 'hook "patient-view" 'hookInstance "d1577c69-dfbe-44ad-ba6d-3e05e953b2ea"
                              'context (hasheq 'userId "Practitioner/dr" 'patientId "ann"))))
    (define r (answer with-hooks "POST" "/cds-services/greet" '(("content-type" . "application/json")) body))
    (check-equal? (response-status r) 200)
    (check-equal? (json r)
                  (hasheq 'cards (list (hasheq 'summary "Say hello" 'indicator "warning" 'source (hasheq 'label "Greeting")))))
    (check-equal? (response-status (answer with-hooks "POST" "/cds-services/none" '() body)) 404)
    (check-equal? (response-status (answer with-hooks "POST" "/cds-services/greet" '() "{}")) 400))

  (test-case "an app with no plans to serve has no such path"
    (check-true (>= (response-status (answer plain "GET" "/cds-services" '() "")) 400))))
