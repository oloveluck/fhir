#lang racket/base
;;; GENERATED — DO NOT EDIT (verified by raco fhir check).
;; The codes of the value sets hl7.fhir.r4.core defines or binds as required, and of those the
;; code written over it names: for each, `codes:<id>` (the set) and `(code:<id> "code")`, which
;; does not compile for a code the set lacks. Each set says the package it was read from.
(require fhir/kernel/code-set)
(provide code-sets
         codes:audit-event-action code:audit-event-action
         codes:audit-event-outcome code:audit-event-outcome
         codes:audit-event-type code:audit-event-type
         codes:binding-strength code:binding-strength
         codes:bundle-type code:bundle-type
         codes:capability-statement-kind code:capability-statement-kind
         codes:codesystem-content-mode code:codesystem-content-mode
         codes:compartment-type code:compartment-type
         codes:concept-map-equivalence code:concept-map-equivalence
         codes:concept-properties code:concept-properties
         codes:concept-subsumption-outcome code:concept-subsumption-outcome
         codes:conformance-expectation code:conformance-expectation
         codes:constraint-severity code:constraint-severity
         codes:contact-point-system code:contact-point-system
         codes:discriminator-type code:discriminator-type
         codes:document-reference-status code:document-reference-status
         codes:expression-language code:expression-language
         codes:extension-context-type code:extension-context-type
         codes:filter-operator code:filter-operator
         codes:guide-page-generation code:guide-page-generation
         codes:guide-parameter-code code:guide-parameter-code
         codes:http-verb code:http-verb
         codes:identifier-type code:identifier-type
         codes:issue-severity code:issue-severity
         codes:issue-type code:issue-type
         codes:map-group-type-mode code:map-group-type-mode
         codes:map-input-mode code:map-input-mode
         codes:map-model-mode code:map-model-mode
         codes:map-source-list-mode code:map-source-list-mode
         codes:map-target-list-mode code:map-target-list-mode
         codes:map-transform code:map-transform
         codes:narrative-status code:narrative-status
         codes:operation-parameter-use code:operation-parameter-use
         codes:property-representation code:property-representation
         codes:provenance-activity-type code:provenance-activity-type
         codes:provenance-agent-type code:provenance-agent-type
         codes:provenance-entity-role code:provenance-entity-role
         codes:publication-status code:publication-status
         codes:resource-slicing-rules code:resource-slicing-rules
         codes:restful-interaction code:restful-interaction
         codes:restful-security-service code:restful-security-service
         codes:search-entry-mode code:search-entry-mode
         codes:standards-status code:standards-status
         codes:structure-definition-kind code:structure-definition-kind
         codes:system-restful-interaction code:system-restful-interaction
         codes:type-characteristics-code code:type-characteristics-code
         codes:type-derivation-rule code:type-derivation-rule
         codes:type-restful-interaction code:type-restful-interaction)
(define-code-set audit-event-action
  "http://hl7.org/fhir/ValueSet/audit-event-action"
  "hl7.fhir.r4.core#4.0.1"
  ("http://hl7.org/fhir/audit-event-action" "C" "Create")
  ("http://hl7.org/fhir/audit-event-action" "R" "Read/View/Print")
  ("http://hl7.org/fhir/audit-event-action" "U" "Update")
  ("http://hl7.org/fhir/audit-event-action" "D" "Delete")
  ("http://hl7.org/fhir/audit-event-action" "E" "Execute"))
(define-code-set audit-event-outcome
  "http://hl7.org/fhir/ValueSet/audit-event-outcome"
  "hl7.fhir.r4.core#4.0.1"
  ("http://hl7.org/fhir/audit-event-outcome" "0" "Success")
  ("http://hl7.org/fhir/audit-event-outcome" "4" "Minor failure")
  ("http://hl7.org/fhir/audit-event-outcome" "8" "Serious failure")
  ("http://hl7.org/fhir/audit-event-outcome" "12" "Major failure"))
