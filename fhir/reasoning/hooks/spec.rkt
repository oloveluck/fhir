#lang racket/base
;;; GENERATED — DO NOT EDIT (verified by raco fhir check).
;; CDS Hooks, from the tables of its specification's Markdown source (cds-hooks/docs at
;; c66c8b601e498451c82c00f9509ee4c15030a701, CC BY 4.0; fhir-spec/inputs/cds-hooks/):
;; a `wire-object` for each object the specification defines (its fields, their optionality and
;; JSON kind, and the object a field's Type links to) and a `hook-definition` for each hook page
;; (its context fields, and which may stand in a prefetch template).
(require fhir/kernel/hook-definition)
(provide wire-objects hook-definitions)

(define wire-objects
  (list
   (wire-object "Response"
     (list
      (wire-field "hook" 'required 'string #f)
      (wire-field "title" 'recommended 'string #f)
      (wire-field "description" 'required 'string #f)
      (wire-field "id" 'required 'string #f)
      (wire-field "prefetch" 'optional 'object #f)
      (wire-field "usageRequirements" 'optional 'string #f)))
   (wire-object "HTTP Request"
     (list
      (wire-field "hook" 'required 'string #f)
      (wire-field "hookInstance" 'required 'string #f)
      (wire-field "fhirServer" 'conditional 'url #f)
      (wire-field "fhirAuthorization" 'optional 'object #f)
      (wire-field "context" 'required 'object #f)
      (wire-field "prefetch" 'optional 'object #f)))
   (wire-object "Passing the Access Token to the CDS Service"
     (list
      (wire-field "access_token" 'required 'string #f)
      (wire-field "token_type" 'required 'string #f)
      (wire-field "expires_in" 'required 'number #f)
      (wire-field "scope" 'required 'string #f)
      (wire-field "subject" 'required 'string #f)
      (wire-field "'patient" 'conditional 'string #f)))
   (wire-object "HTTP Response"
     (list
      (wire-field "cards" 'required 'array "Card Attributes")
      (wire-field "systemActions" 'optional 'array "Action")))
   (wire-object "Card Attributes"
     (list
      (wire-field "uuid" 'optional 'string #f)
      (wire-field "summary" 'required 'string #f)
      (wire-field "detail" 'optional 'string #f)
      (wire-field "indicator" 'required 'string #f)
      (wire-field "source" 'required 'object #f)
      (wire-field "suggestions" 'optional 'array "Suggestion")
      (wire-field "selectionBehavior" 'conditional 'string #f)
      (wire-field "overrideReasons" 'optional 'array #f)
      (wire-field "links" 'optional 'array "Link")))
   (wire-object "Source"
     (list
      (wire-field "label" 'required 'string #f)
      (wire-field "url" 'optional 'url #f)
      (wire-field "icon" 'optional 'url #f)
      (wire-field "topic" 'optional 'object "Coding")))
   (wire-object "Suggestion"
     (list
      (wire-field "label" 'required 'string #f)
      (wire-field "uuid" 'optional 'string #f)
      (wire-field "isRecommended" 'optional 'boolean #f)
      (wire-field "actions" 'optional 'array "Action")))
   (wire-object "Action"
     (list
      (wire-field "type" 'required 'string #f)
      (wire-field "description" 'required 'string #f)
      (wire-field "resource" 'conditional 'object #f)
      (wire-field "resourceId" 'conditional 'string #f)))
   (wire-object "Link"
     (list
      (wire-field "label" 'required 'string #f)
      (wire-field "url" 'required 'url #f)
      (wire-field "type" 'required 'string #f)
      (wire-field "appContext" 'optional 'string #f)
      (wire-field "autolaunchable" 'optional 'boolean #f)))
   (wire-object "Feedback"
     (list
      (wire-field "card" 'required 'string #f)
      (wire-field "outcome" 'required 'string #f)
      (wire-field "acceptedSuggestions" 'conditional 'array #f)
      (wire-field "overrideReason" 'optional 'object "OverrideReason")
      (wire-field "outcomeTimestamp" 'required 'string #f)))
   (wire-object "Suggestion accepted"
     (list
      (wire-field "id" 'required 'string #f)))
   (wire-object "OverrideReason"
     (list
      (wire-field "reason" 'conditional 'object "Coding")
      (wire-field "userComment" 'optional 'string #f)))
   (wire-object "Coding"
     (list
      (wire-field "code" 'required 'string #f)
      (wire-field "system" 'required 'string #f)
      (wire-field "display" 'conditional 'string #f)))))

(define hook-definitions
  (list
   (hook-definition "allergyintolerance-create" "0.1.0" "1 - Submitted"
     (list
      (context-field "userId" 'required #t 'string)
      (context-field "patientId" 'required #t 'string)
      (context-field "encounterId" 'optional #t 'string)
      (context-field "allergyIntolerance" 'required #f 'object)))
   (hook-definition "appointment-book" "1.0" "1 - Submitted"
     (list
      (context-field "userId" 'required #t 'string)
      (context-field "patientId" 'required #t 'string)
      (context-field "encounterId" 'optional #t 'string)
      (context-field "appointments" 'required #f 'object)))
   (hook-definition "encounter-discharge" "1.0" "1 - Submitted"
     (list
      (context-field "userId" 'required #t 'string)
      (context-field "patientId" 'required #t 'string)
      (context-field "encounterId" 'required #t 'string)))
   (hook-definition "encounter-start" "1.0" "1 - Submitted"
     (list
      (context-field "userId" 'required #t 'string)
      (context-field "patientId" 'required #t 'string)
      (context-field "encounterId" 'required #t 'string)))
   (hook-definition "medication-prescribe" "1.0" "2 - Tested"
     (list
      (context-field "userId" 'required #t 'string)
      (context-field "patientId" 'required #t 'string)
      (context-field "encounterId" 'optional #t 'string)
      (context-field "medications" 'required #f 'object)))
   (hook-definition "medication-refill" "0.1.0" "1 - Submitted"
     (list
      (context-field "userId" 'optional #t 'string)
      (context-field "patientId" 'required #t 'string)
      (context-field "encounterId" 'optional #t 'string)
      (context-field "medications" 'required #f 'object)))
   (hook-definition "order-dispatch" "1.1" "0 - Draft"
     (list
      (context-field "patientId" 'required #t 'string)
      (context-field "dispatchedOrders" 'required #t 'array)
      (context-field "performer" 'required #t 'string)
      (context-field "fulfillmentTasks" 'optional #f 'array)))
   (hook-definition "order-review" "1.0" "3 - Considered"
     (list
      (context-field "userId" 'required #t 'string)
      (context-field "patientId" 'required #t 'string)
      (context-field "encounterId" 'optional #t 'string)
      (context-field "orders" 'required #f 'object)))
   (hook-definition "order-select" "1.0" "4 - Documented"
     (list
      (context-field "userId" 'required #t 'string)
      (context-field "patientId" 'required #t 'string)
      (context-field "encounterId" 'optional #t 'string)
      (context-field "selections" 'required #f 'array)
      (context-field "draftOrders" 'required #f 'object)))
   (hook-definition "order-sign" "1.0" "5 - Mature"
     (list
      (context-field "userId" 'required #t 'string)
      (context-field "patientId" 'required #t 'string)
      (context-field "encounterId" 'optional #t 'string)
      (context-field "draftOrders" 'required #f 'object)))
   (hook-definition "patient-view" "1.0" "5 - Mature"
     (list
      (context-field "userId" 'required #t 'string)
      (context-field "patientId" 'required #t 'string)
      (context-field "encounterId" 'optional #t 'string)))
   (hook-definition "problem-list-item-create" "0.1.0" "1 - Submitted"
     (list
      (context-field "userId" 'required #t 'string)
      (context-field "patientId" 'required #t 'string)
      (context-field "encounterId" 'optional #t 'string)
      (context-field "conditions" 'required #f 'object)))))
