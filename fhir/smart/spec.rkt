#lang racket/base
;;; GENERATED — DO NOT EDIT (verified by raco fhir check).
;; SMART App Launch 2.2.0, from its specification's Markdown source (HL7/smart-app-launch at
;; 13449f93ba52d401d29ca9e72e8a4cbced8d6424, CC-BY-4.0; fhir-spec/inputs/smart-app-launch/):
;; its capabilities, the .well-known/smart-configuration fields, the scope permissions, v1's
;; permissions as v2's, and each table of its pages (codegen/smart-spec.rkt says where each is read).
(require fhir/kernel/smart-definition)
(provide capabilities configuration-fields permissions v1-permissions scope-contexts scope-letters tables
         table:app-launch/launch-app-ehr-launch/request
         table:app-launch/obtain-authorization-code/request
         table:app-launch/obtain-authorization-code/response
         table:app-launch/obtain-access-token/request
         table:app-launch/obtain-access-token/response
         table:app-launch/refresh-access-token/request
         table:app-launch/refresh-access-token/response
         table:backend-services/obtain-access-token/request
         table:backend-services/obtain-access-token/response
         table:client-confidential-asymmetric/authenticating-to-the-token-endpoint/request/authentication-jwt-header-values
         table:client-confidential-asymmetric/authenticating-to-the-token-endpoint/request/authentication-jwt-claims
         table:client-confidential-asymmetric/authenticating-to-the-token-endpoint/request/parameters
         table:scopes-and-launch-context/quick-start
         table:scopes-and-launch-context/scopes-for-requesting-fhir-resources/wildcard-scopes
         table:scopes-and-launch-context/scopes-for-requesting-context-data
         table:scopes-and-launch-context/scopes-for-requesting-context-data/launch-context-arrives-with-your-access-token
         table:scopes-and-launch-context/scopes-for-requesting-context-data/fhircontext
         table:scopes-and-launch-context/scopes-for-requesting-a-refresh-token)

