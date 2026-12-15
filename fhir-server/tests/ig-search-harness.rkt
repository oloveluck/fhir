#lang racket/base

;;; ig-search-harness.rkt — "every resource can be found by its own values": a search oracle that
;;; needs no hand-written expectations.
;;;
;;; Load an IG's examples into a fresh store indexed with a search-param catalog (the IG's own
;;; SearchParameters merged over its core package's). Then, for every example and every indexed
;;; parameter of its type, derive the query values a client may send for it, search with each
;;; alone, and require the example to be among the hits. This drives extraction, query-value
;;; encoding and SQL compilation for every parameter type end to end.
;;;
;;; Token probes come from the SPECIFICATION, not from the index: the values the parameter selects
;;; in the example, each read by its datatype as FHIR's token table reads it (R4 search.html#token)
;;; — a Coding or Identifier by `code`, `system|code` and `system|` (`|code` when it has no
;;; system), a `code` element by the same three with the system its required binding implies
;;; (store/implied-system.rkt), any other value by `value` and `|value`. Probes read back from the
;;; index could never find a form the index lacks: a `code` element was indexed with no system,
;;; so `Observation?status=http://hl7.org/fhir/observation-status|final` found nothing, and the
;;; oracle, asking `final`, passed. A reference is also asked by its id alone.
;;;
;;;   token     the forms above                uri       the value
;;;   reference Type/id (or the id)            string    the exact value (default starts-with)
;;;   date      le<low> AND separately ge<high> number    the value
;;;   quantity  value|system|code
;;;
;;; Blind spot closed: a parameter whose expression ERRORS on an example indexes nothing, so it would
;;; generate no probe at all; every such error is recorded separately and must also be zero.
;;;
;;; The caller registers the matching tower. Result: (ig-search-report probes hits misses errors)
;;; misses : (listof (list example-type param kind query-value))
;;; errors : (listof (list example-type param message)) — expression evaluation failures

(require racket/contract racket/list racket/string racket/file
         (only-in fhir/serialize/from-json from-json)
         (only-in fhir/serialize/read-json strip-jnum)
         (only-in fhir/result/result ok? ok-value)
         (only-in fhir/model/registry type-registered?)
         (only-in fhirpath/parser/parse parse-fhirpath)
         (only-in fhirpath/eval eval-fhirpath)
         (only-in fhir/store/fhir-sqlite open-fhir-store close-fhir-store)
         (only-in fhir/store/fhir-engine fhir-create! fhir-search search-param-name search-param-kind
                  search-param-path)
         (only-in (submod fhir/store/fhir-engine unchecked) path-values)
         (only-in fhir/model/node fhir? fhir-type fhir-ref)
         (only-in fhir/model/base primitive-type? primitive-type-value)
         (only-in fhir/store/search-index implied-code? implied-code-system implied-code-code)
         (only-in fhir/store/search-index rows-for indexed-kind? token-row token-row? token-row-system
                  token-row-code reference-row? reference-row-target-type reference-row-target-id
                  string-row? string-row-exact date-row? date-row-low date-row-high number-row?
                  number-row-value quantity-row? quantity-row-value quantity-row-system quantity-row-code)
         (only-in fhir/store/ig-params search-params-from-package merge-search-params)
         (only-in fhir/package read-package))

(provide
 (struct-out ig-search-report)
 (contract-out
  [check-ig-search (-> path-string? path-string? ig-search-report?)]))

(struct ig-search-report (probes hits misses errors) #:transparent)

(define skip-types '("StructureDefinition" "SearchParameter" "ValueSet" "CodeSystem" "CapabilityStatement"
                     "OperationDefinition" "ImplementationGuide" "ConceptMap" "Bundle"))

