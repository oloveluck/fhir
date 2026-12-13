#lang racket/base
;;; GENERATED — DO NOT EDIT (verified by raco fhir check).
;; The codes of the value sets hl7.fhir.uv.cpg defines or binds as required, and of those the
;; code written over it names: for each, `codes:<id>` (the set) and `(code:<id> "code")`, which
;; does not compile for a code the set lacks. Each set says the package it was read from.
(require fhir/kernel/code-set)
(provide code-sets
         codes:action-condition-kind code:action-condition-kind
         codes:action-selection-behavior code:action-selection-behavior
         codes:action-type code:action-type
         codes:anc-reason-for-visit-vs code:anc-reason-for-visit-vs
         codes:bundle-type code:bundle-type
         codes:care-plan-intent code:care-plan-intent
         codes:constraint-severity code:constraint-severity
         codes:cpg-active-condition-vs code:cpg-active-condition-vs
         codes:cpg-activity-type-vs code:cpg-activity-type-vs
         codes:cpg-casefeature-pertinence-vs code:cpg-casefeature-pertinence-vs
         codes:cpg-casefeature-type-vs code:cpg-casefeature-type-vs
         codes:cpg-common-persona-vs code:cpg-common-persona-vs
         codes:cpg-common-process-vs code:cpg-common-process-vs
         codes:cpg-recommendation-direction-vs code:cpg-recommendation-direction-vs
         codes:goal-status code:goal-status
         codes:http-verb code:http-verb
         codes:issue-severity code:issue-severity
         codes:issue-type code:issue-type
         codes:operation-parameter-use code:operation-parameter-use
         codes:request-intent code:request-intent
         codes:request-priority code:request-priority
         codes:request-status code:request-status
         codes:trigger-type code:trigger-type)
(define-code-set action-condition-kind
  "http://hl7.org/fhir/ValueSet/action-condition-kind"
  "hl7.fhir.r4.core#4.0.1"
  ("http://hl7.org/fhir/action-condition-kind" "applicability" "Applicability")
  ("http://hl7.org/fhir/action-condition-kind" "start" "Start")
  ("http://hl7.org/fhir/action-condition-kind" "stop" "Stop"))
(define-code-set action-selection-behavior
  "http://hl7.org/fhir/ValueSet/action-selection-behavior"
  "hl7.fhir.r4.core#4.0.1"
  ("http://hl7.org/fhir/action-selection-behavior" "any" "Any")
  ("http://hl7.org/fhir/action-selection-behavior" "all" "All")
  ("http://hl7.org/fhir/action-selection-behavior" "all-or-none" "All Or None")
  ("http://hl7.org/fhir/action-selection-behavior" "exactly-one" "Exactly One")
  ("http://hl7.org/fhir/action-selection-behavior" "at-most-one" "At Most One")
  ("http://hl7.org/fhir/action-selection-behavior" "one-or-more" "One Or More"))
(define-code-set action-type
  "http://hl7.org/fhir/ValueSet/action-type"
  "hl7.fhir.r4.core#4.0.1"
  ("http://terminology.hl7.org/CodeSystem/action-type" "create" "Create")
  ("http://terminology.hl7.org/CodeSystem/action-type" "update" "Update")
  ("http://terminology.hl7.org/CodeSystem/action-type" "remove" "Remove")
  ("http://terminology.hl7.org/CodeSystem/action-type" "fire-event" "Fire Event"))
(define-code-set anc-reason-for-visit-vs
  "http://hl7.org/fhir/uv/cpg/ValueSet/anc-reason-for-visit-vs"
  "hl7.fhir.uv.cpg#2.0.0"
  ("http://hl7.org/fhir/uv/cpg/CodeSystem/anc-example-reason-for-visit-cs" "routine" "Routine")
  ("http://hl7.org/fhir/uv/cpg/CodeSystem/anc-example-reason-for-visit-cs" "specific-complaint" "Specific complaint")
  ("http://hl7.org/fhir/uv/cpg/CodeSystem/anc-example-reason-for-visit-cs" "first-visit" "First visit")
  ("http://hl7.org/fhir/uv/cpg/CodeSystem/anc-example-reason-for-visit-cs" "follow-up-visit" "Follow-up visit")
  ("http://hl7.org/fhir/uv/cpg/CodeSystem/anc-example-reason-for-visit-cs" "include-family-member" "Include family member"))
