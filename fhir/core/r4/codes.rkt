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
         codes:map-context-type code:map-context-type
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
         codes:restful-capability-mode code:restful-capability-mode
         codes:restful-interaction code:restful-interaction
         codes:restful-security-service code:restful-security-service
         codes:search-entry-mode code:search-entry-mode
         codes:search-param-type code:search-param-type
         codes:spdx-license code:spdx-license
         codes:standards-status code:standards-status
         codes:structure-definition-kind code:structure-definition-kind
         codes:system-restful-interaction code:system-restful-interaction
         codes:type-characteristics-code code:type-characteristics-code
         codes:type-derivation-rule code:type-derivation-rule
         codes:type-restful-interaction code:type-restful-interaction
         codes:versioning-policy code:versioning-policy)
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
(define-code-set map-context-type
  "http://hl7.org/fhir/ValueSet/map-context-type"
  "hl7.fhir.r4.core#4.0.1"
  ("http://hl7.org/fhir/map-context-type" "type" "Type")
  ("http://hl7.org/fhir/map-context-type" "variable" "Variable"))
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
(define-code-set restful-capability-mode
  "http://hl7.org/fhir/ValueSet/restful-capability-mode"
  "hl7.fhir.r4.core#4.0.1"
  ("http://hl7.org/fhir/restful-capability-mode" "client" "Client")
  ("http://hl7.org/fhir/restful-capability-mode" "server" "Server"))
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
(define-code-set search-param-type
  "http://hl7.org/fhir/ValueSet/search-param-type"
  "hl7.fhir.r4.core#4.0.1"
  ("http://hl7.org/fhir/search-param-type" "number" "Number")
  ("http://hl7.org/fhir/search-param-type" "date" "Date/DateTime")
  ("http://hl7.org/fhir/search-param-type" "string" "String")
  ("http://hl7.org/fhir/search-param-type" "token" "Token")
  ("http://hl7.org/fhir/search-param-type" "reference" "Reference")
  ("http://hl7.org/fhir/search-param-type" "composite" "Composite")
  ("http://hl7.org/fhir/search-param-type" "quantity" "Quantity")
  ("http://hl7.org/fhir/search-param-type" "uri" "URI")
  ("http://hl7.org/fhir/search-param-type" "special" "Special"))
