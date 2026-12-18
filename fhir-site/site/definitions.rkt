#lang racket/base
;;; definitions.rkt — the definitions a guide's pages name, with where each is on the web and which
;;; package it came from: what the IG Publisher's renderers ask of its context when they write "this
;;; profile builds on …" or a profile's crumb trail.
;;;
;;; The IG Publisher loads the guide's own resources and the packages it depends on (the core
;;; package first); a definition carries its web path (a guide's own: its page here; a package's:
;;; the path its spec.internals gives under the package's web address) and its source package
;;; (`PackageInformation`: the package's id and web address, null for the guide being built). R4
;;; has no StructureDefinition for Base, the type a logical model is built on when it names none; the
;;; IG Publisher makes one, from no package, at the core specification's page for it.
;;;
;;; Data:
;;;   A Def is (def resource path package-id package-web package): the definition (its JSON as
;;;   published: a guide's own with the guide's defaults), its web path, and its source package's id
;;;   and web address (#f where the IG Publisher has none: the guide being built has no web address,
;;;   the made Base no package), and that package's manifest (#f for the guide's own and Base).
;;;   A Package is (list manifest internals definitions): its package.json, its other/spec.internals
;;;   and its definitions by url (hash url -> jsexpr, or a promise of one: a package holds thousands
;;;   of definitions and a build asks for some tens, so a definition is read when first asked for).
;;;   A Definitions is (string -> Def|#f), a canonical (a `|version` ignored) to its Def.

(require racket/contract racket/list racket/string racket/promise
         (only-in fhir/core/r4/codes code:type-derivation-rule code:codesystem-content-mode
                  code:publication-status code:structure-definition-kind)
         (only-in fhir/site/data with-guide-defaults package-paths))

(provide def def? def-resource def-path def-package-id def-package-web def-package
         (contract-out
          [definition-index (->* ((listof hash?) hash?) (#:packages (listof list?)) (-> string? (or/c def? #f)))]
          [pinned (-> (-> string? (or/c def? #f)) (or/c string? #f) string? string?)]
          [pinned-value-set (-> (-> string? (or/c def? #f)) (or/c string? #f) hash? hash?)]))

(struct def (held path package-id package-web package) #:transparent)

;; def-resource : Def -> jsexpr   the definition, read at its first use
(define (def-resource d) (let ([h (def-held d)]) (if (promise? h) (force h) h)))

(define (str r k) (let ([v (hash-ref r k #f)]) (and (string? v) v)))

;; the Base R4 lacks, as the IG Publisher makes it (ProfileUtilities.makeBaseDefinition): its one
;; element is 0..*, as its base is, and no modifier; it says nothing else
(define base-url "http://hl7.org/fhir/StructureDefinition/Base")
(define base-page "types.html#Base")
(define base-root (hasheq 'id "Base" 'path "Base" 'min 0 'max "*"
                          'base (hasheq 'path "Base" 'min 0 'max "*") 'isModifier #f))

;; pinned : Definitions policy string -> string   a canonical as the IG Publisher pins it when the
;; guide asks (its `pin-canonicals` parameter; PublisherBase.CanonicalVisitor): under "pin-all" a
;; canonical with no version, naming a definition that has one, gets `|version`. Under
;; "pin-multiples" only a canonical with several versions at hand is pinned, which a context of one
;; version of each definition never has.
(define (pinned defs policy url)
  (cond
    [(not (equal? policy "pin-all")) url]
    [(string-contains? url "|") url]
    [(defs url) => (lambda (d) (let ([v (hash-ref (def-resource d) 'version #f)]) (if (string? v) (string-append url "|" v) url)))]
    [else url]))

;; pinned-value-set : Definitions policy ValueSet -> ValueSet   a value set as the IG Publisher holds it
;; when the guide asks to pin canonicals (PublisherBase.checkValueSetVersions): under "pin-all" each
;; compose include and exclude that names no version takes its code system's, when the build's
;; context holds that code system with a version (not a terminology.hl7.org placeholder that holds
;; no codes: their versions are not the code systems'), and each value set it imports is pinned
(define (pinned-value-set defs policy vs)
  (define (pin-include inc)
    (define system (str inc 'system))
    (define d (and system (not (str inc 'version)) (defs system)))
    (define r (and d (def-resource d)))
    (define with-version
      (if (and (equal? policy "pin-all") r (equal? (str r 'resourceType) "CodeSystem") (str r 'version)
               (not (and (equal? (str r 'content) (code:codesystem-content-mode "not-present"))
                         (def-package-id d) (string-prefix? (def-package-id d) "hl7.terminology"))))
          (hash-set inc 'version (str r 'version))
          inc))
    (if (list? (hash-ref with-version 'valueSet #f))
        (hash-set with-version 'valueSet (map (λ (u) (if (string? u) (pinned defs policy u) u)) (hash-ref with-version 'valueSet)))
        with-version))
  (define compose (hash-ref vs 'compose #f))
  (if (hash? compose)
      (hash-set vs 'compose
                (for/fold ([c compose]) ([k (in-list '(include exclude))] #:when (list? (hash-ref c k #f)))
                  (hash-set c k (map (λ (i) (if (hash? i) (pin-include i) i)) (hash-ref c k)))))
      vs))

;; the pages the IG Publisher gives some of the core specification's definitions in place of the
;; package's paths (its LoaderUtils.getOverride: its own table, not published content)
;; core-canonical : the core specification's canonical, which tells its package from a guide's
(define core-canonical "http://hl7.org/fhir")

;; owns? : Def string -> boolean   whether the definition's package holds it under the package's
;; own canonical (its manifest's)
(define (owns? d url)
  (define c (and (def-package d) (str (def-package d) 'canonical)))
  (and c (string-prefix? url (string-append c "/"))))

;; core-overrides : the IG Publisher's own pages for core types its paths do not name
;; (LoaderUtils.getOverride), by the type a core StructureDefinition defines
(define core-overrides
  (hash "Reference" "references.html#Reference"
        "DataRequirement" "metadatatypes.html#DataRequirement"
        "ContactDetail" "metadatatypes.html#ContactDetail"
        "Contributor" "metadatatypes.html#Contributor"
        "ParameterDefinition" "metadatatypes.html#ParameterDefinition"
        "RelatedArtifact" "metadatatypes.html#RelatedArtifact"
        "TriggerDefinition" "metadatatypes.html#TriggerDefinition"
        "UsageContext" "metadatatypes.html#UsageContext"
        "Extension" "extensibility.html#Extension"))

;; version<? : string|#f string|#f -> boolean   two versions compared part by part, numbers as numbers
(define (version<? a b)
  (define (parts v) (map (lambda (x) (or (string->number x) x)) (string-split (or v "") #rx"[.-]")))
  (let loop ([x (parts a)] [y (parts b)])
    (cond [(null? y) #f] [(null? x) #t]
          [(equal? (car x) (car y)) (loop (cdr x) (cdr y))]
          [(and (number? (car x)) (number? (car y))) (< (car x) (car y))]
          [else (string<? (format "~a" (car x)) (format "~a" (car y)))])))

;; definition-index : (listof Resource) IG #:packages -> Definitions
;; the guide's own definitions first, then each package's in the order given, then Base
(define (definition-index resources ig #:packages [packages '()])
  (define own-id (str ig 'packageId))
  (define own
    (for/hash ([r (in-list resources)] #:when (str r 'url))
      (values (hash-ref r 'url)
              (def (with-guide-defaults r ig)
                   (format "~a-~a.html" (hash-ref r 'resourceType) (hash-ref r 'id))
                   own-id #f #f))))
  ;; every package's definition of a url, in the order the packages are given
  (define from-packages
    (for*/fold ([h (hash)]) ([p (in-list (reverse packages))]
                             [paths (in-value (package-paths (first p) (second p)))]
                             [(u d) (in-hash (third p))])
      (define core? (equal? (hash-ref (first p) 'canonical #f) core-canonical))
      ;; a core type's definition is at the canonical its type names, so only those are read here
      (define override
        (and core? (hash-has-key? core-overrides (last (string-split u "/")))
             (let ([d (if (promise? d) (force d) d)])
               (and (equal? (str d 'resourceType) "StructureDefinition")
                    (equal? (str d 'derivation) (code:type-derivation-rule "specialization"))
                    (hash-ref core-overrides (or (str d 'type) "") #f)))))
      (define path (or (and override
                            (let ([web (package-paths (first p) (hasheq 'paths (hasheq (string->symbol u) override)))])
                              (hash-ref web u)))
                       (hash-ref paths u #f)))
      (hash-update h u (lambda (ds) (cons (def d path (str (first p) 'name) (str (first p) 'url) (first p)) ds)) '())))
  (define core-id
    (for/or ([p (in-list packages)])
      (and (equal? (hash-ref (first p) 'canonical #f) core-canonical) (str (first p) 'name))))
  (define core-web
    (for/or ([p (in-list packages)])
      (and (equal? (hash-ref (first p) 'canonical #f) core-canonical) (str (second p) 'webUrl))))
  (define core-version
    (for/or ([p (in-list packages)])
      (and (equal? (hash-ref (first p) 'canonical #f) core-canonical) (str (first p) 'version))))
  ;; the made Base is of the core's version (a pinned canonical names it `|4.0.1`)
  (define base
    (and core-web
         (def (let ([b (hasheq 'resourceType "StructureDefinition" 'id "Base" 'url base-url 'name "Base"
                               'status (code:publication-status "active")
                               'kind (code:structure-definition-kind "complex-type") 'abstract #t 'type "Base"
                               'derivation (code:type-derivation-rule "specialization")
                               'snapshot (hasheq 'element (list base-root))
                               'differential (hasheq 'element (list (hasheq 'id "Base" 'path "Base" 'min 0 'max "*"))))])
                (if core-version (hash-set b 'version core-version) b))
              (string-append core-web base-page) #f #f #f)))
  ;; a canonical with `|version` names that version where a package holds it, else the first
  ;; each canonical answered once (a page asks the same ones many times)
  (define answered (make-hash))
  (define (look-up u) (hash-ref! answered u (lambda () (look-up* u))))
  (define (look-up* u)
    (define parts (string-split u "|"))
    (define url (car parts))
    (define version (and (pair? (cdr parts)) (cadr parts)))
    (define ds (hash-ref from-packages url '()))
    (or (hash-ref own url #f)
        (and version (findf (lambda (d) (equal? (str (def-resource d) 'version) version)) ds))
        ;; with no version: a value set or code system of the core specification's own namespace
        ;; is the core's copy (the IG Publisher's terminology look-up, findTxResource, answers that
        ;; one: IPS's bindings to http://hl7.org/fhir/ValueSet/ name R4's pages, never the
        ;; extensions package's newer copies); anything else — a terminology.hl7.org code system the
        ;; core package also carries — the newest a package holds
        (and (pair? ds)
             (member (str (def-resource (car ds)) 'resourceType) '("ValueSet" "CodeSystem"))
             (string-prefix? url (string-append core-canonical "/"))
             (findf (lambda (d) (equal? (def-package-id d) core-id)) ds))
        ;; a definition a package holds under its own canonical (a terminology.hl7.org code system the
        ;; terminology package and the core both carry): that package's copy, the newest; the IG
        ;; Publisher loads it after the core, and its copy replaces the core's
        (let ([owners (filter (lambda (d) (and (not (equal? (def-package-id d) core-id)) (owns? d url))) ds)])
          (and (pair? owners)
               (for/fold ([best (car owners)]) ([d (in-list (cdr owners))])
                 (if (version<? (str (def-resource best) 'version) (str (def-resource d) 'version)) d best))))
        ;; a code system no package holds under its own canonical that the core also carries (SNOMED
        ;; CT's): the core's, as the IG Publisher keeps it
        (and (pair? ds)
             (equal? (str (def-resource (car ds)) 'resourceType) "CodeSystem")
             (findf (lambda (d) (equal? (def-package-id d) core-id)) ds))
        (and (pair? ds)
             (for/fold ([best (car ds)]) ([d (in-list (cdr ds))])
               (if (version<? (str (def-resource best) 'version) (str (def-resource d) 'version)) d best)))
        (and (string=? url base-url) base)))
  look-up)

(module+ test
  (require rackunit)
  (define ig (hasheq 'resourceType "ImplementationGuide" 'packageId "x.y" 'version "2.0"))
  (define mine (hasheq 'resourceType "StructureDefinition" 'id "p" 'url "http://x/StructureDefinition/p" 'name "P"))
  (define core-sd (hasheq 'resourceType "StructureDefinition" 'url "http://hl7.org/fhir/StructureDefinition/Patient" 'name "Patient"))
  (define core (list (hasheq 'name "hl7.fhir.r4.core" 'url "http://hl7.org/fhir/R4" 'canonical "http://hl7.org/fhir")
                     (hasheq 'webUrl "http://build.fhir.org/" 'paths (hasheq '|http://hl7.org/fhir/StructureDefinition/Patient| "patient.html"))
                     (hash "http://hl7.org/fhir/StructureDefinition/Patient" core-sd)))
  (define d (definition-index (list mine) ig #:packages (list core)))
  (check-equal? (def-path (d "http://x/StructureDefinition/p|2.0")) "StructureDefinition-p.html")
  (check-equal? (hash-ref (def-resource (d "http://x/StructureDefinition/p")) 'version) "2.0")
  (check-equal? (def-package-web (d "http://x/StructureDefinition/p")) #f)
  (check-equal? (d "http://hl7.org/fhir/StructureDefinition/Patient")
                (def core-sd "http://hl7.org/fhir/R4/patient.html" "hl7.fhir.r4.core" "http://hl7.org/fhir/R4" (first core)))
  (check-equal? (def-path (d "http://hl7.org/fhir/StructureDefinition/Base")) "http://build.fhir.org/types.html#Base")
  (check-false (d "http://nowhere"))
  (check-equal? (pinned d "pin-all" "http://x/StructureDefinition/p") "http://x/StructureDefinition/p|2.0")
  (check-equal? (pinned d "pin-all" "http://x/StructureDefinition/p|1") "http://x/StructureDefinition/p|1")
  (check-equal? (pinned d "pin-none" "http://x/StructureDefinition/p") "http://x/StructureDefinition/p")
  (check-equal? (pinned d "pin-all" "http://nowhere") "http://nowhere"))
