# CLAUDE.md — fhir

Notes for the FOUNDATION package `fhir` (this directory; `(define collection "fhir")`). Conventions,
HTDP design style, the package map and the conformance ratchet table live in the repo root's
CLAUDE.md. `fhir-validation/` and `fhir-server/` (same repo) contribute to the same `fhir` collection:
the two must stay module-disjoint. Cross-directory imports use collection paths (`fhir/model/node`,
never `../model/node.rkt`). The vendored spec tarballs are the separate `fhir-spec` package, found via
`spec-package.rkt` — nothing here depends on them statically (codegen and snapshot generation need them
at run time and say so).

## Spec driven, first
The repository's first rule (the root CLAUDE.md, "The rule: everything is spec driven"): what a
published package or specification states is generated (`codegen/`), hand-written modules say only
what prose says and name the specification's things through the generated modules, a coverage
table has a row for everything generated, and `tests/spec-driven-test.rkt` fails on a published
url or code typed as text in a behaviour module.

## Architecture (bottom-up)
- **Result, not exceptions** (`result/`): validation returns `(ok v)`/`(err e)`; every error carries
  the `spec-url` it violated.
- **Canonical value is a typed node** (`model/node.rkt`): one generic node, `(fhir type fields)`.
  Leaves are primitive newtype instances; nested values are `fhir` nodes. jsexpr is DERIVED
  (`serialize/to-json.rkt`) — do not reintroduce "jsexpr is the only value". A lenient read makes
  LAZY nodes (`lazy-fhir`: fields read when `fhir-fields` first asks, what was left out recorded as
  `fhir-drops`); always reach the fields through `fhir-fields`/`fhir-ref` (the root CLAUDE.md, "A
  lenient read is lazy").
- **Spec-linking registry** (`model/registry.rkt`): `prop:fhir-spec` on values + type/primitive/
  element registries. `from-json`, and future langs, read this.
- **Compile-time validation** (`lang-gen/form-syntax.rkt`): `build-fhir-form` is the crown jewel —
  it runs at phase 1 in generated modules and expands to `node-build`. Keep the `#:delegate` seam
  (the profile/IG extension point) even though the slice doesn't use it.
- **One schema, two directions**: `serialize/{to,from}-json` are both driven by the registered
  `type-schema`, so they cannot drift.
## Codegen (`codegen/`)
`gen.rkt`'s `generate-tower` / `tower-files` reads a vendored `.tgz` (`load-spec`), nests + expands
the snapshot to IR (`nest`/`expand`/`ir`), and emits per type a form module (`emit-form`) + a schema
module (`emit-schema`), plus the tower index/main/reader. `target.rkt` is the R6/R4 seam (a
`gen-target` with a `whitelist` that keeps the slice small — set to `#f` for full generation).

**Generating an IG's resources as a lang (the recipe, proven by `#lang fhir/viewdef`, removed 2026-11-02 — see git history):** an IG whose
StructureDefinitions are `kind=resource`/`derivation=specialization` with snapshots becomes a
first-class generated tower in four steps — (1) vendor the IG's NPM package under `spec/` (from
`packages2.fhir.org/packages/<id>` → the `tarball` URL); (2) add a `gen-target` in `codegen/target.rkt`
with `#:whitelist` = the IG's own types, `#:delegate-base` = the matching core tower (match
`fhirVersion`!), `#:forms?` `#t` for an authoring `#lang`; (3) add the id to `target-for` + the CLI's
`targets-of` "all" list; (4) `raco fhir regen <id>` — the emitted `types.rkt` requires the base
tower's index first, so every core datatype the IG references (Meta, Coding, …) resolves through the
shared runtime registry (types are referenced by symbol, `(vector 'type 'Coding)`, resolved at
runtime — nothing is re-emitted). `raco fhir check all` then guards the IG tower's determinism too.
Constraint-derivation profiles in the package are auto-skipped by `keep?`. Hand-written modules
(evaluators, harnesses) co-locate safely in the same directory: the check byte-diffs only the files
it generates. The exemplar was `target-sof` (the SQL-on-FHIR IG, whitelist `ViewDefinition`, base R6):
`#lang fhir/viewdef` authored compile-time-validated ViewDefinitions, and the same schema drove
`from-json`, which strictly parsed 132/133 of the official suite's views (the 1 rejection being the
suite's deliberately-invalid view). It was removed with SQL-on-FHIR on 2026-11-02; no IG target is
configured today.