(define-code-set bundle-type
  "http://hl7.org/fhir/ValueSet/bundle-type"
  "hl7.fhir.r4.core#4.0.1"
  ("http://hl7.org/fhir/bundle-type" "document" "Document")
  ("http://hl7.org/fhir/bundle-type" "message" "Message")
  ("http://hl7.org/fhir/bundle-type" "transaction" "Transaction")
  ("http://hl7.org/fhir/bundle-type" "transaction-response" "Transaction Response")
  ("http://hl7.org/fhir/bundle-type" "batch" "Batch")
  ("http://hl7.org/fhir/bundle-type" "batch-response" "Batch Response")
  ("http://hl7.org/fhir/bundle-type" "history" "History List")
  ("http://hl7.org/fhir/bundle-type" "searchset" "Search Results")
  ("http://hl7.org/fhir/bundle-type" "collection" "Collection"))
(define-code-set care-plan-intent
  "http://hl7.org/fhir/ValueSet/care-plan-intent"
  "hl7.fhir.r4.core#4.0.1"
  ("http://hl7.org/fhir/request-intent" "proposal" "Proposal")
  ("http://hl7.org/fhir/request-intent" "plan" "Plan")
  ("http://hl7.org/fhir/request-intent" "order" "Order")
  ("http://hl7.org/fhir/request-intent" "option" "Option"))
(define-code-set constraint-severity
  "http://hl7.org/fhir/ValueSet/constraint-severity"
  "hl7.fhir.r4.core#4.0.1"
  ("http://hl7.org/fhir/constraint-severity" "error" "Error")
  ("http://hl7.org/fhir/constraint-severity" "warning" "Warning"))
(define-code-set cpg-active-condition-vs
  "http://hl7.org/fhir/uv/cpg/ValueSet/cpg-active-condition-vs"
  "hl7.fhir.uv.cpg#2.0.0"
  ("http://terminology.hl7.org/CodeSystem/condition-clinical" "active" "Active")
  ("http://terminology.hl7.org/CodeSystem/condition-clinical" "recurrence" "Recurrence")
  ("http://terminology.hl7.org/CodeSystem/condition-clinical" "relapse" "Relapse"))
(define-code-set cpg-activity-type-vs
  "http://hl7.org/fhir/uv/cpg/ValueSet/cpg-activity-type-vs"
  "hl7.fhir.uv.cpg#2.0.0"
  ("http://hl7.org/fhir/uv/cpg/CodeSystem/cpg-activity-type-cs" "send-message" "Send a message")
  ("http://hl7.org/fhir/uv/cpg/CodeSystem/cpg-activity-type-cs" "collect-information" "Collect information")
  ("http://hl7.org/fhir/uv/cpg/CodeSystem/cpg-activity-type-cs" "order-medication" "Order a medication")
  ("http://hl7.org/fhir/uv/cpg/CodeSystem/cpg-activity-type-cs" "dispense-medication" "Dispense a medication")
  ("http://hl7.org/fhir/uv/cpg/CodeSystem/cpg-activity-type-cs" "administer-medication" "Administer a medication")
  ("http://hl7.org/fhir/uv/cpg/CodeSystem/cpg-activity-type-cs" "document-medication" "Document a medication")
  ("http://hl7.org/fhir/uv/cpg/CodeSystem/cpg-activity-type-cs" "recommend-immunization" "Recommend an immunization")
  ("http://hl7.org/fhir/uv/cpg/CodeSystem/cpg-activity-type-cs" "order-service" "Order a service")
  ("http://hl7.org/fhir/uv/cpg/CodeSystem/cpg-activity-type-cs" "enrollment" "Enroll in a pathway or strategy")
  ("http://hl7.org/fhir/uv/cpg/CodeSystem/cpg-activity-type-cs" "generate-report" "Generate a metric or case report")
  ("http://hl7.org/fhir/uv/cpg/CodeSystem/cpg-activity-type-cs" "propose-diagnosis" "Propose a diagnosis")
  ("http://hl7.org/fhir/uv/cpg/CodeSystem/cpg-activity-type-cs" "record-detected-issue" "Record a detected issue")
  ("http://hl7.org/fhir/uv/cpg/CodeSystem/cpg-activity-type-cs" "record-inference" "Record an inference")
  ("http://hl7.org/fhir/uv/cpg/CodeSystem/cpg-activity-type-cs" "report-flag" "Report a flag")
  ("http://hl7.org/fhir/uv/cpg/CodeSystem/cpg-activity-type-cs" "stop-activity" "Stop (discontinue) an activity in progress")
  ("http://hl7.org/fhir/uv/cpg/CodeSystem/cpg-activity-type-cs" "hold-activity" "Hold an activity in progress")
  ("http://hl7.org/fhir/uv/cpg/CodeSystem/cpg-activity-type-cs" "resume-activity" "Resume an activity currently on hold"))
