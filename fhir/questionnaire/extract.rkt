#lang racket/base

;;; extract.rkt — resources made from a QuestionnaireResponse and the form it answers:
;;; `QuestionnaireResponse/$extract` as the Structured Data Capture guide defines it (SDC 4.0.0,
;;; "Form Data Extraction"). The guide has four mechanisms; a form uses one or several:
;;;
;;;   StructureMap-based   the form names a map (`targetStructureMap`): the response is given to
;;;                        `StructureMap/$transform`, and what the map makes IS the result
;;;   observation-based    a question with a `code`, marked `observationExtract` (on itself, on an
;;;                        ancestor, on the form, or on one of its codes), is an Observation for
;;;                        each answer (`observations`)
;;;   template-based       a contained resource is a template (`templateExtract` on the form or an
;;;                        item, `templateExtractBundle` on the form): its `templateExtractContext`
;;;                        and `templateExtractValue` expressions say what repeats, what is left
;;;                        out and what each value is (`templated`)
;;;   definition-based     `definitionExtract` starts a resource of a type or profile; an item's
;;;                        `definition` (`<canonical>#<element path>`) says where its answers go,
;;;                        `definitionExtractValue` a computed or fixed value (`defined`)
;;;
;;; What the three last make is one transaction Bundle: an entry for each resource, a create (POST)
;;; or, for a resource with an id, an update (PUT), with the `fullUrl` and conditions its extension
;;; states. Every extension is named by its definition in the catalogue generated from the guide's
;;; package (sdc/extensions.rkt); every expression is asked through the Expression seam
;;; (fhir/expression), with the QuestionnaireResponse as `%resource` and the ids `extractAllocateId`
;;; allocates as variables.
;;;
;;; A Finding (assemble.rkt's) is an error or a warning. Extraction goes on past a property that
;;; cannot be computed (the guide: "log the error and continue"); a result with an error finding
;;; is not returned.
;;;
;;; Decided where the guide is silent, each with a case in this module's tests:
;;;   - Observation.value[x] has no decimal, date, Coding or uri: a decimal with no unit is a
;;;     Quantity of that value, a date a dateTime, a Coding a CodeableConcept of it, a uri a
;;;     string; a reference or an attachment answer cannot be an Observation's value (a warning)
;;;   - a coded group is an Observation only when a child relates to it (`component`, `member`,
;;;     `derived`); with `independent`, a plain `true` or no child it is none
;;;   - an allocated id is `urn:uuid:<uuid>`: it is a Bundle entry's fullUrl
;;;
;;; Not done, named: updating an Observation the answer was populated from (every Observation is
;;; a create); a profile's fixed and pattern values in definition-based extraction, and its
;;; slices; `ifNoneMatch` … on a template Bundle's entries are the template's own.

(require racket/contract racket/list racket/match racket/string racket/lazy-require
         "../canonical.rkt" "../expression.rkt" "../context.rkt" "../operation.rkt"
         "../kernel/extension-definition.rkt" "sdc/extensions.rkt"
         (only-in "../sd/element-index.rkt" type-index child-elements element-index?)
         (only-in "assemble.rkt" finding finding? finding-severity finding-code finding-text))

(lazy-require [racket/random (crypto-random-bytes)])

(provide
 (contract-out
  ;; extract : QuestionnaireResponse Questionnaire -> (values resource | #f, (listof Finding))
  ;;   #:transform  (response map-canonical -> resource): how a StructureMap is run (the operation,
  ;;                unless given)
  ;;   #:resolve    (canonical -> StructureDefinition | #f): a profile `definitionExtract` names
  ;;   #:new-id     (-> string): a new `urn:uuid:…` (a test gives its own)
  [extract (->* (hash? hash?)
                (#:transform (-> hash? string? hash?) #:resolve (-> string? (or/c hash? #f)) #:new-id (-> string?))
                (values (or/c hash? #f) (listof finding?)))]
  [new-uuid (-> string?)]))

;; ---- the extensions, by definition --------------------------------------------------------------------
(define target-map ext:sdc-questionnaire-targetStructureMap)
(define observation-extract ext:sdc-questionnaire-observationExtract)
(define observation-category ext:sdc-questionnaire-observation-extract-category)
(define observation-entry ext:sdc-questionnaire-observationExtractEntry)
(define allocate-id ext:sdc-questionnaire-extractAllocateId)
(define is-subject ext:sdc-questionnaire-isSubject)
(define unit ext:questionnaire-unit)
(define template-extract ext:sdc-questionnaire-templateExtract)
(define template-bundle ext:sdc-questionnaire-templateExtractBundle)
(define template-context ext:sdc-questionnaire-templateExtractContext)
(define template-value ext:sdc-questionnaire-templateExtractValue)
(define definition-extract ext:sdc-questionnaire-definitionExtract)
(define definition-value ext:sdc-questionnaire-definitionExtractValue)

(define (is? e def) (equal? (hash-ref e 'url #f) (extension-definition-url def)))
(define (listed j key) (let ([v (hash-ref j key '())]) (if (list? v) v '())))

;; ---- ids -------------------------------------------------------------------------------------------------
;; new-uuid : -> "urn:uuid:<a version 4 uuid>"
(define (new-uuid)
  (define b (bytes->list (crypto-random-bytes 16)))
  (define (hex bs) (apply string-append (for/list ([x (in-list bs)]) (string-append (if (< x 16) "0" "") (number->string x 16)))))
  (define v (list-set (list-set b 6 (bitwise-ior #x40 (bitwise-and (list-ref b 6) #x0f))) 8 (bitwise-ior #x80 (bitwise-and (list-ref b 8) #x3f))))
  (format "urn:uuid:~a-~a-~a-~a-~a" (hex (take v 4)) (hex (take (drop v 4) 2)) (hex (take (drop v 6) 2)) (hex (take (drop v 8) 2)) (hex (drop v 10))))

;; ---- what one extraction holds ------------------------------------------------------------------------
;; A Run is the response, the form, how an id is made, how a profile is found, and the findings so far.
(struct run (response form new-id resolve [findings #:mutable]))
(define (note! r severity code fmt . args)
  (set-run-findings! r (cons (finding severity code (apply format fmt args)) (run-findings r))))

;; An Entry is (entry resource full-url conditions): a resource to write; `conditions` the request's
;; ifNoneMatch, ifModifiedSince, ifMatch, ifNoneExist where stated (a hasheq of them)
(struct entry (resource full-url conditions) #:transparent)

;; entry->json : Entry Run -> Bundle.entry   a create, or an update of the resource whose id it has
(define (entry->json e r)
  (define resource (entry-resource e))
  (define type (hash-ref resource 'resourceType "Resource"))
  (define id (hash-ref resource 'id #f))
  (hasheq 'fullUrl (or (entry-full-url e) ((run-new-id r)))
          'resource resource
          'request (for/fold ([q (hasheq 'method (if id "PUT" "POST") 'url (if id (string-append type "/" id) type))])
                             ([(k v) (in-hash (entry-conditions e))] #:when v)
                     (hash-set q k v))))

;; ---- expressions ------------------------------------------------------------------------------------------
;; asked : Run text focus variables -> (values (listof raw) (listof json)) | raises
;; a FHIRPath expression over a focus (a value an earlier expression gave, or the response), with
;; the response as %resource; each raw item beside its FHIR JSON
(define (asked r text focus vars)
  (define e (hasheq 'language "text/fhirpath" 'expression text))
  (define ctx (make-context #:variables (hash-set vars "resource" (run-response r)) #:focus focus))
  (define p (prepare-expression e no-scope ctx))
  (define raw (let ([v (run-expression p ctx)]) (if (list? v) v (list v))))
  (values raw (append* (for/list ([x (in-list raw)]) (value-json p (list x))))))

;; asked/noted : as `asked`, a failure noted (what it is for said) and answered as nothing
(define (asked/noted r text focus vars what)
  (with-handlers ([exn:fail? (lambda (x) (note! r 'error "processing" "~a: `~a`: ~a" what text (exn-message x)) (values '() '()))])
    (asked r text focus vars)))

;; one-text : Run text|#f focus vars what -> string | #f   an expression that gives one text
(define (one-text r text focus vars what)
  (and (string? text)
       (let-values ([(_raw json) (asked/noted r text focus vars what)])
         (match json
           [(list (? string? s)) s]
           ['() #f]
           [_ (note! r 'warning "processing" "~a: `~a` is not one text" what text) #f]))))

;; ---- the response beside the form -------------------------------------------------------------------------
;; A Place is a response item with the form item it answers and where it is in the response (the
;; FHIRPath that selects it: "item[0].item[2]").
(struct place (form-item item path) #:transparent)

;; places : (listof form-item) (listof response-item) path-prefix -> (listof Place)   the response's
;; items of a level that the form has, in the response's order
(define (places form-items items prefix)
  (for*/list ([(i n) (in-indexed items)]
              [f (in-value (findf (lambda (f) (equal? (hash-ref f 'linkId #f) (hash-ref i 'linkId #t))) form-items))]
              #:when f)
    (place f i (format "~aitem[~a]" prefix n))))

;; below : Place -> (listof Place)   the items under a response item: a group's, and those under
;; each answer of a question
(define (below p)
  (define f (place-form-item p))
  (define i (place-item p))
  (append (places (listed f 'item) (listed i 'item) (string-append (place-path p) "."))
          (append* (for/list ([(a n) (in-indexed (listed i 'answer))])
                     (places (listed f 'item) (listed a 'item) (format "~a.answer[~a]." (place-path p) n))))))

(define (answer-value a) (for/first ([(k v) (in-hash a)] #:when (regexp-match? #rx"^value" (symbol->string k))) (cons k v)))
(define (answers-of i) (filter values (map answer-value (listed i 'answer))))

;; allocated : holder vars Run -> vars   the ids a holder's `extractAllocateId` names, new ones
(define (allocated holder vars r)
  (for/fold ([vars vars]) ([name (in-list (filter string? (extension-values holder allocate-id)))])
    (hash-set vars name ((run-new-id r)))))

;; focus-at : Run Place -> raw   the response item of a place, as an expression's focus
(define (focus-at r p)
  (define-values (raw _json) (asked r (place-path p) (run-response r) (hash)))
  (if (pair? raw) (car raw) (place-item p)))

;; ---- StructureMap-based ----------------------------------------------------------------------------------
(define (default-transform response canonical)
  (apply-operation "StructureMap/$transform" response #:source canonical))

;; ---- observation-based ------------------------------------------------------------------------------------
;; observation-value : answer-value form-item Run -> (cons key json) | #f   an answer as an
;; Observation's value[x]
(define (observation-value v f r)
  (define u (extension-value f unit))
  (match v
    [(cons (or 'valueDecimal 'valueInteger) n)
     #:when (hash? u)
     (cons 'valueQuantity (for/fold ([q (hasheq 'value n)]) ([k (in-list '(unit system code))] [from (in-list '(display system code))])
                            (if (hash-ref u from #f) (hash-set q k (hash-ref u from)) q)))]
    [(cons 'valueDecimal n) (cons 'valueQuantity (hasheq 'value n))]
    [(cons 'valueCoding c) (cons 'valueCodeableConcept (hasheq 'coding (list c)))]
    [(cons 'valueDate d) (cons 'valueDateTime d)]
    [(cons 'valueUri u) (cons 'valueString u)]
    [(cons (or 'valueReference 'valueAttachment) _)
     (note! r 'warning "not-supported" "item ~a: a ~a answer cannot be an Observation's value" (hash-ref f 'linkId "?")
            (substring (symbol->string (car v)) 5))
     #f]
    [_ v]))

;; extracted-codes : form-item flag -> (listof Coding)   the codes an Observation of the item gets:
;; those marked on the code itself when any is; else, when the item is marked, all but those marked
;; off — each without the mark
(define (extracted-codes f flag)
  (define codes (listed f 'code))
  (define (mark c) (let ([e (extensions-of c observation-extract)]) (if (pair? e) (extension-value c observation-extract) 'unsaid)))
  (define (plain c)
    (define rest (filter (lambda (e) (not (is? e observation-extract))) (listed c 'extension)))
    (if (null? rest) (hash-remove c 'extension) (hash-set c 'extension rest)))
  (define on (filter (lambda (c) (eq? (mark c) #t)) codes))
  (map plain (cond [(pair? on) on]
                   [flag (filter (lambda (c) (not (eq? (mark c) #f))) codes)]
                   [else '()])))

;; flag-of : holder inherited -> #f | #t | relationship-code   `observationExtract` as it stands
;; on a holder, else as inherited
(define (flag-of holder inherited)
  (if (pair? (extensions-of holder observation-extract))
      (let ([v (extension-value holder observation-extract)]) (if (string? v) v (and v #t)))
      inherited))
(define (categories-of holder inherited)
  (define own (extension-values holder observation-category))
  (if (pair? own) own inherited))

;; observation : Run codes categories subject -> Observation   what every extracted Observation
;; says, from the response
(define (observation r codes categories subject)
  (define q (run-response r))
  (define authored (hash-ref q 'authored #f))
  (define (given o key value) (if value (hash-set o key value) o))
  (let* ([o (hasheq 'resourceType "Observation" 'status "final" 'code (hasheq 'coding codes))]
         [o (given o 'category (and (pair? categories) categories))]
         [o (given o 'basedOn (let ([b (listed q 'basedOn)]) (and (pair? b) b)))]
         [o (given o 'partOf (let ([b (listed q 'partOf)]) (and (pair? b) b)))]
         [o (given o 'subject (or subject (hash-ref q 'subject #f)))]
         [o (given o 'encounter (hash-ref q 'encounter #f))]
         [o (given o 'effectiveDateTime authored)]
         ;; `issued` is an instant: the authored time when it is one
         [o (given o 'issued (and (string? authored) (regexp-match? #rx"T.*(Z|[+-][0-9][0-9]:[0-9][0-9])$" authored) authored))]
         [o (given o 'performer (let ([a (hash-ref q 'author #f)]) (and a (list a))))]
         [o (given o 'derivedFrom (let ([id (hash-ref q 'id #f)]) (and id (list (hasheq 'reference (string-append "QuestionnaireResponse/" id))))))])
    o))

;; observations : Run -> (listof Entry)
(define (observations r)
  (define form (run-form r))
  ;; walk : places flag categories subject parent vars -> (values entries components members)
  ;;   parent : the fullUrl of the Observation of the nearest coded group above, or #f
  (define (walk ps flag categories subject parent vars)
    ;; the subject of a group's observations may be one of its own answers (`isSubject`)
    (define subject*
      (or (for/first ([p (in-list ps)]
                      #:when (eq? (extension-value (place-form-item p) is-subject) #t)
                      [v (in-value (answers-of (place-item p)))]
                      #:when (and (pair? v) (eq? (car (car v)) 'valueReference)))
            (cdr (car v)))
          subject))
    (for/fold ([entries '()] [components '()] [members '()]) ([p (in-list ps)])
      (define f (place-form-item p))
      (define flag* (flag-of f flag))
      (define categories* (categories-of f categories))
      (define vars* (allocated f vars r))
      (define codes (extracted-codes f flag*))
      (define-values (es cs ms)
        (cond
          [(equal? (hash-ref f 'type #f) "group")
           (define url (and (pair? codes) (group-url f p vars* r)))
           (define-values (es cs ms) (walk (below p) flag* categories* subject* (or url parent) vars*))
           (cond
             [(and url (or (pair? cs) (pair? ms) (for/or ([e (in-list es)]) (derived-from? e url))))
              (define o (let* ([o (observation r codes categories* subject*)]
                               [o (if (pair? cs) (hash-set o 'component cs) o)]
                               [o (if (pair? ms) (hash-set o 'hasMember (for/list ([m (in-list ms)]) (hasheq 'reference m))) o)])
                          o))
              (values (cons (entry o url (hasheq)) es) '() (if (equal? flag* "member") (list url) '()))]
             [url (values es '() '())]
             [else (values es cs ms)])]
          [(pair? codes)
           (define made
             (for*/list ([v (in-list (answers-of (place-item p)))]
                         [value (in-value (observation-value v f r))]
                         #:when value)
               value))
           (cond
             [(and parent (equal? flag* "component"))
              (values '() (for/list ([v (in-list made)]) (hasheq 'code (hasheq 'coding codes) (car v) (cdr v))) '())]
             [else
              (define stated (entry-stated f p vars* r))
              (define es
                (for/list ([v (in-list made)] [n (in-naturals)])
                  (define o (let* ([o (hash-set (observation r codes categories* subject*) (car v) (cdr v))]
                                   [o (if (and parent (equal? flag* "derived"))
                                          (hash-set o 'derivedFrom (append (listed o 'derivedFrom) (list (hasheq 'reference parent))))
                                          o)]
                                   [o (if (hash-ref stated 'id #f) (hash-set o 'id (hash-ref stated 'id)) o)])
                              o))
                  ;; a stated fullUrl is the first answer's: a second Observation needs its own
                  (entry o (or (and (zero? n) (hash-ref stated 'fullUrl #f)) ((run-new-id r))) (hash-ref stated 'conditions))))
              (values es '() (if (and parent (equal? flag* "member")) (map entry-full-url es) '()))])]
          [else (walk (below p) flag* categories* subject* parent vars*)]))
      (values (append entries es) (append components cs) (append members ms))))
  (define (derived-from? e url)
    (for/or ([d (in-list (listed (entry-resource e) 'derivedFrom))]) (equal? (hash-ref d 'reference #f) url)))
  (define (group-url f p vars r) (or (hash-ref (entry-stated f p vars r) 'fullUrl #f) ((run-new-id r))))
  ;; entry-stated : what an item's `observationExtractEntry` states, its expressions asked
  (define (entry-stated f p vars r)
    (define e (let ([es (extensions-of f observation-entry)]) (and (pair? es) (car es))))
    (define (part name) (and e (one-text r (part-value e observation-entry name) (focus-at r p) vars (format "item ~a: ~a" (hash-ref f 'linkId "?") name))))
    (hasheq 'fullUrl (part "fullUrl") 'id (part "resourceId")
            'conditions (hasheq 'ifNoneMatch (part "ifNoneMatch") 'ifModifiedSince (part "ifModifiedSince")
                                'ifMatch (part "ifMatch") 'ifNoneExist (part "ifNoneExist"))))
  (define-values (entries _components _members)
    (walk (places (listed form 'item) (listed (run-response r) 'item) "")
          (flag-of form #f) (categories-of form '()) #f #f (allocated form (hash) r)))
  entries)

;; ---- template-based -----------------------------------------------------------------------------------------
(define (template-expression e def)
  (define v (extension-value (hasheq 'extension (list e)) def))
  (cond [(string? v) (cons v #f)]
        [(hash? v) (cons (hash-ref v 'expression "") (hash-ref v 'name #f))]
        [else (cons "" #f)]))
(define (own-extension node def) (let ([es (if (hash? node) (extensions-of node def) '())]) (and (pair? es) (car es))))
(define (without-extension node def)
  (define rest (filter (lambda (e) (not (is? e def))) (listed node 'extension)))
  (if (null? rest) (hash-remove node 'extension) (hash-set node 'extension rest)))

;; filled : Run template-json focus vars -> (listof json)   a template's value as the values it
;; becomes: none when its context or value expression gives nothing, one for each result
(define (filled r node focus vars)
  (cond
    [(list? node) (list (append* (for/list ([x (in-list node)]) (filled r x focus vars))))]
    [(not (hash? node)) (list node)]
    [(own-extension node template-context)
     => (lambda (e)
          (match-define (cons text name) (template-expression e template-context))
          (define-values (raw _json) (asked/noted r text focus vars "a template's context"))
          (define rest (without-extension node template-context))
          (append* (for/list ([x (in-list raw)]) (filled r rest x (if name (hash-set vars name x) vars)))))]
    [(own-extension node template-value)
     => (lambda (e)
          (define-values (_raw json) (asked/noted r (car (template-expression e template-value)) focus vars "a template's value"))
          json)]
    [else
     (define out
       (for/fold ([out (hasheq)]) ([(k v) (in-hash node)])
         (define name (symbol->string k))
         (cond
           ;; a primitive's own extensions: handled with the primitive (or here, when it stands alone)
           [(char=? (string-ref name 0) #\_)
            (define base (string->symbol (substring name 1)))
            (define-values (values* sibling) (primitive-filled r (hash-ref node base 'none) v focus vars))
            (let* ([out (if (eq? values* 'none) out (hash-set out base values*))]
                   [out (if sibling (hash-set out k sibling) out)])
              out)]
           [(hash-has-key? node (string->symbol (string-append "_" name))) out]      ; with its sibling, above
           [(list? v)
            (define items (append* (for/list ([x (in-list v)]) (filled r x focus vars))))
            (if (null? items) out (hash-set out k items))]
           [(hash? v)
            (match (filled r v focus vars)
              ['() out]
              [(list one) (hash-set out k one)]
              [(cons one _) (note! r 'warning "processing" "a template's `~a` holds one value and its expression gave several: the first is kept" k)
                            (hash-set out k one)])]
           [else (hash-set out k v)])))
     ;; an object every one of whose parts was left out is left out with them
     (if (and (zero? (hash-count out)) (positive? (hash-count node))) '() (list out))]))

;; primitive-filled : Run value|'none sibling focus vars -> (values value|'none sibling|#f)
;; a primitive with its own extensions (`_name`): where those hold a value expression, the value
;; is what it gives (nothing: the primitive is left out); a list is filled entry by entry
(define (primitive-filled r value sibling focus vars)
  (define (one v s)                       ; -> (values (listof value) sibling|#f)
    (define e (own-extension s template-value))
    (cond
      [e
       (define-values (_raw json) (asked/noted r (car (template-expression e template-value)) focus vars "a template's value"))
       (define rest (without-extension s template-value))
       (values json (and (positive? (hash-count rest)) rest))]
      [else (values (if (eq? v 'none) '() (list v)) (and (hash? s) s))]))
  (cond
    [(list? sibling)
     (define values-in (if (list? value) value '()))
     (define-values (vs ss)
       (for/fold ([vs '()] [ss '()]) ([s (in-list sibling)] [n (in-naturals)])
         (define v (if (< n (length values-in)) (let ([x (list-ref values-in n)]) (if (eq? x 'null) 'none x)) 'none))
         (define-values (got rest) (if (hash? s) (one v s) (values (if (eq? v 'none) '() (list v)) #f)))
         (values (append vs got) (append ss (for/list ([_ (in-list got)]) (or rest 'null))))))
     (values (if (null? vs) 'none vs) (and (for/or ([s (in-list ss)]) (hash? s)) ss))]
    [(hash? sibling)
     (define-values (got rest) (one value sibling))
     (values (if (null? got) 'none (car got)) (and (pair? got) rest))]
    [else (values value #f)]))

;; contained-at : form reference -> resource | #f   the contained resource a `#id` reference names
(define (contained-at form ref)
  (define id (and (hash? ref) (let ([s (hash-ref ref 'reference #f)]) (and (string? s) (> (string-length s) 1) (char=? (string-ref s 0) #\#) (substring s 1)))))
  (and id (for/first ([c (in-list (listed form 'contained))] #:when (equal? (hash-ref c 'id #f) id)) c)))

;; templated : Run -> (listof Entry)   a resource for each `templateExtract`: the form's, over the
;; response; an item's, over each of its response items
(define (templated r)
  (define form (run-form r))
  (define (entries-of holder focus vars what)
    (append*
     (for/list ([e (in-list (extensions-of holder template-extract))])
       (define template (contained-at form (part-value e template-extract "template")))
       (cond
         [(not template) (note! r 'error "not-found" "~a: its template is not contained in the form" what) '()]
         [else
          (define (part name) (one-text r (part-value e template-extract name) focus vars (format "~a: ~a" what name)))
          (for/list ([made (in-list (filled r (hash-remove template 'id) focus vars))] #:when (hash? made))
            (define id (part "resourceId"))
            (entry (if id (hash-set made 'id id) made) (part "fullUrl")
                   (hasheq 'ifNoneMatch (part "ifNoneMatch") 'ifModifiedSince (part "ifModifiedSince")
                           'ifMatch (part "ifMatch") 'ifNoneExist (part "ifNoneExist"))))]))))
  (define (walk ps vars)
    (append*
     (for/list ([p (in-list ps)])
       (define f (place-form-item p))
       (define vars* (allocated f vars r))
       (append (if (pair? (extensions-of f template-extract))
                   (entries-of f (focus-at r p) vars* (format "item ~a" (hash-ref f 'linkId "?")))
                   '())
               (walk (below p) vars*)))))
  (define vars (allocated form (hash) r))
  (append (entries-of form (run-response r) vars "the form")
          (walk (places (listed form 'item) (listed (run-response r) 'item) "") vars)))

;; template-bundle-of : Run -> Bundle | #f   the form's one template Bundle, filled
(define (template-bundle-of r)
  (define form (run-form r))
  (define ref (extension-value form template-bundle))
  (and ref
       (let ([template (contained-at form ref)])
         (cond
           [(not template) (note! r 'error "not-found" "the form's template Bundle is not contained in it") #f]
           [else (match (filled r (hash-remove template 'id) (run-response r) (allocated form (hash) r))
                   [(cons (? hash? b) _) b]
                   [_ #f])]))))

;; ---- definition-based -------------------------------------------------------------------------------------
;; A Building is a resource being made: (building canonical type root) — `root` a mutable hash.
;; A Chain is the elements an item created on the way to its own, innermost first: each
;; (cons path node), path the element's ("Patient.name"), node its mutable hash.
(struct building (canonical type root))

(define core-prefix "http://hl7.org/fhir/StructureDefinition/")
;; resource-type-of : Run canonical -> string | #f   the type a canonical defines or profiles
(define (resource-type-of r canonical)
  (define url (canonical-url canonical))
  (define profile ((run-resolve r) canonical))
  (cond [(and profile (string? (hash-ref profile 'type #f))) (hash-ref profile 'type)]
        [(and (string-prefix? url core-prefix) (type-index (substring url (string-length core-prefix))))
         (substring url (string-length core-prefix))]
        [else #f]))

;; An Element is (element key repeats? types index path): how one step of a path is written —
;; its JSON key, whether it is a list, the type codes it may take, and where its children are
;; (an element index and the path they are under)
(struct element (key repeats? types index path))

;; step-element : element-index path step answer-key [value] -> Element | #f   a step under a path:
;; a child by its name, a choice by its member's key (`valueQuantity`), by `value[x]` or by its bare
;; name (`effective`, as the guide's own example writes it: the answer, else the value's shape, says
;; which member) or by `value[x]:valueQuantity`
(define (step-element index path step answer-key [value #f])
  (define children (child-elements index path))
  (define (named e) (last (string-split (hash-ref e 'path "") ".")))
  (define (types-of e) (for/list ([t (in-list (listed e 'type))]) (hash-ref t 'code "")))
  (define (made e key types)
    (define type (and (pair? types) (car types)))
    (define below (and type (not (member type '("BackboneElement" "Element"))) (type-index type)))
    (element (string->symbol key) (not (member (hash-ref e 'max "1") '("0" "1")))
             types (or below index) (if below type (hash-ref e 'path path))))
  (define (capital s) (string-append (string-upcase (substring s 0 1)) (substring s 1)))
  (define sliced (regexp-match #rx"^(.*)\\[x\\]:(.+)$" step))
  (or
   ;; a plain child
   (and (not (regexp-match? #rx"\\[x\\]$" step))
        (for/first ([e (in-list children)] #:when (equal? (named e) step)) (made e step (types-of e))))
   ;; value[x]:valueQuantity
   (and sliced
        (for/first ([e (in-list children)] #:when (equal? (named e) (string-append (cadr sliced) "[x]")))
          (define type (for/first ([t (in-list (types-of e))] #:when (equal? (string-append (cadr sliced) (capital t)) (caddr sliced))) t))
          (made e (caddr sliced) (if type (list type) (types-of e)))))
   ;; value[x], or the choice's bare name: the member the answer is, else the one the value reads as
   (let ([base (if (regexp-match? #rx"\\[x\\]$" step) (substring step 0 (- (string-length step) 3)) step)])
     (for/first ([e (in-list children)] #:when (equal? (named e) (string-append base "[x]")))
       (define type (or (and answer-key
                             (for/first ([t (in-list (types-of e))]
                                         #:when (equal? (string-append "value" (capital t)) (symbol->string answer-key)))
                               t))
                        (member-read-as value (types-of e))
                        (car (append (types-of e) (list "string")))))
       (made e (string-append base (capital type)) (list type))))
   ;; valueQuantity
   (for/first ([e (in-list children)]
               #:when (regexp-match? #rx"\\[x\\]$" (named e))
               [base (in-value (let ([n (named e)]) (substring n 0 (- (string-length n) 3))))]
               #:when (string-prefix? step base)
               [type (in-value (for/first ([t (in-list (types-of e))] #:when (equal? (string-append base (capital t)) step)) t))]
               #:when type)
     (made e step (list type)))))

;; member-read-as : json|#f (listof type-name) -> type-name | #f   the first of a choice's types a
;; value reads as, by its JSON alone (an expression's value arrives as JSON: a date and time is a
;; dateTime where the choice takes one, an object with a `reference` a Reference …); #f when none does
(define (member-read-as v types)
  (define (text-like rx) (and (string? v) (regexp-match? rx v)))
  (define (has . keys) (and (hash? v) (for/or ([k (in-list keys)]) (hash-has-key? v k))))
  (define (reads-as? t)
    (case t
      [("boolean") (boolean? v)]
      [("integer" "positiveInt" "unsignedInt") (exact-integer? v)]
      [("decimal") (real? v)]
      [("dateTime") (text-like #px"^[0-9]{4}(-[0-9]{2}(-[0-9]{2}(T[0-9]{2}:[0-9]{2}.*)?)?)?$")]
      [("instant") (text-like #px"^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}.*(Z|[+-][0-9]{2}:[0-9]{2})$")]
      [("date") (text-like #px"^[0-9]{4}(-[0-9]{2}(-[0-9]{2})?)?$")]
      [("time") (text-like #px"^[0-9]{2}:[0-9]{2}(:[0-9]{2}.*)?$")]
      [("Quantity" "Age" "Duration" "Count" "Distance" "SimpleQuantity") (and (has 'value) (not (has 'coding 'reference)))]
      [("CodeableConcept") (has 'coding 'text)]
      [("Coding") (and (has 'code) (not (has 'value)))]
      [("Reference") (has 'reference)]
      [("Period") (has 'start 'end)]
      [("Range") (has 'low 'high)]
      [("Ratio") (has 'numerator 'denominator)]
      [("Attachment") (has 'contentType 'data 'url)]
      [else #f]))
  (and v
       (or (for/first ([t (in-list types)] #:when (reads-as? t)) t)
           (and (string? v) (for/first ([t (in-list types)] #:when (member t '("string" "markdown" "uri" "code"))) t)))))

;; converted : json answer-key|#f type -> json   a value as an element of a type takes it
(define (converted v key type)
  (define coding? (and (hash? v) (hash-ref v 'code #f) (not (hash-has-key? v 'value)) (not (hash-has-key? v 'coding))))
  (match type
    ["code" (if coding? (hash-ref v 'code) v)]
    ["CodeableConcept" (cond [coding? (hasheq 'coding (list v))] [(string? v) (hasheq 'text v)] [else v])]
    [(or "Quantity" "SimpleQuantity" "Age" "Duration") (if (number? v) (hasheq 'value v) v)]
    ["Reference" (if (string? v) (hasheq 'reference v) v)]
    ["date" (if (and (string? v) (> (string-length v) 10) (eq? key 'valueDateTime)) (substring v 0 10) v)]
    [(or "string" "markdown") (if coding? (or (hash-ref v 'display #f) (hash-ref v 'code)) v)]
    [_ v]))

;; write! : Run Building chain definition-path values answer-key what -> chain   the values put at
;; a path of a resource being made; answers the chain of the elements made on the way (for the
;; item's children and its own computed values)
(define (write! r b chain path values key what)
  (define steps (let ([all (string-split path ".")]) (if (and (pair? all) (equal? (car all) (building-type b))) (cdr all) all)))
  (define type (building-type b))
  (define root-index (type-index type))
  (cond
    [(not root-index) (note! r 'error "not-found" "~a: the definition of ~a is not at hand" what type) chain]
    [else
     (let loop ([steps steps] [node (building-root b)] [index root-index] [at type] [here type] [chain chain])
       (cond
         [(null? steps) chain]
         [else
          (define e (step-element index at (car steps) key (and (pair? values) (car values))))
          (define path-here (string-append here "." (car steps)))
          (cond
            [(not e) (note! r 'error "not-found" "~a: ~a has no element `~a`" what at (car steps)) chain]
            [(null? (cdr steps))
             ;; the last step: a complex element with no value to set is made (a group's element);
             ;; else the values are set
             (cond
               [(null? values)
                (define made (existing-or-new! node e chain path-here))
                (if (assoc path-here chain) chain (cons (cons path-here made) chain))]
               [else
                (define vs (for/list ([v (in-list values)]) (converted v key (if (pair? (element-types e)) (car (element-types e)) #f))))
                (cond
                  [(element-repeats? e) (hash-set! node (element-key e) (append (let ([old (hash-ref node (element-key e) '())]) (if (list? old) old '())) vs))]
                  [else
                   (when (pair? (cdr vs))
                     (note! r 'error "invalid" "~a: ~a holds one value and ~a are given" what path (length vs)))
                   (hash-set! node (element-key e) (car vs))])
                chain])]
            [else
             (define next (existing-or-new! node e chain path-here))
             (loop (cdr steps) next (element-index e) (element-path e) path-here
                   (if (assoc path-here chain) chain (cons (cons path-here next) chain)))])]))]))

;; existing-or-new! : node Element chain path -> node   the element an earlier step of this item
;; (or of an item above it) made at the path, else a new one: a further entry of a list, or the
;; one value of a single element
(define (existing-or-new! node e chain path)
  (cond
    [(assoc path chain) => cdr]
    [(element-repeats? e)
     (define made (make-hasheq))
     (hash-set! node (element-key e) (append (let ([old (hash-ref node (element-key e) '())]) (if (list? old) old '())) (list made)))
     made]
    [(hash? (hash-ref node (element-key e) #f)) (hash-ref node (element-key e))]
    [else (define made (make-hasheq)) (hash-set! node (element-key e) made) made]))

;; frozen : mutable json -> json
(define (frozen j)
  (cond [(hash? j) (for/hasheq ([(k v) (in-hash j)]) (values k (frozen v)))]
        [(list? j) (map frozen j)]
        [else j]))

;; split-definition : "canonical#Element.path" -> (cons canonical path) | #f
(define (split-definition s)
  (define m (and (string? s) (regexp-match #rx"^([^#]+)#(.+)$" s)))
  (and m (cons (cadr m) (caddr m))))

;; defined : Run -> (listof Entry)
(define (defined r)
  (define form (run-form r))
  (define out '())                       ; the entries, newest first
  ;; started : holder focus vars active what -> (values active (listof finish))   the resources a
  ;; holder's `definitionExtract` starts: each in `active` under its canonical, with its chain
  (define (started holder focus vars active what)
    (for/fold ([active active] [finishers '()]) ([e (in-list (extensions-of holder definition-extract))])
      (define canonical (part-value e definition-extract "definition"))
      (define type (and (string? canonical) (resource-type-of r canonical)))
      (cond
        [(not type) (note! r 'error "not-found" "~a: the definition ~a is not at hand" what canonical) (values active finishers)]
        [else
         (define root (make-hasheq (list (cons 'resourceType type))))
         (unless (string-prefix? (canonical-url canonical) core-prefix)
           (hash-set! root 'meta (hasheq 'profile (list canonical))))
         (define b (building (canonical-url canonical) type root))
         (define (part name) (one-text r (part-value e definition-extract name) focus vars (format "~a: ~a" what name)))
         (define (finish!)
           (define resource (frozen root))
           ;; a resource nothing was put into is not extracted
           (when (> (hash-count (hash-remove (hash-remove resource 'resourceType) 'meta)) 0)
             (set! out (cons (entry resource (part "fullUrl")
                                    (hasheq 'ifNoneMatch (part "ifNoneMatch") 'ifModifiedSince (part "ifModifiedSince")
                                            'ifMatch (part "ifMatch") 'ifNoneExist (part "ifNoneExist")))
                             out))))
         (values (hash-set active (canonical-url canonical) (cons b '())) (cons finish! finishers))])))
  ;; computed! : holder focus vars active chains what -> void   a holder's `definitionExtractValue`s
  (define (computed! holder focus vars active what)
    (for ([e (in-list (extensions-of holder definition-value))])
      (define d (split-definition (part-value e definition-value "definition")))
      (define target (and d (hash-ref active (canonical-url (car d)) #f)))
      (define expression (part-value e definition-value "expression"))
      (define fixed (for/first ([p (in-list (listed e 'extension))] #:when (equal? (hash-ref p 'url #f) "fixed-value")) (answer-value p)))
      (cond
        [(not d) (note! r 'error "invalid" "~a: a definitionExtractValue names no element" what)]
        [(not target) (note! r 'warning "not-found" "~a: no resource of ~a is being extracted here" what (car d))]
        [else
         (define values
           (cond [fixed (list (cdr fixed))]
                 [(hash? expression)
                  (let-values ([(_raw json) (asked/noted r (hash-ref expression 'expression "") focus vars (format "~a: a value for ~a" what (cdr d)))]) json)]
                 [else '()]))
         (when (pair? values) (write! r (car target) (cdr target) (cdr d) values (and fixed (car fixed)) what))])))
  (define (walk ps vars active)
    (for ([p (in-list ps)])
      (define f (place-form-item p))
      (define i (place-item p))
      (define what (format "item ~a" (hash-ref f 'linkId "?")))
      (define vars* (allocated f vars r))
      (define focus (focus-at r p))
      (define-values (active* finishers) (started f focus vars* active what))
      ;; the item's own definition: its answers at its element, or (a group) the element itself
      (define d (split-definition (hash-ref f 'definition #f)))
      (define target (and d (hash-ref active* (canonical-url (car d)) #f)))
      (define vs (answers-of i))
      (define active**
        (cond
          [(not target) active*]
          [(and (null? vs) (null? (listed i 'item))) active*]
          [else
           (define chain (write! r (car target) (cdr target) (cdr d) (map cdr vs) (and (pair? vs) (car (car vs))) what))
           (hash-set active* (canonical-url (car d)) (cons (car target) chain))]))
      (computed! f focus vars* active** what)
      (walk (below p) vars* active**)
      (for ([finish! (in-list (reverse finishers))]) (finish!))))
  (define vars (allocated form (hash) r))
  (define-values (active finishers) (started form (run-response r) vars (hash) "the form"))
  (computed! form (run-response r) vars active "the form")
  (walk (places (listed form 'item) (listed (run-response r) 'item) "") vars active)
  (for ([finish! (in-list (reverse finishers))]) (finish!))
  (reverse out))

;; ---- the whole extraction -----------------------------------------------------------------------------------
(define (extract response form
                 #:transform [transform default-transform]
                 #:resolve [resolve (lambda (_) #f)]
                 #:new-id [new-id new-uuid])
  (define r (run response form new-id resolve '()))
  (define map-url (let ([m (extension-value form target-map)]) (and (string? m) m)))
  (define result
    (cond
      [map-url
       (with-handlers ([exn:fail? (lambda (x) (note! r 'error "processing" "the form's map ~a: ~a" map-url (exn-message x)) #f)])
         (transform response map-url))]
      [(extension-value form template-bundle) (template-bundle-of r)]
      [else
       (define entries (append (templated r) (defined r) (observations r)))
       (hasheq 'resourceType "Bundle" 'type "transaction" 'entry (for/list ([e (in-list entries)]) (entry->json e r)))]))
  (define findings (remove-duplicates (reverse (run-findings r))))   ; said once, however many values met it
  (values (and result (not (for/or ([f (in-list findings)]) (eq? (finding-severity f) 'error))) result) findings))

(module+ test
  (require rackunit)
  ;; a toy language stands for FHIRPath (the foundation depends on no language):
  ;;   item[n]…            the response item at that place (as its JSON)
  ;;   answer.value        the focus item's answers' values
  ;;   'text'              a text;   %name   a variable;   %resource.key   a key of the response
  (define (value-of a) (for/first ([(k v) (in-hash a)] #:when (regexp-match? #rx"^value" (symbol->string k))) v))
  (register-evaluator!
   '("text/fhirpath")
   (evaluator (lambda (language expr sc ctx)
                (lambda (ctx)
                  (define text (hash-ref expr 'expression))
                  (define vars (context-variables ctx))
                  (define focus (context-focus ctx))
                  (cond
                    [(regexp-match #rx"^item\\[" text)
                     (let loop ([node focus] [steps (regexp-match* #rx"(item|answer)\\[([0-9]+)\\]" text #:match-select cdr)])
                       (if (null? steps) (list node)
                           (loop (list-ref (hash-ref node (string->symbol (car (car steps)))) (string->number (cadr (car steps)))) (cdr steps))))]
                    [(equal? text "answer.value") (map value-of (hash-ref focus 'answer '()))]
                    [(regexp-match #rx"^'(.*)'$" text) => (lambda (m) (list (cadr m)))]
                    [(regexp-match #rx"^%resource[.]([a-z]+)$" text) => (lambda (m) (let ([v (hash-ref (hash-ref vars "resource") (string->symbol (cadr m)) #f)]) (if v (list v) '())))]
                    [(regexp-match #rx"^%([A-Za-z]+)$" text) => (lambda (m) (let ([v (hash-ref vars (cadr m) #f)]) (if v (list v) '())))]
                    [else (raise-user-error 'toy "no such expression: ~a" text)])))
              (lambda (v) (equal? v '(#t)))
              (lambda (v) v)))
  (define ids (let ([n 0]) (lambda () (set! n (add1 n)) (format "urn:uuid:~a" n))))
  (define (fresh) (let ([n 0]) (lambda () (set! n (add1 n)) (format "urn:uuid:~a" n))))
  (define (code c) (hasheq 'system "http://loinc.org" 'code c))
  (define (flag v) (extension-json observation-extract v #:type (if (boolean? v) "boolean" "code")))
  (define response
    (hasheq 'resourceType "QuestionnaireResponse" 'id "r1" 'status "completed" 'subject (hasheq 'reference "Patient/p")
            'authored "2026-03-04T10:30:00Z" 'author (hasheq 'reference "Practitioner/d")
            'item (list (hasheq 'linkId "weight" 'answer (list (hasheq 'valueDecimal 72.5)))
                        (hasheq 'linkId "colour" 'answer (list (hasheq 'valueCoding (hasheq 'code "red")) (hasheq 'valueCoding (hasheq 'code "blue"))))
                        (hasheq 'linkId "bp" 'item (list (hasheq 'linkId "sys" 'answer (list (hasheq 'valueDecimal 120)))
                                                         (hasheq 'linkId "dia" 'answer (list (hasheq 'valueDecimal 80)))))
                        (hasheq 'linkId "note" 'answer (list (hasheq 'valueString "n"))))))
  (define (form . more)
    (apply hash-set*
           (hasheq 'resourceType "Questionnaire" 'url "http://x/f"
                   'item (list (hasheq 'linkId "weight" 'type "decimal" 'code (list (code "29463-7"))
                                       'extension (list (extension-json unit (hasheq 'system "http://unitsofmeasure.org" 'code "kg" 'display "kg"))))
                               (hasheq 'linkId "colour" 'type "choice" 'repeats #t 'code (list (code "c1") (code "c2")))
                               (hasheq 'linkId "bp" 'type "group" 'code (list (code "85354-9"))
                                       'item (list (hasheq 'linkId "sys" 'type "decimal" 'code (list (code "8480-6")))
                                                   (hasheq 'linkId "dia" 'type "decimal" 'code (list (code "8462-4")))))
                               (hasheq 'linkId "note" 'type "string")))
           more))
  (define (resources bundle) (map (lambda (e) (hash-ref e 'resource)) (hash-ref bundle 'entry)))
  (define (codes-of o) (map (lambda (c) (hash-ref c 'code)) (hash-ref (hash-ref o 'code) 'coding)))

  (test-case "observation-based: marked at the root"
    (define-values (bundle findings) (extract response (form 'extension (list (flag #t))) #:new-id (fresh)))
    (check-equal? findings '())
    (define os (resources bundle))
    ;; weight, two colours, systolic, diastolic: the uncoded note is none, the group none
    (check-equal? (map codes-of os) '(("29463-7") ("c1" "c2") ("c1" "c2") ("8480-6") ("8462-4")))
    (check-equal? (hash-ref (car os) 'valueQuantity) (hasheq 'value 72.5 'unit "kg" 'system "http://unitsofmeasure.org" 'code "kg"))
    (check-equal? (hash-ref (cadr os) 'valueCodeableConcept) (hasheq 'coding (list (hasheq 'code "red"))))
    (check-equal? (hash-ref (cadddr os) 'valueQuantity) (hasheq 'value 120))            ; a decimal with no unit
    (check-equal? (hash-ref (car os) 'subject) (hasheq 'reference "Patient/p"))
    (check-equal? (hash-ref (car os) 'effectiveDateTime) "2026-03-04T10:30:00Z")
    (check-equal? (hash-ref (car os) 'derivedFrom) (list (hasheq 'reference "QuestionnaireResponse/r1")))
    (check-equal? (hash-ref (car (hash-ref bundle 'entry)) 'request) (hasheq 'method "POST" 'url "Observation")))

  (test-case "observation-based: nothing marked, one item marked, one switched off, one code marked"
    (define (extracted f) (let-values ([(b _) (extract response f #:new-id (fresh))]) (map codes-of (resources b))))
    (check-equal? (extracted (form)) '())
    (define (with-item linkId change f)
      (hash-set f 'item (for/list ([i (in-list (hash-ref f 'item))]) (if (equal? (hash-ref i 'linkId) linkId) (change i) i))))
    (check-equal? (extracted (with-item "colour" (lambda (i) (hash-set i 'extension (list (flag #t)))) (form))) '(("c1" "c2") ("c1" "c2")))
    (check-equal? (extracted (with-item "colour" (lambda (i) (hash-set i 'extension (list (flag #f)))) (form 'extension (list (flag #t)))))
                  '(("29463-7") ("8480-6") ("8462-4")))
    (check-equal? (extracted (with-item "colour" (lambda (i) (hash-set i 'code (list (hash-set (code "c1") 'extension (list (flag #t))) (code "c2")))) (form)))
                  '(("c1") ("c1"))))

  (test-case "observation-based: a coded group with components, with members"
    (define (grouped relationship)
      (define f (form))
      (define-values (b _)
        (extract response (hash-set f 'item (for/list ([i (in-list (hash-ref f 'item))])
                                             (if (equal? (hash-ref i 'linkId) "bp") (hash-set i 'extension (list (flag relationship))) i)))
                 #:new-id (fresh)))
      b)
    (define component (resources (grouped "component")))
    (check-equal? (map codes-of component) '(("85354-9")))
    (check-equal? (for/list ([c (in-list (hash-ref (car component) 'component))]) (hash-ref (hash-ref c 'valueQuantity) 'value)) '(120 80))
    (define member (grouped "member"))
    (check-equal? (map codes-of (resources member)) '(("85354-9") ("8480-6") ("8462-4")))
    (check-equal? (hash-ref (car (resources member)) 'hasMember)
                  (for/list ([e (in-list (cdr (hash-ref member 'entry)))]) (hasheq 'reference (hash-ref e 'fullUrl)))))

  (test-case "template-based: contexts repeat or remove, values replace; an allocated id"
    (define template
      (hasheq 'resourceType "Observation" 'id "t" 'status "final"
              'subject (hasheq '_reference (hasheq 'extension (list (extension-json template-value "%patId"))))
              'note (list (hasheq 'extension (list (extension-json template-context "answer.value" #:type "string"))
                                  '_text (hasheq 'extension (list (extension-json template-value "%noSuch")))))
              'valueQuantity (hasheq '_value (hasheq 'extension (list (extension-json template-value "answer.value"))) 'unit "kg")
              '_issued (hasheq 'extension (list (extension-json template-value "%resource.authored")))
              'method (hasheq 'extension (list (extension-json template-context "%resource.nothing" #:type "string")) 'text "never")))
    (define f
      (hasheq 'resourceType "Questionnaire" 'url "http://x/t" 'contained (list template)
              'extension (list (extension-json allocate-id "patId"))
              'item (list (hasheq 'linkId "weight" 'type "decimal"
                                  'extension (list (extension-json/parts template-extract
                                                                         (list (cons "template" (hasheq 'reference "#t")) (cons "fullUrl" "'urn:uuid:w'"))))))))
    (define-values (bundle findings) (extract response f #:new-id (fresh)))
    (define e (car (hash-ref bundle 'entry)))
    (define o (hash-ref e 'resource))
    (check-equal? (hash-ref e 'fullUrl) "urn:uuid:w")
    (check-false (hash-has-key? o 'id))                                         ; the template's id is not the resource's
    (check-equal? (hash-ref o 'subject) (hasheq 'reference "urn:uuid:1"))       ; the id allocated at the root
    (check-equal? (hash-ref o 'valueQuantity) (hasheq 'value 72.5 'unit "kg"))
    (check-equal? (hash-ref o 'issued) "2026-03-04T10:30:00Z")
    (check-false (hash-has-key? o 'method))                                     ; its context gave nothing
    (check-false (hash-has-key? o 'note))                                       ; its one value gave nothing
    (check-equal? (map finding-severity findings) '()))

  (test-case "definition-based: a resource for the form, one for each repetition of a group"
    (when (type-index "Patient")
      (define P "http://hl7.org/fhir/StructureDefinition/Patient")
      (define R "http://hl7.org/fhir/StructureDefinition/RelatedPerson")
      (define (start canonical . more) (extension-json/parts definition-extract (cons (cons "definition" canonical) more)))
      (define f
        (hasheq 'resourceType "Questionnaire" 'url "http://x/d"
                'extension (list (start P)
                                 (extension-json/parts definition-value (list (cons "definition" (string-append P "#Patient.active")) (cons "fixed-value" (of-type "boolean" #t)))))
                'item (list (hasheq 'linkId "id" 'type "string" 'definition (string-append P "#Patient.id"))
                            (hasheq 'linkId "name" 'type "group" 'repeats #t 'definition (string-append P "#Patient.name")
                                    'item (list (hasheq 'linkId "given" 'type "string" 'repeats #t 'definition (string-append P "#Patient.name.given"))
                                                (hasheq 'linkId "family" 'type "string" 'definition (string-append P "#Patient.name.family"))))
                            (hasheq 'linkId "gender" 'type "choice" 'definition (string-append P "#Patient.gender"))
                            (hasheq 'linkId "phone" 'type "string" 'definition (string-append P "#Patient.telecom.value")
                                    'extension (list (extension-json/parts definition-value
                                                                           (list (cons "definition" (string-append P "#Patient.telecom.system")) (cons "fixed-value" (of-type "code" "phone"))))))
                            (hasheq 'linkId "contact" 'type "group" 'repeats #t 'extension (list (start R))
                                    'item (list (hasheq 'linkId "cname" 'type "string" 'definition (string-append R "#RelatedPerson.name.text"))
                                                (hasheq 'linkId "rel" 'type "choice" 'definition (string-append R "#RelatedPerson.relationship.coding")))))))
      (define (a linkId . values) (hasheq 'linkId linkId 'answer (for/list ([v (in-list values)]) (hasheq (car v) (cdr v)))))
      (define rsp
        (hasheq 'resourceType "QuestionnaireResponse" 'id "r2" 'status "completed"
                'item (list (a "id" (cons 'valueString "p1"))
                            (hasheq 'linkId "name" 'item (list (a "given" (cons 'valueString "Ann") (cons 'valueString "Marie")) (a "family" (cons 'valueString "Lee"))))
                            (hasheq 'linkId "name" 'item (list (a "family" (cons 'valueString "Smith"))))
                            (a "gender" (cons 'valueCoding (hasheq 'system "http://hl7.org/fhir/administrative-gender" 'code "female")))
                            (a "phone" (cons 'valueString "555"))
                            (hasheq 'linkId "contact" 'item (list (a "cname" (cons 'valueString "Carl")) (a "rel" (cons 'valueCoding (hasheq 'code "N")))))
                            (hasheq 'linkId "contact" 'item (list (a "cname" (cons 'valueString "Dana")))))))
      (define-values (bundle findings) (extract rsp f #:new-id (fresh)))
      (check-equal? findings '())
      (match-define (list carl dana patient) (resources bundle))
      (check-equal? patient
                    (hasheq 'resourceType "Patient" 'id "p1" 'active #t 'gender "female"
                            'name (list (hasheq 'given '("Ann" "Marie") 'family "Lee") (hasheq 'family "Smith"))
                            'telecom (list (hasheq 'value "555" 'system "phone"))))
      (check-equal? carl (hasheq 'resourceType "RelatedPerson" 'name (list (hasheq 'text "Carl"))
                                 'relationship (list (hasheq 'coding (list (hasheq 'code "N"))))))
      (check-equal? dana (hasheq 'resourceType "RelatedPerson" 'name (list (hasheq 'text "Dana"))))
      ;; a resource with an id is an update
      (check-equal? (hash-ref (last (hash-ref bundle 'entry)) 'request) (hasheq 'method "PUT" 'url "Patient/p1"))))

  (test-case "StructureMap-based: what the map makes is the result; a failure is an error"
    (define f (hasheq 'resourceType "Questionnaire" 'extension (list (extension-json target-map "http://x/StructureMap/m"))))
    (define-values (made findings) (extract response f #:transform (lambda (r url) (hasheq 'resourceType "Basic" 'code (hasheq 'text url)))))
    (check-equal? made (hasheq 'resourceType "Basic" 'code (hasheq 'text "http://x/StructureMap/m")))
    (define-values (none refused) (extract response f #:transform (lambda (r url) (error "no such map"))))
    (check-false none)
    (check-equal? (map finding-severity refused) '(error)))

  (test-case "a choice named bare, or by [x], takes the member its value reads as"
    (define effective '("dateTime" "Period" "Timing" "instant"))
    (check-equal? (member-read-as "2026-03-04T10:30:00Z" effective) "dateTime")
    (check-equal? (member-read-as (hasheq 'start "2026-03-04") effective) "Period")
    (define value '("Quantity" "CodeableConcept" "string" "boolean" "integer" "Range" "Ratio" "time" "dateTime" "Period"))
    (check-equal? (member-read-as (hasheq 'value 1 'unit "kg") value) "Quantity")
    (check-equal? (member-read-as (hasheq 'coding (list (hasheq 'code "a"))) value) "CodeableConcept")
    (check-equal? (member-read-as #t value) "boolean")
    (check-equal? (member-read-as 3 value) "integer")
    (check-equal? (member-read-as "10:30:00" value) "time")
    (check-equal? (member-read-as "words" value) "string")
    (check-false (member-read-as (hasheq 'reference "Patient/a") value))
    (check-false (member-read-as #f value))
    ;; over the R4 Observation: `effective` (the guide's own example writes it so), `effective[x]`
    (define index (type-index "Observation"))
    (when index
      (check-equal? (element-key (step-element index "Observation" "effective" #f "2026-03-04T10:30:00Z")) 'effectiveDateTime)
      (check-equal? (element-key (step-element index "Observation" "effective[x]" #f (hasheq 'start "2026"))) 'effectivePeriod)
      (check-equal? (element-key (step-element index "Observation" "value[x]" 'valueBoolean #f)) 'valueBoolean)
      (check-equal? (element-key (step-element index "Observation" "status" #f "final")) 'status)
      (check-false (step-element index "Observation" "nope" #f "x")))))
