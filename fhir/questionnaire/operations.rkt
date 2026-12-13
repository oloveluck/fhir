#lang racket/base

;;; operations.rkt — the Structured Data Capture guide's operations on forms, as operation values
;;; (fhir/operation) on the guide's own OperationDefinitions, which are GENERATED from its package
;;; (sdc/operations.rkt; `raco fhir regen sdc`). What is written here is each operation's handler:
;;;
;;;   Questionnaire/$populate   a QuestionnaireResponse made from a form and the data at hand
;;;                             (populate.rkt has the three mechanisms)
;;;   Questionnaire/$assemble   one form made of a modular one (assemble.rkt): the form it is
;;;                             applied to, or `questionnaire` (the resource, a canonical, a
;;;                             Reference). The answer is the assembled Questionnaire (`return`),
;;;                             with `outcome` (an OperationOutcome) when there are warnings; a
;;;                             form that cannot be assembled is refused with every error. The
;;;                             Questionnaires and StructureDefinitions it names are read from the
;;;                             data source, the registered resources and the packages.
;;;   QuestionnaireResponse/$extract   resources made from a response and its form (extract.rkt):
;;;                             the response it is applied to, or `questionnaire-response`; the
;;;                             form given as `questionnaire`, else the one the response names,
;;;                             read from the data. The answer is `return` — what the form's map
;;;                             made, or a transaction Bundle — with `issues` when there are
;;;                             warnings; an extraction with an error is refused with every issue.
;;;
;;; `$populate` takes:
;;;   the form      the Questionnaire it is applied to, or `questionnaire` — the resource, its
;;;                 canonical url, or a Reference — or `identifier`
;;;   `subject`     a Reference: who the answers are about
;;;   `context`     each a `name` and its `content` (a resource, or a Reference read from the data):
;;;                 the launch contexts the form names (patient, encounter, user …)
;;;   `data`        a Bundle read before the data source
;;;   `local`       whether the server's own data is used: it is, unless `data` is given and
;;;                 `local` is not true (the definition: a caller that sends the data it wants used
;;;                 says with `local` that the server may add what it knows)
;;; and answers `response`, and `issues` (an OperationOutcome of warnings) when something could not
;;; be populated. `dataEndpoint` is refused by name.
;;;
;;; Definitions (a Library an expression names, the StructureMap of map-based population) are read
;;; from the data source, the registered resources and the packages, as everywhere.

(require racket/list racket/string
         (only-in "../canonical.rkt" canonical-url canonical-version)
         (only-in "../registry.rkt" registered-resource)
         "../operation.rkt" "../data-source.rkt" "populate.rkt" "assemble.rkt" "extract.rkt"
         (only-in "../sd/sd-index.rkt" resolve-sd-raw)
         (only-in "sdc/operations.rkt" populate-definition assemble-definition extract-definition)
         "../kernel/extension-definition.rkt" "sdc/extensions.rkt" "sdc/codes.rkt")

(provide $populate $assemble $extract)


