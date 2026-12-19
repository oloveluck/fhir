#lang racket/base

;;; tests/site-spec-driven-test.rkt — the repository's first rule (the root CLAUDE.md, "The rule:
;;; everything is spec driven"), held for the site's modules that read an ImplementationGuide: they
;;; name the IG Publisher's extensions and parameters through the tools package's generated modules
;;; (fhir/igtools/) and type none as text. Each exception is named with its reason. (A name of its
;;; own: the packages here share the `fhir` collection.)

(module+ test
  (require rackunit fhir/kernel/spec-driven (prefix-in core: fhir/core/r4/codes)
           (prefix-in tools: fhir/igtools/codes))
  (test-case "site/openapi.rkt"
    (check-equal?
     (literal-problems (collection-file-path "site/openapi.rkt" "fhir")
                       #:code-sets (append core:code-sets tools:code-sets)
                       #:issue-types core:codes:issue-type #:issue-makers '()
                       #:allowed
                       (append
                        (for/list ([u '("https://hl7.org/fhir/STU3" "https://hl7.org/fhir/R4"
                                        "https://hl7.org/fhir/DSTU2" "https://hl7.org/fhir/2016May")])
                          (cons u "the IG Publisher's own table of where each FHIR version's schemas are (OpenApiGenerator, written there by hand)"))
                        (for/list ([w '("search" "read" "create" "update" "patch" "delete" "vread" "transaction")])
                          (cons w "the start of an OpenAPI operationId the IG Publisher writes (searchPatient, readPatient …), or its id for a batch"))
                        '(("string" . "an OpenAPI schema's type and format (OpenAPI's word, not FHIR's)")
                          ("xml" . "what a CapabilityStatement's format holds for XML (a media type or its short name), looked for as text as the IG Publisher does"))))
     '()))
  (test-case "site/spreadsheets.rkt and site/xlsx.rkt"
    (check-equal?
     (literal-problems (collection-file-path "site/xlsx.rkt" "fhir")
                       #:code-sets (append core:code-sets tools:code-sets)
                       #:issue-types core:codes:issue-type #:issue-makers '()
                       #:allowed '())
     '())
    (check-equal?
     (literal-problems (collection-file-path "site/spreadsheets.rkt" "fhir")
                       #:code-sets (append core:code-sets tools:code-sets)
                       #:issue-types core:codes:issue-type #:issue-makers '()
                       #:allowed
                       '(("0" . "an element's minimum when its definition states none, as the IG Publisher's spreadsheet writes it (a cardinality, not an outcome code)")
                         ("pattern" . "the stem of an element's pattern[x], read as a choice by its stem")
                         ("value" . "the stem of an example's value[x] and a property's value[x], read as a choice by its stem")
                         ("source" . "the stem of a ConceptMap's source[x] scope (R4's name)")
                         ("target" . "the stem of a ConceptMap's target[x] scope (R4's name)")
                         ("required" . "a cell of the observations summary: what the publisher writes for a data-absent-reason that is required (CrossViewRenderer)")))
     '()))
  (test-case "site/package.rkt"
    (check-equal?
     (literal-problems (collection-file-path "site/package.rkt" "fhir")
                       #:code-sets (append core:code-sets tools:code-sets)
                       #:issue-types core:codes:issue-type #:issue-makers '()
                       #:allowed '())
     '()))
  (test-case "site/terminology-lists.rkt"
    (check-equal?
     (literal-problems (collection-file-path "site/terminology-lists.rkt" "fhir")
                       #:code-sets (append core:code-sets tools:code-sets)
                       #:issue-types core:codes:issue-type #:issue-makers '()
                       #:allowed
                       '(("http://terminology.hl7.org/CodeSystem/v3-"
                          . "a prefix of the IG Publisher's own table of where a code system comes from (CrossViewRenderer.describeSource, written there by hand)")
                         ("http://terminology.hl7.org/CodeSystem/v2-"
                          . "a prefix of the same table")))
     '()))
  (test-case "site/narrative.rkt"
    (check-equal?
     (literal-problems (collection-file-path "site/narrative.rkt" "fhir")
                       #:code-sets (append core:code-sets tools:code-sets)
                       #:issue-types core:codes:issue-type #:issue-makers '()
                       #:allowed
                       '(("date" . "a primitive type's name (the renderer each datatype has)")
                         ("uri" . "a primitive type's name (the renderer each datatype has)")
                         ("http://hl7.org/fhir/sid/icd-9"
                          . "a system the IG Publisher's renderer names by a phrase of its own (DataRenderer.displaySystem's table, written there by hand)")
                         ("c" . "a timing event code (v3 TimingEvent, in no generated set) as the key of the renderer's phrase table")
                         ("url" . "an element's name (Extension.url, ContactPoint's system 'url' is written as its code) and a datatype's name")
                         ("other" . "an element's name: Patient.link.other")
                         ("reference" . "an element's name (Reference.reference)")
                         ("value" . "an element's name (value[x], Quantity.value, Identifier.value)")
                         ("type" . "an element's name (Identifier.type, link.type)")
                         ("id" . "an element's name (Resource.id)")
                         ("markdown" . "a primitive type's name")
                         ("extension" . "an element's name")
                         ("author" . "an element's name (Annotation.author)")
                         ("performer" . "an element's name (DiagnosticReport.performer)")
                         ("Patient" . "a resource type's name (the renderer each type has)")
                         ("Practitioner" . "a resource type's name (the renderer each type has)")
                         ("RelatedPerson" . "a resource type's name (a reference's target)")
                         ("active" . "an element's name (Patient.active)")
                         ("source" . "an element's name (Meta.source)")
                         ("profile" . "an element's name (Meta.profile)")
                         ("security" . "an element's name (Meta.security)")
                         ("link" . "an element's name (Patient.link)")
                         ("preferred" . "an element's name (Patient.communication.preferred)")
                         ("information" . "an uncountable noun the renderer's pluralizeMe leaves as it is")
                         ("=" . "the separator the renderer writes between an extension's url and its value")))
     '()))
  (test-case "site/pages.rkt"
    (check-equal?
     (literal-problems (collection-file-path "site/pages.rkt" "fhir")
                       #:code-sets (append core:code-sets tools:code-sets)
                       #:issue-types core:codes:issue-type #:issue-makers '()
                       #:allowed
                       '(("JSON" . "a format's label on a page (the publisher's own words)")
                         ("example" . "a kind of resource in the template's page defaults (config.json)")
                         ("0" . "the table of contents' number")
                         ("xml" . "a format a resource page is shown in (and also a guide-page-generation code)")))
     '()))
  (test-case "site/template.rkt"
    (check-equal?
     (literal-problems (collection-file-path "site/template.rkt" "fhir")
                       #:code-sets (append core:code-sets tools:code-sets)
                       #:issue-types core:codes:issue-type #:issue-makers '()
                       #:allowed
                       '(("string" . "a primitive type's name")
                         ("http://hl7.org/fhir/StructureDefinition/implementationguide-page"
                          . "the page a resource of an IG is rendered at: the IG Publisher's own, which no package defines")
                         ("http://hl7.org/fhir/tools/StructureDefinition/resource-information"
                          . "the kind of artifact the IG Publisher says a resource is: its own, which no package defines")
                         ("value" . "a part of the ig-parameter extension, by the name its definition gives it")
                         ("fcp-approved-specification"
                          . "a parameter the template's stylesheet reads that the tools package does not list")))
     '()))
  (test-case "site/project.rkt"
    (check-equal?
     (literal-problems (collection-file-path "site/project.rkt" "fhir")
                       #:code-sets (append core:code-sets tools:code-sets)
                       #:issue-types core:codes:issue-type #:issue-makers '()
                       #:allowed
                       '(("http://hl7.org/fhir/ValueSet/languages"
                          . "the core package's value set languages.json is made from, looked up in the package: as a generated code set its codes (en, de …) would be codes wherever the family writes a language")
                         ("capabilities" . "a folder under input/ the IG Publisher reads resources from")
                         ("extensions" . "a folder under input/ the IG Publisher reads resources from")))
     '()))
  (test-case "site/guide-includes.rkt and site/toc.rkt"
    (for ([m (in-list '("site/guide-includes.rkt" "site/toc.rkt"))])
      (check-equal?
       (literal-problems (collection-file-path m "fhir")
                         #:code-sets (append core:code-sets tools:code-sets)
                         #:issue-types core:codes:issue-type #:issue-makers '()
                         #:allowed
                         (if (equal? m "site/guide-includes.rkt")
                             '(("4" . "the number of the publisher's tracked fragment the global profiles table is (HTMLInspector's <!--$$4$$-->), not an audit event's outcome"))
                             '(("0" . "the label of the table of contents' root row (createTocPage's \"0\"), not an audit event's outcome"))))
       '())))
  (test-case "site/dependency-table.rkt"
    (check-equal?
     (literal-problems (collection-file-path "site/dependency-table.rkt" "fhir")
                       #:code-sets (append core:code-sets tools:code-sets)
                       #:issue-types core:codes:issue-type #:issue-makers '()
                       #:allowed '())
     '()))
  (test-case "site/inputs.rkt"
    (check-equal?
     (literal-problems (collection-file-path "site/inputs.rkt" "fhir")
                       #:code-sets (append core:code-sets tools:code-sets)
                       #:issue-types core:codes:issue-type #:issue-makers '()
                       #:allowed
                       '(("fragment" . "a page keyword of the IG Publisher's ({% fragment … %}), not a content mode")
                         ("dataset" . "a page keyword of the IG Publisher's ({% dataset … %}), not a parameter")
                         ("draft" . "the text of a comment the template's processPages.xslt turns into its work-in-progress note")))
     '()))
  (test-case "site/templates.rkt"
    (check-equal?
     (literal-problems (collection-file-path "site/templates.rkt" "fhir")
                       #:code-sets (append core:code-sets tools:code-sets)
                       #:issue-types core:codes:issue-type #:issue-makers '())
     '()))
  (test-case "site/working-ig.rkt"
    (check-equal?
     (literal-problems (collection-file-path "site/working-ig.rkt" "fhir")
                       #:code-sets (append core:code-sets tools:code-sets)
                       #:issue-types core:codes:issue-type #:issue-makers '()
                       #:allowed
                       '(("value" . "the name of a parameter of onLoad.xslt's setParameter template")
                         ("supplement" . "the name of a parameter of onLoad.xslt's setParameter template")))
     '()))
  (test-case "site/lists.rkt"
    (check-equal?
     (literal-problems (collection-file-path "site/lists.rkt" "fhir")
                       #:code-sets (append core:code-sets tools:code-sets)
                       #:issue-types core:codes:issue-type #:issue-makers '()
                       #:allowed
                       '(("date" . "a primitive type's name")
                         ("child" . "a word of the publisher's inflector (child, children)")
                         ("information" . "a word the publisher's inflector does not count")
                         ("xml" . "a view a list links (Type-id.xml.html)")
                         ("extensions" . "the name of the list of a guide's extensions")
                         ("id" . "an HTML attribute's name")
                         ("type" . "an HTML attribute's name")
                         ("external" . "the publisher's word for an owner it does not know")
                         ("other" . "the publisher's word for a copyright it does not know")))
     '()))
  (test-case "site/build-project.rkt"
    (check-equal?
     (literal-problems (collection-file-path "site/build-project.rkt" "fhir")
                       #:code-sets (append core:code-sets tools:code-sets)
                       #:issue-types core:codes:issue-type #:issue-makers '()
                       #:allowed
                       '(("xml" . "a format a resource page is shown in (and also a guide-page-generation code)")))
     '()))
  (test-case "site/snapshot.rkt"
    (check-equal?
     (literal-problems (collection-file-path "site/snapshot.rkt" "fhir")
                       #:code-sets (append core:code-sets tools:code-sets)
                       #:issue-types core:codes:issue-type #:issue-makers '()
                       #:allowed
                       '(("pattern" . "the JSON key a pattern[x] begins with")
                         ("id" . "a FHIR type's name: the id primitive's definition, which names its type")))
     '()))
  (test-case "site/stubs.rkt"
    (check-equal?
     (literal-problems (collection-file-path "site/stubs.rkt" "fhir")
                       #:code-sets (append core:code-sets tools:code-sets)
                       #:issue-types core:codes:issue-type #:issue-makers '()
                       #:allowed
                       '(("example" . "a kind of resource in the template's page defaults (config.json)")
                         ("extension" . "the IG Publisher's name for an Extension's StructureDefinition in those defaults")
                         ("=" . "between a type and an id in the IG Publisher's {{[uid]}}")))
     '()))
  (test-case "site/ip-statements.rkt"
    (check-equal?
     (literal-problems (collection-file-path "site/ip-statements.rkt" "fhir")
                       #:code-sets (append core:code-sets tools:code-sets)
                       #:issue-types core:codes:issue-type #:issue-makers '()
                       #:allowed '(("example" . "the IG Publisher's word for an example in its sentence (IP_INTRO's argument)")))
     '()))
  (test-case "site/fragments.rkt"
    (check-equal?
     (literal-problems (collection-file-path "site/fragments.rkt" "fhir")
                       #:code-sets (append core:code-sets tools:code-sets)
                       #:issue-types core:codes:issue-type #:issue-makers '()
                       #:allowed
                       '(("D" . "the table id suffix the IG Publisher gives a profile's differential view (StructureDefinitionRenderer.diff)")
                         ("html" . "a kind of fragment the IG Publisher writes (its file name's part): the narrative as a page shows it")
                         ("Basic" . "a resource type's name: R4 holds an ActorDefinition as a Basic")
                         ("C" . "the table id suffix the IG Publisher gives a profile's class table (classTable)")
                         ("generated" . "the value of the data-fhir attribute the IG Publisher marks a generated table with (an HTML attribute, no code)")
                         ("0" . "an ElementDefinition's max that prohibits it (span: an element no instance holds)")
                         ("history" . "a kind of fragment the IG Publisher writes (its file name's part)")
                         ("http://hl7.org/fhir/StructureDefinition/"
                          . "a core type's definition named from the type (the IG Publisher's fetchTypeDefinition)")
                         ("http://terminology.hl7.org/CodeSystem/hl7-work-group"
                          . "the code system the IG Publisher looks a work group up in (renderCommitteeLink): THO's, which no package here is generated from")
                         ("xml" . "a format a resource's views are written in (the IG Publisher's formats, a page's file name)")))
     '()))
  (test-case "site/json-html.rkt"
    (check-equal?
     (literal-problems (collection-file-path "site/json-html.rkt" "fhir")
                       #:code-sets (append core:code-sets tools:code-sets)
                       #:issue-types core:codes:issue-type #:issue-makers '()
                       #:allowed
                       '(("uri" . "a primitive type's name")
                         ("id" . "an element's name: the XML writer puts an element's id in an attribute (Element.id)")
                         ("url" . "an element's name (Extension.url, an attribute in XML) and a type's (Property.isReference: Reference, url, uri, canonical)")
                         ("value" . "an XML attribute's name: a primitive's value (XmlParser)")
                         ("xhtml" . "a type's name: the narrative's div, written as it stands")))
     '()))
  (test-case "site/definitions.rkt"
    (check-equal?
     (literal-problems (collection-file-path "site/definitions.rkt" "fhir")
                       #:code-sets (append core:code-sets tools:code-sets)
                       #:issue-types core:codes:issue-type #:issue-makers '()
                       #:allowed
                       '(("http://hl7.org/fhir/StructureDefinition/Base"
                          . "the type a logical model is built on, which R4 defines no StructureDefinition for: the IG Publisher makes one")
                         ("types.html#Base" . "where the IG Publisher puts that Base on the core specification's web site")
                         ("http://hl7.org/fhir" . "the core specification's canonical, which tells its package from a guide's")))
     '()))
  (test-case "site/profile-table.rkt"
    (check-equal?
     (literal-problems (collection-file-path "site/profile-table.rkt" "fhir")
                       #:code-sets (append core:code-sets tools:code-sets)
                       #:issue-types core:codes:issue-type #:issue-makers '()
                       #:allowed
                       '(("http://hl7.org/fhir/tools/StructureDefinition/obligation"
                          . "the name the obligation extension had in the tools package before the extensions package took it: older guides write it, and no package here defines it")
                         ("http://hl7.org/fhir/CodeSystem/obligation"
                          . "the code system an obligation's code is of (the extensions package's), whose value set does not expand from the packages here: a code is looked up for its display")
                         ("http://hl7.org/fhir/tools/CodeSystem/obligation"
                          . "the same code system under its older tools-package name")
                         ("http://hl7.org/fhir/ValueSet/"
                          . "the root of the core specification's value sets, which the IG Publisher links as core pages (resolveBinding)")
                         ("http://hl7.org/fhir/tools/StructureDefinition-additional-binding.html"
                          . "the page the IG Publisher's heading of an additional-bindings table links to (AdditionalBindingsRenderer)")
                         ("value" . "the stem of a choice element's keys (value[x]), and a JSON key of a Quantity")
                         ("extension" . "an element's name (extension, modifierExtension)")
                         ("url" . "an element's name: an extension's url")
                         ("0" . "a cardinality's maximum of none")
                         ("C" . "the letter the IG Publisher's table writes for an element with constraints")
                         ("D" . "the letter it writes for a draft standards status")
                         ("constraint" . "the role the publisher gives a constraint's pieces (a class in the page)")
                         ("pattern" . "the stem of an element's pattern[x] keys")
                         ("http://unitsofmeasure.org" . "UCUM's code system, which FHIR's Quantity names in prose (summariseRangeValue writes a UCUM code bare); no package here generates it")))
     '()))
  (test-case "site/profile-views.rkt"
    (check-equal?
     (literal-problems (collection-file-path "site/profile-views.rkt" "fhir")
                       #:code-sets (append core:code-sets tools:code-sets)
                       #:issue-types core:codes:issue-type #:issue-makers '()
                       #:allowed
                       '(("pattern" . "the stem of an element's pattern[x] keys")
                         ("0" . "an element's max that prohibits it")))
     '()))
  (test-case "site/profile-invariants.rkt"
    (check-equal?
     (literal-problems (collection-file-path "site/profile-invariants.rkt" "fhir")
                       #:code-sets (append core:code-sets tools:code-sets)
                       #:issue-types core:codes:issue-type #:issue-makers '()
                       #:allowed '(("0" . "an element's max that prohibits it")))
     '()))
  (test-case "site/profile-terminology.rkt"
    (check-equal?
     (literal-problems (collection-file-path "site/profile-terminology.rkt" "fhir")
                       #:code-sets (append core:code-sets tools:code-sets)
                       #:issue-types core:codes:issue-type #:issue-makers '()
                       #:allowed
                       '(("0" . "an element's max that prohibits it")
                         ("value" . "the stem of an extension's value[x] keys")
                         ("copy" . "the aria-label of the IG Publisher's copy button")
                         ("http://hl7.org/fhir/us/core"
                          . "a package the IG Publisher names by its own table (getSourcePackageName), which no package states")))
     '()))
  (test-case "site/profile-dictionary.rkt"
    (check-equal?
     (literal-problems (collection-file-path "site/profile-dictionary.rkt" "fhir")
                       #:code-sets (append core:code-sets tools:code-sets)
                       #:issue-types core:codes:issue-type #:issue-makers '()
                       #:allowed
                       '(("0" . "an element's max that prohibits it")
                         ("structure" . "the CSS class of a dictionary's element heading")
                         ("generated" . "the data-fhir attribute the IG Publisher marks a generated table with")
                         ("=" . "the first character of a type code that is no type")
                         ("copy" . "the aria-label of the IG Publisher's copy button")
                         ("value" . "the name a value is shown under when its element has none")
                         ("xml" . "the CSS class of an example's XML form")
                         ("id" . "an element's name in a value's XML form")
                         ("extension" . "an element's name in a value's XML form")
                         ("url" . "an attribute's name in a value's XML form")))
     '()))
  (test-case "site/txcache.rkt"
    (check-equal?
     (literal-problems (collection-file-path "site/txcache.rkt" "fhir")
                       #:code-sets (append core:code-sets tools:code-sets)
                       #:issue-types core:codes:issue-type #:issue-makers '())
     '()))
  (test-case "site/fragment-features.rkt"
    (check-equal?
     (literal-problems (collection-file-path "site/fragment-features.rkt" "fhir")
                       #:code-sets (append core:code-sets tools:code-sets)
                       #:issue-types core:codes:issue-type #:issue-makers '()
                       #:allowed
                       '(("history" . "a kind of fragment the IG Publisher writes (its file name's part)")
                         ("html" . "a kind of fragment the IG Publisher writes (its file name's part)")))
     '()))
  (test-case "site/xhtml.rkt"
    (check-equal?
     (literal-problems (collection-file-path "site/xhtml.rkt" "fhir")
                       #:code-sets (append core:code-sets tools:code-sets)
                       #:issue-types core:codes:issue-type #:issue-makers '()
                       #:allowed
                       '(("link" . "an HTML element with no content (XhtmlComposer's list)")
                         ("source" . "an HTML element with no content (XhtmlComposer's list)")))
     '()))
  (test-case "site/phrases.rkt"
    (check-equal?
     (literal-problems (collection-file-path "site/phrases.rkt" "fhir")
                       #:code-sets (append core:code-sets tools:code-sets)
                       #:issue-types core:codes:issue-type #:issue-makers '())
     '()))
  (test-case "site/data.rkt"
    (check-equal?
     (literal-problems (collection-file-path "site/data.rkt" "fhir")
                       #:code-sets (append core:code-sets tools:code-sets)
                       #:issue-types core:codes:issue-type #:issue-makers '()
                       #:allowed
                       '(("http://hl7.org/fhir/StructureDefinition/Base"
                          . "the type a logical model is built on, which R4 defines no StructureDefinition for: the IG Publisher makes one")
                         ("types.html#Base" . "where the IG Publisher puts that Base on the core specification's web site")
                         ("http://hl7.org/fhir" . "the core specification's canonical, which tells its package from a guide's")
                         ("0" . "a maturity level (structuredefinition-fmm's integer), which the IG Publisher colours as draft")))
     '()))
  (test-case "site/usage-stats.rkt"
    (check-equal?
     (literal-problems (collection-file-path "site/usage-stats.rkt" "fhir")
                       #:code-sets (append core:code-sets tools:code-sets)
                       #:issue-types core:codes:issue-type #:issue-makers '()
                       #:allowed '(("extension" . "an element's name, by which an extension is told from what holds it")))
     '()))
  (test-case "site/cross-version.rkt"
    (check-equal?
     (literal-problems (collection-file-path "site/cross-version.rkt" "fhir")
                       #:code-sets (append core:code-sets tools:code-sets)
                       #:issue-types core:codes:issue-type #:issue-makers '()
                       #:allowed '(("value" . "the start of an extension's value[x] key, value<Type>")
                                   ("Basic" . "the resource type the version converter writes an R5 type as")))
     '()))
  (test-case "site/pseudo-json.rkt"
    (check-equal?
     (literal-problems (collection-file-path "site/pseudo-json.rkt" "fhir")
                       #:code-sets (append core:code-sets tools:code-sets)
                       #:issue-types core:codes:issue-type #:issue-makers '()
                       #:allowed '(("0" . "an element's max that prohibits it")))
     '()))
  (test-case "site/profile-mappings.rkt"
    (check-equal?
     (literal-problems (collection-file-path "site/profile-mappings.rkt" "fhir")
                       #:code-sets (append core:code-sets tools:code-sets)
                       #:issue-types core:codes:issue-type #:issue-makers '())
     '()))
  (test-case "site/element-table.rkt"
    (check-equal?
     (literal-problems (collection-file-path "site/element-table.rkt" "fhir")
                       #:code-sets (append core:code-sets tools:code-sets)
                       #:issue-types core:codes:issue-type #:issue-makers '()
                       #:allowed '(("http://hl7.org/fhir/sid/icd-9" . "the publisher's own table of systems it names (DataRenderer.displaySystem)")
                                   ("0" . "an element's max that prohibits it")
                                   ("value" . "what the element view calls a constraint on the element itself (ElementTable)")
                                   ("extension" . "an element's name")))
     '()))
  (test-case "site/valueset-render.rkt"
    (check-equal?
     (literal-problems (collection-file-path "site/valueset-render.rkt" "fhir")
                       #:code-sets (append core:code-sets tools:code-sets)
                       #:issue-types core:codes:issue-type #:issue-makers '()
                       #:allowed '(("none" . "the class of the table of a value set's codes (an HTML class, no code)")
                                   ("generated" . "the value of the data-fhir attribute the IG Publisher marks generated narrative with")
                                   ("copy" . "the aria-label of the publisher's copy button (HTML, no code)")
                                   ("warning" . "a bootstrap panel's class suffix (panel-warning, text-warning: HTML, no code)")
                                   ("value" . "the prefix of a choice element's JSON keys (value[x]), read to find a parameter's value")
                                   ("http://hl7.org/fhir/StructureDefinition/valueset-unclosed-reason"
                                    . "an extension the terminology server writes that no package defines (tx.fhir.org's), read as the IG Publisher reads it")
                                   ("http://hl7.org/fhir/StructureDefinition/expansion-issue"
                                    . "an extension the terminology server writes that no package defines (tx.fhir.org's), read as the IG Publisher reads it")
                                   ("http://hl7.org/fhir/sid/icd-9"
                                    . "a system the renderer names in words of its own (DataRenderer.displaySystem's table)")
                                   ("http://hl7.org/fhir/ValueSet/languages"
                                    . "the value set the renderer reads a language's name from (ValueSetRenderer.describeVSLang)")))
     '()))
  (test-case "site/expansions.rkt"
    (check-equal?
     (literal-problems (collection-file-path "site/expansions.rkt" "fhir")
                       #:code-sets (append core:code-sets tools:code-sets)
                       #:issue-types core:codes:issue-type #:issue-makers '())
     '()))
  (test-case "site/profile-expansion.rkt"
    (check-equal?
     (literal-problems (collection-file-path "site/profile-expansion.rkt" "fhir")
                       #:code-sets (append core:code-sets tools:code-sets)
                       #:issue-types core:codes:issue-type #:issue-makers '()
                       #:allowed '(("0" . "an element's max that prohibits it")
                                   ("pattern" . "the prefix of an element's pattern[x] keys, read to see a value is assigned")
                                   ("extension" . "an element's name (Extension.extension, as the profile model looks it up)")
                                   ("value" . "an element's name (a primitive's value, as the profile model names it)")
                                   ("url" . "an element's name (Extension.url, left out of an extension's children)")
                                   ("C" . "the renderer's mark of an element with constraints (CONSTRAINT_CHAR)")))
     '()))
  (test-case "site/table-images.rkt"
    (check-equal?
     (literal-problems (collection-file-path "site/table-images.rkt" "fhir")
                       #:code-sets (append core:code-sets tools:code-sets)
                       #:issue-types core:codes:issue-type #:issue-makers '())
     '())))
