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
;;;   A Maker is (Published Resource Site -> string|#f): #f when the IG Publisher writes no such
;;;   fragment for the resource.
;;;   A Fragment is (cons file-name text), the name relative to `_includes`.

(require racket/contract racket/list racket/string racket/match
         fhir/kernel/extension-definition
         (only-in fhir/igtools/extensions ext:structuredefinition-fmm)
         (only-in fhir/core/r4/extensions ext:structuredefinition-standards-status)
         (only-in fhir/core/r4/codes code:standards-status code:structure-definition-kind)
         fhir/site/phrases
         (only-in fhir/site/data published-resource status-object published-fmm published-ss
                  not-domain-resources))

(provide (struct-out site)
         (contract-out
          [kinds (listof (cons/c string? procedure?))]
          [resource-fragments (-> hash? site? (listof (cons/c string? string?)))]
          [wrap-liquid (-> string? string?)]
          [escape-xml (-> (or/c string? #f) string?)]))

(struct site (ig package-id spec-path version example? readable? languages) #:transparent)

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

;; kinds : (listof (kind . Maker))   in the order the IG Publisher writes them
(define kinds
  (list (cons "maturity" maturity)
        (cons "status" status)
        (cons "validate" validate)
        (cons "history" history)
        (cons "contained-index" contained-index)))

;; resource-fragments : Resource Site -> (listof Fragment)   every fragment of `kinds` the IG
;; Publisher writes for the resource
(define (resource-fragments r s)
  (define p (published-resource r (site-ig s) #:example? (and ((site-example? s) r) #t)))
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
  (define s (site ig "x.y" "http://hl7.org/fhir/R4" "dev" (lambda (r) (equal? (hash-ref r 'id) "ex")) (lambda (r) #t) '("en")))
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
