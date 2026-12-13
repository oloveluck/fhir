#lang racket/base
;;; GENERATED — DO NOT EDIT (verified by raco fhir check).
;; hl7.fhir.uv.subscriptions-backport.r4#1.1.0.
;; The server the guide states: each of its CapabilityStatements (`capability:<id>`) and its
;; SearchParameters (`search-parameters`), as the package holds them, without the narrative.
(require json)
(provide capability-statements search-parameters
         capability:backport-subscription-server
         capability:backport-subscription-server-r4)
(define capability:backport-subscription-server
  (string->jsexpr
   "{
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
  \"description\": \"CapabilityStatement describing the required and optional capabilities of a FHIR Server supporting backported R5 Subscriptions in R4B.\",
  \"fhirVersion\": \"4.0.0\",
  \"format\": [
    \"xml\",
    \"json\"
  ],
  \"id\": \"backport-subscription-server\",
  \"implementationGuide\": [
    \"http://hl7.org/fhir/uv/subscriptions-backport/ImplementationGuide/hl7.fhir.uv.subscriptions-backport\"
  ],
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
  \"kind\": \"requirements\",
  \"name\": \"BackportSubscriptionCapabilityStatement\",
  \"publisher\": \"HL7 FHIR Infrastructure WG\",
  \"resourceType\": \"CapabilityStatement\",
  \"rest\": [
    {
      \"_mode\": {
        \"extension\": [
          {
            \"url\": \"http://hl7.org/fhir/StructureDefinition/capabilitystatement-expectation\",
            \"valueCode\": \"SHALL\"
          }
        ]
      },
      \"mode\": \"server\",
      \"resource\": [
        {
          \"extension\": [
            {
              \"url\": \"http://hl7.org/fhir/StructureDefinition/capabilitystatement-expectation\",
              \"valueCode\": \"SHALL\"
            }
          ],
          \"interaction\": [
            {
              \"code\": \"read\",
              \"extension\": [
                {
                  \"url\": \"http://hl7.org/fhir/StructureDefinition/capabilitystatement-expectation\",
                  \"valueCode\": \"SHALL\"
                }
              ]
            },
            {
              \"code\": \"create\",
              \"extension\": [
                {
                  \"url\": \"http://hl7.org/fhir/StructureDefinition/capabilitystatement-expectation\",
                  \"valueCode\": \"MAY\"
                }
              ]
            },
            {
              \"code\": \"update\",
              \"extension\": [
                {
                  \"url\": \"http://hl7.org/fhir/StructureDefinition/capabilitystatement-expectation\",
                  \"valueCode\": \"MAY\"
                }
              ]
            },
            {
              \"code\": \"delete\",
              \"extension\": [
                {
                  \"url\": \"http://hl7.org/fhir/StructureDefinition/capabilitystatement-expectation\",
                  \"valueCode\": \"MAY\"
                }
              ]
            }
          ],
          \"searchParam\": [
            {
              \"definition\": \"http://hl7.org/fhir/SearchParameter/SubscriptionTopic-url\",
              \"extension\": [
                {
                  \"url\": \"http://hl7.org/fhir/StructureDefinition/capabilitystatement-expectation\",
                  \"valueCode\": \"SHALL\"
                }
              ],
              \"name\": \"url\",
              \"type\": \"uri\"
            },
            {
              \"definition\": \"http://hl7.org/fhir/SearchParameter/SubscriptionTopic-derived-or-self\",
              \"extension\": [
                {
                  \"url\": \"http://hl7.org/fhir/StructureDefinition/capabilitystatement-expectation\",
                  \"valueCode\": \"SHALL\"
                }
              ],
              \"name\": \"derived-or-self\",
              \"type\": \"uri\"
            },
            {
              \"definition\": \"http://hl7.org/fhir/SearchParameter/SubscriptionTopic-resource\",
              \"extension\": [
                {
                  \"url\": \"http://hl7.org/fhir/StructureDefinition/capabilitystatement-expectation\",
                  \"valueCode\": \"SHOULD\"
                }
              ],
              \"name\": \"resource\",
              \"type\": \"uri\"
            },
            {
              \"definition\": \"http://hl7.org/fhir/SearchParameter/SubscriptionTopic-title\",
              \"extension\": [
                {
                  \"url\": \"http://hl7.org/fhir/StructureDefinition/capabilitystatement-expectation\",
                  \"valueCode\": \"SHOULD\"
                }
              ],
              \"name\": \"title\",
              \"type\": \"string\"
            },
            {
              \"definition\": \"http://hl7.org/fhir/SearchParameter/SubscriptionTopic-trigger-description\",
              \"extension\": [
                {
                  \"url\": \"http://hl7.org/fhir/StructureDefinition/capabilitystatement-expectation\",
                  \"valueCode\": \"SHOULD\"
                }
              ],
              \"name\": \"trigger-description\",
              \"type\": \"string\"
            }
          ],
          \"type\": \"SubscriptionTopic\"
        },
        {
          \"_supportedProfile\": [
            {
              \"extension\": [
                {
                  \"url\": \"http://hl7.org/fhir/StructureDefinition/capabilitystatement-expectation\",
                  \"valueCode\": \"SHOULD\"
                }
              ]
            }
          ],
          \"extension\": [
            {
              \"url\": \"http://hl7.org/fhir/StructureDefinition/capabilitystatement-expectation\",
              \"valueCode\": \"SHALL\"
            }
          ],
          \"interaction\": [
            {
              \"code\": \"read\",
              \"extension\": [
                {
                  \"url\": \"http://hl7.org/fhir/StructureDefinition/capabilitystatement-expectation\",
                  \"valueCode\": \"SHALL\"
                }
              ]
            },
            {
              \"code\": \"create\",
              \"extension\": [
                {
                  \"url\": \"http://hl7.org/fhir/StructureDefinition/capabilitystatement-expectation\",
                  \"valueCode\": \"SHOULD\"
                }
              ]
            },
            {
              \"code\": \"update\",
              \"extension\": [
                {
                  \"url\": \"http://hl7.org/fhir/StructureDefinition/capabilitystatement-expectation\",
                  \"valueCode\": \"SHOULD\"
                }
              ]
            },
            {
              \"code\": \"delete\",
              \"extension\": [
                {
                  \"url\": \"http://hl7.org/fhir/StructureDefinition/capabilitystatement-expectation\",
                  \"valueCode\": \"SHOULD\"
                }
              ]
            }
          ],
          \"operation\": [
            {
              \"definition\": \"http://hl7.org/fhir/uv/subscriptions-backport/OperationDefinition/backport-subscription-status\",
              \"extension\": [
                {
                  \"url\": \"http://hl7.org/fhir/StructureDefinition/capabilitystatement-expectation\",
                  \"valueCode\": \"SHALL\"
                }
              ],
              \"name\": \"$status\"
            },
            {
              \"definition\": \"http://hl7.org/fhir/uv/subscriptions-backport/OperationDefinition/backport-subscription-events\",
              \"extension\": [
                {
                  \"url\": \"http://hl7.org/fhir/StructureDefinition/capabilitystatement-expectation\",
                  \"valueCode\": \"MAY\"
                }
              ],
              \"name\": \"$events\"
            },
            {
              \"definition\": \"http://hl7.org/fhir/uv/subscriptions-backport/OperationDefinition/backport-subscription-get-ws-binding-token\",
              \"extension\": [
                {
                  \"url\": \"http://hl7.org/fhir/StructureDefinition/capabilitystatement-expectation\",
                  \"valueCode\": \"MAY\"
                }
              ],
              \"name\": \"$get-ws-binding-token\"
            }
          ],
          \"searchParam\": [
            {
              \"definition\": \"http://hl7.org/fhir/SearchParameter/Subscription-url\",
              \"extension\": [
                {
                  \"url\": \"http://hl7.org/fhir/StructureDefinition/capabilitystatement-expectation\",
                  \"valueCode\": \"SHALL\"
                }
              ],
              \"name\": \"url\",
              \"type\": \"uri\"
            },
            {
              \"definition\": \"http://hl7.org/fhir/SearchParameter/Subscription-status\",
              \"extension\": [
                {
                  \"url\": \"http://hl7.org/fhir/StructureDefinition/capabilitystatement-expectation\",
                  \"valueCode\": \"SHOULD\"
                }
              ],
              \"name\": \"status\",
              \"type\": \"token\"
            }
          ],
          \"supportedProfile\": [
            \"http://hl7.org/fhir/uv/subscriptions-backport/StructureDefinition/backport-subscription\"
          ],
          \"type\": \"Subscription\"
        }
      ]
    }
  ],
  \"status\": \"active\",
  \"url\": \"http://hl7.org/fhir/uv/subscriptions-backport/CapabilityStatement/backport-subscription-server\",
  \"version\": \"1.1.0\"
}"))
(define capability:backport-subscription-server-r4
  (string->jsexpr
   "{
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
  \"description\": \"CapabilityStatement describing the required and optional capabilities of a FHIR Server supporting backported R5 Subscriptions in R4.\",
  \"fhirVersion\": \"4.0.0\",
  \"format\": [
    \"xml\",
    \"json\"
  ],
  \"id\": \"backport-subscription-server-r4\",
  \"implementationGuide\": [
    \"http://hl7.org/fhir/uv/subscriptions-backport/ImplementationGuide/hl7.fhir.uv.subscriptions-backport\"
  ],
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
  \"kind\": \"requirements\",
  \"name\": \"BackportSubscriptionCapabilityStatementR4\",
  \"publisher\": \"HL7 FHIR Infrastructure WG\",
  \"resourceType\": \"CapabilityStatement\",
  \"rest\": [
    {
      \"_mode\": {
        \"extension\": [
          {
            \"url\": \"http://hl7.org/fhir/StructureDefinition/capabilitystatement-expectation\",
            \"valueCode\": \"SHALL\"
          }
        ]
      },
      \"mode\": \"server\",
      \"resource\": [
        {
          \"_supportedProfile\": [
            {
              \"extension\": [
                {
                  \"url\": \"http://hl7.org/fhir/StructureDefinition/capabilitystatement-expectation\",
                  \"valueCode\": \"SHOULD\"
                }
              ]
            }
          ],
          \"extension\": [
            {
              \"url\": \"http://hl7.org/fhir/StructureDefinition/capabilitystatement-expectation\",
              \"valueCode\": \"SHALL\"
            }
          ],
          \"interaction\": [
            {
              \"code\": \"read\",
              \"extension\": [
                {
                  \"url\": \"http://hl7.org/fhir/StructureDefinition/capabilitystatement-expectation\",
                  \"valueCode\": \"SHALL\"
                }
              ]
            },
            {
              \"code\": \"create\",
              \"extension\": [
                {
                  \"url\": \"http://hl7.org/fhir/StructureDefinition/capabilitystatement-expectation\",
                  \"valueCode\": \"SHOULD\"
                }
              ]
            },
            {
              \"code\": \"update\",
              \"extension\": [
                {
                  \"url\": \"http://hl7.org/fhir/StructureDefinition/capabilitystatement-expectation\",
                  \"valueCode\": \"SHOULD\"
                }
              ]
            },
            {
              \"code\": \"delete\",
              \"extension\": [
                {
                  \"url\": \"http://hl7.org/fhir/StructureDefinition/capabilitystatement-expectation\",
                  \"valueCode\": \"SHOULD\"
                }
              ]
            }
          ],
          \"operation\": [
            {
              \"definition\": \"http://hl7.org/fhir/uv/subscriptions-backport/OperationDefinition/backport-subscription-status\",
              \"extension\": [
                {
                  \"url\": \"http://hl7.org/fhir/StructureDefinition/capabilitystatement-expectation\",
                  \"valueCode\": \"SHALL\"
                }
              ],
              \"name\": \"$status\"
            },
            {
              \"definition\": \"http://hl7.org/fhir/uv/subscriptions-backport/OperationDefinition/backport-subscription-events\",
              \"extension\": [
                {
                  \"url\": \"http://hl7.org/fhir/StructureDefinition/capabilitystatement-expectation\",
                  \"valueCode\": \"MAY\"
                }
              ],
              \"name\": \"$events\"
            },
            {
              \"definition\": \"http://hl7.org/fhir/uv/subscriptions-backport/OperationDefinition/backport-subscription-get-ws-binding-token\",
              \"extension\": [
                {
                  \"url\": \"http://hl7.org/fhir/StructureDefinition/capabilitystatement-expectation\",
                  \"valueCode\": \"MAY\"
                }
              ],
              \"name\": \"$get-ws-binding-token\"
            }
          ],
          \"searchParam\": [
            {
              \"definition\": \"http://hl7.org/fhir/SearchParameter/Subscription-url\",
              \"extension\": [
                {
                  \"url\": \"http://hl7.org/fhir/StructureDefinition/capabilitystatement-expectation\",
                  \"valueCode\": \"SHALL\"
                }
              ],
              \"name\": \"url\",
              \"type\": \"uri\"
            },
            {
              \"definition\": \"http://hl7.org/fhir/SearchParameter/Subscription-status\",
              \"extension\": [
                {
                  \"url\": \"http://hl7.org/fhir/StructureDefinition/capabilitystatement-expectation\",
                  \"valueCode\": \"SHOULD\"
                }
              ],
              \"name\": \"status\",
              \"type\": \"token\"
            }
          ],
          \"supportedProfile\": [
            \"http://hl7.org/fhir/uv/subscriptions-backport/StructureDefinition/backport-subscription\"
          ],
          \"type\": \"Subscription\"
        }
      ]
    }
  ],
  \"status\": \"active\",
  \"url\": \"http://hl7.org/fhir/uv/subscriptions-backport/CapabilityStatement/backport-subscription-server-r4\",
  \"version\": \"1.1.0\"
}"))
(define capability-statements
  (list
   capability:backport-subscription-server
   capability:backport-subscription-server-r4))
