#lang racket/base

;;; reasoning/proposals.rkt — what a plan proposed, as something a store can keep.
;;;
;;; `$apply` answers resources whose ids are their definitions' (FHIR's steps say nothing of ids,
;;; and an answer is read, not stored). Kept as they are, the proposals of a plan applied for a
;;; second patient would be written over the first's. `proposal-transaction` is the answer as a
;;; FHIR transaction: every resource a create under a `urn:uuid` of its own, and each reference
;;; from one resource of the answer to another written as that urn — which a server that
;;; processes transactions replaces with the id it gives (FHIR's rule for a transaction). What
;;; the resources say is untouched: each still names the definition that made it
;;; (`instantiatesCanonical`), is a draft, and is an option or a proposal.
;;;
;;; Accepting a proposal is a write like any other, and is the application's: which status an
;;; accepted request takes differs by its type (a ServiceRequest is `active`, a Task `requested`).

(require racket/contract racket/list racket/string "cpg/codes.rkt")
(provide (contract-out
          [proposed-resources (-> hash? (listof hash?))]
          [proposal-transaction (->* (hash?) (#:new-id (-> string?)) hash?)]
          [proposed-with-ids (->* (hash?) (#:new-id (-> string?)) (listof hash?))]))

(define (hashes v) (if (list? v) (filter hash? v) '()))

;; proposed-resources : Bundle | Parameters | CarePlan | resource -> (listof resource)
;; the resources of an `$apply` answer, in order: a Bundle's entries (CPG's shape), the Bundles a
;; Parameters returns (one a subject), a resource with what it contains (FHIR R4's shape: the
;; contained resources first, their container after, without them)
(define (proposed-resources answer)
  (case (hash-ref answer 'resourceType #f)
    [("Bundle") (append-map (lambda (e) (let ([r (hash-ref e 'resource #f)]) (if (hash? r) (proposed-resources* r) '())))
                            (hashes (hash-ref answer 'entry '())))]
    [("Parameters") (append-map (lambda (p) (let ([r (hash-ref p 'resource #f)]) (if (hash? r) (proposed-resources r) '())))
                                (hashes (hash-ref answer 'parameter '())))]
    [else (proposed-resources* answer)]))

;; proposed-resources* : resource -> (listof resource)   a resource's contained resources, then
;; itself without them; a `#id` reference, in any of them, as `Type/id`
(define (proposed-resources* r)
  (define inside (hashes (hash-ref r 'contained '())))
  (define names (for/hash ([c (in-list inside)] #:when (string? (hash-ref c 'id #f)))
                  (values (string-append "#" (hash-ref c 'id)) (format "~a/~a" (hash-ref c 'resourceType) (hash-ref c 'id)))))
  (if (null? inside)
      (list r)
      (map (lambda (x) (rewritten x names))
           (append inside (list (hash-remove r 'contained))))))

;; rewritten : JSON (hash String String) -> JSON   every `reference` that is a key, replaced
(define (rewritten v names)
  (cond
    [(hash? v) (for/hasheq ([(k x) (in-hash v)])
                 (values k (if (and (eq? k 'reference) (string? x)) (hash-ref names x x) (rewritten x names))))]
    [(list? v) (map (lambda (x) (rewritten x names)) v)]
    [else v]))

(define (random-uuid)
  (define (hex n) (string-append* (for/list ([_ (in-range n)]) (number->string (random 16) 16))))
  (format "~a-~a-4~a-~a~a-~a" (hex 8) (hex 4) (hex 3) (list-ref '("8" "9" "a" "b") (random 4)) (hex 3) (hex 12)))

;; proposal-transaction : answer [#:new-id (-> String)] -> Bundle
(define (proposal-transaction answer #:new-id [new-id random-uuid])
  (define resources (proposed-resources answer))
  (define urns (for/list ([_ (in-list resources)]) (string-append "urn:uuid:" (new-id))))
  (hasheq 'resourceType "Bundle"
          'type (code:bundle-type "transaction")
          'entry (for/list ([r (in-list (renamed resources urns))] [urn (in-list urns)])
                   (hasheq 'fullUrl urn
                           'resource (hash-remove r 'id)
                           'request (hasheq 'method (code:http-verb "POST") 'url (hash-ref r 'resourceType))))))

;; proposed-with-ids : answer [#:new-id (-> String)] -> (listof resource)
;; the answer's resources, each under an id of its own (where a store is written by id: a
;; workspace's stage), the references among them following
(define (proposed-with-ids answer #:new-id [new-id random-uuid])
  (define resources (proposed-resources answer))
  (define ids (for/list ([_ (in-list resources)]) (new-id)))
  (for/list ([r (in-list (renamed resources (for/list ([r (in-list resources)] [id (in-list ids)])
                                              (format "~a/~a" (hash-ref r 'resourceType) id))))]
             [id (in-list ids)])
    (hash-set r 'id id)))

;; renamed : (listof resource) (listof String) -> (listof resource)
;; each reference from one of the resources to another (`Type/id`) written as that resource's
;; new name
(define (renamed resources names)
  (define table
    (for/hash ([r (in-list resources)] [name (in-list names)] #:when (string? (hash-ref r 'id #f)))
      (values (format "~a/~a" (hash-ref r 'resourceType) (hash-ref r 'id)) name)))
  (for/list ([r (in-list resources)]) (rewritten r table)))

(module+ test
  (require rackunit)
  (define group (hasheq 'resourceType "RequestGroup" 'id "plan" 'status "draft" 'intent "proposal"
                        'instantiatesCanonical '("http://example.org/PlanDefinition/plan")
                        'subject (hasheq 'reference "Patient/ann")
                        'action (list (hasheq 'resource (hasheq 'reference "ServiceRequest/visit")))))
  (define request (hasheq 'resourceType "ServiceRequest" 'id "visit" 'status "draft" 'intent "option"
                          'instantiatesCanonical '("http://example.org/ActivityDefinition/visit")
                          'subject (hasheq 'reference "Patient/ann")))
  (define bundle (hasheq 'resourceType "Bundle" 'type "collection"
                         'entry (list (hasheq 'resource group) (hasheq 'resource request))))
  (define ids (let ([n 0]) (lambda () (set! n (add1 n)) (format "id-~a" n))))
  (define t (proposal-transaction (hasheq 'resourceType "Parameters" 'parameter (list (hasheq 'name "return" 'resource bundle)))
                                  #:new-id ids))
  (check-equal? (hash-ref t 'type) "transaction")
  (check-equal? (map (lambda (e) (hash-ref e 'fullUrl)) (hash-ref t 'entry)) '("urn:uuid:id-1" "urn:uuid:id-2"))
  (check-equal? (map (lambda (e) (hash-ref e 'request)) (hash-ref t 'entry))
                (list (hasheq 'method "POST" 'url "RequestGroup") (hasheq 'method "POST" 'url "ServiceRequest")))
  (define stored-group (hash-ref (first (hash-ref t 'entry)) 'resource))
  ;; no id of the definition's; the reference inside the answer follows; one out of it stays
  (check-false (hash-has-key? stored-group 'id))
  (check-equal? (hash-ref (hash-ref (car (hash-ref stored-group 'action)) 'resource) 'reference) "urn:uuid:id-2")
  (check-equal? (hash-ref (hash-ref stored-group 'subject) 'reference) "Patient/ann")
  (check-equal? (hash-ref stored-group 'instantiatesCanonical) '("http://example.org/PlanDefinition/plan"))
  ;; FHIR R4's shape: a CarePlan that contains the group and the request
  (define plan (hasheq 'resourceType "CarePlan" 'id "plan" 'status "draft" 'intent "proposal"
                       'contained (list (hash-set group 'action (list (hasheq 'resource (hasheq 'reference "#visit")))) request)
                       'activity (list (hasheq 'reference (hasheq 'reference "#plan")))))
  (check-equal? (map (lambda (r) (hash-ref r 'resourceType)) (proposed-resources plan))
                '("RequestGroup" "ServiceRequest" "CarePlan"))
  (define t2 (proposal-transaction plan #:new-id ids))
  (define care (hash-ref (third (hash-ref t2 'entry)) 'resource))
  (check-false (hash-has-key? care 'contained))
  (check-equal? (hash-ref (hash-ref (car (hash-ref (hash-ref (first (hash-ref t2 'entry)) 'resource) 'action)) 'resource) 'reference)
                "urn:uuid:id-4")
  (check-equal? (hash-ref (hash-ref (car (hash-ref care 'activity)) 'reference) 'reference) "urn:uuid:id-3")
  ;; ids of their own, where a store is written by id
  (let* ([rs (proposed-with-ids bundle #:new-id ids)]
         [by-type (for/hash ([r (in-list rs)]) (values (hash-ref r 'resourceType) r))])
    (check-equal? (map (lambda (r) (hash-ref r 'id)) rs) '("id-6" "id-7"))
    (check-equal? (hash-ref (hash-ref (car (hash-ref (hash-ref by-type "RequestGroup") 'action)) 'resource) 'reference)
                  "ServiceRequest/id-7")
    (check-equal? (hash-ref (hash-ref by-type "ServiceRequest") 'instantiatesCanonical) '("http://example.org/ActivityDefinition/visit")))
  ;; a real uuid
  (check-true (regexp-match? #px"^urn:uuid:[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$"
                             (hash-ref (car (hash-ref (proposal-transaction bundle) 'entry)) 'fullUrl))))
