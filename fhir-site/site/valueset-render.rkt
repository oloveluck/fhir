#lang racket/base
;;; valueset-render.rkt — a ValueSet's narrative as the IG Publisher's renderers write it: the
;;; resource's header (ResourceRenderer.renderResourceTechDetails) and its logical definition
;;; (ValueSetRenderer.generateComposition: each include and exclude, its code system and version,
;;; its codes, filters and imported value sets). The `cld` fragment is this narrative, made with no
;;; expansion, under its heading.
;;;
;;; The renderers ask their context for three things, which are given here as procedures:
;;;   - a definition by canonical (definitions.rkt: a guide's own, a package's, with its web path);
;;;   - a code system or value set a terminology server supplied (txcache.rkt's Fetched: the
;;;     resource and its page on that server);
;;;   - what a code is called (txcache.rkt's displays: system version code -> display|#f), which
;;;     the IG Publisher asks its server when a filter names a code or a listed code has no display.
;;;
;;; Data:
;;;   A ValueSet is its JSON (jsexpr). An Include is one of its compose's include or exclude
;;;   entries. A CodeSystem (found) is (cons resource web-path|#f) and whether it came from a
;;;   package: (cs resource web package?).
;;;
;;; Not done (each a renderer branch no guide compared here reaches): concept maps whose source is
;;; the value set (extra columns), designations and translations as columns, the expansion-rules
;;; and expansion-group extensions, a filter value computed by an expression, the comparison
;;; annotations of a version diff, the summary table.

(require racket/contract racket/list racket/string
         fhir/kernel/extension-definition
         (only-in fhir/core/r4/extensions ext:valueset-concept-definition)
         (only-in fhir/core/r4/codes code:codesystem-content-mode code:filter-operator)
         fhir/site/xhtml fhir/site/phrases fhir/site/definitions)

(provide (contract-out
          [valueset-narrative (->* (hash? (-> string? (or/c def? #f)))
                                   (#:fetched (-> string? (or/c (cons/c hash? string?) #f))
                                    #:code-display (-> string? (or/c string? #f) string? (or/c string? #f))
                                    #:pin (-> string? string?))
                                   el?)]
          [valueset-cld (->* (hash? (-> string? (or/c def? #f)))
                             (#:fetched (-> string? (or/c (cons/c hash? string?) #f))
                              #:code-display (-> string? (or/c string? #f) string? (or/c string? #f))
                              #:pin (-> string? string?))
                             (or/c string? #f))]))

(define (str r k) (let ([v (and (hash? r) (hash-ref r k #f))]) (and (string? v) v)))
(define (lst r k) (let ([v (and (hash? r) (hash-ref r k #f))]) (if (list? v) v '())))

;; present : resource -> string   CanonicalResource.present: the title, else the name, else the url
(define (present r) (or (str r 'title) (str r 'name) (str r 'url) ""))

;; ---- what the context holds ------------------------------------------------------------------------
;; A Found is (found resource web link from-package?): its page (getWebPath), the address written
;; beside its system (addCsRef: the external link the IG Publisher keeps for a server's code system,
;; else the page) and whether it came from a package
(struct found (resource web link package?) #:transparent)

;; code-system : Definitions Fetched string -> Found|#f   findTxResource: a code system in the build's
;; context, else one a terminology server supplied (its web address is that server's)
(define (code-system defs fetched url)
  (define d (defs url))
  (cond
    [(and d (equal? (str (def-resource d) 'resourceType) "CodeSystem"))
     (found (def-resource d) (def-path d) (def-path d) (and (def-package-id d) #t))]
    [(fetched url)
     => (λ (p) (and (equal? (str (car p) 'resourceType) "CodeSystem")
                    ;; its page is on the server; addCsRef links the server itself
                    (found (car p) (cdr p) (regexp-replace #rx"/CodeSystem/[^/]*$" (cdr p) "") #f)))]
    [else #f]))

;; the concept definition extension a value set may give a listed code
(define ext-concept-definition ext:valueset-concept-definition)

;; extension-string : jsexpr ExtensionDefinition -> string|#f
(define (extension-string r ext)
  (and (hash? r) (let ([v (extension-value r ext)]) (and (string? v) v))))

;; with-line-breaks : string -> (listof Node)   addTextWithLineBreaks: each line, a br between
(define (with-line-breaks s)
  (add-between (map txt (regexp-split #rx"\r?\n" s)) (el "br" '() '())))

;; ---- the header ------------------------------------------------------------------------------------
(define plate-style "margin-bottom: 0px")
(define box-style
  "display: inline-block; background-color: #fbffeb; padding: 6px; margin: 4px; border: 1px solid #8da1b4; border-radius: 5px; line-height: 60%")

;; canonical-nodes : Definitions string -> (listof Node)   renderCanonical: the definition's title linked
;; to its page (with "version: v" when the canonical names a version), else the canonical as code
(define (canonical-nodes defs u)
  (define d (defs u))
  (cond
    [(and d (def-path d))
     (append (list (el "a" (list (cons "href" (def-path d))) (list (txt (present (def-resource d))))))
             (if (string-contains? u "|")
                 (list (txt (string-append " " (phrase "RES_REND_VER" (or (str (def-resource d) 'version) "")))))
                 '()))]
    [else (list (el "code" '() (list (txt u))))]))

;; tech-details : Resource Definitions -> (listof Node)   renderResourceTechDetails, technical mode
;; with no header: the anchors, then the box of what meta and the resource's language say
(define (tech-details r defs pin)
  (define id (str r 'id))
  (define meta (and (hash? (hash-ref r 'meta #f)) (positive? (hash-count (hash-ref r 'meta))) (hash-ref r 'meta)))
  (define lang (str r 'language))
  (define ir (str r 'implicitRules))
  (define anchors
    (if id
        (list (el "a" (list (cons "name" id)) (list (txt " ")))
              (el "a" (list (cons "name" (string-append "hc" id))) (list (txt " "))))
        '()))
  (define box
    (and (or lang ir meta)
         (let* ([version (str meta 'versionId)]
                [updated (str meta 'lastUpdated)]
                [first-p (filter values
                                 (list (and version (phrase "RES_REND_VER" version))
                                       (and updated (phrase "RES_REND_UPDATED" updated))
                                       (and lang (phrase "RES_REND_LANGUAGE" lang))))]
                [profiles (map pin (filter string? (lst meta 'profile)))])
           (el "div" (list (cons "style" box-style))
               (append
                (list (el "p" (list (cons "style" plate-style)) (if (null? first-p) '() (list (txt (string-join first-p "; "))))))
                (if ir (list (el "p" (list (cons "style" plate-style)) (list (el "b" '() (list (txt (phrase "RES_REND_SPEC_RULES" ir))))))) '())
                (if (null? profiles)
                    '()
                    (list (el "p" (list (cons "style" plate-style))
                              (cons (txt (string-append (phrase "GENERAL_PROF") (if (> (length profiles) 1) "s" "") ": "))
                                    (add-between* (map (λ (u) (canonical-nodes defs u)) profiles) (list (txt ", "))))))))))))
  (append (list (el "p" '(("class" . "res-header-id")) '())) anchors (if box (list box) '())))

;; add-between* : (listof (listof Node)) (listof Node) -> (listof Node)
(define (add-between* groups sep)
  (append* (add-between groups sep)))

;; ---- an include ------------------------------------------------------------------------------------
;; special-reference : string -> string|#f   getSpecialReference: where some external systems are
(define special-systems
  '("http://loinc.org" "http://unitsofmeasure.org" "http://www.nlm.nih.gov/research/umls/rxnorm" "http://ncimeta.nci.nih.gov"
    "http://fdasis.nlm.nih.gov" "http://www.radlex.org" "http://www.whocc.no/atc" "http://dicom.nema.org/resources/ontology/DCM"
    "http://www.genenames.org" "http://www.ensembl.org" "http://www.ncbi.nlm.nih.gov/nuccore" "http://www.ncbi.nlm.nih.gov/clinvar"
    "http://sequenceontology.org" "http://www.hgvs.org/mutnomen" "http://www.ncbi.nlm.nih.gov/projects/SNP"
    "http://cancer.sanger.ac.uk/cancergenome/projects/cosmic" "http://www.lrg-sequence.org" "http://www.omim.org"
    "http://www.ncbi.nlm.nih.gov/pubmed" "http://www.pharmgkb.org" "http://clinicaltrials.gov" "http://www.ebi.ac.uk/ipd/imgt/hla/"))
(define snomed "http://snomed.info/sct")
(define loinc "http://loinc.org")
(define (special-reference system)
  (cond [(equal? system snomed) "http://www.snomed.org/"]
        [(member system special-systems) system]
        [else #f]))

;; absolute-linkable? : string|#f -> boolean   Utilities.isAbsoluteUrlLinkable
(define (absolute-linkable? u) (and u (regexp-match? #rx"^(https?|ftp)://" u)))

;; version-span : Found|#f string|#f -> el   addCsRef's version (renderVersionReference)
(define (version-span cs stated)
  (define cs* (and cs (not (equal? (str (found-resource cs) 'content) (code:codesystem-content-mode "not-present"))) cs))
  (define actual (and cs* (str (found-resource cs*) 'version)))
  (define from-packages? (and cs* (found-package? cs*)))
  (define from-this? (and cs* (not (absolute-linkable? (found-web cs*)))))
  (define type (phrase "GENERAL_CODESYSTEM"))
  (define lead (txt (string-append " " (phrase "GENERAL_VER_LOW") " ")))
  (define-values (attrs body)
    (cond
      [(and stated actual (not (equal? stated actual)) from-packages?)
       (values (list (cons "title" (phrase "VS_VERSION_WILDCARD_BY_PACKAGE" stated actual)))
               (list (txt (string-append "\U1F4CD" actual " → " stated))))]
      [stated (values (list (cons "title" (phrase "VS_VERSION_STATED" stated))) (list (txt (string-append "\U1F4CD" stated))))]
      [from-this? (values (list (cons "title" (phrase "VS_VERSION_THIS_PACKAGE"))) (list (txt (string-append "\U1F4E6" (or actual "")))))]
      [from-packages? (values (list (cons "title" (phrase "VS_VERSION_BY_PACKAGE" (or actual "")))) (list (txt (string-append "\U1F4E6" (or actual "")))))]
      [actual (values (list (cons "title" (phrase "VS_VERSION_FOUND" actual)) (cons "class" "xhtPieceDeEmphasized"))
                      (list (txt (string-append "\u23FF" actual))))]
      [cs* (values (list (cons "title" (phrase "VS_VERSION_NONE" type))) (list (txt "\u2205")))]
      [else (values (list (cons "title" (phrase "VS_VERSION_NOTHING" type))) (list (txt (phrase "CS_VERSION_NOTHING_TEXT"))))]))
  (el "span" attrs (cons lead body)))

;; cs-ref : Include Found|#f -> (listof Node)   addCsRef: the system, linked where it is known, and
;; its version
(define (cs-ref inc cs)
  (define system (str inc 'system))
  (define spec (special-reference system))
  (define code (el "code" '() (list (txt system))))
  (list (cond
          [spec (el "a" (list (cons "href" spec)) (list code))]
          [(and cs (found-link cs)) (el "a" (list (cons "href" (string-replace (found-link cs) "\\" "/"))) (list code))]
          [else code])
        (version-span cs (str inc 'version))))

;; nmtokenize : string -> string   Utilities.nmtokenize
(define (nmtokenize s)
  (list->string (for/list ([c (in-string s)])
                  (if (or (char-alphabetic? c) (char-numeric? c) (memv c '(#\- #\. #\_))) c #\.))))

;; concept-of : (listof Concept) string -> Concept|#f   a code system's concept, at any depth
(define (concept-of concepts code)
  (for/or ([c (in-list concepts)])
    (if (equal? (str c 'code) code) c (concept-of (lst c 'concept) code))))

;; code-cell : Found|#f string string|#f -> (listof Node)   addCodeToTable: a code linked to its
;; definition when its code system is at hand and holds its codes, else SNOMED's and LOINC's pages
(define (code-cell cs system version code)
  (define content (and cs (str (found-resource cs) 'content)))
  (cond
    [(and cs (member content (list (code:codesystem-content-mode "complete") (code:codesystem-content-mode "fragment"))) (found-web cs))
     (define href (found-web cs))
     (define link (if (string-contains? href "#")
                      (string-append href "-" (nmtokenize code))
                      (string-append href "#" (or (str (found-resource cs) 'id) "") "-" (nmtokenize code))))
     (list (el "a" (list (cons "href" link)) (list (txt code))))]
    [(and cs (member content (list (code:codesystem-content-mode "complete") (code:codesystem-content-mode "fragment")))) (list (el "code" '() (list (txt code))))]
    [(equal? system snomed) (list (el "a" (list (cons "href" (string-append "http://snomed.info/id/" code))) (list (txt code))))]
    [(equal? system loinc) (list (el "a" (list (cons "href" (string-append "https://loinc.org/" code "/"))) (list (txt code))))]
    [else (list (txt code))]))

;; concepts-table : Include Found|#f code-display -> el   the table of an include's listed codes
(define (concepts-table inc cs code-display)
  (define system (str inc 'system))
  (define version (str inc 'version))
  (define (definition-of code)
    (or (and cs (concept-of (lst (found-resource cs) 'concept) code))
        (let ([d (code-display system version code)]) (and d (hasheq 'code code 'display d)))))
  (define concepts (for/list ([c (in-list (lst inc 'concept))]) (cons c (definition-of (or (str c 'code) "")))))
  ;; a concept's own definition (the valueset-concept-definition extension), else its code system's
  (define (definition-text c cc)
    (or (extension-string c ext-concept-definition)
        (and cc (let ([d (str cc 'definition)]) (and d (not (equal? d "")) d)))))
  (define definitions? (for/or ([p (in-list concepts)]) (and (definition-text (car p) (cdr p)) #t)))
  (define head
    (el "tr" '()
        (append
         (list (el "td" '(("style" . "white-space:nowrap")) (list (el "b" '() (list (txt (phrase "GENERAL_CODE"))))))
               (el "td" '() (list (el "b" '() (list (txt (phrase "TX_DISPLAY")))))))
         (if definitions? (list (el "td" '() (list (el "b" '() (list (txt (phrase "GENERAL_DEFINITION"))))))) '()))))
  (define rows
    (for/list ([p (in-list concepts)])
      (define c (car p))
      (define cc (cdr p))
      (define code (or (str c 'code) ""))
      (define shown (str c 'display))
      (el "tr" '()
          (append
           (list (el "td" '() (code-cell cs system version code))
                 (cond
                   [(and shown (not (equal? shown ""))) (el "td" '() (list (txt shown)))]
                   [(and cc (str cc 'display) (not (equal? (str cc 'display) "")))
                    (el "td" '(("style" . "color: #cccccc")) (list (txt (str cc 'display))))]
                   [else (el "td" '() '())]))
           (if definitions?
               (list (el "td" '() (let ([d (definition-text c cc)]) (if d (with-line-breaks d) '()))))
               '())))))
  (el "table" '(("class" . "none") ("data-fhir" . "generated")) (cons head rows)))

;; filter-op : string -> string   describe(FilterOperator): its words, with the space before them
(define filter-phrases
  (hash (code:filter-operator "=") "VALUE_SET_EQUAL" (code:filter-operator "is-a") "VALUE_SET_ISA"
        (code:filter-operator "is-not-a") "VALUE_SET_ISNOTA" (code:filter-operator "regex") "VALUE_SET_REGEX"
        (code:filter-operator "in") "VALUE_SET_IN" (code:filter-operator "not-in") "VALUE_SET_NOTIN"
        (code:filter-operator "descendent-of") "VALUE_SET_DESCENDENTOF"
        (code:filter-operator "exists") "VALUE_SET_EXISTS" (code:filter-operator "generalizes") "VALUE_SET_GENERALIZES"))
(define (filter-op op)
  (string-append " " (phrase (hash-ref filter-phrases op "VALUE_SET_NULL"))))

;; vs-ref : Definitions Fetched string -> (listof Node)   AddVsRef: a value set (or a profile, a form)
;; by its title linked to its page, else a code system's url linked, else the url
(define (vs-ref defs fetched u)
  (define d (defs u))
  (define f (and (not d) (fetched u)))
  (cond
    [d (if (def-path d)
           (list (el "a" (list (cons "href" (string-replace (def-path d) "\\" "/"))) (list (txt (present (def-resource d))))))
           (list (txt (present (def-resource d)))))]
    [f (if (equal? (str (car f) 'resourceType) "CodeSystem")
           (list (el "a" (list (cons "href" (cdr f))) (list (txt u))))
           (list (el "a" (list (cons "href" (cdr f))) (list (txt (present (car f)))))))]
    [(member u (list snomed "http://snomed.info/id")) (list (el "a" (list (cons "href" u)) (list (txt (phrase "STRUC_DEF_SNOMED")))))]
    [else (list (txt u))]))

;; include-item : Include string Definitions Fetched code-display -> el   genInclude: one rule
(define (include-item inc type defs fetched code-display)
  (define system (str inc 'system))
  (define value-sets (filter string? (lst inc 'valueSet)))
  (cond
    [system
     (define cs (code-system defs fetched system))
     (define concepts (lst inc 'concept))
     (define filters (lst inc 'filter))
     (define body
       (append
        (if (and (null? concepts) (null? filters))
            (cons (txt (string-append type " " (phrase "VALUE_SET_ALL_CODES_DEF") " ")) (cs-ref inc cs))
            '())
        (if (pair? concepts)
            (append (list (txt (string-append type " " (phrase "VALUE_SET_THESE_CODES_DEF") " ")))
                    (cs-ref inc cs)
                    (list (concepts-table inc cs code-display)))
            '())
        (if (pair? filters)
            (append (list (txt (string-append type " " (phrase "VALUE_SET_CODES_FROM"))))
                    (cs-ref inc cs)
                    (list (txt (string-append " " (phrase "VALUE_SET_WHERE") " ")))
                    (append*
                     (for/list ([f (in-list filters)] [i (in-naturals)])
                       (append
                        (cond [(zero? i) '()]
                              [(= i (sub1 (length filters))) (list (txt (string-append " " (phrase "VALUE_SET_AND") " ")))]
                              [else (list (txt (string-append (phrase "VALUE_SET_COMMA") " ")))])
                        (filter-nodes f inc cs code-display)))))
            '())
        (if (pair? value-sets)
            (cons (txt (string-append (phrase "VALUE_SET_WHERE_CODES") " "))
                  (add-between* (map (λ (u) (vs-ref defs fetched u)) value-sets) (list (txt ", "))))
            '())))
     (el "li" '() body)]
    [else
     (define n (length value-sets))
     (define lead (txt (string-append (phrase (if (= n 1) "VALUE_SET_IMPORT_one" "VALUE_SET_IMPORT_other")) " ")))
     (el "li" '()
         (cons lead
               (if (<= n 2)
                   (add-between* (map (λ (u) (vs-ref defs fetched u)) value-sets) (list (txt " and ")))
                   (list (el "ul" '() (for/list ([u (in-list value-sets)]) (el "li" '() (vs-ref defs fetched u))))))))]))

;; filter-nodes : Filter Include Found|#f code-display -> (listof Node)   one filter of an include
(define (filter-nodes f inc cs code-display)
  (define property (or (str f 'property) ""))
  (define op (str f 'op))
  (define value (or (str f 'value) ""))
  (cond
    [(equal? op (code:filter-operator "exists"))
     (list (txt (string-append property " " (phrase (if (equal? value "true") "VALUE_SET_EXISTS" "VALUE_SET_DOESNT_EXIST")))))]
    [else
     (define lead (txt (string-append property " " (filter-op op) " ")))
     (define shown
       (cond
         [(and cs (concept-of (lst (found-resource cs) 'concept) value))
          (define href (found-web cs))
          (if href
              (list (el "a" (list (cons "href" (if (string-contains? href "#")
                                                    (string-append href "-" (nmtokenize value))
                                                    (string-append href "#" (or (str (found-resource cs) 'id) "") "-" (nmtokenize value)))))
                        (list (txt value))))
              (list (el "code" '() (list (txt value)))))]
         [(str inc 'system)
          (define d (code-display (str inc 'system) (str inc 'version) value))
          (cons (txt value) (if d (list (txt (string-append " (" d ")"))) '()))]
         [else (list (txt value))]))
     (cons lead shown)]))

;; ---- the composition -------------------------------------------------------------------------------
;; composition : ValueSet Definitions Fetched code-display -> (listof Node)   generateComposition
(define (composition vs defs fetched code-display)
  (define compose (if (hash? (hash-ref vs 'compose #f)) (hash-ref vs 'compose) (hasheq)))
  (define includes (lst compose 'include))
  (define excludes (lst compose 'exclude))
  (define (item inc type) (include-item inc type defs fetched code-display))
  (cond
    [(and (= (length includes) 1) (null? excludes))
     (list (el "ul" '() (list (item (car includes) (phrase "VALUE_SET_INC")))))]
    [else
     (append
      (list (el "p" '() (list (txt (phrase "VALUE_SET_RULES_INC"))))
            (el "ul" '() (for/list ([i (in-list includes)]) (item i (phrase "VALUE_SET_INC")))))
      (if (pair? excludes)
          (list (el "p" '() (list (txt (phrase "VALUE_SET_RULES_EXC"))))
                (el "ul" '() (for/list ([i (in-list excludes)]) (item i (phrase "VALUE_SET_EXCL")))))
          '()))]))

;; valueset-narrative : ValueSet Definitions #:fetched #:code-display -> el   the narrative's div
(define (valueset-narrative vs defs #:fetched [fetched (λ (u) #f)] #:code-display [code-display (λ (s v c) #f)]
                            #:pin [pin values])
  (el "div" '(("xmlns" . "http://www.w3.org/1999/xhtml") ("data-fhir" . "generated"))
      (append (tech-details vs defs pin) (composition vs defs fetched code-display))))

;; valueset-cld : ValueSet Definitions #:fetched #:code-display -> string|#f   the cld fragment's text
;; (ValueSetRenderer.cld in the IG Publisher): the narrative of a copy with no expansion, under its
;; heading; for a value set with no compose, a sentence saying there is no definition. `pin` is the
;; canonical as the build holds it (the guide's pin-canonicals parameter: definitions.rkt's pinned).
(define (valueset-cld vs defs #:fetched [fetched (λ (u) #f)] #:code-display [code-display (λ (s v c) #f)]
                      #:pin [pin values])
  (cond
    [(hash? (hash-ref vs 'compose #f))
     (string-append "<h3>" (phrase "VSR_LOGICAL") "</h3>\r\n"
                    (compose-xhtml (valueset-narrative vs defs #:fetched fetched #:code-display code-display #:pin pin)))]
    [else (string-append "<h3>" (phrase "VSR_LOGICAL") "</h3>\r\n<p>" (phrase "VSR_NO_DEF") "</p>\r\n")]))

(module+ test
  (require rackunit)
  (define vs (hasheq 'resourceType "ValueSet" 'id "v" 'meta (hasheq 'profile '("http://x/p"))
                     'compose (hasheq 'include (list (hasheq 'system snomed
                                                             'filter (list (hasheq 'property "concept" 'op "is-a" 'value "1")))))))
  (define out (valueset-cld vs (λ (u) #f) #:code-display (λ (s v c) (and (equal? c "1") "One"))))
  (check-true (string-prefix? out "<h3>Logical Definition (CLD)</h3>\r\n<div"))
  (check-true (string-contains? out "<a name=\"v\"> </a><a name=\"hcv\"> </a>"))
  (check-true (string-contains? out "Profile: <code>http://x/p</code>"))
  (check-true (string-contains? out "where concept  is-a 1 (One)"))
  (check-true (string-contains? out "version Not Stated (use latest from terminology server)"))
  (check-equal? (nmtokenize "a b/c") "a.b.c")
  (check-equal? (code-cell (found (hasheq 'content "complete" 'id "c") "p.html" "p.html" #t) "s" #f "x")
                (list (el "a" '(("href" . "p.html#c-x")) (list (txt "x"))))
                "a code of a code system at hand that holds its codes links to its definition")
  (check-equal? (code-cell #f loinc #f "1-2") (list (el "a" '(("href" . "https://loinc.org/1-2/")) (list (txt "1-2"))))))
