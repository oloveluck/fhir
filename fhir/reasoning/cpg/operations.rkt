#lang racket/base
;;; GENERATED — DO NOT EDIT (verified by raco fhir check).
;; The package's OperationDefinitions as data + scaffold constructors: each
;; <code>-operation takes ONLY the handler `(in req) -> node` and yields the
;; operation-entry list for build-app's #:operations (levels/targets from the OD).
(require json (only-in fhir/kernel/operation-entry operation-entry))
(provide operation-definitions
         cpg-activitydefinition-apply-definition cpg-activitydefinition-apply-operation
         summary-definition summary-operation
         cpg-plandefinition-apply-definition cpg-plandefinition-apply-operation)
(define cpg-activitydefinition-apply-definition
  (string->jsexpr
   "{
  \"code\": \"apply\",
  \"comment\": \"The result of invoking this operation is a resource of the type specified by the activity definition, with all the definitions resolved as appropriate for the type of resource. Any dynamicValue elements will be evaluated (in the order in which they appear in the resource) and the results applied to the returned resource.\\n\\nIf the ActivityDefinition includes library references, those libraries will be available to the evaluated expressions. If those libraries have parameters, those parameters will be bound by name to the parameters given to the operation. In addition, parameters to the $apply operation are available within dynamicValue expressions as context variables, accessible by the name of the parameter, prefixed with a percent (%) symbol. For a more detailed description, refer to the ActivityDefinition resource.\\n\\nNote that the result of this operation is transient (i.e. the resource created by the operation is not persisted in the server, but returned as a contained resource in the result). The result effectively represents a proposed activity, and it is up to the caller to determine whether and how the activity is carried out.\",
  \"contact\": [
    {
      \"name\": \"HL7 International / Clinical Decision Support\",
      \"telecom\": [
        {
          \"system\": \"url\",
          \"value\": \"http://www.hl7.org/Special/committees/dss\"
        }
      ]
    }
  ],
  \"date\": \"2024-11-26T16:34:39+00:00\",
  \"description\": \"The apply operation applies a activityDefinition to a given context\",
  \"extension\": [
    {
      \"url\": \"http://hl7.org/fhir/StructureDefinition/structuredefinition-fmm\",
      \"valueInteger\": 2
    },
    {
      \"url\": \"http://hl7.org/fhir/StructureDefinition/structuredefinition-standards-status\",
      \"valueCode\": \"trial-use\"
    },
    {
      \"url\": \"http://hl7.org/fhir/StructureDefinition/structuredefinition-wg\",
      \"valueCode\": \"cds\"
    }
  ],
  \"id\": \"cpg-activitydefinition-apply\",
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
  \"name\": \"CPGActivityDefinitionApply\",
  \"parameter\": [
    {
      \"documentation\": \"Canonical URL of the ActivityDefinition when invoked at the resource type level. This is exclusive with the `ActivityDefinition` parameter.\",
      \"max\": \"1\",
      \"min\": 0,
      \"name\": \"url\",
      \"type\": \"uri\",
      \"use\": \"in\"
    },
    {
      \"documentation\": \"Version of the ActivityDefinition when invoked at the resource type level. This is exclusive with the `ActivityDefinition` parameter.\",
      \"max\": \"1\",
      \"min\": 0,
      \"name\": \"version\",
      \"type\": \"string\",
      \"use\": \"in\"
    },
    {
      \"documentation\": \"The activity definition to apply. If the operation is invoked on an instance, this parameter is not allowed. If the operation is invoked at the type level, this parameter is required\",
      \"max\": \"1\",
      \"min\": 0,
      \"name\": \"activityDefinition\",
      \"type\": \"ActivityDefinition\",
      \"use\": \"in\"
    },
    {
      \"documentation\": \"The subject(s) that is/are the target of the activity definition to be applied. The subject may be a Patient, Practitioner, Organization, Location, Device, or Group. Subjects provided in this parameter will be resolved as the subject of the ActivityDefinition based on the type of the subject. If multiple subjects of the same type are provided, the behavior is implementation-defined\",
      \"max\": \"*\",
      \"min\": 1,
      \"name\": \"subject\",
      \"searchType\": \"reference\",
      \"type\": \"string\",
      \"use\": \"in\"
    },
    {
      \"documentation\": \"The encounter in context, if any\",
      \"max\": \"1\",
      \"min\": 0,
      \"name\": \"encounter\",
      \"searchType\": \"reference\",
      \"type\": \"string\",
      \"use\": \"in\"
    },
    {
      \"documentation\": \"The practitioner in context\",
      \"max\": \"1\",
      \"min\": 0,
      \"name\": \"practitioner\",
      \"searchType\": \"reference\",
      \"type\": \"string\",
      \"use\": \"in\"
    },
    {
      \"documentation\": \"The organization in context\",
      \"max\": \"1\",
      \"min\": 0,
      \"name\": \"organization\",
      \"searchType\": \"reference\",
      \"type\": \"string\",
      \"use\": \"in\"
    },
    {
      \"documentation\": \"The type of user initiating the request, e.g. patient, healthcare provider, or specific type of healthcare provider (physician, nurse, etc.)\",
      \"max\": \"1\",
      \"min\": 0,
      \"name\": \"userType\",
      \"type\": \"CodeableConcept\",
      \"use\": \"in\"
    },
    {
      \"documentation\": \"Preferred language of the person using the system\",
      \"max\": \"1\",
      \"min\": 0,
      \"name\": \"userLanguage\",
      \"type\": \"CodeableConcept\",
      \"use\": \"in\"
    },
    {
      \"documentation\": \"The task the system user is performing, e.g. laboratory results review, medication list review, etc. This information can be used to tailor decision support outputs, such as recommended information resources\",
      \"max\": \"1\",
      \"min\": 0,
      \"name\": \"userTaskContext\",
      \"type\": \"CodeableConcept\",
      \"use\": \"in\"
    },
    {
      \"documentation\": \"The current setting of the request (inpatient, outpatient, etc.)\",
      \"max\": \"1\",
      \"min\": 0,
      \"name\": \"setting\",
      \"type\": \"CodeableConcept\",
      \"use\": \"in\"
    },
    {
      \"documentation\": \"Additional detail about the setting of the request, if any\",
      \"max\": \"1\",
      \"min\": 0,
      \"name\": \"settingContext\",
      \"type\": \"CodeableConcept\",
      \"use\": \"in\"
    },
    {
      \"documentation\": \"Any input parameters defined in libraries referenced by the ActivityDefinition. Parameter types are mapped to CQL as specified in the Using CQL section of this implementation guide. If a parameter appears more than once in the input Parameters resource, it is represented with a List in the input CQL. If a parameter has parts, it is represented as a Tuple in the input CQL.\",
      \"max\": \"1\",
      \"min\": 0,
      \"name\": \"parameters\",
      \"type\": \"Parameters\",
      \"use\": \"in\"
    },
    {
      \"documentation\": \"Whether to use data from the server performing the evaluation. If this parameter is true (the default), then the operation will use data first from any bundles provided as parameters (through the data and prefetch parameters), second data from the server performing the operation, and third, data from the dataEndpoint parameter (if provided). If this parameter is false, the operation will use data first from the bundles provided in the data or prefetch parameters, and second from the dataEndpoint parameter (if provided).\",
      \"max\": \"1\",
      \"min\": 0,
      \"name\": \"useServerData\",
      \"type\": \"boolean\",
      \"use\": \"in\"
    },
    {
      \"documentation\": \"Data to be made available to the ActivityDefinition evaluation. This parameter is exclusive with the prefetchData parameter (i.e. either provide all data as a single bundle, or provide data using multiple bundles with prefetch descriptions).\",
      \"max\": \"1\",
      \"min\": 0,
      \"name\": \"data\",
      \"type\": \"Bundle\",
      \"use\": \"in\"
    },
    {
      \"documentation\": \"Data to be made available to the ActivityDefinition evaluation, organized as prefetch response bundles. Each prefetchData parameter specifies either the name of the prefetchKey it is satisfying, a DataRequirement describing the prefetch, or both.\",
      \"max\": \"*\",
      \"min\": 0,
      \"name\": \"prefetchData\",
      \"part\": [
        {
          \"documentation\": \"The key of the prefetch item. This typically corresponds to the name of a parameter in a library, or the name of a prefetch item in a CDS Hooks discovery response\",
          \"max\": \"1\",
          \"min\": 0,
          \"name\": \"key\",
          \"type\": \"string\",
          \"use\": \"in\"
        },
        {
          \"documentation\": \"A DataRequirement describing the content of the prefetch item.\",
          \"max\": \"1\",
          \"min\": 0,
          \"name\": \"descriptor\",
          \"type\": \"DataRequirement\",
          \"use\": \"in\"
        },
        {
          \"documentation\": \"The prefetch data as a Bundle. If the prefetchData has no prefetchResult part, it indicates there is no data associated with this prefetch item.\",
          \"max\": \"1\",
          \"min\": 0,
          \"name\": \"data\",
          \"type\": \"Bundle\",
          \"use\": \"in\"
        }
      ],
      \"use\": \"in\"
    },
    {
      \"documentation\": \"An endpoint to use to access data referenced by retrieve operations in libraries referenced by the ActivityDefinition. If provided, this endpoint is used after the data or prefetchData bundles, and the server, if the useServerData parameter is true.\",
      \"max\": \"1\",
      \"min\": 0,
      \"name\": \"dataEndpoint\",
      \"type\": \"Endpoint\",
      \"use\": \"in\"
    },
    {
      \"documentation\": \"Configuration information to resolve canonical artifacts\\n\\nProcessing Semantics:\\n\\nCreate a canonical-like reference (e.g.\\n`{canonical.url}|{canonical.version}` or similar extensions for non-canonical artifacts).\\n\\n* Given a single `artifactEndpointConfiguration`\\n  * When `artifactRoute` is present\\n    * And `artifactRoute` *starts with* canonical or artifact reference\\n    * Then attempt to resolve with `endpointUri` or `endpoint`\\n  * When `artifactRoute` is not present\\n    * Then attempt to resolve with `endpointUri` or `endpoint`\\n* Given multiple `artifactEndpointConfiguration`s\\n  * Then rank order each configuration (see below)\\n  * And attempt to resolve with `endpointUri` or `endpoint` in order until resolved\\n\\nRank each `artifactEndpointConfiguration` such that:\\n* if `artifactRoute` is present *and* `artifactRoute` *starts with* canonical or artifact reference: rank based on number of matching characters\\n* if `artifactRoute` is *not* present: include but rank lower\\n\\nNOTE: For evenly ranked `artifactEndpointConfiguration`s, order as defined in the\\nOperationDefinition.\",
      \"max\": \"*\",
      \"min\": 0,
      \"name\": \"artifactEndpointConfiguration\",
      \"part\": [
        {
          \"documentation\": \"An optional route used to determine whether this endpoint is expected to be able to resolve artifacts that match the route (i.e. start with the route, up to and including the entire url)\",
          \"max\": \"1\",
          \"min\": 0,
          \"name\": \"artifactRoute\",
          \"type\": \"uri\",
          \"use\": \"in\"
        },
        {
          \"documentation\": \"The URI of the endpoint, exclusive with the `endpoint` parameter\",
          \"max\": \"1\",
          \"min\": 0,
          \"name\": \"endpointUri\",
          \"type\": \"uri\",
          \"use\": \"in\"
        },
        {
          \"documentation\": \"An Endpoint resource describing the endpoint, exclusive with the `endpointUri` parameter\",
          \"max\": \"1\",
          \"min\": 0,
          \"name\": \"endpoint\",
          \"type\": \"Endpoint\",
          \"use\": \"in\"
        }
      ],
      \"use\": \"in\"
    },
    {
      \"documentation\": \"An endpoint to use to access terminology (i.e. valuesets, codesystems, and membership testing) referenced by the ActivityDefinition. If no terminology endpoint is supplied, the evaluation will attempt to use the server on which the operation is being performed as the terminology server.\",
      \"max\": \"1\",
      \"min\": 0,
      \"name\": \"terminologyEndpoint\",
      \"type\": \"Endpoint\",
      \"use\": \"in\"
    },
    {
      \"documentation\": \"The request resource that is the result of applying the definition\",
      \"max\": \"1\",
      \"min\": 1,
      \"name\": \"return\",
      \"type\": \"Resource\",
      \"use\": \"out\"
    }
  ],
  \"publisher\": \"HL7 International / Clinical Decision Support\",
  \"resource\": [
    \"ActivityDefinition\"
  ],
  \"resourceType\": \"OperationDefinition\",
  \"status\": \"active\",
  \"system\": false,
  \"title\": \"CPG ActivityDefinition Apply\",
  \"type\": true,
  \"url\": \"http://hl7.org/fhir/uv/cpg/OperationDefinition/cpg-activitydefinition-apply\",
  \"version\": \"2.0.0\"
}"))
(define (cpg-activitydefinition-apply-operation handler)
  (define code "apply")
  (list (operation-entry 'type code "ActivityDefinition" handler)
        (operation-entry 'instance code "ActivityDefinition" handler)))
(define summary-definition
  (string->jsexpr
   "{
  \"code\": \"summary\",
  \"comment\": \"The result of this operation is a patient summary document, constructed according to agreed conventions such as the International Patient Summary.\",
  \"contact\": [
    {
      \"name\": \"HL7 International / Clinical Decision Support\",
      \"telecom\": [
        {
          \"system\": \"url\",
          \"value\": \"http://www.hl7.org/Special/committees/dss\"
        }
      ]
    }
  ],
  \"date\": \"2024-11-26T16:34:39+00:00\",
  \"description\": \"The summary operation generates a patient summary for a patient\",
  \"extension\": [
    {
      \"url\": \"http://hl7.org/fhir/StructureDefinition/structuredefinition-fmm\",
      \"valueInteger\": 2
    },
    {
      \"url\": \"http://hl7.org/fhir/StructureDefinition/structuredefinition-standards-status\",
      \"valueCode\": \"trial-use\"
    },
    {
      \"url\": \"http://hl7.org/fhir/StructureDefinition/structuredefinition-wg\",
      \"valueCode\": \"cds\"
    }
  ],
  \"id\": \"cpg-common-patient-summary\",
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
  \"name\": \"CPGCommonPatientSummary\",
  \"parameter\": [
    {
      \"documentation\": \"The document Bundle that is the current patient summary document\",
      \"max\": \"1\",
      \"min\": 1,
      \"name\": \"return\",
      \"type\": \"Bundle\",
      \"use\": \"out\"
    }
  ],
  \"publisher\": \"HL7 International / Clinical Decision Support\",
  \"resource\": [
    \"Patient\"
  ],
  \"resourceType\": \"OperationDefinition\",
  \"status\": \"active\",
  \"system\": false,
  \"title\": \"CPG Common Patient Summary\",
  \"type\": false,
  \"url\": \"http://hl7.org/fhir/uv/cpg/OperationDefinition/cpg-common-patient-summary\",
  \"version\": \"2.0.0\"
}"))
(define (summary-operation handler)
  (define code "summary")
  (list (operation-entry 'instance code "Patient" handler)))
(define cpg-plandefinition-apply-definition
  (string->jsexpr
   "{
  \"code\": \"apply\",
  \"comment\": \"The result of this operation is a Bundle for each subject, where the Bundle \\ncontains Request resources that are the direct result of applying \\nthe PlanDefinition to that subject. The Bundle will have entries for \\neach of the applicable actions in the PlanDefinition based on evaluating \\nthe applicability condition in context, and producing Request resources \\nbased on the definition element for each applicable action.\\n\\nFor each applicable action, the definition is applied as described in the `$apply`\\noperation of the ActivityDefinition resource, and the resulting resource is\\nadded as an entry in the Bundle. The resulting Bundle may be any combination of\\nRequest resources, including CarePlan, RequestGroup, and individual Request resources\\nsuch as ServiceRequest and MedicationRequest.\\n\\nNote that to preserve the structure of the PlanDefinition, systems may choose to return\\nthe requests in a RequestGroup. In this case, the individual request resources will have\\nan intent of `option`, meaning that their intent is governed by the RequestGroup.\\n\\nIf the ActivityDefinition includes library references, those\\nlibraries will be available to the evaluated expressions. If those libraries\\nhave parameters, those parameters will be bound by name to the parameters given\\nto the operation.  In addition, parameters to the `$apply` operation are available\\nwithin dynamicValue expressions as context variables, accessible by the name of\\nthe parameter, prefixed with a percent (%) symbol.\\n\\nFor a more detailed description, refer to the PlanDefinition and\\nActivityDefinition resource documentation. Note that result of this operation is\\ntransient (i.e. none of the resources created by the operation are persisted in\\nthe server, they are all returned as entries in the result Bundle(s)). The\\nresult effectively represents a proposed set of activities, and it is up to the\\ncaller to determine whether and how those activities are actually carried out.\",
  \"contact\": [
    {
      \"name\": \"HL7 International / Clinical Decision Support\",
      \"telecom\": [
        {
          \"system\": \"url\",
          \"value\": \"http://www.hl7.org/Special/committees/dss\"
        }
      ]
    }
  ],
  \"date\": \"2024-11-26T16:34:39+00:00\",
  \"description\": \"The apply operation applies a PlanDefinition to a given context\",
  \"extension\": [
    {
      \"url\": \"http://hl7.org/fhir/StructureDefinition/structuredefinition-fmm\",
      \"valueInteger\": 2
    },
    {
      \"url\": \"http://hl7.org/fhir/StructureDefinition/structuredefinition-standards-status\",
      \"valueCode\": \"trial-use\"
    },
    {
      \"url\": \"http://hl7.org/fhir/StructureDefinition/structuredefinition-wg\",
      \"valueCode\": \"cds\"
    }
  ],
  \"id\": \"cpg-plandefinition-apply\",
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
  \"name\": \"CPGPlanDefinitionApply\",
  \"parameter\": [
    {
      \"documentation\": \"Canonical URL of the PlanDefinition when invoked at the resource type level. This is exclusive with the `planDefinition` parameter.\",
      \"max\": \"1\",
      \"min\": 0,
      \"name\": \"url\",
      \"type\": \"uri\",
      \"use\": \"in\"
    },
    {
      \"documentation\": \"Version of the PlanDefinition when invoked at the resource type level. This is exclusive with the `planDefinition` parameter.\",
      \"max\": \"1\",
      \"min\": 0,
      \"name\": \"version\",
      \"type\": \"string\",
      \"use\": \"in\"
    },
    {
      \"documentation\": \"The plan definition to be applied. If the operation is invoked at the instance level, this parameter is not allowed; if the operation is invoked at the type level, either this parameter or `url` (and optionally `version`) must be supplied.\",
      \"max\": \"1\",
      \"min\": 0,
      \"name\": \"planDefinition\",
      \"type\": \"PlanDefinition\",
      \"use\": \"in\"
    },
    {
      \"documentation\": \"The subject(s) that is/are the target of the plan to be applied. The subject may be a Patient, Practitioner, Organization, Location, Device, or Group. Subjects provided in this parameter will be resolved as the subject of the PlanDefinition based on the type of the subject. If multiple subjects of the same type are provided, the behavior is implementation-defined\",
      \"max\": \"*\",
      \"min\": 1,
      \"name\": \"subject\",
      \"searchType\": \"reference\",
      \"type\": \"string\",
      \"use\": \"in\"
    },
    {
      \"documentation\": \"The encounter in context, if any\",
      \"max\": \"1\",
      \"min\": 0,
      \"name\": \"encounter\",
      \"searchType\": \"reference\",
      \"type\": \"string\",
      \"use\": \"in\"
    },
    {
      \"documentation\": \"The practitioner applying the plan definition\",
      \"max\": \"1\",
      \"min\": 0,
      \"name\": \"practitioner\",
      \"searchType\": \"reference\",
      \"type\": \"string\",
      \"use\": \"in\"
    },
    {
      \"documentation\": \"The organization applying the plan definition\",
      \"max\": \"1\",
      \"min\": 0,
      \"name\": \"organization\",
      \"searchType\": \"reference\",
      \"type\": \"string\",
      \"use\": \"in\"
    },
    {
      \"documentation\": \"The type of user initiating the request, e.g. patient, healthcare provider, or specific type of healthcare provider (physician, nurse, etc.)\",
      \"max\": \"1\",
      \"min\": 0,
      \"name\": \"userType\",
      \"type\": \"CodeableConcept\",
      \"use\": \"in\"
    },
    {
      \"documentation\": \"Preferred language of the person using the system\",
      \"max\": \"1\",
      \"min\": 0,
      \"name\": \"userLanguage\",
      \"type\": \"CodeableConcept\",
      \"use\": \"in\"
    },
    {
      \"documentation\": \"The task the system user is performing, e.g. laboratory results review, medication list review, etc. This information can be used to tailor decision support outputs, such as recommended information resources\",
      \"max\": \"1\",
      \"min\": 0,
      \"name\": \"userTaskContext\",
      \"type\": \"CodeableConcept\",
      \"use\": \"in\"
    },
    {
      \"documentation\": \"The current setting of the request (inpatient, outpatient, etc.)\",
      \"max\": \"1\",
      \"min\": 0,
      \"name\": \"setting\",
      \"type\": \"CodeableConcept\",
      \"use\": \"in\"
    },
    {
      \"documentation\": \"Additional detail about the setting of the request, if any\",
      \"max\": \"1\",
      \"min\": 0,
      \"name\": \"settingContext\",
      \"type\": \"CodeableConcept\",
      \"use\": \"in\"
    },
    {
      \"documentation\": \"True if the result of any nested PlanDefinitions should be merged into the final care plan, false if they should be preserved as nested CarePlans in the output. If this parameter is not specified, the default behavior is to preserve nested care plans in the output.\",
      \"max\": \"1\",
      \"min\": 0,
      \"name\": \"mergeNestedCarePlans\",
      \"type\": \"boolean\",
      \"use\": \"in\"
    },
    {
      \"documentation\": \"Any input parameters defined in libraries referenced by the PlanDefinition.  Parameter types are mapped to CQL as specified in the Using CQL With FHIR implementation guide. If a parameter appears more than once in the input Parameters resource, it is represented with a List in the input CQL. If a parameter has parts, it is represented as a Tuple in the input CQL.\",
      \"max\": \"1\",
      \"min\": 0,
      \"name\": \"parameters\",
      \"type\": \"Parameters\",
      \"use\": \"in\"
    },
    {
      \"documentation\": \"Whether to use data from the server performing the evaluation. If this parameter is true (the default), then the operation will use data first from any bundles provided as parameters (through the data and prefetch parameters), second data from the server performing the operation, and third, data from the dataEndpoint parameter (if provided). If this parameter is false, the operation will use data first from the bundles provided in the data or prefetch parameters, and second from the dataEndpoint parameter (if provided).\",
      \"max\": \"1\",
      \"min\": 0,
      \"name\": \"useServerData\",
      \"type\": \"boolean\",
      \"use\": \"in\"
    },
    {
      \"documentation\": \"Data to be made available to the PlanDefinition evaluation. This parameter is exclusive with the prefetchData parameter (i.e. either provide all data as a single bundle, or provide data using multiple bundles with prefetch descriptions).\",
      \"max\": \"1\",
      \"min\": 0,
      \"name\": \"data\",
      \"type\": \"Bundle\",
      \"use\": \"in\"
    },
    {
      \"documentation\": \"Data to be made available to the PlanDefinition evaluation, organized as prefetch response bundles. Each prefetchData parameter specifies either the name of the prefetchKey it is satisfying, a DataRequirement describing the prefetch, or both.\",
      \"max\": \"*\",
      \"min\": 0,
      \"name\": \"prefetchData\",
      \"part\": [
        {
          \"documentation\": \"The key of the prefetch item. This typically corresponds to the name of a parameter in a library, or the name of a prefetch item in a CDS Hooks discovery response\",
          \"max\": \"1\",
          \"min\": 0,
          \"name\": \"key\",
          \"type\": \"string\",
          \"use\": \"in\"
        },
        {
          \"documentation\": \"A DataRequirement describing the content of the prefetch item.\",
          \"max\": \"1\",
          \"min\": 0,
          \"name\": \"descriptor\",
          \"type\": \"DataRequirement\",
          \"use\": \"in\"
        },
        {
          \"documentation\": \"The prefetch data as a Bundle. If the prefetchData has no prefetchResult part, it indicates there is no data associated with this prefetch item.\",
          \"max\": \"1\",
          \"min\": 0,
          \"name\": \"data\",
          \"type\": \"Bundle\",
          \"use\": \"in\"
        }
      ],
      \"use\": \"in\"
    },
    {
      \"documentation\": \"An endpoint to use to access data referenced by retrieve operations in libraries referenced by the PlanDefinition. If provided, this endpoint is used after the data or prefetchData bundles, and the server, if the useServerData parameter is true.\",
      \"max\": \"1\",
      \"min\": 0,
      \"name\": \"dataEndpoint\",
      \"type\": \"Endpoint\",
      \"use\": \"in\"
    },
    {
      \"documentation\": \"Configuration information to resolve canonical artifacts\\n\\nProcessing Semantics:\\n\\nCreate a canonical-like reference (e.g.\\n`{canonical.url}|{canonical.version}` or similar extensions for non-canonical artifacts).\\n\\n* Given a single `artifactEndpointConfiguration`\\n  * When `artifactRoute` is present\\n    * And `artifactRoute` *starts with* canonical or artifact reference\\n    * Then attempt to resolve with `endpointUri` or `endpoint`\\n  * When `artifactRoute` is not present\\n    * Then attempt to resolve with `endpointUri` or `endpoint`\\n* Given multiple `artifactEndpointConfiguration`s\\n  * Then rank order each configuration (see below)\\n  * And attempt to resolve with `endpointUri` or `endpoint` in order until resolved\\n\\nRank each `artifactEndpointConfiguration` such that:\\n* if `artifactRoute` is present *and* `artifactRoute` *starts with* canonical or artifact reference: rank based on number of matching characters \\n* if `artifactRoute` is *not* present: include but rank lower\\n\\nNOTE: For evenly ranked `artifactEndpointConfiguration`s, order as defined in the\\nOperationDefinition.\",
      \"max\": \"*\",
      \"min\": 0,
      \"name\": \"artifactEndpointConfiguration\",
      \"part\": [
        {
          \"documentation\": \"An optional route used to determine whether this endpoint is expected to be able to resolve artifacts that match the route (i.e. start with the route, up to and including the entire url)\",
          \"max\": \"1\",
          \"min\": 0,
          \"name\": \"artifactRoute\",
          \"type\": \"uri\",
          \"use\": \"in\"
        },
        {
          \"documentation\": \"The URI of the endpoint, exclusive with the `endpoint` parameter\",
          \"max\": \"1\",
          \"min\": 0,
          \"name\": \"endpointUri\",
          \"type\": \"uri\",
          \"use\": \"in\"
        },
        {
          \"documentation\": \"An Endpoint resource describing the endpoint, exclusive with the `endpointUri` parameter\",
          \"max\": \"1\",
          \"min\": 0,
          \"name\": \"endpoint\",
          \"type\": \"Endpoint\",
          \"use\": \"in\"
        }
      ],
      \"use\": \"in\"
    },
    {
      \"documentation\": \"An endpoint to use to access terminology (i.e. valuesets, codesystems, and membership testing) referenced by the PlanDefinition. If no terminology endpoint is supplied, the evaluation will attempt to use the server on which the operation is being performed as the terminology server.\",
      \"max\": \"1\",
      \"min\": 0,
      \"name\": \"terminologyEndpoint\",
      \"type\": \"Endpoint\",
      \"use\": \"in\"
    },
    {
      \"documentation\": \"A Bundle for each input subject that is the result of applying the plan definition to that subject.\",
      \"max\": \"*\",
      \"min\": 0,
      \"name\": \"return\",
      \"type\": \"Bundle\",
      \"use\": \"out\"
    }
  ],
  \"publisher\": \"HL7 International / Clinical Decision Support\",
  \"resource\": [
    \"PlanDefinition\"
  ],
  \"resourceType\": \"OperationDefinition\",
  \"status\": \"active\",
  \"system\": false,
  \"title\": \"CPG PlanDefinition Apply\",
  \"type\": true,
  \"url\": \"http://hl7.org/fhir/uv/cpg/OperationDefinition/cpg-plandefinition-apply\",
  \"version\": \"2.0.0\"
}"))
(define (cpg-plandefinition-apply-operation handler)
  (define code "apply")
  (list (operation-entry 'type code "PlanDefinition" handler)
        (operation-entry 'instance code "PlanDefinition" handler)))
(define operation-definitions
  (list cpg-activitydefinition-apply-definition summary-definition cpg-plandefinition-apply-definition))
