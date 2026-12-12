#lang racket/base

;;; context.rkt — one evaluation: who it is about, what it is given, where its records and its
;;; definitions come from.
;;;
;;; FHIR's Clinical Reasoning operations ($evaluate-measure, $apply, a Library's $evaluate) all take
;;; the same things: a subject, parameters, the data, and where data and content are read. A Context
;;; is that, as one value (docs/ecosystem-alignment-plan.md, phase B). What evaluates an Expression
;;; (fhir/expression) reads it; nothing in it names a language.
;;;
;;; A Context is (context subject parameters data content variables focus memo)
;;;   subject    : String|#f               "Patient/123": the Type/id the evaluation is about
;;;   parameters : (hash String -> Any)    the evaluation's parameters by name, each a value of the
;;;                                        language that reads it
;;;   data       : DataSource              the records evaluated over (fhir/data-source)
;;;   content    : DataSource              where definitions (a Library, a ValueSet) are looked for
;;;                                        first; then what modules registered (fhir/registry)
;;;   variables  : (hash String -> Any)    named values an expression may read (FHIRPath's %name)
;;;   focus      : Any                     what a path expression starts from: a resource or an
;;;                                        element of one (FHIR JSON or a typed node), or #f
;;;   memo       : mutable hash            what an evaluator works out for THIS evaluation and may
;;;                                        use again within it (a library linked over the subject's
;;;                                        records): a new Context starts with none
;;; Not in it yet, because nothing reads them through it: the evaluation's clock and time zone
;;; (CQL's are parameters of its own package), and a terminology endpoint apart from the content's.

(require racket/contract racket/list racket/string
         "data-source.rkt"
         (only-in "registry.rkt" registered-resources)
         (only-in "canonical.rkt" canonical-url canonical-version))

(provide
 (contract-out
  [context? (-> any/c boolean?)]
  [make-context (->* () (#:subject (or/c string? #f) #:parameters hash? #:data data-source?
                         #:content (or/c data-source? #f) #:variables hash? #:focus any/c)
                     context?)]
  ;; context-with : the same evaluation's setting for another subject, other records or another
  ;; focus: a NEW evaluation (its memo is empty)
  [context-with (->* (context?) (#:subject (or/c string? #f) #:parameters hash? #:data data-source?
                                 #:content data-source? #:variables hash? #:focus any/c)
                     context?)]
  [context-subject (-> context? (or/c string? #f))]
  [context-parameters (-> context? hash?)]
  [context-data (-> context? data-source?)]
  [context-content (-> context? data-source?)]
  [context-variables (-> context? hash?)]
  [context-focus (-> context? any/c)]
  ;; context-subject-id : Context -> String|#f   "Patient/123" -> "123" (a bare id is itself)
  [context-subject-id (-> context? (or/c string? #f))]
  ;; context-memo! : Context key (-> value) -> value   made once an evaluation, by its key
  [context-memo! (-> context? any/c (-> any/c) any/c)]
  ;; context-definitions : Context type -> (listof resource)   every definition of a type: the
  ;; content's, then the registered ones
  [context-definitions (-> context? string? (listof hash?))]
  ;; context-definition : Context type canonical -> resource|#f   by url. A canonical with a
  ;; `|version` means that version when the content holds it; else, and without one, the first
  ;; definition of the url (a guide's resources often name a version their package does not state).
  [context-definition (-> context? string? string? (or/c hash? #f))]))

(struct context (subject parameters data content variables focus memo))

(define unset (string->uninterned-symbol "unset"))

(define (make-context #:subject [subject #f] #:parameters [parameters (hash)]
                      #:data [data (current-data-source)] #:content [content #f]
                      #:variables [variables (hash)] #:focus [focus #f])
  (context subject parameters data (or content data) variables focus (make-hash)))

(define (context-with c #:subject [subject unset] #:parameters [parameters unset] #:data [data unset]
                      #:content [content unset] #:variables [variables unset] #:focus [focus unset])
  (define (or-own v own) (if (eq? v unset) own v))
  (context (or-own subject (context-subject c)) (or-own parameters (context-parameters c))
           (or-own data (context-data c)) (or-own content (context-content c))
           (or-own variables (context-variables c)) (or-own focus (context-focus c))
           (make-hash)))

(define (context-subject-id c)
  (define s (context-subject c))
  (and s (last (string-split s "/"))))

(define (context-memo! c key make) (hash-ref! (context-memo c) key make))

(define (context-definitions c type)
  (append ((data-source-all (context-content c)) type) (registered-resources type)))

(define (context-definition c type canonical)
  (define url (canonical-url canonical))
  (define version (canonical-version canonical))
  (define source (context-content c))
  ;; a source that searches (a store) is asked for the url; any other is read
  (define held
    (or (and (data-source-search source)
             (with-handlers ([exn:fail? (lambda (_) #f)])
               ((data-source-search source) type (list (cons "url" url)))))
        (filter (lambda (r) (equal? (hash-ref r 'url #f) url)) ((data-source-all source) type))))
  (define candidates
    (append held (filter (lambda (r) (equal? (hash-ref r 'url #f) url)) (registered-resources type))))
  (or (and version (findf (lambda (r) (equal? (hash-ref r 'version #f) version)) candidates))
      (and (pair? candidates) (car candidates))))

(module+ test
  (require rackunit)
  (define lib1 (hasheq 'resourceType "Library" 'id "a1" 'url "http://x/Library/A" 'version "1.0"))
  (define lib2 (hasheq 'resourceType "Library" 'id "a2" 'url "http://x/Library/A" 'version "2.0"))
  (define pat (hasheq 'resourceType "Patient" 'id "p1"))
  (define records (resources->data-source (list pat)))
  (define definitions (resources->data-source (list lib1 lib2)))
  (define c (make-context #:subject "Patient/p1" #:data records #:content definitions
                          #:parameters (hash "Measurement Period" 'mp)))
  (check-equal? (context-subject-id c) "p1")
  (check-equal? (context-subject-id (context-with c #:subject "p2")) "p2")
  (check-false (context-subject-id (make-context #:data records)))
  ;; with no content given, definitions are looked for among the records
  (check-eq? (context-content (make-context #:data records)) records)
  ;; a definition by url; the version asked for when it is held, else the first of the url
  (check-equal? (hash-ref (context-definition c "Library" "http://x/Library/A") 'id) "a1")
  (check-equal? (hash-ref (context-definition c "Library" "http://x/Library/A|2.0") 'id) "a2")
  (check-equal? (hash-ref (context-definition c "Library" "http://x/Library/A|9.9") 'id) "a1")
  (check-false (context-definition c "Library" "http://x/Library/B"))
  (check-equal? (length (context-definitions c "Library")) 2)
  ;; a memo is made once an evaluation; another subject is another evaluation
  (define made 0)
  (define (make!) (set! made (add1 made)) made)
  (check-equal? (context-memo! c 'k make!) 1)
  (check-equal? (context-memo! c 'k make!) 1)
  (define c2 (context-with c #:subject "Patient/p2"))
  (check-equal? (context-memo! c2 'k make!) 2)
  (check-equal? (context-parameters c2) (hash "Measurement Period" 'mp))
  (check-eq? (context-data c2) records))