**A guide with no types of its own generates too** (`codegen/guide.rkt`, `raco fhir regen sdc`):
its OperationDefinitions as data with their scaffolds, and a catalogue of its extensions
(`kernel/extension-definition.rkt`: an `extension-definition` each, with readers that take the
definition, so no url or value key is typed by hand). Structured Data Capture is the first:
`questionnaire/sdc/` is generated from `hl7.fhir.uv.sdc-4.0.0.tgz`, `questionnaire/populate.rkt`
and `operations.rkt` are the hand-written behaviour over it, and `questionnaire/features.rkt` has
a row for every extension and operation the package gives (the root CLAUDE.md, "Forms: generated
from the guide's package"). A target names the packages the guide is built on (`bases`), the
extensions the code reads beyond what profiles use (`also`: generation fails when no base defines
one) and the command its banner tells a reader to run (`check`); a language's package may hold
targets of its own (cql's `target.rkt`). Clinical Practice Guidelines is the second target here
(`reasoning/cpg/`, `raco fhir regen cpg`: the hand-written behaviour is `reasoning/apply.rkt` and
`operations.rkt`, the table `reasoning/features.rkt`); `kernel/feature-table.rkt` is the struct
and the laws the coverage tables share. The Subscriptions backport (R4) is the third
(`subscriptions/backport/`, `raco fhir regen backport`); it profiles `Parameters`, so it also gets
a `profiles.rkt` (each profile's canonical, and each Parameters profile as data:
`kernel/parameters-profile.rkt`), over which `subscriptions/notification.rkt` builds a
notification, with `subscriptions/features.rkt` its table. Bulk Data Access 2.0.0 is the fourth
(`bulkdata/guide/`, `raco fhir regen bulkdata`; `bulkdata/features.rkt`), served by fhir-server's
`http/bulk-export.rkt`. And one thing that is in NO package is
generated the same way from what its specification does publish: CDS Hooks, from the tables of
its Markdown source (`codegen/hooks-spec.rkt`, `raco fhir regen cds-hooks` ->
`reasoning/hooks/spec.rkt`; `kernel/hook-definition.rkt`; the behaviour over it is
`reasoning/hooks.rkt`, the table `reasoning/hook-features.rkt`). Since 2026-12-13 a guide target also
generates `codes.rkt` — its code sets, each with a compile-time check (`kernel/code-set.rkt`:
`(code:<set> "x")` does not compile when the set lacks `x`; a target's `#:codes` names value sets
beyond the guide's own) — the fixed values of its profiles (`fixed:<id>` in `profiles.rkt`), and,
with `#:serving? #t`, `serving.rkt` (its CapabilityStatements and SearchParameters);
`kernel/spec-driven.rkt` reads a behaviour module's source for a published url or code typed as
text, and `tests/spec-driven-test.rkt` holds the modules here to it. `subscriptions/topic.rkt`
reads R5's SubscriptionTopic (the backport's model of a topic); `reasoning/constraints.rkt` holds
a resource to the `targetConstraint`s of the definition it instantiates, and
`reasoning/defined-operation.rkt` answers an OperationDefinition that names a Library
(`cqf-library`) from that Library (the root CLAUDE.md, "Spec driven, all of it"). A plan's triggers are read in one
place (`reasoning/triggers.rkt`: named events, periodic ones and whether one is due), and
`reasoning/proposals.rkt` turns what `$apply` answered into a transaction a store can keep.

**OperationDefinitions generate too**: `load-package` also collects the package's
`OperationDefinition-*.json` (sorted by (code, id)), and any package that ships them gets a generated
`<tower>/operations.rkt` — each OD verbatim as data (`<code>-definition`, embedded as canonical
sorted-key JSON for byte-determinism) plus a scaffold constructor `<code>-operation` that binds
level/code/target from the OD and takes ONLY the handler, returning `operation-entry`s for
`build-app`. Identifiers are named by code, or by id when several ODs share a code (the core
$apply pair). The core towers get the standard operations (`fhir/r5/operations`: 61).

**Terminology generates too** — ValueSets are part of the language: `load-package` collects
ValueSet/CodeSystem (+ `package/example/*.json`, returning one `package-contents` struct), and
every REQUIRED-bound `code` element on a kept type whose ValueSet expands OFFLINE from the
package's own CodeSystems (whole-system or enumerated includes; filters/imports/excludes → not
expandable, fail open) lands in a generated `<tower>/terminology.rkt` registering codes into
`model/binding.rkt`. The tower index requires it normally AND for-syntax, the element's binding
flows into the form macro's field-spec `extra` slot (`(required vs-url)` — captured from
ElementDefinition.binding, which `element-definition` now parses), and `form-syntax`'s
`check-binding` rejects out-of-set literal codes at COMPILE time: `(Patient (gender "florp"))` is
a syntax error listing the valid codes (r6: 202 valuesets; unregistered urls fail open).
VS/CS resolution consults the DELEGATE-BASE packages up the chain, so IG towers get core-bound
expansions too (the removed viewdef tower rejected `(ViewDefinition (status "florp"))` at compile
time). At RUNTIME the same catalogue backs `conformance/validate.rkt`'s required-binding check
when no tx-service is supplied (offline expansions are exact → 'no is never a false positive). Runtime
terminology ($expand/$validate-code/$translate over ANY package tgz) remains `terminology/`.

**Examples must parse** (`tests/ig-examples-r4-test.rkt`): every `package/example/*.json` an IG
ships parses and round-trips (US Core 9.0.0, IPS 2.0.1: 274/274); for an IG tower, its own types
parse STRICTLY (the schema is the validator), everything else leniently to its declared type.

**Generated code is never hand-edited.** Every generated file carries a `DO NOT EDIT` banner;
`raco fhir check` (→ `codegen/check.rkt`) regenerates purely and byte-diffs vs disk. **Generated
code is held to reading standards too**: the banner stamps the TRUE provenance
(`hl7.fhir.r5.core#5.0.0`, an IG's own id and version for an IG tower), form macros emit one field-spec per line
(a schema table, not a 1500-char line), and operations.rkt embeds each OperationDefinition as
pretty sorted-key JSON in a multi-line string literal (readable AND byte-deterministic).
Generation must
stay deterministic: emit via `~s` on data, sort names, quote unbounded max as `'*`.
## StructureDefinition / profiling lang (`#lang fhir/sd`, `sd/`)
`(profile Name #:base Base (field min max) …)` reads `Base`'s full schema at **phase 1** (via
`model/introspect.rkt`'s `full-field-specs`, which reads the runtime registry — `sd/profile.rkt`
requires `fhir/r6/types` for-syntax to populate it), validates each override as a genuine *narrowing*
(loosening is a compile error), and synthesizes a form macro that validates the constrained schema
then **delegates** to the base macro (`build-fhir-form #:delegate`). `#:base` may be a base type or an
earlier profile → multi-level delegation (a compile-time `profile-table` carries each profile's
constrained schema for profile-of-profile). The built value is the base resource; the profile adds
only compile-time conformance. Reader is plain (profiles are definitions, not resource instances).
## Serialization details now handled (`serialize/`)
- **Primitive `_field` sibling**: id/extension serialize to a parallel `_field` object (list →
  `_field` array with `null` placeholders) and merge back on parse.
- **Precision-preserving decimal**: `decimal` is string-backed; `node->json-string` emits it as a raw
  number token via an internal extended-jsexpr (`raw-num`). `node->jsexpr` is the lossy structured
  view. Read via racket/json is number→string (value-kept; trailing zeros limited by racket/json —
  a decimal supplied as a JSON *string* is preserved exactly).
- **`lit` macro** (`primitives/literals.rkt`): standalone compile-time-checked literals, e.g.
  `(lit date "1974-12-25")`.

## Snapshot generation + SD index (`sd/sd-index.rkt`, `sd/snapshot.rkt`, `sd/element-index.rkt`)
`package-store.rkt` is how a package's conformance resources are read: once a machine, into
the cache directory (the archive is a gzipped tar, and inflating the R4 core package took 0.7 s
of every process that looked a definition up), then by position. `sd/sd-index` and fhir-tx's
terminology index are built on its `package-entries`; the root CLAUDE.md, "The Python client,
second pass", has the measurements and the two environment variables.
Moved here from `conformance/` in the package split: they read only the vendored R5 core package
(no FHIRPath), so they live with the StructureDefinition tooling and `fsh` can generate
snapshots without depending on the validator. `conformance/validate.rkt` (main `fhir` package)
and `fsh/compile.rkt` import them as `fhir/sd/snapshot` etc. The full description is in the main
repo's "Snapshot generation + validation" section.

## A definition as a tree of shapes (`sd/structure.rkt`)
`structure-of : StructureDefinition -> Structure` reads a type's or a profile's snapshot as what a
client builds from: shapes (the resource, its backbone elements, the datatypes it uses), each
field by its JSON key with cardinality, type, codes, fixed or pattern value, and its named
slices with a shape of their own and what each holds. Pure over the definition and the two
procedures it is given (a value set's codes, a canonical's definition). Two things are derived
from it: Python's pydantic classes (fhir-api's `structure` function, `FhirContext.model`) and
the language of a guide (`#lang fhir/ig <guide>`, fhir-validation's `ig/`; the root CLAUDE.md, "A
language derived from each implementation guide"). It lived in fhir-api until 2026-12-07.

## Operation entries (`kernel/operation-entry.rkt`)
The one struct a generated tower's `operations.rkt` produces. Lives in the foundation so the
towers depend only on fhir; `capability/runtime` (main package) re-exports it.

## Modules that keep what their build computed (`lang/kept.rkt`)
The rule the languages' `#lang` modules follow (the reader does the build's work and writes one
form; the module language quotes it and requires no parser or compiler at any phase; what the
build read is registered; what few ask for is made on first use), with the two forms they share
(`define-forced`, `define-reader-form`) and, as its `testing` submodule, what a language's test
needs to build a module and see what loading it declared. The root CLAUDE.md, "Modules that keep
what their build computed", has the history and the measurements.

