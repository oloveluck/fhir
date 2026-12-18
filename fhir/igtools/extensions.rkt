#lang racket/base
;;; GENERATED — DO NOT EDIT (verified by raco fhir check).
;; hl7.fhir.uv.tools.r4#1.3.1 (and hl7.fhir.r4.core#4.0.1, hl7.fhir.uv.extensions.r4#5.3.0-ballot-tc1 for the extensions of theirs that the code written over it use).
;; An `extension-definition` for each extension the guide defines or its profiles use: its
;; name, url, the types its value takes, its parts (name types min max), where it may stand,
;; and the package it was read from (#f: a dependency that was not read; only the url is known).
(require fhir/kernel/extension-definition)
(provide extension-definitions
         ext:additional-binding
         ext:binding-definition
         ext:elementdefinition-suppress
         ext:ig-internal-dependency
         ext:ig-parameter
         ext:implementationguide-dependency-comment
         ext:implementationguide-resource-logical
         ext:implied-type-slice
         ext:inherit-obligations
         ext:logical-target
         ext:mapping-reference
         ext:no-binding
         ext:obligation
         ext:obligation-profile
         ext:resource-sort
         ext:snapshot-base-version
         ext:snapshot-source
         ext:structuredefinition-compliesWithProfile
         ext:structuredefinition-conformance-derivedFrom
         ext:structuredefinition-fmm
         ext:structuredefinition-imposeProfile
         ext:type-profile-constraints
         ext:view-hint
         ext:web-source)
(define ext:additional-binding
  (extension-definition "additional-binding"
                        "http://hl7.org/fhir/tools/StructureDefinition/additional-binding"
                        '()
                        (list
                         (extension-part "key" '("id") 0 "1")
                         (extension-part "purpose" '("code") 1 "1")
                         (extension-part "valueSet" '("canonical") 1 "1")
                         (extension-part "documentation" '("markdown") 0 "1")
                         (extension-part "shortDoco" '("string") 0 "1")
                         (extension-part "usage" '("UsageContext") 0 "*")
                         (extension-part "any" '("boolean") 0 "1"))
                        '("ElementDefinition.binding" "CodeSystem.property")
                        "hl7.fhir.uv.tools.r4"))
(define ext:binding-definition
  (extension-definition "binding-definition"
                        "http://hl7.org/fhir/tools/StructureDefinition/binding-definition"
                        '("markdown")
                        (list)
                        '("ElementDefinition.binding")
                        "hl7.fhir.uv.tools.r4"))
(define ext:elementdefinition-suppress
  (extension-definition "elementdefinition-suppress"
                        "http://hl7.org/fhir/StructureDefinition/elementdefinition-suppress"
                        '("boolean")
                        (list)
                        '("ElementDefinition.comment" "ElementDefinition.requirements" "ElementDefinition.alias" "ElementDefinition.example" "ElementDefinition.mapping" "ElementDefinition.label" "ElementDefinition.code")
                        "hl7.fhir.uv.extensions.r4"))
(define ext:ig-internal-dependency
  (extension-definition "ig-internal-dependency"
                        "http://hl7.org/fhir/tools/StructureDefinition/ig-internal-dependency"
                        '("code")
                        (list)
                        '("ImplementationGuide.definition")
                        "hl7.fhir.uv.tools.r4"))
(define ext:ig-parameter
  (extension-definition "ig-parameter"
                        "http://hl7.org/fhir/tools/StructureDefinition/ig-parameter"
                        '()
                        (list
                         (extension-part "code" '("code" "string") 1 "1")
                         (extension-part "value" '("string") 1 "*"))
                        '("ImplementationGuide.definition")
                        "hl7.fhir.uv.tools.r4"))
(define ext:implementationguide-dependency-comment
  (extension-definition "implementationguide-dependency-comment"
                        "http://hl7.org/fhir/tools/StructureDefinition/implementationguide-dependency-comment"
                        '("markdown")
                        (list)
                        '("ImplementationGuide.dependsOn")
                        "hl7.fhir.uv.tools.r4"))
(define ext:implementationguide-resource-logical
  (extension-definition "implementationguide-resource-logical"
                        "http://hl7.org/fhir/tools/StructureDefinition/implementationguide-resource-logical"
                        '("canonical")
                        (list)
                        '("ImplementationGuide.definition.resource")
                        "hl7.fhir.uv.tools.r4"))
(define ext:implied-type-slice
  (extension-definition "implied-type-slice"
                        "http://hl7.org/fhir/tools/StructureDefinition/implied-type-slice"
                        '("boolean")
                        (list)
                        '("ElementDefinition")
                        "hl7.fhir.uv.tools.r4"))
(define ext:inherit-obligations
  (extension-definition "inherit-obligations"
                        "http://hl7.org/fhir/StructureDefinition/inherit-obligations"
                        '("canonical")
                        (list)
                        '("StructureDefinition")
                        "hl7.fhir.uv.extensions.r4"))
(define ext:logical-target
  (extension-definition "logical-target"
                        "http://hl7.org/fhir/tools/StructureDefinition/logical-target"
                        '("boolean")
                        (list)
                        '("StructureDefinition")
                        "hl7.fhir.uv.tools.r4"))
(define ext:mapping-reference
  (extension-definition "mapping-reference"
                        "http://hl7.org/fhir/tools/StructureDefinition/mapping-reference"
                        '("url")
                        (list)
                        '("StructureDefinition.mapping")
                        "hl7.fhir.uv.tools.r4"))
(define ext:no-binding
  (extension-definition "no-binding"
                        "http://hl7.org/fhir/tools/StructureDefinition/no-binding"
                        '("boolean")
                        (list)
                        '("ElementDefinition" "ElementDefinition.type")
                        "hl7.fhir.uv.tools.r4"))
(define ext:obligation
  (extension-definition "obligation"
                        "http://hl7.org/fhir/StructureDefinition/obligation"
                        '()
                        (list
                         (extension-part "name" '("string") 0 "1")
                         (extension-part "code" '("code") 1 "*")
                         (extension-part "elementId" '("string") 0 "*")
                         (extension-part "actor" '("canonical") 0 "*")
                         (extension-part "documentation" '("markdown") 0 "1")
                         (extension-part "usage" '("UsageContext") 0 "*")
                         (extension-part "filter" '("string") 0 "1")
                         (extension-part "filterDocumentation" '("string") 0 "1")
                         (extension-part "applicable-number" '("positiveInt") 0 "1")
                         (extension-part "process" '("canonical" "uri") 0 "*"))
                        '("ElementDefinition" "StructureDefinition" "ElementDefinition.type")
                        "hl7.fhir.uv.extensions.r4"))
(define ext:obligation-profile
  (extension-definition "obligation-profile"
                        "http://hl7.org/fhir/tools/StructureDefinition/obligation-profile"
                        '("boolean")
                        (list)
                        '("StructureDefinition")
                        "hl7.fhir.uv.tools.r4"))
(define ext:resource-sort
  (extension-definition "resource-sort"
                        "http://hl7.org/fhir/tools/StructureDefinition/resource-sort"
                        '("integer")
                        (list)
                        '("ImplementationGuide.definition.resource")
                        "hl7.fhir.uv.tools.r4"))
(define ext:snapshot-base-version
  (extension-definition "snapshot-base-version"
                        "http://hl7.org/fhir/tools/StructureDefinition/snapshot-base-version"
                        '("string")
                        (list)
                        '("StructureDefinition.snapshot")
                        "hl7.fhir.uv.tools.r4"))
(define ext:snapshot-source
  (extension-definition "snapshot-source"
                        "http://hl7.org/fhir/tools/StructureDefinition/snapshot-source"
                        '("canonical")
                        (list)
                        '("Extension" "Extension.value")
                        "hl7.fhir.uv.tools.r4"))
(define ext:structuredefinition-compliesWithProfile
  (extension-definition "structuredefinition-compliesWithProfile"
                        "http://hl7.org/fhir/StructureDefinition/structuredefinition-compliesWithProfile"
                        '("canonical")
                        (list)
                        '("StructureDefinition")
                        "hl7.fhir.uv.extensions.r4"))
(define ext:structuredefinition-conformance-derivedFrom
  (extension-definition "structuredefinition-conformance-derivedFrom"
                        "http://hl7.org/fhir/StructureDefinition/structuredefinition-conformance-derivedFrom"
                        '("canonical")
                        (list)
                        '("extension('http://hl7.org/fhir/StructureDefinition/structuredefinition-fmm').value" "extension('http://hl7.org/fhir/StructureDefinition/structuredefinition-standards-status').value")
                        "hl7.fhir.uv.extensions.r4"))
(define ext:structuredefinition-fmm
  (extension-definition "structuredefinition-fmm"
                        "http://hl7.org/fhir/StructureDefinition/structuredefinition-fmm"
                        '("integer")
                        (list)
                        '("Element")
                        "hl7.fhir.r4.core"))
(define ext:structuredefinition-imposeProfile
  (extension-definition "structuredefinition-imposeProfile"
                        "http://hl7.org/fhir/StructureDefinition/structuredefinition-imposeProfile"
                        '("canonical")
                        (list)
                        '("StructureDefinition")
                        "hl7.fhir.uv.extensions.r4"))
(define ext:type-profile-constraints
  (extension-definition "type-profile-constraints"
                        "http://hl7.org/fhir/tools/StructureDefinition/type-profile-constraints"
                        '("code")
                        (list)
                        '("ElementDefinition.type.profile")
                        "hl7.fhir.uv.tools.r4"))
(define ext:view-hint
  (extension-definition "view-hint"
                        "http://hl7.org/fhir/tools/StructureDefinition/view-hint"
                        '()
                        (list
                         (extension-part "name" '("code") 0 "1")
                         (extension-part "value" '("code" "integer" "string") 0 "1"))
                        '("StructureDefinition" "ElementDefinition" "ElementDefinition.type")
                        "hl7.fhir.uv.tools.r4"))
(define ext:web-source
  (extension-definition "web-source"
                        "http://hl7.org/fhir/StructureDefinition/web-source"
                        '("url")
                        (list)
                        '("CanonicalResource")
                        "hl7.fhir.uv.extensions.r4"))
(define extension-definitions
  (list
   ext:additional-binding
   ext:binding-definition
   ext:elementdefinition-suppress
   ext:ig-internal-dependency
   ext:ig-parameter
   ext:implementationguide-dependency-comment
   ext:implementationguide-resource-logical
   ext:implied-type-slice
   ext:inherit-obligations
   ext:logical-target
   ext:mapping-reference
   ext:no-binding
   ext:obligation
   ext:obligation-profile
   ext:resource-sort
   ext:snapshot-base-version
   ext:snapshot-source
   ext:structuredefinition-compliesWithProfile
   ext:structuredefinition-conformance-derivedFrom
   ext:structuredefinition-fmm
   ext:structuredefinition-imposeProfile
   ext:type-profile-constraints
   ext:view-hint
   ext:web-source))
