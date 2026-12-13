#lang racket/base

;;; populate.rkt — a QuestionnaireResponse made from a Questionnaire and the data at hand:
;;; `Questionnaire/$populate` as the Structured Data Capture guide (SDC 4.0.0, "Form Population")
;;; defines it. Every expression is asked through the Expression seam (fhir/expression), so the
;;; module names no language.
;;;
;;; The guide's three mechanisms:
;;;   StructureMap-based  the form names a map (`sourceStructureMap`) and the queries that feed it
;;;                       (`sourceQueries`, a contained batch Bundle): the queries are answered, the
;;;                       answers given to the map as one Bundle, and the map's result IS the
;;;                       response. It takes precedence over the two below (the guide).
;;;   Expression-based    `launchContext` names what the caller gives (patient, encounter, user …);
;;;                       `variable`s (the form's, then each item's) hold intermediate values — a
;;;                       search's is the searchset Bundle —; a group's `itemPopulationContext`
;;;                       makes a repetition of the group for each value and names it for the items
;;;                       below; a question's `initialExpression` is its answers.
;;;   Observation-based   a question with a `code`, under an `observationLinkPeriod` (its own, or
;;;                       the nearest above it), is answered by the subject's most recent
;;;                       Observation of one of those codes within the period, whose status is
;;;                       final, amended or corrected and whose value is of the item's type.
;;; Beside them: an item's `initial` values are its answers when nothing else answers it, and
;;; `calculatedExpression`s are computed over the response once it is populated (`%resource` is
;;; the response), until they no longer change it.
;;;
;;; What cannot be evaluated is said and passed over, as the guide asks ("log it and continue"):
;;; the Issues are the texts. A value that is not of its item's type answers nothing (an Issue); a
;;; resource answers a `reference` item, a Quantity a `decimal` or `integer` one, a code a
;;; `choice` whose options hold exactly one coding of that code.
;;;
;;; Variables is (hash name -> value): what an expression may read by name. A value is FHIR JSON
;;; (a launch context's resource, the form as `%questionnaire`), a list of it, or a Held:
;;;
;;; A Held is (held language raw json): what an expression answered, as its language gave it and
;;; as FHIR JSON. An expression of the SAME language reads the raw value — a datatype's JSON does
;;; not say its type, so a patient's name handed on as JSON would be read as nothing —; an
;;; expression of another language reads the JSON.

(require racket/contract racket/list racket/string racket/match racket/date
         "../expression.rkt" "../context.rkt" "../data-source.rkt" "../operation.rkt"
         "../kernel/extension-definition.rkt" "sdc/extensions.rkt" "sdc/codes.rkt")

(provide
 (contract-out
  ;; populate : Questionnaire -> (values QuestionnaireResponse (listof Issue-text))
  ;;   #:subject   a reference ("Patient/x") | #f
  ;;   #:launch    (hash name -> resource | (listof resource)): the launch contexts given; also a
  ;;               root variable by its name, and `sourceQueries` (the queries' results as a Bundle)
  ;;   #:now       "YYYY-MM-DD…": the day observation periods are counted back from (today)
  ;; over `current-data-source` (the subject's data) and `#:content` (definitions: the Libraries
  ;; and StructureMaps the form names; the data source when not given)
  [populate (->* (hash?)
                 (#:subject (or/c string? #f) #:launch hash? #:content (or/c data-source? #f) #:now (or/c string? #f))
                 (values hash? (listof string?)))]
  ;; calculate : Questionnaire QuestionnaireResponse -> (values QuestionnaireResponse (listof Issue-text))
  ;; a response as it stands with the form's calculated values computed over it (what a form
  ;; filler does as answers change): nothing else of it is touched
  [calculate (->* (hash? hash?)
                  (#:subject (or/c string? #f) #:launch hash? #:content (or/c data-source? #f))
                  (values hash? (listof string?)))]))

;; The extensions a form says these things with, by their definitions in the guide's package
;; (sdc/extensions.rkt, generated): no url or value key is written here.
(define launch-context ext:sdc-questionnaire-launchContext)
(define variable ext:variable)
(define population-context ext:sdc-questionnaire-itemPopulationContext)
(define initial-expression ext:sdc-questionnaire-initialExpression)
(define calculated-expression ext:sdc-questionnaire-calculatedExpression)
(define link-period ext:sdc-questionnaire-observationLinkPeriod)
(define unit ext:questionnaire-unit)
(define source-queries ext:sdc-questionnaire-sourceQueries)
(define source-map ext:sdc-questionnaire-sourceStructureMap)
(define library ext:cqf-library)

;; ---- reading a form ----------------------------------------------------------------------------------------
(define (listed j k) (let ([v (hash-ref j k '())]) (if (list? v) (filter hash? v) '())))
;; expressions : form-or-item ExtensionDefinition -> (listof Expression)
(define (expressions j def) (filter hash? (extension-values j def)))
(define (items-of j) (listed j 'item))
(define (repeats? item) (eq? (hash-ref item 'repeats #f) #t))

(struct held (language raw json))

;; held-values : Held -> (listof Held)   one for each value it holds; the raw values are told
;; apart only where there are as many of them as JSON values
(define (held-values h)
  (define raw (held-raw h))
  (define json (held-json h))
  (if (and (list? raw) (= (length raw) (length json)))
      (for/list ([r (in-list raw)] [j (in-list json)]) (held (held-language h) (list r) (list j)))
      (for/list ([j (in-list json)]) (held #f '() (list j)))))

;; for-language : Variables Language -> (hash name -> value)   the variables as an expression of
;; the language reads them
(define (for-language vars language)
  (for/hash ([(k v) (in-hash vars)])
    (values k (cond [(not (held? v)) v]
                    [(and language (equal? (held-language v) language)) (held-raw v)]
                    [else (held-json v)]))))

;; ---- values as answers -------------------------------------------------------------------------------------
(define (quantity? v) (and (hash? v) (real? (hash-ref v 'value #f)) (not (hash-has-key? v 'resourceType))))
(define (coding? v) (and (hash? v) (string? (hash-ref v 'code #f)) (not (hash-has-key? v 'value)) (not (hash-has-key? v 'resourceType))))
(define (date-text? s) (and (string? s) (regexp-match? #px"^[0-9]{4}(-[0-9]{2}(-[0-9]{2})?)?" s)))

;; option-codings : item -> (listof Coding)   the codings its answerOptions hold
(define (option-codings item)
  (filter hash? (map (lambda (o) (hash-ref o 'valueCoding #f)) (listed item 'answerOption))))

;; answer-of : item value -> (cons key value) | #f   a value as an answer to the item: its
;; `value[x]`, or #f when the value is not of the item's type
(define (answer-of item v)
  (define type (hash-ref item 'type #f))
  (define unit-coding (extension-value item unit))
  (define (same-unit? q) (or (not (hash? unit-coding)) (equal? (hash-ref unit-coding 'code #f) (or (hash-ref q 'code #f) (hash-ref q 'unit #f)))))
  (match type
    [(code:item-type "boolean") (and (boolean? v) (cons 'valueBoolean v))]
    [(code:item-type "decimal") (cond [(real? v) (cons 'valueDecimal v)]
                     [(and (quantity? v) (not (hash-ref v 'comparator #f)) (same-unit? v)) (cons 'valueDecimal (hash-ref v 'value))]
                     [else #f])]
    [(code:item-type "integer") (cond [(exact-integer? v) (cons 'valueInteger v)]
                     [(and (quantity? v) (not (hash-ref v 'comparator #f)) (same-unit? v)
                           (let ([n (hash-ref v 'value)]) (= n (round n))))
                      (cons 'valueInteger (inexact->exact (round (hash-ref v 'value))))]
                     [else #f])]
    [(code:item-type "date") (and (date-text? v) (cons 'valueDate (substring v 0 (min 10 (string-length v)))))]
    [(code:item-type "dateTime") (and (date-text? v) (cons 'valueDateTime v))]
    [(code:item-type "time") (and (string? v) (regexp-match? #px"^[0-9]{2}:[0-9]{2}" v) (cons 'valueTime v))]
    [(or (code:item-type "string") (code:item-type "text")) (cond [(string? v) (cons 'valueString v)]
                                [(real? v) (cons 'valueString (number->string v))]
                                [else #f])]
    [(code:item-type "url") (and (string? v) (cons 'valueUri v))]
    [(or (code:item-type "choice") (code:item-type "open-choice"))
     (cond [(coding? v) (cons 'valueCoding v)]
           ;; a CodeableConcept: its first coding
           [(and (hash? v) (pair? (listed v 'coding))) (cons 'valueCoding (car (listed v 'coding)))]
           [(string? v)
            (define hits (filter (lambda (c) (equal? (hash-ref c 'code #f) v)) (option-codings item)))
            (cond [(and (pair? hits) (null? (cdr hits))) (cons 'valueCoding (car hits))]
                  [(equal? type (code:item-type "open-choice")) (cons 'valueString v)]
                  [else #f])]
           [else #f])]
    [(code:item-type "quantity") (and (quantity? v) (cons 'valueQuantity v))]
    [(code:item-type "reference")
     (cond [(and (hash? v) (string? (hash-ref v 'resourceType #f)) (string? (hash-ref v 'id #f)))
            (cons 'valueReference (hasheq 'reference (format "~a/~a" (hash-ref v 'resourceType) (hash-ref v 'id))))]
           [(and (hash? v) (string? (hash-ref v 'reference #f))) (cons 'valueReference v)]
           [else #f])]
    [(code:item-type "attachment") (and (hash? v) (cons 'valueAttachment v))]
    [_ #f]))

;; ---- the response ------------------------------------------------------------------------------------------
;; response-item : item (listof answer) (listof response-item) -> response-item
(define (response-item item answers children)
  (let* ([r (hasheq 'linkId (hash-ref item 'linkId))]
         [r (if (string? (hash-ref item 'text #f)) (hash-set r 'text (hash-ref item 'text)) r)]
         [r (if (pair? answers) (hash-set r 'answer answers) r)]
         [r (if (pair? children) (hash-set r 'item children) r)])
    r))

;; ---- dates ----------------------------------------------------------------------------------------------------
;; days-before : "YYYY-MM-DD…" Duration -> "YYYY-MM-DD"   the day a period before a day (a year as
;; 365.25 days, a month as a twelfth of it: the period bounds a search, it dates nothing)
(define (days-before day duration)
  (define n (hash-ref duration 'value 0))
  (define days
    (* n (match (or (hash-ref duration 'code #f) (hash-ref duration 'unit #f))
           [(or "a" "year" "years") 365.25] [(or "mo" "month" "months") (/ 365.25 12)] [(or "wk" "week" "weeks") 7]
           [(or "d" "day" "days") 1] [(or "h" "hour" "hours") 1/24] [(or "min" "minute" "minutes") (/ 1 1440)] [_ 1])))
  (define m (regexp-match #px"^([0-9]{4})-([0-9]{2})-([0-9]{2})" day))
  (define start (find-seconds 0 0 12 (string->number (cadddr m)) (string->number (caddr m)) (string->number (cadr m)) #f))
  (define d (seconds->date (- start (inexact->exact (round (* days 86400)))) #f))
  (format "~a-~a-~a" (date-year d) (pad2 (date-month d)) (pad2 (date-day d))))
(define (pad2 n) (if (< n 10) (format "0~a" n) (number->string n)))
(define (today)
  (define d (seconds->date (current-seconds) #f))
  (format "~a-~a-~a" (date-year d) (pad2 (date-month d)) (pad2 (date-day d))))

;; ---- populate ----------------------------------------------------------------------------------------------
(define (populate q #:subject [subject #f] #:launch [launch (hash)] #:content [content #f] #:now [now #f])
  (fill q #f subject launch content now))

(define (calculate q response #:subject [subject #f] #:launch [launch (hash)] #:content [content #f])
  (fill q response
        (or subject (let ([s (hash-ref response 'subject #f)]) (and (hash? s) (hash-ref s 'reference #f))))
        launch content #f))

;; fill : form response|#f subject launch content now -> (values response issues)   a new response
;; populated and then calculated, or a given one calculated
(define (fill q given subject launch content now)
  (define data (current-data-source))
  (define issues '())
  (define (issue! fmt . args) (set! issues (cons (apply format fmt args) issues)))
  (define scope (scope-of q))
  (define day (or now (today)))

  ;; asked/held : Expression Variables focus -> Held   an expression's value; a failure is an
  ;; Issue and no value
  (define (asked/held e vars focus)
    (define language (expression-language e))
    (with-handlers ([exn:fail? (lambda (x) (issue! "~a: ~a" (or (hash-ref e 'expression #f) (hash-ref e 'reference #f) "an expression") (exn-message x))
                                 (held #f '() '()))])
      (define ctx (make-context #:subject subject #:data data #:content (or content data)
                                #:variables (for-language vars language) #:focus focus))
      (define p (prepare-expression e scope ctx))
      (define raw (run-expression p ctx))
      (held language raw (value-json p raw))))

  ;; asked : Expression Variables focus -> (listof jsexpr)   its value as FHIR JSON
  (define (asked e vars focus) (held-json (asked/held e vars focus)))

  ;; bound : Expression Variables focus -> value   what a variable holds: a search's answer as the
  ;; searchset Bundle it is
  (define (bound e vars focus)
    (define h (asked/held e vars focus))
    (if (equal? (expression-language e) "application/x-fhir-query")
        (searchset (held-json h) (asked-url e vars focus))
        h))

  ;; asked-url : Expression Variables focus -> String | #f   a search as it was asked
  (define (asked-url e vars focus)
    (with-handlers ([exn:fail? (lambda (_) #f)])
      (query-url e scope (make-context #:subject subject #:data data #:content (or content data)
                                       #:variables (for-language vars (expression-language e)) #:focus focus))))

  ;; with-variables : form-or-item Scope focus -> Scope   its `variable`s, in order, each seeing
  ;; the ones before it
  (define (with-variables j vars focus)
    (for/fold ([vars vars]) ([e (in-list (expressions j variable))])
      (if (string? (hash-ref e 'name #f))
          (hash-set vars (hash-ref e 'name) (bound e vars focus))
          vars)))

  ;; answers-from : item (listof value) -> (listof answer)
  (define (answers-from item values)
    (define converted
      (for/list ([v (in-list values)])
        (or (answer-of item v)
            (begin (issue! "item '~a' is of type ~a: a value that is not was not used" (hash-ref item 'linkId #f) (hash-ref item 'type #f)) #f))))
    (define answers (map (lambda (kv) (hasheq (car kv) (cdr kv))) (filter values-pair? converted)))
    (cond [(and (pair? answers) (pair? (cdr answers)) (not (repeats? item)))
           (issue! "item '~a' does not repeat and ~a values were found: none was used" (hash-ref item 'linkId #f) (length answers))
           '()]
          [else answers]))
  (define (values-pair? x) (pair? x))

  ;; observed : item period|#f -> (listof answer)   observation-based population of one question
  (define (observed item period)
    (define codes (listed item 'code))
    (cond
      [(or (not period) (null? codes) (repeats? item) (not subject)) '()]
      [else
       (define since (days-before day period))
       (define (coded? o)
         (for*/or ([c (in-list (listed (hash-ref o 'code (hasheq)) 'coding))] [want (in-list codes)])
           (and (equal? (hash-ref c 'code #f) (hash-ref want 'code #f)) (equal? (hash-ref c 'system #f) (hash-ref want 'system #f)))))
       (define (when-of o)
         (or (hash-ref o 'effectiveDateTime #f) (hash-ref (hash-ref o 'effectivePeriod (hasheq)) 'start #f)
             (hash-ref o 'effectiveInstant #f) (hash-ref o 'issued #f) ""))
       (define (value-of o)
         (for/first ([(k v) (in-hash o)] #:when (regexp-match? #rx"^value[A-Z]" (symbol->string k))) v))
       (define candidates
         (for/list ([o (in-list ((data-source-of-patient data) "Observation" (last (string-split subject "/"))))]
                    #:when (and (member (hash-ref o 'status #f)
                                         (list (code:observation-status "final") (code:observation-status "amended")
                                               (code:observation-status "corrected")))
                                (coded? o)
                                ;; an observation about something else than the subject (a fetus) is not the subject's
                                (not (hash-has-key? o 'focus))
                                (string>=? (when-of o) since)
                                (let ([v (value-of o)]) (and v (answer-of item v)))))
           o))
       (define latest (and (pair? candidates) (car (sort candidates string>? #:key when-of))))
       (if latest
           (let ([kv (answer-of item (value-of latest))]) (list (hasheq (car kv) (cdr kv))))
           '())]))

  ;; populated : item Scope period focus -> (listof response-item)   an item of the form as the
  ;; response's items for it: none when nothing answers it
  (define (populated item vars0 period0 focus)
    (define vars (with-variables item vars0 focus))
    (define period (or (extension-value item link-period) period0))
    (match (hash-ref item 'type #f)
      [(code:item-type "display") '()]
      [(code:item-type "group")
       (define context (let ([es (expressions item population-context)]) (and (pair? es) (car es))))
       (define bindings
         (cond [(not context) (list vars)]
               [else
                (define values (held-values (asked/held context vars focus)))
                (define name (hash-ref context 'name #f))
                (define each (map (lambda (v) (if (string? name) (hash-set vars name v) vars)) values))
                ;; a group that does not repeat takes the first value
                (if (and (pair? each) (not (repeats? item))) (list (car each)) each)]))
       (for*/list ([vars (in-list bindings)]
                   [children (in-value (append-map (lambda (i) (populated i vars period focus)) (items-of item)))]
                   #:when (pair? children))
         (response-item item '() children))]
      [_
       (define initial (let ([es (expressions item initial-expression)]) (and (pair? es) (car es))))
       (define answers
         (cond
           [initial (answers-from item (asked initial vars focus))]
           [(pair? (observed item period)) (observed item period)]
           [else
            ;; the form's own initial values
            (for/list ([i (in-list (listed item 'initial))] #:when (pair? (hash-keys i)))
              (for/hasheq ([(k v) (in-hash i)] #:when (regexp-match? #rx"^value[A-Z]" (symbol->string k))) (values k v)))]))
       (cond
         [(null? answers) '()]
         [else
          ;; the items of a question are under each answer to it
          (list (response-item item
                               (for/list ([a (in-list answers)])
                                 (define children (append-map (lambda (i) (populated i vars period focus)) (items-of item)))
                                 (if (pair? children) (hash-set a 'item children) a))
                               '()))])]))

  ;; calculated : form-items response-items Scope response -> response-items   the response's items
  ;; with every calculatedExpression of the form computed over the response as it stands
  (define (calculated qitems ritems vars0 response)
    (define known (map (lambda (qi) (hash-ref qi 'linkId #f)) qitems))
    (append
     ;; an item of the response that the form does not have stays as it is, after the form's
     (calculated-items qitems ritems vars0 response)
     (filter (lambda (ri) (not (member (hash-ref ri 'linkId #f) known))) ritems)))
  (define (calculated-items qitems ritems vars0 response)
    (append*
     (for/list ([qi (in-list qitems)])
       (define mine (filter (lambda (ri) (equal? (hash-ref ri 'linkId #f) (hash-ref qi 'linkId #f))) ritems))
       (define vars (with-variables qi vars0 response))
       (define e (let ([es (expressions qi calculated-expression)]) (and (pair? es) (car es))))
       (cond
         [(equal? (hash-ref qi 'type #f) (code:item-type "group"))
          (define groups (if (null? mine) (list (response-item qi '() '())) mine))
          (for*/list ([g (in-list groups)]
                      [children (in-value (calculated (items-of qi) (listed g 'item) vars response))]
                      #:when (or (pair? children) (memq g mine)))
            (if (pair? children) (hash-set g 'item children) (hash-remove g 'item)))]
         [e
          ;; the expression's value is the item's answer: none when it gives none; what the
          ;; response held stays only when the expression could not be evaluated
          (define h (asked/held e vars response))
          (cond [(not (held-language h)) mine]
                [else (let ([answers (answers-from qi (held-json h))])
                        (if (pair? answers) (list (response-item qi answers '())) '()))])]
         [else mine]))))

  (define base
    (let* ([r (hasheq 'resourceType "QuestionnaireResponse" 'status (code:questionnaire-answers-status "in-progress"))]
           [r (if (string? (hash-ref q 'url #f))
                  (hash-set r 'questionnaire (if (string? (hash-ref q 'version #f)) (format "~a|~a" (hash-ref q 'url) (hash-ref q 'version)) (hash-ref q 'url)))
                  r)]
           [r (if subject (hash-set r 'subject (hasheq 'reference subject)) r)])
      r))

  ;; the form itself, then the launch contexts it names and the caller gave
  (define launched
    (for/fold ([vars (hash "questionnaire" q)]) ([e (in-list (extensions-of q launch-context))])
      (define name (launch-name e))
      (cond [(and name (hash-has-key? launch name)) (hash-set vars name (hash-ref launch name))]
            [else vars])))

  ;; settled : response -> response   its calculated values computed over it, until they no
  ;; longer change it
  (define (settled start)
    (let loop ([response start] [rounds 5])
      (define again
        (let ([items (calculated (items-of q) (listed response 'item) (with-variables q launched response) response)])
          (if (pair? items) (hash-set response 'item items) (hash-remove response 'item))))
      (if (or (equal? again response) (zero? rounds)) again (loop again (sub1 rounds)))))

  (define response
    (cond
      [given (settled given)]
      [(extension-value q source-map) => (lambda (canonical) (or (mapped q canonical launch asked asked-url issue! content data) base))]
      [else
       ;; a root variable the caller gave by name (the operation's `context`: a search's result
       ;; passed in, where the server could not run the search) stands for the form's own
       (define root-names (filter string? (map (lambda (e) (hash-ref e 'name #f)) (expressions q variable))))
       (define vars
         (for/fold ([vars (with-variables q launched base)]) ([name (in-list root-names)] #:when (hash-has-key? launch name))
           (hash-set vars name (hash-ref launch name))))
       (define items (append-map (lambda (i) (populated i vars (extension-value q link-period) base))
                                 (items-of q)))
       (settled (if (pair? items) (hash-set base 'item items) base))]))
  (values response (reverse issues)))

;; scope-of : Questionnaire -> Scope   the Libraries its expressions are read in (`cqf-library`)
(define (scope-of q)
  (scope (filter string? (extension-values q library)) 'QuestionnaireResponse))

;; launch-name : launchContext extension -> String | #f   the code of its `name`
(define (launch-name e)
  (define name (part-value e launch-context "name"))
  (and (hash? name) (hash-ref name 'code #f)))

;; mapped : form map-canonical launch asked issue! content data -> response | #f
;; StructureMap-based population: the form's source queries answered (each a search, its
;; `{{…}}` parts read from the launch contexts), their answers as one Bundle given to the map
;; (StructureMap/$transform, found by reference: the mapping language is not named here)
(define (mapped q canonical launch asked asked-url issue! content data)
  (define queries
    (let* ([r (extension-value q source-queries)]
           [ref (and (hash? r) (hash-ref r 'reference #f))])
      (and (string? ref) (> (string-length ref) 1)
           (for/first ([c (in-list (listed q 'contained))] #:when (equal? (hash-ref c 'id #f) (substring ref 1))) c))))
  ;; the queries' results may be given with the call (the context named `sourceQueries`)
  (define given (let ([g (hash-ref launch "sourceQueries" #f)]) (and (hash? g) (equal? (hash-ref g 'resourceType #f) "Bundle") g)))
  (define answers
    (for/list ([entry (in-list (if (and queries (not given)) (listed queries 'entry) '()))])
      (define url (hash-ref (hash-ref entry 'request (hasheq)) 'url #f))
      (define e (hasheq 'language "application/x-fhir-query" 'expression (if (string? url) url "")))
      (define found (if (string? url) (asked e launch #f) '()))
      (hasheq 'resource (searchset found (and (string? url) (asked-url e launch #f))))))
  (define source (or given (hasheq 'resourceType "Bundle" 'type (code:bundle-type "batch-response") 'entry answers)))
  (with-handlers ([exn:fail? (lambda (x) (issue! "the form's map ~a: ~a" canonical (exn-message x)) #f)])
    (parameterize ([current-data-source (or content data)])
      (apply-operation "StructureMap/$transform" source #:source canonical))))

;; searchset : (listof resource) url|#f -> Bundle   what a search answered, as the Bundle a server
;; gives: its own link is the search as asked, from the server's root (`/Type?…`: there is no
;; server here to name; a published map tells its Bundles apart by `link.url.contains('/Condition?')`)
(define (searchset found url)
  (define bundle
    (hasheq 'resourceType "Bundle" 'type (code:bundle-type "searchset") 'total (length found)
            'entry (map (lambda (r) (hasheq 'resource r)) found)))
  (if url (hash-set bundle 'link (list (hasheq 'relation "self" 'url (string-append "/" url)))) bundle))

(module+ test
  (require rackunit)
  ;; a toy language stands for FHIRPath (the foundation depends on no language): `%name` reads a
  ;; variable, `%name.key` a key of it, `%resource.<linkId>` the first answer to an item
  (define (first-value answer) (for/first ([(k v) (in-hash answer)] #:when (regexp-match? #rx"^value" (symbol->string k))) v))
  (define (answers-in response link)
    (let walk ([j response])
      (append* (for/list ([i (in-list (listed j 'item))])
                 (append (if (equal? (hash-ref i 'linkId #f) link) (map first-value (listed i 'answer)) '())
                         (walk i)
                         (append-map walk (listed i 'answer)))))))
  (register-evaluator!
   '("text/fhirpath")
   (evaluator (lambda (language e sc ctx)
                (define text (hash-ref e 'expression))
                (lambda (ctx)
                  (match (string-split text ".")
                    [(list "%resource" link) (answers-in (context-focus ctx) link)]
                    [(list (regexp #rx"^%(.*)$" (list _ name))) (let ([v (hash-ref (context-variables ctx) name '())]) (if (list? v) v (list v)))]
                    [(list (regexp #rx"^%(.*)$" (list _ name)) key)
                     (define v (hash-ref (context-variables ctx) name '()))
                     (append* (for/list ([x (in-list (if (list? v) v (list v)))] #:when (hash-has-key? x (string->symbol key)))
                                (let ([y (hash-ref x (string->symbol key))]) (if (list? y) y (list y)))))]
                    [(list "sum" a b) (let ([x (answers-in (context-focus ctx) a)] [y (answers-in (context-focus ctx) b)])
                                        (if (and (pair? x) (pair? y)) (list (+ (car x) (car y))) '()))]
                    [_ (raise-user-error 'toy "no such expression: ~a" text)])))
              (lambda (v) (equal? v '(#t)))
              (lambda (v) v)))
  (define (fp text [name #f]) (let ([e (hasheq 'language "text/fhirpath" 'expression text)]) (if name (hash-set e 'name name) e)))
  (define (ext def e) (hasheq 'url (extension-definition-url def) 'valueExpression e))
  (define (item id type . more) (apply hash-set* (hasheq 'linkId id 'type type) more))
  (define launch-patient
    (hasheq 'url (extension-definition-url launch-context) 'extension (list (hasheq 'url "name" 'valueCoding (hasheq 'code "patient")) (hasheq 'url "type" 'valueCode "Patient"))))
  (define patient (hasheq 'resourceType "Patient" 'id "p1" 'birthDate "1980-02-03" 'gender "female"
                          'contact (list (hasheq 'name "Ann" 'phone "1") (hasheq 'name "Bo" 'phone "2"))))
  (define form
    (hasheq 'resourceType "Questionnaire" 'url "http://x/Questionnaire/q" 'version "1"
            'extension (list launch-patient (ext variable (fp "%patient.contact" "contacts")))
            'item (list (item "born" "date" 'extension (list (ext initial-expression (fp "%patient.birthDate"))))
                        (item "sex" "choice" 'extension (list (ext initial-expression (fp "%patient.gender")))
                              'answerOption (list (hasheq 'valueCoding (hasheq 'system "http://s" 'code "female")) (hasheq 'valueCoding (hasheq 'system "http://s" 'code "male"))))
                        (item "contacts" "group" 'repeats #t 'extension (list (ext population-context (fp "%contacts" "c")))
                              'item (list (item "name" "string" 'extension (list (ext initial-expression (fp "%c.name"))))
                                          (item "phone" "integer" 'extension (list (ext initial-expression (fp "%c.phone"))))))
                        (item "a" "integer" 'initial (list (hasheq 'valueInteger 2)))
                        (item "b" "integer" 'initial (list (hasheq 'valueInteger 3)))
                        (item "total" "integer" 'extension (list (ext calculated-expression (fp "sum.a.b"))))
                        (item "nothing" "string" 'extension (list (ext initial-expression (fp "%patient.nickname"))))
                        (item "note" "display"))))
  (define-values (response issues)
    (parameterize ([current-data-source (resources->data-source (list patient))])
      (populate form #:subject "Patient/p1" #:launch (hash "patient" patient))))
  (check-equal? (hash-ref response 'questionnaire) "http://x/Questionnaire/q|1")
  (check-equal? (hash-ref response 'subject) (hasheq 'reference "Patient/p1"))
  (check-equal? (map (lambda (i) (hash-ref i 'linkId)) (hash-ref response 'item)) '("born" "sex" "contacts" "contacts" "a" "b" "total"))
  (check-equal? (answers-in response "born") '("1980-02-03"))
  ;; a code answers a choice through the one option that has it
  (check-equal? (answers-in response "sex") (list (hasheq 'system "http://s" 'code "female")))
  ;; a repetition of the group for each value of its context; a value of another type is an Issue
  (check-equal? (answers-in response "name") '("Ann" "Bo"))
  (check-equal? (answers-in response "phone") '())
  (check-equal? (length (filter (lambda (i) (regexp-match? #rx"'phone' is of type integer" i)) issues)) 2)
  ;; a calculated value, over the response
  (check-equal? (answers-in response "total") '(5))
  ;; an expression that fails is said and passed over
  (define-values (r2 issues2)
    (parameterize ([current-data-source empty-data-source])
      (populate (hasheq 'resourceType "Questionnaire" 'item (list (item "x" "string" 'extension (list (ext initial-expression (fp "nonsense"))))
                                                                  (item "y" "string" 'initial (list (hasheq 'valueString "kept"))))))))
  (check-equal? (map (lambda (i) (hash-ref i 'linkId)) (hash-ref r2 'item)) '("y"))
  (check-regexp-match #rx"nonsense: .*no such expression" (car issues2))
  ;; observation-based: the most recent final Observation of the item's code within the period
  (define (obs id when value [status "final"])
    (hasheq 'resourceType "Observation" 'id id 'status status 'subject (hasheq 'reference "Patient/p1")
            'code (hasheq 'coding (list (hasheq 'system "http://loinc.org" 'code "29463-7")))
            'effectiveDateTime when 'valueQuantity (hasheq 'value value 'unit "kg" 'system "http://unitsofmeasure.org" 'code "kg")))
  (define weight-form
    (hasheq 'resourceType "Questionnaire"
            'extension (list (hasheq 'url (extension-definition-url link-period) 'valueDuration (hasheq 'value 1 'code "a")))
            'item (list (item "weight" "decimal" 'code (list (hasheq 'system "http://loinc.org" 'code "29463-7"))
                              'extension (list (hasheq 'url (extension-definition-url unit) 'valueCoding (hasheq 'system "http://unitsofmeasure.org" 'code "kg"))))
                        (item "uncoded" "decimal"))))
  (define (weights . observations)
    (parameterize ([current-data-source (resources->data-source (cons patient observations))])
      (define-values (r _i) (populate weight-form #:subject "Patient/p1" #:now "2024-06-01"))
      (answers-in r "weight")))
  (check-equal? (weights (obs "old" "2023-07-01" 70) (obs "new" "2024-05-01" 72) (obs "draft" "2024-05-20" 99 "preliminary")) '(72))
  (check-equal? (weights (obs "too-old" "2022-01-01" 70)) '())
  (check-equal? (days-before "2024-06-01" (hasheq 'value 7 'code "d")) "2024-05-25")
  ;; a value as an answer
  (check-equal? (answer-of (item "r" "reference") patient) (cons 'valueReference (hasheq 'reference "Patient/p1")))
  (check-equal? (answer-of (item "d" "date") "2024-01-02T10:00:00Z") (cons 'valueDate "2024-01-02"))
  (check-false (answer-of (item "n" "integer") "seven"))
  (check-equal? (answer-of (item "c" "choice") (hasheq 'coding (list (hasheq 'code "a")))) (cons 'valueCoding (hasheq 'code "a"))))