## Parallelism (`parallel.rkt`)
`parallel-map` runs a NAMED function (module path + export) over items on every core, in order,
with worker `racket` processes fed one item at a time (work stealing) and a sequential path for one
worker. Processes, not places: Racket CS places share one heap and a collection stops every place,
so allocation-heavy work got SLOWER on places (the round-trip corpus: 36 s alone, 51 s on four
places); separate heaps give the real speedup (13.7 s). What crosses the pipe is written data, so
the design rule is: ship references, not data — the round-trip harness shards a core package by
worker (each streams the archive and keeps every k-th resource; 100 MB of JSON never crosses),
`run-dir` sends file paths, the codegen check sends target ids. `FHIR_WORKERS=1` keeps everything
in-process, and so does a program with no Racket executable to start workers on (a standalone build
of the tools, `build-tools.sh`).

## Expressions and the evaluation context (`expression.rkt`, `context.rkt`)
FHIR's Clinical Reasoning operations take one thing in common — a subject, parameters, the data,
where definitions are read — and hold their logic as Expressions (a language and a text, or a
reference to a Library). `context.rkt` is that setting as one value (a Context: subject,
parameters, data, content, variables, focus, and a memo an evaluator may keep what it works out
for THIS evaluation in). `expression.rkt` is the seam: a table of evaluators by language
(`languages`, `aliases` as data; `prepare-expression expr scope ctx` -> a Prepared;
`run-expression`, `expression-true?`, `expression-json`), each registered by its language's
package and loaded BY NAME in this module's own namespace the first time its language is asked
(`fhirpath/expression`, `cql/expression`: the foundation depends on neither).
`application/x-fhir-query` is evaluated here: a search of the Context's data, its `{{…}}` parts
FHIRPath asked through the seam itself. What is wrong with an expression is an
`exn:fail:expression` with a kind (no-language, not-installed, no-library, no-source,
no-definition, not-compiled, cannot-run). The root CLAUDE.md, "Ecosystem alignment: phases A and B".
Two things phase C added here: `data-source.rkt` `layered-data-source first then` (one source read
before another: a Bundle given with a call before the server's data; `read` the first that holds
the resource, the lists merged by type and id), and `operation.rkt` `parameters->inputs` takes a
parameter's value by which `value[x]` key is THERE (a `valueBoolean: false` used to arrive as the
whole parameter object, since the value was looked for by truth). And a data source may say it
answers a patient's resources of a type by the codes at an element (`data-source/coded`,
`data-source-coded`: every such resource and possibly more, or #f for "read the type"): the
store does, by its search index, and a CQL retrieve asks it.
