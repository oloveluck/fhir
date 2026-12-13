#lang racket/base
;;; GENERATED — DO NOT EDIT (verified by raco fhir check).
;; The codes of the value sets hl7.fhir.uv.sdc defines or binds as required, and of those the
;; code written over it names: for each, `codes:<id>` (the set) and `(code:<id> "code")`, which
;; does not compile for a code the set lacks. Each set says the package it was read from.
(require fhir/kernel/code-set)
(provide code-sets
         codes:administrative-gender code:administrative-gender
         codes:assemble-expectation code:assemble-expectation
         codes:bundle-type code:bundle-type
         codes:collapsible code:collapsible
         codes:dex-mimetype code:dex-mimetype
         codes:entryMode code:entryMode
         codes:formBehaviorConditions code:formBehaviorConditions
         codes:http-verb code:http-verb
         codes:issue-severity code:issue-severity
         codes:issue-type code:issue-type
         codes:item-type code:item-type
         codes:keyboardType code:keyboardType
         codes:launchContext code:launchContext
         codes:observation-extract-relationship code:observation-extract-relationship
         codes:observation-status code:observation-status
         codes:performerType code:performerType
         codes:questionnaire-answer-constraint code:questionnaire-answer-constraint
         codes:questionnaire-answers-status code:questionnaire-answers-status
         codes:resource-types code:resource-types
         codes:sdc-profile-example code:sdc-profile-example
         codes:sdc-question-library-states code:sdc-question-library-states
         codes:task-code code:task-code)
(define-code-set administrative-gender
  "http://hl7.org/fhir/ValueSet/administrative-gender"
  "hl7.fhir.r4.core#4.0.1"
  ("http://hl7.org/fhir/administrative-gender" "male" "Male")
  ("http://hl7.org/fhir/administrative-gender" "female" "Female")
  ("http://hl7.org/fhir/administrative-gender" "other" "Other")
  ("http://hl7.org/fhir/administrative-gender" "unknown" "Unknown"))
(define-code-set assemble-expectation
  "http://hl7.org/fhir/uv/sdc/ValueSet/assemble-expectation"
  "hl7.fhir.uv.sdc#4.0.0"
  ("http://hl7.org/fhir/uv/sdc/CodeSystem/assemble-expectation" "assembly" "Assembly needed")
  ("http://hl7.org/fhir/uv/sdc/CodeSystem/assemble-expectation" "independent" "No assembly needed")
  ("http://hl7.org/fhir/uv/sdc/CodeSystem/assemble-expectation" "root" "Root Questionnaires")
  ("http://hl7.org/fhir/uv/sdc/CodeSystem/assemble-expectation" "child" "Child Questionnaires")
  ("http://hl7.org/fhir/uv/sdc/CodeSystem/assemble-expectation" "assemble-root-or-child" "Assembly-required root or child")
  ("http://hl7.org/fhir/uv/sdc/CodeSystem/assemble-expectation" "assemble-root" "Assembly-required root")
  ("http://hl7.org/fhir/uv/sdc/CodeSystem/assemble-expectation" "assemble-child" "Assembly required child")
  ("http://hl7.org/fhir/uv/sdc/CodeSystem/assemble-expectation" "independent-root-or-child" "Assembled root-or-child")
  ("http://hl7.org/fhir/uv/sdc/CodeSystem/assemble-expectation" "independent-child" "Assembled child"))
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
(define-code-set collapsible
  "http://hl7.org/fhir/uv/sdc/ValueSet/collapsible"
  "hl7.fhir.uv.sdc#4.0.0"
  ("http://hl7.org/fhir/uv/sdc/CodeSystem/collapsible" "default-open" "Default Open")
  ("http://hl7.org/fhir/uv/sdc/CodeSystem/collapsible" "default-closed" "Default Closed"))
(define-code-set dex-mimetype
  "http://hl7.org/fhir/uv/sdc/ValueSet/dex-mimetype"
  "hl7.fhir.uv.sdc#4.0.0"
  ("urn:ietf:bcp:13" "application/sparql-results+xml" "application/sparql-results+xml")
  ("urn:ietf:bcp:13" "application/sql" "application/sql")
  ("urn:ietf:bcp:13" "application/xquery" "application/xquery"))
