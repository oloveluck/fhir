#lang racket/base

;;; features.rkt — what of the Structured Data Capture guide is implemented here, said of EVERY
;;; extension and operation its package gives (sdc/extensions.rkt, sdc/operations.rkt: generated).
;;;
;;;   racket -l fhir/questionnaire/features        prints the table
;;;
;;; The guide's package states what an extension IS (its url, its value's types, where it may
;;; stand) and what an operation TAKES and ANSWERS; that is generated. What a form filler DOES
;;; with them is the guide's prose, and is written by hand in the modules a row points to. This
;;; table is the index between the two, held both ways by its test: a row for each thing the
;;; package gives and none for anything else; each row that says something is done names a
;;; definition its file has; and an extension the hand-written code names is a row that says so.
;;; A newer package regenerated (`raco fhir regen sdc`) fails here until a row says what is done
;;; with what is new.
;;;
;;; A Feature is (feature kind name use state where note)
;;;   kind  : 'extension | 'operation
;;;   name  : the extension's name (the last step of its url) | the operation's code
;;;   use   : what it is for — 'population 'calculation 'behaviour 'scoring 'extraction 'assembly
;;;           'shown (how a form is laid out and shown) 'adaptive 'other
;;;   state : 'yes | 'partly | 'no | 'shown (nothing here shows a form: not in the plan)
;;;           | 'carried (the code names it for what the guide says of it in ANOTHER step — assembly
;;;             checks it, or moves it — and what it means for a form is not done)
;;;   where : (list collection file definition) | #f   the definition to read
;;;   note  : what is and is not done, in a line; "" when the state says it

(require racket/contract racket/list racket/string)