(define-code-set audit-event-type
  "http://hl7.org/fhir/ValueSet/audit-event-type"
  "hl7.fhir.r4.core#4.0.1"
  ("http://dicom.nema.org/resources/ontology/DCM" "110100" "Application Activity")
  ("http://dicom.nema.org/resources/ontology/DCM" "110101" "Audit Log Used")
  ("http://dicom.nema.org/resources/ontology/DCM" "110102" "Begin Transferring DICOM Instances")
  ("http://dicom.nema.org/resources/ontology/DCM" "110103" "DICOM Instances Accessed")
  ("http://dicom.nema.org/resources/ontology/DCM" "110104" "DICOM Instances Transferred")
  ("http://dicom.nema.org/resources/ontology/DCM" "110105" "DICOM Study Deleted")
  ("http://dicom.nema.org/resources/ontology/DCM" "110106" "Export")
  ("http://dicom.nema.org/resources/ontology/DCM" "110107" "Import")
  ("http://dicom.nema.org/resources/ontology/DCM" "110108" "Network Entry")
  ("http://dicom.nema.org/resources/ontology/DCM" "110109" "Order Record")
  ("http://dicom.nema.org/resources/ontology/DCM" "110110" "Patient Record")
  ("http://dicom.nema.org/resources/ontology/DCM" "110111" "Procedure Record")
  ("http://dicom.nema.org/resources/ontology/DCM" "110112" "Query")
  ("http://dicom.nema.org/resources/ontology/DCM" "110113" "Security Alert")
  ("http://dicom.nema.org/resources/ontology/DCM" "110114" "User Authentication")
  ("http://terminology.hl7.org/CodeSystem/audit-event-type" "rest" "RESTful Operation")
  ("http://terminology.hl7.org/CodeSystem/iso-21089-lifecycle" "access" "Access/View Record Lifecycle Event")
  ("http://terminology.hl7.org/CodeSystem/iso-21089-lifecycle" "hold" "Add Legal Hold Record Lifecycle Event")
  ("http://terminology.hl7.org/CodeSystem/iso-21089-lifecycle" "amend" "Amend (Update) Record Lifecycle Event")
  ("http://terminology.hl7.org/CodeSystem/iso-21089-lifecycle" "archive" "Archive Record Lifecycle Event")
  ("http://terminology.hl7.org/CodeSystem/iso-21089-lifecycle" "attest" "Attest Record Lifecycle Event")
  ("http://terminology.hl7.org/CodeSystem/iso-21089-lifecycle" "decrypt" "Decrypt Record Lifecycle Event")
  ("http://terminology.hl7.org/CodeSystem/iso-21089-lifecycle" "deidentify" "De-Identify (Anononymize) Record Lifecycle Event")
  ("http://terminology.hl7.org/CodeSystem/iso-21089-lifecycle" "deprecate" "Deprecate Record Lifecycle Event")
  ("http://terminology.hl7.org/CodeSystem/iso-21089-lifecycle" "destroy" "Destroy/Delete Record Lifecycle Event")
  ("http://terminology.hl7.org/CodeSystem/iso-21089-lifecycle" "disclose" "Disclose Record Lifecycle Event")
  ("http://terminology.hl7.org/CodeSystem/iso-21089-lifecycle" "encrypt" "Encrypt Record Lifecycle Event")
  ("http://terminology.hl7.org/CodeSystem/iso-21089-lifecycle" "extract" "Extract Record Lifecycle Event")
  ("http://terminology.hl7.org/CodeSystem/iso-21089-lifecycle" "link" "Link Record Lifecycle Event")
  ("http://terminology.hl7.org/CodeSystem/iso-21089-lifecycle" "merge" "Merge Record Lifecycle Event")
  ("http://terminology.hl7.org/CodeSystem/iso-21089-lifecycle" "originate" "Originate/Retain Record Lifecycle Event")
  ("http://terminology.hl7.org/CodeSystem/iso-21089-lifecycle" "pseudonymize" "Pseudonymize Record Lifecycle Event")
  ("http://terminology.hl7.org/CodeSystem/iso-21089-lifecycle" "reactivate" "Re-activate Record Lifecycle Event")
  ("http://terminology.hl7.org/CodeSystem/iso-21089-lifecycle" "receive" "Receive/Retain Record Lifecycle Event")
  ("http://terminology.hl7.org/CodeSystem/iso-21089-lifecycle" "reidentify" "Re-identify Record Lifecycle Event")
  ("http://terminology.hl7.org/CodeSystem/iso-21089-lifecycle" "unhold" "Remove Legal Hold Record Lifecycle Event")
  ("http://terminology.hl7.org/CodeSystem/iso-21089-lifecycle" "report" "Report (Output) Record Lifecycle Event")
  ("http://terminology.hl7.org/CodeSystem/iso-21089-lifecycle" "restore" "Restore Record Lifecycle Event")
  ("http://terminology.hl7.org/CodeSystem/iso-21089-lifecycle" "transform" "Transform/Translate Record Lifecycle Event")
  ("http://terminology.hl7.org/CodeSystem/iso-21089-lifecycle" "transmit" "Transmit Record Lifecycle Event")
  ("http://terminology.hl7.org/CodeSystem/iso-21089-lifecycle" "unlink" "Unlink Record Lifecycle Event")
  ("http://terminology.hl7.org/CodeSystem/iso-21089-lifecycle" "unmerge" "Unmerge Record Lifecycle Event")
  ("http://terminology.hl7.org/CodeSystem/iso-21089-lifecycle" "verify" "Verify Record Lifecycle Event"))
(define-code-set binding-strength
  "http://hl7.org/fhir/ValueSet/binding-strength"
  "hl7.fhir.r4.core#4.0.1"
  ("http://hl7.org/fhir/binding-strength" "required" "Required")
  ("http://hl7.org/fhir/binding-strength" "extensible" "Extensible")
  ("http://hl7.org/fhir/binding-strength" "preferred" "Preferred")
  ("http://hl7.org/fhir/binding-strength" "example" "Example"))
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
(define-code-set capability-statement-kind
  "http://hl7.org/fhir/ValueSet/capability-statement-kind"
  "hl7.fhir.r4.core#4.0.1"
  ("http://hl7.org/fhir/capability-statement-kind" "instance" "Instance")
  ("http://hl7.org/fhir/capability-statement-kind" "capability" "Capability")
  ("http://hl7.org/fhir/capability-statement-kind" "requirements" "Requirements"))
(define-code-set codesystem-content-mode
  "http://hl7.org/fhir/ValueSet/codesystem-content-mode"
  "hl7.fhir.r4.core#4.0.1"
  ("http://hl7.org/fhir/codesystem-content-mode" "not-present" "Not Present")
  ("http://hl7.org/fhir/codesystem-content-mode" "example" "Example")
  ("http://hl7.org/fhir/codesystem-content-mode" "fragment" "Fragment")
  ("http://hl7.org/fhir/codesystem-content-mode" "complete" "Complete")
  ("http://hl7.org/fhir/codesystem-content-mode" "supplement" "Supplement"))
(define-code-set compartment-type
  "http://hl7.org/fhir/ValueSet/compartment-type"
  "hl7.fhir.r4.core#4.0.1"
  ("http://hl7.org/fhir/compartment-type" "Patient" "Patient")
  ("http://hl7.org/fhir/compartment-type" "Encounter" "Encounter")
  ("http://hl7.org/fhir/compartment-type" "RelatedPerson" "RelatedPerson")
  ("http://hl7.org/fhir/compartment-type" "Practitioner" "Practitioner")
  ("http://hl7.org/fhir/compartment-type" "Device" "Device"))