(define-code-set entryMode
  "http://hl7.org/fhir/uv/sdc/ValueSet/entryMode"
  "hl7.fhir.uv.sdc#4.0.0"
  ("http://hl7.org/fhir/uv/sdc/CodeSystem/entryMode" "sequential" "Sequential")
  ("http://hl7.org/fhir/uv/sdc/CodeSystem/entryMode" "prior-edit" "Prior Edit")
  ("http://hl7.org/fhir/uv/sdc/CodeSystem/entryMode" "random" "Random"))
(define-code-set formBehaviorConditions
  "http://hl7.org/fhir/uv/sdc/ValueSet/formBehaviorConditions"
  "hl7.fhir.uv.sdc#4.0.0"
  ("http://hl7.org/fhir/uv/sdc/CodeSystem/questionnaire-behavior-condition" "1" "Hypertension")
  ("http://hl7.org/fhir/uv/sdc/CodeSystem/questionnaire-behavior-condition" "2" "Diabetes")
  ("http://hl7.org/fhir/uv/sdc/CodeSystem/questionnaire-behavior-condition" "3" "Pregnancy")
  ("http://hl7.org/fhir/uv/sdc/CodeSystem/questionnaire-behavior-condition" "4" "Erectile Disfunction"))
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
(define-code-set item-type
  "http://hl7.org/fhir/ValueSet/item-type"
  "hl7.fhir.r4.core#4.0.1"
  ("http://hl7.org/fhir/item-type" "group" "Group")
  ("http://hl7.org/fhir/item-type" "display" "Display")
  ("http://hl7.org/fhir/item-type" "question" "Question")
  ("http://hl7.org/fhir/item-type" "boolean" "Boolean")
  ("http://hl7.org/fhir/item-type" "decimal" "Decimal")
  ("http://hl7.org/fhir/item-type" "integer" "Integer")
  ("http://hl7.org/fhir/item-type" "date" "Date")
  ("http://hl7.org/fhir/item-type" "dateTime" "Date Time")
  ("http://hl7.org/fhir/item-type" "time" "Time")
  ("http://hl7.org/fhir/item-type" "string" "String")
  ("http://hl7.org/fhir/item-type" "text" "Text")
  ("http://hl7.org/fhir/item-type" "url" "Url")
  ("http://hl7.org/fhir/item-type" "choice" "Choice")
  ("http://hl7.org/fhir/item-type" "open-choice" "Open Choice")
  ("http://hl7.org/fhir/item-type" "attachment" "Attachment")
  ("http://hl7.org/fhir/item-type" "reference" "Reference")
  ("http://hl7.org/fhir/item-type" "quantity" "Quantity"))
(define-code-set keyboardType
  "http://hl7.org/fhir/uv/sdc/ValueSet/keyboardType"
  "hl7.fhir.uv.sdc#4.0.0"
  ("http://hl7.org/fhir/uv/sdc/CodeSystem/keyboardType" "phone" "Phone")
  ("http://hl7.org/fhir/uv/sdc/CodeSystem/keyboardType" "email" "email")
  ("http://hl7.org/fhir/uv/sdc/CodeSystem/keyboardType" "number" "Number")
  ("http://hl7.org/fhir/uv/sdc/CodeSystem/keyboardType" "url" "URL")
  ("http://hl7.org/fhir/uv/sdc/CodeSystem/keyboardType" "chat" "Chat"))
(define-code-set launchContext
  "http://hl7.org/fhir/uv/sdc/ValueSet/launchContext"
  "hl7.fhir.uv.sdc#4.0.0"
  ("http://hl7.org/fhir/uv/sdc/CodeSystem/launchContext" "patient" "Patient")
  ("http://hl7.org/fhir/uv/sdc/CodeSystem/launchContext" "encounter" "Encounter")
  ("http://hl7.org/fhir/uv/sdc/CodeSystem/launchContext" "location" "Location")
  ("http://hl7.org/fhir/uv/sdc/CodeSystem/launchContext" "user" "User")
  ("http://hl7.org/fhir/uv/sdc/CodeSystem/launchContext" "study" "ResearchStudy")
  ("http://hl7.org/fhir/uv/sdc/CodeSystem/launchContext" "clinical" "Clinical"))