(define-code-set cpg-casefeature-pertinence-vs
  "http://hl7.org/fhir/uv/cpg/ValueSet/cpg-casefeature-pertinence-vs"
  "hl7.fhir.uv.cpg#2.0.0"
  ("http://hl7.org/fhir/uv/cpg/CodeSystem/cpg-casefeature-pertinence-cs" "weakly-positive" "Weakly Positive")
  ("http://hl7.org/fhir/uv/cpg/CodeSystem/cpg-casefeature-pertinence-cs" "weakly-negative" "Weakly Negative")
  ("http://hl7.org/fhir/uv/cpg/CodeSystem/cpg-casefeature-pertinence-cs" "strongly-positive" "Strongly Positive")
  ("http://hl7.org/fhir/uv/cpg/CodeSystem/cpg-casefeature-pertinence-cs" "strongly-negative" "Strongly Negative")
  ("http://hl7.org/fhir/uv/cpg/CodeSystem/cpg-casefeature-pertinence-cs" "pathognomonic" "Pathognomonic"))
(define-code-set cpg-casefeature-type-vs
  "http://hl7.org/fhir/uv/cpg/ValueSet/cpg-casefeature-type-vs"
  "hl7.fhir.uv.cpg#2.0.0"
  ("http://hl7.org/fhir/uv/cpg/CodeSystem/cpg-casefeature-type-cs" "asserted" "Asserted")
  ("http://hl7.org/fhir/uv/cpg/CodeSystem/cpg-casefeature-type-cs" "inferred" "Inferred"))
(define-code-set cpg-common-persona-vs
  "http://hl7.org/fhir/uv/cpg/ValueSet/cpg-common-persona-vs"
  "hl7.fhir.uv.cpg#2.0.0"
  ("http://hl7.org/fhir/uv/cpg/CodeSystem/cpg-common-persona-cs" "C000" "Patient")
  ("http://hl7.org/fhir/uv/cpg/CodeSystem/cpg-common-persona-cs" "C001" "Care partner")
  ("http://hl7.org/fhir/uv/cpg/CodeSystem/cpg-common-persona-cs" "2211" "General medical practitioner")
  ("http://hl7.org/fhir/uv/cpg/CodeSystem/cpg-common-persona-cs" "2212" "Specialist medical practitioner")
  ("http://hl7.org/fhir/uv/cpg/CodeSystem/cpg-common-persona-cs" "2221" "Nursing professional")
  ("http://hl7.org/fhir/uv/cpg/CodeSystem/cpg-common-persona-cs" "2222" "Midwifery professional")
  ("http://hl7.org/fhir/uv/cpg/CodeSystem/cpg-common-persona-cs" "3221" "Nursing associate professional")
  ("http://hl7.org/fhir/uv/cpg/CodeSystem/cpg-common-persona-cs" "3222" "Midwifery associate professional")
  ("http://hl7.org/fhir/uv/cpg/CodeSystem/cpg-common-persona-cs" "3256" "Medical assistant")
  ("http://hl7.org/fhir/uv/cpg/CodeSystem/cpg-common-persona-cs" "5321" "Health care assistant")
  ("http://hl7.org/fhir/uv/cpg/CodeSystem/cpg-common-persona-cs" "5322" "Home-based personal care worker")
  ("http://hl7.org/fhir/uv/cpg/CodeSystem/cpg-common-persona-cs" "W000" "Clerical support worker"))
