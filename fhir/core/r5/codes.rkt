#lang racket/base
;;; GENERATED — DO NOT EDIT (verified by raco fhir check).
;; The codes of the value sets hl7.fhir.r5.core defines or binds as required, and of those the
;; code written over it names: for each, `codes:<id>` (the set) and `(code:<id> "code")`, which
;; does not compile for a code the set lacks. Each set says the package it was read from.
(require fhir/kernel/code-set)
(provide code-sets
         codes:audit-event-action code:audit-event-action
         codes:audit-event-outcome code:audit-event-outcome
         codes:binding-strength code:binding-strength
         codes:bundle-type code:bundle-type
         codes:capability-statement-kind code:capability-statement-kind
         codes:codesystem-content-mode code:codesystem-content-mode
         codes:concept-map-relationship code:concept-map-relationship
         codes:concept-properties code:concept-properties
         codes:concept-subsumption-outcome code:concept-subsumption-outcome
         codes:constraint-severity code:constraint-severity
         codes:contact-point-system code:contact-point-system
         codes:discriminator-type code:discriminator-type
         codes:document-reference-status code:document-reference-status
         codes:expression-language code:expression-language
         codes:extension-context-type code:extension-context-type
         codes:filter-operator code:filter-operator
         codes:http-verb code:http-verb
         codes:issue-severity code:issue-severity
         codes:issue-type code:issue-type
         codes:map-group-type-mode code:map-group-type-mode
         codes:map-input-mode code:map-input-mode
         codes:map-model-mode code:map-model-mode
         codes:map-source-list-mode code:map-source-list-mode
         codes:map-target-list-mode code:map-target-list-mode
         codes:map-transform code:map-transform
         codes:operation-parameter-use code:operation-parameter-use
         codes:publication-status code:publication-status
         codes:resource-slicing-rules code:resource-slicing-rules
         codes:restful-interaction code:restful-interaction
         codes:search-entry-mode code:search-entry-mode
         codes:structure-definition-kind code:structure-definition-kind
         codes:system-restful-interaction code:system-restful-interaction
         codes:type-derivation-rule code:type-derivation-rule
         codes:type-restful-interaction code:type-restful-interaction)
(define-code-set audit-event-action
  "http://hl7.org/fhir/ValueSet/audit-event-action"
  "hl7.fhir.r5.core#5.0.0"
  ("http://hl7.org/fhir/audit-event-action" "C" "Create")
  ("http://hl7.org/fhir/audit-event-action" "R" "Read")
  ("http://hl7.org/fhir/audit-event-action" "U" "Update")
  ("http://hl7.org/fhir/audit-event-action" "D" "Delete")
  ("http://hl7.org/fhir/audit-event-action" "E" "Execute"))
(define-code-set audit-event-outcome
  "http://hl7.org/fhir/ValueSet/audit-event-outcome"
  "hl7.fhir.r5.core#5.0.0"
  ("http://hl7.org/fhir/issue-severity" "fatal" "Fatal")
  ("http://hl7.org/fhir/issue-severity" "error" "Error")
  ("http://hl7.org/fhir/issue-severity" "warning" "Warning")
  ("http://hl7.org/fhir/issue-severity" "information" "Information")
  ("http://hl7.org/fhir/issue-severity" "success" "Operation Successful"))
(define-code-set binding-strength
  "http://hl7.org/fhir/ValueSet/binding-strength"
  "hl7.fhir.r5.core#5.0.0"
  ("http://hl7.org/fhir/binding-strength" "required" "Required")
  ("http://hl7.org/fhir/binding-strength" "extensible" "Extensible")
  ("http://hl7.org/fhir/binding-strength" "preferred" "Preferred")
  ("http://hl7.org/fhir/binding-strength" "example" "Example"))
(define-code-set bundle-type
  "http://hl7.org/fhir/ValueSet/bundle-type"
  "hl7.fhir.r5.core#5.0.0"
  ("http://hl7.org/fhir/bundle-type" "document" "Document")
  ("http://hl7.org/fhir/bundle-type" "message" "Message")
  ("http://hl7.org/fhir/bundle-type" "transaction" "Transaction")
  ("http://hl7.org/fhir/bundle-type" "transaction-response" "Transaction Response")
  ("http://hl7.org/fhir/bundle-type" "batch" "Batch")
  ("http://hl7.org/fhir/bundle-type" "batch-response" "Batch Response")
  ("http://hl7.org/fhir/bundle-type" "history" "History List")
  ("http://hl7.org/fhir/bundle-type" "searchset" "Search Results")
  ("http://hl7.org/fhir/bundle-type" "collection" "Collection")
  ("http://hl7.org/fhir/bundle-type" "subscription-notification" "Subscription Notification"))
