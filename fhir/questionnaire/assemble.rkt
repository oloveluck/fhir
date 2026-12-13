#lang racket/base

;;; assemble.rkt — one Questionnaire made of a modular one: `Questionnaire/$assemble` as the
;;; Structured Data Capture guide defines it (SDC 4.0.0, "Modular Forms"). Three ways a form is
;;; written in parts, each undone here:
;;;
;;;   sub-questionnaires   a `display` item with the subQuestionnaire extension stands for another
;;;                        Questionnaire's root items, which take its place — recursively
;;;   library items        an item whose `definition` is `<Questionnaire url>#<linkId>` takes what
;;;                        that item says (and its descendants) where it says nothing itself
;;;   data elements        an item whose `definition` is `<StructureDefinition url>#<element id>`
;;;                        takes its text, type, cardinality, binding and item extensions from the
;;;                        element; a group with no questions of its own gets one for each child
;;;                        element
;;;
;;; The rules are the guide's, in its order (each has a case in fhir-examples'
;;; ecosystem/forms-assemble.rkt, beside a third party's answer):
;;;   - a sub-questionnaire is found by its canonical (`#:resolve`); one that is not found, one
;;;     that reaches itself, an adaptive one, one with a modifier extension, and one whose root
;;;     carries an extension that belongs on an item (`prohibited`) are errors
;;;   - what a sub-questionnaire states of its security labels, implicit rules, language, endpoint,
;;;     entry mode, performer type and critical extensions agrees with its parent (`aligned`), or
;;;     it is an error
;;;   - the variables it says it needs (`assembleContext`) are in scope where it is referenced
;;;   - a `linkIdPrefix` variable in scope there is put before the linkId and `enableWhen.question`
;;;     of every item of the sub-questionnaire, and before the ids of its contained resources and
;;;     the references to them
;;;   - its root extensions: `cqf-library` and launch contexts go to the root of the result, once
;;;     each; variables and target constraints to the item that held the display item (the root,
;;;     for one at the root) — a variable of a name already there is an error; the rest are left
;;;   - the result says what it was assembled from (`assembledFrom`), its assemble-expectation
;;;     reads `independent-…` (or is gone, for `assemble-root`), and two items of one linkId are
;;;     an error
;;;
;;; Every extension is named by its definition in the catalogue generated from the guide's package
;;; (sdc/extensions.rkt). The value of a `linkIdPrefix` variable is asked through the Expression
;;; seam (fhir/expression).
;;;
;;; A Finding is (finding severity code text): severity 'error | 'warning. A form with an error
;;; finding is not assembled.
;;;
;;; Not done, named: `cqf-knowledge-capability` and `package-source` on the result (the guide's
;;; SHOULD for a server that stores both forms; neither is in the generated catalogue); slices of
;;; a data element's children; a warning for each element of a definition a group does not ask.

(require racket/contract racket/list racket/match racket/string
         "../canonical.rkt" "../expression.rkt" "../context.rkt"
         "../kernel/extension-definition.rkt" "sdc/extensions.rkt" "sdc/codes.rkt")

