#lang racket/base

;;; structure.rkt — what a resource of a type or profile holds, as data a client builds classes, a
;;; schema or a language from (clients/python: `FhirContext.model` makes pydantic classes of it;
;;; fhir-validation's ig/: `#lang fhir/ig <guide>` takes a guide's words from it).
;;;
;;; A StructureDefinition's snapshot is a flat list of ElementDefinitions by path. A class wants the
;;; tree: the resource, the backbone elements inside it, the datatypes its elements are of, each
;;; with its fields. This module reads the one from the other, pure over the definition and the two
;;; procedures it is given (a type's own definition is found through fhir/sd/element-index).
;;;
;;; A Structure is (hasheq 'root name 'type string 'url string 'profile boolean 'shapes (hasheq name-symbol Shape)):
;;; `profile` says the definition constrains its type (a resource of the type is not thereby one of it).
;;; A Shape is (hasheq 'name string            ; a class's name: "Patient", "PatientContact", "HumanName"
;;;                    'type string            ; the FHIR type its values are of
;;;                    'kind string            ; "resource" | "backbone" | "datatype"
;;;                    'doc string
;;;                    'elements (listof Field))     ; in the definition's order
;;; A Field is a hasheq of
;;;   'name string       the JSON key: "birthDate"; a member of a choice by its own key, "valueQuantity"
;;;   'min natural       0 for a choice's member (the choice's own minimum is 'choiceMin)
;;;   'max string        "1", "*", or a number
;;;   'many boolean      written as a JSON array: the TYPE lets it repeat (a profile that allows one
;;;                      entry of a repeating element still has a list of one)
;;;   'type TypeRef
;;;   'short string
;;;   and, when they apply: 'mustSupport #t, 'modifier #t, 'choice "value[x]", 'choiceMin natural,
;;;   'codes (listof string)        a code under a required binding to a few codes: the codes
;;;   'binding (hasheq 'strength s 'valueSet url ['codings (listof Coding)])
;;;   'fixed jsexpr | 'pattern jsexpr   the value the definition assigns
;;;   'targets (listof string)      what a Reference may point to
;;;   'slices (listof (hasheq 'name s 'min n 'max s ['profile url] ['shape name] ['holds …]))   see `slices` below
;;; A TypeRef is one of
;;;   (hasheq 'primitive code)     a FHIR primitive: "string", "code", "dateTime", "decimal"
;;;   (hasheq 'shape name)         another Shape of the Structure
;;;   (hasheq 'any type)           any resource (`contained`, a Bundle entry's), or a type with no definition here

(require racket/contract racket/list racket/string
         (only-in fhir/sd/snapshot shipped-snapshot generate-snapshot)
         (only-in fhir/sd/element-index make-element-index index-elements index-by-id index-root child-elements slices-of
                  type-index extension-index))

(provide
 (contract-out
  ;; structure-of : SD [#:compact? b] [#:codes (value-set-url -> (listof Coding) | #f)] -> Structure
  ;; `compact?`: only what the definition requires or marks must-support (where it marks nothing:
  ;; what FHIR puts in a summary), and no id or extension inside a datatype.
  ;; `codes`: the codes of a value set when they can all be listed, else #f.
  ;; `resolve`: the StructureDefinition a canonical names (an Extension a slice is typed with), else #f.
  [structure-of (->* (hash?) (#:compact? boolean? #:codes (-> string? (or/c list? #f)) #:resolve (-> string? (or/c hash? #f))) hash?)]))

(define code-limit 64)       ; more codes than this are not listed as a field's `codes`
(define coding-limit 24)     ; nor more codings than this under a `binding`

;; ---- reading an ElementDefinition ------------------------------------------------------------------
;; last-step : path -> string   "Patient.contact.name" -> "name"
(define (last-step path) (last (string-split path ".")))

;; type-code : ElementDefinition.type -> string   the type's code as FHIR names it; R4 writes the
;; primitives' own values (and Resource.id) as FHIRPath System types, with the FHIR type beside
(define (type-code t)
  (define code (hash-ref t 'code ""))
  (define stated
    (for/first ([x (in-list (hash-ref t 'extension '()))]
                #:when (regexp-match? #rx"structuredefinition-fhir-type$" (hash-ref x 'url "")))
      (or (hash-ref x 'valueUrl #f) (hash-ref x 'valueUri #f) (hash-ref x 'valueString #f))))
  (cond [stated stated]
        [(regexp-match #rx"^http://hl7.org/fhirpath/System\\.(.*)$" code)
         => (lambda (m) (hash-ref system-types (cadr m) "string"))]
        [else code]))

(define system-types
  (hash "String" "string" "Boolean" "boolean" "Date" "date" "DateTime" "dateTime" "Decimal" "decimal"
        "Integer" "integer" "Time" "time"))

;; primitive-code? : string -> boolean   FHIR's primitives are the types named in lower case
(define (primitive-code? code) (and (positive? (string-length code)) (char-lower-case? (string-ref code 0))))

;; assigned : ElementDefinition prefix -> jsexpr | #f   the value under fixed[x] or pattern[x]
(define (assigned e prefix)
  (for/first ([(k v) (in-hash e)]
              #:when (let ([s (symbol->string k)])
                       (and (> (string-length s) (string-length prefix)) (string-prefix? s prefix)
                            (char-upper-case? (string-ref s (string-length prefix))))))
    v))

;; type-slice? : ElementDefinition -> boolean   a slice of a choice by one of its types (id "…value[x]:valueQuantity")
(define (type-slice? e) (regexp-match? #rx"\\[x\\]:[^.:]+$" (hash-ref e 'id "")))

;; capitalized : string -> string   "valueQuantity" names its type so: "quantity" is no member
(define (capitalized s) (if (string=? s "") s (string-append (string (char-upcase (string-ref s 0))) (substring s 1))))

;; class-name : string -> string   a name a class can have: letters, digits and _, not starting with a digit
(define (class-name s)
  (define cleaned (regexp-replace* #rx"[^A-Za-z0-9_]+" s ""))
  (cond [(string=? cleaned "") "Resource"]
        [(char-numeric? (string-ref cleaned 0)) (string-append "_" cleaned)]
        [else cleaned]))

;; ---- what compact leaves out -------------------------------------------------------------------------
;; what a resource carries about itself, and what any element may carry: neither is what a
;; resource is about
(define resource-framework '("meta" "implicitRules" "language" "text" "contained" "extension" "modifierExtension"))
(define element-framework '("id" "extension" "modifierExtension"))

;; wanted? : ElementDefinition -> boolean   the definition requires it or marks it must-support
(define (wanted? e) (or (positive? (hash-ref e 'min 0)) (and (hash-ref e 'mustSupport #f) #t)))

;; kept? : ElementDefinition root? marks-must-support? in-a-slice? compact? -> boolean
;; `in-a-slice?`: a slice of an element above it requires it or marks it must-support
(define (kept? e root? marks? in-a-slice? compact?)
  (define name (last-step (hash-ref e 'path)))
  (cond [(equal? (hash-ref e 'max "1") "0") #f]                    ; the definition forbids it
        [(not compact?) #t]
        [(or (wanted? e) in-a-slice?) #t]
        [(and root? (equal? name "id")) #t]
        [marks? #f]
        [(member name (if root? resource-framework element-framework)) #f]
        [else (and (hash-ref e 'isSummary #f) #t)]))

;; ---- the structure -------------------------------------------------------------------------------------
(define (structure-of sd #:compact? [compact? #f] #:codes [codes (lambda (_) #f)] #:resolve [resolve (lambda (_) #f)])
  (structure-in sd compact? codes resolve (make-hash)))

;; structure-in : SD compact? codes resolve making -> Structure
;; `making`: canonical -> the Structure made of it in this call (or 'making while it is being made):
;; an Extension a slice is typed with is read once, and one that holds itself is not read again
(define (structure-in sd compact? codes resolve making)
  (define snapshot (or (shipped-snapshot sd) (generate-snapshot (hash-remove sd 'snapshot))))
  (unless (and (list? snapshot) (pair? snapshot))
    (raise-user-error 'structure "~a has no elements to read (its base definition is not in context)"
                      (or (hash-ref sd 'url #f) (hash-ref sd 'name "the definition"))))
  (define idx (make-element-index snapshot))
  (define type (hash-ref sd 'type (hash-ref (index-root idx) 'path)))
  (define constraint? (equal? (hash-ref sd 'derivation #f) "constraint"))
  (define root-name
    (let ([n (class-name (hash-ref sd 'name type))])
      (if (and constraint? (equal? n type)) (string-append n "Profile") n)))
  (define shapes (make-hasheq))            ; name-symbol -> Shape (or 'building while its fields are read)

  ;; how the classes of an index's elements are named: (cons prefix steps-to-skip). The definition's
  ;; own elements after its name; a datatype's after the datatype's; a slice's after the slice's.
  (define naming (make-hasheq))
  (hash-set! naming idx (cons root-name 1))
  ;; inline-name : element-index path -> string   the class of a backbone element, named by where it is
  ;; (a choice left to one type by that member's name: "…ValueQuantity", given the type's code)
  (define (inline-name index path [code #f])
    (define named (hash-ref naming index (lambda () (cons root-name 1))))
    (define steps
      (let ([steps (string-split path ".")])
        (if (and code (pair? steps) (regexp-match? #rx"\\[x\\]$" (last steps)))
            (append (drop-right steps 1)
                    (list (string-append (regexp-replace #rx"\\[x\\]$" (last steps) "") (capitalized code))))
            steps)))
    (string-append (car named)
                   (apply string-append (map (lambda (s) (capitalized (class-name s))) (list-tail steps (min (cdr named) (length steps)))))))

  ;; wanted-in-slices : element-index -> (hash path (listof type-code))   what the slices of an
  ;; index want of the elements inside them, by the element's path ("Observation.component.value[x]"):
  ;; the types they allow there. A slice of a choice by type (`value[x]:valueQuantity`) says the
  ;; types more narrowly than the choice it slices, and is believed.
  (define wanted-tables (make-hasheq))
  (define (wanted-in-slices index)
    (hash-ref! wanted-tables index
               (lambda ()
                 (define-values (by-type by-element)
                   (for/fold ([by-type (hash)] [by-element (hash)])
                             ([e (in-list (index-elements index))]
                              #:when (regexp-match? #rx":" (hash-ref e 'id ""))
                              #:when (wanted? e))
                     (define types (map type-code (hash-ref e 'type '())))
                     (define (with table) (hash-update table (hash-ref e 'path) (lambda (ts) (remove-duplicates (append ts types))) '()))
                     (if (type-slice? e) (values (with by-type) by-element) (values by-type (with by-element)))))
                 (for/fold ([found by-element]) ([(path types) (in-hash by-type)]) (hash-set found path types)))))
  (define marked (make-hasheq))            ; element-index -> does it mark any element must-support?
  (define (marks? index)
    (hash-ref! marked index (lambda () (and (for/or ([e (in-list (index-elements index))]) (hash-ref e 'mustSupport #f)) #t))))
  ;; named-slices : element-index path -> (listof ElementDefinition)   the slices a class can be
  ;; made of: not a choice's slices by type (those are the choice's members), not a forbidden one
  (define (named-slices index e)
    (for/list ([s (in-list (own-slices index e))]
               #:unless (type-slice? s)
               #:unless (equal? (hash-ref s 'max "*") "0"))
      s))
  ;; own-slices : element-index ElementDefinition -> (listof ElementDefinition)   the slices of this
  ;; element (an index lists slices by path, and an element inside a slice has the path of the one outside)
  (define (own-slices index e)
    (define mine (string-append (hash-ref e 'id (hash-ref e 'path)) ":"))
    (for/list ([s (in-list (slices-of index (hash-ref e 'path)))]
               #:when (let ([id (hash-ref s 'id "")])
                        (and (string-prefix? id mine) (not (regexp-match? #rx"[.]" (substring id (string-length mine)))))))
      s))

  ;; shape! : name element-index path type kind doc root? -> name   the Shape of the elements under
  ;; `path`, made once (a name being made is answered as it is: Extension holds Extensions)
  (define (shape! name index path type kind doc root?)
    (define key (string->symbol name))
    (unless (hash-has-key? shapes key)
      (hash-set! shapes key 'building)
      (define in-slices (wanted-in-slices index))
      (define fields
        (append* (for/list ([e (in-list (child-elements index path))]
                            #:when (kept? e root? (marks? index)
                                          (or (hash-has-key? in-slices (hash-ref e 'path))
                                              (pair? (named-slices index e)))
                                          compact?))
                   (fields-of e index root?))))
      (hash-set! shapes key (hasheq 'name name 'type type 'kind kind 'doc doc 'elements fields)))
    name)

  ;; datatype! : type-code -> TypeRef   the datatype's own Shape, shared by every element of the type
  (define (datatype! code)
    (define index (if (equal? code "Extension") (extension-index) (type-index code)))
    (cond [(not index) (hasheq 'any code)]
          [else
           (define root (index-root index))
           (define name (if (and (not constraint?) (equal? code type)) root-name (class-name code)))
           (hash-ref! naming index (lambda () (cons name 1)))
           (hasheq 'shape (shape! name index (hash-ref root 'path code) code "datatype" (hash-ref root 'short code) #f))]))

  ;; slice-index : element-index ElementDefinition -> element-index   one slice's elements as an
  ;; index of their own: what the definition says of the element outside its slices, each element
  ;; the slice says more of in its place, ids without the slice's name — so that a slice is read as
  ;; any element is. Its classes are named after the element's and the slice's.
  (define slice-indexes (make-hasheq))
  (define (slice-index index s)
    (hash-ref! slice-indexes s
               (lambda ()
                 (define id (hash-ref s 'id))
                 (define path (hash-ref s 'path))
                 (define unsliced (regexp-replace #rx":[^.:]+$" id ""))
                 (define (re-rooted prefix)                     ; the elements below `prefix`, as below `path`
                   (define inside (string-append prefix "."))
                   (for/list ([x (in-list (index-elements index))]
                              #:when (string-prefix? (hash-ref x 'id "") inside))
                     (hash-set x 'id (string-append path (substring (hash-ref x 'id) (string-length prefix))))))
                 (define own (re-rooted id))
                 (define own-by-id (for/hash ([x (in-list own)]) (values (hash-ref x 'id) x)))
                 (define general (if (equal? unsliced id) '() (re-rooted unsliced)))
                 (define general-ids (for/hash ([x (in-list general)]) (values (hash-ref x 'id) #t)))
                 (define sub
                   (make-element-index
                    (append (list (hash-remove (hash-set s 'id path) 'sliceName))
                            (for/list ([x (in-list general)]) (hash-ref own-by-id (hash-ref x 'id) x))
                            (for/list ([x (in-list own)] #:unless (hash-ref general-ids (hash-ref x 'id) #f)) x))))
                 (hash-set! naming sub
                            (cons (string-append (inline-name index (if (type-slice? s) (string-join (drop-right (string-split path ".") 1) ".") path))
                                                 (capitalized (class-name (hash-ref s 'sliceName ""))))
                                  (length (string-split path "."))))
                 sub)))

  ;; type-ref : ElementDefinition type-code element-index -> TypeRef
  (define (type-ref e code index)
    (define path (hash-ref e 'path))
    (cond [(hash-ref e 'contentReference #f)
           => (lambda (ref)                                        ; "#Questionnaire.item": that element's class
                (define target (regexp-replace #rx"^.*#" ref ""))
                (define at (for/first ([x (in-list (index-elements index))] #:when (equal? (hash-ref x 'path #f) target)) x))
                (if at
                    (hasheq 'shape (shape! (inline-name index target) index target "BackboneElement" "backbone" (hash-ref at 'short target) #f))
                    (hasheq 'any "BackboneElement")))]
          [(primitive-code? code) (hasheq 'primitive code)]
          [(member code '("Resource" "DomainResource")) (hasheq 'any "Resource")]
          [(whole? index path code)                                 ; a backbone element, or a datatype the profile constrains inside
           (hasheq 'shape (shape! (inline-name index path code) index path code
                                  (if (member code '("BackboneElement" "Element")) "backbone" "datatype")
                                  (hash-ref e 'short (last-step path)) #f))]
          [else (datatype! code)]))

  ;; whole? : element-index path type-code -> boolean   are the elements the index has below `path`
  ;; all of the type's (a snapshot says every element of a datatype it constrains inside; one that
  ;; names only some would make a class without the rest, so the datatype's own class is used)
  (define (whole? index path code)
    (define children (child-elements index path))
    (and (pair? children)
         (or (member code '("BackboneElement" "Element"))
             (let ([of-type (if (equal? code "Extension") (extension-index) (type-index code))])
               (or (not of-type)
                   (let ([names (map (lambda (c) (last-step (hash-ref c 'path))) children)])
                     (for/and ([c (in-list (child-elements of-type (hash-ref (index-root of-type) 'path code)))])
                       (member (last-step (hash-ref c 'path)) names))))))))

  ;; fields-of : ElementDefinition element-index root? -> (listof Field)   one, or one for each type
  ;; a choice may take
  (define (fields-of e index root?)
    (define path (hash-ref e 'path))
    (define name (last-step path))
    (define types (hash-ref e 'type '()))
    (define choice? (regexp-match? #rx"\\[x\\]$" name))
    (define (described e)
      (let* ([f (hasheq 'min (hash-ref e 'min 0) 'max (hash-ref e 'max "1") 'short (hash-ref e 'short "")
                        'many (not (member (hash-ref (hash-ref e 'base (hasheq)) 'max (hash-ref e 'max "1")) '("0" "1"))))]
             [f (if (hash-ref e 'mustSupport #f) (hash-set f 'mustSupport #t) f)]
             [f (if (hash-ref e 'isModifier #f) (hash-set f 'modifier #t) f)]
             [f (let ([v (assigned e "fixed")]) (if v (hash-set f 'fixed v) f))]
             [f (let ([v (assigned e "pattern")]) (if v (hash-set f 'pattern v) f))])
        f))
    (define base
      (let ([f (described e)] [s (slices e index)]) (if (pair? s) (hash-set f 'slices s) f)))
    (cond
      [(and (null? types) (not (hash-ref e 'contentReference #f))) '()]      ; the root of a type, or nothing to say
      [choice?
       (define stem (substring name 0 (- (string-length name) 3)))
       ;; kept only because slices want it: of the types the slices allow there
       (define sliced (if (and compact? (not (wanted? e))) (hash-ref (wanted-in-slices index) path '()) '()))
       ;; a choice that holds one value, with a slice by type that must be there: that type and no other
       (define demanded
         (if (equal? (hash-ref e 'max "1") "1")
             (remove-duplicates
              (append* (for/list ([s (in-list (own-slices index e))]
                                  #:when (and (type-slice? s) (positive? (hash-ref s 'min 0))))
                         (map type-code (hash-ref s 'type '())))))
             '()))
       (define offered
         (cond [(pair? demanded) (filter (lambda (t) (member (type-code t) demanded)) types)]
               [(pair? sliced) (filter (lambda (t) (member (type-code t) sliced)) types)]
               [else types]))
       (define alone? (= (length types) 1))             ; one type left: the member is the element
       (for/list ([t (in-list (if (pair? offered) offered types))])
         (define code (type-code t))
         (define member-name (string-append stem (capitalized code)))
         ;; the choice's slice by this type (`value[x]:valueQuantity`): what the definition says of
         ;; the member alone — that it is required, what it holds
         (define by-type
           (for/first ([s (in-list (own-slices index e))]
                       #:when (and (type-slice? s)
                                   (or (equal? (hash-ref s 'sliceName "") member-name)
                                       (equal? (map type-code (hash-ref s 'type '())) (list code)))))
             s))
         (define said (if by-type (described by-type) (hasheq)))
         (define f
           (hash-set* (for/fold ([f base]) ([k (in-list '(fixed pattern mustSupport))] #:when (hash-has-key? said k))
                        (hash-set f k (hash-ref said k)))
                      'name member-name
                      'min (max (if alone? (hash-ref e 'min 0) 0) (if by-type (min 1 (hash-ref by-type 'min 0)) 0))
                      'choice name 'choiceMin (hash-ref e 'min 0)))
         (if by-type
             (with-type f by-type (or (for/first ([st (in-list (hash-ref by-type 'type '()))] #:when (equal? (type-code st) code)) st) t)
                        code (slice-index index by-type))
             (with-type f e t code index)))]
      [else
       (define t (if (pair? types) (car types) (hasheq)))
       (list (with-type (hash-set base 'name name) e t (type-code t) index))]))

  ;; with-type : Field ElementDefinition type type-code element-index -> Field   the field with its
  ;; type, the codes its binding allows and what a Reference may point to
  (define (with-type f e t code index)
    (define binding (hash-ref e 'binding #f))
    (define strength (and binding (hash-ref binding 'strength #f)))
    (define value-set (and binding (hash-ref binding 'valueSet #f)))
    (define listed (and value-set (member strength '("required" "extensible")) (codes value-set)))
    (define targets (map (lambda (u) (last (string-split u "/"))) (hash-ref t 'targetProfile '())))
    (let* ([f (hash-set f 'type (type-ref e code index))]
           [f (if (pair? targets) (hash-set f 'targets targets) f)]
           [f (cond [(not (and value-set (member strength '("required" "extensible")))) f]   ; a suggestion binds nothing
                    [(and (equal? code "code") (equal? strength "required") listed (<= 1 (length listed) code-limit))
                     (hash-set f 'codes (remove-duplicates (map (lambda (c) (hash-ref c 'code)) listed)))]
                    [else
                     (hash-set f 'binding
                               (let ([b (hasheq 'strength strength 'valueSet value-set)])
                                 (if (and listed (<= 1 (length listed) coding-limit)) (hash-set b 'codings listed) b)))])])
      f))

  ;; slices : ElementDefinition element-index -> (listof slice)   the named slices of the element:
  ;; (hasheq 'name 'min 'max ['profile url] ['shape name] ['holds (listof (hasheq 'path p ['value jsexpr] ['required #t]))])
  ;; `shape`: the class of one entry of the slice. `holds`: what tells the slice's entries from the
  ;; others and what each must have — the values the slice assigns inside itself and the elements
  ;; it requires, by their path within an entry
  (define (slices e index)
    (for/list ([s (in-list (named-slices index e))])
      (define id (hash-ref s 'id ""))
      (define profile (for/first ([t (in-list (hash-ref s 'type '()))] #:when (pair? (hash-ref t 'profile '()))) (car (hash-ref t 'profile))))
      (define said
        (remove-duplicates
         (for*/list ([x (in-list (index-elements index))]
                     [xid (in-value (hash-ref x 'id ""))]
                     #:when (and (> (string-length xid) (string-length id)) (string-prefix? xid (string-append id ".")))
                     [value (in-value (or (assigned x "fixed") (assigned x "pattern")))]
                     #:when (or value (positive? (hash-ref x 'min 0)))
                     #:unless (member (last-step (hash-ref x 'path)) element-framework))
           (define within (keys-within index xid (length (string-split (hash-ref e 'path) "."))))
           (let* ([h (hasheq 'path within)]
                  [h (if value (hash-set h 'value value) h)]
                  [h (if (positive? (hash-ref x 'min 0)) (hash-set h 'required #t) h)])
             h))))
      ;; "value[x] required" says nothing more once "valueQuantity required" is said
      (define holds
        (filter (lambda (h)
                  (define p (hash-ref h 'path))
                  (not (and (regexp-match? #rx"\\[x\\]$" p) (not (hash-ref h 'value #f))
                            (let ([stem (substring p 0 (- (string-length p) 3))])
                              (for/or ([o (in-list said)])
                                (define op (hash-ref o 'path))
                                (and (not (equal? op p)) (string-prefix? op stem) (not (regexp-match? #rx"[.]" (substring op (string-length stem))))))))))
                said))
      (define shape (slice-shape e s profile index))
      (let* ([j (hasheq 'name (hash-ref s 'sliceName) 'min (hash-ref s 'min 0) 'max (hash-ref s 'max "*"))]
             [j (if profile (hash-set j 'profile profile) j)]
             [j (if shape (hash-set j 'shape shape) j)]
             [j (if (pair? holds) (hash-set j 'holds holds) j)])
        j)))

  ;; slice-shape : ElementDefinition slice profile element-index -> name | #f   the class of one
  ;; entry of the slice: of the Extension it is typed with, read from that definition; else of its
  ;; own elements. #f when neither says more than the element's own class does.
  (define (slice-shape e s profile index)
    (define code (let ([ts (hash-ref s 'type (hash-ref e 'type '()))]) (if (pair? ts) (type-code (car ts)) "")))
    (define own? (for/or ([x (in-list (index-elements index))]) (string-prefix? (hash-ref x 'id "") (string-append (hash-ref s 'id "") "."))))
    (cond [(and profile (equal? code "Extension") (not own?)) (defined-shape profile)]
          [(or (primitive-code? code) (equal? code "") (member code '("Resource" "DomainResource"))) #f]
          [(not (or own? (assigned s "fixed") (assigned s "pattern"))) #f]
          [else
           (define sub (slice-index index s))
           (define path (hash-ref s 'path))
           (and (pair? (child-elements sub path))
                (shape! (inline-name sub path) sub path code
                        (if (member code '("BackboneElement" "Element")) "backbone" "datatype")
                        (hash-ref s 'short (hash-ref s 'sliceName "")) #f))]))

  ;; defined-shape : canonical -> name | #f   the root class of the definition a slice is typed
  ;; with, its classes added to this structure's (#f when nothing defines it, when it is being made
  ;; further up, or when one of its classes would take the name of a different one here)
  (define (defined-shape url)
    (define found
      (hash-ref making url
                (lambda ()
                  (hash-set! making url 'making)
                  (define other (resolve url))
                  (define made
                    (and other
                         (with-handlers ([exn:fail? (lambda (_) #f)])
                           (structure-in other compact? codes resolve making))))
                  (hash-set! making url made)
                  made)))
    (and (hash? found)
         (let ([theirs (hash-ref found 'shapes)])
           (and (for/and ([(k v) (in-hash theirs)])
                  (define ours (hash-ref shapes k #f))
                  (or (not ours) (eq? ours 'building) (equal? ours v)))
                (begin
                  (for ([(k v) (in-hash theirs)] #:unless (hash-has-key? shapes k)) (hash-set! shapes k v))
                  (hash-ref found 'root))))))

  ;; keys-within : element-index element-id natural -> string   the element's place below its first
  ;; `skip` steps, by JSON keys: a choice left one type is said by that member's key
  ;; ("valueQuantity.code", not "value[x].code")
  (define (keys-within index xid skip)
    (define steps (string-split xid "."))
    (string-join
     (for/list ([step (in-list (list-tail steps skip))] [n (in-naturals (add1 skip))])
       (define name (regexp-replace #rx":.*$" step ""))
       (define at (index-by-id index (string-join (take steps n) ".")))
       (define types (if at (hash-ref at 'type '()) '()))
       (if (and (regexp-match? #rx"\\[x\\]$" name) (= (length types) 1))
           (string-append (substring name 0 (- (string-length name) 3)) (capitalized (type-code (car types))))
           name))
     "."))

  (define kind (case (hash-ref sd 'kind "resource") [("resource") "resource"] [("logical") "resource"] [else "datatype"]))
  (shape! root-name idx (hash-ref (index-root idx) 'path) type kind
          (or (hash-ref sd 'description #f) (hash-ref (index-root idx) 'short type)) #t)
  (hasheq 'root root-name 'type type 'url (hash-ref sd 'url "") 'profile constraint?
          'shapes (for/hasheq ([(k v) (in-hash shapes)]) (values k v))))

(module+ test
  (require rackunit (only-in fhir/sd/sd-index resolve-sd-raw sd-index-available?))
  (when (sd-index-available?)
    (define patient (structure-of (resolve-sd-raw "Patient")))
    (define (shape s name) (hash-ref (hash-ref s 'shapes) name))
    (define (field s name key) (findf (lambda (f) (equal? (hash-ref f 'name) key)) (hash-ref (shape s name) 'elements)))
    (check-equal? (hash-ref patient 'root) "Patient")
    (check-equal? (hash-ref (shape patient 'Patient) 'kind) "resource")
    ;; a field by its JSON key, with its cardinality and type
    (check-equal? (hash-ref (field patient 'Patient "birthDate") 'type) (hasheq 'primitive "date"))
    (check-equal? (hash-ref (field patient 'Patient "name") 'type) (hasheq 'shape "HumanName"))
    (check-equal? (hash-ref (field patient 'Patient "name") 'max) "*")
    (check-equal? (hash-ref (field patient 'Patient "id") 'type) (hasheq 'primitive (hash-ref (hash-ref (field patient 'Patient "id") 'type) 'primitive)))
    ;; a choice is a field for each type it may take
    (check-equal? (hash-ref (field patient 'Patient "deceasedBoolean") 'choice) "deceased[x]")
    (check-true (and (field patient 'Patient "deceasedDateTime") #t))
    ;; a backbone element is a class named by where it is; a datatype is one class, shared
    (check-equal? (hash-ref (field patient 'Patient "contact") 'type) (hasheq 'shape "PatientContact"))
    (check-equal? (hash-ref (field patient 'PatientContact "name") 'type) (hasheq 'shape "HumanName"))
    (check-equal? (hash-ref (field patient 'Patient "contained") 'type) (hasheq 'any "Resource"))
    ;; what a Reference may point to; a datatype that holds itself (Extension, Identifier through Reference)
    (check-equal? (hash-ref (field patient 'Patient "managingOrganization") 'targets) '("Organization"))
    (check-equal? (hash-ref (field patient 'Extension "extension") 'type) (hasheq 'shape "Extension"))
    (check-equal? (hash-ref (field patient 'Reference "identifier") 'type) (hasheq 'shape "Identifier"))
    ;; a required code's codes, when the caller can list them
    (define genders (lambda (url) (and (regexp-match? #rx"administrative-gender" url)
                                       (for/list ([c '("male" "female" "other" "unknown")]) (hasheq 'code c)))))
    (define coded (structure-of (resolve-sd-raw "Patient") #:codes genders))
    (check-equal? (hash-ref (field coded 'Patient "gender") 'codes) '("male" "female" "other" "unknown"))
    (check-false (hash-has-key? (field patient 'Patient "gender") 'codes))
    (check-equal? (hash-ref (hash-ref (field patient 'Patient "gender") 'binding) 'strength) "required")
    ;; compact: what a summary holds, no id or extension inside a datatype
    (define compact (structure-of (resolve-sd-raw "Patient") #:compact? #t))
    (check-false (field compact 'Patient "contact"))
    (check-false (field compact 'Patient "text"))
    (check-true (and (field compact 'Patient "name") (field compact 'Patient "id") #t))
    (check-false (field compact 'HumanName "extension"))
    (check-true (and (field compact 'HumanName "text") #t))           ; a datatype's `text` is no narrative
    (check-true (< (hash-count (hash-ref compact 'shapes)) (hash-count (hash-ref patient 'shapes))))
    ;; an element that refers to another's content is of that element's class (an item's items)
    (define questionnaire (structure-of (resolve-sd-raw "Questionnaire")))
    (check-equal? (hash-ref (field questionnaire 'QuestionnaireItem "item") 'type) (hasheq 'shape "QuestionnaireItem"))
    ;; a datatype asked for by itself is its own root
    (check-equal? (hash-ref (structure-of (resolve-sd-raw "HumanName")) 'root) "HumanName")
    ;; a profile: what it forbids is left out, what it assigns is said, its slices are named
    (define bp (resolve-sd-raw "http://hl7.org/fhir/StructureDefinition/bp"))
    (when bp
      (define s (structure-of bp))
      (check-equal? (hash-ref s 'type) "Observation")
      (check-true (pair? (hash-ref (field s (string->symbol (hash-ref s 'root)) "component") 'slices '()))))))