;; ---- finding what a call names --------------------------------------------------------------------
;; referenced : DataSource String -> resource | #f   `Type/id` (an absolute url's last two steps)
(define (referenced source ref)
  (define m (regexp-match #px"([A-Za-z]+)/([A-Za-z0-9.-]+)$" ref))
  (and m (with-handlers ([exn:fail? (lambda (_) #f)]) ((data-source-read source) (cadr m) (caddr m)))))

;; form-at : DataSource String -> Questionnaire | #f   by canonical (the version when it names
;; one), else as a reference
(define (form-at source text)
  (define url (canonical-url text))
  (define version (canonical-version text))
  (define stored
    (with-handlers ([exn:fail? (lambda (_) '())]) ((data-source-all source) "Questionnaire")))
  (or (for/first ([q (in-list stored)]
                  #:when (and (equal? (hash-ref q 'url #f) url)
                              (or (not version) (equal? (hash-ref q 'version #f) version))))
        q)
      (with-handlers ([exn:fail? (lambda (_) #f)]) (registered-resource "Questionnaire" url))
      (let ([r (referenced source text)]) (and r (equal? (hash-ref r 'resourceType #f) "Questionnaire") r))))

;; form-given : Inputs DataSource code -> Questionnaire
(define (form-given in source code)
  (define given (input in "questionnaire"))
  (define identifier (input in "identifier"))
  (define (not-found what) (operation-error "not-found" "$~a: no Questionnaire ~a is in the data" code what))
  (cond
    [(and (hash? given) (equal? (hash-ref given 'resourceType #f) "Questionnaire")) given]
    [(string? given) (or (form-at source given) (not-found given))]
    [(and (hash? given) (string? (hash-ref given 'reference #f)))
     (or (form-at source (hash-ref given 'reference)) (not-found (hash-ref given 'reference)))]
    [(hash? identifier)
     (or (for/first ([q (in-list ((data-source-all source) "Questionnaire"))]
                     #:when (for/or ([i (in-list (let ([is (hash-ref q 'identifier '())]) (if (list? is) is '())))])
                              (and (hash? i) (equal? (hash-ref i 'value #f) (hash-ref identifier 'value #f))
                                   (or (not (hash-ref identifier 'system #f))
                                       (equal? (hash-ref i 'system #f) (hash-ref identifier 'system #f))))))
           q)
         (not-found (format "with the identifier ~a" (hash-ref identifier 'value "?"))))]
    [else (operation-error "invalid" "$~a: name the form: apply it to a Questionnaire, or give `questionnaire` or `identifier`" code)]))

;; issues-outcome : (listof Issue-text) -> OperationOutcome
(define (issues-outcome issues)
  (hasheq 'resourceType "OperationOutcome"
          'issue (for/list ([i (in-list issues)])
                   (hasheq 'severity (code:issue-severity "warning") 'code (code:issue-type "processing") 'diagnostics i))))

;; ---- Questionnaire/$populate ----------------------------------------------------------------------
;; data-given : Inputs -> DataSource
(define (data-given in)
  (define bundle (input in "data"))
  (define given (and (hash? bundle) (resources->data-source (list bundle))))
  (cond [(and given (eq? (input in "local" #f) #t)) (layered-data-source given (current-data-source))]
        [given given]
        [else (current-data-source)]))

;; launch-given : Inputs DataSource -> (hash name -> resource | (listof resource))
(define (launch-given in data)
  (for/fold ([h (hash)]) ([c (in-list (hash-ref in "context" '()))] #:when (hash? c))
    (define parts (let ([ps (hash-ref c 'part '())]) (if (list? ps) (filter hash? ps) '())))
    (define name (for/or ([p (in-list parts)]) (and (equal? (hash-ref p 'name #f) "name") (hash-ref p 'valueString #f))))
    (define contents
      (for/list ([p (in-list parts)] #:when (equal? (hash-ref p 'name #f) "content"))
        (cond [(hash? (hash-ref p 'resource #f)) (hash-ref p 'resource)]
              [(hash? (hash-ref p 'valueReference #f))
               (define ref (hash-ref (hash-ref p 'valueReference) 'reference #f))
               (or (and (string? ref) (referenced data ref))
                   (operation-error "not-found" "$populate: the context `~a` names ~a, which is not in the data" (or name "?") (or ref "nothing")))]
              [else (operation-error "invalid" "$populate: a context's `content` is a resource or a Reference")])))
    (cond [(not (string? name)) (operation-error "invalid" "$populate: a context needs a `name`")]
          [(null? contents) (operation-error "invalid" "$populate: the context `~a` has no `content`" name)]
          [else (hash-set h name (if (null? (cdr contents)) (car contents) contents))])))

(define $populate
  (make-operation
   populate-definition
   (lambda (in _subject)
     (when (pair? (hash-ref in "dataEndpoint" '()))
       (operation-error "not-supported" "$populate: `dataEndpoint` is not supported: give the data as `data` (a Bundle), or have it in the data source"))
     (define data (data-given in))
     (define form (form-given in (current-data-source) "populate"))
     (define subject (let ([s (input in "subject")]) (and (hash? s) (hash-ref s 'reference #f))))
     (define-values (response issues)
       (parameterize ([current-data-source data])
         (populate form #:subject subject #:launch (launch-given in data)
                   #:content (if (eq? data (current-data-source)) #f (layered-data-source data (current-data-source))))))
     (if (null? issues)
         (hash "response" (list response))
         (hash "response" (list response) "issues" (list (issues-outcome issues)))))
   #:subject "questionnaire"))

(register-operation! $populate)

;; ---- Questionnaire/$assemble ----------------------------------------------------------------------
;; definition-at : DataSource canonical -> Questionnaire | StructureDefinition | #f   what a
;; canonical in a modular form names: a form held (the version when it names one), a registered
;; one, or a StructureDefinition of the data, the registry or the packages
(define (definition-at source canonical)
  (define url (canonical-url canonical))
  (define version (canonical-version canonical))
  (define (stored type)
    (for/first ([r (in-list (with-handlers ([exn:fail? (lambda (_) '())]) ((data-source-all source) type)))]
                #:when (and (equal? (hash-ref r 'url #f) url)
                            (or (not version) (equal? (hash-ref r 'version #f) version))))
      r))
  (define (registered type)
    (define r (with-handlers ([exn:fail? (lambda (_) #f)]) (registered-resource type url)))
    (and r (or (not version) (equal? (hash-ref r 'version #f) version)) r))
  (or (stored "Questionnaire") (registered "Questionnaire")
      (stored "StructureDefinition") (registered "StructureDefinition")
      (with-handlers ([exn:fail? (lambda (_) #f)]) (resolve-sd-raw url))))

;; findings-outcome : (listof Finding) -> OperationOutcome
(define (findings-outcome findings)
  (hasheq 'resourceType "OperationOutcome"
          'issue (for/list ([f (in-list findings)])
                   (hasheq 'severity (symbol->string (finding-severity f)) 'code (finding-code f) 'diagnostics (finding-text f)))))

(define $assemble
  (make-operation
   assemble-definition
   (lambda (in _subject)
     (define source (current-data-source))
     (define form (form-given in source "assemble"))
     (define-values (assembled findings) (assemble form #:resolve (lambda (canonical) (definition-at source canonical))))
     (cond
       [(not assembled)
        (define errors (filter (lambda (f) (eq? (finding-severity f) 'error)) findings))
        (raise (exn:fail:operation (format "$assemble: ~a" (string-join (map finding-text errors) "; "))
                                   (current-continuation-marks) (findings-outcome findings)))]
       [(null? findings) (hash "return" (list assembled))]
       [else (hash "return" (list assembled) "outcome" (list (findings-outcome findings)))]))
   #:subject "questionnaire"))

(register-operation! $assemble)

;; ---- QuestionnaireResponse/$extract ---------------------------------------------------------------
(define $extract
  (make-operation
   extract-definition
   (lambda (in _subject)
     (define source (current-data-source))
     (define response
       (let ([r (input in "questionnaire-response")])
         (if (and (hash? r) (equal? (hash-ref r 'resourceType #f) "QuestionnaireResponse"))
             r
             (operation-error "invalid" "$extract: apply it to a QuestionnaireResponse, or give `questionnaire-response`"))))
     (define form
       (let ([given (input in "questionnaire")] [named (hash-ref response 'questionnaire #f)])
         (cond [(and (hash? given) (equal? (hash-ref given 'resourceType #f) "Questionnaire")) given]
               [(not (string? named)) (operation-error "invalid" "$extract: the response names no Questionnaire: give `questionnaire`")]
               ;; `#id`: the form the response itself contains (an adaptive form's response does)
               [(and (regexp-match? #rx"^#" named)
                     (for/first ([c (in-list (let ([cs (hash-ref response 'contained '())]) (if (list? cs) cs '())))]
                                 #:when (and (hash? c) (equal? (hash-ref c 'resourceType #f) "Questionnaire")
                                             (equal? (hash-ref c 'id #f) (substring named 1))))
                       c))]
               [(form-at source named)]
               [else (operation-error "not-found" "$extract: the Questionnaire ~a is not in the data: give `questionnaire`" named)])))
     (define-values (made findings) (extract response form #:resolve (lambda (canonical) (definition-at source canonical))))
     (cond
       [(not made)
        (define errors (filter (lambda (f) (eq? (finding-severity f) 'error)) findings))
        (raise (exn:fail:operation (format "$extract: ~a" (string-join (map finding-text errors) "; "))
                                   (current-continuation-marks) (findings-outcome findings)))]
       [(null? findings) (hash "return" (list made))]
       [else (hash "return" (list made) "issues" (list (findings-outcome findings)))]))
   #:subject "questionnaire-response"))

(register-operation! $extract)

(module+ test
  (require rackunit "../expression.rkt" "../context.rkt")
  ;; a toy language stands for FHIRPath here: `%name.key` reads a key of a variable
  (register-evaluator!
   '("text/fhirpath")
   (evaluator (lambda (language e sc ctx)
                (define m (regexp-match #rx"^%([a-z]+)[.]([A-Za-z]+)$" (hash-ref e 'expression)))
                (lambda (ctx)
                  (define v (and m (hash-ref (context-variables ctx) (cadr m) #f)))
                  (cond [(not m) (raise-user-error 'toy "no such expression: ~a" (hash-ref e 'expression))]
                        [(not v) (raise-user-error 'toy "unknown variable %~a" (cadr m))]
                        [(hash-has-key? v (string->symbol (caddr m))) (list (hash-ref v (string->symbol (caddr m))))]
                        [else '()])))
              (lambda (v) (equal? v '(#t)))
              (lambda (v) v)))
  (define form
    (hasheq 'resourceType "Questionnaire" 'id "intake" 'url "http://example.org/Questionnaire/intake" 'version "2" 'status "active"
            'identifier (list (hasheq 'system "http://example.org/forms" 'value "F-1"))
            'extension (list (hasheq 'url (extension-definition-url ext:sdc-questionnaire-launchContext)
                                     'extension (list (hasheq 'url "name" 'valueCoding (hasheq 'code "patient"))
                                                      (hasheq 'url "type" 'valueCode "Patient"))))
            'item (list (hasheq 'linkId "born" 'type "date"
                                'extension (list (hasheq 'url (extension-definition-url ext:sdc-questionnaire-initialExpression)
                                                         'valueExpression (hasheq 'language "text/fhirpath" 'expression "%patient.birthDate"))))
                        (hasheq 'linkId "user" 'type "string"
                                'extension (list (hasheq 'url (extension-definition-url ext:sdc-questionnaire-initialExpression)
                                                         'valueExpression (hasheq 'language "text/fhirpath" 'expression "%user.id")))))))
  (define patient (hasheq 'resourceType "Patient" 'id "p1" 'birthDate "1980-02-03"))
  (define (context name content)
    (hasheq 'name "context" 'part (list (hasheq 'name "name" 'valueString name) content)))
  (define (answer-to response link)
    (for/first ([i (in-list (hash-ref response 'item '()))] #:when (equal? (hash-ref i 'linkId) link))
      (hash-ref i 'answer)))
  (define (part out name) (for/first ([p (in-list (hash-ref out 'parameter))] #:when (equal? (hash-ref p 'name) name)) (hash-ref p 'resource)))

  (parameterize ([current-data-source (resources->data-source (list form patient))])
    ;; applied to the form, the context's content a Reference read from the data
    (define out (apply-operation "Questionnaire/$populate" form #:subject (hasheq 'reference "Patient/p1")
                                 #:context (context "patient" (hasheq 'name "content" 'valueReference (hasheq 'reference "Patient/p1")))))
    (define response (part out "response"))
    (check-equal? (hash-ref response 'questionnaire) "http://example.org/Questionnaire/intake|2")
    (check-equal? (hash-ref response 'subject) (hasheq 'reference "Patient/p1"))
    (check-equal? (answer-to response "born") (list (hasheq 'valueDate "1980-02-03")))
    ;; what could not be populated is a warning among `issues`
    (check-regexp-match #rx"unknown variable %user"
                        (hash-ref (car (hash-ref (part out "issues") 'issue)) 'diagnostics))
    ;; the form by its canonical, by a reference, by its identifier; the content as a resource
    (for ([named (in-list (list (list '#:questionnaire "http://example.org/Questionnaire/intake|2")
                                (list '#:questionnaire (hasheq 'reference "Questionnaire/intake"))
                                (list '#:identifier (hasheq 'system "http://example.org/forms" 'value "F-1"))))])
      (define out
        (keyword-apply apply-operation (list '#:context (car named))
                       (list (context "patient" (hasheq 'name "content" 'resource (hash-set patient 'birthDate "1999-01-01"))) (cadr named))
                       (list "Questionnaire/$populate")))
      (check-equal? (answer-to (part out "response") "born") (list (hasheq 'valueDate "1999-01-01"))))
    ;; refusals: a form that is not there, a context that names nothing, an endpoint
    (define (apply-refusal thunk) (hash-ref (car (hash-ref (thunk) 'issue)) 'diagnostics ""))
    (check-regexp-match #rx"no Questionnaire http://example.org/Questionnaire/other is in the data"
                        (apply-refusal (lambda () (apply-operation/outcome "Questionnaire/$populate" #:questionnaire "http://example.org/Questionnaire/other"))))
    (check-regexp-match #rx"names Patient/nobody, which is not in the data"
                        (apply-refusal (lambda () (apply-operation/outcome "Questionnaire/$populate" form
                                                                           #:context (context "patient" (hasheq 'name "content" 'valueReference (hasheq 'reference "Patient/nobody")))))))
    (check-regexp-match #rx"`dataEndpoint` is not supported"
                        (apply-refusal (lambda () (apply-operation/outcome "Questionnaire/$populate" form #:dataEndpoint "http://example.org/fhir"))))
    (check-regexp-match #rx"name the form"
                        (apply-refusal (lambda () (apply-operation/outcome "Questionnaire/$populate")))))

  ;; `data` given: the server's own data is not read unless `local` says so
  (parameterize ([current-data-source (resources->data-source (list form patient))])
    (define other (hasheq 'resourceType "Patient" 'id "p2" 'birthDate "1970-07-07"))
    (define bundle (hasheq 'resourceType "Bundle" 'type "collection" 'entry (list (hasheq 'resource other))))
    (define (born . more)
      (define out (keyword-apply apply-operation (map car more) (map cadr more) (list "Questionnaire/$populate" form)))
      (if (equal? (hash-ref out 'resourceType #f) "OperationOutcome")
          (hash-ref (car (hash-ref out 'issue)) 'diagnostics)
          (answer-to (part out "response") "born")))
    (define (ref id) (context "patient" (hasheq 'name "content" 'valueReference (hasheq 'reference id))))
    (check-equal? (born (list '#:context (ref "Patient/p2")) (list '#:data bundle)) (list (hasheq 'valueDate "1970-07-07")))
    (check-exn #rx"names Patient/p1, which is not in the data"
               (lambda () (born (list '#:context (ref "Patient/p1")) (list '#:data bundle))))
    (check-equal? (born (list '#:context (ref "Patient/p1")) (list '#:data bundle) (list '#:local #t)) (list (hasheq 'valueDate "1980-02-03"))))

  ;; $extract finds a form the response itself contains (`questionnaire: "#id"`, as an adaptive
  ;; form's response is published); one named by a canonical nobody holds is said, not guessed
  (test-case "$extract: the response's own contained Questionnaire"
    (define inner (hasheq 'resourceType "Questionnaire" 'id "inner" 'status "active"
                          'item (list (hasheq 'linkId "q" 'type "string"))))
    (define response (hasheq 'resourceType "QuestionnaireResponse" 'status "completed" 'questionnaire "#inner"
                             'contained (list inner)
                             'item (list (hasheq 'linkId "q" 'answer (list (hasheq 'valueString "x"))))))
    (define (words thunk) (with-handlers ([exn:fail? exn-message]) (thunk) "answered"))
    (define source (resources->data-source '()))
    ;; found: what is said next is about extraction, not about a form that is missing
    (check-false (regexp-match? #rx"is not in the data"
                                (words (lambda () (parameterize ([current-data-source source])
                                                    (apply-operation "QuestionnaireResponse/$extract" response))))))
    (check-regexp-match #rx"Questionnaire #other is not in the data"
                        (words (lambda () (parameterize ([current-data-source source])
                                            (apply-operation "QuestionnaireResponse/$extract"
                                                             (hash-set response 'questionnaire "#other"))))))))
