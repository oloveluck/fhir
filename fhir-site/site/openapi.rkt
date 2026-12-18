#lang racket/base
;;; fhir-site/site/openapi — a CapabilityStatement as the OpenAPI document the IG Publisher writes
;;; beside the site (`<id>.openapi.json`: PublisherGenerator.generateOutputsCapabilityStatement;
;;; org.hl7.fhir.services.openapi's OpenApiGenerator and its writers).
;;;
;;; The publisher builds a Gson object tree, member by member, and prints it pretty with a byte
;;; order mark first. The tree here is the same: an Obj keeps its members in the order they were
;;; first set, and setting one again replaces its value where it stands (Gson's LinkedTreeMap). A
;;; member set to nothing is left out when the tree is printed (Gson writes no nulls). The paths a
;;; statement gives are the server's (its `rest` in server mode): the capability statement itself,
;;; then for each resource the interactions it declares, then each resource's operations, the
;;; system's operations, history, search and batch/transaction; then the shared parameters.
;;;
;;; Data definitions:
;;;   An Obj is (obj pairs): a mutable list of (cons symbol Value), in order.
;;;   An Arr is (arr items): a mutable list of Values.
;;;   A Value is an Obj, an Arr, a string, a boolean, 'null.
;;;   A CapabilityStatement, OperationDefinition and SearchParameter are FHIR JSON (jsexpr).

(require racket/contract racket/list racket/string racket/match
         (only-in fhir/core/r4/codes code:restful-capability-mode code:type-restful-interaction
                  code:system-restful-interaction code:contact-point-system code:versioning-policy
                  code:search-param-type)
         (only-in fhir/site/usage-stats gson-json))

(provide (contract-out
          [openapi-text (-> hash?
                            #:fhir-version (or/c string? #f)
                            #:license-name (or/c string? #f) #:license-url (or/c string? #f)
                            #:operation (-> string? (or/c hash? #f))
                            #:search-parameter (-> string? (or/c hash? #f))
                            string?)]))

;; ---------------------------------------------------------------------------------------------
;; the tree

(struct obj ([pairs #:mutable]))
(struct arr ([items #:mutable]))
(define (new-obj) (obj '()))

;; put! : Obj symbol Value -> void   a member set: replaced where it stands, else added last
(define (put! o k v)
  (set-obj-pairs! o (if (assq k (obj-pairs o))
                        (for/list ([p (in-list (obj-pairs o))]) (if (eq? (car p) k) (cons k v) p))
                        (append (obj-pairs o) (list (cons k v))))))
(define (get o k) (let ([p (assq k (obj-pairs o))]) (and p (cdr p))))

;; child! : Obj symbol -> Obj   the object member of that name, made when there is none (ensureObject)
(define (child! o k) (or (get o k) (let ([c (new-obj)]) (put! o k c) c)))
;; array! : Obj symbol -> Arr   (forceArray)
(define (array! o k) (or (get o k) (let ([a (arr '())]) (put! o k a) a)))
(define (push! a v) (set-arr-items! a (append (arr-items a) (list v))))
;; pushed-obj! : Obj symbol -> Obj   a new object added to the array member (forceArrayObject)
(define (pushed-obj! o k) (let ([c (new-obj)]) (push! (array! o k) c) c))
;; map-child! : Obj symbol string -> Obj   ensureMapObject(map, key)
(define (map-child! o k key) (child! (child! o k) (string->symbol key)))
(define (text? s) (and (string? s) (not (string=? s ""))))

;; ->json : Value -> json   for gson-json: an object its pairs in order (nulls left out; an empty
;; one a hash), an array a list
(define (->json v)
  (match v
    [(obj ps) (let ([kept (for/list ([p (in-list ps)] #:unless (eq? (cdr p) 'null)) (cons (car p) (->json (cdr p))))])
                (if (null? kept) (hasheq) kept))]
    [(arr items) (map ->json items)]
    [_ v]))

;; ---------------------------------------------------------------------------------------------
;; the writers' small vocabulary

(define (str r k) (let ([v (hash-ref r k #f)]) (and (string? v) v)))
(define (lst r k) (let ([v (hash-ref r k '())]) (if (list? v) v '())))

;; content! : Obj string string -> void   a media type with a schema reference (content(type).schemaRef)
(define (content! o type ref)
  (define m (map-child! o 'content type))
  (define schema (new-obj))
  (put! schema '$ref ref)
  (put! m 'schema schema))
(define (param-ref! op ref) (put! (pushed-obj! op 'parameters) '$ref ref))

;; schema-type! : Obj symbol -> void   SchemaWriter.type
(define date-time-pattern
  "([0-9]([0-9]([0-9][1-9]|[1-9]0)|[1-9]00)|[1-9]000)(-(0[1-9]|1[0-2])(-(0[1-9]|[1-2][0-9]|3[0-1])(T([01][0-9]|2[0-3]):[0-5][0-9]:([0-5][0-9]|60)(\\.[0-9]+)?(Z|(\\+|-)((0[0-9]|1[0-3]):[0-5][0-9]|14:00)))?)?)?")
(define (schema-type! s type)
  (case type
    [(#f) (void)]
    [(date-time) (put! s 'type "string") (put! s 'pattern date-time-pattern)]
    [(bool) (put! s 'type "boolean")]
    [else (put! s 'type (symbol->string type))]))
(define (schema! o) (let ([s (new-obj)]) (put! o 'schema s) s))

;; ---------------------------------------------------------------------------------------------
;; the generator

;; openapi-text : CapabilityStatement … -> string   the document, as Gson prints it, after a BOM
(define (openapi-text cs #:fhir-version version #:license-name license-name #:license-url license-url
                      #:operation operation #:search-parameter search-parameter)
  (define root (new-obj))
  (put! root 'openapi "3.0.2")
  (define formats (filter string? (lst cs 'format)))
  (define json? (for/or ([f (in-list formats)]) (string-contains? f "json")))
  (define xml? (for/or ([f (in-list formats)]) (string-contains? f "xml")))
  (define spec
    (cond [(not (text? version)) "https://hl7.org/fhir/STU3"]
          [(string-prefix? version "4.0") "https://hl7.org/fhir/R4"]
          [(string-prefix? version "3.0") "https://hl7.org/fhir/STU3"]
          [(string-prefix? version "1.0") "https://hl7.org/fhir/DSTU2"]
          [(string-prefix? version "1.4") "https://hl7.org/fhir/2016May"]
          [else "https://build.fhir.org"]))
  ;; the two media types a body or response is written in
  (define (bodies! o type #:json [json-ref #f] #:xml [xml-ref #f])
    (when json? (content! o "application/fhir+json" (or json-ref (string-append spec "/fhir.schema.json#/definitions/" type))))
    (when xml? (content! o "application/fhir+xml" (or xml-ref (string-append spec "/" type ".xsd")))))
  (define (outcome! responses)
    (define d (child! responses 'default))
    (put! d 'description "Error, with details")
    (bodies! d "OperationOutcome"))
  (define (response! op code description)
    (define r (map-child! op 'responses code))
    (put! r 'description description)
    r)
  (define (etag! resp r description)
    (unless (equal? (str r 'versioning) (code:versioning-policy "no-version"))
      (define h (map-child! resp 'headers "ETag"))
      (put! h 'description description)
      (schema-type! (schema! h) 'string)))
  (define (refs! op . names) (for ([n (in-list names)]) (param-ref! op (string-append "#/components/parameters/" n))))

  ;; info, servers, external docs
  (define info (child! root 'info))
  (define title (or (and (text? (str cs 'title)) (str cs 'title)) (and (text? (str cs 'name)) (str cs 'name))))
  (when (text? title) (put! info 'title title))
  (when (text? (str cs 'description)) (put! info 'description (str cs 'description)))
  (let ([l (new-obj)])
    (put! l 'name (or license-name 'null))
    (when (text? license-url) (put! l 'url license-url))
    (put! info 'license l))
  (when (text? (str cs 'version)) (put! info 'version (str cs 'version)))
  (define (contact! name email url)
    (when (and name (not (get info 'contact)))
      (define p (new-obj))
      (put! p 'name name)
      (when (text? email) (put! p 'email email))
      (when (text? url) (put! p 'url url))
      (put! info 'contact p)))
  (define (telecom-value cd system)
    (for/first ([t (in-list (lst cd 'telecom))] #:when (equal? (str t 'system) system)) (str t 'value)))
  (for ([cd (in-list (lst cs 'contact))])
    (contact! (or (str cd 'name) 'null) (telecom-value cd (code:contact-point-system "email"))
              (telecom-value cd (code:contact-point-system "url"))))
  (when (str cs 'publisher) (contact! (str cs 'publisher) #f #f))
  (define impl (hash-ref cs 'implementation #f))
  (when (hash? impl)
    (define servers (array! root 'servers))
    (define url (or (str impl 'url) 'null))
    (define server (or (for/first ([s (in-list (arr-items servers))] #:when (equal? (get s 'url) url)) s)
                       (let ([s (new-obj)]) (push! servers s) (put! s 'url url) s)))
    (when (text? (str impl 'description)) (put! server 'description (str impl 'description))))
  (let ([e (child! root 'externalDocs)])
    (put! e 'url (or (str cs 'url) 'null))
    (put! e 'description "FHIR CapabilityStatement"))

  ;; paths
  (define (path! p summary description)
    (define o (map-child! root 'paths p))
    (put! o 'summary summary)
    (put! o 'description description)
    o)
  (define (operation! path method) (child! path (string->symbol method)))
  (define (has? r code) (for/or ([i (in-list (lst r 'interaction))]) (equal? (str i 'code) code)))
  (define (res-path r) (string-append "/" (str r 'type)))
  (define (id-path r) (string-append "/" (str r 'type) "/{rid}"))

  (define (metadata!)
    (define op (operation! (path! "/metadata" "Access to the Server's Capability Statement"
                                  "All FHIR Servers return a CapabilityStatement that describes what services they perform")
                           "get"))
    (put! op 'summary "Return the server's capability statement")
    (put! op 'operationId "metadata")
    (outcome! (child! op 'responses))
    (bodies! (response! op "200" "the capbility statement") "CapabilityStatement")
    (refs! op "format" "pretty" "summary" "elements"))

  (define (search-parameters! op params skip)
    (for/fold ([seen skip]) ([spc (in-list params)])
      (define name (str spc 'name))
      (cond
        [(member name seen) seen]
        [else
         (define p (pushed-obj! op 'parameters))
         (put! p 'name name)
         (put! p 'in "query")
         (when (str spc 'documentation) (put! p 'description (str spc 'documentation)))
         (schema-type! (schema! p) (schema-type-of (str spc 'type)))
         (define sp (and (str spc 'definition) (search-parameter (str spc 'definition))))
         (when (and sp (str sp 'description)) (put! p 'description (str sp 'description)))
         (append seen (list name))])))

  (define (search! r)
    (define type (str r 'type))
    (define op (operation! (path! (res-path r) (string-append "manage the collection of resources of type " type)
                                  (string-append "Access to services to manage the collection of all resources of type " type))
                           "get"))
    (put! op 'summary (format "Search all resources of type ~a based on a set of criteria" type))
    (put! op 'operationId (string-append "search" type))
    (outcome! (child! op 'responses))
    (bodies! (response! op "200" "the resource being returned") "Bundle")
    (refs! op "format" "pretty" "summary" "elements")
    (search-parameters! op (lst r 'searchParam) '()))

  (define (read! r)
    (define type (str r 'type))
    (define op (operation! (path! (id-path r) (string-append "Read/Write/etc resource instance of type " type)
                                  (string-append "Access to services to manage the state of a single resource of type " type))
                           "get"))
    (put! op 'summary "Read the current state of the resource")
    (put! op 'operationId (string-append "read" type))
    (outcome! (child! op 'responses))
    (define resp (response! op "200" "the resource being returned"))
    (etag! resp r "Version from Resource.meta.version as a weak ETag")
    (bodies! resp type)
    (refs! op "rid" "summary" "format" "pretty" "elements"))

  (define (written! r method path id summary request-description response-code response-description
                    #:patch? [patch? #f] #:etag [etag "Version from Resource.meta.version as a weak ETag"]
                    #:body? [body? #t] #:refs [refs '("rid" "summary" "format" "pretty" "elements")])
    (define type (str r 'type))
    (define op (operation! path method))
    (put! op 'summary summary)
    (put! op 'operationId id)
    (when request-description
      (define req (child! op 'requestBody))
      (put! req 'description request-description)
      (put! req 'required #t)
      (cond
        [patch?
         (when json?
           (content! req "application/json-patch+json" (string-append spec "/fhir.schema.json#/definitions/" type))
           (content! req "application/fhir+json" (string-append spec "/fhir.schema.json#/definitions/Parameters")))
         (when xml?
           (content! req "application/xml-patch+xml" (string-append spec "/" type ".xsd"))
           (content! req "application/fhir+xml" (string-append spec "/Parameters.xsd")))]
        [else (bodies! req type)]))
    (outcome! (child! op 'responses))
    (define resp (response! op response-code response-description))
    (etag! resp r etag)
    (when body? (bodies! resp type))
    (apply refs! op refs))

  (define (id-path! r)
    (path! (id-path r) (string-append "Read/Write/etc resource instance of type " (str r 'type))
           (string-append "Access to services to manage the state of a single resource of type " (str r 'type))))

  (define (history-params! op)
    (for ([p (in-list `(("_since" "Only include resource versions that were created at or after the given instant in time" date-time)
                        ("_at" "Only include resource versions that were current at some point during the time period specified in the date time value (see Search notes on date searching)" date-time)
                        ("_list" "Only include resource versions that are referenced in the specified list (current list references are allowed)" string)))])
      (define o (pushed-obj! op 'parameters))
      (put! o 'name (first p))
      (put! o 'in "query")
      (put! o 'description (second p))
      (schema-type! (schema! o) (third p))))

  (define (history! path id refs)
    (define op (operation! path "get"))
    (put! op 'summary (if (equal? id "histAll") "Read the past states of all resources" "Read the past states of the resource"))
    (put! op 'operationId id)
    (outcome! (child! op 'responses))
    (bodies! (response! op "200" "the resources being returned") "Bundle")
    (apply refs! op refs)
    (history-params! op))

  (define (resource! r)
    (define type (str r 'type))
    (when (has? r (code:type-restful-interaction "search-type")) (search! r))
    (when (has? r (code:type-restful-interaction "read")) (read! r))
    (when (has? r (code:type-restful-interaction "create"))
      (written! r "post" (path! (res-path r) (string-append "Manager for resources of type " type)
                                (format "The Manager for resources of type ~a: provides services to manage the collection of all the ~a instances" type type))
                (string-append "create" type) "Create a new resource" "The new state of the resource"
                "200" "the resource being returned after being updated" #:refs '("summary" "format" "pretty" "elements")))
    (when (has? r (code:type-restful-interaction "update"))
      (written! r "put" (id-path! r) (string-append "update" type)
                (if (eq? (hash-ref r 'updateCreate #f) #t)
                    "Update the current state of the resource (can create a new resource if it does not exist)"
                    "Update the current state of the resource")
                "The new state of the resource" "200" "the resource being returned after being updated"))
    (when (has? r (code:type-restful-interaction "patch"))
      (written! r "patch" (id-path! r) (string-append "patch" type)
                "Change the current state of the resource by providing a patch - a series of change commands"
                "The new state of the resource" "200" "the resource being returned after being patched" #:patch? #t))
    (when (has? r (code:type-restful-interaction "delete"))
      (written! r "delete" (id-path! r) (string-append "delete" type) "Delete the resource so that it no exists (no read, search etc)"
                #f "204" "If the resource is deleted - no content is returned" #:body? #f #:refs '("rid")))
    (when (has? r (code:type-restful-interaction "history-instance"))
      (history! (path! (string-append (id-path r) "/_history") (string-append "Read past versions of resource instance of type " type)
                       (string-append "Access to previous versions of a single resource of type " type))
                (string-append "histinst" type) '("rid" "summary" "format" "pretty" "elements" "count")))
    (when (has? r (code:type-restful-interaction "vread"))
      (define op (operation! (path! (string-append (id-path r) "/_history/{hid}") (string-append "Read a past version of resource instance of type " type)
                                    (string-append "Access a to specified previous version of a single resource of type " type))
                             "get"))
      (put! op 'summary "Read a past state of the resource")
      (put! op 'operationId (string-append "vread" type))
      (outcome! (child! op 'responses))
      (define resp (response! op "200" "the resource being returned"))
      (etag! resp r "Version from Resource.meta.version as a weak ETag for that version")
      (bodies! resp type)
      (refs! op "rid" "hid" "summary" "format" "pretty" "elements"))
    (when (has? r (code:type-restful-interaction "history-type"))
      (history! (path! (string-append (res-path r) "/_history") (string-append "Read past versions of resources of type " type)
                       (string-append "Access to previous versions of resourcez of type " type))
                (string-append "histtype" type) '("summary" "format" "pretty" "elements" "count"))))

  (define (operation-call! path method id summary description id-param?)
    (define op (operation! path method))
    (when (text? summary) (put! op 'summary summary))
    (when (text? description) (put! op 'description description))
    (put! op 'operationId id)
    (when id-param? (refs! op "rid"))
    (unless (equal? method "get")
      (define req (child! op 'requestBody))
      (put! req 'description "Operation parameters")
      (put! req 'required #f)
      (bodies! req "Parameters"))
    (outcome! (child! op 'responses))
    (bodies! (response! op "200" "Operation response") "Parameters"))

  (define (definition-of op) (and (str op 'definition) (operation (str op 'definition))))
  (define (code-of op od) (or (and od (str od 'code)) (str op 'name)))
  (define (description-of op od) (or (and od (str od 'description)) (str op 'documentation)))
  (define (method-of od) (if (and od (not (eq? (hash-ref od 'affectsState #f) #t))) "get" "post"))

  (define (resource-operations! r)
    (define type (str r 'type))
    (for ([op (in-list (lst r 'operation))])
      (define od (definition-of op))
      (define code (code-of op od))
      (when (or (not od) (eq? (hash-ref od 'type #f) #t))
        (operation-call! (path! (format "/~a/$~a" type code) (format "Operation $~a on type ~a" code type) (format "Operation $~a on type ~a" code type))
                         (method-of od) (format "op-~a-~a" code type) (format "$~a on type ~a" code type) (description-of op od) #f))
      (when (and od (eq? (hash-ref od 'instance #f) #t))
        (operation-call! (path! (format "/~a/{rid}/$~a" type code) (format "Operation $~a on instance of ~a" code type)
                                (format "Operation $~a on an instance of ~a" code type))
                         (method-of od) (format "op-~a-~a-instance" code type) (format "$~a on ~a instance" code type) (description-of op od) #t))))

  (define (system-path!) (path! "/" "System level operations" "System level operations"))

  (for ([rest (in-list (lst cs 'rest))]
        #:when (equal? (str rest 'mode) (code:restful-capability-mode "server")))
    (define (system-has? code) (for/or ([i (in-list (lst rest 'interaction))]) (equal? (str i 'code) code)))
    (metadata!)
    (for-each resource! (lst rest 'resource))
    (for-each resource-operations! (lst rest 'resource))
    (for ([op (in-list (lst rest 'operation))])
      (define od (definition-of op))
      (when (or (not od) (eq? (hash-ref od 'system #f) #t))
        (define code (code-of op od))
        (operation-call! (path! (string-append "/$" code) (string-append "System level operation $" code)
                                (format "Operation $~a invoked at the system level" code))
                         (method-of od) (format "op-~a-system" code) (format "$~a (system)" code) (description-of op od) #f)))
    (when (system-has? (code:system-restful-interaction "history-system"))
      (history! (path! "/_history" "Read a past version of resource instance of all types" "Access a previous versions of all types")
                "histAll" '("summary" "format" "pretty" "elements" "count")))
    (when (system-has? (code:system-restful-interaction "search-system"))
      (define op (operation! (system-path!) "get"))
      (put! op 'summary "Search all resources of all types based on a set of criteria")
      (put! op 'operationId "searchAll")
      (outcome! (child! op 'responses))
      (bodies! (response! op "200" "the resource being returned") "Bundle")
      (refs! op "format" "pretty" "summary" "elements")
      (search-parameters! op (lst rest 'searchParam) '("_summary" "_format" "_pretty" "_elements")))
    (when (or (system-has? (code:system-restful-interaction "batch")) (system-has? (code:system-restful-interaction "transaction")))
      (define op (operation! (system-path!) "put"))
      (put! op 'summary "Batch or Transaction")
      (put! op 'operationId "transaction")
      (define req (child! op 'requestBody))
      (put! req 'description "The batch or transaction")
      (put! req 'required #t)
      (bodies! req "Bundle")
      (outcome! (child! op 'responses))
      (bodies! (response! op "200" "Batch or Transaction response") "Bundle")
      (refs! op "format" "pretty")))

  ;; the shared parameters (writeBaseParameters)
  (define components (child! root 'components))
  (define (component! name)
    (define p (new-obj))
    (put! (child! components 'parameters) (string->symbol name) p)
    p)
  (define (base! key name in description #:required? [required? #f] #:allow-empty [allow-empty 'none] #:style [style #f])
    (define p (component! key))
    (put! p 'name name)
    (put! p 'in in)
    (put! p 'description description)
    (when required? (put! p 'required #t))
    (unless (eq? allow-empty 'none) (put! p 'allowEmptyValue allow-empty))
    (when style (put! p 'style style))
    p)
  (schema-type! (schema! (base! "rid" "rid" "path" "id of the resource (=Resource.id)" #:required? #t #:allow-empty #f #:style "simple")) 'string)
  (schema-type! (schema! (base! "hid" "hid" "path" "id of the history entry (=Resource.meta.versionId)" #:required? #t #:allow-empty #f #:style "simple")) 'string)
  (let ([s (schema! (base! "summary" "_summary" "query" "Requests the server to return a designated subset of the resource" #:allow-empty #t #:style "form"))])
    (schema-type! s 'string)
    (for ([e (in-list '("true" "text" "data" "count" "false"))]) (push! (array! s 'enum) e)))
  (let ([s (schema! (base! "format" "_format" "query" "Specify alternative response formats by their MIME-types (when a client is unable acccess accept: header)" #:allow-empty #t #:style "form"))])
    (schema-type! s 'string)
    (put! s 'format "mime-type"))
  (schema-type! (schema! (base! "pretty" "_pretty" "query" "Ask for a pretty printed response for human convenience" #:allow-empty #t #:style "form")) 'bool)
  (let* ([p (base! "elements" "_elements" "query" "Requests the server to return a collection of elements from the resource" #:allow-empty #t #:style "form")]
         [_ (put! p 'explode #f)]
         [s (schema! p)])
    (schema-type! s 'array)
    (put! s 'format "string")
    (let ([items (new-obj)]) (put! s 'items items) (put! items 'format "string")))
  (schema-type! (schema! (base! "count" "_count" "query" "The maximum number of search results on a page. The server is not bound to return the number requested, but cannot return more")) 'number)

  (string-append "\uFEFF" (gson-json (->json root))))

;; schema-type-of : string|#f -> symbol|#f   getSchemaType: a search parameter's type as a schema's
(define (schema-type-of t)
  (match t
    [(== (code:search-param-type "date")) 'date-time]
    [(== (code:search-param-type "number")) 'number]
    [(or (== (code:search-param-type "quantity")) (== (code:search-param-type "reference"))
         (== (code:search-param-type "string")) (== (code:search-param-type "token"))
         (== (code:search-param-type "uri")))
     'string]
    [_ #f]))

(module+ test
  (require rackunit json)
  (define cs (hasheq 'resourceType "CapabilityStatement" 'id "x" 'url "http://x/CapabilityStatement/x" 'title "X"
                     'format '("json") 'contact (list (hasheq 'name "Me" 'telecom (list (hasheq 'system "url" 'value "http://me"))))
                     'rest (list (hasheq 'mode "server"
                                         'resource (list (hasheq 'type "Patient" 'interaction (list (hasheq 'code "read") (hasheq 'code "search-type"))
                                                                 'searchParam (list (hasheq 'name "name" 'type "string" 'documentation "d")
                                                                                    (hasheq 'name "name" 'type "string"))))))))
  (define t (openapi-text cs #:fhir-version "4.0.1" #:license-name "L" #:license-url "http://l"
                          #:operation (lambda (u) #f) #:search-parameter (lambda (u) #f)))
  (check-true (string-prefix? t "\uFEFF{\n  \"openapi\": \"3.0.2\""))
  (define j (string->jsexpr (substring t 1)))
  (check-equal? (sort (map symbol->string (hash-keys (hash-ref j 'paths))) string<?) '("/Patient" "/Patient/{rid}" "/metadata"))
  (check-equal? (length (hash-ref (hash-ref (hash-ref (hash-ref j 'paths) '/Patient) 'get) 'parameters)) 5)
  (check-equal? (hash-ref (hash-ref (hash-ref j 'info) 'contact) 'url) "http://me")
  (check-true (string-contains? t "Server\\u0027s")))