(define search-parameters
  (list
   (string->jsexpr
   "{
  \"base\": [
    \"Subscription\"
  ],
  \"code\": \"custom-channel\",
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
  \"date\": \"2023-01-11T15:34:32+11:00\",
  \"description\": \"This SearchParameter enables query of subscriptions by additional channel type.\",
  \"experimental\": true,
  \"expression\": \"(extension('http://hl7.org/fhir/uv/subscriptions-backport/StructureDefinition/backport-channel-type').value as Coding)\",
  \"id\": \"Subscription-custom-channel\",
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
  \"name\": \"SubscriptionCustomChannelSearchParameter\",
  \"publisher\": \"HL7 FHIR Infrastructure WG\",
  \"resourceType\": \"SearchParameter\",
  \"status\": \"draft\",
  \"type\": \"string\",
  \"url\": \"http://hl7.org/fhir/uv/subscriptions-backport/SearchParameter/Subscription-custom-channel\",
  \"version\": \"1.1.0\",
  \"xpathUsage\": \"normal\"
}")
   (string->jsexpr
   "{
  \"base\": [
    \"Subscription\"
  ],
  \"code\": \"filter-criteria\",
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
  \"date\": \"2023-01-11T15:34:32+11:00\",
  \"description\": \"This SearchParameter enables query of subscriptions by filter criteria.\",
  \"experimental\": true,
  \"expression\": \"(extension('http://hl7.org/fhir/uv/subscriptions-backport/StructureDefinition/backport-filter-criteria').value as string)\",
  \"id\": \"Subscription-filter-criteria\",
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
  \"name\": \"SubscriptionFilterCriteriaSearchParameter\",
  \"publisher\": \"HL7 FHIR Infrastructure WG\",
  \"resourceType\": \"SearchParameter\",
  \"status\": \"draft\",
  \"type\": \"string\",
  \"url\": \"http://hl7.org/fhir/uv/subscriptions-backport/SearchParameter/Subscription-filter-criteria\",
  \"version\": \"1.1.0\",
  \"xpathUsage\": \"normal\"
}")
   (string->jsexpr
   "{
  \"base\": [
    \"Subscription\"
  ],
  \"code\": \"payload-type\",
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
  \"date\": \"2023-01-11T15:34:32+11:00\",
  \"description\": \"This SearchParameter enables query of subscriptions by payload type.\",
  \"experimental\": true,
  \"expression\": \"(extension('http://hl7.org/fhir/uv/subscriptions-backport/StructureDefinition/backport-payload-content').value as Code)\",
  \"id\": \"Subscription-payload-type\",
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
  \"name\": \"SubscriptionPayloadTypeSearchParameter\",
  \"publisher\": \"HL7 FHIR Infrastructure WG\",
  \"resourceType\": \"SearchParameter\",
  \"status\": \"draft\",
  \"type\": \"string\",
  \"url\": \"http://hl7.org/fhir/uv/subscriptions-backport/SearchParameter/Subscription-payload-type\",
  \"version\": \"1.1.0\",
  \"xpathUsage\": \"normal\"
}")
   (string->jsexpr
   "{
  \"base\": [
    \"Subscription\"
  ],
  \"code\": \"topic\",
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
  \"date\": \"2023-01-11T15:34:32+11:00\",
  \"description\": \"This SearchParameter enables query of subscriptions by canonical topic-url.\",
  \"experimental\": true,
  \"expression\": \"Subscription.criteria\",
  \"id\": \"Subscription-topic\",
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
  \"name\": \"SubscriptionTopicSearchParameter\",
  \"publisher\": \"HL7 FHIR Infrastructure WG\",
  \"resourceType\": \"SearchParameter\",
  \"status\": \"draft\",
  \"type\": \"uri\",
  \"url\": \"http://hl7.org/fhir/uv/subscriptions-backport/SearchParameter/Subscription-topic\",
  \"version\": \"1.1.0\",
  \"xpathUsage\": \"normal\"
}")))