(define-code-set observation-extract-relationship
  "http://hl7.org/fhir/uv/sdc/ValueSet/observation-extract-relationship"
  "hl7.fhir.uv.sdc#4.0.0"
  ("http://hl7.org/fhir/uv/sdc/CodeSystem/observation-extract-relationship" "component" "Component")
  ("http://hl7.org/fhir/uv/sdc/CodeSystem/observation-extract-relationship" "member" "Member")
  ("http://hl7.org/fhir/uv/sdc/CodeSystem/observation-extract-relationship" "derived" "Derived")
  ("http://hl7.org/fhir/uv/sdc/CodeSystem/observation-extract-relationship" "independent" "Independent"))
(define-code-set observation-status
  "http://hl7.org/fhir/ValueSet/observation-status"
  "hl7.fhir.r4.core#4.0.1"
  ("http://hl7.org/fhir/observation-status" "registered" "Registered")
  ("http://hl7.org/fhir/observation-status" "preliminary" "Preliminary")
  ("http://hl7.org/fhir/observation-status" "final" "Final")
  ("http://hl7.org/fhir/observation-status" "amended" "Amended")
  ("http://hl7.org/fhir/observation-status" "corrected" "Corrected")
  ("http://hl7.org/fhir/observation-status" "cancelled" "Cancelled")
  ("http://hl7.org/fhir/observation-status" "entered-in-error" "Entered in Error")
  ("http://hl7.org/fhir/observation-status" "unknown" "Unknown"))
(define-code-set performerType
  "http://hl7.org/fhir/uv/sdc/ValueSet/performerType"
  "hl7.fhir.uv.sdc#4.0.0"
  ("http://hl7.org/fhir/resource-types" "Patient" "Patient")
  ("http://hl7.org/fhir/resource-types" "Practitioner" "Practitioner")
  ("http://hl7.org/fhir/resource-types" "RelatedPerson" "RelatedPerson"))
(define-code-set questionnaire-answer-constraint
  "http://hl7.org/fhir/uv/sdc/ValueSet/questionnaire-answer-constraint"
  "hl7.fhir.uv.sdc#4.0.0"
  ("http://hl7.org/fhir/uv/sdc/CodeSystem/questionnaire-answer-constraint" "optionsOnly" "Options only")
  ("http://hl7.org/fhir/uv/sdc/CodeSystem/questionnaire-answer-constraint" "optionsOrType" "Options or 'type'")
  ("http://hl7.org/fhir/uv/sdc/CodeSystem/questionnaire-answer-constraint" "optionsOrString" "Options or string"))
(define-code-set questionnaire-answers-status
  "http://hl7.org/fhir/ValueSet/questionnaire-answers-status"
  "hl7.fhir.r4.core#4.0.1"
  ("http://hl7.org/fhir/questionnaire-answers-status" "in-progress" "In Progress")
  ("http://hl7.org/fhir/questionnaire-answers-status" "completed" "Completed")
  ("http://hl7.org/fhir/questionnaire-answers-status" "amended" "Amended")
  ("http://hl7.org/fhir/questionnaire-answers-status" "entered-in-error" "Entered in Error")
  ("http://hl7.org/fhir/questionnaire-answers-status" "stopped" "Stopped"))
