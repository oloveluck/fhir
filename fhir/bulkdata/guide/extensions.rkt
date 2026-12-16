#lang racket/base
;;; GENERATED — DO NOT EDIT (verified by raco fhir check).
;; hl7.fhir.uv.bulkdata#2.0.0 (and hl7.fhir.r4.core#4.0.1, hl7.fhir.uv.extensions.r4#5.2.0 for the extensions of theirs that the guide's profiles of CapabilityStatement use).
;; An `extension-definition` for each extension the guide defines or its profiles use: its
;; name, url, the types its value takes, its parts (name types min max), where it may stand,
;; and the package it was read from (#f: a dependency that was not read; only the url is known).
(require fhir/kernel/extension-definition)
(provide extension-definitions
         ext:capabilitystatement-expectation)
(define ext:capabilitystatement-expectation
  (extension-definition "capabilitystatement-expectation"
                        "http://hl7.org/fhir/StructureDefinition/capabilitystatement-expectation"
                        '("code")
                        (list)
                        '("CapabilityStatement.rest.resource.interaction" "CapabilityStatement.rest.resource.searchParam" "CapabilityStatement.rest.searchParam" "CapabilityStatement.rest.operation" "CapabilityStatement.document" "CapabilityStatement.rest.interaction" "CapabilityStatement.rest.resource.searchInclude" "CapabilityStatement.rest.resource.searchRevInclude")
                        "hl7.fhir.r4.core"))
(define extension-definitions
  (list
   ext:capabilitystatement-expectation))