(define-code-set concept-map-equivalence
  "http://hl7.org/fhir/ValueSet/concept-map-equivalence"
  "hl7.fhir.r4.core#4.0.1"
  ("http://hl7.org/fhir/concept-map-equivalence" "relatedto" "Related To")
  ("http://hl7.org/fhir/concept-map-equivalence" "equivalent" "Equivalent")
  ("http://hl7.org/fhir/concept-map-equivalence" "equal" "Equal")
  ("http://hl7.org/fhir/concept-map-equivalence" "wider" "Wider")
  ("http://hl7.org/fhir/concept-map-equivalence" "subsumes" "Subsumes")
  ("http://hl7.org/fhir/concept-map-equivalence" "narrower" "Narrower")
  ("http://hl7.org/fhir/concept-map-equivalence" "specializes" "Specializes")
  ("http://hl7.org/fhir/concept-map-equivalence" "inexact" "Inexact")
  ("http://hl7.org/fhir/concept-map-equivalence" "unmatched" "Unmatched")
  ("http://hl7.org/fhir/concept-map-equivalence" "disjoint" "Disjoint"))
(define-code-set concept-properties
  "http://hl7.org/fhir/concept-properties"
  "hl7.fhir.r4.core#4.0.1"
  ("http://hl7.org/fhir/concept-properties" "inactive" "Inactive")
  ("http://hl7.org/fhir/concept-properties" "deprecated" "Deprecated")
  ("http://hl7.org/fhir/concept-properties" "notSelectable" "Not Selectable")
  ("http://hl7.org/fhir/concept-properties" "parent" "Parent")
  ("http://hl7.org/fhir/concept-properties" "child" "Child"))
(define-code-set concept-subsumption-outcome
  "http://hl7.org/fhir/ValueSet/concept-subsumption-outcome"
  "hl7.fhir.r4.core#4.0.1"
  ("http://hl7.org/fhir/concept-subsumption-outcome" "equivalent" "Equivalent")
  ("http://hl7.org/fhir/concept-subsumption-outcome" "subsumes" "Subsumes")
  ("http://hl7.org/fhir/concept-subsumption-outcome" "subsumed-by" "Subsumed-By")
  ("http://hl7.org/fhir/concept-subsumption-outcome" "not-subsumed" "Not-Subsumed"))
(define-code-set conformance-expectation
  "http://hl7.org/fhir/ValueSet/conformance-expectation"
  "hl7.fhir.r4.core#4.0.1"
  ("http://terminology.hl7.org/CodeSystem/conformance-expectation" "SHALL" "SHALL")
  ("http://terminology.hl7.org/CodeSystem/conformance-expectation" "SHOULD" "SHOULD")
  ("http://terminology.hl7.org/CodeSystem/conformance-expectation" "MAY" "MAY")
  ("http://terminology.hl7.org/CodeSystem/conformance-expectation" "SHOULD-NOT" "SHOULD-NOT"))
(define-code-set constraint-severity
  "http://hl7.org/fhir/ValueSet/constraint-severity"
  "hl7.fhir.r4.core#4.0.1"
  ("http://hl7.org/fhir/constraint-severity" "error" "Error")
  ("http://hl7.org/fhir/constraint-severity" "warning" "Warning"))
(define-code-set contact-point-system
  "http://hl7.org/fhir/ValueSet/contact-point-system"
  "hl7.fhir.r4.core#4.0.1"
  ("http://hl7.org/fhir/contact-point-system" "phone" "Phone")
  ("http://hl7.org/fhir/contact-point-system" "fax" "Fax")
  ("http://hl7.org/fhir/contact-point-system" "email" "Email")
  ("http://hl7.org/fhir/contact-point-system" "pager" "Pager")
  ("http://hl7.org/fhir/contact-point-system" "url" "URL")
  ("http://hl7.org/fhir/contact-point-system" "sms" "SMS")
  ("http://hl7.org/fhir/contact-point-system" "other" "Other"))
(define-code-set discriminator-type
  "http://hl7.org/fhir/ValueSet/discriminator-type"
  "hl7.fhir.r4.core#4.0.1"
  ("http://hl7.org/fhir/discriminator-type" "value" "Value")
  ("http://hl7.org/fhir/discriminator-type" "exists" "Exists")
  ("http://hl7.org/fhir/discriminator-type" "pattern" "Pattern")
  ("http://hl7.org/fhir/discriminator-type" "type" "Type")
  ("http://hl7.org/fhir/discriminator-type" "profile" "Profile"))
(define-code-set document-reference-status
  "http://hl7.org/fhir/ValueSet/document-reference-status"
  "hl7.fhir.r4.core#4.0.1"
  ("http://hl7.org/fhir/document-reference-status" "current" "Current")
  ("http://hl7.org/fhir/document-reference-status" "superseded" "Superseded")
  ("http://hl7.org/fhir/document-reference-status" "entered-in-error" "Entered in Error"))
(define-code-set expression-language
  "http://hl7.org/fhir/ValueSet/expression-language"
  "hl7.fhir.r4.core#4.0.1"
  ("http://hl7.org/fhir/expression-language" "text/cql" "CQL")
  ("http://hl7.org/fhir/expression-language" "text/fhirpath" "FHIRPath")
  ("http://hl7.org/fhir/expression-language" "application/x-fhir-query" "FHIR Query"))
(define-code-set extension-context-type
  "http://hl7.org/fhir/ValueSet/extension-context-type"
  "hl7.fhir.r4.core#4.0.1"
  ("http://hl7.org/fhir/extension-context-type" "fhirpath" "FHIRPath")
  ("http://hl7.org/fhir/extension-context-type" "element" "Element ID")
  ("http://hl7.org/fhir/extension-context-type" "extension" "Extension URL"))
