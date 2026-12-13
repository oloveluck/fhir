#lang racket/base
;;; GENERATED — DO NOT EDIT (verified by raco fhir check).
;; The package's OperationDefinitions as data + scaffold constructors: each
;; <code>-operation takes ONLY the handler `(in req) -> node` and yields the
;; operation-entry list for build-app's #:operations (levels/targets from the OD).
(require json (only-in fhir/kernel/operation-entry operation-entry))
(provide operation-definitions
         assemble-definition assemble-operation
         next-question-definition next-question-operation
         populate-definition populate-operation
         populatehtml-definition populatehtml-operation
         populatelink-definition populatelink-operation
         process-response-definition process-response-operation
         extract-definition extract-operation)
(define assemble-definition
  (string->jsexpr
   "{
  \"code\": \"assemble\",
  \"contact\": [
    {
      \"name\": \"HL7 International / FHIR Infrastructure\",
      \"telecom\": [
        {
          \"system\": \"url\",
          \"value\": \"http://www.hl7.org/Special/committees/fiwg\"
        }
      ]
    },
    {
      \"telecom\": [
        {
          \"system\": \"url\",
          \"value\": \"http://www.hl7.org/Special/committees/fiwg\"
        }
      ]
    }
  ],
  \"date\": \"2026-03-24T16:16:08+11:00\",
  \"description\": \"The $assemble operation takes a modular questionnaire (one that references sub-questionnaires and/or relies on definition elements to contain the content for item definitions) and produces the equivalent fully-inline Questionnaire.  Full details on the process can be found [here](modular.html).\",
  \"extension\": [
    {
      \"url\": \"http://hl7.org/fhir/StructureDefinition/structuredefinition-wg\",
      \"valueCode\": \"fhir\"
    },
    {
      \"_valueInteger\": {
        \"extension\": [
          {
            \"url\": \"http://hl7.org/fhir/StructureDefinition/structuredefinition-conformance-derivedFrom\",
            \"valueCanonical\": \"http://hl7.org/fhir/uv/sdc/ImplementationGuide/hl7.fhir.uv.sdc\"
          }
        ]
      },
      \"url\": \"http://hl7.org/fhir/StructureDefinition/structuredefinition-fmm\",
      \"valueInteger\": 4
    },
    {
      \"_valueCode\": {
        \"extension\": [
          {
            \"url\": \"http://hl7.org/fhir/StructureDefinition/structuredefinition-conformance-derivedFrom\",
            \"valueCanonical\": \"http://hl7.org/fhir/uv/sdc/ImplementationGuide/hl7.fhir.uv.sdc\"
          }
        ]
      },
      \"url\": \"http://hl7.org/fhir/StructureDefinition/structuredefinition-standards-status\",
      \"valueCode\": \"trial-use\"
    }
  ],
  \"id\": \"Questionnaire-assemble\",
  \"inputProfile\": \"http://hl7.org/fhir/uv/sdc/StructureDefinition/parameters-questionnaire-assemble-in\",
  \"instance\": true,
  \"jurisdiction\": [
    {
      \"coding\": [
        {
          \"code\": \"001\",
          \"display\": \"World\",
          \"system\": \"http://unstats.un.org/unsd/methods/m49/m49.htm\"
        }
      ]
    }
  ],
  \"kind\": \"operation\",
  \"name\": \"SDCAssemble\",
  \"parameter\": [
    {
      \"documentation\": \"The [Modular Questionnaire](StructureDefinition-sdc-questionnaire-modular.html) to assemble the content of. Can be provided as a canonical for the questionnaire, a questionnaire reference, or directly as a questionnaire resource.\",
      \"extension\": [
        {
          \"url\": \"http://hl7.org/fhir/StructureDefinition/operationdefinition-allowed-type\",
          \"valueUri\": \"uri\"
        },
        {
          \"url\": \"http://hl7.org/fhir/StructureDefinition/operationdefinition-allowed-type\",
          \"valueUri\": \"Reference\"
        },
        {
          \"url\": \"http://hl7.org/fhir/StructureDefinition/operationdefinition-allowed-type\",
          \"valueUri\": \"Questionnaire\"
        }
      ],
      \"max\": \"1\",
      \"min\": 1,
      \"name\": \"questionnaire\",
      \"type\": \"Element\",
      \"use\": \"in\"
    },
    {
      \"documentation\": \"The fully assembled [Questionnaire](StructureDefinition-sdc-questionnaire.html) with all subQuestionnaires inlined and all items with item.definitions have had relevant metadata propagated into the item.\",
      \"max\": \"1\",
      \"min\": 0,
      \"name\": \"return\",
      \"type\": \"Resource\",
      \"use\": \"out\"
    },
    {
      \"documentation\": \"The OperationOutcome indicating any warnings or information messages with the assembly process\",
      \"max\": \"1\",
      \"min\": 0,
      \"name\": \"outcome\",
      \"type\": \"Resource\",
      \"use\": \"out\"
    }
  ],
  \"publisher\": \"HL7 International / FHIR Infrastructure\",
  \"resource\": [
    \"Questionnaire\"
  ],
  \"resourceType\": \"OperationDefinition\",
  \"status\": \"active\",
  \"system\": false,
  \"title\": \"Assemble Modular Questionnaire Operation\",
  \"type\": true,
  \"url\": \"http://hl7.org/fhir/uv/sdc/OperationDefinition/Questionnaire-assemble\",
  \"version\": \"4.0.0\"
}"))
(define (assemble-operation handler)
  (define code "assemble")
  (list (operation-entry 'type code "Questionnaire" handler)
        (operation-entry 'instance code "Questionnaire" handler)))
(define next-question-definition
  (string->jsexpr
   "{
  \"code\": \"next-question\",
  \"comment\": \"To return a calculated score for the questionnaire or group of items, the service may return a `readOnly` question with the score value in the corresponding QuestionnaireResponse.item.  The extension `questionnaire-hidden` can be included on the Questionnaire.item to indicate to the client that it should not be displayed to the end user\",
  \"contact\": [
    {
      \"name\": \"HL7 International / FHIR Infrastructure\",
      \"telecom\": [
        {
          \"system\": \"url\",
          \"value\": \"http://www.hl7.org/Special/committees/fiwg\"
        }
      ]
    },
    {
      \"telecom\": [
        {
          \"system\": \"url\",
          \"value\": \"http://www.hl7.org/Special/committees/fiwg\"
        }
      ]
    }
  ],
  \"date\": \"2018-08-29\",
  \"description\": \"The Next Question operation is used for *adaptive questionnaires* - forms where the next question (or set of questions) is based on previous answers.  The result of this operation is to return an updated QuestionnaireResponse with a contained Questionnaire that includes the next question (or set of questions).  It might also include display items with instructions and/or read-only questions containing calculated scores.  This operation uses the [QuestionnaireResponse](http://hl7.org/fhir/R4/questionnaireresponse.html) resource with a [*contained*](http://hl7.org/fhir/R4/references.html#contained) [Questionnaire](http://hl7.org/fhir/R4/questionnaire.html) as both the input and output parameter. The client initiates and queries for the next question by including the answers to all required questions in the questionnaire to that point.  The Server updates the contained Questionnaire in the QuestionnaireResponse in the with the next question or set of questions and any needed instruction or score items.  When the questionnaire is complete, the Server updates the `QuestionnaireResponse.status` resource parameter to `complete`.  If completion of the questionnaire has exceeded any time limit, the Server may return an [OperationOutcome](http://hl7.org/fhir/R4/operationoutcome.html) with an error.\",
  \"extension\": [
    {
      \"url\": \"http://hl7.org/fhir/StructureDefinition/structuredefinition-wg\",
      \"valueCode\": \"fhir\"
    },
    {
      \"_valueInteger\": {
        \"extension\": [
          {
            \"url\": \"http://hl7.org/fhir/StructureDefinition/structuredefinition-conformance-derivedFrom\",
            \"valueCanonical\": \"http://hl7.org/fhir/uv/sdc/ImplementationGuide/hl7.fhir.uv.sdc\"
          }
        ]
      },
      \"url\": \"http://hl7.org/fhir/StructureDefinition/structuredefinition-fmm\",
      \"valueInteger\": 4
    },
    {
      \"_valueCode\": {
        \"extension\": [
          {
            \"url\": \"http://hl7.org/fhir/StructureDefinition/structuredefinition-conformance-derivedFrom\",
            \"valueCanonical\": \"http://hl7.org/fhir/uv/sdc/ImplementationGuide/hl7.fhir.uv.sdc\"
          }
        ]
      },
      \"url\": \"http://hl7.org/fhir/StructureDefinition/structuredefinition-standards-status\",
      \"valueCode\": \"trial-use\"
    }
  ],
  \"id\": \"Questionnaire-next-question\",
  \"inputProfile\": \"http://hl7.org/fhir/uv/sdc/StructureDefinition/parameters-questionnaire-next-question-in\",
  \"instance\": false,
  \"jurisdiction\": [
    {
      \"coding\": [
        {
          \"code\": \"001\",
          \"display\": \"World\",
          \"system\": \"http://unstats.un.org/unsd/methods/m49/m49.htm\"
        }
      ]
    }
  ],
  \"kind\": \"operation\",
  \"name\": \"SDCNextQuestion\",
  \"outputProfile\": \"http://hl7.org/fhir/uv/sdc/StructureDefinition/parameters-questionnaire-next-question-out\",
  \"parameter\": [
    {
      \"documentation\": \"The [Adaptive QuestionnaireResponse Profile](StructureDefinition-sdc-questionnaireresponse-adapt.html) of the QuestionnaireResponse resource with a *contained* Questionnaire.  When invoking the operation for the first time, neither the QuestionnaireResponse nor the contained Questionnaire will have any items, as no questions are yet known.  In subsequent calls, the QuestionnaireResponse will include answers to all required questions asked so far and the contained QuestionnaireResponse will remain the same as provided back from the operation in the preceding response.\",
      \"max\": \"1\",
      \"min\": 1,
      \"name\": \"questionnaire-response\",
      \"type\": \"QuestionnaireResponse\",
      \"use\": \"in\"
    },
    {
      \"documentation\": \"The [Adaptive QuestionnaireResponse Profile](StructureDefinition-sdc-questionnaireresponse-adapt.html) of the QuestionnaireResponse resource with a *contained* Questionnaire.  The Server updates the QuestionnaireResponse's contained Questionnaire by appending with the next question or questions items and any score or instruction items and returns the QuestionnaireResponse (with all answers completed thus far plus any calculated scores) as this parameter.  When the questionnaire is complete, the Server updates the status of the QuestionnaireResponse resource parameter to `complete`.\",
      \"max\": \"1\",
      \"min\": 1,
      \"name\": \"return\",
      \"type\": \"QuestionnaireResponse\",
      \"use\": \"out\"
    }
  ],
  \"publisher\": \"HL7 International / FHIR Infrastructure\",
  \"resource\": [
    \"Questionnaire\"
  ],
  \"resourceType\": \"OperationDefinition\",
  \"status\": \"active\",
  \"system\": false,
  \"title\": \"Adaptive Questionnaire - Next Question Operation\",
  \"type\": true,
  \"url\": \"http://hl7.org/fhir/uv/sdc/OperationDefinition/Questionnaire-next-question\",
  \"version\": \"4.0.0\"
}"))
(define (next-question-operation handler)
  (define code "next-question")
  (list (operation-entry 'type code "Questionnaire" handler)))
(define populate-definition
  (string->jsexpr
   "{
  \"code\": \"populate\",
  \"comment\": \"While it is theoretically possible for a [QuestionnaireResponse](http://hl7.org/fhir/R4/questionnaireresponse.html) instance to be completely auto-populated and submitted without human review, the intention of this transaction is merely to reduce redundant data entry.  A client **SHOULD** ensure that a human submitter has an opportunity to review the auto-populated answers to confirm correctness as well as to complete or expand on information provided by the auto-population process.  When creating an \\\"empty\\\" questionnaire, the general algorithm is to create a QuestionnaireResponse with one item for every item in the source Questionnaire, including items with \\\"enableWhen\\\", \\\"display\\\" items, etc.  If a question has a default, the default answer should be populated.  And the QuestionnaireResponse should point back to the originating Questionnaire.  Repeating items will typically only include a single repetition.  Other extensions and/or elements may also be populated if the system is aware of appropriate values.  Complex form designs with conditional logic or tight constraints on cardinalities may be challenging to auto-populate.  A server MAY choose to traverse the questionnaire as if it were a human respondent, answering only those questions that are enabled based on previously answered questions.  However, doing so may result in minimal population.  Alternatively, systems may choose to populate all known answers, independent of dependencies and other constraints.  This may cause questions to be answered that should not be answered.  It will be up to the client to appropriately prune the final populated questionnaire once human review has taken place.  Invoking this operation with the `content` parameter may involve the disclosure of personally identifiable healthcare information to the system which is performing the population process.  No such disclosures should be made unless the system on which the operation is being invoked is a \\\"trusted\\\" system and appropriate agreements are in place to protect the confidentiality of any information shared with that system.\",
  \"contact\": [
    {
      \"name\": \"HL7 International / FHIR Infrastructure\",
      \"telecom\": [
        {
          \"system\": \"url\",
          \"value\": \"http://www.hl7.org/Special/committees/fiwg\"
        }
      ]
    },
    {
      \"telecom\": [
        {
          \"system\": \"url\",
          \"value\": \"http://www.hl7.org/Special/committees/fiwg\"
        }
      ]
    }
  ],
  \"date\": \"2018-08-19T21:48:56+10:00\",
  \"description\": \"Generates a [QuestionnaireResponse](http://hl7.org/fhir/R4/questionnaireresponse.html) instance  based on a specified [Questionnaire](http://hl7.org/fhir/R4/questionnaire.html), filling in answers to questions where possible based on information provided as part of the operation or already known by the server about the subject of the [Questionnaire](http://hl7.org/fhir/R4/questionnaire.html).\\n\\nIf the operation is not called at the instance level, one and only one of the identifier, questionnaire or questionnaireRef `in` parameters must be provided.\\n\\nIf called at the instance level, these parameters will be ignored.\\nThe response will contain a [QuestionnaireResponse](http://hl7.org/fhir/R4/questionnaireresponse.html) instance based on the specified [Questionnaire](http://hl7.org/fhir/R4/questionnaire.html) and/or an [OperationOutcome](http://hl7.org/fhir/R4/operationoutcome.html) resource with errors or warnings.\\n\\nThe [QuestionnaireResponse](http://hl7.org/fhir/R4/questionnaireresponse.html) instance will be populated with an unanswered set of questions following the group and question structure of the specified [Questionnaire](http://hl7.org/fhir/R4/questionnaire.html).\\n\\nIf  *content* parameters were specified or the *local* parameter was set to true, some of the questions may have answers filled in as well.  In the case of repeating questions or groups, typically only one repetition will be provided unless answer values exist that would support populating multiple repetitions.  \\n\\nPopulation of the [QuestionnaireResponse](http://hl7.org/fhir/R4/questionnaireresponse.html) with appropriate data is dependent on the questions and/or groups in the [Questionnaire](http://hl7.org/fhir/R4/questionnaire.html) having metadata that allows the server to recognize the questions.  Guidance on mechanisms to perform population can be found [here](populate.html).  \\nRegardless of the mechanism used to link the questions in a questionnaire to a \\\\\\\"known\\\\\\\" mappable concept, solutions using this operation should ensure that the details of the question and associated linkage element are sufficiently similar as to safely allow auto-population; i.e. the question text and context must be sufficiently the same, the value set for the question must fall within the value set for the mapped element, the data types must be the same or convertible, etc.\\\"\\n\",
  \"extension\": [
    {
      \"url\": \"http://hl7.org/fhir/StructureDefinition/structuredefinition-wg\",
      \"valueCode\": \"fhir\"
    },
    {
      \"_valueInteger\": {
        \"extension\": [
          {
            \"url\": \"http://hl7.org/fhir/StructureDefinition/structuredefinition-conformance-derivedFrom\",
            \"valueCanonical\": \"http://hl7.org/fhir/uv/sdc/ImplementationGuide/hl7.fhir.uv.sdc\"
          }
        ]
      },
      \"url\": \"http://hl7.org/fhir/StructureDefinition/structuredefinition-fmm\",
      \"valueInteger\": 4
    },
    {
      \"_valueCode\": {
        \"extension\": [
          {
            \"url\": \"http://hl7.org/fhir/StructureDefinition/structuredefinition-conformance-derivedFrom\",
            \"valueCanonical\": \"http://hl7.org/fhir/uv/sdc/ImplementationGuide/hl7.fhir.uv.sdc\"
          }
        ]
      },
      \"url\": \"http://hl7.org/fhir/StructureDefinition/structuredefinition-standards-status\",
      \"valueCode\": \"trial-use\"
    }
  ],
  \"id\": \"Questionnaire-populate\",
  \"inputProfile\": \"http://hl7.org/fhir/uv/sdc/StructureDefinition/parameters-questionnaire-populate-in\",
  \"instance\": true,
  \"jurisdiction\": [
    {
      \"coding\": [
        {
          \"code\": \"001\",
          \"display\": \"World\",
          \"system\": \"http://unstats.un.org/unsd/methods/m49/m49.htm\"
        }
      ]
    }
  ],
  \"kind\": \"operation\",
  \"name\": \"SDCPopulateQuestionnaire\",
  \"outputProfile\": \"http://hl7.org/fhir/uv/sdc/StructureDefinition/parameters-questionnaire-populate-out\",
  \"parameter\": [
    {
      \"documentation\": \"A logical questionnaire identifier (i.e. `Questionnaire.identifier`). The server must know the questionnaire or be able to retrieve it from other known repositories.\",
      \"max\": \"1\",
      \"min\": 0,
      \"name\": \"identifier\",
      \"type\": \"Identifier\",
      \"use\": \"in\"
    },
    {
      \"documentation\": \"The Questionnaire to populate the response. Can be provided as a canonical for the questionnaire, a questionnaire reference, or directly as a questionnaire resource.\",
      \"extension\": [
        {
          \"url\": \"http://hl7.org/fhir/StructureDefinition/operationdefinition-allowed-type\",
          \"valueUri\": \"uri\"
        },
        {
          \"url\": \"http://hl7.org/fhir/StructureDefinition/operationdefinition-allowed-type\",
          \"valueUri\": \"Reference\"
        },
        {
          \"url\": \"http://hl7.org/fhir/StructureDefinition/operationdefinition-allowed-type\",
          \"valueUri\": \"Questionnaire\"
        }
      ],
      \"max\": \"1\",
      \"min\": 0,
      \"name\": \"questionnaire\",
      \"type\": \"Element\",
      \"use\": \"in\"
    },
    {
      \"documentation\": \"The resource that is to be the *QuestionnaireResponse.subject*. The [QuestionnaireResponse](http://hl7.org/fhir/R4/questionnaireresponse.html) instance will reference the provided subject.  In addition, if the *local* parameter is set to true, server information about the specified subject will be used to populate the instance.\",
      \"max\": \"1\",
      \"min\": 0,
      \"name\": \"subject\",
      \"type\": \"Reference\",
      \"use\": \"in\"
    },
    {
      \"documentation\": \"Resources containing information to be used to help populate the [QuestionnaireResponse](http://hl7.org/fhir/R4/questionnaireresponse.html).  These will typically be FHIR resources, though alternative population mechanisms might allow consumption of binaries containing FHIR documents, CDA documents or other source materials.  Servers might not support all possible source materials and may ignore materials they do not recognize.  (They MAY provide warnings if ignoring submitted resources.) This conveys launchContext and root-level variables with x-fhir-query expression content used by the Questionnaire to the operation. Where x-fhir-query expression variables are passed as context, the name is the variable name and the value is the search result Bundle.  NOTE: Only root-level x-fhir-query expressions can be passed.  Variables declared elsewhere in the Questionnaire cannot.  Also, the FHIRPath expressions within the x-fhir-query cannot be dependent (directly or indirectly) on questionnaire answers.\",
      \"max\": \"*\",
      \"min\": 0,
      \"name\": \"context\",
      \"part\": [
        {
          \"documentation\": \"The name of the launchContext or root Questionnaire variable the passed content should be used as for population purposes.  The name SHALL correspond to a launchContext or variable declared at the root of the Questionnaire. Allowed names include 'sourceQueries', which specifies that the context is the results of executing the queries in the sdc-questionnaire-sourceQueries extension.\",
          \"max\": \"1\",
          \"min\": 1,
          \"name\": \"name\",
          \"type\": \"string\",
          \"use\": \"in\"
        },
        {
          \"documentation\": \"The actual resource (or resources) to use as the value of the launchContext or variable. The content should be provided as a resource if the server performing the population may not have access to the content or the content is not available for RESTful retrieval (e.g. it's a search-response Bundle).\",
          \"extension\": [
            {
              \"url\": \"http://hl7.org/fhir/StructureDefinition/operationdefinition-allowed-type\",
              \"valueUri\": \"Reference\"
            },
            {
              \"url\": \"http://hl7.org/fhir/StructureDefinition/operationdefinition-allowed-type\",
              \"valueUri\": \"Resource\"
            }
          ],
          \"max\": \"*\",
          \"min\": 1,
          \"name\": \"content\",
          \"type\": \"Element\",
          \"use\": \"in\"
        }
      ],
      \"use\": \"in\"
    },
    {
      \"documentation\": \"Endpoint allows for specification of headers such as authorization token that are needed for the service executing the operation to access the URI.\",
      \"extension\": [
        {
          \"url\": \"http://hl7.org/fhir/StructureDefinition/operationdefinition-allowed-type\",
          \"valueUri\": \"uri\"
        },
        {
          \"url\": \"http://hl7.org/fhir/StructureDefinition/operationdefinition-allowed-type\",
          \"valueUri\": \"Reference\"
        },
        {
          \"url\": \"http://hl7.org/fhir/StructureDefinition/operationdefinition-allowed-type\",
          \"valueUri\": \"Endpoint\"
        }
      ],
      \"max\": \"1\",
      \"min\": 0,
      \"name\": \"dataEndpoint\",
      \"type\": \"Element\",
      \"use\": \"in\"
    },
    {
      \"documentation\": \"In situations where a dataEndpoint is not accessible, this conveys the data that meets the Library.dataRequirement specifications. The union (no duplicates) of all resources found when evaluating all dataRequirements for all Libraries will be provided in a single collection Bundle with no specific order. This element can only be populated if the sender can execute and return the full result set for all data requirements for all Libraries.\",
      \"max\": \"1\",
      \"min\": 0,
      \"name\": \"data\",
      \"type\": \"Bundle\",
      \"use\": \"in\"
    },
    {
      \"documentation\": \"If specified and set to `true` (and the server is capable), the server should use what resources and other knowledge it has about the referenced subject when pre-populating answers to questions.\",
      \"max\": \"1\",
      \"min\": 0,
      \"name\": \"local\",
      \"type\": \"boolean\",
      \"use\": \"in\"
    },
    {
      \"documentation\": \"The partially (or fully)-populated set of answers for the specified Questionnaire\",
      \"max\": \"1\",
      \"min\": 1,
      \"name\": \"response\",
      \"type\": \"QuestionnaireResponse\",
      \"use\": \"out\"
    },
    {
      \"documentation\": \"A list of hints and warnings about problems encountered while populating the questionnaire. These might be show to the user as an advisory note. Note: if the questionnaire cannot be populated at all, then the operation should fail, and an OperationOutcome is returned directly with the failure, rather than using this parameter\",
      \"max\": \"1\",
      \"min\": 0,
      \"name\": \"issues\",
      \"type\": \"OperationOutcome\",
      \"use\": \"out\"
    }
  ],
  \"publisher\": \"HL7 International / FHIR Infrastructure\",
  \"resource\": [
    \"Questionnaire\"
  ],
  \"resourceType\": \"OperationDefinition\",
  \"status\": \"active\",
  \"system\": false,
  \"title\": \"Populate Questionnaire\",
  \"type\": true,
  \"url\": \"http://hl7.org/fhir/uv/sdc/OperationDefinition/Questionnaire-populate\",
  \"version\": \"4.0.0\"
}"))
(define (populate-operation handler)
  (define code "populate")
  (list (operation-entry 'type code "Questionnaire" handler)
        (operation-entry 'instance code "Questionnaire" handler)))
(define populatehtml-definition
  (string->jsexpr
   "{
  \"code\": \"populatehtml\",
  \"comment\": \"While it is theoretically possible for an HTML form to be completely auto-populated and submitted without human review, the intention of this transaction is merely to reduce redundant data entry.  The HTML form **SHOULD** ensure that a human submitter has an opportunity to review the auto-populated answers to confirm correctness as well as to complete or expand on information provided by the auto-population process.  Complex form designs with conditional logic or tight constraints on cardinalities may be challenging to auto-populate.  A server MAY choose to traverse the questionnaire as if it were a human respondent, answering only those questions that are enabled based on previously answered questions.  However, doing so may result in minimal population.  Alternatively, systems may choose to populate all known answers, independent of dependencies and other constraints.  This may cause questions to be answered that should not be answered.  The generated HTML form is responsible for pruning the final populated questionnaire once human review has taken place.  Invoking this operation with the `content` parameter may involve the disclosure of personally identifiable healthcare information to the system which is performing the population process.  No such disclosures should be made unless the system on which the operation is being invoked is a \\\"trusted\\\" system and appropriate agreements are in place to protect the confidentiality of any information shared with that system.\",
  \"contact\": [
    {
      \"name\": \"HL7 International / FHIR Infrastructure\",
      \"telecom\": [
        {
          \"system\": \"url\",
          \"value\": \"http://www.hl7.org/Special/committees/fiwg\"
        }
      ]
    },
    {
      \"telecom\": [
        {
          \"system\": \"url\",
          \"value\": \"http://www.hl7.org/Special/committees/fiwg\"
        }
      ]
    }
  ],
  \"date\": \"2018-08-19T21:48:56+10:00\",
  \"description\": \"Generates an HTML page as a [Binary](http://hl7.org/fhir/R4/binary.html) instance  based on a specified [Questionnaire](http://hl7.org/fhir/R4/questionnaire.html), filling in answers to questions where possible based on information provided as part of the operation or already known by the server about the subject of the [Questionnaire](http://hl7.org/fhir/R4/questionnaire.html).  If the operation is not called at the instance level, one and only one of the identifier, questionnaire or questionnaireRef `in` parameters must be provided. If called at the instance level, these parameters will be ignored.  The response will contain a [Binary](http://hl7.org/fhir/R4/binary.html) instance containing an HTML page for filling in and submitting the specified [Questionnaire](http://hl7.org/fhir/R4/questionnaire.html) and/or an [OperationOutcome](http://hl7.org/fhir/R4/operationoutcome.html) resource with errors or warnings.  The generated HTML form instance will be populated with an unanswered set of questions following the group and question structure of the specified [Questionnaire](http://hl7.org/fhir/R4/questionnaire.html).  If  *content* parameters were specified or the *local* parameter was set to true, some of the questions may have answers filled in as well.  In the case of repeating questions or groups, typically only one repetition will be provided unless answer values exist that would support populating multiple repetitions.  Population of the HTML form with appropriate data is dependent on the questions and/or groups in the [Questionnaire](http://hl7.org/fhir/R4/questionnaire.html) having metadata that allows the server to recognize the questions.  Guidance on mechanisms to perform population can be found [here](populate.html).  Regardless of the mechanism used to link the questions in a questionnaire to a \\\"known\\\" mappable concept, solutions using this operation should ensure that the details of the question and associated linkage element are sufficiently similar as to safely allow auto-population; i.e. the question text and context must be sufficiently the same, the value set for the question must fall within the value set for the mapped element, the data types must be the same or convertible, etc.\",
  \"extension\": [
    {
      \"_valueCode\": {
        \"extension\": [
          {
            \"url\": \"http://hl7.org/fhir/StructureDefinition/structuredefinition-standards-status-reason\",
            \"valueMarkdown\": \"The $populate-html and $populate-link operations are deprecated due to the lack of known real-world implementations since their introduction, and the adaptive questionnaires possibly having been used instead.\"
          }
        ]
      },
      \"url\": \"http://hl7.org/fhir/StructureDefinition/structuredefinition-standards-status\",
      \"valueCode\": \"deprecated\"
    },
    {
      \"url\": \"http://hl7.org/fhir/StructureDefinition/structuredefinition-wg\",
      \"valueCode\": \"fhir\"
    },
    {
      \"_valueInteger\": {
        \"extension\": [
          {
            \"url\": \"http://hl7.org/fhir/StructureDefinition/structuredefinition-conformance-derivedFrom\",
            \"valueCanonical\": \"http://hl7.org/fhir/uv/sdc/ImplementationGuide/hl7.fhir.uv.sdc\"
          }
        ]
      },
      \"url\": \"http://hl7.org/fhir/StructureDefinition/structuredefinition-fmm\",
      \"valueInteger\": 4
    }
  ],
  \"id\": \"Questionnaire-populatehtml\",
  \"inputProfile\": \"http://hl7.org/fhir/uv/sdc/StructureDefinition/parameters-questionnaire-populate-in\",
  \"instance\": true,
  \"jurisdiction\": [
    {
      \"coding\": [
        {
          \"code\": \"001\",
          \"display\": \"World\",
          \"system\": \"http://unstats.un.org/unsd/methods/m49/m49.htm\"
        }
      ]
    }
  ],
  \"kind\": \"operation\",
  \"name\": \"SDCQuestionnairePopulateHTML\",
  \"outputProfile\": \"http://hl7.org/fhir/uv/sdc/StructureDefinition/parameters-questionnaire-populate-html-out\",
  \"parameter\": [
    {
      \"documentation\": \"A logical questionnaire identifier (i.e. `Questionnaire.identifier`). The server must know the questionnaire or be able to retrieve it from other known repositories.\",
      \"max\": \"1\",
      \"min\": 0,
      \"name\": \"identifier\",
      \"type\": \"Identifier\",
      \"use\": \"in\"
    },
    {
      \"documentation\": \"The Questionnaire to populate the response. Can be provided as a canonical for the questionnaire, a questionnaire reference, or directly as a questionnaire resource.\",
      \"extension\": [
        {
          \"url\": \"http://hl7.org/fhir/StructureDefinition/operationdefinition-allowed-type\",
          \"valueUri\": \"uri\"
        },
        {
          \"url\": \"http://hl7.org/fhir/StructureDefinition/operationdefinition-allowed-type\",
          \"valueUri\": \"Reference\"
        },
        {
          \"url\": \"http://hl7.org/fhir/StructureDefinition/operationdefinition-allowed-type\",
          \"valueUri\": \"Questionnaire\"
        }
      ],
      \"max\": \"1\",
      \"min\": 0,
      \"name\": \"questionnaire\",
      \"type\": \"Element\",
      \"use\": \"in\"
    },
    {
      \"documentation\": \"If the *local* parameter is set to true, server information about the specified subject will be used to populate the instance.  This may also be used to drive internal processing of the completed form.\",
      \"max\": \"1\",
      \"min\": 0,
      \"name\": \"subject\",
      \"type\": \"Reference\",
      \"use\": \"in\"
    },
    {
      \"documentation\": \"Resources containing information to be used to help populate the [QuestionnaireResponse](http://hl7.org/fhir/R4/questionnaireresponse.html).  These will typically be FHIR resources, though alternative population mechanisms might allow consumption of binaries containing FHIR documents, CDA documents or other source materials.  Servers might not support all possible source materials and may ignore materials they do not recognize.  (They MAY provide warnings if ignoring submitted resources.) This conveys launchContext and root-level variables with x-fhir-query expression content used by the Questionnaire to the operation. Where x-fhir-query expression variables are passed as context, the name is the variable name and the value is the search result Bundle.  NOTE: Only root-level x-fhir-query expressions can be passed.  Variables declared elsewhere in the Questionnaire cannot.  Also, the FHIRPath expressions within the x-fhir-query cannot be dependent (directly or indirectly) on questionnaire answers.\",
      \"max\": \"*\",
      \"min\": 0,
      \"name\": \"context\",
      \"part\": [
        {
          \"documentation\": \"The name of the launchContext or root Questionnaire variable the passed content should be used as for population purposes.  The name SHALL correspond to a launchContext or variable delared at the root of the Questionnaire. Allowed names include 'sourceQueries', which specifies that the context is the results of executing the queries in the sdc-questionnaire-sourceQueries extension.\",
          \"max\": \"1\",
          \"min\": 1,
          \"name\": \"name\",
          \"type\": \"string\",
          \"use\": \"in\"
        },
        {
          \"documentation\": \"The actual resource (or resources) to use as the value of the launchContext or variable. The content should be provided as a resource if the server performing the population may not have access to the content or the content is not available for RESTful retrieval (e.g. it's a search-response Bundle).\",
          \"extension\": [
            {
              \"url\": \"http://hl7.org/fhir/StructureDefinition/operationdefinition-allowed-type\",
              \"valueUri\": \"Reference\"
            },
            {
              \"url\": \"http://hl7.org/fhir/StructureDefinition/operationdefinition-allowed-type\",
              \"valueUri\": \"Resource\"
            }
          ],
          \"max\": \"*\",
          \"min\": 1,
          \"name\": \"content\",
          \"type\": \"Element\",
          \"use\": \"in\"
        }
      ],
      \"use\": \"in\"
    },
    {
      \"documentation\": \"Endpoint allows for specification of headers such as authorization token that are needed for the service executing the operation to access the URI.\",
      \"extension\": [
        {
          \"url\": \"http://hl7.org/fhir/StructureDefinition/operationdefinition-allowed-type\",
          \"valueUri\": \"uri\"
        },
        {
          \"url\": \"http://hl7.org/fhir/StructureDefinition/operationdefinition-allowed-type\",
          \"valueUri\": \"Reference\"
        },
        {
          \"url\": \"http://hl7.org/fhir/StructureDefinition/operationdefinition-allowed-type\",
          \"valueUri\": \"Endpoint\"
        }
      ],
      \"max\": \"1\",
      \"min\": 0,
      \"name\": \"dataEndpoint\",
      \"type\": \"Element\",
      \"use\": \"in\"
    },
    {
      \"documentation\": \"In situations where a dataEndpoint is not accessible, this conveys the data that meets the Library.dataRequirement specifications. The union (no duplicates) of all resources found when evaluating all dataRequirements for all Libraries will be provided in a single collection Bundle with no specific order. This element can only be populated if the sender can execute and return the full result set for all data requirements for all Libraries.\",
      \"max\": \"1\",
      \"min\": 0,
      \"name\": \"data\",
      \"type\": \"Bundle\",
      \"use\": \"in\"
    },
    {
      \"documentation\": \"If specified and set to `true` (and the server is capable), the server should use what resources and other knowledge it has about the referenced subject when pre-populating answers to questions.\",
      \"max\": \"1\",
      \"min\": 0,
      \"name\": \"local\",
      \"type\": \"boolean\",
      \"use\": \"in\"
    },
    {
      \"documentation\": \"The generated HTML page that supports capturing the information defined by questionnaire, possibly partially (or fully)-populated with a set of answers for the specified Questionnaire\",
      \"max\": \"1\",
      \"min\": 1,
      \"name\": \"form\",
      \"type\": \"Binary\",
      \"use\": \"out\"
    },
    {
      \"documentation\": \"A list of hints and warnings about problems encountered while populating the questionnaire. These might be show to the user as an advisory note. Note: if the questionnaire cannot be populated at all, then the operation should fail, and an OperationOutcome is returned directly with the failure, rather than using this parameter\",
      \"max\": \"1\",
      \"min\": 0,
      \"name\": \"issues\",
      \"type\": \"OperationOutcome\",
      \"use\": \"out\"
    }
  ],
  \"publisher\": \"HL7 International / FHIR Infrastructure\",
  \"resource\": [
    \"Questionnaire\"
  ],
  \"resourceType\": \"OperationDefinition\",
  \"status\": \"retired\",
  \"system\": false,
  \"title\": \"Generate HTML for Questionnaire\",
  \"type\": true,
  \"url\": \"http://hl7.org/fhir/uv/sdc/OperationDefinition/Questionnaire-populatehtml\",
  \"version\": \"4.0.0\"
}"))
(define (populatehtml-operation handler)
  (define code "populatehtml")
  (list (operation-entry 'type code "Questionnaire" handler)
        (operation-entry 'instance code "Questionnaire" handler)))
(define populatelink-definition
  (string->jsexpr
   "{
  \"code\": \"populatelink\",
  \"comment\": \"While it is theoretically possible for the questionnaire response to be completely auto-populated and submitted without human review, the intention of this transaction is merely to reduce redundant data entry.  The web page **SHOULD** ensure that a human submitter has an opportunity to review the auto-populated answers to confirm correctness as well as to complete or expand on information provided by the auto-population process.  Complex form designs with conditional logic or tight constraints on cardinalities may be challenging to auto-populate.  A server MAY choose to traverse the questionnaire as if it were a human respondent, answering only those questions that are enabled based on previously answered questions.  However, doing so may result in minimal population.  Alternatively, systems may choose to populate all known answers, independent of dependencies and other constraints.  This may cause questions to be answered that should not be answered.  The web form is responsible for pruning the final populated questionnaire once human review has taken place.  Invoking this operation with the `content` parameter may involve the disclosure of personally identifiable healthcare information to the system which is performing the population process.  No such disclosures should be made unless the system on which the operation is being invoked is a \\\"trusted\\\" system and appropriate agreements are in place to protect the confidentiality of any information shared with that system.\",
  \"contact\": [
    {
      \"name\": \"HL7 International / FHIR Infrastructure\",
      \"telecom\": [
        {
          \"system\": \"url\",
          \"value\": \"http://www.hl7.org/Special/committees/fiwg\"
        }
      ]
    },
    {
      \"telecom\": [
        {
          \"system\": \"url\",
          \"value\": \"http://www.hl7.org/Special/committees/fiwg\"
        }
      ]
    }
  ],
  \"date\": \"2018-08-19T21:48:56+10:00\",
  \"description\": \"Generates a link to a web page to be used to answer a specified [Questionnaire](http://hl7.org/fhir/R4/questionnaire.html).  The form at the specified location will be pre-filled with answers to questions where possible based on information provided as part of the operation or already known by the server about the subject of the [Questionnaire](http://hl7.org/fhir/R4/questionnaire.html).  If the operation is not called at the instance level, one and only one of the identifier, questionnaire or questionnaireRef `in` parameters must be provided. If called at the instance level, these parameters will be ignored.  The response will contain a url for the web page to direct the user to.  The page will allow the user to complete/verify the questionnaire answers and to submit the form.  The specified page will be populated with an unanswered set of questions following the group and question structure of the specified [Questionnaire](http://hl7.org/fhir/R4/questionnaire.html).  If  *content* parameters were specified or the *local* parameter was set to true, some of the questions may have answers filled in as well.  In the case of repeating questions or groups, typically only one repetition will be provided unless answer values exist that would support populating multiple repetitions.  Population of the page with appropriate data is dependent on the questions and/or groups in the [Questionnaire](http://hl7.org/fhir/R4/questionnaire.html) having metadata that allows the server to recognize the questions.  Guidance on mechanisms to perform population can be found [here](populate.html).  Regardless of the mechanism used to link the questions in a questionnaire to a \\\"known\\\" mappable concept, solutions using this operation should ensure that the details of the question and associated linkage element are sufficiently similar as to safely allow auto-population; i.e. the question text and context must be sufficiently the same, the value set for the question must fall within the value set for the mapped element, the data types must be the same or convertible, etc.\",
  \"extension\": [
    {
      \"_valueCode\": {
        \"extension\": [
          {
            \"url\": \"http://hl7.org/fhir/StructureDefinition/structuredefinition-standards-status-reason\",
            \"valueMarkdown\": \"The $populate-html and $populate-link operations are deprecated due to the lack of known real-world implementations since their introduction, and the adaptive questionnaires possibly having been used instead.\"
          }
        ]
      },
      \"url\": \"http://hl7.org/fhir/StructureDefinition/structuredefinition-standards-status\",
      \"valueCode\": \"deprecated\"
    },
    {
      \"url\": \"http://hl7.org/fhir/StructureDefinition/structuredefinition-wg\",
      \"valueCode\": \"fhir\"
    },
    {
      \"_valueInteger\": {
        \"extension\": [
          {
            \"url\": \"http://hl7.org/fhir/StructureDefinition/structuredefinition-conformance-derivedFrom\",
            \"valueCanonical\": \"http://hl7.org/fhir/uv/sdc/ImplementationGuide/hl7.fhir.uv.sdc\"
          }
        ]
      },
      \"url\": \"http://hl7.org/fhir/StructureDefinition/structuredefinition-fmm\",
      \"valueInteger\": 4
    }
  ],
  \"id\": \"Questionnaire-populatelink\",
  \"inputProfile\": \"http://hl7.org/fhir/uv/sdc/StructureDefinition/parameters-questionnaire-populate-in\",
  \"instance\": true,
  \"jurisdiction\": [
    {
      \"coding\": [
        {
          \"code\": \"001\",
          \"display\": \"World\",
          \"system\": \"http://unstats.un.org/unsd/methods/m49/m49.htm\"
        }
      ]
    }
  ],
  \"kind\": \"operation\",
  \"name\": \"SDCQuestionnairePopulateLink\",
  \"outputProfile\": \"http://hl7.org/fhir/uv/sdc/StructureDefinition/parameters-questionnaire-populate-link-out\",
  \"parameter\": [
    {
      \"documentation\": \"A logical questionnaire identifier (i.e. `Questionnaire.identifier`). The server must know the questionnaire or be able to retrieve it from other known repositories.\",
      \"max\": \"1\",
      \"min\": 0,
      \"name\": \"identifier\",
      \"type\": \"Identifier\",
      \"use\": \"in\"
    },
    {
      \"documentation\": \"The Questionnaire to populate the response. Can be provided as a canonical for the questionnaire, a questionnaire reference, or directly as a questionnaire resource.\",
      \"extension\": [
        {
          \"url\": \"http://hl7.org/fhir/StructureDefinition/operationdefinition-allowed-type\",
          \"valueUri\": \"uri\"
        },
        {
          \"url\": \"http://hl7.org/fhir/StructureDefinition/operationdefinition-allowed-type\",
          \"valueUri\": \"Reference\"
        },
        {
          \"url\": \"http://hl7.org/fhir/StructureDefinition/operationdefinition-allowed-type\",
          \"valueUri\": \"Questionnaire\"
        }
      ],
      \"max\": \"1\",
      \"min\": 0,
      \"name\": \"questionnaire\",
      \"type\": \"Element\",
      \"use\": \"in\"
    },
    {
      \"documentation\": \"If the *local* parameter is set to true, server information about the specified subject will be used to populate the instance.  This may also be used to drive internal processing of the completed form.\",
      \"max\": \"1\",
      \"min\": 0,
      \"name\": \"subject\",
      \"type\": \"Reference\",
      \"use\": \"in\"
    },
    {
      \"documentation\": \"Resources containing information to be used to help populate the [QuestionnaireResponse](http://hl7.org/fhir/R4/questionnaireresponse.html).  These will typically be FHIR resources, though alternative population mechanisms might allow consumption of binaries containing FHIR documents, CDA documents or other source materials.  Servers might not support all possible source materials and may ignore materials they do not recognize.  (They MAY provide warnings if ignoring submitted resources.) This conveys launchContext and root-level variables with x-fhir-query expression content used by the Questionnaire to the operation. Where x-fhir-query expression variables are passed as context, the name is the variable name and the value is the search result Bundle.  NOTE: Only root-level x-fhir-query expressions can be passed.  Variables declared elsewhere in the Questionnaire cannot.  Also, the FHIRPath expressions within the x-fhir-query cannot be dependent (directly or indirectly) on questionnaire answers.\",
      \"max\": \"*\",
      \"min\": 0,
      \"name\": \"context\",
      \"part\": [
        {
          \"documentation\": \"The name of the launchContext or root Questionnaire variable the passed content should be used as for population purposes.  The name SHALL correspond to a launchContext or variable declared at the root of the Questionnaire. Allowed names include 'sourceQueries', which specifies that the context is the results of executing the queries in the sdc-questionnaire-sourceQueries extension.\",
          \"max\": \"1\",
          \"min\": 1,
          \"name\": \"name\",
          \"type\": \"string\",
          \"use\": \"in\"
        },
        {
          \"documentation\": \"The actual resource (or resources) to use as the value of the launchContext or variable. The content should be provided as a resource if the server performing the population may not have access to the content or the content is not available for RESTful retrieval (e.g. it's a search-response Bundle).\",
          \"extension\": [
            {
              \"url\": \"http://hl7.org/fhir/StructureDefinition/operationdefinition-allowed-type\",
              \"valueUri\": \"Reference\"
            },
            {
              \"url\": \"http://hl7.org/fhir/StructureDefinition/operationdefinition-allowed-type\",
              \"valueUri\": \"Resource\"
            }
          ],
          \"max\": \"*\",
          \"min\": 1,
          \"name\": \"content\",
          \"type\": \"Element\",
          \"use\": \"in\"
        }
      ],
      \"use\": \"in\"
    },
    {
      \"documentation\": \"Endpoint allows for specification of headers such as authorization token that are needed for the service executing the operation to access the URI.\",
      \"extension\": [
        {
          \"url\": \"http://hl7.org/fhir/StructureDefinition/operationdefinition-allowed-type\",
          \"valueUri\": \"uri\"
        },
        {
          \"url\": \"http://hl7.org/fhir/StructureDefinition/operationdefinition-allowed-type\",
          \"valueUri\": \"Reference\"
        },
        {
          \"url\": \"http://hl7.org/fhir/StructureDefinition/operationdefinition-allowed-type\",
          \"valueUri\": \"Endpoint\"
        }
      ],
      \"max\": \"1\",
      \"min\": 0,
      \"name\": \"dataEndpoint\",
      \"type\": \"Element\",
      \"use\": \"in\"
    },
    {
      \"documentation\": \"In situations where a dataEndpoint is not accessible, this conveys the data that meets the Library.dataRequirement specifications. The union (no duplicates) of all resources found when evaluating all dataRequirements for all Libraries will be provided in a single collection Bundle with no specific order. This element can only be populated if the sender can execute and return the full result set for all data requirements for all Libraries.\",
      \"max\": \"1\",
      \"min\": 0,
      \"name\": \"data\",
      \"type\": \"Bundle\",
      \"use\": \"in\"
    },
    {
      \"documentation\": \"If specified and set to `true` (and the server is capable), the server should use what resources and other knowledge it has about the referenced subject when pre-populating answers to questions.\",
      \"max\": \"1\",
      \"min\": 0,
      \"name\": \"local\",
      \"type\": \"boolean\",
      \"use\": \"in\"
    },
    {
      \"documentation\": \"The URL for the web form  that supports capturing the information defined by questionnaire, possibly partially (or fully)-populated with a set of answers for the specified Questionnaire\",
      \"max\": \"1\",
      \"min\": 1,
      \"name\": \"link\",
      \"type\": \"uri\",
      \"use\": \"out\"
    },
    {
      \"documentation\": \"A list of hints and warnings about problems encountered while populating the questionnaire. These might be show to the user as an advisory note. Note: if the questionnaire cannot be populated at all, then the operation should fail, and an OperationOutcome is returned directly with the failure, rather than using this parameter\",
      \"max\": \"1\",
      \"min\": 0,
      \"name\": \"issues\",
      \"type\": \"OperationOutcome\",
      \"use\": \"out\"
    }
  ],
  \"publisher\": \"HL7 International / FHIR Infrastructure\",
  \"resource\": [
    \"Questionnaire\"
  ],
  \"resourceType\": \"OperationDefinition\",
  \"status\": \"retired\",
  \"system\": false,
  \"title\": \"Generate a link to a Questionnaire completion webpage\",
  \"type\": true,
  \"url\": \"http://hl7.org/fhir/uv/sdc/OperationDefinition/Questionnaire-populatelink\",
  \"version\": \"4.0.0\"
}"))
(define (populatelink-operation handler)
  (define code "populatelink")
  (list (operation-entry 'type code "Questionnaire" handler)
        (operation-entry 'instance code "Questionnaire" handler)))
(define process-response-definition
  (string->jsexpr
   "{
  \"code\": \"process-response\",
  \"comment\": \"Some receivers may accept responses that are still 'in progress', but others may reject instances with a status other than 'final' or possibly 'amended'.  If the operation is invoked on a particular Questionnaire, the submitted QuestionnaireResponse must be a response to the specified Questionnaire.  Otherwise, the QuestionnaireResponse will be validated against whatever Questionnaire the QuestionnaireResponse references.  It is an error for a QuestionnaireResponse that does not declare a questionnaire to be invoked directly on the Questionnaire endpoint.\",
  \"contact\": [
    {
      \"name\": \"HL7 International / FHIR Infrastructure\",
      \"telecom\": [
        {
          \"system\": \"url\",
          \"value\": \"http://www.hl7.org/Special/committees/fiwg\"
        }
      ]
    },
    {
      \"telecom\": [
        {
          \"system\": \"url\",
          \"value\": \"http://www.hl7.org/Special/committees/fiwg\"
        }
      ]
    }
  ],
  \"date\": \"2017-03-19\",
  \"description\": \"This operation allows a system to 'receive' a QuestionnaireResponse for a particular Questionnaire.  It is intended to be used by systems that expect to receive completed questionnaires but which do not necessarily want to host a RESTful endpoint where those responses are subsequently queryable.  The receiver may choose to perform validation of the received response or against local business rules.  There no response beyond an HTTP 200 OK if the response is consumed successfully, though an OperationOutcome can optionally be returned identifying warnings.  If there are validation or other issues, the operation will fail with details in an OperationOutcome.  The specific action that occurs on receipt of a form will depend on both the type of form and the submitter.  It could trigger admission to a clinical trial, the beginning of an product investigation, the consideration of a patient's eligibility for coverage, etc.  Alternatively, the data may simply be consumed and aggregated with other information for analysis or other use.\",
  \"extension\": [
    {
      \"url\": \"http://hl7.org/fhir/StructureDefinition/structuredefinition-wg\",
      \"valueCode\": \"fhir\"
    },
    {
      \"_valueInteger\": {
        \"extension\": [
          {
            \"url\": \"http://hl7.org/fhir/StructureDefinition/structuredefinition-conformance-derivedFrom\",
            \"valueCanonical\": \"http://hl7.org/fhir/uv/sdc/ImplementationGuide/hl7.fhir.uv.sdc\"
          }
        ]
      },
      \"url\": \"http://hl7.org/fhir/StructureDefinition/structuredefinition-fmm\",
      \"valueInteger\": 4
    },
    {
      \"_valueCode\": {
        \"extension\": [
          {
            \"url\": \"http://hl7.org/fhir/StructureDefinition/structuredefinition-conformance-derivedFrom\",
            \"valueCanonical\": \"http://hl7.org/fhir/uv/sdc/ImplementationGuide/hl7.fhir.uv.sdc\"
          }
        ]
      },
      \"url\": \"http://hl7.org/fhir/StructureDefinition/structuredefinition-standards-status\",
      \"valueCode\": \"trial-use\"
    }
  ],
  \"id\": \"Questionnaire-process-response\",
  \"inputProfile\": \"http://hl7.org/fhir/uv/sdc/StructureDefinition/parameters-questionnaire-process-response-in\",
  \"instance\": true,
  \"jurisdiction\": [
    {
      \"coding\": [
        {
          \"code\": \"001\",
          \"display\": \"World\",
          \"system\": \"http://unstats.un.org/unsd/methods/m49/m49.htm\"
        }
      ]
    }
  ],
  \"kind\": \"operation\",
  \"name\": \"SDCQuestionnaireProcessResponse\",
  \"parameter\": [
    {
      \"documentation\": \"The questionnaire response to be accepted/processed\",
      \"max\": \"1\",
      \"min\": 1,
      \"name\": \"in\",
      \"type\": \"QuestionnaireResponse\",
      \"use\": \"in\"
    },
    {
      \"documentation\": \"If the response is successfully procssed, an OperationOutcome may still be returned indicating warnings.  For example, identifying questions that were incomplete, answers that were defaulted, etc.  It may also convey 'information' messages about the processing of the questionnaire response.\",
      \"max\": \"1\",
      \"min\": 0,
      \"name\": \"return\",
      \"type\": \"OperationOutcome\",
      \"use\": \"out\"
    }
  ],
  \"publisher\": \"HL7 International / FHIR Infrastructure\",
  \"resource\": [
    \"Questionnaire\"
  ],
  \"resourceType\": \"OperationDefinition\",
  \"status\": \"active\",
  \"system\": false,
  \"title\": \"Questionnaire Process Response\",
  \"type\": true,
  \"url\": \"http://hl7.org/fhir/uv/sdc/OperationDefinition/Questionnaire-process-response\",
  \"version\": \"4.0.0\"
}"))
(define (process-response-operation handler)
  (define code "process-response")
  (list (operation-entry 'type code "Questionnaire" handler)
        (operation-entry 'instance code "Questionnaire" handler)))
(define extract-definition
  (string->jsexpr
   "{
  \"code\": \"extract\",
  \"comment\": \"The QuestionnaireResponse must identify a Questionnaire instance containing appropriate metadata to allow extraction.  (Refer to the [Data Extraction](extraction.html) page for more details.)\",
  \"contact\": [
    {
      \"name\": \"HL7 International / FHIR Infrastructure\",
      \"telecom\": [
        {
          \"system\": \"url\",
          \"value\": \"http://www.hl7.org/Special/committees/fiwg\"
        }
      ]
    },
    {
      \"telecom\": [
        {
          \"system\": \"url\",
          \"value\": \"http://www.hl7.org/Special/committees/fiwg\"
        }
      ]
    }
  ],
  \"date\": \"2018-08-30\",
  \"description\": \"The Extract operation takes a completed QuestionnaireResponse and converts it to a FHIR resource or Bundle of resources by using metadata embedded in the Questionnaire the QuestionnaireResponse is based on.  \\r\\n  The extracted resources might include Observations, MedicationStatements and other standard FHIR resources which can then be shared and manipulated.\\r\\n  When invoking the $extract operation, care should be taken that the submitted QuestionnaireResponse is itself valid.  If not, the extract operation could fail (with appropriate OperationOutcomes)\\r\\n  or, more problematic, might succeed but provide incorrect output.\",
  \"extension\": [
    {
      \"url\": \"http://hl7.org/fhir/StructureDefinition/structuredefinition-wg\",
      \"valueCode\": \"fhir\"
    },
    {
      \"_valueInteger\": {
        \"extension\": [
          {
            \"url\": \"http://hl7.org/fhir/StructureDefinition/structuredefinition-conformance-derivedFrom\",
            \"valueCanonical\": \"http://hl7.org/fhir/uv/sdc/ImplementationGuide/hl7.fhir.uv.sdc\"
          }
        ]
      },
      \"url\": \"http://hl7.org/fhir/StructureDefinition/structuredefinition-fmm\",
      \"valueInteger\": 4
    },
    {
      \"_valueCode\": {
        \"extension\": [
          {
            \"url\": \"http://hl7.org/fhir/StructureDefinition/structuredefinition-conformance-derivedFrom\",
            \"valueCanonical\": \"http://hl7.org/fhir/uv/sdc/ImplementationGuide/hl7.fhir.uv.sdc\"
          }
        ]
      },
      \"url\": \"http://hl7.org/fhir/StructureDefinition/structuredefinition-standards-status\",
      \"valueCode\": \"trial-use\"
    }
  ],
  \"id\": \"QuestionnaireResponse-extract\",
  \"inputProfile\": \"http://hl7.org/fhir/uv/sdc/StructureDefinition/parameters-questionnaireresponse-extract-in\",
  \"instance\": true,
  \"jurisdiction\": [
    {
      \"coding\": [
        {
          \"code\": \"001\",
          \"display\": \"World\",
          \"system\": \"http://unstats.un.org/unsd/methods/m49/m49.htm\"
        }
      ]
    }
  ],
  \"kind\": \"operation\",
  \"name\": \"SDCQuestionnaireResponseExtract\",
  \"parameter\": [
    {
      \"documentation\": \"The QuestionnaireResponse to extract data from.  Used when the operation is invoked at the 'type' level.\",
      \"max\": \"1\",
      \"min\": 0,
      \"name\": \"questionnaire-response\",
      \"type\": \"QuestionnaireResponse\",
      \"use\": \"in\"
    },
    {
      \"documentation\": \"The Questionnaire associated with the QuestionnaireResponse.  Used if the server might not have access to the Questionnaire\",
      \"max\": \"1\",
      \"min\": 0,
      \"name\": \"questionnaire\",
      \"type\": \"Questionnaire\",
      \"use\": \"in\"
    },
    {
      \"documentation\": \"The resulting FHIR resource produced after extracting data.  This will either be a single resource or a Transaction Bundle that contains multiple resources.  The operations in the Bundle might be creates, updates and/or conditional versions of both depending on the nature of the extraction mappings.\",
      \"max\": \"1\",
      \"min\": 0,
      \"name\": \"return\",
      \"type\": \"Resource\",
      \"use\": \"out\"
    },
    {
      \"documentation\": \"A list of hints and warnings about problems encountered while extracting the resource(s) from the QuestionnaireResponse. If there was nothing to extract, a 'success' OperationOutcome is returned with a warning and/or information messages. In situations where the input is invalid or the operation otherwise fails to complete successfully, a normal 'erroneous' OperationOutcome would be returned (as happens with all operations) indicating what the issue was.\",
      \"max\": \"1\",
      \"min\": 0,
      \"name\": \"issues\",
      \"type\": \"OperationOutcome\",
      \"use\": \"out\"
    }
  ],
  \"publisher\": \"HL7 International / FHIR Infrastructure\",
  \"resource\": [
    \"QuestionnaireResponse\"
  ],
  \"resourceType\": \"OperationDefinition\",
  \"status\": \"active\",
  \"system\": false,
  \"title\": \"Questionnaire response extract to resource(s)\",
  \"type\": true,
  \"url\": \"http://hl7.org/fhir/uv/sdc/OperationDefinition/QuestionnaireResponse-extract\",
  \"version\": \"4.0.0\"
}"))
(define (extract-operation handler)
  (define code "extract")
  (list (operation-entry 'type code "QuestionnaireResponse" handler)
        (operation-entry 'instance code "QuestionnaireResponse" handler)))
(define operation-definitions
  (list assemble-definition next-question-definition populate-definition populatehtml-definition populatelink-definition process-response-definition extract-definition))
