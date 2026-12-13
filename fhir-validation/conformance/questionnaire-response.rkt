#lang racket/base

;;; questionnaire-response.rkt — a QuestionnaireResponse held to its Questionnaire: pure over the two
;;; JSON values, each rule decided only where the form decides it (fail-open, as the validator is).
;;;
;;; What FHIR R4 says of a response (QuestionnaireResponse, and Questionnaire.item's elements):
;;;   - an item answers an item of the form, by `linkId`, in the place and the order the form has it:
;;;     the items of a group under the group, the items of a question under each ANSWER to it
;;;   - a group holds items and no answer; a display item is not answered
;;;   - a question is answered in ONE item, whose `answer` repeats when the question does; a group
;;;     that repeats is an item for each repetition
;;;   - an answer's value is of the item's type (`choice` a Coding, `open-choice` a Coding or a text,
;;;     `text` a string, `url` a uri)
;;;   - where the item lists `answerOption`s, an answer is one of them; where it names an
;;;     `answerValueSet`, an answer's code is in it (asked of `#:member?`, or read from a value set
;;;     the form contains when that lists its codes)
;;;   - a text is no longer than `maxLength`
;;;   - an item whose `enableWhen` does not hold is not answered; one that is `required` and enabled
;;;     is answered in a response whose status says it is complete (`completed`, `amended`)
;;;
;;; An Enabled is #t | #f | 'unknown: 'unknown when the form's condition is one that is not decided
;;; (a comparison of values that cannot be compared; SDC's `enableWhenExpression`, which is asked
;;; of the caller: `#:enabled-by`, an Expression -> Enabled). A rule that turns on it says nothing
;;; then.
;;;
;;; A Finding is (list severity code path message), as resource-rules.rkt's.

(require racket/contract racket/list racket/string racket/match
         (only-in fhir/kernel/extension-definition extensions-of extension-value extension-definition-url)
         (only-in fhir/questionnaire/sdc/extensions ext:sdc-questionnaire-enableWhenExpression)
         (only-in fhir/questionnaire/sdc/codes code:item-type code:questionnaire-answers-status code:issue-severity code:issue-type))