(define-code-set filter-operator
  "http://hl7.org/fhir/ValueSet/filter-operator"
  "hl7.fhir.r4.core#4.0.1"
  ("http://hl7.org/fhir/filter-operator" "=" "Equals")
  ("http://hl7.org/fhir/filter-operator" "is-a" "Is A (by subsumption)")
  ("http://hl7.org/fhir/filter-operator" "descendent-of" "Descendent Of (by subsumption)")
  ("http://hl7.org/fhir/filter-operator" "is-not-a" "Not (Is A) (by subsumption)")
  ("http://hl7.org/fhir/filter-operator" "regex" "Regular Expression")
  ("http://hl7.org/fhir/filter-operator" "in" "In Set")
  ("http://hl7.org/fhir/filter-operator" "not-in" "Not in Set")
  ("http://hl7.org/fhir/filter-operator" "generalizes" "Generalizes (by Subsumption)")
  ("http://hl7.org/fhir/filter-operator" "exists" "Exists"))
(define-code-set guide-page-generation
  "http://hl7.org/fhir/ValueSet/guide-page-generation"
  "hl7.fhir.r4.core#4.0.1"
  ("http://hl7.org/fhir/guide-page-generation" "html" "HTML")
  ("http://hl7.org/fhir/guide-page-generation" "markdown" "Markdown")
  ("http://hl7.org/fhir/guide-page-generation" "xml" "XML")
  ("http://hl7.org/fhir/guide-page-generation" "generated" "Generated"))
(define-code-set guide-parameter-code
  "http://hl7.org/fhir/ValueSet/guide-parameter-code"
  "hl7.fhir.r4.core#4.0.1"
  ("http://hl7.org/fhir/guide-parameter-code" "apply" "Apply Metadata Value")
  ("http://hl7.org/fhir/guide-parameter-code" "path-resource" "Resource Path")
  ("http://hl7.org/fhir/guide-parameter-code" "path-pages" "Pages Path")
  ("http://hl7.org/fhir/guide-parameter-code" "path-tx-cache" "Terminology Cache Path")
  ("http://hl7.org/fhir/guide-parameter-code" "expansion-parameter" "Expansion Profile")
  ("http://hl7.org/fhir/guide-parameter-code" "rule-broken-links" "Broken Links Rule")
  ("http://hl7.org/fhir/guide-parameter-code" "generate-xml" "Generate XML")
  ("http://hl7.org/fhir/guide-parameter-code" "generate-json" "Generate JSON")
  ("http://hl7.org/fhir/guide-parameter-code" "generate-turtle" "Generate Turtle")
  ("http://hl7.org/fhir/guide-parameter-code" "html-template" "HTML Template"))
(define-code-set http-verb
  "http://hl7.org/fhir/ValueSet/http-verb"
  "hl7.fhir.r4.core#4.0.1"
  ("http://hl7.org/fhir/http-verb" "GET" "GET")
  ("http://hl7.org/fhir/http-verb" "HEAD" "HEAD")
  ("http://hl7.org/fhir/http-verb" "POST" "POST")
  ("http://hl7.org/fhir/http-verb" "PUT" "PUT")
  ("http://hl7.org/fhir/http-verb" "DELETE" "DELETE")
  ("http://hl7.org/fhir/http-verb" "PATCH" "PATCH"))
(define-code-set identifier-type
  "http://hl7.org/fhir/ValueSet/identifier-type"
  "hl7.fhir.r4.core#4.0.1"
  ("http://terminology.hl7.org/CodeSystem/v2-0203" "DL" "Driver's license number")
  ("http://terminology.hl7.org/CodeSystem/v2-0203" "PPN" "Passport number")
  ("http://terminology.hl7.org/CodeSystem/v2-0203" "BRN" "Breed Registry Number")
  ("http://terminology.hl7.org/CodeSystem/v2-0203" "MR" "Medical record number")
  ("http://terminology.hl7.org/CodeSystem/v2-0203" "MCN" "Microchip Number")
  ("http://terminology.hl7.org/CodeSystem/v2-0203" "EN" "Employer number")
  ("http://terminology.hl7.org/CodeSystem/v2-0203" "TAX" "Tax ID number")
  ("http://terminology.hl7.org/CodeSystem/v2-0203" "NIIP" "National Insurance Payor Identifier (Payor)")
  ("http://terminology.hl7.org/CodeSystem/v2-0203" "PRN" "Provider number")
  ("http://terminology.hl7.org/CodeSystem/v2-0203" "MD" "Medical License number")
  ("http://terminology.hl7.org/CodeSystem/v2-0203" "DR" "Donor Registration Number")
  ("http://terminology.hl7.org/CodeSystem/v2-0203" "ACSN" "Accession ID")
  ("http://terminology.hl7.org/CodeSystem/v2-0203" "UDI" "Universal Device Identifier")
  ("http://terminology.hl7.org/CodeSystem/v2-0203" "SNO" "Serial Number")
  ("http://terminology.hl7.org/CodeSystem/v2-0203" "SB" "Social Beneficiary Identifier")
  ("http://terminology.hl7.org/CodeSystem/v2-0203" "PLAC" "Placer Identifier")
  ("http://terminology.hl7.org/CodeSystem/v2-0203" "FILL" "Filler Identifier")
  ("http://terminology.hl7.org/CodeSystem/v2-0203" "JHN" "Jurisdictional health number (Canada)"))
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
(define-code-set map-group-type-mode
  "http://hl7.org/fhir/ValueSet/map-group-type-mode"
  "hl7.fhir.r4.core#4.0.1"
  ("http://hl7.org/fhir/map-group-type-mode" "none" "Not a Default")
  ("http://hl7.org/fhir/map-group-type-mode" "types" "Default for Type Combination")
  ("http://hl7.org/fhir/map-group-type-mode" "type-and-types" "Default for type + combination"))
(define-code-set map-input-mode
  "http://hl7.org/fhir/ValueSet/map-input-mode"
  "hl7.fhir.r4.core#4.0.1"
  ("http://hl7.org/fhir/map-input-mode" "source" "Source Instance")
  ("http://hl7.org/fhir/map-input-mode" "target" "Target Instance"))
