#lang racket/base
;;; GENERATED — DO NOT EDIT (verified by raco fhir check).
;; hl7.fhir.uv.cpg#2.0.0 (and hl7.fhir.r4.core#4.0.1, hl7.fhir.uv.extensions.r4#5.3.0-ballot-tc1 for the extensions of theirs that the guide's profiles of PlanDefinition and ActivityDefinition use).
;; An `extension-definition` for each extension the guide defines or its profiles use: its
;; name, url, the types its value takes, its parts (name types min max), where it may stand,
;; and the package it was read from (#f: a dependency that was not read; only the url is known).
(require fhir/kernel/extension-definition)
(provide extension-definitions
         ext:cpg-answerValueSetSource
         ext:cpg-assertionExpression
         ext:cpg-caseFeatureOf
         ext:cpg-caseFeaturePertinence
         ext:cpg-caseFeatureType
         ext:cpg-collectWith
         ext:cpg-directionOfRecommendation
         ext:cpg-enabled
         ext:cpg-enrollIn
         ext:cpg-enrolledIn
         ext:cpg-featureExpression
         ext:cpg-generatedFrom
         ext:cpg-goalFor
         ext:cpg-impressionFor
         ext:cpg-inferenceExpression
         ext:cpg-instantiatesCaseFeature
         ext:cpg-isUnenrollment
         ext:cpg-itemImage
         ext:cpg-partOf
         ext:cpg-participantCapabilityStatement
         ext:cpg-pertinent
         ext:cpg-planFor
         ext:cpg-rating
         ext:cpg-rationale
         ext:cpg-reportWith
         ext:cpg-responseImage
         ext:cpg-summaryDefinitionFor
         ext:cpg-summaryFor
         ext:cqf-cqlType
         ext:cqf-expression
         ext:cqf-isEmptyList
         ext:cqf-library
         ext:cqf-messages
         ext:cqf-qualityOfEvidence
         ext:cqf-strengthOfRecommendation
         ext:request-doNotPerform
         ext:resource-pertainsToGoal
         ext:targetConstraint
         ext:workflow-instantiatesCanonical
         ext:workflow-shallComplyWith)
(define ext:cpg-answerValueSetSource
  (extension-definition "cpg-answerValueSetSource"
                        "http://hl7.org/fhir/uv/cpg/StructureDefinition/cpg-answerValueSetSource"
                        '("canonical")
                        (list)
                        '("Questionnaire.item")
                        "hl7.fhir.uv.cpg"))
(define ext:cpg-assertionExpression
  (extension-definition "cpg-assertionExpression"
                        "http://hl7.org/fhir/uv/cpg/StructureDefinition/cpg-assertionExpression"
                        '("Expression")
                        (list)
                        '("StructureDefinition")
                        "hl7.fhir.uv.cpg"))
(define ext:cpg-caseFeatureOf
  (extension-definition "cpg-caseFeatureOf"
                        "http://hl7.org/fhir/uv/cpg/StructureDefinition/cpg-caseFeatureOf"
                        '("canonical")
                        (list)
                        '("Resource")
                        "hl7.fhir.uv.cpg"))
(define ext:cpg-caseFeaturePertinence
  (extension-definition "cpg-caseFeaturePertinence"
                        "http://hl7.org/fhir/uv/cpg/StructureDefinition/cpg-caseFeaturePertinence"
                        '("code")
                        (list)
                        '("Resource")
                        "hl7.fhir.uv.cpg"))
(define ext:cpg-caseFeatureType
  (extension-definition "cpg-caseFeatureType"
                        "http://hl7.org/fhir/uv/cpg/StructureDefinition/cpg-caseFeatureType"
                        '("code")
                        (list)
                        '("Resource")
                        "hl7.fhir.uv.cpg"))
(define ext:cpg-collectWith
  (extension-definition "cpg-collectWith"
                        "http://hl7.org/fhir/uv/cpg/StructureDefinition/cpg-collectWith"
                        '("canonical")
                        (list)
                        '("ActivityDefinition")
                        "hl7.fhir.uv.cpg"))
(define ext:cpg-directionOfRecommendation
  (extension-definition "cpg-directionOfRecommendation"
                        "http://hl7.org/fhir/uv/cpg/StructureDefinition/cpg-directionOfRecommendation"
                        '("CodeableConcept")
                        (list)
                        '("PlanDefinition.action")
                        "hl7.fhir.uv.cpg"))
(define ext:cpg-enabled
  (extension-definition "cpg-enabled"
                        "http://hl7.org/fhir/uv/cpg/StructureDefinition/cpg-enabled"
                        '("boolean")
                        (list)
                        '("Resource")
                        "hl7.fhir.uv.cpg"))
(define ext:cpg-enrollIn
  (extension-definition "cpg-enrollIn"
                        "http://hl7.org/fhir/uv/cpg/StructureDefinition/cpg-enrollIn"
                        '("canonical")
                        (list)
                        '("ActivityDefinition")
                        "hl7.fhir.uv.cpg"))
(define ext:cpg-enrolledIn
  (extension-definition "cpg-enrolledIn"
                        "http://hl7.org/fhir/uv/cpg/StructureDefinition/cpg-enrolledIn"
                        '("canonical")
                        (list)
                        '("EpisodeOfCare")
                        "hl7.fhir.uv.cpg"))
(define ext:cpg-featureExpression
  (extension-definition "cpg-featureExpression"
                        "http://hl7.org/fhir/uv/cpg/StructureDefinition/cpg-featureExpression"
                        '("Expression")
                        (list)
                        '("StructureDefinition")
                        "hl7.fhir.uv.cpg"))
(define ext:cpg-generatedFrom
  (extension-definition "cpg-generatedFrom"
                        "http://hl7.org/fhir/uv/cpg/StructureDefinition/cpg-generatedFrom"
                        '("canonical")
                        (list)
                        '("Resource")
                        "hl7.fhir.uv.cpg"))
(define ext:cpg-goalFor
  (extension-definition "cpg-goalFor"
                        "http://hl7.org/fhir/uv/cpg/StructureDefinition/cpg-goalFor"
                        '("canonical")
                        (list)
                        '("Goal")
                        "hl7.fhir.uv.cpg"))
(define ext:cpg-impressionFor
  (extension-definition "cpg-impressionFor"
                        "http://hl7.org/fhir/uv/cpg/StructureDefinition/cpg-impressionFor"
                        'any
                        (list)
                        '("ClinicalImpression")
                        "hl7.fhir.uv.cpg"))
(define ext:cpg-inferenceExpression
  (extension-definition "cpg-inferenceExpression"
                        "http://hl7.org/fhir/uv/cpg/StructureDefinition/cpg-inferenceExpression"
                        '("Expression")
                        (list)
                        '("StructureDefinition")
                        "hl7.fhir.uv.cpg"))
(define ext:cpg-instantiatesCaseFeature
  (extension-definition "cpg-instantiatesCaseFeature"
                        "http://hl7.org/fhir/uv/cpg/StructureDefinition/cpg-instantiatesCaseFeature"
                        '("canonical")
                        (list)
                        '("Resource")
                        "hl7.fhir.uv.cpg"))
(define ext:cpg-isUnenrollment
  (extension-definition "cpg-isUnenrollment"
                        "http://hl7.org/fhir/uv/cpg/StructureDefinition/cpg-isUnenrollment"
                        '("boolean")
                        (list)
                        '("ActivityDefinition" "Task")
                        "hl7.fhir.uv.cpg"))
(define ext:cpg-itemImage
  (extension-definition "cpg-itemImage"
                        "http://hl7.org/fhir/uv/cpg/StructureDefinition/cpg-itemImage"
                        '("Attachment")
                        (list)
                        '("Questionnaire.item")
                        "hl7.fhir.uv.cpg"))
(define ext:cpg-partOf
  (extension-definition "cpg-partOf"
                        "http://hl7.org/fhir/uv/cpg/StructureDefinition/cpg-partOf"
                        '("canonical")
                        (list)
                        '("PlanDefinition")
                        "hl7.fhir.uv.cpg"))
(define ext:cpg-participantCapabilityStatement
  (extension-definition "cpg-participantCapabilityStatement"
                        "http://hl7.org/fhir/uv/cpg/StructureDefinition/cpg-participantCapabilityStatement"
                        '("canonical")
                        (list)
                        '("PlanDefinition.action.participant")
                        "hl7.fhir.uv.cpg"))
(define ext:cpg-pertinent
  (extension-definition "cpg-pertinent"
                        "http://hl7.org/fhir/uv/cpg/StructureDefinition/cpg-pertinent"
                        '("Reference")
                        (list)
                        '("Resource")
                        "hl7.fhir.uv.cpg"))
(define ext:cpg-planFor
  (extension-definition "cpg-planFor"
                        "http://hl7.org/fhir/uv/cpg/StructureDefinition/cpg-planFor"
                        '("Reference")
                        (list)
                        '("CarePlan")
                        "hl7.fhir.uv.cpg"))
(define ext:cpg-rating
  (extension-definition "cpg-rating"
                        "http://hl7.org/fhir/uv/cpg/StructureDefinition/cpg-rating"
                        '("Quantity" "Range" "Ratio")
                        (list)
                        '("Resource" "PlanDefinition.action")
                        "hl7.fhir.uv.cpg"))
(define ext:cpg-rationale
  (extension-definition "cpg-rationale"
                        "http://hl7.org/fhir/uv/cpg/StructureDefinition/cpg-rationale"
                        '("markdown")
                        (list)
                        '("Resource" "PlanDefinition.action")
                        "hl7.fhir.uv.cpg"))
(define ext:cpg-reportWith
  (extension-definition "cpg-reportWith"
                        "http://hl7.org/fhir/uv/cpg/StructureDefinition/cpg-reportWith"
                        '("canonical")
                        (list)
                        '("ActivityDefinition")
                        "hl7.fhir.uv.cpg"))
(define ext:cpg-responseImage
  (extension-definition "cpg-responseImage"
                        "http://hl7.org/fhir/uv/cpg/StructureDefinition/cpg-responseImage"
                        '("Attachment")
                        (list)
                        '("Questionnaire.item.answerOption")
                        "hl7.fhir.uv.cpg"))
(define ext:cpg-summaryDefinitionFor
  (extension-definition "cpg-summaryDefinitionFor"
                        "http://hl7.org/fhir/uv/cpg/StructureDefinition/cpg-summaryDefinitionFor"
                        '("canonical")
                        (list)
                        '("Resource")
                        "hl7.fhir.uv.cpg"))
(define ext:cpg-summaryFor
  (extension-definition "cpg-summaryFor"
                        "http://hl7.org/fhir/uv/cpg/StructureDefinition/cpg-summaryFor"
                        '("Reference")
                        (list)
                        '("Composition")
                        "hl7.fhir.uv.cpg"))
(define ext:cqf-cqlType
  (extension-definition "cqf-cqlType"
                        "http://hl7.org/fhir/StructureDefinition/cqf-cqlType"
                        '("string")
                        (list)
                        '("ParameterDefinition" "Parameters.parameter" "Parameters.parameter.part")
                        "hl7.fhir.uv.extensions.r4"))
(define ext:cqf-expression
  (extension-definition "cqf-expression"
                        "http://hl7.org/fhir/StructureDefinition/cqf-expression"
                        '("Expression")
                        (list)
                        '("Element")
                        "hl7.fhir.r4.core"))
(define ext:cqf-isEmptyList
  (extension-definition "cqf-isEmptyList"
                        "http://hl7.org/fhir/StructureDefinition/cqf-isEmptyList"
                        '("boolean")
                        (list)
                        '("Parameters.parameter.value" "Parameters.parameter.part.value")
                        "hl7.fhir.uv.extensions.r4"))
(define ext:cqf-library
  (extension-definition "cqf-library"
                        "http://hl7.org/fhir/StructureDefinition/cqf-library"
                        '("canonical")
                        (list)
                        '("Element")
                        "hl7.fhir.r4.core"))
(define ext:cqf-messages
  (extension-definition "cqf-messages"
                        "http://hl7.org/fhir/StructureDefinition/cqf-messages"
                        '("Reference")
                        (list)
                        '("Resource")
                        "hl7.fhir.uv.extensions.r4"))
(define ext:cqf-qualityOfEvidence
  (extension-definition "cqf-qualityOfEvidence"
                        "http://hl7.org/fhir/StructureDefinition/cqf-qualityOfEvidence"
                        '("CodeableConcept")
                        (list)
                        '("Attachment")
                        "hl7.fhir.r4.core"))
(define ext:cqf-strengthOfRecommendation
  (extension-definition "cqf-strengthOfRecommendation"
                        "http://hl7.org/fhir/StructureDefinition/cqf-strengthOfRecommendation"
                        '("CodeableConcept")
                        (list)
                        '("Attachment")
                        "hl7.fhir.r4.core"))
(define ext:request-doNotPerform
  (extension-definition "request-doNotPerform"
                        "http://hl7.org/fhir/StructureDefinition/request-doNotPerform"
                        '("boolean")
                        (list)
                        '("NutritionOrder")
                        "hl7.fhir.r4.core"))
(define ext:resource-pertainsToGoal
  (extension-definition "resource-pertainsToGoal"
                        "http://hl7.org/fhir/StructureDefinition/resource-pertainsToGoal"
                        '("Reference")
                        (list)
                        '("Resource")
                        "hl7.fhir.r4.core"))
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
(define ext:workflow-instantiatesCanonical
  (extension-definition "workflow-instantiatesCanonical"
                        "http://hl7.org/fhir/StructureDefinition/workflow-instantiatesCanonical"
                        '("canonical")
                        (list)
                        '("Observation" "DiagnosticReport" "Media" "Condition" "SupplyDelivery" "CommunicationRequest" "SupplyRequest")
                        "hl7.fhir.r4.core"))
(define ext:workflow-shallComplyWith
  (extension-definition "workflow-shallComplyWith"
                        "http://hl7.org/fhir/StructureDefinition/workflow-shallComplyWith"
                        '("Reference" "canonical" "uri")
                        (list)
                        '("ActivityDefinition" "Appointment" "CarePlan" "CommunicationRequest" "DeviceRequest" "ImmunizationRecommendation" "Measure" "MedicationRequest" "NutritionOrder" "OperationDefinition" "PlanDefinition" "Basic" "RequestGroup" "ServiceRequest" "SupplyRequest" "Task" "VisionPrescription")
                        "hl7.fhir.uv.extensions.r4"))
(define extension-definitions
  (list
   ext:cpg-answerValueSetSource
   ext:cpg-assertionExpression
   ext:cpg-caseFeatureOf
   ext:cpg-caseFeaturePertinence
   ext:cpg-caseFeatureType
   ext:cpg-collectWith
   ext:cpg-directionOfRecommendation
   ext:cpg-enabled
   ext:cpg-enrollIn
   ext:cpg-enrolledIn
   ext:cpg-featureExpression
   ext:cpg-generatedFrom
   ext:cpg-goalFor
   ext:cpg-impressionFor
   ext:cpg-inferenceExpression
   ext:cpg-instantiatesCaseFeature
   ext:cpg-isUnenrollment
   ext:cpg-itemImage
   ext:cpg-partOf
   ext:cpg-participantCapabilityStatement
   ext:cpg-pertinent
   ext:cpg-planFor
   ext:cpg-rating
   ext:cpg-rationale
   ext:cpg-reportWith
   ext:cpg-responseImage
   ext:cpg-summaryDefinitionFor
   ext:cpg-summaryFor
   ext:cqf-cqlType
   ext:cqf-expression
   ext:cqf-isEmptyList
   ext:cqf-library
   ext:cqf-messages
   ext:cqf-qualityOfEvidence
   ext:cqf-strengthOfRecommendation
   ext:request-doNotPerform
   ext:resource-pertainsToGoal
   ext:targetConstraint
   ext:workflow-instantiatesCanonical
   ext:workflow-shallComplyWith))
