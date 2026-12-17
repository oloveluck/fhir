#lang racket/base
;;; profile-invariants.rkt — a profile's constraints as the IG Publisher lists them: its
;;; StructureDefinitionRenderer.invOldMode (the `inv`, `inv-key` and `inv-diff` fragments), with
;;; ConstraintInfo, ConstraintVariation, ConstraintKeyComparator, grade, isOwnInvariant and
;;; isInProhibited, read from its source.
;;;
;;; Data:
;;;   An Element is an ElementDefinition (jsexpr); Elements a list of them in order.
;;;   A Constraint is one of an element's `constraint` entries.
;;;   A Variation is (variation constraint ids primary?): a constraint as one or more elements state
;;;   it, and the ids of those elements in order. An Info is (info primary variations): a key's
;;;   primary variation (its own or the core specification's definition) or #f, and the others by
;;;   their hash (expression then human), in insertion order (written in a Java HashMap's order).

(require racket/contract racket/list racket/string
         fhir/kernel/extension-definition
         (only-in fhir/canonical core-definition-url canonical-url)
         (only-in fhir/core/r4/extensions ext:elementdefinition-bestpractice)
         fhir/site/xhtml fhir/site/phrases)

(provide (contract-out
          [invariants-table (->* (hash? (listof hash?)) (#:all-invariants? boolean? #:headings? boolean?) string?)]
          [constraint-key<? (-> string? string? boolean?)]))

(define (ref h k [d #f]) (if (hash? h) (hash-ref h k d) d))
(define (str h k) (let ([v (ref h k)]) (and (string? v) v)))
(define (lst h k) (let ([v (ref h k)]) (if (list? v) v '())))

(struct variation (constraint [ids #:mutable] [primary? #:mutable]))
(struct info ([primary #:mutable] [variations #:mutable]))

;; prohibited-max : the max that prohibits an element
(define prohibited-max "0")

;; in-prohibited? : Element Elements -> boolean   isInProhibited: under an element the snapshot
;; prohibits
(define (in-prohibited? e snapshot)
  (define id (str e 'id))
  (and id (for/or ([p (in-list snapshot)])
            (and (equal? (str p 'max) prohibited-max) (str p 'id) (string-prefix? id (string-append (str p 'id) "."))))))

;; own? : Profile Constraint -> boolean   isOwnInvariant: no source, or the profile's own canonical
(define (own? sd c)
  (define src (str c 'source))
  (or (not src) (equal? (canonical-url src) (canonical-url (or (str sd 'url) "")))))

;; core-source? : Constraint -> boolean   a source that is a core definition of the base
;; specification (`http://hl7.org/fhir/StructureDefinition/<name>`, no further path)
(define core-prefix (core-definition-url ""))
(define (core-source? c)
  (define src (or (str c 'source) ""))
  (and (string-prefix? src core-prefix) (not (string-contains? (substring src (string-length core-prefix)) "/"))))

(define (constraint-hash c)
  (string-append (or (str c 'expression) "null") (or (str c 'human) "null")))

;; add-variation! : Profile Info Constraint string -> void   ConstraintInfo.addVariation
(define (add-variation! sd i c id)
  (cond
    [(or (own? sd c) (core-source? c))
     (unless (info-primary i)
       (define h (constraint-hash c))
       (define existing (assoc h (info-variations i)))
       (define p (if existing (cdr existing) (variation c '() #f)))
       (when existing (set-info-variations! i (remove existing (info-variations i))))
       (set-variation-primary?! p #t)
       (set-info-primary! i p))
     (set-variation-ids! (info-primary i) (append (variation-ids (info-primary i)) (list id)))]
    [else
     (define h (constraint-hash c))
     (define v (cond [(assoc h (info-variations i)) => cdr]
                     [else (let ([v (variation c '() #f)])
                             (set-info-variations! i (append (info-variations i) (list (cons h v))))
                             v)]))
     (set-variation-ids! v (append (variation-ids v) (list id)))]))

;; info-list : Info -> (listof Variation)   the primary first, then the others in a Java HashMap's order
(define (info-list i)
  (define order (hash-map-order (for/list ([kv (in-list (info-variations i))]) (cons (car kv) ""))))
  (append (if (info-primary i) (list (info-primary i)) '())
          (for/list ([h (in-list (map car order))]) (cdr (assoc h (info-variations i))))))

;; constraint-key<? : string string -> boolean   ConstraintKeyComparator, as written: two keys that
;; end in "-<digits>" compare by what stands before the hyphen less its last character, then by the
;; number; others as strings
(define (constraint-key<? a b) (< (key-compare a b) 0))
(define (key-compare a b)
  (define (numbered? s) (regexp-match? #px"^.+-[0-9]+$" s))
  (define (start s) (let ([i (last-hyphen s)]) (substring s 0 (max 0 (sub1 i)))))
  (define (end s) (string->number (substring s (add1 (last-hyphen s)))))
  (cond
    [(and (numbered? a) (numbered? b))
     (if (string=? (start a) (start b))
         (- (end a) (end b))
         (string-compare (start a) (start b)))]
    [else (string-compare a b)]))
(define (last-hyphen s) (for/last ([c (in-string s)] [i (in-naturals)] #:when (char=? c #\-)) i))
(define (string-compare a b) (cond [(string<? a b) -1] [(string=? a b) 0] [else 1]))

;; grade : Constraint -> string
(define best-practice-url (extension-definition-url ext:elementdefinition-bestpractice))
(define (grade c)
  (if (for/or ([x (in-list (lst c 'extension))]) (equal? (str x 'url) best-practice-url))
      (phrase "SDR_BP")
      (or (str c 'severity) "")))

;; ids-text : Variation -> (values string boolean)   getIds and isBold
(define (ids-text v)
  (define src (str (variation-constraint v) 'source))
  (cond [(equal? src (core-definition-url "Element")) (values (phrase "SDR_ALL_ELEM") #t)]
        [(equal? src (core-definition-url "Extension")) (values (phrase "SDR_ALL_EXT") #t)]
        [else (values (string-join (variation-ids v) ", ") #f)]))

;; invariants-table : Profile Elements #:all-invariants? #:headings? -> string   invOldMode over the
;; elements a mode shows: "" when none states a constraint, else the heading and the table, pretty
(define (invariants-table sd elements #:all-invariants? [all? #t] #:headings? [headings? #t])
  (define snapshot (lst (ref sd 'snapshot) 'element))
  (define infos (make-hash))
  (for* ([e (in-list elements)]
         #:unless (equal? (str e 'max) prohibited-max)
         #:unless (in-prohibited? e snapshot)
         [c (in-list (lst e 'constraint))])
    (define k (or (str c 'key) "null"))
    (define i (hash-ref! infos k (lambda () (info #f '()))))
    (add-variation! sd i c (str e 'id)))
  (cond
    [(zero? (hash-count infos)) ""]
    [else
     (define (td . kids) (el "td" '() kids))
     (define (b text) (el "b" '() (list (txt text))))
     (define header
       (el "tr" '() (list (el "td" (list (cons "width" "60")) (list (b (phrase "STRUC_DEF_ID"))))
                          (td (b (phrase "STRUC_DEF_GRADE"))) (td (b (phrase "STRUC_DEF_PATHS")))
                          (td (b (phrase "GENERAL_DESC"))) (td (b (phrase "SEARCH_PAR_EXP"))))))
     (define rows
       (for*/list ([k (in-list (sort (hash-keys infos) constraint-key<?))]
                   [v (in-list (info-list (hash-ref infos k)))]
                   #:when (or all? (own? sd (variation-constraint v))))
         (define c (variation-constraint v))
         (define-values (ids bold?) (ids-text v))
         (el "tr" '()
             (list (td (txt (or (str c 'key) ""))) (td (txt (grade c)))
                   (if bold? (td (b ids)) (td (txt ids)))
                   (apply td (txt (or (str c 'human) ""))
                          (if (str c 'requirements)
                              (list (el "br" '() '()) (txt (phrase "STRUC_DEF_REQUIREMENTS")) (txt ": ")
                                    (txt (str c 'requirements)))
                              '()))
                   (td (el "code" '() (list (txt (or (str c 'expression) "")))))))))
     (compose-xhtml
      (append (if headings? (list (el "h4" '() (list (txt (phrase "STRUC_DEF_CONSTRAINTS"))))) '())
              (list (el "table" (list (cons "class" "list presentation") (cons "data-fhir" "generated-heirarchy"))
                        (cons header rows))))
      #:pretty? #t)]))

(module+ test
  (require rackunit)
  ;; the comparator as written: "dom-2" and "dom-10" by number; "us-core-3" before "us-core-12"
  (check-true (constraint-key<? "dom-2" "dom-10"))
  (check-true (constraint-key<? "ele-1" "obs-6"))
  (check-true (constraint-key<? "abc" "abd"))
  (define sd (hasheq 'url "http://example.org/p" 'snapshot (hasheq 'element '())))
  (define es (list (hasheq 'id "X" 'path "X" 'constraint (list (hasheq 'key "x-1" 'severity "error" 'human "H" 'expression "true")))
                   (hasheq 'id "X.a" 'path "X.a" 'constraint (list (hasheq 'key "x-1" 'severity "error" 'human "H" 'expression "true")))))
  (define html (invariants-table sd es))
  (check-true (string-contains? html "<td>X, X.a</td>"))
  (check-equal? (invariants-table sd (list (hasheq 'id "X" 'path "X"))) ""))