(define-code-set spdx-license
  "http://hl7.org/fhir/ValueSet/spdx-license"
  "hl7.fhir.r4.core#4.0.1"
  ("http://hl7.org/fhir/spdx-license" "not-open-source" "Not open source")
  ("http://hl7.org/fhir/spdx-license" "0BSD" "BSD Zero Clause License")
  ("http://hl7.org/fhir/spdx-license" "AAL" "Attribution Assurance License")
  ("http://hl7.org/fhir/spdx-license" "Abstyles" "Abstyles License")
  ("http://hl7.org/fhir/spdx-license" "Adobe-2006" "Adobe Systems Incorporated Source Code License Agreement")
  ("http://hl7.org/fhir/spdx-license" "Adobe-Glyph" "Adobe Glyph List License")
  ("http://hl7.org/fhir/spdx-license" "ADSL" "Amazon Digital Services License")
  ("http://hl7.org/fhir/spdx-license" "AFL-1.1" "Academic Free License v1.1")
  ("http://hl7.org/fhir/spdx-license" "AFL-1.2" "Academic Free License v1.2")
  ("http://hl7.org/fhir/spdx-license" "AFL-2.0" "Academic Free License v2.0")
  ("http://hl7.org/fhir/spdx-license" "AFL-2.1" "Academic Free License v2.1")
  ("http://hl7.org/fhir/spdx-license" "AFL-3.0" "Academic Free License v3.0")
  ("http://hl7.org/fhir/spdx-license" "Afmparse" "Afmparse License")
  ("http://hl7.org/fhir/spdx-license" "AGPL-1.0-only" "Affero General Public License v1.0 only")
  ("http://hl7.org/fhir/spdx-license" "AGPL-1.0-or-later" "Affero General Public License v1.0 or later")
  ("http://hl7.org/fhir/spdx-license" "AGPL-3.0-only" "GNU Affero General Public License v3.0 only")
  ("http://hl7.org/fhir/spdx-license" "AGPL-3.0-or-later" "GNU Affero General Public License v3.0 or later")
  ("http://hl7.org/fhir/spdx-license" "Aladdin" "Aladdin Free Public License")
  ("http://hl7.org/fhir/spdx-license" "AMDPLPA" "AMD's plpa_map.c License")
  ("http://hl7.org/fhir/spdx-license" "AML" "Apple MIT License")
  ("http://hl7.org/fhir/spdx-license" "AMPAS" "Academy of Motion Picture Arts and Sciences BSD")
  ("http://hl7.org/fhir/spdx-license" "ANTLR-PD" "ANTLR Software Rights Notice")
  ("http://hl7.org/fhir/spdx-license" "Apache-1.0" "Apache License 1.0")
  ("http://hl7.org/fhir/spdx-license" "Apache-1.1" "Apache License 1.1")
  ("http://hl7.org/fhir/spdx-license" "Apache-2.0" "Apache License 2.0")
  ("http://hl7.org/fhir/spdx-license" "APAFML" "Adobe Postscript AFM License")
  ("http://hl7.org/fhir/spdx-license" "APL-1.0" "Adaptive Public License 1.0")
  ("http://hl7.org/fhir/spdx-license" "APSL-1.0" "Apple Public Source License 1.0")
  ("http://hl7.org/fhir/spdx-license" "APSL-1.1" "Apple Public Source License 1.1")
  ("http://hl7.org/fhir/spdx-license" "APSL-1.2" "Apple Public Source License 1.2")
  ("http://hl7.org/fhir/spdx-license" "APSL-2.0" "Apple Public Source License 2.0")
  ("http://hl7.org/fhir/spdx-license" "Artistic-1.0-cl8" "Artistic License 1.0 w/clause 8")
  ("http://hl7.org/fhir/spdx-license" "Artistic-1.0-Perl" "Artistic License 1.0 (Perl)")
  ("http://hl7.org/fhir/spdx-license" "Artistic-1.0" "Artistic License 1.0")
  ("http://hl7.org/fhir/spdx-license" "Artistic-2.0" "Artistic License 2.0")
  ("http://hl7.org/fhir/spdx-license" "Bahyph" "Bahyph License")
  ("http://hl7.org/fhir/spdx-license" "Barr" "Barr License")
  ("http://hl7.org/fhir/spdx-license" "Beerware" "Beerware License")
  ("http://hl7.org/fhir/spdx-license" "BitTorrent-1.0" "BitTorrent Open Source License v1.0")
  ("http://hl7.org/fhir/spdx-license" "BitTorrent-1.1" "BitTorrent Open Source License v1.1")
  ("http://hl7.org/fhir/spdx-license" "Borceux" "Borceux license")
  ("http://hl7.org/fhir/spdx-license" "BSD-1-Clause" "BSD 1-Clause License")
  ("http://hl7.org/fhir/spdx-license" "BSD-2-Clause-FreeBSD" "BSD 2-Clause FreeBSD License")
  ("http://hl7.org/fhir/spdx-license" "BSD-2-Clause-NetBSD" "BSD 2-Clause NetBSD License")
  ("http://hl7.org/fhir/spdx-license" "BSD-2-Clause-Patent" "BSD-2-Clause Plus Patent License")
  ("http://hl7.org/fhir/spdx-license" "BSD-2-Clause" "BSD 2-Clause \"Simplified\" License")
  ("http://hl7.org/fhir/spdx-license" "BSD-3-Clause-Attribution" "BSD with attribution")
  ("http://hl7.org/fhir/spdx-license" "BSD-3-Clause-Clear" "BSD 3-Clause Clear License")
  ("http://hl7.org/fhir/spdx-license" "BSD-3-Clause-LBNL" "Lawrence Berkeley National Labs BSD variant license")
  ("http://hl7.org/fhir/spdx-license" "BSD-3-Clause-No-Nuclear-License-2014" "BSD 3-Clause No Nuclear License 2014")
  ("http://hl7.org/fhir/spdx-license" "BSD-3-Clause-No-Nuclear-License" "BSD 3-Clause No Nuclear License")
  ("http://hl7.org/fhir/spdx-license" "BSD-3-Clause-No-Nuclear-Warranty" "BSD 3-Clause No Nuclear Warranty")
  ("http://hl7.org/fhir/spdx-license" "BSD-3-Clause" "BSD 3-Clause \"New\" or \"Revised\" License")
  ("http://hl7.org/fhir/spdx-license" "BSD-4-Clause-UC" "BSD-4-Clause (University of California-Specific)")
  ("http://hl7.org/fhir/spdx-license" "BSD-4-Clause" "BSD 4-Clause \"Original\" or \"Old\" License")
  ("http://hl7.org/fhir/spdx-license" "BSD-Protection" "BSD Protection License")
  ("http://hl7.org/fhir/spdx-license" "BSD-Source-Code" "BSD Source Code Attribution")
  ("http://hl7.org/fhir/spdx-license" "BSL-1.0" "Boost Software License 1.0")
  ("http://hl7.org/fhir/spdx-license" "bzip2-1.0.5" "bzip2 and libbzip2 License v1.0.5")
  ("http://hl7.org/fhir/spdx-license" "bzip2-1.0.6" "bzip2 and libbzip2 License v1.0.6")
  ("http://hl7.org/fhir/spdx-license" "Caldera" "Caldera License")
  ("http://hl7.org/fhir/spdx-license" "CATOSL-1.1" "Computer Associates Trusted Open Source License 1.1")
  ("http://hl7.org/fhir/spdx-license" "CC-BY-1.0" "Creative Commons Attribution 1.0 Generic")
  ("http://hl7.org/fhir/spdx-license" "CC-BY-2.0" "Creative Commons Attribution 2.0 Generic")
  ("http://hl7.org/fhir/spdx-license" "CC-BY-2.5" "Creative Commons Attribution 2.5 Generic")
  ("http://hl7.org/fhir/spdx-license" "CC-BY-3.0" "Creative Commons Attribution 3.0 Unported")
  ("http://hl7.org/fhir/spdx-license" "CC-BY-4.0" "Creative Commons Attribution 4.0 International")
  ("http://hl7.org/fhir/spdx-license" "CC-BY-NC-1.0" "Creative Commons Attribution Non Commercial 1.0 Generic")
  ("http://hl7.org/fhir/spdx-license" "CC-BY-NC-2.0" "Creative Commons Attribution Non Commercial 2.0 Generic")
  ("http://hl7.org/fhir/spdx-license" "CC-BY-NC-2.5" "Creative Commons Attribution Non Commercial 2.5 Generic")
  ("http://hl7.org/fhir/spdx-license" "CC-BY-NC-3.0" "Creative Commons Attribution Non Commercial 3.0 Unported")
  ("http://hl7.org/fhir/spdx-license" "CC-BY-NC-4.0" "Creative Commons Attribution Non Commercial 4.0 International")
  ("http://hl7.org/fhir/spdx-license" "CC-BY-NC-ND-1.0" "Creative Commons Attribution Non Commercial No Derivatives 1.0 Generic")
  ("http://hl7.org/fhir/spdx-license" "CC-BY-NC-ND-2.0" "Creative Commons Attribution Non Commercial No Derivatives 2.0 Generic")
  ("http://hl7.org/fhir/spdx-license" "CC-BY-NC-ND-2.5" "Creative Commons Attribution Non Commercial No Derivatives 2.5 Generic")
  ("http://hl7.org/fhir/spdx-license" "CC-BY-NC-ND-3.0" "Creative Commons Attribution Non Commercial No Derivatives 3.0 Unported")
  ("http://hl7.org/fhir/spdx-license" "CC-BY-NC-ND-4.0" "Creative Commons Attribution Non Commercial No Derivatives 4.0 International")
  ("http://hl7.org/fhir/spdx-license" "CC-BY-NC-SA-1.0" "Creative Commons Attribution Non Commercial Share Alike 1.0 Generic")
  ("http://hl7.org/fhir/spdx-license" "CC-BY-NC-SA-2.0" "Creative Commons Attribution Non Commercial Share Alike 2.0 Generic")
  ("http://hl7.org/fhir/spdx-license" "CC-BY-NC-SA-2.5" "Creative Commons Attribution Non Commercial Share Alike 2.5 Generic")
  ("http://hl7.org/fhir/spdx-license" "CC-BY-NC-SA-3.0" "Creative Commons Attribution Non Commercial Share Alike 3.0 Unported")
  ("http://hl7.org/fhir/spdx-license" "CC-BY-NC-SA-4.0" "Creative Commons Attribution Non Commercial Share Alike 4.0 International")
  ("http://hl7.org/fhir/spdx-license" "CC-BY-ND-1.0" "Creative Commons Attribution No Derivatives 1.0 Generic")
  ("http://hl7.org/fhir/spdx-license" "CC-BY-ND-2.0" "Creative Commons Attribution No Derivatives 2.0 Generic")
  ("http://hl7.org/fhir/spdx-license" "CC-BY-ND-2.5" "Creative Commons Attribution No Derivatives 2.5 Generic")
  ("http://hl7.org/fhir/spdx-license" "CC-BY-ND-3.0" "Creative Commons Attribution No Derivatives 3.0 Unported")
  ("http://hl7.org/fhir/spdx-license" "CC-BY-ND-4.0" "Creative Commons Attribution No Derivatives 4.0 International")
  ("http://hl7.org/fhir/spdx-license" "CC-BY-SA-1.0" "Creative Commons Attribution Share Alike 1.0 Generic")
  ("http://hl7.org/fhir/spdx-license" "CC-BY-SA-2.0" "Creative Commons Attribution Share Alike 2.0 Generic")
  ("http://hl7.org/fhir/spdx-license" "CC-BY-SA-2.5" "Creative Commons Attribution Share Alike 2.5 Generic")
  ("http://hl7.org/fhir/spdx-license" "CC-BY-SA-3.0" "Creative Commons Attribution Share Alike 3.0 Unported")
  ("http://hl7.org/fhir/spdx-license" "CC-BY-SA-4.0" "Creative Commons Attribution Share Alike 4.0 International")
  ("http://hl7.org/fhir/spdx-license" "CC0-1.0" "Creative Commons Zero v1.0 Universal")
  ("http://hl7.org/fhir/spdx-license" "CDDL-1.0" "Common Development and Distribution License 1.0")
  ("http://hl7.org/fhir/spdx-license" "CDDL-1.1" "Common Development and Distribution License 1.1")
  ("http://hl7.org/fhir/spdx-license" "CDLA-Permissive-1.0" "Community Data License Agreement Permissive 1.0")
  ("http://hl7.org/fhir/spdx-license" "CDLA-Sharing-1.0" "Community Data License Agreement Sharing 1.0")
  ("http://hl7.org/fhir/spdx-license" "CECILL-1.0" "CeCILL Free Software License Agreement v1.0")
  ("http://hl7.org/fhir/spdx-license" "CECILL-1.1" "CeCILL Free Software License Agreement v1.1")
  ("http://hl7.org/fhir/spdx-license" "CECILL-2.0" "CeCILL Free Software License Agreement v2.0")
  ("http://hl7.org/fhir/spdx-license" "CECILL-2.1" "CeCILL Free Software License Agreement v2.1")
  ("http://hl7.org/fhir/spdx-license" "CECILL-B" "CeCILL-B Free Software License Agreement")
  ("http://hl7.org/fhir/spdx-license" "CECILL-C" "CeCILL-C Free Software License Agreement")
  ("http://hl7.org/fhir/spdx-license" "ClArtistic" "Clarified Artistic License")
  ("http://hl7.org/fhir/spdx-license" "CNRI-Jython" "CNRI Jython License")
  ("http://hl7.org/fhir/spdx-license" "CNRI-Python-GPL-Compatible" "CNRI Python Open Source GPL Compatible License Agreement")
  ("http://hl7.org/fhir/spdx-license" "CNRI-Python" "CNRI Python License")
  ("http://hl7.org/fhir/spdx-license" "Condor-1.1" "Condor Public License v1.1")
  ("http://hl7.org/fhir/spdx-license" "CPAL-1.0" "Common Public Attribution License 1.0")
  ("http://hl7.org/fhir/spdx-license" "CPL-1.0" "Common Public License 1.0")
  ("http://hl7.org/fhir/spdx-license" "CPOL-1.02" "Code Project Open License 1.02")
  ("http://hl7.org/fhir/spdx-license" "Crossword" "Crossword License")
  ("http://hl7.org/fhir/spdx-license" "CrystalStacker" "CrystalStacker License")
  ("http://hl7.org/fhir/spdx-license" "CUA-OPL-1.0" "CUA Office Public License v1.0")
  ("http://hl7.org/fhir/spdx-license" "Cube" "Cube License")
  ("http://hl7.org/fhir/spdx-license" "curl" "curl License")
  ("http://hl7.org/fhir/spdx-license" "D-FSL-1.0" "Deutsche Freie Software Lizenz")
  ("http://hl7.org/fhir/spdx-license" "diffmark" "diffmark license")
  ("http://hl7.org/fhir/spdx-license" "DOC" "DOC License")
  ("http://hl7.org/fhir/spdx-license" "Dotseqn" "Dotseqn License")
  ("http://hl7.org/fhir/spdx-license" "DSDP" "DSDP License")
  ("http://hl7.org/fhir/spdx-license" "dvipdfm" "dvipdfm License")
  ("http://hl7.org/fhir/spdx-license" "ECL-1.0" "Educational Community License v1.0")
  ("http://hl7.org/fhir/spdx-license" "ECL-2.0" "Educational Community License v2.0")
  ("http://hl7.org/fhir/spdx-license" "EFL-1.0" "Eiffel Forum License v1.0")
  ("http://hl7.org/fhir/spdx-license" "EFL-2.0" "Eiffel Forum License v2.0")
  ("http://hl7.org/fhir/spdx-license" "eGenix" "eGenix.com Public License 1.1.0")
  ("http://hl7.org/fhir/spdx-license" "Entessa" "Entessa Public License v1.0")
  ("http://hl7.org/fhir/spdx-license" "EPL-1.0" "Eclipse Public License 1.0")
  ("http://hl7.org/fhir/spdx-license" "EPL-2.0" "Eclipse Public License 2.0")
  ("http://hl7.org/fhir/spdx-license" "ErlPL-1.1" "Erlang Public License v1.1")
  ("http://hl7.org/fhir/spdx-license" "EUDatagrid" "EU DataGrid Software License")
  ("http://hl7.org/fhir/spdx-license" "EUPL-1.0" "European Union Public License 1.0")
  ("http://hl7.org/fhir/spdx-license" "EUPL-1.1" "European Union Public License 1.1")
  ("http://hl7.org/fhir/spdx-license" "EUPL-1.2" "European Union Public License 1.2")
  ("http://hl7.org/fhir/spdx-license" "Eurosym" "Eurosym License")
  ("http://hl7.org/fhir/spdx-license" "Fair" "Fair License")
  ("http://hl7.org/fhir/spdx-license" "Frameworx-1.0" "Frameworx Open License 1.0")
  ("http://hl7.org/fhir/spdx-license" "FreeImage" "FreeImage Public License v1.0")
  ("http://hl7.org/fhir/spdx-license" "FSFAP" "FSF All Permissive License")
  ("http://hl7.org/fhir/spdx-license" "FSFUL" "FSF Unlimited License")
  ("http://hl7.org/fhir/spdx-license" "FSFULLR" "FSF Unlimited License (with License Retention)")
  ("http://hl7.org/fhir/spdx-license" "FTL" "Freetype Project License")
  ("http://hl7.org/fhir/spdx-license" "GFDL-1.1-only" "GNU Free Documentation License v1.1 only")
  ("http://hl7.org/fhir/spdx-license" "GFDL-1.1-or-later" "GNU Free Documentation License v1.1 or later")
  ("http://hl7.org/fhir/spdx-license" "GFDL-1.2-only" "GNU Free Documentation License v1.2 only")
  ("http://hl7.org/fhir/spdx-license" "GFDL-1.2-or-later" "GNU Free Documentation License v1.2 or later")
  ("http://hl7.org/fhir/spdx-license" "GFDL-1.3-only" "GNU Free Documentation License v1.3 only")
  ("http://hl7.org/fhir/spdx-license" "GFDL-1.3-or-later" "GNU Free Documentation License v1.3 or later")
  ("http://hl7.org/fhir/spdx-license" "Giftware" "Giftware License")
  ("http://hl7.org/fhir/spdx-license" "GL2PS" "GL2PS License")
  ("http://hl7.org/fhir/spdx-license" "Glide" "3dfx Glide License")
  ("http://hl7.org/fhir/spdx-license" "Glulxe" "Glulxe License")
  ("http://hl7.org/fhir/spdx-license" "gnuplot" "gnuplot License")
  ("http://hl7.org/fhir/spdx-license" "GPL-1.0-only" "GNU General Public License v1.0 only")
  ("http://hl7.org/fhir/spdx-license" "GPL-1.0-or-later" "GNU General Public License v1.0 or later")
  ("http://hl7.org/fhir/spdx-license" "GPL-2.0-only" "GNU General Public License v2.0 only")
  ("http://hl7.org/fhir/spdx-license" "GPL-2.0-or-later" "GNU General Public License v2.0 or later")
  ("http://hl7.org/fhir/spdx-license" "GPL-3.0-only" "GNU General Public License v3.0 only")
  ("http://hl7.org/fhir/spdx-license" "GPL-3.0-or-later" "GNU General Public License v3.0 or later")
  ("http://hl7.org/fhir/spdx-license" "gSOAP-1.3b" "gSOAP Public License v1.3b")
  ("http://hl7.org/fhir/spdx-license" "HaskellReport" "Haskell Language Report License")
  ("http://hl7.org/fhir/spdx-license" "HPND" "Historical Permission Notice and Disclaimer")
  ("http://hl7.org/fhir/spdx-license" "IBM-pibs" "IBM PowerPC Initialization and Boot Software")
  ("http://hl7.org/fhir/spdx-license" "ICU" "ICU License")
  ("http://hl7.org/fhir/spdx-license" "IJG" "Independent JPEG Group License")
  ("http://hl7.org/fhir/spdx-license" "ImageMagick" "ImageMagick License")
  ("http://hl7.org/fhir/spdx-license" "iMatix" "iMatix Standard Function Library Agreement")
  ("http://hl7.org/fhir/spdx-license" "Imlib2" "Imlib2 License")
  ("http://hl7.org/fhir/spdx-license" "Info-ZIP" "Info-ZIP License")
  ("http://hl7.org/fhir/spdx-license" "Intel-ACPI" "Intel ACPI Software License Agreement")
  ("http://hl7.org/fhir/spdx-license" "Intel" "Intel Open Source License")
  ("http://hl7.org/fhir/spdx-license" "Interbase-1.0" "Interbase Public License v1.0")
  ("http://hl7.org/fhir/spdx-license" "IPA" "IPA Font License")
  ("http://hl7.org/fhir/spdx-license" "IPL-1.0" "IBM Public License v1.0")
  ("http://hl7.org/fhir/spdx-license" "ISC" "ISC License")
  ("http://hl7.org/fhir/spdx-license" "JasPer-2.0" "JasPer License")
  ("http://hl7.org/fhir/spdx-license" "JSON" "JSON License")
  ("http://hl7.org/fhir/spdx-license" "LAL-1.2" "Licence Art Libre 1.2")
  ("http://hl7.org/fhir/spdx-license" "LAL-1.3" "Licence Art Libre 1.3")
  ("http://hl7.org/fhir/spdx-license" "Latex2e" "Latex2e License")
  ("http://hl7.org/fhir/spdx-license" "Leptonica" "Leptonica License")
  ("http://hl7.org/fhir/spdx-license" "LGPL-2.0-only" "GNU Library General Public License v2 only")
  ("http://hl7.org/fhir/spdx-license" "LGPL-2.0-or-later" "GNU Library General Public License v2 or later")
  ("http://hl7.org/fhir/spdx-license" "LGPL-2.1-only" "GNU Lesser General Public License v2.1 only")
  ("http://hl7.org/fhir/spdx-license" "LGPL-2.1-or-later" "GNU Lesser General Public License v2.1 or later")
  ("http://hl7.org/fhir/spdx-license" "LGPL-3.0-only" "GNU Lesser General Public License v3.0 only")
  ("http://hl7.org/fhir/spdx-license" "LGPL-3.0-or-later" "GNU Lesser General Public License v3.0 or later")
  ("http://hl7.org/fhir/spdx-license" "LGPLLR" "Lesser General Public License For Linguistic Resources")
  ("http://hl7.org/fhir/spdx-license" "Libpng" "libpng License")
  ("http://hl7.org/fhir/spdx-license" "libtiff" "libtiff License")
  ("http://hl7.org/fhir/spdx-license" "LiLiQ-P-1.1" "Licence Libre du Québec – Permissive version 1.1")
  ("http://hl7.org/fhir/spdx-license" "LiLiQ-R-1.1" "Licence Libre du Québec – Réciprocité version 1.1")
  ("http://hl7.org/fhir/spdx-license" "LiLiQ-Rplus-1.1" "Licence Libre du Québec – Réciprocité forte version 1.1")
  ("http://hl7.org/fhir/spdx-license" "Linux-OpenIB" "Linux Kernel Variant of OpenIB.org license")
  ("http://hl7.org/fhir/spdx-license" "LPL-1.0" "Lucent Public License Version 1.0")
  ("http://hl7.org/fhir/spdx-license" "LPL-1.02" "Lucent Public License v1.02")
  ("http://hl7.org/fhir/spdx-license" "LPPL-1.0" "LaTeX Project Public License v1.0")
  ("http://hl7.org/fhir/spdx-license" "LPPL-1.1" "LaTeX Project Public License v1.1")
  ("http://hl7.org/fhir/spdx-license" "LPPL-1.2" "LaTeX Project Public License v1.2")
  ("http://hl7.org/fhir/spdx-license" "LPPL-1.3a" "LaTeX Project Public License v1.3a")
  ("http://hl7.org/fhir/spdx-license" "LPPL-1.3c" "LaTeX Project Public License v1.3c")
  ("http://hl7.org/fhir/spdx-license" "MakeIndex" "MakeIndex License")
  ("http://hl7.org/fhir/spdx-license" "MirOS" "MirOS License")
  ("http://hl7.org/fhir/spdx-license" "MIT-0" "MIT No Attribution")
  ("http://hl7.org/fhir/spdx-license" "MIT-advertising" "Enlightenment License (e16)")
  ("http://hl7.org/fhir/spdx-license" "MIT-CMU" "CMU License")
  ("http://hl7.org/fhir/spdx-license" "MIT-enna" "enna License")
  ("http://hl7.org/fhir/spdx-license" "MIT-feh" "feh License")
  ("http://hl7.org/fhir/spdx-license" "MIT" "MIT License")
  ("http://hl7.org/fhir/spdx-license" "MITNFA" "MIT +no-false-attribs license")
  ("http://hl7.org/fhir/spdx-license" "Motosoto" "Motosoto License")
  ("http://hl7.org/fhir/spdx-license" "mpich2" "mpich2 License")
  ("http://hl7.org/fhir/spdx-license" "MPL-1.0" "Mozilla Public License 1.0")
  ("http://hl7.org/fhir/spdx-license" "MPL-1.1" "Mozilla Public License 1.1")
  ("http://hl7.org/fhir/spdx-license" "MPL-2.0-no-copyleft-exception" "Mozilla Public License 2.0 (no copyleft exception)")
  ("http://hl7.org/fhir/spdx-license" "MPL-2.0" "Mozilla Public License 2.0")
  ("http://hl7.org/fhir/spdx-license" "MS-PL" "Microsoft Public License")
  ("http://hl7.org/fhir/spdx-license" "MS-RL" "Microsoft Reciprocal License")
  ("http://hl7.org/fhir/spdx-license" "MTLL" "Matrix Template Library License")
  ("http://hl7.org/fhir/spdx-license" "Multics" "Multics License")
  ("http://hl7.org/fhir/spdx-license" "Mup" "Mup License")
  ("http://hl7.org/fhir/spdx-license" "NASA-1.3" "NASA Open Source Agreement 1.3")
  ("http://hl7.org/fhir/spdx-license" "Naumen" "Naumen Public License")
  ("http://hl7.org/fhir/spdx-license" "NBPL-1.0" "Net Boolean Public License v1")
  ("http://hl7.org/fhir/spdx-license" "NCSA" "University of Illinois/NCSA Open Source License")
  ("http://hl7.org/fhir/spdx-license" "Net-SNMP" "Net-SNMP License")
  ("http://hl7.org/fhir/spdx-license" "NetCDF" "NetCDF license")
  ("http://hl7.org/fhir/spdx-license" "Newsletr" "Newsletr License")
  ("http://hl7.org/fhir/spdx-license" "NGPL" "Nethack General Public License")
  ("http://hl7.org/fhir/spdx-license" "NLOD-1.0" "Norwegian Licence for Open Government Data")
  ("http://hl7.org/fhir/spdx-license" "NLPL" "No Limit Public License")
  ("http://hl7.org/fhir/spdx-license" "Nokia" "Nokia Open Source License")
  ("http://hl7.org/fhir/spdx-license" "NOSL" "Netizen Open Source License")
  ("http://hl7.org/fhir/spdx-license" "Noweb" "Noweb License")
  ("http://hl7.org/fhir/spdx-license" "NPL-1.0" "Netscape Public License v1.0")
  ("http://hl7.org/fhir/spdx-license" "NPL-1.1" "Netscape Public License v1.1")
  ("http://hl7.org/fhir/spdx-license" "NPOSL-3.0" "Non-Profit Open Software License 3.0")
  ("http://hl7.org/fhir/spdx-license" "NRL" "NRL License")
  ("http://hl7.org/fhir/spdx-license" "NTP" "NTP License")
  ("http://hl7.org/fhir/spdx-license" "OCCT-PL" "Open CASCADE Technology Public License")
  ("http://hl7.org/fhir/spdx-license" "OCLC-2.0" "OCLC Research Public License 2.0")
  ("http://hl7.org/fhir/spdx-license" "ODbL-1.0" "ODC Open Database License v1.0")
  ("http://hl7.org/fhir/spdx-license" "OFL-1.0" "SIL Open Font License 1.0")
  ("http://hl7.org/fhir/spdx-license" "OFL-1.1" "SIL Open Font License 1.1")
  ("http://hl7.org/fhir/spdx-license" "OGTSL" "Open Group Test Suite License")
  ("http://hl7.org/fhir/spdx-license" "OLDAP-1.1" "Open LDAP Public License v1.1")
  ("http://hl7.org/fhir/spdx-license" "OLDAP-1.2" "Open LDAP Public License v1.2")
  ("http://hl7.org/fhir/spdx-license" "OLDAP-1.3" "Open LDAP Public License v1.3")
  ("http://hl7.org/fhir/spdx-license" "OLDAP-1.4" "Open LDAP Public License v1.4")
  ("http://hl7.org/fhir/spdx-license" "OLDAP-2.0.1" "Open LDAP Public License v2.0.1")
  ("http://hl7.org/fhir/spdx-license" "OLDAP-2.0" "Open LDAP Public License v2.0 (or possibly 2.0A and 2.0B)")
  ("http://hl7.org/fhir/spdx-license" "OLDAP-2.1" "Open LDAP Public License v2.1")
  ("http://hl7.org/fhir/spdx-license" "OLDAP-2.2.1" "Open LDAP Public License v2.2.1")
  ("http://hl7.org/fhir/spdx-license" "OLDAP-2.2.2" "Open LDAP Public License 2.2.2")
  ("http://hl7.org/fhir/spdx-license" "OLDAP-2.2" "Open LDAP Public License v2.2")
  ("http://hl7.org/fhir/spdx-license" "OLDAP-2.3" "Open LDAP Public License v2.3")
  ("http://hl7.org/fhir/spdx-license" "OLDAP-2.4" "Open LDAP Public License v2.4")
  ("http://hl7.org/fhir/spdx-license" "OLDAP-2.5" "Open LDAP Public License v2.5")
  ("http://hl7.org/fhir/spdx-license" "OLDAP-2.6" "Open LDAP Public License v2.6")
  ("http://hl7.org/fhir/spdx-license" "OLDAP-2.7" "Open LDAP Public License v2.7")
  ("http://hl7.org/fhir/spdx-license" "OLDAP-2.8" "Open LDAP Public License v2.8")
  ("http://hl7.org/fhir/spdx-license" "OML" "Open Market License")
  ("http://hl7.org/fhir/spdx-license" "OpenSSL" "OpenSSL License")
  ("http://hl7.org/fhir/spdx-license" "OPL-1.0" "Open Public License v1.0")
  ("http://hl7.org/fhir/spdx-license" "OSET-PL-2.1" "OSET Public License version 2.1")
  ("http://hl7.org/fhir/spdx-license" "OSL-1.0" "Open Software License 1.0")
  ("http://hl7.org/fhir/spdx-license" "OSL-1.1" "Open Software License 1.1")
  ("http://hl7.org/fhir/spdx-license" "OSL-2.0" "Open Software License 2.0")
  ("http://hl7.org/fhir/spdx-license" "OSL-2.1" "Open Software License 2.1")
  ("http://hl7.org/fhir/spdx-license" "OSL-3.0" "Open Software License 3.0")
  ("http://hl7.org/fhir/spdx-license" "PDDL-1.0" "ODC Public Domain Dedication & License 1.0")
  ("http://hl7.org/fhir/spdx-license" "PHP-3.0" "PHP License v3.0")
  ("http://hl7.org/fhir/spdx-license" "PHP-3.01" "PHP License v3.01")
  ("http://hl7.org/fhir/spdx-license" "Plexus" "Plexus Classworlds License")
  ("http://hl7.org/fhir/spdx-license" "PostgreSQL" "PostgreSQL License")
  ("http://hl7.org/fhir/spdx-license" "psfrag" "psfrag License")
  ("http://hl7.org/fhir/spdx-license" "psutils" "psutils License")
  ("http://hl7.org/fhir/spdx-license" "Python-2.0" "Python License 2.0")
  ("http://hl7.org/fhir/spdx-license" "Qhull" "Qhull License")
  ("http://hl7.org/fhir/spdx-license" "QPL-1.0" "Q Public License 1.0")
  ("http://hl7.org/fhir/spdx-license" "Rdisc" "Rdisc License")
  ("http://hl7.org/fhir/spdx-license" "RHeCos-1.1" "Red Hat eCos Public License v1.1")
  ("http://hl7.org/fhir/spdx-license" "RPL-1.1" "Reciprocal Public License 1.1")
  ("http://hl7.org/fhir/spdx-license" "RPL-1.5" "Reciprocal Public License 1.5")
  ("http://hl7.org/fhir/spdx-license" "RPSL-1.0" "RealNetworks Public Source License v1.0")
  ("http://hl7.org/fhir/spdx-license" "RSA-MD" "RSA Message-Digest License")
  ("http://hl7.org/fhir/spdx-license" "RSCPL" "Ricoh Source Code Public License")
  ("http://hl7.org/fhir/spdx-license" "Ruby" "Ruby License")
  ("http://hl7.org/fhir/spdx-license" "SAX-PD" "Sax Public Domain Notice")
  ("http://hl7.org/fhir/spdx-license" "Saxpath" "Saxpath License")
  ("http://hl7.org/fhir/spdx-license" "SCEA" "SCEA Shared Source License")
  ("http://hl7.org/fhir/spdx-license" "Sendmail" "Sendmail License")
  ("http://hl7.org/fhir/spdx-license" "SGI-B-1.0" "SGI Free Software License B v1.0")
  ("http://hl7.org/fhir/spdx-license" "SGI-B-1.1" "SGI Free Software License B v1.1")
  ("http://hl7.org/fhir/spdx-license" "SGI-B-2.0" "SGI Free Software License B v2.0")
  ("http://hl7.org/fhir/spdx-license" "SimPL-2.0" "Simple Public License 2.0")
  ("http://hl7.org/fhir/spdx-license" "SISSL-1.2" "Sun Industry Standards Source License v1.2")
  ("http://hl7.org/fhir/spdx-license" "SISSL" "Sun Industry Standards Source License v1.1")
  ("http://hl7.org/fhir/spdx-license" "Sleepycat" "Sleepycat License")
  ("http://hl7.org/fhir/spdx-license" "SMLNJ" "Standard ML of New Jersey License")
  ("http://hl7.org/fhir/spdx-license" "SMPPL" "Secure Messaging Protocol Public License")
  ("http://hl7.org/fhir/spdx-license" "SNIA" "SNIA Public License 1.1")
  ("http://hl7.org/fhir/spdx-license" "Spencer-86" "Spencer License 86")
  ("http://hl7.org/fhir/spdx-license" "Spencer-94" "Spencer License 94")
  ("http://hl7.org/fhir/spdx-license" "Spencer-99" "Spencer License 99")
  ("http://hl7.org/fhir/spdx-license" "SPL-1.0" "Sun Public License v1.0")
  ("http://hl7.org/fhir/spdx-license" "SugarCRM-1.1.3" "SugarCRM Public License v1.1.3")
  ("http://hl7.org/fhir/spdx-license" "SWL" "Scheme Widget Library (SWL) Software License Agreement")
  ("http://hl7.org/fhir/spdx-license" "TCL" "TCL/TK License")
  ("http://hl7.org/fhir/spdx-license" "TCP-wrappers" "TCP Wrappers License")
  ("http://hl7.org/fhir/spdx-license" "TMate" "TMate Open Source License")
  ("http://hl7.org/fhir/spdx-license" "TORQUE-1.1" "TORQUE v2.5+ Software License v1.1")
  ("http://hl7.org/fhir/spdx-license" "TOSL" "Trusster Open Source License")
  ("http://hl7.org/fhir/spdx-license" "Unicode-DFS-2015" "Unicode License Agreement - Data Files and Software (2015)")
  ("http://hl7.org/fhir/spdx-license" "Unicode-DFS-2016" "Unicode License Agreement - Data Files and Software (2016)")
  ("http://hl7.org/fhir/spdx-license" "Unicode-TOU" "Unicode Terms of Use")
  ("http://hl7.org/fhir/spdx-license" "Unlicense" "The Unlicense")
  ("http://hl7.org/fhir/spdx-license" "UPL-1.0" "Universal Permissive License v1.0")
  ("http://hl7.org/fhir/spdx-license" "Vim" "Vim License")
  ("http://hl7.org/fhir/spdx-license" "VOSTROM" "VOSTROM Public License for Open Source")
  ("http://hl7.org/fhir/spdx-license" "VSL-1.0" "Vovida Software License v1.0")
  ("http://hl7.org/fhir/spdx-license" "W3C-19980720" "W3C Software Notice and License (1998-07-20)")
  ("http://hl7.org/fhir/spdx-license" "W3C-20150513" "W3C Software Notice and Document License (2015-05-13)")
  ("http://hl7.org/fhir/spdx-license" "W3C" "W3C Software Notice and License (2002-12-31)")
  ("http://hl7.org/fhir/spdx-license" "Watcom-1.0" "Sybase Open Watcom Public License 1.0")
  ("http://hl7.org/fhir/spdx-license" "Wsuipa" "Wsuipa License")
  ("http://hl7.org/fhir/spdx-license" "WTFPL" "Do What The F*ck You Want To Public License")
  ("http://hl7.org/fhir/spdx-license" "X11" "X11 License")
  ("http://hl7.org/fhir/spdx-license" "Xerox" "Xerox License")
  ("http://hl7.org/fhir/spdx-license" "XFree86-1.1" "XFree86 License 1.1")
  ("http://hl7.org/fhir/spdx-license" "xinetd" "xinetd License")
  ("http://hl7.org/fhir/spdx-license" "Xnet" "X.Net License")
  ("http://hl7.org/fhir/spdx-license" "xpp" "XPP License")
  ("http://hl7.org/fhir/spdx-license" "XSkat" "XSkat License")
  ("http://hl7.org/fhir/spdx-license" "YPL-1.0" "Yahoo! Public License v1.0")
  ("http://hl7.org/fhir/spdx-license" "YPL-1.1" "Yahoo! Public License v1.1")
  ("http://hl7.org/fhir/spdx-license" "Zed" "Zed License")
  ("http://hl7.org/fhir/spdx-license" "Zend-2.0" "Zend License v2.0")
  ("http://hl7.org/fhir/spdx-license" "Zimbra-1.3" "Zimbra Public License v1.3")
  ("http://hl7.org/fhir/spdx-license" "Zimbra-1.4" "Zimbra Public License v1.4")
  ("http://hl7.org/fhir/spdx-license" "zlib-acknowledgement" "zlib/libpng License with Acknowledgement")
  ("http://hl7.org/fhir/spdx-license" "Zlib" "zlib License")
  ("http://hl7.org/fhir/spdx-license" "ZPL-1.1" "Zope Public License 1.1")
  ("http://hl7.org/fhir/spdx-license" "ZPL-2.0" "Zope Public License 2.0")
  ("http://hl7.org/fhir/spdx-license" "ZPL-2.1" "Zope Public License 2.1"))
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
(define-code-set versioning-policy
  "http://hl7.org/fhir/ValueSet/versioning-policy"
  "hl7.fhir.r4.core#4.0.1"
  ("http://hl7.org/fhir/versioning-policy" "no-version" "No VersionId Support")
  ("http://hl7.org/fhir/versioning-policy" "versioned" "Versioned")
  ("http://hl7.org/fhir/versioning-policy" "versioned-update" "VersionId tracked fully"))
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
   codes:map-context-type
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
   codes:restful-capability-mode
   codes:restful-interaction
   codes:restful-security-service
   codes:search-entry-mode
   codes:search-param-type
   codes:spdx-license
   codes:standards-status
   codes:structure-definition-kind
   codes:system-restful-interaction
   codes:type-characteristics-code
   codes:type-derivation-rule
   codes:type-restful-interaction
   codes:versioning-policy))