(provide (struct-out feature)
         (contract-out [features (listof feature?)]
                       [feature-named (-> symbol? string? (or/c feature? #f))]))

(struct feature (kind name use state where note) #:transparent)

(define populate '("fhir" "questionnaire/populate.rkt"))
(define operations '("fhir" "questionnaire/operations.rkt"))
(define assemble '("fhir" "questionnaire/assemble.rkt"))
(define extraction '("fhir" "questionnaire/extract.rkt"))
(define response '("fhir" "conformance/questionnaire-response.rkt"))
(define weight '("fhirpath" "weight.rkt"))
(define (at file definition) (append file (list definition)))

(define (rows kind use state . names+)
  ;; each entry a name, or (name where note)
  (for/list ([n (in-list names+)])
    (if (string? n)
        (feature kind n use state #f "")
        (feature kind (car n) use state (cadr n) (caddr n)))))

(define features
  (append
   ;; ---- population -------------------------------------------------------------------------------
   (rows 'extension 'population 'yes
         (list "sdc-questionnaire-launchContext" (at populate "launch-name") "the contexts a caller gives, by the code of `name`")
         (list "variable" (at populate "with-variables") "the form's and each item's, in order; a search's value is its searchset Bundle")
         (list "sdc-questionnaire-itemPopulationContext" (at populate "populated") "a repetition of the group for each value")
         (list "sdc-questionnaire-initialExpression" (at populate "populated") "")
         (list "sdc-questionnaire-observationLinkPeriod" (at populate "observed") "the subject's latest final Observation of the item's code within the period")
         (list "sdc-questionnaire-sourceQueries" (at populate "mapped") "each query a search, answered as a batch-response Bundle")
         (list "sdc-questionnaire-sourceStructureMap" (at populate "mapped") "through StructureMap/$transform; it takes precedence, as the guide says")
         (list "cqf-library" (at populate "scope-of") "the Libraries a form's expressions are read in"))
   (rows 'extension 'population 'partly
         (list "questionnaire-unit" (at populate "answer-of") "a Quantity answers a decimal or integer item only in the item's unit; no unit is converted"))
   (rows 'extension 'population 'no
         "sdc-questionnaire-candidateExpression" "sdc-questionnaire-contextExpression" "cqf-expression"
         "sdc-questionnaireresponse-isSubject")
   (rows 'extension 'calculation 'yes
         (list "sdc-questionnaire-calculatedExpression" (at populate "calculated-items") "over the response, until the values settle; not for an item nested under an answer"))
   ;; ---- a response held to its form ----------------------------------------------------------------
   (rows 'extension 'behaviour 'yes
         (list "sdc-questionnaire-enableWhenExpression" (at response "enabled") "where it is FHIRPath; the validator evaluates it"))
   (rows 'extension 'behaviour 'no
         "sdc-questionnaire-answerOptionsToggleExpression"
         "minLength" "maxDecimalPlaces" "maxSize" "mimeType"
         "questionnaire-minOccurs" "questionnaire-maxOccurs" "sdc-questionnaire-minQuantity" "sdc-questionnaire-maxQuantity"
         "extension-Questionnaire.item.answerConstraint" "questionnaire-optionExclusive"
         "questionnaire-unitOption" "questionnaire-unitValueSet" "sdc-questionnaire-unitOpen" "sdc-questionnaire-unitSupplementalSystem"
         "questionnaire-referenceResource" "questionnaire-referenceProfile"
         "questionnaire-signatureRequired" "questionnaireresponse-signature" "questionnaireresponse-completionMode")
   (rows 'extension 'scoring 'yes
         (list "itemWeight" (at weight "form-weights") "FHIRPath's weight(): the answer's own, the form's options and value sets, the code system's property")
         (list "ordinalValue" (at weight "extension-weight") "the name itemWeight had before: read wherever itemWeight is"))
   ;; ---- extraction and assembly --------------------------------------------------------------------
   (rows 'extension 'extraction 'yes
         (list "sdc-questionnaire-targetStructureMap" (at extraction "extract") "the response through StructureMap/$transform; it takes precedence")
         (list "sdc-questionnaire-observationExtract" (at extraction "observations") "on the form, an item or a code, inherited and overridden; a coded group by its relationship (component, member, derived, independent)")
         (list "sdc-questionnaire-observation-extract-category" (at extraction "categories-of") "the item's or code's, else the nearest ancestor's")
         (list "sdc-questionnaire-observationExtractEntry" (at extraction "observations") "what the entry of an extracted Observation says beside its resource")
         (list "sdc-questionnaire-isSubject" (at extraction "observations") "the answer of such an item is the subject of what its group extracts")
         (list "sdc-questionnaire-templateExtract" (at extraction "templated") "a contained template a resource, once for each repetition of its item")
         (list "sdc-questionnaire-templateExtractBundle" (at extraction "template-bundle-of") "one contained Bundle as the template of the whole result")
         (list "sdc-questionnaire-templateExtractContext" (at extraction "filled") "the part repeated for each value; left out for none")
         (list "sdc-questionnaire-templateExtractValue" (at extraction "filled") "the value put where the extension stands; the element left out for none")
         (list "sdc-questionnaire-definitionExtract" (at extraction "defined") "a resource for the item, of the profile's type; updated when its id is answered")
         (list "sdc-questionnaire-definitionExtractValue" (at extraction "defined") "a fixed or computed value at an element; a choice by the member the value is")
         (list "sdc-questionnaire-extractAllocateId" (at extraction "allocated") "a new urn:uuid in the variable it names, where it stands and below"))
   (rows 'extension 'assembly 'no
        
         "sdc-questionnaire-assembleDefinitionRoot")
   (rows 'extension 'assembly 'yes
         (list "sdc-questionnaire-subQuestionnaire" (at assemble "imported") "the display item gives way to the form's root items, recursively; linkIdPrefix applied")
         (list "sdc-questionnaire-assemble-expectation" (at assemble "root-extensions") "`assemble` becomes `independent`; assemble-root is removed")
         (list "sdc-questionnaire-assembleContext" (at assemble "check-sub!") "the variables a sub-questionnaire needs are in scope where it is referenced")
         (list "sdc-questionnaire-assembledFrom" (at assemble "root-extensions") "every descendant, at the version held"))
   ;; named by assembly for what the guide says of them THERE, and not otherwise done
   (rows 'extension 'behaviour 'carried
         (list "targetConstraint" (at assemble "held") "a sub-questionnaire's goes to the item that held its display item; an element's own constraints become one")
         (list "minValue" (at assemble "element-extensions") "written from a data element's minValue[x]")
         (list "maxValue" (at assemble "element-extensions") "written from a data element's maxValue[x]")
         (list "sdc-questionnaire-answerExpression" (at assemble "defined") "an item with one offers answers of its own"))
   (rows 'extension 'extraction 'carried
         (list "sdc-questionnaire-itemExtractionContext" (at assemble "prohibited") "an error at a sub-questionnaire's root"))
   (rows 'extension 'adaptive 'carried
         (list "sdc-questionnaire-questionnaireAdaptive" (at assemble "check-sub!") "an adaptive form cannot be a sub-questionnaire"))
   (rows 'extension 'other 'carried
         (list "sdc-questionnaire-preferredTerminologyServer" (at assemble "prohibited") "an error at a sub-questionnaire's root")
         (list "sdc-questionnaire-endpoint" (at assemble "aligned-extensions") "a sub-questionnaire's agrees with its parent's")
         (list "sdc-questionnaire-performerType" (at assemble "aligned-extensions") "a sub-questionnaire's agrees with its parent's"))
   (rows 'extension 'shown 'carried
         (list "sdc-questionnaire-entryMode" (at assemble "aligned-extensions") "a sub-questionnaire's agrees with its parent's")
         (list "sdc-rendering-criticalExtension" (at assemble "aligned-extensions") "a sub-questionnaire's agrees with its parent's"))
   ;; ---- how a form is shown -------------------------------------------------------------------------
   (rows 'extension 'shown 'shown
         "questionnaire-choiceOrientation" "questionnaire-displayCategory" "questionnaire-hidden" "questionnaire-itemControl"
         "questionnaire-optionPrefix" "questionnaire-sliderStepValue" "questionnaire-supportHyperlink" "questionnaire-usageMode"
         "rendering-markdown" "rendering-style" "rendering-xhtml" "display" "designNote" "entryFormat"
         "extension-Questionnaire.item.disabledDisplay"
         "sdc-questionnaire-choiceColumn" "sdc-questionnaire-collapsible" "sdc-questionnaire-columnCount"
         "sdc-questionnaire-itemAnswerMedia" "sdc-questionnaire-itemMedia" "sdc-questionnaire-keyboard" "sdc-questionnaire-openLabel"
         "sdc-questionnaire-optionalDisplay" "sdc-questionnaire-shortText" "sdc-questionnaire-width")
   ;; ---- the rest -------------------------------------------------------------------------------------
   (rows 'extension 'other 'no
         "alternate-reference" "artifact-copyrightLabel" "artifact-versionAlgorithm" "extension-Questionnaire.subjectType"
         "preferredTerminologyServer"
         "sdc-questionnaire-lookupQuestionnaire" "sdc-servicerequest-questionnaire"
         "workflow-adheresTo" "workflow-triggeredBy")
   ;; ---- operations -----------------------------------------------------------------------------------
   (rows 'operation 'population 'yes
         (list "populate" (at operations "$populate") "`dataEndpoint` is refused by name"))
   (rows 'operation 'shown 'shown "populatehtml" "populatelink")
   (rows 'operation 'extraction 'yes
         (list "extract" (at operations "$extract") "by a StructureMap, templates, definitions and observations; a response that cannot be extracted is refused with every error"))
   (rows 'operation 'assembly 'yes
         (list "assemble" (at operations "$assemble") "sub-questionnaires, library items and data elements; a form that cannot be assembled is refused with every error"))
   (rows 'operation 'adaptive 'no "next-question")
   (rows 'operation 'other 'no "process-response")))

(define (feature-named kind name)
  (findf (lambda (f) (and (eq? (feature-kind f) kind) (equal? (feature-name f) name))) features))

(module+ main
  (for ([f (in-list features)])
    (printf "~a ~a  ~a  ~a~a~a\n"
            (if (eq? (feature-kind f) 'operation) "$" " ")
            (string-append (feature-name f) (make-string (max 1 (- 52 (string-length (feature-name f)))) #\space))
            (string-append (symbol->string (feature-use f)) (make-string (max 1 (- 12 (string-length (symbol->string (feature-use f))))) #\space))
            (string-append (symbol->string (feature-state f)) (make-string (max 1 (- 7 (string-length (symbol->string (feature-state f))))) #\space))
            (if (feature-where f) (format "~a ~a" (cadr (feature-where f)) (caddr (feature-where f))) "")
            (if (string=? (feature-note f) "") "" (string-append "  — " (feature-note f)))))
  (define (count-of state) (count (lambda (f) (eq? (feature-state f) state)) features))
  (printf "\n~a features: ~a done, ~a in part, ~a carried by another step, ~a not, ~a about showing a form\n"
          (length features) (count-of 'yes) (count-of 'partly) (count-of 'carried) (count-of 'no) (count-of 'shown)))

(module+ test
  (require rackunit racket/file racket/port
           "sdc/extensions.rkt" "sdc/operations.rkt" "../kernel/extension-definition.rkt")
  (define (names kind) (sort (for/list ([f (in-list features)] #:when (eq? (feature-kind f) kind)) (feature-name f)) string<?))

  (test-case "a row for each extension the package gives, and for nothing else"
    (check-equal? (names 'extension) (sort (map extension-definition-name extension-definitions) string<?))
    (check-false (check-duplicates (names 'extension))))

  (test-case "a row for each operation the package defines, and for nothing else"
    (check-equal? (names 'operation) (sort (map (lambda (od) (hash-ref od 'code)) operation-definitions) string<?))
    (check-false (check-duplicates (names 'operation))))

  ;; file-of : where -> path | #f   (a package that is not installed: nothing to hold the row to)
  (define (file-of where)
    (with-handlers ([exn:fail? (lambda (_) #f)])
      (let ([p (collection-file-path (cadr where) (car where))]) (and (file-exists? p) p))))

  (test-case "a row that says something is done names a definition its file has; one that says nothing is done names none"
    (for ([f (in-list features)])
      (case (feature-state f)
        [(yes partly carried)
         (check-not-false (feature-where f) (feature-name f))
         (define file (file-of (feature-where f)))
         (when file
           (check-true (regexp-match? (regexp (string-append "[(]define [(]?" (regexp-quote (caddr (feature-where f))) "[ )\n]"))
                                      (file->string file))
                       (format "~a: ~a defines no ~a" (feature-name f) (cadr (feature-where f)) (caddr (feature-where f)))))]
        [else (check-false (feature-where f) (feature-name f))])))

  (test-case "the extensions the hand-written code names are the rows that say something is done"
    ;; `ext:<name>` in the files the rows point to, against the rows
    (define files (remove-duplicates (filter values (for/list ([f (in-list features)] #:when (feature-where f)) (file-of (feature-where f))))))
    (define named
      (remove-duplicates
       (for*/list ([file (in-list files)]
                   [m (in-list (regexp-match* #px"ext:([A-Za-z0-9.-]+)" (file->string file) #:match-select cadr))])
         m)))
    (define done (for/list ([f (in-list features)] #:when (and (eq? (feature-kind f) 'extension) (memq (feature-state f) '(yes partly carried)))) (feature-name f)))
    (for ([n (in-list named)])
      (check-not-false (member n done) (format "~a is named in the code and its row does not say it is done" n)))
    (when (= (length files) 6)   ; every package the rows point into is installed
      (for ([n (in-list done)])
        (check-not-false (member n named) (format "~a's row says it is done and no code names it" n))))))
