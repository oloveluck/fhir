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
;;;   (what a definition's "uses" fragment scans).
;;;   A Maker is (Published Resource Site -> string|#f): #f when the IG Publisher writes no such
;;;   fragment for the resource.
;;;   A Fragment is (cons file-name text), the name relative to `_includes`.

(require racket/contract racket/list racket/string racket/match
         fhir/kernel/extension-definition
         (only-in fhir/igtools/extensions ext:structuredefinition-fmm)
         (only-in fhir/core/r4/extensions ext:structuredefinition-standards-status)
         (only-in fhir/core/r4/extensions ext:obligation-profile-flag)
         (only-in fhir/igtools/extensions ext:obligation-profile)
         (only-in fhir/core/r4/codes code:standards-status code:structure-definition-kind
                  code:type-derivation-rule code:publication-status code:extension-context-type)
         fhir/site/phrases fhir/site/xhtml fhir/site/definitions
         (only-in fhir/site/commonmark commonmark->html)
         (only-in fhir/site/template ig-parameter)
         (only-in fhir/igtools/codes code:ig-parameters)
         (only-in fhir/site/data published-resource status-object published-fmm published-ss
                  not-domain-resources))

(provide (struct-out site)
         (contract-out
          [kinds (listof (cons/c string? procedure?))]
          [resource-fragments (-> hash? site? (listof (cons/c string? string?)))]
          [wrap-liquid (-> string? string?)]
          [escape-xml (-> (or/c string? #f) string?)]))

(struct site (ig package-id spec-path version example? readable? languages definitions run-date guide-resources) #:transparent)

;; wrap-liquid : string -> string   a fragment's text kept from Liquid (wrapLiquid)
(define (wrap-liquid s) (string-append "{% raw %}" s "{% endraw %}"))

;; escape-xml : string|#f -> string   HL7's Utilities.escapeXml: < > & " (not ')
(define (escape-xml s)
  (if (not s) ""
      (let* ([s (string-replace s "&" "&amp;")] [s (string-replace s "<" "&lt;")]
             [s (string-replace s ">" "&gt;")] [s (string-replace s "\"" "&quot;")])
        s)))

;; ---------------------------------------------------------------------------------------------
;; the kinds

(define (domain? r) (not (member (hash-ref r 'resourceType) not-domain-resources)))
(define (structure-definition? r) (equal? (hash-ref r 'resourceType) "StructureDefinition"))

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
    (sort (filter structure-definition? (site-guide-resources s)) string<? #:key (lambda (x) (hash-ref x 'url ""))))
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

;; not-yet : string -> Maker   what the IG Publisher itself writes for a view it does not make yet
;; (fragmentError: its words in maroon)
(define ((not-yet words) p r s)
  (string-append "<p><span style=\"color: maroon; font-weight: bold\">" (escape-xml words) "</span></p>\r\n"))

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
        (cons "json-schema" (sd-only (not-yet "yet to be done: json schema as html")))))

;; resource-fragments : Resource Site -> (listof Fragment)   every fragment of `kinds` the IG
;; Publisher writes for the resource
(define (resource-fragments r s)
  (define p (published-resource r (site-ig s) #:example? (and ((site-example? s) r) #t)
                                #:run-date (site-run-date s)))
  (define base (format "~a-~a" (hash-ref r 'resourceType) (hash-ref r 'id)))
  (append*
   (for/list ([k (in-list kinds)])
     (define text ((cdr k) p r s))
     (if (not text) '()
         (let ([wrapped (wrap-liquid text)])
           (append
            (for/list ([l (in-list (site-languages s))]) (cons (string-append base "-" (car k) "-" l ".xhtml") wrapped))
            (list (cons (string-append base "-" (car k) ".xhtml") wrapped))))))))

(module+ test
  (require rackunit)
  (define ig (hasheq 'resourceType "ImplementationGuide" 'id "g" 'url "http://x/ImplementationGuide/g"
                     'version "1.0" 'packageId "x.y"))
  (define s (site ig "x.y" "http://hl7.org/fhir/R4" "dev" (lambda (r) (equal? (hash-ref r 'id) "ex")) (lambda (r) #t) '("en") (lambda (u) #f) "2026-01-02T03:04:05+00:00" '()))
  (define ex (hasheq 'resourceType "Patient" 'id "ex"))
  (define fr (resource-fragments ex s))
  (check-equal? (map car fr)
                '("Patient-ex-maturity-en.xhtml" "Patient-ex-maturity.xhtml" "Patient-ex-status-en.xhtml" "Patient-ex-status.xhtml"
                  "Patient-ex-validate-en.xhtml" "Patient-ex-validate.xhtml" "Patient-ex-history-en.xhtml" "Patient-ex-history.xhtml"
                  "Patient-ex-contained-index-en.xhtml" "Patient-ex-contained-index.xhtml"))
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
