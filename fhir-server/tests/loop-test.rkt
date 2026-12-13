#lang racket/base

;;; tests/loop-test.rkt — the loop an application runs, from the parts as they are: a commit is an
;;; event of a topic (store/subscriptions); the event's handler applies a plan for the patient
;;; (PlanDefinition/$apply over the store); what the plan proposes is stored as a transaction
;;; (reasoning/proposals: each proposal a create with an id of its own, naming the definition that
;;; made it); a proposal is accepted by a write that makes it an order, and a Provenance says who
;;; accepted it and from which definition it came. And time: a plan with a periodic trigger is
;;; applied when reasoning/triggers says it is due.
;;;
;;; Nothing here is a framework. Which plan answers which topic, for whom a periodic plan is
;;; applied, and what accepting does to a request are the application's to say: no published
;;; content ties a plan to a store's event (plans are triggered by named events, which are CDS
;;; Hooks, and by periods), so the handler and the clock below ARE the application.

(module+ test
  (require rackunit racket/file racket/list
           fhir/r4/schemas fhir/spec-package fhir/operation fhir/data-source
           (only-in fhir/sd/sd-index current-sd-packages)
           fhir/reasoning/operations fhir/reasoning/proposals fhir/reasoning/triggers
           fhir/kernel/extension-definition fhir/subscriptions/backport/extensions
           fhir/store/fhir-sqlite fhir/store/fhir-engine fhir/store/ig-params fhir/store/data-source fhir/store/subscriptions fhir/store/bundle)

  (define core (spec-package-path "hl7.fhir.r4.core.tgz"))
  (define dir (make-temporary-directory "loop-~a"))
  (define store (open-fhir-store (build-path dir "store.db")))
  (define catalog (search-params-from-package core #:types '(Patient Encounter Subscription ServiceRequest RequestGroup Provenance
                                                             PlanDefinition ActivityDefinition)))
  (define data (store->data-source store #:search-params catalog))
  (define (put! js) (fhir-update! store js #:search-params catalog))

  ;; the definitions: on admission, propose a follow-up visit
  (define activity-url "http://example.org/ActivityDefinition/follow-up")
  (define plan-url "http://example.org/PlanDefinition/after-admission")
  (put! (hasheq 'resourceType "ActivityDefinition" 'id "follow-up" 'url activity-url 'status "active" 'kind "ServiceRequest"
                'code (hasheq 'text "Follow-up visit")))
  (put! (hasheq 'resourceType "PlanDefinition" 'id "after-admission" 'url plan-url 'status "active" 'title "After an admission"
                'action (list (hasheq 'title "Book a follow-up visit" 'definitionCanonical activity-url))))
  (put! (hasheq 'resourceType "Patient" 'id "ann"))

  ;; proposed! : plan-id patient-reference [encounter-reference] -> void
  ;; the plan applied for a patient, what it proposes kept
  (define (proposed! plan-id patient [encounter #f])
    (define answer
      (parameterize ([current-data-source data] [current-sd-packages (list core)])
        (if encounter
            (apply-operation cpg-apply (fhir-read store "PlanDefinition" plan-id) #:subject patient #:encounter encounter)
            (apply-operation cpg-apply (fhir-read store "PlanDefinition" plan-id) #:subject patient))))
    (process-bundle! store (proposal-transaction answer) #:search-params catalog)
    (void))
  (define cpg-apply "http://hl7.org/fhir/uv/cpg/OperationDefinition/cpg-plandefinition-apply")

  ;; the application: an admission's notification applies the plan for its patient
  (define (on-notification _endpoint _headers bundle)
    (for ([e (in-list (cdr (hash-ref bundle 'entry)))])
      (define encounter (hash-ref e 'resource))
      (proposed! "after-admission" (hash-ref (hash-ref encounter 'subject) 'reference)
                 (format "Encounter/~a" (hash-ref encounter 'id))))
    200)

  (define subs
    (make-subscriptions store #:base "https://example.org/fhir" #:catalog catalog #:send on-notification
                        #:topics (list (hasheq 'resourceType "SubscriptionTopic" 'url "http://example.org/SubscriptionTopic/admission"
                                               'status "active"
                                               'resourceTrigger (list (hasheq 'resource "Encounter" 'supportedInteraction '("create")))))))
  (define (write! js action)
    (put! js)
    (subscriptions-written! subs (hash-ref js 'resourceType) (hash-ref js 'id) action))

  (write! (hasheq 'resourceType "Subscription" 'id "admissions" 'status "requested" 'reason "the loop"
                  'criteria "http://example.org/SubscriptionTopic/admission"
                  'channel (hasheq 'type "rest-hook" 'endpoint "in-process:plans" 'payload "application/fhir+json"
                                   '_payload (hasheq 'extension (list (extension-json ext:backport-payload-content "full-resource")))))
          "create")

  (test-case "a commit, its event, the plan applied, its proposal stored"
    (check-equal? (fhir-search store "ServiceRequest" '() #:search-params catalog) '())
    (write! (hasheq 'resourceType "Encounter" 'id "adm-1" 'status "in-progress" 'class (hasheq 'code "IMP")
                    'subject (hasheq 'reference "Patient/ann"))
            "create")
    (define proposals (fhir-search store "ServiceRequest" '(("patient" . "Patient/ann")) #:search-params catalog))
    (check-equal? (length proposals) 1)
    (define p (car proposals))
    ;; a proposal: a draft, not an order; it names the definition that made it, and the visit it is for
    (check-equal? (hash-ref p 'status) "draft")
    (check-equal? (hash-ref p 'intent) "option")
    (check-equal? (hash-ref p 'instantiatesCanonical) (list activity-url))
    (check-equal? (hash-ref (hash-ref p 'code) 'text) "Follow-up visit")
    (check-equal? (hash-ref (hash-ref p 'encounter) 'reference) "Encounter/adm-1")
    (check-equal? (length (fhir-search store "RequestGroup" '() #:search-params catalog)) 1))

  (test-case "accepted: an order, and a Provenance that says who accepted it and where it came from"
    (define p (car (fhir-search store "ServiceRequest" '() #:search-params catalog)))
    (define version (put! (hash-set* p 'status "active" 'intent "order")))
    (put! (hasheq 'resourceType "Provenance" 'id "accepted-1"
                  'target (list (hasheq 'reference (format "ServiceRequest/~a/_history/~a" (hash-ref p 'id) version)))
                  'recorded "2026-12-13T10:00:00Z"
                  'activity (hasheq 'text "accepted a proposal")
                  'agent (list (hasheq 'who (hasheq 'reference "Practitioner/dr-ng")))
                  'entity (list (hasheq 'role "derivation" 'what (hasheq 'reference "PlanDefinition/after-admission")))))
    (define order (fhir-read store "ServiceRequest" (hash-ref p 'id)))
    (check-equal? (list (hash-ref order 'status) (hash-ref order 'intent)) '("active" "order"))
    (check-equal? (hash-ref order 'instantiatesCanonical) (list activity-url))
    ;; the trail is searchable: what was accepted, and both of its versions kept
    (check-equal? (length (fhir-search store "Provenance" (list (cons "target" (format "ServiceRequest/~a" (hash-ref p 'id))))
                                       #:search-params catalog))
                  1)
    (check-equal? (length (fhir-history store "ServiceRequest" (hash-ref p 'id))) 2))

  (test-case "a second admission: a proposal of its own, its group pointing at it"
    (write! (hasheq 'resourceType "Encounter" 'id "adm-2" 'status "in-progress" 'class (hasheq 'code "IMP")
                    'subject (hasheq 'reference "Patient/ann"))
            "create")
    (define requests (fhir-search store "ServiceRequest" '(("patient" . "Patient/ann")) #:search-params catalog))
    (check-equal? (length requests) 2)
    (check-equal? (sort (map (lambda (r) (hash-ref r 'status)) requests) string<?) '("active" "draft"))
    (define groups (fhir-search store "RequestGroup" '() #:search-params catalog))
    (check-equal? (length groups) 2)
    ;; each group's action names a stored request, and the two name different ones
    (define named (for/list ([g (in-list groups)]) (hash-ref (hash-ref (car (hash-ref g 'action)) 'resource) 'reference)))
    (check-equal? (sort named string<?)
                  (sort (map (lambda (r) (format "ServiceRequest/~a" (hash-ref r 'id))) requests) string<?)))

  (test-case "a periodic trigger: the plan applied when it is due, and not before"
    (put! (hasheq 'resourceType "ActivityDefinition" 'id "weigh" 'url "http://example.org/ActivityDefinition/weigh"
                  'status "active" 'kind "ServiceRequest" 'code (hasheq 'text "Body weight")))
    (put! (hasheq 'resourceType "PlanDefinition" 'id "daily-weight" 'url "http://example.org/PlanDefinition/daily-weight"
                  'status "active"
                  'action (list (hasheq 'title "Weigh the patient"
                                        'trigger (list (hasheq 'type "periodic"
                                                               'timingTiming (hasheq 'repeat (hasheq 'frequency 1 'period 1
                                                                                                    'periodUnit "d"))))
                                        'definitionCanonical "http://example.org/ActivityDefinition/weigh"))))
    ;; the application's clock: every stored plan with a periodic trigger that is due, for every patient
    (define last-run (make-hash))
    (define (tick! now)
      (for* ([plan (in-list (fhir-search store "PlanDefinition" '() #:search-params catalog))]
             [t (in-list (periodic-triggers plan))]
             #:when (eq? #t (due? t (hash-ref last-run (hash-ref plan 'id) #f) now)))
        (hash-set! last-run (hash-ref plan 'id) now)
        (for ([patient (in-list (fhir-search store "Patient" '() #:search-params catalog))])
          (proposed! (hash-ref plan 'id) (format "Patient/~a" (hash-ref patient 'id))))))
    (define (weighings)
      (length (filter (lambda (r) (equal? (hash-ref r 'instantiatesCanonical #f) '("http://example.org/ActivityDefinition/weigh")))
                      (fhir-search store "ServiceRequest" '() #:search-params catalog))))
    (define day 86400)
    (tick! 1000)
    (check-equal? (weighings) 1)
    (tick! (+ 1000 3600))
    (check-equal? (weighings) 1)
    (tick! (+ 1000 day))
    (check-equal? (weighings) 2)
    ;; the admission plan has no periodic trigger: time never applied it
    (check-equal? (length (fhir-search store "ServiceRequest" '() #:search-params catalog)) 4))

  (delete-directory/files dir))
