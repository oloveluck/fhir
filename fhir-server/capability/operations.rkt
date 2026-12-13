#lang racket/base

;;; operations.rkt — expose operations (fhir/operation) over HTTP, with the CapabilityStatement derived
;;; from them.
;;;
;;;   (serve-operations (list $validate (operation "ValueSet/$expand")) #:port 8080)
;;;   (operations-app ops)                    the app: GET /metadata + every operation, nothing else
;;;   (operation->entries op)                 the routes of one operation, for any app
;;;   (operation->rc op) / (operation->od op) its CapabilityStatement entry / its OperationDefinition
;;;
;;; An operation is served at every level its OperationDefinition declares and on every resource type
;;; it names (Resource / DomainResource: any type). A request's Parameters become the inputs; at
;;; instance level the subject is the app's stored resource (its repository's read, through
;;; `current-app`) unless `#:read` says otherwise; `#:around` wraps each invocation (a server binds
;;; its data source and packages there). The CapabilityStatement entries carry the operation's own
;;; canonical, so what /metadata advertises is exactly what is routed.
;;; In `#lang fhir/capability`, `(operation "ValueSet/$expand")` exposes a registered operation the
;;; same way (capability/declare).

(require racket/contract racket/list
         fhir/operation
         (only-in fhir/kernel/operation-entry operation-entry)
         (only-in fhir/serialize/from-json from-json)
         (only-in fhir/serialize/to-json node->jsexpr)
         (only-in fhir/serialize/read-json strip-jnum)
         (only-in fhir/result/result ok-or-raise ok? ok-value)
         (only-in "derive.rkt" rc-operation rc-server derive-capability-statement)
         (only-in "runtime.rkt" build-app app? current-app app-repositories repository-read
                  request request-id request-body request-type current-request-json refused! answered-as!)
         (only-in fhir/model/node fhir?))