(define-code-set cpg-common-process-vs
  "http://hl7.org/fhir/uv/cpg/ValueSet/cpg-common-process-vs"
  "hl7.fhir.uv.cpg#2.0.0"
  ("http://hl7.org/fhir/uv/cpg/CodeSystem/cpg-common-process-cs" "registration" "Registration")
  ("http://hl7.org/fhir/uv/cpg/CodeSystem/cpg-common-process-cs" "triage" "Triage")
  ("http://hl7.org/fhir/uv/cpg/CodeSystem/cpg-common-process-cs" "local-urgent-care" "Local Urgent Care")
  ("http://hl7.org/fhir/uv/cpg/CodeSystem/cpg-common-process-cs" "history-and-physical" "History and Physical")
  ("http://hl7.org/fhir/uv/cpg/CodeSystem/cpg-common-process-cs" "provide-counseling" "Provide Counseling")
  ("http://hl7.org/fhir/uv/cpg/CodeSystem/cpg-common-process-cs" "diagnostic-testing" "Conduct Diagnostic Tests")
  ("http://hl7.org/fhir/uv/cpg/CodeSystem/cpg-common-process-cs" "determine-diagnosis" "Determine Diagnosis")
  ("http://hl7.org/fhir/uv/cpg/CodeSystem/cpg-common-process-cs" "guideline-based-care" "Guideline-based Care")
  ("http://hl7.org/fhir/uv/cpg/CodeSystem/cpg-common-process-cs" "dispense-medications" "Dispense Medications")
  ("http://hl7.org/fhir/uv/cpg/CodeSystem/cpg-common-process-cs" "emergency-care" "Emergency Care")
  ("http://hl7.org/fhir/uv/cpg/CodeSystem/cpg-common-process-cs" "actue-tertiary-care" "Acute/Tertiary Care")
  ("http://hl7.org/fhir/uv/cpg/CodeSystem/cpg-common-process-cs" "charge-for-service" "Charge for Service")
  ("http://hl7.org/fhir/uv/cpg/CodeSystem/cpg-common-process-cs" "discharge-referral-of-patient" "Discharge/Referral of Patient")
  ("http://hl7.org/fhir/uv/cpg/CodeSystem/cpg-common-process-cs" "record-and-report" "Record and Report")
  ("http://hl7.org/fhir/uv/cpg/CodeSystem/cpg-common-process-cs" "monitor-and-follow-up-of-patient" "Monitor and Follow-up of Patient")
  ("http://hl7.org/fhir/uv/cpg/CodeSystem/cpg-common-process-cs" "alerts-reminders-education" "Alerts Reminders Education"))
(define-code-set cpg-recommendation-direction-vs
  "http://hl7.org/fhir/uv/cpg/ValueSet/cpg-recommendation-direction-vs"
  "hl7.fhir.uv.cpg#2.0.0"
  ("http://hl7.org/fhir/uv/cpg/CodeSystem/cpg-recommendation-direction-cs" "for" "For")
  ("http://hl7.org/fhir/uv/cpg/CodeSystem/cpg-recommendation-direction-cs" "against" "Against"))
(define-code-set goal-status
  "http://hl7.org/fhir/ValueSet/goal-status"
  "hl7.fhir.r4.core#4.0.1"
  ("http://hl7.org/fhir/goal-status" "proposed" "Proposed")
  ("http://hl7.org/fhir/goal-status" "planned" "Planned")
  ("http://hl7.org/fhir/goal-status" "accepted" "Accepted")
  ("http://hl7.org/fhir/goal-status" "active" "Active")
  ("http://hl7.org/fhir/goal-status" "on-hold" "On Hold")
  ("http://hl7.org/fhir/goal-status" "completed" "Completed")
  ("http://hl7.org/fhir/goal-status" "cancelled" "Cancelled")
  ("http://hl7.org/fhir/goal-status" "entered-in-error" "Entered in Error")
  ("http://hl7.org/fhir/goal-status" "rejected" "Rejected"))
