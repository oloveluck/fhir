#lang racket/base
;;; GENERATED — DO NOT EDIT (verified by raco fhir check).
;; hl7.fhir.uv.bulkdata#2.0.0.
;; The server the guide states: each of its CapabilityStatements (`capability:<id>`) and its
;; SearchParameters (`search-parameters`), as the package holds them, without the narrative.
(require json)
(provide capability-statements search-parameters
         capability:bulk-data)
(define capability:bulk-data
  (string->jsexpr
   "{
  \"contact\": [
    {
      \"telecom\": [
        {
          \"system\": \"url\",
          \"value\": \"http://hl7.org/Special/committees/fiwg\"
        }
      ]
    }
  ],
  \"date\": \"2021-07-29\",
  \"description\": \"The expected capabilities of a Bulk Data Provider actor (e.g., EHR systems, data warehouses, and other clinical and administrative systems that aim to interoperate by sharing large FHIR datasets) which is responsible for providing responses to the queries submitted by a FHIR Bulk Data Client actor. Systems implementing this capability statement should meet the requirements set by the Bulk Data Access Implementation Guide. A FHIR Bulk Data Client has the option of choosing from this list to access necessary data based on use cases and other contextual requirements.\",
  \"experimental\": false,
  \"fhirVersion\": \"4.0.1\",
  \"format\": [
    \"json\"
  ],
  \"id\": \"bulk-data\",
  \"implementationGuide\": [
    \"http://hl7.org/fhir/uv/bulkdata/ImplementationGuide/hl7.fhir.uv.bulkdata\"
  ],
  \"jurisdiction\": [
    {
      \"coding\": [
        {
          \"code\": \"001\",
          \"system\": \"http://unstats.un.org/unsd/methods/m49/m49.htm\"
        }
      ]
    }
  ],
  \"kind\": \"requirements\",
  \"name\": \"BulkDataIGCapabilityStatement\",
  \"publisher\": \"HL7 International - FHIR Infrastructure Work Group\",
  \"resourceType\": \"CapabilityStatement\",
  \"rest\": [
    {
      \"documentation\": \"These FHIR Operations initiate the generation of data to which the client is authorized -- whether that be all patients, a subset (defined group) of patients, or all available data contained in a FHIR server.\\n\\nThe FHIR server SHALL limit the data returned to only those FHIR resources for which the client is authorized.\\n\\nThe FHIR server SHALL support invocation of this operation using the [FHIR Asynchronous Request Pattern](http://hl7.org/fhir/R4/async.html). Servers SHALL support GET requests and MAY support POST requests that supply parameters using the FHIR [Parameters Resource](https://www.hl7.org/fhir/parameters.html).\",
      \"mode\": \"server\",
      \"operation\": [
        {
          \"definition\": \"http://hl7.org/fhir/uv/bulkdata/OperationDefinition/export\",
          \"documentation\": \"FHIR Operation to export data from a FHIR server, whether or not it is associated with a patient. This supports use cases like backing up a server, or exporting terminology data by restricting the resources returned using the `_type` parameter.\",
          \"extension\": [
            {
              \"url\": \"http://hl7.org/fhir/StructureDefinition/capabilitystatement-expectation\",
              \"valueCode\": \"SHOULD\"
            }
          ],
          \"name\": \"export\"
        }
      ],
      \"resource\": [
        {
          \"operation\": [
            {
              \"definition\": \"http://hl7.org/fhir/uv/bulkdata/OperationDefinition/group-export\",
              \"documentation\": \"FHIR Operation to obtain a detailed set of FHIR resources of diverse resource types pertaining to all patients in specified [Group](https://www.hl7.org/fhir/group.html).\\n\\nIf a FHIR server supports Group-level data export, it SHOULD support reading and searching for `Group` resource. This enables clients to discover available groups based on stable characteristics such as `Group.identifier`.\\n\\nThe [Patient Compartment](https://www.hl7.org/fhir/compartmentdefinition-patient.html) SHOULD be used as a point of reference for recommended resources to be returned and, where applicable, Patient resources SHOULD be returned. Other resources outside of the patient compartment that are helpful in interpreting the patient data (such as Organization and Practitioner) MAY also be returned.\",
              \"extension\": [
                {
                  \"url\": \"http://hl7.org/fhir/StructureDefinition/capabilitystatement-expectation\",
                  \"valueCode\": \"SHOULD\"
                }
              ],
              \"name\": \"group-export\"
            }
          ],
          \"type\": \"Group\"
        },
        {
          \"operation\": [
            {
              \"definition\": \"http://hl7.org/fhir/uv/bulkdata/OperationDefinition/patient-export\",
              \"documentation\": \"FHIR Operation to obtain a detailed set of FHIR resources of diverse resource types pertaining to all patients.\\n\\nThe [Patient Compartment](https://www.hl7.org/fhir/compartmentdefinition-patient.html) SHOULD be used as a point of reference for recommended resources to be returned and, where applicable, Patient resources SHOULD be returned. Other resources outside of the patient compartment that are helpful in interpreting the patient data (such as Organization and Practitioner) MAY also be returned.\",
              \"extension\": [
                {
                  \"url\": \"http://hl7.org/fhir/StructureDefinition/capabilitystatement-expectation\",
                  \"valueCode\": \"SHOULD\"
                }
              ],
              \"name\": \"patient-export\"
            }
          ],
          \"type\": \"Patient\"
        }
      ],
      \"security\": {
        \"description\": \"Servers are encouraged to implement OAuth 2.0 access management in accordance with the [SMART Backend Services: Authorization Guide](authorization.html).  Implementations MAY include non-RESTful services that use authorization schemes other than OAuth 2.0, such as mutual-TLS or signed URLs.\"
      }
    }
  ],
  \"status\": \"active\",
  \"title\": \"FHIR Bulk Data Access Implementation Guide\",
  \"url\": \"http://hl7.org/fhir/uv/bulkdata/CapabilityStatement/bulk-data\",
  \"version\": \"2.0.0\"
}"))
(define capability-statements
  (list
   capability:bulk-data))
(define search-parameters
  (list))