(provide
 (struct-out finding)
 (contract-out
  ;; assemble : Questionnaire #:resolve (canonical -> resource | #f) -> (values Questionnaire | #f, (listof Finding))
  ;; `resolve` answers the Questionnaire or StructureDefinition a canonical names (`url`,
  ;; `url|version`), or #f
  [assemble (-> hash? #:resolve (-> string? (or/c hash? #f)) (values (or/c hash? #f) (listof finding?)))]))

(struct finding (severity code text) #:transparent)

;; ---- the extensions, by definition --------------------------------------------------------------------
(define sub-questionnaire ext:sdc-questionnaire-subQuestionnaire)
(define expectation ext:sdc-questionnaire-assemble-expectation)
(define needed ext:sdc-questionnaire-assembleContext)
(define assembled-from ext:sdc-questionnaire-assembledFrom)
(define variable ext:variable)
(define launch-context ext:sdc-questionnaire-launchContext)
(define library ext:cqf-library)
(define constraint ext:targetConstraint)
(define adaptive ext:sdc-questionnaire-questionnaireAdaptive)
;; what a sub-questionnaire may not carry at its root (the guide: "create a root 'group' item …
;; and put the extensions there")
(define prohibited
  (list ext:sdc-questionnaire-definitionExtract ext:sdc-questionnaire-itemExtractionContext
        ext:sdc-questionnaire-itemPopulationContext ext:sdc-questionnaire-observationExtract
        ext:sdc-questionnaire-observation-extract-category ext:sdc-questionnaire-observationLinkPeriod
        ext:sdc-questionnaire-preferredTerminologyServer ext:sdc-questionnaire-templateExtract
        ext:sdc-questionnaire-templateExtractContext))
;; what must agree between a sub-questionnaire and its parent, when the sub-questionnaire says it
(define aligned-extensions
  (list ext:sdc-questionnaire-endpoint ext:sdc-questionnaire-entryMode ext:sdc-questionnaire-performerType
        ext:sdc-rendering-criticalExtension))

(define (is? e def) (equal? (hash-ref e 'url #f) (extension-definition-url def)))
(define (extensions j) (hash-ref j 'extension '()))
(define (with-extensions j es) (if (null? es) (hash-remove j 'extension) (hash-set j 'extension es)))
(define (variable-name e) (let ([v (extension-value (hasheq 'extension (list e)) variable)]) (and (hash? v) (hash-ref v 'name #f))))
(define (variables-of j) (extensions-of j variable))
(define (variable-names j) (filter values (map variable-name (variables-of j))))
(define (launch-names j)
  (filter values (for/list ([e (in-list (extensions-of j launch-context))])
                   (define n (part-value e launch-context "name"))
                   (and (hash? n) (hash-ref n 'code #f)))))

;; ---- what one assembly gathers ------------------------------------------------------------------------
;; An Acc holds, newest first: the findings, the canonicals assembled from, the contained
;; resources brought in, and the root extensions sub-questionnaires send to the root.
(struct acc ([findings #:mutable] [froms #:mutable] [contained #:mutable] [to-root #:mutable]))
(define (note! a severity code fmt . args)
  (set-acc-findings! a (cons (finding severity code (apply format fmt args)) (acc-findings a))))

;; An Env is where an item stands:
;;   prefix : string | #f   the linkIdPrefix in scope
;;   import : string        what is put before the linkIds of the items being read ("" for the
;;                          root's own)
;;   names  : (listof string)   the variables in scope
;;   chain  : (listof string)   the urls of the forms being assembled, innermost first
;;   parent : Questionnaire     the form whose items are being read
(struct env (prefix import names chain parent))

;; ---- linkIdPrefix -----------------------------------------------------------------------------------------
;; prefix-here : holder Env Acc -> string | #f   the linkIdPrefix in scope under a holder (an item
;; or a form's root): its own `linkIdPrefix` variable's value, else the one above
(define (prefix-here holder e a)
  (define own (for/first ([x (in-list (variables-of holder))] #:when (equal? (variable-name x) "linkIdPrefix"))
                (extension-value (hasheq 'extension (list x)) variable)))
  (cond
    [(not own) (env-prefix e)]
    [else
     (define value
       (with-handlers ([exn:fail? (lambda (x) (exn-message x))])
         (define ctx (make-context #:variables (if (env-prefix e) (hash "linkIdPrefix" (env-prefix e)) (hash))))
         (expression-json (prepare-expression own no-scope ctx) ctx)))
     (match value
       [(list (? string? s)) s]
       [_ (note! a 'error "invalid" "the linkIdPrefix `~a` is not one text~a" (hash-ref own 'expression "")
                 (if (string? value) (string-append ": " value) ""))
          (env-prefix e)])]))

;; ---- a sub-questionnaire's checks ----------------------------------------------------------------------
(define (label q) (or (hash-ref q 'url #f) (hash-ref q 'id #f) "a Questionnaire"))
(define (subset? xs ys) (for/and ([x (in-list xs)]) (and (member x ys) #t)))

;; check-sub! : sub parent canonical Env Acc -> boolean   #t when it may be assembled in
(define (check-sub! sub parent canonical e a)
  (define before (length (acc-findings a)))
  (define (refuse! code fmt . args) (apply note! a 'error code (string-append "sub-questionnaire ~a: " fmt) canonical args))
  (when (member (hash-ref sub 'url canonical) (env-chain e))
    (refuse! "invalid" "it is reached from itself (~a)" (string-join (reverse (env-chain e)) " -> ")))
  (when (pair? (extensions-of sub adaptive)) (refuse! "invalid" "an adaptive Questionnaire cannot be a sub-questionnaire"))
  (when (pair? (hash-ref sub 'modifierExtension '()))
    (refuse! "not-supported" "it has a modifier extension (~a), which is not propagated"
             (hash-ref (car (hash-ref sub 'modifierExtension)) 'url "?")))
  (for ([d (in-list prohibited)] #:when (pair? (extensions-of sub d)))
    (refuse! "invalid" "`~a` at its root belongs on a group item" (extension-definition-name d)))
  ;; agreement with the parent
  (define (meta-of q key) (hash-ref (hash-ref q 'meta (hasheq)) key '()))
  (unless (subset? (meta-of sub 'security) (meta-of parent 'security))
    (refuse! "invalid" "it has a security label its parent ~a lacks" (label parent)))
  (for ([key (in-list '(implicitRules language))] #:when (hash-has-key? sub key))
    (unless (equal? (hash-ref sub key) (hash-ref parent key #f))
      (refuse! "invalid" "its ~a (~a) is not its parent's (~a)" key (hash-ref sub key) (hash-ref parent key "none"))))
  (for ([d (in-list aligned-extensions)])
    (unless (subset? (extension-values sub d) (extension-values parent d))
      (refuse! "invalid" "its `~a` is not among its parent's" (extension-definition-name d))))
  ;; the variables it needs
  (for ([name (in-list (filter string? (extension-values sub needed)))])
    (unless (or (member name (env-names e)) (and (equal? name "linkIdPrefix") (env-prefix e)))
      (refuse! "invalid" "it needs the variable `~a`, which is not in scope where it is referenced" name)))
  (when (equal? (extension-value sub expectation) (code:assemble-expectation "assemble-root"))
    (note! a 'warning "informational" "sub-questionnaire ~a says it is a root form only (assemble-root)" canonical))
  (= before (length (acc-findings a))))

;; ---- contained resources ---------------------------------------------------------------------------------
;; local-references : json ids prefix -> json   every text `#id` of one of the ids, as `#<prefix>id`
(define (local-references j ids prefix)
  (cond [(or (string=? prefix "") (null? ids)) j]
        [(string? j) (if (and (> (string-length j) 1) (char=? (string-ref j 0) #\#) (member (substring j 1) ids))
                         (string-append "#" prefix (substring j 1))
                         j)]
        [(hash? j) (for/hasheq ([(k v) (in-hash j)]) (values k (local-references v ids prefix)))]
        [(list? j) (for/list ([v (in-list j)]) (local-references v ids prefix))]
        [else j]))

;; bring-contained! : sub prefix Acc -> (listof id)   its contained resources, their ids prefixed,
;; kept once an id; answers the ids as the sub-questionnaire wrote them
(define (bring-contained! sub prefix a)
  (define contained (hash-ref sub 'contained '()))
  (define ids (filter string? (for/list ([c (in-list contained)]) (hash-ref c 'id #f))))
  (for ([c (in-list contained)])
    (define renamed (let ([c (local-references c ids prefix)])
                      (if (hash-ref c 'id #f) (hash-set c 'id (string-append prefix (hash-ref c 'id))) c)))
    (unless (for/or ([k (in-list (acc-contained a))])
              (and (equal? (hash-ref k 'id #f) (hash-ref renamed 'id #f))
                   (equal? (hash-ref k 'resourceType #f) (hash-ref renamed 'resourceType #f))))
      (set-acc-contained! a (cons renamed (acc-contained a)))))
  ids)

;; ---- items ---------------------------------------------------------------------------------------------------
(define (placeholder? i) (and (equal? (hash-ref i 'type #f) (code:item-type "display")) (pair? (extensions-of i sub-questionnaire))))

;; renamed : item prefix -> item   its linkId and the questions its conditions name, prefixed
(define (renamed i prefix)
  (cond [(string=? prefix "") i]
        [else
         (define with-id (if (hash-ref i 'linkId #f) (hash-set i 'linkId (string-append prefix (hash-ref i 'linkId))) i))
         (if (hash-has-key? with-id 'enableWhen)
             (hash-set with-id 'enableWhen
                       (for/list ([w (in-list (hash-ref with-id 'enableWhen))])
                         (if (hash-ref w 'question #f) (hash-set w 'question (string-append prefix (hash-ref w 'question))) w)))
             with-id)]))

;; held : holder (listof extension) Acc -> holder   the variables and constraints sub-questionnaires
;; sent to this holder, after its own; a variable of a name already there is an error
(define (held holder sent a)
  (for/fold ([h holder]) ([x (in-list sent)])
    (define name (and (is? x variable) (variable-name x)))
    (cond [(and name (member name (variable-names h)))
           (note! a 'error "duplicate" "the variable `~a` of a sub-questionnaire is already defined on ~a" name
                  (or (hash-ref holder 'linkId #f) "the form's root"))
           h]
          [else (with-extensions h (append (extensions h) (list x)))])))

;; assembled-items : (listof item) Env Acc resolve -> (values (listof item) (listof extension))
;; the items with every sub-questionnaire in its place, and what those send to their holder
(define (assembled-items items e a resolve)
  (for/fold ([out '()] [sent '()] #:result (values (reverse out) sent)) ([i (in-list items)])
    (cond
      [(placeholder? i)
       (define-values (brought more) (imported i e a resolve))
       (values (append (reverse brought) out) (append sent more))]
      [else (values (cons (assembled-item i e a resolve) out) sent)])))

;; assembled-item : item Env Acc resolve -> item
(define (assembled-item i e a resolve)
  (define below (struct-copy env e [prefix (prefix-here i e a)] [names (append (variable-names i) (env-names e))]))
  (define-values (children sent) (assembled-items (hash-ref i 'item '()) below a resolve))
  (define with-children (if (hash-has-key? i 'item) (if (null? children) (hash-remove i 'item) (hash-set i 'item children)) i))
  (defined (renamed (held with-children sent a) (env-import e)) e a resolve))

;; imported : placeholder Env Acc resolve -> (values (listof item) (listof extension))
;; the root items of the sub-questionnaire a display item names, and what its root sends up; on
;; an error the display item stays and the error is noted
(define (imported i e a resolve)
  (define canonical (extension-value i sub-questionnaire))
  (define sub (and (string? canonical) (resolve canonical)))
  (cond
    [(not (and sub (equal? (hash-ref sub 'resourceType #f) "Questionnaire")))
     (note! a 'error "not-found" "sub-questionnaire ~a is not found" canonical)
     (values (list i) '())]
    [(not (check-sub! sub (env-parent e) canonical e a)) (values (list i) '())]
    [else
     (unless (canonical-version canonical)
       (note! a 'warning "informational" "sub-questionnaire ~a is named without a version" canonical))
     (define prefix (or (env-prefix e) ""))
     (define ids (bring-contained! sub prefix a))
     (set-acc-froms! a (cons (if (hash-ref sub 'version #f) (format "~a|~a" (hash-ref sub 'url canonical) (hash-ref sub 'version))
                                 (hash-ref sub 'url canonical))
                             (acc-froms a)))
     (set-acc-to-root! a (append (acc-to-root a) (extensions-of sub library) (extensions-of sub launch-context)))
     (define inside
       (env (prefix-here sub e a) prefix
            (append (variable-names sub) (launch-names sub) (env-names e))
            (cons (hash-ref sub 'url canonical) (env-chain e))
            sub))
     (define-values (items sent) (assembled-items (hash-ref sub 'item '()) inside a resolve))
     (values (local-references items ids prefix)
             (append (variables-of sub) (extensions-of sub constraint) sent))]))

;; ---- an item's definition ------------------------------------------------------------------------------
;; item-type : ElementDefinition -> string   the item type an element's type asks
(define (item-type element)
  (define codes (for/list ([t (in-list (hash-ref element 'type '()))]) (hash-ref t 'code "")))
  (match codes
    [(list code)
     (case code
       [("string" "id" "oid" "uuid") (code:item-type "string")] [("markdown") (code:item-type "text")]
       [("boolean") (code:item-type "boolean")]
       [("decimal") (code:item-type "decimal")] [("integer" "positiveInt" "unsignedInt") (code:item-type "integer")]
       [("date") (code:item-type "date")] [("dateTime" "instant") (code:item-type "dateTime")] [("time") (code:item-type "time")]
       [("uri" "url" "canonical") (code:item-type "url")] [("code" "Coding" "CodeableConcept") (code:item-type "choice")]
       [("Quantity") (code:item-type "quantity")] [("Attachment") (code:item-type "attachment")]
       [("Reference") (code:item-type "reference")]
       [else (code:item-type "group")])]
    [_ (code:item-type "group")]))

;; item-extension? : extension -> boolean   one the catalogue allows on a Questionnaire's item
(define item-extension-urls
  (for/list ([d (in-list extension-definitions)]
             #:when (let ([cs (extension-definition-contexts d)])
                      (or (member "Questionnaire.item" cs) (member "Element" cs))))
    (extension-definition-url d)))
(define (item-extension? x) (and (member (hash-ref x 'url #f) item-extension-urls) #t))

;; same-extension? : two extensions of one url — and of one name when they hold named
;; expressions, of one key when they are target constraints
(define (same-extension? x y)
  (define (named e) (for/first ([(k v) (in-hash e)] #:when (and (eq? k 'valueExpression) (hash? v))) (hash-ref v 'name #f)))
  (define (key e) (and (is? e constraint) (part-value e constraint "key")))
  (and (equal? (hash-ref x 'url #f) (hash-ref y 'url #f)) (equal? (named x) (named y)) (equal? (key x) (key y))))

;; element-extensions : ElementDefinition -> (listof extension)   what an element says that an
;; item says with an extension: its own extensions that may stand on an item, its least and
;; greatest value, and each constraint its own definition (`url`) states with an expression, as a
;; target constraint — not one it inherits (every element of a snapshot carries ele-1, with its
;; source or without)
(define (element-extensions element url)
  ;; a bound stated as a value (`minValueDate`), or only by its own extensions (`_maxValueDate`:
  ;; a value that is computed), is the item's extension with that value, or with those extensions
  (define (bound def prefix)
    (for/list ([(k v) (in-hash element)]
               #:when (regexp-match? (regexp (string-append "^_?" prefix "[A-Z]")) (symbol->string k)))
      (define name (symbol->string k))
      (define sibling? (char=? (string-ref name 0) #\_))
      (define type (substring name (+ (string-length prefix) (if sibling? 1 0))))
      (define made (extension-json def (if sibling? "" v) #:type (string-append (string-downcase (substring type 0 1)) (substring type 1))))
      (if sibling?
          (for/fold ([e (hasheq)]) ([(key value) (in-hash made)])
            (if (regexp-match? #rx"^value" (symbol->string key))
                (hash-set e (string->symbol (string-append "_" (symbol->string key))) v)
                (hash-set e key value)))
          made)))
  (append (filter item-extension? (extensions element))
          (bound ext:minValue "minValue")
          (bound ext:maxValue "maxValue")
          (for/list ([c (in-list (hash-ref element 'constraint '()))]
                     #:when (and (string? (hash-ref c 'expression #f))
                                 (not (member (hash-ref c 'key #f) '("ele-1" "ext-1")))     ; FHIR's own, on every element
                                 (member (hash-ref c 'source url) (list url (canonical-url url)))))
            (extension-json/parts constraint
                                  (filter cdr
                                          (list (cons "key" (hash-ref c 'key #f))
                                                (cons "severity" (hash-ref c 'severity #f))
                                                (cons "human" (hash-ref c 'human #f))
                                                (cons "expression" (hasheq 'language "text/fhirpath" 'expression (hash-ref c 'expression)))))))))

;; taking : item (listof (cons key value)) (listof extension) Acc what -> item   the item with each
;; property it lacks and each extension it lacks; a property it states otherwise is kept, with a
;; warning
(define (taking i properties given a what)
  (define with-properties
    (for/fold ([i i]) ([p (in-list properties)] #:when (cdr p))
      (cond [(not (hash-has-key? i (car p))) (hash-set i (car p) (cdr p))]
            [(equal? (hash-ref i (car p)) (cdr p)) i]
            [else (note! a 'warning "informational" "item ~a: its ~a differs from ~a's" (hash-ref i 'linkId "?") (car p) what) i])))
  (define missing (filter (lambda (x) (not (for/or ([y (in-list (extensions i))]) (same-extension? x y)))) given))
  (with-extensions with-properties (append (extensions i) missing)))

;; from-element : item ElementDefinition -> (listof (cons key value))
(define (from-element i element)
  (define max (hash-ref element 'max #f))
  (define binding (hash-ref (hash-ref element 'binding (hasheq)) 'valueSet #f))
  (list (cons 'text (hash-ref element 'label #f))
        (cons 'code (let ([c (hash-ref element 'code '())]) (and (pair? c) c)))
        (cons 'required (and (hash-ref element 'min #f) (> (hash-ref element 'min) 0) #t))
        (cons 'repeats (and max (not (member max '("0" "1"))) #t))
        (cons 'maxLength (hash-ref element 'maxLength #f))
        (cons 'answerValueSet (and binding (member (hash-ref i 'type #f) (list (code:item-type "choice") (code:item-type "open-choice"))) binding))))

;; elements-of : StructureDefinition -> (listof ElementDefinition)
(define (elements-of sd)
  (hash-ref (or (hash-ref sd 'snapshot #f) (hash-ref sd 'differential (hasheq))) 'element '()))
(define (element-key element) (or (hash-ref element 'id #f) (hash-ref element 'path "")))

;; generated : group ElementDefinition (listof ElementDefinition) url Acc -> (listof item)   a
;; question for each child element, named by the group's linkId and the element's relative path
(define (generated group element all url a)
  (define root (element-key element))
  (define (children-of key)
    (filter (lambda (x) (let ([k (element-key x)])
                          (and (string-prefix? k (string-append key "."))
                               (not (string-contains? (substring k (add1 (string-length key))) "."))
                               (not (equal? (hash-ref x 'max #f) "0"))
                               (not (for/or ([f (in-list (hash-keys x))]) (regexp-match? #rx"^(fixed|pattern)" (symbol->string f))))
                               (not (member (last (string-split k ".")) '("id" "extension" "modifierExtension"))))))
            all))
  (let loop ([key root])
    (for/list ([x (in-list (children-of key))])
      (define k (element-key x))
      (define type (item-type x))
      (define stub (hasheq 'linkId (string-append (hash-ref group 'linkId "") "." (substring k (add1 (string-length root))))
                           'definition (string-append url "#" k) 'type type))
      (define item (taking stub (from-element stub x) (element-extensions x url) a "its definition"))
      (define below (if (equal? type (code:item-type "group")) (loop k) '()))
      (if (null? below) item (hash-set item 'item below)))))

;; find-item : (listof item) linkId -> item | #f
(define (find-item items linkId)
  (for/or ([i (in-list items)])
    (if (equal? (hash-ref i 'linkId #f) linkId) i (find-item (hash-ref i 'item '()) linkId))))

;; defined : item Env Acc resolve -> item   the item with what its `definition` gives
(define (defined i e a resolve)
  (define definition (hash-ref i 'definition #f))
  (define parts (and (string? definition) (regexp-match #rx"^([^#]+)#(.+)$" definition)))
  (cond
    [(not parts) i]
    [else
     (define url (cadr parts))
     (define fragment (caddr parts))
     (define target (resolve url))
     (define who (hash-ref i 'linkId "?"))
     (match (and target (hash-ref target 'resourceType #f))
       ["Questionnaire"
        (define source (find-item (hash-ref target 'item '()) fragment))
        (cond
          [(not source) (note! a 'error "not-found" "item ~a: ~a has no item `~a`" who url fragment) i]
          [else
           (define own-children? (pair? (hash-ref i 'item '())))
           (define taken
             (taking i (for/list ([(k v) (in-hash source)] #:unless (memq k '(linkId item extension definition))) (cons k v))
                     (extensions source) a (format "the library item ~a" definition)))
           (if (or own-children? (null? (hash-ref source 'item '())))
               taken
               (hash-set taken 'item (let rename ([items (hash-ref source 'item)])
                                       (for/list ([c (in-list items)])
                                         (define r (renamed c (env-import e)))
                                         (if (hash-has-key? r 'item) (hash-set r 'item (rename (hash-ref r 'item))) r)))))])]
       ["StructureDefinition"
        (define all (elements-of target))
        (define element (findf (lambda (x) (equal? (element-key x) fragment)) all))
        (cond
          [(not element) (note! a 'error "not-found" "item ~a: ~a has no element `~a`" who url fragment) i]
          [else
           (define taken (taking i (from-element i element) (element-extensions element url) a
                                 (format "the element ~a" fragment)))
           (define questions? (for/or ([c (in-list (hash-ref taken 'item '()))]) (not (equal? (hash-ref c 'type #f) (code:item-type "display")))))
           (if (and (equal? (hash-ref taken 'type #f) (code:item-type "group")) (not questions?))
               (let ([more (generated taken element all url a)])
                 (if (null? more) taken (hash-set taken 'item (append (hash-ref taken 'item '()) more))))
               taken)])]
       [_
        (define choice-without-answers?
          (and (member (hash-ref i 'type #f) (list (code:item-type "choice") (code:item-type "open-choice")))
               (not (or (hash-has-key? i 'answerOption) (hash-has-key? i 'answerValueSet)
                        (pair? (extensions-of i ext:sdc-questionnaire-answerExpression))))))
        (define severity (if (or (not (hash-has-key? i 'text)) choice-without-answers?) 'error 'warning))
        (note! a severity "not-found"
               "item ~a: its definition ~a is not found~a" who definition
               (cond [(not (hash-has-key? i 'text)) ", and it has no text of its own"]
                     [choice-without-answers? ", and it offers no answers of its own"]
                     [else ""]))
        i])]))

;; ---- the whole form ----------------------------------------------------------------------------------------
;; duplicate-links : (listof item) -> (listof linkId)
(define (duplicate-links items)
  (define all (let loop ([items items]) (append* (for/list ([i (in-list items)]) (cons (hash-ref i 'linkId #f) (loop (hash-ref i 'item '())))))))
  (remove-duplicates (filter values (for/list ([l (in-list all)] #:when (and l (> (count (lambda (x) (equal? x l)) all) 1))) l))))

;; root-extensions : Questionnaire Acc (listof extension) -> (listof extension)   its own (the
;; expectation adjusted), then what sub-questionnaires sent, then what it was assembled from
(define (root-extensions q a sent)
  (define own
    (filter values
            (for/list ([x (in-list (extensions q))])
              (cond [(not (is? x expectation)) x]
                    [else (match (extension-value (hasheq 'extension (list x)) expectation)
                            [(code:assemble-expectation "assemble-root") #f]
                            [(regexp #rx"^assemble-(.+)$" (list _ rest)) (extension-json expectation (string-append "independent-" rest))]
                            [_ x])]))))
  (define (launch-name x) (let ([n (part-value x launch-context "name")]) (and (hash? n) (hash-ref n 'code #f))))
  (define with-root
    (for/fold ([es own]) ([x (in-list (acc-to-root a))])
      (cond [(is? x library) (if (member x es) es (append es (list x)))]
            [(for/or ([y (in-list es)]) (and (is? y launch-context) (equal? (launch-name y) (launch-name x)))) es]
            [else (append es (list x))])))
  (define with-sent (extensions (held (hasheq 'extension with-root) sent a)))
  (append with-sent
          (for/list ([from (in-list (sort (remove-duplicates (acc-froms a)) string<?))]) (extension-json assembled-from from))))

(define (assemble q #:resolve resolve)
  (define a (acc '() '() '() '()))
  (define top (env #f "" (append (variable-names q) (launch-names q)) (list (hash-ref q 'url (hash-ref q 'id ""))) q))
  (define e (struct-copy env top [prefix (prefix-here q top a)]))
  (define-values (items sent) (assembled-items (hash-ref q 'item '()) e a resolve))
  (define es (root-extensions q a sent))
  (define contained (append (hash-ref q 'contained '()) (reverse (acc-contained a))))
  (define result
    (let* ([r (hash-set q 'item items)]
           [r (with-extensions r es)]
           [r (if (null? contained) r (hash-set r 'contained contained))])
      r))
  (for ([l (in-list (duplicate-links items))])
    (note! a 'error "duplicate" "the assembled form has more than one item with the linkId `~a`" l))
  (define findings (reverse (acc-findings a)))
  (values (and (not (for/or ([f (in-list findings)]) (eq? (finding-severity f) 'error))) result) findings))

(module+ test
  (require rackunit)
  ;; a toy language stands for FHIRPath: 'text' is itself, %linkIdPrefix + 'text' joins
  (register-evaluator!
   '("text/fhirpath")
   (evaluator (lambda (language expr sc ctx)
                (lambda (ctx)
                  (match (hash-ref expr 'expression)
                    [(regexp #rx"^'([^']*)'$" (list _ s)) (list s)]
                    [(regexp #rx"^%linkIdPrefix \\+ '([^']*)'$" (list _ s)) (list (string-append (hash-ref (context-variables ctx) "linkIdPrefix" "") s))]
                    [_ '()])))
              (lambda (v) (equal? v '(#t)))
              (lambda (v) v)))
  (define (sub canonical [linkId "sub"])
    (hasheq 'linkId linkId 'type "display" 'text "not available" 'extension (list (extension-json sub-questionnaire canonical))))
  (define (var name expression) (extension-json variable (hasheq 'name name 'language "text/fhirpath" 'expression expression)))
  (define (q id items . more) (apply hash-set* (hasheq 'resourceType "Questionnaire" 'url (string-append "http://x/" id) 'version "1" 'item items) more))
  (define (string-item linkId . more) (apply hash-set* (hasheq 'linkId linkId 'type "string" 'text linkId) more))
  (define name (q "name" (list (string-item "first") (string-item "last" 'enableWhen (list (hasheq 'question "first" 'operator "exists" 'answerBoolean #t))))
                  'extension (list (var "n" "'x'") (extension-json expectation "assemble-child"))
                  'contained (list (hasheq 'resourceType "ValueSet" 'id "vs"))))
  (define (held-by . forms) (lambda (c) (for/first ([f (in-list forms)] #:when (equal? (hash-ref f 'url) (canonical-url c))) f)))
  (define (links items) (for/list ([i (in-list items)]) (let ([below (hash-ref i 'item '())]) (if (null? below) (hash-ref i 'linkId) (cons (hash-ref i 'linkId) (links below))))))

  (test-case "a display item gives way to the sub-questionnaire's items, prefixed"
    (define root (q "root" (list (hasheq 'linkId "g" 'type "group" 'extension (list (var "linkIdPrefix" "'p.'")) 'item (list (sub "http://x/name|1"))))
                    'extension (list (extension-json expectation "assemble-root"))))
    (define-values (out findings) (assemble root #:resolve (held-by name)))
    (check-equal? findings '())
    (check-equal? (links (hash-ref out 'item)) '(("g" "p.first" "p.last")))
    (define g (car (hash-ref out 'item)))
    (check-equal? (hash-ref (car (hash-ref (cadr (hash-ref g 'item)) 'enableWhen)) 'question) "p.first")
    (check-equal? (variable-names g) '("linkIdPrefix" "n"))                       ; the sub's variable, on the holder
    (check-equal? (map (lambda (c) (hash-ref c 'id)) (hash-ref out 'contained)) '("p.vs"))
    (check-equal? (extension-values out assembled-from) '("http://x/name|1"))
    (check-equal? (extension-values out expectation) '()))                        ; assemble-root: gone

  (test-case "nested prefixes; the expectation reads independent"
    (define middle (q "middle" (list (hasheq 'linkId "m" 'type "group" 'extension (list (var "linkIdPrefix" "%linkIdPrefix + 'n.'"))
                                             'item (list (sub "http://x/name|1"))))))
    (define root (q "root" (list (hasheq 'linkId "g" 'type "group" 'extension (list (var "linkIdPrefix" "'c.'")) 'item (list (sub "http://x/middle|1"))))
                    'extension (list (extension-json expectation "assemble-root-or-child"))))
    (define-values (out findings) (assemble root #:resolve (held-by name middle)))
    (check-equal? findings '())
    (check-equal? (links (hash-ref out 'item)) '(("g" ("c.m" "c.n.first" "c.n.last"))))
    (check-equal? (extension-values out expectation) '("independent-root-or-child"))
    (check-equal? (extension-values out assembled-from) '("http://x/middle|1" "http://x/name|1")))

  (test-case "errors: not found, recursion, duplicates, a clash of variables, what a root may not carry"
    (define (errors root . forms)
      (define-values (out findings) (assemble root #:resolve (apply held-by forms)))
      (check-false out)
      (map finding-code (filter (lambda (f) (eq? (finding-severity f) 'error)) findings)))
    (check-equal? (errors (q "root" (list (sub "http://x/none|1")))) '("not-found"))
    (define a (q "a" (list (sub "http://x/b|1"))))
    (define b (q "b" (list (sub "http://x/a|1"))))
    (check-equal? (errors (q "root" (list (sub "http://x/a|1"))) a b) '("invalid"))
    (check-equal? (errors (q "root" (list (sub "http://x/name|1" "s1") (sub "http://x/name|1" "s2"))) name) '("duplicate" "duplicate" "duplicate"))
    (check-equal? (errors (q "root" (list (sub "http://x/name|1")) 'extension (list (var "n" "'y'"))) name) '("duplicate"))
    (check-equal? (errors (q "root" (list (sub "http://x/bad|1")))
                          (q "bad" (list (string-item "x")) 'extension (list (extension-json ext:sdc-questionnaire-itemPopulationContext (hasheq 'language "text/fhirpath" 'expression "'a'")))))
                  '("invalid"))
    (check-equal? (errors (q "root" (list (sub "http://x/fr|1")) 'language "en") (q "fr" (list (string-item "x")) 'language "fr")) '("invalid"))
    (check-equal? (errors (q "root" (list (sub "http://x/needy|1")))
                          (q "needy" (list (string-item "x")) 'extension (list (extension-json needed "person"))))
                  '("invalid")))

  (test-case "an item's definition: a library item, a data element, one that is not found"
    (define bank (q "bank" (list (hasheq 'linkId "vitals" 'type "group" 'text "Vital signs"
                                         'item (list (string-item "weight" 'required #t) (string-item "height"))))))
    (define model
      (hasheq 'resourceType "StructureDefinition" 'url "http://x/model"
              'snapshot (hasheq 'element (list (hasheq 'id "M" 'path "M")
                                               (hasheq 'id "M.address" 'path "M.address" 'label "Address?" 'min 0 'max "1" 'type (list (hasheq 'code "Element")))
                                               (hasheq 'id "M.address.city" 'path "M.address.city" 'label "City" 'min 1 'max "1" 'type (list (hasheq 'code "string")) 'maxLength 40
                                                       'constraint (list (hasheq 'key "c-1" 'severity "error" 'human "Not empty" 'expression "value.length() > 0")
                                                                         (hasheq 'key "ele-1" 'severity "error" 'human "inherited" 'expression "hasValue()"
                                                                                 'source "http://hl7.org/fhir/StructureDefinition/Element")
                                                                         (hasheq 'key "ele-1" 'severity "error" 'human "unsourced" 'expression "hasValue()")))
                                               (hasheq 'id "M.address.since" 'path "M.address.since" 'label "Since" 'min 0 'max "1" 'type (list (hasheq 'code "date"))
                                                       'minValueDate "1900-01-01" '_maxValueDate (hasheq 'extension (list (hasheq 'url "http://x/computed"))))
                                               (hasheq 'id "M.address.state" 'path "M.address.state" 'label "State" 'min 0 'max "*" 'type (list (hasheq 'code "code"))
                                                       'binding (hasheq 'valueSet "http://x/states"))))))
    (define root (q "root" (list (hasheq 'linkId "v" 'type "group" 'definition "http://x/bank#vitals")
                                 (hasheq 'linkId "w" 'type "string" 'text "Mine" 'definition "http://x/bank#weight")
                                 (hasheq 'linkId "a" 'type "group" 'definition "http://x/model#M.address")
                                 (hasheq 'linkId "z" 'type "string" 'text "Kept" 'definition "http://x/nowhere#Z"))))
    (define-values (out findings) (assemble root #:resolve (held-by bank model)))
    (match-define (list v w a z) (hash-ref out 'item))
    (check-equal? (hash-ref v 'text) "Vital signs")
    (check-equal? (links (list v)) '(("v" "weight" "height")))
    (check-equal? (hash-ref w 'text) "Mine")                                   ; what the item says stays
    (check-true (hash-ref w 'required))
    (check-equal? (hash-ref a 'text) "Address?")
    (check-equal? (links (list a)) '(("a" "a.city" "a.since" "a.state")))
    (define state (caddr (hash-ref a 'item)))
    (check-equal? (for/list ([x (in-list (extensions-of (car (hash-ref a 'item)) constraint))]) (part-value x constraint "key")) '("c-1"))
    (check-equal? (extension-value (cadr (hash-ref a 'item)) ext:minValue) "1900-01-01")
    (check-equal? (hash-ref (car (extensions-of (cadr (hash-ref a 'item)) ext:maxValue)) '_valueDate)
                  (hasheq 'extension (list (hasheq 'url "http://x/computed"))))
    (check-equal? (list (hash-ref state 'type) (hash-ref state 'repeats) (hash-ref state 'answerValueSet)) '("choice" #t "http://x/states"))
    (check-equal? (hash-ref (car (hash-ref a 'item)) 'maxLength) 40)
    (check-equal? (map finding-severity findings) '(warning warning))          ; `Mine` differs; the last is not found
    (define-values (none refused) (assemble (q "root" (list (hasheq 'linkId "z" 'type "string" 'definition "http://x/nowhere#Z"))) #:resolve (held-by)))
    (check-false none)
    (check-equal? (map finding-code refused) '("not-found"))))
