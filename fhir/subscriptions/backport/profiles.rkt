#lang racket/base
;;; GENERATED — DO NOT EDIT (verified by raco fhir check).
;; hl7.fhir.uv.subscriptions-backport.r4#1.1.0.
;; The canonical of each profile of a resource the guide defines (`profile:<id>`), and each of its
;; profiles of Parameters as data (`params:<id>`): the parameters it names, each with its
;; cardinality, the types its value takes and its parts.
(require fhir/kernel/parameters-profile)
(provide
         profile:backport-subscription
         profile:backport-subscription-notification
         profile:backport-subscription-notification-r4
         profile:backport-subscription-status-r4
         params:backport-subscription-status-r4)
(define profile:backport-subscription "http://hl7.org/fhir/uv/subscriptions-backport/StructureDefinition/backport-subscription")
(define profile:backport-subscription-notification "http://hl7.org/fhir/uv/subscriptions-backport/StructureDefinition/backport-subscription-notification")
(define profile:backport-subscription-notification-r4 "http://hl7.org/fhir/uv/subscriptions-backport/StructureDefinition/backport-subscription-notification-r4")
(define profile:backport-subscription-status-r4 "http://hl7.org/fhir/uv/subscriptions-backport/StructureDefinition/backport-subscription-status-r4")
(define params:backport-subscription-status-r4
  (parameters-profile "backport-subscription-status-r4" "http://hl7.org/fhir/uv/subscriptions-backport/StructureDefinition/backport-subscription-status-r4"
    (list
     (profiled-parameter "subscription" 1 "1" '("Reference") (list))
     (profiled-parameter "topic" 0 "1" '("canonical") (list))
     (profiled-parameter "status" 1 "1" '("code") (list))
     (profiled-parameter "type" 1 "1" '("code") (list))
     (profiled-parameter "events-since-subscription-start" 0 "1" '("string") (list))
     (profiled-parameter "notification-event" 0 "*" 'any
       (list
        (profiled-parameter "event-number" 1 "1" '("string") (list))
        (profiled-parameter "timestamp" 0 "1" '("instant") (list))
        (profiled-parameter "focus" 0 "1" '("Reference") (list))
        (profiled-parameter "additional-context" 0 "*" '("Reference") (list))))
     (profiled-parameter "error" 0 "*" '("CodeableConcept") (list)))))
