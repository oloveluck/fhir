#lang racket/base
;;; profile-csv.rkt — the spreadsheets of a profile as comma-separated text, as the IG Publisher
;;; writes them beside its pages (PublisherGenerator.generateSpreadsheetsStructureDefinition):
;;;
;;;   StructureDefinition-<id>.csv            a row for each snapshot element (CSVWriter, from
;;;                                           ProfileUtilities.generateCsv), a column for each
;;;                                           mapping the profile declares
;;;   StructureDefinition-<id>-mappings.csv   for a constraint or a logical model: a column for each
;;;                                           mapping (and its comments), a row for each element
;;;                                           (generateMappingsCsv)
;;;   all-profiles.csv                        every profile's rows, the profile first in each
;;;
;;; What CSVWriter does with a value, kept here as it is there: a text cell is quoted with its quotes
;;; doubled, a number, a maximum, `Y` of an ordered slicing and every cell of a binding, a slicing or
;;; a base an element does not have are written bare; a list of items is one cell, the items on lines
;;; of their own; a discriminator is written `type:path}` (the brace is the publisher's); a fixed,
;;; pattern, example, default, minimum or maximum value is its XML (the publisher builds with XML);
;;; a mapping column takes a cell for each of the element's mappings to it, so a row is shorter by
;;; the mappings it lacks. Rows end with a carriage return and a line feed.
;;;
;;; Data: a StructureDefinition and its elements are FHIR JSON (jsexpr); an Xml is
;;; (type value -> string), a datatype's value as the publisher's XmlParser writes it (json-html's
;;; datatype-xml over the site's definitions).

(require racket/contract racket/list racket/string
         (only-in fhir/serialize/read-json jnum? jnum-lexeme)
         (only-in fhir/kernel/extension-definition extension-value)
         (only-in fhir/igtools/extensions ext:elementdefinition-suppress)
         (only-in fhir/core/r4/extensions ext:structuredefinition-fhir-type)
         (only-in fhir/core/r4/codes code:type-derivation-rule code:structure-definition-kind))

(provide (contract-out
          ;; profile-csv : StructureDefinition Xml -> string
          [profile-csv (-> hash? (-> string? any/c string?) string?)]
          ;; mappings-csv : StructureDefinition -> string|#f   #f when the publisher writes none
          [mappings-csv (-> hash? (or/c string? #f))]
          ;; all-profiles-csv : (listof StructureDefinition) Xml -> string   in the order given
          [all-profiles-csv (-> (listof hash?) (-> string? any/c string?) string?)]))

(define columns
  '("Id" "Path" "Slice Name" "Alias(s)" "Label" "Min" "Max" "Must Support?" "Is Modifier?" "Is Summary?"
    "Type(s)" "Short" "Definition" "Comments" "Requirements" "Default Value" "Meaning When Missing"
    "Fixed Value" "Pattern" "Example" "Minimum Value" "Maximum Value" "Maximum Length" "Binding Strength"
    "Binding Description" "Binding Value Set" "Code" "Slicing Discriminator" "Slicing Description"
    "Slicing Ordered" "Slicing Rules" "Base Path" "Base Min" "Base Max" "Condition(s)" "Constraint(s)"))

;; ---- cells -----------------------------------------------------------------------------------
;; A Cell is a string written as it is; `quoted` makes one of a text (CSVLine.addString).

(define (str h k) (let ([v (hash-ref h k #f)]) (and (string? v) v)))
(define (lst h k) (let ([v (hash-ref h k '())]) (if (list? v) v '())))
(define (quoted s) (string-append "\"" (string-replace (or s "") "\"" "\"\"") "\""))
(define (row cells) (string-join cells ","))
(define (number-cell v) (cond [(jnum? v) (jnum-lexeme v)] [(exact-integer? v) (number->string v)] [(string? v) v] [else "null"]))

;; items : (listof string) -> Cell   CSVWriter.itemList: one item a line
(define (items xs) (quoted (string-join xs "\n")))

;; type-item : TypeRef -> string|#f   a type's working code, its profiles and target profiles in
;; braces (bar between), its aggregation in brackets; #f for a type that says nothing
(define (type-item t)
  (and (not (zero? (hash-count t)))
       (string-append
        (or (extension-value t ext:structuredefinition-fhir-type) (str t 'code) "")
        (let ([ps (filter string? (lst t 'profile))]) (if (pair? ps) (string-append " {" (string-join ps "|") "}") ""))
        (let ([ps (filter string? (lst t 'targetProfile))]) (if (pair? ps) (string-append " {" (string-join ps "|") "}") ""))
        (let ([as (filter string? (lst t 'aggregation))]) (if (pair? as) (string-append " (" (string-join as ", ") ")") "")))))

(define (coding-item c)
  (string-append (or (str c 'system) "") (let ([k (str c 'code)]) (if k (string-append "#" k) ""))
                 (let ([d (str c 'display)]) (if d (string-append " (" d ")") ""))))

(define (constraint-item c)
  (format "~a:~a {~a}" (or (str c 'key) "null") (or (str c 'human) "null") (or (str c 'expression) "null")))

;; choice-value : hash string -> (cons type value)|#f   an element's `<prefix>[x]`: the type named by
;; the key's rest (a primitive's name begins in lower case) and the value
(define (choice-value h prefix)
  (for/first ([(k v) (in-hash h)]
              #:when (let ([n (symbol->string k)])
                       (and (> (string-length n) (string-length prefix)) (string-prefix? n prefix)
                            (char-upper-case? (string-ref n (string-length prefix))))))
    (define rest (substring (symbol->string k) (string-length prefix)))
    (cons (if (hash? v) rest (string-append (string-downcase (substring rest 0 1)) (substring rest 1))) v)))

(define (value-cell h prefix xml)
  (define c (choice-value h prefix))
  (quoted (if c (xml (car c) (cdr c)) "")))

;; element-row : Element (listof Mapping)|#f string|#f Xml -> string   CSVWriter.processElement
(define (element-row ed maps profile xml)
  (define binding (hash-ref ed 'binding #f))
  (define slicing (hash-ref ed 'slicing #f))
  (define base (hash-ref ed 'base #f))
  (define examples (lst ed 'example))
  (row
   (append
    (if profile (list (quoted profile)) '())
    (list (quoted (str ed 'id)) (quoted (str ed 'path)) (quoted (str ed 'sliceName))
          (items (filter string? (lst ed 'alias))) (quoted (str ed 'label))
          (number-cell (hash-ref ed 'min 0)) (number-cell (hash-ref ed 'max #f))
          (quoted (if (eq? (hash-ref ed 'mustSupport #f) #t) "Y" ""))
          (quoted (if (eq? (hash-ref ed 'isModifier #f) #t) "Y" ""))
          (quoted (if (eq? (hash-ref ed 'isSummary #f) #t) "Y" ""))
          (items (filter-map type-item (filter hash? (lst ed 'type))))
          (quoted (str ed 'short)) (quoted (str ed 'definition)) (quoted (str ed 'comment))
          (quoted (str ed 'requirements))
          (value-cell ed "defaultValue" xml) (quoted (str ed 'meaningWhenMissing))
          (value-cell ed "fixed" xml) (value-cell ed "pattern" xml)
          (if (pair? examples) (value-cell (car examples) "value" xml) (quoted ""))
          (value-cell ed "minValue" xml) (value-cell ed "maxValue" xml)
          (let ([m (hash-ref ed 'maxLength #f)]) (if m (number-cell m) "")))
    (if (hash? binding)
        (list (quoted (str binding 'strength)) (quoted (str binding 'description)) (quoted (str binding 'valueSet)))
        (list "" "" ""))
    (list (items (map coding-item (filter hash? (lst ed 'code)))))
    (if (hash? slicing)
        (list (items (for/list ([d (in-list (filter hash? (lst slicing 'discriminator)))])
                       (format "~a:~a}" (or (str d 'type) "") (or (str d 'path) ""))))
              (quoted (str slicing 'description))
              (if (eq? (hash-ref slicing 'ordered #f) #t) "Y" "")
              (quoted (str slicing 'rules)))
        (list "" "" ""))
    (if (hash? base)
        (list (quoted (str base 'path)) (number-cell (hash-ref base 'min 0)) (number-cell (hash-ref base 'max #f)))
        (list "" "" ""))
    (list (items (filter string? (lst ed 'condition)))
          (items (map constraint-item (filter hash? (lst ed 'constraint)))))
    (if maps
        (for*/list ([m (in-list maps)]
                    [em (in-list (filter hash? (lst ed 'mapping)))]
                    #:when (equal? (str em 'identity) (str m 'identity)))
          (quoted (str em 'map)))
        '()))))

(define (snapshot-elements sd) (filter hash? (lst (hash-ref sd 'snapshot (hasheq)) 'element)))
(define (lines rows) (apply string-append (for/list ([r (in-list rows)]) (string-append r "\r\n"))))

(define (profile-csv sd xml)
  (define maps (filter hash? (lst sd 'mapping)))
  (lines (cons (row (map quoted (append columns (for/list ([m (in-list maps)])
                                                   (string-append "Mapping: " (or (str m 'name) "null"))))))
               (for/list ([ed (in-list (snapshot-elements sd))]) (element-row ed maps #f xml)))))

(define (all-profiles-csv sds xml)
  (lines (cons (row (map quoted (cons "Profile" columns)))
               (for*/list ([sd (in-list sds)] [ed (in-list (snapshot-elements sd))])
                 (element-row ed #f (str sd 'id) xml)))))

;; mappings-csv : generateMappingsCsv — for a constraint or a logical model; every cell quoted
(define (mappings-csv sd)
  (and (or (equal? (str sd 'derivation) (code:type-derivation-rule "constraint"))
           (equal? (str sd 'kind) (code:structure-definition-kind "logical")))
       (let* ([maps (for/list ([m (in-list (filter hash? (lst sd 'mapping)))]
                               #:when (and (str m 'identity)
                                           (not (eq? (extension-value m ext:elementdefinition-suppress) #t))))
                      m)]
              [elements (let ([s (snapshot-elements sd)])
                          (if (pair? (lst (hash-ref sd 'snapshot (hasheq)) 'element)) s
                              (filter hash? (lst (hash-ref sd 'differential (hasheq)) 'element))))]
              [mapped (lambda (ed m) (filter (lambda (em) (equal? (str em 'identity) (str m 'identity)))
                                             (filter hash? (lst ed 'mapping))))]
              [commented (for*/list ([ed (in-list elements)] [em (in-list (filter hash? (lst ed 'mapping)))]
                                     #:when (and (str em 'identity) (str em 'comment)))
                           (str em 'identity))]
              [commented? (lambda (m) (member (str m 'identity) commented))]
              [csv-row (lambda (cells) (string-append (row (map quoted cells)) "\r\n"))])
         (apply string-append
                (csv-row (cons "Id" (append* (for/list ([m (in-list maps)])
                                               (cons (str m 'identity)
                                                     (if (commented? m) (list (string-append (str m 'identity) " comments")) '()))))))
                (csv-row (cons "" (append* (for/list ([m (in-list maps)])
                                             (cons (str m 'comment) (if (commented? m) (list "") '()))))))
                (for/list ([ed (in-list elements)])
                  (csv-row (cons (or (str ed 'id) (str ed 'path))
                                 (append* (for/list ([m (in-list maps)])
                                            (define ems (mapped ed m))
                                            (cons (string-join (filter-map (lambda (em) (str em 'map)) ems) "\r\n")
                                                  (if (commented? m)
                                                      (list (string-join (filter-map (lambda (em) (str em 'comment)) ems) "\r\n"))
                                                      '())))))))))))

(module+ test
  (require rackunit)
  (define xml (lambda (t v) (format "<value~a/>" t)))
  (define sd (hasheq 'id "p" 'derivation "constraint" 'kind "resource"
                     'mapping (list (hasheq 'identity "rim" 'name "RIM Mapping"))
                     'snapshot (hasheq 'element
                                       (list (hasheq 'id "Patient" 'path "Patient" 'min 0 'max "*"
                                                     'base (hasheq 'path "Patient" 'min 0 'max "*")
                                                     'short "A \"patient\""
                                                     'mapping (list (hasheq 'identity "rim" 'map "Patient[classCode=PAT]")))
                                             (hasheq 'id "Patient.gender" 'path "Patient.gender" 'min 1 'max "1"
                                                     'type (list (hasheq 'code "code"))
                                                     'fixedCode "female"
                                                     'binding (hasheq 'strength "required" 'valueSet "http://x/vs")
                                                     'base (hasheq 'path "Patient.gender" 'min 0 'max "1"))))))
  (define text (profile-csv sd xml))
  (check-true (string-prefix? text "\"Id\",\"Path\""))
  (check-true (string-contains? text "\"Mapping: RIM Mapping\"\r\n"))
  (check-true (string-contains? text "\"A \"\"patient\"\"\""))
  (check-true (string-contains? text "\"<valuecode/>\""))            ; a primitive by its own name
  (check-true (string-contains? text "\"required\",\"\",\"http://x/vs\""))
  (check-true (string-suffix? text ",\"Patient.gender\",0,1,\"\",\"\"\r\n"))       ; no mapping: a cell short
  (check-true (string-contains? (all-profiles-csv (list sd) xml) "\"p\",\"Patient.gender\""))
  (check-equal? (mappings-csv sd)
                "\"Id\",\"rim\"\r\n\"\",\"\"\r\n\"Patient\",\"Patient[classCode=PAT]\"\r\n\"Patient.gender\",\"\"\r\n")
  (check-false (mappings-csv (hash-set (hash-set sd 'derivation "specialization") 'kind "resource"))))
