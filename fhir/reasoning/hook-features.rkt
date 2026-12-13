#lang racket/base

;;; reasoning/hook-features.rkt — what of CDS Hooks is done, a row for EVERY hook and every object
;;; the specification defines (the generated hooks/spec.rkt). `racket -l fhir/reasoning/hook-features`
;;; prints it. The test holds it both ways: a row for each generated hook and object and for nothing
;;; else — a newer specification, vendored and regenerated, fails here until a row says what is done
;;; with what is new.
;;;
;;; A Row is (list kind name state note)
;;;   kind  : 'hook | 'object
;;;   state : 'yes      done, and held to published requests or to the specification's examples
;;;           'partly   done in part: the note says which part is not
;;;           'context  (a hook) served when a plan names it, its requests held to its context's
;;;                     table; no published plan here is triggered by it
;;;           'no       not done

(require racket/contract racket/list racket/string)

(provide (contract-out [hook-features (listof (list/c symbol? string? symbol? string?))]))

(define hook-features
  (append
   (for/list ([name (in-list '("patient-view" "order-sign" "order-select"))])
     (list 'hook name 'yes "CDC's opioid rules are called on it: fhir-examples' ecosystem/hooks.rkt"))
   (for/list ([name (in-list '("allergyintolerance-create" "appointment-book" "encounter-discharge" "encounter-start"
                               "medication-prescribe" "medication-refill" "order-dispatch" "order-review"
                               "problem-list-item-create"))])
     (list 'hook name 'context ""))
   (list
    (list 'object "Response" 'yes "a discovery service: id, hook, title, description, prefetch; no usageRequirements")
    (list 'object "HTTP Request" 'partly "held to its table; fhirServer and fhirAuthorization are not used: the data is the request's and the service's")
    (list 'object "Passing the Access Token to the CDS Service" 'no "the client's FHIR server is not called")
    (list 'object "HTTP Response" 'partly "cards; no systemActions")
    (list 'object "Card Attributes" 'partly "summary, detail, indicator, source, suggestions, selectionBehavior, links; no uuid, no overrideReasons")
    (list 'object "Source" 'partly "label and url; no icon, no topic")
    (list 'object "Suggestion" 'partly "label, uuid, actions; isRecommended is not said")
    (list 'object "Action" 'partly "type, description, resource; no resourceId (a delete names what it deletes by the resource)")
    (list 'object "Link" 'partly "absolute links from documentation; no SMART app links")
    (list 'object "Feedback" 'no "")
    (list 'object "Suggestion accepted" 'no "")
    (list 'object "OverrideReason" 'no "")
    (list 'object "Coding" 'no "a source's topic and an override reason are not written"))))

(module+ main
  (for ([kind (in-list '(hook object))])
    (define mine (filter (lambda (r) (eq? (car r) kind)) hook-features))
    (printf "~a ~as: ~a\n" (length mine) kind
            (string-join (for/list ([state (in-list '(yes partly context no))]
                                    #:when (memf (lambda (r) (eq? (caddr r) state)) mine))
                           (format "~a ~a" (count (lambda (r) (eq? (caddr r) state)) mine) state))
                         ", "))
    (for ([r (in-list mine)])
      (printf "  ~a ~a~a\n" (string-append (symbol->string (caddr r)) (make-string (- 8 (string-length (symbol->string (caddr r)))) #\space))
              (cadr r) (if (string=? (cadddr r) "") "" (string-append " — " (cadddr r)))))))

(module+ test
  (require rackunit "../kernel/hook-definition.rkt" "hooks/spec.rkt")
  (define (rows kind) (sort (for/list ([r (in-list hook-features)] #:when (eq? (car r) kind)) (cadr r)) string<?))
  (check-equal? (rows 'hook) (sort (map hook-definition-name hook-definitions) string<?))
  (check-equal? (rows 'object) (sort (map wire-object-name wire-objects) string<?))
  (check-false (check-duplicates (map cadr hook-features))))
