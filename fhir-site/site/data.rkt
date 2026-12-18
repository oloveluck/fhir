#lang racket/base
;;; data.rkt — the guide's definitions as the site's data (`_data/*.json`) the IG Publisher writes
;;; from its own Java, read off the guide's resources:
;;;   canonicals             _data/canonicals.json
;;;   structure-definitions  _data/structuredefinitions.json
;;; Pure over JSON: the caller reads the guide's resources and the packages it builds on.
;;;
;;; Data:
;;;   A Resource is a FHIR resource as a jsexpr (the guide's own: what its sources compile to).
;;;   An IG is the guide's ImplementationGuide, a Resource.
;;;   A Base is (base name version path): a definition another one is built on, as a page of the
;;;   site links to it — its name, its version, and its web address (a page of the guide, or the
;;;   page of the package that publishes it).
;;;   A Known is (url -> Base | #f): the definitions a site can link to.

(require racket/contract (only-in json jsexpr->string) racket/list racket/string racket/match racket/date
         fhir/kernel/extension-definition
         (only-in fhir/igtools/extensions ext:structuredefinition-fmm ext:obligation
                  ext:structuredefinition-conformance-derivedFrom)
         (only-in fhir/igtools/codes code:ig-parameters)
         (only-in fhir/core/r4/codes codes:publication-status codes:standards-status code:standards-status
                  code:publication-status code:contact-point-system
                  code:type-derivation-rule code:structure-definition-kind)
         (only-in fhir/kernel/code-set coding-of code-set-codeds)
         (only-in fhir/core/r4/extensions ext:structuredefinition-standards-status ext:structuredefinition-wg)
         (only-in fhir/site/template ig-parameter)
         (only-in fhir/site/commonmark commonmark->safe-html))

(provide (struct-out base)
         (contract-out
          [canonicals (-> (listof hash?) hash? (listof hash?))]
          [canonicals-text (-> (listof hash?) string?)]
          [java-json (->* (any/c) (#:order (listof symbol?)) string?)]
          [with-guide-defaults (-> hash? hash? hash?)]
          [package-paths (-> hash? hash? hash?)]
          [known-definitions (->* ((listof hash?) hash?)
                                  (#:packages (listof (cons/c hash? hash?))
                                   #:definition (-> string? (or/c hash? #f)))
                                  (-> string? (or/c base? #f)))]
          [structure-definitions (->* ((listof hash?) hash? (-> string? (or/c base? #f)))
                                      (#:languages (listof string?) #:generated string?)
                                      hash?)]
          [java-date (-> string? string?)]
          [languages-json (-> hash? (or/c hash? #f) hash?)]
          [related-json (-> hash? (-> string? (or/c hash? #f)) hash?)]
          [status-object (-> hash? hash? hash?)]
          [published-fmm (-> hash? any/c)]
          [published-ss (-> hash? (or/c string? #f))]
          [published-json (-> hash? hash? hash?)]
          [not-domain-resources (listof string?)]
          [published-resource (->* (hash? hash?) (#:example? boolean? #:run-date string?) hash?)]
          [questionnaires-json (->* ((listof hash?) hash?) (#:start exact-nonnegative-integer? #:run-date string? #:languages (listof string?)) hash?)]
          [fhir-json (->* (hash? hash? hash? (listof hash?))
                          (#:languages (listof string?) #:html (-> string? string?))
                          hash?)]
          [resources-json (->* ((listof (cons/c string? hash?)) hash?)
                               (#:example? (-> hash? boolean?) #:run-date string?
                                #:html (-> string? string?) #:languages (listof string?)
                                #:modelled? (-> string? boolean?))
                               (listof (cons/c string? hash?)))]))

(struct base (name version path) #:transparent)

(define (str r k) (let ([v (hash-ref r k #f)]) (and (string? v) v)))

;; ---------------------------------------------------------------------------------------------
;; what the IG Publisher fills in

;; with-guide-defaults : Resource IG -> Resource   a definition of the guide as the publisher holds
;; it: the guide's version, whatever it stated (a guide's definitions are published at the guide's
;; version), and the guide's publisher where it states none
(define (with-guide-defaults r ig)
  (let* ([r (if (str ig 'version) (hash-set r 'version (hash-ref ig 'version)) r)]
         [r (if (or (hash-has-key? r 'publisher) (not (str ig 'publisher))) r (hash-set r 'publisher (hash-ref ig 'publisher)))])
    r))

;; ---------------------------------------------------------------------------------------------
;; canonicals.json

;; canonicals : (listof Resource) IG -> (listof json)   each resource with a url: its id, type,
;; url, version (the guide's) and name, by url (the IG Publisher's CanonicalResourceSortByUrl)
(define (canonicals resources ig)
  (define rows
    (for/list ([r0 (in-list resources)] #:when (str r0 'url) [r (in-value (with-guide-defaults r0 ig))])
      (hasheq 'id (hash-ref r 'id) 'type (hash-ref r 'resourceType) 'url (hash-ref r 'url)
              'version (hash-ref r 'version 'null) 'name (hash-ref r 'name 'null))))
  (sort rows string<? #:key (lambda (row) (hash-ref row 'url))))

;; canonicals-text : (listof json) -> string   the same rows as the page `canonicals.json` at the
;; site's root, which the publisher writes with its own JSON writer (pretty, keys in the order it
;; put them, a line break at the end)
(define (canonicals-text rows)
  (string-append (java-json rows #:order '(id type url version name oids alt-urls)) "\n"))

;; java-json : json #:order (listof symbol) -> string   a value as the IG Publisher's own JSON
;; writer prints it pretty (org.hl7.fhir.utilities.json.parser.JsonParser.compose): two spaces an
;; object level, ` : ` after a name, an array's items one after another at its object's indent,
;; nothing after the last. An object's keys come in `order`, the others after it in name order.
(define (java-json v #:order [order '()])
  (define (rank k) (or (index-of order k) (length order)))
  (define (before? a b)
    (let ([ra (rank a)] [rb (rank b)])
      (if (= ra rb) (string<? (symbol->string a) (symbol->string b)) (< ra rb))))
  (define o (open-output-string))
  (define (indent d) (write-string (make-string (* 2 d) #\space) o))
  (let value ([v v] [d 0])
    (cond
      [(hash? v)
       (write-string "{" o)
       (for ([k (in-list (sort (hash-keys v) before?))] [i (in-naturals)])
         (write-string (if (zero? i) "\n" ",\n") o)
         (indent (add1 d))
         (write-string (jsexpr->string (symbol->string k)) o)
         (write-string " : " o)
         (value (hash-ref v k) (add1 d)))
       (write-string "\n" o)
       (indent d)
       (write-string "}" o)]
      [(list? v)
       (write-string "[" o)
       (for ([x (in-list v)] [i (in-naturals)])
         (unless (zero? i) (write-string ",\n" o) (indent d))
         (value x d))
       (write-string "]" o)]
      [else (write-string (jsexpr->string v) o)]))
  (get-output-string o))

;; ---------------------------------------------------------------------------------------------
;; where definitions are on the web

;; package-paths : json json -> (hash url -> web address)   a package's definitions at their pages:
;; its spec.internals' paths under the package's own web address (package.json's url)
(define (package-paths manifest internals)
  (define web (let ([u (or (str manifest 'url) (str internals 'webUrl) "")])
                (if (or (string=? u "") (string-suffix? u "/")) u (string-append u "/"))))
  (for/hash ([(u p) (in-hash (hash-ref internals 'paths (hasheq)))])
    (values (symbol->string u) (string-append web p))))

;; R4 defines no StructureDefinition for Base, the type a logical model is built on when it names no
;; other; the IG Publisher makes one, at the place the core package's own web address gives the
;; type's definition
(define base-url "http://hl7.org/fhir/StructureDefinition/Base")
(define base-page "types.html#Base")

;; known-definitions : (listof Resource) IG #:packages #:definition -> Known
;; the guide's own definitions, at their pages here (the guide's version where they state none);
;; then a package's, at its page there, named and versioned as the package's definition says
;; (#:definition finds it); then FHIR's Base, as the IG Publisher makes it for R4
(define (known-definitions resources ig
                           #:packages [packages '()]
                           #:definition [definition (lambda (u) #f)])
  (define own
    (for/hash ([r (in-list resources)] #:when (str r 'url))
      (define r* (with-guide-defaults r ig))
      (values (hash-ref r 'url)
              (base (hash-ref r 'name (hash-ref r 'id)) (hash-ref r* 'version 'null)
                    (format "~a-~a.html" (hash-ref r 'resourceType) (hash-ref r 'id))))))
  (define paths (for/fold ([h (hash)]) ([p (in-list packages)]) (hash-union h (package-paths (car p) (cdr p)))))
  (define core-web
    (for/or ([p (in-list packages)])
      (and (equal? (hash-ref (car p) 'canonical #f) "http://hl7.org/fhir") (str (cdr p) 'webUrl))))
  (define fhir-version (let ([vs (hash-ref ig 'fhirVersion '())]) (if (pair? vs) (car vs) vs)))
  (lambda (u)
    (define url (car (string-split u "|")))
    (cond
      [(hash-ref own url #f)]
      [(hash-ref paths url #f)
       => (lambda (path)
            (define d (definition url))
            (base (or (and d (str d 'name)) (last (string-split url "/")))
                  (or (and d (str d 'version)) 'null) path))]
      [(and (string=? url base-url) core-web (string? fhir-version))
       (base "Base" fhir-version (string-append core-web base-page))]
      [else #f])))

(define (hash-union a b) (for/fold ([a a]) ([(k v) (in-hash b)]) (if (hash-has-key? a k) a (hash-set a k v))))

;; ---------------------------------------------------------------------------------------------
;; structuredefinitions.json

;; structure-definitions : (listof Resource) IG Known #:languages #:generated -> json
;; each StructureDefinition of the guide by id (in id order, numbered), and every definition's
;; maturity (its own, else the guide's) under `maturities`. #:generated is the date the build
;; gives a definition that states none (the IG Publisher's: when it ran)
(define (structure-definitions resources ig known
                               #:languages [languages '("en")]
                               #:generated [generated ""])
  (define sds (sort (filter (lambda (r) (equal? (hash-ref r 'resourceType #f) "StructureDefinition")) resources)
                    string<? #:key (lambda (r) (hash-ref r 'id))))
  (define (per-language v) (for/hasheq ([l (in-list languages)]) (values (string->symbol l) v)))
  (define entries
    (for/list ([sd0 (in-list sds)] [i (in-naturals)])
      (define sd (with-guide-defaults sd0 ig))
      (define b (let ([u (str sd 'baseDefinition)]) (and u (known u))))
      (define title (hash-ref sd 'title (hash-ref sd 'name 'null)))
      (define copyright (hash-ref sd 'copyright 'null))
      (define publisher (hash-ref sd 'publisher 'null))
      (cons
       (string->symbol (hash-ref sd 'id))
       (hasheq 'index i
               'url (hash-ref sd 'url) 'name (hash-ref sd 'name 'null) 'title title
               'titlelang (per-language (hash-ref sd0 'title 'null))
               'uml #f 'adl #f
               'path (format "StructureDefinition-~a.html" (hash-ref sd 'id))
               'kind (hash-ref sd 'kind 'null) 'type (hash-ref sd 'type 'null)
               'base (if b (format "~a|~a" (car (string-split (hash-ref sd 'baseDefinition) "|")) (base-version b))
                         (hash-ref sd 'baseDefinition 'null))
               'basename (if b (base-name b) 'null) 'basepath (if b (base-path b) 'null)
               'status (hash-ref sd 'status 'null)
               'date (let ([d (str sd 'date)]) (if d (java-date d) generated))
               'abstract (hash-ref sd 'abstract #f) 'derivation (hash-ref sd 'derivation 'null)
               'publisher publisher 'publisherlang (per-language publisher)
               'copyright copyright 'copyrightlang (per-language copyright)
               'description (hash-ref sd 'description 'null) 'descriptionlang (per-language "")
               'obligations (holds-extension? sd ext:obligation)))))
  (for/fold ([h (hasheq 'maturities (maturities resources ig))]) ([e (in-list entries)])
    (hash-set h (car e) (cdr e))))

;; holds-extension? : json ExtensionDefinition -> boolean   an extension of that definition anywhere
(define (holds-extension? j def)
  (define url (extension-definition-url def))
  (let walk ([j j])
    (cond [(hash? j) (or (equal? (hash-ref j 'url #f) url)
                         (for/or ([v (in-hash-values j)]) (walk v)))]
          [(list? j) (ormap walk j)]
          [else #f])))

;; maturities : (listof Resource) IG -> json   "<Type>-<id>" -> the definition's maturity level as
;; text (its own structuredefinition-fmm, else the guide's), for each definition with a url
(define (maturities resources ig)
  (define (fmm r) (for/first ([v (in-list (extension-values r ext:structuredefinition-fmm))]) v))
  (define guide (fmm ig))
  (for*/hasheq ([r (in-list resources)] #:when (str r 'url)
                [m (in-value (or (fmm r) guide))] #:when m)
    (values (string->symbol (format "~a-~a" (hash-ref r 'resourceType) (hash-ref r 'id)))
            (format "~a" m))))

;; ---------------------------------------------------------------------------------------------
;; languages.json

;; the IG Publisher's own test for a language written right to left (its PublisherGenerator)
(define right-to-left
  #px"^(ar|dv|he|iw|fa|nqo|ps|sd|ug|ur|yi|.*[-_](Arab|Hebr|Thaa|Nkoo|Tfng))(?!.*[-_](Latn|Cyrl)($|-|_))($|-|_)")

;; ig-parameters : IG string -> (listof string)   every value of the definition parameter of a code
(define (ig-parameters ig code)
  (for/list ([p (in-list (hash-ref (hash-ref ig 'definition (hasheq)) 'parameter '()))]
             #:when (equal? (let ([c (hash-ref p 'code #f)]) (if (hash? c) (hash-ref c 'code #f) c)) code))
    (hash-ref p 'value)))

;; languages-json : IG ValueSet|#f -> json   the guide's language, whether it is translated, its
;; default translation language, and each language it is written in (the default, then the
;; translations) with whether it is written right to left and its name, in itself and in English,
;; as FHIR's `languages` value set gives them (#f: no names)
;; related-json : IG (string -> manifest|#f) -> hasheq   `_data/related.json`: each guide the IG names
;; as related (its `related-ig` parameters, "role:code=id"), by code — its package id, where it is
;; read on the web, its canonical, title and version, from its package's manifest (what
;; `manifest-of` answers for the package id; the IG Publisher loads the package's current build).
;; A package that cannot be had is written with what the IG Publisher writes for it: no link, the
;; title "Unknown IG", no version.
(define (related-json ig manifest-of)
  (for/fold ([out (hasheq)]) ([p (in-list (hash-ref (hash-ref ig 'definition (hasheq)) 'parameter '()))]
                              #:when (equal? (parameter-code-of p) (code:ig-parameters "related-ig")))
    (define v (hash-ref p 'value ""))
    (match (regexp-match #rx"^[^:]*:([^=]*)=(.*)$" v)
      [(list _ code id)
       (define m (manifest-of id))
       (define link (and m (str m 'url)))
       (hash-set out (string->symbol code)
                 (let ([o (hasheq 'id id 'link (or link 'null)
                                  'canonical (or (and m (str m 'canonical)) 'null)
                                  'title (if m (or (str m 'title) 'null) "Unknown IG")
                                  'version (if m (or (str m 'version) 'null) ""))])
                   (if link
                       (hash-set o 'homepage (if (string-prefix? link "file:") (string-append link "/index.html") link))
                       o)))]
      [_ out])))

;; parameter-code-of : json -> string|#f   a definition parameter's code (R4 a string, R5 a Coding)
(define (parameter-code-of p)
  (define c (hash-ref p 'code #f))
  (if (hash? c) (hash-ref c 'code #f) c))

(define (languages-json ig languages)
  (define default (ig-parameter ig (code:ig-parameters "i18n-default-lang")))
  (define more (ig-parameters ig (code:ig-parameters "i18n-lang")))
  (define translated?
    (for/or ([c (in-list (list (code:ig-parameters "i18n-default-lang") (code:ig-parameters "i18n-lang")
                               (code:ig-parameters "translation-supplements") (code:ig-parameters "translation-sources")))])
      (pair? (ig-parameters ig c))))
  (define (concept code)
    (and languages
         (for*/first ([inc (in-list (hash-ref (hash-ref languages 'compose (hasheq)) 'include '()))]
                      [c (in-list (hash-ref inc 'concept '()))] #:when (equal? (hash-ref c 'code #f) code))
           c)))
  (define (name code lang)
    (define c (concept code))
    (and c (or (for/first ([d (in-list (hash-ref c 'designation '()))] #:when (equal? (hash-ref d 'language #f) lang))
                 (hash-ref d 'value))
               (hash-ref c 'display #f))))
  (define langs (remove-duplicates (append (if default (list default) '()) more)))
  (for/fold ([h (hasheq 'hasTranslations translated? 'defLang (or default 'null)
                        'langs (for/list ([l (in-list langs)])
                                 (hasheq 'code l 'rtl (regexp-match? right-to-left l)
                                         'display (or (name l l) 'null) 'display-en (or (name l "en") 'null))))])
            ([k (in-list (if (str ig 'language) '(ig) '()))])
    (hash-set h 'ig (hash-ref ig 'language))))

;; ---------------------------------------------------------------------------------------------
;; a definition as the IG Publisher publishes it

(define (canonical? r) (and (str r 'url) #t))
(define (parameter-true? ig code) (equal? (ig-parameter ig code) "true"))
(define (fmm-of r) (for/first ([v (in-list (extension-values r ext:structuredefinition-fmm))]) v))
(define (standards-status-of r)
  (for/first ([v (in-list (extension-values r ext:structuredefinition-standards-status))]) v))

;; Kinds of resource whose status the IG Publisher never takes from the guide: they are not
;; implementable (its PublisherProcessor.updateResourceStatus)
(define informative-types
  '("ChargeItemDefinition" "Citation" "ConditionDefinition" "EvidenceReport" "EvidenceVariable"
    "ExampleScenario" "ObservationDefinition"))

;; A Published is a Resource with what the IG Publisher adds as it loads it: the guide's metadata
;; (by its apply-* parameters), a date and status where it states none, and the guide's maturity
;; and standards status (by propagate-status), each marked as inherited (the key
;; `inherited` lists which: fmm, standards-status).

;; published-resource : Resource IG #:example? #:run-date -> Published
(define (published-resource r ig #:example? [example? #f] #:run-date [run-date ""])
  (cond
    [(not (canonical? r)) r]
    [else
     (define (apply? c) (parameter-true? ig c))
     (define (from-guide r k c #:only-absent? [absent? #f])
       (if (and (apply? c) (hash-has-key? ig k) (not (and absent? (hash-has-key? r k))))
           (hash-set r k (hash-ref ig k)) r))
     (let* ([r (if (and (apply? (code:ig-parameters "apply-version")) (str ig 'version)) (hash-set r 'version (hash-ref ig 'version)) r)]
            [r (from-guide r 'contact (code:ig-parameters "apply-contact"))]
            [r (from-guide r 'useContext (code:ig-parameters "apply-context"))]
            [r (from-guide r 'copyright (code:ig-parameters "apply-copyright") #:only-absent? #t)]
            [r (from-guide r 'jurisdiction (code:ig-parameters "apply-jurisdiction"))]
            [r (from-guide r 'publisher (code:ig-parameters "apply-publisher"))]
            [r (with-work-group r ig (and (apply? (code:ig-parameters "apply-wg")) (not example?)))]
            [r (if (hash-has-key? r 'date) r (hash-set r 'date run-date))]
            [r (if (hash-has-key? r 'status) r
                   (hash-set r 'status (match (standards-status-of r)
                                         [(or (code:standards-status "trial-use") (code:standards-status "normative"))
                                          (code:publication-status "active")]
                                         [(or "withdrawn" (code:standards-status "deprecated"))
                                          (code:publication-status "retired")]
                                         [_ (code:publication-status "draft")])))])
       (propagated r ig example?))]))

;; with-work-group : Resource IG boolean -> Resource   the guide's work group on a definition that
;; is no example, when the guide asks (apply-wg): its value replaced where it states one, else added
;; last (PublisherIGLoader's loading of a canonical resource)
(define (with-work-group r ig apply?)
  (define wg (extension-value ig ext:structuredefinition-wg))
  (define url (extension-definition-url ext:structuredefinition-wg))
  (cond
    [(not (and apply? wg)) r]
    [(pair? (extensions-of r ext:structuredefinition-wg))
     (hash-set r 'extension (for/list ([e (in-list (hash-ref r 'extension))])
                              (if (equal? (hash-ref e 'url #f) url) (extension-json ext:structuredefinition-wg wg) e)))]
    [else (hash-set r 'extension (append (hash-ref r 'extension '()) (list (extension-json ext:structuredefinition-wg wg))))]))

;; propagated : Resource IG boolean -> Published   the guide's maturity and standards status
;; carried to a definition that states none (an example, an experimental definition and the kinds
;; that are not implementable get `informative` instead)
(define (propagated r ig example?)
  (define ig-fmm (fmm-of ig))
  (define ig-ss (standards-status-of ig))
  (cond
    [(not (parameter-true? ig (code:ig-parameters "propagate-status"))) r]
    [(and (not ig-fmm) (not ig-ss)) r]
    [example? r]
    [(or (eq? (hash-ref r 'experimental #f) #t) (member (hash-ref r 'resourceType) informative-types))
     (if (standards-status-of r) r
         (hash-set* r 'standards-status (code:standards-status "informative") 'inherited '(standards-status)))]
    [else
     (define inherit-fmm? (and ig-fmm (not (fmm-of r))))
     (define inherit-ss? (and ig-ss (not (standards-status-of r))))
     (hash-set* r
                'fmm (if inherit-fmm? ig-fmm (or (fmm-of r) 'null))
                'standards-status (if inherit-ss? ig-ss (or (standards-status-of r) 'null))
                'inherited (append (if inherit-fmm? '(fmm) '()) (if inherit-ss? '(standards-status) '())))]))

(define (published-fmm r) (let ([f (hash-ref r 'fmm 'null)]) (if (eq? f 'null) (fmm-of r) f)))
(define (published-ss r) (let ([s (hash-ref r 'standards-status 'null)]) (if (eq? s 'null) (standards-status-of r) s)))
(define (inherited? r k) (memq k (hash-ref r 'inherited '())))

;; published-json : Published IG -> Resource   the resource as the IG Publisher writes it: what it
;; carried from the guide (PublisherProcessor.updateResourceStatus) as extensions after the
;; resource's own, the maturity's before the standards status's, each value marked as derived
;; from the guide (the conformance-derivedFrom extension on the value)
(define (published-json p ig)
  (define (derived ext v)
    (define e (extension-json ext v))
    (define key (for/first ([k (in-hash-keys e)] #:when (regexp-match? #rx"^value" (symbol->string k))) k))
    (hash-set e (string->symbol (string-append "_" (symbol->string key)))
              (hasheq 'extension (list (extension-json ext:structuredefinition-conformance-derivedFrom (hash-ref ig 'url))))))
  (define added
    (append (if (inherited? p 'fmm) (list (derived ext:structuredefinition-fmm (hash-ref p 'fmm))) '())
            (if (inherited? p 'standards-status)
                (list (derived ext:structuredefinition-standards-status (hash-ref p 'standards-status))) '())))
  (define r (for/fold ([r p]) ([k (in-list '(fmm standards-status inherited))]) (hash-remove r k)))
  (if (null? added) r (hash-set r 'extension (append (hash-ref r 'extension '()) added))))

;; pre-processed : Markdown -> Markdown   what the IG Publisher does to a definition's Markdown before
;; it writes it into the site's data (its BaseRenderer.preProcessMarkdown): `||` is a paragraph
;; break. Not done: its [[[links]]] (a name looked up among the definitions in context) and its
;; rewriting of relative links.
(define (pre-processed md) (string-replace md "||" "\r\n\r\n"))

;; ---------------------------------------------------------------------------------------------
;; resources.json

;; colour-class : status|#f standards-status|#f fmm|#f -> string   the IG Publisher's colour for a
;; status (its StatusRenderer.getColor)
(define (colour-class status sstatus fmm)
  (define fmm0? (equal? fmm "0"))
  (cond
    [(and sstatus (member (string-downcase sstatus) (code-set-codes* codes:standards-status)))
     (match (string-downcase sstatus)
       [(== (code:standards-status "draft")) "colsd"]
       [(== (code:standards-status "trial-use")) (if fmm0? "colsd" "colstu")]
       [(== (code:standards-status "normative")) "colsn"]
       [(== (code:standards-status "informative")) "colsi"]
       [(== (code:standards-status "deprecated")) "colsdp"]
       [(== (code:standards-status "external")) "colse"]
       [_ (fmm-or-status status fmm)])]
    [else (fmm-or-status status fmm)]))
(define (fmm-or-status status fmm)
  (cond [fmm (if (equal? fmm "0") "colsd" "colstu")]
        [(and status (string-ci=? status (code:publication-status "draft"))) "colsd"]
        [(and status (string-ci=? status (code:publication-status "retired"))) "colsdp"]
        [else "colsi"]))
(define (code-set-codes* s) (map (lambda (c) (vector-ref c 1)) (code-set-codeds s)))

;; status-object : Published IG -> json|#f   resources.json's `status` (its StatusRenderer.analyse)
(define (status-object r ig)
  (define canonical (canonical? r))
  (define fmm (let ([f (and canonical (published-fmm r))]) (and f (format "~a" f))))
  (define ss (and canonical (published-ss r)))
  (define status (and canonical (str r 'status)
                      (hash-ref (coding-of codes:publication-status (hash-ref r 'status)) 'display)))
  (define owner (and canonical (str r 'publisher)))
  (define link (and canonical
                    (for*/first ([c (in-list (hash-ref r 'contact '()))]
                                 [t (in-list (hash-ref c 'telecom '()))] #:when (equal? (hash-ref t 'system #f) (code:contact-point-system "url")))
                      (hash-ref t 'value #f))))
  (define support (format "Inherited from ~a" (hash-ref ig 'url)))
  (define entries
    (filter cdr
            (list (cons 'class (colour-class status ss fmm))
                  (cons 'owner owner) (cons 'link link)
                  (cons 'standards-status (or ss (and (standards-status-of ig) (code:standards-status "informative"))))
                  (cons 'standards-status-support (and ss (inherited? r 'standards-status) support))
                  (cons 'fmm fmm)
                  (cons 'fmm-support (and fmm (inherited? r 'fmm) support))
                  (cons 'status status))))
  (for/hasheq ([e (in-list entries)]) (values (car e) (cdr e))))

;; resources-json : (listof (file . Resource)) IG #:example? #:run-date #:html #:languages
;;                  -> (listof ("Type/id" . json))
;; each resource of the guide, in the order its files were read, as the site's data describes it
;; (the IG Publisher's PublisherGenerator.populateResourceEntry). #:html renders a description's
;; Markdown as the publisher does (its CommonMark processor); files are named as given.
;; #:modelled? says whether the IG Publisher's own model of resources (R5's types, whatever the
;; guide's version) has a type: a resource it cannot read into that model (an R4 DeviceUseStatement,
;; renamed in R5) has no status.
(define (resources-json files ig
                        #:modelled? [modelled? (lambda (t) #t)]
                        #:example? [example? (lambda (r) #f)]
                        #:run-date [run-date ""]
                        #:html [html commonmark->safe-html]
                        #:languages [languages '("en")])
  (define (per-language v) (for/hasheq ([l (in-list languages)]) (values (string->symbol l) v)))
  (for/list ([f (in-list files)] [i (in-naturals)])
    (define r0 (cdr f))
    (define r (published-resource r0 ig #:example? (example? r0) #:run-date run-date))
    (define type (hash-ref r 'resourceType))
    (define base
      (list (cons 'history #f) (cons 'testplan #f) (cons 'testscript #f) (cons 'index i)
            (cons 'source (car f)) (cons 'sourceTail (last (string-split (car f) "/")))
            (cons 'path (if (equal? type "ImplementationGuide") "index.html"
                            (format "~a-~a.html" type (hash-ref r 'id))))))
    (define canonical-part
      (if (not (canonical? r)) '()
          (append
           (list (cons 'url (hash-ref r 'url)))
           (let ([ids (for/list ([id (in-list (hash-ref r 'identifier '()))] #:when (str id 'value))
                        (identifier-text id))])
             (if (null? ids) '() (list (cons 'identifiers (string-join ids ", ")))))
           (opt r 'version) (opt r 'name)
           (if (str r 'title) (list (cons 'title (hash-ref r 'title)) (cons 'titlelang (per-language (hash-ref r 'title)))) '())
           (opt r 'experimental) (opt r 'date)
           (if (str r 'description)
               (let ([d (string-trim (pre-processed (hash-ref r 'description)))])
                 (list (cons 'description d) (cons 'descriptionlang (per-language d))
                       (cons 'descriptionHtml (html d)) (cons 'descriptionHtmllang (per-language (html d)))))
               '())
           (if (pair? (hash-ref r 'jurisdiction '()))
               (list (cons 'jurisdictions (map jurisdiction-json (hash-ref r 'jurisdiction))))
               '())
           (opt r 'purpose)
           (if (str r 'copyright)
               (list (cons 'copyright (hash-ref r 'copyright)) (cons 'copyrightlang (per-language (hash-ref r 'copyright))))
               '())
           (let ([fmm (published-fmm r)])
             (if fmm
                 (append (list (cons 'fmm (format "~a" fmm)))
                         (if (inherited? r 'fmm)
                             (list (cons 'fmmSource (format "FMM derived from: \r\n~a" (hash-ref ig 'url))))
                             '()))
                 '())))))
    (define status (and (not (member type not-domain-resources)) (modelled? type) (status-object r ig)))
    (cons (format "~a/~a" type (hash-ref r 'id))
          (for/hasheq ([e (in-list (append base canonical-part (if (and status (positive? (hash-count status)))
                                                                    (list (cons 'status status)) '())))])
            (values (car e) (cdr e))))))

;; the kinds of resource that are no DomainResource: they have no status
(define not-domain-resources '("Bundle" "Binary" "Parameters"))

(define (opt r k) (if (hash-has-key? r k) (list (cons k (hash-ref r k))) '()))

;; identifier-text : Identifier -> string   as the IG Publisher writes an identifier in its data
;; (non-breaking spaces around the use)
(define (identifier-text id)
  (string-append (if (str id 'system) (format "~a#" (hash-ref id 'system)) "")
                 (hash-ref id 'value)
                 (if (str id 'use) (format "\u00A0(use:\u00A0~a)" (hash-ref id 'use)) "")))

;; the code the m49 system gives the world, which the IG Publisher names "International" (and
;; shows with that flag)
(define m49 "http://unstats.un.org/unsd/methods/m49/m49.htm")

;; jurisdiction-json : CodeableConcept -> json
(define (jurisdiction-json cc)
  (define c (for/first ([c (in-list (hash-ref cc 'coding '()))]) c))
  (cond
    [(and c (equal? (hash-ref c 'system #f) m49) (equal? (hash-ref c 'code #f) "001"))
     (hasheq 'code "001" 'name "International" 'flag "001")]
    [c (hasheq 'code (hash-ref c 'code 'null) 'name (hash-ref c 'display (hash-ref cc 'text 'null)))]
    [else (hasheq 'name (hash-ref cc 'text 'null))]))

;; ---------------------------------------------------------------------------------------------
;; questionnaires.json

;; questionnaires-json : (listof Resource) IG #:start #:run-date #:languages -> json
;; each Questionnaire of the guide, by id, numbered on from #:start (the IG Publisher counts on from
;; the StructureDefinitions it numbered for structuredefinitions.json)
(define (questionnaires-json resources ig #:start [start 0] #:run-date [run-date ""] #:languages [languages '("en")])
  (define (per-language v) (for/hasheq ([l (in-list languages)]) (values (string->symbol l) v)))
  (for/fold ([h (hasheq)]) ([r0 (in-list (filter (lambda (r) (equal? (hash-ref r 'resourceType #f) "Questionnaire")) resources))]
                            [i (in-naturals start)])
    (define q (published-resource r0 ig #:run-date run-date))
    (hash-set h (string->symbol (hash-ref q 'id))
              (hasheq 'index i 'url (hash-ref q 'url 'null)
                      'name (hash-ref q 'name 'null) 'namelang (per-language (hash-ref q 'name 'null))
                      'path (format "Questionnaire-~a.html" (hash-ref q 'id))
                      'status (hash-ref q 'status 'null)
                      'date (let ([d (str q 'date)]) (if (and d (not (string=? d run-date))) (java-date d) run-date))
                      'publisher (hash-ref q 'publisher 'null) 'publisherlang (per-language (hash-ref q 'publisher 'null))
                      'copyright (hash-ref q 'copyright 'null) 'copyrightlang (per-language (hash-ref q 'copyright 'null))
                      'description (let ([d (str q 'description)]) (if d (string-trim d) ""))
                      'descriptionlang (per-language (let ([d (str q 'description)]) (if d (string-trim d) "")))))))

;; ---------------------------------------------------------------------------------------------
;; fhir.json

;; The kinds of resource of a later FHIR release the IG Publisher reads in a guide of R4 (its
;; SpecialTypeHandler.SPECIAL_TYPES_OTHER): they are listed among the resource types
(define special-types '("ActorDefinition" "Requirements" "SubscriptionTopic" "TestPlan"))

(define (slashed u) (if (string-suffix? u "/") u (string-append u "/")))

;; fhir-json : IG json json (listof StructureDefinition) #:languages #:html -> json
;; the site's facts about the guide and the FHIR it is built on (the IG Publisher's
;; generateDataFile): the core package's manifest, spec.internals and definitions; what only the
;; publisher's run knows (when, which tool, how many errors, the git remote, the dependencies its
;; package cache resolved) is not here.
(define (fhir-json ig core-manifest core-internals core-definitions
                   #:languages [languages '("en")] #:html [html commonmark->safe-html])
  (define (per-language v) (for/hasheq ([l (in-list languages)]) (values (string->symbol l) v)))
  (define version (let ([v (hash-ref ig 'fhirVersion '())]) (if (pair? v) (car v) v)))
  (define build (hash-ref core-internals 'tool-build 'null))
  (define spec (string-trim (hash-ref core-manifest 'url) "/" #:left? #f))
  (define (types kinds)
    (sort (remove-duplicates
           (for/list ([sd (in-list core-definitions)]
                      #:when (member (hash-ref sd 'kind #f) kinds)
                      #:when (equal? (hash-ref sd 'derivation #f) (code:type-derivation-rule "specialization")))
             (hash-ref sd 'type)))
          string<?))
  (define resource-types (sort (remove-duplicates (append (types (list (code:structure-definition-kind "resource"))) special-types)) string<?))
  (define release-label (ig-parameter ig (code:ig-parameters "releaselabel")))
  (define (described d) (let ([s (str d 'description)]) (and s (string-trim (pre-processed s)))))
  (define (lang-html md) (let ([h (html md)]) (hash-set (per-language h) 'src h)))
  (hasheq 'path (slashed spec)
          'canonical (regexp-replace #rx"/ImplementationGuide/[^/]*$" (hash-ref ig 'url) "")
          'igId (hash-ref ig 'id) 'igName (hash-ref ig 'name 'null) 'packageId (hash-ref ig 'packageId 'null)
          'igVer (hash-ref ig 'version 'null) 'version version
          'releaseLabel (or release-label "n/a") 'releaseLabellang (per-language (or release-label "n/a"))
          'revision build 'versionFull (format "~a-~a" version build)
          'resourceTypes resource-types
          'dataTypes (filter (lambda (t) (not (member t resource-types))) (types (list (code:structure-definition-kind "complex-type") (code:structure-definition-kind "primitive-type"))))
          'basespec spec
          'ig (for/fold ([h (hasheq 'id (hash-ref ig 'id) 'name (hash-ref ig 'name 'null)
                      'title (hash-ref ig 'title 'null) 'titlelang (per-language (hash-ref ig 'title 'null))
                      'url (hash-ref ig 'url) 'version (hash-ref ig 'version 'null)
                      'status (hash-ref ig 'status 'null) 'experimental (hash-ref ig 'experimental #f)
                      'publisher (hash-ref ig 'publisher 'null) 'publisherlang (per-language (hash-ref ig 'publisher 'null))
                      'contact (map contact-json (hash-ref ig 'contact '()))
                      'description (or (described ig) "") 'descriptionlang (per-language (hash-ref ig 'description 'null))
                      'copyright (hash-ref ig 'copyright 'null) 'copyrightlang (per-language (hash-ref ig 'copyright 'null))
                      'fhirVersion version
                      'artifactDescriptionsHtml
                      (hasheq 'groupings
                              (for/hasheq ([g (in-list (hash-ref (hash-ref ig 'definition (hasheq)) 'grouping '()))]
                                           #:when (described g))
                                (values (string->symbol (hash-ref g 'id)) (lang-html (described g))))
                              'resources
                              (for/hasheq ([r (in-list (hash-ref (hash-ref ig 'definition (hasheq)) 'resource '()))]
                                           #:when (described r))
                                (values (string->symbol (hash-ref (hash-ref r 'reference) 'reference))
                                        (lang-html (described r))))))])
                        ;; the contacts again for each language (the names as translated)
                        ([l (in-list (if (pair? (hash-ref ig 'contact '())) languages '()))])
                (hash-set h (string->symbol (string-append "contact" l)) (map contact-json (hash-ref ig 'contact))))))

;; contact-json : ContactDetail -> json   a contact as the site's data writes it: its name and the
;; values of its telecoms
(define (contact-json c)
  (define base (hasheq 'name (hash-ref c 'name 'null)))
  (if (pair? (hash-ref c 'telecom '()))
      (hash-set base 'telecom (map (lambda (t) (hash-ref t 'value 'null)) (hash-ref c 'telecom)))
      base))

;; ---------------------------------------------------------------------------------------------
;; dates as Java writes them

(define days #("Sun" "Mon" "Tue" "Wed" "Thu" "Fri" "Sat"))
(define months #("Jan" "Feb" "Mar" "Apr" "May" "Jun" "Jul" "Aug" "Sep" "Oct" "Nov" "Dec"))

;; java-date : string -> string   a FHIR date or dateTime as the IG Publisher writes it (Java's
;; Date.toString, in UTC): "Wed Jun 19 15:50:07 UTC 2024". A date with no time is its midnight.
(define (java-date s)
  (match (regexp-match #px"^(\\d{4})(?:-(\\d{2}))?(?:-(\\d{2}))?(?:T(\\d{2}):(\\d{2})(?::(\\d{2}))?(?:[.]\\d+)?(Z|[+-]\\d{2}:\\d{2})?)?$" s)
    [(list _ y mo d h mi se z)
     (define (n x dflt) (if x (string->number x) dflt))
     (define offset
       (match z
         [(or #f "Z") 0]
         [(pregexp #px"^([+-])(\\d{2}):(\\d{2})$" (list _ sign hh mm))
          (* (if (string=? sign "-") -1 1) (+ (* 3600 (string->number hh)) (* 60 (string->number mm))))]))
     (define secs (- (find-seconds (n se 0) (n mi 0) (n h 0) (n d 1) (n mo 1) (n y 0) #f) offset))
     (define t (seconds->date secs #f))
     (define (2d x) (if (< x 10) (format "0~a" x) (number->string x)))
     (format "~a ~a ~a ~a:~a:~a UTC ~a"
             (vector-ref days (date-week-day t)) (vector-ref months (sub1 (date-month t)))
             (2d (date-day t)) (2d (date-hour t)) (2d (date-minute t)) (2d (date-second t))
             (date-year t))]
    [_ s]))

(module+ test
  (require rackunit)
  (check-equal? (java-date "2024-06-19T10:50:07-05:00") "Wed Jun 19 15:50:07 UTC 2024")
  (check-equal? (java-date "2021-05-14T21:56:28-05:00") "Sat May 15 02:56:28 UTC 2021")
  (check-equal? (java-date "2020-01-02") "Thu Jan 02 00:00:00 UTC 2020")
  (define ig (hasheq 'resourceType "ImplementationGuide" 'id "g" 'url "http://x/ImplementationGuide/g"
                     'version "1.0" 'publisher "P" 'fhirVersion '("4.0.1")
                     'extension (list (hasheq 'url (extension-definition-url ext:structuredefinition-fmm)
                                              'valueInteger 2))))
  (define p1 (hasheq 'resourceType "StructureDefinition" 'id "p1" 'url "http://x/StructureDefinition/p1"
                     'name "P1" 'kind "resource" 'type "Patient" 'derivation "constraint" 'status "active"
                     'baseDefinition "http://hl7.org/fhir/StructureDefinition/Patient"))
  (define lm (hasheq 'resourceType "StructureDefinition" 'id "LM" 'url "http://x/StructureDefinition/LM"
                     'name "LM" 'title "A model" 'kind "logical" 'type "http://x/StructureDefinition/LM"
                     'derivation "specialization" 'baseDefinition base-url))
  (define known
    (known-definitions (list ig p1 lm) ig
                       #:packages (list (cons (hasheq 'url "http://hl7.org/fhir/R4" 'canonical "http://hl7.org/fhir")
                                              (hasheq 'webUrl "http://build.fhir.org/"
                                                      'paths (hasheq (string->symbol "http://hl7.org/fhir/StructureDefinition/Patient")
                                                                     "patient.html"))))
                       #:definition (lambda (u) (hasheq 'name "Patient" 'version "4.0.1"))))
  (check-equal? (known "http://hl7.org/fhir/StructureDefinition/Patient|4.0.1")
                (base "Patient" "4.0.1" "http://hl7.org/fhir/R4/patient.html"))
  (check-equal? (known base-url) (base "Base" "4.0.1" "http://build.fhir.org/types.html#Base"))
  (check-equal? (known "http://x/StructureDefinition/p1") (base "P1" "1.0" "StructureDefinition-p1.html"))
  (define sds (structure-definitions (list ig p1 lm) ig known #:generated "now"))
  (check-equal? (hash-ref sds 'maturities) (hasheq 'ImplementationGuide-g "2" 'StructureDefinition-p1 "2"
                                                   'StructureDefinition-LM "2"))
  (define e (hash-ref sds 'p1))
  (check-equal? (hash-ref (hash-ref sds 'LM) 'index) 0)
  (check-equal? (hash-ref e 'base) "http://hl7.org/fhir/StructureDefinition/Patient|4.0.1")
  (check-equal? (hash-ref e 'title) "P1")
  (check-equal? (hash-ref e 'titlelang) (hasheq 'en 'null))
  (check-equal? (hash-ref e 'publisher) "P")
  (check-equal? (hash-ref e 'date) "now")
  (check-equal? (map (lambda (r) (hash-ref r 'id)) (canonicals (list p1 ig lm) ig))
                '("g" "LM" "p1"))
  (check-equal? (java-json (list (hasheq 'url "u" 'id "a" 'zz 1 'name 'null) (hasheq)) #:order '(id url))
                "[{\n  \"id\" : \"a\",\n  \"url\" : \"u\",\n  \"name\" : null,\n  \"zz\" : 1\n},\n{\n}]")
  (check-equal? (java-json (hasheq 'a (list 1 (hasheq 'b 2)))) "{\n  \"a\" : [1,\n  {\n    \"b\" : 2\n  }]\n}")
  (check-equal? (canonicals-text '()) "[]\n")
  ;; resources.json: a definition inherits the guide's maturity and standards status (marked so),
  ;; its publisher and version; an example that is no definition is informative
  (define ig* (hash-set* ig 'publisher "P" 'contact (list (hasheq 'telecom (list (hasheq 'system "url" 'value "http://p"))))
                         'extension (append (hash-ref ig 'extension)
                                            (list (hasheq 'url (extension-definition-url ext:structuredefinition-standards-status)
                                                          'valueCode "trial-use")))
                         'definition (hasheq 'parameter
                                             (for/list ([c '("apply-publisher" "apply-contact" "apply-version" "propagate-status")])
                                               (hasheq 'code c 'value "true")))))
  (define rows (resources-json (list (cons "ig.json" ig*) (cons "p1.json" p1)
                                     (cons "pat.json" (hasheq 'resourceType "Patient" 'id "x")))
                               ig* #:run-date "now"))
  (define e1 (cdr (second rows)))
  (check-equal? (map car rows) '("ImplementationGuide/g" "StructureDefinition/p1" "Patient/x"))
  (check-equal? (hash-ref e1 'fmm) "2")
  (check-equal? (hash-ref e1 'fmmSource) "FMM derived from: \r\nhttp://x/ImplementationGuide/g")
  (check-equal? (hash-ref e1 'status)
                (hasheq 'class "colstu" 'owner "P" 'link "http://p" 'standards-status "trial-use"
                        'standards-status-support "Inherited from http://x/ImplementationGuide/g"
                        'fmm "2" 'fmm-support "Inherited from http://x/ImplementationGuide/g" 'status "Active"))
  (check-equal? (hash-ref e1 'version) "1.0")
  (check-equal? (hash-ref (cdr (third rows)) 'status) (hasheq 'class "colsi" 'standards-status "informative"))
  (check-equal? (hash-ref (cdr (third rows)) 'path) "Patient-x.html")
  (define qs (questionnaires-json (list (hasheq 'resourceType "Questionnaire" 'id "q" 'url "http://x/Questionnaire/q"
                                                'date "2024-06-19T10:50:07-05:00" 'description " A form. "))
                                  ig* #:start 33))
  (check-equal? (hash-ref (hash-ref qs 'q) 'index) 33)
  (check-equal? (hash-ref (hash-ref qs 'q) 'date) "Wed Jun 19 15:50:07 UTC 2024")
  (check-equal? (hash-ref (hash-ref qs 'q) 'publisher) "P")
  (check-equal? (hash-ref (hash-ref qs 'q) 'description) "A form."))

(module+ test
  (require rackunit)
  (define with-related
    (hasheq 'definition (hasheq 'parameter (list (hasheq 'code "related-ig" 'value "module:ext=hl7.fhir.uv.x")
                                                 (hasheq 'code "related-ig" 'value "data:gone=example.missing")
                                                 (hasheq 'code "copyrightyear" 'value "2024")))))
  (check-equal? (related-json (hasheq) (lambda (id) #f)) (hasheq))
  (check-equal? (related-json with-related
                              (lambda (id) (and (equal? id "hl7.fhir.uv.x")
                                                (hasheq 'url "http://build.fhir.org/ig/HL7/x" 'canonical "http://hl7.org/fhir/uv/x"
                                                        'title "X" 'version "0.1.0"))))
                (hasheq 'ext (hasheq 'id "hl7.fhir.uv.x" 'link "http://build.fhir.org/ig/HL7/x"
                                     'homepage "http://build.fhir.org/ig/HL7/x" 'canonical "http://hl7.org/fhir/uv/x"
                                     'title "X" 'version "0.1.0")
                        'gone (hasheq 'id "example.missing" 'link 'null 'canonical 'null 'title "Unknown IG" 'version ""))))