(define-code-set capability-statement-kind
  "http://hl7.org/fhir/ValueSet/capability-statement-kind"
  "hl7.fhir.r5.core#5.0.0"
  ("http://hl7.org/fhir/capability-statement-kind" "instance" "Instance")
  ("http://hl7.org/fhir/capability-statement-kind" "capability" "Capability")
  ("http://hl7.org/fhir/capability-statement-kind" "requirements" "Requirements"))
(define-code-set codesystem-content-mode
  "http://hl7.org/fhir/ValueSet/codesystem-content-mode"
  "hl7.fhir.r5.core#5.0.0"
  ("http://hl7.org/fhir/codesystem-content-mode" "not-present" "Not Present")
  ("http://hl7.org/fhir/codesystem-content-mode" "example" "Example")
  ("http://hl7.org/fhir/codesystem-content-mode" "fragment" "Fragment")
  ("http://hl7.org/fhir/codesystem-content-mode" "complete" "Complete")
  ("http://hl7.org/fhir/codesystem-content-mode" "supplement" "Supplement"))
(define-code-set concept-map-relationship
  "http://hl7.org/fhir/ValueSet/concept-map-relationship"
  "hl7.fhir.r5.core#5.0.0"
  ("http://hl7.org/fhir/concept-map-relationship" "related-to" "Related To")
  ("http://hl7.org/fhir/concept-map-relationship" "equivalent" "Equivalent")
  ("http://hl7.org/fhir/concept-map-relationship" "source-is-narrower-than-target" "Source Is Narrower Than Target")
  ("http://hl7.org/fhir/concept-map-relationship" "source-is-broader-than-target" "Source Is Broader Than Target")
  ("http://hl7.org/fhir/concept-map-relationship" "not-related-to" "Not Related To"))
(define-code-set concept-properties
  "http://hl7.org/fhir/concept-properties"
  "hl7.fhir.r5.core#5.0.0"
  ("http://hl7.org/fhir/concept-properties" "status" "Status")
  ("http://hl7.org/fhir/concept-properties" "inactive" "Inactive")
  ("http://hl7.org/fhir/concept-properties" "effectiveDate" "effectiveDate")
  ("http://hl7.org/fhir/concept-properties" "deprecated" "Deprecated")
  ("http://hl7.org/fhir/concept-properties" "deprecationDate" "Deprecation Date")
  ("http://hl7.org/fhir/concept-properties" "retirementDate" "Retirement Date")
  ("http://hl7.org/fhir/concept-properties" "notSelectable" "Not Selectable")
  ("http://hl7.org/fhir/concept-properties" "parent" "Parent")
  ("http://hl7.org/fhir/concept-properties" "child" "Child")
  ("http://hl7.org/fhir/concept-properties" "partOf" "Part Of")
  ("http://hl7.org/fhir/concept-properties" "synonym" "Synonym")
  ("http://hl7.org/fhir/concept-properties" "comment" "Comment")
  ("http://hl7.org/fhir/concept-properties" "itemWeight" "itemWeight"))
(define-code-set concept-subsumption-outcome
  "http://hl7.org/fhir/ValueSet/concept-subsumption-outcome"
  "hl7.fhir.r5.core#5.0.0"
  ("http://hl7.org/fhir/concept-subsumption-outcome" "equivalent" "Equivalent")
  ("http://hl7.org/fhir/concept-subsumption-outcome" "subsumes" "Subsumes")
  ("http://hl7.org/fhir/concept-subsumption-outcome" "subsumed-by" "Subsumed-By")
  ("http://hl7.org/fhir/concept-subsumption-outcome" "not-subsumed" "Not-Subsumed"))
(define-code-set constraint-severity
  "http://hl7.org/fhir/ValueSet/constraint-severity"
  "hl7.fhir.r5.core#5.0.0"
  ("http://hl7.org/fhir/constraint-severity" "error" "Error")
  ("http://hl7.org/fhir/constraint-severity" "warning" "Warning"))