(define-code-set http-verb
  "http://hl7.org/fhir/ValueSet/http-verb"
  "hl7.fhir.r4.core#4.0.1"
  ("http://hl7.org/fhir/http-verb" "GET" "GET")
  ("http://hl7.org/fhir/http-verb" "HEAD" "HEAD")
  ("http://hl7.org/fhir/http-verb" "POST" "POST")
  ("http://hl7.org/fhir/http-verb" "PUT" "PUT")
  ("http://hl7.org/fhir/http-verb" "DELETE" "DELETE")
  ("http://hl7.org/fhir/http-verb" "PATCH" "PATCH"))
(define-code-set issue-severity
  "http://hl7.org/fhir/ValueSet/issue-severity"
  "hl7.fhir.r4.core#4.0.1"
  ("http://hl7.org/fhir/issue-severity" "fatal" "Fatal")
  ("http://hl7.org/fhir/issue-severity" "error" "Error")
  ("http://hl7.org/fhir/issue-severity" "warning" "Warning")
  ("http://hl7.org/fhir/issue-severity" "information" "Information"))
(define-code-set issue-type
  "http://hl7.org/fhir/ValueSet/issue-type"
  "hl7.fhir.r4.core#4.0.1"
  ("http://hl7.org/fhir/issue-type" "invalid" "Invalid Content")
  ("http://hl7.org/fhir/issue-type" "structure" "Structural Issue")
  ("http://hl7.org/fhir/issue-type" "required" "Required element missing")
  ("http://hl7.org/fhir/issue-type" "value" "Element value invalid")
  ("http://hl7.org/fhir/issue-type" "invariant" "Validation rule failed")
  ("http://hl7.org/fhir/issue-type" "security" "Security Problem")
  ("http://hl7.org/fhir/issue-type" "login" "Login Required")
  ("http://hl7.org/fhir/issue-type" "unknown" "Unknown User")
  ("http://hl7.org/fhir/issue-type" "expired" "Session Expired")
  ("http://hl7.org/fhir/issue-type" "forbidden" "Forbidden")
  ("http://hl7.org/fhir/issue-type" "suppressed" "Information  Suppressed")
  ("http://hl7.org/fhir/issue-type" "processing" "Processing Failure")
  ("http://hl7.org/fhir/issue-type" "not-supported" "Content not supported")
  ("http://hl7.org/fhir/issue-type" "duplicate" "Duplicate")
  ("http://hl7.org/fhir/issue-type" "multiple-matches" "Multiple Matches")
  ("http://hl7.org/fhir/issue-type" "not-found" "Not Found")
  ("http://hl7.org/fhir/issue-type" "deleted" "Deleted")
  ("http://hl7.org/fhir/issue-type" "too-long" "Content Too Long")
  ("http://hl7.org/fhir/issue-type" "code-invalid" "Invalid Code")
  ("http://hl7.org/fhir/issue-type" "extension" "Unacceptable Extension")
  ("http://hl7.org/fhir/issue-type" "too-costly" "Operation Too Costly")
  ("http://hl7.org/fhir/issue-type" "business-rule" "Business Rule Violation")
  ("http://hl7.org/fhir/issue-type" "conflict" "Edit Version Conflict")
  ("http://hl7.org/fhir/issue-type" "transient" "Transient Issue")
  ("http://hl7.org/fhir/issue-type" "lock-error" "Lock Error")
  ("http://hl7.org/fhir/issue-type" "no-store" "No Store Available")
  ("http://hl7.org/fhir/issue-type" "exception" "Exception")
  ("http://hl7.org/fhir/issue-type" "timeout" "Timeout")
  ("http://hl7.org/fhir/issue-type" "incomplete" "Incomplete Results")
  ("http://hl7.org/fhir/issue-type" "throttled" "Throttled")
  ("http://hl7.org/fhir/issue-type" "informational" "Informational Note"))
