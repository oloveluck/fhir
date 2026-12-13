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
(define constraints '("fhir" "reasoning/constraints.rkt"))
(define defined '("fhir" "reasoning/defined-operation.rkt"))
(define proposals '("fhir" "reasoning/proposals.rkt"))
(define triggers '("fhir" "reasoning/triggers.rkt"))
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
   ;; ---- a definition's constraints on what instantiates it (reasoning/constraints.rkt) ----------------
   (rows 'extension 'constraint 'yes
         (list "targetConstraint" (at constraints "target-constraints") "at a definition's root: held on the resources that instantiate it, in any expression language; a server refuses a write that breaks one of severity error")
         (list "workflow-instantiatesCanonical" (at constraints "instantiated") "how a resource whose type has no element for it names the definition it instantiates")
         (list "workflow-shallComplyWith" (at constraints "instantiated") "the definition whose expectations a resource is to meet"))
   ;; ---- an operation a guide defines, answered by its logic (reasoning/defined-operation.rkt) -----------
   (rows 'extension 'operation 'yes
         (list "cqf-library" (at defined "defined-operation") "on an OperationDefinition: the Library its outputs are read in; on a definition: where its constraints' expressions are read")
         (list "cqf-expression" (at defined "expression-of") "on an operation's out parameter: the expression that is its value"))
   ;; ---- the codes generated with the guide (cpg/codes.rkt) ---------------------------------------------
   (rows 'code-set 'codes 'yes
         (list "action-condition-kind" (at apply-file "applied-actions") "")
         (list "action-selection-behavior" (at hooks-file "cards") "")
         (list "action-type" (at hooks-file "action-kind") "")
         (list "bundle-type" (at apply-file "bundle") "")
         (list "care-plan-intent" (at apply-file "care-plan") "")
         (list "constraint-severity" (at constraints "target-constraints") "")
         (list "goal-status" (at apply-file "applied-goal") "")
         (list "http-verb" (at proposals "proposal-transaction") "")
         (list "issue-severity" (at constraints "findings-outcome") "")
         (list "issue-type" (at constraints "findings-outcome") "also what every issue this code makes is held to (tests/spec-driven-test.rkt)")
         (list "operation-parameter-use" (at hooks-file "library-parameters") "")
         (list "request-intent" (at apply-file "applied-plan") "")
         (list "request-priority" (at hooks-file "indicator") "")
         (list "request-status" (at apply-file "applied-activity") "")
         (list "trigger-type" (at triggers "named-events") "named events and periodic triggers; the data triggers are read and not acted on"))
   (rows 'code-set 'codes 'no
         "anc-reason-for-visit-vs" "cpg-active-condition-vs" "cpg-activity-type-vs" "cpg-casefeature-pertinence-vs"
         "cpg-casefeature-type-vs" "cpg-common-persona-vs" "cpg-common-process-vs" "cpg-recommendation-direction-vs")
   ;; ---- operations -----------------------------------------------------------------------------------
   (rows 'operation 'apply 'yes
         (list "cpg-activitydefinition-apply" (at operations "$cpg-apply-activity") "the request; what could not be computed is its messages")
         (list "cpg-plandefinition-apply" (at operations "$cpg-apply-plan") "a Bundle a subject: the Goals, the group, the requests"))
   (rows 'operation 'case 'no "cpg-common-patient-summary")))

(module+ main (print-features features "about showing a form"))

(module+ test
  (require rackunit "cpg/extensions.rkt" "cpg/operations.rkt" "cpg/codes.rkt" "../kernel/extension-definition.rkt"
           "../kernel/code-set.rkt")
  ;; the table and the code agree, both ways
  (check-equal? (table-problems features
                                (map extension-definition-name extension-definitions)
                                (map (lambda (od) (hash-ref od 'id)) operation-definitions)
                                7
                                #:more (list (cons 'code-set (map code-set-name code-sets))))
                '()))
