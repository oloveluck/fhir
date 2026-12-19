#lang racket/base
;;; narrative.rkt — a resource's narrative as the IG Publisher generates it when the resource has
;;; none (its NarrativeGenerator in technical mode, GenerationRules.IG_PUBLISHER): the resource's
;;; technical details, then each element the resource holds, in the order its type's definition
;;; lists them (ProfileDrivenRenderer), with each value written as the publisher's DataRenderer
;;; writes a value of its type. A few resource types have renderers of their own (Patient,
;;; Practitioner, PractitionerRole, Organization); a reference names its target by the summary the
;;; target's renderer gives.
;;;
;;; The renderer the publisher runs is HAPI's org.hl7.fhir.services.renderers (7.0.10, the
;;; publisher's jar). It builds a tree of XhtmlNodes by appending; this module builds the same tree
;;; the same way (`xn`, mutable while it is built) and hands back the finished tree as xhtml.rkt's
;;; nodes.
;;;
;;; Data:
;;;   A Ctx is (nctx defs code-display resolve markdown): the definitions in context (canonical ->
;;;   Def), a code's display from the terminology cache (system version code -> string|#f), what a
;;;   reference names among the guide's resources ("Type/id" -> (cons Resource web-path)|#f) and
;;;   the markdown processor (markdown -> html).
;;;   A W (a value as the publisher's ResourceWrapper holds it) is (w name type value ext ed sd path
;;;   root): its element's name (a choice's as `value[x]`), its FHIR type, its JSON (a primitive's
;;;   scalar, #f when it has only extensions), the `_name` object of a primitive, the element's
;;;   definition, the definition its children are read from and their path there, and the resource
;;;   it is in.

(require racket/list racket/string racket/match
         (only-in fhir/canonical core-definition-url)
         (only-in fhir/kernel/extension-definition extension-definition-url)
         (only-in fhir/core/r4/extensions ext:data-absent-reason ext:iso21090-nullFlavor
                  ext:structuredefinition-display-hint)
         (only-in fhir/core/r4/codes code:structure-definition-kind code:contact-point-system
                  code:narrative-status)
         (only-in fhir/site/definitions def-resource def-path)
         (only-in fhir/site/phrases phrase)
         (only-in fhir/site/xhtml el el-children txt txt? txt-content hash-map-order parse-xhtml-fragment))

(provide (struct-out nctx) narrative narrative-status narrative+status narrated? resource-summary
         display-value display-system
         current-iso-months?)

(struct nctx (defs code-display resolve markdown naming-system))

;; ---------------------------------------------------------------------------------------------
;; the tree being built (XhtmlNode): an element whose attributes and children are appended

(struct xn (name [attrs #:mutable] [kids #:mutable]))   ; kids reversed
(define (node name) (xn name '() '()))
(define (add! x c) (set-xn-kids! x (cons c (xn-kids x))) c)
(define (tag! x name) (add! x (node name)))
(define (attr! x n v) (when v (set-xn-attrs! x (append (filter (λ (p) (not (equal? (car p) n))) (xn-attrs x)) (list (cons n v))))) x)
(define (tx! x s) (when s (add! x s)) x)
(define (para! x) (tag! x "p"))
(define (b! x) (tag! x "b"))
(define (span! x style title) (attr! (attr! (tag! x "span") "style" style) "title" title))
(define (ah! x href [title #f]) (attr! (attr! (tag! x "a") "href" href) "title" title))
(define (code! x [text #f]) (let ([c (tag! x "code")]) (tx! c text) c))
(define (an! x name) (tx! (attr! (tag! x "a") "name" name) " "))
(define (has-kids? x) (pair? (xn-kids x)))
;; sep! : xn string -> void   XhtmlNode.sep: the separator, when something is there already
(define (sep! x s) (when (has-kids? x) (tx! x s)))
;; text-with-breaks! : xn string -> void   addTextWithLineBreaks
(define (text-with-breaks! x s)
  (define lines (string-split s "\n" #:trim? #f))
  (for ([l (in-list lines)] [i (in-naturals)])
    (unless (zero? i) (tag! x "br"))
    (tx! x l)))
(define (style-of styles) (string-join styles "; "))

;; finished : xn -> el   the tree as xhtml.rkt nodes (attributes in the order a HashMap keeps them)
(define (finished x)
  (el (xn-name x) (hash-map-order (xn-attrs x))
      (merge (for/list ([c (in-list (reverse (xn-kids x)))])
               (cond [(string? c) (txt c)] [(xn? c) (finished c)] [else c])))))
(define (merge ns)
  (let loop ([ns ns] [acc '()])
    (cond [(null? ns) (reverse acc)]
          [(and (txt? (car ns)) (pair? acc) (txt? (car acc)))
           (loop (cdr ns) (cons (txt (string-append (txt-content (car acc)) (txt-content (car ns)))) (cdr acc)))]
          [else (loop (cdr ns) (cons (car ns) acc))])))

;; ---------------------------------------------------------------------------------------------
;; definitions

(define core (core-definition-url ""))
(define (str j k) (let ([v (and (hash? j) (hash-ref j k #f))]) (and (string? v) v)))
(define (lst j k) (let ([v (and (hash? j) (hash-ref j k #f))]) (if (list? v) v '())))

;; definition : Ctx string -> json|#f   a canonical's resource
(define (definition c url) (let ([d (and url ((nctx-defs c) url))]) (and d (def-resource d))))
;; web-path : Ctx string -> string|#f
(define (web-path-of c url) (let ([d (and url ((nctx-defs c) url))]) (and d (def-path d))))
;; type-definition : Ctx string -> json|#f   the core StructureDefinition of a type
(define (type-definition c type) (definition c (string-append core type)))

(define elements-memo (make-weak-hasheq))
(define (elements sd) (hash-ref! elements-memo sd (λ () (lst (hash-ref sd 'snapshot (hasheq)) 'element))))

(define (tail path) (let ([m (regexp-match #rx"[^.]*$" path)]) (car m)))
(define (type-codes ed) (filter values (map (λ (t) (str t 'code)) (lst ed 'type))))
(define (primitive-type? t) (and t (char-lower-case? (string-ref t 0))))
(define (kind-of c t) (let ([sd (and t (type-definition c t))]) (and sd (str sd 'kind))))

;; children-for : Ctx json string -> (values json string (listof ElementDefinition))
;; getChildrenForPath: the elements directly below a path (a content reference followed); none
;; there, and the element has one type, that type's definition's
(define (children-for c sd path)
  (define els (elements sd))
  (define path*
    (or (for/first ([e (in-list els)] #:when (and (equal? (str e 'path) path) (str e 'contentReference)))
          (define ref (let ([r (str e 'contentReference)]) (substring r (or (index-of-char r #\#) 0))))
          (for/or ([e1 (in-list els)]) (and (equal? ref (string-append "#" (or (str e1 'id) ""))) (str e1 'path))))
        path))
  (define target (for/last ([e (in-list els)] #:when (equal? (str e 'path) path*)) e))
  (define results
    (for/list ([e (in-list els)]
               #:when (let ([p (str e 'path)])
                        (and p (string-prefix? p (string-append path* "."))
                             (not (string-contains? (substring p (add1 (string-length path*))) ".")))))
      e))
  (cond
    [(and (null? results) target (= 1 (length (type-codes target))))
     (define tsd (type-definition c (car (type-codes target))))
     (if tsd (children-for c tsd (str tsd 'type)) (values sd path* '()))]
    [else (values sd path* results)]))
(define (index-of-char s ch) (for/first ([x (in-string s)] [i (in-naturals)] #:when (char=? x ch)) i))

;; ---------------------------------------------------------------------------------------------
;; values

(struct w (name type value ext ed sd path root) #:transparent)

(define (capitalize s) (if (string=? s "") s (string-append (string-upcase (substring s 0 1)) (substring s 1))))

;; resource-w : Ctx Resource -> W
(define (resource-w c r)
  (define type (str r 'resourceType))
  (define sd (type-definition c type))
  (w type type r #f (and sd (car (elements sd))) sd type r))

;; children : Ctx W -> (listof W)   loadChildren: what the value holds, in its definition's order
(define (children c v)
  (cond
    [(primitive-type? (w-type v))
     (define e (w-ext v))
     (if (hash? e) (object-children c (w-root v) (type-definition c (w-type v)) (w-type v) e) '())]
    [(not (hash? (w-value v))) '()]
    [(not (w-sd v)) '()]
    [else (object-children c (w-root v) (w-sd v) (w-path v) (w-value v))]))

(define (object-children c root sd path obj)
  (define-values (sd* path* els) (children-for c sd path))
  (append*
   (for/list ([e (in-list els)])
     (define name (tail (str e 'path)))
     (cond
       [(string-suffix? name "[x]")
        (define stem (substring name 0 (- (string-length name) 3)))
        (append* (for/list ([t (in-list (type-codes e))])
                   (values-of c root sd* e name (string-append stem (capitalize t)) t obj)))]
       [else (values-of c root sd* e name name (let ([ts (type-codes e)]) (and (= 1 (length ts)) (car ts))) obj)]))))

;; values-of : … -> (listof W)   an element's values under one JSON key (a list's items in order)
(define (values-of c root sd e name key type obj)
  (define v (hash-ref obj (string->symbol key) (λ () (void))))
  (define x (hash-ref obj (string->symbol (string-append "_" key)) (λ () (void))))
  (define (one value ext)
    (define t (cond [(and (hash? value) (str value 'resourceType)) (str value 'resourceType)]
                    [(member type '("Resource" #f)) (if (str e 'contentReference) "BackboneElement" (or type "BackboneElement"))]
                    [else type]))
    (define resource? (and (hash? value) (str value 'resourceType) #t))
    ;; a value of a datatype has its children where the datatype is defined
    (define datatype? (and (not resource?) (not (member t '("BackboneElement" "Element"))) (not (primitive-type? t))
                           (equal? (kind-of c t) (code:structure-definition-kind "complex-type"))))
    (w name t (if (eq? value 'null) absent value) (and (hash? ext) ext) e
       (if (or resource? datatype?) (type-definition c t) sd)
       (if (or resource? datatype?) t (str e 'path))
       (if resource? value root)))
  (cond
    [(and (void? v) (void? x)) '()]
    [(or (list? v) (list? x))
     (define vs (if (list? v) v '()))
     (define xs (if (list? x) x '()))
     (for/list ([i (in-range (max (length vs) (length xs)))])
       (one (if (< i (length vs)) (list-ref vs i) absent) (if (< i (length xs)) (list-ref xs i) #f)))]
    [else (list (one (if (void? v) absent v) (if (void? x) #f x)))]))
(define absent 'absent)   ; a primitive with no value (only its extensions)
(define (absent? x) (eq? x absent))

(define (named? x name) (let ([n (w-name x)]) (or (equal? n name) (and (string-suffix? n "[x]") (equal? n (string-append name "[x]"))))))
(define (child c v name) (for/first ([x (in-list (children c v))] #:when (named? x name)) x))
(define (children-named c v name) (filter (λ (x) (named? x name)) (children c v)))
(define (has? c v name) (and (child c v name) #t))
;; prim : W -> string|#f   primitiveValue
(define (prim v)
  (define x (if v (w-value v) absent))
  (cond [(string? x) x] [(boolean? x) (if x "true" "false")] [(number? x) (number-text x)] [else #f]))
(define (prim-of c v name) (prim (child c v name)))
(define (number-text v)
  (cond [(and (exact? v) (integer? v)) (number->string v)]
        [(and (real? v) (integer? v) (< (abs v) 1e15)) (number->string (inexact->exact v))]
        [else (number->string v)]))
(define (primitive? v) (primitive-type? (w-type v)))
(define (resource? v) (and (hash? (w-value v)) (str (w-value v) 'resourceType) #t))
(define (empty-w? v) (and (absent? (w-value v)) (not (w-ext v))))

;; ---------------------------------------------------------------------------------------------
;; terminology

;; lookup-code : Ctx string|#f string|#f string|#f -> string|#f   a code's display (lookupCode)
(define (lookup-code c system version code)
  (or (and system code (local-display c system code))
      (and system code ((nctx-code-display c) system version code))
      code))
(define (local-display c system code)
  (define cs (definition c system))
  (and cs (equal? (str cs 'resourceType) "CodeSystem")
       (let find ([concepts (lst cs 'concept)])
         (for/or ([k (in-list concepts)])
           (if (equal? (str k 'code) code) (str k 'display) (find (lst k 'concept)))))))

;; translated-code : Ctx W -> string   getTranslatedCode: a code's display in the code system its
;; element's value set takes codes from, when that is one system
(define (translated-code c v)
  (define code (prim v))
  (define vs-url (let ([b (and (w-ed v) (hash-ref (w-ed v) 'binding #f))]) (str b 'valueSet)))
  (define vs (and vs-url (definition c vs-url)))
  (define compose (and vs (hash-ref vs 'compose #f)))
  (define system (and (hash? compose) (null? (lst compose 'exclude)) (= 1 (length (lst compose 'include)))
                      (str (car (lst compose 'include)) 'system)))
  (or (and system code (or (local-display c system code) ((nctx-code-display c) system #f code))) code ""))

;; display-system : Ctx string|#f -> string
(define (display-system c system)
  (cond
    [(not system) (phrase "DATA_REND_NOT_STAT")]
    [(equal? system "http://loinc.org") (phrase "DATA_REND_LOINC")]
    [(string-prefix? system "http://snomed.info") (phrase "DATA_REND_SNOMED")]
    [(equal? system "http://www.nlm.nih.gov/research/umls/rxnorm") (phrase "DATA_REND_RXNORM")]
    [(equal? system "http://hl7.org/fhir/sid/icd-9") (phrase "DATA_REND_ICD")]
    [(equal? system "http://dicom.nema.org/resources/ontology/DCM") (phrase "DATA_REND_DICOM")]
    [(equal? system "http://unitsofmeasure.org") (phrase "GENERAL_UCUM")]
    [(equal? system "http://ncicb.nci.nih.gov/xml/owl/EVS/Thesaurus.owl") (phrase "GENERAL_NCI_THES")]
    [(equal? system "urn:iso:std:iso:3166") (phrase "DATA_REND_ISO_COUNTRY")]
    [(equal? system "http://unstats.un.org/unsd/methods/m49/m49.htm") (phrase "DATA_REND_UN_REGIONS")]
    [(let ([cs (definition c system)]) (and cs (equal? (str cs 'resourceType) "CodeSystem") cs))
     => present]
    [else (tails system)]))
(define (present r) (or (str r 'title) (str r 'name) (str r 'id) ""))
(define (tails s) (if (string-contains? s "/") (car (regexp-match #rx"[^/]*$" s)) s))

;; link-for-code : Ctx string|#f string|#f string|#f -> string|#f   getLinkForCode
(define (link-for-code c system version code)
  (define (with-code base none) (if (and code (not (string=? code ""))) (string-append base code) none))
  (cond
    [(not system) #f]
    [(equal? system "http://snomed.info/sct") (and code (string-append "http://snomed.info/id/" code))]
    [(equal? system "http://loinc.org") (with-code "https://loinc.org/" "https://loinc.org/")]
    [(equal? system "http://www.nlm.nih.gov/research/umls/rxnorm")
     (with-code "https://mor.nlm.nih.gov/RxNav/search?searchBy=RXCUI&searchTerm=" "https://www.nlm.nih.gov/research/umls/rxnorm/index.html")]
    [(equal? system "http://ncicb.nci.nih.gov/xml/owl/EVS/Thesaurus.owl")
     (with-code "https://ncit.nci.nih.gov/ncitbrowser/ConceptReport.jsp?code=" "https://ncit.nci.nih.gov/ncitbrowser/pages/home.jsf")]
    [(equal? system "urn:iso:std:iso:3166") (with-code "https://en.wikipedia.org/wiki/ISO_3166-2:" "https://en.wikipedia.org/wiki/ISO_3166-2")]
    [else
     (define cs (definition c system))
     (define path (and cs (equal? (str cs 'resourceType) "CodeSystem") (web-path-of c system)))
     (and path (if (and code (not (string=? code ""))) (string-append path "#" (or (str cs 'id) "") "-" (nmtokenize code)) path))]))
;; nmtokenize : string -> string   Utilities.nmtokenize: a character no XML name token holds as `-`
(define (nmtokenize s) (regexp-replace* #rx"[^A-Za-z0-9._:-]" s "-"))

;; ---------------------------------------------------------------------------------------------
;; dates (technical mode, with the IG Publisher's formats)

;; display-date-time : W -> string
(define (display-date-time v)
  (define s (prim v))
  (cond
    [(not s) ""]
    [(regexp-match #px"^(-?\\d{4})$" s) => cadr]
    [(and (not (current-iso-months?)) (regexp-match #px"^(\\d{4})-(\\d{2})$" s))
     => (λ (m) (format "~a ~a" (vector-ref months (sub1 (string->number (caddr m)))) (cadr m)))]
    [(regexp-match #px"^\\d{4}-\\d{2}-\\d{2}$" s) s]
    [(regexp-match #px"^(\\d{4}-\\d{2}-\\d{2})T(\\d{2}:\\d{2}:\\d{2})(?:\\.\\d+)?(Z|[+-]\\d{2}:\\d{2})$" s)
     => (λ (m) (string-append (cadr m) " " (caddr m)
                              (if (equal? (cadddr m) "Z") "+0000" (string-replace (cadddr m) ":" ""))))]
    [else s]))
;; current-iso-months? : (parameter boolean)   a month written as the technical mode writes it with
;; no date formats in the context (uuuu-MM): how the publisher draws a Bundle's entries, where the
;; page's own resource has `MMM uuuu`
(define current-iso-months? (make-parameter #f))
(define months #("Jan" "Feb" "Mar" "Apr" "May" "Jun" "Jul" "Aug" "Sep" "Oct" "Nov" "Dec"))

;; ---------------------------------------------------------------------------------------------
;; the status of a rendering (RenderingStatus): whether extensions were rendered

(define current-extensions? (make-parameter #f))
(define (extensions!) (let ([b (current-extensions?)]) (when (box? b) (set-box! b #t))))

;; ---------------------------------------------------------------------------------------------
;; displaying a value as text (displayDataType)

(define (display-data-type c v)
  (cond
    [(or (not v) (empty-w? v)) ""]
    [else
     (match (w-type v)
       ["Coding" (display-coding c v)]
       ["CodeableConcept" (display-codeable-concept c v)]
       ["CodeableReference" (if (has? c v "reference") (display-reference c (child c v "reference"))
                                (display-codeable-concept c (child c v "concept")))]
       ["Identifier" (display-identifier c v)]
       ["ContactDetail" (display-contact-detail c v)]
       ["HumanName" (display-human-name c v)]
       ["Address" (display-address c v)]
       ["ContactPoint" (display-contact-point c v)]
       [(or "Quantity" "Age" "Duration" "Distance" "Count" "SimpleQuantity") (display-quantity c v)]
       ["Range" (display-range c v)]
       ["Period" (display-period c v)]
       ["Timing" (display-timing c v)]
       ["Annotation" (or (prim-of c v "text") "")]
       ["Ratio" (string-append (display-quantity c (child c v "numerator")) " / " (display-quantity c (child c v "denominator")))]
       ["Reference" (display-reference c v)]
       ["Money" (phrase "DATA_REND_CURRENCY" (prim-of c v "currency") (prim-of c v "value"))]
       ["base64Binary" (let ([s (or (prim v) "")]) (if (<= (string-length s) 32) s (string-append (substring s 0 32) "...")))]
       [(or "dateTime" "date" "instant") (display-date-time v)]
       [t (cond
            [(primitive? v) (or (prim v) "")]
            [(member t '("Meta" "Dosage" "Signature" "UsageContext" "RelatedArtifact" "ElementDefinition" "Attachment")) ""]
            [(equal? t "Extension") (display-data-type c (child c v "value"))]
            [else (string-append (phrase "DATA_REND_NO_DISP" t) " ")])])]))

;; display-value : Ctx string jsexpr -> string   displayDataType of a value of a datatype given as
;; FHIR JSON (what a spreadsheet's metadata shows of an identifier, a contact, a jurisdiction)
(define (display-value c type value)
  (display-data-type c (w type type value #f #f (type-definition c type) type value)))

;; DataRenderer.displayContactDetail: the name, the contact points in brackets
(define (display-contact-detail c v)
  (define points (for/list ([p (in-list (children-named c v "telecom"))]) (display-contact-point c p)))
  (string-append (or (prim-of c v "name") "null") (if (null? points) "" (string-append " (" (string-join points ", ") ")"))))

;; DataRenderer.displayReference (a value's display, not a ResourceRenderer's)
(define (display-reference c v)
  (cond [(has? c v "display") (prim-of c v "display")]
        [(has? c v "reference") "?ngen-3"]
        [else "?ngen-4?"]))

(define (display-coding c v)
  (define s (or (prim-of c v "display") ""))
  (define s1 (if (string=? s "") (or (lookup-code c (prim-of c v "system") (prim-of c v "version") (prim-of c v "code")) "") s))
  (cond
    [(string=? s1 "") (code-triple (prim-of c v "system") (prim-of c v "version") (prim-of c v "code"))]
    [(has? c v "system") (string-append s1 " (" (code-triple (prim-of c v "system") (prim-of c v "version") (prim-of c v "code")) ")")]
    [(has? c v "code") (string-append s1 " (" (prim-of c v "code") ")")]
    [else s1]))
(define (code-triple system version code)
  (string-append (or system "") (if version (string-append "|" version) "") "#" (or code "")))

(define (display-codeable-concept c v)
  (define codings (children-named c v "coding"))
  (define s
    (or (let ([t (prim-of c v "text")]) (and t (not (string=? t "")) t))
        (for/or ([k (in-list codings)]) (let ([d (prim-of c k "display")]) (and d (not (string=? d "")) d)))
        (for/or ([k (in-list codings)])
          (and (has? c k "code") (has? c k "system")
               (let ([d (lookup-code c (prim-of c k "system") (prim-of c k "version") (prim-of c k "code"))])
                 (and d (not (string=? d "")) d))))
        (if (null? codings) "" (or (prim-of c (car codings) "code") ""))))
  s)

(define (display-quantity c q)
  (cond [(not q) ""]
        [else (string-append (or (prim-of c q "value") "?")
                             (cond [(has? c q "unit") (string-append " " (prim-of c q "unit"))]
                                   [(has? c q "code") (string-append " " (prim-of c q "code"))]
                                   [else ""]))]))
(define (display-range c v)
  (string-append (if (has? c v "low") (display-quantity c (child c v "low")) "?") " \u2192 "
                 (if (has? c v "high") (display-quantity c (child c v "high")) "?")))
(define (display-period c p)
  (string-append (if (has? c p "start") (display-date-time (child c p "start")) "(?)") " --> "
                 (if (has? c p "end") (display-date-time (child c p "end")) (phrase "DATA_REND_ONGOING"))))

(define (display-human-name c n)
  (define s
    (string-append
     (if (has? c n "text") (prim-of c n "text")
         (string-append (apply string-append (for/list ([g (in-list (children-named c n "given"))]) (string-append (or (prim g) "") " ")))
                        (if (has? c n "family") (string-append (prim-of c n "family") " ") "")))
     (if (and (has? c n "use") (not (equal? (prim-of c n "use") "usual"))) (format "(~a)" (prim-of c n "use")) "")))
  s)

(define (display-address c a)
  (string-append
   (if (has? c a "text") (prim-of c a "text")
       (string-append (apply string-append (for/list ([l (in-list (children-named c a "line"))]) (string-append (or (prim l) "") " ")))
                      (apply string-append (for/list ([k '("city" "state" "postalCode" "country")] #:when (has? c a k))
                                             (string-append (prim-of c a k) " ")))))
   (if (has? c a "use") (format "(~a)" (prim-of c a "use")) "")))

;; display-contact-point : Ctx W -> string   DataRenderer.displayContactPoint: the system's word
;; for a phone or fax, the value (or -unknown-), the use's display in brackets
(define (display-contact-point c v)
  (define value (prim-of c v "value"))
  (string-append (match (prim-of c v "system")
                   [(code:contact-point-system "phone") "ph: "]
                   [(code:contact-point-system "fax") "fax: "]
                   [_ ""])
                 (if (and value (not (string=? value ""))) value "-unknown-")
                 (if (has? c v "use") (format "(~a)" (translated-code c (child c v "use"))) "")))

(define (display-identifier c ii)
  (define s0 (or (let ([s (prim-of c ii "value")]) (and s (not (string=? s "")) s)) (phrase "DATA_REND_NO_VALUE")))
  (define system (prim-of c ii "system"))
  (define s
    (cond
      [(and (equal? system "urn:ietf:rfc:3986") (string-prefix? s0 "urn:oid:")) (string-append "OID:" (substring s0 8))]
      [(and (equal? system "urn:ietf:rfc:3986") (string-prefix? s0 "urn:uuid:")) (string-append "UUID:" (substring s0 9))]
      [else
       (define ns (and system ((nctx-naming-system c) system)))
       (define s0* (if ns (string-append (car ns) "#" s0) s0))
       (define type (child c ii "type"))
       (let ([s0 s0*])
       (cond
         [type
          (define coding (let ([cs (children-named c type "coding")]) (and (pair? cs) (car cs))))
          (cond
            [(has? c type "text") (string-append (prim-of c type "text") ":\u00A0" s0)]
            [(and coding (has? c coding "display")) (string-append (prim-of c coding "display") ": " s0)]
            [(and coding (has? c coding "code"))
             (define t (lookup-code c (prim-of c coding "system") (prim-of c coding "version") (prim-of c coding "code")))
             (string-append (if (or (not t) (string=? t "")) (prim-of c coding "code") t) ": " s0)]
            [else s0])]
         [system (string-append system "#" s0)]
         [else s0]))]))
  (if (or (has? c ii "use") (has? c ii "period"))
      (string-append s "\u00A0("
                     (if (has? c ii "use") (string-append "use:\u00A0" (prim-of c ii "use")) "")
                     (if (and (has? c ii "use") (has? c ii "period")) ",\u00A0" "")
                     (if (has? c ii "period") (string-append "period:\u00A0" (display-period c (child c ii "period"))) "")
                     ")")
      s))

;; display-timing : Ctx W -> string   displayTiming
(define (display-timing c t)
  (define parts '())
  (define (part! s) (set! parts (cons s parts)))
  (when (has? c t "code") (part! (string-append (phrase "GENERAL_CODE" (display-codeable-concept c (child c t "code"))) " ")))
  (when (has? c t "event")
    (part! (string-append (phrase "DATA_REND_EVENTS" (string-join (for/list ([e (in-list (children-named c t "event"))])
                                                                     (if (prim e) (display-date-time e) "??"))
                                                                   ", "))
                          " ")))
  (define rep (child c t "repeat"))
  (when rep
    (define bounds (child c rep "boundsPeriod"))
    (define (p k) (prim-of c rep k))
    (when (and bounds (has? c bounds "start"))
      (part! (string-append (phrase "DATA_REND_STARTING" (display-date-time (child c bounds "start"))) " ")))
    (when (p "count") (part! (string-append (phrase "DATA_REND_COUNT" (p "count")) " " " times")))
    (when (p "duration")
      (part! (string-append (phrase "DATA_REND_DURATION" (string-append (p "duration") (time-units (p "periodUnit") (equal? (p "duration") "1")))) " ")))
    (when (p "offset") (part! (string-append (p "offset") "min ")))
    (for ([wh (in-list (children-named c rep "when"))]) (part! (event-code (prim wh))))
    (define st
      (string-append
       (if (or (not (p "frequency")) (and (not (p "frequencyMax")) (equal? (p "frequency") "1")))
           (phrase "DATA_REND_ONCE")
           (string-append (p "frequency") (if (p "frequencyMax") (string-append "-" (p "frequencyMax")) "")))
       (if (p "period")
           (string-append " " (phrase "DATA_REND_PER") " " (p "period") (if (p "periodMax") (string-append "-" (p "periodMax")) "")
                          " " (time-units (p "periodUnit") (equal? (p "period") "1")))
           "")))
    (unless (string=? st "") (part! st))
    (when (and bounds (has? c bounds "end"))
      (part! (string-append (phrase "DATA_REND_UNTIL" (display-date-time (child c bounds "end"))) " "))))
  (string-join (reverse parts) ", "))
(define (time-units u singular?)
  (match u
    [#f "??"] ["a" (if singular? "year" "years")] ["d" (if singular? "day" "days")] ["h" (if singular? "hour" "hours")]
    ["min" (if singular? "minute" "minutes")] ["mo" (if singular? "month" "months")] ["s" (if singular? "second" "seconds")]
    ["wk" (if singular? "week" "weeks")] [_ (format "?~a?" u)]))
(define event-phrases
  (hash "c" "DATA_REND_MEALS" "cd" "DATA_REND_ATLUNCH" "cm" "DATA_REND_ATBKFST" "cv" "DATA_REND_ATDINR" "ac" "DATA_REND_BFMEALS"
        "acd" "DATA_REND_BFLUNCH" "acm" "DATA_REND_BFBKFST" "acv" "DATA_REND_BFDINR" "hs" "DATA_REND_BFSLEEP" "pc" "DATA_REND_AFTRMEALS"
        "pcd" "DATA_REND_AFTRLUNCH" "pcm" "DATA_REND_AFTRBKFST" "pcv" "DATA_REND_AFTRDINR" "wake" "DATA_REND_AFTRWKNG"
        "morn" "DATA_REND_MORNING" "morn.early" "DATA_REND_MORNING_EARLY" "morn.late" "DATA_REND_MORNING_LATE" "noon" "DATA_REND_NOON"
        "aft" "DATA_REND_AFTERNOON" "aft.early" "DATA_REND_AFTERNOON_EARLY" "aft.late" "DATA_REND_AFTERNOON_LATE" "eve" "DATA_REND_EVENING"
        "eve.early" "DATA_REND_EVENING_EARLY" "eve.late" "DATA_REND_EVENING_LATE" "night" "DATA_REND_NIGHT" "phs" "DATA_REND_AFTER_SLEEP"
        "imd" "DATA_REND_IMMEDIATE"))
(define (event-code when)
  (cond [(not when) "??"]
        [(hash-ref event-phrases (string-downcase when) #f) => phrase]
        [else (format "?~a?" when)]))

;; ---------------------------------------------------------------------------------------------
;; rendering a value (renderDataType)

;; render-data-type! : Ctx xn xn W -> boolean
(define (render-data-type! c parent x v)
  (match (w-type v)
    [(or "dateTime" "date" "instant")
     (unless (render-primitive-with-no-value! c x v)
       (tx! x (display-date-time v))
       (check-render-extensions! c x v))]
    [(or "uri" "url" "canonical") (render-uri! c x v)]
    ["Annotation" (render-annotation! c parent x v)]
    ["Coding" (render-coding-with-details! c x v)]
    ["CodeableConcept" (render-codeable-concept! c x v)]
    ["Identifier" (render-identifier! c x v)]
    ["HumanName" (render-human-name! c x v)]
    ["Address" (text-with-breaks! x (display-address c v)) (check-render-extensions! c x v)]
    ["ContactPoint" (render-contact-point! c x v)]
    [(or "Quantity" "Age" "Duration" "Distance" "Count" "SimpleQuantity") (render-quantity! c x v)]
    ["Range" (render-range! c x v)]
    ["Period" (tx! x (if (has? c v "start") (display-date-time (child c v "start")) "??")) (tx! x " --> ")
              (tx! x (if (has? c v "end") (display-date-time (child c v "end")) (phrase "DATA_REND_ONGOING")))]
    ["Reference" (render-reference! c x v)]
    ["Timing" (tx! x (display-timing c v))]
    ["Ratio" (if (has? c v "numerator") (render-quantity! c x (child c v "numerator")) (tx! x "?"))
             (tx! x "/")
             (if (has? c v "denominator") (render-quantity! c x (child c v "denominator")) (tx! x "?"))
             (check-render-extensions! c x v)]
    ["Attachment" (render-attachment! c x v)]
    ["CodeableReference" (if (has? c v "concept") (render-codeable-concept! c x (child c v "concept"))
                             (render-reference! c x (child c v "reference")))]
    ["code" (if (render-primitive-with-no-value! c x v) (void) (tx! x (translated-code c v)))]
    ["markdown" (add-markdown! c (or parent x) (prim v))]
    ["base64Binary" (code! x (prim v))]
    [t (cond
         [(primitive? v) (unless (render-primitive-with-no-value! c x v) (tx! x (or (prim v) "")))]
         [else (tx! x (string-append (phrase "DATA_REND_NO_DISP" t) " ")) #f])])
  (not (and (not (primitive? v))
            (not (member (w-type v) '("Annotation" "Coding" "CodeableConcept" "Identifier" "HumanName" "Address"
                                      "ContactPoint" "Quantity" "Age" "Duration" "Distance" "Count" "SimpleQuantity"
                                      "Range" "Period" "Timing" "Reference" "Ratio" "Attachment" "CodeableReference"))))))

;; add-markdown! : Ctx xn string -> void
(define (add-markdown! c x text)
  (when text
    (define html ((nctx-markdown c) text))
    (define nodes (parse-xhtml-fragment (string-append "<div>" (or html "") "</div>")))
    (for ([n (in-list (or nodes '()))]) (add! x n))))

(define ext-dar (extension-definition-url ext:data-absent-reason))
(define ext-nf (extension-definition-url ext:iso21090-nullFlavor))

;; render-primitive-with-no-value! : Ctx xn W -> boolean
(define (render-primitive-with-no-value! c x v)
  (cond
    [(not (absent? (w-value v))) #f]
    [else
     (for ([e (in-list (children-named c v "extension"))] [i (in-naturals)])
       (unless (zero? i) (tx! x ", "))
       (define url (prim-of c e "url"))
       (define val (child c e "value"))
       (cond
         [(equal? url ext-dar) (tx! x (string-append (phrase "DATA_REND_ABSENT_BECAUSE") " ")) (display-code! c x val)]
         [(equal? url ext-nf) (tx! x (string-append (phrase "DATA_REND_NULL_BECAUSE") " ")) (display-code! c x val)]
         [else
          (define def (definition c url))
          (tx! (code! x) (string-append (if def (present def) (tail-url url)) ": "))
          (when val (render-data-type! c #f x val))]))
     (extensions!)
     #t]))
(define (tail-url u) (if (and u (string-contains? u "/")) (car (regexp-match #rx"[^/]*$" u)) (or u "")))
;; display-code! : the code of a value (its display looked up)
(define (display-code! c x v)
  (when v (tx! x (if (primitive? v) (or (prim v) "") (display-data-type c v)))))

;; check-render-extensions! : Ctx xn W -> void   extensions on a value whose value is primitive
(define (check-render-extensions! c x v)
  (define exts (children-named c v "extension"))
  (define renderable (filter (λ (e) (let ([val (child c e "value")]) (and val (primitive? val) (definition c (prim-of c e "url"))))) exts))
  (when (pair? renderable)
    (extensions!)
    (tx! x " (")
    (for ([e (in-list renderable)] [i (in-naturals)])
      (unless (zero? i) (tx! x ", "))
      (define def (definition c (prim-of c e "url")))
      (tx! x (string-append (present def) ": "))
      (render-data-type! c #f x (child c e "value")))
    (tx! x ")")))

(define (render-quantity! c x q)
  (when (has? c q "comparator") (tx! x (prim-of c q "comparator")))
  (when (has? c q "value") (tx! x (prim-of c q "value")))
  (cond [(has? c q "unit") (tx! x (string-append " " (prim-of c q "unit")))]
        [(and (has? c q "code") (has? c q "system"))
         (if (equal? (prim-of c q "system") "http://unitsofmeasure.org")
             (tx! x (string-append " " (prim-of c q "code")))
             (tx! x (format "(unit ~a from ~a)" (prim-of c q "code") (prim-of c q "system"))))])
  (when (has? c q "code")
    (tx! (span! x "background: LightGoldenRodYellow" #f)
         (string-append " " (phrase "DATA_REND_DETAILS" (display-system c (prim-of c q "system")))
                        (prim-of c q "code") " = '"
                        (or (lookup-code c (prim-of c q "system") #f (prim-of c q "code")) "") "')")))
  (check-render-extensions! c x q))

(define (render-range! c x q)
  (tx! x (if (has? c q "low") (or (prim-of c (child c q "low") "value") "") "?"))
  (tx! x "-")
  (tx! x (if (has? c q "high") (or (prim-of c (child c q "high") "value") "") "?"))
  (when (and (has? c q "low") (has? c (child c q "low") "unit"))
    (tx! x (string-append " " (prim-of c (child c q "low") "unit")))))

(define (render-annotation! c parent x a)
  (when (has? c a "text") (add-markdown! c (tag! (or parent x) "blockquote") (prim-of c a "text")))
  (when (has? c a "author")
    (tx! x (string-append (phrase "DATA_REND_BY") " "))
    (define au (child c a "author"))
    (if (equal? (w-type au) "Reference") (tx! x (prim-of c au "reference")) (tx! x (prim au))))
  (when (has? c a "time")
    (when (has? c a "author") (tx! x " "))
    (tx! x "@")
    (tx! x (display-date-time (child c a "time")))))

(define (render-coding-with-details! c x v)
  (define s0 (or (prim-of c v "display") ""))
  (define s (if (string=? s0 "") (or (lookup-code c (prim-of c v "system") (prim-of c v "version") (prim-of c v "code")) "") s0))
  (define link (link-for-code c (prim-of c v "system") (prim-of c v "version") (prim-of c v "code")))
  (define xi (if link (ah! x link) x))
  (tx! xi (display-system c (prim-of c v "system")))
  (tx! xi ": ")
  (tx! xi (prim-of c v "code"))
  (unless (string=? s "") (tx! x " (") (tx! x s) (tx! x ")"))
  (when (has? c v "version") (tx! x (string-append " " (phrase "DATA_REND_VERSION" (prim-of c v "version") ")"))))
  (check-render-extensions! c x v))

(define (render-codeable-concept! c x v)
  (unless (empty-w? v)
    (define s (display-codeable-concept c v))
    (define codes
      (string-join (for/list ([k (in-list (children-named c v "coding"))] #:when (and (has? c k "code") (has? c k "system")))
                     (format "{~a ~a}" (prim-of c k "system") (prim-of c k "code")))
                   ", "))
    (text-with-breaks! (span! x #f (string-append (phrase "DATA_REND_CODES") codes)) s)
    (check-render-extensions! c x v)))

(define (render-identifier! c x ii)
  (cond
    [(has? c ii "type")
     (define type (child c ii "type"))
     (define coding (let ([cs (children-named c type "coding")]) (and (pair? cs) (car cs))))
     (cond [(has? c type "text") (tx! x (prim-of c type "text"))]
           [(and coding (has? c coding "display")) (tx! x (prim-of c coding "display"))]
           [(and coding (has? c coding "code")) (tx! x (lookup-code c (prim-of c coding "system") (prim-of c coding "version") (prim-of c coding "code")))])
     (tx! x "/")]
    [(has? c ii "system")
     (define system (prim-of c ii "system"))
     (define ns ((nctx-naming-system c) system))
     (cond
       [(and ns (caddr ns)) (tx! (ah! x (caddr ns) (cadr ns)) (car ns))]
       [ns (tx! x (car ns))]
       [(equal? system "urn:oid:2.51.1.3") (tx! (ah! x "https://www.gs1.org/standards/id-keys/gln" (phrase "DATA_REND_GLN")) "GLN")]
       [else (code! x system)])
     (tx! x "/")])
  (tx! x (let ([s (prim-of c ii "value")]) (if (and s (not (string=? s ""))) s (phrase "DATA_REND_NO_VALUE"))))
  (when (or (has? c ii "use") (has? c ii "period"))
    (tx! x "\u00A0") (tx! x "(")
    (when (has? c ii "use") (tx! x (phrase "DATA_REND_USE")) (tx! x "\u00A0") (tx! x (prim-of c ii "use")))
    (when (and (has? c ii "use") (has? c ii "period")) (tx! x ",") (tx! x "\u00A0"))
    (when (has? c ii "period") (tx! x (phrase "DATA_REND_PERIOD")) (tx! x "\u00A0") (tx! x (display-period c (child c ii "period"))))
    (tx! x ")"))
  (check-render-extensions! c x ii))

(define (render-human-name! c x n)
  (define s
    (string-append
     (if (has? c n "text") (prim-of c n "text")
         (string-append (apply string-append (for/list ([g (in-list (children-named c n "given"))]) (string-append (or (prim g) "") " ")))
                        (if (has? c n "family") (string-append (prim-of c n "family") " ") "")))
     (if (and (has? c n "use") (not (equal? (prim-of c n "use") "usual")))
         (format "(~a)" (translated-code c (child c n "use")))
         "")))
  (text-with-breaks! x s)
  (check-render-extensions! c x n))

(define (render-contact-point! c x v)
  (define value (prim-of c v "value"))
  (match (prim-of c v "system")
    [#f (tx! x (display-contact-point c v))]
    [(code:contact-point-system "email") (tx! (ah! x (string-append "mailto:" (or value ""))) value)]
    [(code:contact-point-system "phone") (if (and value (string-prefix? value "+"))
                 (tx! (ah! x (string-append "tel:" (string-replace value " " ""))) value)
                 (tx! x (display-contact-point c v)))]
    [(code:contact-point-system "url") (if (and value (regexp-match? #rx"^https?://" value)) (tx! (ah! x value) value) (tx! x value))]
    [(or (code:contact-point-system "fax") (code:contact-point-system "other") (code:contact-point-system "pager")
         (code:contact-point-system "sms")) (tx! x (display-contact-point c v))]
    [_ (void)]))

(define (render-attachment! c x v)
  (define ct (prim-of c v "contentType"))
  (cond
    [(has? c v "url")
     (define url (prim-of c v "url"))
     (when ct (tx! x (string-append ct " @ ")))
     (define a (ah! x url))
     (tx! a url)
     (when (regexp-match? #rx"^[a-z]+:" url)
       (tx! a " ")
       (attr! (attr! (attr! (tag! a "img") "src" "external.png") "alt" "") "style" "vertical-align: baseline"))]
    [(has? c v "data") (tx! x (format "~a: ~a" ct (display-data-type c (child c v "data"))))]))

;; render-uri! : Ctx xn W -> void   renderUri (ResourceRenderer's): a definition it names, by its
;; title and page; else a link when it is one
(define (render-uri! c x v)
  (unless (render-primitive-with-no-value! c x v)
    (define u (prim v))
    (cond
      [(string-prefix? u "mailto:") (tx! (ah! x u) (substring u 7))]
      [(definition c u)
       => (λ (r) (define path (web-path-of c u))
            (tx! (ah! x (or path u)) (resource-summary c r)))]
      [(regexp-match? #rx"^https?://" u) (tx! (ah! x u) u)]
      [else (tx! x u)])))

;; ---------------------------------------------------------------------------------------------
;; references (ResourceRenderer.renderReference)

(define (render-reference! c x v)
  (define display (child c v "display"))
  (define actual (child c v "reference"))
  (define id (child c v "identifier"))
  (cond
    [(and actual (prim actual))
     (define ref (prim actual))
     (define rr (resolve c (w-root v) ref))
     (define (disp default) (if (and display (prim display)) (display-data-type c display) default))
     (cond
       [(not rr)
        (if (or (regexp-match? #rx"^https?://" ref) (regexp-match? local-ref ref))
            (tx! (ah! x ref) (disp ref))
            (tx! (code! x) (disp ref)))]
       [else (tx! (ah! x (cdr rr)) (disp (resource-summary c (car rr))))])]
    [(and display id) (render-data-type! c #f x display) (tx! x " (Identifier: ") (render-identifier! c x id) (tx! x ")")]
    [display (render-data-type! c #f x display)]
    [id (tx! x "Identifier: ") (render-identifier! c x id)]
    [else (tx! x "?rref?")])
  (check-render-extensions! c x v))
(define local-ref #px"^((http|https)://([A-Za-z0-9\\\\\\.\\:\\%\\$]*\\/)*)?[A-Z][A-Za-z]+\\/[A-Za-z0-9\\-\\.]{1,64}(\\/_history\\/[A-Za-z0-9\\-\\.]{1,64})?$")

;; resolve : Ctx Resource string -> (cons Resource string)|#f   a reference's target and its page:
;; a contained resource (#id), else one of the guide's
(define (resolve c root ref)
  (cond
    [(string-prefix? ref "#")
     (define tid (substring ref 1))
     (for/first ([r (in-list (lst root 'contained))] #:when (equal? (str r 'id) tid))
       (cons r (string-append "#hc" tid)))]
    [else ((nctx-resolve c) (car (string-split ref "/_history/")))]))

;; ---------------------------------------------------------------------------------------------
;; summaries (buildSummary)

;; resource-summary : Ctx Resource -> string
(define (resource-summary c r)
  (define v (resource-w c r))
  (match (str r 'resourceType)
    ["Patient" (patient-summary c v)]
    ["Practitioner" (practitioner-summary c v)]
    ["Organization" (organization-summary c v)]
    ["PractitionerRole" (practitioner-role-summary c v)]
    ["DiagnosticReport"
     (phrase "DIAG_REP_SUMMARY"
             (let ([code (child c v "code")]) (if code (display-codeable-concept c code) (phrase "DIAG_REP_UNSPECIFIED_CODE")))
             (let ([s (child c v "subject")]) (if s (summary-reference c s 0) (phrase "DIAG_REP_UNSPECIFIED_SUBJECT"))))]
    [_ (profile-driven-summary c v)]))

(define (datatype? c t) (and t (member (kind-of c t) (list (code:structure-definition-kind "complex-type") (code:structure-definition-kind "primitive-type"))) #t))

(define (profile-driven-summary c v)
  (define kids (children c v))
  (define type (w-type v))
  (or (for*/first ([name '("title" "name" "code")]
                   [p (in-list kids)]
                   #:when (and (equal? (w-name p) name) (datatype? c (w-type p)) (not (empty-w? p))))
        (string-append type " " (display-data-type c p)))
      (let ()
        (define parts
          (for*/list ([g (in-list (groups kids))]
                      [ed (in-value (w-ed (car (cdr g))))]
                      #:when (and ed (not (equal? (car g) "contained"))
                                  (not (string-prefix? (or (str (hash-ref ed 'base (hasheq)) 'path) "") "Resource."))
                                  (simple? c ed) (include-in-summary? c ed (cdr g))))
            (phrase "PROF_DRIV_SUMM_PROP" (car g) (string-join (map (λ (x) (display-data-type c x)) (cdr g)) ","))))
        (if (null? parts) (phrase "PROF_DRIV_SUMM_NONE" type) (phrase "PROF_DRIV_SUMM" type (string-join parts "; "))))))

(define (include-in-summary? c ed vals)
  (cond
    [(and (string-suffix? (tail (str ed 'path)) "active") (pair? vals) (equal? (prim (car vals)) "true")) #f]
    [(eq? (hash-ref ed 'isModifier #f) #t) #t]
    [(eq? (hash-ref ed 'mustSupport #f) #t) #t]
    [(and (= 1 (length (type-codes ed))) (member (car (type-codes ed)) '("Address" "Contact" "Reference" "Uri" "Url" "Canonical"))) #f]
    [else #t]))

;; groups : (listof W) -> (listof (cons name (listof W)))   childrenInGroups
(define (groups kids)
  (for/fold ([acc '()] #:result (reverse (map (λ (g) (cons (car g) (reverse (cdr g)))) acc))) ([k (in-list kids)])
    (if (assoc (w-name k) acc)
        (map (λ (g) (if (equal? (car g) (w-name k)) (cons (car g) (cons k (cdr g))) g)) acc)
        (cons (list (w-name k) k) acc))))

;; the participants' summaries (ParticipantRendererBase)
(define (choose-id c v) (for/fold ([id #f]) ([t (in-list (children-named c v "identifier"))]) (choose id t c preferred-id?)))
(define (choose-name c v) (for/fold ([n #f]) ([t (in-list (children-named c v "name"))]) (choose n t c preferred-name?)))
(define (choose old new c better?) (cond [(not old) new] [(better? (prim-of c new "use") (prim-of c old "use")) new] [else old]))
(define (preferred-id? new old)
  (cond [(equal? new old) #f] [(not new) #t]
        [else (match new
                ["official" (not (member old '("usual")))]
                ["old" (not (member old '("official" "secondary" "usual")))]
                ["secondary" (not (member old '("official" "usual")))]
                ["temp" (not (member old '("official" "secondary" "usual")))]
                ["usual" #t] [_ #f])]))
(define (preferred-name? new old)
  (cond [(equal? new old) #f] [(not new) #t]
        [(not old) (and (member new '("official" "usual")) #t)]
        [else (match old
                [(or "anonymous" "maiden" "nickname" "old" "temp") (and (member new '("official" "usual")) #t)]
                ["official" (equal? new "usual")]
                [_ #f])]))

(define (patient-summary c v)
  (define id (choose-id c v))
  (define n (choose-name c v))
  (define gender (child c v "gender"))
  (define dt (child c v "birthDate"))
  (string-append
   (if n (display-human-name c n) (phrase "PAT_NO_NAME"))
   " "
   (if gender (translated-code c gender) (phrase "PAT_NO_GENDER"))
   ", "
   (if dt (phrase "PAT_DOB" (display-date-time dt)) (phrase "PAT_NO_DOB"))
   (if id (string-append " ( " (display-identifier c id) ")") "")))

(define (practitioner-summary c v)
  (define id (choose-id c v))
  (define n (choose-name c v))
  (string-append (if n (string-trim (display-human-name c n)) (phrase "PRAC_NO_NAME"))
                 (if id (string-append " (" (display-identifier c id) ")") "")))

(define (concept-text c cc) (if (has? c cc "text") (prim-of c cc "text") (display-codeable-concept c cc)))
(define (append-concepts c lst)
  (if (null? lst) "" (string-append " (" (string-join (map (λ (cc) (concept-text c cc)) lst) ", ") ")")))
(define (append-id c v) (let ([id (choose-id c v)]) (if id (string-append " (" (display-identifier c id) ")") "")))

(define (organization-summary c v)
  (string-append (or (prim-of c v "name") (phrase "ORG_NO_NAME"))
                 (append-concepts c (children-named c v "type"))
                 (append-id c v)))

(define (reference-text c ref depth)
  (cond [(has? c ref "display") (prim-of c ref "display")]
        [else (define s (summary-reference c ref depth)) (if (string-prefix? s "->") (substring s 2) s)]))
;; summary-reference : ResourceRenderer.displayReference
(define (summary-reference c ref depth)
  (define display (child c ref "display"))
  (define actual (child c ref "reference"))
  (cond
    [(and actual (prim actual))
     (define rr (resolve c (w-root ref) (prim actual)))
     (string-append "->" (cond [(and display (prim display)) (display-data-type c display)]
                               [(not rr) (prim actual)]
                               [(>= depth 5) "???"]
                               [else (resource-summary c (car rr))]))]
    [display (string-append "->" (display-data-type c display))]
    [(child c ref "identifier") => (λ (id) (string-append "id: " (display-identifier c id)))]
    [else "?ref?"]))

(define (practitioner-role-summary c v)
  (string-append
   (if (has? c v "practitioner") (reference-text c (child c v "practitioner") 0) (phrase "PRR_NO_PRACT"))
   (let ([codes (children-named c v "code")])
     (if (null? codes) "" (string-append ": " (string-join (map (λ (cc) (concept-text c cc)) codes) ", "))))
   (if (has? c v "organization") (string-append " " (phrase "PRR_AT" (reference-text c (child c v "organization") 0))) "")
   (append-id c v)))

;; ---------------------------------------------------------------------------------------------
;; the narrative (ProfileDrivenRenderer.buildNarrative)

;; tech-details! : Ctx xn W -> void   renderResourceTechDetails
(define (tech-details! c x r)
  (define id (prim-of c r "id"))
  (tx! (b! (attr! (para! x) "class" "res-header-id"))
       (phrase "PROF_DRIV_GEN_NARR_TECH" (w-type r) (or id "")))
  (when (and id (not (string=? id "")))
    (an! x id)
    (an! x (string-append "hc" id)))
  (define lang (prim-of c r "language"))
  (define ir (prim-of c r "implicitRules"))
  (define meta (let ([m (child c r "meta")]) (and m (pair? (children c m)) m)))
  (define version-id (and meta (child c meta "versionId")))
  (define last-updated (and meta (child c meta "lastUpdated")))
  (define source (and meta (child c meta "source")))
  (when (or lang version-id last-updated ir source meta)
    (define div (attr! (tag! x "div") "style"
                       (style-of '("display: inline-block" "background-color: #fbffeb" "padding: 6px" "margin: 4px"
                                   "border: 1px solid #8da1b4" "border-radius: 5px" "line-height: 60%"))))
    (define (plate) (attr! (para! div) "style" "margin-bottom: 0px"))
    (define p (plate))
    (define first? #t)
    (define (sep) (unless first? (tx! p "; ")) (set! first? #f))
    (when version-id (sep) (tx! p (phrase "RES_REND_VER" (prim version-id))))
    (when last-updated (sep) (tx! p (phrase "RES_REND_UPDATED" (display-date-time last-updated))))
    (when lang (sep) (tx! p (phrase "RES_REND_LANGUAGE" lang)))
    (when ir (sep) (tx! (b! (plate)) (phrase "RES_REND_SPEC_RULES" ir)))
    (when meta
      (define profiles (children-named c meta "profile"))
      (when (pair? profiles)
        (define pp (plate))
        (tx! pp (string-append (pluralize (phrase "GENERAL_PROF") (length profiles)) ": "))
        (for ([bw (in-list profiles)] [i (in-naturals)])
          (unless (zero? i) (tx! pp ", "))
          (render-canonical! c pp (prim bw))))
      (for ([key '("tag" "security")] [label (list (phrase "RES_REND_TAG") (phrase "GENERAL_SECURITY_LABEL"))])
        (define items (children-named c meta key))
        (when (pair? items)
          (define pp (plate))
          (tx! pp (string-append (pluralize label (length items)) ": "))
          (for ([bw (in-list items)] [i (in-naturals)])
            (unless (zero? i) (tx! pp ", "))
            (render-coding-with-details! c pp bw)))))))
(define (pluralize s n) (if (= n 1) s (string-append s "s")))

;; render-canonical! : Ctx xn string -> void   a canonical: the definition's title on its page
(define (render-canonical! c x url)
  (define r (definition c url))
  (define path (and r (web-path-of c url)))
  (cond [(not r) (code! x url)]
        [(not path) (code! x url) (tx! x (string-append " (" (present r) ")"))]
        [else (tx! (ah! x path) (present r))]))

;; simple? : Ctx ElementDefinition -> boolean   isSimple
(define (simple? c e)
  (define ts (type-codes e))
  (cond
    [(null? ts) #f]
    [(and (= 1 (length ts)) (member (car ts) '("Element" "BackboneElement"))) #f]
    [(> (length ts) 1) #t]
    [else
     (match (kind-of c (car ts))
       [(code:structure-definition-kind "primitive-type") #t]
       [(code:structure-definition-kind "complex-type") (and (member (car ts) '("Extension" "CodeableConcept" "Coding" "Annotation" "Identifier" "HumanName" "SampledData"
                                               "Address" "ContactPoint" "ContactDetail" "Timing" "Range" "Quantity" "Ratio" "Period" "Reference"))
                            #t)]
       [_ #f])]))

;; Group: (group name url values) — a property, or an extension's url with its values
(struct group (name url values))

;; split-extensions : Ctx (listof W) -> (listof group)
(define (split-extensions c kids)
  (for/fold ([acc '()] #:result (reverse (map (λ (g) (group (group-name g) (group-url g) (reverse (group-values g)))) acc)))
            ([g (in-list (groups kids))])
    (cond
      [(member (car g) '("extension" "modifierExtension"))
       (for/fold ([acc acc]) ([v (in-list (cdr g))])
         (define url (prim-of c v "url"))
         (cond
           [(not url) acc]
           [(findf (λ (x) (equal? (group-url x) url)) acc)
            (map (λ (x) (if (equal? (group-url x) url) (group (group-name x) url (cons v (group-values x))) x)) acc)]
           [else (cons (group (car g) url (list v)) acc)]))]
      [else (cons (group (car g) #f (reverse (cdr g))) acc)])))

;; generate-by-profile! : Ctx W json string (listof ElementDefinition) xn string -> void
(define (generate-by-profile! c e sd defn kids-defs x path)
  (cond
    [(null? kids-defs)
     (when (member (kind-of c (w-type e)) (list (code:structure-definition-kind "complex-type") (code:structure-definition-kind "primitive-type")))
       (render-leaf! c e defn x x))]
    [else
     (define pl (split-extensions c (children c e)))
     (for ([round2? '(#f #t)])
       (for ([p (in-list pl)] #:when (pair? (group-values p)))
         (define ed (for/first ([d (in-list kids-defs)] #:when (equal? (str d 'path) (string-append path "." (group-name p)))) d))
         (when (and ed (not (string-prefix? (or (str (hash-ref ed 'base (hasheq)) 'path) "") "Resource.")))
           (generate-element! c sd x path p ed round2?))))]))

;; render-leaf! : Ctx W ElementDefinition xn xn -> void
(define (render-leaf! c v defn parent x)
  (cond
    [(or (equal? (w-type v) "Extension") (resource? v)) (void)]
    [(not (render-data-type! c parent x v))
     (tx! x " (")
     (for ([k (in-list (filter (λ (k) (and (not (equal? (w-type k) "Extension")) (can-render-data-type? c (w-type k)))) (children c v)))]
           [i (in-naturals)])
       (unless (zero? i) (tx! x "; "))
       (tx! x (phrase "GENERAL_DATA_DISPLAY_PROPERTY" (w-name k) (display-data-type c k))))
     (tx! x ")")]))
(define (can-render-data-type? c t)
  (or (primitive-type? t)
      (member t '("Annotation" "Coding" "CodeableConcept" "Identifier" "HumanName" "Address" "Dosage" "Expression" "Money" "ContactPoint"
                  "Quantity" "Age" "Duration" "Distance" "Count" "RelativeTime" "Range" "Period" "Timing" "SampledData" "Reference"
                  "UsageContext" "ContactDetail" "Ratio" "Attachment" "CodeableReference"))))

(define (display-hints ed)
  (define hint (for/or ([e (in-list (lst ed 'extension))])
                 (and (equal? (str e 'url) (extension-definition-url ext:structuredefinition-display-hint)) (str e 'valueString))))
  (for/fold ([h (hash)]) ([item (in-list (if hint (string-split hint ";") '()))])
    (define parts (string-split item ":"))
    (if (= 1 (length parts)) (hash-set h "value" (string-trim (car parts)))
        (hash-set h (string-trim (car parts)) (string-trim (cadr parts))))))

;; generate-element! : generateElementByProfile
(define (generate-element! c sd x path p ed round2?)
  (define name (group-name p))
  (define vals (group-values p))
  (cond
    [(equal? (str (hash-ref ed 'base (hasheq)) 'path) "DomainResource.contained")
     (when round2?
       (for ([v (in-list vals)] #:when (resource? v) #:unless (specific-renderer? (w-type v)))
         (tag! x "hr")
         (render-resource! c (tag! x "blockquote") v #:contained? #t)))]
    [(and (not round2?) (not (exempt? ed)))
     (define ext? (and (group-url p) #t))
     (when ext? (extensions!))
     (define-values (gsd gpath gkids0) (children-for c sd (string-append path "." name)))
     (define gkids (filter (λ (g) (for/or ([v (in-list vals)]) (pair? (children-named c v (tail (str g 'path)))))) gkids0))
     (cond
       [(and (simple? c ed) (not ext?))
        (define para (if (equal? (xn-name x) "p") x (para! x)))
        (define label (if (string-suffix? name "[x]") (substring name 0 (- (string-length name) 3)) name))
        (begin ; technical mode: a value is shown even when it is the default the display hint names
          (tx! (b! para) label)
          (tx! para ": ")
          (cond
            [(and (render-as-list? ed) (> (length vals) 1))
             (define ul (tag! x "ul"))
             (for ([v (in-list vals)]) (render-leaf! c v ed x (tag! ul "li")))]
            [else
             (for ([v (in-list vals)] [i (in-naturals)])
               (unless (zero? i) (tx! para ", "))
               (render-leaf! c v ed x para))]))]
       [(can-do-table? c path p gkids x)
        (define h (node "h3"))
        (tx! h (capitalize (pluralize-me name)))
        (define tbl (node "table"))
        (attr! tbl "class" "grid")
        (define tr (tag! tbl "tr"))
        (tx! (attr! (tag! tr "td") "style" "display: none") "-")
        (for ([g (in-list gkids)]) (tx! (b! (tag! tr "td")) (capitalize (tail (str g 'path)))))
        (for ([v (in-list vals)])
          (define tr (tag! tbl "tr"))
          (tx! (attr! (tag! tr "td") "style" "display: none") "*")
          (for ([g (in-list gkids)])
            (define vv (children-named c v (tail (str g 'path))))
            (define td (tag! tr "td"))
            (if (null? vv) (tx! td " ")
                (for ([x1 (in-list vv)]) (sep! td ", ") (render-leaf! c x1 g td td)))))
        (when (pair? gkids) (add! x h) (add! x tbl))]
       [ext?
        (define def (definition c (group-url p)))
        (define label (if def (present def) (tail-url (group-url p))))
        (for ([v (in-list vals)])
          (define vp (child c v "value"))
          (define ev (children-named c v "extension"))
          (cond
            [vp (define para (para! x)) (tx! (b! para) label) (tx! para ": ") (render-leaf! c vp ed x para)]
            [(pair? ev)
             (define bq (tag! x "blockquote"))
             (tx! (b! (para! bq)) label)
             (cond
               [(andmap (λ (vv) (has? c vv "value")) ev)
                (define ul (tag! bq "ul"))
                (for ([vv (in-list ev)])
                  (define li (tag! ul "li"))
                  (tx! li (prim-of c vv "url")) (tx! li ": ")
                  (render-leaf! c (child c vv "value") ed x li))]
               [else
                (define ext-sd (type-definition c "Extension"))
                (define-values (esd epath ekids) (children-for c ext-sd "Extension"))
                (for ([vv (in-list ev)]) (generate-by-profile! c vv esd ed ekids bq "Extension"))])]))]
       [else
        (for ([v (in-list vals)])
          (define bq (tag! x "blockquote"))
          (tx! (b! (para! bq)) name)
          (generate-by-profile! c v gsd ed gkids bq gpath))])]
    [else (void)]))

(define (exempt? ed)
  (or (equal? (str (hash-ref ed 'base (hasheq)) 'path) "DomainResource.text")
      (member (str ed 'path) '("Composition.subject" "Composition.section"))))
(define (render-as-list? ed) (let ([ts (type-codes ed)]) (and (= 1 (length ts)) (member (car ts) '("Address" "Reference")) #t)))
(define (default-value? hints vals)
  (and (= 1 (length vals)) (primitive? (car vals))
       (let ([v (prim (car vals))]) (and v (not (string=? v "")) (equal? v (hash-ref hints "default" #f))))))
(define (can-do-table? c path p gkids x)
  (and (not (group-url p)) (not (equal? (xn-name x) "p")) (pair? gkids)
       (for/and ([e (in-list gkids)])
         (and (simple? c e) (pair? (type-codes e))
              (<= (length (for/list ([v (in-list (group-values p))]
                                     #:when (for/or ([g (in-list (children c v))])
                                              (equal? (string-append path "." (group-name p) "." (w-name g)) (str e 'path))))
                            v))
                  1)))))
(define (pluralize-me s)
  (cond [(member (string-downcase s) '("equipment" "information" "rice" "money" "species" "series" "fish" "sheep")) s]
        [(regexp-match? #rx"[^aeiou]y$" s) (string-append (substring s 0 (sub1 (string-length s))) "ies")]
        [(regexp-match? #rx"(s|x|ch|sh)$" s) (string-append s "es")]
        [else (string-append s "s")]))

(define (specific-renderer? t) (member t '("Patient" "Practitioner" "Organization" "PractitionerRole" "DiagnosticReport")))

;; narrated? : string -> boolean   whether this module writes the narrative of a resource of a type:
;; the ported renderers', and any type the IG Publisher's RendererFactory gives no renderer of its
;; own (those are drawn by the profile, as here). The others are not written here.
(define (narrated? t)
  (and (string? t)
       (or (and (specific-renderer? t) #t)
           (not (member t '("ActorDefinition" "Bundle" "CapabilityStatement" "CodeSystem" "CompartmentDefinition"
                            "Consent" "ConceptMap" "Endpoint" "ExampleScenario" "Group" "HealthcareService"
                            "ImplementationGuide" "Library" "List" "Location" "NamingSystem" "OperationDefinition"
                            "OperationOutcome" "OrganizationAffiliation" "Parameters" "Provenance" "Questionnaire"
                            "QuestionnaireResponse" "RelatedPerson" "Requirements" "SearchParameter"
                            "StructureDefinition" "StructureMap" "SubscriptionTopic" "TestPlan" "ValueSet"
                            "ViewDefinition" "FeatureDefinition" "WebTemplate"))))))

;; ---------------------------------------------------------------------------------------------
;; the participants' narratives (ParticipantRendererBase and its renderers): a banner of the
;; summary, then a table of four columns

(define (name-cell! tr text title [link #f])
  (define td (attr! (tag! tr "td") "title" title))
  (if link (tx! (ah! td link) text) (tx! td text))
  (attr! td "style" "background-color: #f3f5da"))
(define (render-value! c x v)
  (if (equal? (w-type v) "Reference") (render-reference! c x v) (render-data-type! c #f x v)))
(define (plural key n) (phrase (string-append key (if (= n 1) "_one" "_other"))))

(define (values-row! c tbl label hint vals)
  (when (pair? vals)
    (define tr (tag! tbl "tr"))
    (name-cell! tr label hint)
    (define td (attr! (tag! tr "td") "colspan" "3"))
    (if (= 1 (length vals)) (render-value! c td (car vals))
        (let ([ul (tag! td "ul")]) (for ([v (in-list vals)]) (render-value! c (tag! ul "li") v))))))

;; paired-rows! : a list of (list label hint W) two to a row
(define (paired-rows! c tbl lvs)
  (for/fold ([tr #f]) ([lv (in-list lvs)] [i (in-naturals)])
    (define row (if (even? i) (tag! tbl "tr") tr))
    (name-cell! row (car lv) (cadr lv))
    (define td (tag! row "td"))
    (when (and (even? i) (= i (sub1 (length lvs)))) (attr! td "colspan" "3"))
    (render-value! c td (caddr lv))
    row)
  (void))
(define (labelled label hint v) (and v (list label hint v)))

(define (identifiers-row! c tbl v)
  (define main (choose-id c v))
  (define ids (filter (λ (i) (not (and main (eq? (w-value i) (w-value main))))) (children-named c v "identifier")))
  (when (pair? ids)
    (define tr (tag! tbl "tr"))
    (name-cell! tr (plural "PAT_OTHER_ID" (length ids)) (plural "PAT_OTHER_ID_HINT" (length ids)))
    (define td (attr! (tag! tr "td") "colspan" "3"))
    (if (= 1 (length ids)) (render-data-type! c #f td (car ids))
        (let ([ul (tag! td "ul")]) (for ([i (in-list ids)]) (render-data-type! c #f (tag! ul "li") i))))))

(define (names-row! c tbl v)
  (define main (choose-name c v))
  (define names (filter (λ (n) (not (and main (eq? (w-value n) (w-value main))))) (children-named c v "name")))
  (when (pair? names)
    (define tr (tag! tbl "tr"))
    (name-cell! tr (phrase "PAT_ALT_NAME") (phrase "PAT_ALT_NAME_HINT"))
    (define td (attr! (tag! tr "td") "colspan" "3"))
    (if (= 1 (length names)) (render-data-type! c #f td (car names))
        (let ([ul (tag! td "ul")]) (for ([n (in-list names)]) (render-data-type! c #f (tag! ul "li") n))))))

(define (comms-row! c tbl v hint)
  (define tels (children-named c v "telecom"))
  (define adds (children-named c v "address"))
  (unless (null? (append tels adds))
    (define tr (tag! tbl "tr"))
    (name-cell! tr (phrase "PAT_CONTACT") hint)
    (define td (attr! (tag! tr "td") "colspan" "3"))
    (if (= 1 (length (append tels adds))) (render-data-type! c #f td (car (append tels adds)))
        (let ([ul (tag! td "ul")]) (for ([n (in-list (append tels adds))]) (render-data-type! c #f (tag! ul "li") n))))))

(define (langs-row! c tbl v)
  (define-values (langs pref)
    (for/fold ([langs '()] [pref #f] #:result (values (reverse langs) pref)) ([t (in-list (children-named c v "communication"))])
      (cond [(equal? (w-type t) "CodeableConcept") (values (cons t langs) pref)]
            [(child c t "language") => (λ (l) (values (cons l langs) (if (equal? (prim-of c t "preferred") "true") l pref)))]
            [else (values langs pref)])))
  (when (pair? langs)
    (define tr (tag! tbl "tr"))
    (name-cell! tr (plural "PAT_LANG" (length langs)) (plural "PAT_LANG_HINT" (length langs)))
    (define td (attr! (tag! tr "td") "colspan" "3"))
    (cond [(= 1 (length langs)) (render-data-type! c #f td (car langs)) (when pref (tx! td (string-append " " (phrase "PAT_LANG_PREFERRED"))))]
          [else (define ul (tag! td "ul"))
                (for ([l (in-list langs)])
                  (define li (tag! ul "li"))
                  (render-data-type! c #f li l)
                  (when (eq? l pref) (tx! li (string-append " " (phrase "PAT_LANG_PREFERRED")))))])))

;; extensions-rows! : addExtensions (the urls in the order a HashMap keeps them)
(define (extensions-rows! c tbl v)
  (define by-url
    (for/fold ([acc '()]) ([e (in-list (children-named c v "extension"))])
      (define u (prim-of c e "url"))
      (if (assoc u acc) (map (λ (p) (if (equal? (car p) u) (cons u (append (cdr p) (list e))) p)) acc) (append acc (list (list u e))))))
  (for ([p (in-list (hash-map-order (filter (λ (p) (string? (car p))) by-url)))])
    (define sd (definition c (car p)))
    (when sd
      (define lst* (cdr p))
      (cond
        [(not (ormap (λ (e) (has? c e "extension")) lst*))
         (define tr (tag! tbl "tr"))
         (name-cell! tr (or (str sd 'title) "") (str sd 'description) (web-path-of c (car p)))
         (define td (attr! (tag! tr "td") "colspan" "3"))
         (if (= 1 (length lst*))
             (let ([val (child c (car lst*) "value")]) (when val (render-data-type! c #f td val)))
             (let ([ul (tag! td "ul")]) (for ([e (in-list lst*)]) (let ([val (child c e "value")]) (when val (render-data-type! c #f (tag! ul "li") val))))))]
        [else
         (for ([e (in-list lst*)])
           (define tr (tag! tbl "tr"))
           (name-cell! tr (string-append (or (str sd 'title) "") ":") (str sd 'description))
           (define td (attr! (tag! tr "td") "colspan" "3"))
           (cond
             [(has? c e "extension")
              (define ul (tag! td "ul"))
              (for ([s (in-list (children-named c e "extension"))])
                (define li (tag! ul "li"))
                (tx! li (string-append (or (prim-of c s "url") "") ": "))
                (cond
                  [(has? c s "extension")
                   (for ([t (in-list (children-named c s "extension"))] [i (in-naturals)])
                     (unless (zero? i) (tx! li "; "))
                     (tx! li (string-append (or (prim-of c t "url") "") "="))
                     (let ([val (child c t "value")]) (when val (render-data-type! c #f li val))))]
                  [else (let ([val (child c s "value")]) (when val (render-data-type! c #f li val)))]))]
             [else (let ([val (child c e "value")]) (when val (render-data-type! c #f td val)))]))]))))

(define (banner! c x v)
  (tx! (attr! (para! x) "style" "border: 1px #661aff solid; background-color: #e6e6ff; padding: 10px;") (resource-summary c (w-value v)))
  (tag! x "hr"))
(define (start-table! x) (attr! (tag! x "table") "class" "grid"))
(define (finish-narrative! c x tbl v)
  (unless (has-kids? tbl) (set-xn-kids! x (remq tbl (xn-kids x))))
  (when (has? c v "contained")
    (tag! x "hr")
    (tx! (b! (para! x)) (plural "PAT_CONTAINED" (length (children-named c v "contained"))))
    (for ([r (in-list (children-named c v "contained"))])
      (render-resource! c (tag! x "blockquote") r #:contained? #t))))

(define (patient-narrative! c x v)
  (banner! c x v)
  (define tbl (start-table! x))
  ;; addStatus
  (define st (filter values (list (child c v "active") (child c v "deceased") (child c v "maritalStatus") (child c v "multipleBirth"))))
  (when (pair? st)
    (define count (length st))
    (for/fold ([tr (tag! tbl "tr")] [pos 0]) ([k '("active" "deceased" "maritalStatus" "multipleBirth")]
                                               [label '("PAT_ACTIVE" "PAT_DECEASED" "PAT_MARITAL" "PAT_MUL_BIRTH")]
                                               #:when (child c v k))
      (define pos* (add1 pos))
      (define row (if (and (= pos* 3) (member k '("maritalStatus" "multipleBirth"))) (tag! tbl "tr") tr))
      (name-cell! row (phrase label) (phrase (string-append label "_HINT")))
      (define td (tag! row "td"))
      (when (= pos* count) (attr! td "colspan" "3"))
      (render-data-type! c #f td (child c v k))
      (values row pos*)))
  (identifiers-row! c tbl v)
  (names-row! c tbl v)
  (comms-row! c tbl v (phrase "PAT_CONTACT_HINT"))
  (langs-row! c tbl v)
  (for ([t (in-list (children-named c v "contact"))]) (nok-row! c tbl t))
  (links-row! c tbl v)
  (extensions-rows! c tbl v)
  (finish-narrative! c x tbl v))

(define (nok-row! c tbl bw)
  (define rels (children-named c bw "relationship"))
  (define name (child c bw "name"))
  (define add (child c bw "address"))
  (define gender (let ([g (child c bw "gender")]) (and g (prim g) (translated-code c g))))
  (define period (child c bw "period"))
  (define org (child c bw "organization"))
  (define tels (children-named c bw "telecom"))
  (unless (and (< (length rels) 2) (not name) (not add) (not gender) (not period) (not org) (null? tels))
    (define tr (tag! tbl "tr"))
    (if (= 1 (length rels))
        (name-cell! tr (string-append (display-data-type c (car rels)) ":") (string-append (phrase "PAT_NOM_CONTACT") " " (display-data-type c (car rels))))
        (name-cell! tr (phrase "GENERAL_CONTACT") (phrase "PAT_NOK_CONTACT_HINT")))
    (define ul (tag! (attr! (tag! tr "td") "colspan" "3") "ul"))
    (cond [name (define li (tag! ul "li")) (render-data-type! c #f li name) (when gender (tx! li (string-append " (" gender ")")))]
          [gender (tx! (tag! ul "li") (phrase "PAT_GENDER" gender))])
    (when (> (length rels) 1)
      (define li (tag! ul "li"))
      (tx! li (phrase "PAT_RELN"))
      (for ([r (in-list rels)] [i (in-naturals)]) (unless (zero? i) (tx! li ", ")) (render-data-type! c #f li r)))
    (when add (render-data-type! c #f (tag! ul "li") add))
    (for ([t (in-list tels)]) (render-data-type! c #f (tag! ul "li") t))
    (when org (define li (tag! ul "li")) (tx! li (phrase "PAT_ORG")) (render-data-type! c #f li org))
    (when period (define li (tag! ul "li")) (tx! li (phrase "PAT_PERIOD")) (render-data-type! c #f li period))))

(define (links-row! c tbl v)
  (define refs
    (append (for/list ([t (in-list (children-named c v "generalPractitioner"))]) (cons (phrase "PAT_GP") t))
            (for/list ([t (in-list (children-named c v "managingOrganization"))]) (cons (phrase "PAT_MO") t))
            (for*/list ([t (in-list (children-named c v "link"))]
                        [o (in-value (child c t "other"))] [l (in-value (child c t "type"))] #:when (and o l))
              (cons (match (prim l) ["replaced-by" (phrase "PAT_LINK_REPLBY")] ["replaces" (phrase "PAT_LINK_REPL")]
                      ["refer" (phrase "PAT_LINK_REFER")] ["seealso" (phrase "PAT_LINK_SEE")] [_ "Unknown"])
                    o))))
  (when (pair? refs)
    (define tr (tag! tbl "tr"))
    (name-cell! tr (phrase "PAT_LINKS") (phrase "PAT_LINKS_HINT"))
    (define ul (tag! (attr! (tag! tr "td") "colspan" "3") "ul"))
    (for ([r (in-list refs)])
      (define li (tag! ul "li"))
      (tx! li (car r)) (tx! li ": ")
      (render-reference! c li (cdr r)))))

(define (practitioner-narrative! c x v)
  (banner! c x v)
  (define tbl (start-table! x))
  (paired-rows! c tbl (filter values (list (labelled (phrase "PAT_ACTIVE") (phrase "PAT_ACTIVE_HINT") (child c v "active"))
                                           (labelled (phrase "PAT_DECEASED") (phrase "PRAC_DECEASED_HINT") (child c v "deceased"))
                                           (labelled (phrase "IND_GENDER") (phrase "IND_GENDER_HINT") (child c v "gender"))
                                           (labelled (phrase "IND_DOB") (phrase "IND_DOB_HINT") (child c v "birthDate")))))
  (identifiers-row! c tbl v)
  (names-row! c tbl v)
  (comms-row! c tbl v (phrase "PRAC_CONTACT_HINT"))
  (for ([q (in-list (children-named c v "qualification"))]) (qualification-row! c tbl q))
  (langs-row! c tbl v)
  (extensions-rows! c tbl v)
  (finish-narrative! c x tbl v))

(define (qualification-row! c tbl q)
  (define tr (tag! tbl "tr"))
  (name-cell! tr (phrase "PRAC_QUAL") (phrase "PRAC_QUAL_HINT"))
  (define td (attr! (tag! tr "td") "colspan" "3"))
  (when (has? c q "code") (render-data-type! c #f td (child c q "code")))
  (when (ormap (λ (k) (has? c q k)) '("identifier" "status" "period" "issuer"))
    (define ul (tag! td "ul"))
    (for ([id (in-list (children-named c q "identifier"))])
      (define li (tag! ul "li")) (tx! li (string-append (phrase "PRAC_QUAL_ID") " ")) (render-data-type! c #f li id))
    (for ([k '("status" "period")] [label '("PRAC_QUAL_STATUS" "PAT_PERIOD")] #:when (has? c q k))
      (define li (tag! ul "li")) (tx! li (string-append (phrase label) " ")) (render-data-type! c #f li (child c q k)))
    (when (has? c q "issuer")
      (define li (tag! ul "li")) (tx! li (string-append (phrase "PRAC_QUAL_ISSUER") " ")) (render-reference! c li (child c q "issuer")))))

(define (organization-narrative! c x v)
  (banner! c x v)
  (define tbl (start-table! x))
  (paired-rows! c tbl (filter values (list (labelled (phrase "PAT_ACTIVE") (phrase "PAT_ACTIVE_HINT") (child c v "active")))))
  (values-row! c tbl (phrase "ADM_TYPE") (phrase "ORG_TYPE_HINT") (children-named c v "type"))
  (values-row! c tbl (phrase "ADM_ALIAS") (phrase "ADM_ALIAS_HINT") (children-named c v "alias"))
  (values-row! c tbl (phrase "ADM_DESC") (phrase "ORG_DESC_HINT") (children-named c v "description"))
  (values-row! c tbl (phrase "ORG_PART_OF") (phrase "ORG_PART_OF_HINT") (children-named c v "partOf"))
  (identifiers-row! c tbl v)
  (comms-row! c tbl v (phrase "ORG_CONTACT_HINT"))
  (for ([k (in-list (children-named c v "contact"))]) (contact-detail-row! c tbl k (phrase "ORG_CONTACT_HINT")))
  (for ([q (in-list (children-named c v "qualification"))]) (qualification-row! c tbl q))
  (values-row! c tbl (phrase "ADM_ENDPOINT") (phrase "ADM_ENDPOINT_HINT") (children-named c v "endpoint"))
  (extensions-rows! c tbl v)
  (finish-narrative! c x tbl v))

(define (contact-detail-row! c tbl k hint)
  (define items (append (children-named c k "name") (children-named c k "telecom") (children-named c k "address") (children-named c k "organization")))
  (when (pair? items)
    (define tr (tag! tbl "tr"))
    (name-cell! tr (if (has? c k "purpose") (string-append (concept-text c (child c k "purpose")) ":") (phrase "PAT_CONTACT")) hint)
    (define ul (tag! (attr! (tag! tr "td") "colspan" "3") "ul"))
    (for ([i (in-list items)]) (render-value! c (tag! ul "li") i))
    (when (has? c k "period")
      (define li (tag! ul "li")) (tx! li (string-append (phrase "PAT_PERIOD") " ")) (render-data-type! c #f li (child c k "period")))))

(define (practitioner-role-narrative! c x v)
  (banner! c x v)
  (define tbl (start-table! x))
  (paired-rows! c tbl (filter values (list (labelled (phrase "PAT_ACTIVE") (phrase "PAT_ACTIVE_HINT") (child c v "active"))
                                           (labelled (phrase "PAT_PERIOD") (phrase "IND_PERIOD_HINT") (child c v "period")))))
  (for ([k '("practitioner" "organization" "code" "specialty" "location" "healthcareService" "characteristic")]
        [label '("PRR_PRACT" "PRR_ORG" "PRR_CODE" "PRR_SPECIALTY" "PRR_LOCATION" "PRR_SERVICE" "PRR_CHAR")])
    (values-row! c tbl (phrase label) (phrase (string-append label "_HINT")) (children-named c v k)))
  (identifiers-row! c tbl v)
  (comms-row! c tbl v (phrase "PRR_CONTACT_HINT"))
  (for ([k (in-list (children-named c v "contact"))]) (contact-detail-row! c tbl k (phrase "PRR_CONTACT_HINT")))
  (langs-row! c tbl v)
  (availability-row! c tbl v)
  (values-row! c tbl (phrase "PRR_ENDPOINT") (phrase "PRR_ENDPOINT_HINT") (children-named c v "endpoint"))
  (extensions-rows! c tbl v)
  (finish-narrative! c x tbl v))

(define (availability-row! c tbl v)
  (define available (children-named c v "availableTime"))
  (define not-available (children-named c v "notAvailable"))
  (define exceptions (child c v "availabilityExceptions"))
  (unless (and (null? available) (null? not-available) (not exceptions))
    (define tr (tag! tbl "tr"))
    (name-cell! tr (phrase "PRR_AVAIL") (phrase "PRR_AVAIL_HINT"))
    (define ul (tag! (attr! (tag! tr "td") "colspan" "3") "ul"))
    (for ([at (in-list available)])
      (define li (tag! ul "li"))
      (define days (children-named c at "daysOfWeek"))
      (for ([d (in-list days)] [i (in-naturals)]) (unless (zero? i) (tx! li ", ")) (render-data-type! c #f li d))
      (when (pair? days) (tx! li ": "))
      (cond [(equal? (prim-of c at "allDay") "true") (tx! li (phrase "PRR_ALL_DAY"))]
            [else (define start (child c at "availableStartTime")) (define end (child c at "availableEndTime"))
                  (when (or start end)
                    (when start (render-data-type! c #f li start))
                    (tx! li " - ")
                    (when end (render-data-type! c #f li end)))]))
    (for ([na (in-list not-available)])
      (define li (tag! ul "li"))
      (tx! li (string-append (phrase "PRR_NOT_AVAIL") " "))
      (when (has? c na "description") (render-data-type! c #f li (child c na "description")))
      (when (has? c na "during") (tx! li " (") (render-data-type! c #f li (child c na "during")) (tx! li ")")))
    (when exceptions
      (define li (tag! ul "li")) (tx! li (string-append (phrase "PRR_AVAIL_EXC") " ")) (render-data-type! c #f li exceptions))))

;; render-resource! : Ctx xn W -> void   a resource's narrative into x
(define (render-resource! c x v #:contained? [contained? #f])
  (tech-details! c x v)
  (match (w-type v)
    ["Patient" (patient-narrative! c x v)]
    ["Practitioner" (practitioner-narrative! c x v)]
    ["Organization" (organization-narrative! c x v)]
    ["PractitionerRole" (practitioner-role-narrative! c x v)]
    ["DiagnosticReport" (diagnostic-report-narrative! c x v)]
    [_ (profile-driven-narrative! c x v)]))

;; ---------------------------------------------------------------------------------------------
;; DiagnosticReportRenderer

(define (children-mn c v names)
  (or (for/first ([n (in-list names)] #:when (pair? (children-named c v n))) (children-named c v n)) '()))
(define (same-value? a b) (and a b (equal? (w-value a) (w-value b)) (equal? (w-ext a) (w-ext b))))

(define (diagnostic-report-narrative! c x dr)
  (define h2 (tag! x "h2"))
  (let ([code (child c dr "code")]) (when code (render-data-type! c #f h2 code)))
  (tx! h2 " ")
  (define cats (children-named c dr "category"))
  (when (pair? cats)
    (tx! h2 "(")
    (for ([b (in-list cats)] [i (in-naturals)]) (unless (zero? i) (tx! h2 ", ")) (render-data-type! c #f h2 b))
    (tx! h2 ") "))
  (define tbl (start-table! x))
  (when (has? c dr "subject")
    (define tr (tag! tbl "tr"))
    (tx! (tag! tr "td") (phrase "GENERAL_SUBJ"))
    (define td (tag! tr "td"))
    (define subject (child c dr "subject"))
    (define rr (let ([ref (prim-of c subject "reference")]) (and ref (resolve c (w-root subject) ref))))
    (cond [(not rr) (tx! td (phrase "DIAG_REP_REND_UNABLE"))]
          [(equal? (str (car rr) 'resourceType) "Patient") (tx! td (resource-summary c (car rr)))]
          [else (tx! td (phrase "GENERAL_TODO"))]))
  (define eff (child c dr "effective"))
  (define iss (child c dr "issued"))
  (when eff (define tr (tag! tbl "tr")) (tx! (tag! tr "td") (phrase "DIAG_REP_REND_WHEN")) (render-data-type! c #f (tag! tr "td") eff))
  (when iss (define tr (tag! tbl "tr")) (tx! (tag! tr "td") (phrase "DIAG_REP_REND_REP")) (render-data-type! c #f (tag! tr "td") iss))
  (for ([label '("DIAG_REP_REND_PER" "DIAG_REP_REND_IDENTIFIER" "GENERAL_REQUEST" "DIAG_REP_REND_FORM")]
        [name '("performer" "identifier" "request" "presentedForm")])
    (define items (children-named c dr name))
    (when (pair? items)
      (define tr (tag! tbl "tr"))
      (tx! (tag! tr "td") (pluralize (phrase label) (length items)))
      (define td (tag! tr "td"))
      (for ([v (in-list items)]) (tx! td " ") (render-data-type! c #f td v))))
  (tx! (b! (para! x)) (phrase "DIAG_REP_REND_REPDET"))
  (define results (children-named c dr "result"))
  (when (pair? results) (observations-table! c x (fetch-observations c results) eff iss))
  (when (has? c dr "conclusion")
    (define conc (child c dr "conclusion"))
    (if (equal? (w-type conc) "markdown") (render-data-type! c x x conc) (render-data-type! c #f (para! x) conc)))
  (define coded (children-mn c dr '("conclusionCode" "codedDiagnosis")))
  (when (pair? coded)
    (tx! (b! (para! x)) (phrase "DIAG_REP_REND_CODECON"))
    (define ul (tag! x "ul"))
    (for ([v (in-list coded)]) (render-data-type! c #f (tag! ul "li") v)))
  (for ([cont (in-list (children-named c dr "contained"))])
    (tag! x "hr")
    (render-resource! c x cont #:contained? #t)))

;; an ObservationNode: (list ref resolution contained) — resolution (cons Resource path)|#f
(define (fetch-observations c refs)
  (for/list ([b (in-list refs)] #:when (has? c b "reference"))
    (define ref (prim-of c b "reference"))
    (define rr (resolve c (w-root b) ref))
    (list ref rr (and rr (let ([cs (lst (car rr) 'contained)]) (and (pair? cs) '()))))))
(define (obs-w c o) (and (cadr o) (resource-w c (car (cadr o)))))

(define (observations-table! c root obs eff iss)
  (define tbl (start-table! root))
  (define (any? pred) (for/or ([o (in-list obs)]) (let ([w* (obs-w c o)]) (and w* (pred w*)))))
  (define ref-range? (any? (λ (o) (has? c o "referenceRange"))))
  (define flags? (any? (λ (o) (or (has? c o "interpretation") (has? c o "status")))))
  (define note? (any? (λ (o) (has? c o "note"))))
  (define eff? (any? (λ (o) (and (has? c o "effective") (not (same-value? eff (child c o "effective")))))))
  (define iss? (any? (λ (o) (and (has? c o "issued") (not (same-value? iss (child c o "issued")))))))
  (define cs (+ 2 (for/sum ([b (list ref-range? flags? note? iss? eff?)]) (if b 1 0))))
  (define tr (tag! tbl "tr"))
  (tx! (b! (tag! tr "td")) (phrase "GENERAL_CODE"))
  (tx! (b! (tag! tr "td")) (phrase "GENERAL_VALUE"))
  (when ref-range? (tx! (b! (tag! tr "td")) (phrase "DIAG_REP_REND_REFRAN")))
  (when flags? (tx! (b! (tag! tr "td")) (phrase "GENERAL_FLAGS")))
  (when note? (tx! (b! (tag! tr "td")) (phrase "GENERAL_NOTE")))
  (when eff? (tx! (b! (tag! tr "td")) (phrase "DIAG_REP_REND_WHEN")))
  (when iss? (tx! (b! (tag! tr "td")) (phrase "DIAG_REP_REND_REP")))
  (for ([o (in-list obs)])
    (define tr (tag! tbl "tr"))
    (cond
      [(not (cadr o)) (tx! (tag! (attr! (tag! tr "td") "colspan" (number->string cs)) "i") (phrase "DIAG_REP_REND_NOTRES" (car o)))]
      [else (observation-row! c tr (obs-w c o) (cdr (cadr o)) ref-range? flags? note? eff? iss? eff iss)])))

(define (observation-row! c tr obs ref ref-range? flags? note? eff? iss? eff iss)
  (define td (tag! tr "td"))
  (when (has? c obs "code") (render-data-type! c #f (ah! td ref) (child c obs "code")))
  (when (has? c obs "bodySite") (tx! td " (") (render-data-type! c #f td (child c obs "bodySite")) (tx! td ")"))
  (define td2 (tag! tr "td"))
  (cond [(has? c obs "value") (render-data-type! c #f td2 (child c obs "value"))]
        [(has? c obs "dataAbsentReason")
         (define span (span! td2 "color: maroon" "Error"))
         (tx! span (string-append (phrase "DIAG_REP_REND_ERR") " "))
         (render-data-type! c #f (b! span) (child c obs "dataAbsentReason"))])
  (when ref-range?
    (define td (tag! tr "td"))
    (for ([v (in-list (children-named c obs "referenceRange"))] [i (in-naturals)])
      (unless (zero? i) (tag! td "br"))
      (define type (child c v "type"))
      (when type (render-data-type! c #f td type) (tx! td ": "))
      (define text (child c v "text"))
      (define low (child c v "low"))
      (define high (child c v "high"))
      (cond [text (render-data-type! c #f td text)]
            [(and low high) (render-data-type! c #f td low) (tx! td " - ") (render-data-type! c #f td high)]
            [low (tx! td ">") (render-data-type! c #f td low)]
            [high (tx! td "<") (render-data-type! c #f td high)]
            [else (tx! td "??")])
      (define applies (children-named c v "appliesTo"))
      (define age (child c v "age"))
      (when (or (pair? applies) age)
        (tx! td (string-append " " (phrase "DIAG_REP_REND_FOR") " "))
        (for ([a (in-list applies)] [k (in-naturals)]) (unless (zero? k) (tx! td ", ")) (render-data-type! c #f td a))
        (when age
          (when (pair? applies) (tx! td ", "))
          (tx! td (string-append (phrase "DIAG_REP_REND_AGE") " "))
          (render-data-type! c #f td age)))))
  (define (cell! included? diff names)
    (when included?
      (define td (tag! tr "td"))
      (for/fold ([first? #t]) ([b (in-list (children-mn c obs names))] #:unless (same-value? diff b))
        (unless first? (tx! td ", "))
        (render-data-type! c #f td b)
        #f)
      (void)))
  (cell! flags? #f '("status" "interpretation"))
  (cell! note? #f '("note"))
  (cell! eff? eff '("effective"))
  (cell! iss? iss '("issued")))

(define (profile-driven-narrative! c x v)
  (define sd (w-sd v))
  (cond
    [(not sd) (tx! (attr! (b! (para! x)) "style" "color: maroon") (phrase "PROF_DRIV_EXCP" (phrase "PROF_DRIV_FEXCP" (w-type v))))]
    [else
     (define-values (s p kids) (children-for c sd (w-type v)))
     (generate-by-profile! c v sd (car (elements sd)) kids x (w-type v))]))

;; narrative : Ctx Resource -> el   the resource's narrative: its div
(define (narrative c r)
  (define-values (div status) (narrative+status c r))
  div)
;; narrative-status : Ctx Resource -> string   "generated", or "extensions" when it shows any
(define (narrative-status c r)
  (define-values (div status) (narrative+status c r))
  status)
(define (narrative+status c r)
  (define ext (box #f))
  (define x (node "div"))
  (parameterize ([current-extensions? ext])
    (render-resource! c x (resource-w c r)))
  (define lang (str r 'language))
  (define d (finished x))
  (values (el "div" (append (list (cons "xmlns" "http://www.w3.org/1999/xhtml"))
                            (if lang (list (cons "xml:lang" lang) (cons "lang" lang)) '()))
              (el-children d))
          (if (unbox ext) (code:narrative-status "extensions") (code:narrative-status "generated"))))

(module+ test
  (require rackunit (only-in fhir/sd/sd-index resolve-sd-raw current-sd-packages)
           (only-in fhir/spec-package spec-package-path)
           (only-in fhir/site/definitions def)
           (only-in fhir/site/xhtml compose-xhtml))
  (check-equal? (pluralize-me "species") "species")
  (check-equal? (pluralize-me "category") "categories")
  (check-equal? (pluralize-me "address") "addresses")
  (check-equal? (pluralize-me "name") "names")
  (check-equal? (nmtokenize "a b/c") "a-b-c")
  (check-true (narrated? "Observation"))
  (check-true (narrated? "Patient"))
  (check-false (narrated? "CodeSystem"))
  ;; a profile-driven narrative over the R4 core definitions
  (define core4 (spec-package-path "hl7.fhir.r4.core.tgz" #:optional? #t))
  (when core4
    (parameterize ([current-sd-packages (list core4)])
      (define c (nctx (lambda (u) (let ([sd (resolve-sd-raw u)]) (and sd (def sd #f #f #f #f))))
                      (lambda (sys ver code) #f)
                      (lambda (ref) #f)
                      (lambda (md) md)
                      (lambda (sys) #f)))
      (define obs (hasheq 'resourceType "Observation" 'id "x" 'status "final"
                          'code (hasheq 'text "Weight")
                          'valueQuantity (hasheq 'value 70 'unit "kg")))
      (define text (compose-xhtml (narrative c obs) #:xml? #t #:pretty? #f))
      (check-equal? (narrative-status c obs) "generated")
      ;; (no code system here to say the code's display: the code itself)
      (check-true (string-contains? text "<b>status</b>: final"))
      (check-true (string-contains? text "<b>value</b>: 70 kg"))
      (check-true (string-contains? text "<a name=\"x\"> </a>")))))
