#lang racket/base
;;; fragments.rkt — the pieces of HTML the IG Publisher writes into `_includes` for each resource,
;;; which the pages include (`{% include StructureDefinition-x-header.xhtml %}`).
;;;
;;; A fragment is written as the IG Publisher writes it (PublisherGenerator.fragment): its text
;;; between `{% raw %}` and `{% endraw %}`, under `<Type>-<id>-<kind>-<lang>.xhtml` and, for the
;;; guide's first language, under `<Type>-<id>-<kind>.xhtml` too. A kind is made by a Maker over the
;;; resource as the guide publishes it; `kinds` is the table of those this toolkit makes, and
;;; fragment-features.rkt says of EVERY kind the IG Publisher writes whether it is made.
;;;
;;; Read from the IG Publisher's source (HL7/fhir-ig-publisher at the commit its 3.0.11 jar was
;;; built from): PublisherGenerator (saveDirectResourceOutputs, genFmmBanner, genStatus,
;;; genValidation, fragment, wrapLiquid) and renderers/StatusRenderer. Its words are its phrases
;;; (phrases.rkt).
;;;
;;; Data:
;;;   A Resource is a guide's resource as a jsexpr; a Published is it as the guide publishes it
;;;   (data.rkt's published-resource: the guide's metadata applied, its status propagated).
;;;   A Site is what a Maker needs besides the resource: the guide (its ImplementationGuide, as
;;;   published), its package id, the core specification's web address (`spec-path`, no slash at
;;;   the end), the build's mode (`version`: "dev" for a local build, "current" for the CI build, the
;;;   guide's version for a publication), whether a resource is an example, and whether the IG
;;;   Publisher can read a resource into its own model (R5's types: a resource holding one R5 lacks
;;;   is not read, and gets no fragment that needs it).
;;;   It also holds the definitions the guide's pages name (definitions.rkt: a canonical to its Def,
;;;   with its web path and source package) and the time the build ran (`run-date`, a FHIR
;;;   dateTime: what a definition that states no date is published as), and the guide's resources
;;;   (what a definition's "uses" fragment scans); the formats the build writes a resource's views in
;;;   ("json", and "xml" and "ttl" for a build that writes those: this toolkit's builds write JSON
;;;   alone), and a property of a resource's page configuration (stubs.rkt's `property`: the
;;;   template's config.json defaults, by the resource's kind).
;;;   For the profile tables it holds three procedures: `snapshot` (a StructureDefinition -> the same
;;;   with the snapshot to draw, or #f: the build's own generator, or the snapshot a run published),
;;;   `code-display` (system version code -> display|#f: what the terminology server says a code is
;;;   called) and `fetched-value-set` (url -> (cons ValueSet page)|#f: a value set the terminology
;;;   server holds and the packages do not) — txcache.rkt reads both from a guide's input-cache.
;;;   `search-parameters` (-> (listof (list SearchParameter web-path|#f package-id))): every search
;;;   parameter in the build's context — the guide's, its dependencies', the core's — with its page
;;;   (none for the core's: its package gives them none) and the package it came from.
;;;   `expanded` (url language -> (cons ValueSet source)|#f): a value set expanded as the IG
;;;   Publisher asks for a page (hierarchical, in the page's language), with the server that made it
;;;   (txcache.rkt's `txcache-expanded-value-sets`).
;;;   `narrative` (Resource -> Narrative|#f): the narrative the build writes into a resource (its
;;;   `text`): the build's own generator, or the narrative a run published.
;;;   A Maker is (Published Resource Site -> string|#f|PerLanguage|(listof (cons string string|#f))):
;;;   a PerLanguage is (per-language plain each): the fragment as written with no language and,
;;;   for each of the guide's languages, as `each` makes it (a resource "switched" to a language
;;;   says so: PublisherGenerator.saveDirectResourceOutputs' copyToLanguage).
;;;   #f when the IG Publisher writes no such fragment for the resource; a list for a kind of a
;;;   computed part (`<actor>`).
;;;   A Fragment is (cons file-name text), the name relative to `_includes`; a file of the pages
;;;   themselves is named `../<file>`, and its text may be bytes (an image).

(require racket/contract racket/list racket/string racket/match
         fhir/kernel/extension-definition
         (only-in fhir/site/usage-stats usage-stats)
         (only-in fhir/igtools/extensions ext:structuredefinition-fmm)
         (only-in fhir/core/r4/extensions ext:structuredefinition-standards-status)
         (only-in fhir/core/r4/extensions ext:obligation-profile-flag ext:structuredefinition-wg ext:translation)
         (only-in fhir/igtools/extensions ext:obligation-profile ext:inherit-obligations
                  ext:structuredefinition-imposeProfile ext:structuredefinition-compliesWithProfile
                  ext:web-source)
         (only-in fhir/core/r4/codes codes:resource-slicing-rules code:resource-slicing-rules codes:spdx-license)
         (only-in fhir/kernel/code-set coding-of code-of?)
         (only-in fhir/core/r4/codes code:standards-status code:structure-definition-kind
                  code:type-derivation-rule code:publication-status code:extension-context-type
                  code:contact-point-system code:codesystem-content-mode)
         fhir/site/phrases fhir/site/xhtml fhir/site/definitions fhir/site/reads
         (only-in fhir/site/terminology-lists terminology-lists term)
         (only-in fhir/site/openapi openapi-text)
         (only-in fhir/site/commonmark commonmark->html)
         (only-in fhir/site/narrative nctx nctx-defs nctx-code-display nctx-resolve nctx-markdown nctx-naming-system
                  narrative+status narrated? current-iso-months?)
         (only-in fhir/site/profile-dictionary spec-links spec-targets)
         (only-in fhir/site/profile-table profile-table grid-table supplemented-differential)
         (only-in fhir/site/profile-expansion profile-expansion)
         (only-in fhir/canonical canonical-url core-definition-url)
         (only-in fhir/site/json-html json-html json-compact json-download xml-size datatype-xml map-primitives)
         (only-in fhir/site/profile-csv profile-csv mappings-csv all-profiles-csv)
         (only-in fhir/site/spreadsheets structure-definition-sheets value-set-sheets code-system-sheets
                  concept-map-sheets all-profiles-sheets observation-profiles observations-sheets)
         (only-in fhir/site/xlsx workbook-bytes)
         (only-in fhir/site/narrative display-value display-system)
                  (only-in fhir/site/package entry package-tgz package-json-text package-manifest-text spec-internals-text
                  top-level-primitives zip-bytes)
         (only-in fhir/site/cross-version r5-definition as-basic publisher-types)
         (only-in fhir/site/table-images static-image named-background)
         (only-in fhir/site/pseudo-json pseudo-json)
         (only-in fhir/site/element-table element-table)
         (only-in fhir/site/valueset-render valueset-cld valueset-expansion valueset-narrative narrative-status)
         (only-in fhir/site/profile-mappings profile-mappings)
         (only-in fhir/site/profile-dictionary mapping-spaces)
         (only-in fhir/site/profile-views key-elements must-support-elements must-support-element? view-elements view-opaque)
         (only-in fhir/site/profile-invariants invariants-table)
         (only-in fhir/site/profile-terminology terminology-table tx)
         (only-in fhir/site/profile-dictionary dictionary classic-mappings)
         (only-in fhir/site/kept kept-package-file)
         (only-in fhir/package-set [package-file named-package])
         json
         (only-in (submod fhir/site/profile-table shared) table-context)
         (only-in fhir/site/template ig-parameter published-guide)
         (only-in fhir/site/ip-statements ip-statements guide-ip-statements)
         (only-in fhir/site/table model title make-row text-cell make-piece row-add-cell! row-add-sub!
                  current-named-backgrounds
                  set-row-icon! set-row-hint! set-row-anchor! set-model-rows! generate)
         (only-in fhir/site/stubs replaced)
         (only-in fhir/igtools/codes code:ig-parameters)
         (only-in fhir/site/data published-resource published-json status-object published-fmm published-ss
                  not-domain-resources))

(provide (struct-out site)
         (contract-out
          [kinds (listof (cons/c string? procedure?))]
          [resource-fragments (-> hash? site? (listof (cons/c string? (or/c string? bytes?))))]
          [resource-units (->* (hash? site?) (#:kinds (or/c #f (listof string?)))
                               (listof (list/c string? (listof (cons/c string? (or/c string? bytes?))) (listof read/c))))]
          [wrap-liquid (-> string? string?)]
          [guide-ip-statements-text (-> site? (listof hash?) string?)]
          [guide-usage-stats-text (-> site? (listof hash?) string?)]
          [guide-terminology-lists (-> site? (listof hash?) (listof (cons/c string? string?)))]
          [guide-profiles-csv (-> site? (listof hash?) (listof (cons/c string? string?)))]
          [guide-spreadsheets (-> site? (listof hash?) (listof (cons/c string? bytes?)))]
          [guide-package (->* (hash? (listof hash?) #:example? (-> hash? any/c) #:run-date string?
                                     #:include (-> string? (or/c bytes? #f)) #:page (-> string? (or/c bytes? #f)))
                              (#:json (-> hash? bytes?) #:other (listof (cons/c string? bytes?)) #:targets (listof string?))
                              (listof (cons/c string? (or/c string? bytes?))))]
          [escape-xml (-> (or/c string? #f) string?)]
          [resource-package-json (-> site? hash? bytes?)]
          [run-zip-time (-> string? (listof exact-nonnegative-integer?))]
          [guide-zips (-> (listof hash?) #:example? (-> hash? any/c) #:run-date string?
                          #:site-file (-> string? (or/c bytes? #f)) #:site-names (listof string?)
                          (listof (cons/c string? bytes?)))]))

(struct per-language (plain each))

(struct site (ig package-id spec-path version example? readable? languages definitions run-date guide-resources formats property
              snapshot code-display fetched-value-set search-parameters expand expanded narrative naming-system) #:transparent)

;; wrap-liquid : string -> string   a fragment's text kept from Liquid (wrapLiquid)
(define (wrap-liquid s) (string-append "{% raw %}" s "{% endraw %}"))

;; escape-xml : string|#f -> string   HL7's Utilities.escapeXml: < > & " (not ')
(define (escape-xml s)
  (if (not s) ""
      (if (for/or ([c (in-string s)]) (memv c '(#\& #\< #\> #\"))) (let* ([s (string-replace s "&" "&amp;")] [s (string-replace s "<" "&lt;")]
             [s (string-replace s ">" "&gt;")] [s (string-replace s "\"" "&quot;")])
        s) s)))

;; ---------------------------------------------------------------------------------------------
;; the kinds

(define (domain? r) (not (member (hash-ref r 'resourceType) not-domain-resources)))
(define (structure-definition? r) (equal? (hash-ref r 'resourceType) "StructureDefinition"))

;; ---- the guide's other resources, asked for --------------------------------------------------
;; A fragment that names another resource of the guide asks for it here, so that what it read is
;; recorded (reads.rkt): every resource, those of a type, one by its canonical, one by "Type/id".

;; guide-all : Site -> (listof Resource)
(define (guide-all s) (read! 'all) (site-guide-resources s))

;; guide-of-type : Site string -> (listof Resource)   in the guide's order
(define (guide-of-type s type)
  (read! (cons 'type type))
  (filter (lambda (x) (equal? (hash-ref x 'resourceType #f) type)) (site-guide-resources s)))

;; the guide's resources by canonical and by "Type/id", made once a Site (of two with one key, the later)
(define by-url-tables (make-weak-hasheq))
(define by-ref-tables (make-weak-hasheq))

;; looked-up : Resource|#f -> Resource|#f   a guide resource found by a look-up, telling what is
;; read of it (reads.rkt `observed`)
(define (looked-up g)
  (and g (if (recording?) (observed g (format "~a/~a" (hash-ref g 'resourceType #f) (hash-ref g 'id #f))) g)))

;; guide-by-url : Site string -> Resource|#f   the guide's resource with this canonical
(define (guide-by-url s url)
  (read! (cons 'held url))
  (looked-up
   (hash-ref (hash-ref! by-url-tables s
                        (lambda () (for/hash ([g (in-list (site-guide-resources s))] #:when (hash-ref g 'url #f))
                                     (values (hash-ref g 'url) g))))
             url #f)))

;; guide-by-ref : Site string -> Resource|#f   the guide's resource "Type/id"
(define (guide-by-ref s ref)
  (read! (cons 'held ref))
  (looked-up
   (hash-ref (hash-ref! by-ref-tables s
                        (lambda () (for/hash ([g (in-list (site-guide-resources s))])
                                     (values (format "~a/~a" (hash-ref g 'resourceType #f) (hash-ref g 'id #f)) g))))
             ref #f)))

;; standards-display : string|#f -> string   how the IG Publisher names a standards status (its
;; StandardsStatus.toDisplay, which writes "Trial Use" where the code system says "Trial-Use")
(define (standards-display code)
  (match code
    [(== (code:standards-status "draft")) "Draft"]
    [(== (code:standards-status "normative")) "Normative"]
    [(== (code:standards-status "informative")) "Informative"]
    [(== (code:standards-status "external")) "External"]
    [(== (code:standards-status "deprecated")) "Deprecated"]
    ["withdrawn" "Withdrawn"]
    [_ "Trial Use"]))

;; maturity : Maker   the maturity banner (genFmmBanner): empty for a resource of no maturity
(define (maturity p r s)
  (and ((site-readable? s) r)
       (let ([fmm (fmm-text p)])
         (if fmm
             (phrase "FMM_TABLE" fmm (string-append (site-spec-path s) "/")
                     (standards-display (raw-standards-status p)))
             ""))))

(define (fmm-text p) (let ([f (published-fmm p)]) (and f (format "~a" f))))
;; raw-standards-status : Published -> string|#f   the standards status the resource carries
;; (as published: propagated from the guide where it states none), not the colour's fallback
(define (raw-standards-status p) (published-ss p))

;; status : Maker   the status table (genStatus, StatusRenderer.render), for a domain resource
;; the IG Publisher can read. Its class attribute is written as the IG Publisher writes it, a
;; quote out of place and all.
(define (status p r s)
  (and (domain? r) ((site-readable? s) r)
       (let* ([info (status-object p (site-ig s))]
              [src (site-spec-path s)]
              [fmm (hash-ref info 'fmm #f)]
              [owner (hash-ref info 'owner #f)]
              [link (hash-ref info 'link #f)]
              [pub (phrase "MATURITY_PUBLISHER" (escape-xml owner))])
         (string-append
          "<table role=\"presentation\" class=\" data-fhir=\"generated-heirarchy\"" (hash-ref info 'class) "\"><tr>"
          (if link
              (string-append "<td><a href=\"" (owner-link link) "\">" pub "</a></td><td>")
              (string-append "<td>" pub "</td><td>"))
          "<a href=\"" src "/versions.html#maturity\">" (phrase "MATURITY_STATUS" (hash-ref info 'status #f)) "</a>: "
          "</td><td>"
          "<a href=\"" src "/versions.html#maturity\">" (phrase "MATURITY_MATURITY" (or fmm (phrase "_NA"))) "</a>"
          "</td><td>"
          "<a href=\"" src "/versions.html#std-process\">"
          (phrase "MATURITY_STDS_STATUS" (if fmm (raw-standards-status p) (phrase "_NA"))) "</a>"
          "</td></tr></table>\r\n"))))

;; owner-link : string -> string   (StatusRenderer.checkLink)
(define (owner-link link)
  (cond
    [(regexp-match? #px"^(https?|ftp):[^ ]+$" link) link]
    [(string-prefix? link "www.") (string-append "http://" link)]
    [(and (string-contains? link "@") (not (string-prefix? link "mailto:"))) (string-append "http://" link)]
    [else link]))

;; validate : Maker   how to validate against the resource (genValidation): for an example the
;; command line the site's script fills in, for a profile the validator's command
(define (validate p r s)
  (define id (format "~a-~a" (hash-ref r 'resourceType) (hash-ref r 'id)))
  (define pkg (string-append (site-package-id s) "#" (site-version s)))
  (cond
    [((site-example? s) r)
     (string-append "<p data-fhir=\"generated\"><b>Validation Links:</b></p><ul><li>"
                    "<a href=\"https://confluence.hl7.org/display/FHIR/Using+the+FHIR+Validator\">Validate using FHIR Validator</a>"
                    " (Java): <code id=\"vl-" (escape-xml id) "\" data-fhir-validate-ig=\"" (escape-xml pkg) "\">$cmd$</code></li></ul>\r\n")]
    [(structure-definition? r)
     (string-append "<p data-fhir=\"generated\">Validate this resource:</b></p><ul><li>"
                    "<a href=\"https://confluence.hl7.org/display/FHIR/Using+the+FHIR+Validator\">Validate using FHIR Validator</a>"
                    " (Java): <code>java -jar [path]/org.hl7.fhir.validator.jar -ig " pkg " -profile "
                    (hash-ref r 'url "") " [resource-to-validate]</code></li></ul>\r\n")]
    [else ""]))

;; history : Maker   the resource's history from the guide's Provenance records (HistoryGenerator).
;; A guide with none for the resource writes an empty fragment; one with some is not made here.
(define (history p r s) "")

;; contained-index : Maker   the index of the resource's contained resources that have pages of
;; their own (genContainedIndex): empty for a resource that contains none
(define (contained-index p r s)
  (and (null? (hash-ref r 'contained '())) ""))

;; ---------------------------------------------------------------------------------------------
;; a StructureDefinition's own fragments (StructureDefinitionRenderer)

(define (sd-only f) (lambda (p r s) (and (structure-definition? r) (f p r s))))

;; display-date-time : string -> string   a date or dateTime as the IG Publisher's renderers write
;; one (DataRenderer.displayDateTime, technical mode, the publisher's formats "yyyy-MM-dd" and
;; "yyyy-MM-dd HH:mm:ssZZZ"): a year or a month as written, a time in its own zone
(define (display-date-time v)
  (match v
    [(pregexp #px"^(\\d{4}-\\d{2}-\\d{2})T(\\d{2}:\\d{2}:\\d{2})(?:[.]\\d+)?(Z|[+-]\\d{2}:\\d{2})$" (list _ d t z))
     (string-append d " " t (if (equal? z "Z") "+0000" (string-replace z ":" "")))]
    [_ v]))

;; md : Published string -> string   a markdown element as the renderers write it
;; (BaseRenderer.processMarkdown: `||` is a paragraph break, then CommonMark). Its `[[[links]]]`
;; and links relative to the core specification are not resolved here.
(define (md text)
  (if (not text) "" (or (commonmark->html (string-replace text "||" "\r\n\r\n")) "")))

;; md-unsupported? : string|#f -> boolean   markdown with what `md` does not do
(define (md-unsupported? text) (and text (string-contains? text "[[[")))

;; header : Maker   the profile's url, description, what it builds on, when it was published
(define (header p r s)
  (and (not (md-unsupported? (hash-ref p 'description #f)))
       (string-append
        "<p class=\"profile-url-label\">\r\n" (phrase "SDR_OFF_URL") ":\r\n" "</p>\r\n"
        "<pre class=\"profile-url\">" (hash-ref p 'url "null") "</pre>\r\n"
        "<div class=\"profile-description\">\r\n" (md (hash-ref p 'description #f)) "</div>\r\n"
        (if (equal? (hash-ref p 'derivation #f) (code:type-derivation-rule "constraint"))
            (string-append
             "<p class=\"profile-derivation\">\r\n"
             (let* ([b (hash-ref p 'baseDefinition #f)] [d (and b ((site-definitions s) b))])
               (if d
                   (string-append (phrase "STRUC_DEF_PROFILE_BUILDS") " <a href=\"" (escape-xml (def-path d)) "\">"
                                  (or (hash-ref (def-resource d) 'name #f) "null") "</a>.")
                   (string-append (phrase "STRUC_DEF_PROFILE_BUILDS") " " (or b "null") ".")))
             "</p>\r\n")
            "")
        "<p class=\"profile-publication\">\r\n"
        (phrase "SD_SUMMARY_PUBLICATION" (display-date-time (hash-ref p 'date "")) (hash-ref p 'status "null")
                (hash-ref p 'publisher "null"))
        "\r\n</p>\r\n")))

;; dense : string -> string   a package's id with "hl7.fhir." taken off
(define (dense id) (if (string-prefix? id "hl7.fhir") (substring id 9) id))

;; crumbs : Maker   the profile and what it builds on, each with the package it came from, down to
;; the first specialization
(define (crumbs p r s)
  (define defs (site-definitions s))
  (string-join
   (cons (hash-ref p 'name "null")
         (let loop ([d (let ([b (hash-ref p 'baseDefinition #f)]) (and b (defs b)))])
           (if (not d) '()
               (let ([t (def-resource d)])
                 (cons (string-append
                        (if (def-package-id d)
                            (format "<a href=\"~a\">~a</a>:" (or (def-package-web d) "null") (dense (def-package-id d)))
                            "")
                        (format "<a href=\"~a\">~a</a>" (or (def-path d) "null") (hash-ref t 'name "null")))
                       (if (equal? (hash-ref t 'derivation #f) (code:type-derivation-rule "specialization"))
                           '()
                           (loop (let ([b (hash-ref t 'baseDefinition #f)]) (and b (defs b))))))))))
   " -&lt; "))

;; typename : Maker   what kind of definition this is
(define (typename p r s)
  (define constraint? (equal? (hash-ref p 'derivation #f) (code:type-derivation-rule "constraint")))
  (cond
    [(or (eq? (extension-value p ext:obligation-profile-flag) #t) (eq? (extension-value p ext:obligation-profile) #t))
     (phrase "SDT_OBLIGATION_PROFILE")]
    [(equal? (hash-ref p 'type #f) "Extension") (phrase "SDT_EXTENSION")]
    [else
     (match (hash-ref p 'kind #f)
       [(== (code:structure-definition-kind "complex-type")) (phrase (if constraint? "SDT_DT_PROF" "SDT_DT"))]
       [(== (code:structure-definition-kind "logical")) (phrase (if constraint? "SDT_LM_PROF" "SDT_LM"))]
       [(== (code:structure-definition-kind "primitive-type")) (phrase (if constraint? "SDT_PT_PROF" "SDT_PT"))]
       [(== (code:structure-definition-kind "resource")) (phrase (if constraint? "SDT_RES_PROF" "SDT_RES"))]
       [_ (phrase "SDT_DEF")])]))

;; experimental-warning : Maker   a banner for an experimental or draft definition
(define (experimental-warning p r s)
  (cond
    [(eq? (hash-ref p 'experimental #f) #t)
     (string-append "<div><div style=\"border: 1px solid maroon; padding: 10px; background-color: #fffbf7; min-height: 160px;\">\r\n"
                    "<img src=\"assets/images/dragon.png\" width=\"150\" style=\"float:left; mix-blend-mode: multiply; margin-right: 10px;\" title=\"Here Be Dragons!\" height=\"150\"/>\r\n"
                    "<p><b>" (phrase "SDR_EXPERIMENTAL") "</b></p></div></div>")]
    [(equal? (hash-ref p 'status #f) (code:publication-status "draft"))
     (string-append "<div><div style=\"border: 1px solid maroon; padding: 10px; background-color: #efefef; min-height: 60px;\">\r\n"
                    "<p><b>" (phrase "SDR_DRAFT") "</b></p></div></div>")]
    [else ""]))

;; other-versions : Maker   the definition in other FHIR versions: none are made here
(define (other-versions p r s) "")

;; present : Resource -> string   a canonical resource's title, else its name
(define (present r) (or (hash-ref r 'title #f) (hash-ref r 'name #f) ""))

;; uses : Maker   the guide's structures built on this one, and those that use it as a type's
;; profile (scanned among the guide's own definitions, in url order). A profile named there is
;; compared as the IG Publisher holds it by then: pinned to its version when the guide asks
(define (uses p r s)
  (define pin (ig-parameter (site-ig s) (code:ig-parameters "pin-canonicals")))
  (define url (hash-ref p 'url #f))
  (define (this? u) (and (string? u) (equal? (car (string-split u "|")) url)))
  (define others
    (sort (guide-of-type s "StructureDefinition") string<? #:key (lambda (x) (hash-ref x 'url ""))))
  (define (listed rs)
    (string-join
     (for/list ([x (in-list rs)])
       (format "<a href=\"~a\">~a</a>" (escape-xml (format "StructureDefinition-~a.html" (hash-ref x 'id))) (escape-xml (present x))))
     ", "))
  (define derived (filter (lambda (x) (this? (hash-ref x 'baseDefinition #f))) others))
  (define users
    (filter (lambda (x)
              (for*/or ([e (in-list (hash-ref (hash-ref x 'differential (hasheq)) 'element '()))]
                        [t (in-list (hash-ref e 'type '()))])
                (member url (map (lambda (u) (pinned (site-definitions s) pin u)) (hash-ref t 'profile '())))))
            others))
  (string-append
   (if (null? derived) "" (string-append "<p>\r\n" (phrase "STRUC_DEF_DERIVED_PROFILE") " " (listed derived) "</p>\r\n"))
   (if (null? users) "" (string-append "<p>\r\n" (phrase "STRUC_DEF_REFER_PROFILE") " " (listed users) "</p>\r\n"))))

;; ctxts : Maker   where an extension may be used, as a list
(define (ctxts p r s)
  (and (for/and ([c (in-list (hash-ref p 'context '()))]) (not (hash-has-key? c 'extension)))
       (compose-xhtml
        (el "ul" '()
            (for/list ([c (in-list (hash-ref p 'context '()))])
              (el "li" '() (list (txt (hash-ref c 'type "")) (txt " ") (txt (hash-ref c 'expression "")))))))))

;; sd-use-context : Maker   the same, in words (useContext); a deprecated or modifier extension,
;; and a context restricted to some FHIR versions, are not written here
(define (sd-use-context p r s)
  (define cs (hash-ref p 'context '()))
  (define defs (site-definitions s))
  (and (not (equal? (extension-value p ext:structuredefinition-standards-status) (code:standards-status "deprecated")))
       (not (modifier-extension? p))
       (for/and ([c (in-list cs)]) (not (hash-has-key? c 'extension)))
       (compose-xhtml
        #:pretty? #t
        (append
         (if (null? cs)
             (list (el "p" '() (list (txt (phrase "SDR_EXT_ANY")))))
             (list (el "p" '() (list (txt (phrase "SDR_EXT_ELEM"))))
                   (el "ul" '() (for/list ([c (in-list cs)]) (context-item c defs (site-spec-path s))))))
         (let ([inv (hash-ref p 'contextInvariant '())])
           (cond
             [(null? inv) '()]
             [(null? (cdr inv))
              (list (el "p" '() (list (txt (phrase "SDR_EXT_CTXT_PATH")) (txt ": ")))
                    (el "p" '() (list (el "code" '() (list (txt (car inv)))))))]
             [else
              (list (el "p" '() (list (txt (phrase "SDR_EXT_CTXT_PATHS")) (txt ": ")))
                    (el "ul" '() (for/list ([i (in-list inv)]) (el "li" '() (list (el "code" '() (list (txt i))))))))]))))))

(define (modifier-extension? p)
  (for/or ([e (in-list (hash-ref (hash-ref p 'snapshot (hash-ref p 'differential (hasheq))) 'element '()))])
    (and (equal? (hash-ref e 'path #f) "Extension") (eq? (hash-ref e 'isModifier #f) #t))))

;; context-item : json Definitions string -> Node   one place an extension may be used
(define (context-item c defs spec-path)
  (define expr (hash-ref c 'expression ""))
  (match (hash-ref c 'type #f)
    [(== (code:extension-context-type "element"))
     (define tn (car (string-split expr ".")))
     (define t (defs (string-append "http://hl7.org/fhir/StructureDefinition/" tn)))
     (define root? (and (not (string-contains? expr ".")) t
                        (equal? (hash-ref (def-resource t) 'kind #f) (code:structure-definition-kind "resource"))))
     (el "li" '()
         (list (el "code" '() (list (if (and t (def-path t)) (el "a" (list (cons "href" (def-path t))) (list (txt expr))) (txt expr))))
               (txt (string-append " " (phrase (if root? "SDR_EXT_ROOT_ELEMENTS" "SDR_EXT_ELEMENTS"))))))]
    [(== (code:extension-context-type "extension"))
     (define t (defs expr))
     (el "li" '()
         (list (txt (phrase "SDR_EXT_EXT")) (txt ": ")
               (if (and t (def-path t))
                   (el "a" (list (cons "href" (def-path t))) (list (txt (present (def-resource t)))))
                   (el "code" '() (list (txt expr))))))]
    [(== (code:extension-context-type "fhirpath"))
     (el "li" '() (list (el "a" (list (cons "href" (string-append spec-path "/fhirpath.html"))) (list (txt (phrase "SDR_EXT_PATH")))) (txt expr)))]
    [_ (el "li" '() (list (txt "?type?: ") (txt expr)))]))

;; ---------------------------------------------------------------------------------------------
;; a canonical resource's summary table (CanonicalRenderer.summaryTable)

;; the code system that names HL7's work groups, as the publisher looks it up
(define work-group-system "http://terminology.hl7.org/CodeSystem/hl7-work-group")

(define (canonical? r) (hash-has-key? r 'url))

;; status-description : Published -> string   (CanonicalRenderer.describeStatus)
(define (status-description p)
  (define sfx (string-append " as of " (display-date-time (hash-ref p 'date ""))))
  (string-append
   (match (hash-ref p 'status #f)
     [(== (code:publication-status "active")) (string-append (if (eq? (hash-ref p 'experimental #f) #t) "Experimental" "Active") sfx)]
     [(== (code:publication-status "draft")) (string-append "Draft" sfx)]
     [(== (code:publication-status "retired")) (string-append "Retired" sfx)]
     [_ (string-append "Unknown" sfx)])
   (let ([ss (published-ss p)])
     (if (not ss) ""
         (let ([pfx (string-append " (<a href=\"http://hl7.org/fhir/codesystem-standards-status.html#" ss "\">Standards Status</a>: ")])
           (match ss
             [(== (code:standards-status "deprecated")) (string-append pfx "<span style=\"color: maroon; font-weight: bold\">Deprecated</span>)")]
             [(or (== (code:standards-status "draft")) (== (code:standards-status "normative")) (== (code:standards-status "trial-use"))
                  (== (code:standards-status "informative")) (== (code:standards-status "external")))
              (string-append pfx (standards-display ss) ")")]
             [_ ""]))))))

;; publisher-links : Published -> string   the publisher and each contact (buildPublisherLinks)
(define (publisher-links p)
  (define contacts (hash-ref p 'contact '()))
  (define publisher (hash-ref p 'publisher #f))
  (define use-name? (for/or ([c (in-list contacts)]) (not (hash-has-key? c 'name))))
  (string-join
   (append
    (if use-name? '() (list (escape-xml publisher)))
    (for/list ([c (in-list contacts)])
      (contact-text (or (hash-ref c 'name #f) publisher) (hash-ref c 'telecom '()))))
   ". "))

;; contact-text : string (listof json) -> string   (renderContact)
(define (contact-text name telecom)
  (define (of system t) (and (equal? (hash-ref t 'system #f) system) (hash-ref t 'value #f)))
  (define urls (filter values (map (lambda (t) (of (code:contact-point-system "url") t)) telecom)))
  (string-append
   (if (= (length urls) 1) (format "<a href=\"~a\">~a</a>" (escape-xml (car urls)) (escape-xml name)) "")
   (apply string-append
          (for/list ([t (in-list telecom)])
            (string-append
             ", "
             (cond [(and (of (code:contact-point-system "url") t) (> (length urls) 1)) (format "<a href=\"~a\">Link</a>" (escape-xml (hash-ref t 'value)))] [else ""])
             (cond [(of (code:contact-point-system "email") t) => (lambda (v) (format "<a href=\"mailto:~a\">Email</a>" (escape-xml v)))] [else ""])
             (cond [(of (code:contact-point-system "phone") t) => escape-xml] [else ""])
             (cond [(of (code:contact-point-system "fax") t) => (lambda (v) (string-append "Fax:" (escape-xml v)))] [else ""]))))))

;; committee-link : Published Site -> string   the work group, linked to its code in HL7's code
;; system when that is at hand (renderCommitteeLink)
(define (committee-link p s)
  (define code (extension-value p ext:structuredefinition-wg))
  (define d ((site-definitions s) work-group-system))
  (define (find cs) (for/or ([c (in-list cs)]) (if (equal? (hash-ref c 'code #f) code) c (find (hash-ref c 'concept '())))))
  (define concept (and d (def-path d) (find (hash-ref (def-resource d) 'concept '()))))
  (if concept
      (format "<a href=\"~a#~a-~a\">~a</a>" (def-path d) (hash-ref (def-resource d) 'id) code (hash-ref concept 'display "null"))
      (or code "null")))

;; summary-table : Published Resource Site -> string   the table of a canonical resource's metadata
(define (summary-table p r s [specific (lambda (p) "")])
  (define (row label value [lead " "]) (string-append lead "<tr><td>" label ":</td><td>" value "</td></tr>\r\n"))
  (define name (hash-ref p 'name #f))
  (define title (hash-ref p 'title #f))
  (define formats (site-formats s))
  (string-append
   "<table class=\"grid\" data-fhir=\"generated-heirarchy\">\r\n<tbody>\r\n"
   (row (phrase "GENERAL_DEFINING_URL") (escape-xml (hash-ref p 'url #f)) "")
   (if (hash-ref p 'version #f) (row (phrase "GENERAL_VER") (escape-xml (hash-ref p 'version))) "")
   (row (phrase "GENERAL_NAME") (escape-xml name))
   (if (and title (not (and name (string-ci=? title name)))) (row (phrase "GENERAL_TITLE") (escape-xml title)) "")
   (if (hash-ref p 'status #f) (row (phrase "GENERAL_STATUS") (status-description p)) "")
   (if (hash-ref p 'description #f) (row (phrase "GENERAL_DEFINITION") (md (hash-ref p 'description))) "")
   (specific p)
   (if (hash-ref p 'publisher #f) (row (phrase "CANON_REND_PUBLISHER") (publisher-links p)) "")
   (if (extension-value p ext:structuredefinition-wg) (row (phrase "CANON_REND_COMMITTEE") (committee-link p s)) "")
   (if (hash-ref p 'copyright #f) (row (phrase "GENERAL_COPYRIGHT") (md (hash-ref p 'copyright))) "")
   (if (fmm-text p)
       (string-append " <tr><td><a class=\"fmm\" href=\"http://hl7.org/fhir/versions.html#maturity\" title=\"Maturity Level\">"
                      (phrase "CANON_REND_MATURITY") "</a>:</td><td>" (fmm-text p) "</td></tr>\r\n")
       "")
   (if (null? formats) ""
       (let ([file (or ((site-property s) r "format") (format "~a-~a.{{[fmt]}}.html" (hash-ref r 'resourceType) (hash-ref r 'id)))])
         (row (phrase "CANON_REND_SOURCE_RES")
              (string-join
               (for/list ([f (in-list '("xml" "json" "ttl"))] [label (in-list (list (phrase "GENERAL_XML") (phrase "CANON_REND_JSON") (phrase "CANON_REND_TURTLE")))]
                          #:when (member f formats))
                 (format "<a href=\"~a\">~a</a>" (replaced file r (hash) f) label))
               " / "))))
   "</tbody></table>\r\n"))

;; code-system-rows : Published -> string   what a code system's table says besides
(define (code-system-rows p)
  (define content (hash-ref p 'content #f))
  (if (not content) ""
      (string-append " <tr><td>" (phrase "GENERAL_CONTENT") ":</td><td>" (content-display content) ": "
                     (match content
                       [(== (code:codesystem-content-mode "complete")) (phrase "CODE_SYS_COMPLETE")]
                       [(== (code:codesystem-content-mode "not-present")) (phrase "CODE_SYS_NOTPRESENT")]
                       [(== (code:codesystem-content-mode "example")) (phrase "CODE_SYS_EXAMPLE")]
                       [(== (code:codesystem-content-mode "fragment")) (phrase "CODE_SYS_FRAGMENT")]
                       [_ (string-append "?? illegal content status value " content)])
                     "</td></tr>\r\n")))

;; content-display : string -> string   a content mode as Java's enum names it
(define (content-display c)
  (match c
    [(== (code:codesystem-content-mode "not-present")) "Not Present"]
    [_ (string-titlecase c)]))

;; summary-kinds: what each type writes as its summary and its summary table (the publisher's
;; generateOutputs… by type); #f where this toolkit does not make it yet
(define (summary-of p r s)
  (match (hash-ref r 'resourceType)
    ["StructureDefinition" ((profile-summary #f) p r s)]
    ["OperationDefinition" "<p><i>Not Done Yet</i></p>"]
    ["ConceptMap" ((not-yet "yet to be done: concept map summary") p r s)]
    ["CodeSystem" (and (not (hash-has-key? p 'supplements)) (not (code-system-oid? p)) (not (hash-has-key? p 'valueSet))
                       (summary-table p r s code-system-rows))]
    ["ValueSet" (and (not (value-set-oid? p)) (summary-table p r s))]
    [(or "ImplementationGuide" "CapabilityStatement" "Library" "ExampleScenario") #f]
    [_ (and (canonical? r) (summary-table p r s))]))

(define (summary-table-of p r s)
  (if (structure-definition? r) (summary-table p r s) (summary-of p r s)))

;; an OID in a value set's or code system's identifiers: its table says it, which is not made here
(define (value-set-oid? p)
  (for/or ([i (in-list (hash-ref p 'identifier '()))])
    (let ([v (hash-ref i 'value "")]) (and (string? v) (string-prefix? v "urn:oid:")))))
(define code-system-oid? value-set-oid?)

;; not-yet : string -> Maker   what the IG Publisher itself writes for a view it does not make yet
;; (fragmentError: its words in maroon)
(define ((not-yet words) p r s)
  (string-append "<p><span style=\"color: maroon; font-weight: bold\">" (escape-xml words) "</span></p>\r\n"))

;; sd-xref : Maker   what in the guide uses the definition (StructureDefinitionRenderer.references):
;; profiles built on it, that draw in its obligations, impose it or comply with it, that use it as a
;; type's profile or a reference's target; the guide's resources that claim it or carry it as an
;; extension; search parameters over it as an extension; capability statements that name it. Read
;; among the guide's own resources (the IG Publisher reads its whole context too: no definition of
;; a package names a guide's profile). Not made here: a profile with its original source stated
;; (`web-source`, `meta.source`), a resource no core type defines, a Composition profile whose
;; constraints say what its sections hold (the renderer's composition summary), and the older
;; tools-package copy of `inherit-obligations`, whose id the generated catalogue gives the newer.
(define (sd-xref p r s)
  (define url (hash-ref p 'url #f))
  (define (this? u) (and (string? u) (equal? (regexp-replace #rx"[|].*$" u "") url)))
  (define resources (filter (lambda (x) (not (equal? (hash-ref x 'resourceType #f) "ImplementationGuide")))
                            (guide-all s)))
  (define (of-type t) (filter (lambda (x) (equal? (hash-ref x 'resourceType #f) t)) resources))
  (define (page x) (format "~a-~a.html" (hash-ref x 'resourceType) (hash-ref x 'id)))
  (define sds (of-type "StructureDefinition"))
  (define (table pairs) (for/fold ([h (hash)]) ([pr (in-list pairs)]) (hash-set h (car pr) (cdr pr))))
  (define (where keep) (table (for/list ([x (in-list sds)] #:when (keep x)) (cons (page x) (present x)))))
  (define (by-extension ext)
    (where (lambda (x) (for/or ([v (in-list (extension-values x ext))]) (this? v)))))
  (define (types-of x)
    (for*/list ([e (in-list (hash-ref (hash-ref x 'differential (hasheq)) 'element '()))]
                [t (in-list (hash-ref e 'type '()))])
      t))
  (define base (where (lambda (x) (this? (hash-ref x 'baseDefinition #f)))))
  (define invoked (by-extension ext:inherit-obligations))
  (define imposed (by-extension ext:structuredefinition-imposeProfile))
  (define complied (by-extension ext:structuredefinition-compliesWithProfile))
  (define refs
    (where (lambda (x) (for/or ([t (in-list (types-of x))])
                         (or (this? (hash-ref t 'code #f)) (ormap this? (hash-ref t 'profile '())))))))
  (define trefs
    (where (lambda (x) (for/or ([t (in-list (types-of x))]) (ormap this? (hash-ref t 'targetProfile '()))))))
  (define examples
    (table (take-up-to (for/list ([x (in-list resources)] #:when (uses-definition? x this?))
                         (cons (page x) (resource-title x)))
                       50)))
  (define needle (string-append "extension('" (or url "") "')"))
  (define searches
    (table (for/list ([x (in-list (of-type "SearchParameter"))]
                      #:when (let ([e (hash-ref x 'expression #f)]) (and (string? e) (string-contains? e needle))))
             (cons (page x) (present x)))))
  (define cap-stmts
    (table (for/list ([x (in-list (of-type "CapabilityStatement"))]
                      #:when (for*/or ([rest (in-list (hash-ref x 'rest '()))]
                                       [res (in-list (hash-ref rest 'resource '()))])
                               (or (this? (hash-ref res 'profile #f)) (ormap this? (hash-ref res 'supportedProfile '())))))
             (cons (page x) (present x)))))
  (define type (typename p r s))
  (define (item key words h)
    (if (hash-empty? h) ""
        (string-append " <li>" (escape-xml (phrase words type)) ": " (ref-list h key) "</li>\r\n")))
  (and (not (extension-value p ext:web-source))
       (not (hash-ref (hash-ref p 'meta (hasheq)) 'source #f))
       (not (composition-summary? p))
       (string-append
        "<p><b>" (phrase "SDR_USAGE") ":</b></p>\r\n<ul>\r\n"
        (item "base" "SDR_DERIVED" base) (item "invoked" "SDR_DRAW_IN" invoked)
        (item "imposed" "SDR_IMPOSE" imposed) (item "compliedWith" "SDR_COMPLY" complied)
        (item "ref" "SDR_USE" refs) (item "tref" "SDR_REFER" trefs) (item "ex" "SDR_EXAMPLE" examples)
        (item "sp" "SDR_SEARCH" searches) (item "cst" "SDR_CAPSTMT" cap-stmts)
        (if (andmap hash-empty? (list base refs trefs examples invoked imposed complied))
            (string-append " <li>" (escape-xml (phrase "SDR_NOT_USED" type)) "</li>\r\n")
            "")
        "</ul>\r\n"
        (phrase "SD_XIG_LINK" (site-package-id s) (hash-ref p 'id "")))))

;; value-set-xref : Maker   what in the guide uses the value set (ValueSetRenderer.xref): the
;; value sets that include or exclude it (once each), the profiles that bind it in their
;; differential, the questionnaires that offer it as an item's answers, the plans whose triggers
;; filter by it — each kind by url — else the sentence that it is not used here. Read among the
;; guide's own resources (the IG Publisher reads its whole context for profiles too; no package's
;; profile binds a guide's value set).
;; value-set-expansion : boolean -> Maker   the `expansion` fragment (and `-oids`): a value set as
;; expanded for its page (PublisherGenerator: expandVS, hierarchical, in the page's language),
;; rendered for an end user; a retired value set is said not to be expanded. A value set the cache
;; holds no expansion of is not made here yet.
(define ((value-set-expansion oids?) p r s)
  (cond
    [(and (not oids?) (structure-definition? r)) (structure-expansion p r s)]
    [else (value-set-expansion* oids? p r s)]))
(define (value-set-expansion* oids? p r s)
  (and (equal? (hash-ref r 'resourceType #f) "ValueSet")
       (cond
         [(equal? (hash-ref r 'status #f) (code:publication-status "retired"))
          "<p style=\"color: maroon\">Expansions are not generated for retired value sets</p>"]
         [((site-expanded s) (hash-ref r 'url "") (let ([ls (site-languages s)]) (if (pair? ls) (car ls) "en")))
          => (lambda (e)
               (compose-xhtml (valueset-expansion (hash-remove (hash-remove (car e) 'compose) 'text) (cdr e)
                                                  (site-definitions s) #:fetched (site-fetched-value-set s) #:oids? oids?)
                              #:xml? #t #:pretty? #f))]
         [else #f])))

;; structure-expansion : Maker   a profile with every profiled type opened (profile-expansion.rkt):
;; the definitions of the guide's own structures are read as the Site draws them (with their
;; snapshots), every other one as its package has it
(define (structure-expansion p r s)
  (define sd (drawn-snapshot s r))
  (define defs (site-definitions s))
  (define (own c) (let ([x (guide-by-url s c)]) (and x (structure-definition? x) x)))
  (define (structure u)
    (define c (canonical-url u))
    (cond [(own c) => (lambda (x) (drawn-snapshot s x))]
          [(defs u) => (lambda (d) (let ([x (def-resource d)]) (and (equal? (hash-ref x 'resourceType #f) "StructureDefinition") x)))]
          [else #f]))
  (and sd (hash-ref sd 'snapshot #f)
       (profile-expansion sd defs (string-append (site-spec-path s) "/") structure
                          #:code-display (site-code-display s) #:fetched-value-set (site-fetched-value-set s))))

(define (value-set-xref p r s)
  (define urls (filter string? (list (hash-ref r 'url #f)
                                     (and (hash-ref r 'url #f) (hash-ref r 'version #f)
                                          (string-append (hash-ref r 'url) "|" (hash-ref r 'version))))))
  (define (this? u) (and (string? u) (member u urls) #t))
  (define (of-type t)
    (sort (guide-of-type s t)
          string<? #:key (lambda (x) (let ([u (hash-ref x 'url #f)]) (if (string? u) u "")))))
  (define (page x) (format "~a-~a.html" (hash-ref x 'resourceType) (hash-ref x 'id)))
  (define (entry words x)
    (string-append " <li>" words "<a href=\"" (page x) "\">" (escape-xml (present x)) "</a></li>\r\n"))
  (define (composes? x side)
    (for*/or ([c (in-list (hash-ref (hash-ref x 'compose (hasheq)) side '()))]
              [v (in-list (hash-ref c 'valueSet '()))])
      (this? v)))
  (define (binds? x)
    (for/or ([e (in-list (hash-ref (hash-ref x 'differential (hasheq)) 'element '()))])
      (this? (hash-ref (hash-ref e 'binding (hasheq)) 'valueSet #f))))
  (define (answers? items)
    (for/or ([i (in-list items)])
      (or (this? (hash-ref i 'answerValueSet #f)) (answers? (hash-ref i 'item '())))))
  (define (triggers? x)
    (for*/or ([a (in-list (hash-ref x 'action '()))]
              [t (in-list (hash-ref a 'trigger '()))]
              [d (in-list (hash-ref t 'data '()))]
              [f (in-list (hash-ref d 'codeFilter '()))])
      (this? (hash-ref f 'valueSet #f))))
  (define entries
    (append
     (append* (for/list ([x (in-list (of-type "ValueSet"))])
                (append (if (composes? x 'include)
                            (list (entry (string-append (phrase "VALUE_SET_INCLUDED_INTO") " ") x)) '())
                        (if (composes? x 'exclude)
                            (list (entry (string-append (phrase "VALUE_SET_EXCLUDED_FROM") " ") x)) '()))))
     (for/list ([x (in-list (of-type "StructureDefinition"))] #:when (binds? x)) (entry "" x))
     (for/list ([x (in-list (of-type "Questionnaire"))] #:when (answers? (hash-ref x 'item '()))) (entry "" x))
     (for/list ([x (in-list (of-type "PlanDefinition"))] #:when (triggers? x))
       (entry (string-append (phrase "VSR_TRIGGER") " ") x))))
  (and (equal? (hash-ref r 'resourceType #f) "ValueSet")
       (string-append
        "\r\n"
        (if (null? entries)
            (string-append "<p>" (escape-xml (phrase "VALUE_SET_USED_ELSEWHERE")) "</p>\r\n")
            (string-append "<ul>\r\n" (apply string-append entries) "</ul>\r\n"))
        (change-summary p r s))))

;; profile-summary : boolean -> Maker   what a profile says, counted and listed
;; (StructureDefinitionRenderer.summary): over its differential's elements below the root, how many
;; are required (those under an optional ancestor in the snapshot counted apart, as nested), must be
;; supported, are fixed or are prohibited; the profiles its types and references name (not the
;; specification's own types and resources); the extensions it uses; the slicings it defines; and
;; its maturity. `all?` names the anchor of the page's second copy. Not made: an extension's own
;; summary (its type and description, which no published guide here holds), and a profile with its
;; own summary text (the `structuredefinition-summary` extension).
(define ((profile-summary all?) p r s)
  (define defs (site-definitions s))
  (define pin (ig-parameter (site-ig s) (code:ig-parameters "pin-canonicals")))
  (define snapshot (let ([sd (drawn-snapshot s r)]) (if sd (hash-ref (hash-ref sd 'snapshot (hasheq)) 'element '()) '())))
  (define elements (hash-ref (hash-ref p 'differential (hasheq)) 'element '()))
  (define (str e k) (let ([v (hash-ref e k #f)]) (and (string? v) v)))
  ;; core-type? : a type the specification defines, by its name alone (fetchTypeDefinition: a
  ;; name with a `|version` names none, so a pinned core resource is listed)
  (define (core-type? name kinds)
    (let ([d (and (not (string-contains? name "|")) (defs (string-append "http://hl7.org/fhir/StructureDefinition/" name)))])
      (and d (member (str (def-resource d) 'kind) kinds)
           (equal? (str (def-resource d) 'derivation) (code:type-derivation-rule "specialization")))))
  (define (datatype? name) (core-type? name (list (code:structure-definition-kind "primitive-type") (code:structure-definition-kind "complex-type"))))
  (define (resource? name) (core-type? name (list (code:structure-definition-kind "resource"))))
  (define (tail40 u) (if (> (string-length u) 40) (substring u 40) ""))
  (define (path-of e) (or (str e 'path) ""))
  ;; nested? : whether the element sits under an optional element (parentChainHasOptional); an
  ;; element the snapshot does not derive from a base one (every element of a specialization) has
  ;; no snapshot pointer there, which the publisher reads as nested
  (define specialization? (equal? (str p 'derivation) (code:type-derivation-rule "specialization")))
  (define (nested? e)
    (define i (and (not specialization?)
                   (for/first ([x (in-list snapshot)] [k (in-naturals)] #:when (equal? (str x 'id) (str e 'id))) k)))
    (if (not i) #t
        (let loop ([i i])
          (define m (list-ref snapshot i))
          (cond
            [(not (string-contains? (path-of m) ".")) #f]
            [(eqv? (hash-ref m 'min #f) 0) #t]
            [else
             (define target (car (regexp-match #rx"^.*(?=[.])" (path-of m))))
             (define parent (for/last ([x (in-list snapshot)] [k (in-naturals)] #:when (and (< k i) (equal? (path-of x) target))) k))
             (if parent (loop parent) #t)]))))
  (define (web u) (let ([d (defs u)]) (and d (def-path d))))
  (define (describe-profile u)
    (cond
      [(and (string-prefix? u "http://hl7.org/fhir/StructureDefinition/")
            (let ([n (tail40 u)]) (or (datatype? n) (resource? n) (equal? n "Resource"))))
       #f]
      [(defs u) => (lambda (d) (format "<li><a href=\"~a\">~a <span style=\"font-size: 8px\">(~a)</span></a></li>\r\n"
                                      (escape-xml (or (def-path d) "")) (present (def-resource d)) u))]
      [else (string-append "<li>" (phrase "SD_SUMMARY_MISSING_PROFILE" u) "</li>")]))
  (define (summarise-extension us modifier?)
    (unless (= (length us) 1) (raise (exn:fail (string-append (phrase "SDR_MULTIPLE_PROFILES") " (#1)") (current-continuation-marks))))
    (define u (car us))
    (define d (defs u))
    (define flag (if modifier? (string-append " (<b>" (phrase "STRUC_DEF_MODIF") "</b>) ") ""))
    (cond
      [(not d) (string-append "<li>" (phrase "SD_SUMMARY_MISSING_EXTENSION" u) "</li>")]
      [(def-path d) (format "<li><a href=\"~a\">~a</a>~a</li>\r\n" (escape-xml (def-path d)) u flag)]
      [else (format "<li><a href=\"extension-~a.html\">~a</a>~a</li>\r\n" (string-downcase (or (str (def-resource d) 'id) "")) u flag)]))
  (define (describe-slice path slicing)
    (define ds (hash-ref slicing 'discriminator '()))
    (define rules (hash-ref slicing 'rules #f))
    (define s1 (if (eq? (hash-ref slicing 'ordered #f) #t) "ordered" ""))
    (define s2 (if (equal? rules (code:resource-slicing-rules "open")) s1
                   (let ([d (hash-ref (coding-of codes:resource-slicing-rules rules) 'display)])
                     (if (string=? s1 "") d (string-append s1 ", " d)))))
    (if (null? ds)
        (string-append "<li>" (phrase "SD_SUMMARY_SLICE_NONE" path) "</li>\r\n")
        ;; formatMessagePlural puts the count first, so the sentence reads it as the element and the
        ;; element as the discriminators (as the publisher writes it)
        (string-append "<li>" (phrase (if (= (length ds) 1) "SD_SUMMARY_SLICE_one" "SD_SUMMARY_SLICE_other") (length ds) path
                                      (string-join (for/list ([d (in-list ds)]) (format "~a:~a" (hash-ref d 'type "") (hash-ref d 'path ""))) ", "))
                       (if (string=? s2 "") "" (string-append " (" s2 ")")) "</li>\r\n")))
  (define (counted n key)
    (phrase key (number->string n) (if (> n 1) (string-append (phrase "STRUC_DEF_ELEMENT") "s") (phrase "STRUC_DEF_ELEMENT"))))
  (define (add xs x) (if (or (not x) (string=? x "") (member x xs)) xs (append xs (list x))))
  (define (body)
    (define-values (refs exts slices supports outright nested fixeds prohibits)
      (for/fold ([refs '()] [exts '()] [slices '()] [supports 0] [outright 0] [nested 0] [fixeds 0] [prohibits 0])
                ([e (in-list elements)] #:when (string-contains? (path-of e) "."))
        (define required? (eqv? (hash-ref e 'min #f) 1))
        (define nest? (and required? (nested? e)))
        (define-values (refs* exts*)
          (for/fold ([refs refs] [exts exts]) ([t (in-list (hash-ref e 'type '()))])
            (define profiles (map (lambda (u) (pinned defs pin u)) (hash-ref t 'profile '())))
            (define-values (refs1 exts1)
              (if (and (pair? profiles) (> (string-length (car profiles)) 40) (not (datatype? (tail40 (car profiles)))))
                  (cond [(string-suffix? (path-of e) ".extension") (values refs (add exts (summarise-extension profiles #f)))]
                        [(string-suffix? (path-of e) ".modifierExtension") (values refs (add exts (summarise-extension profiles #t)))]
                        [else (values (for/fold ([rs refs]) ([u (in-list profiles)]) (add rs (describe-profile u))) exts)])
                  (values refs exts)))
            (values (for/fold ([rs refs1]) ([u (in-list (hash-ref t 'targetProfile '()))]) (add rs (describe-profile (pinned defs pin u))))
                    exts1)))
        (define path (path-of e))
        (values refs* exts*
                (if (and (hash-has-key? e 'slicing) (not (string-suffix? path ".extension")) (not (string-suffix? path ".modifierExtension")))
                    (add slices (describe-slice path (hash-ref e 'slicing)))
                    slices)
                (if (eq? (hash-ref e 'mustSupport #f) #t) (add1 supports) supports)
                (if (and required? (not nest?)) (add1 outright) outright)
                (if nest? (add1 nested) nested)
                (if (for/or ([k (in-hash-keys e)]) (string-prefix? (symbol->string k) "fixed")) (add1 fixeds) fixeds)
                (if (equal? (hash-ref e 'max #f) "0") (add1 prohibits) prohibits))))
    (define counts
      (filter values
              (list (and (or (> outright 0) (> nested 0))
                         (string-append (counted outright "SD_SUMMARY_MANDATORY")
                                        (if (> nested 0) (counted nested "SD_SUMMARY_NESTED_MANDATORY") "")))
                    (and (> supports 0) (counted supports "SD_SUMMARY_MUST_SUPPORT"))
                    (and (> fixeds 0) (counted fixeds "SD_SUMMARY_FIXED"))
                    (and (> prohibits 0) (counted prohibits "SD_SUMMARY_PROHIBITED")))))
    (define (listed xs title intro)
      (if (null? xs) ""
          (string-append "<p><b>" title "</b></p>\r\n<p>" intro ":</p>\r\n<ul>\r\n" (apply string-append xs) "\r\n</ul>\r\n\r\n")))
    (define fmm (fmm-text p))
    (string-append
     "<a name=\"" (if all? "a" "s") "-summary\"> </a>\r\n<p><b>\r\n" (phrase "GENERAL_SUMM") "\r\n</b></p>\r\n"
     (if (null? counts) "" (string-append "<p>" (string-join counts "<br/> ") "</p>"))
     (listed refs (phrase "STRUC_DEF_STRUCTURES") (phrase "STRUC_DEF_THIS_REFERS"))
     (listed exts (phrase "STRUC_DEF_EXTENSIONS") (phrase "STRUC_DEF_REFERS_EXT"))
     (listed slices (phrase "STRUC_DEF_SLIC")
             (phrase "SD_SUMMARY_SLICES" (string-append "<a href=\"" (site-spec-path s) "/profiling.html#slices\">") "</a>"))
     (if fmm
         (string-append "<p><b><a class=\"fmm\" href=\"http://hl7.org/fhir/versions.html#maturity\" title=\"Maturity Level\">"
                        (phrase "CANON_REND_MATURITY") "</a></b>: " (format "~a" fmm) "</p>\r\n")
         "")))
  (and (not (equal? (hash-ref p 'type #f) "Extension"))
       (string-append "<div data-fhir=\"generated\">"
                      (with-handlers ([exn:fail? (lambda (x) (string-append "<p><i>" (escape-xml (exn-message x)) "</i></p>"))])
                        (body))
                      "</div>")))

;; search-params : Maker   the search parameters of the profile's type
;; (StructureDefinitionRenderer.searchParameters): every search parameter in the context whose base
;; is the type, one a code — the guide's own over another package's, else the one of fewer bases,
;; else the newest version of a url (the publisher's own choice between equals is the order of a
;; Java hash set of objects, which nothing here can reproduce) — sorted by code: its name (a link
;; to its page when it has one), its type (a link to the search page of the specification), its
;; description (markdown, links relative to the specification made absolute) and its expression.
(define (search-params p r s)
  (define type (hash-ref p 'type #f))
  (define spec (site-spec-path s))
  (define secure (if (string-prefix? spec "http:") (string-append "https:" (substring spec 5)) spec))
  (define links (spec-links (string-append spec "/") (spec-targets p)))
  (define (local? c) (equal? (third c) (site-package-id s)))
  (define (bases c) (length (hash-ref (first c) 'base '())))
  (define (version c) (let ([v (hash-ref (first c) 'version #f)]) (if (string? v) v "")))
  (define (preferred? c e)
    (cond [(not (eq? (local? c) (local? e))) (local? c)]
          [(not (= (bases c) (bases e))) (< (bases c) (bases e))]
          [else (and (equal? (hash-ref (first c) 'url #f) (hash-ref (first e) 'url #f))
                     (version<? (version e) (version c)))]))
  (define chosen
    (for/fold ([h (hash)]) ([c (in-list ((site-search-parameters s)))]
                            #:when (member type (hash-ref (first c) 'base '())))
      (define code (hash-ref (first c) 'code ""))
      (define e (hash-ref h code #f))
      (if (or (not e) (preferred? c e)) (hash-set h code c) h)))
  (define (td . kids) (el "td" '() kids))
  (define (bold t) (td (el "b" '() (list (txt t)))))
  (define (row c)
    (define sp (first c))
    (define md (let ([d (hash-ref sp 'description #f)]) (if (string? d) (string-trim (links d) #:left? #f) "")))
    (el "tr" '()
        (list (if (second c) (td (el "a" (list (cons "href" (second c))) (list (txt (hash-ref sp 'code ""))))) (td (txt (hash-ref sp 'code ""))))
              (td (el "a" (list (cons "href" (string-append secure "/search.html#" (hash-ref sp 'type ""))))
                      (list (txt (hash-ref sp 'type "")))))
              (td (el "div" '() (or (parse-xhtml-fragment (or (commonmark->html md) "")) '())))
              (td (el "code" '() (list (txt (or (hash-ref sp 'expression #f) ""))))))))
  (and type
       (compose-xhtml
        (el "table" '(("class" . "list"))
            (cons (el "tr" '() (list (bold (phrase "GENERAL_NAME")) (bold (phrase "GENERAL_TYPE"))
                                     (bold (phrase "GENERAL_DESC")) (bold (phrase "SEARCH_PAR_EXP"))))
                  (for/list ([code (in-list (sort (hash-keys chosen) string<?))]) (row (hash-ref chosen code)))))
        #:pretty? #t)))

;; version<? : string string -> boolean   two versions compared part by part, numbers as numbers
(define (version<? a b)
  (define (parts v) (map (lambda (x) (or (string->number x) x)) (string-split v #rx"[.-]")))
  (let loop ([x (parts a)] [y (parts b)])
    (cond [(null? y) #f]
          [(null? x) #t]
          [(equal? (car x) (car y)) (loop (cdr x) (cdr y))]
          [(and (number? (car x)) (number? (car y))) (< (car x) (car y))]
          [else (string<? (format "~a" (car x)) (format "~a" (car y)))])))

;; resource-title : json -> string   how the IG Publisher names a guide's resource
;; (FetchedResource.getTitle): its `name` when that is text, else `Type/id`
(define (resource-title x)
  (let ([n (hash-ref x 'name #f)])
    (if (string? n) n (format "~a/~a" (hash-ref x 'resourceType) (hash-ref x 'id)))))

;; take-up-to : list natural -> list   at most n of the items, in order
(define (take-up-to xs n) (if (> (length xs) n) (take xs n) xs))

;; uses-definition? : json (string -> boolean) -> boolean   whether a resource claims the
;; definition (its own `meta.profile`) or carries it as an extension anywhere (usesSD)
(define (uses-definition? x this?)
  (define (extension-urls j)
    (cond
      [(hash? j)
       (append (for*/list ([k (in-list '(extension modifierExtension))]
                           [e (in-list (let ([v (hash-ref j k '())]) (if (list? v) v '())))]
                           #:when (hash? e))
                 (hash-ref e 'url #f))
               (append* (map extension-urls (hash-values j))))]
      [(list? j) (append* (map extension-urls j))]
      [else '()]))
  (or (ormap this? (hash-ref (hash-ref x 'meta (hasheq)) 'profile '()))
      (ormap this? (extension-urls x))))

;; composition-summary? : StructureDefinition -> boolean   whether a constraint of the profile says
;; what a Composition's sections hold (the renderer then adds a table of them, not made here)
(define (composition-summary? p)
  (let loop ([j p])
    (cond
      [(hash? j)
       (or (let ([e (hash-ref j 'expression #f)])
             (and (string? e) (hash-has-key? j 'key) (regexp-match? #px"^\\s*Composition\\s*[.]\\s*section" e)))
           (ormap loop (hash-values j)))]
      [(list? j) (ormap loop j)]
      [else #f])))

;; ref-list : (hash path text) string -> string   the links, sorted by path, five shown and the
;; rest behind a button (StructureDefinitionRenderer.refList)
(define (ref-list h key)
  (define paths (sort (hash-keys h) string<?))
  (define n (length paths))
  (define shown 5)
  (string-append
   (apply string-append
          (for/list ([path (in-list paths)] [c (in-naturals 1)])
            (string-append
             (if (and (= c shown) (> n shown))
                 (string-append "<span id=\"rr_" key "\">... <button type=\"button\" style=\"cursor: pointer; border: 1px grey solid; background-color: #fcdcb3; padding: 0 3px; margin: 0; color: black; font: inherit\" data-fhir-action=\"show-more\" data-fhir-target=\"rr_" key "\" data-fhir-source=\"rr2_" key "\">Show " (number->string (+ (- n shown) 1)) " more</button></span><span id=\"rr2_" key "\" style=\"display: none\">")
                 "")
             (cond [(and (= c n) (not (= c 1))) " and "] [(> c 1) ", "] [else ""])
             "<a href=\"" (escape-xml path) "\">" (escape-xml (hash-ref h path)) "</a>"
             (if (zero? (modulo c 80)) "\r\n" ""))))
   (if (> n shown) "</span>" "")))

;; span : string -> Maker   the profiles a profile's references lead to, as a table
;; (StructureDefinitionRenderer.generateSpanningTable, as the publisher asks it: only profiles of
;; this guide, its canonical as their prefix; `prefix` is the anchors' — "sp" or "spall"). A row
;; for the profile, and under it a row for each element that may hold a reference whose first
;; target profile is one of the guide's; a profile's own references are followed the first time
;; it is met. Not made: a profile that fixes an Observation's code (the content cell summarises
;; the fixed value, which is not done here).
(define ((span prefix) p r s)
  (define defs (site-definitions s))
  (define canonical (hash-ref (site-ig s) 'url ""))
  (define guide-base (regexp-replace #rx"/ImplementationGuide/.*$" canonical ""))
  (define (snapshot-of sd) (let ([x (drawn-snapshot s sd)]) (and x (hash-ref (hash-ref x 'snapshot (hasheq)) 'element #f))))
  (define (page-of sd) (let ([d (defs (hash-ref sd 'url ""))]) (if d (def-path d) (format "StructureDefinition-~a.html" (hash-ref sd 'id)))))
  (define constraint? (lambda (sd) (equal? (hash-ref sd 'derivation #f) (code:type-derivation-rule "constraint"))))
  (define processed (make-hash))
  (define fixes-code? #f)
  ;; entry : string string StructureDefinition -> Row
  (define (entry name card sd)
    (define rw (make-row))
    (if (constraint? sd)
        (begin (set-row-icon! rw "icon_profile.png") (set-row-hint! rw (phrase "GENERAL_PROF")))
        (begin (set-row-icon! rw "icon_resource.png") (set-row-hint! rw (phrase "GENERAL_RESOURCE"))))
    (set-row-anchor! rw (string-append prefix "-" (hash-ref sd 'id "")))
    (define elements (or (and (constraint? sd) (snapshot-of sd)) '()))
    (when (for/or ([e (in-list elements)])
            (and (equal? (hash-ref (hash-ref e 'base (hasheq)) 'path #f) "Observation.code")
                 (for/or ([k (in-hash-keys e)]) (regexp-match? #rx"^fixed" (symbol->string k)))))
      (set! fixes-code? #t))
    (row-add-cell! rw (text-cell #f #f name #f #f))
    (row-add-cell! rw (text-cell #f #f card #f #f))
    (row-add-cell! rw (text-cell #f (page-of sd) (hash-ref sd 'type "") #f #f))
    (row-add-cell! rw (text-cell #f #f (if (constraint? sd)
                                           (hash-ref sd 'name "")
                                           (string-append (phrase "STRUC_DEF_FHIR" (hash-ref sd 'name "")) " "))
                                 #f #f))
    (define first-time? (not (hash-ref processed (hash-ref sd 'url "") #f)))
    (hash-set! processed (hash-ref sd 'url "") #t)
    (when (and first-time? (constraint? sd))
      (for ([e (in-list elements)]
            #:when (and (not (equal? (hash-ref e 'max #f) "0")) (pair? (hash-ref e 'type '()))))
        (define card (span-cardinality e elements))
        (unless (string-suffix? card ".0")
          (define targets
            (for*/list ([t (in-list (hash-ref e 'type '()))]
                        #:when (member (hash-ref t 'code #f) '("Reference" "canonical" "CodeableReference"))
                        [u (in-list (hash-ref t 'targetProfile '()))])
              u))
          (when (pair? targets)
            (define d (defs (car targets)))
            (define target (and d (def-resource d)))
            (when (and target (constraint? target) (string-prefix? (hash-ref target 'url "") guide-base))
              (row-add-sub! rw (entry (let ([path (hash-ref e 'path "")])
                                        (substring path (add1 (or (index-of-char path #\.) -1))))
                                      card target)))))))
    rw)
  (and (constraint? p)
       (let* ([m (model (hash-ref p 'id "")
                        (for/list ([t (list (cons "STRUC_DEF_PROPERTY" "STRUC_DEF_PROF_RES") (cons "GENERAL_CARD" "STRUC_DEF_MAX_MIN")
                                            (cons "GENERAL_CONTENT" "STRUC_DEF_WHAT") (cons "GENERAL_DESC" "STRUC_DEF_DESC_PROF"))])
                          (title (list (make-piece #:ref "formats.html#table" #:text (phrase (car t)) #:hint (phrase (cdr t))))
                                 1 '() #f 0 #f '()))
                        '() "formats.html#table" "help16.png" #f prefix #f " / ")]
              [top (entry "(focus)" "" r)])
         (set-model-rows! m (list top))
         (and (not fixes-code?) (compose-xhtml (generate m))))))

;; index-of-char : string char -> natural|#f
(define (index-of-char str c) (for/first ([x (in-string str)] [i (in-naturals)] #:when (char=? x c)) i))

;; span-cardinality : ElementDefinition (listof ElementDefinition) -> string   how many an instance
;; holds, its ancestors counted (getCardinality: an ancestor that may repeat and is not sliced
;; makes it many, one that may be absent makes it optional)
(define (span-cardinality e elements)
  (define (parent-of x)
    (let loop ([before (reverse (takef elements (lambda (y) (not (eq? y x)))))])
      (cond [(null? before) #f]
            [(string-prefix? (hash-ref x 'path "") (string-append (hash-ref (car before) 'path "") ".")) (car before)]
            [else (loop (cdr before))])))
  (define-values (mn mx)
    (let loop ([x e] [mn (hash-ref e 'min 0)]
               [mx (let ([v (hash-ref e 'max "*")]) (if (equal? v "*") +inf.0 (string->number v)))])
      (if (not (string-contains? (hash-ref x 'path "") "."))
          (values mn mx)
          (let ([n (parent-of x)])
            (if (not n)
                (values mn mx)
                (loop n
                      (if (eqv? (hash-ref n 'min 0) 0) 0 mn)
                      (cond [(equal? (hash-ref n 'max #f) "0") 0]
                            [(and (not (equal? (hash-ref n 'max #f) "1")) (not (hash-has-key? n 'slicing))) +inf.0]
                            [else mx])))))))
  (format "~a..~a" mn (if (eqv? mx +inf.0) "*" (inexact->exact mx))))

;; element-view : Maker   the profile's elements by group (StructureDefinitionRenderer
;; .buildElementTable, element-table.rkt): its groups are the publisher's own, read from its package
;; (hl7.fhir.pubpack's `other/resource-groupings.json`) by the profile's type. For a type that has
;; none the view says so; nothing is made when the package is not at hand (`raco fhir fetch
;; hl7.fhir.pubpack`).
(define (element-view p r s #:prefix [prefix "e"])
  (define groupings (resource-groupings))
  (define sd (drawn-snapshot s r))
  (define specs (and groupings (hash-ref groupings (string->symbol (hash-ref p 'type "")) #f)))
  (cond
    [(not groupings) #f]
    [(not specs) "<div><p>This view is not supported for this profile because it is of an unsupported type</p></div>"]
    [(or (not sd) (null? (hash-ref (hash-ref sd 'snapshot (hasheq)) 'element '())))
     "<div><p>This view is not supported for this profile because it doesn't have a snapshot</p></div>"]
    [else
     (compose-xhtml (element-table sd (site-definitions s) (site-spec-path s) specs #:prefix prefix
                                   #:expand (site-expand s) #:code-display (site-code-display s)
                                   #:fetched-value-set (site-fetched-value-set s)))]))
(define (element-view-all p r s) (element-view p r s #:prefix "ea"))

;; resource-groupings : -> hash|#f   the publisher's groups of each type's elements, read once
(define resource-groupings
  (let ([kept 'unread])
    (lambda ()
      (when (eq? kept 'unread)
        (set! kept
              (let* ([pkg (named-package "hl7.fhir.pubpack")]
                     [text (and pkg (kept-package-file pkg "resource-groupings" (list "package/other/resource-groupings.json")))]
                     [j (and text (with-handlers ([exn:fail? (lambda (_) #f)]) (string->jsexpr text)))])
                (and (hash? j) j))))
      kept)))

;; class-table : Maker   the profile as a class (the publisher's classTable): its type and the
;; type it is built on, its description, then the differential's top elements as the profile
;; table's rows, flat (generateAttributeTable), and the box's style. Operations a type names
;; (the tools' type-operation extension) are not drawn.
(define (class-table p r s #:all? [all? #f])
  (define sd (drawn-snapshot s r))
  (define defs (site-definitions s))
  (define (type-name x)
    (let* ([t (hash-ref x 'type #f)] [t (if (and (string? t) (not (equal? t ""))) t (hash-ref x 'name ""))])
      (car (regexp-match #rx"[^/]*$" (if (string? t) t "")))))
  (define (style-children! n st)
    (if (el? n)
        (el (el-name n) (el-attrs n)
            (for/list ([c (in-list (el-children n))])
              (if (el? c)
                  (el (el-name c) (let ([a (assoc "style" (el-attrs c))])
                                    (if a
                                        (map (lambda (kv) (if (equal? (car kv) "style") (cons "style" (string-append (cdr kv) "; " st)) kv)) (el-attrs c))
                                        (append (el-attrs c) (list (cons "style" st)))))
                      (el-children c))
                  c)))
        n))
  (and sd
       (let* ([base (let ([b (hash-ref sd 'baseDefinition #f)]) (and (string? b) (defs b)))]
              [abstract? (eq? (hash-ref sd 'abstract #f) #t)]
              [name (list (el "b" '() (list (txt (type-name sd)))))]
              [head (append (if abstract? (list (el "i" '() name)) name)
                            (if base
                                (list (txt " : ") (el "a" (list (cons "href" (or (def-path base) ""))) (list (txt (type-name (def-resource base))))))
                                '()))]
              [row1 (el "tr" '() (list (el "td" '(("colspan" . "5") ("style" . "text-align: center")) head)))]
              [desc (hash-ref sd 'description #f)]
              [row2 (and (string? desc)
                         (el "tr" '() (list (el "td" '(("colspan" . "5")) (markdown-simple desc)))))]
              [border "border-bottom: 1px solid #666"]
              [rows (if row2 (list row1 (style-children! row2 border)) (list (style-children! row1 border)))]
              [attr (profile-table sd defs (string-append (site-spec-path s) "/") #:diff? #t #:attribute? #t #:code-display (site-code-display s)
                                   #:prefix (if all? "a" #f) #:id-suffix (if all? "CA" "C"))]
              [kids (el-children attr)]
              [last-tr (for/last ([k (in-list kids)] #:when (and (el? k) (equal? (el-name k) "tr"))) k)]
              [kids* (for/list ([k (in-list kids)]) (if (eq? k last-tr) (style-children! k border) k))])
         (compose-xhtml
          #:pretty? #t #:xml? #t
          (list (el "table" '(("class" . "box") ("data-fhir" . "generated")) (append rows kids*))
                (el "style" '() (list (txt "\r\ntable.box { margin-bottom: 10px; border: 1px black solid;  margin-right: inherit; }\ntable.box th { border: none; }\ntable.box td { border: none; font-size : 11px; }\n\r\n"))))))))


;; markdown-simple : string -> (listof Node)   XhtmlFluent.markdownSimple: the markdown's html, a
;; paragraph as its children with a break before each but the first
(define (markdown-simple md)
  (define nodes (or (parse-xhtml-fragment (or (commonmark->html md) "")) '()))
  (let loop ([ns nodes] [first? #t] [acc '()])
    (cond
      [(null? ns) (reverse acc)]
      [(and (el? (car ns)) (equal? (el-name (car ns)) "p"))
       (loop (cdr ns) #f (append (reverse (el-children (car ns))) (if first? '() (list (el "br" '() '()))) acc))]
      [else (loop (cdr ns) first? (cons (car ns) acc))])))

;; ip-statements-view : Maker   the code systems the resource uses and their copyrights
;; (ip-statements.rkt): for a resource the IG Publisher can read
(define (ip-statements-view p r s)
  (and ((site-readable? s) r)
       (ip-statements p (and (structure-definition? r) (drawn-snapshot s r))
                      (site-package-id s) ((site-example? s) r)
                      (site-definitions s) (site-fetched-value-set s))))

;; guide-ip-statements-text : Site (listof Resource) -> string   the intellectual property the
;; whole guide uses: every resource as published (a StructureDefinition with the snapshot drawn),
;; in the order the publisher reads them
(define (guide-ip-statements-text s resources)
  (define published
    (for/list ([r (in-list resources)])
      (published-resource r (site-ig s) #:example? (and ((site-example? s) r) #t) #:run-date (site-run-date s))))
  (define by-key (for/hash ([r (in-list resources)] [p (in-list published)]) (values p r)))
  (guide-ip-statements published
                       (lambda (p) (let ([r (hash-ref by-key p)]) (and (structure-definition? r) (drawn-snapshot s r))))
                       (site-package-id s) (site-definitions s) (site-fetched-value-set s)))

;; guide-usage-stats-text : Site (listof Resource) -> string   `usage-stats.json`, of every
;; resource as its download writes it (usage-stats.rkt)
(define (guide-usage-stats-text s resources)
  (define downloads
    (for/list ([r (in-list resources)])
      (download-form (published-resource r (site-ig s) #:example? (and ((site-example? s) r) #t) #:run-date (site-run-date s))
                     r s)))
  (define ig (for/first ([r (in-list resources)] [d (in-list downloads)] #:when (guide? r s)) d))
  (usage-stats downloads (or ig (published-guide (site-ig s) #:pages? #f))))

;; guide-terminology-lists : Site (listof Resource) -> (listof (cons string string))   the guide's lists
;; of value sets and code systems (terminology-lists.rkt): fragments, and beside the site their JSON
;; and CSV. A canonical is read as the build's context holds it (the guide's own as published), then
;; from the terminology server's answers the guide keeps
(define (guide-terminology-lists s resources)
  (define ig (site-ig s))
  (define (publish r) (published-resource r ig #:example? (and ((site-example? s) r) #t) #:run-date (site-run-date s)))
  (define published (for/hash ([r (in-list resources)] #:when (hash-ref r 'url #f)) (values (hash-ref r 'url) (publish r))))
  (define (own r) (hash-ref published (hash-ref r 'url #f) (lambda () (publish r))))
  (define (page r) (format "~a-~a.html" (hash-ref r 'resourceType "") (hash-ref r 'id "")))
  (define (held type)
    (lambda (u)
      ;; a canonical with a version: the definition of that url, if it is of that version (a code
      ;; system), or whichever version the context holds (a value set, as findTxResource falls back)
      (define parts (string-split u "|"))
      (define d (let ([d (or ((site-definitions s) u) (and (pair? (cdr parts)) ((site-definitions s) (car parts))))])
                  (and d (or (equal? type "ValueSet") (null? (cdr parts))
                             (equal? (hash-ref (def-resource d) 'version #f) (cadr parts)))
                       d)))
      (define r (and d (def-resource d)))
      (cond
        [(and r (equal? (hash-ref r 'resourceType #f) type))
         (define mine (hash-ref published (hash-ref r 'url #f) #f))
         (if (and mine (not (regexp-match? #rx"^[a-zA-Z][a-zA-Z0-9+.-]*:" (or (def-path d) ""))))
             (term mine (or (def-path d) (page mine)) (def-package-id d) #t)
             (term r (or (def-path d) "") (def-package-id d) #f))]
        [((site-fetched-value-set s) u)
         => (lambda (p) (and (equal? (hash-ref (car p) 'resourceType #f) type) (term (car p) (cdr p) #f #f)))]
        [else #f])))
  (terminology-lists #:resources resources #:own own #:page page
                     #:snapshot (lambda (sd) (let ([x (drawn-snapshot s sd)])
                                               (if x (hash-ref (hash-ref x 'snapshot (hasheq)) 'element '()) '())))
                     #:value-set (held "ValueSet") #:code-system (held "CodeSystem")
                     #:version (hash-ref ig 'version #f) #:languages (site-languages s)))

;; grid-view : Maker   grid: the snapshot's must-support elements under its root, as a grid of their
;; constraints and usage (empty for a snapshot with no elements)
(define (grid-view p r s)
  (define sd (drawn-snapshot s r))
  (and sd (hash-ref sd 'snapshot #f)
       (if (null? (hash-ref (hash-ref sd 'snapshot) 'element '()))
           ""
           (compose-xhtml (grid-table sd (site-definitions s) (string-append (site-spec-path s) "/")
                                      #:code-display (site-code-display s)
                                      #:fetched-value-set (site-fetched-value-set s))))))

;; pseudo-json-view : Maker   the profile as annotated JSON (StructureDefinitionRenderer.pseudoJson)
(define (pseudo-json-view p r s)
  (define sd (drawn-snapshot s r))
  (and sd (pseudo-json sd (site-definitions s) (site-spec-path s) #:fetched-value-set (site-fetched-value-set s))))

;; maps : Maker   a profile's mappings (StructureDefinitionRenderer.mappings): three tables — to
;; the guide's own structures, to others, to what no structure stands for — each the profile table in
;; its mappings mode; "No Mappings" when all three are empty
(define (maps p r s)
  (define sd (drawn-snapshot s r))
  (define defs (site-definitions s))
  (define (resolve u) (let ([d (defs u)]) (and d (cons (def-resource d) (def-path d)))))
  (define own (guide-of-type s "StructureDefinition"))
  (define own-urls (for/hash ([x (in-list own)]) (values (hash-ref x 'url #f) #t)))
  (define spaces (mapping-spaces sd))
  (define (table mode letter)
    (define ms (profile-mappings sd mode resolve #:local? (lambda (u) (hash-ref own-urls u #f)) #:locals own))
    (and (pair? ms)
         (compose-xhtml
          (profile-table sd defs (string-append (site-spec-path s) "/")
                         #:mode 'mappings #:mappings ms #:mapping-spaces spaces
                         #:prefix letter #:id-suffix (string-append "M" letter) #:all-invariants? #f
                         #:code-display (site-code-display s) #:fetched-value-set (site-fetched-value-set s)))))
  (and sd (hash-ref sd 'snapshot #f)
       (let ([in (table 'in-list "i")] [ex (table 'not-in-list "e")] [other (table 'other "o")])
         (if (not (or in ex other))
             (string-append "<p>" (phrase "STRUC_DEF_NO_MAPPINGS") "</p>")
             (apply string-append
                    (for/list ([h (in-list '("Mappings to Structures in this Implementation Guide"
                                             "Mappings to other Structures" "Other Mappings"))]
                               [t (in-list (list in ex other))])
                      (string-append "<h3>" h "</h3>\r\n" (or t "<p>No Mappings Found</p>\r\n"))))))))

;; change-summary : Maker   the changes since an earlier version (CanonicalRenderer.changeSummary):
;; written only when the guide names a version to compare with, which no option here does
(define (change-summary p r s) "")

;; archetype : Maker   the profile's archetype (StructureDefinitionRenderer.adl): written only for a
;; profile made from an ADL archetype, which is no JSON or FSH source
(define (archetype p r s) "")

;; idempotence : Maker   whether an operation changes the server's state
;; (OperationDefinitionRenderer.idempotence: nothing when the definition does not say)
(define (idempotence p r s)
  (and (equal? (hash-ref r 'resourceType #f) "OperationDefinition")
       (match (hash-ref r 'affectsState 'absent)
         [#f "<p>This operation may or does change the state of resources on the server (not idempotent)</p>"]
         [#t "<p>This operation does not change the state of resources on the server (idempotent)</p>"]
         [_ ""])))

;; kinds : (listof (kind . Maker))   in the order the IG Publisher writes them
(define kinds
  (list (cons "maturity" maturity)
        (cons "status" status)
        (cons "validate" validate)
        (cons "history" history)
        (cons "contained-index" contained-index)
        (cons "header" (sd-only header))
        (cons "crumbs" (sd-only crumbs))
        (cons "typename" (sd-only typename))
        (cons "experimental-warning" (sd-only experimental-warning))
        (cons "other-versions" (sd-only other-versions))
        (cons "uses" (sd-only uses))
        (cons "ctxts" (sd-only ctxts))
        (cons "sd-use-context" (sd-only sd-use-context))
        (cons "shex" (sd-only (not-yet "yet to be done: shex as html")))
        (cons "json-schema" (sd-only (not-yet "yet to be done: json schema as html")))
        (cons "summary" summary-of)
        (cons "summary-table" summary-table-of)
        (cons "snapshot" (sd-only (lambda (p r s) (profile-view p r s 'snapshot #f 'summary))))
        (cons "snapshot-all" (sd-only (lambda (p r s) (profile-view p r s 'snapshot #t 'summary))))
        (cons "diff" (sd-only (lambda (p r s) (profile-view p r s 'diff #f 'summary))))
        (cons "diff-all" (sd-only (lambda (p r s) (profile-view p r s 'diff #t 'summary))))
        (cons "snapshot-by-key" (sd-only (lambda (p r s) (profile-view p r s 'key #f 'summary))))
        (cons "snapshot-by-key-all" (sd-only (lambda (p r s) (profile-view p r s 'key #t 'summary))))
        (cons "snapshot-by-mustsupport" (sd-only (lambda (p r s) (profile-view p r s 'must-support #f 'summary))))
        (cons "snapshot-by-mustsupport-all" (sd-only (lambda (p r s) (profile-view p r s 'must-support #t 'summary))))
        (cons "snapshot-bindings" (sd-only (lambda (p r s) (profile-view p r s 'snapshot #f 'bindings))))
        (cons "snapshot-bindings-all" (sd-only (lambda (p r s) (profile-view p r s 'snapshot #t 'bindings))))
        (cons "diff-bindings" (sd-only (lambda (p r s) (profile-view p r s 'diff #f 'bindings))))
        (cons "diff-bindings-all" (sd-only (lambda (p r s) (profile-view p r s 'diff #t 'bindings))))
        (cons "snapshot-by-key-bindings" (sd-only (lambda (p r s) (profile-view p r s 'key #f 'bindings))))
        (cons "snapshot-by-key-bindings-all" (sd-only (lambda (p r s) (profile-view p r s 'key #t 'bindings))))
        (cons "snapshot-by-mustsupport-bindings" (sd-only (lambda (p r s) (profile-view p r s 'must-support #f 'bindings))))
        (cons "snapshot-by-mustsupport-bindings-all" (sd-only (lambda (p r s) (profile-view p r s 'must-support #t 'bindings))))
        (cons "snapshot-obligations" (sd-only (lambda (p r s) (profile-view p r s 'snapshot #f 'obligations))))
        (cons "snapshot-obligations-all" (sd-only (lambda (p r s) (profile-view p r s 'snapshot #t 'obligations))))
        (cons "diff-obligations" (sd-only (lambda (p r s) (profile-view p r s 'diff #f 'obligations))))
        (cons "diff-obligations-all" (sd-only (lambda (p r s) (profile-view p r s 'diff #t 'obligations))))
        (cons "snapshot-by-key-obligations" (sd-only (lambda (p r s) (profile-view p r s 'key #f 'obligations))))
        (cons "snapshot-by-key-obligations-all" (sd-only (lambda (p r s) (profile-view p r s 'key #t 'obligations))))
        (cons "snapshot-by-mustsupport-obligations" (sd-only (lambda (p r s) (profile-view p r s 'must-support #f 'obligations))))
        (cons "snapshot-by-mustsupport-obligations-all" (sd-only (lambda (p r s) (profile-view p r s 'must-support #t 'obligations))))
        (cons "obligations" (sd-only (lambda (p r s) (profile-view p r s 'obligations #f 'obligations))))
        (cons "obligations-all" (sd-only (lambda (p r s) (profile-view p r s 'obligations #t 'obligations))))
        (cons "obligations-actor-<actor>" (sd-only (lambda (p r s) (obligations-for-actors p r s #f))))
        (cons "obligations-actor-<actor>-all" (sd-only (lambda (p r s) (obligations-for-actors p r s #t))))
        (cons "inv" (sd-only (lambda (p r s) (invariants-view p r s 'snapshot))))
        (cons "inv-key" (sd-only (lambda (p r s) (invariants-view p r s 'key))))
        (cons "inv-diff" (sd-only (lambda (p r s) (invariants-view p r s 'diff))))
        (cons "tx" (sd-only (lambda (p r s) (terminology-view p r s 'snapshot))))
        (cons "tx-key" (sd-only (lambda (p r s) (terminology-view p r s 'key))))
        (cons "tx-must-support" (sd-only (lambda (p r s) (terminology-view p r s 'must-support))))
        (cons "tx-diff" (sd-only (lambda (p r s) (terminology-view p r s 'diff))))
        (cons "tx-diff-must-support" (sd-only (lambda (p r s) (terminology-view p r s 'diff-must-support))))
        (cons "dict" (sd-only (lambda (p r s) (dictionary-view p r s 'snapshot #t))))
        (cons "dict-active" (sd-only (lambda (p r s) (dictionary-view p r s 'snapshot #f))))
        (cons "dict-diff" (sd-only (lambda (p r s) (dictionary-view p r s 'diff #t))))
        (cons "dict-key" (sd-only (lambda (p r s) (dictionary-view p r s 'key #t))))
        (cons "dict-ms" (sd-only (lambda (p r s) (dictionary-view p r s 'must-support #t))))
        (cons "maps-classic" (sd-only (lambda (p r s) (classic-mappings-view r s #f #f))))
        (cons "maps-classic-all" (sd-only (lambda (p r s) (classic-mappings-view r s #t #f))))
        (cons "maps-classic-diff" (sd-only (lambda (p r s) (classic-mappings-view r s #f #t))))
        (cons "maps-classic-diff-all" (sd-only (lambda (p r s) (classic-mappings-view r s #t #t))))
        (cons "sd-changes" (sd-only change-summary))
        (cons "adl" (sd-only archetype))
        (cons "adl-all" (sd-only archetype))
        (cons "idempotence" idempotence)
        (cons "sd-xref" (sd-only sd-xref))
        (cons "span" (sd-only (span "sp")))
        (cons "spanall" (sd-only (span "spall")))
        (cons "eview" (sd-only element-view))
        (cons "eview-all" (sd-only element-view-all))
        (cons "class-table" (sd-only class-table))
        (cons "ip-statements" ip-statements-view)
        (cons "xref" value-set-xref)
        (cons "cld" (lambda (p r s) (and (equal? (hash-ref r 'resourceType #f) "ValueSet")
                                         (valueset-cld (pinned-value-set (site-definitions s) (ig-parameter (site-ig s) (code:ig-parameters "pin-canonicals")) r)
                                                       (site-definitions s) #:fetched (site-fetched-value-set s)
                                                       #:code-display (site-code-display s)
                                                       #:pin (let ([pin (ig-parameter (site-ig s) (code:ig-parameters "pin-canonicals"))])
                                                               (lambda (u) (pinned (site-definitions s) pin u)))))))
        (cons "expansion" (value-set-expansion #f))
        (cons "expansion-oids" (value-set-expansion #t))
        (cons "search-params" (sd-only search-params))
        (cons "summary-all" (sd-only (profile-summary #t)))
        (cons "grid" (sd-only grid-view))
        (cons "pseudo-json" (sd-only pseudo-json-view))
        (cons "json-html" (lambda (p r s) (json-view p r s)))
        (cons "json" (lambda (p r s) (json-includes p r s)))
        (cons "openapi" (lambda (p r s) (openapi-file p r s)))
        (cons "csv" (lambda (p r s) (csv-files p r s)))
        (cons "xlsx" (lambda (p r s) (xlsx-file p r s)))
        (cons "html" (lambda (p r s) (narrative-view p r s)))
        (cons "maps" (sd-only maps))
        (cons "changes" (lambda (p r s) (and (member (hash-ref r 'resourceType #f) '("ValueSet" "CodeSystem"))
                                             (change-summary p r s))))))


;; as-written : Published Resource Site -> Published   the resource as the build writes its JSON:
;; with what it carries from the guide, its canonicals pinned when the guide asks, the narrative it
;; writes and, for a profile, what generating the snapshot makes (the snapshot, the mappings it
;; inherits, the differential as the generator leaves it)
;; (asked by several kinds of one resource: made once a Site and published resource)
(define written-cache (make-weak-hasheq))
(define (as-written p r s)
  (kept/reads (hash-ref! written-cache s make-weak-hasheq) p (lambda () (as-written* p r s))))
(define (as-written* p r s)
  (let* ([p (if (guide? r s) (published-guide (site-ig s)) (published-json p (site-ig s)))]
         [p (pinned-canonicals p s)]
         [text (or (generated-narrative r s) ((site-narrative s) r))]
         [p (if text (hash-set p 'text text) p)]
         [p (if (equal? (hash-ref p 'resourceType #f) "Bundle") (with-entry-narratives p s) p)]
         [sd (and (structure-definition? r) (drawn-snapshot s r))]
         [p (if (and sd (hash-ref sd 'snapshot #f))
                (for/fold ([p p]) ([k (in-list '(mapping differential snapshot))] #:when (hash-has-key? sd k))
                  (hash-set p k (hash-ref sd k)))
                p)])
    p))

;; cross-version : Published Site -> Published   a resource of one of the IG Publisher's own types
;; the guide's release lacks (publisher-types), as the Basic its JSON file and download hold (its
;; JSON tab writes it in R5's form) the IG Publisher's version converter writes (cross-version.rkt)
(define (cross-version p s)
  (define type (hash-ref p 'resourceType #f))
  (define r5 (and (member type publisher-types) (not ((site-structure s) type)) (r5-definition type)))
  (if r5 (as-basic p r5) p))

;; generated-narrative : Resource Site -> Narrative|#f   the narrative this build writes into a
;; resource of a type it draws (step 4 of the plan): a value set's, by valueset-render with the
;; header line a generated narrative begins with. #f for any other: the Site's `narrative` then.
(define (generated-narrative r s)
  (or (made-narrative r s)
   (and (equal? (hash-ref r 'resourceType #f) "ValueSet")
       (let* ([pin (ig-parameter (site-ig s) (code:ig-parameters "pin-canonicals"))]
              [vs (pinned-value-set (site-definitions s) pin r)])
         (hasheq 'status (narrative-status vs (site-definitions s)
                                           #:fetched (site-fetched-value-set s) #:code-display (site-code-display s))
                 'div (compose-xhtml (valueset-narrative vs (site-definitions s)
                                                         #:fetched (site-fetched-value-set s) #:code-display (site-code-display s)
                                                         #:pin (lambda (u) (pinned (site-definitions s) pin u))
                                                         #:written? #t)
                                     #:xml? #t #:pretty? #f))))))

;; made-narrative : Resource Site -> Narrative|#f   the narrative the IG Publisher generates for a
;; resource that has none of its own, of a type fhir/site/narrative draws (the profile-driven
;; renderer and the participants' and report's renderers), as its JSON holds it: the status, and
;; the div with its header line. #f for any other, and when the type's definition is not at hand
;; (what a narrative is drawn by).
(define (made-narrative r s)
  (and (not (hash-ref r 'text #f))
       (narrated? (hash-ref r 'resourceType #f))
       ((site-definitions s) (core-definition-url (hash-ref r 'resourceType)))
       (let-values ([(div status) (narrative+status (narrative-context s) r)])
         (hasheq 'status status 'div (compose-xhtml div #:xml? #t #:pretty? #f)))))

;; with-entry-narratives : Published Site -> Published   a Bundle whose entries carry the
;; narratives the IG Publisher writes into them: one it generates for an entry without one (drawn
;; as a resource's is, with a month as the technical mode writes it), and the entry's own read and
;; written again; either begins with the entry's anchor `Type_id` (renderResource and
;; checkNarrative with addName). A reference to an entry is followed to the entry's anchor on its
;; Bundle's page (entry-target).
(define (with-entry-narratives b s)
  (define entries (hash-ref b 'entry '()))
  (define base (narrative-context s))
  (define (narrated e)
    (define r (hash-ref e 'resource))
    (define type (hash-ref r 'resourceType #f))
    (define anchor (el "a" (list (cons "name" (format "~a_~a" type (hash-ref r 'id "")))) (list (txt " "))))
    (define own (let ([t (hash-ref r 'text #f)]) (and (hash? t) (string? (hash-ref t 'div #f)) t)))
    (cond
      [own
       (define nodes (parse-xhtml-fragment (hash-ref own 'div)))
       (define div (and nodes (= 1 (length nodes)) (el? (car nodes)) (car nodes)))
       (define written (and div (rewritten-xhtml (compose-xhtml (with-anchor div anchor) #:xml? #t #:pretty? #f))))
       (if written (hash-set r 'text (hash-set own 'div written)) r)]
      [(and (narrated? type) ((site-definitions s) (core-definition-url type)))
       (define c (nctx (nctx-defs base) (nctx-code-display base)
                       (lambda (ref) (or (entry-target s b ref) ((nctx-resolve base) ref)))
                       (nctx-markdown base) (nctx-naming-system base)))
       (define-values (div status) (parameterize ([current-iso-months? #t]) (narrative+status c r)))
       (hash-set r 'text (hasheq 'status status
                                 'div (compose-xhtml (with-anchor div anchor) #:xml? #t #:pretty? #f)))]
      [else r]))
  (if (null? entries) b
      (hash-set b 'entry (for/list ([e (in-list entries)])
                           (if (and (hash? e) (hash? (hash-ref e 'resource #f)))
                               (hash-set e 'resource (narrated e))
                               e)))))

;; with-anchor : el el -> el   an anchor put first in a div, or in the first of the divs it opens
;; with (injectAnchorName)
(define (with-anchor div anchor)
  (match (el-children div)
    [(cons (? el? (app el-name "div") inner) more) (el (el-name div) (el-attrs div) (cons (with-anchor inner anchor) more))]
    [kids (el (el-name div) (el-attrs div) (cons anchor kids))]))

;; entry-target : Site Published string -> (cons Resource string)|#f   what a reference in a Bundle's
;; entry names among the guide's Bundles, and its page: a full url, an entry of that url in the
;; guide's first Bundle that has one; a relative reference, the entry of the referring Bundle
;; whose full url ends with it. The page is the Bundle's, at the entry's anchor: its url with `-`
;; for `:` when it is a urn, else `Type_id`.
(define (entry-target s b ref)
  (define (target bundle entry)
    (define r (hash-ref entry 'resource))
    (define fu (hash-ref entry 'fullUrl ""))
    (cons r (format "Bundle-~a.html#~a" (hash-ref bundle 'id "")
                    (if (string-prefix? fu "urn:") (string-replace fu ":" "-")
                        (format "~a_~a" (hash-ref r 'resourceType "") (hash-ref r 'id ""))))))
  (define (resourced bundle) (filter (lambda (x) (and (hash? x) (hash? (hash-ref x 'resource #f)))) (hash-ref bundle 'entry '())))
  (cond
    [(regexp-match? #rx"^[a-z]+:" ref)
     (for*/first ([g (in-list (site-guide-resources s))]
                  #:when (equal? (hash-ref g 'resourceType #f) "Bundle")
                  [b (in-value (guide-by-ref s (format "Bundle/~a" (hash-ref g 'id ""))))]
                  #:when b
                  [x (in-list (resourced b))]
                  #:when (equal? (hash-ref x 'fullUrl #f) ref))
       (target b x))]
    [else
     (for/first ([x (in-list (resourced b))]
                 #:when (let ([r (hash-ref x 'resource)] [fu (hash-ref x 'fullUrl "")])
                          (or (string-suffix? fu (string-append "/" ref))
                              (equal? ref (format "~a/~a" (hash-ref r 'resourceType "") (hash-ref r 'id ""))))))
       (target b x))]))

;; narrative-context : Site -> nctx   what a generated narrative reads, through the Site (each a read
;; of the build): the definitions, code displays, the guide's resources by "Type/id" with their
;; pages, Markdown, and the naming systems
(define narrative-contexts (make-weak-hasheq))
(define (narrative-context s)
  (hash-ref! narrative-contexts s
             (lambda ()
               (nctx (site-definitions s) (site-code-display s)
                     (lambda (ref)
                       (define g (guide-by-ref s ref))
                       (and g (cons g (format "~a-~a.html" (hash-ref g 'resourceType) (hash-ref g 'id)))))
                     commonmark->html
                     (site-naming-system s)))))

;; guide? : Resource Site -> boolean   whether a resource is the guide being built (published as the
;; ImplementationGuide the IG Publisher holds, `site-ig`)
(define (guide? r s)
  (and (equal? (hash-ref r 'resourceType #f) "ImplementationGuide")
       (equal? (hash-ref r 'url #f) (hash-ref (site-ig s) 'url #f))))

;; pinned-canonicals : Published Site -> Published   a definition as the IG Publisher holds it when
;; the guide asks to pin canonicals (PublisherBase.checkCanonicalsForVersions: its CanonicalVisitor
;; over every value of type canonical, but an ImplementationGuide's dependsOn; a value set's
;; compose by pinned-value-set)
(define (pinned-canonicals p s)
  (define policy (ig-parameter (site-ig s) (code:ig-parameters "pin-canonicals")))
  (define defs (site-definitions s))
  (cond
    [(not (and policy (hash-ref p 'url #f))) p]
    [else
     ;; a definition of the guide's own is in the IG Publisher's context only once loaded:
     ;; definitions load type by type (PublisherBase.metadataResourceNames), a type's files in name
     ;; order, and a definition is pinned as it loads (a profile once every one has loaded)
     (define here (load-rank p))
     (define (loaded? url)
       (define g (guide-by-url s (canonical-url url)))
       (or (not g) (equal? (hash-ref p 'resourceType #f) "StructureDefinition")
           (let ([there (load-rank g)]) (and here there (rank<? there here)))))
     (define loaded (lambda (u) (and (loaded? u) (defs u))))
     (define q (map-primitives p (site-structure s)
                               (lambda (type path v)
                                 (if (and (equal? type "canonical") (string? v)
                                          (not (string-prefix? path "ImplementationGuide.dependsOn")))
                                     (pinned loaded policy v)
                                     v))))
     (if (equal? (hash-ref q 'resourceType #f) "ValueSet") (pinned-value-set loaded policy q) q)]))

;; drawn-snapshot : Site Resource -> SD|#f   the StructureDefinition a profile's tables are drawn
;; from: the Site's, its canonicals pinned as the IG Publisher pins the published resource (a
;; snapshot is pinned too: the core's `targetProfile` of Organization is `Organization|4.0.1`
;; there); made once a StructureDefinition
;; drawn once a Site and resource: every profile table of a resource is drawn from it, and a Site's
;; `snapshot` may read or generate the definition anew at each call
(define drawn-cache (make-weak-hasheq))
(define (drawn-snapshot s r)
  (kept/reads (hash-ref! drawn-cache s make-weak-hasheq) r
              (lambda ()
                (define sd ((site-snapshot s) r))
                (and sd (pinned-canonicals sd s)))))

;; load-order : (listof string)   the order the IG Publisher loads definitions in, by type
;; (PublisherBase.metadataResourceNames; ConceptMap and SearchParameter are named twice there, so
;; load at their first place)
(define load-order
  '("NamingSystem" "CodeSystem" "ValueSet" "ConceptMap" "DataElement" "StructureDefinition"
    "OperationDefinition" "SearchParameter" "CapabilityStatement" "Conformance" "StructureMap"
    "ActivityDefinition" "Citation" "ChargeItemDefinition" "CompartmentDefinition" "ConditionDefinition"
    "EffectEvidenceSynthesis" "EventDefinition" "Evidence" "EvidenceVariable" "ExampleScenario"
    "GraphDefinition" "ImplementationGuide" "Library" "Measure" "MessageDefinition" "PlanDefinition"
    "Questionnaire" "ResearchDefinition" "ResearchElementDefinition" "RiskEvidenceSynthesis" "Statistic"
    "TerminologyCapabilities" "TestPlan" "TestScript" "ActorDefinition" "SubscriptionTopic" "Requirements"))

;; load-rank : Resource -> (cons integer string)|#f   where a definition loads: its type's place,
;; then its file's name (`Type-id.json`)
(define (load-rank r)
  (define t (hash-ref r 'resourceType #f))
  (define i (index-of load-order t))
  (and i (cons i (format "~a-~a.json" t (hash-ref r 'id "")))))

(define (rank<? a b) (or (< (car a) (car b)) (and (= (car a) (car b)) (string<? (cdr a) (cdr b)))))

;; json-view : Maker   the resource's JSON tab (PublisherGenerator's json-html: the element model's
;; JsonParser into JsonXhtmlRenderer, json-html.rkt), each name a link to its definition and each
;; reference to what it names, coloured by Prism when the resource's XML is under 16,384 bytes
;; (PRISM_SIZE_LIMIT), for a build that writes JSON — a resource of a type R5 lacks too (the
;; publisher writes its JSON tab, if not its maturity and status)
(define (json-view p r s)
  (and (member "json" (site-formats s))
       (let* ([w (as-written p r s)]
              [structure (site-structure s)]
              [reference (site-reference s)]
              [view (lambda (w) (json-html w structure reference
                                       #:prism? (< (xml-size w structure #:up-to prism-size-limit) prism-size-limit)))])
         (per-language (view w) (lambda (l) (view (in-language w l #:parsed? (read-narrative? r s))))))))

;; Named is (named (listof (cons string string))): a kind's files under names of their own, not a
;; fragment's (the resource's base, the kind and the language). A name is relative to the pages'
;; `_includes`: a file the site serves as it stands (a download) is named `../<file>`
(struct named (files))

;; json-includes : Maker   the resource as its JSON file holds it, compact, as an include (R.json),
;; and the same escaped for an attribute or the text of a page (R.escaped.json: XmlEscaper.convert
;; of the wrapped text) — saveNativeResourceOutputs, for a resource whose JSON tab is written
(define (json-includes p r s)
  (and (member "json" (site-formats s))
       (let* ([base (format "~a-~a" (hash-ref r 'resourceType) (hash-ref r 'id))]
              [w (download-form p r s #:pages? #t)]
              [d (download-form p r s)]
              [text (wrap-liquid (json-compact w (site-structure s)))]
              [download (lambda (w) (json-download w (site-structure s)))])
         (named (append (list (cons (string-append base ".json") text)
                              (cons (string-append base ".escaped.json") (escape-xml text))
                              (cons (string-append "../" base ".json") (download d)))
                        (for/list ([l (in-list (site-languages s))])
                          (cons (string-append "../" l "/" base ".json") (download (in-language d l #:parsed? (read-narrative? r s))))))))))

;; openapi-file : Maker   a CapabilityStatement as the OpenAPI document beside the site
;; (`<id>.openapi.json`, openapi.rkt), licensed as the guide is (its SPDX code, named as the code
;; system names it); operations and search parameters read where the build's definitions hold them
(define (openapi-file p r s)
  (and (equal? (hash-ref r 'resourceType #f) "CapabilityStatement")
       (let* ([ig (site-ig s)]
              [license (hash-ref ig 'license #f)]
              [defs (site-definitions s)]
              [license-name (and (code-of? codes:spdx-license license)
                                 (hash-ref (coding-of codes:spdx-license license) 'display #f))]
              [resource-of (lambda (type) (lambda (u) (let ([d (defs u)])
                                                        (and d (equal? (hash-ref (def-resource d) 'resourceType #f) type)
                                                             (def-resource d)))))]
              [version (let ([v (hash-ref ig 'fhirVersion '())]) (if (pair? v) (car v) #f))])
         (named (list (cons (format "../~a.openapi.json" (hash-ref r 'id))
                            (openapi-text p #:fhir-version version
                                          #:license-name license-name
                                          #:license-url (and (string? license) (string-append "http://spdx.org/licenses/" license ".html"))
                                          #:operation (resource-of "OperationDefinition")
                                          #:search-parameter (resource-of "SearchParameter"))))))))

;; csv-files : Maker   a StructureDefinition's spreadsheets as text beside the site
;; (`StructureDefinition-<id>.csv`, and `-mappings.csv` for a profile or a logical model:
;; profile-csv.rkt), over the snapshot its pages draw
(define (csv-files p r s)
  (define sd (and (structure-definition? r) (drawn-snapshot s r)))
  (and sd (hash-ref sd 'snapshot #f)
       (let ([base (format "../StructureDefinition-~a" (hash-ref r 'id))]
             [mappings (mappings-csv sd)])
         (named (append (list (cons (string-append base ".csv") (profile-csv sd (site-xml s))))
                        (if mappings (list (cons (string-append base "-mappings.csv") mappings)) '()))))))

;; xlsx-file : Maker   a definition's spreadsheet beside the site (spreadsheets.rkt, xlsx.rkt):
;; `StructureDefinition-<id>.xlsx` of a profile with its snapshot, `ValueSet-`, `CodeSystem-`, and a
;; ConceptMap's by its id alone, as the publisher names them; its metadata the resource as the
;; build writes it, made at the run date
(define (xlsx-file p r s)
  (define type (hash-ref r 'resourceType #f))
  (define id (hash-ref r 'id ""))
  (define (made name sheets) (named (list (cons name (workbook-bytes sheets #:created (run-seconds (site-run-date s)))))))
  (case type
    [("StructureDefinition")
     (define w (as-written p r s))
     (and (hash-ref w 'snapshot #f)
          (made (format "../StructureDefinition-~a.xlsx" id) (structure-definition-sheets w (site-display s) (site-xml s))))]
    [("ValueSet") (made (format "../ValueSet-~a.xlsx" id) (value-set-sheets (as-written p r s) (site-display s)))]
    [("CodeSystem") (made (format "../CodeSystem-~a.xlsx" id) (code-system-sheets (as-written p r s) (site-display s)))]
    [("ConceptMap") (made (format "../~a.xlsx" id) (concept-map-sheets (as-written p r s) (site-display s)))]
    [else #f]))

;; site-display : Site -> (type value -> string)   a datatype's value as the publisher's DataRenderer
;; displays it (narrative.rkt)
(define (site-display s) (let ([c (narrative-context s)]) (lambda (t v) (display-value c t v))))

;; guide-spreadsheets : Site (listof Resource) -> (listof (cons string bytes))   the guide's two
;; spreadsheets beside the site: `all-profiles.xlsx` (every profile, by id as the CSV orders them)
;; and `observations-summary.xlsx` (its Observation profiles, written whatever their number, as the
;; publisher writes it), a coding's system by the name the summary gives it
(define (guide-spreadsheets s resources)
  (define created (run-seconds (site-run-date s)))
  (define sds (sort (for*/list ([r (in-list resources)] #:when (structure-definition? r)
                                [w (in-value (written-resource r s))] #:when (hash-ref w 'snapshot #f))
                      w)
                    string<? #:key (lambda (sd) (hash-ref sd 'id ""))))
  (define c (narrative-context s))
  (define (system-name system)
    (and system
         (let ([d (display-system c system)])
           (if (equal? d system)
               (let ([cs (let ([x ((site-definitions s) system)]) (and x (def-resource x)))])
                 (and cs (equal? (hash-ref cs 'resourceType #f) "CodeSystem") (let ([t (hash-ref cs 'title #f)]) (and (string? t) t))))
               d))))
  (append
   (if (null? sds) '()
       (list (cons "../all-profiles.xlsx" (workbook-bytes (all-profiles-sheets sds (site-display s) (site-xml s)) #:created created))))
   (list (cons "../observations-summary.xlsx"
               (workbook-bytes (observations-sheets (observation-profiles sds) system-name) #:created created)))))

;; written-resource : Resource Site -> Published   a guide resource as the build writes it
(define (written-resource r s)
  (as-written (published-resource r (site-ig s) #:example? (and ((site-example? s) r) #t) #:run-date (site-run-date s)) r s))

;; site-xml : Site -> (type value -> string)   a datatype's value as the publisher's XML (json-html)
(define (site-xml s) (lambda (t v) (datatype-xml t v (site-structure s))))

;; guide-profiles-csv : Site (listof Resource) -> (listof (cons string string))   all-profiles.csv:
;; every StructureDefinition's rows, by id as the publisher orders its resources
(define (guide-profiles-csv s resources)
  (define sds (for*/list ([r (in-list resources)] #:when (structure-definition? r)
                          [sd (in-value (drawn-snapshot s r))] #:when (and sd (hash-ref sd 'snapshot #f)))
                sd))
  (list (cons "../all-profiles.csv"
              (all-profiles-csv (sort sds string<? #:key (lambda (sd) (hash-ref sd 'id ""))) (site-xml s)))))

;; guide-package : IG (listof Resource) #:example? #:run-date #:include #:page #:json #:other #:targets
;;                 -> (listof (cons string (or string bytes)))
;; the guide's NPM package beside the site (`package.tgz`, package.rkt) and its manifest
;; (`package.manifest.json`), made from what the build has written: each resource is its JSON file
;; as the site's include holds it (R.json, `include` of its name, its Liquid wrapper taken away),
;; named by the type it is written as, an example in `examples/`; the guide first, then the rest by
;; type and id as the publisher reads them; each CapabilityStatement's OpenAPI document (`page` of
;; its name) in `openapi/`; `other/spec.internals`, where other guides find this one's pages
;; (`targets`: the site's pages), and `other` (the project's publication request). Dated, and its
;; files stamped, with the build's run date. A resource with no include is `json` of it. Needs no
;; Site: made in the build's own process once the pages are rendered.
(define (guide-package ig resources #:example? example? #:run-date run-date #:include include #:page page
                       #:json [json-fallback #f] #:other [other '()] #:targets [targets '()])
  (define (guide-of? r) (and (equal? (hash-ref r 'resourceType #f) "ImplementationGuide")
                             (equal? (hash-ref r 'url #f) (hash-ref ig 'url #f))))
  (define key (lambda (r) (cons (hash-ref r 'resourceType "") (hash-ref r 'id ""))))
  (define ordered
    (append (filter guide-of? resources)
            (sort (filter (lambda (r) (not (guide-of? r))) resources)
                  (lambda (a b) (let ([ka (key a)] [kb (key b)])
                                  (or (string<? (car ka) (car kb))
                                      (and (string=? (car ka) (car kb)) (string<? (cdr ka) (cdr kb)))))))))
  ;; json-of : Resource -> bytes   a resource's compact JSON, as its include holds it
  (define (json-of r)
    (define base (format "~a-~a" (hash-ref r 'resourceType) (hash-ref r 'id)))
    (define held (include (string-append base ".json")))
    ;; the wrapper is ASCII, so it is cut off the bytes as they are
    (if held
        (subbytes held (bytes-length #"{% raw %}") (- (bytes-length held) (bytes-length #"{% endraw %}")))
        (json-fallback r)))
  (define jsons (for/list ([r (in-list ordered)]) (json-of r)))
  (define resource-entries
    (for/list ([r (in-list ordered)] [j (in-list jsons)])
      (define written (let ([m (regexp-match #rx#"^{\"resourceType\":\"([^\"]*)\"" j)]) (if m (bytes->string/utf-8 (cadr m)) (hash-ref r 'resourceType))))
      (entry (if (example? r) 'example 'resource) (format "~a-~a.json" written (hash-ref r 'id)) j)))
  (define openapi-entries
    (for*/list ([r (in-list ordered)] #:when (equal? (hash-ref r 'resourceType #f) "CapabilityStatement")
                [name (in-value (format "~a.openapi.json" (hash-ref r 'id)))]
                [b (in-value (page name))] #:when b)
      (entry 'openapi name b)))
  (define versions (let ([v (hash-ref ig 'fhirVersion '())]) (if (list? v) v (list v))))
  (define date (package-date run-date))
  (define canonical (or (canonical-of-guide ig) ""))
  (define internals
    (spec-internals-text
     #:name (hash-ref ig 'packageId "") #:fhir-version (if (pair? versions) (car versions) "")
     #:web canonical #:date (if (>= (string-length run-date) 10) (substring run-date 0 10) run-date)
     #:date-time (string-append date (package-zone run-date))
     #:paths (append* (for/list ([r (in-list ordered)] [j (in-list jsons)])
                        (resource-paths r j canonical (guide-of? r)
                                        (lambda (r) (published-resource r ig #:example? (and (example? r) #t) #:run-date run-date)))))
     #:targets targets))
  (list (cons "package.tgz"
              (package-tgz (append resource-entries openapi-entries
                                   (list (entry 'other "spec.internals" (string->bytes/utf-8 internals)))
                                   (for/list ([o (in-list other)]) (entry 'other (car o) (cdr o))))
                           #:package-json (package-json-text ig #:date date #:fhir-versions versions #:url canonical)
                           #:mtime (run-seconds run-date)))
        (cons "package.manifest.json" (package-manifest-text ig #:date date #:fhir-versions versions))))

;; guide-zips : (listof Resource) #:example? #:run-date #:site-file #:site-names
;;              -> (listof (cons string bytes))
;; the archives beside the package (generateExampleZip, generateCsvZip): `examples.json.zip`, each
;; example's JSON download as the site holds it, `csvs.zip`, every CSV file of the site, and
;; `excels.zip`, every spreadsheet (generateZipByExtension); in name
;; order (the publisher's are in a hash set's), stamped with the run date. An archive with nothing
;; to hold is not made, as the publisher makes none.
;; run-zip-time : string -> (list y mo d h mi s)   the run date as an archive stamps its files
(define (run-zip-time run-date) (let ([ps (run-parts run-date)]) (if ps (take ps 6) '(1980 1 1 0 0 0))))

(define (guide-zips resources #:example? example? #:run-date run-date #:site-file site-file #:site-names names)
  (define when (run-zip-time run-date))
  (define (archive name files)
    (if (null? files) '() (list (cons name (zip-bytes (sort files string<? #:key car) when)))))
  (append
   (archive "examples.json.zip"
            (for*/list ([r (in-list resources)] #:when (example? r)
                        [n (in-value (format "~a-~a.json" (hash-ref r 'resourceType "") (hash-ref r 'id "")))]
                        [b (in-value (site-file n))] #:when b)
              (cons n b)))
   (archive "csvs.zip"
            (for*/list ([n (in-list names)] #:when (regexp-match? #rx"[.]csv$" n)
                        [b (in-value (site-file n))] #:when b)
              (cons n b)))
   (archive "excels.zip"
            (for*/list ([n (in-list names)] #:when (regexp-match? #rx"[.]xlsx$" n)
                        [b (in-value (site-file n))] #:when b)
              (cons n b)))))

;; resource-package-json : Site Resource -> bytes   a resource's JSON as its include holds it,
;; made anew (for a build that wrote no include for it)
(define (resource-package-json s r)
  (define p (published-resource r (site-ig s) #:example? (and ((site-example? s) r) #t) #:run-date (site-run-date s)))
  (string->bytes/utf-8 (json-compact (download-form p r s #:pages? #t) (site-structure s))))

;; resource-paths : Resource bytes string boolean (Resource -> Published) -> (listof (cons string string))   where a
;; resource's page is, by each canonical it is known by (SpecMapManager.path, makeSpecFile): its url
;; when that is not its place under the guide's canonical, its url with its version, and its place
(define (resource-paths r json canonical guide? published)
  (define j (top-level-primitives json))
  (define type (hash-ref r 'resourceType ""))
  (define id (hash-ref r 'id ""))
  (define link (if guide? "index.html" (format "~a-~a.html" type id)))
  (define place (format "~a/~a/~a" canonical type id))
  ;; as the publisher holds it: a resource written as another type (an R5 ActorDefinition as a
  ;; Basic) keeps its url and version
  (define held (if (hash-ref j 'url #f) j (published r)))
  (define (of k) (let ([v (hash-ref held k #f)]) (and (string? v) v)))
  (define url (of 'url))
  (define version (and url (of 'version)))
  (append (if (and url (not (equal? url place))) (list (cons url link)) '())
          (if (and url version) (list (cons (string-append url "|" version) link)) '())
          (list (cons place link))))

;; package-zone : string -> string   the run date's zone as Java's `Z` writes it ("+0000")
(define (package-zone when)
  (define ps (run-parts when))
  (define off (if ps (list-ref ps 6) 0))
  (define a (abs off))
  (format "~a~a~a" (if (< off 0) "-" "+")
          (pad2 (quotient a 60)) (pad2 (remainder a 60))))
(define (pad2 n) (let ([t (number->string n)]) (if (< (string-length t) 2) (string-append "0" t) t)))

;; canonical-of-guide : IG -> string|#f   the guide's canonical (its url before /ImplementationGuide/)
(define (canonical-of-guide ig)
  (define u (hash-ref ig 'url #f))
  (and (string? u) (let ([m (regexp-match #rx"^(.*)/ImplementationGuide/[^/]*$" u)]) (if m (cadr m) u))))

;; run-parts : string -> (list y mo d h mi s offset-minutes)|#f   a FHIR dateTime's parts
(define (run-parts when)
  (define m (regexp-match #px"^(\\d{4})-(\\d{2})-(\\d{2})(?:T(\\d{2}):(\\d{2})(?::(\\d{2}))?(?:[.]\\d+)?(Z|([+-])(\\d{2}):(\\d{2}))?)?" when))
  (and m (let ([n (lambda (i) (if (list-ref m i) (string->number (list-ref m i)) 0))])
           (list (n 1) (n 2) (n 3) (n 4) (n 5) (n 6)
                 (if (list-ref m 8) (* (if (equal? (list-ref m 8) "-") -1 1) (+ (* 60 (n 9)) (n 10))) 0)))))

;; package-date : string -> string   the run date as package.json writes it, "yyyyMMddHHmmss", in the
;; zone it is given in
(define (package-date when)
  (define ps (run-parts when))
  (if ps
      (apply format "~a~a~a~a~a~a" (for/list ([v (in-list (take ps 6))] [w (in-list '(4 2 2 2 2 2))])
                                    (let ([t (number->string v)]) (string-append (make-string (max 0 (- w (string-length t))) #\0) t))))
      ""))

;; run-seconds : string -> natural   the run date as seconds since 1970 (UTC), 0 for none
(define (run-seconds when)
  (define ps (run-parts when))
  (if ps
      (let*-values ([(y mo d h mi sec off) (apply values ps)]
                    ;; days from 1970-01-01 to the date (the proleptic Gregorian calendar)
                    [(yy) (if (<= mo 2) (sub1 y) y)]
                    [(era) (quotient yy 400)]
                    [(yoe) (- yy (* era 400))]
                    [(doy) (+ (quotient (+ (* 153 (+ mo (if (> mo 2) -3 9))) 2) 5) (sub1 d))]
                    [(doe) (+ (* yoe 365) (quotient yoe 4) (- (quotient yoe 100)) doy)]
                    [(days) (+ (* era 146097) doe -719468)])
        (max 0 (- (+ (* days 86400) (* h 3600) (* mi 60) sec) (* off 60))))
      0))

;; download-form : Published Resource Site #:pages? boolean -> Published   a resource as written
;; (as-written), in the form the publisher's own types take (cross-version). The guide's lists its
;; resources: with `pages?` (its include) each with the page it is on, without (its download) not
(define (download-form p r s #:pages? [pages? #f])
  (define written (cross-version (as-written p r s) s))
  (if (guide? r s)
      (hash-set written 'definition (hash-ref (published-guide (site-ig s) #:pages? pages?) 'definition))
      written))

;; translated : json-object string -> json-object   an object's primitives switched to a language:
;; a primitive whose `_` sibling carries a translation into it takes the translation's content,
;; and every translation is taken away (a sibling left with nothing is left out)
(define (translated o lang)
  (for/fold ([o o]) ([(k sib) (in-hash o)]
                     #:when (and (hash? sib) (regexp-match? #rx"^_" (symbol->string k))
                                 (pair? (extensions-of sib ext:translation))))
    (define base (string->symbol (substring (symbol->string k) 1)))
    (define into (for/first ([t (in-list (extensions-of sib ext:translation))]
                             #:when (let ([l (part-value t ext:translation "lang")])
                                      (and (string? l) (string-ci=? l lang))))
                   (part-value t ext:translation "content")))
    (define rest (filter (lambda (e) (not (memq e (extensions-of sib ext:translation)))) (hash-ref sib 'extension '())))
    (define sib* (if (null? rest) (hash-remove sib 'extension) (hash-set sib 'extension rest)))
    (let* ([o (if (string? into) (hash-set o base into) o)]
           [o (if (zero? (hash-count sib*)) (hash-remove o k) (hash-set o k sib*))])
      o)))

;; read-narrative? : Resource Site -> (string -> boolean)   whether a narrative's div is one the
;; IG Publisher read rather than kept as it made it: one the resource's source holds, and any of a
;; resource that is no example (a definition's narrative is made as text and read)
(define (read-narrative? r s)
  (if (not ((site-example? s) r))
      (lambda (div) #t)
      (let ([held (let walk ([v r] [acc (hash)])
                    (cond [(hash? v) (for/fold ([acc (let ([d (hash-ref v 'div #f)]) (if (string? d) (hash-set acc d #t) acc))])
                                               ([x (in-hash-values v)])
                                       (walk x acc))]
                          [(list? v) (for/fold ([acc acc]) ([x (in-list v)]) (walk x acc))]
                          [else acc]))])
        (lambda (div) (hash-ref held div #f)))))

;; narrative-view : Maker   the `html` fragment: the resource's narrative as its page shows it
;; (PublisherGenerator renders it again for the page, without the header line a generated
;; narrative begins with). A value set's is drawn by valueset-render's narrative, in each language
;; as the resource is switched to it (its box then says the language). A resource of a type drawn
;; for its page by a renderer of its own that is not here (a profile's tables in the narrative's
;; mode, a capability statement, an implementation guide, an operation definition, an actor, a
;; Bundle as the document it is) is not made. Any other's is its narrative, the one the build
;; writes into it (the Site's `narrative`), without the header line, the same in every language.
(define narrative-redrawn
  '("StructureDefinition" "CapabilityStatement" "ImplementationGuide" "OperationDefinition" "Basic"
    "ActorDefinition" "Bundle"))
(define (narrative-view p r s)
  (define type (hash-ref r 'resourceType #f))
  (cond
    [(equal? type "ValueSet")
     (define pin (ig-parameter (site-ig s) (code:ig-parameters "pin-canonicals")))
     (define (view vs)
       (compose-xhtml (valueset-narrative (pinned-value-set (site-definitions s) pin vs) (site-definitions s)
                                          #:fetched (site-fetched-value-set s) #:code-display (site-code-display s)
                                          #:pin (lambda (u) (pinned (site-definitions s) pin u))
                                          #:xmlns? #f)
                     #:xml? #t #:pretty? #f))
     (per-language (view r) (lambda (l) (view (in-language r l))))]
    [(member type narrative-redrawn) #f]
    [else
     (define text (or (made-narrative r s) ((site-narrative s) r)))
     (define div (and (hash? text) (hash-ref text 'div #f)))
     (and (string? div) (regexp-replace header-line div ""))]))

;; header-line : regexp   the line a generated narrative begins with (renderResourceHeader)
(define header-line #rx"<p class=\"res-header-id\"><b>[^<]*</b></p>")

;; in-language : json string -> json   a resource switched to a language (LanguageUtils.switchLanguage
;; with markLanguage): it and every resource inside it but a contained one say they are in it; the
;; copy is the resource as the publisher holds it, written: a value's translations are taken away
;; (translated), one into the language taking the value's place; a narrative it read (`parsed?`:
;; read-narrative?) is its XHTML written again
;; (rewritten-xhtml), one it made is as it made it; a narrative that says it is in another language
;; is left out of a resource switched (the status stays). (What else switching does — a translation put in a
;; text's place, a generated narrative made again in the language — needs translations or
;; narratives this build does not have.)
(define (in-language j lang #:parsed? [parsed? (lambda (div) #t)])
  (define (primary t) (car (string-split (string-downcase t) "-")))
  (define (other-language? div)
    (define m (regexp-match #rx"^<div[^>]*[ \t\r\n](?:xml:lang|lang)=\"([^\"]*)\"" div))
    (and m (not (equal? (cadr m) "")) (not (equal? (primary (cadr m)) (primary lang)))))
  (define (narrative t switched?)
    (define div (hash-ref t 'div #f))
    (cond
      [(not (string? div)) t]
      [(and switched? (other-language? div)) (hash-remove t 'div)]
      [(parsed? div) (hash-set t 'div (or (rewritten-xhtml div) div))]
      [else t]))
  (let walk ([v j] [contained? #f])
    (cond
      [(hash? v)
       (define resource? (string? (hash-ref v 'resourceType #f)))
       (define inner (for/hasheq ([(k x) (in-hash (translated v lang))])
                       (values k (cond
                                   [(and resource? (eq? k 'text) (hash? x)) (narrative x (not contained?))]
                                   ;; a narrative inside an element (a document's section)
                                   [(and (eq? k 'text) (hash? x) (string? (hash-ref x 'div #f))) (narrative x #f)]
                                   [else (walk x (eq? k 'contained))]))))
       (if (and resource? (not contained?)) (hash-set inner 'language lang) inner)]
      [(list? v) (for/list ([x (in-list v)]) (walk x contained?))]
      [else v])))

(define prism-size-limit 16384)

;; site-structure : Site -> (string -> (cons StructureDefinition web-path)|#f)   a type (by name or
;; canonical) to its definition and page, from the definitions the guide's pages name
(define (site-structure s)
  (lambda (t)
    (define d ((site-definitions s) (if (regexp-match? #rx"^[a-z]+:" t) t (core-definition-url t))))
    (and d (equal? (hash-ref (def-resource d) 'resourceType #f) "StructureDefinition") (def-path d)
         (cons (def-resource d) (def-path d)))))

;; site-reference : Site -> (string -> string|#f)   IGKnowledgeProvider.resolveReference: a
;; definition's page; else a `Type/id` (relative to the guide's canonical) the guide holds, as its
;; page (the `base` property, else `Type-id.html`)
(define (site-reference s)
  (define canonical (regexp-replace #rx"/ImplementationGuide/[^/]*$" (hash-ref (site-ig s) 'url "") ""))
  (lambda (ref)
    (define d ((site-definitions s) ref))
    (cond
      [(and d (def-path d)) (def-path d)]
      [else
       (define rel (if (string-prefix? ref (string-append canonical "/")) (substring ref (add1 (string-length canonical))) ref))
       (define g (and (= (length (string-split rel "/" #:trim? #f)) 2) (guide-by-ref s rel)))
       (and g (let ([base ((site-property s) g "base")])
                (if base
                    (string-replace (string-replace base "{{[id]}}" (hash-ref g 'id)) "{{[type]}}" (hash-ref g 'resourceType))
                    (format "~a-~a.html" (hash-ref g 'resourceType) (hash-ref g 'id)))))])))

;; classic-mappings-view : Resource Site boolean boolean -> string|#f   maps-classic: the mappings
;; of the snapshot the site draws, or of the differential
(define (classic-mappings-view r s complete? diff?)
  (define sd (drawn-snapshot s r))
  (and sd (classic-mappings (string-append (site-spec-path s) "/") sd complete? diff?)))

;; dictionary-view : Published Resource Site View boolean -> string|#f   dict: the data dictionary of
;; the elements a view shows (the snapshot's, with or without what the profile prohibits; the
;; differential's with what it implies; the key elements'; the must-support ones')
(define (dictionary-view p r s view profiled-out?)
  (define sd (drawn-snapshot s r))
  (and sd (hash-ref sd 'snapshot #f)
       (dictionary (table-context sd (site-definitions s) (string-append (site-spec-path s) "/")
                                  #:code-display (site-code-display s) #:fetched-value-set (site-fetched-value-set s))
                   sd
                   (case view
                     [(diff) (supplemented-differential sd)]
                     [(key) (view-elements (key-elements sd (lambda (u) (let ([d ((site-definitions s) u)]) (and d (def-resource d))))))]
                     [(must-support) (view-elements (must-support-elements sd))]
                     [else (hash-ref (hash-ref sd 'snapshot) 'element '())])
                   (case view [(diff) 2] [(must-support) 3] [(key) 4] [else 1])
                   (case view [(diff) "diff_"] [(must-support) "ms_"] [(key) "key_"] [else ""])
                   #:profiled-out? profiled-out?)))

;; terminology-view : Published Resource Site View -> string|#f   tx and txDiff: the bindings of the
;; snapshot's elements (all, the key elements', the must-support ones) or of the differential's (all,
;; those it marks must-support)
(define (terminology-view p r s view)
  (define sd (drawn-snapshot s r))
  (define (snapshot) (hash-ref (hash-ref sd 'snapshot (hasheq)) 'element '()))
  (define (differential) (hash-ref (hash-ref sd 'differential (hasheq)) 'element '()))
  (and sd
       (terminology-table
        (tx (site-definitions s) (site-fetched-value-set s) (string-append (site-spec-path s) "/"))
        sd
        (case view
          [(key) (view-elements (key-elements sd (lambda (u) (let ([d ((site-definitions s) u)]) (and d (def-resource d))))))]
          [(must-support) (filter (lambda (e) (must-support-element? sd e)) (snapshot))]
          [(diff) (differential)]
          [(diff-must-support) (filter (lambda (e) (eq? (hash-ref e 'mustSupport #f) #t)) (differential))]
          [else (snapshot)])
        #:diff? (and (memq view '(diff diff-must-support)) #t))))

;; invariants-view : Published Resource Site View -> string|#f   invOldMode: the constraints of the
;; elements a view shows (the snapshot's, the key elements', the differential's with what it implies)
(define (invariants-view p r s view)
  (define sd (drawn-snapshot s r))
  (and sd
       (invariants-table sd
                         (case view
                           [(diff) (supplemented-differential sd)]
                           [(key) (view-elements (key-elements sd (lambda (u) (let ([d ((site-definitions s) u)]) (and d (def-resource d))))))]
                           [else (hash-ref (hash-ref sd 'snapshot (hasheq)) 'element '())]))))

;; obligations-for-actors : Published Resource Site boolean -> (listof (cons string string))   the
;; publisher's obligationsForActor: for each actor the guide defines, sorted by its id, the
;; obligations table under that actor's own anchor prefix and table id (the table is the same:
;; the actor list cut down to one changes only the summary view's obligation lists)
(define (obligations-for-actors p r s all?)
  (define actors (sort (guide-actors s) string<? #:key actor-id))
  (for/list ([a (in-list actors)] [i (in-naturals)] #:unless (string=? (actor-id a) ""))
    (define prefix (format "~a~a" (if all? "ooa" "oo") i))
    (cons (actor-id a)
          (profile-view p r s 'obligations all? 'obligations #:prefix prefix #:inner-prefix prefix
                        #:id-suffix (format "~a~a" (if all? "OA" "O") i)
                        #:actors (if (hash-ref a 'url #f) (list (hash-ref a 'url)) '())))))

;; guide-actors : Site -> (listof ActorDefinition)   the ActorDefinitions the guide holds
(define (guide-actors s)
  (guide-of-type s "ActorDefinition"))
;; guide-actor-urls : Site -> (listof string)   the actor list a table is drawn with (the publisher's
;; white list: the guide's actors; the actors an obligation names that are defined elsewhere are
;; not added yet)
(define (guide-actor-urls s) (filter values (map (lambda (a) (hash-ref a 'url #f)) (guide-actors s))))

;; actor-id : ActorDefinition -> string   its id, else its url's last step
(define (actor-id a)
  (cond [(hash-ref a 'id #f)]
        [(hash-ref a 'url #f) => (lambda (u) (car (regexp-match #rx"[^/]*$" u)))]
        [else ""]))

;; profile-view : Published Resource Site View boolean -> string|#f   a view of a profile (the IG
;; Publisher's StructureDefinitionRenderer.snapshot, .diff, .byKey and .byMustSupport over
;; generateTable), drawn from the snapshot the Site gives: the differential view takes what a row
;; inherits from it, the key-element and must-support views draw a copy of the profile whose snapshot
;; is their selection of it (profile-views.rkt). A View is 'snapshot | 'diff | 'key | 'must-support;
;; `all?` is the `-all` fragment, the same table under the publisher's other anchor prefix and table
;; id suffix.
(define (profile-view p r s view all? [mode 'summary] #:prefix [prefix* #f] #:id-suffix [suffix* #f]
                      #:actors [actors (guide-actor-urls s)] #:inner-prefix [inner-prefix #f])
  (define sd (drawn-snapshot s r))
  (define diff? (eq? view 'diff))
  (define-values (letter selection)
    (case view
      [(snapshot) (values "s" #f)]
      [(diff) (values "" #f)]
      [(obligations) (values "o" #f)]
      [(key) (values "k" (and sd (key-elements sd (lambda (u) (let ([d ((site-definitions s) u)]) (and d (def-resource d)))))))]
      [else (values "m" (and sd (must-support-elements sd)))]))
  (and sd (hash-ref sd 'snapshot #f)
       (if (null? (hash-ref (hash-ref sd (if diff? 'differential 'snapshot) (hasheq)) 'element '()))
           ""
           (compose-xhtml
            (profile-table (if selection (hash-set sd 'snapshot (hasheq 'element (view-elements selection))) sd)
                           (site-definitions s) (string-append (site-spec-path s) "/")
                           #:diff? diff?
                           #:mode mode #:actors actors #:inner-prefix inner-prefix
                           #:prefix (or prefix* (string-append (mode-letter mode) letter (if all? "a" "")))
                           #:id-suffix (or suffix* (string-append (mode-letter mode) (if (string=? letter "") "D" (string-upcase letter)) (if all? "A" "")))
                           #:all-invariants? (not (memq view '(diff must-support)))
                           #:opaque (if selection (view-opaque selection) (lambda (e) #f))
                           #:code-display (site-code-display s)
                           #:fetched-value-set (site-fetched-value-set s))))))

;; mode-letter : Mode -> string   the renderer's mc(mode): what the bindings and obligations views
;; put before a view's anchor prefix and table id suffix
(define (mode-letter mode) (case mode [(bindings) "b"] [(obligations) "o"] [else ""]))

;; A Unit is (list kind files reads): one kind's fragments of one resource — (name . text) each —
;; and what making them read (reads.rkt), the resource itself among it. A unit is what a later
;; build keeps or makes again.

;; resource-units : Resource Site #:kinds (listof string)|#f -> (listof Unit)   the resource's
;; fragments kind by kind, in the order of `kinds`; with `#:kinds`, those kinds alone
(define (resource-units r s #:kinds [only #f])
  (define p (published-resource r (site-ig s) #:example? (and ((site-example? s) r) #t)
                                #:run-date (site-run-date s)))
  (define base (format "~a-~a" (hash-ref r 'resourceType) (hash-ref r 'id)))
  (define self (cons 'ref (format "~a/~a" (hash-ref r 'resourceType) (hash-ref r 'id))))
  (for/list ([k (in-list kinds)] #:when (or (not only) (member (car k) only)))
    (define-values (files reads)
      (call/reads (lambda () (read! self) (kind-files k p r s base))))
    (list (car k) files reads)))

;; drawing : (-> X) -> (values X (listof string))   the thunk's value, and the names of the tree
;; lines' images the tables it drew name (table.rkt `current-named-backgrounds`)
(define (drawing thunk)
  (define named (box '()))
  (define v (parameterize ([current-named-backgrounds named]) (thunk)))
  (values v (unbox named)))

;; drawn-backgrounds : (listof string) string -> (listof (cons string bytes))   of the images
;; named, those the publication pack does not hold — the IG Publisher draws them as it writes a
;; table — as files of the pages in a folder ("" the top, "en/" a language's)
(define (drawn-backgrounds names folder)
  (for*/list ([n (in-list (remove-duplicates names))]
              #:unless (static-image n)
              [image (in-value (named-background n))] #:when image)
    (cons (string-append "../" folder n) image)))

;; kind-files : (cons string Maker) Resource Resource Site string -> (listof Fragment)   a kind's
;; fragments of a resource, named as the IG Publisher names them
(define (kind-files k p r s base)
  (define-values (text named) (drawing (lambda () ((cdr k) p r s))))
  (define (folder l) (string-append l "/"))
  (cond
    [(not text) '()]
    [(named? text) (append (named-files text) (drawn-backgrounds named ""))]
    [(per-language? text)
     (append
      (append*
       (for/list ([l (in-list (site-languages s))])
         (define-values (each named-here) (drawing (lambda () ((per-language-each text) l))))
         (cons (cons (string-append base "-" (car k) "-" l ".xhtml") (wrap-liquid each))
               (drawn-backgrounds named-here (folder l)))))
      (list (cons (string-append base "-" (car k) ".xhtml") (wrap-liquid (per-language-plain text))))
      (drawn-backgrounds named ""))]
    ;; a kind of a computed part (`<actor>`): a fragment for each, in no other language
    [(list? text)
     (append
      (for/list ([t (in-list text)] #:when (cdr t))
        (cons (string-append base "-" (string-replace (car k) "<actor>" (car t)) ".xhtml") (wrap-liquid (cdr t))))
      (drawn-backgrounds named ""))]
    [else
     (let ([wrapped (wrap-liquid text)])
       (append
        (for/list ([l (in-list (site-languages s))]) (cons (string-append base "-" (car k) "-" l ".xhtml") wrapped))
        (list (cons (string-append base "-" (car k) ".xhtml") wrapped))
        (append* (for/list ([f (in-list (cons "" (map folder (site-languages s))))]) (drawn-backgrounds named f)))))]))

;; resource-fragments : Resource Site -> (listof Fragment)   every fragment of `kinds` the IG
;; Publisher writes for the resource
(define (resource-fragments r s) (append* (map cadr (resource-units r s))))

(module+ test
  (require rackunit)
  (define ig (hasheq 'resourceType "ImplementationGuide" 'id "g" 'url "http://x/ImplementationGuide/g"
                     'version "1.0" 'packageId "x.y"))
  (define s (site ig "x.y" "http://hl7.org/fhir/R4" "dev" (lambda (r) (equal? (hash-ref r 'id) "ex")) (lambda (r) #t) '("en") (lambda (u) #f) "2026-01-02T03:04:05+00:00" '() '("json") (lambda (r n) #f)
                  (lambda (r) #f) (lambda (sys v c) #f) (lambda (u) #f) (lambda () '()) (lambda (u) (cons 'error "none")) (lambda (u l) #f) (lambda (r) #f) (lambda (u) #f)))
  (define ex (hasheq 'resourceType "Patient" 'id "ex"))
  ;; search-params: one a code — the guide's own, else the one of fewer bases — sorted by code
  (let* ([sp (lambda (code bases [d "d"]) (hasheq 'resourceType "SearchParameter" 'url (string-append "http://x/" code (number->string (length bases)))
                                                  'code code 'base bases 'type "token" 'description d 'expression "Patient.x"))]
         [s2 (struct-copy site s [search-parameters
                                  (lambda () (list (list (sp "b" '("Patient" "Person")) #f "core")
                                                   (list (sp "b" '("Patient") "the [patient](patient.html)") #f "core")
                                                   (list (sp "a" '("Patient" "Person")) "SearchParameter-a.html" "x.y")
                                                   (list (sp "a" '("Patient")) #f "core")
                                                   (list (sp "c" '("Observation")) #f "core")))])]
         [t (search-params (hasheq 'type "Patient") (hasheq 'resourceType "StructureDefinition") s2)])
    (check-true (string-contains? t "<td>\r\n      <a href=\"SearchParameter-a.html\">a</a>\r\n    </td>"))
    (check-true (string-contains? t "<a href=\"https://hl7.org/fhir/R4/search.html#token\">token</a>"))
    (check-true (string-contains? t "<a href=\"http://hl7.org/fhir/R4/patient.html\">patient</a>"))
    (check-false (regexp-match? #rx">c<" t))
    (check-true (< (caar (regexp-match-positions #rx">a<" t)) (caar (regexp-match-positions #rx"<td>b</td>" t)))))
  ;; a profile's summary: a required element with no snapshot to place it counts as nested, as the
  ;; publisher counts it; a slicing's sentence takes the count first
  (let ([t ((profile-summary #f)
            (hasheq 'type "Patient" 'derivation "constraint"
                    'differential (hasheq 'element (list (hasheq 'id "Patient" 'path "Patient")
                                                         (hasheq 'id "Patient.gender" 'path "Patient.gender" 'min 1 'mustSupport #t)
                                                         (hasheq 'id "Patient.name" 'path "Patient.name"
                                                                 'slicing (hasheq 'rules "closed" 'discriminator (list (hasheq 'type "value" 'path "use")))))))
            (hasheq 'resourceType "StructureDefinition") s)])
    (check-true (string-contains? t "<p>Mandatory: 0 element(1 nested mandatory element)<br/> Must-Support: 1 element</p>"))
    (check-true (string-contains? t "<li>The element 1 is sliced based on the value of Patient.name (Closed)</li>")))
  (define fr (resource-fragments ex s))
  (check-equal? (map car fr)
                '("Patient-ex-maturity-en.xhtml" "Patient-ex-maturity.xhtml" "Patient-ex-status-en.xhtml" "Patient-ex-status.xhtml"
                  "Patient-ex-validate-en.xhtml" "Patient-ex-validate.xhtml" "Patient-ex-history-en.xhtml" "Patient-ex-history.xhtml"
                  "Patient-ex-contained-index-en.xhtml" "Patient-ex-contained-index.xhtml"
                  "Patient-ex-ip-statements-en.xhtml" "Patient-ex-ip-statements.xhtml"
                  "Patient-ex-json-html-en.xhtml" "Patient-ex-json-html.xhtml"
                  "Patient-ex.json" "Patient-ex.escaped.json" "../Patient-ex.json" "../en/Patient-ex.json"))
  ;; (this Site knows no definitions: a resource's elements are written by its type's)
  (check-equal? (cdr (assoc "Patient-ex.json" fr)) "{% raw %}{\"resourceType\":\"Patient\"}{% endraw %}")
  (check-equal? (cdr (assoc "Patient-ex.escaped.json" fr)) "{% raw %}{&quot;resourceType&quot;:&quot;Patient&quot;}{% endraw %}")
  ;; the file a reader downloads, pretty printed, and its copy in each language
  (check-equal? (cdr (assoc "../Patient-ex.json" fr)) "{\r\n  \"resourceType\" : \"Patient\"\r\n}")
  ;; the JSON tab: with no definitions here, the resource's type alone; a language's copy is the
  ;; resource switched to it (a resource inside it too, a contained one not)
  (check-true (string-contains? (cdr (assoc "Patient-ex-json-html.xhtml" fr)) "\"resourceType\" : \"Patient\""))
  (check-equal? (in-language (hasheq 'resourceType "Bundle" 'entry (list (hasheq 'resource (hasheq 'resourceType "Patient" 'contained (list (hasheq 'resourceType "Basic")))))) "en")
                (hasheq 'resourceType "Bundle" 'language "en"
                        'entry (list (hasheq 'resource (hasheq 'resourceType "Patient" 'language "en" 'contained (list (hasheq 'resourceType "Basic")))))))
  ;; a copy in a language: a read narrative written again, one in another language left out, a
  ;; translation into the language in the value's place and every translation taken away
  (define (tr l c) (hasheq 'url (extension-definition-url ext:translation)
                           'extension (list (hasheq 'url "lang" 'valueCode l) (hasheq 'url "content" 'valueString c))))
  (check-equal? (in-language (hasheq 'resourceType "Patient"
                                     'text (hasheq 'status "generated" 'div "<div xmlns=\"http://www.w3.org/1999/xhtml\"><p></p></div>")
                                     'gender "x" '_gender (hasheq 'extension (list (tr "en" "y") (tr "fr" "z"))))
                             "en")
                (hasheq 'resourceType "Patient" 'language "en" 'gender "y"
                        'text (hasheq 'status "generated" 'div "<div xmlns=\"http://www.w3.org/1999/xhtml\"><p/></div>")))
  (check-equal? (in-language (hasheq 'resourceType "Patient"
                                     'text (hasheq 'status "generated" 'div "<div xmlns=\"http://www.w3.org/1999/xhtml\" lang=\"fr-LU\"><p></p></div>"))
                             "en" #:parsed? (lambda (d) #f))
                (hasheq 'resourceType "Patient" 'language "en" 'text (hasheq 'status "generated")))
  (check-equal? (in-language (hasheq 'resourceType "Patient" 'text (hasheq 'status "generated" 'div "<div><p></p></div>")) "en"
                             #:parsed? (lambda (d) #f))
                (hasheq 'resourceType "Patient" 'language "en" 'text (hasheq 'status "generated" 'div "<div><p></p></div>")))
  (check-equal? (cdr (assoc "Patient-ex-ip-statements.xhtml" fr)) "{% raw %}No use of external IP (other than from the FHIR specification){% endraw %}")
  (check-equal? (cdr (assoc "Patient-ex-maturity.xhtml" fr)) "{% raw %}{% endraw %}")
  (check-equal? (cdr (assoc "Patient-ex-status.xhtml" fr))
                (string-append "{% raw %}<table role=\"presentation\" class=\" data-fhir=\"generated-heirarchy\"colsi\"><tr><td>Publisher: </td><td>"
                               "<a href=\"http://hl7.org/fhir/R4/versions.html#maturity\">Status</a>: </td><td>"
                               "<a href=\"http://hl7.org/fhir/R4/versions.html#maturity\">Maturity Level: n/a</a></td><td>"
                               "<a href=\"http://hl7.org/fhir/R4/versions.html#std-process\">Standards Status: n/a</a></td></tr></table>\r\n{% endraw %}"))
  (check-true (regexp-match? #rx"data-fhir-validate-ig=\"x.y#dev\"" (cdr (assoc "Patient-ex-validate.xhtml" fr))))
  (check-false (assoc "Bundle-b-status.xhtml" (resource-fragments (hasheq 'resourceType "Bundle" 'id "b") s)))
  (check-equal? (owner-link "www.hl7.org") "http://www.hl7.org")
  (check-equal? (owner-link "http://hl7.org") "http://hl7.org")
  (check-equal? (escape-xml "a<b>'\"&") "a&lt;b&gt;'&quot;&amp;"))