(define-code-set map-model-mode
  "http://hl7.org/fhir/ValueSet/map-model-mode"
  "hl7.fhir.r4.core#4.0.1"
  ("http://hl7.org/fhir/map-model-mode" "source" "Source Structure Definition")
  ("http://hl7.org/fhir/map-model-mode" "queried" "Queried Structure Definition")
  ("http://hl7.org/fhir/map-model-mode" "target" "Target Structure Definition")
  ("http://hl7.org/fhir/map-model-mode" "produced" "Produced Structure Definition"))
(define-code-set map-source-list-mode
  "http://hl7.org/fhir/ValueSet/map-source-list-mode"
  "hl7.fhir.r4.core#4.0.1"
  ("http://hl7.org/fhir/map-source-list-mode" "first" "First")
  ("http://hl7.org/fhir/map-source-list-mode" "not_first" "All but the first")
  ("http://hl7.org/fhir/map-source-list-mode" "last" "Last")
  ("http://hl7.org/fhir/map-source-list-mode" "not_last" "All but the last")
  ("http://hl7.org/fhir/map-source-list-mode" "only_one" "Enforce only one"))
(define-code-set map-target-list-mode
  "http://hl7.org/fhir/ValueSet/map-target-list-mode"
  "hl7.fhir.r4.core#4.0.1"
  ("http://hl7.org/fhir/map-target-list-mode" "first" "First")
  ("http://hl7.org/fhir/map-target-list-mode" "share" "Share")
  ("http://hl7.org/fhir/map-target-list-mode" "last" "Last")
  ("http://hl7.org/fhir/map-target-list-mode" "collate" "Collate"))
(define-code-set map-transform
  "http://hl7.org/fhir/ValueSet/map-transform"
  "hl7.fhir.r4.core#4.0.1"
  ("http://hl7.org/fhir/map-transform" "create" "create")
  ("http://hl7.org/fhir/map-transform" "copy" "copy")
  ("http://hl7.org/fhir/map-transform" "truncate" "truncate")
  ("http://hl7.org/fhir/map-transform" "escape" "escape")
  ("http://hl7.org/fhir/map-transform" "cast" "cast")
  ("http://hl7.org/fhir/map-transform" "append" "append")
  ("http://hl7.org/fhir/map-transform" "translate" "translate")
  ("http://hl7.org/fhir/map-transform" "reference" "reference")
  ("http://hl7.org/fhir/map-transform" "dateOp" "dateOp")
  ("http://hl7.org/fhir/map-transform" "uuid" "uuid")
  ("http://hl7.org/fhir/map-transform" "pointer" "pointer")
  ("http://hl7.org/fhir/map-transform" "evaluate" "evaluate")
  ("http://hl7.org/fhir/map-transform" "cc" "cc")
  ("http://hl7.org/fhir/map-transform" "c" "c")
  ("http://hl7.org/fhir/map-transform" "qty" "qty")
  ("http://hl7.org/fhir/map-transform" "id" "id")
  ("http://hl7.org/fhir/map-transform" "cp" "cp"))
(define-code-set narrative-status
  "http://hl7.org/fhir/ValueSet/narrative-status"
  "hl7.fhir.r4.core#4.0.1"
  ("http://hl7.org/fhir/narrative-status" "generated" "Generated")
  ("http://hl7.org/fhir/narrative-status" "extensions" "Extensions")
  ("http://hl7.org/fhir/narrative-status" "additional" "Additional")
  ("http://hl7.org/fhir/narrative-status" "empty" "Empty"))
(define-code-set operation-parameter-use
  "http://hl7.org/fhir/ValueSet/operation-parameter-use"
  "hl7.fhir.r4.core#4.0.1"
  ("http://hl7.org/fhir/operation-parameter-use" "in" "In")
  ("http://hl7.org/fhir/operation-parameter-use" "out" "Out"))
(define-code-set property-representation
  "http://hl7.org/fhir/ValueSet/property-representation"
  "hl7.fhir.r4.core#4.0.1"
  ("http://hl7.org/fhir/property-representation" "xmlAttr" "XML Attribute")
  ("http://hl7.org/fhir/property-representation" "xmlText" "XML Text")
  ("http://hl7.org/fhir/property-representation" "typeAttr" "Type Attribute")
  ("http://hl7.org/fhir/property-representation" "cdaText" "CDA Text Format")
  ("http://hl7.org/fhir/property-representation" "xhtml" "XHTML"))
