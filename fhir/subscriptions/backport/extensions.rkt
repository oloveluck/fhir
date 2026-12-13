#lang racket/base
;;; GENERATED — DO NOT EDIT (verified by raco fhir check).
;; hl7.fhir.uv.subscriptions-backport.r4#1.1.0 (and hl7.fhir.r4.core#4.0.1, hl7.fhir.uv.extensions.r4#5.3.0-ballot-tc1, hl7.fhir.r5.core#5.0.0 for the extensions of theirs that the guide's profiles of Subscription and Bundle and Parameters and CapabilityStatement use).
;; An `extension-definition` for each extension the guide defines or its profiles use: its
;; name, url, the types its value takes, its parts (name types min max), where it may stand,
;; and the package it was read from (#f: a dependency that was not read; only the url is known).
(require fhir/kernel/extension-definition)
(provide extension-definitions
         ext:backport-channel-type
         ext:backport-filter-criteria
         ext:backport-heartbeat-period
         ext:backport-max-count
         ext:backport-payload-content
         ext:backport-timeout
         ext:capabilitystatement-expectation
         ext:capabilitystatement-subscriptiontopic-canonical)
(define ext:backport-channel-type
  (extension-definition "backport-channel-type"
                        "http://hl7.org/fhir/uv/subscriptions-backport/StructureDefinition/backport-channel-type"
                        '("Coding")
                        (list)
                        '("Subscription.channel.type")
                        "hl7.fhir.uv.subscriptions-backport.r4"))
(define ext:backport-filter-criteria
  (extension-definition "backport-filter-criteria"
                        "http://hl7.org/fhir/uv/subscriptions-backport/StructureDefinition/backport-filter-criteria"
                        '("string")
                        (list)
                        '("Subscription.criteria")
                        "hl7.fhir.uv.subscriptions-backport.r4"))
(define ext:backport-heartbeat-period
  (extension-definition "backport-heartbeat-period"
                        "http://hl7.org/fhir/uv/subscriptions-backport/StructureDefinition/backport-heartbeat-period"
                        '("unsignedInt")
                        (list)
                        '("Subscription.channel")
                        "hl7.fhir.uv.subscriptions-backport.r4"))
(define ext:backport-max-count
  (extension-definition "backport-max-count"
                        "http://hl7.org/fhir/uv/subscriptions-backport/StructureDefinition/backport-max-count"
                        '("positiveInt")
                        (list)
                        '("Subscription.channel")
                        "hl7.fhir.uv.subscriptions-backport.r4"))
(define ext:backport-payload-content
  (extension-definition "backport-payload-content"
                        "http://hl7.org/fhir/uv/subscriptions-backport/StructureDefinition/backport-payload-content"
                        '("code")
                        (list)
                        '("Subscription.channel.payload")
                        "hl7.fhir.uv.subscriptions-backport.r4"))
(define ext:backport-timeout
  (extension-definition "backport-timeout"
                        "http://hl7.org/fhir/uv/subscriptions-backport/StructureDefinition/backport-timeout"
                        '("unsignedInt")
                        (list)
                        '("Subscription.channel")
                        "hl7.fhir.uv.subscriptions-backport.r4"))
(define ext:capabilitystatement-expectation
  (extension-definition "capabilitystatement-expectation"
                        "http://hl7.org/fhir/StructureDefinition/capabilitystatement-expectation"
                        '("code")
                        (list)
                        '("CapabilityStatement.rest.resource.interaction" "CapabilityStatement.rest.resource.searchParam" "CapabilityStatement.rest.searchParam" "CapabilityStatement.rest.operation" "CapabilityStatement.document" "CapabilityStatement.rest.interaction" "CapabilityStatement.rest.resource.searchInclude" "CapabilityStatement.rest.resource.searchRevInclude")
                        "hl7.fhir.r4.core"))
(define ext:capabilitystatement-subscriptiontopic-canonical
  (extension-definition "capabilitystatement-subscriptiontopic-canonical"
                        "http://hl7.org/fhir/uv/subscriptions-backport/StructureDefinition/capabilitystatement-subscriptiontopic-canonical"
                        '("canonical")
                        (list)
                        '("CapabilityStatement.rest.resource")
                        "hl7.fhir.uv.subscriptions-backport.r4"))
(define extension-definitions
  (list
   ext:backport-channel-type
   ext:backport-filter-criteria
   ext:backport-heartbeat-period
   ext:backport-max-count
   ext:backport-payload-content
   ext:backport-timeout
   ext:capabilitystatement-expectation
   ext:capabilitystatement-subscriptiontopic-canonical))
