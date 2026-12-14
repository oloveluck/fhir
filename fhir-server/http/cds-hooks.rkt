#lang racket/base

;;; http/cds-hooks.rkt — the CDS Hooks endpoints of a server that holds PlanDefinitions:
;;;   GET  /cds-services        discovery: a service for each stored plan with a named-event trigger
;;;   POST /cds-services/{id}   a hook call: the plan applied (fhir/reasoning/hooks), cards answered
;;; The mapping and what a request is held to are fhir/reasoning/hooks's (FHIR's "CDS on FHIR"; the
;;; specification's tables, generated). This module is the HTTP of it: where the plans are read
;;; (the server's data, at each request, so a plan loaded later is served), what the plan is
;;; applied over (the same data, the request's own before it), and the statuses the specification
;;; gives — 200; 400 a request that is not one; 404 no such service; 412 a patient nobody holds.
;;;
;;; An app offers the endpoints by holding a Handler under 'cds-services in its metadata
;;; (http/server asks there): Handler = method (listof path-segment) body -> (values status JSON).

(require (only-in fhir/core/r4/codes code:issue-severity code:issue-type)   ; FHIR's own codes, generated from the core package
         racket/contract racket/list racket/string json
         fhir/data-source fhir/canonical
         (only-in fhir/sd/sd-index current-sd-packages)
         fhir/reasoning/hooks)

(provide
 (contract-out
  ;; cds-services-handler : DataSource [packages] -> Handler
  [cds-services-handler (->* (data-source?) ((or/c #f list?)) procedure?)]
  ;; cds-path : string -> (listof segment) | #f   the segments after /cds-services, for a path under it
  [cds-path (-> string? (or/c #f (listof string?)))]))

(define (cds-path path)
  (define segments (filter (lambda (s) (not (string=? s ""))) (string-split path "/" #:trim? #f)))
  (and (pair? segments) (equal? (car segments) "cds-services") (cdr segments)))

(define (problem status text)
  (values status (hasheq 'resourceType "OperationOutcome"
                         'issue (list (hasheq 'severity (code:issue-severity "error") 'code (if (= status 404) (code:issue-type "not-found") (code:issue-type "invalid")) 'diagnostics text)))))

(define (cds-services-handler data [packages #f])
  (define (stored type) (with-handlers ([exn:fail? (lambda (_) '())]) ((data-source-all data) type)))
  ;; resolve : canonical -> Library | #f   by url among the stored Libraries (a version, when given, must be it)
  (define (resolve canonical)
    (define url (canonical-url canonical))
    (define version (canonical-version canonical))
    (for/first ([l (in-list (stored "Library"))]
                #:when (and (equal? (hash-ref l 'url #f) url) (or (not version) (equal? (hash-ref l 'version #f) version))))
      l))
  (define (in-context thunk)
    (parameterize ([current-data-source data]
                   [current-sd-packages (or packages (current-sd-packages))])
      (thunk)))
  (lambda (method segments body)
    (define plans (sort (stored "PlanDefinition") string<? #:key (lambda (p) (hash-ref p 'id ""))))
    (cond
      [(and (equal? method "GET") (null? segments)) (values 200 (in-context (lambda () (discovery plans resolve))))]
      [(and (equal? method "POST") (= (length segments) 1))
       (define plan (service-plan plans (car segments)))
       (define request (with-handlers ([exn:fail? (lambda (_) #f)]) (string->jsexpr (if (bytes? body) (bytes->string/utf-8 body) body))))
       (cond
         [(not plan) (problem 404 (format "no CDS service `~a` (GET /cds-services lists them)" (car segments)))]
         [(not (hash? request)) (problem 400 "the body is not a CDS Hooks request: a JSON object is expected")]
         [else
          (with-handlers ([exn:fail:hook? (lambda (e) (problem (exn:fail:hook-status e) (exn-message e)))])
            (define-values (response _applied) (in-context (lambda () (hook-call plan request resolve))))
            (values 200 response))])]
      [else (problem (if (member method '("GET" "POST")) 404 405)
                     "CDS Hooks: GET /cds-services, or POST /cds-services/{id}")])))

(module+ test
  (require rackunit fhir/spec-package)
  (check-equal? (cds-path "/cds-services") '())
  (check-equal? (cds-path "/cds-services/greet") '("greet"))
  (check-false (cds-path "/Patient/1"))
  (define plan
    (hasheq 'resourceType "PlanDefinition" 'id "greet" 'url "http://example.org/PlanDefinition/greet" 'title "Greeting"
            'action (list (hasheq 'title "Say hello" 'trigger (list (hasheq 'type "named-event" 'name "patient-view"))))))
  (define handler
    (cds-services-handler (resources->data-source (list plan (hasheq 'resourceType "Patient" 'id "ann")))
                          (list (spec-package-path "hl7.fhir.r4.core.tgz"))))
  (define (call method segments [body ""]) (call-with-values (lambda () (handler method segments body)) list))
  (check-equal? (call "GET" '())
                (list 200 (hasheq 'services (list (hasheq 'id "greet" 'hook "patient-view" 'title "Greeting" 'description "Greeting")))))
  (define (request patient)
    (jsexpr->string (hasheq 'hook "patient-view" 'hookInstance "i" 'context (hasheq 'userId "Practitioner/dr" 'patientId patient))))
  (check-equal? (call "POST" '("greet") (request "ann"))
                (list 200 (hasheq 'cards (list (hasheq 'summary "Say hello" 'indicator "info" 'source (hasheq 'label "Greeting"))))))
  (check-equal? (car (call "POST" '("greet") (request "nobody"))) 412)
  (check-equal? (car (call "POST" '("greet") "{")) 400)
  (check-equal? (car (call "POST" '("greet") "{}")) 400)
  (check-equal? (car (call "POST" '("other") (request "ann"))) 404)
  (check-equal? (car (call "DELETE" '())) 405))
