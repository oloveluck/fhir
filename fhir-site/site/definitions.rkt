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
;;;   A Def is (def resource path package-id package-web): the definition (its JSON as published:
;;;   a guide's own with the guide's defaults), its web path, and its source package's id and web
;;;   address (#f where the IG Publisher has none: the guide being built has no web address, the
;;;   made Base no package).
;;;   A Package is (list manifest internals definitions): its package.json, its other/spec.internals
;;;   and its definitions by url (hash url -> jsexpr).
;;;   A Definitions is (string -> Def|#f), a canonical (a `|version` ignored) to its Def.

(require racket/contract racket/list racket/string
         (only-in fhir/core/r4/codes code:type-derivation-rule)
         (only-in fhir/site/data with-guide-defaults package-paths))

(provide (struct-out def)
         (contract-out
          [definition-index (->* ((listof hash?) hash?) (#:packages (listof list?)) (-> string? (or/c def? #f)))]
          [pinned (-> (-> string? (or/c def? #f)) (or/c string? #f) string? string?)]))

(struct def (resource path package-id package-web) #:transparent)

(define (str r k) (let ([v (hash-ref r k #f)]) (and (string? v) v)))

;; the Base R4 lacks, as the IG Publisher makes it
(define base-url "http://hl7.org/fhir/StructureDefinition/Base")
(define base-page "types.html#Base")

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

;; definition-index : (listof Resource) IG #:packages -> Definitions
;; the guide's own definitions first, then each package's in the order given, then Base
(define (definition-index resources ig #:packages [packages '()])
  (define own-id (str ig 'packageId))
  (define own
    (for/hash ([r (in-list resources)] #:when (str r 'url))
      (values (hash-ref r 'url)
              (def (with-guide-defaults r ig)
                   (format "~a-~a.html" (hash-ref r 'resourceType) (hash-ref r 'id))
                   own-id #f))))
  (define from-packages
    (for*/fold ([h (hash)]) ([p (in-list packages)]
                             [paths (in-value (package-paths (first p) (second p)))]
                             [(u d) (in-hash (third p))]
                             #:unless (hash-has-key? h u))
      (hash-set h u (def d (hash-ref paths u #f) (str (first p) 'name) (str (first p) 'url)))))
  (define core-web
    (for/or ([p (in-list packages)])
      (and (equal? (hash-ref (first p) 'canonical #f) "http://hl7.org/fhir") (str (second p) 'webUrl))))
  (define base
    (and core-web
         (def (hasheq 'resourceType "StructureDefinition" 'url base-url 'name "Base" 'derivation (code:type-derivation-rule "specialization"))
              (string-append core-web base-page) #f #f)))
  (lambda (u)
    (define url (car (string-split u "|")))
    (or (hash-ref own url #f)
        (hash-ref from-packages url #f)
        (and (string=? url base-url) base))))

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
                (def core-sd "http://hl7.org/fhir/R4/patient.html" "hl7.fhir.r4.core" "http://hl7.org/fhir/R4"))
  (check-equal? (def-path (d "http://hl7.org/fhir/StructureDefinition/Base")) "http://build.fhir.org/types.html#Base")
  (check-false (d "http://nowhere"))
  (check-equal? (pinned d "pin-all" "http://x/StructureDefinition/p") "http://x/StructureDefinition/p|2.0")
  (check-equal? (pinned d "pin-all" "http://x/StructureDefinition/p|1") "http://x/StructureDefinition/p|1")
  (check-equal? (pinned d "pin-none" "http://x/StructureDefinition/p") "http://x/StructureDefinition/p")
  (check-equal? (pinned d "pin-all" "http://nowhere") "http://nowhere"))
