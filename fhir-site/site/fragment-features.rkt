#lang racket/base
;;; fragment-features.rkt — what of the IG Publisher's fragments this toolkit writes: a row for EVERY
;;; fragment its generator writes into `_includes` (fragments/publisher-fragments.rktd, read from its
;;; source), so what is not made is a list. `racket -l fhir/site/fragment-features` prints it; the
;;; test holds it both ways: a row for each fragment the IG Publisher writes and none for anything
;;; else, and a resource kind that says it is made is one fragments.rkt's `kinds` makes (and every
;;; kind made has a row that says so).
;;;
;;; A Row is (row group name state note)
;;;   group : 'resource — `<Type>-<id>-<name>` | 'before-id — `<Type>-<name>-<id>` | 'guide — a
;;;           fragment of the guide, not of one resource (`<…>` stands for a part computed when written)
;;;   state : 'yes | 'no | 'out (XML and Turtle: not made, by decision — the owner, "Start with the
;;;           json and fsh only")
;;;   note  : a line; "" when the state says it

(require racket/contract racket/list racket/runtime-path racket/string)

(provide (struct-out row)
         (contract-out [fragment-rows (listof row?)]
                       [publisher-fragments (list/c (listof string?) (listof string?) (listof string?))]))

(struct row (group name state note) #:transparent)

(define-runtime-path publisher-file "fragments/publisher-fragments.rktd")
(define publisher-fragments (call-with-input-file publisher-file read))

;; the resource kinds made here (fragments.rkt's `kinds`), with what each covers
(define made
  '(("maturity" "a resource's maturity banner")
    ("status" "its status table")
    ("validate" "how to validate against it")
    ("history" "empty: the guide's Provenance history is not read yet")
    ("contained-index" "empty when it contains nothing; an index of contained resources is not made")
    ("header" "a profile's url, description, base and publication (its [[[links]]] are not resolved)")
    ("crumbs" "") ("typename" "") ("experimental-warning" "")
    ("other-versions" "empty: no other FHIR version of a definition is made")
    ("uses" "the guide's own definitions scanned") ("ctxts" "") ("sd-use-context" "")
    ("shex" "the IG Publisher's own placeholder") ("json-schema" "the IG Publisher's own placeholder")
    ("summary" "a canonical resource's metadata (a profile's: its counts, the profiles and extensions it names, its slicings and maturity; not an extension's; not for a resource with an OID or a code system that supplements or names its value set)")
    ("grid" "a profile's must-support elements under its root as a grid: name, cardinality, type, constraints and usage")
    ("maps" "a profile's mappings: to the guide's own structures, to others, and to what no structure stands for")
    ("pseudo-json" "a profile as annotated JSON: each element a member linked to its definition, its type, flags and short")
    ("summary-all" "a profile's summary, under the page's second anchor")
    ("summary-table" "the same, for a profile too")
    ("snapshot" "a profile's snapshot table, from the snapshot the build gives (the IG Publisher's, or this toolkit's)")
    ("diff" "a profile's differential table: what a row does not state, its snapshot element's, faded")
    ("snapshot-all" "") ("diff-all" "")
    ("snapshot-by-key" "the key elements (profile-views.rkt)") ("snapshot-by-key-all" "")
    ("snapshot-by-mustsupport" "the must-support elements and their ancestors (profile-views.rkt)")
    ("snapshot-by-mustsupport-all" "")
    ("snapshot-bindings" "a column for each binding strength and additional-binding purpose some element uses")
    ("snapshot-bindings-all" "")
    ("diff-bindings" "")
    ("diff-bindings-all" "")
    ("snapshot-by-key-bindings" "")
    ("snapshot-by-key-bindings-all" "")
    ("snapshot-by-mustsupport-bindings" "")
    ("snapshot-by-mustsupport-bindings-all" "")
    ("snapshot-obligations" "a column for each actor an obligation names; elements without obligations, themselves or below, left out")
    ("snapshot-obligations-all" "")
    ("diff-obligations" "")
    ("diff-obligations-all" "")
    ("snapshot-by-key-obligations" "")
    ("snapshot-by-key-obligations-all" "")
    ("snapshot-by-mustsupport-obligations" "")
    ("snapshot-by-mustsupport-obligations-all" "")
    ("obligations" "the snapshot's obligations table under the publisher's other anchor prefix")
    ("obligations-all" "")
    ("obligations-actor-<actor>" "the same for each actor the guide defines: only that actor's obligations drawn")
    ("obligations-actor-<actor>-all" "")
    ("inv" "the constraints of the snapshot's elements, by key (profile-invariants.rkt)")
    ("inv-key" "of the key elements") ("inv-diff" "of the differential's elements")
    ("tx" "the bindings of the snapshot's elements, with their additional bindings, versions and sources (profile-terminology.rkt)")
    ("tx-key" "of the key elements") ("tx-must-support" "of the must-support elements")
    ("tx-diff" "of the differential's elements") ("tx-diff-must-support" "of those the differential marks must-support")
    ("dict" "the data dictionary: a table of each element's definition, cardinality, binding, types, values, invariants and mappings (profile-dictionary.rkt)")
    ("dict-active" "the same without what the profile prohibits") ("dict-diff" "of the differential's elements")
    ("dict-key" "of the key elements") ("dict-ms" "of the must-support elements")
    ("maps-classic" "a table for each mapping the profile declares: each element's map and comment (profile-dictionary.rkt, classic-mappings)")
    ("maps-classic-all" "with every element") ("maps-classic-diff" "of the differential's elements")
    ("maps-classic-diff-all" "of the differential's elements, every one")
    ("changes" "a value set's or code system's changes since an earlier version: empty, as sd-changes")
    ("search-params" "the search parameters of a profile's type, one a code, as a table: name, type, description, expression")
    ("cld" "a value set's logical definition: its narrative with no expansion — the header, then each include and exclude with its code system, version, codes, filters and imported value sets (valueset-render.rkt)")
    ("expansion" "a value set's expansion for its page (valueset-render.rkt): the server's answer the guide's cache keeps (hierarchical, in the page's language), else expanded here, else composed include by include as the publisher composes it (an import's own answer, a system here, the server's answer for an include sent alone), rendered as the publisher renders it for an end user — the systems and versions used, its notes, how many codes, the codes with their level, definitions, other displays and copy buttons; a retired value set is said not to be expanded. A profile's is its elements with every profiled type opened (profile-expansion.rkt: HL7's profile model, PEBuilder, read as data over the snapshots), its tree's images inline (table-images.rkt: the publisher's from hl7.fhir.pubpack, the tree lines made as its PNGs)")
    ("expansion-oids" "the same with each code system's OID for its url")
    ("xref" "what in the guide uses a value set: value sets that include or exclude it, profiles that bind it, questionnaires and plans")
    ("sd-changes" "empty: no earlier version is named to compare with")
    ("adl" "empty: no profile is made from an ADL archetype") ("adl-all" "empty, as adl")
    ("idempotence" "whether an operation changes the server's state")
    ("eview" "the elements by group (element-table.rkt): the publisher's groups for the type (hl7.fhir.pubpack), the elements the profile says something of, their constraints with bound value sets' codes (expansions.rkt: the server's answers the guide kept, else expanded here); for a type with no groups, its sentence")
    ("eview-all" "the same")
    ("class-table" "the profile as a class: its type and the type it is built on, its description, the differential's top elements flat (generateAttributeTable)")
    ("ip-statements" "the code systems a resource uses, with their copyrights (ip-statements.rkt)")
    ("span" "the profiles of the guide a profile's references lead to, as a table (not for a profile that fixes an Observation's code)")
    ("spanall" "the same, under the other anchor prefix")
    ("html" "the resource's narrative as its page shows it: a value set's drawn by valueset-render (its box saying the language in a language's copy); any other's the narrative the build writes into it (the Site's `narrative`), without its header line; not made for a type drawn by a renderer not here (profiles, capability statements, guides, operation definitions, actors, Bundles)")
    ("json-html" "the resource's JSON as the publisher shows it (json-html.rkt: the element model's JsonParser into JsonXhtmlRenderer): elements in their definition's order, each name a link to its definition, each reference followed by a link to what it names, Prism's colouring under 16,384 bytes of XML; the resource as the build writes it (what it carried from the guide, canonicals pinned in load order, its narrative, a profile's snapshot); a language's copy marks the resource as in that language")
    ("sd-xref" "what in the guide uses the definition (not for a profile with its original source stated or a Composition profile whose constraints describe its sections)")))

;; kinds of fragments.rkt that make no fragment: the resource's .json and .escaped.json includes
;; (saveNativeResourceOutputs writes them beside the fragments, under names of their own), and a
;; CapabilityStatement's OpenAPI document (beside the site: openapi.rkt), a StructureDefinition's
;; spreadsheets as text (beside the site: profile-csv.rkt), a definition's workbook (beside the
;; site: spreadsheets.rkt)
(define not-fragments '("json" "openapi" "csv" "xlsx"))

;; XML and Turtle, not made by decision
(define out (quote ("xml-html" "ttl-html" "pseudo-xml" "pseudo-ttl" "template-xml" "template-ttl")))

(define fragment-rows
  (append
   (for/list ([k (in-list (first publisher-fragments))])
     (cond
       [(assoc k made) => (lambda (m) (row 'resource k 'yes (cadr m)))]
       [(member k out) (row 'resource k 'out "")]
       [else (row 'resource k 'no "")]))
   (for/list ([k (in-list (second publisher-fragments))]) (row 'before-id k 'no ""))
   (for/list ([k (in-list (third publisher-fragments))]) (row 'guide k 'no ""))))

(module+ main
  (for ([r (in-list fragment-rows)])
    (printf "~a ~a ~a~a\n"
            (string-append (symbol->string (row-group r)) (make-string (max 1 (- 10 (string-length (symbol->string (row-group r))))) #\space))
            (string-append (row-name r) (make-string (max 1 (- 42 (string-length (row-name r)))) #\space))
            (row-state r)
            (if (string=? (row-note r) "") "" (string-append "  — " (row-note r)))))
  (define (n s) (count (lambda (r) (eq? (row-state r) s)) fragment-rows))
  (printf "~a fragments: ~a made, ~a not yet, ~a XML or Turtle (not made by decision)\n"
          (length fragment-rows) (n 'yes) (n 'no) (n 'out)))

(module+ test
  (require rackunit (only-in fhir/site/fragments kinds))
  ;; a row for each fragment the IG Publisher writes, and none for anything else
  (check-equal? (map row-name (filter (lambda (r) (eq? (row-group r) 'resource)) fragment-rows)) (first publisher-fragments))
  (check-equal? (length fragment-rows) (apply + (map length publisher-fragments)))
  ;; the kinds made are the rows that say so
  (check-equal? (sort (remove* not-fragments (map car kinds)) string<?)
                (sort (map row-name (filter (lambda (r) (eq? (row-state r) 'yes)) fragment-rows)) string<?))
  (for ([m (in-list made)]) (check-not-false (member (car m) (first publisher-fragments)) (car m)))
  (for ([o (in-list out)]) (check-not-false (member o (first publisher-fragments)) o)))