(define-code-set operation-parameter-use
  "http://hl7.org/fhir/ValueSet/operation-parameter-use"
  "hl7.fhir.r4.core#4.0.1"
  ("http://hl7.org/fhir/operation-parameter-use" "in" "In")
  ("http://hl7.org/fhir/operation-parameter-use" "out" "Out"))
(define-code-set request-intent
  "http://hl7.org/fhir/ValueSet/request-intent"
  "hl7.fhir.r4.core#4.0.1"
  ("http://hl7.org/fhir/request-intent" "proposal" "Proposal")
  ("http://hl7.org/fhir/request-intent" "plan" "Plan")
  ("http://hl7.org/fhir/request-intent" "directive" "Directive")
  ("http://hl7.org/fhir/request-intent" "order" "Order")
  ("http://hl7.org/fhir/request-intent" "original-order" "Original Order")
  ("http://hl7.org/fhir/request-intent" "reflex-order" "Reflex Order")
  ("http://hl7.org/fhir/request-intent" "filler-order" "Filler Order")
  ("http://hl7.org/fhir/request-intent" "instance-order" "Instance Order")
  ("http://hl7.org/fhir/request-intent" "option" "Option"))
(define-code-set request-priority
  "http://hl7.org/fhir/ValueSet/request-priority"
  "hl7.fhir.r4.core#4.0.1"
  ("http://hl7.org/fhir/request-priority" "routine" "Routine")
  ("http://hl7.org/fhir/request-priority" "urgent" "Urgent")
  ("http://hl7.org/fhir/request-priority" "asap" "ASAP")
  ("http://hl7.org/fhir/request-priority" "stat" "STAT"))
(define-code-set request-status
  "http://hl7.org/fhir/ValueSet/request-status"
  "hl7.fhir.r4.core#4.0.1"
  ("http://hl7.org/fhir/request-status" "draft" "Draft")
  ("http://hl7.org/fhir/request-status" "active" "Active")
  ("http://hl7.org/fhir/request-status" "on-hold" "On Hold")
  ("http://hl7.org/fhir/request-status" "revoked" "Revoked")
  ("http://hl7.org/fhir/request-status" "completed" "Completed")
  ("http://hl7.org/fhir/request-status" "entered-in-error" "Entered in Error")
  ("http://hl7.org/fhir/request-status" "unknown" "Unknown"))
(define-code-set trigger-type
  "http://hl7.org/fhir/ValueSet/trigger-type"
  "hl7.fhir.r4.core#4.0.1"
  ("http://hl7.org/fhir/trigger-type" "named-event" "Named Event")
  ("http://hl7.org/fhir/trigger-type" "periodic" "Periodic")
  ("http://hl7.org/fhir/trigger-type" "data-changed" "Data Changed")
  ("http://hl7.org/fhir/trigger-type" "data-added" "Data Added")
  ("http://hl7.org/fhir/trigger-type" "data-modified" "Data Updated")
  ("http://hl7.org/fhir/trigger-type" "data-removed" "Data Removed")
  ("http://hl7.org/fhir/trigger-type" "data-accessed" "Data Accessed")
  ("http://hl7.org/fhir/trigger-type" "data-access-ended" "Data Access Ended"))
(define code-sets
  (list
   codes:action-condition-kind
   codes:action-selection-behavior
   codes:action-type
   codes:anc-reason-for-visit-vs
   codes:bundle-type
   codes:care-plan-intent
   codes:constraint-severity
   codes:cpg-active-condition-vs
   codes:cpg-activity-type-vs
   codes:cpg-casefeature-pertinence-vs
   codes:cpg-casefeature-type-vs
   codes:cpg-common-persona-vs
   codes:cpg-common-process-vs
   codes:cpg-recommendation-direction-vs
   codes:goal-status
   codes:http-verb
   codes:issue-severity
   codes:issue-type
   codes:operation-parameter-use
   codes:request-intent
   codes:request-priority
   codes:request-status
   codes:trigger-type))
