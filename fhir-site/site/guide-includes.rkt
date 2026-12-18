#lang racket/base
;;; guide-includes.rkt — fragments the IG Publisher writes about a guide as a whole (its
;;; PublisherGenerator's "Cross" fragments): whether it can be used with R4B (or R4), and the
;;; global profiles it and the guides it depends on declare.
;;;
;;; The cross-version analysis is R4ToR4BAnalyser: an R4 or R4B guide's profiles are checked for
;;; the types they derive from, use and target, and each other resource for the types it holds; a
;;; type one release has and the other lacks, or that changed between them, makes the guide not
;;; usable as it is with the other. A resource the guide excludes from one version's package
;;; (`r4-exclusion`, `r4b-exclusion`) is not checked, and is listed. The global profiles are
;;; DependencyRenderer.renderGlobals. Each is a tracked fragment: its text ends in the publisher's
;;; `<!--$$n$$-->` mark.
;;;
;;; Data:
;;;   A Source is (source key url page present structure?): a resource of the guide — "Type/id",
;;;   its canonical, its page, how it is named, and whether it is a StructureDefinition.
;;;   A Global is (global package-name package-version package-web type profile): a global profile,
;;;   with the package that declares it (#f name for the guide itself).
;;;   A Link is (cons path present): where a definition is and how it is named.

(require racket/contract racket/list racket/string
         fhir/site/phrases
         (only-in fhir/canonical core-definition-url)
         (only-in fhir/core/r4/codes code:type-derivation-rule code:structure-definition-kind))

(provide (struct-out global)
         (contract-out
          [cross-version-includes (-> string? string? (listof hash?) (-> string? (or/c hash? #f))
                                      #:r4-exclusions (listof string?) #:r4b-exclusions (listof string?)
                                      #:new-format? boolean? #:languages (listof string?)
                                      (listof (cons/c string? string?)))]
          [globals-includes (-> (listof global?) (-> string? (or/c pair? #f)) (-> string? (or/c pair? #f))
                                #:languages (listof string?)
                                (listof (cons/c string? string?)))]
          [resource-types-held (-> hash? (-> string? (or/c hash? #f)) (listof string?))]))

(struct global (package-name package-version package-web type profile) #:transparent)

;; ---------------------------------------------------------------------------------------------
;; fragments

;; fragment-files : string string (listof lang) -> (listof (cons name text))   a fragment as the
;; publisher writes one: name-<lang>.xhtml for each language, and the name alone for the first
(define (fragment-files name text languages)
  (define body (string-append "{% raw %}" text "{% endraw %}"))
  (append (for/list ([l (in-list languages)]) (cons (format "~a-~a.xhtml" name l) body))
          (list (cons (format "~a.xhtml" name) body))))

;; tracked : string string -> string   a tracked fragment's text (HTMLInspector.TRACK_PREFIX/SUFFIX)
(define (tracked id text) (string-append text "<!--$$" id "$$-->"))

;; resource-page : Resource -> string   its page in the guide (its web path)
(define (resource-page r) (format "~a-~a.html" (hash-ref r 'resourceType) (hash-ref r 'id "")))

;; escape : string -> string   Utilities.escapeXml
(define (escape s)
  (regexp-replace* #rx"[&<>\"]" s
                   (lambda (c) (case c [("&") "&amp;"] [("<") "&lt;"] [(">") "&gt;"] [else "&quot;"]))))

;; ---------------------------------------------------------------------------------------------
;; the cross-version analysis

(define r4b-only-types
  '("CodeableReference" "RatioRange" "NutritionProduct" "AdministrableProductDefinition"
    "ClinicalUseDefinition" "PackagedProductDefinition" "ManufacturedItemDefinition"
    "RegulatedAuthorization" "MedicinalProductDefinition" "Ingredient" "SubstanceDefinition"
    "Citation" "EvidenceReport" "SubscriptionStatus"))
(define r4-only-types
  '("MedicinalProduct" "MedicinalProductIngredient" "SubstanceSpecification"
    "MedicinalProductAuthorization" "MedicinalProductContraindication" "MedicinalProductIndication"
    "MedicinalProductInteraction" "MedicinalproductManufactured" "MedicinalproductPackaged"
    "MedicinalproductPharmaceutical" "MedicinalproductUndesirableEffect" "SubstanceAmount"
    "SubstanceNucleicAcid" "SubstancePolymer" "SubstanceProtein" "SubstanceReferenceInformation"
    "SubstanceSourceMaterial" "EffectEvidenceSynthesis" "RiskEvidenceSynthesis"))
(define r4b-changed-types '("MarketingStatus" "ProductShelfLife" "Evidence" "EvidenceVariable"))

;; A Check is the analyser's state: problems for each release (in the order found, each once),
;; and whether each release can take the guide.
(struct check (r4-ok? r4b-ok? r4-problems r4b-problems) #:transparent)

;; note-type : Check string string boolean -> Check   checkTypeReference: a type the source uses
(define (note-type c msg type r4b-guide?)
  (define not-r4? (or (member type r4b-only-types) (and r4b-guide? (member type r4b-changed-types))))
  (define not-r4b? (or (member type r4-only-types) (and (not r4b-guide?) (member type r4b-changed-types))))
  (let* ([c (if not-r4? (struct-copy check c [r4-ok? #f] [r4-problems (add-once (check-r4-problems c) msg)]) c)]
         [c (if not-r4b? (struct-copy check c [r4b-ok? #f] [r4b-problems (add-once (check-r4b-problems c) msg)]) c)])
    c))

(define (add-once l x) (if (member x l) l (append l (list x))))

;; cross-version-includes : string string (listof Resource) fetch #:… -> (listof (cons name text))
;; `release` the guide's FHIR version, `package-id` its package; `fetch` a canonical's
;; StructureDefinition (the guide's own and its packages')
(define (cross-version-includes release package-id resources fetch
                                #:r4-exclusions r4-ex #:r4b-exclusions r4b-ex
                                #:new-format? new-format? #:languages languages)
  (define r4b-guide? (string-prefix? release "4.3"))
  (define checking? (or (string-prefix? release "4.0") r4b-guide?))
  (define (key r) (format "~a/~a" (hash-ref r 'resourceType) (hash-ref r 'id "")))
  (define (exempt-in ex r)
    (for/list ([s (in-list ex)]
               #:when (or (equal? s (key r))
                          (and (equal? (hash-ref r 'resourceType) "StructureDefinition") (equal? s (hash-ref r 'url #f)))))
      s))
  ;; the exemptions each release's list named, with the resource each matched (#f: none)
  (define (matched ex)
    (for/list ([s (in-list ex)])
      (cons s (for/first ([r (in-list resources)] #:when (member s (exempt-in (list s) r))) r))))
  (define final
    (for/fold ([c (check checking? checking? '() '())]) ([r (in-list resources)])
      (cond
        [(not checking?) c]
        [(pair? (append (exempt-in r4-ex r) (exempt-in r4b-ex r))) c]
        [(equal? (hash-ref r 'resourceType) "StructureDefinition") (check-profile c r fetch r4b-guide?)]
        [else (check-example c r fetch r4b-guide?)])))
  (define (present r)
    (if (equal? (hash-ref r 'resourceType) "StructureDefinition") (present-sd r) (key r)))
  (define (gen inline?)
    (cond
      [(not checking?) ""]
      [(string-prefix? release "4.0")
       (gen* "R4" "R4B" (check-r4-ok? final) (check-r4b-ok? final) (check-r4-problems final) (check-r4b-problems final)
             (matched r4-ex) (matched r4b-ex) present package-id new-format? inline?)]
      [else
       (gen* "R4B" "R4" (check-r4b-ok? final) (check-r4-ok? final) (check-r4b-problems final) (check-r4-problems final)
             (matched r4b-ex) (matched r4-ex) present package-id new-format? inline?)]))
  ;; a guide that is checked is tracked (id 2); one of another version is not (generated empty)
  (define (maybe-tracked s) (if checking? (tracked "2" s) s))
  (append (fragment-files "cross-version-analysis" (maybe-tracked (gen #f)) languages)
          (fragment-files "cross-version-analysis-inline" (maybe-tracked (gen #t)) languages)))

;; gen* : … -> string   R4ToR4BAnalyser.gen
(define (gen* src dst src-ok? dst-ok? src-problems dst-problems src-exempt dst-exempt present pid new-format? inline?)
  (define o (open-output-string))
  (define (w . ss) (for ([s (in-list ss)]) (write-string s o)))
  (define (problem-list problems)
    (unless inline? (w "</p>\r\n" "<ul>\r\n"))
    (for ([s (in-list problems)] [i (in-naturals)])
      (unless inline? (w "<li>"))
      (when (and inline? (> i 0)) (w ", "))
      (w s)
      (unless inline? (w "</li>\r\n")))
    (unless inline? (w "</ul>\r\n")))
  (cond
    [(not src-ok?)
     (unless inline? (w "<p>"))
     (w (phrase "R44B_WRONG_MSG") ": \r\n")
     (problem-list src-problems)]
    [dst-ok?
     (unless inline? (w "<p>"))
     (w (phrase "R44B_USE_OK" src dst) " ")
     (define ref (if new-format? "../package" "package"))
     (w (phrase "R44B_PACKAGE_REF" (string-append ref ".r4.tgz") pid (string-append ref ".r4b.tgz") pid))
     (unless inline? (w "</p>\r\n"))]
    [else
     (unless inline? (w "<p>"))
     (w (phrase "R44B_NOT_COMP" src dst) ": \r\n")
     (problem-list dst-problems)])
  (unless inline?
    (when (pair? dst-exempt)
      (w "<p>" (phrase "R44B_NOT_IN" dst) ": </p>\r\n")
      (exempt-list dst-exempt present w))
    (when (pair? src-exempt)
      (w "<p>" (phrase "R44B_ONLY_IN" dst) ": </p>\r\n")
      (exempt-list src-exempt present w))
    (when (pair? src-problems)
      (w "<p>" (phrase "R44B_PROBLEMS" dst src) ": </p>\r\n" "<ul>\r\n")
      (for ([s (in-list src-problems)]) (w "<li>" s "</li>\r\n"))
      (w "</ul>\r\n")))
  (get-output-string o))

;; exempt-list : (listof (cons string Resource|#f)) present writer -> void   renderExempList
(define (exempt-list entries present w)
  (w "<ul>\r\n")
  (for ([e (in-list (sort entries string<? #:key car))])
    (w "<li>")
    (if (cdr e)
        (w "<a href=\"" (resource-page (cdr e)) "\">" (escape (present (cdr e))) "</a>\r\n")
        (w "<code>" (car e) "</code>\r\n"))
    (w "</li>\r\n"))
  (w "</ul>\r\n"))

;; present-sd : StructureDefinition -> string   CanonicalResource.present: title, else name
(define (present-sd r)
  (define t (hash-ref r 'title #f))
  (if (and (string? t) (not (equal? t ""))) t (hash-ref r 'name "")))

;; check-profile : Check SD fetch boolean -> Check   checkProfile
(define (check-profile c sd fetch r4b-guide?)
  (cond
    [(or (equal? (hash-ref sd 'kind #f) (code:structure-definition-kind "logical"))
         (equal? (hash-ref sd 'derivation #f) (code:type-derivation-rule "specialization")))
     c]
    [else
     (define link (format "<a href=\"~a\">~a</a> " (resource-page sd) (escape (present-sd sd))))
     (define (derivation c usage ref)
       (define type (derived-type ref fetch))
       (if type (note-type c (string-append link usage " " type) type r4b-guide?) c))
     (for/fold ([c (derivation c (phrase "R44B_DERIVES_FROM") (hash-ref sd 'baseDefinition ""))])
               ([ed (in-list (hash-ref (hash-ref sd 'differential (hasheq)) 'element '()))])
       (for/fold ([c (path-usage c sd ed)]) ([tr (in-list (hash-ref ed 'type '()))])
         (for/fold ([c (note-type c (string-append link (phrase "R44B_DERIVES_FROM") " " (hash-ref tr 'code ""))
                                  (hash-ref tr 'code "") r4b-guide?)])
                   ([t (in-list (hash-ref tr 'targetProfile '()))])
           (derivation c (phrase "R44B_HAS_TARGET") t))))]))

;; path-usage : Check SD ElementDefinition -> Check   checkPathUsage: a canonical subject of an
;; ActivityDefinition is R4B's
(define (path-usage c sd ed)
  (if (and (member (hash-ref ed 'path "") '("ActivityDefinition.subject[x]" "PlanDefinitionsubject[x]"))
           (for/or ([tr (in-list (hash-ref ed 'type '()))]) (equal? (hash-ref tr 'code #f) "canonical")))
      (struct-copy check c [r4-ok? #f]
                   [r4-problems (add-once (check-r4-problems c)
                                          (phrase "R44B_REFERS_TO" (resource-page sd) (escape (present-sd sd)) (hash-ref ed 'path)))])
      c))

;; derived-type : string fetch -> string|#f   checkTypeDerivation: the type of the first definition
;; up the chain that is no specialization
(define (derived-type ref fetch)
  (let loop ([sd (fetch ref)])
    (cond [(not sd) #f]
          [(equal? (hash-ref sd 'derivation #f) (code:type-derivation-rule "specialization"))
           (loop (fetch (hash-ref sd 'baseDefinition "")))]
          [else (hash-ref sd 'type #f)])))

;; check-example : Check Resource fetch boolean -> Check   checkExample: every type the resource holds
(define (check-example c r fetch r4b-guide?)
  (define msg-of (lambda (type) (format "<a href=\"~a\">~a</a> ~a ~a" (resource-page r)
                                        (escape (format "~a/~a" (hash-ref r 'resourceType) (hash-ref r 'id "")))
                                        (phrase "R44B_HAS_TYPE") type)))
  (for/fold ([c c]) ([t (in-list (resource-types-held r fetch))])
    (note-type c (msg-of t) t r4b-guide?)))

;; ---------------------------------------------------------------------------------------------
;; the types a resource holds

;; resource-types-held : Resource fetch -> (listof string)   the resource's type and the type of
;; every element it holds (Element.fhirType down the tree), read against the core definitions:
;; an element's type is its definition's (a choice's by the key's suffix), a backbone element
;; holds the elements its own path defines, a resource inside another is read as its own type
(define (resource-types-held r fetch)
  (define out '())
  (define (note! t) (set! out (cons t out)))
  (define (index-of type)
    (define sd (fetch (core-definition-url type)))
    (and sd (for/hash ([e (in-list (hash-ref (hash-ref sd 'snapshot (hasheq)) 'element '()))])
              (values (hash-ref e 'path) e))))
  (define indexes (make-hash))
  (define (index type) (hash-ref! indexes type (lambda () (index-of type))))
  (define (walk-resource j)
    (define t (hash-ref j 'resourceType #f))
    (when (string? t)
      (note! t)
      (walk-object j t t)))
  ;; walk-object : json type path -> void   an object of `type` at the element path `path`
  (define (walk-object j type path)
    (define idx (index type))
    (when idx
      (for ([(k v) (in-hash j)] #:unless (eq? k 'resourceType))
        (define name (symbol->string k))
        (define-values (ed child-type) (element-for idx path (if (string-prefix? name "_") (substring name 1) name)))
        (when ed
          (for ([x (in-list (if (list? v) v (list v)))] #:when (hash? x))
            (walk-value x idx ed child-type type))))))
  (define (walk-value x idx ed type root)
    (cond
      [(string? (hash-ref ed 'contentReference #f)) (note! "BackboneElement") (walk-object x root (backbone-path ed))]
      [(not type) (void)]
      [(member type '("BackboneElement" "Element"))
       (note! type)
       (walk-object x root (backbone-path ed))]
      [(member type '("Resource" "DomainResource")) (walk-resource x)]
      [else (note! type) (walk-object x type type)]))
  (walk-resource r)
  (reverse out))

;; element-for : index string string -> (values ElementDefinition|#f string|#f)   the definition of
;; `path.name` and its type: the element itself, or a choice `path.stem[x]` whose key is the stem
;; and a type's name
(define (element-for idx path name)
  (define (first-type ed) (let ([ts (hash-ref ed 'type '())]) (and (pair? ts) (hash-ref (car ts) 'code #f))))
  (define direct (hash-ref idx (string-append path "." name) #f))
  (cond
    [direct (values direct (first-type direct))]
    [else
     (define hit
       (for*/first ([i (in-range (sub1 (string-length name)) 0 -1)]
                    [ed (in-value (hash-ref idx (string-append path "." (substring name 0 i) "[x]") #f))]
                    #:when ed
                    [tr (in-list (hash-ref ed 'type '()))]
                    #:when (string-ci=? (hash-ref tr 'code "") (substring name i)))
         (cons ed (hash-ref tr 'code))))
     (if hit (values (car hit) (cdr hit)) (values #f #f))]))

;; backbone-path : ElementDefinition -> string   where a backbone element's own elements are
;; defined: its path, or the path its contentReference names
(define (backbone-path ed)
  (define cr (hash-ref ed 'contentReference #f))
  (if (string? cr) (substring cr (add1 (or (for/last ([c (in-string cr)] [i (in-naturals)] #:when (char=? c #\#)) i) -1))) (hash-ref ed 'path)))

;; ---------------------------------------------------------------------------------------------
;; global profiles

;; globals-includes : (listof Global) type-link profile-link #:languages -> (listof (cons name text))
;; renderGlobals: `type-link` a type's definition (Link|#f), `profile-link` a profile's
(define (globals-includes globals type-link profile-link #:languages languages)
  (define text
    (cond
      [(null? globals) "<p><i>There are no Global profiles defined</i></p>\r\n"]
      [else
       (define o (open-output-string))
       (define (w . ss) (for ([s (in-list ss)]) (write-string s o)))
       (w "<p>Global Profiles:</p>\r\n<table class=\"none\">\r\n<tr><td><b>Type</b></td><td><b>Source</b></td><td><b>Profile</b></td></tr>\r\n")
       (for ([g (in-list (sort globals global<?))])
         (w "<tr><td>")
         (define t (type-link (global-type g)))
         (if t
             (w "<a href=\"" (car t) "\">" (escape (cdr t)) "</a>")
             (w "<code>" (global-type g) "</code>"))
         (w "</td><td>")
         (when (global-package-name g)
           (w "<a href=\"" (or (global-package-web g) "null") "\">"
              (escape (string-append (global-package-name g) "#" (global-package-version g))) "</a>"))
         (w "</td><td>")
         (define p (profile-link (global-profile g)))
         (if p
             (w "<a href=\"" (car p) "\">" (escape (cdr p)) "</a>")
             (w "<code>" (global-profile g) "</code>"))
         (w "</td></tr>"))
       (w "</table>\r\n" "<p>All resources of these types must conform to these profiles.</p>\r\n")
       (get-output-string o)]))
  (fragment-files "globals-table" (tracked "4" text) languages))

;; global<? : Global Global -> boolean   GlobalProfileSorter: by type, then by package
(define (global<? a b)
  (if (equal? (global-type a) (global-type b))
      (string<? (or (global-package-name a) "") (or (global-package-name b) ""))
      (string<? (global-type a) (global-type b))))

(module+ test
  (require rackunit)
  ;; a tiny core: Patient with a contained resource and a choice
  (define defs
    (hash "http://hl7.org/fhir/StructureDefinition/Patient"
          (hasheq 'type "Patient" 'derivation "specialization"
                  'snapshot (hasheq 'element (list (hasheq 'path "Patient")
                                                   (hasheq 'path "Patient.contained" 'type (list (hasheq 'code "Resource")))
                                                   (hasheq 'path "Patient.deceased[x]" 'type (list (hasheq 'code "boolean") (hasheq 'code "dateTime")))
                                                   (hasheq 'path "Patient.contact" 'type (list (hasheq 'code "BackboneElement")))
                                                   (hasheq 'path "Patient.contact.name" 'type (list (hasheq 'code "HumanName"))))))
          "http://hl7.org/fhir/StructureDefinition/HumanName"
          (hasheq 'type "HumanName" 'snapshot (hasheq 'element (list (hasheq 'path "HumanName"))))
          "http://hl7.org/fhir/StructureDefinition/MedicinalProduct"
          (hasheq 'type "MedicinalProduct" 'snapshot (hasheq 'element (list (hasheq 'path "MedicinalProduct"))))))
  (define (fetch u) (hash-ref defs u #f))
  (check-equal? (resource-types-held (hasheq 'resourceType "Patient" 'id "p"
                                             'contact (list (hasheq 'name (hasheq 'family "x")))
                                             'contained (list (hasheq 'resourceType "MedicinalProduct" 'id "m")))
                                     fetch)
                '("Patient" "BackboneElement" "HumanName" "MedicinalProduct"))
  ;; an R4 guide using nothing R4B lacks
  (define ok (cross-version-includes "4.0.1" "x.y" (list (hasheq 'resourceType "Patient" 'id "p")) fetch
                                     #:r4-exclusions '() #:r4b-exclusions '() #:new-format? #t #:languages '("en")))
  (check-equal? (map car ok) '("cross-version-analysis-en.xhtml" "cross-version-analysis.xhtml"
                               "cross-version-analysis-inline-en.xhtml" "cross-version-analysis-inline.xhtml"))
  (check-equal? (cdr (assoc "cross-version-analysis-en.xhtml" ok))
                "{% raw %}<p>This is an R4 IG. None of the features it uses are changed in R4B, so it can be used as is with R4B systems. Packages for both <a href=\"../package.r4.tgz\">R4 (x.y.r4)</a> and <a href=\"../package.r4b.tgz\">R4B (x.y.r4b)</a> are available.</p>\r\n<!--$$2$$-->{% endraw %}")
  ;; one holding a type R4B lacks
  (define bad (cross-version-includes "4.0.1" "x.y" (list (hasheq 'resourceType "Patient" 'id "p" 'contained (list (hasheq 'resourceType "MedicinalProduct" 'id "m")))) fetch
                                      #:r4-exclusions '() #:r4b-exclusions '("Basic/b") #:new-format? #t #:languages '()))
  (check-equal? (cdr (assoc "cross-version-analysis-inline.xhtml" bad))
                "{% raw %}This is an R4 IG that is not compatible with R4B\" because: \r\n<a href=\"Patient-p.html\">Patient/p</a> has type MedicinalProduct<!--$$2$$-->{% endraw %}")
  (check-true (regexp-match? #rx"<code>Basic/b</code>" (cdr (assoc "cross-version-analysis.xhtml" bad))))
  ;; global profiles
  (check-equal? (cdr (assoc "globals-table.xhtml" (globals-includes '() (lambda (t) #f) (lambda (p) #f) #:languages '())))
                "{% raw %}<p><i>There are no Global profiles defined</i></p>\r\n<!--$$4$$-->{% endraw %}")
  (check-true (regexp-match? #rx"<tr><td><a href=\"patient.html\">Patient</a></td><td></td><td><code>http://x/p</code></td></tr>"
                             (cdr (assoc "globals-table.xhtml"
                                         (globals-includes (list (global #f #f #f "Patient" "http://x/p"))
                                                           (lambda (t) (cons "patient.html" t)) (lambda (p) #f) #:languages '()))))))