(define-code-set contact-point-system
  "http://hl7.org/fhir/ValueSet/contact-point-system"
  "hl7.fhir.r5.core#5.0.0"
  ("http://hl7.org/fhir/contact-point-system" "phone" "Phone")
  ("http://hl7.org/fhir/contact-point-system" "fax" "Fax")
  ("http://hl7.org/fhir/contact-point-system" "email" "Email")
  ("http://hl7.org/fhir/contact-point-system" "pager" "Pager")
  ("http://hl7.org/fhir/contact-point-system" "url" "URL")
  ("http://hl7.org/fhir/contact-point-system" "sms" "SMS")
  ("http://hl7.org/fhir/contact-point-system" "other" "Other"))
(define-code-set discriminator-type
  "http://hl7.org/fhir/ValueSet/discriminator-type"
  "hl7.fhir.r5.core#5.0.0"
  ("http://hl7.org/fhir/discriminator-type" "value" "Value")
  ("http://hl7.org/fhir/discriminator-type" "exists" "Exists")
  ("http://hl7.org/fhir/discriminator-type" "pattern" "Pattern")
  ("http://hl7.org/fhir/discriminator-type" "type" "Type")
  ("http://hl7.org/fhir/discriminator-type" "profile" "Profile")
  ("http://hl7.org/fhir/discriminator-type" "position" "Position"))
(define-code-set document-reference-status
  "http://hl7.org/fhir/ValueSet/document-reference-status"
  "hl7.fhir.r5.core#5.0.0"
  ("http://hl7.org/fhir/document-reference-status" "current" "Current")
  ("http://hl7.org/fhir/document-reference-status" "superseded" "Superseded")
  ("http://hl7.org/fhir/document-reference-status" "entered-in-error" "Entered in Error"))
(define-code-set expression-language
  "http://hl7.org/fhir/ValueSet/expression-language"
  "hl7.fhir.r5.core#5.0.0"
  ("urn:ietf:bcp:13" "text/cql" "CQL")
  ("urn:ietf:bcp:13" "text/fhirpath" "FHIRPath")
  ("urn:ietf:bcp:13" "text/x-fhir-query" "FHIR Query")
  ("urn:ietf:bcp:13" "text/cql-identifier" "CQL Identifier")
  ("urn:ietf:bcp:13" "text/cql-expression" "CQL Expression"))
(define-code-set extension-context-type
  "http://hl7.org/fhir/ValueSet/extension-context-type"
  "hl7.fhir.r5.core#5.0.0"
  ("http://hl7.org/fhir/extension-context-type" "fhirpath" "FHIRPath")
  ("http://hl7.org/fhir/extension-context-type" "element" "Element ID")
  ("http://hl7.org/fhir/extension-context-type" "extension" "Extension URL"))
(define-code-set filter-operator
  "http://hl7.org/fhir/ValueSet/filter-operator"
  "hl7.fhir.r5.core#5.0.0"
  ("http://hl7.org/fhir/filter-operator" "=" "Equals")
  ("http://hl7.org/fhir/filter-operator" "is-a" "Is A (by subsumption)")
  ("http://hl7.org/fhir/filter-operator" "descendent-of" "Descendent Of (by subsumption)")
  ("http://hl7.org/fhir/filter-operator" "is-not-a" "Not (Is A) (by subsumption)")
  ("http://hl7.org/fhir/filter-operator" "regex" "Regular Expression")
  ("http://hl7.org/fhir/filter-operator" "in" "In Set")
  ("http://hl7.org/fhir/filter-operator" "not-in" "Not in Set")
  ("http://hl7.org/fhir/filter-operator" "generalizes" "Generalizes (by Subsumption)")
  ("http://hl7.org/fhir/filter-operator" "child-of" "Child Of")
  ("http://hl7.org/fhir/filter-operator" "descendent-leaf" "Descendent Leaf")
  ("http://hl7.org/fhir/filter-operator" "exists" "Exists"))
(define-code-set http-verb
  "http://hl7.org/fhir/ValueSet/http-verb"
  "hl7.fhir.r5.core#5.0.0"
  ("http://hl7.org/fhir/http-verb" "GET" "GET")
  ("http://hl7.org/fhir/http-verb" "HEAD" "HEAD")
  ("http://hl7.org/fhir/http-verb" "POST" "POST")
  ("http://hl7.org/fhir/http-verb" "PUT" "PUT")
  ("http://hl7.org/fhir/http-verb" "DELETE" "DELETE")
  ("http://hl7.org/fhir/http-verb" "PATCH" "PATCH"))
