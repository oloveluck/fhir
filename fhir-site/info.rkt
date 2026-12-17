#lang info

;; fhir-site — an implementation guide's web site, built by this toolkit: what the official IG
;; Publisher and Jekyll do, from a guide's FSH and JSON (docs/ig-publisher-plan.md). So far the
;; Jekyll half: Liquid and Markdown in Racket (site/liquid.rkt, site/markdown.rkt), a site source
;; rendered into pages (site/build.rkt).
;; Contributes to the `fhir` collection (module-disjoint from the repository's other packages).

(define collection "fhir")
(define version "0.1")
(define pkg-desc "An implementation guide's web site from its FSH and JSON: Liquid and Markdown in Racket, the HL7 templates")
(define pkg-authors '(oloveluck))
(define license 'MIT)
(define deps '("base" "fhir"))
(define build-deps '("rackunit-lib"))