(define capabilities
  (list
   #s(smart-capability "launch-ehr" "Launch Modes" #f)
   #s(smart-capability "launch-standalone" "Launch Modes" #f)
   #s(smart-capability "authorize-post" "Authorization Methods" #f)
   #s(smart-capability "client-public" "Client Types" #f)
   #s(smart-capability "client-confidential-symmetric" "Client Types" #f)
   #s(smart-capability "client-confidential-asymmetric" "Client Types" #f)
   #s(smart-capability "sso-openid-connect" "Single Sign-on" #f)
   #s(smart-capability "context-banner" "Launch Context for UI Integration" #f)
   #s(smart-capability "context-style" "Launch Context for UI Integration" #t)
   #s(smart-capability "context-ehr-patient" "Launch Context for EHR Launch" #f)
   #s(smart-capability "context-ehr-encounter" "Launch Context for EHR Launch" #f)
   #s(smart-capability "context-standalone-patient" "Launch Context for Standalone Launch" #f)
   #s(smart-capability "context-standalone-encounter" "Launch Context for Standalone Launch" #f)
   #s(smart-capability "permission-offline" "Permissions" #f)
   #s(smart-capability "permission-online" "Permissions" #t)
   #s(smart-capability "permission-patient" "Permissions" #f)
   #s(smart-capability "permission-user" "Permissions" #f)
   #s(smart-capability "permission-v1" "Permissions" #f)
   #s(smart-capability "permission-v2" "Permissions" #f)
   #s(smart-capability "smart-app-state" "App State (Experimental)" #t)))

(define configuration-fields
  (list
   #s(smart-field "issuer" conditional)
   #s(smart-field "jwks_uri" conditional)
   #s(smart-field "authorization_endpoint" conditional)
   #s(smart-field "grant_types_supported" required)
   #s(smart-field "token_endpoint" required)
   #s(smart-field "token_endpoint_auth_methods_supported" optional)
   #s(smart-field "registration_endpoint" optional)
   #s(smart-field "smart_app_state_endpoint" optional)
   #s(smart-field "associated_endpoints" optional)
   #s(smart-field "user_access_brand_bundle" recommended)
   #s(smart-field "user_access_brand_identifier" recommended)
   #s(smart-field "scopes_supported" recommended)
   #s(smart-field "response_types_supported" recommended)
   #s(smart-field "management_endpoint" recommended)
   #s(smart-field "introspection_endpoint" recommended)
   #s(smart-field "revocation_endpoint" recommended)
   #s(smart-field "capabilities" required)
   #s(smart-field "code_challenge_methods_supported" required)))

(define permissions
  (list
   #s(smart-permission #\c "create" (("type" . "create")))
   #s(smart-permission #\r "read" (("instance" . "read") ("instance" . "vread") ("instance" . "history")))
   #s(smart-permission #\u "update" (("instance" . "update") ("instance" . "patch")))
   #s(smart-permission #\d "delete" (("instance" . "delete")))
   #s(smart-permission #\s "search" (("type" . "search") ("type" . "history") ("system" . "search") ("system" . "history")))))

(define v1-permissions
  (list
   #s(smart-v1 "read" "rs")
   #s(smart-v1 "write" "cud")
   #s(smart-v1 "*" "cruds")))

;; the scope grammar's railroad diagram: its contexts, and its permission letters in order
(define scope-contexts '("patient" "user" "system"))
(define scope-letters '("c" "r" "u" "d" "s"))

(define table:app-launch/launch-app-ehr-launch/request
  #s(smart-table "Parameters" (#s(smart-row "iss" #t #f) #s(smart-row "launch" #t #f))))

(define table:app-launch/obtain-authorization-code/request
  #s(smart-table "Parameters" (#s(smart-row "response_type" #t "code") #s(smart-row "client_id" #t #f) #s(smart-row "redirect_uri" #t #f) #s(smart-row "launch" #f #f) #s(smart-row "scope" #t #f) #s(smart-row "state" #t #f) #s(smart-row "aud" #t #f) #s(smart-row "code_challenge" #t #f) #s(smart-row "code_challenge_method" #t #f))))

(define table:app-launch/obtain-authorization-code/response
  #s(smart-table "Parameters" (#s(smart-row "code" #t #f) #s(smart-row "state" #t #f))))

(define table:app-launch/obtain-access-token/request
  #s(smart-table "Parameters" (#s(smart-row "grant_type" #t "authorization_code") #s(smart-row "code" #t #f) #s(smart-row "redirect_uri" #t #f) #s(smart-row "code_verifier" #t #f) #s(smart-row "client_id" #f #f))))

(define table:app-launch/obtain-access-token/response
  #s(smart-table "Parameters" (#s(smart-row "access_token" #t #f) #s(smart-row "token_type" #t "Bearer") #s(smart-row "expires_in" #f #f) #s(smart-row "scope" #t #f) #s(smart-row "id_token" #f #f) #s(smart-row "refresh_token" #f #f) #s(smart-row "authorization_details {%include exp.html%}" #f #f))))

(define table:app-launch/refresh-access-token/request
  #s(smart-table "Parameters" (#s(smart-row "grant_type" #t "refresh_token") #s(smart-row "refresh_token" #t #f) #s(smart-row "scope" #f #f))))

(define table:app-launch/refresh-access-token/response
  #s(smart-table "JSON Object property name" (#s(smart-row "access_token" #t #f) #s(smart-row "token_type" #t #f) #s(smart-row "expires_in" #t #f) #s(smart-row "scope" #t #f) #s(smart-row "refresh_token" #f #f) #s(smart-row "authorization_details{%include exp.html%}" #f #f))))

(define table:backend-services/obtain-access-token/request
  #s(smart-table "Parameters" (#s(smart-row "scope" #t #f) #s(smart-row "grant_type" #t "client_credentials") #s(smart-row "client_assertion_type" #t "urn:ietf:params:oauth:client-assertion-type:jwt-bearer") #s(smart-row "client_assertion" #t #f))))

(define table:backend-services/obtain-access-token/response
  #s(smart-table "Access token response: property names" (#s(smart-row "access_token" #t #f) #s(smart-row "token_type" #t "bearer") #s(smart-row "expires_in" #t #f) #s(smart-row "scope" #t #f))))

(define table:client-confidential-asymmetric/authenticating-to-the-token-endpoint/request/authentication-jwt-header-values
  #s(smart-table "Authentication JWT Header Values" (#s(smart-row "alg" #t #f) #s(smart-row "kid" #t #f) #s(smart-row "typ" #t "JWT") #s(smart-row "jku" #f #f))))

(define table:client-confidential-asymmetric/authenticating-to-the-token-endpoint/request/authentication-jwt-claims
  #s(smart-table "Authentication JWT Claims" (#s(smart-row "iss" #t #f) #s(smart-row "sub" #t #f) #s(smart-row "aud" #t #f) #s(smart-row "exp" #t #f) #s(smart-row "jti" #t #f))))

(define table:client-confidential-asymmetric/authenticating-to-the-token-endpoint/request/parameters
  #s(smart-table "Parameters" (#s(smart-row "client_assertion_type" #t "urn:ietf:params:oauth:client-assertion-type:jwt-bearer") #s(smart-row "client_assertion" #t #f))))

(define table:scopes-and-launch-context/quick-start
  #s(smart-table "Scope" (#s(smart-row "patient/*.rs" #f #f) #s(smart-row "user/*.cruds" #f #f) #s(smart-row "openid" #f #f) #s(smart-row "fhirUser" #f #f) #s(smart-row "launch" #f #f) #s(smart-row "launch/patient" #f #f) #s(smart-row "offline_access" #f #f) #s(smart-row "online_access" #f #f))))

(define table:scopes-and-launch-context/scopes-for-requesting-fhir-resources/wildcard-scopes
  #s(smart-table "Granted Scope" (#s(smart-row "patient/AllergyIntolerance.cruds" #f #f) #s(smart-row "patient/AllergyIntolerance.rs" #f #f) #s(smart-row "patient/AllergyIntolerance.cud" #f #f) #s(smart-row "patient/AllergyIntolerance.rs" #f #f) #s(smart-row "patient/AllergyIntolerance.cud" #f #f) #s(smart-row "patient/*.rs" #f #f) #s(smart-row "patient/*.cruds" #f #f) #s(smart-row "patient/Observation.rs" #f #f) #s(smart-row "\"\"" #f #f))))

(define table:scopes-and-launch-context/scopes-for-requesting-context-data
  #s(smart-table "Requested Scope" (#s(smart-row "launch/patient" #f #f) #s(smart-row "launch/encounter" #f #f))))

(define table:scopes-and-launch-context/scopes-for-requesting-context-data/launch-context-arrives-with-your-access-token
  #s(smart-table "Launch context parameter" (#s(smart-row "patient" #f #f) #s(smart-row "encounter" #f #f) #s(smart-row "fhirContext" #f #f) #s(smart-row "need_patient_banner" #f #f) #s(smart-row "intent" #f #f) #s(smart-row "smart_style_url" #f #f) #s(smart-row "tenant" #f #f))))

(define table:scopes-and-launch-context/scopes-for-requesting-context-data/fhircontext
  #s(smart-table "Style Property" (#s(smart-row "color_background" #f #f) #s(smart-row "color_error" #f #f) #s(smart-row "color_highlight" #f #f) #s(smart-row "color_modal_backdrop" #f #f) #s(smart-row "color_success" #f #f) #s(smart-row "color_text" #f #f) #s(smart-row "dim_border_radius" #f #f) #s(smart-row "dim_font_size" #f #f) #s(smart-row "dim_spacing_size" #f #f) #s(smart-row "font_family_body" #f #f) #s(smart-row "font_family_heading" #f #f))))

(define table:scopes-and-launch-context/scopes-for-requesting-a-refresh-token
  #s(smart-table "Scope" (#s(smart-row "online_access" #f #f) #s(smart-row "offline_access" #f #f))))
;; every table by its identifier
(define tables
  (list
   (cons 'table:app-launch/launch-app-ehr-launch/request table:app-launch/launch-app-ehr-launch/request)
   (cons 'table:app-launch/obtain-authorization-code/request table:app-launch/obtain-authorization-code/request)
   (cons 'table:app-launch/obtain-authorization-code/response table:app-launch/obtain-authorization-code/response)
   (cons 'table:app-launch/obtain-access-token/request table:app-launch/obtain-access-token/request)
   (cons 'table:app-launch/obtain-access-token/response table:app-launch/obtain-access-token/response)
   (cons 'table:app-launch/refresh-access-token/request table:app-launch/refresh-access-token/request)
   (cons 'table:app-launch/refresh-access-token/response table:app-launch/refresh-access-token/response)
   (cons 'table:backend-services/obtain-access-token/request table:backend-services/obtain-access-token/request)
   (cons 'table:backend-services/obtain-access-token/response table:backend-services/obtain-access-token/response)
   (cons 'table:client-confidential-asymmetric/authenticating-to-the-token-endpoint/request/authentication-jwt-header-values table:client-confidential-asymmetric/authenticating-to-the-token-endpoint/request/authentication-jwt-header-values)
   (cons 'table:client-confidential-asymmetric/authenticating-to-the-token-endpoint/request/authentication-jwt-claims table:client-confidential-asymmetric/authenticating-to-the-token-endpoint/request/authentication-jwt-claims)
   (cons 'table:client-confidential-asymmetric/authenticating-to-the-token-endpoint/request/parameters table:client-confidential-asymmetric/authenticating-to-the-token-endpoint/request/parameters)
   (cons 'table:scopes-and-launch-context/quick-start table:scopes-and-launch-context/quick-start)
   (cons 'table:scopes-and-launch-context/scopes-for-requesting-fhir-resources/wildcard-scopes table:scopes-and-launch-context/scopes-for-requesting-fhir-resources/wildcard-scopes)
   (cons 'table:scopes-and-launch-context/scopes-for-requesting-context-data table:scopes-and-launch-context/scopes-for-requesting-context-data)
   (cons 'table:scopes-and-launch-context/scopes-for-requesting-context-data/launch-context-arrives-with-your-access-token table:scopes-and-launch-context/scopes-for-requesting-context-data/launch-context-arrives-with-your-access-token)
   (cons 'table:scopes-and-launch-context/scopes-for-requesting-context-data/fhircontext table:scopes-and-launch-context/scopes-for-requesting-context-data/fhircontext)
   (cons 'table:scopes-and-launch-context/scopes-for-requesting-a-refresh-token table:scopes-and-launch-context/scopes-for-requesting-a-refresh-token)))