(define-code-set issue-severity
  "http://hl7.org/fhir/ValueSet/issue-severity"
  "hl7.fhir.r5.core#5.0.0"
  ("http://hl7.org/fhir/issue-severity" "fatal" "Fatal")
  ("http://hl7.org/fhir/issue-severity" "error" "Error")
  ("http://hl7.org/fhir/issue-severity" "warning" "Warning")
  ("http://hl7.org/fhir/issue-severity" "information" "Information")
  ("http://hl7.org/fhir/issue-severity" "success" "Operation Successful"))
(define-code-set issue-type
  "http://hl7.org/fhir/ValueSet/issue-type"
  "hl7.fhir.r5.core#5.0.0"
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
  ("http://hl7.org/fhir/issue-type" "limited-filter" "Limited Filter Application")
  ("http://hl7.org/fhir/issue-type" "transient" "Transient Issue")
  ("http://hl7.org/fhir/issue-type" "lock-error" "Lock Error")
  ("http://hl7.org/fhir/issue-type" "no-store" "No Store Available")
  ("http://hl7.org/fhir/issue-type" "exception" "Exception")
  ("http://hl7.org/fhir/issue-type" "timeout" "Timeout")
  ("http://hl7.org/fhir/issue-type" "incomplete" "Incomplete Results")
  ("http://hl7.org/fhir/issue-type" "throttled" "Throttled")
  ("http://hl7.org/fhir/issue-type" "informational" "Informational Note")
  ("http://hl7.org/fhir/issue-type" "success" "Operation Successful"))
(define-code-set map-group-type-mode
  "http://hl7.org/fhir/ValueSet/map-group-type-mode"
  "hl7.fhir.r5.core#5.0.0"
  ("http://hl7.org/fhir/map-group-type-mode" "types" "Default for Type Combination")
  ("http://hl7.org/fhir/map-group-type-mode" "type-and-types" "Default for type + combination"))
(define-code-set map-input-mode
  "http://hl7.org/fhir/ValueSet/map-input-mode"
  "hl7.fhir.r5.core#5.0.0"
  ("http://hl7.org/fhir/map-input-mode" "source" "Source Instance")
  ("http://hl7.org/fhir/map-input-mode" "target" "Target Instance"))
(define-code-set map-model-mode
  "http://hl7.org/fhir/ValueSet/map-model-mode"
  "hl7.fhir.r5.core#5.0.0"
  ("http://hl7.org/fhir/map-model-mode" "source" "Source Structure Definition")
  ("http://hl7.org/fhir/map-model-mode" "queried" "Queried Structure Definition")
  ("http://hl7.org/fhir/map-model-mode" "target" "Target Structure Definition")
  ("http://hl7.org/fhir/map-model-mode" "produced" "Produced Structure Definition"))
(define-code-set map-source-list-mode
  "http://hl7.org/fhir/ValueSet/map-source-list-mode"
  "hl7.fhir.r5.core#5.0.0"
  ("http://hl7.org/fhir/map-source-list-mode" "first" "First")
  ("http://hl7.org/fhir/map-source-list-mode" "not_first" "All but the first")
  ("http://hl7.org/fhir/map-source-list-mode" "last" "Last")
  ("http://hl7.org/fhir/map-source-list-mode" "not_last" "All but the last")
  ("http://hl7.org/fhir/map-source-list-mode" "only_one" "Enforce only one"))
(define-code-set map-target-list-mode
  "http://hl7.org/fhir/ValueSet/map-target-list-mode"
  "hl7.fhir.r5.core#5.0.0"
  ("http://hl7.org/fhir/map-target-list-mode" "first" "First")
  ("http://hl7.org/fhir/map-target-list-mode" "share" "Share")
  ("http://hl7.org/fhir/map-target-list-mode" "last" "Last")
  ("http://hl7.org/fhir/map-target-list-mode" "single" "single"))
