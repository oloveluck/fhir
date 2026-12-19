#lang racket/base
;;; template.rkt — what the HL7 IG template's own scripts do to an ImplementationGuide, in Racket.
;;;
;;; The template the IG Publisher builds a site with (hl7.fhir.template, on hl7.base.template and
;;; fhir2.base.template; CC0-1.0) carries its logic as XSLT stylesheets that the publisher runs at
;;; "onGenerate" (template/scripts/). Each function here is one of them, read from the stylesheet
;;; named in its purpose and given the same ImplementationGuide, as JSON:
;;;   info-json        onGenerate.genJson.xslt          _data/info.json
;;;   artifacts-json   onGenerate.data.xslt             _data/artifacts.json
;;;   grouped-ig       onGenerate.group.xslt, groupSort, final: every resource in a grouping
;;;   artifacts-table  onGenerate.artifactsTable.xslt   _data/artifactsTable.json
;;;   strings-artifacts onGenerate.extractArtifacts.xslt _data/stringsArtifacts.json
;;; The stylesheets write their JSON as text; the functions here answer JSON values, written by the
;;; caller. The template's own data (its groupings) is read from the template directory.
;;;
;;; Data:
;;;   An IG is an ImplementationGuide as a jsexpr (R4: definition.parameter's code is a string).
;;;   A Grouping is (grouping id name): a template grouping's id ("-str-profile") and name.

(require racket/contract racket/list racket/string racket/match racket/file
         fhir/kernel/extension-definition
         (only-in fhir/igtools/extensions ext:ig-parameter ext:implementationguide-resource-logical
                  ext:resource-sort)
         (only-in fhir/igtools/codes code:ig-parameters)
         (only-in fhir/core/r4/codes codes:guide-parameter-code)
         (only-in fhir/kernel/code-set code-set-codes))

(provide (struct-out grouping)
         page-url information-url plain-extension resource-page resource-reference
         (contract-out
          [ig-parameter (-> hash? string? (or/c string? #f))]
          [ig-parameter-values (-> hash? string? (listof string?))]
          [published-guide (->* (hash?) (#:pages? boolean?) hash?)]
          [info-json (-> hash? hash?)]
          [artifacts-json (-> hash? hash?)]
          [template-groupings (-> string? (listof grouping?))]
          [grouped-ig (-> hash? (listof grouping?) hash?)]
          [artifacts-table (-> hash? (listof hash?))]
          [ig-languages (-> hash? (listof string?))]
          [strings-artifacts (-> hash? (listof grouping?) hash? hash?)]))

(struct grouping (id name) #:transparent)

;; The IG Publisher's own extensions on an IG's resources, which no package defines: the page a
;; resource is rendered at, and what kind of artifact it is ("StructureDefinition:resource").
(define page-url "http://hl7.org/fhir/StructureDefinition/implementationguide-page")
(define information-url "http://hl7.org/fhir/tools/StructureDefinition/resource-information")

;; ---------------------------------------------------------------------------------------------
;; the guide as published

;; published-guide : IG -> IG   the ImplementationGuide the IG Publisher publishes, from the working
;; copy it gives the template: each resource without the page marker the publisher adds for the
;; template, and the definition's parameters R4 does not know (its guide-parameter-code) written as
;; ig-parameter extensions, after the definition's own (R4's form of an R5 parameter). With
;; `#:pages?` the page markers stay: the guide as its .json include holds it, written while they
;; were there
(define (published-guide ig #:pages? [pages? #f])
  (define d (definition ig))
  (define known (code-set-codes codes:guide-parameter-code))
  (define params (hash-ref d 'parameter '()))
  (define (known? p) (member (hash-ref p 'code #f) known))
  (define moved
    (for/list ([p (in-list params)] #:unless (known? p))
      (extension-json/parts ext:ig-parameter (list (cons "code" (of-type "code" (hash-ref p 'code)))
                                                    (cons "value" (of-type "string" (hash-ref p 'value)))))))
  (define rs
    (for/list ([r (in-list (resources ig))])
      (define es (filter (lambda (e) (or pages? (not (equal? (hash-ref e 'url #f) page-url)))) (hash-ref r 'extension '())))
      (if (null? es) (hash-remove r 'extension) (hash-set r 'extension es))))
  (define d2 (let* ([d (hash-set d 'resource rs)]
                    [d (if (null? moved) d (hash-set d 'extension (append (hash-ref d 'extension '()) moved)))]
                    [kept (filter known? params)])
               (if (null? kept) (hash-remove d 'parameter) (hash-set d 'parameter kept))))
  (hash-set ig 'definition (if (null? (resources ig)) (hash-remove d2 'resource) d2)))

;; ---------------------------------------------------------------------------------------------
;; reading an IG

;; definition : IG -> hash   the guide's `definition`; resources : IG -> (listof hash)   its entries
(define (definition ig) (hash-ref ig 'definition (hasheq)))
(define (resources ig) (hash-ref (definition ig) 'resource '()))

;; ig-parameter : IG string -> string|#f   the definition parameter of that code, else the
;; ig-parameter extension's (the stylesheets' getParameter)
(define (ig-parameter ig code)
  (or (for/first ([p (in-list (hash-ref (definition ig) 'parameter '()))]
                  #:when (equal? (parameter-code p) code))
        (hash-ref p 'value #f))
      (for/first ([e (in-list (extensions-of (definition ig) ext:ig-parameter))]
                  #:when (equal? (part-value e ext:ig-parameter "code") code))
        (part-value e ext:ig-parameter "value"))))

;; ig-parameter-values : IG string -> (listof string)   every value of the definition parameters of
;; that code, then of the ig-parameter extensions' (a parameter that may be given several times)
(define (ig-parameter-values ig code)
  (append (for/list ([p (in-list (hash-ref (definition ig) 'parameter '()))]
                     #:when (equal? (parameter-code p) code))
            (hash-ref p 'value ""))
          (for/list ([e (in-list (extensions-of (definition ig) ext:ig-parameter))]
                     #:when (equal? (part-value e ext:ig-parameter "code") code))
            (part-value e ext:ig-parameter "value"))))

;; parameter-code : json -> string|#f   R4's code is a string, R5's a Coding
(define (parameter-code p)
  (match (hash-ref p 'code #f)
    [(? string? s) s]
    [(? hash? c) (hash-ref c 'code #f)]
    [_ #f]))

;; plain-extension : json string -> json|#f   the value of an extension the publisher writes
(define (plain-extension j url)
  (for/first ([e (in-list (hash-ref j 'extension '()))] #:when (equal? (hash-ref e 'url #f) url))
    (for/first ([(k v) (in-hash e)] #:when (regexp-match? #rx"^value" (symbol->string k))) v)))

;; what an entry of the guide's resources says of its resource (each: Entry -> string|#f):
;; the page it is rendered at, the kind of artifact the publisher calls it, and its reference
;; ("Type/id", "" when it has none) with the reference's two halves
(define (resource-page r) (plain-extension r page-url))
(define (resource-information r) (plain-extension r information-url))
(define (resource-reference r) (hash-ref (hash-ref r 'reference (hasheq)) 'reference ""))
(define (reference-type r) (car (string-split-once (resource-reference r))))
(define (reference-id r) (cdr (string-split-once (resource-reference r))))

;; string-split-once : string -> (cons before after)   at the first "/"
(define (string-split-once s)
  (match (regexp-match #rx"^([^/]*)/(.*)$" s)
    [(list _ a b) (cons a b)]
    [_ (cons "" "")]))

;; ---------------------------------------------------------------------------------------------
;; info.json (onGenerate.genJson.xslt)

;; flag : IG string -> "y"|"N"   the stylesheet's getBoolean: y for a value beginning y or t
(define (flag ig code)
  (define v (or (ig-parameter ig code) ""))
  (cond [(regexp-match? #rx"^[yYtT]" v) "y"]
        [else "N"]))

;; info-json : IG -> hasheq   the template's site settings, from the IG's parameters
(define (info-json ig)
  (define (p code) (or (ig-parameter ig code) ""))
  (hasheq 'releaselabel (p (code:ig-parameters "releaselabel"))
          'copyrightyear (p (code:ig-parameters "copyrightyear"))
          'shownav (flag ig (code:ig-parameters "shownav"))
          ;; this build writes no XML or Turtle view of a resource, so the template shows no tab for one
          'excludexml "y"
          'excludejson (flag ig (code:ig-parameters "excludejson"))
          'excludettl "y"
          'excludelogbinaryformat (flag ig (code:ig-parameters "excludelogbinaryformat"))
          'excludemap (flag ig (code:ig-parameters "excludemap"))
          'excludeflags (p (code:ig-parameters "excludeflags"))
          'openehr (flag ig (code:ig-parameters "openehr"))
          ;; a parameter the stylesheet reads that the tools package does not list
          'fcpspec (p "fcp-approved-specification")
          'togglechanges (flag ig (code:ig-parameters "toggle-changes"))
          'oldartifacts (flag ig (code:ig-parameters "old-artifacts"))
          'globalsinartifacts (flag ig (code:ig-parameters "globals-in-artifacts"))
          'termparamsinartifacts (flag ig (code:ig-parameters "term-params-in-artifacts"))
          '|fmm-definition| (p (code:ig-parameters "fmm-definition"))))

;; ---------------------------------------------------------------------------------------------
;; artifacts.json (onGenerate.data.xslt)

;; artifacts-json : IG -> hasheq   each resource by its page: its type, whether it is an example
;; (and of what, when the profile is the guide's own), whether it is a logical model's instance
(define (artifacts-json ig)
  (define base (car (regexp-split #rx"ImplementationGuide" (hash-ref ig 'url ""))))
  (define by-reference (for/hash ([r (in-list (resources ig))]) (values (resource-reference r) r)))
  (for/hasheq ([r (in-list (resources ig))] #:when (resource-page r))
    (define example? (or (eq? (hash-ref r 'exampleBoolean #f) #t) (hash-has-key? r 'exampleCanonical)))
    (define example-of
      (let* ([c (hash-ref r 'exampleCanonical #f)]
             [ref (and c (string-prefix? c base) (substring c (string-length base)))]
             [target (and ref (hash-ref by-reference ref #f))])
        (and target (hasheq 'name (hash-ref target 'name "") 'url (or (resource-page target) "")))))
    (define logical (extension-value r ext:implementationguide-resource-logical))
    (define local-base (car (regexp-split #rx"ImplementationGuide/" (hash-ref ig 'url ""))))
    (values (string->symbol (resource-page r))
            (for/fold ([h (hasheq 'type (reference-type r))])
                      ([kv (in-list
                            (append
                             (if example? (list (cons 'example #t)) '())
                             (if example-of (list (cons 'exampleOf example-of)) '())
                             (cond
                               [(not logical) '()]
                               [(string-contains? logical local-base)
                                (define local (cadr (regexp-match (regexp (string-append (regexp-quote local-base) "(.*)$")) logical)))
                                (list (cons 'logical #t)
                                      (cons 'logicalInstanceOfLocal (car (string-split local "|" #:trim? #f))))]
                               [else (list (cons 'logical #t) (cons 'logicalInstanceOf logical))])))])
              (hash-set h (car kv) (cdr kv))))))

;; ---------------------------------------------------------------------------------------------
;; groupings (onGenerate.group.xslt, onGenerate.groupSort.xslt, onGenerate.final.xslt)

;; template-groupings : string -> (listof Grouping)   a template's scripts/groupings.txt
(define (template-groupings text)
  (for/list ([m (in-list (regexp-match* #px"<grouping[^>]*\\bid=\"([^\"]*)\"[^>]*\\bname=\"([^\"]*)\"" text
                                         #:match-select cdr))])
    (grouping (car m) (cadr m))))

;; grouping-of-information : string -> string   a resource's template grouping, by the kind of
;; artifact the IG Publisher says it is (group.xslt's choose)
(define information-groups
  '(("ActorDefinition" . "-req-actordefinition") ("Requirements" . "-req-requirements")
    ("CapabilityStatement" . "-dyn-capabilitystatement") ("OperationDefinition" . "-dyn-operationdefinition")
    ("EventDefinition" . "-dyn-eventdefinition") ("MessageDefinition" . "-dyn-messagedefinition")
    ("SearchParameter" . "-dyn-searchparameter") ("SubscriptionTopic" . "-dyn-subscriptiontopic")
    ("ActivityDefinition" . "-ka-activitydefinition") ("PlanDefinition" . "-ka-plandefinition")
    ("Measure" . "-ka-measure") ("Library" . "-ka-library") ("Evidence" . "-ka-evidence")
    ("EvidenceVariable" . "-ka-evidencevariable") ("Citation" . "-ka-citation")
    ("StructureDefinition:resourcedefn" . "-str-resource") ("GraphDefinition" . "-str-graphdefinition")
    ("Questionnaire" . "-str-questionnaire")
    ("StructureDefinition:resource:abstract" . "-str-abstractprofile")
    ("StructureDefinition:primitive-type:abstract" . "-str-abstractprofile")
    ("StructureDefinition:complex-type:abstract" . "-str-abstractprofile")
    ("StructureDefinition:resource" . "-str-profile")
    ("StructureDefinition:primitive-type" . "-str-datatype") ("StructureDefinition:complex-type" . "-str-datatype")
    ("StructureDefinition:extension" . "-str-extension") ("ValueSet" . "-term-valueset")
    ("CodeSystem" . "-term-codesystem") ("NamingSystem" . "-term-namingsystem")
    ("TerminologyCapabilities" . "-term-terminologycapabilities") ("StructureMap" . "-map-structuremap")
    ("ConceptMap" . "-map-conceptmap") ("TestPlan" . "-test-testplan") ("TestScript" . "-test-testscript")
    ("ConditionDefinition" . "-clin-conditiondefinition") ("ObservationDefinition" . "-clin-observationdefinition")
    ("SpecimenDefinition" . "-clin-specimendefinition") ("ChargeItemDefinition" . "-clin-chargeitemdefinition")
    ("ExampleScenario" . "-ex-examplescenario")))

;; example? : Entry -> boolean   whether the guide lists the resource as an example
(define (example? r) (or (eq? (hash-ref r 'exampleBoolean #f) #t) (hash-has-key? r 'exampleCanonical)))

;; grouping-for : Resource symbol -> string
(define (grouping-for r mode)
  (define info (or (resource-information r) ""))
  (cond
    [(eq? mode 'defaultgroup) "-other"]
    [(example? r) "-ex-example"]
    [(regexp-match? #rx"^StructureDefinition:logical" info) "-str-logicalmodel"]
    [(assoc info information-groups) => cdr]
    [else "-other"]))

;; own-name : json -> string   a grouping of the IG's own: its name with its spaces taken out
(define (own-name g) (string-replace (hash-ref g 'name "") " " ""))

;; sort-key : Resource -> (list integer string string)
(define (sort-key r)
  (list (or (extension-value r ext:resource-sort) 999999999)
        (hash-ref r 'name "")
        (resource-reference r)))
;; key<? : (list number string string) (same) -> boolean   by the number, then each text
(define (key<? a b)
  (cond [(< (car a) (car b)) #t] [(> (car a) (car b)) #f]
        [(string<? (cadr a) (cadr b)) #t] [(string<? (cadr b) (cadr a)) #f]
        [else (string<? (caddr a) (caddr b))]))

;; grouped-ig : IG (listof Grouping) -> IG   every resource with a page in a grouping (the IG's
;; own, else the template's by its kind), the groupings the resources use, in the template's order
;; after the IG's own, the resources in grouping order (a template grouping's sorted by name)
(define (grouped-ig ig template)
  (define def (definition ig))
  (define own (hash-ref def 'grouping '()))
  (define mode (cond [(null? (filter (lambda (g) (not (string-contains? (hash-ref g 'id "") "spreadsheet.xml"))) own)) 'allgroups]
                     [else 'noaction]))
  (define grouped
    (for/list ([r (in-list (resources ig))])
      (define gid (hash-ref r 'groupingId #f))
      (if (and (resource-page r) (or (not gid) (string-contains? gid "spreadsheet.xml")))
          (hash-set r 'groupingId (grouping-for r mode))
          r)))
  ;; groupSort: the IG's groupings not of the template first, then by the template's prefixes
  (define prefixes '("-str-resource" "-req" "-dyn" "-ka" "-str" "-term" "-map" "-test" "-clin" "-ex" "-other"))
  (define own-by-id (for/hash ([g (in-list own)]) (values (hash-ref g 'id "") g)))
  (define ordered
    (append
     (for/list ([g (in-list own)] #:unless (string-prefix? (hash-ref g 'id "") "-"))
       (cons (hash-ref g 'id "") (own-name g)))
     (for*/list ([p (in-list prefixes)]
                 [g (in-list (append
                              (for/list ([t (in-list template)]
                                         #:when (and (string-prefix? (grouping-id t) p)
                                                     (or (not (equal? (grouping-id t) "-str-resource")) (equal? p "-str-resource"))))
                                (cons (grouping-id t)
                                      (let ([o (hash-ref own-by-id (grouping-id t) #f)]) (if o (own-name o) (grouping-name t)))))
                              (for/list ([g (in-list own)]
                                         #:when (and (string-prefix? (hash-ref g 'id "") p)
                                                     (not (findf (lambda (t) (equal? (grouping-id t) (hash-ref g 'id ""))) template))))
                                (cons (hash-ref g 'id "") (own-name g)))))])
       g)))
  ;; final: the groupings some resource is in; the resources in grouping order
  (define used (for/list ([g (in-list ordered)]
                          #:when (for/or ([r (in-list grouped)]) (equal? (hash-ref r 'groupingId #f) (car g))))
                 g))
  (define in-order
    (append
     (for*/list ([g (in-list used)]
                 [r (in-list (let ([rs (filter (lambda (r) (equal? (hash-ref r 'groupingId #f) (car g))) grouped)])
                               (if (string-prefix? (car g) "-") (sort rs key<? #:key sort-key) rs)))])
       r)
     (filter (lambda (r) (not (hash-ref r 'groupingId #f))) grouped)))
  (hash-set ig 'definition
            (hash-set* def
                       'grouping (for/list ([g (in-list used)]) (hasheq 'id (car g) 'name (cdr g)))
                       'resource in-order)))

;; ---------------------------------------------------------------------------------------------
;; artifactsTable.json (onGenerate.artifactsTable.xslt), over a grouped IG

;; artifacts-table : IG -> (listof hasheq)   a row for each resource with a page in a grouping
(define (artifacts-table ig)
  (define gs (hash-ref (definition ig) 'grouping '()))
  (define pos (for/hash ([g (in-list gs)] [i (in-naturals 1)]) (values (hash-ref g 'id) i)))
  (define names (for/hash ([g (in-list gs)]) (values (hash-ref g 'id) (hash-ref g 'name ""))))
  (for/list ([r (in-list (resources ig))]
             #:when (and (resource-page r) (hash-ref pos (hash-ref r 'groupingId #f) #f)))
    (define gid (hash-ref r 'groupingId))
    (hasheq 'groupingPos (hash-ref pos gid) 'groupingId gid 'groupingName (hash-ref names gid)
            'type (reference-type r) 'id (reference-id r) 'url (resource-page r)
            'ref (resource-reference r)
            'title (hasheq 'src (hash-ref r 'name "")))))

;; ---------------------------------------------------------------------------------------------
;; stringsArtifacts.json (onGenerate.extractArtifacts.xslt)

;; ig-languages : IG -> (listof string)   the default language, then the others the IG names
(define (ig-languages ig)
  (cons (or (ig-parameter ig (code:ig-parameters "i18n-default-lang")) "en")
        (for/list ([p (in-list (hash-ref (definition ig) 'parameter '()))]
                   #:when (equal? (parameter-code p) (code:ig-parameters "i18n-lang")))
          (hash-ref p 'value ""))))

;; strings-artifacts : IG (listof Grouping) hasheq -> hasheq   for each language, the heading and
;; description of each grouping: the template's (`strings`: its translations/stringsArtifacts.json,
;; language -> key -> text), unless the IG names a grouping of that id; the IG's own groupings after
;; the template's
(define (strings-artifacts ig template strings)
  (define langs (ig-languages ig))
  (define default (car langs))
  (define own (hash-ref (definition ig) 'grouping '()))
  (define (own-of id) (findf (lambda (g) (equal? (hash-ref g 'id #f) id)) own))
  (define (template-text lang key)
    (define (in l) (hash-ref (hash-ref strings (string->symbol l) (hasheq)) (string->symbol key) #f))
    (or (in lang) (in default) ""))
  (define (entries lang)
    (append*
     (append
      (for/list ([t (in-list template)])
        (define o (own-of (grouping-id t)))
        (define name (grouping-name t))
        (list (cons (string-append name "Name")
                    (if (and o (hash-ref o 'name #f)) (hash-ref o 'name) (template-text lang (string-append name "Name"))))
              (cons (string-append name "Desc")
                    (if (and o (hash-ref o 'description #f)) (hash-ref o 'description) (template-text lang (string-append name "Desc"))))))
      (for/list ([g (in-list own)] #:unless (findf (lambda (t) (equal? (grouping-id t) (hash-ref g 'id #f))) template))
        (list (cons (string-append (own-name g) "Name") (hash-ref g 'name ""))
              (cons (string-append (own-name g) "Desc") (hash-ref g 'description "")))))))
  (for/hasheq ([lang (in-list langs)])
    (values (string->symbol lang)
            (for/hasheq ([e (in-list (entries lang))]) (values (string->symbol (car e)) (cdr e))))))

(module+ test
  (require rackunit)
  (define (res ref info #:page [page (string-append (string-replace ref "/" "-") ".html")] #:name [name ref] . more)
    (apply hasheq 'reference (hasheq 'reference ref) 'name name
           'extension (list (hasheq 'url page-url 'valueUri page) (hasheq 'url information-url 'valueString info))
           more))
  (define ig
    (hasheq 'url "http://x.org/ImplementationGuide/x"
            'definition
            (hasheq 'parameter (list (hasheq 'code "releaselabel" 'value "ballot")
                                     (hasheq 'code "shownav" 'value "true")
                                     (hasheq 'code "excludexml" 'value "No"))
                    'resource (list (res "StructureDefinition/b" "StructureDefinition:resource" #:name "B")
                                    (res "Patient/p" "Patient" 'exampleCanonical "http://x.org/StructureDefinition/b")
                                    (res "StructureDefinition/a" "StructureDefinition:resource" #:name "A")
                                    (res "ValueSet/v" "ValueSet")))))
  ;; info.json: flags are y or N, values as given, absent ones empty
  (define info (info-json ig))
  (check-equal? (hash-ref info 'releaselabel) "ballot")
  (check-equal? (hash-ref info 'shownav) "y")
  (check-equal? (hash-ref info 'excludexml) "y")   ; whatever the guide says: no XML view is written
  (check-equal? (hash-ref info 'excludejson) "N")
  (check-equal? (hash-ref info 'copyrightyear) "")
  ;; artifacts.json: an example of the guide's own profile names it
  (check-equal? (hash-ref (artifacts-json ig) '|Patient-p.html|)
                (hasheq 'type "Patient" 'example #t 'exampleOf (hasheq 'name "B" 'url "StructureDefinition-b.html")))
  ;; groupings: by kind, in the template's order, the resources of one sorted by name
  (define template (list (grouping "-str-profile" "ResourceProfile") (grouping "-term-valueset" "ValueSet")
                         (grouping "-ex-example" "Example") (grouping "-other" "Other")))
  (define grouped (grouped-ig ig template))
  (check-equal? (map (lambda (g) (hash-ref g 'id)) (hash-ref (definition grouped) 'grouping))
                '("-str-profile" "-term-valueset" "-ex-example"))
  (check-equal? (map (lambda (r) (hash-ref r 'name)) (resources grouped))
                '("A" "B" "ValueSet/v" "Patient/p"))
  (check-equal? (map (lambda (row) (hash-ref row 'groupingPos)) (artifacts-table grouped)) '(1 1 2 3))
  ;; stringsArtifacts: the template's words for each grouping, in each language
  (check-equal? (hash-ref (hash-ref (strings-artifacts ig template (hasheq 'en (hasheq 'ValueSetName "Value sets")))
                                    'en)
                          'ValueSetName)
                "Value sets"))
