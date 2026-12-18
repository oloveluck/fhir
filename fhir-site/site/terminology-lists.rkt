#lang racket/base
;;; fhir-site/site/terminology-lists — the guide's lists of value sets and code systems, as the IG
;;; Publisher writes them (PublisherGenerator.generateSummaryOutputsBefore, saveVSList, saveCSList;
;;; CrossViewRenderer.buildDefined…List, buildUsed…List, renderVSList, renderCSList, describeSource).
;;;
;;; Six lists, each written three ways: a fragment (a table, `<name>.xhtml` and one a language), and
;;; beside the site `<name>.json` and `<name>.csv`:
;;;   valueset-list            the guide's own value sets
;;;   valueset-ref-list        those and every value set the guide's definitions bind (differentials)
;;;   valueset-ref-all-list    the same over snapshots, and the value sets those import
;;;   codesystem-list          the guide's own code systems
;;;   codesystem-ref-list      every code system a value set of the first reference list includes
;;;   codesystem-ref-all-list  the same of the second
;;; Each list is in canonical order. A referenced value set or code system names the resources that
;;; refer to it ("uses"); those are gathered as the publisher gathers them, onto the same objects, so
;;; that the second list of each kind names what the first found as well.
;;;
;;; Data definitions:
;;;   A Term is (term resource page package mine?): a value set or code system as the build holds it,
;;;     its page (relative: the guide's own; absolute: a package's or the terminology server's), the
;;;     package it came from (#f: none) and whether it is the guide's own.
;;;   A Use is (use page present ref): a resource that refers to a term, by its page, how it is named
;;;     and its "Type/id".
;;;   Uses is a hash from a term's key ("url|version") to the Uses gathered for it, in the order found.
;;;
;;; What cannot be the publisher's byte for byte: a term's uses are a Java HashSet of resources,
;;; iterated in identity-hash order, which changes from run to run. Here they come in the order
;;; found (the guide's resources in its file order), so a list with uses holds the publisher's
;;; content in another order.

(require racket/contract racket/list racket/string racket/match
         (only-in fhir/kernel/extension-definition extensions-of part-value)
         (only-in fhir/igtools/extensions ext:additional-binding)
         (only-in fhir/site/data java-json published-fmm published-ss)
         (only-in fhir/site/xhtml el txt compose-xhtml hash-map-order))

(provide (struct-out term)
         (contract-out
          [terminology-lists (-> #:resources (listof hash?)
                                 #:own (-> hash? hash?)
                                 #:page (-> hash? string?)
                                 #:snapshot (-> hash? (listof hash?))
                                 #:value-set (-> string? (or/c term? #f))
                                 #:code-system (-> string? (or/c term? #f))
                                 #:version (or/c string? #f)
                                 #:languages (listof string?)
                                 (listof (cons/c string? string?)))]
          [describe-source (-> string? (-> string? (or/c term? #f)) string?)]
          [csv-escape (-> (or/c string? #f) string?)]))

(struct term (resource page package mine?) #:transparent)
(struct use (page present ref) #:transparent)

;; use-of : Resource string -> Use
(define (use-of r page) (use page (present r) (format "~a/~a" (hash-ref r 'resourceType "") (hash-ref r 'id ""))))

(define (str r k) (let ([v (hash-ref r k #f)]) (and (string? v) v)))
(define (lst r k) (let ([v (hash-ref r k '())]) (if (list? v) v '())))

;; key : Resource -> string   a term's identity (the publisher's: the one object a url and version name)
(define (key r) (format "~a|~a" (or (str r 'url) "") (or (str r 'version) "")))

;; present : Resource -> string   CanonicalResource.present: its title, else its name, else its type/id
(define (present r)
  (or (let ([t (str r 'title)]) (and t (not (string=? t "")) t))
      (let ([n (str r 'name)]) (and n (not (string=? n "")) n))
      (format "~a/~a" (hash-ref r 'resourceType "") (hash-ref r 'id ""))))

;; ---------------------------------------------------------------------------------------------
;; where a code system comes from

;; describe-source : string (url -> Term|#f) -> string   CrossViewRenderer.describeSource: the guide's
;; own, a terminology named by the publisher's table, else the package that holds it
(define (describe-source uri code-system)
  (define cs (code-system uri))
  (cond
    [(and cs (not (absolute-url? (term-page cs)))) "Internal"]
    [(equal? uri "http://snomed.info/sct") "SCT"]
    [(equal? uri "http://loinc.org") "LOINC"]
    [(equal? uri "http://dicom.nema.org/resources/ontology/DCM") "DICOM"]
    [(equal? uri "http://unitsofmeasure.org") "UCUM"]
    [(equal? uri "http://www.nlm.nih.gov/research/umls/rxnorm") "RxNorm"]
    [(string-prefix? uri "http://terminology.hl7.org/CodeSystem/v3-") "THO (V3)"]
    [(string-prefix? uri "http://terminology.hl7.org/CodeSystem/v2-") "THO (V2)"]
    [(string-prefix? uri "http://terminology.hl7.org") "THO"]
    [(and cs (term-package cs)) (term-package cs)]
    [(string-prefix? uri "http://hl7.org/fhir") "FHIR"]
    [else "Other"]))

;; absolute-url? : string|#f -> boolean   Utilities.isAbsoluteUrl
(define (absolute-url? s) (and (string? s) (regexp-match? #rx"^[a-zA-Z][a-zA-Z0-9+.-]*:" s) #t))

;; ---------------------------------------------------------------------------------------------
;; the terms a guide refers to

;; includes : ValueSet -> (listof json)   its compose's includes
(define (includes vs) (let ([c (hash-ref vs 'compose #f)]) (if (hash? c) (lst c 'include) '())))

;; contained-all : Resource -> (listof Resource)   it and every resource inside it, depth first
(define (with-contained r)
  (cons r (append* (for/list ([c (in-list (lst r 'contained))] #:when (hash? c)) (with-contained c)))))

;; value-set-refs : Resource (StructureDefinition -> (listof Element)) boolean -> (listof url)
;; the value sets a resource names, in the order the publisher looks (findValueSetReferences)
(define (value-set-refs r snapshot all?)
  (define (binding-refs elements)
    (for*/list ([e (in-list elements)]
                [b (in-value (hash-ref e 'binding #f))] #:when (hash? b)
                [u (in-list (cons (str b 'valueSet) (additional-value-sets b)))]
                #:when u)
      u))
  (match (hash-ref r 'resourceType #f)
    ["StructureDefinition"
     (binding-refs (if all? (snapshot r) (lst (hash-ref r 'differential (hasheq)) 'element)))]
    ["Questionnaire"
     (let walk ([items (lst r 'item)])
       (append* (for/list ([i (in-list items)])
                  (append (let ([u (str i 'answerValueSet)]) (if u (list u) '())) (walk (lst i 'item))))))]
    ["ValueSet" (for*/list ([inc (in-list (includes r))] [u (in-list (lst inc 'valueSet))] #:when (string? u)) u)]
    ["ConceptMap" (filter values (list (or (str r 'sourceUri) (str r 'sourceCanonical) (str r 'sourceScopeUri) (str r 'sourceScopeCanonical))
                                       (or (str r 'targetUri) (str r 'targetCanonical) (str r 'targetScopeUri) (str r 'targetScopeCanonical))))]
    ["OperationDefinition"
     (for*/list ([p (in-list (lst r 'parameter))] [b (in-value (hash-ref p 'binding #f))] #:when (hash? b)
                 [u (in-value (str b 'valueSet))] #:when u)
       u)]
    [_ '()]))

;; additional-value-sets : Binding -> (listof url)   the value sets of its additional bindings
;; (an R5 binding's `additional`; an R4 binding states them as additional-binding extensions, which
;; the version converter reads into it. The maximum and minimum value set extensions stay extensions:
;; the publisher lists none of them)
(define (additional-value-sets b)
  (filter string?
          (append (for/list ([a (in-list (lst b 'additional))]) (str a 'valueSet))
                  (for/list ([x (in-list (extensions-of b ext:additional-binding))])
                    (part-value x ext:additional-binding "valueSet")))))

;; Found is (found terms uses): the terms in the order found (each once) and the uses gathered
(struct found (terms uses))

;; note-use : Uses string Use -> Uses   a use added to a term's (each once)
(define (note-use uses k u)
  (hash-update uses k (lambda (l) (if (member u l) l (append l (list u)))) '()))

;; used-value-sets : (listof Resource) Uses … boolean -> Found   buildUsedValueSetList, onto the uses
;; gathered so far
(define (used-value-sets resources uses0 #:own own #:page page #:snapshot snapshot #:value-set value-set #:all? all?)
  (for*/fold ([f (found '() uses0)]) ([top (in-list resources)] [r (in-list (with-contained top))])
    (define source (use-of r (page top)))
    (define (add f t) (if (memf (lambda (x) (equal? (key (term-resource x)) (key (term-resource t)))) (found-terms f))
                          f (found (append (found-terms f) (list t)) (found-uses f))))
    (define f* (if (equal? (hash-ref r 'resourceType #f) "ValueSet")
                   (add f (term (own r) (page r) #f #t))
                   f))
    (for/fold ([f f*]) ([u (in-list (value-set-refs r snapshot all?))])
      (define t (value-set u))
      (if t (let ([f (add f t)]) (found (found-terms f) (note-use (found-uses f) (key (term-resource t)) source))) f))))

;; used-code-systems : (listof Resource) Uses … boolean -> Found   buildUsedCodeSystemList: the code
;; systems the value sets each resource names include (the value set itself for a ValueSet)
(define (used-code-systems resources uses0 #:page page #:snapshot snapshot #:value-set value-set
                           #:code-system code-system #:all? all?)
  ;; a value set's page: the guide's own here, else where the context holds it
  (define (value-set-page vs)
    (let ([t (and (str vs 'url) (value-set (str vs 'url)))]) (if t (term-page t) (page vs))))
  (for*/fold ([f (found '() uses0)]) ([top (in-list resources)] [r (in-list (with-contained top))])
    (define source (use-of r (page top)))
    (define value-sets
      (match (hash-ref r 'resourceType #f)
        ["ValueSet" (list r)]
        [_ (filter values (for/list ([u (in-list (value-set-refs r snapshot all?))]
                                     #:unless (equal? (hash-ref r 'resourceType #f) "ValueSet"))
                            (let ([t (value-set u)]) (and t (term-resource t)))))]))
    ;; each system with the resource that names it: a value set its includes, a concept map its groups
    (define systems
      (append (for*/list ([vs (in-list value-sets)] [inc (in-list (includes vs))] [s (in-value (str inc 'system))] #:when s)
                (cons s (use-of vs (value-set-page vs))))
              (if (equal? (hash-ref r 'resourceType #f) "ConceptMap")
                  (for*/list ([g (in-list (lst r 'group))] [s (in-list (list (str g 'source) (str g 'target)))] #:when s)
                    (cons s source))
                  '())))
    (for/fold ([f f]) ([sys (in-list systems)])
      (define s (car sys))
      (define t (code-system s))
      (cond
        [(not t) f]
        [else
         (define k (key (term-resource t)))
         (define terms (if (memf (lambda (x) (equal? (key (term-resource x)) k)) (found-terms f))
                           (found-terms f) (append (found-terms f) (list t))))
         (found terms (note-use (found-uses f) k (cdr sys)))]))))

;; ---------------------------------------------------------------------------------------------
;; the lists

;; by-url : (listof Term) -> (listof Term)   CanonicalResourceSortByUrl (stable)
(define (by-url ts) (sort ts string<? #:key (lambda (t) (or (str (term-resource t) 'url) ""))))

;; java-hash-set : (listof string) -> (listof string)   the strings, each once, as a HashSet iterates them
(define (java-hash-set strings)
  (map car (hash-map-order (for/list ([s (in-list (remove-duplicates strings))]) (cons s #t)))))

;; oids : Resource -> (listof string)   TerminologyUtilities.listOids
(define (oids r)
  (java-hash-set
   (append (let ([u (str r 'url)]) (if (and u (string-prefix? u "urn:oid:")) (list (substring u 8)) '()))
           (for*/list ([i (in-list (lst r 'identifier))] [v (in-value (str i 'value))]
                       #:when (and v (string-prefix? v "urn:oid:")))
             (substring v 8)))))

;; systems : ValueSet (url -> Term|#f) -> (listof string)   PublisherGenerator.listVSSystems
(define (systems vs value-set)
  (java-hash-set
   (let loop ([vs vs] [seen '()])
     (append* (for/list ([inc (in-list (includes vs))])
                (append (append* (for*/list ([u (in-list (lst inc 'valueSet))] [t (in-value (and (string? u) (value-set u)))]
                                             #:when (and t (not (member (key (term-resource t)) seen))))
                                   (loop (term-resource t) (cons (key (term-resource t)) seen))))
                        (let ([s (str inc 'system)]) (if s (list s) '()))))))))

;; status-cell : Resource -> el   the status, with the standards status and maturity a definition carries
(define (status-cell r #:experimental-sep sep)
  (define ss (published-ss r))
  (define fmm (published-fmm r))
  (el "td" (if ss (list (cons "class" (format "~a-flag" ss))) '())
      (append (list (txt (or (str r 'status) "null")))
              (if ss (list (txt " / ") (txt ss)) '())
              (if fmm (list (txt " / ") (txt (format "FMM~a" fmm))) '())
              (if (eq? (hash-ref r 'experimental #f) #t) (list (txt sep) (txt "experimental")) '()))))

;; references-cell : (listof Use) -> el
(define (references-cell us)
  (el "td" '()
      (cond [(null? us) '()]
            [(< (length us) 10)
             (add-between (for/list ([u (in-list us)]) (el "a" (list (cons "href" (use-page u))) (list (txt (use-present u)))))
                          (txt ", "))]
            [else (list (txt (format "~a references" (length us))))])))

(define (name-title-cell r)
  (el "td" '() (append (if (str r 'name) (list (txt (str r 'name))) '())
                       (list (el "br" '() '()))
                       (if (str r 'title) (list (txt (str r 'title))) '()))))

;; vs-table : (listof Term) boolean boolean Uses source -> string   renderVSList
(define (vs-table ts versions? used? uses source)
  (define head
    (el "tr" '() (for/list ([h (in-list (append '("URL") (if versions? '("Version") '())
                                                '("Name / Title" "Status" "Flags" "Source")
                                                (if used? '("References") '())))])
                   (el "th" '() (list (txt h))))))
  (define rows
    (for/list ([t (in-list ts)])
      (define r (term-resource t))
      (define c (hash-ref r 'compose (hasheq)))
      (define incs (includes r))
      (define (any? p) (for/or ([i (in-list incs)]) (p i)))
      (define with-system (filter (lambda (i) (str i 'system)) incs))
      (define flags
        (append (if (str c 'lockedDate) (list (txt "Locked-Date") (txt " ")) '())
                (if (eq? (hash-ref c 'inactive #f) #t) (list (txt "Inactive") (txt " ")) '())
                (for/list ([f (in-list (list (cons (for/or ([i (in-list with-system)]) (and (null? (lst i 'concept)) (null? (lst i 'filter)))) '("All Code System" . "A "))
                                             (cons (for/or ([i (in-list with-system)]) (and (null? (lst i 'concept)) (pair? (lst i 'filter)))) '("Intensional" . "I "))
                                             (cons (for/or ([i (in-list with-system)]) (pair? (lst i 'concept))) '("Extensional" . "E "))
                                             (cons (any? (lambda (i) (pair? (lst i 'valueSet)))) '("Imports Valueset(s)" . "V "))))]
                           #:when (car f))
                  (el "span" (list (cons "title" (cadr f))) (list (txt (cddr f)))))))
      (el "tr" '()
          (append
           (list (el "td" '() (list (el "a" (list (cons "href" (term-page t))) (list (txt (or (str r 'url) "")))))))
           (if versions? (list (el "td" '() (if (str r 'version) (list (txt (str r 'version))) '()))) '())
           (list (name-title-cell r)
                 (status-cell r #:experimental-sep ":")
                 (el "td" '() flags)
                 (el "td" '() (add-between (map txt (sort (remove-duplicates (map source (map (lambda (i) (str i 'system)) with-system))) string<?))
                                           (txt ", "))))
           (if used? (list (references-cell (hash-ref uses (key r) '()))) '())))))
  (compose-xhtml (el "table" (list (cons "class" "grid")) (cons head rows)) #:breaks? #f))

;; count-codes : CodeSystem -> integer   CodeSystemUtilities.countCodes
(define (count-codes cs)
  (let loop ([cs (lst cs 'concept)]) (for/sum ([c (in-list cs)]) (add1 (loop (lst c 'concept))))))

;; cs-table : (listof Term) boolean boolean Uses -> string   renderCSList
(define (cs-table ts versions? used? uses)
  (define head
    (el "tr" '() (for/list ([h (in-list (append '("URL") (if versions? '("Version") '())
                                                '("Name / Title" "Status" "Flags" "Count")
                                                (if used? '("References") '())))])
                   (el "th" '() (list (txt h))))))
  (define rows
    (for/list ([t (in-list ts)])
      (define r (term-resource t))
      (define hierarchy? (for/or ([c (in-list (lst r 'concept))]) (pair? (lst c 'concept))))
      (define flags
        (append (if (str r 'hierarchyMeaning) (list (txt (str r 'hierarchyMeaning)) (txt " ")) '())
                (if hierarchy? '() (list (txt "flat ")))
                (if (eq? (hash-ref r 'compositional #f) #t) (list (txt "compositional") (txt " ")) '())
                (if (eq? (hash-ref r 'versionNeeded #f) #t) (list (txt "version-needed") (txt " ")) '())))
      (el "tr" '()
          (append
           (list (el "td" '() (list (el "a" (list (cons "href" (term-page t))) (list (txt (or (str r 'url) "")))))))
           (if versions? (list (el "td" '() (if (str r 'version) (list (txt (str r 'version))) '()))) '())
           (list (name-title-cell r)
                 (status-cell r #:experimental-sep ": ")
                 (el "td" '() flags)
                 (el "td" '() (append (list (txt (number->string (count-codes r))))
                                      (if (str r 'content) (list (txt " (") (txt (str r 'content)) (txt ")")) '()))))
           (if used? (list (references-cell (hash-ref uses (key r) '()))) '())))))
  (compose-xhtml (el "table" (list (cons "class" "grid")) (cons head rows)) #:breaks? #f))

;; csv-escape : string|#f -> string   Utilities.escapeCSV: a quote doubled, any white space a space
(define (csv-escape s)
  (if (not s) ""
      (list->string (append* (for/list ([c (in-string s)])
                               (cond [(char=? c #\") (list #\" #\")]
                                     [(java-whitespace? c) (list #\space)]
                                     [else (list c)]))))))

;; java-whitespace? : char -> boolean   Utilities.isWhitespace
(define (java-whitespace? c)
  (define n (char->integer c))
  (if (< n 128)
      (or (= n 32) (<= 9 n 13))
      (and (memv n '(133 160 5760 8192 8193 8194 8195 8196 8197 8198 8199 8200 8201 8202 8232 8233 8239 8287 12288)) #t)))

;; pre-processed : string|#f -> string   BaseRenderer.preProcessMarkdown, as far as a list needs it
(define (pre-processed md) (if md (string-trim (string-replace md "||" "\r\n\r\n") #:left? #f) ""))

(define (or-null v) (or v 'null))
(define (quoted-list l) (if (null? l) "" (string-append "\"" (string-join l ",") "\"")))

;; vs-files : string (listof Term) Uses source value-set -> (values json-text csv-text)   saveVSList
(define (vs-files ts uses source value-set)
  (define items
    (for/list ([t (in-list ts)])
      (define r (term-resource t))
      (define sys (systems r value-set))
      (define os (oids r))
      (define us (hash-ref uses (key r) #f))
      (for/fold ([h (hasheq 'url (or-null (str r 'url)) 'version (or-null (str r 'version))
                            'name (or-null (str r 'name)) 'title (or-null (str r 'title))
                            'description (pre-processed (str r 'description)))])
                ([kv (in-list (append (if (str r 'status) (list (cons 'status (str r 'status))) '())
                                      (if (pair? sys) (list (cons 'systems sys)) '())
                                      (if (pair? os) (list (cons 'oids os) (cons 'sources os)) '())
                                      (if us (cons (cons 'uses (hasheq))
                                                   (for/list ([u (in-list us)]) (cons (string->symbol (use-page u)) (use-present u))))
                                          '())))])
        (hash-set h (car kv) (cdr kv)))))
  (define csv
    (string-append*
     "URL,Version,Status,OIDs,Name,Title,Description,Uses,Used,Sources\r\n"
     (for/list ([t (in-list ts)])
       (define r (term-resource t))
       (define us (hash-ref uses (key r) '()))
       (define sources (java-hash-set (map source (filter values (map (lambda (i) (str i 'system)) (includes r))))))
       (string-append (or (str r 'url) "null") "," (or (str r 'version) "null") "," (or (str r 'status) "") ","
                      (quoted-list (oids r)) "," (csv-escape (str r 'name)) "," (csv-escape (str r 'title)) ","
                      "\"" (csv-escape (str r 'description)) "\"" ","
                      (quoted-list (java-hash-set (map use-ref us))) ","
                      (quoted-list sources) "\r\n"))))
  (values (list-json items) csv))

;; cs-files : (listof Term) Uses -> (values json-text csv-text)   saveCSList
(define (cs-files ts uses)
  (define items
    (for/list ([t (in-list ts)])
      (define r (term-resource t))
      (define os (oids r))
      (define us (hash-ref uses (key r) #f))
      (for/fold ([h (hasheq 'url (or-null (str r 'url)) 'version (or-null (str r 'version))
                            'name (or-null (str r 'name)) 'title (or-null (str r 'title))
                            'description (pre-processed (str r 'description)))])
                ([kv (in-list (append (if (str r 'status) (list (cons 'status (str r 'status))) '())
                                      (if (pair? os) (list (cons 'oids os)) '())
                                      (if us (cons (cons 'uses (hasheq))
                                                   (for/list ([u (in-list us)]) (cons (string->symbol (use-page u)) (use-present u))))
                                          '())))])
        (hash-set h (car kv) (cdr kv)))))
  (define csv
    (string-append*
     "URL,Version,Status,OIDs,Name,Title,Description,Used\r\n"
     (for/list ([t (in-list ts)])
       (define r (term-resource t))
       (define us (hash-ref uses (key r) '()))
       (string-append (or (str r 'url) "null") "," (or (str r 'version) "null") "," (or (str r 'status) "") ","
                      (quoted-list (oids r)) "," (csv-escape (str r 'name)) "," (csv-escape (str r 'title)) ","
                      "\"" (csv-escape (str r 'description)) "\"" ","
                      (quoted-list (java-hash-set (map use-ref us))) "\r\n"))))
  (values (list-json items) csv))

;; list-json : (listof json) -> string   `{"codeSystems": [...]}` (the publisher's key, for value sets too)
(define (list-json items)
  (string-append (java-json (hasheq 'codeSystems items)
                            #:order '(url version status name title description systems oids sources uses))
                 ""))

;; fragment-files : string string (listof lang) -> (listof (cons name text))
(define (fragment-files name text languages)
  (define body (string-append "{% raw %}" text "{% endraw %}"))
  (append (for/list ([l (in-list languages)]) (cons (format "~a-~a.xhtml" name l) body))
          (list (cons (format "~a.xhtml" name) body))))

;; terminology-lists : … -> (listof (cons name text))   the six lists' fragments, and beside the site
;; (`../`) their JSON and CSV. `resources` the guide's in its file order, as published; `own` a guide
;; resource as published; `page` a guide resource's page; `snapshot` a StructureDefinition's snapshot
;; elements; `value-set`/`code-system` a canonical as the build's context (or terminology server)
;; holds it; `version` the guide's
(define (terminology-lists #:resources resources #:own own #:page page #:snapshot snapshot
                           #:value-set value-set #:code-system code-system
                           #:version version #:languages languages)
  (define source (lambda (s) (describe-source s code-system)))
  (define (mine type)
    (for*/list ([top (in-list resources)] [r (in-list (with-contained top))]
                #:when (equal? (hash-ref r 'resourceType #f) type))
      (term (own r) (page top) #f #t)))
  (define (needs-versions? ts) (for/or ([t (in-list ts)]) (not (equal? version (str (term-resource t) 'version)))))
  (define (vs-list name ts uses used?)
    (define sorted (by-url ts))
    (define-values (j c) (vs-files sorted uses source value-set))
    (append (fragment-files name (vs-table sorted (needs-versions? sorted) used? uses source) languages)
            (list (cons (format "../~a.json" name) j) (cons (format "../~a.csv" name) c))))
  (define (cs-list name ts uses used? versions?)
    (define sorted (by-url ts))
    (define-values (j c) (cs-files sorted uses))
    (append (fragment-files name (cs-table sorted versions? used? uses) languages)
            (list (cons (format "../~a.json" name) j) (cons (format "../~a.csv" name) c))))
  (define defined (mine "ValueSet"))
  (define ref (used-value-sets resources (hash) #:own own #:page page #:snapshot snapshot #:value-set value-set #:all? #f))
  (define ref-all (used-value-sets resources (found-uses ref) #:own own #:page page #:snapshot snapshot #:value-set value-set #:all? #t))
  ;; the code system lists ask whether versions differ of the last value set list (as the publisher does)
  (define cs-versions? (needs-versions? (found-terms ref-all)))
  (define cs-ref (used-code-systems resources (hash) #:page page #:snapshot snapshot #:value-set value-set
                                    #:code-system code-system #:all? #f))
  (define cs-ref-all (used-code-systems resources (found-uses cs-ref) #:page page #:snapshot snapshot #:value-set value-set
                                        #:code-system code-system #:all? #t))
  (append (vs-list "valueset-list" defined (hash) #f)
          (vs-list "valueset-ref-list" (found-terms ref) (found-uses ref) #t)
          (vs-list "valueset-ref-all-list" (found-terms ref-all) (found-uses ref-all) #t)
          (cs-list "codesystem-list" (mine "CodeSystem") (hash) #f cs-versions?)
          (cs-list "codesystem-ref-list" (found-terms cs-ref) (found-uses cs-ref) #t cs-versions?)
          (cs-list "codesystem-ref-all-list" (found-terms cs-ref-all) (found-uses cs-ref-all) #t cs-versions?)))

(module+ test
  (require rackunit)
  (check-equal? (csv-escape "a \"b\"\nc") "a \"\"b\"\" c")
  (check-equal? (csv-escape #f) "")
  (define cs-of (hash "http://x/cs" (term (hasheq 'url "http://x/cs") "CodeSystem-cs.html" "p" #t)
                      "http://y/cs" (term (hasheq 'url "http://y/cs") "http://y/cs.html" "pkg.y" #f)))
  (check-equal? (describe-source "http://x/cs" (lambda (u) (hash-ref cs-of u #f))) "Internal")
  (check-equal? (describe-source "http://y/cs" (lambda (u) (hash-ref cs-of u #f))) "pkg.y")
  (check-equal? (describe-source "http://snomed.info/sct" (lambda (u) #f)) "SCT")
  (check-equal? (describe-source "http://terminology.hl7.org/CodeSystem/v2-0203" (lambda (u) #f)) "THO (V2)")
  (check-equal? (describe-source "urn:other" (lambda (u) #f)) "Other")
  (check-equal? (count-codes (hasheq 'concept (list (hasheq 'concept (list (hasheq))) (hasheq)))) 3)
  (check-equal? (oids (hasheq 'url "urn:oid:1.2" 'identifier (list (hasheq 'value "urn:oid:1.2") (hasheq 'value "x")))) '("1.2")))