(define-code-set provenance-activity-type
  "http://hl7.org/fhir/ValueSet/provenance-activity-type"
  "hl7.fhir.r4.core#4.0.1"
  ("http://terminology.hl7.org/CodeSystem/v3-DocumentCompletion" "LA" "legally authenticated")
  ("http://terminology.hl7.org/CodeSystem/v3-ActCode" "ANONY" "anonymize")
  ("http://terminology.hl7.org/CodeSystem/v3-ActCode" "DEID" "deidentify")
  ("http://terminology.hl7.org/CodeSystem/v3-ActCode" "MASK" "mask")
  ("http://terminology.hl7.org/CodeSystem/v3-ActCode" "LABEL" "assign security label")
  ("http://terminology.hl7.org/CodeSystem/v3-ActCode" "PSEUD" "pseudonymize")
  ("http://terminology.hl7.org/CodeSystem/v3-DataOperation" "CREATE" "create")
  ("http://terminology.hl7.org/CodeSystem/v3-DataOperation" "DELETE" "delete")
  ("http://terminology.hl7.org/CodeSystem/v3-DataOperation" "UPDATE" "revise")
  ("http://terminology.hl7.org/CodeSystem/v3-DataOperation" "APPEND" "append")
  ("http://terminology.hl7.org/CodeSystem/v3-DataOperation" "NULLIFY" "nullify")
  ("http://terminology.hl7.org/CodeSystem/v3-ParticipationType" "PART" "Participation")
  ("http://terminology.hl7.org/CodeSystem/v3-ParticipationType" "_ParticipationAncillary" "ParticipationAncillary")
  ("http://terminology.hl7.org/CodeSystem/v3-ParticipationType" "ADM" "admitter")
  ("http://terminology.hl7.org/CodeSystem/v3-ParticipationType" "ATND" "attender")
  ("http://terminology.hl7.org/CodeSystem/v3-ParticipationType" "CALLBCK" "callback contact")
  ("http://terminology.hl7.org/CodeSystem/v3-ParticipationType" "CON" "consultant")
  ("http://terminology.hl7.org/CodeSystem/v3-ParticipationType" "DIS" "discharger")
  ("http://terminology.hl7.org/CodeSystem/v3-ParticipationType" "ESC" "escort")
  ("http://terminology.hl7.org/CodeSystem/v3-ParticipationType" "REF" "referrer")
  ("http://terminology.hl7.org/CodeSystem/v3-ParticipationType" "_ParticipationInformationGenerator" "ParticipationInformationGenerator")
  ("http://terminology.hl7.org/CodeSystem/v3-ParticipationType" "AUT" "author (originator)")
  ("http://terminology.hl7.org/CodeSystem/v3-ParticipationType" "INF" "informant")
  ("http://terminology.hl7.org/CodeSystem/v3-ParticipationType" "TRANS" "Transcriber")
  ("http://terminology.hl7.org/CodeSystem/v3-ParticipationType" "ENT" "data entry person")
  ("http://terminology.hl7.org/CodeSystem/v3-ParticipationType" "WIT" "witness")
  ("http://terminology.hl7.org/CodeSystem/v3-ParticipationType" "CST" "custodian")
  ("http://terminology.hl7.org/CodeSystem/v3-ParticipationType" "DIR" "direct target")
  ("http://terminology.hl7.org/CodeSystem/v3-ParticipationType" "ALY" "analyte")
  ("http://terminology.hl7.org/CodeSystem/v3-ParticipationType" "BBY" "baby")
  ("http://terminology.hl7.org/CodeSystem/v3-ParticipationType" "CAT" "catalyst")
  ("http://terminology.hl7.org/CodeSystem/v3-ParticipationType" "CSM" "consumable")
  ("http://terminology.hl7.org/CodeSystem/v3-ParticipationType" "TPA" "therapeutic agent")
  ("http://terminology.hl7.org/CodeSystem/v3-ParticipationType" "DEV" "device")
  ("http://terminology.hl7.org/CodeSystem/v3-ParticipationType" "NRD" "non-reuseable device")
  ("http://terminology.hl7.org/CodeSystem/v3-ParticipationType" "RDV" "reusable device")
  ("http://terminology.hl7.org/CodeSystem/v3-ParticipationType" "DON" "donor")
  ("http://terminology.hl7.org/CodeSystem/v3-ParticipationType" "EXPAGNT" "ExposureAgent")
  ("http://terminology.hl7.org/CodeSystem/v3-ParticipationType" "EXPART" "ExposureParticipation")
  ("http://terminology.hl7.org/CodeSystem/v3-ParticipationType" "EXPTRGT" "ExposureTarget")
  ("http://terminology.hl7.org/CodeSystem/v3-ParticipationType" "EXSRC" "ExposureSource")
  ("http://terminology.hl7.org/CodeSystem/v3-ParticipationType" "PRD" "product")
  ("http://terminology.hl7.org/CodeSystem/v3-ParticipationType" "SBJ" "subject")
  ("http://terminology.hl7.org/CodeSystem/v3-ParticipationType" "SPC" "specimen")
  ("http://terminology.hl7.org/CodeSystem/v3-ParticipationType" "IND" "indirect target")
  ("http://terminology.hl7.org/CodeSystem/v3-ParticipationType" "BEN" "beneficiary")
  ("http://terminology.hl7.org/CodeSystem/v3-ParticipationType" "CAGNT" "causative agent")
  ("http://terminology.hl7.org/CodeSystem/v3-ParticipationType" "COV" "coverage target")
  ("http://terminology.hl7.org/CodeSystem/v3-ParticipationType" "GUAR" "guarantor party")
  ("http://terminology.hl7.org/CodeSystem/v3-ParticipationType" "HLD" "holder")
  ("http://terminology.hl7.org/CodeSystem/v3-ParticipationType" "RCT" "record target")
  ("http://terminology.hl7.org/CodeSystem/v3-ParticipationType" "RCV" "receiver")
  ("http://terminology.hl7.org/CodeSystem/v3-ParticipationType" "IRCP" "information recipient")
  ("http://terminology.hl7.org/CodeSystem/v3-ParticipationType" "NOT" "ugent notification contact")
  ("http://terminology.hl7.org/CodeSystem/v3-ParticipationType" "PRCP" "primary information recipient")
  ("http://terminology.hl7.org/CodeSystem/v3-ParticipationType" "REFB" "Referred By")
  ("http://terminology.hl7.org/CodeSystem/v3-ParticipationType" "REFT" "Referred to")
  ("http://terminology.hl7.org/CodeSystem/v3-ParticipationType" "TRC" "tracker")
  ("http://terminology.hl7.org/CodeSystem/v3-ParticipationType" "LOC" "location")
  ("http://terminology.hl7.org/CodeSystem/v3-ParticipationType" "DST" "destination")
  ("http://terminology.hl7.org/CodeSystem/v3-ParticipationType" "ELOC" "entry location")
  ("http://terminology.hl7.org/CodeSystem/v3-ParticipationType" "ORG" "origin")
  ("http://terminology.hl7.org/CodeSystem/v3-ParticipationType" "RML" "remote")
  ("http://terminology.hl7.org/CodeSystem/v3-ParticipationType" "VIA" "via")
  ("http://terminology.hl7.org/CodeSystem/v3-ParticipationType" "PRF" "performer")
  ("http://terminology.hl7.org/CodeSystem/v3-ParticipationType" "DIST" "distributor")
  ("http://terminology.hl7.org/CodeSystem/v3-ParticipationType" "PPRF" "primary performer")
  ("http://terminology.hl7.org/CodeSystem/v3-ParticipationType" "SPRF" "secondary performer")
  ("http://terminology.hl7.org/CodeSystem/v3-ParticipationType" "RESP" "responsible party")
  ("http://terminology.hl7.org/CodeSystem/v3-ParticipationType" "VRF" "verifier")
  ("http://terminology.hl7.org/CodeSystem/v3-ParticipationType" "AUTHEN" "authenticator")
  ("http://terminology.hl7.org/CodeSystem/v3-ParticipationType" "LA" "legal authenticator"))