;; token-probes : item -> (listof query-value)   the forms FHIR's token table gives a value
(define (token-probes it)
  (define (forms system code)
    (cond [(not (string? code)) '()]
          [system (list code (string-append system "|" code) (string-append system "|"))]
          [else (list code (string-append "|" code))]))
  (define (str n k) (let ([v (and (fhir? n) (fhir-ref n k #f))])
                      (cond [(string? v) v] [(primitive-type? v) (let ([x (primitive-type-value v)]) (and (string? x) x))] [else #f])))
  (define (is? t) (and (fhir? it) (eq? (fhir-type it) t)))
  (cond
    [(implied-code? it) (forms (implied-code-system it) (implied-code-code it))]
    [(is? 'CodeableConcept) (append-map token-probes (let ([c (fhir-ref it 'coding '())]) (if (list? c) c (list c))))]
    [(is? 'Coding) (forms (str it 'system) (str it 'code))]
    [(is? 'Identifier) (forms (str it 'system) (str it 'value))]
    [(is? 'ContactPoint) (let ([v (str it 'value)]) (if v (list v) '()))]
    [(primitive-type? it) (let ([v (primitive-type-value it)])
                            (cond [(boolean? v) (list (if v "true" "false"))]
                                  [(string? v) (forms #f v)]
                                  [else '()]))]
    [(string? it) (forms #f it)]
    [else '()]))

;; probe-values : Row -> (listof query-value)   the other kinds, from the example's index rows
(define (probe-values row)
  (cond
    [(reference-row? row) (if (reference-row-target-type row)
                              (list (string-append (reference-row-target-type row) "/" (reference-row-target-id row))
                                    (reference-row-target-id row))
                              (list (reference-row-target-id row)))]
    [(string-row? row) (list (string-row-exact row))]
    ;; the index's instants are UTC: said so (a value without a zone is asked of the record's own clock)
    [(date-row? row) (list (string-append "le" (date-row-low row) "Z") (string-append "ge" (date-row-high row) "Z"))]
    [(number-row? row) (list (number->string (number-row-value row)))]
    [(quantity-row? row) (list (format "~a|~a|~a" (quantity-row-value row)
                                       (or (quantity-row-system row) "") (or (quantity-row-code row) "")))]
    [else '()]))

(define (check-ig-search ig-tgz core-tgz)
  (define catalog (merge-search-params (search-params-from-package core-tgz)
                                       (search-params-from-package ig-tgz)))
  (define db (make-temporary-file "ig-search-~a.db"))
  (define store (open-fhir-store db))
  (define loaded                                   ; (listof (list type id node))
    (for*/list ([r (in-list (let-values ([(_m rs exs) (read-package ig-tgz #:exact-decimals? #t)]) (append rs exs)))]
                [t (in-value (hash-ref (cdr r) 'resourceType #f))]
                #:when (and (string? t) (not (member t skip-types)) (type-registered? (string->symbol t))))
      (define-values (_t id _v) (fhir-create! store (strip-jnum (cdr r)) #:search-params catalog))
      (define nr (from-json (cdr r) #:lenient? #t))
      (list t id (and (ok? nr) (ok-value nr)))))
  (define errors
    (remove-duplicates
     (for*/list ([ex (in-list loaded)] #:when (caddr ex)
                 [sp (in-list (hash-ref catalog (string->symbol (car ex)) '()))]
                 #:when (indexed-kind? (search-param-kind sp))
                 [msg (in-value (with-handlers ([exn:fail? exn-message])
                                  (eval-fhirpath (parse-fhirpath (search-param-path sp)) (list (caddr ex))
                                                 #:strict? #f)
                                  #f))]
                 #:when msg)
       (list (car ex) (search-param-name sp) msg))))
  (define-values (probes hits misses)
    (for*/fold ([probes 0] [hits 0] [misses '()])
               ([ex (in-list loaded)] #:when (caddr ex)
                [sp (in-list (hash-ref catalog (string->symbol (car ex)) '()))]
                #:when (indexed-kind? (search-param-kind sp))
                [items (in-value (with-handlers ([exn:fail? (lambda (_) '())])
                                   (path-values (search-param-path sp) (caddr ex)
                                                #:systems? (eq? (search-param-kind sp) 'token))))]
                [v (in-list (if (eq? (search-param-kind sp) 'token)
                                (remove-duplicates (append-map token-probes items))
                                (let ([rs (rows-for (search-param-kind sp) items)])
                                  (if (pair? rs) (probe-values (car rs)) '()))))])
      (define found (for/or ([js (in-list (fhir-search store (car ex) (list (cons (search-param-name sp) v))
                                                      #:search-params catalog))])
                      (equal? (hash-ref js 'id #f) (cadr ex))))
      (if found
          (values (add1 probes) (add1 hits) misses)
          (values (add1 probes) hits (cons (list (car ex) (search-param-name sp) (search-param-kind sp) v) misses)))))
  (close-fhir-store store)
  (delete-file db)
  (ig-search-report probes hits (reverse misses) errors))
