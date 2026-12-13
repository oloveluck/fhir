#lang racket/base

;;; features.rkt — what of the Clinical Practice Guidelines guide (CPG 2.0.0) is implemented here,
;;; said of EVERY extension and operation its package gives (cpg/extensions.rkt, cpg/operations.rkt:
;;; generated, with three extensions of FHIR's own that applying a definition writes).
;;;
;;;   racket -l fhir/reasoning/features        prints the table
;;;
;;; kernel/feature-table.rkt says what a table is and what it is held to. A Feature's use here:
;;; 'apply (applying an activity or a plan), 'case (case features, inferences and summaries),
;;; 'enrollment, 'recommendation (what a recommendation says of itself), 'form, and an operation is
;;; named by its definition's id (the guide defines `apply` twice).

(require racket/contract racket/list "../kernel/feature-table.rkt")

(provide (struct-out feature)
         (contract-out [features (listof feature?)]))

(define apply-file '("fhir" "reasoning/apply.rkt"))
(define operations '("fhir" "reasoning/operations.rkt"))
(define hooks-file '("fhir" "reasoning/hooks.rkt"))
(define (at file definition) (append file (list definition)))

(define features
  (append
   ;; ---- applying a definition ----------------------------------------------------------------------
   (rows 'extension 'apply 'yes
         (list "cqf-messages" (at operations "with-messages") "what could not be computed, as an OperationOutcome the result contains")
         (list "resource-pertainsToGoal" (at apply-file "with-goals") "in CPG's Bundle, a plan's group names the Goals made from its goal definitions")
         (list "request-doNotPerform" (at apply-file "applied-activity") "a prohibition on a request type with no element for one (a Task)"))
   ;; ---- a hook call's inputs (reasoning/hooks.rkt) ---------------------------------------------------
   (rows 'extension 'hooks 'yes
         (list "cqf-cqlType" (at hooks-file "library-parameters") "a Library's parameter given the hook's resources: a list, whatever their number")
         (list "cqf-isEmptyList" (at hooks-file "library-parameters") "the same parameter when the hook brings no such resource: a list of none"))
   (rows 'extension 'apply 'no
         "cpg-enabled"          ; a definition switched off is applied as any other
         "cpg-partOf"           ; which plan or pathway a definition is part of
         "cpg-rationale"
         "cpg-collectWith"      ; the form a collect-information Task is done with: not put on the Task
         "cpg-reportWith"
         "cpg-enrollIn"
         "cpg-isUnenrollment")
   ;; ---- case features, inferences, summaries -------------------------------------------------------
   (rows 'extension 'case 'no
         "cpg-caseFeatureOf" "cpg-caseFeaturePertinence" "cpg-caseFeatureType" "cpg-featureExpression"
         "cpg-assertionExpression" "cpg-inferenceExpression" "cpg-instantiatesCaseFeature" "cpg-pertinent"
         "cpg-generatedFrom" "cpg-impressionFor" "cpg-summaryDefinitionFor" "cpg-summaryFor")
   (rows 'extension 'enrollment 'no "cpg-enrolledIn" "cpg-participantCapabilityStatement")
   (rows 'extension 'recommendation 'no
         "cpg-directionOfRecommendation" "cpg-rating" "cqf-qualityOfEvidence" "cqf-strengthOfRecommendation"
         "cpg-goalFor" "cpg-planFor")
   (rows 'extension 'form 'no "cpg-answerValueSetSource" "cpg-itemImage" "cpg-responseImage")
   ;; ---- operations -----------------------------------------------------------------------------------
   (rows 'operation 'apply 'yes
         (list "cpg-activitydefinition-apply" (at operations "$cpg-apply-activity") "the request; what could not be computed is its messages")
         (list "cpg-plandefinition-apply" (at operations "$cpg-apply-plan") "a Bundle a subject: the Goals, the group, the requests"))
   (rows 'operation 'case 'no "cpg-common-patient-summary")))

(module+ main (print-features features "about showing a form"))

(module+ test
  (require rackunit "cpg/extensions.rkt" "cpg/operations.rkt" "../kernel/extension-definition.rkt")
  ;; the table and the code agree, both ways
  (check-equal? (table-problems features
                                (map extension-definition-name extension-definitions)
                                (map (lambda (od) (hash-ref od 'id)) operation-definitions)
                                2)
                '()))