(define-code-set resource-types
  "http://hl7.org/fhir/ValueSet/resource-types"
  "hl7.fhir.r4.core#4.0.1"
  ("http://hl7.org/fhir/resource-types" "Account" "Account")
  ("http://hl7.org/fhir/resource-types" "ActivityDefinition" "ActivityDefinition")
  ("http://hl7.org/fhir/resource-types" "AdverseEvent" "AdverseEvent")
  ("http://hl7.org/fhir/resource-types" "AllergyIntolerance" "AllergyIntolerance")
  ("http://hl7.org/fhir/resource-types" "Appointment" "Appointment")
  ("http://hl7.org/fhir/resource-types" "AppointmentResponse" "AppointmentResponse")
  ("http://hl7.org/fhir/resource-types" "AuditEvent" "AuditEvent")
  ("http://hl7.org/fhir/resource-types" "Basic" "Basic")
  ("http://hl7.org/fhir/resource-types" "Binary" "Binary")
  ("http://hl7.org/fhir/resource-types" "BiologicallyDerivedProduct" "BiologicallyDerivedProduct")
  ("http://hl7.org/fhir/resource-types" "BodyStructure" "BodyStructure")
  ("http://hl7.org/fhir/resource-types" "Bundle" "Bundle")
  ("http://hl7.org/fhir/resource-types" "CapabilityStatement" "CapabilityStatement")
  ("http://hl7.org/fhir/resource-types" "CarePlan" "CarePlan")
  ("http://hl7.org/fhir/resource-types" "CareTeam" "CareTeam")
  ("http://hl7.org/fhir/resource-types" "CatalogEntry" "CatalogEntry")
  ("http://hl7.org/fhir/resource-types" "ChargeItem" "ChargeItem")
  ("http://hl7.org/fhir/resource-types" "ChargeItemDefinition" "ChargeItemDefinition")
  ("http://hl7.org/fhir/resource-types" "Claim" "Claim")
  ("http://hl7.org/fhir/resource-types" "ClaimResponse" "ClaimResponse")
  ("http://hl7.org/fhir/resource-types" "ClinicalImpression" "ClinicalImpression")
  ("http://hl7.org/fhir/resource-types" "CodeSystem" "CodeSystem")
  ("http://hl7.org/fhir/resource-types" "Communication" "Communication")
  ("http://hl7.org/fhir/resource-types" "CommunicationRequest" "CommunicationRequest")
  ("http://hl7.org/fhir/resource-types" "CompartmentDefinition" "CompartmentDefinition")
  ("http://hl7.org/fhir/resource-types" "Composition" "Composition")
  ("http://hl7.org/fhir/resource-types" "ConceptMap" "ConceptMap")
  ("http://hl7.org/fhir/resource-types" "Condition" "Condition")
  ("http://hl7.org/fhir/resource-types" "Consent" "Consent")
  ("http://hl7.org/fhir/resource-types" "Contract" "Contract")
  ("http://hl7.org/fhir/resource-types" "Coverage" "Coverage")
  ("http://hl7.org/fhir/resource-types" "CoverageEligibilityRequest" "CoverageEligibilityRequest")
  ("http://hl7.org/fhir/resource-types" "CoverageEligibilityResponse" "CoverageEligibilityResponse")
  ("http://hl7.org/fhir/resource-types" "DetectedIssue" "DetectedIssue")
  ("http://hl7.org/fhir/resource-types" "Device" "Device")
  ("http://hl7.org/fhir/resource-types" "DeviceDefinition" "DeviceDefinition")
  ("http://hl7.org/fhir/resource-types" "DeviceMetric" "DeviceMetric")
  ("http://hl7.org/fhir/resource-types" "DeviceRequest" "DeviceRequest")
  ("http://hl7.org/fhir/resource-types" "DeviceUseStatement" "DeviceUseStatement")
  ("http://hl7.org/fhir/resource-types" "DiagnosticReport" "DiagnosticReport")
  ("http://hl7.org/fhir/resource-types" "DocumentManifest" "DocumentManifest")
  ("http://hl7.org/fhir/resource-types" "DocumentReference" "DocumentReference")
  ("http://hl7.org/fhir/resource-types" "DomainResource" "DomainResource")
  ("http://hl7.org/fhir/resource-types" "EffectEvidenceSynthesis" "EffectEvidenceSynthesis")
  ("http://hl7.org/fhir/resource-types" "Encounter" "Encounter")
  ("http://hl7.org/fhir/resource-types" "Endpoint" "Endpoint")
  ("http://hl7.org/fhir/resource-types" "EnrollmentRequest" "EnrollmentRequest")
  ("http://hl7.org/fhir/resource-types" "EnrollmentResponse" "EnrollmentResponse")
  ("http://hl7.org/fhir/resource-types" "EpisodeOfCare" "EpisodeOfCare")
  ("http://hl7.org/fhir/resource-types" "EventDefinition" "EventDefinition")
  ("http://hl7.org/fhir/resource-types" "Evidence" "Evidence")
  ("http://hl7.org/fhir/resource-types" "EvidenceVariable" "EvidenceVariable")
  ("http://hl7.org/fhir/resource-types" "ExampleScenario" "ExampleScenario")
  ("http://hl7.org/fhir/resource-types" "ExplanationOfBenefit" "ExplanationOfBenefit")
  ("http://hl7.org/fhir/resource-types" "FamilyMemberHistory" "FamilyMemberHistory")
  ("http://hl7.org/fhir/resource-types" "Flag" "Flag")
  ("http://hl7.org/fhir/resource-types" "Goal" "Goal")
  ("http://hl7.org/fhir/resource-types" "GraphDefinition" "GraphDefinition")
  ("http://hl7.org/fhir/resource-types" "Group" "Group")
  ("http://hl7.org/fhir/resource-types" "GuidanceResponse" "GuidanceResponse")
  ("http://hl7.org/fhir/resource-types" "HealthcareService" "HealthcareService")
  ("http://hl7.org/fhir/resource-types" "ImagingStudy" "ImagingStudy")
  ("http://hl7.org/fhir/resource-types" "Immunization" "Immunization")
  ("http://hl7.org/fhir/resource-types" "ImmunizationEvaluation" "ImmunizationEvaluation")
  ("http://hl7.org/fhir/resource-types" "ImmunizationRecommendation" "ImmunizationRecommendation")
  ("http://hl7.org/fhir/resource-types" "ImplementationGuide" "ImplementationGuide")
  ("http://hl7.org/fhir/resource-types" "InsurancePlan" "InsurancePlan")
  ("http://hl7.org/fhir/resource-types" "Invoice" "Invoice")
  ("http://hl7.org/fhir/resource-types" "Library" "Library")
  ("http://hl7.org/fhir/resource-types" "Linkage" "Linkage")
  ("http://hl7.org/fhir/resource-types" "List" "List")
  ("http://hl7.org/fhir/resource-types" "Location" "Location")
  ("http://hl7.org/fhir/resource-types" "Measure" "Measure")
  ("http://hl7.org/fhir/resource-types" "MeasureReport" "MeasureReport")
  ("http://hl7.org/fhir/resource-types" "Media" "Media")
  ("http://hl7.org/fhir/resource-types" "Medication" "Medication")
  ("http://hl7.org/fhir/resource-types" "MedicationAdministration" "MedicationAdministration")
  ("http://hl7.org/fhir/resource-types" "MedicationDispense" "MedicationDispense")
  ("http://hl7.org/fhir/resource-types" "MedicationKnowledge" "MedicationKnowledge")
  ("http://hl7.org/fhir/resource-types" "MedicationRequest" "MedicationRequest")
  ("http://hl7.org/fhir/resource-types" "MedicationStatement" "MedicationStatement")
  ("http://hl7.org/fhir/resource-types" "MedicinalProduct" "MedicinalProduct")
  ("http://hl7.org/fhir/resource-types" "MedicinalProductAuthorization" "MedicinalProductAuthorization")
  ("http://hl7.org/fhir/resource-types" "MedicinalProductContraindication" "MedicinalProductContraindication")
  ("http://hl7.org/fhir/resource-types" "MedicinalProductIndication" "MedicinalProductIndication")
  ("http://hl7.org/fhir/resource-types" "MedicinalProductIngredient" "MedicinalProductIngredient")
  ("http://hl7.org/fhir/resource-types" "MedicinalProductInteraction" "MedicinalProductInteraction")
  ("http://hl7.org/fhir/resource-types" "MedicinalProductManufactured" "MedicinalProductManufactured")
  ("http://hl7.org/fhir/resource-types" "MedicinalProductPackaged" "MedicinalProductPackaged")
  ("http://hl7.org/fhir/resource-types" "MedicinalProductPharmaceutical" "MedicinalProductPharmaceutical")
  ("http://hl7.org/fhir/resource-types" "MedicinalProductUndesirableEffect" "MedicinalProductUndesirableEffect")
  ("http://hl7.org/fhir/resource-types" "MessageDefinition" "MessageDefinition")
  ("http://hl7.org/fhir/resource-types" "MessageHeader" "MessageHeader")
  ("http://hl7.org/fhir/resource-types" "MolecularSequence" "MolecularSequence")
  ("http://hl7.org/fhir/resource-types" "NamingSystem" "NamingSystem")
  ("http://hl7.org/fhir/resource-types" "NutritionOrder" "NutritionOrder")
  ("http://hl7.org/fhir/resource-types" "Observation" "Observation")
  ("http://hl7.org/fhir/resource-types" "ObservationDefinition" "ObservationDefinition")
  ("http://hl7.org/fhir/resource-types" "OperationDefinition" "OperationDefinition")
  ("http://hl7.org/fhir/resource-types" "OperationOutcome" "OperationOutcome")
  ("http://hl7.org/fhir/resource-types" "Organization" "Organization")
  ("http://hl7.org/fhir/resource-types" "OrganizationAffiliation" "OrganizationAffiliation")
  ("http://hl7.org/fhir/resource-types" "Parameters" "Parameters")
  ("http://hl7.org/fhir/resource-types" "Patient" "Patient")
  ("http://hl7.org/fhir/resource-types" "PaymentNotice" "PaymentNotice")
  ("http://hl7.org/fhir/resource-types" "PaymentReconciliation" "PaymentReconciliation")
  ("http://hl7.org/fhir/resource-types" "Person" "Person")
  ("http://hl7.org/fhir/resource-types" "PlanDefinition" "PlanDefinition")
  ("http://hl7.org/fhir/resource-types" "Practitioner" "Practitioner")
  ("http://hl7.org/fhir/resource-types" "PractitionerRole" "PractitionerRole")
  ("http://hl7.org/fhir/resource-types" "Procedure" "Procedure")
  ("http://hl7.org/fhir/resource-types" "Provenance" "Provenance")
  ("http://hl7.org/fhir/resource-types" "Questionnaire" "Questionnaire")
  ("http://hl7.org/fhir/resource-types" "QuestionnaireResponse" "QuestionnaireResponse")
  ("http://hl7.org/fhir/resource-types" "RelatedPerson" "RelatedPerson")
  ("http://hl7.org/fhir/resource-types" "RequestGroup" "RequestGroup")
  ("http://hl7.org/fhir/resource-types" "ResearchDefinition" "ResearchDefinition")
  ("http://hl7.org/fhir/resource-types" "ResearchElementDefinition" "ResearchElementDefinition")
  ("http://hl7.org/fhir/resource-types" "ResearchStudy" "ResearchStudy")
  ("http://hl7.org/fhir/resource-types" "ResearchSubject" "ResearchSubject")
  ("http://hl7.org/fhir/resource-types" "Resource" "Resource")
  ("http://hl7.org/fhir/resource-types" "RiskAssessment" "RiskAssessment")
  ("http://hl7.org/fhir/resource-types" "RiskEvidenceSynthesis" "RiskEvidenceSynthesis")
  ("http://hl7.org/fhir/resource-types" "Schedule" "Schedule")
  ("http://hl7.org/fhir/resource-types" "SearchParameter" "SearchParameter")
  ("http://hl7.org/fhir/resource-types" "ServiceRequest" "ServiceRequest")
  ("http://hl7.org/fhir/resource-types" "Slot" "Slot")
  ("http://hl7.org/fhir/resource-types" "Specimen" "Specimen")
  ("http://hl7.org/fhir/resource-types" "SpecimenDefinition" "SpecimenDefinition")
  ("http://hl7.org/fhir/resource-types" "StructureDefinition" "StructureDefinition")
  ("http://hl7.org/fhir/resource-types" "StructureMap" "StructureMap")
  ("http://hl7.org/fhir/resource-types" "Subscription" "Subscription")
  ("http://hl7.org/fhir/resource-types" "Substance" "Substance")
  ("http://hl7.org/fhir/resource-types" "SubstanceNucleicAcid" "SubstanceNucleicAcid")
  ("http://hl7.org/fhir/resource-types" "SubstancePolymer" "SubstancePolymer")
  ("http://hl7.org/fhir/resource-types" "SubstanceProtein" "SubstanceProtein")
  ("http://hl7.org/fhir/resource-types" "SubstanceReferenceInformation" "SubstanceReferenceInformation")
  ("http://hl7.org/fhir/resource-types" "SubstanceSourceMaterial" "SubstanceSourceMaterial")
  ("http://hl7.org/fhir/resource-types" "SubstanceSpecification" "SubstanceSpecification")
  ("http://hl7.org/fhir/resource-types" "SupplyDelivery" "SupplyDelivery")
  ("http://hl7.org/fhir/resource-types" "SupplyRequest" "SupplyRequest")
  ("http://hl7.org/fhir/resource-types" "Task" "Task")
  ("http://hl7.org/fhir/resource-types" "TerminologyCapabilities" "TerminologyCapabilities")
  ("http://hl7.org/fhir/resource-types" "TestReport" "TestReport")
  ("http://hl7.org/fhir/resource-types" "TestScript" "TestScript")
  ("http://hl7.org/fhir/resource-types" "ValueSet" "ValueSet")
  ("http://hl7.org/fhir/resource-types" "VerificationResult" "VerificationResult")
  ("http://hl7.org/fhir/resource-types" "VisionPrescription" "VisionPrescription"))
