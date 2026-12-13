#lang racket/base
;;; GENERATED — DO NOT EDIT (verified by raco fhir check).
;; The package's OperationDefinitions as data + scaffold constructors: each
;; <code>-operation takes ONLY the handler `(in req) -> node` and yields the
;; operation-entry list for build-app's #:operations (levels/targets from the OD).
(require json (only-in fhir/kernel/operation-entry operation-entry))
(provide operation-definitions
         events-definition events-operation
         get-ws-binding-token-definition get-ws-binding-token-operation
         status-definition status-operation)
(define events-definition
  (string->jsexpr
   "{
  \"affectsState\": false,
  \"code\": \"events\",
  \"contact\": [
    {
      \"name\": \"HL7 FHIR Infrastructure WG\",
      \"telecom\": [
        {
          \"system\": \"url\",
          \"value\": \"https://hl7.org/Special/committees/fiwg\"
        }
      ]
    },
    {
      \"name\": \"Gino Canessa\",
      \"telecom\": [
        {
          \"system\": \"email\",
          \"value\": \"mailto:gino.canessa@microsoft.com\"
        }
      ]
    },
    {
      \"name\": \"Eric Haas\",
      \"telecom\": [
        {
          \"system\": \"email\",
          \"value\": \"mailto:ehaas@healthedatainc.com\"
        }
      ]
    }
  ],
  \"date\": \"2020-11-30\",
  \"description\": \"This operation is used to search for and return notifications that have been previously triggered by a topic-based Subscription in R4.\",
  \"extension\": [
    {
      \"url\": \"http://hl7.org/fhir/StructureDefinition/structuredefinition-fmm\",
      \"valueInteger\": 0
    },
    {
      \"url\": \"http://hl7.org/fhir/StructureDefinition/structuredefinition-standards-status\",
      \"valueCode\": \"trial-use\"
    }
  ],
  \"id\": \"backport-subscription-events\",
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
  \"name\": \"R5SubscriptionEvents\",
  \"parameter\": [
    {
      \"documentation\": \"The starting event number, inclusive of this event (lower bound).\",
      \"max\": \"1\",
      \"min\": 0,
      \"name\": \"eventsSinceNumber\",
      \"type\": \"string\",
      \"use\": \"in\"
    },
    {
      \"documentation\": \"The ending event number, inclusive of this event (upper bound).\",
      \"max\": \"1\",
      \"min\": 0,
      \"name\": \"eventsUntilNumber\",
      \"type\": \"string\",
      \"use\": \"in\"
    },
    {
      \"documentation\": \"Requested content style of returned data. Codes from backport-content-value-set (e.g., empty, id-only, full-resource). This is a hint to the server what a client would prefer, and MAY be ignored.\",
      \"max\": \"1\",
      \"min\": 0,
      \"name\": \"content\",
      \"type\": \"code\",
      \"use\": \"in\"
    },
    {
      \"documentation\": \"The operation returns a valid notification bundle, with the first entry being the subscription status information resource. The bundle type is \\\"history\\\".\",
      \"max\": \"1\",
      \"min\": 1,
      \"name\": \"return\",
      \"type\": \"Bundle\",
      \"use\": \"out\"
    }
  ],
  \"publisher\": \"HL7 FHIR Infrastructure WG\",
  \"resource\": [
    \"Subscription\"
  ],
  \"resourceType\": \"OperationDefinition\",
  \"status\": \"active\",
  \"system\": false,
  \"type\": false,
  \"url\": \"http://hl7.org/fhir/uv/subscriptions-backport/OperationDefinition/backport-subscription-events\",
  \"version\": \"1.1.0\"
}"))
(define (events-operation handler)
  (define code "events")
  (list (operation-entry 'instance code "Subscription" handler)))
(define get-ws-binding-token-definition
  (string->jsexpr
   "{
  \"affectsState\": false,
  \"code\": \"get-ws-binding-token\",
  \"contact\": [
    {
      \"name\": \"HL7 FHIR Infrastructure WG\",
      \"telecom\": [
        {
          \"system\": \"url\",
          \"value\": \"https://hl7.org/Special/committees/fiwg\"
        }
      ]
    },
    {
      \"name\": \"Gino Canessa\",
      \"telecom\": [
        {
          \"system\": \"email\",
          \"value\": \"mailto:gino.canessa@microsoft.com\"
        }
      ]
    },
    {
      \"name\": \"Eric Haas\",
      \"telecom\": [
        {
          \"system\": \"email\",
          \"value\": \"mailto:ehaas@healthedatainc.com\"
        }
      ]
    }
  ],
  \"date\": \"2020-11-30\",
  \"description\": \"This operation is used to get a token for a websocket client to use in order to bind to one or more subscriptions.\",
  \"extension\": [
    {
      \"url\": \"http://hl7.org/fhir/StructureDefinition/structuredefinition-fmm\",
      \"valueInteger\": 0
    },
    {
      \"url\": \"http://hl7.org/fhir/StructureDefinition/structuredefinition-standards-status\",
      \"valueCode\": \"trial-use\"
    }
  ],
  \"id\": \"backport-subscription-get-ws-binding-token\",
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
  \"name\": \"R5SubscriptionGetWsBindingToken\",
  \"parameter\": [
    {
      \"documentation\": \"At the Instance level, this parameter is ignored. At the Resource level, one or more parameters containing a FHIR id for a Subscription to get a token for. In the absense of any specified ids, the server may either return a token for all Subscriptions available to the caller with a channel-type of websocket or fail the request.\",
      \"max\": \"*\",
      \"min\": 0,
      \"name\": \"id\",
      \"type\": \"id\",
      \"use\": \"in\"
    },
    {
      \"documentation\": \"An access token that a client may use to show authorization during a websocket connection.\",
      \"max\": \"1\",
      \"min\": 1,
      \"name\": \"token\",
      \"type\": \"string\",
      \"use\": \"out\"
    },
    {
      \"documentation\": \"The date and time this token is valid until.\",
      \"max\": \"1\",
      \"min\": 1,
      \"name\": \"expiration\",
      \"type\": \"dateTime\",
      \"use\": \"out\"
    },
    {
      \"documentation\": \"The subscriptions this token is valid for.\",
      \"max\": \"*\",
      \"min\": 0,
      \"name\": \"subscription\",
      \"type\": \"string\",
      \"use\": \"out\"
    },
    {
      \"documentation\": \"The URL the client should use to connect to Websockets.\",
      \"max\": \"1\",
      \"min\": 1,
      \"name\": \"websocket-url\",
      \"type\": \"url\",
      \"use\": \"out\"
    }
  ],
  \"publisher\": \"HL7 FHIR Infrastructure WG\",
  \"resource\": [
    \"Subscription\"
  ],
  \"resourceType\": \"OperationDefinition\",
  \"status\": \"active\",
  \"system\": false,
  \"type\": true,
  \"url\": \"http://hl7.org/fhir/uv/subscriptions-backport/OperationDefinition/backport-subscription-get-ws-binding-token\",
  \"version\": \"1.1.0\"
}"))
(define (get-ws-binding-token-operation handler)
  (define code "get-ws-binding-token")
  (list (operation-entry 'type code "Subscription" handler)
        (operation-entry 'instance code "Subscription" handler)))
(define status-definition
  (string->jsexpr
   "{
  \"affectsState\": false,
  \"code\": \"status\",
  \"contact\": [
    {
      \"name\": \"HL7 FHIR Infrastructure WG\",
      \"telecom\": [
        {
          \"system\": \"url\",
          \"value\": \"https://hl7.org/Special/committees/fiwg\"
        }
      ]
    },
    {
      \"name\": \"Gino Canessa\",
      \"telecom\": [
        {
          \"system\": \"email\",
          \"value\": \"mailto:gino.canessa@microsoft.com\"
        }
      ]
    },
    {
      \"name\": \"Eric Haas\",
      \"telecom\": [
        {
          \"system\": \"email\",
          \"value\": \"mailto:ehaas@healthedatainc.com\"
        }
      ]
    }
  ],
  \"date\": \"2020-11-30\",
  \"description\": \"This operation is used to return the current status information about one or more topic-based Subscriptions in R4.\",
  \"extension\": [
    {
      \"url\": \"http://hl7.org/fhir/StructureDefinition/structuredefinition-fmm\",
      \"valueInteger\": 0
    },
    {
      \"url\": \"http://hl7.org/fhir/StructureDefinition/structuredefinition-standards-status\",
      \"valueCode\": \"trial-use\"
    }
  ],
  \"id\": \"backport-subscription-status\",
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
  \"name\": \"R5SubscriptionStatus\",
  \"parameter\": [
    {
      \"documentation\": \"At the Instance level, this parameter is ignored.  At the Resource level, one or more parameters containing a FHIR id for a Subscription to get status information for. In the absence of any specified ids, the server returns the status for all Subscriptions available to the caller. Multiple values are joined via OR (e.g., \\\"id1\\\" OR \\\"id2\\\").\",
      \"max\": \"*\",
      \"min\": 0,
      \"name\": \"id\",
      \"type\": \"id\",
      \"use\": \"in\"
    },
    {
      \"documentation\": \"At the Instance level, this parameter is ignored. At the Resource level, a Subscription status to filter by (e.g., \\\"active\\\"). In the absence of any specified status values, the server does not filter contents based on the status. Multiple values are joined via OR (e.g., \\\"error\\\" OR \\\"off\\\").\",
      \"max\": \"*\",
      \"min\": 0,
      \"name\": \"status\",
      \"type\": \"code\",
      \"use\": \"in\"
    },
    {
      \"documentation\": \"The operation returns a bundle containing one or more subscription status resources, one per Subscription being queried. The Bundle type is \\\"searchset\\\".\",
      \"max\": \"1\",
      \"min\": 1,
      \"name\": \"return\",
      \"type\": \"Bundle\",
      \"use\": \"out\"
    }
  ],
  \"publisher\": \"HL7 FHIR Infrastructure WG\",
  \"resource\": [
    \"Subscription\"
  ],
  \"resourceType\": \"OperationDefinition\",
  \"status\": \"active\",
  \"system\": false,
  \"type\": true,
  \"url\": \"http://hl7.org/fhir/uv/subscriptions-backport/OperationDefinition/backport-subscription-status\",
  \"version\": \"1.1.0\"
}"))
(define (status-operation handler)
  (define code "status")
  (list (operation-entry 'type code "Subscription" handler)
        (operation-entry 'instance code "Subscription" handler)))
(define operation-definitions
  (list events-definition get-ws-binding-token-definition status-definition))
