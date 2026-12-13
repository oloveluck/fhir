#lang racket/base

;;; expression.rkt — FHIR's Expression datatype as the one place logic is asked.
;;;
;;; Every definition that computes (a Measure's population, a PlanDefinition's condition, a
;;; Questionnaire's calculated value, a trigger's condition) holds its logic as an Expression: a
;;; language and a text, or a reference to a Library. This module is the seam between such a
;;; definition and the engines (docs/ecosystem-alignment-plan.md, phase B): a table of evaluators by
;;; language. The foundation depends on no language: each language's package registers its
;;; evaluator, and is loaded by name the first time its language is asked for.
;;;
;;; An Expression is FHIR JSON: a hash with `language`, and `expression` (the text) and/or
;;;   `reference` (a canonical: the Library the text is read in).
;;; A Language is a String, a media type as FHIR writes it. `languages` is the table of those there
;;;   are; `aliases` the older spellings published content uses.
;;; A Scope is (scope libraries type): what an expression is written IN, the same at every evaluation
;;;   libraries : (listof String)   the Libraries the holder names (Measure.library), the first primary
;;;   type      : Symbol|#f         the type of the focus a path expression starts from, when known
;;; An Evaluator is (evaluator prepare truth json)
;;;   prepare : Language Expression Scope Context -> (Context -> Value)
;;;             the expression made ready in a Context's content (its Library found and translated,
;;;             its text parsed); the procedure runs it for one evaluation. What is wrong with the
;;;             expression itself is raised here, as an `exn:fail:expression`.
;;;   truth   : Value -> Boolean    does a criterion written in this language hold
;;;   json    : (Value -> (listof jsexpr)) | #f   the value as FHIR JSON values, a primitive as its
;;;             JSON scalar; #f for a language that has no such reading yet
;;; A Value is the language's own.
;;; A Prepared is (prepared language text run evaluator).
;;;
;;; An `exn:fail:expression` says what kind of thing is wrong:
;;;   'no-language    the Expression names no language, or one nothing here evaluates
;;;   'not-installed  the language's package is not installed
;;;   'no-library     no Library is named, or the one named is not in the content
;;;   'no-source      the Library holds no content this engine reads
;;;   'no-definition  the Library has no definition of that name
;;;   'not-compiled   the text is not the language, or does not translate
;;;   'cannot-run     the Context lacks what the expression needs (a source that searches)

(require racket/contract racket/list racket/string
         "context.rkt" "data-source.rkt")

