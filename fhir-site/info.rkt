#lang info

;; fhir-site — an implementation guide's web site, built by this toolkit: what the official IG
;; Publisher and Jekyll do, from a guide's FSH and JSON (docs/ig-publisher-plan.md): a guide's
;; project read (site/project.rkt), its data files, page stubs and fragments made, the pages
;; rendered by Liquid and Markdown in Racket (site/build.rkt) — `raco fhir-site build`.
;; Contributes to the `fhir` collection (module-disjoint from the repository's other packages).

(define collection "fhir")
(define version "0.1")
(define pkg-desc "An implementation guide's web site from its FSH and JSON: Liquid and Markdown in Racket, the HL7 templates")
(define pkg-authors '(oloveluck))
(define license 'MIT)
(define deps '("base" "fhir" "db-lib"))
(define build-deps '("rackunit-lib"))
(define raco-commands
  '(("fhir-site" (submod fhir/site/cli main) "build an implementation guide's web site from its project directory" #f)))
