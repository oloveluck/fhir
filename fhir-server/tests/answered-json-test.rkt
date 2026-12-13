#lang racket/base

;;; tests/answered-json-test.rkt — an operation's answer reaches the wire as the operation gave it
;;; (capability/runtime.rkt `answered-as!`, http/router.rkt `wire-json`). The server reads the
;;; answer leniently into its own FHIR version's types to route it; written back from that reading
;;; it lost whatever the types do not hold, without a word. Found serving WHO's immunization
;;; guide: its own maps write a Coding where a CodeableConcept stands (as HL7's mapping engine
;;; does), and `$extract` over HTTP answered resources with no codes while the same operation in
;;; process answered them whole.

(module+ test
  (require rackunit json
           fhir/r5/schemas fhir/operation
           (only-in fhir/capability/operations operations-app)
           (only-in fhir/http/router handle))

  ;; an operation whose answer is not FHIR of this version in two places: a Coding where a
  ;; CodeableConcept stands, and an element the type lacks
  (define $made
    (make-operation
     (hasheq 'resourceType "OperationDefinition" 'url "http://example.org/OperationDefinition/made"
             'name "Made" 'status "active" 'kind "operation" 'code "made"
             'system #t 'type #f 'instance #f
             'parameter (list (hasheq 'name "return" 'use "out" 'min 1 'max "1" 'type "Observation")))
     (lambda (_in _subject)
       (hasheq 'resourceType "Observation" 'status "final"
               'code (hasheq 'system "http://loinc.org" 'code "29463-7")
               'notAnElement "kept"))))
  (define app (operations-app (list $made)))
  (define-values (status js) (handle app "GET" "/$made" '() ""))
  (check-equal? status 200)
  (check-equal? (hash-ref js 'code) (hasheq 'system "http://loinc.org" 'code "29463-7"))
  (check-equal? (hash-ref js 'notAnElement #f) "kept")
  (check-equal? (hash-ref js 'status) "final")
  ;; a refusal is still an OperationOutcome with its status
  (define $refuses
    (make-operation
     (hasheq 'resourceType "OperationDefinition" 'url "http://example.org/OperationDefinition/refuses"
             'name "Refuses" 'status "active" 'kind "operation" 'code "refuses"
             'system #t 'type #f 'instance #f
             'parameter (list (hasheq 'name "return" 'use "out" 'min 1 'max "1" 'type "Observation")))
     (lambda (_in _subject) (operation-error "not-found" "nothing of that name"))))
  (define-values (st2 js2) (handle (operations-app (list $refuses)) "GET" "/$refuses" '() ""))
  (check-equal? st2 404)
  (check-equal? (hash-ref js2 'resourceType) "OperationOutcome"))
