#lang racket/base

;;; subscriptions/features.rkt — what of the Subscriptions R5 Backport (R4) is done: a row for EVERY
;;; extension and operation its package gives (the generated subscriptions/backport/).
;;; `racket -l fhir/subscriptions/features` prints it; the test holds it both ways
;;; (kernel/feature-table.rkt's laws). The behaviour is subscriptions/notification.rkt (what a
;;; Subscription asks for; the notification Bundle) and fhir-server's store/subscriptions.rkt
;;; (which write is an event; activation; `$status`, `$events`).

(require racket/contract racket/list "../kernel/feature-table.rkt")

(provide (struct-out feature)
         (contract-out [features (listof feature?)]))

(define notification '("fhir" "subscriptions/notification.rkt"))
(define server '("fhir" "store/subscriptions.rkt"))
(define (at file definition) (append file (list definition)))

(define features
  (append
   (rows 'extension 'subscription 'yes
         (list "backport-filter-criteria" (at notification "subscribed-of") "each `Type?search` a subscriber narrows its topic by; asked of the store's own search")
         (list "backport-payload-content" (at notification "subscribed-of") "empty, id-only or full-resource: what a notification carries of each event"))
   (rows 'extension 'subscription 'carried
         (list "backport-heartbeat-period" (at notification "subscribed-of") "read; no heartbeat is sent (nothing runs on a clock)")
         (list "backport-timeout" (at notification "subscribed-of") "read; a notification waits as long as the endpoint takes")
         (list "backport-max-count" (at notification "subscribed-of") "read; each event is sent alone"))
   (rows 'extension 'subscription 'no
         "backport-channel-type"                             ; channels beyond R4's own codes
         "capabilitystatement-subscriptiontopic-canonical")   ; a server's topics are not advertised
   (rows 'operation 'subscription 'yes
         (list "backport-subscription-status" (at server "subscription-operations") "of one, of those named, of all; narrowed by status")
         (list "backport-subscription-events" (at server "subscription-operations") "the events kept since the server started, between two numbers"))
   (rows 'operation 'subscription 'no "backport-subscription-get-ws-binding-token")))

(module+ main (print-features features "about showing something"))

(module+ test
  (require rackunit "backport/extensions.rkt" "backport/operations.rkt" "../kernel/extension-definition.rkt")
  (check-equal? (table-problems features
                                (map extension-definition-name extension-definitions)
                                (map (lambda (od) (hash-ref od 'id)) operation-definitions)
                                1)
                '()))
