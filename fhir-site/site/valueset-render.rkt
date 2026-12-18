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

(require racket/contract racket/list racket/string racket/set racket/match
         fhir/kernel/extension-definition
         (only-in fhir/core/r4/extensions ext:valueset-concept-definition ext:valueset-concept-comments ext:valueset-expand-rules ext:valueset-expand-group ext:structuredefinition-standards-status ext:valueset-unclosed ext:valueset-toocostly ext:translation ext:codesystem-use-markdown)
         (only-in fhir/core/r4/codes code:codesystem-content-mode code:filter-operator code:issue-severity code:narrative-status)
         (only-in fhir/site/commonmark commonmark->html)
         fhir/site/xhtml fhir/site/phrases fhir/site/definitions)

(provide (contract-out
          [valueset-narrative (->* (hash? (-> string? (or/c def? #f)))
                                   (#:fetched (-> string? (or/c (cons/c hash? string?) #f))
                                    #:code-display (-> string? (or/c string? #f) string? (or/c string? #f))
                                    #:pin (-> string? string?)
                                    #:xmlns? any/c #:written? any/c)
                                   el?)]
          [narrative-status (->* (hash? (-> string? (or/c def? #f)))
                                 (#:fetched (-> string? (or/c (cons/c hash? string?) #f))
                                  #:code-display (-> string? (or/c string? #f) string? (or/c string? #f)))
                                 string?)]
          [valueset-cld (->* (hash? (-> string? (or/c def? #f)))
                             (#:fetched (-> string? (or/c (cons/c hash? string?) #f))
                              #:code-display (-> string? (or/c string? #f) string? (or/c string? #f))
                              #:pin (-> string? string?))
                             (or/c string? #f))]
          [valueset-expansion (->* (hash? (or/c string? #f) (-> string? (or/c def? #f)))
                                   (#:fetched (-> string? (or/c (cons/c hash? string?) #f)) #:oids? any/c)
                                   el?)]))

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
;; listed-concepts : Include Found|#f code-display -> (listof (cons Concept Concept|#f))   each code the
;; include lists, beside its code system's concept (getConceptsForCodes): from the code system at
;; hand, else a display a terminology server gave
(define (listed-concepts inc cs code-display)
  (define system (str inc 'system))
  (define version (str inc 'version))
  (define (definition-of code)
    (or (and cs (concept-of (lst (found-resource cs) 'concept) code))
        (let ([d (code-display system version code)]) (and d (hasheq 'code code 'display d)))))
  (for/list ([c (in-list (lst inc 'concept))]) (cons c (definition-of (or (str c 'code) "")))))

;; definition-text : Concept Concept|#f -> string|#f   a listed concept's own definition (the
;; valueset-concept-definition extension), else its code system's
(define (definition-text c cc)
  (or (extension-string c ext-concept-definition)
      (and cc (let ([d (str cc 'definition)]) (and d (not (equal? d "")) d)))))

(define (concepts-table inc cs code-display)
  (define system (str inc 'system))
  (define version (str inc 'version))
  (define concepts (listed-concepts inc cs code-display))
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

;; narrative-status : ValueSet Definitions #:fetched #:code-display -> string   the status the build
;; writes on the narrative it makes (ValueSetRenderer.genInclude): `extensions` when a listed code of
;; an include or exclude has a definition, a comment or a standards status, or an include is expanded
;; by rules; else `generated`
(define (narrative-status vs defs #:fetched [fetched (λ (u) #f)] #:code-display [code-display (λ (s v c) #f)])
  (define compose (if (hash? (hash-ref vs 'compose #f)) (hash-ref vs 'compose) (hasheq)))
  (define (has-ext? x d) (for/or ([e (in-list (lst x 'extension))]) (equal? (str e 'url) (extension-definition-url d))))
  (define (says-more? inc)
    (define system (str inc 'system))
    (or (and system (pair? (lst inc 'concept))
             (for/or ([p (in-list (listed-concepts inc (code-system defs fetched system) code-display))])
               (or (and (definition-text (car p) (cdr p)) #t)
                   (has-ext? (car p) ext:valueset-concept-comments)
                   (has-ext? (car p) ext:structuredefinition-standards-status))))
        (has-ext? inc ext:valueset-expand-rules)
        (has-ext? inc ext:valueset-expand-group)))
  (if (ormap says-more? (append (lst compose 'include) (lst compose 'exclude)))
      (code:narrative-status "extensions")
      (code:narrative-status "generated")))

;; valueset-narrative : ValueSet Definitions #:fetched #:code-display #:pin #:xmlns? #:written? -> el
;; the narrative's div: with the XHTML namespace as a cld fragment writes it, without as a page's
;; `html` fragment does; or, `written?`, as the build writes it into the value set (the namespace
;; alone, and the header line saying what it is: renderResourceHeader, PROF_DRIV_GEN_NARR_TECH)
(define (valueset-narrative vs defs #:fetched [fetched (λ (u) #f)] #:code-display [code-display (λ (s v c) #f)]
                            #:pin [pin values] #:xmlns? [xmlns? #t] #:written? [written? #f])
  (define details (tech-details vs defs pin))
  (define header (el "p" '(("class" . "res-header-id"))
                     (list (el "b" '() (list (txt (phrase "PROF_DRIV_GEN_NARR_TECH" "ValueSet" (or (str vs 'id) ""))))))))
  (define body (append (if written? (cons header (cdr details)) details) (composition vs defs fetched code-display)))
  (cond
    [written? (el "div" '(("xmlns" . "http://www.w3.org/1999/xhtml")) (map unmarked body))]
    [xmlns? (el "div" '(("xmlns" . "http://www.w3.org/1999/xhtml") ("data-fhir" . "generated")) body)]
    [else (el "div" '(("data-fhir" . "generated")) body)]))

;; unmarked : Node -> Node   without the `data-fhir` marks a page's rendering carries: a narrative
;; written into a resource has none
(define (unmarked n)
  (if (el? n)
      (el (el-name n) (filter (lambda (a) (not (equal? (car a) "data-fhir"))) (el-attrs n)) (map unmarked (el-children n)))
      n))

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

;; ---- the expansion ---------------------------------------------------------------------------------
;; What ValueSetRenderer.generateExpansion writes for a copy of the value set with no compose and no
;; text, made by the IG Publisher's expandVS (hierarchical, in the page's language) and rendered for
;; an end user with the local anchor prefix "x" (PublisherGenerator, the `expansion` fragment).
;;
;; Data: an Expansion is the expanded ValueSet's `expansion` (jsexpr); a Contains one of its
;; `contains`, nested by `contains`; a Source is the server that made it ("tx.fhir.org"), the word
;; "internal" for one the build made, or #f.

;; two extensions the IG Publisher reads that no package defines: the terminology server's own
;; (tx.fhir.org writes them on an expansion it could not close, or that has notes)
(define unclosed-reason-url "http://hl7.org/fhir/StructureDefinition/valueset-unclosed-reason")
(define expansion-issue-url "http://hl7.org/fhir/StructureDefinition/expansion-issue")

;; copy-button : string string -> el   the publisher's button that copies a text
(define (copy-button text title)
  (el "span" '(("class" . "copy-text-inline"))
      (list (el "button" (list (cons "data-clipboard-text" text) (cons "title" title)
                               (cons "class" "btn-copy") (cons "aria-label" "copy"))
                (list (txt " "))))))

;; anchor-name : string string -> string   DataRenderer.makeAnchor: system-code, a character no
;; anchor holds written "|" and its code in hex
(define anchor-chars (string->list "!$&'()*+,-./:;=?@_~"))
(define (anchor-name system code)
  (apply string-append
         (for/list ([c (in-string (string-append system "-" code))])
           (if (or (char<=? #\a c #\z) (char<=? #\A c #\Z) (char<=? #\0 c #\9) (memv c anchor-chars))
               (string c)
               (string-append "|" (number->string (char->integer c) 16))))))

;; display-system : Definitions Fetched string -> string   DataRenderer.displaySystem: the name some
;; systems are known by, else the code system's title or name, else the url's last part
(define known-systems
  (list (cons loinc "DATA_REND_LOINC") (cons "http://www.nlm.nih.gov/research/umls/rxnorm" "DATA_REND_RXNORM")
        (cons "http://hl7.org/fhir/sid/icd-9" "DATA_REND_ICD") (cons "http://dicom.nema.org/resources/ontology/DCM" "DATA_REND_DICOM")
        (cons "http://unitsofmeasure.org" "GENERAL_UCUM") (cons "http://ncicb.nci.nih.gov/xml/owl/EVS/Thesaurus.owl" "GENERAL_NCI_THES")
        (cons "urn:iso:std:iso:3166" "DATA_REND_ISO_COUNTRY") (cons "http://unstats.un.org/unsd/methods/m49/m49.htm" "DATA_REND_UN_REGIONS")))
(define (display-system defs fetched u)
  (cond
    [(not u) (phrase "DATA_REND_NOT_STAT")]
    [(assoc u known-systems) => (λ (p) (phrase (cdr p)))]
    [(string-prefix? u "http://snomed.info") (phrase "DATA_REND_SNOMED")]
    [(code-system defs fetched u) => (λ (cs) (present (found-resource cs)))]
    [else (last (string-split u "/" #:trim? #f))]))

;; the editions of SNOMED CT by module (ValueSetRenderer.describeModule)
(define snomed-modules
  '(("900000000000207008" . "VALUE_SET_INT") ("449081005" . "VALUE_SET_SPAN") ("11000221109" . "VALUE_SET_AR")
    ("32506021000036107" . "VALUE_SET_AUS") ("11000234105" . "VALUE_SET_AT") ("11000172109" . "VALUE_SET_BE")
    ("20621000087109" . "VALUE_SET_CA_EN") ("20611000087101" . "VALUE_SET_CA") ("554471000005108" . "VALUE_SET_DANISH")
    ("11000229106" . "VALUE_SET_FI") ("11000274103" . "VALUE_SET_DE") ("1121000189102" . "VALUE_SET_IN")
    ("11000220105" . "VALUE_SET_IE") ("11000146104" . "VALUE_SET_DUTCH") ("21000210109" . "VALUE_SET_NZ")
    ("11000267109" . "VALUE_SET_KR") ("900000001000122104" . "VALUE_ES_ES") ("45991000052106" . "VALUE_SET_SWEDISH")
    ("2011000195101" . "VALUE_SET_CH") ("83821000000107" . "VALUE_SET_UK") ("999000021000000109" . "VALUE_SET_UK_CLIN")
    ("5631000179106" . "VALUE_SET_UY")))
(define (describe-module m) (let ([p (assoc m snomed-modules)]) (if p (phrase (cdr p)) m)))

;; sct-date : string -> string   "20260701" as "01-Jul 2026" (formatSCTDate)
(define months '#("Jan" "Feb" "Mar" "Apr" "May" "Jun" "Jul" "Aug" "Sep" "Oct" "Nov" "Dec"))
(define (sct-date d)
  (match (regexp-match #rx"^([0-9][0-9][0-9][0-9])([0-9][0-9])([0-9][0-9])$" d)
    [(list _ y m dd) #:when (<= 1 (string->number m) 12)
     (string-append dd "-" (vector-ref months (sub1 (string->number m))) " " y)]
    [_ d]))

;; the LOINC releases the renderer dates (describeLoincVer)
(define loinc-releases
  '(("2.67" . "Dec 2019") ("2.66" . "Jun 2019") ("2.65" . "Dec 2018") ("2.64" . "Jun 2018") ("2.63" . "Dec 2017")
    ("2.61" . "Jun 2017") ("2.59" . "Feb 2017") ("2.58" . "Dec 2016") ("2.56" . "Jun 2016") ("2.54" . "Dec 2015")
    ("2.52" . "Jun 2015") ("2.50" . "Dec 2014") ("2.48" . "Jun 2014") ("2.46" . "Dec 2013") ("2.44" . "Jun 2013")
    ("2.42" . "Dec 2012") ("2.40" . "Jun 2012") ("2.38" . "Dec 2011") ("2.36" . "Jun 2011") ("2.34" . "Dec 2010")
    ("2.32" . "Jun 2010") ("2.30" . "Feb 2010") ("2.29" . "Dec 2009") ("2.27" . "Jul 2009") ("2.26" . "Jan 2009")
    ("2.24" . "Jul 2008") ("2.22" . "Dec 2007") ("2.21" . "Jun 2007") ("2.19" . "Dec 2006") ("2.17" . "Jun 2006")
    ("2.16" . "Dec 2005") ("2.15" . "Jun 2005") ("2.14" . "Dec 2004") ("2.13" . "Aug 2004")))

;; resource-at : Definitions Fetched string -> (cons resource web|#f) | #f   fetchResource(url): a
;; definition of any kind in the context, else one a terminology server supplied
(define (resource-at defs fetched u)
  (cond [(defs u) => (λ (d) (cons (def-resource d) (def-path d)))]
        [(fetched u) => values]
        [else #f]))

;; versioned : Definitions Fetched string string -> (cons resource web|#f) | #f   fetchResource(url,
;; version): a definition of exactly that version in the context
(define (versioned defs fetched u v)
  (define r (resource-at defs fetched u))
  (and r (equal? (str (car r) 'version) v) r))

;; exp-ref : Definitions Fetched string string -> (listof Node)   expRef: what a system and version
;; an expansion used are, with a button that copies them; `key` is the kind and the system
(define (exp-ref defs fetched key v)
  (define t (car (string-split key "|" #:trim? #f)))
  (define u (substring key (add1 (string-length t))))
  (define words
    (cond
      [(equal? u snomed)
       (define parts (string-split v "/" #:trim? #f))
       (if (>= (length parts) 5)
           (let ([m (describe-module (list-ref parts 4))])
             (list (txt (if (= (length parts) 7)
                            (phrase "VALUE_SET_SNOMED_ADD" m (sct-date (list-ref parts 6)))
                            (phrase "VALUE_SET_SNOMED" m)))))
           (list (txt (string-append (display-system defs fetched u) " " (phrase "GENERAL_VER_LOW") " " v))))]
      [(equal? u loinc)
       (define d (assoc v loinc-releases))
       (list (txt (string-append (phrase "VALUE_SET_LOINCV") v (if d (string-append " (" (cdr d) ")") ""))))]
      [(equal? v "")
       (define cr (resource-at defs fetched u))
       (cond
         [(and cr (cdr cr))
          (list (el "a" (list (cons "href" (cdr cr)))
                    (list (txt (string-append t " " (present (car cr)) " " (phrase "VALUE_SET_NO_VERSION") (str (car cr) 'resourceType) ")")))))]
         [cr (list (txt (string-append t " " (display-system defs fetched u) " " (phrase "VALUE_SET_NO_VERSION") (str (car cr) 'resourceType) ")")))]
         [else (list (txt (string-append t " " (display-system defs fetched u) " " (phrase "VALUE_SET_NO_VER"))))])]
      [else
       (define cr (versioned defs fetched u v))
       (cond
         [(and cr (cdr cr))
          (list (el "a" (list (cons "href" (cdr cr)))
                    (list (txt (string-append t " " (present (car cr)) " v" v " (" (str (car cr) 'resourceType) ")")))))]
         [cr (list (txt (string-append t " " (display-system defs fetched u) " v" v " (" (str (car cr) 'resourceType) ")")))]
         [else (list (txt (string-append t " " (display-system defs fetched u) " " (phrase "GENERAL_VER_LOW") " " v)))])]))
  (append words (list (copy-button (if (equal? v "") u (string-append u "|" v)) (phrase "STRUC_DEF_COPY_URL")))))

;; parameter-text : Parameter -> string|#f   a parameter's value as text
(define (parameter-text p)
  (for/or ([(k v) (in-hash p)])
    (and (string-prefix? (symbol->string k) "value")
         (cond [(string? v) v] [(boolean? v) (if v "true" "false")] [(number? v) (number->string v)] [else #f]))))

;; version-notice : Expansion Source Definitions Fetched -> (listof Node)   generateVersionNotice:
;; the systems and versions the expansion used (each `used-` parameter, and `version`), once each
(define notice-style "border: black 1px dotted; background-color: #EEEEEE; padding: 8px; margin-bottom: 8px")
(define (version-notice expansion source defs fetched)
  ;; a multimap of kind|system -> versions, a value seen once only
  (define-values (versions _)
    (for/fold ([m (hash)] [seen (set)]) ([p (in-list (lst expansion 'parameter))])
      (define name (or (str p 'name) ""))
      (define value (parameter-text p))
      (cond
        [(and value (or (string-prefix? name "used-") (equal? name "version")) (not (set-member? seen value)))
         (define kind (if (equal? name "version") "system" (substring name 5)))
         (define parts (string-split value "|" #:trim? #f))
         (values (if (and (= (length parts) 2) (not (equal? (car parts) "")))
                     (hash-update m (string-append kind "|" (car parts)) (λ (vs) (if (member (cadr parts) vs) vs (append vs (list (cadr parts))))) '())
                     m)
                 (set-add seen value))]
        [else (values m seen)])))
  (define entries (for*/list ([k (in-list (sort (hash-keys versions) string<?))] [v (in-list (hash-ref versions k))]) (cons k v)))
  (define (lead plural?)
    (cond [(not source) (phrase (if plural? "VALUE_SET_EXPANSIONS" "VALUE_SET_EXPANSION"))]
          [(equal? source "internal") (phrase (if plural? "VALUE_SET_EXPANSIONS_INTERNAL" "VALUE_SET_EXPANSION_INTERNAL"))]
          [else (phrase (if plural? "VALUE_SET_EXPANSIONS_SRVR" "VALUE_SET_EXPANSION_SRVR") source)]))
  (cond
    [(null? entries) '()]
    [(= (length entries) 1)
     (list (el "p" (list (cons "style" notice-style))
               (cons (txt (string-append (lead #f) " ")) (exp-ref defs fetched (caar entries) (cdar entries)))))]
    [else
     (list (el "div" (list (cons "style" notice-style))
               (list (el "p" '() (list (txt (lead #t))))
                     (el "ul" '() (for/list ([e (in-list entries)]) (el "li" '() (exp-ref defs fetched (car e) (cdr e))))))))]))

;; expansion-issues : ValueSet -> (listof Node)   generateExpansionIssues: the notes an expansion
;; carries (an OperationOutcome it contains, named by the expansion-issue extension; that it is
;; not closed, and why), the most serious first, in a panel of that level
(define severity-rank (hash (code:issue-severity "fatal") 0 (code:issue-severity "error") 1 (code:issue-severity "warning") 2))
(define (expansion-issues vs)
  (define expansion (hash-ref vs 'expansion))
  (define (ext-of url) (for/first ([e (in-list (lst expansion 'extension))] #:when (equal? (str e 'url) url)) e))
  (define from-outcomes
    (for*/list ([e (in-list (lst expansion 'extension))]
                #:when (equal? (str e 'url) expansion-issue-url)
                [ref (in-value (str (hash-ref e 'valueReference (hasheq)) 'reference))]
                #:when (and ref (string-prefix? ref "#"))
                [oo (in-list (lst vs 'contained))]
                #:when (equal? (str oo 'id) (substring ref 1))
                [iss (in-list (lst oo 'issue))]
                [text (in-value (or (str (hash-ref iss 'details (hasheq)) 'text) (str iss 'diagnostics)))]
                #:when (and text (not (equal? text ""))))
      (cons (or (str iss 'severity) (code:issue-severity "information")) text)))
  (define unclosed (ext-of (extension-definition-url ext:valueset-unclosed)))
  (define closing
    (if (and unclosed (eq? #t (hash-ref unclosed 'valueBoolean #f)))
        (let* ([r (ext-of unclosed-reason-url)] [t (and r (str r 'valueString))])
          (list (cons (code:issue-severity "information") (if (and t (not (equal? t ""))) t (phrase "VALUE_SET_UNCLOSED")))))
        '()))
  (define issues (sort (append from-outcomes closing) < #:key (λ (i) (hash-ref severity-rank (car i) 3))))
  (define (suffix i) (case (hash-ref severity-rank (car i) 3) [(0 1) "danger"] [(2) "warning"] [else "info"]))
  (define (label i) (phrase (case (hash-ref severity-rank (car i) 3) [(0 1) "VALUE_SET_EXP_ISSUE_ERROR"] [(2) "VALUE_SET_EXP_ISSUE_WARNING"] [else "VALUE_SET_EXP_ISSUE_INFO"])))
  (cond
    [(null? issues) '()]
    [else
     (define body
       (if (= (length issues) 1)
           (list (txt (cdar issues)))
           (list (el "p" '() (list (txt (phrase "VALUE_SET_EXP_ISSUES"))))
                 (el "ul" '() (for/list ([i (in-list issues)])
                                (el "li" '() (list (el "span" (list (cons "class" (string-append "text-" (suffix i))))
                                                       (list (el "b" '() (list (txt (string-append (label i) ":"))))))
                                                   (txt " ") (txt (cdr i)))))))))
     (list (el "div" (list (cons "class" (string-append "panel panel-" (suffix (car issues)))))
               (list (el "div" '(("class" . "panel-body")) body))))]))

;; probably-markdown? : string -> boolean   MarkDownProcessor.isProbablyMarkdown(text, true): a
;; text of several lines, or one with a list item, a heading, code, a link or emphasis
(define (probably-markdown? s)
  (or (string-contains? s "\n")
      (for/or ([l (in-list (regexp-split #rx"\r?\n" s))])
        (or (string-prefix? l "* ") (string-prefix? l "1. ") (string-prefix? l "    ")
            (regexp-match? #rx"^#{2,6} [^ \t\r\n]" l)
            (string-contains? l "```") (string-contains? l "~~~") (string-contains? l "[[[")
            (has-link? l) (has-text-special? l #\*) (has-text-special? l #\_)))))

;; has-link? : string -> boolean   [text](url), or an autolink <scheme:…>
(define (has-link? s)
  (or (let loop ([i 0] [left -1] [mid -1])
        (and (< i (string-length s))
             (let ([c (string-ref s i)])
               (cond
                 [(char=? c #\[) (loop (add1 i) i -1)]
                 [(and (> left -1) (< i (sub1 (string-length s))) (char=? c #\]) (char=? (string-ref s (add1 i)) #\())
                  (loop (add1 i) left i)]
                 [(and (> left -1) (char=? c #\])) (loop (add1 i) -1 mid)]
                 [(and (> left -1) (> mid -1) (char=? c #\))) #t]
                 [(or (and (> mid -1) (char=? c #\[)) (char=? c #\]) (and (char=? c #\() (> i (add1 mid))))
                  (loop (add1 i) -1 -1)]
                 [else (loop (add1 i) left mid)]))))
      (regexp-match? #px"<[a-z]+:\\S+>" s)))

;; has-text-special? : string char -> boolean   the character opening and closing emphasis
(define (has-text-special? s ch)
  (define (punct? c) (memv c '(#\. #\, #\! #\?)))
  (define n (string-length s))
  (let loop ([i 0] [second? #f])
    (and (< i n)
         (let ([prev (if (zero? i) #\space (string-ref s (sub1 i)))]
               [next (if (< i (sub1 n)) (string-ref s (add1 i)) #\space)])
           (cond
             [(not (char=? (string-ref s i) ch)) (loop (add1 i) second?)]
             [second? (or (and (char-whitespace? next) (or (punct? prev) (char-alphabetic? prev) (char-numeric? prev)))
                          (loop (add1 i) #f))]
             [else (loop (add1 i) (and (char-whitespace? prev) (or (punct? next) (char-alphabetic? next) (char-numeric? next)) #t))])))))

;; markdown-definitions? : CodeSystem -> boolean   hasMarkdownInDefinitions: the code system says so
;; (codesystem-use-markdown), else one of its definitions is probably Markdown
;; (asked for each row of an expansion: answered once a code system)
(define markdown-memo (make-weak-hasheq))
(define (markdown-definitions? cs)
  (hash-ref! markdown-memo cs
             (lambda ()
               (define stated (extension-values cs ext:codesystem-use-markdown))
               (if (pair? stated)
                   (eq? #t (car stated))
                   (let walk ([cs (lst cs 'concept)])
                     (for/or ([c (in-list cs)])
                       (or (let ([d (str c 'definition)]) (and d (probably-markdown? d))) (walk (lst c 'concept)))))))))

;; relative-urls : string string|#f -> string   processRelativeUrls: a link `](url)` that is not
;; absolute (and does not climb with ..) made relative to the page the text belongs to
(define (relative-urls md path)
  (cond
    [(not (and path (regexp-match? #rx"^[a-zA-Z][a-zA-Z0-9+.-]*:" path))) md]
    [else
     (define base (let ([i (for/last ([c (in-string path)] [k (in-naturals)] #:when (char=? c #\/)) k)])
                    (if i (substring path 0 (add1 i)) (string-append path "/"))))
     (regexp-replace* #rx"\\]\\(([^)]*)\\)" md
                      (λ (all url)
                        (if (or (regexp-match? #rx"^[a-zA-Z][a-zA-Z0-9+.-]*:" url) (string-prefix? url ".."))
                            all
                            (string-append "](" base url ")"))))]))

;; markdown-cell : string string|#f -> (listof Node)   addMarkdown: CommonMark's HTML read back in a
;; div, its relative links resolved against the page given
(define (markdown-cell md [path #f])
  (define html (or (commonmark->html (relative-urls md path)) ""))
  (list (el "div" '() (or (parse-xhtml-fragment html) (list (txt html))))))

;; contents : Contains|Expansion -> (listof Contains)
(define (contents c) (lst c 'contains))

;; count-expansion : (listof Contains) -> integer   every code, at any depth
(define (count-expansion cs) (for/sum ([c (in-list cs)]) (+ (if (str c 'code) 1 0) (count-expansion (contents c)))))

;; any-contains? : (Contains -> boolean) (listof Contains) -> boolean   at any depth
(define (any-contains? p cs) (for/or ([c (in-list cs)]) (or (p c) (any-contains? p (contents c)))))

;; translations : Contains -> (listof (cons lang text))   the translation extensions on its display
(define (translations c)
  (for*/list ([e (in-list (lst (hash-ref c '_display (hasheq)) 'extension))]
              #:when (equal? (str e 'url) (extension-definition-url ext:translation))
              [lang (in-value (for/first ([p (in-list (lst e 'extension))] #:when (equal? (str p 'url) "lang")) (str p 'valueCode)))]
              [content (in-value (for/first ([p (in-list (lst e 'extension))] #:when (equal? (str p 'url) "content")) (str p 'valueString)))]
              #:when lang)
    (cons lang content)))

;; languages-seen : ValueSet (listof Contains) -> (listof string)   scanForDesignations: the
;; languages of the translations and designations, in the order met (a translation in the value
;; set's own language is not another one)
(define (languages-seen vs cs)
  (define (base-lang? l) (or (and (member l '("en" "en-US")) (member (str vs 'language) (list #f "en" "en-US")) #t)
                             (equal? l (str vs 'language))))
  (let walk ([cs cs] [acc '()])
    (for/fold ([acc acc]) ([c (in-list cs)])
      (define a1 (for/fold ([a acc]) ([t (in-list (translations c))])
                   (if (or (member (car t) a) (base-lang? (car t))) a (append a (list (car t))))))
      (define a2 (for/fold ([a a1]) ([d (in-list (lst c 'designation))])
                   (define l (str d 'language))
                   (if (and l (not (equal? l "")) (not (member l a))) (append a (list l)) a)))
      (walk (contents c) a2))))

;; describe-vs-lang : Definitions string string|#f -> string   describeVSLang: "Other Display
;; (English)" for another display in the page's language, else "Display (…)", from the languages
;; value set of the context
(define (describe-vs-lang defs lang displang)
  (define d (defs "http://hl7.org/fhir/ValueSet/languages"))
  (define concepts (if d (lst (car (append (lst (hash-ref (def-resource d) 'compose (hasheq)) 'include) (list (hasheq)))) 'concept) '()))
  (define (base l) (car (string-split l "-" #:trim? #f)))
  (define l (or (for/first ([c (in-list concepts)] #:when (equal? (str c 'code) lang)) c)
                (for/first ([c (in-list concepts)] #:when (equal? (str c 'code) (base lang))) c)
                (for/first ([c (in-list concepts)] #:when (string-prefix? (or (str c 'code) "") (string-append (base lang) "-"))) c)))
  (define (langs-match? a b) (or (equal? a b) (and a b (equal? (base a) (base b)))))
  (cond
    [(equal? lang "fr-CA") "French (Canadian)"]
    [l (define native (for/last ([dd (in-list (lst l 'designation))] #:when (equal? (str dd 'language) (base lang))) (str dd 'value)))
       (phrase (if (langs-match? (base lang) displang) "VALUE_SET_OTHER_DISPLAY" "TX_DISPLAY_LANG") (or native (str l 'display) ""))]
    [else lang]))

;; coding-json, coding-xml : Contains string|#f -> string   what the copy buttons copy
(define (json-escape s) (regexp-replace* #rx"[\"\\\\]" s "\\\\&"))
(define (xml-escape s) (regexp-replace* #rx"\"" (regexp-replace* #rx">" (regexp-replace* #rx"<" (regexp-replace* #rx"&" s "\\&amp;") "\\&lt;") "\\&gt;") "\\&quot;"))
(define (coding-json c version)
  (define v (or (str c 'version) version))
  (string-append "{\"system\": \"" (json-escape (or (str c 'system) "")) "\""
                 (if v (string-append ", \"version\": \"" (json-escape v) "\"") "")
                 (if (str c 'code) (string-append ", \"code\": \"" (json-escape (str c 'code)) "\"") "")
                 (if (str c 'display) (string-append ", \"display\": \"" (json-escape (str c 'display)) "\"") "")
                 "}"))
(define (coding-xml c version)
  (define v (or (str c 'version) version))
  (string-append "<coding><system value=\"" (xml-escape (or (str c 'system) "")) "\"/>"
                 (if v (string-append "<version value=\"" (xml-escape v) "\"/>") "")
                 (if (str c 'code) (string-append "<code value=\"" (xml-escape (str c 'code)) "\"/>") "")
                 (if (str c 'display) (string-append "<display value=\"" (xml-escape (str c 'display)) "\"/>") "")
                 "</coding>"))

;; system-version : Expansion string -> string|#f   getVersionForSystem: the version a parameter
;; names for the system
(define (system-version expansion system)
  (for/or ([p (in-list (lst expansion 'parameter))])
    (define t (parameter-text p))
    (and t (string-prefix? t (string-append system "|")) (substring t (add1 (string-length system))))))

;; oid-of : Found|#f string -> string   getOid: the code system's OID, else its url
(define (oid-of cs system)
  (or (and cs (for/or ([i (in-list (let ([v (hash-ref (found-resource cs) 'identifier '())]) (if (list? v) v (list v))))])
                (define v (str i 'value))
                (and v (string-prefix? v "urn:oid:") (substring v 8))))
      system))

;; expansion-table : ValueSet Definitions Fetched code-display boolean -> (listof Node)
(define (expansion-rows vs defs fetched oids?)
  (define expansion (hash-ref vs 'expansion))
  (define top (contents expansion))
  (define cs-of (let ([memo (make-hash)]) (λ (system) (hash-ref! memo system (λ () (and system (code-system defs fetched system)))))))
  (define do-level? (for/or ([c (in-list top)]) (pair? (contents c))))
  (define do-inactive? (any-contains? (λ (c) (hash-has-key? c 'inactive)) top))
  (define (definition-of c)
    (define cs (cs-of (str c 'system)))
    (define cc (and cs (concept-of (lst (found-resource cs) 'concept) (or (str c 'code) ""))))
    (and cc (str cc 'definition)))
  (define do-definition? (any-contains? (λ (c) (and (definition-of c) #t)) top))
  (define do-version? (any-contains? (λ (c) (and (str c 'version) #t)) top))
  (define displang (or (str vs 'language)
                       (for/first ([p (in-list (lst expansion 'parameter))] #:when (equal? (str p 'name) "displayLanguage")) (parameter-text p))))
  (define langs (languages-seen vs top))
  ;; scanForProperties: the properties the expansion declares (a code and a uri) that a code has
  (define properties
    (sort (for/list ([pp (in-list (lst expansion 'property))]
                     #:when (and (str pp 'code) (str pp 'uri)
                                 (any-contains? (λ (c) (for/or ([cp (in-list (lst c 'property))]) (equal? (str cp 'code) (str pp 'code)))) top)))
            (cons (str pp 'code) (str pp 'uri)))
          string<? #:key car))
  (define (property-of c code)
    (for/first ([cp (in-list (lst c 'property))] #:when (equal? (str cp 'code) code)) (parameter-text cp)))
  (define do-designations? (and (not do-definition?) (< (+ (length langs) (length properties)) 5)))
  (define (head-cell s) (el "td" '() (list (el "b" '() (list (txt s))))))
  (define head
    (el "tr" '()
        (append
         (if do-level? (list (head-cell (phrase "VALUE_SET_LEVEL"))) '())
         (list (head-cell (phrase "VALUE_SET_SYSTEM")))
         (if do-version? (list (head-cell (phrase "GENERAL_VER"))) '())
         (list (el "td" '(("style" . "white-space:nowrap")) (list (el "b" '() (list (txt (phrase "GENERAL_CODE"))))))
               (head-cell (if displang (phrase "TX_DISPLAY_LANG" displang) (phrase "TX_DISPLAY"))))
         (if do-inactive? (list (head-cell (phrase "VALUE_SET_INACTIVE"))) '())
         (if do-definition? (list (head-cell (phrase "GENERAL_DEFINITION"))) '())
         (for/list ([p (in-list properties)])
           (el "td" '() (list (el "b" '() (list (el "a" (list (cons "href" (cdr p))) (list (txt (car p)))))))))
         (if do-designations? (for/list ([l (in-list langs)]) (head-cell (describe-vs-lang defs l displang))) '())
         (list (head-cell (phrase "CANON_REND_JSON")) (head-cell (phrase "GENERAL_XML"))))))
  (define (row c i)
    (define system (or (str c 'system) ""))
    (define code (or (str c 'code) ""))
    (define cs (cs-of (str c 'system)))
    (define version (system-version expansion system))
    (define first-cell-lead (list (el "a" (list (cons "name" (string-append "x-" (anchor-name system code)))) (list (txt " ")))))
    (define system-cell (if oids? (txt (oid-of cs system)) (el "code" '() (list (txt system)))))
    (define cells
      (append
       (if do-level?
           (list (el "td" '() (append first-cell-lead (list (txt (number->string i))))) (el "td" '() (list system-cell)))
           (list (el "td" '() (append first-cell-lead (list system-cell)))))
       (if do-version? (list (el "td" '() (list (txt (or (str c 'version) ""))))) '())
       (list (el "td" '(("style" . "white-space:nowrap"))
                 (cons (txt (make-string (* 2 i) #\u00A0))
                       (if (eq? #t (hash-ref c 'abstract #f))
                           (list (el "i" (list (cons "title" (phrase "VS_ABSTRACT_CODE_HINT"))) (list (txt code))))
                           (code-cell cs system (str c 'version) code))))
             (el "td" '() (if (str c 'display) (list (txt (str c 'display))) '())))
       (if do-inactive? (list (el "td" '() (if (eq? #t (hash-ref c 'inactive #f)) (list (txt (phrase "VALUE_SET_INACT"))) '()))) '())
       (if do-definition?
           (list (el "td" '() (let ([d (definition-of c)])
                                (cond [(not d) '()]
                                      [(markdown-definitions? (found-resource cs)) (markdown-cell d (found-web cs))]
                                      [else (list (txt d))]))))
           '())
       (for/list ([p (in-list properties)])
         (el "td" '() (let ([v (property-of c (car p))]) (if (and v (not (equal? v ""))) (list (txt v)) '()))))
       (if do-designations?
           (for/list ([l (in-list langs)])
             (define d (or (for/last ([t (in-list (translations c))] #:when (equal? (car t) l)) (cdr t))
                           (for/last ([dd (in-list (lst c 'designation))] #:when (equal? (str dd 'language) l)) (str dd 'value))))
             (el "td" '() (list (if d (txt d) (empty-text)))))
           '())
       (list (el "td" '() (list (copy-button (coding-json c version) (phrase "STRUC_DEF_COPY_CODING"))))
             (el "td" '() (list (copy-button (coding-xml c version) (phrase "STRUC_DEF_COPY_CODING")))))))
    (cons (el "tr" '() cells) (append* (for/list ([cc (in-list (contents c))]) (row cc (add1 i))))))
  (el "table" '(("class" . "codes") ("data-fhir" . "generated"))
      (cons head (append* (for/list ([c (in-list top)]) (row c 1))))))

;; expansion-count : ValueSet -> (listof Node)   how many codes, or that only some are shown
(define maroon-style "border: maroon 1px solid; background-color: #FFCCCC; font-weight: bold; padding: 8px")
(define (expansion-count vs fragment?)
  (define expansion (hash-ref vs 'expansion))
  (define (ext? url) (for/or ([e (in-list (lst expansion 'extension))]) (equal? (str e 'url) url)))
  (define count (count-expansion (contents expansion)))
  (define total (let ([t (hash-ref expansion 'total #f)]) (and (exact-integer? t) t)))
  (cond
    [(ext? (extension-definition-url ext:valueset-toocostly))
     (list (el "p" (list (cons "style" maroon-style))
               (list (txt (if (null? (contents expansion)) (phrase "VALUE_SET_TOO_COSTLY") (phrase "VALUE_SET_CODE_SELEC" count))))))]
    [(and total (not (= count total)))
     (list (el "p" (list (cons "style" maroon-style)) (list (txt (phrase (if fragment? "VALUE_SET_HAS_AT_LEAST" "VALUE_SET_HAS") total count)))))]
    [total (list (el "p" '() (list (txt (phrase (if fragment? "VALUE_SET_CONTAINS_AT_LEAST" "VALUE_SET_CONTAINS") total)))))]
    [(= count 1000) (list (el "p" (list (cons "style" maroon-style)) (list (txt (phrase "VALUE_SET_SEL")))))]
    [else (list (el "p" '() (list (txt (phrase "VALUE_SET_NUMBER_CONCEPTS" count)))))]))

;; content-mode-notices : Expansion Definitions Fetched -> (values (listof Node) boolean)
;; generateContentModeNotices: the example and fragment code systems the expansion was made from
(define (content-mode-notices expansion defs fetched)
  (define (notice mode text)
    (define vs (for*/list ([p (in-list (lst expansion 'parameter))]
                           #:when (equal? (str p 'name) mode)
                           [t (in-value (parameter-text p))] #:when t
                           [parts (in-value (string-split t "|" #:trim? #f))]
                           #:when (and (= (length parts) 2) (not (equal? (car parts) ""))))
                 parts))
    (cond
      [(null? vs) '()]
      [(= (length vs) 1)
       (list (el "p" '(("style" . "border: black 1px dotted; background-color: #ffcccc; padding: 8px; margin-bottom: 8px"))
                 (cons (txt (string-append text " ")) (exp-ref defs fetched (string-append mode "|" (car (car vs))) (cadr (car vs))))))]
      [else (list (el "div" (list (cons "style" notice-style))
                      (list (el "p" '() (list (txt (string-append text "s: "))))
                            (el "ul" '() (for/list ([p (in-list vs)]) (el "li" '() (exp-ref defs fetched (string-append mode "|" (car p)) (cadr p))))))))]))
  ;; a parameter named by the content mode of the code systems it lists
  (define fragments (notice (code:codesystem-content-mode "fragment") (phrase "VALUE_SET_EXP_FRAG")))
  (values (append (notice (code:codesystem-content-mode "example") (phrase "VALUE_SET_EXP")) fragments) (pair? fragments)))

;; valueset-expansion : ValueSet Source Definitions #:fetched #:oids? -> el   the expansion
;; fragment's div: a value set as expanded, rendered as the IG Publisher renders its expansion
(define (valueset-expansion vs source defs #:fetched [fetched (λ (u) #f)] #:oids? [oids? #f])
  (define expansion (hash-ref vs 'expansion (hasheq)))
  (define vs* (hash-set vs 'expansion expansion))
  (define-values (mode-notices fragment?) (content-mode-notices expansion defs fetched))
  (el "div" (if oids? '(("data-fhir" . "generated")) '(("xmlns" . "http://www.w3.org/1999/xhtml") ("data-fhir" . "generated")))
      ;; for an end user the header holds no anchors and no technical box
      (append (list (el "p" '(("class" . "res-header-id")) '()))
              mode-notices
              (version-notice expansion source defs fetched)
              (expansion-issues vs*)
              (expansion-count vs* fragment?)
              (list (expansion-rows vs* defs fetched oids?)))))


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
  ;; the status a written narrative carries: `extensions` once a listed code has a definition
  (define listed (hasheq 'resourceType "ValueSet" 'compose (hasheq 'include (list (hasheq 'system "http://s" 'concept (list (hasheq 'code "a")))))))
  (check-equal? (narrative-status listed (λ (u) #f)) "generated")
  (check-equal? (narrative-status (hash-set listed 'compose
                                            (hasheq 'include (list (hasheq 'system "http://s" 'concept
                                                                           (list (hasheq 'code "a" 'extension
                                                                                         (list (hasheq 'url (extension-definition-url ext-concept-definition) 'valueString "A"))))))))
                                  (λ (u) #f))
                "extensions")
  (check-equal? (narrative-status vs (λ (u) #f)) "generated" "a filter says nothing more")
  (check-equal? (nmtokenize "a b/c") "a.b.c")
  (check-equal? (code-cell (found (hasheq 'content "complete" 'id "c") "p.html" "p.html" #t) "s" #f "x")
                (list (el "a" '(("href" . "p.html#c-x")) (list (txt "x"))))
                "a code of a code system at hand that holds its codes links to its definition")
  (check-equal? (code-cell #f loinc #f "1-2") (list (el "a" '(("href" . "https://loinc.org/1-2/")) (list (txt "1-2")))))
  ;; the expansion
  (check-equal? (anchor-name "http://s" "a b") "http://s-a|20b")
  (check-true (probably-markdown? "use [Provenance](provenance.html) here"))
  (check-true (probably-markdown? "two\nlines"))
  (check-false (probably-markdown? "plain text, no marks"))
  (check-equal? (relative-urls "see [P](provenance.html) and [Q](http://q)" "http://hl7.org/fhir/R4/cs.html")
                "see [P](http://hl7.org/fhir/R4/provenance.html) and [Q](http://q)")
  (check-equal? (sct-date "20260701") "01-Jul 2026")
  (define ex (hasheq 'resourceType "ValueSet" 'url "http://x/vs"
                     'expansion (hasheq 'total 2 'parameter (list (hasheq 'name "displayLanguage" 'valueCode "en")
                                                                  (hasheq 'name "used-codesystem" 'valueUri "http://loinc.org|2.83"))
                                        'contains (list (hasheq 'system loinc 'code "1-2" 'display "One"
                                                                'contains (list (hasheq 'system loinc 'code "3-4" 'display "Two")))))))
  (define html (compose-xhtml (valueset-expansion ex "tx.example" (λ (u) #f)) #:xml? #t))
  (check-true (string-contains? html "Expansion from tx.example based on Loinc v2.83"))
  (check-true (string-contains? html "<p>This value set contains 2 concepts</p>"))
  (check-true (string-contains? html "<td><b>Level</b></td>") "nested codes are shown with their level")
  (check-true (string-contains? html "<a name=\"x-http://loinc.org-3-4\"> </a>2</td>"))
  (check-true (string-contains? html "&quot;version&quot;: &quot;2.83&quot;") "a coding copied with the version the expansion used")
  (check-false (string-contains? (compose-xhtml (valueset-expansion ex #f (λ (u) #f) #:oids? #t) #:xml? #t) "xmlns")))