(provide
 (contract-out
  ;; declared-operation : OperationDefinition-node handler code -> operation   a #lang fhir/capability
  ;; inline declaration as a fhir/operation value: the handler (in req) run with the inputs and an
  ;; in-process request; a typed result returned as JSON; registered by its canonical
  [declared-operation (-> any/c procedure? string? operation?)]
  [operation->entries (->* (operation?) (#:read (or/c #f procedure?) #:around procedure?) list?)]
  [operation->rc (-> operation? any/c)]
  [operation->od (-> operation? any/c)]
  [operations-app (->* ((listof operation?)) (#:url (or/c string? #f) #:fhir-version string?
                                               #:terminology-capabilities (or/c hash? #f)) app?)]
  [serve-operations (->* ((listof operation?)) (#:port exact-nonnegative-integer? #:url (or/c string? #f)
                                                #:fhir-version string? #:bearer (or/c string? #f)
                                                  #:terminology-capabilities (or/c hash? #f))
                         procedure?)]))

(define (declared-operation od handler code)
  (define o (make-operation (strip-jnum (node->jsexpr od))
                            (lambda (in subject)
                              (define req (request 'operation (and (hash? subject) (string->symbol (hash-ref subject 'resourceType "Resource")))
                                                   (and (hash? subject) (hash-ref subject 'id #f)) #f '()
                                                   (if subject 'instance 'system) code #f))
                              (define out (handler in req))
                              (if (fhir? out) (node->jsexpr out) out))))
  (register-operation! o)
  o)

;; the stored resource an instance-level request names: the current app's repository for the type
(define (app-read type id)
  (define a (current-app))
  (define repo (and a (hash-ref (app-repositories a) (string->symbol type) #f)))
  (define read (and repo (repository-read repo)))
  (define node (and read (read id)))
  (and node (node->jsexpr node)))

;; refusal : severity code text -> OperationOutcome   the request's failure, before the operation runs
(define refusal-js (make-weak-hasheq))
(define (refusal . args) (let ([oo (apply outcome args)]) (hash-set! refusal-js oo #t) oo))

;; operation->entries : operation -> (listof operation-entry)
(define (operation->entries op #:read [read app-read] #:around [around (lambda (thunk) (thunk))])
  (define types (let ([ts (operation-resource-types op)]) (if (null? ts) '(#f) ts)))
  (define (handler level type)
    (lambda (_in req)
      (define result
        (around
         (lambda ()
           (with-handlers ([exn:fail:operation? exn:fail:operation-outcome])
             (define body (request-body req))
             ;; the body as sent (its resources whole: a misspelt element is the validator's to see);
             ;; a resource other than Parameters is the operation's subject input (`resource` for
             ;; $validate), as FHIR allows for an operation that takes one resource
             (define raw (let ([j (current-request-json)]) (and (hash? j) (strip-jnum j))))
             ;; an empty object is no body: `{}` and nothing at all ask the same thing
             (define sent (let ([s (or raw (and body (strip-jnum (node->jsexpr body))))])
                            (and (hash? s) (positive? (hash-count s)) s)))
             (define inputs
               (cond [(not sent) (hasheq)]
                     [(equal? (hash-ref sent 'resourceType #f) "Parameters") (parameters->inputs sent)]
                     [(operation-subject op) (hash (operation-subject op) (list sent))]
                     [else (parameters->inputs sent)]))
             ;; the request's own type: an operation on Resource is entered under "Resource"
             (define rtype (let ([t (request-type req)]) (if t (symbol->string t) type)))
             ;; the resource the request gives for the subject input (a body, or Parameters' `resource`)
             (define given (let ([s (operation-subject op)])
                             (and s (let ([vs (hash-ref inputs s '())]) (and (pair? vs) (hash? (car vs)) (car vs))))))
             (define given-type (and given (hash-ref given 'resourceType #f)))
             (cond
               ;; POST /Patient/$validate with an Observation: the endpoint names the type it takes
               ;; (only for an operation FHIR defines on every resource, where the subject IS of the
               ;; endpoint's type; $transform's `content` is not a StructureMap)
               [(and given rtype (not (equal? rtype "Resource")) (memq level '(type instance))
                     (member "Resource" (operation-resource-types op))
                     (not (equal? given-type rtype)))
                (refusal "error" "invalid"
                         (format "the ~a is ~a, but ~a/$~a takes ~a~a"
                                 (operation-subject op)
                                 (if given-type (a/an given-type) "not a resource (no resourceType)")
                                 rtype (operation-code op) (a/an rtype)
                                 (if given-type (format " (POST it to /~a/$~a)" given-type (operation-code op)) "")))]
               ;; instance level: the resource given is the one to check (an update of it); without
               ;; one, the stored resource is the subject
               [(and (eq? level 'instance) given)
                (if (and read (read rtype (request-id req)))
                    (invoke op #f inputs)
                    (outcome "error" "not-found" (format "~a/~a is not on this server" rtype (request-id req))))]
               [else
                (define subject (and (eq? level 'instance) read (read rtype (request-id req))))
                (if (and (eq? level 'instance) (not subject))
                    (outcome "error" "not-found" (format "~a/~a is not on this server" rtype (request-id req)))
                    (invoke op subject inputs))])))))
      (define node (ok-or-raise (from-json result #:lenient? #t)))
      (when (hash? result) (answered-as! node result))        ; the wire says what the operation said
      (if (hash-ref refusal-js result #f) (refused! node) node)))
  (for*/list ([level (in-list (operation-levels op))]
              [type (in-list (if (eq? level 'system) '(#f) types))])
    (operation-entry level (operation-code op) type (handler level type))))

;; a/an : string -> string   "an Observation", "a Patient"
(define (a/an word) (format "~a ~a" (if (regexp-match? #rx"^[AEIOUaeiou]" word) "an" "a") word))

;; operation->rc : operation -> rc-operation   its CapabilityStatement entry, under its own canonical
(define (operation->rc op)
  (define levels (operation-levels op))
  (rc-operation (operation-code op) (string-append "$" (operation-code op))
                (list (and (memq 'system levels) #t) (and (memq 'type levels) #t) (and (memq 'instance levels) #t))
                (operation-resource-types op) '() '() (operation-url op)))

;; operation->od : operation -> OperationDefinition node   (drives the runtime's input validation)
(define (operation->od op) (ok-or-raise (from-json (strip-jnum (operation-definition op)) #:lenient? #t)))

;; operations-app : (listof operation) -> app   /metadata derived from the operations themselves
(define (operations-app ops #:url [url #f] #:fhir-version [fhir-version "5.0.0"]
                        #:terminology-capabilities [capabilities #f])
  (define d (seconds->date (current-seconds) #f))
  (define (p2 n) (if (< n 10) (format "0~a" n) (number->string n)))
  (build-app #:capability (derive-capability-statement
                           (rc-server "server" "active"
                                      (format "~a-~a-~a" (date-year d) (p2 (date-month d)) (p2 (date-day d)))
                                      fhir-version '("json") url)
                           '() (map operation->rc ops))
             #:operation-definitions (map operation->od ops)
             #:repositories '()
             #:operations (append-map operation->entries ops)
             ;; a TerminologyCapabilities (jsexpr) answers GET /metadata?mode=terminology
             #:metadata (let ([r (and capabilities (from-json capabilities #:lenient? #t))])
                          (if (and r (ok? r)) (hash "terminology" (ok-value r)) (hash)))))

;; serve-operations : (listof operation) -> stop-thunk   the operations over HTTP (http/server)
(define (serve-operations ops #:port [port 8080] #:url [url #f] #:fhir-version [fv "5.0.0"] #:bearer [bearer #f]
                          #:terminology-capabilities [capabilities #f])
  ((dynamic-require 'fhir/http/server 'serve-app)
   (operations-app ops #:url url #:fhir-version fv #:terminology-capabilities capabilities)
   #:port port #:bearer bearer))

(require (only-in fhir/serialize/from-json from-json) (only-in fhir/result/result ok? ok-value))
