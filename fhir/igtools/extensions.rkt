#lang racket/base
;;; GENERATED — DO NOT EDIT (verified by raco fhir check).
;; hl7.fhir.uv.tools.r4#1.3.1 (and hl7.fhir.r4.core#4.0.1, hl7.fhir.uv.extensions.r4#5.3.0-ballot-tc1 for the extensions of theirs that the code written over it use).
;; An `extension-definition` for each extension the guide defines or its profiles use: its
;; name, url, the types its value takes, its parts (name types min max), where it may stand,
;; and the package it was read from (#f: a dependency that was not read; only the url is known).
(require fhir/kernel/extension-definition)
(provide extension-definitions
         ext:ig-parameter
         ext:implementationguide-resource-logical
         ext:resource-sort)
(define ext:ig-parameter
  (extension-definition "ig-parameter"
                        "http://hl7.org/fhir/tools/StructureDefinition/ig-parameter"
                        '()
                        (list
                         (extension-part "code" '("code" "string") 1 "1")
                         (extension-part "value" '("string") 1 "*"))
                        '("ImplementationGuide.definition")
                        "hl7.fhir.uv.tools.r4"))
(define ext:implementationguide-resource-logical
  (extension-definition "implementationguide-resource-logical"
                        "http://hl7.org/fhir/tools/StructureDefinition/implementationguide-resource-logical"
                        '("canonical")
                        (list)
                        '("ImplementationGuide.definition.resource")
                        "hl7.fhir.uv.tools.r4"))
(define ext:resource-sort
  (extension-definition "resource-sort"
                        "http://hl7.org/fhir/tools/StructureDefinition/resource-sort"
                        '("integer")
                        (list)
                        '("ImplementationGuide.definition.resource")
                        "hl7.fhir.uv.tools.r4"))
(define extension-definitions
  (list
   ext:ig-parameter
   ext:implementationguide-resource-logical
   ext:resource-sort))
