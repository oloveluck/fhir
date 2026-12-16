#lang racket/base

;;; tests/smart-spec-test.rkt — fhir/smart/spec, generated from SMART App Launch 2.2.0's pages
;;; (codegen/smart-spec.rkt), is a fresh generation, and says what the pages say: the facts below
;;; are each read off the vendored Markdown (fhir-spec/inputs/smart-app-launch/) by hand.

(require rackunit racket/list
         fhir/codegen/smart-spec fhir/smart/spec fhir/kernel/smart-definition)

(check-equal? (check-smart-spec) '() "fhir/smart/spec.rkt is what `raco fhir regen smart` writes")

;; conformance.md, "Capabilities": twenty, the last the experimental app state
(check-equal? (length capabilities) 20)
(check-equal? (smart-capability-name (first capabilities)) "launch-ehr")
(check-true (smart-capability-experimental? (last capabilities)))
;; "Metadata": the four REQUIRED fields
(check-equal? (field-names configuration-fields 'required)
              '("grant_types_supported" "token_endpoint" "capabilities" "code_challenge_methods_supported"))
;; the railroad diagram, and the permissions with their interactions
(check-equal? scope-contexts '("patient" "user" "system"))
(check-equal? scope-letters '("c" "r" "u" "d" "s"))
(check-equal? (map smart-permission-letter permissions) (string->list "cruds"))
(check-equal? (smart-permission-interactions (fifth permissions))
              '(("type" . "search") ("type" . "history") ("system" . "search") ("system" . "history")))
(check-equal? (map smart-v1-permissions v1-permissions) '("rs" "cud" "cruds"))
;; the tables: Backend Services' token request and the authentication JWT's claims
(check-equal? (table-fixed table:backend-services/obtain-access-token/request "grant_type") "client_credentials")
(check-equal? (table-fixed table:backend-services/obtain-access-token/request "client_assertion_type")
              "urn:ietf:params:oauth:client-assertion-type:jwt-bearer")
(check-equal? (table-required table:client-confidential-asymmetric/authenticating-to-the-token-endpoint/request/authentication-jwt-claims)
              '("iss" "sub" "aud" "exp" "jti"))
(check-equal? (length tables) 18)
;; the scopes page's grid tables: the launch, identity and refresh scopes, the launch context
(check-equal? (table-names table:scopes-and-launch-context/scopes-for-requesting-context-data) '("launch/patient" "launch/encounter"))
(check-equal? (table-names table:scopes-and-launch-context/scopes-for-requesting-a-refresh-token) '("online_access" "offline_access"))
(check-not-false (member "fhirUser" (table-names table:scopes-and-launch-context/quick-start)))
(check-equal? (take (table-names table:scopes-and-launch-context/scopes-for-requesting-context-data/launch-context-arrives-with-your-access-token) 4)
              '("patient" "encounter" "fhirContext" "need_patient_banner"))