(provide
 (contract-out
  ;; questionnaire-response-findings : response questionnaire -> (listof Finding)
  ;;   #:member?     : (value-set-canonical coding) -> 'yes | 'no | 'unknown
  ;;   #:enabled-by  : (Expression jsexpr) -> #t | #f | 'unknown   an enableWhenExpression's answer
  [questionnaire-response-findings
   (->* (hash? hash?)
        (#:member? (-> string? hash? (or/c 'yes 'no 'unknown)) #:enabled-by (-> hash? (or/c boolean? 'unknown)))
        (listof list?))]))

(define (finding path fmt . args) (list (code:issue-severity "error") (code:issue-type "invalid") path (apply format fmt args)))

;; ---- the form ------------------------------------------------------------------------------------------
(define (items-of j) (let ([is (hash-ref j 'item '())]) (if (list? is) (filter hash? is) '())))
(define (link item) (hash-ref item 'linkId #f))
(define (item-type item) (hash-ref item 'type #f))
(define (group? item) (equal? (item-type item) (code:item-type "group")))
(define (display? item) (equal? (item-type item) (code:item-type "display")))
(define (repeats? item) (eq? (hash-ref item 'repeats #f) #t))
(define (required? item) (eq? (hash-ref item 'required #f) #t))

;; every-item : form-or-item -> (listof item)   every item at any depth
(define (every-item j) (append-map (lambda (i) (cons i (every-item i))) (items-of j)))


;; ---- values ----------------------------------------------------------------------------------------------
;; value-of : answer-or-option-or-condition prefix -> (cons key value) | #f   its `value[x]` (or
;; `answer[x]`): the element whose name begins with the prefix
(define (value-of h prefix)
  (for/first ([(k v) (in-hash h)] #:when (let ([s (symbol->string k)])
                                           (and (> (string-length s) (string-length prefix))
                                                (string=? (substring s 0 (string-length prefix)) prefix)
                                                (char-upper-case? (string-ref s (string-length prefix))))))
    (cons (substring (symbol->string k) (string-length prefix)) v)))

;; the value types an item's type takes (R4's item types)
(define type-values
  (hash (code:item-type "boolean") '("Boolean") (code:item-type "decimal") '("Decimal")
        (code:item-type "integer") '("Integer") (code:item-type "date") '("Date")
        (code:item-type "dateTime") '("DateTime") (code:item-type "time") '("Time")
        (code:item-type "string") '("String") (code:item-type "text") '("String")
        (code:item-type "url") '("Uri") (code:item-type "choice") '("Coding")
        (code:item-type "open-choice") '("Coding" "String") (code:item-type "attachment") '("Attachment")
        (code:item-type "reference") '("Reference") (code:item-type "quantity") '("Quantity")))

;; same-value : Type value Type value -> #t | #f | 'unknown   two values as a form compares them: a
;; Coding by code and, where both name one, system; a Quantity by value and unit code; a number by
;; its value; anything else as it is written
(define (same-value ta a tb b)
  (cond
    [(and (equal? ta "Coding") (equal? tb "Coding") (hash? a) (hash? b))
     (and (equal? (hash-ref a 'code #f) (hash-ref b 'code #f))
          (let ([sa (hash-ref a 'system #f)] [sb (hash-ref b 'system #f)]) (or (not sa) (not sb) (equal? sa sb))))]
    [(and (equal? ta "Quantity") (equal? tb "Quantity") (hash? a) (hash? b))
     (and (real? (hash-ref a 'value #f)) (real? (hash-ref b 'value #f)) (= (hash-ref a 'value) (hash-ref b 'value))
          (equal? (or (hash-ref a 'code #f) (hash-ref a 'unit #f)) (or (hash-ref b 'code #f) (hash-ref b 'unit #f))))]
    [(and (equal? ta "Reference") (equal? tb "Reference") (hash? a) (hash? b)) (equal? (hash-ref a 'reference #f) (hash-ref b 'reference #f))]
    [(and (real? a) (real? b)) (= a b)]
    [(not (equal? ta tb)) 'unknown]
    [else (equal? a b)]))

;; ordered : Type value Type value -> -1 | 0 | 1 | 'unknown   for the operators that order
(define (ordered ta a tb b)
  (define (sign n) (cond [(< n 0) -1] [(> n 0) 1] [else 0]))
  (cond
    [(and (real? a) (real? b)) (sign (- a b))]
    [(and (equal? ta "Quantity") (equal? tb "Quantity") (hash? a) (hash? b)
          (real? (hash-ref a 'value #f)) (real? (hash-ref b 'value #f))
          (equal? (or (hash-ref a 'code #f) (hash-ref a 'unit #f)) (or (hash-ref b 'code #f) (hash-ref b 'unit #f))))
     (sign (- (hash-ref a 'value) (hash-ref b 'value)))]
    ;; dates and times written to the same precision order as their texts do
    [(and (equal? ta tb) (member ta '("Date" "DateTime" "Time" "String")) (string? a) (string? b)
          (or (equal? ta "String") (= (string-length a) (string-length b))))
     (cond [(string<? a b) -1] [(string<? b a) 1] [else 0])]
    [else 'unknown]))

;; ---- enableWhen ------------------------------------------------------------------------------------------
;; answers-by-link : response form -> (hash linkId -> (listof answer))   the answers of the response,
;; by the item they answer: those of items that stand where the form has them. An item put
;; elsewhere answers nothing (a condition on its question reads it as not answered).
(define (answers-by-link r q)
  (define table (make-hash))
  (let walk ([j r] [form q])
    (for ([i (in-list (items-of j))])
      (define qi (for/first ([c (in-list (items-of form))] #:when (equal? (link c) (link i))) c))
      (when (and qi (link i))
        (define as (let ([a (hash-ref i 'answer '())]) (if (list? a) (filter hash? a) '())))
        (hash-update! table (link i) (lambda (old) (append old as)) '())
        (for ([a (in-list as)]) (walk a qi))
        (walk i qi))))
  table)

;; condition-holds : enableWhen answers -> Enabled
(define (condition-holds c answers)
  (define given (filter values (map (lambda (a) (value-of a "value")) (hash-ref answers (hash-ref c 'question #f) '()))))
  (define expected (value-of c "answer"))
  (define op (hash-ref c 'operator #f))
  ;; any : (Type value -> boolean|'unknown) -> Enabled   does some answer satisfy it
  (define (any test)
    (define rs (map (lambda (g) (test (car g) (cdr g))) given))
    (cond [(memq #t rs) #t] [(memq 'unknown rs) 'unknown] [else #f]))
  (define (by-order ok?)
    (any (lambda (t v) (let ([o (ordered t v (car expected) (cdr expected))]) (if (eq? o 'unknown) 'unknown (ok? o))))))
  (cond
    [(not expected) 'unknown]
    [(equal? op "exists") (if (boolean? (cdr expected)) (eq? (pair? given) (cdr expected)) 'unknown)]
    ;; a question with no answer satisfies no comparison, `!=` included (R4's wording of `!=` can be
    ;; read either way; R5 and HL7's validator read it so)
    [(null? given) #f]
    [(equal? op "=") (any (lambda (t v) (same-value t v (car expected) (cdr expected))))]
    [(equal? op "!=") (let ([e (any (lambda (t v) (same-value t v (car expected) (cdr expected))))]) (if (eq? e 'unknown) 'unknown (not e)))]
    [(equal? op ">") (by-order (lambda (o) (> o 0)))]
    [(equal? op "<") (by-order (lambda (o) (< o 0)))]
    [(equal? op ">=") (by-order (lambda (o) (>= o 0)))]
    [(equal? op "<=") (by-order (lambda (o) (<= o 0)))]
    [else 'unknown]))

;; enabled : item answers (Expression -> Enabled) -> Enabled   by the item's own conditions (a
;; parent's are the caller's): its enableWhenExpression when it has one, else its enableWhen
(define (enabled item answers enabled-by)
  (define cs (let ([c (hash-ref item 'enableWhen '())]) (if (list? c) (filter hash? c) '())))
  (cond
    ;; SDC's extension, by its definition in the guide's package (generated: no url written here)
    [(pair? (extensions-of item ext:sdc-questionnaire-enableWhenExpression))
     (let ([x (extension-value item ext:sdc-questionnaire-enableWhenExpression)]) (if (hash? x) (enabled-by x) 'unknown))]
    [(null? cs) #t]
    [else
     (define rs (map (lambda (c) (condition-holds c answers)) cs))
     (if (equal? (hash-ref item 'enableBehavior #f) "any")
         (cond [(memq #t rs) #t] [(memq 'unknown rs) 'unknown] [else #f])
         (cond [(memq #f rs) #f] [(memq 'unknown rs) 'unknown] [else #t]))]))

;; ---- value sets a form contains ----------------------------------------------------------------------------
;; contained-codes : form "#id" -> (listof (cons system code)) | #f   a contained value set's codes,
;; when it states them: an expansion, or a compose of listed concepts alone
(define (contained-codes q ref)
  (define vs (for/first ([c (in-list (let ([cs (hash-ref q 'contained '())]) (if (list? cs) cs '())))]
                         #:when (and (hash? c) (equal? (hash-ref c 'id #f) (substring ref 1))))
               c))
  (define (listed contains)
    (append-map (lambda (c) (cons (cons (hash-ref c 'system #f) (hash-ref c 'code #f)) (listed (hash-ref c 'contains '())))) contains))
  (cond
    [(not vs) #f]
    [(pair? (hash-ref (hash-ref vs 'expansion (hasheq)) 'contains '())) (listed (hash-ref (hash-ref vs 'expansion) 'contains))]
    [else
     (define compose (hash-ref vs 'compose (hasheq)))
     (define includes (hash-ref compose 'include '()))
     (and (pair? includes) (null? (hash-ref compose 'exclude '()))
          (andmap (lambda (i) (and (pair? (hash-ref i 'concept '())) (not (hash-has-key? i 'filter)) (not (hash-has-key? i 'valueSet)))) includes)
          (append-map (lambda (i) (map (lambda (c) (cons (hash-ref i 'system #f) (hash-ref c 'code #f))) (hash-ref i 'concept))) includes))]))

;; ---- the response against the form ---------------------------------------------------------------------------
(define (questionnaire-response-findings r q #:member? [member? (lambda (_vs _coding) 'unknown)]
                                         #:enabled-by [enabled-by (lambda (_expression) 'unknown)])
  (define answers (answers-by-link r q))
  (define complete? (and (member (hash-ref r 'status #f) (list (code:questionnaire-answers-status "completed")
                                                               (code:questionnaire-answers-status "amended"))) #t))
  (define known (for/hash ([i (in-list (every-item q))] #:when (link i)) (values (link i) i)))

  ;; in-value-set : canonical coding -> 'yes | 'no | 'unknown
  (define (in-value-set vs coding)
    (cond
      [(and (string? vs) (> (string-length vs) 1) (char=? (string-ref vs 0) #\#))
       (define codes (contained-codes q vs))
       (cond [(not codes)
              ;; a contained value set that does not list its codes but has a canonical (a guide's
              ;; own value set, carried along): asked as that canonical
              (define url (for/first ([c (in-list (let ([cs (hash-ref q 'contained '())]) (if (list? cs) cs '())))]
                                      #:when (and (hash? c) (equal? (hash-ref c 'id #f) (substring vs 1))))
                            (hash-ref c 'url #f)))
              (if (string? url) (member? url coding) 'unknown)]
             [(for/or ([c (in-list codes)])
                (and (equal? (cdr c) (hash-ref coding 'code #f))
                     (or (not (car c)) (not (hash-ref coding 'system #f)) (equal? (car c) (hash-ref coding 'system)))))
              'yes]
             [else 'no])]
      [(string? vs) (member? vs coding)]
      [else 'unknown]))

  ;; answer-findings : item answer path -> (listof Finding)   one answer to a question
  (define (answer-findings item a path)
    (define v (value-of a "value"))
    (define allowed (hash-ref type-values (item-type item) #f))
    (define options (let ([os (hash-ref item 'answerOption '())]) (if (list? os) (filter values (map (lambda (o) (value-of o "value")) (filter hash? os))) '())))
    (append
     (cond
       [(not v) '()]
       [(and allowed (not (member (car v) allowed)))
        (list (finding path "the answer to '~a' is a ~a, and the item is of type ~a (value~a)"
                       (link item) (string-append "value" (car v)) (item-type item) (car allowed)))]
       ;; a free text answers an open choice whatever its options
       [(and (equal? (item-type item) (code:item-type "open-choice")) (equal? (car v) "String")) '()]
       [(pair? options)
        (define hits (map (lambda (o) (same-value (car v) (cdr v) (car o) (cdr o))) options))
        (if (or (memq #t hits) (memq 'unknown hits))
            '()
            (list (finding path "the answer to '~a' is none of the item's answer options" (link item))))]
       [(and (equal? (car v) "Coding") (hash? (cdr v)) (hash-ref item 'answerValueSet #f))
        (if (eq? (in-value-set (hash-ref item 'answerValueSet) (cdr v)) 'no)
            (list (finding path "the answer to '~a', ~a, is not in the item's value set ~a"
                           (link item) (hash-ref (cdr v) 'code #f) (hash-ref item 'answerValueSet)))
            '())]
       [else '()])
     (if (and v (equal? (car v) "String") (string? (cdr v)) (exact-nonnegative-integer? (hash-ref item 'maxLength #f))
              (> (string-length (cdr v)) (hash-ref item 'maxLength)))
         (list (finding path "the answer to '~a' is ~a characters, and the item allows ~a" (link item) (string-length (cdr v)) (hash-ref item 'maxLength)))
         '())
     ;; the items of a question are under each answer to it
     (level (items-of a) (items-of item) path #t)))

  ;; level : response-items form-items path Enabled -> (listof Finding)   the items in one place of
  ;; the response against the form's items of that place; `open` is whether the place is enabled
  (define (level ritems qitems path open)
    (define here (for/hash ([i (in-list qitems)] #:when (link i)) (values (link i) i)))
    (define position (for/hash ([i (in-list qitems)] [n (in-naturals)] #:when (link i)) (values (link i) n)))
    (define indexed (for/list ([ri (in-list ritems)] [n (in-naturals)]) (cons (format "~a.item[~a]" path n) ri)))
    (append
     ;; an item the form does not have here
     (for/list ([p+ri (in-list indexed)] #:unless (hash-ref here (link (cdr p+ri)) #f))
       (if (hash-ref known (link (cdr p+ri)) #f)
           (finding (car p+ri) "item '~a' is not in this place of the questionnaire" (link (cdr p+ri)))
           (finding (car p+ri) "the questionnaire has no item with linkId '~a'" (link (cdr p+ri)))))
     ;; the form's order
     (let loop ([rest indexed] [last -1])
       (cond [(null? rest) '()]
             [else
              (define n (hash-ref position (link (cdr (car rest))) #f))
              (cond [(not n) (loop (cdr rest) last)]
                    [(< n last) (list (finding (car (car rest)) "item '~a' comes before an item the questionnaire puts after it" (link (cdr (car rest)))))]
                    [else (loop (cdr rest) n)])]))
     ;; each item of the form, with the response's items for it
     (append*
      (for/list ([qi (in-list qitems)] #:when (link qi))
        (define mine (filter (lambda (p+ri) (equal? (link (cdr p+ri)) (link qi))) indexed))
        (define on (let ([e (enabled qi answers enabled-by)]) (cond [(eq? open #f) #f] [(eq? e #f) #f] [(or (eq? open 'unknown) (eq? e 'unknown)) 'unknown] [else #t])))
        (define (answers-in ri) (let ([a (hash-ref ri 'answer '())]) (if (list? a) (filter hash? a) '())))
        (define answered? (if (group? qi) (pair? mine) (ormap (lambda (p+ri) (pair? (answers-in (cdr p+ri)))) mine)))
        (append
         (cond
           [(and (eq? on #f) answered?)
            (list (finding (car (car mine)) "item '~a' is answered, and the questionnaire's enableWhen for it does not hold" (link qi)))]
           [(and (eq? on #t) complete? (required? qi) (not answered?) (not (display? qi)))
            (list (finding path "item '~a' is required and has no answer" (link qi)))]
           [else '()])
         (cond
           [(group? qi)
            (append
             (if (and (pair? mine) (pair? (cdr mine)) (not (repeats? qi)))
                 (list (finding (car (cadr mine)) "group '~a' does not repeat, and the response has ~a of it" (link qi) (length mine)))
                 '())
             (append*
              (for/list ([p+ri (in-list mine)])
                (append
                 (if (pair? (answers-in (cdr p+ri)))
                     (list (finding (car p+ri) "item '~a' is a group: it holds items, not an answer" (link qi)))
                     '())
                 (level (items-of (cdr p+ri)) (items-of qi) (car p+ri) on)))))]
           [(display? qi)
            (for/list ([p+ri (in-list mine)] #:when (pair? (answers-in (cdr p+ri))))
              (finding (car p+ri) "item '~a' is text to display: it has no answer" (link qi)))]
           [else
            (append
             (if (and (pair? mine) (pair? (cdr mine)))
                 (list (finding (car (cadr mine)) "question '~a' is answered in ~a items: its answers go in one" (link qi) (length mine)))
                 '())
             (append*
              (for/list ([p+ri (in-list mine)])
                (define as (answers-in (cdr p+ri)))
                (append
                 (if (and (pair? as) (pair? (cdr as)) (not (repeats? qi)))
                     (list (finding (car p+ri) "question '~a' does not repeat, and has ~a answers" (link qi) (length as)))
                     '())
                 (append* (for/list ([a (in-list as)] [n (in-naturals)]) (answer-findings qi a (format "~a.answer[~a]" (car p+ri) n))))))))]))))))

  (level (items-of r) (items-of q) "QuestionnaireResponse" #t))

(module+ test
  (require rackunit)
  (define (q . items) (hasheq 'resourceType "Questionnaire" 'url "http://x/Questionnaire/q" 'item items))
  (define (item id type . more) (apply hash-set* (hasheq 'linkId id 'type type) more))
  (define (r status . items) (hasheq 'resourceType "QuestionnaireResponse" 'status status 'questionnaire "http://x/Questionnaire/q" 'item items))
  (define (ri id . answers) (if (null? answers) (hasheq 'linkId id) (hasheq 'linkId id 'answer answers)))
  (define (said fs) (map (lambda (f) (list (caddr f) (cadddr f))) fs))
  (define (paths fs) (map caddr fs))
  (define form
    (q (item "name" "string" 'required #t 'maxLength 5)
       (item "sex" "choice" 'answerOption (list (hasheq 'valueCoding (hasheq 'system "http://s" 'code "f")) (hasheq 'valueCoding (hasheq 'system "http://s" 'code "m"))))
       (item "pregnant" "boolean" 'enableWhen (list (hasheq 'question "sex" 'operator "=" 'answerCoding (hasheq 'system "http://s" 'code "f"))))
       (item "visits" "group" 'repeats #t 'item (list (item "when" "date") (item "note" "text" 'repeats #t)))
       (item "weight" "decimal" 'item (list (item "unit" "open-choice" 'answerOption (list (hasheq 'valueCoding (hasheq 'code "kg"))))))
       (item "about" "display")))
  (define (check r) (questionnaire-response-findings r form))
  ;; a response in the form's shape says nothing
  (check-equal? (check (r "completed" (ri "name" (hasheq 'valueString "Ann")) (ri "sex" (hasheq 'valueCoding (hasheq 'system "http://s" 'code "f")))
                          (ri "pregnant" (hasheq 'valueBoolean #f))
                          (hasheq 'linkId "visits" 'item (list (ri "when" (hasheq 'valueDate "2024-01-01")) (ri "note" (hasheq 'valueString "a") (hasheq 'valueString "b"))))
                          (hasheq 'linkId "visits" 'item (list (ri "when" (hasheq 'valueDate "2024-02-01"))))
                          (ri "weight" (hasheq 'valueDecimal 70.5 'item (list (ri "unit" (hasheq 'valueString "stone")))))))
                '())
  ;; an item the form lacks; one in another place; out of the form's order
  (check-equal? (paths (check (r "in-progress" (ri "nme" (hasheq 'valueString "x"))))) '("QuestionnaireResponse.item[0]"))
  (check-regexp-match #rx"no item with linkId 'nme'" (cadddr (car (check (r "in-progress" (ri "nme"))))))
  (check-regexp-match #rx"'when' is not in this place" (cadddr (car (check (r "in-progress" (ri "when" (hasheq 'valueDate "2024-01-01")))))))
  (check-regexp-match #rx"'name' comes before"
                      (cadddr (car (check (r "in-progress" (ri "sex" (hasheq 'valueCoding (hasheq 'system "http://s" 'code "m"))) (ri "name" (hasheq 'valueString "Ann")))))))
  ;; required, only of a response that says it is complete
  (check-regexp-match #rx"'name' is required" (cadddr (car (check (r "completed")))))
  (check-equal? (check (r "in-progress")) '())
  ;; a question does not repeat; it is answered in one item; a group holds no answer and may not repeat
  (check-regexp-match #rx"does not repeat, and has 2 answers" (cadddr (car (check (r "in-progress" (ri "name" (hasheq 'valueString "a") (hasheq 'valueString "b")))))))
  (check-regexp-match #rx"answered in 2 items" (cadddr (car (check (r "in-progress" (ri "name" (hasheq 'valueString "a")) (ri "name" (hasheq 'valueString "b")))))))
  (check-regexp-match #rx"is a group" (cadddr (car (check (r "in-progress" (ri "visits" (hasheq 'valueString "x")))))))
  ;; the answer's type, its options, its length
  (check-regexp-match #rx"is a valueString, and the item is of type choice" (cadddr (car (check (r "in-progress" (ri "sex" (hasheq 'valueString "f")))))))
  (check-regexp-match #rx"none of the item's answer options" (cadddr (car (check (r "in-progress" (ri "sex" (hasheq 'valueCoding (hasheq 'system "http://s" 'code "x"))))))))
  (check-regexp-match #rx"is 6 characters" (cadddr (car (check (r "in-progress" (ri "name" (hasheq 'valueString "Annika")))))))
  (check-regexp-match #rx"none of the item's answer options"
                      (cadddr (car (check (r "in-progress" (ri "weight" (hasheq 'valueDecimal 70 'item (list (ri "unit" (hasheq 'valueCoding (hasheq 'code "lb")))))))))))
  ;; an item whose condition does not hold is not answered; a condition that cannot be decided decides nothing
  (check-regexp-match #rx"'pregnant' is answered, and the questionnaire's enableWhen"
                      (cadddr (car (check (r "in-progress" (ri "sex" (hasheq 'valueCoding (hasheq 'system "http://s" 'code "m"))) (ri "pregnant" (hasheq 'valueBoolean #f)))))))
  (check-equal? (condition-holds (hasheq 'question "n" 'operator ">" 'answerInteger 3) (make-hash (list (cons "n" (list (hasheq 'valueInteger 5)))))) #t)
  (check-equal? (condition-holds (hasheq 'question "n" 'operator "exists" 'answerBoolean #f) (make-hash)) #t)
  (check-equal? (condition-holds (hasheq 'question "n" 'operator "!=" 'answerInteger 3) (make-hash)) #f)
  (check-equal? (condition-holds (hasheq 'question "n" 'operator "!=" 'answerInteger 3) (make-hash (list (cons "n" (list (hasheq 'valueInteger 4)))))) #t)
  (check-equal? (condition-holds (hasheq 'question "n" 'operator "=" 'answerInteger 3) (make-hash (list (cons "n" (list (hasheq 'valueString "3")))))) 'unknown)
  ;; an answer counts for a condition only where the form has its item
  (check-equal? (hash-ref (answers-by-link (r "in-progress" (ri "when" (hasheq 'valueDate "2024-01-01"))) form) "when" '()) '())
  (check-equal? (length (hash-ref (answers-by-link (r "in-progress" (hasheq 'linkId "visits" 'item (list (ri "when" (hasheq 'valueDate "2024-01-01"))))) form) "when")) 1)
  ;; an enableWhenExpression is the caller's to answer
  (define by-expression
    (item "x" "string" 'extension (list (hasheq 'url (extension-definition-url ext:sdc-questionnaire-enableWhenExpression)
                                                'valueExpression (hasheq 'language "text/fhirpath" 'expression "false")))))
  (check-equal? (enabled by-expression (make-hash) (lambda (e) 'unknown)) 'unknown)
  (check-equal? (enabled by-expression (make-hash) (lambda (e) (equal? (hash-ref e 'expression) "true"))) #f)
  (check-regexp-match #rx"'x' is answered, and the questionnaire's enableWhen"
                      (cadddr (car (questionnaire-response-findings (r "in-progress" (ri "x" (hasheq 'valueString "a"))) (q by-expression)
                                                                    #:enabled-by (lambda (e) #f)))))
  ;; a value set: the form's own, when it lists its codes; another's as the caller says
  (define with-set
    (hash-set (q (item "c" "choice" 'answerValueSet "#vs") (item "d" "choice" 'answerValueSet "http://x/vs"))
              'contained (list (hasheq 'resourceType "ValueSet" 'id "vs" 'compose (hasheq 'include (list (hasheq 'system "http://s" 'concept (list (hasheq 'code "a")))))))))
  (define (check-set response member?) (questionnaire-response-findings response with-set #:member? member?))
  (check-equal? (check-set (r "in-progress" (ri "c" (hasheq 'valueCoding (hasheq 'system "http://s" 'code "a")))) (lambda (vs c) 'unknown)) '())
  (check-regexp-match #rx"is not in the item's value set #vs"
                      (cadddr (car (check-set (r "in-progress" (ri "c" (hasheq 'valueCoding (hasheq 'system "http://s" 'code "b")))) (lambda (vs c) 'unknown)))))
  (check-equal? (check-set (r "in-progress" (ri "d" (hasheq 'valueCoding (hasheq 'code "z")))) (lambda (vs c) 'unknown)) '())
  (check-equal? (length (check-set (r "in-progress" (ri "d" (hasheq 'valueCoding (hasheq 'code "z")))) (lambda (vs c) 'no))) 1))
