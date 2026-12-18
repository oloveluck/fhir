#lang racket/base
;;; json-html.rkt — a resource's JSON as the IG Publisher shows it on the resource's "JSON" tab
;;; (the `json-html` fragment): each element's name a link to its definition, a reference followed
;;; by a link to what it names.
;;;
;;; Read from the IG Publisher's source: PublisherGenerator (the `json-html` fragment: the
;;; element model's JsonParser composing into igtools' JsonXhtmlRenderer, with the knowledge
;;; provider as its link resolver, and Prism's class when the resource's XML is under 16,384
;;; characters), HL7's org.hl7.fhir.services.elementmodel.JsonParser (compose: what is written in
;;; which order, a list against a single value, a primitive's `_name`, where a link goes),
;;; ParserBase (getReferenceForElement, the id policy), Property.isReference (Reference, url, uri
;;; and canonical), IGKnowledgeProvider (resolveProperty: the definition an element's base names,
;;; down to the type it is built on; resolveType; resolveReference) and Utilities (escapeJson,
;;; escapeXml).
;;;
;;; The element model holds a resource's children in its definition's order, a choice element by
;;; the name the JSON gives it (`valueQuantity`), a primitive's value and its `_name` sibling as
;;; one element. That is what this module reads a resource as: an Item.
;;;
;;; Data:
;;;   A Structure is (structure-of type) -> (cons StructureDefinition web-path)|#f: a type's
;;;   definition (its snapshot) and where it is on the web.
;;;   An ElementDefinition is a snapshot element (jsexpr).
;;;   A Field is (field name ed type list? values meta): one child of an object as the element
;;;   model holds it — its JSON name, its definition, its type (the choice member's, else the
;;;   definition's one type; a primitive's working code from the fhir-type extension where the
;;;   definition gives a FHIRPath type), whether the definition repeats, its values (a list) and
;;;   their `_name` siblings (a list of the same length, #f where there is none; or one).
;;;   A Writer is the renderer's state: the text so far, a stack of Levels and the link held for
;;;   the next name.
;;;   A Level is (level array? started?).

(require racket/contract racket/list racket/string racket/match
         (only-in fhir/serialize/read-json jnum? jnum-lexeme)
         (only-in fhir/kernel/extension-definition extension-definition-url)
         (only-in fhir/core/r4/extensions ext:structuredefinition-fhir-type)
         (only-in fhir/core/r4/codes code:type-derivation-rule code:structure-definition-kind))

(provide (contract-out
          [json-html (->* (hash? (-> string? (or/c (cons/c hash? string?) #f)) (-> string? (or/c string? #f)))
                          (#:prism? boolean? #:links? boolean? #:root-id? boolean?)
                          string?)]
          [escape-json (-> string? string?)]
          [json-compact (-> hash? (-> string? (or/c (cons/c hash? string?) #f)) string?)]
          [json-download (-> hash? (-> string? (or/c (cons/c hash? string?) #f)) string?)]
          [xml-size (->* (hash? (-> string? (or/c (cons/c hash? string?) #f))) (#:up-to (or/c exact-nonnegative-integer? #f))
                         exact-nonnegative-integer?)]
          [datatype-xml (-> string? any/c (-> string? (or/c (cons/c hash? string?) #f)) string?)]
          [map-primitives (-> hash? (-> string? (or/c (cons/c hash? string?) #f)) (-> string? string? any/c any/c) hash?)]))

;; ---------------------------------------------------------------------------------------------
;; escaping (Utilities)

;; escape-json : string -> string   Utilities.escapeJson: \r \n \t " \\ escaped, other whitespace
;; and control characters as \uXXXX (lower-case hex), a space kept
(define (escape-json s)
  (if (for/and ([c (in-string s)]) (not (escaped? c)))
      s
      (let ([o (open-output-string)])
        (for ([c (in-string s)])
          (case c
            [(#\return) (write-string "\\r" o)]
            [(#\newline) (write-string "\\n" o)]
            [(#\tab) (write-string "\\t" o)]
            [(#\") (write-string "\\\"" o)]
            [(#\\) (write-string "\\\\" o)]
            [(#\space) (write-char c o)]
            [else (if (escaped? c)
                      (write-string (string-append "\\u" (pad4 (number->string (char->integer c) 16))) o)
                      (write-char c o))]))
        (get-output-string o))))

(define (pad4 s) (string-append (make-string (max 0 (- 4 (string-length s))) #\0) s))

;; escaped? : char -> boolean   whether escapeJson writes a character otherwise than as itself
(define (escaped? c)
  (define n (char->integer c))
  (or (memv c '(#\return #\newline #\tab #\" #\\))
      (and (not (= n 32)) (whitespace? n))
      (< n 32)))

;; whitespace? : integer -> boolean   Utilities.isWhitespace
(define (whitespace? n)
  (if (< n #x80)
      (or (= n #x20) (<= #x09 n #x0D))
      (and (memv n '(#x85 #xA0 #x1680 #x2000 #x2001 #x2002 #x2003 #x2004 #x2005 #x2006 #x2007 #x2008
                     #x2009 #x200A #x2028 #x2029 #x202F #x205F #x3000))
           #t)))

;; escape-xml : string -> string   Utilities.escapeXml: < > & " (not ')
(define (escape-xml s)
  (if (for/or ([c (in-string s)]) (memv c '(#\& #\< #\> #\"))) (let* ([s (string-replace s "&" "&amp;")] [s (string-replace s "<" "&lt;")]
         [s (string-replace s ">" "&gt;")] [s (string-replace s "\"" "&quot;")])
    s) s))

;; ---------------------------------------------------------------------------------------------
;; the definitions

(define (str h k) (let ([v (hash-ref h k #f)]) (and (string? v) v)))
(define (elements sd) (hash-ref (hash-ref sd 'snapshot (hasheq)) 'element '()))
(define (ed-path ed) (or (str ed 'path) ""))
(define (tail p) (let ([i (last-dot p)]) (if i (substring p (add1 i)) p)))
(define (last-dot p) (for/last ([c (in-string p)] [i (in-naturals)] #:when (char=? c #\.)) i))
(define (head p) (let ([i (for/first ([c (in-string p)] [i (in-naturals)] #:when (char=? c #\.)) i)]) (if i (substring p 0 i) p)))

;; children-of : StructureDefinition string -> (listof ElementDefinition)   the elements directly
;; under a path, in the definition's order (no slice: a slice is no element of the model)
(define children-memo (make-weak-hasheq))
(define (children-of sd path)
  (define per (hash-ref! children-memo sd make-hash))
  (hash-ref! per path
             (lambda ()
               (define prefix (string-append path "."))
               (define seen (make-hash))
               (for/list ([e (in-list (elements sd))]
                          #:when (let ([p (ed-path e)])
                                   (and (string-prefix? p prefix)
                                        (not (string-contains? (substring p (string-length prefix)) "."))
                                        (not (hash-ref e 'sliceName #f))
                                        (not (hash-ref seen p #f))
                                        (hash-set! seen p #t))))
                 e))))

;; type-codes : ElementDefinition -> (listof string)   each type's working code (a FHIRPath type
;; named by its fhir-type extension)
(define fhir-type-url (extension-definition-url ext:structuredefinition-fhir-type))
(define (type-codes ed)
  (for/list ([t (in-list (hash-ref ed 'type '()))])
    (define code (or (str t 'code) ""))
    (or (for/first ([x (in-list (hash-ref t 'extension '()))] #:when (equal? (str x 'url) fhir-type-url))
          (or (str x 'valueUrl) (str x 'valueUri) (str x 'valueString)))
        code)))

(define (primitive-type? t)
  (and (string? t) (positive? (string-length t)) (char-lower-case? (string-ref t 0))))

(define (repeats? ed) (not (equal? (str ed 'max) "1")))

(define (capitalized s) (if (string=? s "") s (string-append (string (char-upcase (string-ref s 0))) (substring s 1))))

;; content-target : ElementDefinition -> string|#f   the path a contentReference names
(define (content-target ed)
  (define r (str ed 'contentReference))
  (and r (let ([i (for/first ([c (in-string r)] [i (in-naturals)] #:when (char=? c #\#)) i)])
           (if i (substring r (add1 i)) r))))

;; ---------------------------------------------------------------------------------------------
;; the model

(struct field (name ed type list? values metas) #:transparent)

;; fields : StructureDefinition string hash -> (listof Field)   an object's children as the element
;; model holds them, in the definition's order: each element's values under its name (a choice's
;; under each member's name the object uses), with their `_name` siblings
;; A Slot is (vector name key _key ed type repeats?): a name an object may hold a child under, worked
;; out once a definition and path (`slots`), since every object at the path asks the same
(define slots-memo (make-weak-hasheq))
(define (slots sd path)
  (hash-ref! (hash-ref! slots-memo sd make-hash) path
             (lambda ()
               (for*/list ([ed (in-list (children-of sd path))]
                           [nm (in-list (let ([n (tail (ed-path ed))])
                                          (if (string-suffix? n "[x]")
                                              (let ([stem (substring n 0 (- (string-length n) 3))])
                                                (for/list ([t (in-list (type-codes ed))]) (cons (string-append stem (capitalized t)) t)))
                                              (list (cons n (let ([ts (type-codes ed)]) (if (pair? ts) (car ts) #f)))))))])
                 (vector (car nm) (string->symbol (car nm)) (string->symbol (string-append "_" (car nm))) ed (cdr nm) (repeats? ed))))))

(define (fields sd path obj)
  (for*/list ([sl (in-list (slots sd path))]
              [v (in-value (hash-ref obj (vector-ref sl 1) 'none))]
              [m (in-value (hash-ref obj (vector-ref sl 2) 'none))]
              #:unless (and (eq? v 'none) (eq? m 'none)))
    (define vs (cond [(eq? v 'none) '()] [(list? v) v] [else (list v)]))
    (define ms (cond [(eq? m 'none) '()] [(list? m) m] [else (list m)]))
    (define k (max (length vs) (length ms)))
    (define (pad l) (append l (make-list (- k (length l)) (json-null))))
    (field (vector-ref sl 0) (vector-ref sl 3) (vector-ref sl 4) (vector-ref sl 5) (pad vs) (pad ms))))

(define (json-null) 'null)
(define (json-null? v) (eq? v 'null))

;; ---------------------------------------------------------------------------------------------
;; the writer (JsonXhtmlRenderer)

(struct level (array? [started? #:mutable]))
;; A Style is one of:
;; - 'html      JsonXhtmlRenderer: every level indented, text escaped as XML, names may be links
;; - 'compact   the element model's JsonParser with no pretty printing (a resource's .json
;;              include): no line breaks, no indents, `"name":`, text unescaped
;; - 'download  the element model's JsonParser pretty printing (the R.json a reader downloads):
;;              objects indented, an array's items on the array's line or after `,` and a line
;;              break at the indent of the objects around them, text unescaped
;; A Writer writes into `out` in its style.
(struct writer (out [levels #:mutable] [href #:mutable] [style #:auto #:mutable]) #:auto-value 'html)

(define indent "  ")
(define (put w s) (write-string s (writer-out w)))
(define (html-style? w) (eq? (writer-style w) 'html))
(define (indents w)
  (case (writer-style w)
    [(html) (for ([_ (in-list (writer-levels w))]) (put w indent))]
    [(download) (for ([l (in-list (writer-levels w))] #:unless (level-array? l)) (put w indent))]
    [else (void)]))
(define (break w) (unless (eq? (writer-style w) 'compact) (put w "\r\n")))
(define (html w s) (if (html-style? w) (escape-xml s) s))

(define (check-in-array w)
  (define ls (writer-levels w))
  (when (and (pair? ls) (level-array? (car ls)))
    (if (level-started? (car ls))
        (begin (put w ",") (break w) (indents w))
        (set-level-started?! (car ls) #t))))

(define (begin-object w)
  (check-in-array w)
  (set-writer-levels! w (cons (level #f #f) (writer-levels w)))
  (put w "{") (break w)
  (indents w))

(define (end-object w)
  (set-writer-levels! w (cdr (writer-levels w)))
  (break w)
  (indents w)
  (put w "}"))

(define (begin-array w)
  (check-in-array w)
  (set-writer-levels! w (cons (level #t #f) (writer-levels w)))
  (put w "[")
  (unless (eq? (writer-style w) 'download) (break w) (indents w)))

(define (end-array w)
  (set-writer-levels! w (cdr (writer-levels w)))
  (unless (eq? (writer-style w) 'download) (break w) (indents w))
  (put w "]"))

(define (name! w n)
  (define l (car (writer-levels w)))
  (if (level-started? l)
      (begin (put w ",") (break w) (indents w))
      (set-level-started?! l #t))
  (put w "\"")
  (define href (writer-href w))
  (when href (put w (string-append "<a href=\"" href "\">")))
  (put w (html w n))
  (when href (put w "</a>"))
  (put w (if (eq? (writer-style w) 'compact) "\":" "\" : "))
  (set-writer-href! w #f))

(define (value-string! w s)
  (check-in-array w)
  (put w (string-append "\"" (html w (escape-json s)) "\"")))
(define (value-raw! w s) (check-in-array w) (put w s))
(define (null-value! w) (check-in-array w) (put w "null"))
(define (link! w href) (set-writer-href! w href))
(define (external-link! w ref)
  (put w (string-append "<a href=\"" (escape-xml ref)
                        "\" class=\"targetLink\" aria-label=\"Link to the referenced resource (repeats the reference, can be ignored)\">&#x1F517;</a> ")))

;; ---------------------------------------------------------------------------------------------
;; composing (the element model's JsonParser)

;; A Context is what composing needs: the definitions, the link resolver's two questions, whether
;; to link at all, whether the root's id is written, and the property links worked out so far
;; (a mutable hasheq, definition -> element -> link: a resource names the same few elements
;; over and over — every entry of a Bundle, every element of a profile's snapshot).
(struct cx (structure reference links? root-id? property-links))

;; context : Structure (string -> string|#f) boolean boolean -> Context
(define (context structure reference links? root-id?)
  (cx structure reference links? root-id? (make-hasheq)))

;; property-link : Context StructureDefinition ElementDefinition -> string|#f   resolveProperty: the
;; page of the definition the element's base names (the type its path begins with), down the
;; chain of constraints to a specialization, then `#` and the path with `[x]` as `_x_`
(define (property-link c sd ed)
  (and (cx-links? c)
       (hash-ref! (hash-ref! (cx-property-links c) sd make-hasheq) ed
                  (lambda () (property-link* c sd ed)))))

;; property-link* : Context StructureDefinition ElementDefinition -> string|#f   the link, worked out
(define (property-link* c sd ed)
  (let* ([path (ed-path ed)]
         [base (let ([b (hash-ref ed 'base #f)]) (and (hash? b) (str b 'path)))]
         [found (and base (not (equal? base path)) ((cx-structure c) (head base)))]
         [sd+web (if found found (cons sd #f))]
         [path (if found base path)])
    (let loop ([s (car sd+web)] [web (cdr sd+web)])
      (define parent (and (equal? (str s 'derivation) (code:type-derivation-rule "constraint")) (str s 'baseDefinition)
                          ((cx-structure c) (str s 'baseDefinition))))
      (cond
        [parent (loop (car parent) (cdr parent))]
        [else
         (define page (or web (let ([own ((cx-structure c) (or (str s 'url) (str s 'type) ""))]) (and own (cdr own)))))
         (and page (string-append page "#" (string-replace path "[x]" "_x_")))]))))

;; type-link : Context string -> string|#f   resolveType: the page of a type's definition
(define (type-link c type)
  (and (cx-links? c) (let ([s ((cx-structure c) type)]) (and s (cdr s)))))

;; reference-link : Context any -> string|#f   resolveReference of a reference's text
(define (reference-link c ref) (and (cx-links? c) (string? ref) ((cx-reference c) ref)))

(define (reference-type? t) (member t '("Reference" "url" "uri" "canonical")))

;; compose-object : Context Writer StructureDefinition string hash boolean -> void   an object's
;; children (an element, a datatype, a resource below its resourceType)
(define (compose-children c w sd path obj root?)
  (for ([f (in-list (fields sd path obj))]
        #:unless (and root? (not (cx-root-id? c)) (equal? (field-name f) "id")))
    (if (field-list? f)
        (compose-list c w sd f)
        (compose-single c w sd f (car (field-values f)) (car (field-metas f))))))

;; value-text : any string|#f -> (values kind text)   a primitive as the element model writes it
(define (write-primitive! w v type)
  (cond
    [(boolean? v) (value-raw! w (if v "true" "false"))]
    [(and (member type '("boolean")) (string? v)) (value-raw! w (if (equal? (string-trim v) "true") "true" "false"))]
    [(jnum? v) (if (member type '("integer" "unsignedInt" "positiveInt" "decimal" "integer64"))
                   (if (equal? type "integer64") (value-string! w (jnum-lexeme v)) (value-raw! w (jnum-lexeme v)))
                   (value-string! w (jnum-lexeme v)))]
    [(number? v) (define t (number-text v))
                 (if (member type '("integer" "unsignedInt" "positiveInt" "decimal")) (value-raw! w t) (value-string! w t))]
    [(string? v) (if (member type '("integer" "unsignedInt" "positiveInt" "decimal")) (value-raw! w v) (value-string! w v))]
    [else (value-string! w (format "~a" v))]))

(define (number-text v)
  (cond [(and (exact? v) (integer? v)) (number->string v)]
        [(and (real? v) (integer? v) (< (abs v) 1e15)) (number->string (inexact->exact v))]
        [else (number->string v)]))

;; compose-single : Context Writer StructureDefinition Field any any -> void   compose(name, path,
;; element): a primitive's value, then its `_name` object; a complex value's object
(define (compose-single c w sd f v m)
  (define t (field-type f))
  (cond
    [(or (primitive-type? t) (equal? t "xhtml"))
     (unless (json-null? v)
       (link! w (property-link c sd (field-ed f)))
       (name! w (field-name f))
       (write-primitive! w v t))
     (when (hash? m)
       (open-object c w sd f (string-append "_" (field-name f)) m v))]
    [(hash? v) (open-object c w sd f (field-name f) v #f)]))

;; open-object : Context Writer StructureDefinition Field string hash any -> void   an object under
;; a name: a resource's resourceType, a reference's link, then its children
(define (open-object c w sd f name obj prim)
  (link! w (field-link c sd f obj))
  (name! w name)
  (object-body c w sd f obj prim))

(define (object-body c w sd f obj prim)
  (begin-object w)
  (define t (field-type f))
  (define rtype (str obj 'resourceType))
  (when (and rtype (resource-field? c sd f))
    (link! w (type-link c rtype))
    (name! w "resourceType")
    (value-string! w rtype))
  (when (reference-type? t)
    (define ref (reference-link c (if prim prim (hash-ref obj 'reference #f))))
    (when ref (external-link! w ref)))
  (define-values (csd cpath) (child-frame c sd f obj prim))
  (when csd (compose-children c w csd cpath obj #f))
  (end-object w))

;; field-link : Context StructureDefinition Field any -> string|#f   the link of an element's name:
;; its definition's, but for an element that holds a resource, whose property the element model
;; takes from the resource's own type (its root element: `composition.html#Composition`)
(define (field-link c sd f v)
  (define rtype (and (hash? v) (str v 'resourceType)))
  (define s (and rtype (resource-field? c sd f) ((cx-structure c) rtype)))
  (define root (and s (let ([es (elements (car s))]) (and (pair? es) (car es)))))
  (if root (property-link c (car s) root) (property-link c sd (field-ed f))))

;; resource-field? : Context StructureDefinition Field -> boolean   whether an element holds a
;; resource (Resource or a resource type), whose resourceType is written
(define (resource-field? c sd f)
  (define t (field-type f))
  (or (equal? t "Resource") (equal? t "DomainResource")
      (and t (let ([s ((cx-structure c) t)]) (and s (equal? (str (car s) 'kind) (code:structure-definition-kind "resource")))))))

;; child-frame : Context StructureDefinition Field hash any -> (values StructureDefinition|#f string)
;;   where an object's children are defined: a resource's own type; a primitive's `_name` and a
;;   datatype in the type's definition; a backbone element (or one defined by contentReference) in
;;   the same definition under its path
(define (child-frame c sd f obj prim)
  (define ed (field-ed f))
  (define t (field-type f))
  (define path (ed-path ed))
  (cond
    [(and (str obj 'resourceType) (resource-field? c sd f))
     (define s ((cx-structure c) (str obj 'resourceType)))
     (if s (values (car s) (str obj 'resourceType)) (values #f ""))]
    [(content-target ed) => (lambda (p) (values sd p))]
    [(and (pair? (children-of sd path)) (not (primitive-type? t))) (values sd path)]
    [t (define s ((cx-structure c) t))
       (if s (values (car s) (or (str (car s) 'type) t)) (values #f ""))]
    [else (values #f "")]))

;; compose-list : Context Writer StructureDefinition Field -> void   composeList: the values as an
;; array (a primitive's, with a link before each that is a reference), then the `_name` objects
;; as their own array, null where a value has none
(define (compose-list c w sd f)
  (define t (field-type f))
  (define vs (field-values f))
  (define ms (field-metas f))
  (define primitive? (or (primitive-type? t) (equal? t "xhtml")))
  (cond
    [primitive?
     (when (for/or ([v (in-list vs)]) (not (json-null? v)))
       (link! w (property-link c sd (field-ed f)))
       (name! w (field-name f))
       (begin-array w)
       (for ([v (in-list vs)])
         (cond
           [(json-null? v) (null-value! w)]
           [else
            (when (reference-type? t)
              (define ref (reference-link c v))
              (when ref (external-link! w ref)))
            (write-primitive! w v t)]))
       (end-array w))
     (when (for/or ([m (in-list ms)]) (hash? m))
       (link! w (property-link c sd (field-ed f)))
       (name! w (string-append "_" (field-name f)))
       (begin-array w)
       (for ([m (in-list ms)] [v (in-list vs)])
         (if (hash? m) (object-body c w sd f m (and (not (json-null? v)) v)) (null-value! w)))
       (end-array w))]
    [else
     (link! w (field-link c sd f (car vs)))
     (name! w (field-name f))
     (begin-array w)
     (for ([v (in-list vs)])
       (if (and (hash? v) (positive? (hash-count v))) (object-body c w sd f v #f) (null-value! w)))
     (end-array w)]))

;; json-html : Resource Structure (string -> string|#f) -> string   the fragment's text: the
;; resource as the element model writes it, into JsonXhtmlRenderer
(define (json-html r structure reference #:prism? [prism? #f] #:links? [links? #t] #:root-id? [root-id? #t])
  (define o (open-output-string))
  (define w (writer o '() #f))
  (define c (context structure reference links? root-id?))
  (define type (str r 'resourceType))
  (define s (structure type))
  (write-string (string-append "<pre class=\"json\" data-fhir=\"generated\" style=\"white-space: pre; text-wrap: nowrap; width: auto;\"><code"
                               (if prism? " class=\"language-json\"" "")
                               " style=\"white-space: pre; text-wrap: nowrap;\">")
                o)
  (begin-object w)
  (define root (and s (let ([es (elements (car s))]) (and (pair? es) (car es)))))
  (link! w (and root (property-link c (car s) root)))
  (name! w "resourceType")
  (value-string! w type)
  (when s (compose-children c w (car s) type r #t))
  (end-object w)
  (write-string "</code></pre>\r\n" o)
  (get-output-string o))

;; json-compact : Resource Structure -> string   the resource as the element model's JsonParser
;; writes it with no pretty printing: its .json include (and, escaped, its .escaped.json)
(define (json-compact r structure) (json-plain r structure 'compact))

;; json-download : Resource Structure -> string   the resource as the element model's JsonParser
;; writes it pretty printed: the R.json a reader downloads
(define (json-download r structure) (json-plain r structure 'download))

;; json-plain : Resource Structure Style -> string   the resource written, with no links, in a
;; style that is not html
(define (json-plain r structure style)
  (define o (open-output-string))
  (define w (writer o '() #f))
  (set-writer-style! w style)
  (define c (context structure (lambda (_) #f) #f #t))
  (define type (str r 'resourceType))
  (define s (structure type))
  (begin-object w)
  (name! w "resourceType")
  (value-string! w type)
  (when s (compose-children c w (car s) type r #t))
  (end-object w)
  (get-output-string o))

;; ---------------------------------------------------------------------------------------------
;; a typed walk

;; map-primitives : Resource Structure (type path value -> value) -> Resource   the resource with
;; each primitive value replaced by what `f` makes of it, given its type (as the element model
;; reads it) and its element's path in its definition (`StructureDefinition.baseDefinition`): the
;; publisher's DataTypeVisitor, which visits the values of one type wherever they stand
(define (map-primitives r structure f)
  (define c (context structure (lambda (_) #f) #f #t))
  (define (object sd path obj)
    (for/fold ([obj obj]) ([fl (in-list (if sd (fields sd path obj) '()))])
      (define t (field-type fl))
      (define key (string->symbol (field-name fl)))
      (define (one v)
        (cond
          [(json-null? v) v]
          [(or (primitive-type? t) (equal? t "xhtml")) (f t (ed-path (field-ed fl)) v)]
          [(hash? v)
           (if (and (str v 'resourceType) (resource-field? c sd fl))
               (let ([s (structure (str v 'resourceType))]) (if s (object (car s) (str v 'resourceType) v) v))
               (let-values ([(csd cpath) (child-frame c sd fl v #f)]) (object csd cpath v)))]
          [else v]))
      (cond
        [(not (hash-has-key? obj key)) obj]
        [(list? (hash-ref obj key)) (hash-set obj key (map one (hash-ref obj key)))]
        [else (hash-set obj key (one (hash-ref obj key)))])))
  (define s (structure (or (str r 'resourceType) "")))
  (if s (object (car s) (str r 'resourceType) r) r))

;; ---------------------------------------------------------------------------------------------
;; the XML's size (whether Prism colours the view)

;; xml-size : Resource Structure [#:up-to integer|#f] -> integer   the bytes the element model's
;; XmlParser writes for the resource in its NORMAL style (no indentation), which PublisherGenerator
;; measures against PRISM_SIZE_LIMIT: the header, each element in the definition's order with `id`
;; and an Extension's `url` as attributes, a primitive's value as its `value` attribute, a resource
;; below the element that holds it, the narrative's div as it stands. Nothing is written: the
;; bytes are counted. With `#:up-to n` the count stops once it has passed n (the answer is then
;; some size above n): whoever asks only whether a resource is under a limit does not pay for
;; the megabytes of a large one.
(define (xml-size r structure #:up-to [limit #f])
  (let/ec stop
    (xml-size* r structure (and limit (lambda (n) (when (> n limit) (stop n)))))))

;; xml-size* : Resource Structure (integer -> void)|#f -> integer   the count, told as it grows
(define (xml-size* r structure tell)
  (define c (context structure (lambda (_) #f) #f #t))
  (define size 0)
  (define (out s)
    (set! size (+ size (string-utf-8-length s)))
    (when tell (tell size)))
  (define (attr n v) (out (string-append " " n "=\"" (escape-attribute v) "\"")))
  (define (resource! type obj ns?)
    (define s (structure type))
    (out (string-append "<" type))
    (when ns? (attr "xmlns" "http://hl7.org/fhir"))
    (body! (and s (car s)) type obj type #t))
  ;; body! : SD|#f string hash string boolean -> void   an object's attributes, then its elements
  (define (body! sd path obj name root?)
    (define fs (if sd (fields sd path obj) '()))
    (define attrs (for/list ([f (in-list fs)] #:when (attribute-field? f path)) f))
    (for ([f (in-list attrs)]) (attr (field-name f) (primitive-text (car (field-values f)))))
    (define elems (for/list ([f (in-list fs)] #:unless (memq f attrs)) f))
    (cond
      [(null? elems) (out "/>")]
      [else (out ">")
            (for ([f (in-list elems)])
              (for ([v (in-list (field-values f))] [m (in-list (field-metas f))])
                (element! sd f v m)))
            (out (string-append "</" name ">"))]))
  ;; element! : SD Field any any -> void   one value of a field as an element
  (define (element! sd f v m)
    (define n (field-name f))
    (define t (field-type f))
    (cond
      [(equal? t "xhtml") (when (string? v) (out v))]
      [(or (primitive-type? t))
       (out (string-append "<" n))
       (unless (json-null? v) (attr "value" (primitive-text v)))
       (cond
         [(hash? m)
          (define s (structure t))
          (if s
              (let ([fs (fields (car s) (or (str (car s) 'type) t) m)])
                (for ([g (in-list fs)] #:when (attribute-field? g t)) (attr (field-name g) (primitive-text (car (field-values g)))))
                (define elems (for/list ([g (in-list fs)] #:unless (attribute-field? g t)) g))
                (if (null? elems) (out "/>")
                    (begin (out ">")
                           (for ([g (in-list elems)])
                             (for ([v2 (in-list (field-values g))] [m2 (in-list (field-metas g))]) (element! (car s) g v2 m2)))
                           (out (string-append "</" n ">")))))
              (out "/>"))]
         [else (out "/>")])]
      [(hash? v)
       (cond
         [(and (str v 'resourceType) (resource-field? c sd f))
          (out (string-append "<" n ">"))
          (resource! (str v 'resourceType) v #f)
          (out (string-append "</" n ">"))]
         [else
          (define-values (csd cpath) (child-frame c sd f v #f))
          (out (string-append "<" n))
          (body! csd cpath v n #f)])]))
  (out "<?xml version=\"1.0\" encoding=\"UTF-8\"?>")
  (resource! (str r 'resourceType) r #t)
  size)

;; datatype-xml : string json Structure -> string   a datatype's value as HL7's XmlParser writes it
;; in its PRETTY style for a cell of a profile's CSV (CSVWriter.renderType: the value composed as
;; `value<Type>` in FHIR's namespace, the declaration line taken off): the same walk as xml-size —
;; the definition's order, `id` and an Extension's `url` as attributes, a primitive's value as its
;; `value` attribute — each element on a line of its own, two spaces deeper than its parent, the
;; lines joined by a line feed.
(define (datatype-xml type v structure)
  (define c (context structure (lambda (_) #f) #f #t))
  (define lines '())
  (define (line! depth s) (set! lines (cons (string-append (make-string (* 2 depth) #\space) s) lines)))
  (define (attrs-text pairs)
    (apply string-append (for/list ([p (in-list pairs)]) (string-append " " (car p) "=\"" (escape-attribute (cdr p)) "\""))))
  ;; tag! : integer string (listof (cons string string)) (-> integer void)|#f -> void   an element,
  ;; closed on its line when it holds no element
  (define (tag! depth name attrs children!)
    (if children!
        (begin (line! depth (string-append "<" name (attrs-text attrs) ">"))
               (children! (add1 depth))
               (line! depth (string-append "</" name ">")))
        (line! depth (string-append "<" name (attrs-text attrs) "/>"))))
  ;; object! : integer string SD|#f string hash (listof (cons string string)) -> void
  (define (object! depth name sd path obj extra)
    (define fs (if sd (fields sd path obj) '()))
    (define attrs (for/list ([f (in-list fs)] #:when (attribute-field? f path))
                    (cons (field-name f) (primitive-text (car (field-values f))))))
    (define elems (for/list ([f (in-list fs)] #:unless (attribute-field? f path)) f))
    (tag! depth name (append extra attrs)
          (and (pair? elems)
               (lambda (d) (for* ([f (in-list elems)]
                                  [(v m) (in-parallel (in-list (field-values f)) (in-list (field-metas f)))])
                             (element! d sd f v m))))))
  ;; element! : integer SD Field any any -> void   one value of a field as an element
  (define (element! depth sd f v m)
    (define n (field-name f))
    (define t (field-type f))
    (cond
      [(equal? t "xhtml") (when (string? v) (line! depth v))]
      [(primitive-type? t)
       (define s (and (hash? m) (structure t)))
       (define value (if (json-null? v) '() (list (cons "value" (primitive-text v)))))
       (if s
           (object! depth n (car s) (or (str (car s) 'type) t) m value)
           (tag! depth n value #f))]
      [(hash? v)
       (define-values (csd cpath) (child-frame c sd f v #f))
       (object! depth n csd cpath v '())]))
  (define root (string-append "value" (string-upcase (substring type 0 1)) (substring type 1)))
  (define s (structure type))
  (define ns (list (cons "xmlns" "http://hl7.org/fhir")))
  (cond
    [(primitive-type? type)
     (if (and s (hash? v))
         (object! 0 root (car s) type v ns)
         (tag! 0 root (append ns (list (cons "value" (primitive-text v)))) #f))]
    [(hash? v) (object! 0 root (and s (car s)) type v ns)])
  (string-join (reverse lines) "\n"))

;; attribute-field? : Field string -> boolean   an element XML writes as an attribute: an
;; element's id, an extension's url
(define (attribute-field? f path)
  (or (and (equal? (field-name f) "id") (equal? (base-path (field-ed f)) "Element.id"))
      (and (equal? (field-name f) "url") (regexp-match? #rx"(^|[.])Extension$" (ed-path-parent (field-ed f))))))

(define (base-path ed) (let ([b (hash-ref ed 'base #f)]) (or (and (hash? b) (str b 'path)) (ed-path ed))))
(define (ed-path-parent ed) (let* ([p (ed-path ed)] [i (last-dot p)]) (if i (substring p 0 i) "")))

(define (primitive-text v)
  (cond [(boolean? v) (if v "true" "false")]
        [(jnum? v) (jnum-lexeme v)]
        [(number? v) (number-text v)]
        [(string? v) v]
        [else ""]))

(define (escape-attribute s)
  (let* ([s (string-replace s "&" "&amp;")] [s (string-replace s "<" "&lt;")]
         [s (string-replace s ">" "&gt;")] [s (string-replace s "\"" "&quot;")])
    s))

(module+ test
  (require rackunit)
  ;; a small model: Patient (id, active, name, generalPractitioner) and HumanName (family, given)
  (define (el path type [max "1"] #:base [base path]) (hasheq 'path path 'max max 'base (hasheq 'path base) 'type (list (hasheq 'code type))))
  (define patient
    (hasheq 'url "http://x/Patient" 'type "Patient" 'kind "resource" 'derivation "specialization"
            'snapshot (hasheq 'element (list (hasheq 'path "Patient" 'max "*" 'base (hasheq 'path "Patient"))
                                             (el "Patient.id" "id" #:base "Resource.id")
                                             (el "Patient.active" "boolean")
                                             (el "Patient.name" "HumanName" "*")
                                             (el "Patient.generalPractitioner" "Reference" "*")))))
  (define name (hasheq 'url "http://x/HumanName" 'type "HumanName" 'kind "complex-type" 'derivation "specialization"
                       'snapshot (hasheq 'element (list (hasheq 'path "HumanName" 'max "*")
                                                        (el "HumanName.family" "string")
                                                        (el "HumanName.given" "string" "*")))))
  (define reference (hasheq 'url "http://x/Reference" 'type "Reference" 'kind "complex-type" 'derivation "specialization"
                            'snapshot (hasheq 'element (list (hasheq 'path "Reference" 'max "*") (el "Reference.reference" "string")))))
  (define resource (hasheq 'url "http://x/Resource" 'type "Resource" 'kind "resource" 'derivation "specialization"
                           'snapshot (hasheq 'element (list (hasheq 'path "Resource" 'max "*") (el "Resource.id" "id")))))
  (define (structure t)
    (match t
      [(or "Patient" "http://x/Patient") (cons patient "p.html")]
      [(or "HumanName" "http://x/HumanName") (cons name "n.html")]
      [(or "Reference" "http://x/Reference") (cons reference "r.html")]
      [(or "Resource" "http://x/Resource") (cons resource "res.html")]
      [_ #f]))
  (define (ref r) (and (equal? r "Practitioner/a") "Practitioner-a.html"))
  (define r (hasheq 'resourceType "Patient" 'id "p" 'active #t
                    'name (list (hasheq 'family "O\"Brien" 'given (list "A" "B")))
                    'generalPractitioner (list (hasheq 'reference "Practitioner/a"))))
  (define text (json-html r structure ref))
  ;; the root, the definition's order, the base's page for an inherited element, links, escaping
  (check-true (string-prefix? text "<pre class=\"json\" data-fhir=\"generated\""))
  (check-true (string-contains? text "{\r\n  \"<a href=\"p.html#Patient\">resourceType</a>\" : \"Patient\",\r\n  \"<a href=\"res.html#Resource.id\">id</a>\" : \"p\",\r\n  \"<a href=\"p.html#Patient.active\">active</a>\" : true,"))
  (check-true (string-contains? text "\"<a href=\"n.html#HumanName.family\">family</a>\" : \"O\\&quot;Brien\""))
  ;; a reference is followed by a link to what it names
  (check-true (string-contains? text "{\r\n      <a href=\"Practitioner-a.html\" class=\"targetLink\""))
  (check-true (string-suffix? text "}</code></pre>\r\n"))
  ;; Prism's class on request
  (check-true (string-contains? (json-html r structure ref #:prism? #t) "<code class=\"language-json\""))
  ;; a primitive's extensions under its `_name`, after its value
  (define with-ext (hash-set r '_active (hasheq 'id "x")))
  (check-true (regexp-match? #rx"active</a>\" : true,\r\n  \"<a href=\"p.html#Patient.active\">_active</a>\" : {" (json-html with-ext structure ref)))
  ;; the element model's JsonParser: compact (an include), and pretty printed (a download): objects
  ;; indented, an array's items on its line or after `,` at the indent of the objects around them
  (check-equal? (json-compact r structure)
                "{\"resourceType\":\"Patient\",\"id\":\"p\",\"active\":true,\"name\":[{\"family\":\"O\\\"Brien\",\"given\":[\"A\",\"B\"]}],\"generalPractitioner\":[{\"reference\":\"Practitioner/a\"}]}")
  (check-equal? (json-download (hash-set r 'name (list (hasheq 'given (list "A" "B")) (hasheq 'family "C"))) structure)
                (string-append "{\r\n  \"resourceType\" : \"Patient\",\r\n  \"id\" : \"p\",\r\n  \"active\" : true,\r\n"
                               "  \"name\" : [{\r\n    \"given\" : [\"A\",\r\n    \"B\"]\r\n  },\r\n  {\r\n    \"family\" : \"C\"\r\n  }],\r\n"
                               "  \"generalPractitioner\" : [{\r\n    \"reference\" : \"Practitioner/a\"\r\n  }]\r\n}"))
  ;; escapeJson
  (check-equal? (escape-json "a\"b\\c\nd\u00A0") "a\\\"b\\\\c\\nd\\u00a0")
  ;; the XML's size: header, root with its namespace, primitives as value attributes
  (check-equal? (xml-size (hasheq 'resourceType "Patient" 'id "p") structure)
                (string-length "<?xml version=\"1.0\" encoding=\"UTF-8\"?><Patient xmlns=\"http://hl7.org/fhir\"><id value=\"p\"/></Patient>"))
  ;; asked only up to a limit, the count stops past it
  (check-true (> (xml-size (hasheq 'resourceType "Patient" 'id "p") structure #:up-to 10) 10))
  (check-equal? (xml-size (hasheq 'resourceType "Patient" 'id "p") structure #:up-to 1000)
                (xml-size (hasheq 'resourceType "Patient" 'id "p") structure))
  (check-equal? (xml-size (hasheq 'resourceType "Patient" 'id "\u00e9") structure)
                (+ 1 (xml-size (hasheq 'resourceType "Patient" 'id "e") structure)))
  ;; a typed walk: every string of HumanName.given
  (check-equal? (hash-ref (car (hash-ref (map-primitives r structure (lambda (t p v) (if (equal? p "HumanName.given") (string-downcase v) v))) 'name)) 'given)
                '("a" "b")))