(define-code-set map-transform
  "http://hl7.org/fhir/ValueSet/map-transform"
  "hl7.fhir.r5.core#5.0.0"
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
(define-code-set operation-parameter-use
  "http://hl7.org/fhir/ValueSet/operation-parameter-use"
  "hl7.fhir.r5.core#5.0.0"
  ("http://hl7.org/fhir/operation-parameter-use" "in" "In")
  ("http://hl7.org/fhir/operation-parameter-use" "out" "Out"))
(define-code-set publication-status
  "http://hl7.org/fhir/ValueSet/publication-status"
  "hl7.fhir.r5.core#5.0.0"
  ("http://hl7.org/fhir/publication-status" "draft" "Draft")
  ("http://hl7.org/fhir/publication-status" "active" "Active")
  ("http://hl7.org/fhir/publication-status" "retired" "Retired")
  ("http://hl7.org/fhir/publication-status" "unknown" "Unknown"))
(define-code-set resource-slicing-rules
  "http://hl7.org/fhir/ValueSet/resource-slicing-rules"
  "hl7.fhir.r5.core#5.0.0"
  ("http://hl7.org/fhir/resource-slicing-rules" "closed" "Closed")
  ("http://hl7.org/fhir/resource-slicing-rules" "open" "Open")
  ("http://hl7.org/fhir/resource-slicing-rules" "openAtEnd" "Open at End"))
(define-code-set restful-interaction
  "http://hl7.org/fhir/restful-interaction"
  "hl7.fhir.r5.core#5.0.0"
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
  ("http://hl7.org/fhir/restful-interaction" "search-compartment" "search-compartment")
  ("http://hl7.org/fhir/restful-interaction" "capabilities" "capabilities")
  ("http://hl7.org/fhir/restful-interaction" "transaction" "transaction")
  ("http://hl7.org/fhir/restful-interaction" "batch" "batch")
  ("http://hl7.org/fhir/restful-interaction" "operation" "operation"))
(define-code-set search-entry-mode
  "http://hl7.org/fhir/ValueSet/search-entry-mode"
  "hl7.fhir.r5.core#5.0.0"
  ("http://hl7.org/fhir/search-entry-mode" "match" "Match")
  ("http://hl7.org/fhir/search-entry-mode" "include" "Include")
  ("http://hl7.org/fhir/search-entry-mode" "outcome" "Outcome"))
(define-code-set structure-definition-kind
  "http://hl7.org/fhir/ValueSet/structure-definition-kind"
  "hl7.fhir.r5.core#5.0.0"
  ("http://hl7.org/fhir/structure-definition-kind" "primitive-type" "Primitive Data Type")
  ("http://hl7.org/fhir/structure-definition-kind" "complex-type" "Complex Data Type")
  ("http://hl7.org/fhir/structure-definition-kind" "resource" "Resource")
  ("http://hl7.org/fhir/structure-definition-kind" "logical" "Logical"))
(define-code-set system-restful-interaction
  "http://hl7.org/fhir/ValueSet/system-restful-interaction"
  "hl7.fhir.r5.core#5.0.0"
  ("http://hl7.org/fhir/restful-interaction" "transaction" "transaction")
  ("http://hl7.org/fhir/restful-interaction" "batch" "batch")
  ("http://hl7.org/fhir/restful-interaction" "search-system" "search-system")
  ("http://hl7.org/fhir/restful-interaction" "history-system" "history-system"))
(define-code-set type-derivation-rule
  "http://hl7.org/fhir/ValueSet/type-derivation-rule"
  "hl7.fhir.r5.core#5.0.0"
  ("http://hl7.org/fhir/type-derivation-rule" "specialization" "Specialization")
  ("http://hl7.org/fhir/type-derivation-rule" "constraint" "Constraint"))
(define-code-set type-restful-interaction
  "http://hl7.org/fhir/ValueSet/type-restful-interaction"
  "hl7.fhir.r5.core#5.0.0"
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
   codes:binding-strength
   codes:bundle-type
   codes:capability-statement-kind
   codes:codesystem-content-mode
   codes:concept-map-relationship
   codes:concept-properties
   codes:concept-subsumption-outcome
   codes:constraint-severity
   codes:contact-point-system
   codes:discriminator-type
   codes:document-reference-status
   codes:expression-language
   codes:extension-context-type
   codes:filter-operator
   codes:http-verb
   codes:issue-severity
   codes:issue-type
   codes:map-group-type-mode
   codes:map-input-mode
   codes:map-model-mode
   codes:map-source-list-mode
   codes:map-target-list-mode
   codes:map-transform
   codes:operation-parameter-use
   codes:publication-status
   codes:resource-slicing-rules
   codes:restful-interaction
   codes:search-entry-mode
   codes:structure-definition-kind
   codes:system-restful-interaction
   codes:type-derivation-rule
   codes:type-restful-interaction))
