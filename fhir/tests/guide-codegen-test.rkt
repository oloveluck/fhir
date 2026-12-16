#lang racket/base

;;; guide-codegen-test.rkt — the modules generated from a guide's package (codegen/guide.rkt:
;;; questionnaire/sdc/ from Structured Data Capture 4.0.0, reasoning/cpg/ from Clinical Practice
;;; Guidelines 2.0.0) are what a fresh generation gives, and say what the package says.

(module+ test
  (require rackunit racket/list
           fhir/spec-package fhir/codegen/guide fhir/kernel/extension-definition
           fhir/questionnaire/sdc/extensions
           (only-in fhir/questionnaire/sdc/operations operation-definitions populate-definition)
           (prefix-in cpg: fhir/reasoning/cpg/extensions)
           (prefix-in cpg: fhir/reasoning/cpg/operations)
           (prefix-in backport: fhir/subscriptions/backport/extensions)
           (prefix-in backport: fhir/subscriptions/backport/operations)
           (prefix-in backport: fhir/subscriptions/backport/profiles)
           (prefix-in bulk: fhir/bulkdata/guide/operations)
           (prefix-in bulk: fhir/bulkdata/guide/serving)
           fhir/kernel/parameters-profile)
  (cond
    [(not (spec-package-path "hl7.fhir.uv.sdc-4.0.0.tgz" #:optional? #t))
     (printf "guide-codegen-test: the SDC package is not installed (fhir-spec): skipped\n")]
    [else
     (test-case "the committed files are a fresh generation"
       (check-equal? (check-guide target-sdc) '()))
     (test-case "the catalogue says what the package says"
       (check-equal? (length extension-definitions) 100)
       (check-equal? (count (lambda (d) (equal? (extension-definition-package d) "hl7.fhir.uv.sdc")) extension-definitions) 53)
       ;; an extension of the guide: its value's type and where it stands
       (check-equal? (extension-definition-url ext:sdc-questionnaire-initialExpression)
                     "http://hl7.org/fhir/uv/sdc/StructureDefinition/sdc-questionnaire-initialExpression")
       (check-equal? (extension-definition-types ext:sdc-questionnaire-initialExpression) '("Expression"))
       (check-not-false (member "Questionnaire.item" (extension-definition-contexts ext:sdc-questionnaire-initialExpression)))
       ;; a complex one: its parts
       (check-equal? (map extension-part-name (extension-definition-parts ext:sdc-questionnaire-launchContext))
                     '("name" "type" "description" "multiplesAllowed"))
       ;; one of the core package, used by the guide's profiles; one of the extensions package the
       ;; guide declares; one of a dependency that is not among the inputs (its url alone)
       (check-equal? (extension-definition-package ext:variable) "hl7.fhir.r4.core")
       (check-equal? (extension-definition-package ext:itemWeight) "hl7.fhir.uv.extensions.r4")
       (check-equal? (extension-definition-types ext:itemWeight) '("decimal"))
       (check-false (extension-definition-package ext:extension-Questionnaire.subjectType))
       (check-equal? (count (lambda (d) (not (extension-definition-package d))) extension-definitions) 3))
     (test-case "the operations are the package's"
       (check-equal? (sort (map (lambda (od) (hash-ref od 'code)) operation-definitions) string<?)
                     '("assemble" "extract" "next-question" "populate" "populatehtml" "populatelink" "process-response"))
       (check-equal? (hash-ref populate-definition 'url) "http://hl7.org/fhir/uv/sdc/OperationDefinition/Questionnaire-populate"))])
  (cond
    [(not (spec-package-path "inputs/hl7.fhir.uv.cpg-2.0.0.tgz" #:optional? #t))
     (printf "guide-codegen-test: the CPG package is not installed (fhir-spec): skipped\n")]
    [else
     (test-case "CPG: the committed files are a fresh generation; its two `apply` definitions are told apart by id"
       (check-equal? (check-guide target-cpg) '())
       (check-equal? (sort (map (lambda (od) (hash-ref od 'id)) cpg:operation-definitions) string<?)
                     '("cpg-activitydefinition-apply" "cpg-common-patient-summary" "cpg-plandefinition-apply"))
       (check-equal? (hash-ref cpg:cpg-plandefinition-apply-definition 'url)
                     "http://hl7.org/fhir/uv/cpg/OperationDefinition/cpg-plandefinition-apply")
       ;; the guide's own extensions, and FHIR's that applying writes
       (check-equal? (count (lambda (d) (equal? (extension-definition-package d) "hl7.fhir.uv.cpg")) cpg:extension-definitions) 28)
       (check-equal? (extension-definition-types cpg:ext:resource-pertainsToGoal) '("Reference"))
       (check-equal? (extension-definition-types cpg:ext:request-doNotPerform) '("boolean")))])
  (cond
    [(not (spec-package-path "inputs/hl7.fhir.uv.subscriptions-backport.r4-1.1.0.tgz" #:optional? #t))
     (printf "guide-codegen-test: the Subscriptions backport package is not installed (fhir-spec): skipped\n")]
    [else
     (test-case "the Subscriptions backport (R4): the committed files are a fresh generation"
       (check-equal? (check-guide target-backport) '())
       (check-equal? (sort (map (lambda (od) (hash-ref od 'code)) backport:operation-definitions) string<?)
                     '("events" "get-ws-binding-token" "status"))
       (check-equal? (sort (map extension-definition-name backport:extension-definitions) string<?)
                     '("backport-channel-type" "backport-filter-criteria" "backport-heartbeat-period" "backport-max-count"
                       "backport-payload-content" "backport-timeout" "capabilitystatement-expectation"
                       "capabilitystatement-subscriptiontopic-canonical"))
       ;; the guide's profile of Parameters (a notification's status), as data
       (check-equal? (map profiled-parameter-name (parameters-profile-parameters backport:params:backport-subscription-status-r4))
                     '("subscription" "topic" "status" "type" "events-since-subscription-start" "notification-event" "error"))
       (check-equal? (map profiled-parameter-name
                          (profiled-parameter-parts
                           (findf (lambda (q) (equal? (profiled-parameter-name q) "notification-event"))
                                  (parameters-profile-parameters backport:params:backport-subscription-status-r4))))
                     '("event-number" "timestamp" "focus" "additional-context")))])
  (cond
    [(not (spec-package-path "inputs/hl7.fhir.uv.bulkdata-2.0.0.tgz" #:optional? #t))
     (printf "guide-codegen-test: the Bulk Data package is not installed (fhir-spec): skipped\n")]
    [else
     (test-case "Bulk Data 2.0.0: the committed files are a fresh generation"
       (check-equal? (check-guide target-bulkdata) '())
       ;; its three exports, each with the parameters of the guide's export page
       (check-equal? (sort (map (lambda (od) (hash-ref od 'id)) bulk:operation-definitions) string<?)
                     '("export" "group-export" "patient-export"))
       (check-equal? (map (lambda (p) (hash-ref p 'name)) (hash-ref bulk:group-export-definition 'parameter))
                     '("_outputFormat" "_since" "_type" "_elements" "patient" "includeAssociatedData" "_typeFilter"))
       (check-equal? (map (lambda (c) (hash-ref c 'id)) bulk:capability-statements) '("bulk-data")))]))