(define-code-set provenance-agent-type
  "http://hl7.org/fhir/ValueSet/provenance-agent-type"
  "hl7.fhir.r4.core#4.0.1"
  ("http://terminology.hl7.org/CodeSystem/provenance-participant-type" "enterer" "Enterer")
  ("http://terminology.hl7.org/CodeSystem/provenance-participant-type" "performer" "Performer")
  ("http://terminology.hl7.org/CodeSystem/provenance-participant-type" "author" "Author")
  ("http://terminology.hl7.org/CodeSystem/provenance-participant-type" "verifier" "Verifier")
  ("http://terminology.hl7.org/CodeSystem/provenance-participant-type" "legal" "Legal Authenticator")
  ("http://terminology.hl7.org/CodeSystem/provenance-participant-type" "attester" "Attester")
  ("http://terminology.hl7.org/CodeSystem/provenance-participant-type" "informant" "Informant")
  ("http://terminology.hl7.org/CodeSystem/provenance-participant-type" "custodian" "Custodian")
  ("http://terminology.hl7.org/CodeSystem/provenance-participant-type" "assembler" "Assembler")
  ("http://terminology.hl7.org/CodeSystem/provenance-participant-type" "composer" "Composer"))
(define-code-set provenance-entity-role
  "http://hl7.org/fhir/ValueSet/provenance-entity-role"
  "hl7.fhir.r4.core#4.0.1"
  ("http://hl7.org/fhir/provenance-entity-role" "derivation" "Derivation")
  ("http://hl7.org/fhir/provenance-entity-role" "revision" "Revision")
  ("http://hl7.org/fhir/provenance-entity-role" "quotation" "Quotation")
  ("http://hl7.org/fhir/provenance-entity-role" "source" "Source")
  ("http://hl7.org/fhir/provenance-entity-role" "removal" "Removal"))
(define-code-set publication-status
  "http://hl7.org/fhir/ValueSet/publication-status"
  "hl7.fhir.r4.core#4.0.1"
  ("http://hl7.org/fhir/publication-status" "draft" "Draft")
  ("http://hl7.org/fhir/publication-status" "active" "Active")
  ("http://hl7.org/fhir/publication-status" "retired" "Retired")
  ("http://hl7.org/fhir/publication-status" "unknown" "Unknown"))
(define-code-set resource-slicing-rules
  "http://hl7.org/fhir/ValueSet/resource-slicing-rules"
  "hl7.fhir.r4.core#4.0.1"
  ("http://hl7.org/fhir/resource-slicing-rules" "closed" "Closed")
  ("http://hl7.org/fhir/resource-slicing-rules" "open" "Open")
  ("http://hl7.org/fhir/resource-slicing-rules" "openAtEnd" "Open at End"))
(define-code-set restful-interaction
  "http://hl7.org/fhir/restful-interaction"
  "hl7.fhir.r4.core#4.0.1"
  ("http://hl7.org/fhir/restful-interaction" "read" "read")
  ("http://hl7.org/fhir/restful-interaction" "vread" "vread")
  ("http://hl7.org/fhir/restful-interaction" "update" "update")
  ("http://hl7.org/fhir/restful-interaction" "patch" "patch")
  ("http://hl7.org/fhir/restful-interaction" "delete" "delete")
  ("http://hl7.org/fhir/restful-interaction" "history" "history")
  ("http://hl7.org/fhir/restful-interaction" "history-instance" "history-instance")
  ("http://hl7.org/fhir/restful-interaction" "history-type" "history-type")
  ("http://hl7.org/fhir/restful-interaction" "history-system" "history-system")
  ("http://hl7.org/fhir/restful-interaction" "create" "create")
  ("http://hl7.org/fhir/restful-interaction" "search" "search")
  ("http://hl7.org/fhir/restful-interaction" "search-type" "search-type")
  ("http://hl7.org/fhir/restful-interaction" "search-system" "search-system")
  ("http://hl7.org/fhir/restful-interaction" "capabilities" "capabilities")
  ("http://hl7.org/fhir/restful-interaction" "transaction" "transaction")
  ("http://hl7.org/fhir/restful-interaction" "batch" "batch")
  ("http://hl7.org/fhir/restful-interaction" "operation" "operation"))
(define-code-set restful-security-service
  "http://hl7.org/fhir/ValueSet/restful-security-service"
  "hl7.fhir.r4.core#4.0.1"
  ("http://terminology.hl7.org/CodeSystem/restful-security-service" "OAuth" "OAuth")
  ("http://terminology.hl7.org/CodeSystem/restful-security-service" "SMART-on-FHIR" "SMART-on-FHIR")
  ("http://terminology.hl7.org/CodeSystem/restful-security-service" "NTLM" "NTLM")
  ("http://terminology.hl7.org/CodeSystem/restful-security-service" "Basic" "Basic")
  ("http://terminology.hl7.org/CodeSystem/restful-security-service" "Kerberos" "Kerberos")
  ("http://terminology.hl7.org/CodeSystem/restful-security-service" "Certificates" "Certificates"))
