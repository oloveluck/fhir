#lang racket/base
;;; GENERATED — DO NOT EDIT (verified by raco fhir check).
;; hl7.fhir.uv.sdc#4.0.0 (and hl7.fhir.r4.core#4.0.1, hl7.fhir.uv.extensions.r4#5.3.0-ballot-tc1 for the extensions of theirs that the guide's profiles of Questionnaire and QuestionnaireResponse use).
;; An `extension-definition` for each extension the guide defines or its profiles use: its
;; name, url, the types its value takes, its parts (name types min max), where it may stand,
;; and the package it was read from (#f: a dependency that was not read; only the url is known).
(require fhir/kernel/extension-definition)
(provide extension-definitions
         ext:alternate-reference
         ext:artifact-copyrightLabel
         ext:artifact-versionAlgorithm
         ext:cqf-expression
         ext:cqf-library
         ext:designNote
         ext:display
         ext:entryFormat
         ext:extension-Questionnaire.item.answerConstraint
         ext:extension-Questionnaire.item.disabledDisplay
         ext:extension-Questionnaire.subjectType
         ext:itemWeight
         ext:maxDecimalPlaces
         ext:maxSize
         ext:maxValue
         ext:mimeType
         ext:minLength
         ext:minValue
         ext:ordinalValue
         ext:preferredTerminologyServer
         ext:questionnaire-choiceOrientation
         ext:questionnaire-derivationType
         ext:questionnaire-displayCategory
         ext:questionnaire-hidden
         ext:questionnaire-itemControl
         ext:questionnaire-maxOccurs
         ext:questionnaire-minOccurs
         ext:questionnaire-optionExclusive
         ext:questionnaire-optionPrefix
         ext:questionnaire-referenceProfile
         ext:questionnaire-referenceResource
         ext:questionnaire-signatureRequired
         ext:questionnaire-sliderStepValue
         ext:questionnaire-supportHyperlink
         ext:questionnaire-unit
         ext:questionnaire-unitOption
         ext:questionnaire-unitValueSet
         ext:questionnaire-usageMode
         ext:questionnaireresponse-completionMode
         ext:questionnaireresponse-signature
         ext:rendering-markdown
         ext:rendering-style
         ext:rendering-xhtml
         ext:sdc-questionnaire-answerExpression
         ext:sdc-questionnaire-answerOptionsToggleExpression
         ext:sdc-questionnaire-assemble-expectation
         ext:sdc-questionnaire-assembleContext
         ext:sdc-questionnaire-assembleDefinitionRoot
         ext:sdc-questionnaire-assembledFrom
         ext:sdc-questionnaire-calculatedExpression
         ext:sdc-questionnaire-candidateExpression
         ext:sdc-questionnaire-choiceColumn
         ext:sdc-questionnaire-collapsible
         ext:sdc-questionnaire-columnCount
         ext:sdc-questionnaire-contextExpression
         ext:sdc-questionnaire-definitionExtract
         ext:sdc-questionnaire-definitionExtractValue
         ext:sdc-questionnaire-enableWhenExpression
         ext:sdc-questionnaire-endpoint
         ext:sdc-questionnaire-entryMode
         ext:sdc-questionnaire-extractAllocateId
         ext:sdc-questionnaire-initialExpression
         ext:sdc-questionnaire-isSubject
         ext:sdc-questionnaire-itemAnswerMedia
         ext:sdc-questionnaire-itemExtractionContext
         ext:sdc-questionnaire-itemMedia
         ext:sdc-questionnaire-itemPopulationContext
         ext:sdc-questionnaire-keyboard
         ext:sdc-questionnaire-launchContext
         ext:sdc-questionnaire-lookupQuestionnaire
         ext:sdc-questionnaire-maxQuantity
         ext:sdc-questionnaire-minQuantity
         ext:sdc-questionnaire-observation-extract-category
         ext:sdc-questionnaire-observationExtract
         ext:sdc-questionnaire-observationExtractEntry
         ext:sdc-questionnaire-observationLinkPeriod
         ext:sdc-questionnaire-openLabel
         ext:sdc-questionnaire-optionalDisplay
         ext:sdc-questionnaire-performerType
         ext:sdc-questionnaire-preferredTerminologyServer
         ext:sdc-questionnaire-questionnaireAdaptive
         ext:sdc-questionnaire-shortText
         ext:sdc-questionnaire-sourceQueries
         ext:sdc-questionnaire-sourceStructureMap
         ext:sdc-questionnaire-subQuestionnaire
         ext:sdc-questionnaire-targetStructureMap
         ext:sdc-questionnaire-templateExtract
         ext:sdc-questionnaire-templateExtractBundle
         ext:sdc-questionnaire-templateExtractContext
         ext:sdc-questionnaire-templateExtractValue
         ext:sdc-questionnaire-unitOpen
         ext:sdc-questionnaire-unitSupplementalSystem
         ext:sdc-questionnaire-width
         ext:sdc-questionnaireresponse-isSubject
         ext:sdc-rendering-criticalExtension
         ext:sdc-servicerequest-questionnaire
         ext:targetConstraint
         ext:variable
         ext:workflow-adheresTo
         ext:workflow-triggeredBy)
(define ext:alternate-reference
  (extension-definition "alternate-reference"
                        "http://hl7.org/fhir/StructureDefinition/alternate-reference"
                        '("Reference")
                        (list)
                        '("Reference")
                        "hl7.fhir.uv.extensions.r4"))
(define ext:artifact-copyrightLabel
  (extension-definition "artifact-copyrightLabel"
                        "http://hl7.org/fhir/StructureDefinition/artifact-copyrightLabel"
                        '("string")
                        (list)
                        '("ActivityDefinition" "Basic" "CapabilityStatement" "Basic" "CodeSystem" "CompartmentDefinition" "Basic" "ConceptMap" "DeviceDefinition" "ExampleScenario" "GraphDefinition" "Group" "ImplementationGuide" "Library" "Measure" "Medication" "MedicationKnowledge" "MessageDefinition" "NamingSystem" "ObservationDefinition" "OperationDefinition" "PlanDefinition" "Questionnaire" "SearchParameter" "SpecimenDefinition" "Substance" "Basic" "Basic" "StructureDefinition" "StructureMap" "TerminologyCapabilities" "ValueSet")
                        "hl7.fhir.uv.extensions.r4"))
(define ext:artifact-versionAlgorithm
  (extension-definition "artifact-versionAlgorithm"
                        "http://hl7.org/fhir/StructureDefinition/artifact-versionAlgorithm"
                        '("Coding" "string")
                        (list)
                        '("Basic" "ActivityDefinition" "CapabilityStatement" "Basic" "CodeSystem" "CompartmentDefinition" "Basic" "ConceptMap" "DeviceDefinition" "ExampleScenario" "GraphDefinition" "Group" "ImplementationGuide" "Library" "Measure" "Medication" "MedicationKnowledge" "MessageDefinition" "NamingSystem" "ObservationDefinition" "OperationDefinition" "PlanDefinition" "Questionnaire" "SearchParameter" "SpecimenDefinition" "Substance" "Basic" "Basic" "StructureDefinition" "StructureMap" "TerminologyCapabilities" "ValueSet")
                        "hl7.fhir.uv.extensions.r4"))
(define ext:cqf-expression
  (extension-definition "cqf-expression"
                        "http://hl7.org/fhir/StructureDefinition/cqf-expression"
                        '("Expression")
                        (list)
                        '("Element")
                        "hl7.fhir.r4.core"))
(define ext:cqf-library
  (extension-definition "cqf-library"
                        "http://hl7.org/fhir/StructureDefinition/cqf-library"
                        '("canonical")
                        (list)
                        '("Element")
                        "hl7.fhir.r4.core"))
(define ext:designNote
  (extension-definition "designNote"
                        "http://hl7.org/fhir/StructureDefinition/designNote"
                        '("markdown")
                        (list)
                        '("Questionnaire" "Questionnaire.item" "Questionnaire.item.item" "ElementDefinition")
                        "hl7.fhir.r4.core"))
(define ext:display
  (extension-definition "display"
                        "http://hl7.org/fhir/StructureDefinition/display"
                        '("string")
                        (list)
                        '("canonical")
                        "hl7.fhir.r4.core"))
(define ext:entryFormat
  (extension-definition "entryFormat"
                        "http://hl7.org/fhir/StructureDefinition/entryFormat"
                        '("string")
                        (list)
                        '("Questionnaire.item" "ElementDefinition")
                        "hl7.fhir.r4.core"))
(define ext:extension-Questionnaire.item.answerConstraint
  (extension-definition "extension-Questionnaire.item.answerConstraint"
                        "http://hl7.org/fhir/5.0/StructureDefinition/extension-Questionnaire.item.answerConstraint"
                        '()
                        (list)
                        '()
                        #f))
(define ext:extension-Questionnaire.item.disabledDisplay
  (extension-definition "extension-Questionnaire.item.disabledDisplay"
                        "http://hl7.org/fhir/5.0/StructureDefinition/extension-Questionnaire.item.disabledDisplay"
                        '()
                        (list)
                        '()
                        #f))
(define ext:extension-Questionnaire.subjectType
  (extension-definition "extension-Questionnaire.subjectType"
                        "http://hl7.org/fhir/5.0/StructureDefinition/extension-Questionnaire.subjectType"
                        '()
                        (list)
                        '()
                        #f))
(define ext:itemWeight
  (extension-definition "itemWeight"
                        "http://hl7.org/fhir/StructureDefinition/itemWeight"
                        '("decimal")
                        (list)
                        '("Coding" "Questionnaire.item.answerOption" "QuestionnaireResponse.item.answer.value")
                        "hl7.fhir.uv.extensions.r4"))
(define ext:maxDecimalPlaces
  (extension-definition "maxDecimalPlaces"
                        "http://hl7.org/fhir/StructureDefinition/maxDecimalPlaces"
                        '("integer")
                        (list)
                        '("Questionnaire.item" "ElementDefinition")
                        "hl7.fhir.r4.core"))
(define ext:maxSize
  (extension-definition "maxSize"
                        "http://hl7.org/fhir/StructureDefinition/maxSize"
                        '("decimal")
                        (list)
                        '("Questionnaire.item" "ElementDefinition")
                        "hl7.fhir.r4.core"))
(define ext:maxValue
  (extension-definition "maxValue"
                        "http://hl7.org/fhir/StructureDefinition/maxValue"
                        '("date" "dateTime" "decimal" "instant" "integer" "time")
                        (list)
                        '("Questionnaire.item")
                        "hl7.fhir.r4.core"))
(define ext:mimeType
  (extension-definition "mimeType"
                        "http://hl7.org/fhir/StructureDefinition/mimeType"
                        '("code")
                        (list)
                        '("Questionnaire.item" "ElementDefinition")
                        "hl7.fhir.r4.core"))
(define ext:minLength
  (extension-definition "minLength"
                        "http://hl7.org/fhir/StructureDefinition/minLength"
                        '("integer")
                        (list)
                        '("Questionnaire.item" "ElementDefinition")
                        "hl7.fhir.r4.core"))
(define ext:minValue
  (extension-definition "minValue"
                        "http://hl7.org/fhir/StructureDefinition/minValue"
                        '("date" "dateTime" "decimal" "integer" "time")
                        (list)
                        '("Questionnaire.item")
                        "hl7.fhir.r4.core"))
(define ext:ordinalValue
  (extension-definition "ordinalValue"
                        "http://hl7.org/fhir/StructureDefinition/ordinalValue"
                        '("decimal")
                        (list)
                        '("Coding" "Questionnaire.item.answerOption" "CodeSystem.concept" "ValueSet.compose.include.concept")
                        "hl7.fhir.r4.core"))
(define ext:preferredTerminologyServer
  (extension-definition "preferredTerminologyServer"
                        "http://hl7.org/fhir/StructureDefinition/preferredTerminologyServer"
                        '("url")
                        (list)
                        '("Questionnaire" "Questionnaire.item" "ElementDefinition")
                        "hl7.fhir.uv.extensions.r4"))
(define ext:questionnaire-choiceOrientation
  (extension-definition "questionnaire-choiceOrientation"
                        "http://hl7.org/fhir/StructureDefinition/questionnaire-choiceOrientation"
                        '("code")
                        (list)
                        '("Questionnaire.item" "Questionnaire.item.item")
                        "hl7.fhir.r4.core"))
(define ext:questionnaire-derivationType
  (extension-definition "questionnaire-derivationType"
                        "http://hl7.org/fhir/StructureDefinition/questionnaire-derivationType"
                        '("Coding")
                        (list)
                        '("Questionnaire.derivedFrom")
                        "hl7.fhir.uv.extensions.r4"))
(define ext:questionnaire-displayCategory
  (extension-definition "questionnaire-displayCategory"
                        "http://hl7.org/fhir/StructureDefinition/questionnaire-displayCategory"
                        '("CodeableConcept")
                        (list)
                        '("Questionnaire.item" "Questionnaire.item.item")
                        "hl7.fhir.r4.core"))
(define ext:questionnaire-hidden
  (extension-definition "questionnaire-hidden"
                        "http://hl7.org/fhir/StructureDefinition/questionnaire-hidden"
                        '("boolean")
                        (list)
                        '("Questionnaire.item" "Questionnaire.item.item")
                        "hl7.fhir.r4.core"))
(define ext:questionnaire-itemControl
  (extension-definition "questionnaire-itemControl"
                        "http://hl7.org/fhir/StructureDefinition/questionnaire-itemControl"
                        '("CodeableConcept")
                        (list)
                        '("Questionnaire.item" "Questionnaire.item.item")
                        "hl7.fhir.r4.core"))
(define ext:questionnaire-maxOccurs
  (extension-definition "questionnaire-maxOccurs"
                        "http://hl7.org/fhir/StructureDefinition/questionnaire-maxOccurs"
                        '("integer")
                        (list)
                        '("Questionnaire.item" "Questionnaire.item.item")
                        "hl7.fhir.r4.core"))
(define ext:questionnaire-minOccurs
  (extension-definition "questionnaire-minOccurs"
                        "http://hl7.org/fhir/StructureDefinition/questionnaire-minOccurs"
                        '("integer")
                        (list)
                        '("Questionnaire.item" "Questionnaire.item.item")
                        "hl7.fhir.r4.core"))
(define ext:questionnaire-optionExclusive
  (extension-definition "questionnaire-optionExclusive"
                        "http://hl7.org/fhir/StructureDefinition/questionnaire-optionExclusive"
                        '("boolean")
                        (list)
                        '("Questionnaire.item.answerOption")
                        "hl7.fhir.r4.core"))
(define ext:questionnaire-optionPrefix
  (extension-definition "questionnaire-optionPrefix"
                        "http://hl7.org/fhir/StructureDefinition/questionnaire-optionPrefix"
                        '("string")
                        (list)
                        '("Questionnaire.item.answerOption")
                        "hl7.fhir.r4.core"))
(define ext:questionnaire-referenceProfile
  (extension-definition "questionnaire-referenceProfile"
                        "http://hl7.org/fhir/StructureDefinition/questionnaire-referenceProfile"
                        '("canonical")
                        (list)
                        '("Questionnaire.item" "Questionnaire.item.item")
                        "hl7.fhir.r4.core"))
(define ext:questionnaire-referenceResource
  (extension-definition "questionnaire-referenceResource"
                        "http://hl7.org/fhir/StructureDefinition/questionnaire-referenceResource"
                        '("code")
                        (list)
                        '("Questionnaire.item" "Questionnaire.item.item")
                        "hl7.fhir.r4.core"))
(define ext:questionnaire-signatureRequired
  (extension-definition "questionnaire-signatureRequired"
                        "http://hl7.org/fhir/StructureDefinition/questionnaire-signatureRequired"
                        '("CodeableConcept")
                        (list)
                        '("Questionnaire" "Questionnaire.item" "Questionnaire.item.item")
                        "hl7.fhir.r4.core"))
(define ext:questionnaire-sliderStepValue
  (extension-definition "questionnaire-sliderStepValue"
                        "http://hl7.org/fhir/StructureDefinition/questionnaire-sliderStepValue"
                        '("integer")
                        (list)
                        '("Questionnaire.item" "Questionnaire.item.item")
                        "hl7.fhir.r4.core"))
(define ext:questionnaire-supportHyperlink
  (extension-definition "questionnaire-supportHyperlink"
                        "http://hl7.org/fhir/StructureDefinition/questionnaire-supportHyperlink"
                        '()
                        (list
                         (extension-part "label" '("string") 1 "1")
                         (extension-part "link" '("uri") 1 "1"))
                        '("Questionnaire.item")
                        "hl7.fhir.uv.extensions.r4"))
(define ext:questionnaire-unit
  (extension-definition "questionnaire-unit"
                        "http://hl7.org/fhir/StructureDefinition/questionnaire-unit"
                        '("Coding")
                        (list)
                        '("Questionnaire.item" "Questionnaire.item.item")
                        "hl7.fhir.r4.core"))
(define ext:questionnaire-unitOption
  (extension-definition "questionnaire-unitOption"
                        "http://hl7.org/fhir/StructureDefinition/questionnaire-unitOption"
                        '("Coding")
                        (list)
                        '("Questionnaire.item" "Questionnaire.item.item")
                        "hl7.fhir.r4.core"))
(define ext:questionnaire-unitValueSet
  (extension-definition "questionnaire-unitValueSet"
                        "http://hl7.org/fhir/StructureDefinition/questionnaire-unitValueSet"
                        '("canonical")
                        (list)
                        '("Questionnaire.item" "Questionnaire.item.item")
                        "hl7.fhir.r4.core"))
(define ext:questionnaire-usageMode
  (extension-definition "questionnaire-usageMode"
                        "http://hl7.org/fhir/StructureDefinition/questionnaire-usageMode"
                        '("code")
                        (list)
                        '("Questionnaire.item" "Questionnaire.item.item")
                        "hl7.fhir.r4.core"))
(define ext:questionnaireresponse-completionMode
  (extension-definition "questionnaireresponse-completionMode"
                        "http://hl7.org/fhir/StructureDefinition/questionnaireresponse-completionMode"
                        '("CodeableConcept")
                        (list)
                        '("QuestionnaireResponse")
                        "hl7.fhir.r4.core"))
(define ext:questionnaireresponse-signature
  (extension-definition "questionnaireresponse-signature"
                        "http://hl7.org/fhir/StructureDefinition/questionnaireresponse-signature"
                        '("Signature")
                        (list)
                        '("QuestionnaireResponse" "QuestionnaireResponse.item" "QuestionnaireResponse.item.item")
                        "hl7.fhir.r4.core"))
(define ext:rendering-markdown
  (extension-definition "rendering-markdown"
                        "http://hl7.org/fhir/StructureDefinition/rendering-markdown"
                        '("markdown")
                        (list)
                        '("string")
                        "hl7.fhir.r4.core"))
(define ext:rendering-style
  (extension-definition "rendering-style"
                        "http://hl7.org/fhir/StructureDefinition/rendering-style"
                        '("string")
                        (list)
                        '("Element")
                        "hl7.fhir.r4.core"))
(define ext:rendering-xhtml
  (extension-definition "rendering-xhtml"
                        "http://hl7.org/fhir/StructureDefinition/rendering-xhtml"
                        '("string")
                        (list)
                        '("string")
                        "hl7.fhir.r4.core"))
(define ext:sdc-questionnaire-answerExpression
  (extension-definition "sdc-questionnaire-answerExpression"
                        "http://hl7.org/fhir/uv/sdc/StructureDefinition/sdc-questionnaire-answerExpression"
                        '("Expression")
                        (list)
                        '("Questionnaire.item" "ElementDefinition")
                        "hl7.fhir.uv.sdc"))
(define ext:sdc-questionnaire-answerOptionsToggleExpression
  (extension-definition "sdc-questionnaire-answerOptionsToggleExpression"
                        "http://hl7.org/fhir/uv/sdc/StructureDefinition/sdc-questionnaire-answerOptionsToggleExpression"
                        '()
                        (list
                         (extension-part "option" '("Coding" "Quantity" "Reference" "date" "dateTime" "decimal" "integer" "string" "time" "uri") 1 "*")
                         (extension-part "expression" '("Expression") 1 "1"))
                        '("Questionnaire.item" "ElementDefinition")
                        "hl7.fhir.uv.sdc"))
(define ext:sdc-questionnaire-assemble-expectation
  (extension-definition "sdc-questionnaire-assemble-expectation"
                        "http://hl7.org/fhir/uv/sdc/StructureDefinition/sdc-questionnaire-assemble-expectation"
                        '("code")
                        (list)
                        '("Questionnaire")
                        "hl7.fhir.uv.sdc"))
(define ext:sdc-questionnaire-assembleContext
  (extension-definition "sdc-questionnaire-assembleContext"
                        "http://hl7.org/fhir/uv/sdc/StructureDefinition/sdc-questionnaire-assembleContext"
                        '("string")
                        (list)
                        '("Questionnaire")
                        "hl7.fhir.uv.sdc"))
(define ext:sdc-questionnaire-assembleDefinitionRoot
  (extension-definition "sdc-questionnaire-assembleDefinitionRoot"
                        "http://hl7.org/fhir/uv/sdc/StructureDefinition/sdc-questionnaire-assembleDefinitionRoot"
                        '("boolean" "uri")
                        (list)
                        '("Questionnaire" "Questionnaire.item")
                        "hl7.fhir.uv.sdc"))
(define ext:sdc-questionnaire-assembledFrom
  (extension-definition "sdc-questionnaire-assembledFrom"
                        "http://hl7.org/fhir/uv/sdc/StructureDefinition/sdc-questionnaire-assembledFrom"
                        '("canonical")
                        (list)
                        '("Questionnaire")
                        "hl7.fhir.uv.sdc"))
(define ext:sdc-questionnaire-calculatedExpression
  (extension-definition "sdc-questionnaire-calculatedExpression"
                        "http://hl7.org/fhir/uv/sdc/StructureDefinition/sdc-questionnaire-calculatedExpression"
                        '("Expression")
                        (list)
                        '("Questionnaire.item" "ElementDefinition")
                        "hl7.fhir.uv.sdc"))
(define ext:sdc-questionnaire-candidateExpression
  (extension-definition "sdc-questionnaire-candidateExpression"
                        "http://hl7.org/fhir/uv/sdc/StructureDefinition/sdc-questionnaire-candidateExpression"
                        '("Expression")
                        (list)
                        '("Questionnaire.item" "ElementDefinition")
                        "hl7.fhir.uv.sdc"))
(define ext:sdc-questionnaire-choiceColumn
  (extension-definition "sdc-questionnaire-choiceColumn"
                        "http://hl7.org/fhir/uv/sdc/StructureDefinition/sdc-questionnaire-choiceColumn"
                        '()
                        (list
                         (extension-part "path" '("string") 1 "1")
                         (extension-part "label" '("string") 0 "1")
                         (extension-part "width" '("Quantity") 0 "1")
                         (extension-part "forDisplay" '("boolean") 0 "1"))
                        '("Questionnaire.item" "ElementDefinition")
                        "hl7.fhir.uv.sdc"))
(define ext:sdc-questionnaire-collapsible
  (extension-definition "sdc-questionnaire-collapsible"
                        "http://hl7.org/fhir/uv/sdc/StructureDefinition/sdc-questionnaire-collapsible"
                        '("code")
                        (list)
                        '("Questionnaire.item" "ElementDefinition")
                        "hl7.fhir.uv.sdc"))
(define ext:sdc-questionnaire-columnCount
  (extension-definition "sdc-questionnaire-columnCount"
                        "http://hl7.org/fhir/uv/sdc/StructureDefinition/sdc-questionnaire-columnCount"
                        '("positiveInt")
                        (list)
                        '("Questionnaire.item")
                        "hl7.fhir.uv.sdc"))
(define ext:sdc-questionnaire-contextExpression
  (extension-definition "sdc-questionnaire-contextExpression"
                        "http://hl7.org/fhir/uv/sdc/StructureDefinition/sdc-questionnaire-contextExpression"
                        '()
                        (list
                         (extension-part "label" '("string") 1 "1")
                         (extension-part "expression" '("Expression") 1 "1"))
                        '("Questionnaire.item" "ElementDefinition")
                        "hl7.fhir.uv.sdc"))
(define ext:sdc-questionnaire-definitionExtract
  (extension-definition "sdc-questionnaire-definitionExtract"
                        "http://hl7.org/fhir/uv/sdc/StructureDefinition/sdc-questionnaire-definitionExtract"
                        '()
                        (list
                         (extension-part "definition" '("canonical") 1 "1")
                         (extension-part "fullUrl" '("string") 0 "1")
                         (extension-part "ifNoneMatch" '("string") 0 "1")
                         (extension-part "ifModifiedSince" '("string") 0 "1")
                         (extension-part "ifMatch" '("string") 0 "1")
                         (extension-part "ifNoneExist" '("string") 0 "1"))
                        '("Questionnaire" "Questionnaire.item" "ElementDefinition")
                        "hl7.fhir.uv.sdc"))
(define ext:sdc-questionnaire-definitionExtractValue
  (extension-definition "sdc-questionnaire-definitionExtractValue"
                        "http://hl7.org/fhir/uv/sdc/StructureDefinition/sdc-questionnaire-definitionExtractValue"
                        '()
                        (list
                         (extension-part "definition" '("uri") 1 "1")
                         (extension-part "expression" '("Expression") 0 "1")
                         (extension-part "fixed-value" 'any 0 "1"))
                        '("Questionnaire" "Questionnaire.item" "ElementDefinition")
                        "hl7.fhir.uv.sdc"))
(define ext:sdc-questionnaire-enableWhenExpression
  (extension-definition "sdc-questionnaire-enableWhenExpression"
                        "http://hl7.org/fhir/uv/sdc/StructureDefinition/sdc-questionnaire-enableWhenExpression"
                        '("Expression")
                        (list)
                        '("Questionnaire.item" "ElementDefinition")
                        "hl7.fhir.uv.sdc"))
(define ext:sdc-questionnaire-endpoint
  (extension-definition "sdc-questionnaire-endpoint"
                        "http://hl7.org/fhir/uv/sdc/StructureDefinition/sdc-questionnaire-endpoint"
                        '("uri")
                        (list)
                        '("Questionnaire")
                        "hl7.fhir.uv.sdc"))
(define ext:sdc-questionnaire-entryMode
  (extension-definition "sdc-questionnaire-entryMode"
                        "http://hl7.org/fhir/uv/sdc/StructureDefinition/sdc-questionnaire-entryMode"
                        '("code")
                        (list)
                        '("Questionnaire")
                        "hl7.fhir.uv.sdc"))
(define ext:sdc-questionnaire-extractAllocateId
  (extension-definition "sdc-questionnaire-extractAllocateId"
                        "http://hl7.org/fhir/uv/sdc/StructureDefinition/sdc-questionnaire-extractAllocateId"
                        '("string")
                        (list)
                        '("Questionnaire" "Questionnaire.item" "ElementDefinition")
                        "hl7.fhir.uv.sdc"))
(define ext:sdc-questionnaire-initialExpression
  (extension-definition "sdc-questionnaire-initialExpression"
                        "http://hl7.org/fhir/uv/sdc/StructureDefinition/sdc-questionnaire-initialExpression"
                        '("Expression")
                        (list)
                        '("Questionnaire.item" "ElementDefinition")
                        "hl7.fhir.uv.sdc"))
(define ext:sdc-questionnaire-isSubject
  (extension-definition "sdc-questionnaire-isSubject"
                        "http://hl7.org/fhir/uv/sdc/StructureDefinition/sdc-questionnaire-isSubject"
                        '("boolean")
                        (list)
                        '("Questionnaire.item" "ElementDefinition")
                        "hl7.fhir.uv.sdc"))
(define ext:sdc-questionnaire-itemAnswerMedia
  (extension-definition "sdc-questionnaire-itemAnswerMedia"
                        "http://hl7.org/fhir/uv/sdc/StructureDefinition/sdc-questionnaire-itemAnswerMedia"
                        '("Attachment")
                        (list)
                        '("Questionnaire.item.answerOption" "QuestionnaireResponse.item.answer")
                        "hl7.fhir.uv.sdc"))
(define ext:sdc-questionnaire-itemExtractionContext
  (extension-definition "sdc-questionnaire-itemExtractionContext"
                        "http://hl7.org/fhir/uv/sdc/StructureDefinition/sdc-questionnaire-itemExtractionContext"
                        '("Expression" "code")
                        (list)
                        '("Questionnaire" "Questionnaire.item" "ElementDefinition")
                        "hl7.fhir.uv.sdc"))
(define ext:sdc-questionnaire-itemMedia
  (extension-definition "sdc-questionnaire-itemMedia"
                        "http://hl7.org/fhir/uv/sdc/StructureDefinition/sdc-questionnaire-itemMedia"
                        '("Attachment")
                        (list)
                        '("Questionnaire.item" "QuestionnaireResponse.item" "ElementDefinition")
                        "hl7.fhir.uv.sdc"))
(define ext:sdc-questionnaire-itemPopulationContext
  (extension-definition "sdc-questionnaire-itemPopulationContext"
                        "http://hl7.org/fhir/uv/sdc/StructureDefinition/sdc-questionnaire-itemPopulationContext"
                        '("Expression")
                        (list)
                        '("Questionnaire" "Questionnaire.item" "ElementDefinition")
                        "hl7.fhir.uv.sdc"))
(define ext:sdc-questionnaire-keyboard
  (extension-definition "sdc-questionnaire-keyboard"
                        "http://hl7.org/fhir/uv/sdc/StructureDefinition/sdc-questionnaire-keyboard"
                        '("Coding")
                        (list)
                        '("Questionnaire.item" "ElementDefinition")
                        "hl7.fhir.uv.sdc"))
(define ext:sdc-questionnaire-launchContext
  (extension-definition "sdc-questionnaire-launchContext"
                        "http://hl7.org/fhir/uv/sdc/StructureDefinition/sdc-questionnaire-launchContext"
                        '()
                        (list
                         (extension-part "name" '("Coding") 1 "1")
                         (extension-part "type" '("code") 1 "*")
                         (extension-part "description" '("string") 0 "1")
                         (extension-part "multiplesAllowed" '("boolean") 0 "1"))
                        '("Questionnaire")
                        "hl7.fhir.uv.sdc"))
(define ext:sdc-questionnaire-lookupQuestionnaire
  (extension-definition "sdc-questionnaire-lookupQuestionnaire"
                        "http://hl7.org/fhir/uv/sdc/StructureDefinition/sdc-questionnaire-lookupQuestionnaire"
                        '("canonical")
                        (list)
                        '("Questionnaire.item" "ElementDefinition")
                        "hl7.fhir.uv.sdc"))
(define ext:sdc-questionnaire-maxQuantity
  (extension-definition "sdc-questionnaire-maxQuantity"
                        "http://hl7.org/fhir/uv/sdc/StructureDefinition/sdc-questionnaire-maxQuantity"
                        '("Quantity")
                        (list)
                        '("Questionnaire.item" "ElementDefinition")
                        "hl7.fhir.uv.sdc"))
(define ext:sdc-questionnaire-minQuantity
  (extension-definition "sdc-questionnaire-minQuantity"
                        "http://hl7.org/fhir/uv/sdc/StructureDefinition/sdc-questionnaire-minQuantity"
                        '("Quantity")
                        (list)
                        '("Questionnaire.item" "ElementDefinition")
                        "hl7.fhir.uv.sdc"))
(define ext:sdc-questionnaire-observation-extract-category
  (extension-definition "sdc-questionnaire-observation-extract-category"
                        "http://hl7.org/fhir/uv/sdc/StructureDefinition/sdc-questionnaire-observation-extract-category"
                        '("CodeableConcept")
                        (list)
                        '("Questionnaire" "Questionnaire.item" "ElementDefinition")
                        "hl7.fhir.uv.sdc"))
(define ext:sdc-questionnaire-observationExtract
  (extension-definition "sdc-questionnaire-observationExtract"
                        "http://hl7.org/fhir/uv/sdc/StructureDefinition/sdc-questionnaire-observationExtract"
                        '("boolean" "code")
                        (list)
                        '("Questionnaire" "Questionnaire.item" "Questionnaire.item.code" "ElementDefinition")
                        "hl7.fhir.uv.sdc"))
(define ext:sdc-questionnaire-observationExtractEntry
  (extension-definition "sdc-questionnaire-observationExtractEntry"
                        "http://hl7.org/fhir/uv/sdc/StructureDefinition/sdc-questionnaire-observationExtractEntry"
                        '()
                        (list
                         (extension-part "fullUrl" '("string") 0 "1")
                         (extension-part "resourceId" '("string") 0 "1")
                         (extension-part "ifNoneMatch" '("string") 0 "1")
                         (extension-part "ifModifiedSince" '("string") 0 "1")
                         (extension-part "ifMatch" '("string") 0 "1")
                         (extension-part "ifNoneExist" '("string") 0 "1"))
                        '("Questionnaire" "Questionnaire.item")
                        "hl7.fhir.uv.sdc"))
(define ext:sdc-questionnaire-observationLinkPeriod
  (extension-definition "sdc-questionnaire-observationLinkPeriod"
                        "http://hl7.org/fhir/uv/sdc/StructureDefinition/sdc-questionnaire-observationLinkPeriod"
                        '("Duration")
                        (list)
                        '("Questionnaire.item" "ElementDefinition")
                        "hl7.fhir.uv.sdc"))
(define ext:sdc-questionnaire-openLabel
  (extension-definition "sdc-questionnaire-openLabel"
                        "http://hl7.org/fhir/uv/sdc/StructureDefinition/sdc-questionnaire-openLabel"
                        '("string")
                        (list)
                        '("Questionnaire.item" "ElementDefinition")
                        "hl7.fhir.uv.sdc"))
(define ext:sdc-questionnaire-optionalDisplay
  (extension-definition "sdc-questionnaire-optionalDisplay"
                        "http://hl7.org/fhir/uv/sdc/StructureDefinition/sdc-questionnaire-optionalDisplay"
                        '("boolean")
                        (list)
                        '("Questionnaire.item")
                        "hl7.fhir.uv.sdc"))
(define ext:sdc-questionnaire-performerType
  (extension-definition "sdc-questionnaire-performerType"
                        "http://hl7.org/fhir/uv/sdc/StructureDefinition/sdc-questionnaire-performerType"
                        '("code")
                        (list)
                        '("Questionnaire")
                        "hl7.fhir.uv.sdc"))
(define ext:sdc-questionnaire-preferredTerminologyServer
  (extension-definition "sdc-questionnaire-preferredTerminologyServer"
                        "http://hl7.org/fhir/uv/sdc/StructureDefinition/sdc-questionnaire-preferredTerminologyServer"
                        '("url")
                        (list)
                        '("Questionnaire" "Questionnaire.item" "ElementDefinition")
                        "hl7.fhir.uv.sdc"))
(define ext:sdc-questionnaire-questionnaireAdaptive
  (extension-definition "sdc-questionnaire-questionnaireAdaptive"
                        "http://hl7.org/fhir/uv/sdc/StructureDefinition/sdc-questionnaire-questionnaireAdaptive"
                        '("boolean" "url")
                        (list)
                        '("Questionnaire")
                        "hl7.fhir.uv.sdc"))
(define ext:sdc-questionnaire-shortText
  (extension-definition "sdc-questionnaire-shortText"
                        "http://hl7.org/fhir/uv/sdc/StructureDefinition/sdc-questionnaire-shortText"
                        '("string")
                        (list)
                        '("Questionnaire.item" "ElementDefinition")
                        "hl7.fhir.uv.sdc"))
(define ext:sdc-questionnaire-sourceQueries
  (extension-definition "sdc-questionnaire-sourceQueries"
                        "http://hl7.org/fhir/uv/sdc/StructureDefinition/sdc-questionnaire-sourceQueries"
                        '("Reference")
                        (list)
                        '("Questionnaire")
                        "hl7.fhir.uv.sdc"))
(define ext:sdc-questionnaire-sourceStructureMap
  (extension-definition "sdc-questionnaire-sourceStructureMap"
                        "http://hl7.org/fhir/uv/sdc/StructureDefinition/sdc-questionnaire-sourceStructureMap"
                        '("canonical")
                        (list)
                        '("Questionnaire")
                        "hl7.fhir.uv.sdc"))
(define ext:sdc-questionnaire-subQuestionnaire
  (extension-definition "sdc-questionnaire-subQuestionnaire"
                        "http://hl7.org/fhir/uv/sdc/StructureDefinition/sdc-questionnaire-subQuestionnaire"
                        '("canonical")
                        (list)
                        '("Questionnaire.item" "ElementDefinition")
                        "hl7.fhir.uv.sdc"))
(define ext:sdc-questionnaire-targetStructureMap
  (extension-definition "sdc-questionnaire-targetStructureMap"
                        "http://hl7.org/fhir/uv/sdc/StructureDefinition/sdc-questionnaire-targetStructureMap"
                        '("canonical")
                        (list)
                        '("Questionnaire")
                        "hl7.fhir.uv.sdc"))
(define ext:sdc-questionnaire-templateExtract
  (extension-definition "sdc-questionnaire-templateExtract"
                        "http://hl7.org/fhir/uv/sdc/StructureDefinition/sdc-questionnaire-templateExtract"
                        '()
                        (list
                         (extension-part "template" '("Reference") 1 "1")
                         (extension-part "fullUrl" '("string") 0 "1")
                         (extension-part "resourceId" '("string") 0 "1")
                         (extension-part "ifNoneMatch" '("string") 0 "1")
                         (extension-part "ifModifiedSince" '("string") 0 "1")
                         (extension-part "ifMatch" '("string") 0 "1")
                         (extension-part "ifNoneExist" '("string") 0 "1"))
                        '("Questionnaire" "Questionnaire.item")
                        "hl7.fhir.uv.sdc"))
(define ext:sdc-questionnaire-templateExtractBundle
  (extension-definition "sdc-questionnaire-templateExtractBundle"
                        "http://hl7.org/fhir/uv/sdc/StructureDefinition/sdc-questionnaire-templateExtractBundle"
                        '("Reference")
                        (list)
                        '("Questionnaire")
                        "hl7.fhir.uv.sdc"))
(define ext:sdc-questionnaire-templateExtractContext
  (extension-definition "sdc-questionnaire-templateExtractContext"
                        "http://hl7.org/fhir/uv/sdc/StructureDefinition/sdc-questionnaire-templateExtractContext"
                        '("Expression" "string")
                        (list)
                        '("Element")
                        "hl7.fhir.uv.sdc"))
(define ext:sdc-questionnaire-templateExtractValue
  (extension-definition "sdc-questionnaire-templateExtractValue"
                        "http://hl7.org/fhir/uv/sdc/StructureDefinition/sdc-questionnaire-templateExtractValue"
                        '("string")
                        (list)
                        '("Element")
                        "hl7.fhir.uv.sdc"))
(define ext:sdc-questionnaire-unitOpen
  (extension-definition "sdc-questionnaire-unitOpen"
                        "http://hl7.org/fhir/uv/sdc/StructureDefinition/sdc-questionnaire-unitOpen"
                        '("code")
                        (list)
                        '("Questionnaire.item" "ElementDefinition")
                        "hl7.fhir.uv.sdc"))
(define ext:sdc-questionnaire-unitSupplementalSystem
  (extension-definition "sdc-questionnaire-unitSupplementalSystem"
                        "http://hl7.org/fhir/uv/sdc/StructureDefinition/sdc-questionnaire-unitSupplementalSystem"
                        '("canonical")
                        (list)
                        '("Questionnaire.item" "ElementDefinition")
                        "hl7.fhir.uv.sdc"))
(define ext:sdc-questionnaire-width
  (extension-definition "sdc-questionnaire-width"
                        "http://hl7.org/fhir/uv/sdc/StructureDefinition/sdc-questionnaire-width"
                        '("Quantity")
                        (list)
                        '("Questionnaire.item" "ElementDefinition")
                        "hl7.fhir.uv.sdc"))
(define ext:sdc-questionnaireresponse-isSubject
  (extension-definition "sdc-questionnaireresponse-isSubject"
                        "http://hl7.org/fhir/uv/sdc/StructureDefinition/sdc-questionnaireresponse-isSubject"
                        '("boolean")
                        (list)
                        '("QuestionnaireResponse.item")
                        "hl7.fhir.uv.sdc"))
(define ext:sdc-rendering-criticalExtension
  (extension-definition "sdc-rendering-criticalExtension"
                        "http://hl7.org/fhir/uv/sdc/StructureDefinition/sdc-rendering-criticalExtension"
                        '("canonical")
                        (list)
                        '("Resource")
                        "hl7.fhir.uv.sdc"))
(define ext:sdc-servicerequest-questionnaire
  (extension-definition "sdc-servicerequest-questionnaire"
                        "http://hl7.org/fhir/uv/sdc/StructureDefinition/sdc-servicerequest-questionnaire"
                        '("canonical")
                        (list)
                        '("ServiceRequest")
                        "hl7.fhir.uv.sdc"))
(define ext:targetConstraint
  (extension-definition "targetConstraint"
                        "http://hl7.org/fhir/StructureDefinition/targetConstraint"
                        '()
                        (list
                         (extension-part "key" '("id") 1 "1")
                         (extension-part "requirements" '("markdown") 0 "1")
                         (extension-part "severity" '("code") 1 "1")
                         (extension-part "expression" '("Expression") 1 "1")
                         (extension-part "human" '("string") 1 "1")
                         (extension-part "location" '("string") 0 "*"))
                        '("ActivityDefinition" "ActivityDefinition.participant" "ActivityDefinition.dosage" "Measure" "Measure.group" "Measure.group.population" "Measure.group.stratifier" "Measure.supplementalData" "PlanDefinition" "PlanDefinition.goal" "PlanDefinition.goal.target" "PlanDefinition.actor" "PlanDefinition.action" "Questionnaire" "Questionnaire.item")
                        "hl7.fhir.uv.extensions.r4"))
(define ext:variable
  (extension-definition "variable"
                        "http://hl7.org/fhir/StructureDefinition/variable"
                        '("Expression")
                        (list)
                        '("Questionnaire" "Questionnaire.item" "Questionnaire.item.item")
                        "hl7.fhir.r4.core"))
(define ext:workflow-adheresTo
  (extension-definition "workflow-adheresTo"
                        "http://hl7.org/fhir/StructureDefinition/workflow-adheresTo"
                        '("Reference" "canonical" "uri")
                        (list)
                        '("CarePlan" "Condition" "Communication" "DiagnosticReport" "DocumentReference" "Encounter" "FamilyMemberHistory" "Immunization" "ImmunizationEvaluation" "Observation" "Procedure" "QuestionnaireResponse" "SupplyDelivery")
                        "hl7.fhir.uv.extensions.r4"))
(define ext:workflow-triggeredBy
  (extension-definition "workflow-triggeredBy"
                        "http://hl7.org/fhir/StructureDefinition/workflow-triggeredBy"
                        '("Reference" "canonical" "uri")
                        (list)
                        '("CarePlan" "CarePlan.activity.plannedActivityReference" "CommunicationRequest" "DeviceRequest" "Encounter" "ImmunizationRecommendation" "NutritionOrder" "Procedure" "Basic" "RequestGroup" "SupplyRequest" "ServiceRequest" "Task" "Condition" "Communication" "DiagnosticReport" "DocumentReference" "FamilyMemberHistory" "Immunization" "Observation" "QuestionnaireResponse" "SupplyDelivery")
                        "hl7.fhir.uv.extensions.r4"))
(define extension-definitions
  (list
   ext:alternate-reference
   ext:artifact-copyrightLabel
   ext:artifact-versionAlgorithm
   ext:cqf-expression
   ext:cqf-library
   ext:designNote
   ext:display
   ext:entryFormat
   ext:extension-Questionnaire.item.answerConstraint
   ext:extension-Questionnaire.item.disabledDisplay
   ext:extension-Questionnaire.subjectType
   ext:itemWeight
   ext:maxDecimalPlaces
   ext:maxSize
   ext:maxValue
   ext:mimeType
   ext:minLength
   ext:minValue
   ext:ordinalValue
   ext:preferredTerminologyServer
   ext:questionnaire-choiceOrientation
   ext:questionnaire-derivationType
   ext:questionnaire-displayCategory
   ext:questionnaire-hidden
   ext:questionnaire-itemControl
   ext:questionnaire-maxOccurs
   ext:questionnaire-minOccurs
   ext:questionnaire-optionExclusive
   ext:questionnaire-optionPrefix
   ext:questionnaire-referenceProfile
   ext:questionnaire-referenceResource
   ext:questionnaire-signatureRequired
   ext:questionnaire-sliderStepValue
   ext:questionnaire-supportHyperlink
   ext:questionnaire-unit
   ext:questionnaire-unitOption
   ext:questionnaire-unitValueSet
   ext:questionnaire-usageMode
   ext:questionnaireresponse-completionMode
   ext:questionnaireresponse-signature
   ext:rendering-markdown
   ext:rendering-style
   ext:rendering-xhtml
   ext:sdc-questionnaire-answerExpression
   ext:sdc-questionnaire-answerOptionsToggleExpression
   ext:sdc-questionnaire-assemble-expectation
   ext:sdc-questionnaire-assembleContext
   ext:sdc-questionnaire-assembleDefinitionRoot
   ext:sdc-questionnaire-assembledFrom
   ext:sdc-questionnaire-calculatedExpression
   ext:sdc-questionnaire-candidateExpression
   ext:sdc-questionnaire-choiceColumn
   ext:sdc-questionnaire-collapsible
   ext:sdc-questionnaire-columnCount
   ext:sdc-questionnaire-contextExpression
   ext:sdc-questionnaire-definitionExtract
   ext:sdc-questionnaire-definitionExtractValue
   ext:sdc-questionnaire-enableWhenExpression
   ext:sdc-questionnaire-endpoint
   ext:sdc-questionnaire-entryMode
   ext:sdc-questionnaire-extractAllocateId
   ext:sdc-questionnaire-initialExpression
   ext:sdc-questionnaire-isSubject
   ext:sdc-questionnaire-itemAnswerMedia
   ext:sdc-questionnaire-itemExtractionContext
   ext:sdc-questionnaire-itemMedia
   ext:sdc-questionnaire-itemPopulationContext
   ext:sdc-questionnaire-keyboard
   ext:sdc-questionnaire-launchContext
   ext:sdc-questionnaire-lookupQuestionnaire
   ext:sdc-questionnaire-maxQuantity
   ext:sdc-questionnaire-minQuantity
   ext:sdc-questionnaire-observation-extract-category
   ext:sdc-questionnaire-observationExtract
   ext:sdc-questionnaire-observationExtractEntry
   ext:sdc-questionnaire-observationLinkPeriod
   ext:sdc-questionnaire-openLabel
   ext:sdc-questionnaire-optionalDisplay
   ext:sdc-questionnaire-performerType
   ext:sdc-questionnaire-preferredTerminologyServer
   ext:sdc-questionnaire-questionnaireAdaptive
   ext:sdc-questionnaire-shortText
   ext:sdc-questionnaire-sourceQueries
   ext:sdc-questionnaire-sourceStructureMap
   ext:sdc-questionnaire-subQuestionnaire
   ext:sdc-questionnaire-targetStructureMap
   ext:sdc-questionnaire-templateExtract
   ext:sdc-questionnaire-templateExtractBundle
   ext:sdc-questionnaire-templateExtractContext
   ext:sdc-questionnaire-templateExtractValue
   ext:sdc-questionnaire-unitOpen
   ext:sdc-questionnaire-unitSupplementalSystem
   ext:sdc-questionnaire-width
   ext:sdc-questionnaireresponse-isSubject
   ext:sdc-rendering-criticalExtension
   ext:sdc-servicerequest-questionnaire
   ext:targetConstraint
   ext:variable
   ext:workflow-adheresTo
   ext:workflow-triggeredBy))
