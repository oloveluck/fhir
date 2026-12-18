#lang racket/base
;;; The profile as annotated JSON (the IG Publisher's StructureDefinitionRenderer.pseudoJson and
;;; its generateCoreElem, generateCoreElemSliced and generateCoreElemExtension, ported as written).
;;; A text, not XHTML: each element of the snapshot below the root as a JSON member whose name links
;;; to its definition, its value the element's type, then a comment with its flags and short.
;;;
;;; Data:
;;;   A Profile is a StructureDefinition (jsexpr) with a snapshot.
;;;   An Element is one of the snapshot's elements (jsexpr); elements are told apart by identity,
;;;   as the renderer's List.indexOf tells them (ElementDefinition has no equals of its own).
;;;   Definitions is (string -> def | #f): a canonical (pinned or not) to what the guide's context
;;;   holds, with its web page (fhir/site/definitions).
;;;
;;; Followed as the publisher writes them, though they look like slips: a value set the context
;;; holds (or a terminology server gave the run: the guide's txcache) is linked as the core specification's `null.html` (its render file name is unset in the
;;; run); `// sliced by` takes the "any order" phrase when the slicing IS ordered; a complex
;;; extension says "Not handled yet" twice; a slice's children are checked for slicing against the
;;; list of the slicer's siblings.

(require racket/contract racket/string racket/list
         (only-in fhir/canonical core-definition-url)
         (only-in fhir/core/r4/codes codes:resource-slicing-rules code:resource-slicing-rules
                  code:structure-definition-kind)
         (only-in fhir/kernel/code-set coding-of)
         (only-in fhir/kernel/extension-definition extension-definition-url)
         (only-in fhir/core/r4/extensions ext:structuredefinition-fhir-type)
         fhir/site/phrases fhir/site/definitions)

(provide (contract-out
          [pseudo-json (->* (hash? (-> string? (or/c def? #f)) string?) (#:fetched-value-set (-> string? any/c)) string?)]))

;; small readings of JSON
(define (ref h k [d #f]) (if (hash? h) (hash-ref h k d) d))
(define (str h k) (let ([v (ref h k)]) (and (string? v) v)))
(define (lst h k) (let ([v (ref h k)]) (if (list? v) v '())))
(define (tail p) (car (regexp-match #rx"[^.]*$" p)))
(define (path-of e) (or (str e 'path) ""))
(define (max-of e) (str e 'max))

;; escape-xml : string|#f -> string   Utilities.escapeXml (of nothing, nothing)
(define (escape-xml s)
  (if (not s) ""
      (if (for/or ([c (in-string s)]) (memv c '(#\& #\< #\> #\"))) (let* ([s (string-replace s "&" "&amp;")] [s (string-replace s "<" "&lt;")]
             [s (string-replace s ">" "&gt;")] [s (string-replace s "\"" "&quot;")])
        s) s)))

;; escape-json : string -> string   Utilities.escapeJson
(define (escape-json s)
  (apply string-append
         (for/list ([c (in-string s)])
           (case c
             [(#\") "\\\""] [(#\\) "\\\\"] [(#\newline) "\\n"] [(#\return) "\\r"] [(#\tab) "\\t"]
             [else (string c)]))))

;; working-code : TypeRef -> string|#f   getWorkingCode: the FHIR type an extension names, else the code
(define fhir-type-url (extension-definition-url ext:structuredefinition-fhir-type))
(define (working-code t)
  (or (for/or ([x (in-list (lst t 'extension))] #:when (equal? (str x 'url) fhir-type-url))
        (str x 'valueUrl))
      (str t 'code)))

;; up-first : string -> string
(define (up-first s) (if (string=? s "") s (string-append (string-upcase (substring s 0 1)) (substring s 1))))

;; remove-period : string|#f -> string|#f   Utilities.removePeriod
(define (remove-period s) (if (and s (string-suffix? s ".")) (substring s 0 (sub1 (string-length s))) s))

;; first-key-value : Element string -> any|#f   the value of the first key that starts with a prefix
;; (`fixed` of fixed[x])
(define (prefixed e prefix)
  (for/or ([(k v) (in-hash e)] #:when (string-prefix? (symbol->string k) prefix)) v))

;; pseudo-json : Profile Definitions string -> string   pseudoJson; `spec` is the core
;; specification's path ("http://hl7.org/fhir/R4"); "" for a profile with no snapshot elements
(define (pseudo-json sd defs spec #:fetched-value-set [fetched (lambda (url) #f)])
  (define elements (lst (ref sd 'snapshot) 'element))
  (cond
    [(null? elements) ""]
    [else
     (define core (string-append spec "/"))
     (define vec (list->vector elements))
     (define out (open-output-string))
     (define (emit . ss) (for ([s (in-list ss)]) (write-string s out)))
     (define (def-of url) (and url (defs url)))
     (define (kind-of url) (let ([d (def-of url)]) (and d (str (def-resource d) 'kind))))
     (define (strip-version l) (if (and l (string-contains? l "|")) (car (string-split l "|" #:trim? #f)) l))
     ;; getLinkForProfile of the profile itself
     (define def-page (strip-version (let ([d (def-of (str sd 'url))]) (and d (def-path d)))))
     ;; getChildren : Element -> (listof Element)   the elements directly below, by position
     (define (children-of e)
       (define i (or (for/first ([x (in-vector vec)] [j (in-naturals)] #:when (eq? x e)) j) -1))
       (define p (path-of e))
       (let loop ([j (add1 i)] [acc '()])
         (cond
           [(>= j (vector-length vec)) (reverse acc)]
           [(string-prefix? (path-of (vector-ref vec j)) (string-append p "."))
            (define rest (substring (path-of (vector-ref vec j)) (add1 (string-length p))))
            (loop (add1 j) (if (string-contains? rest ".") acc (cons (vector-ref vec j) acc)))]
           [else (reverse acc)])))
     (define (complex-children? cs) (> (for/sum ([c (in-list cs)]) (if (equal? (path-of c) "Extension.extension") 1 0)) 1))
     (define (last-child cs)
       (let loop ([l (length cs)])
         (if (and (> l 0) (equal? (max-of (list-ref cs (sub1 l))) "0")) (loop (sub1 l)) l)))
     (define (extension? c) (or (string-suffix? (path-of c) ".extension") (string-suffix? (path-of c) ".modifierExtension")))
     (define (extension-child? cs) (for/or ([c (in-list cs)]) (string-suffix? (path-of c) ".extension")))
     (define (was-sliced? child cs)
       (let loop ([cs cs])
         (cond [(null? cs) #f]
               [(eq? (car cs) child) #f]
               [(and (equal? (path-of (car cs)) (path-of child)) (ref (car cs) 'slicing)) #t]
               [else (loop (cdr cs))])))
     (define (slices-of e cs) (filter (lambda (c) (and (not (eq? c e)) (equal? (path-of c) (path-of e)))) cs))
     (define (all-references? e)
       (and (pair? (lst e 'type)) (for/and ([t (in-list (lst e 'type))]) (equal? (working-code t) "Reference"))))
     (define (indent-of n) (apply string-append (for/list ([_ (in-range n)]) "  ")))
     (define (primitive? code) (equal? (kind-of (core-definition-url code)) (code:structure-definition-kind "primitive-type")))
     (define (sd-ns code) (if (regexp-match? #rx"^[a-z]+:" code) code (core-definition-url code)))
     ;; getSrcFile : string -> string|#f
     (define (src-file code)
       (define d (def-of (sd-ns code)))
       (cond [(not d) "?sd-src?"] [else (strip-version (def-path d))]))
     ;; suffix : string string -> string
     (define (suffix link sfx)
       (let ([link (strip-version link)]) (if (string-contains? link "#") link (string-append link "#" sfx))))
     (define (has-type? t) (member (kind-of (sd-ns t)) (list (code:structure-definition-kind "primitive-type")
                                                            (code:structure-definition-kind "complex-type"))))
     ;; fetchTypeDefinition reads no `|version`: a pinned name is no resource to it
     (define (has-resource? t)
       (and (not (string-contains? t "|"))
            (equal? (kind-of (core-definition-url t)) (code:structure-definition-kind "resource"))))
     ;; a list of canonicals as Java prints it
     (define (canonical-list vs) (string-append "[" (string-join (for/list ([v vs]) (format "CanonicalType[~a]" v)) ", ") "]"))
     (define (enhanced-definition e)
       (define d (remove-period (str e 'definition)))
       (define ds (or d "null"))
       (cond [(and (eq? (ref e 'isModifier) #t) (eq? (ref e 'mustSupport) #t)) (string-append ds " " (phrase "SDR_MOD_SUPP"))]
             [(eq? (ref e 'isModifier) #t) (string-append ds " " (phrase "SDR_MOD"))]
             [(eq? (ref e 'mustSupport) #t) (string-append ds " " (phrase "SDR_SUPP"))]
             [else d]))
     (define (member-name! path-name en e)
       (emit "\"<a href=\"" (string-append (or def-page "null") "#" path-name "." en) "\" title=\""
             (escape-xml (enhanced-definition e))
             "\" class=\"dict\"><span style=\"text-decoration: underline\">" en "</span></a>\" : "))
     (define (invariants e)
       (string-join (for/list ([i (in-list (lst e 'constraint))])
                      (string-append (or (str i 'key) "null") ": " (or (str i 'human) "null")))
                    "; "))
     (define (cardinality! unbounded? e)
       (when (pair? (lst e 'constraint))
         (emit " <span style=\"color: brown\" title=\"" (escape-xml (invariants e)) "\"><b>C?</b></span>"))
       (when (and (exact-integer? (ref e 'min)) (> (ref e 'min) 0))
         (emit " <span style=\"color: brown\" title=\"" (phrase "SDR_REQUIRED") "\"><b>R!</b></span>"))
       (when (and unbounded? (equal? (max-of e) "1"))
         (emit " <span style=\"color: brown\" title=\"" (phrase "SDR_LIMITED_ONE") "\"><b>" (phrase "SDR_ONLY_ONE") "</b></span> ")))
     (define (describe-slicing s)
       (define rules (str s 'rules))
       (cond
         [(equal? rules (code:resource-slicing-rules "closed")) ""]
         [else
          (define csv (string-join (for/list ([d (in-list (lst s 'discriminator))])
                                     (string-append (or (str d 'type) "null") ":" (or (str d 'path) "null")))
                                   ", "))
          (define display (if rules (hash-ref (coding-of codes:resource-slicing-rules rules) 'display "") ""))
          (string-append " " (phrase (if (eq? (ref s 'ordered) #t) "SDR_ANY_ORDER" "SDR_SORTED") csv display))]))
     (define (one-of! label short n)
       (emit "<span style=\"color: Gray\">// " label ": <span style=\"color: navy; opacity: 0.8\">" (escape-xml short)
             "</span>. " (phrase "SDR_ONE_OF" (number->string n)) ":</span>\r\n"))
     (define (from-element!) (emit (phrase "SDR_FROM_ELEM" (string-append core "extensibility.html")) "\r\n"))

     ;; generateCoreElem
     (define (core-elem! e indent path-name as-value? type last? complex?)
       (unless (or (and (string-suffix? (path-of e) ".id")
                        (let ([p (path-of e)])
                          (> (for/last ([c (in-string p)] [i (in-naturals)] #:when (char=? c #\.)) i)
                             (for/first ([c (in-string p)] [i (in-naturals)] #:when (char=? c #\.)) i))))
                   (and (not complex?) (string-suffix? (path-of e) ".extension"))
                   (equal? (max-of e) "0"))
         (define indent-s (indent-of indent))
         (emit indent-s)
         (define children (children-of e))
         (define name (tail (path-of e)))
         (define code (and type (working-code type)))
         (define en (let ([en (if as-value? "value[x]" name)])
                      (if (string-contains? en "[x]") (string-replace en "[x]" (up-first (or code "null"))) en)))
         (define base-max (ref (ref e 'base) 'max))
         (define unbounded? (if base-max (equal? base-max "*") (equal? (max-of e) "*")))
         (member-name! path-name en e)
         (define delayed? (or (not type) (pair? children)))
         (when unbounded? (emit "["))
         (cond
           [delayed? (emit "{")]
           [(not code) (emit "&lt;<span style=\"color: darkgreen\">n/a</span>&gt;")]
           [(primitive? code)
            (define quoted? (not (member code '("integer" "boolean" "decimal"))))
            (when quoted? (emit "\""))
            (define fixed (prefixed e "fixed"))
            (cond
              [fixed (emit (escape-json (cond [(string? fixed) fixed]
                                              [(boolean? fixed) (if fixed "true" "false")]
                                              [else (format "~a" fixed)])))]
              [else
               (define l (src-file code))
               (if l
                   (emit "&lt;<span style=\"color: darkgreen\"><a href=\"" (suffix l code) "\">" code "</a></span>&gt;")
                   (emit "&lt;<span style=\"color: darkgreen\">" code "</span>&gt;"))])
            (when quoted? (emit "\""))]
           [else
            (emit "{")
            (emit "<span style=\"color: darkgreen\"><a href=\"" (escape-xml (suffix (or (src-file code) "null") code)) "\">" code "</a></span>")
            (define profiles (filter string? (lst type 'profile)))
            (when (pair? profiles)
              (define tsd (let ([d (def-of (car profiles))]) (and d (def-resource d))))
              (if tsd
                  (emit " (as <span style=\"color: darkgreen\"><a href=\""
                        (escape-xml (string-append (or (def-path (def-of (car profiles))) "null") "#" (or (str tsd 'type) "null")))
                        "\">" (or (str tsd 'name) "null") "</a></span>)")
                  (emit " (as <span style=\"color: darkgreen\">" (canonical-list profiles) "</span>)")))
            (define targets (filter string? (lst type 'targetProfile)))
            (when (pair? targets)
              (define prefix (core-definition-url ""))
              (cond
                [(string-prefix? (car targets) prefix)
                 (define t (substring (car targets) (string-length prefix)))
                 (cond
                   [(has-type? t)
                    (emit "(<span style=\"color: darkgreen\"><a href=\"" (escape-xml (suffix (or (src-file t) "null") t)) "\">" t "</a></span>)")]
                   [(has-resource? t)
                    (emit "(<span style=\"color: darkgreen\"><a href=\"" (escape-xml (string-append core (string-downcase t))) ".html\">" t "</a></span>)")]
                   [else (emit "(" t ")")])]
                [else (emit "(" (canonical-list targets) ")")]))
            (emit "}")])
         (unless delayed?
           (when unbounded? (emit "]"))
           (unless last? (emit ",")))
         (emit " <span style=\"color: Gray\">//</span>")
         (cardinality! unbounded? e)
         (unless (prefixed e "fixed")
           (define vs (str (ref e 'binding) 'valueSet))
           (cond
             [vs
              (emit " <span style=\"color: navy; opacity: 0.8\"><a href=\""
                    (if (or (def-of vs) (fetched vs)) (string-append core "null.html") (string-append vs ".html"))
                    "\" style=\"color: navy\">" (escape-xml (str e 'short)) "</a></span>")]
             [else (emit " <span style=\"color: navy; opacity: 0.8\">" (escape-xml (str e 'short)) "</span>")]))
         (emit "\r\n")
         (when delayed?
           (define l (last-child children))
           (define inner (string-append path-name "." name))
           (for/fold ([c 0] [ext-done? #f] #:result (void)) ([child (in-list children)])
             (cond
               [(extension? child)
                (define c2 (add1 c))
                (unless ext-done?
                  (extension! child children (add1 indent) inner #f (first-type child) (= c2 l) complex?))
                (values (if ext-done? c c2) #t)]
               [(ref child 'slicing)
                (sliced! child children (add1 indent) inner #f (first-type child) (= (add1 c) l) complex?)
                (values (add1 c) ext-done?)]
               [(was-sliced? child children) (values c ext-done?)]
               [(or (= (length (lst child 'type)) 1) (all-references? child))
                (core-elem! child (add1 indent) inner #f (first-type child) (= (add1 c) l) #f)
                (values (add1 c) ext-done?)]
               [else
                (cond
                  [(not (equal? (max-of child) "0"))
                   (emit "<span style=\"color: Gray\">// value[x]: <span style=\"color: navy; opacity: 0.8\">" (escape-xml (str child 'short))
                         "</span>. One of these " (number->string (length (lst child 'type))) ":</span>\r\n")
                   (for/fold ([c c] #:result (values c ext-done?)) ([t (in-list (lst child 'type))])
                     (core-elem! child (add1 indent) inner #f t (= (add1 c) l) #f)
                     (add1 c))]
                  [else (values c ext-done?)])]))
           (emit indent-s "}")
           (when unbounded? (emit "]"))
           (unless last? (emit ","))
           (emit "\r\n"))))

     (define (first-type e) (let ([ts (lst e 'type)]) (and (pair? ts) (car ts))))

     ;; generateCoreElemSliced
     (define (sliced! e children indent path-name as-value? type last? complex?)
       (unless (equal? (max-of e) "0")
         (define name (tail (path-of e)))
         (define en (let ([en (if as-value? "value[x]" name)])
                      (if (string-contains? en "[x]") (string-replace en "[x]" (up-first (or (and type (working-code type)) "null"))) en)))
         (define unbounded? (equal? (max-of e) "*"))
         (define indent-s (indent-of indent))
         (emit indent-s)
         (member-name! path-name en e)
         (emit "[ <span style=\"color: navy\">" (describe-slicing (ref e 'slicing)) "</span>")
         (emit "\r\n")
         (define slices (slices-of e children))
         (for ([slice (in-list slices)] [k (in-naturals 1)])
           (emit indent-s "  ")
           (emit "{ // <span style=\"color: navy; opacity: 0.8\">" (escape-xml (str slice 'short)) "</span>")
           (cardinality! unbounded? slice)
           (emit "\r\n")
           (define ext-children (children-of slice))
           (define ext-complex? (and (complex-children? ext-children) complex?))
           (unless (or ext-complex? (extension-child? ext-children))
             (emit indent-s "  ")
             (from-element!))
           (define l (last-child ext-children))
           (define inner (string-append path-name "." en))
           (for/fold ([cc 0] #:result (void)) ([child (in-list ext-children)])
             (cond
               [(ref child 'slicing)
                (sliced! child children (+ indent 2) inner #f (first-type child) (= (add1 cc) l) ext-complex?)
                (add1 cc)]
               [(was-sliced? child children) cc]
               [(= (length (lst child 'type)) 1)
                (core-elem! child (+ indent 2) inner #f (first-type child) (= (add1 cc) l) ext-complex?)
                (add1 cc)]
               [else
                (one-of! "value[x]" (str child 'short) (length (lst child 'type)))
                (for/fold ([cc cc]) ([t (in-list (lst child 'type))])
                  (core-elem! child (+ indent 2) inner #f t (= (add1 cc) l) #f)
                  (add1 cc))]))
           (emit indent-s (if (= k (length slices)) "  }\r\n" "  },\r\n")))
         (emit indent-s (if last? "]\r\n" "],\r\n"))))

     ;; generateCoreElemExtension
     (define (extension! e children indent path-name as-value? type last? complex?)
       (unless (equal? (max-of e) "0")
         (define name (tail (path-of e)))
         (define en (let ([en (if as-value? "value[x]" name)])
                      (if (string-contains? en "[x]") (string-replace en "[x]" (up-first (or (and type (working-code type)) "null"))) en)))
         (define unbounded? (equal? (max-of e) "*"))
         (define indent-s (indent-of indent))
         (emit indent-s "\"extension\": [\r\n")
         (define slices (slices-of e children))
         (for ([slice (in-list slices)] [k (in-naturals 1)])
           (define profiles (let ([t (first-type slice)]) (if t (filter string? (lst t 'profile)) '())))
           (define url (and (pair? profiles) (car profiles)))
           (define ext-def (def-of url))
           (define sd-ext (and ext-def (def-resource ext-def)))
           (emit indent-s "  ")
           (emit "{ // <span style=\"color: navy; opacity: 0.8\">")
           (cardinality! unbounded? slice)
           (emit (escape-xml (str slice 'short)) "</span>")
           (emit "\r\n")
           (emit indent-s "    ")
           (if sd-ext
               (emit "\"url\": \"<a href=\"" (or (def-path ext-def) "null") "\">" url "</a>\",\r\n")
               (emit "\"url\": \"" (or url "null") "\",\r\n"))
           (define own (children-of slice))
           (define ext-children
             (cond [(pair? own) own]
                   [(not sd-ext) (emit (phrase "SDR_UNK_EXT" (or url "null")) "\r\n") own]
                   [else
                    (define es (lst (ref sd-ext 'snapshot) 'element))
                    (if (null? es) '() (children-of/in es (car es)))]))
           (define value (for/first ([x (in-list ext-children)]
                                     #:when (and (string-contains? (path-of x) ".value") (not (equal? (max-of x) "0"))))
                           x))
           (define inner (string-append path-name "." en))
           (cond
             [value
              (define ts (lst value 'type))
              (cond
                [(= (length ts) 1) (core-elem! value (+ indent 2) inner #f (car ts) #t #f)]
                [else
                 (one-of! "value[x]" (str value 'short) (length ts))
                 (for ([t (in-list ts)]) (core-elem! value (+ indent 2) inner #f t (eq? t (last ts)) #f))])]
             [else (emit (phrase "SDR_NOT_HANDLED_EXT" (string-append "Not handled yet: complex extension " (or url "null"))) "\r\n")])
           (emit indent-s (if (= k (length slices)) "  }\r\n" "  },\r\n")))
         (emit indent-s (if last? "]\r\n" "],\r\n"))))

     ;; getChildren over another list (an extension's own snapshot)
     (define (children-of/in es e)
       (define p (path-of e))
       (let loop ([es (cdr (or (memq e es) (cons #f '())))] [acc '()])
         (cond
           [(null? es) (reverse acc)]
           [(string-prefix? (path-of (car es)) (string-append p "."))
            (define rest (substring (path-of (car es)) (add1 (string-length p))))
            (loop (cdr es) (if (string-contains? rest ".") acc (cons (car es) acc)))]
           [else (reverse acc)])))

     ;; the root
     (define root (car elements))
     (define rn (path-of root))
     (emit " // <span style=\"color: navy; opacity: 0.8\">" (escape-xml (str sd 'title)) "</span>\r\n {\r\n")
     (when (equal? (str sd 'kind) (code:structure-definition-kind "resource"))
       (emit "   \"resourceType\" : \"" (or (str sd 'type) "null") "\",\r\n"))
     (define children (children-of root))
     (define complex (complex-children? children))
     (unless (or complex (extension-child? children)) (from-element!))
     (define l (last-child children))
     (for/fold ([c 0] [ext-done? #f] #:result (void)) ([child (in-list children)])
       (cond
         [(extension? child)
          (define c2 (add1 c))
          (unless ext-done? (extension! child children 2 rn #f (first-type child) (= c2 l) complex))
          (values (if ext-done? c c2) #t)]
         [(ref child 'slicing)
          (sliced! child children 2 rn #f (first-type child) (= (add1 c) l) complex)
          (values (add1 c) ext-done?)]
         [(was-sliced? child children) (values c ext-done?)]
         [(or (= (length (lst child 'type)) 1) (all-references? child))
          (core-elem! child 2 rn #f (first-type child) (= (add1 c) l) complex)
          (values (add1 c) ext-done?)]
         [(not (equal? (max-of child) "0"))
          (one-of! (tail (path-of child)) (str child 'short) (length (lst child 'type)))
          (for/fold ([c c] #:result (values c ext-done?)) ([t (in-list (lst child 'type))])
            (core-elem! child 2 rn #f t (= (add1 c) l) #f)
            (add1 c))]
         [else (values c ext-done?)]))
     (emit "  }\r\n")
     (get-output-string out)]))

(module+ test
  (require rackunit)
  ;; a profile of two elements below its root: a required primitive and a repeating reference
  (define sd (hasheq 'url "http://example.org/p" 'title "P" 'kind "resource" 'type "Patient"
                     'snapshot (hasheq 'element
                                       (list (hasheq 'id "Patient" 'path "Patient" 'min 0 'max "*")
                                             (hasheq 'id "Patient.extension" 'path "Patient.extension" 'min 0 'max "*"
                                                     'type (list (hasheq 'code "Extension")))
                                             (hasheq 'id "Patient.active" 'path "Patient.active" 'min 1 'max "1"
                                                     'definition "Whether it is in use." 'short "In use"
                                                     'type (list (hasheq 'code "boolean")))
                                             (hasheq 'id "Patient.link" 'path "Patient.link" 'min 0 'max "*"
                                                     'base (hasheq 'max "*") 'short "Links"
                                                     'type (list (hasheq 'code "Reference"
                                                                         'targetProfile (list "http://hl7.org/fhir/StructureDefinition/Patient|4.0.1"))))))))
  (define text (pseudo-json sd (lambda (u) #f) "http://hl7.org/fhir/R4"))
  (check-true (string-prefix? text " // <span style=\"color: navy; opacity: 0.8\">P</span>\r\n {\r\n   \"resourceType\" : \"Patient\",\r\n"))
  ;; an extension slicer with no slices is an empty list
  (check-true (string-contains? text "    \"extension\": [\r\n    ],\r\n"))
  ;; the definition without its period is the link's title; required is R!
  (check-true (string-contains? text "title=\"Whether it is in use\" class=\"dict\">"))
  (check-true (string-contains? text "<b>R!</b>"))
  ;; a pinned core target is written as it is (fetchTypeDefinition reads no version); the last member has no comma
  (check-true (string-contains? text "(Patient|4.0.1)}] <span style=\"color: Gray\">//</span>"))
  (check-true (string-suffix? text "  }\r\n"))
  ;; nothing in the snapshot: nothing at all
  (check-equal? (pseudo-json (hasheq 'snapshot (hasheq 'element '())) (lambda (u) #f) "x") ""))
