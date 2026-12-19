#lang racket/base
;;; spreadsheets.rkt — the workbooks the IG Publisher writes beside its pages, as Sheets (xlsx.rkt)
;;; holding what the publisher's spreadsheet generators put in them:
;;;
;;;   StructureDefinition-<id>.xlsx   Metadata (the canonical resource's properties, then the
;;;                                   definition's) and Elements (a row for each snapshot element,
;;;                                   a column for each mapping): StructureDefinitionSpreadsheet-
;;;                                   Generator, as the publisher's ProfileSpreadsheetGenerator
;;;                                   configures it (a profile with must-support elements shows
;;;                                   only those, unsliced, and greys the rest)
;;;   ValueSet-<id>.xlsx              Metadata and a sheet for each include and exclude, and the
;;;                                   expansion the value set carries (ValueSetSpreadsheetGenerator)
;;;   CodeSystem-<id>.xlsx            Metadata, Properties, Filters, Concepts (CodeSystem…)
;;;   <id>.xlsx of a ConceptMap       Metadata and a mapping table for each group (ConceptMap…), its
;;;                                   relationships as R5 states them (an R4 equivalence converted
;;;                                   as the version converter converts it)
;;;   all-profiles.xlsx               every profile's metadata and elements in one workbook, the
;;;                                   profile's id first in each row
;;;   observations-summary.xlsx       the guide's Observation profiles (CrossViewRenderer's list)
;;;
;;; A cell's text is the publisher's: a code as its code, a boolean as true or false, a property a
;;; resource does not have as a cell with no value, a list of items one to a line, a type as its
;;; code with the core definitions' prefix taken away, its target profiles in brackets and its
;;; profiles in braces, a constraint as `key:human {expression}`, a discriminator as
;;; `type:path}` (the brace is the publisher's), a fixed, pattern, example, default, minimum or
;;; maximum value as its text when it is a primitive and its XML when it is not, an identifier, a
;;; contact, a jurisdiction or a keyword as the publisher's DataRenderer displays it.
;;;
;;; Data: resources are FHIR JSON (jsexpr). A Display is (type value -> string), displayDataType of
;;; a datatype's value (narrative.rkt's display-value). An Xml is (type value -> string), a value as
;;; the publisher's XmlParser writes it (json-html's datatype-xml). An Obs is an Observation profile
;;; as CrossViewRenderer collects it (below).

(require racket/contract racket/list racket/string
         (only-in fhir/serialize/read-json jnum? jnum-lexeme)
         (only-in fhir/canonical core-definition-url)
         (only-in fhir/kernel/extension-definition extension-value)
         (only-in fhir/core/r4/extensions ext:structuredefinition-fhir-type ext:elementdefinition-type-must-support)
         (prefix-in r4: (only-in fhir/core/r4/codes code:concept-map-equivalence))
         (prefix-in r5: (only-in fhir/core/r5/codes code:concept-map-relationship))
         fhir/site/xlsx)