(provide
 (struct-out scope)
 (struct-out exn:fail:expression)
 (contract-out
  [no-scope scope?]
  [evaluator (-> procedure? procedure? (or/c procedure? #f) evaluator?)]
  [evaluator? (-> any/c boolean?)]
  [prepared? (-> any/c boolean?)]
  [prepared-language (-> prepared? string?)]
  [prepared-text (-> prepared? (or/c string? #f))]
  ;; languages : the languages there are, each with the module that evaluates it (#f: this one)
  [languages (listof (list/c string? (or/c symbol? #f)))]
  [aliases (listof (cons/c string? string?))]
  ;; expression-language : Expression -> Language|#f   as `languages` spells it
  [expression-language (-> hash? (or/c string? #f))]
  [register-evaluator! (-> (listof string?) evaluator? void?)]
  [prepare-expression (-> hash? scope? context? prepared?)]
  [run-expression (-> prepared? context? any/c)]
  [expression-true? (-> prepared? context? boolean?)]
  [expression-json (-> prepared? context? (listof any/c))]
  ;; value-json : a Value the prepared expression gave (run-expression's answer), as FHIR JSON:
  ;; for a caller that keeps the value itself as well
  [value-json (-> prepared? any/c (listof any/c))]
  ;; evaluate-expression : prepared and run at once (an expression asked once)
  [evaluate-expression (-> hash? scope? context? any/c)]
  ;; query-url : an `application/x-fhir-query` expression as the search it asks
  [query-url (-> hash? scope? context? string?)]
  [expression-error (->* (symbol? hash? string?) () #:rest list? none/c)]))

(struct scope (libraries type) #:transparent)
(define no-scope (scope '() #f))

(struct evaluator (prepare truth json))
(struct prepared (language text run evaluator))
(struct exn:fail:expression exn:fail:user (kind language text))

;; expression-error : kind Expression format arg … -> raises
(define (expression-error kind expression fmt . args)
  (raise (exn:fail:expression (apply format fmt args) (current-continuation-marks) kind
                              (hash-ref expression 'language #f) (hash-ref expression 'expression #f))))

;; ---- the languages ------------------------------------------------------------------------------
(define languages
  '(("text/fhirpath"            fhirpath/expression)
    ("text/cql-identifier"      cql/expression)
    ("text/cql-expression"      cql/expression)
    ;; FHIR R4's one code for CQL: a definition's name when the Library has one, else an expression
    ("text/cql"                 cql/expression)
    ("application/x-fhir-query" #f)))

;; spellings published content uses for a language above (counted: fhir-examples' ecosystem/census)
(define aliases
  '(("text/cql.identifier" . "text/cql-identifier")))

(define (expression-language e)
  (define l (hash-ref e 'language #f))
  (and (string? l)
       (let ([l (cond [(assoc l aliases) => cdr] [else l])])
         (and (assoc l languages) l))))

(define registry (make-hash))                             ; Language -> Evaluator
(define (register-evaluator! ls ev) (for ([l (in-list ls)]) (hash-set! registry l ev)))

;; evaluator-of : Language Expression -> Evaluator   registered, else its package loaded by name —
;; in this module's namespace, so that the package registers with THIS table whoever asks
(define (evaluator-of language expression)
  (or (hash-ref registry language #f)
      (let ([module (cadr (assoc language languages))])
        (when module
          (with-handlers ([exn:fail:filesystem:missing-module?
                           (lambda (_)
                             (expression-error 'not-installed expression
                                               "~a is evaluated by ~a, which is not installed" language module))])
            (parameterize ([current-namespace (variable-reference->empty-namespace (#%variable-reference))])
              (dynamic-require module #f))))
        (hash-ref registry language #f))
      (expression-error 'no-language expression "nothing here evaluates ~a" language)))

;; ---- asking -------------------------------------------------------------------------------------
(define (prepare-expression expression sc ctx)
  (define language
    (or (expression-language expression)
        (expression-error 'no-language expression
                          (if (hash-ref expression 'language #f)
                              "~s is no expression language here (there are: ~a)"
                              "the expression names no language~a (there are: ~a)")
                          (or (hash-ref expression 'language #f) "")
                          (string-join (map car languages) ", "))))
  (define ev (evaluator-of language expression))
  (prepared language (hash-ref expression 'expression #f) ((evaluator-prepare ev) language expression sc ctx) ev))

(define (run-expression p ctx) ((prepared-run p) ctx))
(define (expression-true? p ctx) (and ((evaluator-truth (prepared-evaluator p)) (run-expression p ctx)) #t))
(define (expression-json p ctx) (value-json p (run-expression p ctx)))
(define (value-json p value)
  (define json (evaluator-json (prepared-evaluator p)))
  (unless json
    (raise-user-error 'expression "a value of ~a has no reading as FHIR JSON yet" (prepared-language p)))
  (json value))
(define (evaluate-expression expression sc ctx) (run-expression (prepare-expression expression sc ctx) ctx))

;; ---- application/x-fhir-query -------------------------------------------------------------------
;; A search of the Context's data, written as its url: `Type?name=value&…`, a value holding
;; `{{expression}}` parts that are FHIRPath over the Context's variables (SDC's use of it). The
;; Value is the resources found. The source must be one that searches (a store, a FHIR server).
;;
;; A Query is (query type parts): parts a list of (name . Template); a Template is a list of
;; strings and Prepareds, in order.

(struct query (type parts))

;; template : String Scope Context Expression -> Template
(define (template text sc ctx expression)
  (let loop ([s text] [acc '()])
    (cond
      [(regexp-match-positions #rx"{{(.*?)}}" s)
       => (lambda (m)
            (define before (substring s 0 (caar m)))
            (define inner (substring s (car (cadr m)) (cdr (cadr m))))
            (loop (substring s (cdar m))
                  (list* (prepare-expression (hasheq 'language "text/fhirpath" 'expression inner) sc ctx)
                         before acc)))]
      [else (filter (lambda (x) (not (equal? x ""))) (reverse (cons s acc)))])))

(define (prepare-query _language expression sc ctx)
  (define text (hash-ref expression 'expression #f))
  (unless (string? text) (expression-error 'not-compiled expression "the expression has no text"))
  (define m (regexp-match #px"^/?([A-Za-z]+)(?:[?](.*))?$" text))
  (unless m
    (expression-error 'not-compiled expression "~s is not a search: write it as Type?name=value" text))
  (define parts
    (for/list ([pair (in-list (if (caddr m) (string-split (caddr m) "&") '()))] #:unless (equal? pair ""))
      (define kv (regexp-match #rx"^([^=]*)=?(.*)$" pair))
      (cons (cadr kv) (template (caddr kv) sc ctx expression))))
  (define q (query (cadr m) parts))
  (lambda (run-ctx)
    (define search (data-source-search (context-data run-ctx)))
    (unless search
      (expression-error 'cannot-run expression "~s is a search, and this data cannot be searched" text))
    (search (query-type q) (asked-parts q run-ctx))))

;; asked-parts : Query Context -> (listof (name . value))   the search's parameters, each
;; `{{…}}` part answered
(define (asked-parts q run-ctx)
  (for/list ([p (in-list (query-parts q))])
    (cons (car p)
          (string-append*
           (for/list ([piece (in-list (cdr p))])
             (if (string? piece)
                 piece
                 (string-join (map text-of (expression-json piece run-ctx)) ",")))))))

;; query-url : Expression Scope Context -> String   a search as it is asked, its `{{…}}` parts
;; answered: `Type?name=value&…` (what a server would give back as the searchset's own link)
(define (query-url expression sc ctx)
  (define text (hash-ref expression 'expression #f))
  (define m (and (string? text) (regexp-match #px"^/?([A-Za-z]+)(?:[?](.*))?$" text)))
  (unless m (expression-error 'not-compiled expression "~s is not a search: write it as Type?name=value" text))
  (define parts
    (for/list ([pair (in-list (if (caddr m) (string-split (caddr m) "&") '()))] #:unless (equal? pair ""))
      (define kv (regexp-match #rx"^([^=]*)=?(.*)$" pair))
      (cons (cadr kv) (template (caddr kv) sc ctx expression))))
  (define asked (asked-parts (query (cadr m) parts) ctx))
  (string-append (cadr m)
                 (if (null? asked) "" "?")
                 (string-join (for/list ([p (in-list asked)]) (string-append (car p) "=" (cdr p))) "&")))

;; text-of : jsexpr -> String   a value as a search parameter holds it
(define (text-of v)
  (cond [(string? v) v]
        [(boolean? v) (if v "true" "false")]
        [(number? v) (number->string v)]
        [else (raise-user-error 'expression "a search value is a string, a number or a boolean, not ~e" v)]))

(register-evaluator! '("application/x-fhir-query")
                     (evaluator prepare-query pair? (lambda (resources) resources)))

(module+ test
  (require rackunit)
  ;; a toy language, registered as a package registers its own
  (register-evaluator!
   '("text/fhirpath")
   (evaluator (lambda (language e sc ctx)
                (define name (hash-ref e 'expression))
                (unless (regexp-match? #rx"^%[a-z]+$" name) (expression-error 'not-compiled e "~s is no name" name))
                (lambda (ctx) (hash-ref (context-variables ctx) (substring name 1) '())))
              (lambda (v) (equal? v '(#t)))
              (lambda (v) v)))
  (define ctx (make-context #:data empty-data-source #:variables (hash "ok" '(#t) "id" '("p1") "n" '(7))))
  (define (fp text) (hasheq 'language "text/fhirpath" 'expression text))
  (define p (prepare-expression (fp "%ok") no-scope ctx))
  (check-equal? (prepared-language p) "text/fhirpath")
  (check-equal? (run-expression p ctx) '(#t))
  (check-true (expression-true? p ctx))
  (check-false (expression-true? (prepare-expression (fp "%id") no-scope ctx) ctx))
  (check-equal? (evaluate-expression (fp "%n") no-scope ctx) '(7))
  ;; what is wrong is said by kind
  (define (kind thunk) (with-handlers ([exn:fail:expression? exn:fail:expression-kind]) (thunk) 'none))
  (check-equal? (kind (lambda () (prepare-expression (fp "nope") no-scope ctx))) 'not-compiled)
  (check-equal? (kind (lambda () (prepare-expression (hasheq 'language "text/x" 'expression "1") no-scope ctx))) 'no-language)
  (check-equal? (kind (lambda () (prepare-expression (hasheq 'expression "1") no-scope ctx))) 'no-language)
  ;; an older spelling is the language it means
  (check-equal? (expression-language (hasheq 'language "text/cql.identifier" 'expression "X")) "text/cql-identifier")
  (check-false (expression-language (hasheq 'language "text/x")))
  (check-equal? (remove-duplicates (map car languages)) (map car languages))
  (check-true (for/and ([a (in-list aliases)]) (and (assoc (cdr a) languages) #t)))
  ;; a search: its parts filled from the variables, asked of a source that searches
  (define asked #f)
  (define searching
    (data-source (lambda (t) '()) (lambda (t i) #f) (lambda (t p) '())
                 (lambda (type params) (set! asked (cons type params)) (list (hasheq 'resourceType type 'id "r1")))))
  (define q (prepare-expression (hasheq 'language "application/x-fhir-query"
                                        'expression "RelatedPerson?patient={{%id}}&active=true&n={{%n}}")
                                no-scope ctx))
  (define found (run-expression q (context-with ctx #:data searching)))
  (check-equal? asked '("RelatedPerson" ("patient" . "p1") ("active" . "true") ("n" . "7")))
  (check-equal? (map (lambda (r) (hash-ref r 'id)) found) '("r1"))
  (check-true (expression-true? q (context-with ctx #:data searching)))
  (check-equal? (expression-json q (context-with ctx #:data searching)) found)
  ;; data that cannot be searched says so; a text that is no search is refused when prepared
  (check-equal? (kind (lambda () (run-expression q ctx))) 'cannot-run)
  (check-equal? (kind (lambda () (prepare-expression (hasheq 'language "application/x-fhir-query" 'expression "?x=1")
                                                     no-scope ctx)))
                'not-compiled)
  (check-equal? (kind (lambda () (prepare-expression (hasheq 'language "application/x-fhir-query"
                                                             'expression "Patient?name={{nope}}")
                                                     no-scope ctx)))
                'not-compiled))