(define-code-set search-entry-mode
  "http://hl7.org/fhir/ValueSet/search-entry-mode"
  "hl7.fhir.r4.core#4.0.1"
  ("http://hl7.org/fhir/search-entry-mode" "match" "Match")
  ("http://hl7.org/fhir/search-entry-mode" "include" "Include")
  ("http://hl7.org/fhir/search-entry-mode" "outcome" "Outcome"))
(define-code-set standards-status
  "http://hl7.org/fhir/ValueSet/standards-status"
  "hl7.fhir.r4.core#4.0.1"
  ("http://terminology.hl7.org/CodeSystem/standards-status" "draft" "Draft")
  ("http://terminology.hl7.org/CodeSystem/standards-status" "normative" "Normative")
  ("http://terminology.hl7.org/CodeSystem/standards-status" "trial-use" "Trial-Use")
  ("http://terminology.hl7.org/CodeSystem/standards-status" "informative" "Informative")
  ("http://terminology.hl7.org/CodeSystem/standards-status" "deprecated" "Deprecated")
  ("http://terminology.hl7.org/CodeSystem/standards-status" "external" "External"))
(define-code-set structure-definition-kind
  "http://hl7.org/fhir/ValueSet/structure-definition-kind"
  "hl7.fhir.r4.core#4.0.1"
  ("http://hl7.org/fhir/structure-definition-kind" "primitive-type" "Primitive Data Type")
  ("http://hl7.org/fhir/structure-definition-kind" "complex-type" "Complex Data Type")
  ("http://hl7.org/fhir/structure-definition-kind" "resource" "Resource")
  ("http://hl7.org/fhir/structure-definition-kind" "logical" "Logical"))
(define-code-set system-restful-interaction
  "http://hl7.org/fhir/ValueSet/system-restful-interaction"
  "hl7.fhir.r4.core#4.0.1"
  ("http://hl7.org/fhir/restful-interaction" "transaction" "transaction")
  ("http://hl7.org/fhir/restful-interaction" "batch" "batch")
  ("http://hl7.org/fhir/restful-interaction" "search-system" "search-system")
  ("http://hl7.org/fhir/restful-interaction" "history-system" "history-system"))
(define-code-set type-characteristics-code
  "http://hl7.org/fhir/ValueSet/type-characteristics-code"
  "hl7.fhir.uv.extensions.r4#5.3.0-ballot-tc1"
  ("http://hl7.org/fhir/type-characteristics-code" "has-target" "Has Target")
  ("http://hl7.org/fhir/type-characteristics-code" "has-range" "Has Range")
  ("http://hl7.org/fhir/type-characteristics-code" "is-continuous" "Is Continuous")
  ("http://hl7.org/fhir/type-characteristics-code" "has-length" "Has Length")
  ("http://hl7.org/fhir/type-characteristics-code" "has-size" "Has Size")
  ("http://hl7.org/fhir/type-characteristics-code" "can-bind" "Can Bind")
  ("http://hl7.org/fhir/type-characteristics-code" "has-units" "Has Units")
  ("http://hl7.org/fhir/type-characteristics-code" "do-translations" "Do Translations")
  ("http://hl7.org/fhir/type-characteristics-code" "can-be-target" "Can Be Target"))
(define-code-set type-derivation-rule
  "http://hl7.org/fhir/ValueSet/type-derivation-rule"
  "hl7.fhir.r4.core#4.0.1"
  ("http://hl7.org/fhir/type-derivation-rule" "specialization" "Specialization")
  ("http://hl7.org/fhir/type-derivation-rule" "constraint" "Constraint"))
(define-code-set type-restful-interaction
  "http://hl7.org/fhir/ValueSet/type-restful-interaction"
  "hl7.fhir.r4.core#4.0.1"
  ("http://hl7.org/fhir/restful-interaction" "read" "read")
  ("http://hl7.org/fhir/restful-interaction" "vread" "vread")
  ("http://hl7.org/fhir/restful-interaction" "update" "update")
  ("http://hl7.org/fhir/restful-interaction" "patch" "patch")
  ("http://hl7.org/fhir/restful-interaction" "delete" "delete")
  ("http://hl7.org/fhir/restful-interaction" "history-instance" "history-instance")
  ("http://hl7.org/fhir/restful-interaction" "history-type" "history-type")
  ("http://hl7.org/fhir/restful-interaction" "create" "create")
  ("http://hl7.org/fhir/restful-interaction" "search-type" "search-type"))
(define code-sets
  (list
   codes:audit-event-action
   codes:audit-event-outcome
   codes:audit-event-type
   codes:binding-strength
   codes:bundle-type
   codes:capability-statement-kind
   codes:codesystem-content-mode
   codes:compartment-type
   codes:concept-map-equivalence
   codes:concept-properties
   codes:concept-subsumption-outcome
   codes:conformance-expectation
   codes:constraint-severity
   codes:contact-point-system
   codes:discriminator-type
   codes:document-reference-status
   codes:expression-language
   codes:extension-context-type
   codes:filter-operator
   codes:guide-page-generation
   codes:guide-parameter-code
   codes:http-verb
   codes:identifier-type
   codes:issue-severity
   codes:issue-type
   codes:map-group-type-mode
   codes:map-input-mode
   codes:map-model-mode
   codes:map-source-list-mode
   codes:map-target-list-mode
   codes:map-transform
   codes:narrative-status
   codes:operation-parameter-use
   codes:property-representation
   codes:provenance-activity-type
   codes:provenance-agent-type
   codes:provenance-entity-role
   codes:publication-status
   codes:resource-slicing-rules
   codes:restful-interaction
   codes:restful-security-service
   codes:search-entry-mode
   codes:standards-status
   codes:structure-definition-kind
   codes:system-restful-interaction
   codes:type-characteristics-code
   codes:type-derivation-rule
   codes:type-restful-interaction))