(provide (struct-out obs)
         (contract-out
          [structure-definition-sheets (-> hash? (-> string? any/c string?) (-> string? any/c string?) (listof sheet?))]
          [value-set-sheets (-> hash? (-> string? any/c string?) (listof sheet?))]
          [code-system-sheets (-> hash? (-> string? any/c string?) (listof sheet?))]
          [concept-map-sheets (-> hash? (-> string? any/c string?) (listof sheet?))]
          [all-profiles-sheets (-> (listof hash?) (-> string? any/c string?) (-> string? any/c string?) (listof sheet?))]
          [observation-profiles (-> (listof hash?) (listof obs?))]
          [observations-sheets (-> (listof obs?) (-> (or/c string? #f) (or/c string? #f)) (listof sheet?))]))

;; ---- values ----------------------------------------------------------------------------------

(define (str h k) (let ([v (hash-ref h k #f)]) (and (string? v) v)))
(define (lst h k) (let ([v (hash-ref h k '())]) (cond [(list? v) v] [(hash? v) (list v)] [else '()])))

;; text : jsexpr -> string|#f   a primitive's value as asStringValue writes it (#f: none)
(define (text v)
  (cond [(string? v) v]
        [(eq? v #t) "true"]
        [(eq? v #f) "false"]
        [(jnum? v) (jnum-lexeme v)]
        [(exact-integer? v) (number->string v)]
        [(real? v) (number->string v)]
        [else #f]))
(define (prop h k) (let ([v (hash-ref h k (void))]) (if (void? v) #f (text v))))

;; boolean-type-string : jsexpr -> string   BooleanType.toString (the publisher writes a value
;; set's immutable so: "BooleanType[false]", "BooleanType[null]" when it has none)
(define (boolean-type-string v) (format "BooleanType[~a]" (or (text v) "null")))

(define core-prefix (core-definition-url ""))
(define (unprefixed u) (if (string-prefix? u core-prefix) (substring u (string-length core-prefix)) u))

;; choice : hash string -> (cons type value)|#f   an element's `<prefix>[x]`
(define (choice h prefix)
  (for/first ([(k v) (in-hash h)]
              #:when (let ([n (symbol->string k)])
                       (and (> (string-length n) (string-length prefix)) (string-prefix? n prefix)
                            (char-upper-case? (string-ref n (string-length prefix))))))
    (define rest (substring (symbol->string k) (string-length prefix)))
    (cons (if (hash? v) rest (string-append (string-downcase (substring rest 0 1)) (substring rest 1))) v)))

;; rendered : (cons type value)|#f Xml -> string   renderType: a primitive's text, else its XML
(define (rendered c xml)
  (cond [(not c) ""]
        [(hash? (cdr c)) (xml (car c) (cdr c))]
        [else (or (text (cdr c)) "")]))

(define (items xs) (string-join xs "\n"))

;; ---- sheets ------------------------------------------------------------------------------------

(define (body . cells) (row 'body cells #f))
(define (header . cells) (row 'header cells #f))

;; canonical-rows : Resource Display boolean -> (listof Row)   renderCanonicalResource
(define (canonical-rows r display multiple?)
  (define (shown type vs) (for/list ([v (in-list vs)]) (display type v)))
  (append
   (list (header "Property" "Value"))
   (if multiple? (list (body "ID" (str r 'id))) '())
   (list (body "URL" (str r 'url)))
   (for/list ([d (in-list (shown "Identifier" (lst r 'identifier)))]) (body "Identifier" d))
   (list (body "Version" (str r 'version)) (body "Name" (str r 'name)) (body "Title" (str r 'title))
         (body "Status" (prop r 'status)) (body "Experimental" (prop r 'experimental))
         (body "Date" (prop r 'date)) (body "Publisher" (str r 'publisher)))
   (for/list ([d (in-list (shown "ContactDetail" (lst r 'contact)))]) (body "Contact" d))
   (for/list ([d (in-list (shown "CodeableConcept" (lst r 'jurisdiction)))]) (body "Jurisdiction" d))
   (list (body "Description" (str r 'description)) (body "Purpose" (str r 'purpose))
         (body "Copyright" (str r 'copyright)))))

(define metadata-columns '((width 0 15) (width 1 80)))
(define (metadata-sheet rows) (sheet "Metadata" rows metadata-columns #f #f))

;; ---- StructureDefinition ------------------------------------------------------------------------

(define titles
  '("ID" "Path" "Slice Name" "Alias(s)" "Label" "Min" "Max" "Must Support?" "Is Modifier?" "Is Summary?" "Type(s)" "Short"
    "Definition" "Comments" "Requirements" "Default Value" "Meaning When Missing" "Fixed Value" "Pattern" "Example"
    "Minimum Value" "Maximum Value" "Maximum Length" "Binding Strength" "Binding Description" "Binding Value Set" "Code"
    "Slicing Discriminator" "Slicing Description" "Slicing Ordered" "Slicing Rules" "Base Path" "Base Min" "Base Max"
    "Condition(s)" "Constraint(s)"))

(define (structure-rows sd display)
  (append
   (for/list ([k (in-list (lst sd 'keyword))]) (body "Keyword" (display "Coding" k)))
   (list (body "FHIR Version" (prop sd 'fhirVersion)) (body "Kind" (prop sd 'kind)) (body "Type" (str sd 'type))
         (body "Base Definition" (str sd 'baseDefinition)) (body "Abstract" (prop sd 'abstract))
         (body "Derivation" (prop sd 'derivation)))
   (for/list ([c (in-list (lst sd 'context))])
     (body "Context" (format "~a:~a" (or (str c 'type) "null") (or (str c 'expression) "null"))))
   (for/list ([i (in-list (lst sd 'contextInvariant))]) (body "Context Inv." (text i)))))

;; type-item : TypeRef -> string   itemList's TypeRefComponent
(define (type-item t)
  (define (canonicals k) (string-join (map unprefixed (filter string? (lst t k))) "|"))
  (string-append
   (unprefixed (or (extension-value t ext:structuredefinition-fhir-type) (str t 'code) ""))
   (if (pair? (lst t 'targetProfile)) (string-append "(" (canonicals 'targetProfile) ")") "")
   (if (pair? (lst t 'profile)) (string-append " {" (canonicals 'profile) "}") "")
   (if (pair? (lst t 'aggregation)) (string-append " <<" (string-join (filter string? (lst t 'aggregation)) ", ") ">>") "")))

(define (coding-item c)
  (string-append (or (str c 'system) "") (let ([k (str c 'code)]) (if k (string-append "#" k) ""))
                 (let ([d (str c 'display)]) (if d (string-append " (" d ")") ""))))

;; element-cells : Element (listof Mapping)|#f Xml -> (listof Cell)   processElement
(define (element-cells ed maps xml)
  (define binding (hash-ref ed 'binding #f))
  (define slicing (hash-ref ed 'slicing #f))
  (define base (hash-ref ed 'base (hasheq)))
  (define examples (filter hash? (lst ed 'example)))
  (define (flag k) (if (eq? (hash-ref ed k #f) #t) "Y" ""))
  (append
   (list (str ed 'id) (str ed 'path) (str ed 'sliceName) (items (filter string? (lst ed 'alias))) (str ed 'label)
         (or (prop ed 'min) "0") (prop ed 'max) (flag 'mustSupport) (flag 'isModifier) (flag 'isSummary)
         (items (map type-item (filter hash? (lst ed 'type))))
         (str ed 'short) (str ed 'definition) (str ed 'comment) (str ed 'requirements)
         (rendered (choice ed "defaultValue") xml) (str ed 'meaningWhenMissing)
         (rendered (choice ed "fixed") xml) (rendered (choice ed "pattern") xml)
         (if (pair? examples) (rendered (choice (car examples) "value") xml) "")
         (rendered (choice ed "minValue") xml) (rendered (choice ed "maxValue") xml)
         (or (prop ed 'maxLength) ""))
   (if (hash? binding)
       (list (or (prop binding 'strength) "") (str binding 'description) (or (str binding 'valueSet) ""))
       (list "" "" ""))
   (list (items (map coding-item (filter hash? (lst ed 'code)))))
   (if (hash? slicing)
       (list (items (for/list ([d (in-list (filter hash? (lst slicing 'discriminator)))])
                      (format "~a:~a}" (or (str d 'type) "null") (or (str d 'path) "null"))))
             (str slicing 'description)
             (if (eq? (hash-ref slicing 'ordered #f) #t) "Y" "")
             (or (prop slicing 'rules) ""))
       (list "" "" "" ""))
   (list (str base 'path) (or (prop base 'min) "0") (prop base 'max))
   (list (items (filter string? (lst ed 'condition)))
         (items (for/list ([c (in-list (filter hash? (lst ed 'constraint)))])
                  (format "~a:~a {~a}" (or (str c 'key) "null") (or (str c 'human) "null") (or (str c 'expression) "null")))))
   (if maps
       (for/list ([m (in-list maps)])
         (or (for/last ([em (in-list (filter hash? (lst ed 'mapping)))]
                        #:when (equal? (str em 'identity) (str m 'identity)))
               (str em 'map))
             ""))
       '())))

(define (snapshot-elements sd) (filter hash? (lst (hash-ref sd 'snapshot (hasheq)) 'element)))

(define must-support-column 7)
(define slicing-column 27)

;; element-columns : natural -> (listof ColumnOp)   configureSheet's sizes; `maps` the mapping columns
(define (element-columns maps)
  (append
   (for/list ([i (in-range 34)]) (list 'auto i))
   (for/list ([i '(2 3 30 31 32)]) (list 'hide i))
   (for/list ([i+w '((9 . 20) (11 . 100) (12 . 100) (13 . 100) (15 . 20) (16 . 20) (17 . 20) (18 . 20) (34 . 100))])
     (list 'width (car i+w) (cdr i+w)))
   (append* (for/list ([k (in-range maps)])
              (define i (+ (length titles) k))
              (list (list 'width i 50) (list 'auto i))))))

;; structure-definition-sheets : StructureDefinition Display Xml -> Workbook
(define (structure-definition-sheets sd display xml)
  (define maps (filter hash? (lst sd 'mapping)))
  (define elements (snapshot-elements sd))
  (define must-support? (for/or ([ed (in-list elements)]) (eq? (hash-ref ed 'mustSupport #f) #t)))
  (define element-rows
    (for/list ([ed (in-list elements)])
      (define cells (element-cells ed maps xml))
      (row 'body cells
           (and must-support?
                (or (not (equal? (list-ref cells must-support-column) "Y"))
                    (not (equal? (list-ref cells slicing-column) "")))))))
  (define rows (cons (row 'header (append titles (for/list ([m (in-list maps)]) (format "Mapping: ~a" (or (str m 'name) "null")))) #f)
                     element-rows))
  (define last-row (sub1 (length rows)))
  (list (metadata-sheet (append (canonical-rows sd display #f) (structure-rows sd display)))
        (sheet "Elements" rows (element-columns (length maps)) '(2 1)
               (and must-support?
                    (autofilter (format "A1:~a~a" (column-name (+ (length titles) (length maps) -1)) (add1 last-row))
                                (list (cons must-support-column 'not-space) (cons slicing-column 'blank))
                                (format "A2:AI~a" (max last-row 2))
                                '(("$G2<>\"Y\"" . 0) ("$Q2<>\"\"" . 1)))))))

;; all-profiles-sheets : (listof StructureDefinition) Display Xml -> Workbook   in the order given
(define (all-profiles-sheets sds display xml)
  (list (metadata-sheet (append* (for/list ([sd (in-list sds)])
                                   (append (canonical-rows sd display #t) (structure-rows sd display)))))
        (sheet "Elements"
               (cons (row 'header (cons "Structure.ID" titles) #f)
                     (for*/list ([sd (in-list sds)] [ed (in-list (snapshot-elements sd))])
                       (row 'body (cons (str sd 'id) (element-cells ed #f xml)) #f)))
               (element-columns 0) '(2 1) #f)))

;; ---- ValueSet and CodeSystem ---------------------------------------------------------------------

(define terminology-columns '((width 0 30) (width 1 40) (width 1 50)))

;; include-sheet : ConceptSet string natural -> Sheet   genInclude
(define (include-sheet inc mode i)
  (define value-sets (for/list ([u (in-list (filter string? (lst inc 'valueSet)))]) (body u)))
  (cond
    [(str inc 'system)
     (define filters (filter hash? (lst inc 'filter)))
     (define concepts (filter hash? (lst inc 'concept)))
     (sheet (format "~a #~a" mode i)
            (append
             (if (pair? value-sets) (cons (header "ValueSet URL") value-sets) '())
             (if (pair? filters)
                 (cons (header "Property" "Operation" "Value")
                       (for/list ([f (in-list filters)]) (body (str f 'property) (prop f 'op) (str f 'value))))
                 '())
             (if (pair? concepts)
                 (cons (header "Concept" "Description")
                       (for/list ([c (in-list concepts)]) (body (str c 'code) (str c 'display))))
                 '())
             (if (and (null? concepts) (null? filters)) (list (header "Codes") (body "All codes")) '())
             (list (body "" "") (body "System URI" (str inc 'system))))
            terminology-columns #f #f)]
    [else (sheet (format "~a ValueSet #~a" mode i) (cons (header "ValueSet URL") value-sets) terminology-columns #f #f)]))

(define (false-unless-true v) (if (eq? v #t) "" "false"))

;; expansion-sheets : Expansion Display -> (listof Sheet)
(define (expansion-sheets e display)
  (define params (filter hash? (lst e 'parameter)))
  (append
   (if (pair? params)
       (list (sheet "Expansion Parameters"
                    (cons (header "Parameter" "Value")
                          (for/list ([p (in-list params)])
                            (define v (choice p "value"))
                            (body (str p 'name) (if v (if (hash? (cdr v)) (display (car v) (cdr v)) (or (text (cdr v)) "")) ""))))
                    '() #f #f))
       '())
   (list (sheet "Expansion"
                (cons (header "Level" "System" "version" "Code" "Display" "Abstract" "Inactive")
                      (let loop ([cs (filter hash? (lst e 'contains))] [level 1])
                        (append* (for/list ([c (in-list cs)])
                                   (cons (body (number->string level) (str c 'system) (str c 'version) (str c 'code) (str c 'display)
                                               (false-unless-true (hash-ref c 'abstract #f)) (false-unless-true (hash-ref c 'inactive #f)))
                                         (loop (filter hash? (lst c 'contains)) (add1 level)))))))
                '() #f #f))))

;; value-set-sheets : ValueSet Display -> Workbook   renderValueSet
(define (value-set-sheets vs display)
  (define compose (hash-ref vs 'compose (hasheq)))
  (define includes (filter hash? (lst compose 'include)))
  (define excludes (filter hash? (lst compose 'exclude)))
  (define expansion (hash-ref vs 'expansion #f))
  (append
   (list (metadata-sheet (append (canonical-rows vs display #f)
                                 (list (body "Immutable" (boolean-type-string (hash-ref vs 'immutable (void))))))))
   (for/list ([inc (in-list includes)] [i (in-naturals)]) (include-sheet inc "Include" i))
   (for/list ([exc (in-list excludes)] [i (in-naturals (length includes))]) (include-sheet exc "Exclude" i))
   (if (hash? expansion) (expansion-sheets expansion display) '())))

;; code-system-sheets : CodeSystem Display -> Workbook   renderCodeSystem
(define (code-system-sheets cs display)
  (define properties (filter hash? (lst cs 'property)))
  (define filters (filter hash? (lst cs 'filter)))
  (define concepts (filter hash? (lst cs 'concept)))
  (append
   (list (metadata-sheet (append (canonical-rows cs display #f)
                                 (list (body "Case Sensitive" (prop cs 'caseSensitive))
                                       (body "Value Set (all codes)" (str cs 'valueSet))
                                       (body "Hierarchy" (prop cs 'hierarchyMeaning))
                                       (body "Compositional" (prop cs 'compositional))
                                       (body "Version Needed?" (prop cs 'versionNeeded))
                                       (body "Content" (prop cs 'content))
                                       (body "Supplements" (str cs 'supplements))
                                       (body "Count" (prop cs 'count))))))
   (if (pair? properties)
       (list (sheet "Properties"
                    (cons (header "Code" "Uri" "Description" "Type")
                          (for/list ([p (in-list properties)]) (body (str p 'code) (str p 'uri) (str p 'description) (prop p 'type))))
                    '() #f #f))
       '())
   (if (pair? filters)
       (list (sheet "Filters"
                    (cons (header "Code" "Description" "Operators" "Value")
                          (for/list ([f (in-list filters)])
                            (body (str f 'code) (str f 'description) (string-join (filter string? (lst f 'operator)) ", ") (str f 'value))))
                    '() #f #f))
       '())
   (if (pair? concepts)
       (list (sheet "Concepts"
                    (cons (header "Level" "Code" "Display" "Definition")
                          (let loop ([cs concepts] [level 1])
                            (append* (for/list ([c (in-list cs)])
                                       (cons (body (number->string level) (str c 'code) (str c 'display) (str c 'definition))
                                             (loop (filter hash? (lst c 'concept)) (add1 level)))))))
                    '() #f #f))
       '())))

;; ---- ConceptMap -------------------------------------------------------------------------------

;; relationship : Target -> string|#f   an R5 relationship, or an R4 equivalence as R5 states it
;; (ConceptMap40_50: unmatched has none)
(define (relationship t)
  (cond
    [(str t 'relationship) => values]
    [else
     (define e (str t 'equivalence))
     (and e
          (cond
            [(member e (list (r4:code:concept-map-equivalence "equivalent") (r4:code:concept-map-equivalence "equal")))
             (r5:code:concept-map-relationship "equivalent")]
            [(member e (list (r4:code:concept-map-equivalence "wider") (r4:code:concept-map-equivalence "subsumes")))
             (r5:code:concept-map-relationship "source-is-narrower-than-target")]
            [(member e (list (r4:code:concept-map-equivalence "narrower") (r4:code:concept-map-equivalence "specializes")))
             (r5:code:concept-map-relationship "source-is-broader-than-target")]
            [(member e (list (r4:code:concept-map-equivalence "relatedto") (r4:code:concept-map-equivalence "inexact")))
             (r5:code:concept-map-relationship "related-to")]
            [(equal? e (r4:code:concept-map-equivalence "disjoint")) (r5:code:concept-map-relationship "not-related-to")]
            [else #f]))]))

;; versioned : Group symbol symbol -> string|#f   an R4 group's system and version as one canonical
(define (versioned g k kv)
  (define u (str g k))
  (and u (if (str g kv) (string-append u "|" (str g kv)) u)))

;; concept-map-sheets : ConceptMap Display -> Workbook   renderConceptMap
(define (concept-map-sheets cm display)
  (define (scope prefix) (let ([c (choice cm prefix)]) (and c (text (cdr c)))))
  (define source (or (scope "sourceScope") (scope "source")))
  (define target (or (scope "targetScope") (scope "target")))
  (cons
   (metadata-sheet (append (canonical-rows cm display #f)
                           (if source (list (body "Source" source)) '())
                           (if target (list (body "Target" target)) '())))
   (for/list ([g (in-list (filter hash? (lst cm 'group)))] [i (in-naturals)])
     (sheet (format "Mapping Table ~a" i)
            (append (list (header "Source" "Display" "Relationship" "Target" "Display")
                          (body (versioned g 'source 'sourceVersion) "" "" (versioned g 'target 'targetVersion) ""))
                    (for*/list ([e (in-list (filter hash? (lst g 'element)))] [t (in-list (filter hash? (lst e 'target)))])
                      (body (str e 'code) (str e 'display) (relationship t) (str t 'code) (str t 'display))))
            '() #f #f))))

;; ---- Observation profiles (CrossViewRenderer) ----------------------------------------------------

;; An Obs is (obs sd name category cat-vs code code-vs effective types dar body-site method components):
;; the profile, the component slice's name (a component), the codings fixed for its category and
;; code (each a (cons system code)) or the binding they are drawn from, the effective and value
;; types with whether each is must-support ((cons type ms?)), whether a data absent reason is
;; required (#t), prohibited (#f) or neither ('optional), the codings fixed for its body site and
;; method, and its components.
(struct obs (sd name category cat-vs code code-vs effective types dar body-site method components) #:transparent)

(define (fixed-or-pattern ed)
  (or (choice ed "fixed") (choice ed "pattern")))
(define (codings-of c)
  (cond [(not c) '()]
        [(equal? (car c) "CodeableConcept") (for/list ([k (in-list (filter hash? (lst (cdr c) 'coding)))]) (cons (str k 'system) (str k 'code)))]
        [(equal? (car c) "Coding") (list (cons (str (cdr c) 'system) (str (cdr c) 'code)))]
        [else '()]))
(define (working-code t) (or (extension-value t ext:structuredefinition-fhir-type) (str t 'code) ""))
(define (type-ms? ed t)
  (or (eq? (hash-ref ed 'mustSupport #f) #t) (equal? (extension-value t ext:elementdefinition-type-must-support) #t)))
(define (add-types types ed)
  (for/fold ([types types]) ([t (in-list (filter hash? (lst ed 'type)))])
    (define code (working-code t))
    (if (assoc code types) types (append types (list (cons code (type-ms? ed t)))))))
(define (dots s) (for/sum ([ch (in-string s)]) (if (char=? ch #\.) 1 0)))
(define (prohibited? ed) (equal? (str ed 'max) "0"))

;; A Scan is what seeObservation keeps as it reads the elements in order.
(struct scan (category cat-vs code code-vs body-site method effective types dar system) #:transparent)

;; coded-step : Scan string string Element symbol -> Scan   the four steps by which a code element
;; (category, code, body site, method) is read: a CodeableConcept fixed on it, a Coding fixed on its
;; coding (else its binding), its coding's system then code
(define (coded-step sc path name ed field [vs-field #f])
  (define fp (fixed-or-pattern ed))
  (define (get f) (case f [(category) (scan-category sc)] [(code) (scan-code sc)] [(body-site) (scan-body-site sc)] [(method) (scan-method sc)]))
  (define (put sc f v) (case f
                         [(category) (struct-copy scan sc [category v])] [(code) (struct-copy scan sc [code v])]
                         [(body-site) (struct-copy scan sc [body-site v])] [(method) (struct-copy scan sc [method v])]))
  (define (put-vs sc v) (case vs-field [(cat-vs) (struct-copy scan sc [cat-vs v])] [(code-vs) (struct-copy scan sc [code-vs v])] [else sc]))
  (define binding (hash-ref ed 'binding #f))
  (define bound? (and (hash? binding) (str binding 'valueSet) #t))
  (cond
    [(equal? path (string-append "Observation." name))
     (cond [(and fp (equal? (car fp) "CodeableConcept")) (put sc field (append (get field) (codings-of fp)))]
           [(and (eq? field 'code) bound?) (put-vs sc binding)]
           [else sc])]
    [(equal? path (string-append "Observation." name ".coding"))
     (let ([sc (struct-copy scan sc [system #f])])
       (cond [(and fp (equal? (car fp) "Coding")) (put sc field (append (get field) (codings-of fp)))]
             [bound? (put-vs sc binding)]
             [else sc]))]
    [(and (equal? path (string-append "Observation." name ".coding.system")) fp)
     (struct-copy scan sc [system (text (cdr fp))])]
    [(and (equal? path (string-append "Observation." name ".coding.code")) fp (scan-system sc))
     (struct-copy scan (put sc field (append (get field) (list (cons (scan-system sc) (text (cdr fp)))))) [system #f])]
    [else sc]))

;; component : (listof Element) natural string -> (values Obs natural)   processObservationComponent
(define (component elements i slice)
  (let loop ([i i] [category '()] [code '()] [method '()] [types '()] [system #f])
    (define ed (and (< i (length elements)) (list-ref elements i)))
    (define path (and ed (str ed 'path)))
    (cond
      [(not (and path (string-prefix? path "Observation.component.")))
       (values (obs #f slice category #f code #f '() types 'optional '() method '()) i)]
      [else
       (define fp (fixed-or-pattern ed))
       (define (is p) (equal? path p))
       (cond
         [(and (is "Observation.component.category") fp (equal? (car fp) "CodeableConcept"))
          (loop (add1 i) (append category (codings-of fp)) code method types system)]
         [(is "Observation.component.category.coding")
          (loop (add1 i) (if (and fp (equal? (car fp) "Coding")) (append category (codings-of fp)) category) code method types #f)]
         [(and (is "Observation.component.category.coding.system") fp) (loop (add1 i) category code method types (text (cdr fp)))]
         ;; the publisher puts a component's category and code given by parts among its methods
         [(and (is "Observation.component.category.coding.code") fp system)
          (loop (add1 i) category code (append method (list (cons system (text (cdr fp))))) types #f)]
         [(and (is "Observation.component.code") fp (equal? (car fp) "CodeableConcept"))
          (loop (add1 i) category (append code (codings-of fp)) method types system)]
         [(is "Observation.component.code.coding")
          (loop (add1 i) category (if (and fp (equal? (car fp) "Coding")) (append code (codings-of fp)) code) method types #f)]
         [(and (is "Observation.component.code.coding.system") fp) (loop (add1 i) category code method types (text (cdr fp)))]
         [(and (is "Observation.component.code.coding.code") fp system)
          (loop (add1 i) category code (append method (list (cons system (text (cdr fp))))) types #f)]
         [(and (string-prefix? path "Observation.component.value") (= (dots path) 2) (not (prohibited? ed)))
          (loop (add1 i) category code method (add-types types ed) system)]
         [else (loop (add1 i) category code method types system)])])))

;; observation-profile : StructureDefinition -> Obs|#f   seeObservation: #f for a profile that fixes
;; no code and no category
(define (observation-profile sd)
  (define elements (snapshot-elements sd))
  (let loop ([i 0] [sc (scan '() #f '() #f '() '() '() '() 'optional #f)] [slice #f] [components '()])
    (cond
      [(>= i (length elements))
       (and (or (pair? (scan-code sc)) (pair? (scan-category sc)))
            (obs sd #f (scan-category sc) (scan-cat-vs sc) (scan-code sc) (scan-code-vs sc) (scan-effective sc) (scan-types sc)
                 (scan-dar sc) (scan-body-site sc) (scan-method sc) (reverse components)))]
      [else
       (define ed (list-ref elements i))
       (define path (or (str ed 'path) ""))
       (define sc1 (for/fold ([sc sc]) ([f (in-list '((category "category" cat-vs) (code "code" code-vs) (body-site "bodySite" #f) (method "method" #f)))])
                     (coded-step sc path (cadr f) ed (car f) (caddr f))))
       (define sc2
         (cond
           [(equal? path "Observation.effective[x]") (struct-copy scan sc1 [effective (add-types (scan-effective sc1) ed)])]
           [(and (string-prefix? path "Observation.value") (= (dots path) 1) (not (prohibited? ed)))
            (struct-copy scan sc1 [types (add-types (scan-types sc1) ed)])]
           [(equal? path "Observation.dataAbsentReason")
            (struct-copy scan sc1 [dar (cond [(prohibited? ed) #f] [(equal? (hash-ref ed 'min #f) 1) #t] [else (scan-dar sc1)])])]
           [else sc1]))
       (define slice* (if (equal? path "Observation.component") (str ed 'sliceName) slice))
       (if (and (string-prefix? path "Observation.component.") (not (prohibited? ed)) slice*)
           (let-values ([(c j) (component elements i slice*)]) (loop j sc2 slice* (cons c components)))
           (loop (add1 i) sc2 slice* components))])))

;; observation-profiles : (listof StructureDefinition) -> (listof Obs)   the guide's Observation
;; profiles, by url (ignoring case), as the summary lists them
(define (observation-profiles sds)
  (sort (filter-map (lambda (sd) (and (equal? (str sd 'type) "Observation") (observation-profile sd))) sds)
        string<? #:key (lambda (o) (string-downcase (or (str (obs-sd o) 'url) "")))))

;; observations-sheets : (listof Obs) (system -> string|#f) -> Workbook   the summary's workbook: a
;; coding is its system's name (the name the summary gave it when it showed it: `null` for one it
;; did not show) and its code
(define (observations-sheets os system-name)
  ;; which columns the summary shows (CrossViewRenderer.renderObservations): only their codings were named
  (define (any? f) (for/or ([o (in-list os)]) (or (f o) (for/or ([c (in-list (obs-components o))]) (f c)))))
  (define cat-shown?
    (and (for/or ([o (in-list os)]) (or (pair? (obs-category o)) (obs-cat-vs o)))
         (pair? os)
         (let ([first-cat (obs-category (car os))])
           (for/or ([o (in-list os)]) (not (same-codes? first-cat (obs-category o)))))))
  (define code-shown? (any? (lambda (o) (or (pair? (obs-code o)) (obs-code-vs o)))))
  (define body-shown? (any? (lambda (o) (pair? (obs-body-site o)))))
  (define method-shown? (any? (lambda (o) (pair? (obs-method o)))))
  (define (codes cs shown? [vs #f])
    (string-join (for/list ([c (in-list cs)])
                   (format "~a#~a" (if (and shown? (not vs)) (or (system-name (car c)) "null") "null") (or (cdr c) "null")))
                 ", "))
  (define (types ts) (string-join (for/list ([t (in-list ts)]) (if (cdr t) (string-append (car t) (string #\u0135)) (car t))) ", "))
  (define (vs b) (if b (format "~a (~a)" (str b 'valueSet) (or (str b 'strength) "null")) ""))
  (define (dar d) (case d [(optional) "optional"] [(#t) "required"] [else "prohibited"]))
  (define (title o) (let ([sd (obs-sd o)]) (or (str sd 'title) (str sd 'name))))
  (list
   (sheet "Observations"
          (cons (body "Profile" "Name" "Category Code" "Category VS" "Code" "Code VS" "Time Types" "Value Types"
                      "Data Absent Reason" "Body Site" "Method")
                (append*
                 (for/list ([o (in-list os)])
                   (cons (body (str (obs-sd o) 'id) (title o) (codes (obs-category o) cat-shown? (obs-cat-vs o)) (vs (obs-cat-vs o))
                               (codes (obs-code o) code-shown? (obs-code-vs o)) (vs (obs-code-vs o)) (types (obs-effective o)) (types (obs-types o))
                               (dar (obs-dar o)) (codes (obs-body-site o) body-shown?) (codes (obs-method o) method-shown?))
                         (for/list ([c (in-list (obs-components o))])
                           (body "" (title o) "" "" (codes (obs-code c) code-shown?) "" (types (obs-effective c)) (types (obs-types c))
                                 (dar (obs-dar c)) (codes (obs-body-site c) body-shown?) (codes (obs-method c) method-shown?)))))))
          '() #f #f)))

(define (same-codes? a b)
  (and (= (length a) (length b))
       (for/and ([c (in-list a)]) (for/or ([d (in-list b)]) (and (car d) (equal? (car d) (car c)) (cdr d) (equal? (cdr d) (cdr c)))))))

(module+ test
  (require rackunit)
  (define display (lambda (t v) (format "<~a>" t)))
  (define xml (lambda (t v) (format "<value~a/>" t)))
  (define sd (hasheq 'resourceType "StructureDefinition" 'id "p" 'url "http://e/p" 'name "P" 'status "draft" 'fhirVersion "4.0.1"
                     'kind "resource" 'type "Patient" 'abstract #f 'derivation "constraint"
                     'baseDefinition "http://hl7.org/fhir/StructureDefinition/Patient"
                     'contact (list (hasheq 'name "X"))
                     'mapping (list (hasheq 'identity "rim" 'name "RIM Mapping"))
                     'snapshot (hasheq 'element
                                       (list (hasheq 'id "Patient" 'path "Patient" 'min 0 'max "*"
                                                     'base (hasheq 'path "Patient" 'min 0 'max "*")
                                                     'constraint (list (hasheq 'key "a" 'human "A" 'expression "x") (hasheq 'key "b" 'human "B" 'expression "y"))
                                                     'mapping (list (hasheq 'identity "rim" 'map "Patient[classCode=PAT]")))
                                             (hasheq 'id "Patient.gender" 'path "Patient.gender" 'min 1 'max "1" 'mustSupport #t
                                                     'type (list (hasheq 'code "code"))
                                                     'fixedCode "female"
                                                     'binding (hasheq 'strength "required" 'valueSet "http://x/vs")
                                                     'base (hasheq 'path "Patient.gender" 'min 0 'max "1"))
                                             (hasheq 'id "Patient.managingOrganization" 'path "Patient.managingOrganization" 'min 0 'max "1"
                                                     'type (list (hasheq 'code "Reference" 'targetProfile (list "http://hl7.org/fhir/StructureDefinition/Organization|4.0.1")))
                                                     'patternCodeableConcept (hasheq 'text "t"))))))
  (define wb (structure-definition-sheets sd display xml))
  (check-equal? (map sheet-name wb) '("Metadata" "Elements"))
  (define meta (sheet-rows (car wb)))
  (check-equal? (row-cells (car meta)) '("Property" "Value"))
  (check-equal? (row-cells (list-ref meta 6)) (list "Experimental" #f))
  (check-equal? (row-cells (list-ref meta 9)) (list "Contact" "<ContactDetail>"))
  (define els (sheet-rows (cadr wb)))
  (check-equal? (last (row-cells (car els))) "Mapping: RIM Mapping")
  (define r1 (row-cells (cadr els)))
  (check-equal? (list-ref r1 35) "a:A {x}\nb:B {y}")
  (check-equal? (list-ref r1 36) "Patient[classCode=PAT]")
  (check-equal? (list-ref r1 2) #f)
  (check-equal? (list-ref r1 5) "0")
  (check-true (row-hidden? (cadr els)))
  (define r2 (row-cells (caddr els)))
  (check-equal? (list-ref r2 17) "female")
  (check-equal? (list-ref r2 25) "http://x/vs")
  (check-false (row-hidden? (caddr els)))
  (define r3 (row-cells (cadddr els)))
  (check-equal? (list-ref r3 10) "Reference(Organization|4.0.1)")
  (check-equal? (list-ref r3 18) "<valueCodeableConcept/>")
  (check-equal? (autofilter-ref (sheet-autofilter (cadr wb))) "A1:AK4")
  (check-equal? (autofilter-cf-ref (sheet-autofilter (cadr wb))) "A2:AI3")
  ;; a value set: its includes and excludes numbered on, the immutable flag as the publisher prints it
  (define vs (hasheq 'resourceType "ValueSet" 'id "v" 'url "http://e/v"
                     'compose (hasheq 'include (list (hasheq 'system "http://s" 'concept (list (hasheq 'code "a" 'display "A")))
                                                     (hasheq 'valueSet (list "http://e/w")))
                                      'exclude (list (hasheq 'system "http://s" 'filter (list (hasheq 'property "concept" 'op "is-a" 'value "x")))))))
  (define vwb (value-set-sheets vs display))
  (check-equal? (map sheet-name vwb) '("Metadata" "Include #0" "Include ValueSet #1" "Exclude #2"))
  (check-equal? (row-cells (last (sheet-rows (car vwb)))) '("Immutable" "BooleanType[null]"))
  (check-equal? (map row-cells (sheet-rows (cadr vwb)))
                '(("Concept" "Description") ("a" "A") ("" "") ("System URI" "http://s")))
  ;; a concept map's R4 equivalences as R5 relationships
  (define cm (hasheq 'resourceType "ConceptMap" 'id "m" 'sourceUri "http://a" 'targetUri "http://b"
                     'group (list (hasheq 'source "http://s" 'sourceVersion "1" 'target "http://t"
                                          'element (list (hasheq 'code "x" 'target (list (hasheq 'code "y" 'equivalence "wider")
                                                                                        (hasheq 'code "z" 'equivalence "unmatched"))))))))
  (define cwb (concept-map-sheets cm display))
  (check-equal? (map row-cells (sheet-rows (cadr cwb)))
                '(("Source" "Display" "Relationship" "Target" "Display") ("http://s|1" "" "" "http://t" "")
                  ("x" #f "source-is-narrower-than-target" "y" #f) ("x" #f #f "z" #f)))
  ;; an Observation profile with a fixed code
  (define osd (hasheq 'resourceType "StructureDefinition" 'id "o" 'url "http://e/o" 'title "O" 'type "Observation"
                      'snapshot (hasheq 'element
                                        (list (hasheq 'path "Observation")
                                              (hasheq 'path "Observation.code" 'patternCodeableConcept
                                                      (hasheq 'coding (list (hasheq 'system "http://loinc.org" 'code "1-1"))))
                                              (hasheq 'path "Observation.effective[x]" 'mustSupport #t 'type (list (hasheq 'code "dateTime")))
                                              (hasheq 'path "Observation.dataAbsentReason" 'max "1" 'min 0)))))
  (define os (observation-profiles (list osd)))
  (check-equal? (length os) 1)
  (check-equal? (map row-cells (sheet-rows (car (observations-sheets os (lambda (s) "LOINC")))))
                (list '("Profile" "Name" "Category Code" "Category VS" "Code" "Code VS" "Time Types" "Value Types" "Data Absent Reason" "Body Site" "Method")
                      (list "o" "O" "" "" "LOINC#1-1" "" "dateTime\u0135" "" "optional" "" ""))))