(define-code-set sdc-profile-example
  "http://hl7.org/fhir/uv/sdc/ValueSet/sdc-profile-example"
  "hl7.fhir.uv.sdc#4.0.0"
  ("http://loinc.org" "LA20271-5" "Medications")
  ("http://loinc.org" "LA20335-8" "Biological products")
  ("http://loinc.org" "LA20336-6" "Nutritional products")
  ("http://loinc.org" "LA20337-4" "Expressed human breast milk")
  ("http://loinc.org" "LA20338-2" "Medical gases (e.g., oxygen, nitrogen, nitrous oxide)")
  ("http://loinc.org" "LA20339-0" "Contrast media")
  ("http://loinc.org" "LA20340-8" "Radiopharmaceuticals")
  ("http://loinc.org" "LA20341-6" "Patient food (not suspected in drug-food interactions)")
  ("http://loinc.org" "LA20342-4" "Drug-drug, drug-food, or adverse drug reaction as a result of a prescription and/or administration of a drug and/or food prior to admission")
  ("http://loinc.org" "LA20343-2" "Other substance: PLEASE SPECIFY"))
(define-code-set sdc-question-library-states
  "http://hl7.org/fhir/uv/sdc/ValueSet/sdc-question-library-states"
  "hl7.fhir.uv.sdc#4.0.0"
  ("http://hl7.org/fhir/uv/sdc/CodeSystem/AustralianStateCodes" "ACT" "Australian Capital Territory")
  ("http://hl7.org/fhir/uv/sdc/CodeSystem/AustralianStateCodes" "NSW" "New South Wales")
  ("http://hl7.org/fhir/uv/sdc/CodeSystem/AustralianStateCodes" "NT" "Northern Territory")
  ("http://hl7.org/fhir/uv/sdc/CodeSystem/AustralianStateCodes" "Qld" "Queensland")
  ("http://hl7.org/fhir/uv/sdc/CodeSystem/AustralianStateCodes" "SA" "South Australia")
  ("http://hl7.org/fhir/uv/sdc/CodeSystem/AustralianStateCodes" "Vic" "Victoria")
  ("http://hl7.org/fhir/uv/sdc/CodeSystem/AustralianStateCodes" "Tas" "Tasmania")
  ("http://hl7.org/fhir/uv/sdc/CodeSystem/AustralianStateCodes" "WA" "Western Australia"))
(define-code-set task-code
  "http://hl7.org/fhir/uv/sdc/ValueSet/task-code"
  "hl7.fhir.uv.sdc#4.0.0"
  ("http://hl7.org/fhir/uv/sdc/CodeSystem/temp" "complete-questionnaire" "Complete Questionnaire")
  ("http://hl7.org/fhir/CodeSystem/task-code" "fulfill" "Fulfill the focal request"))
(define code-sets
  (list
   codes:administrative-gender
   codes:assemble-expectation
   codes:bundle-type
   codes:collapsible
   codes:dex-mimetype
   codes:entryMode
   codes:formBehaviorConditions
   codes:http-verb
   codes:issue-severity
   codes:issue-type
   codes:item-type
   codes:keyboardType
   codes:launchContext
   codes:observation-extract-relationship
   codes:observation-status
   codes:performerType
   codes:questionnaire-answer-constraint
   codes:questionnaire-answers-status
   codes:resource-types
   codes:sdc-profile-example
   codes:sdc-question-library-states
   codes:task-code))
