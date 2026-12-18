#lang racket/base
;;; GENERATED — DO NOT EDIT (verified by raco fhir check).
;; hl7.fhir.r4.core#4.0.1 (and hl7.fhir.uv.extensions.r4#5.3.0-ballot-tc1 for the extensions of theirs that the code written over it use).
;; An `extension-definition` for each extension the guide defines or its profiles use: its
;; name, url, the types its value takes, its parts (name types min max), where it may stand,
;; and the package it was read from (#f: a dependency that was not read; only the url is known).
(require fhir/kernel/extension-definition)
(provide extension-definitions
         ext:codesystem-use-markdown
         ext:cqf-expansionParameters
         ext:data-absent-reason
         ext:elementdefinition-allowedUnits
         ext:elementdefinition-bestpractice
         ext:elementdefinition-bindingName
         ext:elementdefinition-graphConstraint
         ext:elementdefinition-isCommonBinding
         ext:elementdefinition-maxValueSet
         ext:elementdefinition-minValueSet
         ext:elementdefinition-type-must-support
         ext:iso21090-nullFlavor
         ext:maxValue
         ext:minValue
         ext:obligation
         ext:obligation-profile-flag
         ext:structuredefinition-category
         ext:structuredefinition-display-hint
         ext:structuredefinition-explicit-type-name
         ext:structuredefinition-fhir-type
         ext:structuredefinition-normative-version
         ext:structuredefinition-security-category
         ext:structuredefinition-standards-status
         ext:structuredefinition-standards-status-reason
         ext:structuredefinition-summary
         ext:structuredefinition-type-characteristics
         ext:structuredefinition-wg
         ext:translation
         ext:valueset-concept-comments
         ext:valueset-concept-definition
         ext:valueset-expand-group
         ext:valueset-expand-rules
         ext:valueset-expansion-parameter
         ext:valueset-supplement
         ext:valueset-toocostly
         ext:valueset-unclosed)
(define ext:codesystem-use-markdown
  (extension-definition "codesystem-use-markdown"
                        "http://hl7.org/fhir/StructureDefinition/codesystem-use-markdown"
                        '("boolean")
                        (list)
                        '("CodeSystem")
                        "hl7.fhir.uv.extensions.r4"))
(define ext:cqf-expansionParameters
  (extension-definition "cqf-expansionParameters"
                        "http://hl7.org/fhir/StructureDefinition/cqf-expansionParameters"
                        '("Reference")
                        (list)
                        '("Library" "ImplementationGuide")
                        "hl7.fhir.uv.extensions.r4"))
(define ext:data-absent-reason
  (extension-definition "data-absent-reason"
                        "http://hl7.org/fhir/StructureDefinition/data-absent-reason"
                        '("code")
                        (list)
                        '("Element")
                        "hl7.fhir.r4.core"))
(define ext:elementdefinition-allowedUnits
  (extension-definition "elementdefinition-allowedUnits"
                        "http://hl7.org/fhir/StructureDefinition/elementdefinition-allowedUnits"
                        '("CodeableConcept" "canonical")
                        (list)
                        '("ElementDefinition")
                        "hl7.fhir.r4.core"))
(define ext:elementdefinition-bestpractice
  (extension-definition "elementdefinition-bestpractice"
                        "http://hl7.org/fhir/StructureDefinition/elementdefinition-bestpractice"
                        '("CodeableConcept" "boolean")
                        (list)
                        '("ElementDefinition.constraint")
                        "hl7.fhir.r4.core"))
(define ext:elementdefinition-bindingName
  (extension-definition "elementdefinition-bindingName"
                        "http://hl7.org/fhir/StructureDefinition/elementdefinition-bindingName"
                        '("string")
                        (list)
                        '("ElementDefinition.binding")
                        "hl7.fhir.r4.core"))
(define ext:elementdefinition-graphConstraint
  (extension-definition "elementdefinition-graphConstraint"
                        "http://hl7.org/fhir/StructureDefinition/elementdefinition-graphConstraint"
                        '("canonical")
                        (list)
                        '("ElementDefinition.type.targetProfile")
                        "hl7.fhir.uv.extensions.r4"))
(define ext:elementdefinition-isCommonBinding
  (extension-definition "elementdefinition-isCommonBinding"
                        "http://hl7.org/fhir/StructureDefinition/elementdefinition-isCommonBinding"
                        '("boolean")
                        (list)
                        '("ElementDefinition.binding")
                        "hl7.fhir.r4.core"))
(define ext:elementdefinition-maxValueSet
  (extension-definition "elementdefinition-maxValueSet"
                        "http://hl7.org/fhir/StructureDefinition/elementdefinition-maxValueSet"
                        '("canonical" "uri")
                        (list)
                        '("ElementDefinition.binding")
                        "hl7.fhir.r4.core"))
(define ext:elementdefinition-minValueSet
  (extension-definition "elementdefinition-minValueSet"
                        "http://hl7.org/fhir/StructureDefinition/elementdefinition-minValueSet"
                        '("canonical" "uri")
                        (list)
                        '("ElementDefinition.binding")
                        "hl7.fhir.r4.core"))
(define ext:elementdefinition-type-must-support
  (extension-definition "elementdefinition-type-must-support"
                        "http://hl7.org/fhir/StructureDefinition/elementdefinition-type-must-support"
                        '("boolean")
                        (list)
                        '("ElementDefinition.type" "ElementDefinition.type.profile" "ElementDefinition.type.targetProfile")
                        "hl7.fhir.uv.extensions.r4"))
(define ext:iso21090-nullFlavor
  (extension-definition "iso21090-nullFlavor"
                        "http://hl7.org/fhir/StructureDefinition/iso21090-nullFlavor"
                        '("code")
                        (list)
                        '("Element")
                        "hl7.fhir.r4.core"))
(define ext:maxValue
  (extension-definition "maxValue"
                        "http://hl7.org/fhir/StructureDefinition/maxValue"
                        '("date" "dateTime" "decimal" "instant" "integer" "time")
                        (list)
                        '("Questionnaire.item")
                        "hl7.fhir.r4.core"))
(define ext:minValue
  (extension-definition "minValue"
                        "http://hl7.org/fhir/StructureDefinition/minValue"
                        '("date" "dateTime" "decimal" "integer" "time")
                        (list)
                        '("Questionnaire.item")
                        "hl7.fhir.r4.core"))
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
(define ext:obligation-profile-flag
  (extension-definition "obligation-profile-flag"
                        "http://hl7.org/fhir/StructureDefinition/obligation-profile-flag"
                        '("boolean")
                        (list)
                        '("StructureDefinition")
                        "hl7.fhir.uv.extensions.r4"))
(define ext:structuredefinition-category
  (extension-definition "structuredefinition-category"
                        "http://hl7.org/fhir/StructureDefinition/structuredefinition-category"
                        '("string")
                        (list)
                        '("StructureDefinition")
                        "hl7.fhir.r4.core"))
(define ext:structuredefinition-display-hint
  (extension-definition "structuredefinition-display-hint"
                        "http://hl7.org/fhir/StructureDefinition/structuredefinition-display-hint"
                        '("string")
                        (list)
                        '("ElementDefinition")
                        "hl7.fhir.r4.core"))
(define ext:structuredefinition-explicit-type-name
  (extension-definition "structuredefinition-explicit-type-name"
                        "http://hl7.org/fhir/StructureDefinition/structuredefinition-explicit-type-name"
                        '("string")
                        (list)
                        '("ElementDefinition")
                        "hl7.fhir.r4.core"))
(define ext:structuredefinition-fhir-type
  (extension-definition "structuredefinition-fhir-type"
                        "http://hl7.org/fhir/StructureDefinition/structuredefinition-fhir-type"
                        '("url")
                        (list)
                        '("ElementDefinition.type.code")
                        "hl7.fhir.r4.core"))
(define ext:structuredefinition-normative-version
  (extension-definition "structuredefinition-normative-version"
                        "http://hl7.org/fhir/StructureDefinition/structuredefinition-normative-version"
                        '("code")
                        (list)
                        '("StructureDefinition")
                        "hl7.fhir.r4.core"))
(define ext:structuredefinition-security-category
  (extension-definition "structuredefinition-security-category"
                        "http://hl7.org/fhir/StructureDefinition/structuredefinition-security-category"
                        '("code")
                        (list)
                        '("StructureDefinition")
                        "hl7.fhir.r4.core"))
(define ext:structuredefinition-standards-status
  (extension-definition "structuredefinition-standards-status"
                        "http://hl7.org/fhir/StructureDefinition/structuredefinition-standards-status"
                        '("code")
                        (list)
                        '("Element")
                        "hl7.fhir.r4.core"))
(define ext:structuredefinition-standards-status-reason
  (extension-definition "structuredefinition-standards-status-reason"
                        "http://hl7.org/fhir/StructureDefinition/structuredefinition-standards-status-reason"
                        '("markdown")
                        (list)
                        '("http://hl7.org/fhir/StructureDefinition/structuredefinition-standards-status")
                        "hl7.fhir.uv.extensions.r4"))
(define ext:structuredefinition-summary
  (extension-definition "structuredefinition-summary"
                        "http://hl7.org/fhir/StructureDefinition/structuredefinition-summary"
                        '("markdown")
                        (list)
                        '("StructureDefinition")
                        "hl7.fhir.r4.core"))
(define ext:structuredefinition-type-characteristics
  (extension-definition "structuredefinition-type-characteristics"
                        "http://hl7.org/fhir/StructureDefinition/structuredefinition-type-characteristics"
                        '("code")
                        (list)
                        '("StructureDefinition")
                        "hl7.fhir.uv.extensions.r4"))
(define ext:structuredefinition-wg
  (extension-definition "structuredefinition-wg"
                        "http://hl7.org/fhir/StructureDefinition/structuredefinition-wg"
                        '("code")
                        (list)
                        '("Element")
                        "hl7.fhir.r4.core"))
(define ext:translation
  (extension-definition "translation"
                        "http://hl7.org/fhir/StructureDefinition/translation"
                        '()
                        (list
                         (extension-part "lang" '("code") 1 "1")
                         (extension-part "content" '("markdown" "string") 1 "1"))
                        '("string" "code" "markdown")
                        "hl7.fhir.r4.core"))
(define ext:valueset-concept-comments
  (extension-definition "valueset-concept-comments"
                        "http://hl7.org/fhir/StructureDefinition/valueset-concept-comments"
                        '("string")
                        (list)
                        '("ValueSet.compose.include.concept")
                        "hl7.fhir.r4.core"))
(define ext:valueset-concept-definition
  (extension-definition "valueset-concept-definition"
                        "http://hl7.org/fhir/StructureDefinition/valueset-concept-definition"
                        '("string")
                        (list)
                        '("ValueSet.compose.include.concept" "ValueSet.expansion.contains")
                        "hl7.fhir.r4.core"))
(define ext:valueset-expand-group
  (extension-definition "valueset-expand-group"
                        "http://hl7.org/fhir/StructureDefinition/valueset-expand-group"
                        '()
                        (list
                         (extension-part "code" '("code") 0 "1")
                         (extension-part "display" '("string") 0 "1")
                         (extension-part "member" '("code") 1 "*"))
                        '("ValueSet.compose.include")
                        "hl7.fhir.r4.core"))
(define ext:valueset-expand-rules
  (extension-definition "valueset-expand-rules"
                        "http://hl7.org/fhir/StructureDefinition/valueset-expand-rules"
                        '("code")
                        (list)
                        '("ValueSet.compose.include")
                        "hl7.fhir.r4.core"))
(define ext:valueset-expansion-parameter
  (extension-definition "valueset-expansion-parameter"
                        "http://hl7.org/fhir/StructureDefinition/valueset-expansion-parameter"
                        '()
                        (list
                         (extension-part "name" '("code") 1 "1")
                         (extension-part "value" '("string") 1 "1"))
                        '("ValueSet.compose")
                        "hl7.fhir.uv.extensions.r4"))
(define ext:valueset-supplement
  (extension-definition "valueset-supplement"
                        "http://hl7.org/fhir/StructureDefinition/valueset-supplement"
                        '("canonical")
                        (list)
                        '("ValueSet")
                        "hl7.fhir.r4.core"))
(define ext:valueset-toocostly
  (extension-definition "valueset-toocostly"
                        "http://hl7.org/fhir/StructureDefinition/valueset-toocostly"
                        '("boolean")
                        (list)
                        '("ValueSet.expansion")
                        "hl7.fhir.r4.core"))
(define ext:valueset-unclosed
  (extension-definition "valueset-unclosed"
                        "http://hl7.org/fhir/StructureDefinition/valueset-unclosed"
                        '("boolean")
                        (list)
                        '("ValueSet.expansion")
                        "hl7.fhir.r4.core"))
(define extension-definitions
  (list
   ext:codesystem-use-markdown
   ext:cqf-expansionParameters
   ext:data-absent-reason
   ext:elementdefinition-allowedUnits
   ext:elementdefinition-bestpractice
   ext:elementdefinition-bindingName
   ext:elementdefinition-graphConstraint
   ext:elementdefinition-isCommonBinding
   ext:elementdefinition-maxValueSet
   ext:elementdefinition-minValueSet
   ext:elementdefinition-type-must-support
   ext:iso21090-nullFlavor
   ext:maxValue
   ext:minValue
   ext:obligation
   ext:obligation-profile-flag
   ext:structuredefinition-category
   ext:structuredefinition-display-hint
   ext:structuredefinition-explicit-type-name
   ext:structuredefinition-fhir-type
   ext:structuredefinition-normative-version
   ext:structuredefinition-security-category
   ext:structuredefinition-standards-status
   ext:structuredefinition-standards-status-reason
   ext:structuredefinition-summary
   ext:structuredefinition-type-characteristics
   ext:structuredefinition-wg
   ext:translation
   ext:valueset-concept-comments
   ext:valueset-concept-definition
   ext:valueset-expand-group
   ext:valueset-expand-rules
   ext:valueset-expansion-parameter
   ext:valueset-supplement
   ext:valueset-toocostly
   ext:valueset-unclosed))
