#lang racket/base
;;; GENERATED — DO NOT EDIT (verified by raco fhir check).
;; The codes of the value sets hl7.fhir.uv.subscriptions-backport.r4 defines or binds as required, and of those the
;; code written over it names: for each, `codes:<id>` (the set) and `(code:<id> "code")`, which
;; does not compile for a code the set lacks. Each set says the package it was read from.
(require fhir/kernel/code-set)
(provide code-sets
         codes:backport-content-value-set code:backport-content-value-set
         codes:bundle-type code:bundle-type
         codes:capability-statement-kind code:capability-statement-kind
         codes:conformance-expectation code:conformance-expectation
         codes:http-verb code:http-verb
         codes:interaction-trigger code:interaction-trigger
         codes:publication-status code:publication-status
         codes:search-entry-mode code:search-entry-mode
         codes:subscription-channel-type code:subscription-channel-type
         codes:subscription-notification-type code:subscription-notification-type
         codes:subscription-status code:subscription-status
         codes:subscriptiontopic-cr-behavior code:subscriptiontopic-cr-behavior
         codes:system-restful-interaction code:system-restful-interaction
         codes:type-restful-interaction code:type-restful-interaction)
(define-code-set backport-content-value-set
  "http://hl7.org/fhir/uv/subscriptions-backport/ValueSet/backport-content-value-set"
  "hl7.fhir.uv.subscriptions-backport.r4#1.1.0"
  ("http://hl7.org/fhir/uv/subscriptions-backport/CodeSystem/backport-content-code-system" "empty" "Empty")
  ("http://hl7.org/fhir/uv/subscriptions-backport/CodeSystem/backport-content-code-system" "id-only" "Id Only")
  ("http://hl7.org/fhir/uv/subscriptions-backport/CodeSystem/backport-content-code-system" "full-resource" "Full Resource"))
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
(define-code-set conformance-expectation
  "http://hl7.org/fhir/ValueSet/conformance-expectation"
  "hl7.fhir.r4.core#4.0.1"
  ("http://terminology.hl7.org/CodeSystem/conformance-expectation" "SHALL" "SHALL")
  ("http://terminology.hl7.org/CodeSystem/conformance-expectation" "SHOULD" "SHOULD")
  ("http://terminology.hl7.org/CodeSystem/conformance-expectation" "MAY" "MAY")
  ("http://terminology.hl7.org/CodeSystem/conformance-expectation" "SHOULD-NOT" "SHOULD-NOT"))
(define-code-set http-verb
  "http://hl7.org/fhir/ValueSet/http-verb"
  "hl7.fhir.r4.core#4.0.1"
  ("http://hl7.org/fhir/http-verb" "GET" "GET")
  ("http://hl7.org/fhir/http-verb" "HEAD" "HEAD")
  ("http://hl7.org/fhir/http-verb" "POST" "POST")
  ("http://hl7.org/fhir/http-verb" "PUT" "PUT")
  ("http://hl7.org/fhir/http-verb" "DELETE" "DELETE")
  ("http://hl7.org/fhir/http-verb" "PATCH" "PATCH"))
(define-code-set interaction-trigger
  "http://hl7.org/fhir/ValueSet/interaction-trigger"
  "hl7.fhir.r5.core#5.0.0"
  ("http://hl7.org/fhir/restful-interaction" "create" "create")
  ("http://hl7.org/fhir/restful-interaction" "update" "update")
  ("http://hl7.org/fhir/restful-interaction" "delete" "delete"))
(define-code-set publication-status
  "http://hl7.org/fhir/ValueSet/publication-status"
  "hl7.fhir.r4.core#4.0.1"
  ("http://hl7.org/fhir/publication-status" "draft" "Draft")
  ("http://hl7.org/fhir/publication-status" "active" "Active")
  ("http://hl7.org/fhir/publication-status" "retired" "Retired")
  ("http://hl7.org/fhir/publication-status" "unknown" "Unknown"))
(define-code-set search-entry-mode
  "http://hl7.org/fhir/ValueSet/search-entry-mode"
  "hl7.fhir.r4.core#4.0.1"
  ("http://hl7.org/fhir/search-entry-mode" "match" "Match")
  ("http://hl7.org/fhir/search-entry-mode" "include" "Include")
  ("http://hl7.org/fhir/search-entry-mode" "outcome" "Outcome"))
(define-code-set subscription-channel-type
  "http://hl7.org/fhir/ValueSet/subscription-channel-type"
  "hl7.fhir.r4.core#4.0.1"
  ("http://hl7.org/fhir/subscription-channel-type" "rest-hook" "Rest Hook")
  ("http://hl7.org/fhir/subscription-channel-type" "websocket" "Websocket")
  ("http://hl7.org/fhir/subscription-channel-type" "email" "Email")
  ("http://hl7.org/fhir/subscription-channel-type" "sms" "SMS")
  ("http://hl7.org/fhir/subscription-channel-type" "message" "Message"))
(define-code-set subscription-notification-type
  "http://hl7.org/fhir/ValueSet/subscription-notification-type"
  "hl7.fhir.r5.core#5.0.0"
  ("http://hl7.org/fhir/subscription-notification-type" "handshake" "Handshake")
  ("http://hl7.org/fhir/subscription-notification-type" "heartbeat" "Heartbeat")
  ("http://hl7.org/fhir/subscription-notification-type" "event-notification" "Event Notification")
  ("http://hl7.org/fhir/subscription-notification-type" "query-status" "Query Status")
  ("http://hl7.org/fhir/subscription-notification-type" "query-event" "Query Event"))
(define-code-set subscription-status
  "http://hl7.org/fhir/ValueSet/subscription-status"
  "hl7.fhir.r4.core#4.0.1"
  ("http://hl7.org/fhir/subscription-status" "requested" "Requested")
  ("http://hl7.org/fhir/subscription-status" "active" "Active")
  ("http://hl7.org/fhir/subscription-status" "error" "Error")
  ("http://hl7.org/fhir/subscription-status" "off" "Off"))
(define-code-set subscriptiontopic-cr-behavior
  "http://hl7.org/fhir/ValueSet/subscriptiontopic-cr-behavior"
  "hl7.fhir.r5.core#5.0.0"
  ("http://hl7.org/fhir/subscriptiontopic-cr-behavior" "test-passes" "Test passes")
  ("http://hl7.org/fhir/subscriptiontopic-cr-behavior" "test-fails" "Test fails"))
(define-code-set system-restful-interaction
  "http://hl7.org/fhir/ValueSet/system-restful-interaction"
  "hl7.fhir.r4.core#4.0.1"
  ("http://hl7.org/fhir/restful-interaction" "transaction" "transaction")
  ("http://hl7.org/fhir/restful-interaction" "batch" "batch")
  ("http://hl7.org/fhir/restful-interaction" "search-system" "search-system")
  ("http://hl7.org/fhir/restful-interaction" "history-system" "history-system"))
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
   codes:backport-content-value-set
   codes:bundle-type
   codes:capability-statement-kind
   codes:conformance-expectation
   codes:http-verb
   codes:interaction-trigger
   codes:publication-status
   codes:search-entry-mode
   codes:subscription-channel-type
   codes:subscription-notification-type
   codes:subscription-status
   codes:subscriptiontopic-cr-behavior
   codes:system-restful-interaction
   codes:type-restful-interaction))
