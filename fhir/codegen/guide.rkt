#lang racket/base

;;; guide.rkt — what an implementation guide's package states that code is written against,
;;; GENERATED into a directory of modules. A guide without resource types of its own (profiles,
;;; extensions and operations over the core types: Structured Data Capture) has no tower to
;;; generate (gen.rkt); it has:
;;;
;;;   operations.rkt   the package's OperationDefinitions as data, with the scaffold constructors
;;;                    the towers get (gen.rkt `operations-source`): only a handler is written by hand
;;;   extensions.rkt   a catalogue: an `extension-definition` (fhir/kernel/extension-definition) for
;;;                    each extension the package defines, and for each extension of another
;;;                    package that the guide's profiles of the named resource types use — its url,
;;;                    the types its value takes, its parts, where it may stand
;;;
;;; What a guide says only in prose (how a form is populated) is not in its package and is not
;;; generated; the code that implements it names the guide's extensions and operations through
;;; these modules, and a table beside it says of each whether it is implemented.
;;;
;;; A GuideTarget is (guide-target id package package-name bases out-root collection profiled also
;;; check):
;;;   package   : (-> path)   the guide's package
;;;   bases     : (listof (cons (-> path) name))   the packages the guide is built on, in the order
;;;               an extension the guide uses and does not define is looked up in them (the core
;;;               package, then the extensions package the guide declares). One that is only a
;;;               generator's input lives in fhir-spec/inputs/, where no dependency is looked for
;;;   out-root  : the directory under the collection, as path segments ("questionnaire" "sdc")
;;;   profiled  : the resource types whose profiles' extensions are catalogued | #f (every profile)
;;;   also      : (listof url)   extensions of the bases that the code written against the guide
;;;               reads or writes though no profile of the guide slices them in (an older name of
;;;               one; one the guide's text names). Each must be defined by a base: generation
;;;               fails otherwise, so this list is the one place such a url is written
;;;   codes     : value sets whose codes the code names, beyond the guide's own (see the struct)
;;;   check     : the command that holds the committed files to a fresh generation, as the
;;;               generated files' first line names it ("raco fhir check")
;;;   named-only? : #t for a package that is no guide of the code's own (a core package): only
;;;               the extensions it names (`also`) and the code sets it names (`codes`) are
;;;               generated — not every value set and extension the package defines, nor its
;;;               operations. A `codes` entry may then be a CodeSystem's url: the set of its codes.
;;; A target of another package (a language's own guide) is made there, with this struct.
;;; Deterministic: the files are a function of the packages (names sorted, data by `~s`), and
;;; `check-guide` byte-compares them with the committed ones.

(require racket/contract racket/list racket/string racket/file racket/path
         (only-in fhir/spec-package spec-package-path)
         (only-in fhir/package read-package)
         (only-in "gen.rkt" operations-source embedded-json banner check-command committed-path))

(provide
 guide-target guide-target?
 guide-target-id guide-target-package guide-target-package-name guide-target-bases guide-target-out-root
 guide-target-collection guide-target-profiled guide-target-also guide-target-check guide-target-codes
 guide-target-serving?
 (contract-out
  [target-sdc guide-target?]
  [target-cpg guide-target?]
  [target-backport guide-target?]
  [target-bulkdata guide-target?]
  [target-tools guide-target?]
  [guide-target-for (-> symbol? (or/c guide-target? #f))]
  [guide-targets (listof guide-target?)]
  ;; guide-files : GuideTarget -> (listof (relpath . content))   pure: nothing is written
  [guide-files (-> guide-target? (listof (cons/c (listof string?) string?)))]
  [generate-guide (-> guide-target? void?)]
  ;; check-guide : GuideTarget -> (listof relpath-text)   the files that differ from a fresh generation
  [check-guide (-> guide-target? (listof string?))]
  [check-guide/id (-> symbol? (listof string?))]))

;; `codes` (a keyword of the constructor: a target that needs none says nothing) is the value sets
;; the hand-written code names codes of BEYOND the guide's own and those its definitions bind as
;; required — a core value set, mostly. Each must expand from a base's own code systems:
;; generation fails otherwise.
;; `serving?`: the guide states a server (CapabilityStatements of kind `requirements`, its
;; SearchParameters) that code here builds; they are generated as data (`serving.rkt`).
;; `profiles?`: the guide's profiles are generated as data (`profiles.rkt`: each one's canonical
;; and the values it fixes) though it profiles no Parameters — a guide that does always gets them.
(struct guide-target* (id package package-name bases out-root collection profiled also check codes serving? profiles?
                       named-only?) #:transparent)
(define (guide-target id package package-name bases out-root collection profiled also check
                      #:codes [codes '()] #:serving? [serving? #f] #:profiles? [profiles? #f]
                      #:named-only? [named-only? #f])
  (guide-target* id package package-name bases out-root collection profiled also check codes serving? profiles?
                 named-only?))
(define guide-target-serving? guide-target*-serving?)
(define guide-target? guide-target*?)
(define guide-target-id guide-target*-id)
(define guide-target-package guide-target*-package)
(define guide-target-package-name guide-target*-package-name)
(define guide-target-bases guide-target*-bases)
(define guide-target-out-root guide-target*-out-root)
(define guide-target-collection guide-target*-collection)
(define guide-target-profiled guide-target*-profiled)
(define guide-target-also guide-target*-also)
(define guide-target-check guide-target*-check)
(define guide-target-codes guide-target*-codes)

(define target-sdc
  (guide-target 'sdc
                (lambda () (spec-package-path "hl7.fhir.uv.sdc-4.0.0.tgz")) "hl7.fhir.uv.sdc"
                (list (cons (lambda () (spec-package-path "hl7.fhir.r4.core.tgz")) "hl7.fhir.r4.core")
                      (cons (lambda () (spec-package-path "inputs/hl7.fhir.uv.extensions.r4-5.3.0-ballot-tc1.tgz"))
                            "hl7.fhir.uv.extensions.r4"))
                '("questionnaire" "sdc") "fhir"
                '("Questionnaire" "QuestionnaireResponse")
                ;; the name `itemWeight` had before (FHIRPath's weight() reads either)
                '("http://hl7.org/fhir/StructureDefinition/ordinalValue"
                  ;; how a Questionnaire derives from another (the validator holds one to its base)
                  "http://hl7.org/fhir/StructureDefinition/questionnaire-derivationType")
                "raco fhir check"
                ;; what the forms code decides by and writes: an item's type, a response's and
                ;; an Observation's status, the Bundles of a population's queries and of what
                ;; is extracted, the issues of what could not be done
                #:codes '("http://hl7.org/fhir/ValueSet/item-type"
                          "http://hl7.org/fhir/ValueSet/questionnaire-answers-status"
                          "http://hl7.org/fhir/ValueSet/observation-status"
                          "http://hl7.org/fhir/ValueSet/bundle-type"
                          "http://hl7.org/fhir/ValueSet/http-verb"
                          "http://hl7.org/fhir/ValueSet/issue-type"
                          "http://hl7.org/fhir/ValueSet/issue-severity")))

;; Clinical Practice Guidelines: its `$apply` operations, and the extensions it defines or its
;; profiles of PlanDefinition and ActivityDefinition use (fhir/reasoning/)
(define target-cpg
  (guide-target 'cpg
                (lambda () (spec-package-path "inputs/hl7.fhir.uv.cpg-2.0.0.tgz")) "hl7.fhir.uv.cpg"
                (list (cons (lambda () (spec-package-path "hl7.fhir.r4.core.tgz")) "hl7.fhir.r4.core")
                      (cons (lambda () (spec-package-path "inputs/hl7.fhir.uv.extensions.r4-5.3.0-ballot-tc1.tgz"))
                            "hl7.fhir.uv.extensions.r4"))
                '("reasoning" "cpg") "fhir"
                '("PlanDefinition" "ActivityDefinition")
                ;; on a result: what applying a definition could not compute; the goals a
                ;; group of requests pertains to (a RequestGroup has no element for them);
                '("http://hl7.org/fhir/StructureDefinition/cqf-messages"
                  "http://hl7.org/fhir/StructureDefinition/resource-pertainsToGoal"
                  ;; a prohibition, on a request type that has no element for one
                  "http://hl7.org/fhir/StructureDefinition/request-doNotPerform"
                  ;; a Library's parameter given with a call (a hook's draft orders): that it is
                  ;; a list, whatever the number of values given, and a list of none
                  "http://hl7.org/fhir/StructureDefinition/cqf-cqlType"
                  "http://hl7.org/fhir/StructureDefinition/cqf-isEmptyList"
                  ;; a definition's constraint on the resources that instantiate it, and the two
                  ;; ways a resource whose type has no element for it names the definition it
                  ;; instantiates or shall comply with (reasoning/constraints.rkt)
                  "http://hl7.org/fhir/StructureDefinition/targetConstraint"
                  "http://hl7.org/fhir/StructureDefinition/workflow-instantiatesCanonical"
                  "http://hl7.org/fhir/StructureDefinition/workflow-shallComplyWith"
                  ;; the Library an artifact's logic is in, and an expression that gives an
                  ;; element its value: an operation a guide defines, answered by its logic
                  ;; (reasoning/defined-operation.rkt)
                  "http://hl7.org/fhir/StructureDefinition/cqf-library"
                  "http://hl7.org/fhir/StructureDefinition/cqf-expression")
                "raco fhir check"
                ;; the severities a target constraint may have
                ;; and what applying a definition writes and decides by: a request's status
                ;; and intent, a goal's, a condition's kind, an action's type and selection, the
                ;; Bundle and the transaction a result is, the issues of what could not be done
                #:codes '("http://hl7.org/fhir/ValueSet/constraint-severity"
                          "http://hl7.org/fhir/ValueSet/issue-type"
                          "http://hl7.org/fhir/ValueSet/issue-severity"
                          "http://hl7.org/fhir/ValueSet/operation-parameter-use"
                          "http://hl7.org/fhir/ValueSet/request-status"
                          "http://hl7.org/fhir/ValueSet/request-intent"
                          "http://hl7.org/fhir/ValueSet/request-priority"
                          "http://hl7.org/fhir/ValueSet/care-plan-intent"
                          "http://hl7.org/fhir/ValueSet/goal-status"
                          "http://hl7.org/fhir/ValueSet/action-condition-kind"
                          "http://hl7.org/fhir/ValueSet/action-selection-behavior"
                          "http://hl7.org/fhir/ValueSet/action-type"
                          "http://hl7.org/fhir/ValueSet/trigger-type"
                          "http://hl7.org/fhir/ValueSet/bundle-type"
                          "http://hl7.org/fhir/ValueSet/http-verb")))

;; The Subscriptions backport for R4: its three operations (`$status`, `$events`,
;; `$get-ws-binding-token`) and the extensions an R4 Subscription carries what R5 has elements for
;; (fhir/subscriptions/)
(define target-backport
  (guide-target 'backport
                (lambda () (spec-package-path "inputs/hl7.fhir.uv.subscriptions-backport.r4-1.1.0.tgz"))
                "hl7.fhir.uv.subscriptions-backport.r4"
                ;; R5's core last: the guide carries R5's subscriptions back, and two value sets
                ;; it binds or reads by (the kinds of notification; what a topic triggers on) are
                ;; R5's own. R4's definition of a url both have is the one taken.
                (list (cons (lambda () (spec-package-path "hl7.fhir.r4.core.tgz")) "hl7.fhir.r4.core")
                      (cons (lambda () (spec-package-path "inputs/hl7.fhir.uv.extensions.r4-5.3.0-ballot-tc1.tgz"))
                            "hl7.fhir.uv.extensions.r4")
                      (cons (lambda () (spec-package-path "hl7.fhir.r5.core.tgz")) "hl7.fhir.r5.core"))
                '("subscriptions" "backport") "fhir"
                '("Subscription" "Bundle" "Parameters" "CapabilityStatement")
                ;; how strongly a requirement statement asks for each thing it lists (the
                ;; backport's, and every guide's a server is generated from)
                '("http://hl7.org/fhir/StructureDefinition/capabilitystatement-expectation")
                "raco fhir check"
                ;; an R4 Subscription's own codes, a notification Bundle's, and what an R5
                ;; SubscriptionTopic (which an R4 server's topics are written as) triggers on
                #:serving? #t
                #:codes '("http://hl7.org/fhir/ValueSet/subscription-channel-type"
                          "http://hl7.org/fhir/ValueSet/bundle-type"
                          "http://hl7.org/fhir/ValueSet/http-verb"
                          "http://hl7.org/fhir/ValueSet/search-entry-mode"
                          "http://hl7.org/fhir/ValueSet/interaction-trigger"
                          "http://hl7.org/fhir/ValueSet/subscriptiontopic-cr-behavior"
                          ;; what a statement lists of a type, how strongly, and a statement's own status
                          "http://hl7.org/fhir/ValueSet/type-restful-interaction"
                          "http://hl7.org/fhir/ValueSet/system-restful-interaction"
                          "http://hl7.org/fhir/ValueSet/capability-statement-kind"
                          "http://hl7.org/fhir/ValueSet/conformance-expectation"
                          "http://hl7.org/fhir/ValueSet/publication-status")))

;; The core packages, for the code written over FHIR itself rather than over a guide (the
;; validator, the server, the store, the trail, the terminology service, the languages): the code
;; sets it writes codes of and the core extensions it reads or writes, named here once. Two
;; targets, one a release: a code set's codes (and the system they are of) differ between releases
;; for some sets, and a module writes the release it means (`fhir/core/r4/codes`, `.../r5/codes`).
(define core-sets
  '("http://hl7.org/fhir/ValueSet/issue-type"
    "http://hl7.org/fhir/ValueSet/issue-severity"
    "http://hl7.org/fhir/ValueSet/http-verb"
    "http://hl7.org/fhir/ValueSet/bundle-type"
    "http://hl7.org/fhir/ValueSet/search-entry-mode"
    "http://hl7.org/fhir/ValueSet/publication-status"
    "http://hl7.org/fhir/ValueSet/binding-strength"
    "http://hl7.org/fhir/ValueSet/structure-definition-kind"
    "http://hl7.org/fhir/ValueSet/type-derivation-rule"
    "http://hl7.org/fhir/ValueSet/discriminator-type"
    "http://hl7.org/fhir/ValueSet/resource-slicing-rules"
    "http://hl7.org/fhir/ValueSet/extension-context-type"
    "http://hl7.org/fhir/ValueSet/constraint-severity"
    "http://hl7.org/fhir/ValueSet/codesystem-content-mode"
    "http://hl7.org/fhir/ValueSet/filter-operator"
    "http://hl7.org/fhir/ValueSet/capability-statement-kind"
    "http://hl7.org/fhir/ValueSet/type-restful-interaction"
    "http://hl7.org/fhir/ValueSet/system-restful-interaction"
    "http://hl7.org/fhir/ValueSet/operation-parameter-use"
    "http://hl7.org/fhir/ValueSet/audit-event-action"
    "http://hl7.org/fhir/ValueSet/audit-event-outcome"
    "http://hl7.org/fhir/ValueSet/document-reference-status"
    "http://hl7.org/fhir/ValueSet/map-transform"
    "http://hl7.org/fhir/ValueSet/map-source-list-mode"
    "http://hl7.org/fhir/ValueSet/map-target-list-mode"
    "http://hl7.org/fhir/ValueSet/map-group-type-mode"
    "http://hl7.org/fhir/ValueSet/map-context-type"
    "http://hl7.org/fhir/ValueSet/map-input-mode"
    "http://hl7.org/fhir/ValueSet/map-model-mode"
    "http://hl7.org/fhir/ValueSet/expression-language"
    "http://hl7.org/fhir/ValueSet/concept-subsumption-outcome"
    "http://hl7.org/fhir/ValueSet/contact-point-system"
    "http://hl7.org/fhir/concept-properties"
    ;; every RESTful interaction (an audit's subtype names any of them, `operation` among them)
    "http://hl7.org/fhir/restful-interaction"))
(define (core-target id file name version-dir sets also [bases '()])
  (guide-target id (lambda () (spec-package-path file)) name bases (list "core" version-dir) "fhir" #f also
                "raco fhir check" #:codes sets #:named-only? #t))
(define target-core-r4
  (core-target 'core-r4 "hl7.fhir.r4.core.tgz" "hl7.fhir.r4.core" "r4"
               (append core-sets
                       '(;; R4's: a concept map's equivalence (the mapping language reads R4 maps),
                         ;; an audit event's type and a provenance's activity and agent
                         "http://hl7.org/fhir/ValueSet/concept-map-equivalence"
                         ;; the definition parameters R4 knows (a guide's others are written as
                         ;; ig-parameter extensions: fhir-site's published guide)
                         "http://hl7.org/fhir/ValueSet/guide-parameter-code"
                         "http://hl7.org/fhir/ValueSet/audit-event-type"
                         "http://hl7.org/fhir/ValueSet/provenance-activity-type"
                         "http://hl7.org/fhir/ValueSet/provenance-agent-type"
                         "http://hl7.org/fhir/ValueSet/provenance-entity-role"
                         ;; an Identifier's type (the mapping language's id(); its code system is R4 core's)
                         "http://hl7.org/fhir/ValueSet/identifier-type"
                         ;; an element's standards status and a type's characteristics (FSH's flags
                         ;; and `Characteristics:`)
                         "http://hl7.org/fhir/ValueSet/standards-status"
                         "http://hl7.org/fhir/ValueSet/type-characteristics-code"
                         ;; SHALL, SHOULD, MAY: a requirement's conformance (a guide's scaffold
                         ;; reads it from a server statement's expectations and from its prose)
                         "http://hl7.org/fhir/ValueSet/conformance-expectation"
                         ;; the security service a CapabilityStatement names (SMART-on-FHIR)
                         "http://hl7.org/fhir/ValueSet/restful-security-service"
                         ;; a patient/ scope is held to the Patient compartment (fhir-server auth/)
                         "http://hl7.org/fhir/ValueSet/compartment-type"
                         ;; how a guide's page is made (the site generator: fhir-site)
                         "http://hl7.org/fhir/ValueSet/guide-page-generation"
                         ;; how an element is written in XML (the data dictionary's XML Format row)
                         "http://hl7.org/fhir/ValueSet/property-representation"
                         ;; a narrative's status (the site generator writes the narratives it makes)
                         "http://hl7.org/fhir/ValueSet/narrative-status"
                         ;; a server statement as an OpenAPI document (the site generator: its rest
                         ;; mode, a resource's versioning, a search parameter's type)
                         "http://hl7.org/fhir/ValueSet/restful-capability-mode"
                         "http://hl7.org/fhir/ValueSet/versioning-policy"
                         "http://hl7.org/fhir/ValueSet/search-param-type"
                         ;; a guide's licence, named as SPDX names it (the OpenAPI document's)
                         "http://hl7.org/fhir/ValueSet/spdx-license"))
               '("http://hl7.org/fhir/StructureDefinition/elementdefinition-bestpractice"
                 "http://hl7.org/fhir/StructureDefinition/minValue"
                 "http://hl7.org/fhir/StructureDefinition/maxValue"
                 "http://hl7.org/fhir/StructureDefinition/valueset-supplement"
                 "http://hl7.org/fhir/StructureDefinition/valueset-expansion-parameter"
                 "http://hl7.org/fhir/StructureDefinition/valueset-unclosed"
                 "http://hl7.org/fhir/StructureDefinition/valueset-concept-definition"
                 ;; what makes a value set's written narrative say `extensions` (its listed
                 ;; codes' comments; the rules an include is expanded by)
                 "http://hl7.org/fhir/StructureDefinition/valueset-concept-comments"
                 "http://hl7.org/fhir/StructureDefinition/valueset-expand-rules"
                 "http://hl7.org/fhir/StructureDefinition/valueset-expand-group"
                 ;; an expansion the server could not finish, or would not make (the site's
                 ;; expansion fragment), and a translation of a code's display
                 "http://hl7.org/fhir/StructureDefinition/valueset-toocostly"
                 "http://hl7.org/fhir/StructureDefinition/translation"
                 ;; a code system whose definitions are Markdown
                 "http://hl7.org/fhir/StructureDefinition/codesystem-use-markdown"
                 "http://hl7.org/fhir/StructureDefinition/structuredefinition-type-characteristics"
                 "http://hl7.org/fhir/StructureDefinition/elementdefinition-bindingName"
                 "http://hl7.org/fhir/StructureDefinition/structuredefinition-explicit-type-name"
                 "http://hl7.org/fhir/StructureDefinition/structuredefinition-standards-status"
                 ;; the extensions package's (a guide's pins, as CRMI writes them)
                 "http://hl7.org/fhir/StructureDefinition/cqf-expansionParameters"
                 ;; an actor's obligation on an element (a guide's scaffold lists them)
                 "http://hl7.org/fhir/StructureDefinition/obligation"
                 ;; a profile that only states obligations (the site names its kind)
                 "http://hl7.org/fhir/StructureDefinition/obligation-profile-flag"
                 ;; the work group responsible for a definition (the site's summary table)
                 "http://hl7.org/fhir/StructureDefinition/structuredefinition-wg"
                 ;; what an element does not pass on to a profile of it (fhir/sd/snapshot,
                 ;; the reference's NON_INHERITED_ED_URLS)
                 "http://hl7.org/fhir/StructureDefinition/elementdefinition-isCommonBinding"
                 "http://hl7.org/fhir/StructureDefinition/structuredefinition-category"
                 "http://hl7.org/fhir/StructureDefinition/structuredefinition-security-category"
                 "http://hl7.org/fhir/StructureDefinition/structuredefinition-normative-version"
                 "http://hl7.org/fhir/StructureDefinition/structuredefinition-standards-status-reason"
                 "http://hl7.org/fhir/StructureDefinition/structuredefinition-summary"
                 ;; what a profile's table shows of an element (fhir-site's profile-table): a
                 ;; binding's widest and narrowest value sets, the type a primitive's value has
                 "http://hl7.org/fhir/StructureDefinition/elementdefinition-maxValueSet"
                 "http://hl7.org/fhir/StructureDefinition/elementdefinition-minValueSet"
                 "http://hl7.org/fhir/StructureDefinition/structuredefinition-fhir-type"
                 ;; what makes an element a key element (the IG Publisher's SIGNIFICANT_EXTENSIONS:
                 ;; the others it lists name no published extension — `elementdefinition-maxSize`
                 ;; and the rest are `maxSize`…, bestPractice is spelled `bestpractice`)
                 "http://hl7.org/fhir/StructureDefinition/elementdefinition-allowedUnits"
                 ;; what a generated narrative reads (fhir-site's narrative): a value that is not
                 ;; there and why, and how an element asks to be shown
                 "http://hl7.org/fhir/StructureDefinition/data-absent-reason"
                 "http://hl7.org/fhir/StructureDefinition/iso21090-nullFlavor"
                 "http://hl7.org/fhir/StructureDefinition/structuredefinition-display-hint"
                 ;; the data dictionary's must-support types (a type, or a profile on it, marked so)
                 "http://hl7.org/fhir/StructureDefinition/elementdefinition-type-must-support"
                 "http://hl7.org/fhir/StructureDefinition/elementdefinition-graphConstraint")
               (list (cons (lambda () (spec-package-path "inputs/hl7.fhir.uv.extensions.r4-5.3.0-ballot-tc1.tgz"))
                           "hl7.fhir.uv.extensions.r4"))))
(define target-core-r5
  (core-target 'core-r5 "hl7.fhir.r5.core.tgz" "hl7.fhir.r5.core" "r5"
               (append core-sets
                       ;; R5's: how a concept map's target relates to its source (R4's equivalence)
                       '("http://hl7.org/fhir/ValueSet/concept-map-relationship"))
               '()))

(define target-bulkdata
  (guide-target 'bulkdata
                (lambda () (spec-package-path "inputs/hl7.fhir.uv.bulkdata-2.0.0.tgz"))
                "hl7.fhir.uv.bulkdata"
                (list (cons (lambda () (spec-package-path "hl7.fhir.r4.core.tgz")) "hl7.fhir.r4.core")
                      (cons (lambda () (spec-package-path "inputs/hl7.fhir.uv.extensions.r4-5.2.0.tgz"))
                            "hl7.fhir.uv.extensions.r4"))
                '("bulkdata" "guide") "fhir"
                '("CapabilityStatement")
                ;; how strongly the guide's server statement asks for each export
                '("http://hl7.org/fhir/StructureDefinition/capabilitystatement-expectation")
                "raco fhir check"
                ;; the guide's server statement (Group and Patient export, SHOULD) is data a
                ;; server is held to; an export's own answers are OperationOutcomes
                #:serving? #t
                #:codes '("http://hl7.org/fhir/ValueSet/issue-type"
                          "http://hl7.org/fhir/ValueSet/issue-severity")))

(define target-tools
  (guide-target 'tools
                (lambda () (spec-package-path "inputs/hl7.fhir.uv.tools.r4-1.3.1.tgz"))
                "hl7.fhir.uv.tools.r4"
                (list (cons (lambda () (spec-package-path "hl7.fhir.r4.core.tgz")) "hl7.fhir.r4.core")
                      (cons (lambda () (spec-package-path "inputs/hl7.fhir.uv.extensions.r4-5.3.0-ballot-tc1.tgz"))
                            "hl7.fhir.uv.extensions.r4"))
                '("igtools") "fhir"
                #f
                ;; the extensions the IG Publisher writes into an ImplementationGuide that an
                ;; implementation guide's web site reads (fhir-site's template.rkt): a guide of no
                ;; code here, so only what is named is generated
                '("http://hl7.org/fhir/tools/StructureDefinition/ig-parameter"
                  ;; what the IG Publisher adds to the guide it hands the template (fhir-site's
                  ;; working-ig.rkt): an automatic dependency's comment, the tools it was built with
                  "http://hl7.org/fhir/tools/StructureDefinition/implementationguide-dependency-comment"
                  "http://hl7.org/fhir/tools/StructureDefinition/ig-internal-dependency"
                  "http://hl7.org/fhir/tools/StructureDefinition/implementationguide-resource-logical"
                  "http://hl7.org/fhir/tools/StructureDefinition/resource-sort"
                  ;; where a mapping's target is described (the mappings view's column links)
                  "http://hl7.org/fhir/tools/StructureDefinition/mapping-reference"
                  ;; a mapping the profile's mappings file leaves out
                  "http://hl7.org/fhir/StructureDefinition/elementdefinition-suppress"
                  ;; what a type says of how the element view draws it (the eview's leaves)
                  "http://hl7.org/fhir/tools/StructureDefinition/view-hint"
                  ;; what the site's data says of a definition: its maturity, its obligations
                  "http://hl7.org/fhir/StructureDefinition/structuredefinition-fmm"
                  ;; where a propagated maturity or standards status came from (a resource's
                  ;; published JSON)
                  "http://hl7.org/fhir/StructureDefinition/structuredefinition-conformance-derivedFrom"
                  "http://hl7.org/fhir/StructureDefinition/obligation"
                  ;; the older name of the extensions package's obligation-profile-flag
                  "http://hl7.org/fhir/tools/StructureDefinition/obligation-profile"
                  ;; what a snapshot marks: a slice the generator made for a type no slice
                  ;; named (fhir/sd/snapshot)
                  "http://hl7.org/fhir/tools/StructureDefinition/implied-type-slice"
                  ;; a binding's marks a profile does not inherit
                  "http://hl7.org/fhir/tools/StructureDefinition/binding-definition"
                  "http://hl7.org/fhir/tools/StructureDefinition/no-binding"
                  ;; what a profile's table shows: an element's additional bindings, whether a
                  ;; logical model's instances can be the target of a reference
                  "http://hl7.org/fhir/tools/StructureDefinition/additional-binding"
                  "http://hl7.org/fhir/tools/StructureDefinition/logical-target"
                  ;; how much of a type profile's root a snapshot applied (marked on the profile)
                  "http://hl7.org/fhir/tools/StructureDefinition/type-profile-constraints"
                  ;; where an obligation a snapshot carries was stated (an obligation's Source)
                  "http://hl7.org/fhir/tools/StructureDefinition/snapshot-source"
                  ;; the version of the definition a generated snapshot was built on
                  "http://hl7.org/fhir/tools/StructureDefinition/snapshot-base-version"
                  ;; what a profile's page says uses it besides profiles and examples: profiles
                  ;; that draw in its obligations, impose it or comply with it; where it came from
                  ;; (the tools package's older copies of the first and last have the same ids)
                  "http://hl7.org/fhir/StructureDefinition/inherit-obligations"
                  "http://hl7.org/fhir/StructureDefinition/structuredefinition-imposeProfile"
                  "http://hl7.org/fhir/StructureDefinition/structuredefinition-compliesWithProfile"
                  "http://hl7.org/fhir/StructureDefinition/web-source")
                "raco fhir check"
                ;; the codes of an IG's definition parameters
                #:codes '("http://hl7.org/fhir/tools/CodeSystem/ig-parameters"
                          ;; what an additional binding is for (fhir-site's profile tables)
                          "http://hl7.org/fhir/tools/ValueSet/additional-binding-purpose"
                          "http://hl7.org/fhir/tools/ValueSet/type-profile-constraints")
                #:named-only? #t))

(define guide-targets (list target-sdc target-cpg target-backport target-bulkdata target-tools target-core-r4 target-core-r5))
(define (guide-target-for id) (findf (lambda (t) (eq? (guide-target-id t) id)) guide-targets))

;; ---- reading the packages ---------------------------------------------------------------------------
;; definitions-of : path regexp -> (values version (listof resource))   the package's resources whose
;; file name matches, in url order
(define (definitions-of file rx)
  (define-values (manifest resources _examples)
    (read-package file #:select (lambda (name) (regexp-match? rx name))))
  (values (and manifest (hash-ref manifest 'version #f))
          (sort (map cdr resources) string<? #:key (lambda (r) (hash-ref r 'url "")))))

(define (extension-definition? sd)
  (and (equal? (hash-ref sd 'resourceType #f) "StructureDefinition") (equal? (hash-ref sd 'type #f) "Extension")))

(define (elements sd)
  (define (of key) (let ([es (hash-ref (hash-ref sd key (hasheq)) 'element '())]) (if (list? es) es '())))
  (if (pair? (of 'snapshot)) (of 'snapshot) (of 'differential)))

;; value-types : (listof ElementDefinition) id -> (listof string) | 'any   the types of the
;; `value[x]` with that id; '() when it is not there or may not be given
(define (value-types es id)
  (define e (findf (lambda (e) (equal? (hash-ref e 'id #f) id)) es))
  (define codes
    (if (and e (not (equal? (hash-ref e 'max #f) "0")))
        (sort (remove-duplicates (filter string? (map (lambda (t) (hash-ref t 'code #f)) (hash-ref e 'type '())))) string<?)
        '()))
  (if (> (length codes) 20) 'any codes))

;; An Entry is (list name url types parts contexts package): `extension-definition`'s fields as data
;; entry-of : StructureDefinition package-name -> Entry
(define (entry-of sd package)
  (define es (elements sd))
  (define parts
    (for/list ([e (in-list es)]
               #:when (and (string? (hash-ref e 'sliceName #f))
                           (regexp-match? #rx"^Extension[.]extension:[^.]+$" (hash-ref e 'id ""))))
      (list (hash-ref e 'sliceName)
            (value-types es (string-append (hash-ref e 'id) ".value[x]"))
            (hash-ref e 'min 0)
            (hash-ref e 'max "*"))))
  (list (last (string-split (hash-ref sd 'url) "/"))
        (hash-ref sd 'url)
        (value-types es "Extension.value[x]")
        parts
        (for/list ([c (in-list (hash-ref sd 'context '()))] #:when (string? (hash-ref c 'expression #f)))
          (hash-ref c 'expression))
        package))

;; used-urls : (listof StructureDefinition) (listof type) -> (listof url)   the extensions the
;; profiles of those resource types slice in, without a version
(define (used-urls sds types)
  (sort
   (remove-duplicates
    (for*/list ([sd (in-list sds)] #:when (or (not types) (member (hash-ref sd 'type #f) types))
                [e (in-list (elements sd))]
                [t (in-list (hash-ref e 'type '()))] #:when (equal? (hash-ref t 'code #f) "Extension")
                [p (in-list (hash-ref t 'profile '()))])
      (car (string-split p "|"))))
   string<?))

;; ---- the files ----------------------------------------------------------------------------------------
(define (guide-files t)
  (parameterize ([check-command (guide-target-check t)])
    (define-values (version guide-sds) (definitions-of ((guide-target-package t)) #rx"StructureDefinition-"))
    (define named-only? (guide-target*-named-only? t))
    (define-values (_v ods)
      (if named-only? (values #f '()) (definitions-of ((guide-target-package t)) #rx"OperationDefinition-")))
    (define own (filter (lambda (sd) (and (extension-definition? sd)
                                          (or (not named-only?) (member (hash-ref sd 'url) (guide-target-also t)))))
                        guide-sds))
    (define own-urls (map (lambda (sd) (hash-ref sd 'url)) own))
    (define outside
      (filter (lambda (u) (not (member u own-urls)))
              (remove-duplicates (append (if named-only? '() (used-urls guide-sds (guide-target-profiled t)))
                                         (guide-target-also t)))))
    ;; each base: its name, version and extension definitions by url
    (define bases
      (for/list ([b (in-list (guide-target-bases t))])
        (define-values (base-version base-sds) (definitions-of ((car b)) #rx"StructureDefinition-"))
        (list (cdr b) base-version
              (for/hash ([sd (in-list base-sds)] #:when (extension-definition? sd)) (values (hash-ref sd 'url) sd)))))
    (define entries
      (sort (append (map (lambda (sd) (entry-of sd (guide-target-package-name t))) own)
                    (for/list ([u (in-list outside)])
                      (or (for/or ([b (in-list bases)])
                            (let ([sd (hash-ref (caddr b) u #f)]) (and sd (entry-of sd (car b)))))
                          (and (member u (guide-target-also t))
                               (raise-user-error 'guide "~a names ~a among `also`, and none of its bases defines it"
                                                 (guide-target-id t) u))
                          (list (last (string-split u "/")) u '() '() '() #f))))
            string<? #:key car))
    (define provenance
      (format "~a#~a (and ~a for the extensions of theirs that ~a use)"
              (guide-target-package-name t) (or version "?")
              (string-join (for/list ([b (in-list bases)]) (format "~a#~a" (car b) (or (cadr b) "?"))) ", ")
              (cond [(guide-target*-named-only? t) "the code written over it"]
                    [(guide-target-profiled t)
                     (format "the guide's profiles of ~a" (string-join (guide-target-profiled t) " and "))]
                    [else "the guide's profiles"])))
    (define root (guide-target-out-root t))
    (append
     ;; without the publisher's generated narrative (`text`: the same facts again, as HTML)
     (if (pair? ods)
         (list (cons (append root '("operations.rkt"))
                     (operations-source (map (lambda (od) (hash-remove od 'text)) ods))))
         '())
     (if (or (pair? entries) (not named-only?))
         (list (cons (append root '("extensions.rkt")) (extensions-source entries provenance)))
         '())
     ;; the codes its value sets list, and those of the value sets the code names beyond them
     (let ([sets (code-sets t version guide-sds)])
       (if (pair? sets)
           (list (cons (append root '("codes.rkt")) (codes-source sets (guide-target-package-name t))))
           '()))
     ;; the server the guide states: its requirement statements and its search parameters
     (if (guide-target-serving? t)
         (let-values ([(_c statements) (definitions-of ((guide-target-package t)) #rx"^(package/)?CapabilityStatement-")]
                      [(_s parameters) (definitions-of ((guide-target-package t)) #rx"^(package/)?SearchParameter-")])
           (list (cons (append root '("serving.rkt"))
                       (serving-source (map (lambda (r) (hash-remove r 'text)) statements)
                                       (map (lambda (r) (hash-remove r 'text)) parameters)
                                       (format "~a#~a" (guide-target-package-name t) (or version "?"))))))
         '())
     ;; a guide that profiles Parameters says what such a resource holds: its profiles as data
     (if (or (guide-target*-profiles? t) (member "Parameters" (or (guide-target-profiled t) '())))
         (list (cons (append root '("profiles.rkt"))
                     (profiles-source guide-sds (format "~a#~a" (guide-target-package-name t) (or version "?")))))
         '()))))

;; ---- code sets ---------------------------------------------------------------------------------------------
;; A Set is (list name url package codeds): `define-code-set`'s arguments, codeds (list system code display)
;; terminology-of : path -> (values version valuesets-by-url codesystems-by-url)   read once a process
(define terminology-memo (make-hash))
(define (terminology-of file)
  (define kept
    (hash-ref! terminology-memo (path->string file)
               (lambda ()
                 (define-values (version vss) (definitions-of file #rx"ValueSet-"))
                 (define-values (_v css) (definitions-of file #rx"CodeSystem-"))
                 (define (by-url rs) (for/hash ([r (in-list rs)] #:when (string? (hash-ref r 'url #f))) (values (hash-ref r 'url) r)))
                 (list version (by-url vss) (by-url css)))))
  (apply values kept))

;; expansion : ValueSet (url -> CodeSystem | #f) -> (listof Coded) | #f   the codes a value set
;; lists, from its own compose and the code systems at hand: an include that enumerates concepts
;; or takes a system whole. A filter, an import, an exclude, a system not at hand: #f.
(define (expansion vs code-system)
  (define compose (hash-ref vs 'compose #f))
  (define includes (and (hash? compose) (hash-ref compose 'include '())))
  (define (displays cs)
    (let walk ([concepts (if cs (hash-ref cs 'concept '()) '())])
      (append* (for/list ([c (in-list concepts)] #:when (hash? c))
                 (cons (cons (hash-ref c 'code "") (hash-ref c 'display #f)) (walk (hash-ref c 'concept '())))))))
  (and (pair? includes)
       (null? (hash-ref compose 'exclude '()))
       (let ([per (for/list ([inc (in-list includes)])
                    (define system (hash-ref inc 'system #f))
                    (define known (displays (and system (code-system system))))
                    (cond [(or (hash-ref inc 'filter #f) (hash-ref inc 'valueSet #f) (not system)) #f]
                          [(list? (hash-ref inc 'concept #f))
                           (for/list ([c (in-list (hash-ref inc 'concept))])
                             (list system (hash-ref c 'code)
                                   (or (hash-ref c 'display #f)
                                       (let ([k (assoc (hash-ref c 'code) known)]) (and k (cdr k))))))]
                          [(code-system system) (for/list ([k (in-list known)]) (list system (car k) (cdr k)))]
                          [else #f]))])
         (and (andmap values per) (remove-duplicates (append* per))))))

;; code-sets : GuideTarget version (listof StructureDefinition) -> (listof Set)   by name: every value
;; set the guide defines and every one its definitions bind as required, where it expands; and each
;; the target names (`codes`), which must
(define (code-sets t version guide-sds)
  (define own-name (format "~a#~a" (guide-target-package-name t) (or version "?")))
  (define-values (_own-version own-vss own-css) (terminology-of ((guide-target-package t))))
  (define sources                                   ; (list package-label valuesets codesystems), the guide's first
    (cons (list own-name own-vss own-css)
          (for/list ([b (in-list (guide-target-bases t))])
            (define-values (v vss css) (terminology-of ((car b))))
            (list (format "~a#~a" (cdr b) (or v "?")) vss css))))
  (define (code-system url) (for/or ([s (in-list sources)]) (hash-ref (caddr s) url #f)))
  (define (resolved url)                            ; -> (cons package-label ValueSet) | #f
    (for/or ([s (in-list sources)]) (let ([vs (hash-ref (cadr s) url #f)]) (and vs (cons (car s) vs)))))
  (define bound
    (for*/list ([sd (in-list guide-sds)]
                [e (in-list (hash-ref (hash-ref sd 'differential (hasheq)) 'element '()))]
                [b (in-value (hash-ref e 'binding #f))]
                #:when (and (hash? b) (equal? (hash-ref b 'strength #f) "required") (string? (hash-ref b 'valueSet #f))))
      (car (string-split (hash-ref b 'valueSet) "|"))))
  (define named (guide-target-codes t))
  ;; a code system named among `codes` (a target of named sets only): the set of all its codes
  (define (whole-system url)
    (and (guide-target*-named-only? t)
         (for/or ([s (in-list sources)])
           (let ([cs (hash-ref (caddr s) url #f)])
             (and cs (cons (car s) (hasheq 'compose (hasheq 'include (list (hasheq 'system url))))))))))
  (define sets
    (for*/list ([url (in-list (remove-duplicates (if (guide-target*-named-only? t)
                                                     named
                                                     (append (hash-keys own-vss) bound named))))]
                [found (in-value (or (resolved url) (whole-system url)))]
                [codeds (in-value (and found (expansion (cdr found) code-system)))]
                #:when (or codeds
                           (and (member url named)
                                (raise-user-error 'guide "~a names ~a among `codes`, and ~a"
                                                  (guide-target-id t) url
                                                  (if found
                                                      "it does not expand from the code systems of the guide and its bases"
                                                      "neither the guide nor a base defines it")))))
      (list (last (string-split url "/")) url (car found) codeds)))
  (define sorted (sort sets string<? #:key car))
  (let ([twice (check-duplicates (map car sorted))])
    (when twice (raise-user-error 'guide "~a: two value sets are named ~a" (guide-target-id t) twice)))
  sorted)

;; codes-source : (listof Set) package-name -> module text
(define (codes-source sets package-name)
  (string-append
   "#lang racket/base\n" (banner) "\n"
   ";; The codes of the value sets " package-name " defines or binds as required, and of those the\n"
   ";; code written over it names: for each, `codes:<id>` (the set) and `(code:<id> \"code\")`, which\n"
   ";; does not compile for a code the set lacks. Each set says the package it was read from.\n"
   "(require fhir/kernel/code-set)\n"
   "(provide code-sets\n"
   (string-join (for/list ([s (in-list sets)]) (format "         codes:~a code:~a" (car s) (car s))) "\n")
   ")\n"
   (apply string-append
          (for/list ([s (in-list sets)])
            (define-values (name url package codeds) (apply values s))
            (string-append
             "(define-code-set " name "\n"
             "  " (format "~s" url) "\n"
             "  " (format "~s" package)
             (apply string-append
                    (for/list ([c (in-list codeds)]) (format "\n  (~s ~s ~s)" (car c) (cadr c) (caddr c))))
             ")\n")))
   "(define code-sets\n  (list"
   (apply string-append (for/list ([s (in-list sets)]) (string-append "\n   codes:" (car s))))
   "))\n"))

;; serving-source : (listof CapabilityStatement) (listof SearchParameter) provenance -> module text
(define (serving-source statements parameters provenance)
  (define (id r) (hash-ref r 'id))
  (string-append
   "#lang racket/base\n" (banner) "\n"
   ";; " provenance ".\n"
   ";; The server the guide states: each of its CapabilityStatements (`capability:<id>`) and its\n"
   ";; SearchParameters (`search-parameters`), as the package holds them, without the narrative.\n"
   "(require json)\n"
   "(provide capability-statements search-parameters\n"
   (string-join (for/list ([c (in-list statements)]) (string-append "         capability:" (id c))) "\n")
   ")\n"
   (apply string-append
          (for/list ([c (in-list statements)])
            (string-append "(define capability:" (id c) "\n  " (embedded-json c) ")\n")))
   "(define capability-statements\n  (list"
   (apply string-append (for/list ([c (in-list statements)]) (string-append "\n   capability:" (id c))))
   "))\n"
   "(define search-parameters\n  (list"
   (apply string-append (for/list ([p (in-list parameters)]) (string-append "\n   " (embedded-json p))))
   "))\n"))

;; ---- profiles of resources, and of Parameters -----------------------------------------------------------
;; parameters-of : StructureDefinition -> (listof Param)   a profile of Parameters read as data: each
;; slice of `parameter` that fixes its name — (list name min max types parts), parts the same of its
;; slices of `part`
(define (parameters-of sd)
  (define es (elements sd))
  (define (by-id i) (findf (lambda (e) (equal? (hash-ref e 'id #f) i)) es))
  (define (slices-under prefix kind)
    (define rx (regexp (string-append "^" (regexp-quote prefix) "[.]" kind ":[^.]+$")))
    (filter (lambda (e) (regexp-match? rx (hash-ref e 'id ""))) es))
  (define (param e)
    (define i (hash-ref e 'id))
    (define name-element (by-id (string-append i ".name")))
    (define name (and name-element (or (hash-ref name-element 'fixedString #f) (hash-ref name-element 'patternString #f))))
    (and (string? name)
         (list name (hash-ref e 'min 0) (hash-ref e 'max "*")
               (value-types es (string-append i ".value[x]"))
               (filter values (map param (slices-under i "part"))))))
  (filter values (map param (slices-under "Parameters" "parameter"))))

;; profiles-source : (listof StructureDefinition) provenance -> module text
(define (profiles-source sds provenance)
  (define profiles
    (filter (lambda (sd) (and (equal? (hash-ref sd 'kind #f) "resource") (equal? (hash-ref sd 'derivation #f) "constraint")))
            sds))
  (define (id sd) (last (string-split (hash-ref sd 'url) "/")))
  (define of-parameters (filter (lambda (sd) (equal? (hash-ref sd 'type #f) "Parameters")) profiles))
  ;; what a profile fixes itself (its differential's fixed[x] and pattern[x]), by element id;
  ;; a Parameters slice's name is said by `params:` already
  (define (fixed sd)
    (for*/list ([e (in-list (hash-ref (hash-ref sd 'differential (hasheq)) 'element '()))]
                #:unless (regexp-match? #rx"^Parameters[.].*[.]name$" (hash-ref e 'id ""))
                [(k v) (in-hash e)]
                #:when (regexp-match? #rx"^(fixed|pattern)[A-Z]" (symbol->string k)))
      (cons (hash-ref e 'id) v)))
  (define with-fixed (filter (lambda (sd) (pair? (fixed sd))) profiles))
  (define (datum-text v)
    (cond [(hash? v) (string-append "(hasheq"
                                    (apply string-append
                                           (for/list ([k (in-list (sort (hash-keys v) symbol<?))])
                                             (format " '~a ~a" k (datum-text (hash-ref v k)))))
                                    ")")]
          [(list? v) (string-append "(list" (apply string-append (for/list ([x (in-list v)]) (string-append " " (datum-text x)))) ")")]
          [else (format "~s" v)]))
  (define (param-text p indent)
    (define-values (name low high types parts) (apply values p))
    (string-append
     indent "(profiled-parameter " (format "~s ~s ~s " name low high) (if (eq? types 'any) "'any" (format "'~s" types))
     (if (null? parts)
         " (list))"
         (string-append "\n" indent "  (list\n"
                        (string-join (for/list ([q (in-list parts)]) (param-text q (string-append indent "   "))) "\n")
                        "))"))))
  (string-append
   "#lang racket/base\n" (banner) "\n"
   ";; " provenance ".\n"
   ";; The canonical of each profile of a resource the guide defines (`profile:<id>`), and each of its\n"
   ";; profiles of Parameters as data (`params:<id>`): the parameters it names, each with its\n"
   ";; cardinality, the types its value takes and its parts. And what a profile fixes itself\n"
   ";; (`fixed:<id>`: a value by the id of the element it fixes or gives as a pattern).\n"
   "(require fhir/kernel/parameters-profile)\n"
   "(provide\n"
   (string-join (append (for/list ([sd (in-list profiles)]) (string-append "         profile:" (id sd)))
                        (for/list ([sd (in-list of-parameters)]) (string-append "         params:" (id sd)))
                        (for/list ([sd (in-list with-fixed)]) (string-append "         fixed:" (id sd))))
                "\n")
   ")\n"
   (apply string-append
          (for/list ([sd (in-list profiles)])
            (format "(define profile:~a ~s)\n" (id sd) (hash-ref sd 'url))))
   (apply string-append
          (for/list ([sd (in-list with-fixed)])
            (string-append "(define fixed:" (id sd) "\n  (hash"
                           (apply string-append
                                  (for/list ([f (in-list (sort (fixed sd) string<? #:key car))])
                                    (format "\n   ~s ~a" (car f) (datum-text (cdr f)))))
                           "))\n")))
   (apply string-append
          (for/list ([sd (in-list of-parameters)])
            (string-append
             "(define params:" (id sd) "\n"
             "  (parameters-profile " (format "~s ~s" (id sd) (hash-ref sd 'url)) "\n"
             "    (list\n"
             (string-join (for/list ([q (in-list (parameters-of sd))]) (param-text q "     ")) "\n")
             ")))\n")))))

;; extensions-source : (listof Entry) provenance -> module text
(define (extensions-source entries provenance)
  (define (identifier e) (string-append "ext:" (car e)))
  (string-append
   "#lang racket/base\n" (banner) "\n"
   ";; " provenance ".\n"
   ";; An `extension-definition` for each extension the guide defines or its profiles use: its\n"
   ";; name, url, the types its value takes, its parts (name types min max), where it may stand,\n"
   ";; and the package it was read from (#f: a dependency that was not read; only the url is known).\n"
   "(require fhir/kernel/extension-definition)\n"
   "(provide extension-definitions\n"
   (string-join (for/list ([e (in-list entries)]) (string-append "         " (identifier e))) "\n")
   ")\n"
   (apply string-append
          (for/list ([e (in-list entries)])
            (define-values (name url types parts contexts package) (apply values e))
            (string-append
             "(define " (identifier e) "\n"
             "  (extension-definition " (format "~s" name) "\n"
             "                        " (format "~s" url) "\n"
             "                        '" (format "~s" types) "\n"
             "                        (list" (apply string-append
                                                    (for/list ([p (in-list parts)])
                                                      (format "\n                         (extension-part ~s '~s ~s ~s)"
                                                              (car p) (cadr p) (caddr p) (cadddr p))))
             ")\n"
             "                        '" (format "~s" contexts) "\n"
             "                        " (format "~s" package) "))\n")))
   "(define extension-definitions\n  (list"
   (apply string-append (for/list ([e (in-list entries)]) (string-append "\n   " (identifier e))))
   "))\n"))

(define (generate-guide t)
  (define files (guide-files t))
  (for ([f (in-list files)])
    (define p (committed-path (car f) (guide-target-collection t)))
    (make-directory* (path-only p))
    (call-with-output-file p #:exists 'replace (lambda (o) (display (cdr f) o))))
  (printf "generated ~a/~a from ~a: ~a files\n" (guide-target-collection t) (string-join (guide-target-out-root t) "/")
          (guide-target-package-name t) (length files)))

(define (check-guide t)
  (for/list ([f (in-list (guide-files t))]
             #:unless (let ([p (committed-path (car f) (guide-target-collection t))])
                        (and (file-exists? p) (string=? (file->string p) (cdr f)))))
    (string-join (car f) "/")))
(define (check-guide/id id) (check-guide (guide-target-for id)))

(module+ test
  (require rackunit)
  ;; the emitter is a function of its entries
  (define text
    (extensions-source (list (list "a-b" "http://example.org/StructureDefinition/a-b" '("Expression") '() '("Questionnaire.item") "p")
                             (list "c" "http://example.org/StructureDefinition/c" '() '(("name" ("Coding") 1 "1") ("type" ("code") 0 "*")) '() #f))
                       "p#1"))
  (check-regexp-match #rx"[(]provide extension-definitions\n         ext:a-b\n         ext:c[)]" text)
  (check-regexp-match #rx"[(]extension-part \"name\" '[(]\"Coding\"[)] 1 \"1\"[)]" text)
  (check-regexp-match #rx"'[(]\"Questionnaire.item\"[)]\n +\"p\"[)][)]" text)
  ;; reading: an extension's value types and parts from its snapshot
  (define sd
    (hasheq 'resourceType "StructureDefinition" 'type "Extension" 'url "http://example.org/StructureDefinition/launch"
            'context (list (hasheq 'type "element" 'expression "Questionnaire"))
            'snapshot (hasheq 'element (list (hasheq 'id "Extension")
                                             (hasheq 'id "Extension.extension:name" 'sliceName "name" 'min 1 'max "1")
                                             (hasheq 'id "Extension.extension:name.value[x]" 'type (list (hasheq 'code "Coding")))
                                             (hasheq 'id "Extension.value[x]" 'max "0" 'type (list (hasheq 'code "string")))))))
  (check-equal? (entry-of sd "p")
                (list "launch" "http://example.org/StructureDefinition/launch" '() '(("name" ("Coding") 1 "1")) '("Questionnaire") "p"))
  (check-equal? (used-urls (list (hasheq 'type "Questionnaire"
                                         'snapshot (hasheq 'element (list (hasheq 'id "Questionnaire.extension:x"
                                                                                  'type (list (hasheq 'code "Extension" 'profile (list "http://e/x|1.0"))))))))
                           '("Questionnaire"))
                '("http://e/x")))
