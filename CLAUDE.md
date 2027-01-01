# CLAUDE.md — working notes for this repo

FHIR as a framework for spec-driven development: FHIR's specs (profiles, value sets, invariants,
measures, maps) as Racket `#lang`s and the tools that check them, so a person or an LLM goes from a
requirement to a validated FHIR artifact with positioned feedback (language-oriented programming;
JSON only, no XML). Worked examples, and the spec-driven benchmark, live in the `fhir-examples` repo.

## The rule: everything is spec driven
The owner, 2026-12-13: "It's the core point of the library to have everything spec driven." And
before: "Is the spec being implemented by hand? I thought the IG packages should be downloaded and
used to generate the implementation?" This is the first thing to hold new work to.
- **What a published artifact states is GENERATED from it, never typed.** A FHIR package (core, a
  guide, the extensions package) carries StructureDefinitions, OperationDefinitions, extension
  definitions, profiles, CodeSystems and ValueSets, SearchParameters, CapabilityStatements. Each
  of those the code needs comes from a generated module (`raco fhir regen <target>`,
  `raco fhir check`; `fhir/codegen/guide.rkt` for a guide, `gen.rkt` for a release) or is read
  from the package at run time. A specification that is in no package is generated from what it
  does publish (CDS Hooks: the tables of its Markdown source).
- **Hand-written code is only what prose says** (the steps of an operation, a mapping a page
  describes), and it names the specification's things THROUGH the generated modules: an
  extension by its definition (`ext:<name>`), an operation by its generated definition, a
  parameter by its generated profile, a code by its code system's checked form
  (`(code:<system> "x")`: a code the system lacks does not compile), a profile by
  `profile:<id>`. No url, no code of a published code system, no element or parameter name of a
  published profile is a bare string in behaviour code.
- **Before building anything, look for the package.** Ask: is there an implementation guide or a
  core definition for this (a CapabilityStatement that states the server, a CodeSystem that lists
  the codes, an extension that already carries the idea)? `fhir-spec/` and `fhir-spec/inputs/`
  hold what is vendored; `raco fhir fetch` gets the rest. "The standard has no construct" is a
  claim to check against the extensions package first: twice it was wrong (`targetConstraint`,
  `cqf-library`/`cqf-expression`).
- **A coverage table has a row for everything generated** (`fhir/kernel/feature-table`: done, in
  part, carried, not), so what is not implemented is a list, and a newer package fails the table
  until a row says what is done with what is new.
- **A test fails when the rule is broken**: the generated tree is a fresh generation
  (`raco fhir check all`); the behaviour modules hold no published url or code as text
  (`fhir/tests/spec-driven-test.rkt`); what the code builds is valid against the guide's own
  profiles and reproduces its published examples.
- Where a guide's requirement exists as a CapabilityStatement, the server is held to THAT
  statement (its gaps are the report), not to a list of mine.

## Package map (the family)
Sixteen Racket packages in eight git repos, plus `fhir-examples` (examples and the benchmark). The foundation keeps
the `fhir` collection; each language is its own collection (`#lang cql`, `(require cql/compile)`).
Rule that makes directories movable: **cross-directory imports use collection paths** (`fhir/model/node`),
never `../model/node.rkt`. Dependency order (base first):

| package | repo / dir | contents | depends on |
|---|---|---|---|
| `fhir` | `oloveluck/fhir` → `fhir/` | foundation: `result/ contracts.rkt model/ primitives/ kernel/ lang-gen/ serialize/ foundation/ codegen/ sd/ r4/ r5/ r6/ spec-package.rkt package.rkt registry.rkt data-source.rkt operation.rkt diagnostic.rkt subcommands.rkt cli.rkt` (`raco fhir`), foundation `tests/` and `examples/` | base |
| `fhir-spec` | `oloveluck/fhir` → `fhir-spec/` | the vendored HL7 NPM packages (`*.tgz`) — data only, located via `fhir/spec-package` | base |
| `ucum` | `oloveluck/ucum` | UCUM units of measure: `#lang ucum`, the parser, exact conversion, names and suggestions (`(require ucum)`), `raco ucum` | fhir |
| `fhirpath` | `oloveluck/fhirpath` | the FHIRPath engine (`print.rkt`), `raco fhirpath` | fhir, ucum |
| `vcl` | `oloveluck/vcl` | `#lang vcl`, `raco vcl` | fhir |
| `fhir-tx` | `oloveluck/fhir` → `fhir-tx/` | `terminology/service.rkt` ($expand, $validate-code, $lookup, $translate over packages or resources; the tx-service handle for %terminologies), `terminology/operations.rkt` (the same as fhir/operation values), the tx-ecosystem suite, `tx-cli.rkt` (`raco fhir-tx`) | fhir, fhir-spec, fhirpath, vcl |
| `fhir-validation` | `oloveluck/fhir` → `fhir-validation/` | `conformance/validate.rkt`, the validation corpora and tests, `validate-cli.rkt` (`raco fhir-validate`); `ig/` — `#lang fhir/ig <guide>`, the language derived from an implementation guide (below) | fhir, fhir-spec, fhirpath, fhir-tx (fsh at run time, for a guide given as a folder) |
| `cql` | `oloveluck/cql` | `#lang cql` (CQL → ELM + interpreter) over any data model (a ModelInfo + a representation, both data; FHIR 4.0.1, QI-Core and US Core (compiled to ELM over FHIR through their mappings) and QDM (cqm-models JSON; `cql/cqm` computes measure documents' populations) shipped; models from logical StructureDefinitions), `raco cql` | fhir, fhirpath |
| `fml` | `oloveluck/fml` | `#lang fml` (FHIR Mapping Language), `raco fml` | fhir, fhir-tx (`translate`), fhirpath |
| `fsh` | `oloveluck/fsh` | `#lang fsh` (bidirectional), projects + packaging, `check.rkt`; `raco fsh`, `raco fsh check` | fhir, fhirpath, fhir-validation |
| `fhir-server` | `oloveluck/fhir` → `fhir-server/` | `capability/ http/ store/` (SQLite), IG-generated servers, `$evaluate-measure`, `server-cli.rkt` (`raco fhir-server`), server tests | fhir, fhir-spec, fhirpath, fhir-tx, fhir-validation, cql, db-lib |
| `fhir-lsp` | `oloveluck/fhir` → `fhir-lsp/` | the Language Server Protocol server for the six languages: `lsp/jsonrpc.rkt` (framing), `lsp/diagnostics.rkt` (fhir/diagnostic -> LSP), `lsp/languages.rkt` (the catalogue over `fhir/lang/support`), `lsp/server.rkt` (state, dispatch, loop; hover/definition/completion/symbols handed to the document's language support with its project), `lsp-cli.rkt` (`raco fhir-lsp`, `check`) | fhir (+ the languages' `support` modules at run time) |
| `fhir-mcp` | `oloveluck/fhir` → `fhir-mcp/` | the Model Context Protocol server over a WORKSPACE (below): `mcp/workspace.rkt` (the hub's contracted interface over `hub.rkt` — config, packages, data source, artifacts registered, results, stages — and a module per verb: `check.rkt`, `run.rkt`, `describe.rkt`, `apply.rkt`, `stage.rkt`), `mcp/verbs.rkt` (the nine tools), `learn/*.md` (`learn://` guides with the official references for the workspace, search and the languages that do not ship their own yet; a language's own guide comes from its repo, below; their examples compile in the test), `mcp/tools.rkt` (the Tool struct; operations loaded and applied to JSON; elements and definitions in the packages), `mcp/resources.rkt` (guides, packages, definitions, learn, results; prompts), `mcp/server.rkt` (dispatch, one JSON line per message), `mcp/init.rkt` (`raco fhir-mcp init`: workspace.yaml, data/, .mcp.json, CLAUDE.md), `mcp/search-index.rkt` (FHIR search over data that is files, through fhir-server's store, loaded on demand), `mcp/sql.rkt` (SQL over views and results, and over the workspace's store read-only), `mcp-cli.rkt` (`raco fhir-mcp [--workspace d]`, `init`, `guide`, `tools`, `call`), `mcp-main.rkt` + `mcp-daemon.rkt` (shell calls answered by a warm process) | fhir, fhir-lsp (+ the operations and languages at run time) |
| `fhir-api` | `oloveluck/fhir` → `fhir-api/` | the toolkit's functions for programs in other languages: `api/functions.rkt` (THE TABLE: each function's name, parameters and answer, as data), `api/session.rkt` (a process's projects and data), `api/server.rkt` (JSON-RPC 2.0, a message to a line), `api-cli.rkt` (`raco fhir-api [serve]`, `functions [--json]`, `call`); the Python client is `clients/python` (below) | fhir, fhir-mcp (+ the languages at run time) |
| `sql-on-fhir` | `oloveluck/sql-on-fhir` | `#lang sql-on-fhir`: a source language for views (`.sof`: a SQL dialect with FHIRPath, defined in its LANGUAGE.md, compiled to ViewDefinitions and back), the ViewDefinition model and operation definitions GENERATED from the IG package (`target.rkt`, `model/`), the view engine, `$sql-run`/`$sql-export` as operations; `raco sql-on-fhir` | fhir, fhirpath (fhir-spec to regenerate) |
| `fhir-examples` | `oloveluck/fhir-examples` | `examples/` (operations applied as procedures), `bench.rkt` (prose → FSH tasks from a published IG, scored), recorded runs; `raco spec-bench` | fhir, fhir-spec, fhir-validation, fsh, fml |

`fhir`, `fhir-tx`, `fhir-validation` and `fhir-server` all contribute to the `fhir` collection and must stay
module-disjoint (module paths like `fhir/conformance/validate` did not change when the packages split).
`fhir` does NOT depend on `fhir-spec`: `fhir/spec-package.rkt` locates the tarballs through the
collection search path (`spec-package-path`, `#:optional? #t` for callers that can degrade).
`fhir/package.rkt` (`read-package`, `#:exact-decimals?`, `#:select` by file name) is the one reader of
FHIR NPM packages (sd-index, codegen and the tx harness keep specialised streaming readers).
OMOP and the DuckDB analytics were removed on 2026-11-02 (git history has them). SQL on FHIR returned
as its own repo, `sql-on-fhir` (below).

**Editor support is a contract in the foundation** (`fhir/lang/support`, `fhir/lang/declared`):
a LangSupport (diagnose, project-files, entities, hover, definition, complete) that each language
provides from its own `<id>/support` module (`fsh/support`, `cql/support`, `fml/support`, `vcl/support`,
`fhirpath/support`), tested with the language. fhir-lsp loads a support by its collection name
(`language-support`), keeps running when a language is absent (one "not installed" diagnostic), and
knows no language internals; what an agent runs is the language's `<id>/workspace` (below): a change to a language and its editor support
live and test in one repo. `current-language-supports` lets a test or an embedder supply a support by
hand; `lang/declared.rkt` serves a language whose declarations a line regexp finds (CQL, FML).

**A workspace is the agent-facing contract** (`fhir/lang/workspace`, served by fhir-mcp): a directory
of files in the languages and FHIR JSON, configured by `workspace.yaml` (fhirVersion, canonical,
packages, data = a directory | a JSON file | a FHIR server's base url, CQL parameters as CQL
expressions, allowRemoteWrites). Each language provides `<id>/workspace` (a WsSupport: `artifacts`
— what its files define, as resources, with every problem; `run` — a file or ad-hoc text against the
data -> a RunResult of kind/columns/rows/summary; `explain` — one subject's answer, positioned in the
source); `sql-on-fhir` is the sixth (`*.view.json`). The hub registers every language's artifacts in
fhir/registry under `(workspace <lang>)` (`unregister-source!` forgets a changed file), so the
languages compose by canonical exactly as `#lang` modules do: CQL resolves a VCL value set, FSH
examples validate against FSH profiles, includes resolve across `.cql` files (FHIRHelpers 4.0.1 is
bundled in `cql/libraries/`), and workspace.yaml's `models` makes a CQL data model from the
workspace's FSH logical models (`using Clinic version '1.0'`; cql/CLAUDE.md "Any data model"). Nine verbs, whatever the number of languages: write (problems in the
same call), check, run (-> `result://rN`), query (fhirpath/cql/vcl/search/view, no file), explain,
describe (results paged and diffed, Type/id, canonicals, elements, operations), apply (any
operation), stage (validated, diffed against the data) and commit (a data directory, or a FHIR
server only when allowed; a stage with errors is refused). `fhir/rest-data-source` is a FHIR server
as a data source (paged searchsets, `patient` then `subject` learned per type, `rest-write!`); a
server that cannot answer a ValueSet or Library search is treated as holding none. Tool definitions:
~12 KB for the nine verbs, held under a ceiling by `tests/tool-budget-test.rkt` (the 25
per-operation and per-language tools they replaced were ~53 KB).

Seams (each a one-module move):
- `kernel/operation-entry.rkt` (fhir) holds the struct generated `operations.rkt` files need, so the
  towers don't depend on `capability/`; `capability/runtime` re-exports it.
- `fhirpath/print.rkt` — the store narrows search-param expressions with it.
- `sd/{sd-index,snapshot,element-index}.rkt` — pure SD machinery in the foundation, so `fsh` compiles
  without the validator. `sd-index` reads fhir-spec's core package when present (`current-sd-packages`).
- `fhirpath/tests/run-r5.rkt` `dynamic-require`s `fhir/terminology/service` (the %terminologies
  backend, in fhir-tx) and lowers its floor to 1041 when it is absent — fhir-tx depends on fhirpath
  (the `tx-service` handle lives there), so the TCK runner injects it at run time.
- `raco fsh check --capability` loads `fhir/store/ig-server` on demand (fsh does not depend on
  fhir-server) and says to install it when absent.
- codegen writes a tower to `(collection-path <collection> <out-root>)`: a `gen-target`'s `collection`
  is "fhir" for the core towers and an IG package's own collection otherwise — sql-on-fhir's
  `target.rkt` generates `sql-on-fhir/model` from HL7's published package (`#lang sql-on-fhir/model`,
  delegating to the R6 tower; banners name that package's own check command).

Each language repo carries its own `CLAUDE.md` with the architecture notes for that language, and
three documents for its users, one source each (all six languages: cql, fsh, fhirpath, vcl, fml,
sql-on-fhir; the implementation guide's guide is fsh's `ig-guide.md`; fhir-mcp's `learn/` keeps only `workspace.md` and `search.md`, and its test requires
every workspace language to provide its guide):
- `guide.md` — the language for agents: what it is, the official references, a cheat sheet and a
  worked example, how to run it (command line, module, workspace), common problems. Its
  `<id>/workspace` module provides it as `guide`; `fhir/lang/workspace`'s `workspace-guide` loads
  it and fhir-mcp serves it as `learn://<id>` (else the hub's own `learn/<id>.md`). The repo's
  `tests/guide-test.rkt` translates every example and checks the claims the text makes.
- `.claude/skills/<id>/SKILL.md` — the workflow WITHOUT MCP: the command-line loop, the module and
  Racket API, measures/operations; it points to `guide.md` rather than repeating it. Every command
  in it was run.
- `scribblings/<id>.scrbl` — the human manual and API reference; `tests/docs-test.rkt` renders it
  and fails on a broken reference to the package's own sections or bindings.
The family-wide skills (`fhir-authoring`, `fhir-cli`, `fhir-serving`, here) keep the cross-language
material and point to a language's own skill.

## Package setup
From `~/Projects` with the repos side by side (dependency order):
```sh
raco pkg install --link --auto fhir/fhir fhir/fhir-spec ucum fhirpath vcl fhir/fhir-tx fhir/fhir-validation cql fml fsh fhir/fhir-server fhir-examples
raco setup --check-pkg-deps --pkgs fhir fhir-spec ucum fhirpath vcl fhir-tx fhir-validation cql fml fsh fhir-server fhir-examples
```
This repo's root holds the family README/LICENSE and these notes; `fhir/`, `fhir-spec/`, `fhir-tx/`,
`fhir-validation/` and `fhir-server/` are its five packages. Commands: `raco fhir` (foundation),
`raco fhir-tx`, `raco fhir-validate`, `raco fhir-server`, and per language `raco fhirpath|cql|fsh|vcl|fml`.

**Standalone tools** (`build-tools.sh`): the fifteen command-line tools as executables that run without
Racket — the READMEs lead with them, Racket and `#lang` come second. Each is `raco exe` of a one-line
launcher that requires the tool's raco command module BY COLLECTION (a file path to `cli.rkt` would
make `raco exe` see a module both as a library and as a path), with `++lib` for every module the tool
loads by name at run time (the FHIR towers, the languages' `<id>/support`, the operation modules,
optional features — the table in the script; a tool that adds a `dynamic-require` must add it there),
then one `raco distribute` into `dist/{bin,lib}`, and fhir-spec's packages into
`dist/share/fhir-packages`. Since 2026-12-11 the modules are NOT embedded in the executables: they are
compiled files in one directory the tools share (`--collects-dest`; "Standalone tools that start as
the installed ones do", near the end), finished by `fhir/standalone`. Three things make the
executables work: `fhir/spec-package` also searches
`FHIR_PACKAGE_PATH` and `<exe>/../share/fhir-packages` (no collections in a standalone build);
`fhir/parallel` runs sequentially when there is no Racket executable to start workers on; and no
module may declare a runtime path to a directory it does not read at run time (the build copies what
runtime paths name — sql-on-fhir's `fetch` destination was one). Out of the executables by nature:
the conformance runners, the generators, and anything that loads a user's `.rkt` file.

## Diagnostics: machine-readable feedback (`fhir/diagnostic`)
Every language reports errors as one value, `(diagnostic lang phase severity message loc)` with
1-based line/column, the character position and span, and the source file. It renders three ways:
`file:line:col: fsh parse error: …` plus the source line and a caret; JSON; and a FHIR
OperationOutcome with the standard `operationoutcome-issue-line`/`-col`/`-source` extensions.
- Lexers keep brag tokens but fill their positions (`lexer-srcloc` + `positioned`). Text no rule
  matches is a positioned `lex` diagnostic.
- `exn->diagnostic` turns a parser's exception into one: brag's message becomes words ("unexpected
  caret sequence `^short`"). When the failure sits on the LAST token, a probe re-parses with a copy
  of that token appended; if the error moves past it, the input ran out ("the entity ends after
  `=`"), otherwise the token itself is unexpected.
- Carriers: FSH and FHIRPath raise `exn:fail:diagnostic` (a subtype of `exn:fail`, with
  `prop:exn:srclocs`); CQL puts it in `cql-error-diagnostic`, FML in `fml-error-diagnostic`; VCL attaches it to its
  `invalid-encoding` payload (`attached-diagnostic`). CQL definitions remember where they start
  (`attach-loc!`), so translation errors point at the enclosing `define` and name it.
- CLIs (`raco fsh|cql|vcl|fml|fhirpath`, `raco fhir-validate`) take `--format text|json|outcome`.
  Text goes to stderr; json/outcome go to stdout; exit 1 on an error. `-h`/`--help` (on any
  `raco fhir` subcommand too) prints usage to stdout, exit 0; a usage error, unknown option or
  unreadable input file is one line on stderr, exit 2 (never a stack trace). A leading `#lang` line is
  blanked, not removed, so line numbers stay true. FSH parses per file (positions name the file),
  reports every file's errors, and positions compile errors at the failing entity's header.
  `validate` reports malformed JSON where reading stopped.
- The published-package oracle (every example HL7 published validates) caught a validator false
  positive: a value/pattern discriminator whose path ends at a repeating element (`category.coding`)
  was compared against the list, not its members. `json-at` fans out at the path's end now.
- Servers generated from a package resolve its `dependencies` from fhir-spec (validation context
  and search catalog: IG, dependencies, core).
- The FSH -> package -> server loop found its last gaps on both sides (250 -> 283/283). Snapshot
  generation (`sd/snapshot.rkt`) merged an element INSIDE a slice (`component:a.code`, same path as
  `component.code`) into the unsliced element: it is now matched by id, built from the unsliced
  definition, placed under its slice (skipped ancestors and slices created first), and the datatype
  expansion walks ids — snapshot conformance card 143/148 -> 476/478 (108 more elements now exist
  to compare). FSH: see the fsh repo's CLAUDE.md (required values built recursively, `System#code` on
  a `code`, `valueX` on a choice narrowed to X, named-slice positions).
- Errors accumulate. CQL: `compile-library/errors` translates every statement, records each failing
  definition once (positioned at its `define`), and a reference to a failed definition does not
  report again; `raco cql` lists them all. FSH: each rule remembers its position (the token after
  its `*`); `compile-doc/diagnostics` adds rule-level checks (an element path whose first step is not
  an element of the base type: "`nmae` is not an element of Patient", at the rule), and the entity
  still compiles. The check is gated by zero diagnostics on IPS, mCODE and the golden corpus.

## The spec-author's loop (`fsh/check.rkt`, `raco fsh check`; fhir-examples's `bench.rkt`)
`check-fsh-project dir [#:capability id]` runs everything this repo knows about one FSH project and
reports it as `fhir/diagnostic`s positioned in the FSH: compile + rule-level diagnostics
(fsh/project), every `#example` instance validated against its base type and claimed profiles (the
project's own artifacts packed as a package ahead of its dependencies and core — the context the
compiler used, `project-sd-packages`), and with a CapabilityStatement the generated server's unmet
requirements (SHALL = error). A validation issue (`Observation.component.value[x]`) is traced to the
instance rule that wrote that element (`trace-rule`: the type root dropped, brackets and choice
suffixes normalised, the longest leading run of steps wins; a datatype-rooted path matches anywhere)
and names the profile rule that constrains it. It lives in fsh (`fsh/check`), which depends on
fhir-validation. mCODE checks clean (179 examples, 0 diagnostics, 0 unmet for its sender CS);
fsh's `tests/check-r4-test.rkt` pins three planted mistakes to their lines.
It exposed a validator recall gap: an entry matching exactly ONE slice (pins decidable) is held to
the slice's own children — cardinality, fixed/pattern, required bindings — recursion stays with the
unsliced walk. A choice variant the slice does not allow (`valueString` in a slice whose
`value[x] only Quantity`) is an error. Found writing fsh's guide (2026-11-09): it went unreported
whenever ANOTHER slice of the element pinned nothing at the discriminator, because one undecidable
slice switched off every slice's member checks. Now only a slice whose constraint there we cannot
read does (`slice-unconstrained?`: a slice with no fixed/pattern value, required or extensible
binding or type profile at or below its discriminator paths claims no entry). Gates unchanged: fp=0,
0 over-reported, IG validation 260 clean, published mCODE 283/283.
`raco spec-bench` (the fhir-examples repo) turns a published IG into prose -> FSH tasks (one leaf profile and its examples
removed; the prompt gives the IG's words about it and names every element it constrains, never the
constraint values) and scores a candidate four ways: `check` errors; facet fidelity against the
published differential; the published examples accepted by the candidate's profile; the candidate's
examples valid under the published profile. `run --model '<cmd>' --rounds n --timeout s` asks any
shell command (prompt and answer through files; past the timeout its process group is killed) and
feeds `check`'s diagnostics back between rounds. Baselines: the IG's own FSH (34/34, 20/20 and 8/8
facets on the three recorded tasks; it was 28/34, 14/20, 5/8 when they were recorded) and empty (0).
Results: that repo's TESTING.md and `results/`.

## Operations as procedures (`fhir/operation`, `fhir/data-source`)
A FHIR operation is an OperationDefinition plus an implementation, with nothing about HTTP: a
procedure whose keyword arguments are the definition's parameters. Three ideas carry the API:
```racket
(apply-operation "StructureMap/$transform" qr #:srcMap fml)    ; apply by reference
(define transform (operation "StructureMap/$transform"))       ; a reference resolves to a procedure
(~> qr (transform #:srcMap fml) (ensure-valid) ($snapshot))    ; thread a value through operations
```
Applying is `(op [subject [parameters]] #:name value …)`: the subject is the resource the operation
applies to (what `~>` threads), a Parameters resource carries inputs known only at run time, and a
list value gives several values. A reference is the canonical (a `|version` is ignored), the
OperationDefinition, `"$code"`, or `"Type/$code"` when a code is ambiguous. Inputs are checked against
the definition (an unknown keyword is an error listing the parameters it takes; cardinality); strings
for integer/decimal/boolean parameters are converted (HTTP query values). The result is the `return`
resource, or a Parameters of the outputs; a failure raises `exn:fail:operation` with an
OperationOutcome (`apply-operation/outcome` returns it). `invoke op subject inputs` is the host form
(the server's request Parameters as an inputs hash).
Implementing one: `(make-operation od run #:subject name)` — `run : inputs subject -> result`;
`subject` names the input the subject fills (`resource` for $validate, `content` for $transform), or
is #f when the operation applies to the subject itself (instance level: a ValueSet into $expand);
`register-operation!` makes it resolvable (each implementing module registers when it loads).
Context comes from parameters: `current-data-source` — FHIR data as a value: in memory / Bundles
(`resources->data-source`), a directory (`directory->data-source`), or the store (fhir-server's
`store->data-source`, which also does real FHIR search) — and `current-sd-packages` (profiles,
value sets). Implemented, each by the package that does the work, under the core OD canonicals:
`$snapshot` (fhir, `fhir/sd/operations`), `$validate` and `ensure-valid` (fhir-validation,
`fhir/conformance/operations`), `$expand`, `ValueSet/$validate-code`, `$lookup`, `$translate`
(fhir-tx, `fhir/terminology/operations`; the service's `tx-*` functions answer FHIR JSON,
FHIRPath's `%terminologies` closures wrap it), `$transform` (fml, `fml/operations`: runs FML given as
`#:srcMap`), `$evaluate-measure` (cql, `cql/measure`: over any data source; the R4 OD, which returns a
MeasureReport). fhir-server serves every registered operation its IG's ODs name, at every level they
declare (operations on Resource on every served type), with the store as data source; US Core
`$docref` is built there from the IG's own OD (it needs the store's search).
`fhir-examples/examples/pipeline.rkt` maps a QuestionnaireResponse to a Patient with FML,
validates it and checks its gender against the core value set — by reference, no server.
**A StructureMap is a value the same way** (fml/registry): `(structure-map "http://…/StructureMap/x")`
resolves by canonical (maps registered in the process, `current-data-source`, the packages — `sd-index`
indexes StructureMap and ConceptMap too) into a typed procedure from its source structure to its
target (`smap-source`/`smap-target`; `compose-maps` checks the types); `$transform` takes `source`
(a canonical) and `sourceMap` (a resource) as well as `srcMap`. `raco fml check` is the
spec-author's loop for maps (findings positioned in the FML; examples transformed and validated),
and a project of FSH structures runs it on its `.map` files under `raco fsh check` — the worked
project is `fhir-examples/examples/intake-maps` (a logical model, a profile, the map between them, an
instance; packed as one package; the map applied by canonical from it).
**The module system is the FHIR registry** (`fhir/registry`): a `#lang fsh` module registers its
profiles, value sets and code systems when instantiated, `#lang vcl` its value set, `#lang fml` its
StructureMap (`register-resources!` with the module as source; a canonical defined differently by two
modules is an error naming both). Every resolver looks there between the data source and the packages
— `sd/operations` `resolve-structure-definition` (`#:profile`), the profiles a resource claims in
`meta.profile` (fhir-validation), `sd/logical` (FML's `uses`), the terminology resolver (fhir-tx),
`resolve-structure-map` (fml) — so requiring a module is enough for what it defines to be found;
`current-data-source` is for DATA. A `#lang cql` module registers its Library (`cql/library`:
name, version, the source as text/cql content, url `<base>/Library/<name>`), and measure
evaluation's library and include lookups see registered libraries after the data source's.
`.fhir6` instances are data, not conformance resources, and are not registered.
**An inline capability operation is an operation value too** (`declared-operation`, capability/
operations.rkt): `(operation $screen … #:handler h)` in `#lang fhir/capability` defines `$screen` as a
fhir/operation value — the same handler with an in-process request, a typed result returned as JSON,
registered by its canonical (`urn:fhir-capability:operation:screen`) and provided — so a pipeline is
declared once, served and applied in-process (fhir-examples/screening/app.rkt's `$screen`).
**Over HTTP, the CapabilityStatement follows from what is served** (fhir-server's
`capability/operations.rkt`): `(serve-operations (list $validate $expand) #:port 8080)` serves just
operations, `(operations-app ops)` is that app; in `#lang fhir/capability`, `(operation "ValueSet/$expand")`
(a reference) or `(operation $validate)` (a value in scope) exposes an existing operation beside the
declared resources and inline `(operation $ping #:system … #:handler h)` declarations. All share one
adapter, `operation->entries` (ig-server uses it too): routes at every level and type the definition
declares, the request Parameters as inputs, the stored resource as the instance-level subject (the
app's repository through `current-app`, or `#:read`), `#:around` for context. Each served operation's
CapabilityStatement entry (`operation->rc`) carries its own canonical, and derive-capability-statement
advertises every routed operation: one on Resource under each declared type (at rest.operation when
there are none — FHIR has no `Resource` rest.resource), one on an undeclared type under a
rest.resource entry of its own. Dispatch falls back to an operation's `Resource` route for any type.
`examples/operations-server.rkt`; `tests/operations-http-test.rkt` (both paths, through the router).

## The terminology server (fhir-tx)
The service is a resolver (`(url [version]) -> resource | #f`) over per-package indexes (`index-of`,
one lazy table per .tgz, shared) with a per-CodeSystem concept index (`cs-index`: code -> concept,
parent, children, weakly cached on the resource) and an expansion cache per resolver. The sources
are `terminology/index.rkt` (the package and resource indexes, versioned resolution, the concept
tree's questions, the Member of an expansion with its accessors) — pure jsexpr, tested without the
tower or VCL; `service.rkt` is the operations over them. `$expand`
follows `compose.include.valueSet` (intersection; a system include narrowed by it), a pre-expanded
ValueSet (expansion, no compose), every FHIR filter operator including `generalizes` and
`descendent-leaf`, `useSupplement` designations/properties, and the server-level version policy.
Operations: `$expand`, ValueSet and CodeSystem `$validate-code`, `$lookup`, `$subsumes`,
`$find-matches` (properties, exact or substring), `$translate`, `$closure` (tables in the process),
`terminology-operations` lists them; `current-terminology-capabilities` derives a
TerminologyCapabilities from the packages' CodeSystems. The operations' data-source resolver asks a
searching data source (the store) for the url instead of scanning. `raco fhir-tx serve` puts it all
over HTTP through fhir-server's operations app, which now answers `GET /metadata?mode=terminology`
(an `app`'s `metadata` hash) and routes a batch Bundle entry by entry when the app has no
transaction processor. FHIRPath's `expand()` takes a Parameters, `validateVS()`/`translate()` a
Coding or CodeableConcept and a system. CI runs the service, operations and router tests and
`raco fhir-tx tck` on every push. The includes-by-value-set and pre-expanded fixes took the suite
from 463 to 473/553 (floor 473).

## How-to-use docs
User-facing usage/how-to lives in `.claude/skills/` — `fhir-authoring` (write/run the langs, `raco fsh
check`), `fhir-cli` (`raco fhir`, `raco fhir-validate`), `fhir-serving` (`raco fhir-server`: store + HTTP).
This file is the architecture reference; keep the how-to in the skills.

### Docs written for a person (2026-11-13)
Three kinds of document, each with one job:
- **README** (each repository): under about forty lines. What it is, in two plain sentences that name
  the standard and say what you get; one short example with its real output; how to install (the
  language repositories point to this repository's README, which has the build); links to the docs
  site, to `guide.md`/the skill for agents and to `TESTING.md`. Nothing else: detail lives on the site.
- **The docs site** (`scribblings/<id>.scrbl`, `docs/index.scrbl`; published from `main` by each
  repository's `docs.yml`), read by someone who has not used the tool. In this order:
  1. *What it is*: the problem in plain words, the standard and who uses it, what this package does.
     No test counts, no module names, no "as the reference implementation does" asides.
  2. *What you can do with it*: a short list of tasks.
  3. *A first example*: install, write, run; a sentence at each step saying what it is and what the
     output means; one mistake and the message it gets.
  4. *Guides by task*, in the order a newcomer needs them: one idea to a paragraph, an example
     before the rule, tables only for look-up material.
  5. *Words used here*: every term of art (ELM, profile, canonical, value set …), one line each.
  6. *Limits*: what it does not do, plainly.
  7. *How it is tested*: the conformance numbers, briefly, pointing to `TESTING.md`.
  8. *Reference*: the API, last.
  Sentences are short and active and say "you"; a term is explained where it first appears; why
  comes before how.
- **`guide.md`** and the skills stay as they are: written for an agent, dense on purpose.
Two things keep a page true to what a terminal shows. Each manual shadows `tt` with a literal
element (Scribble's own turns `--pack` into an en dash and `'x'` into curly quotes), and each
`docs.yml` builds with `++style <docs|scribblings>/manual.css`: a command's output is shown as
printed, however wide, and scrolls inside the text column (one small stylesheet, the same file in
every repository).
Accuracy is not negotiable in any of them: every command shown was run, every output is real,
nothing is promised that the code does not do; `tests/docs-test.rkt` renders each manual and
`fhir-mcp/tests/docs-commands-test.rkt` runs every command the documents name.

### Docs brought up to the benchmarks (2026-11-22)
The README and the docs front page name FOUR ideas (languages not JSON; one workspace; the data as
tables an agent defines over the store; checked and traced) and give the current measurements with
how each was reached and which rounds they are from (MedAgentBench 300 of 300 at 6k tokens;
FHIR-AgentBench 147 of the 150 development questions at 10k, 402 of 409 over the whole test split
three times; REST and workspace-from-a-shell beside them). fhir-mcp's manual gained three
sections, each from commands run in a scratch workspace: "Data the agent has not seen" (the
census, `find`, a patient's summary), "Tables over the data" (two views and a `.sql` join) and
"Saying only what changes" (rules laid over a stored resource). The `fhir` skill's table names
`raco fhir guide tables` and `raco fhir guide data`. fhir-examples' manual has a section on the
agent benchmarks (its `fab/gate` verdict as printed) and its TESTING.md the latest runs.

### What a controlled comparison said (2026-11-22)
fhir-examples' `value-experiment/` (protocol written before the run): under one harness, with
the data alone, on 150 FHIR-AgentBench questions neither had been run on, fhir-mcp's reading
tools (query, describe, the card) and a plain REST server with Python are LEVEL — 125 and 126
right, 25.5k and 29.9k input tokens, the difference −0.7 points (−4.0 to +2.7). The README and
the docs front page say so under their measurements. What is measured for the languages is
tokens when writing (half for a profile, a twentieth for an edit), not correctness; the tables
arm's 148 of those 150 is not separated from the training examples it is given.
The same directory's experiment S tests the owner's thesis (the spec, not the narrative, as the
source of truth): four published quality measures implemented by independent agents from the
steward's English narrative or from its CQL, held to the authors' test cases — right 93.0% and
98.4% (+5.4 points, interval +2.1 to +9.3), implementers agreeing on 88% and 96% of cases, the
CQL executed 99.3%. The protocol's bar is met, narrowly; four measures, one model.
Experiment D tests "the operation's definition makes the implementation": three calculator
operations built as servers by independent agents, declared in `#lang fhir/capability` or by
hand in Python, through a build and three changes to the OperationDefinition, held to 752
requests an agent that had not seen the toolkit wrote. By hand: every request right in all 15
lineages. Declared: 94.0% (−6.0 points, −8.1 to −4.1) at 2.46 times the input tokens. No
advantage for the declared route; the run found two defects in it, fixed here afterwards:
- **A POSTed operation input is held to the type its key names** (fhir-server
  `capability/runtime.rkt` `key-problems`, `accepted-keys`, `inputs-as-text?`; `http/router.rkt`
  sets it for a GET). The runtime read a POSTed Parameters as it reads a query's text, so
  `"valueString": "1.2"` for a declared decimal (or a code, a date) was converted and answered
  200 — every declared server's only misses. Now a 400 naming the key to send (`parameter 'w' is
  declared decimal but given as valueString: send it as valueDecimal`), also for a `valueDecimal`
  where a Quantity is declared; number kinds stay interchangeable; a query's text is converted
  as before; for operations an app declares inline (a registered operation's inputs are the
  package's, as its outputs are). fhir-mcp's `apply` sends each input under the key of the type
  the server's `GET /OperationDefinition/<code>` declares (`mcp/apply.rkt` `declared-types`,
  `parameter-of`: a shell's `weight=80` as `valueDecimal`, `sex=female` as `valueCode`).
- **A handler reads the parts of an input with `field` and `fields`** (runtime.rkt; in scope in
  a capability module): `(field q 'value)` a Quantity's number, `(field q 'code)` its unit,
  `(fields concept 'coding)` every coding. The guide said how to answer a Quantity and not how
  to read one; implementers printed the node and parsed it with regular expressions (one
  session: 548k tokens against 46k by hand). The guide has "An input with a unit", run by
  `tests/capability-guide-test.rkt`.
With both fixed the same 120 servers are right on every request, level with the hand-built ones
(reported apart in fhir-examples' RESULTS.md, as after the fact).

Experiments B and C (2026-11-30; fhir-examples' RESULTS.md, "B and C together") are the two
the protocol called what a claim should rest on: truth by construction, tasks by an agent that
has not seen the toolkit, each route tuned by an agent on its side, a sealed set, three passes.
Writing clinic notes into a store under rules with traps: the language route (query, stage FSH,
commit, the profile enforced) right in 99.2% of sessions, FHIR JSON over REST on a server that
validates the same profile 99.6%, a server that checks nothing 99.6%; the language route at 1.49
times the input tokens; not one write refused in 720 sessions. Computing an answer for every
patient of a population: CQL, SQL over views and Python each right on every one of 5,406
answers; tokens a task 4.6k, 4.3k and 3.6k. By the protocol's own definition the languages do
not add significant value for an agent of this model at this difficulty, and both experiments
are at the ceiling, so they cannot say more. The same tasks on a larger model: every arm right
everywhere. On a smaller one: the languages ahead by 2.1 and 2.8 points (intervals above zero,
below the protocol's five), the general route's misses being the hand-off (a long JSON body
that did not parse; answers computed rightly and never handed in) and no write refused for any
model in 1,680 sessions. With M (level) and D (worse, then level) that is
four comparisons of the ROUTE and no win; the win is S, the executable specification against
prose. The docs front page says so. What every arm's tuner built, in its own route's terms,
was the rules applied once in a library and a short prompt over it.

Two more of the programme (2026-11-30; fhir-examples' RESULTS.md, "S2" and "A1's untangling").
**S2** repeats S on profiles: six US Core profiles implemented as validators by independent
agents from the guide's page (its words, up to the formal views) or from the profile as FSH
(fsh's decompiler, held to the published differential), truth HL7's validator's. On the cases
stated before the run, no difference (97.0% and 97.4%): those cases are single changes that
know nothing of the profile, and nearly all turn on FHIR itself. On a second set stated before
it was made (every single change to the held-out examples, sorted by HL7's validator against
the profile and against the type alone), the 80 cases the profile decides: narrative 89.0%,
FSH 96.8% (+7.8 points, +3.5 to +13.0), the JSON definition 92.2%; level everywhere else. Two
kinds of artifact now, one direction: the specification against prose, not one syntax against
another. **A1** separates what M left confounded on FHIR-AgentBench's 150 held-out questions:
REST and Python unprepared 126 right, prepared with the training split 144; the tables with
their schema alone 133, as tuned 148. The training material is ten to twelve points on either
route; the route is three to five (under the protocol's bar), and a quarter of the tokens
unprepared. Given the same material the general route's tuner built the benchmark's tables in
Python over the FHIR server. The docs front page says both.

## Conventions
- Contracts on module boundaries (`contract-out`); `match` over multi-branch `cond`.
- Every module has a `module+ test` with living examples; `raco test` runs them.
- Prefab `field-spec`/`choice-group` embed in generated form macros (read back without the defn).
- **Leaf helpers live in `model/leaf.rkt`** (`pv`/`listify`/`node-str`) — never re-define them in a
  consumer. The fhirpath-flavored collapse (`item->system`-based `leaf->string`) stays with its
  users (capability/runtime, http/router) since model/ must not depend on fhirpath/.
- `now()`/`today()`/`timeOfDay()` read ONE clock (local + real utc offset); temporal tz
  normalization applies only when BOTH operands carry a time, and minute shifts carry the day
  through the calendar (`fhirpath/temporal-ops.rkt` — both were real, test-caught bugs).

- **Parallelism is worker processes, not places or threads** (`fhir/parallel`): `parallel-map`
  over a named function, items dealt as workers finish, results in order; ship paths and shard
  numbers, not data. Racket CS places share a heap (a GC stops them all) and made the round-trip
  corpus slower; processes made it 2.4x faster on four cores. `FHIR_WORKERS=1` is the sequential
  switch. Used by `raco fhir roundtrip-tck` and `raco fhir check`.

## Design style — HTDP + beautiful Racket
This codebase is written in the **How to Design Programs** idiom; keep new code in the same style:
- **Data definitions first.** Before the code, state the data as an itemized comment ("An ELM-Expr is one
  of: literal | nary | … / A CqlValue is one of: …", see `cql/value.rkt`, `cql/interp.rkt`). Each variant
  gets a prefab struct.
- **Functions follow the recipe.** Signature + one-line purpose above every function
  (`;; f : A B -> C   purpose`); examples/tests live in `module+ test`. Prefer many small, named,
  individually-testable functions over one big branch.
- **Structural recursion from the data.** A function over a data definition is a `match` with one clause
  per variant, recurring on sub-parts — e.g. `eval-elm`/`compile` are the templates for ELM/CQL ASTs.
- **Represent the catalogue as data.** When a set grows large (operators, field specs), make it a
  table/registry keyed for O(1) dispatch rather than an ever-growing `case` — the CQL operator registry
  (`def-op!`/`apply-op`) and `fhirpath/functions.rkt`'s `fn` registry are the models. This is both more
  HTDP (the set is data you can count/document/test) and more performant.
- **Beautiful-Racket touches:** immutable prefab values, `match`, contracts at boundaries, reuse existing
  primitives (don't reimplement decimal/temporal/UCUM — thread through `fhirpath/`), and fail-open where
  a result is genuinely undecidable. Guard performance with the relevant bench/coverage harness.
- When adding a language feature, add its **data variant + emitter clause + interpreter clause together**
  (one schema, two directions) and a `module+ test`; then re-run the conformance harness and ratchet the
  floor — never regress.

## Verify
```sh
raco test -p fhir fhir-spec ucum fhirpath vcl fhir-tx fhir-validation cql fml fsh fhir-server fhir-examples
racket fhir/examples/patient.fhir6       # prints FHIR JSON
racket fhir/examples/demo.cql            # #lang cql — prints ELM JSON
raco fhir check all                      # determinism guard (r6 r4 r5)
raco fhirpath --tck r5                   # FHIRPath conformance (or r4); raco ucum --tck
raco cql --tck                           # CQL expression conformance; raco fml --tck
raco fhir roundtrip-tck r5               # parse+serialize round-trip the whole R5 corpus (or r4)
raco fhir-tx tck                        # the terminology suite
raco fsh check ../fsh/tests/vendor/mcode-4.0.0 --capability mcode-sender-patients-in-group   # exit 0
```

## Round-trip conformance corpus (`tests/example-roundtrip-r{4,5}.rkt`, `tests/example-harness.rkt`)
A broad serializer/type-tower test: `roundtrip-result` parses a resource leniently (`from-json
#:lenient?`), serializes (`node->jsexpr`), re-parses, and requires the serializer be **idempotent**
(stable + re-parseable). `run-dir` drives the vendored HL7 `fhir-test-cases` examples
(`tests/vendor/fhir-examples/r{4,5}/`); `run-package` streams every resource in a core `.tgz`. Current:
**R5 77 examples + 2968 package, R4 72 + 4581 — all round-trip** (unknown resource types, e.g. a
resource renamed across versions, are skipped via `type-registered?`). R4 and R5 run in separate
processes so the towers don't double-register. This drove a `from-json` robustness fix: a nested value
whose JSON shape isn't an object (an R4-style string where R5 expects a complex type) now returns `err`
(dropped under lenient) instead of throwing — lenient parsing never crashes.

## Capability / operation lang (`#lang fhir/capability`, fhir-server's `capability/`)
Declare-and-derive: a module DECLARES what a FHIR app supports and the lang DERIVES the
CapabilityStatement (the `/metadata` artifact) + one OperationDefinition per operation, so metadata
reflects exactly the installed capabilities and can't drift (fhir4s's key idea). Top forms —
`(server #:mode …)`, `(resource Type #:interactions (…) #:search-params ([n type]…) #:repository r)`,
`(operation $code #:on Type|#:system #:in ([n type min max]…) #:out (…) #:handler h)` — are
**partitioned from plain Racket code** (handler `define`s / `require`s) by a custom `#%module-begin`
(`capability/module-begin.rkt`) and validated at **phase 1** against the R6 registry
(`type-registered?`, interaction/search-param code sets in `capability/interaction-codes.rkt`,
param types). The emitted body puts pass-through forms first, then the derived nodes + the assembled
`app`, in one module body so declaration→handler forward refs resolve (handlers must not depend on
`app`). `capability/derive.rkt` builds each node via jsexpr→`from-json` (`op-code->canonical` is the
`rest…operation.definition` ⇄ `OperationDefinition.url` join key). `capability/runtime.rkt` is the
in-process app: `repository`/`operation-handler`/`app`/`request` structs (struct-of-closures like
`tx-service`), `dispatch` (routes an interaction or `$op` over typed nodes; undeclared → an
`OperationOutcome`; validates operation inputs against the derived OperationDefinition via `navigate`),
and OperationOutcome/Bundle constructors. A `request` is plain data, so the `http/` layer (below) serves
it with no changes here. Runs like other langs (`racket examples/patient-app.rkt` prints /metadata).
Phase note: `module-begin.rkt` requires `fhir/r6/types` for-syntax (registry) and the runtime bindings
at phase 0; `declare.rkt` requires the emitted `rc-*`/`operation-entry` constructors **for-template**
so they resolve at the user module's phase 0.

`#:repository` is now **optional**: a resource declared without one gets `make-default-repository`
(`capability/runtime.rkt`) — a generic in-memory store implementing exactly the declared interactions,
with **search** that evaluates each declared search-param's FHIRPath expression against stored
resources. A search-param is `[name type]` or `[name type "FHIRPath"]` (the expression drives search,
not the CapabilityStatement, which advertises only name/type). Search-params flow as `(list name type
expr)` triples through declare→derive→runtime.

## HTTP layer (fhir-server's `http/`, `raco fhir-server serve`)
A small from-scratch HTTP/1.1 server over `racket/tcp` (web-server-lib isn't in this minimal Racket) that
serves a capability `app`. `http/router.rkt` is a **pure** function `handle : app method path query body →
(values status jsexpr)` mapping the FHIR REST grammar onto `capability/runtime`'s `dispatch`:
`GET /metadata`→CapabilityStatement; `GET/POST /{Type}` → search/create; `GET/PUT/DELETE /{Type}/{id}`;
`GET /{Type}/{id}/_history/{vid}`→vread; `GET|POST /${op}`, `/{Type}/${op}`, `/{Type}/{id}/${op}`→invoke
(GET query → a Parameters input, POST → the body). It maps the returned node to a status (OperationOutcome
`issue.code`→404/400/500, create→201). `http/server.rkt` `serve-app : app #:port → shutdown-thunk` parses
request line + headers + Content-Length body, one request per connection (Connection: close), each on its
own thread. `raco fhir-server serve <app.rkt> [port]` dynamic-requires the module's `app` and serves it.
`tests/http-test.rkt` starts the example server and drives it over a real socket. Because the capability
lang is R6, served resources/search evaluate against the R6 tower.

## Snapshot generation + validation (`fhir/sd/`, fhir-validation's `conformance/`)
`sd/sd-index.rkt` (`resolve-sd-raw`, moved from `fsh/`) resolves base/profile SDs from the R5
core package. `sd/snapshot.rkt` (`generate-snapshot`) is a reduced-ProfileUtilities merge:
re-root the base snapshot, element-by-path merge (diff overrides; `constraint` **accumulates**),
`ensureBase`, and named-slice re-rooting (a slice inherits the base element at its path). Deferred:
reslicing, discriminator inference, choice-`[x]` slice expansion, contentReference. `sd/element-index.rkt`
turns a snapshot into `child-elements`/`slices-of`/`by-id` lookups + `type-index` (the datatype jump,
cached; `opaque-type?` guards Resource/Element/…). `conformance/validate.rkt` validates a **raw jsexpr**
resource (lenient parsing would hide unknown elements — the typed node is used only for invariants)
against its base type + `meta.profile` + supplied profiles (snapshots generated on demand): a
`walk` recursion applying pure rules — cardinality, unknown-element (lenient on choice
variants), primitive format (reuses `primitives/` ctors), fixed[x]=/pattern[x]⊆, required binding (via a
`tx-service`; only fires when the VS demonstrably expands offline), value/pattern-discriminator
slice `min` (multi-discriminator and `$this` supported; the pinned value is fixed[x]/pattern[x] on
the slice's `<slice-id>.<disc-path>` element; any non-value/pattern discriminator or unresolvable
pin → fail-open — this was a silent stub until the quality loop made it real and test-pinned); plus
FHIRPath invariants (`#:invariants?`, **on by default** since 2026-11-05). The cardinal rule is
**fail-open — never report on anything undecidable** (unresolvable type/profile/VS, unparseable
expression). Each constraint runs at its element with `%resource`/`%rootResource` = the resource and
`%context` = the focus (without that binding `%resource.type` fell to the focus and sdf-8/sdf-8a
"failed" on 593 of the core package's own StructureDefinitions), a violation is a singleton false
only, the universal base keys (`ele-1`, `ext-1`, `dom-*`) are denylisted, and a constraint defined on
a SLICE is left unchecked (its members are not decided here; US Core's us-core-16 "NPI must be 10
digits" would otherwise hold every identifier). `conformance/tests/invariants-corpus-test.rkt` runs the
whole R5 core package with invariants on and buckets the violations by key: 2957/2968 resources carry
no error-level one, and the 11 are the package's own — ten logical models with a baseDefinition and
no `derivation` (sdf-27), CodeSystem/fhir-types against the Shareable profile it claims (scs-1);
cnl-0 (a machine-usable name) and csd-2 are warnings the package breaks 1,286 times. The gates below
run with invariants on: the validator differential's recall went 17 -> 18/26 at fp 0. Result is an `OperationOutcome` (via `from-json`). CLI: `raco fhir-validate
<resource.json> [profile.json…]` (exit 1 on error), `raco fhir snapshot <sd.json>`. Tests:
`conformance/tests/validate-test.rkt` (authored case per check, asserted by `{code, path}`),
`validate-corpus-test.rkt` (the **never-over-report gate**: 0 errors over 200 valid R5 resources), and
`snapshot-test.rkt` (property checks vs the R5 base snapshots). Because the official validator manifest
records the Java validator's exact messages + line/col (unreproducible from scratch),
`tests/validate-diff-test.rkt` runs a **case-level recall differential** over a curated R5,
dependency-free subset of `fhir-test-cases/validator` (`tests/vendor/validation/` + the recorded
`outcomes/java`): compare our error verdict vs the reference per case (clean/dirty), hard-gate
**false-positives = 0**, and ratchet **recall** (currently **9/16** dirty cases caught; the rest are
choice-type narrowing, invariants, JSON-duplicate detection, decimal-regex edges — advanced/risky).
This recall number is the real coverage signal (authored cases + the valid-corpus gate cover
correctness + never-over-report). Recall is now **14/16** (fp still 0). **Duplicate JSON keys** are
caught: `serialize/read-json.rkt`'s `read-fhir-json/duplicates` returns the jsexpr *and* the dotted
paths of any collapsed duplicate keys (default `read-fhir-json` is untouched — the roundtrip corpus
path is unchanged); `validate-issues #:duplicates` turns each into one `invalid` error (a fact the
reader observed, so never a false positive — the CLI reads via this path). The last **2 misses are the
`ctm-1` CareTeam cases and stay deferred by design**: the constraint is `onBehalfOf.exists() implies
(member.resolve() is Practitioner)`; `member.resolve()` is empty offline and our engine returns empty
for `empty is Practitioner` (**spec-correct**, `is`-on-empty = `{}`), so `true implies {}` = `{}` =
holds. The Java reference flags it only via a **non-spec `is`-on-empty = false** quirk. Catching it
would (a) break FHIRPath spec-conformance (the TCK-1044/1044 engine) and (b) risk over-reporting —
forcing invariants on across all types over-reports on **307/2968** valid R5 resources (`sdf-8`/`sdf-8a`
StructureDefinition constraints dominate), violating fail-open. Not worth 2 metric points; both cardinal
invariants (spec-conformance + never-over-report) win. **Choice types (`value[x]`) are validated**: a
matched `value<X>` key is narrowed to its concrete type against the element's `type[]`
(`variant-type`/`matched-type`/`allowed-key?`); a disallowed variant is an unknown element and doesn't
satisfy the required `value[x]` (bad2), the narrowed type drives the primitive check (bad3 boolean) and
recursion into the chosen complex type (obs-decimal → Quantity.value); it fails open when the element
declares no types. **Decimals are validated on their lexeme**, not a stripped number (validate no longer
strips jnum at entry; `primitive-issues` feeds `make-decimal` the `jnum-lexeme`, or `number->string` for
plain-number input from the CLI/authored paths — checking a stripped number would flag every valid
decimal). Also: canonical values ending in `|`, resource-`id` grammar, empty-array. Perf (behavior-
preserving): `parse-fhirpath` is memoized; `make-element-index` precomputes O(1) `children`/`slices`
lookups; the base target index is fetched via the cached `type-index`. `drop-false` lives in
`serialize/jsexpr-util.rkt` (shared).

## Persistence engine (fhir-server's `store/`, tests/fhir-store-test.rkt)
An embedded, in-process FHIR store on **SQLite** (transactional CRUD/versioning/search):
- `store/fhir-sqlite.rkt` — a `fhir-store` (path + db-lib connection-pool), every pooled connection
  configured `WAL`/`synchronous=NORMAL`; schema: `fhir_resources` (current version, PK
  (resource_type,id)), `fhir_history` (immutable, + SHA-1 content_hash), `fhir_token_index`,
  `fhir_reference_index` (+ covering indexes). Writes only through `call-with-store-transaction`;
  no global state — handles are explicit everywhere.
- `store/fhir-engine.rkt` — `fhir-create!/read/vread/update!/delete!/history/search` (delete removes
  the current row + indexes; history is immutable and survives; vread reads it). The search-param catalog is
  DATA (`default-search-params`, per-type `search-param` records with FHIRPath paths, extensible per
  call); the indexer evaluates each path with the repo's FHIRPath engine over the leniently-parsed
  typed node and decomposes CodeableConcept/Coding/Identifier → token rows, Reference → reference
  rows — reindexed inside the SAME transaction as the write, so indexes can't drift. Search:
  `system|code` tokens, `Type/id` references, `_lastUpdated` with ge/gt/le/lt prefixes; multiple
  params AND via EXISTS subqueries. Meta stamping: `meta.versionId`/`lastUpdated` on every write.
- `tests/fhir-store-test.rkt` — end-to-end: batch insert, indexed search, WAL snapshot isolation +
  parallel writers. Deps: `db-lib`.

### IG-driven serving (`store/ig-params.rkt`, `store/serve.rkt`)
The IG/core package is the single source of truth for search: `search-params-from-package` streams
`package/SearchParameter-*.json` from a `.tgz` and builds the per-type catalog from the resources'
own `code`/`type`/`expression`. Multi-base expressions (`Patient.name | Person.name`) are narrowed
**at the AST level** (parse → split `union` branches → keep those whose chain-head is the base type
(seen through `.where(…)` wrappers) or unrooted → re-print via `fhirpath->string` — never string
surgery). The reference-param `.where(resolve() is X)` guard is dropped (`drop-resolve-guard`): the
reference index stores the target type, so the restriction is enforced by the search value
(`Patient/id`), not by resolving at extraction time (which would drop references to not-loaded
resources). `merge-search-params` layers overrides per (type, name).

**Transaction/batch Bundles** (`store/bundle.rkt`): `process-bundle!` implements the FHIR
transaction semantics — `urn:uuid` fullUrls get server ids up front and every reference to them is
rewritten to `Type/id` BEFORE applying; entries apply in spec order (DELETEs, POSTs, PUTs);
`transaction` runs in ONE store transaction (the engine's `create-in!`/`update-in!`/`delete-in!`
connection-taking variants — any failure rolls back everything), `batch` per-entry with error
response entries; the response is a `transaction-response`/`batch-response` Bundle mirroring
request order. `load-bundle!` also accepts `collection` (a batch of creates — the Synthea shape); with `#:tower`
(the store's type tower) a bulk load of 32+ entries extracts every resource's index rows on every
core first (`index-ahead` -> the engine's pure `index-rows`, `fhir/parallel`) and the transaction
only writes;
`raco fhir-server load <store.db> <bundle.json|dir>` prepopulates a store from files. The version chain is
CONTINUOUS across delete/recreate (create/update read `MAX(version_id)` from the immutable history
— writing v1 again would collide with the retained history row; caught by the bundle tests). The
`app` struct carries a `#:transaction` handler; the router routes `POST /` to it (400 on failure,
not-supported for apps without one).

**Audit + Provenance** (`store/serve.rkt` `#:audit? #t`): every committed write records an
AuditEvent (action C/U/D, restful-interaction code, recorded, outcome success, agent, entity → the
target) and creates/updates also a Provenance (target, recorded, activity CREATE/UPDATE, agent) —
written INTO the same store post-commit (never inside the audited transaction: WAL writer-lock),
so with AuditEvent/Provenance in `#:types` the trail is served + searchable over REST
(`GET /AuditEvent?action=C`). Writes to AuditEvent/Provenance themselves are exempt (no
recursion). Bundle writes are audited post-hoc from the request/response entry pairs.
`tests/audit-bundle-test.rkt` covers it all over a real socket (incl. rollback leaves no audit).

`store/serve.rkt` closes the chain package → catalog → CapabilityStatement → endpoints:
`store-repository` adapts the engine to `capability/runtime`'s `repository` (typed nodes at the
boundary via `from-json #:lenient?`/`node->jsexpr`); `make-store-app` derives the
CapabilityStatement from the catalog (`derive-capability-statement` — advertised searchParams ARE
the indexed ones, no drift) and `build-app`s store-backed repositories, so the existing `http/`
layer serves it unchanged: `racket examples/store-app.rkt` prints the derived /metadata,
`raco fhir-server serve examples/store-app.rkt` exposes CRUD + vread + IG-param search over SQLite.
`tests/store-http-test.rkt` drives it over a real socket (advertised params from the package;
token/reference searches hit the indexes; delete → 404 while history remains).

## Vendored conformance corpora (the ratchet table)
Every suite is vendored VERBATIM with a SOURCE.txt (url + retrieval date + what is skipped and
why), driven by an execution harness, and gated by a floor that only rises:

| suite | source | harness | current |
|---|---|---|---|
| FHIRPath | HL7 R4/R5 XML suites | `raco fhirpath --tck r5\|r4` | 1044/1044, 932/934 |
| CQL | cqframework/cql-tests | `raco cql --tck` | 1817/1823 (the specification's seconds rule; 1820 by the suite's, `CQL_SUBSECOND=distinct`) |
| FML | fhir-test-cases r5/structure-mapping | `raco fml --tck` | 6/6 exec, 15/15 parse |
| **FML corpus 2** | **ahdis/matchbox's maps + the FHIR mapping-language tutorial (13 steps over logical models); FHIR/interversion R3/R4 maps parsed in CI** | `raco fml --tck` (fml repo, `tests/matchbox-harness.rkt`) | **43/43 parse, 17/17 run, tutorial 37/37** (2 stale result files set aside with evidence); interversion 332/332 parse |
| **FML StructureMap form** | **every corpus map through its StructureMap and back; the tutorial run from the emitted resources by canonical; our StructureMap vs matchbox's rule by rule** | `raco fml --tck` | **58/58 round trip; 37/37 from our resources** (29/37 from the reference's, several predate their .map); **21/31 rules equal** |
| **FML printer** | **every corpus map and every StructureMap resource matchbox ships written as the specified language (fml/print): parses, means the same StructureMap, a fixpoint, nothing beyond the specification but `conceptmap` and `share <id>`; the inter-version R4 maps in CI** | `raco fml --tck` | **58/58 maps, 25/25 resources** (332/332 in CI) |
| **FML check** | **every corpus map checked against its structures** | `raco fml --tck` | **55/58 without an error finding** — the 3 are real (R4 elements R5 dropped; a typo in syntax.map) |
| **UCUM** | **FHIR/Ucum-java UcumFunctionalTests.xml** | **`raco ucum --tck`** | **573/573** (all sections) |
| VCL | the spec page's 60 examples | `raco test vcl/` | 60/60 parse + fixpoint |
| round-trip | HL7 examples + R4/R5 core packages | `raco fhir roundtrip-tck r5\|r4` | 2968+77, 4581+72 |
| **IG examples** | **US Core 9.0.0, IPS 2.0.1 packages** | `tests/ig-examples-r4-test.rkt` | **274/274 parse+round-trip** |
| **IG validation** | **US Core 9.0.0, IPS 2.0.1, CRMI 2.0.0: every example vs the IG profiles it claims** | `tests/ig-validation-r4-test.rkt` | **330/330 clean** (0 false positives) |
| **IG search** | **US Core 9.0.0 examples, R4 core + US Core SearchParameters: each example found by its own values** | `tests/ig-search-r4-test.rkt` | **5412/5412 probes** (token forms from the specification's table: `code`, `system|code`, `system|`, `|code`) |
| **IG server** | **a server generated from US Core 9.0.0: all 255 resources load through validation** | `tests/ig-server-r4-test.rkt` | **0 unmet requirements** (SHALL/SHOULD/MAY; auth aside) |
| **IG FHIRPath** | **the same IGs: profile invariants on their examples + SearchParameter expressions** | `tests/ig-fhirpath-r4-test.rkt` | **6082 invariant checks, 0 fail** (2 dom-3 spec-conflict errors); **1330/1330 search** |
| **snapshot** | **fhir-test-cases rX/snapshot-generation** | `conformance/tests/snapshot-conformance-test.rkt` | **paths 80/80, card 476/478, types 235/236** (id-matched) |
| validator | fhir-test-cases validator + java outcomes | `tests/validate-diff-test.rkt` | **fp=0**, recall 22/26 (67 cases) |
| FSH | SUSHI golden corpus (hand-authored pairs) | `fsh/tests/golden-test.rkt` | 22/22 fwd + round-trip |
| **FSH real IG** | **IPS 2.0.1's own FSH vs its published package** | `fsh/tests/ig-ips-test.rkt` (fsh repo) | **0 compile errors; 109/114 exact, 111/114 complete; 438/438 differential elements** |
| **FSH -> package -> server** | **mCODE 4.0.0's FSH compiled and packed here, served by a generated server: its examples vs its profiles** | `tests/fsh-ig-server-r4-test.rkt` | **283/283 validate** (as the published package); 0 unmet requirements |
| **FSH real IG 2** | **mCODE 4.0.0's own FSH (dependencies US Core 6.1.0 + Genomics Reporting 2.0.0 from sushi-config.yaml) vs its published package** | `fsh/tests/ig-mcode-test.rkt` (fsh repo) | **0 compile errors; 345/349 exact, 348/349 complete; 472/473 differential elements** |
| **FSH real IG 3** | **Da Vinci PDex Plan-Net 1.2.0's own FSH vs its published package, both fetched from packages.fhir.org (US Core 3.1.1 through its version-alias stub)** | `fsh/tests/ig-plannet-test.rkt` (fsh repo) | **0 compile errors; 104/109 exact, 105/109 complete; 321/321 differential elements** |
| **FSH real IG 4** | **Da Vinci HRex 1.1.0's own FSH vs its published package (three US Core versions in context, version-pinned Parents)** | `fsh/tests/ig-hrex-test.rkt` (fsh repo) | **0 compile errors; 46/46 exact, 46/46 complete; 138/138 differential elements** |
| **GoFSH (FHIR -> FSH -> FHIR)** | **the published IPS 2.0.1 package decompiled to FSH, compiled back, compared the same way** | `fsh/tests/gofsh-ips-test.rkt` (fsh repo) | **117/117 paired, 117 exact; 438/438 differential elements** |
| **FSH real IG 5** | **HL7 Genomics Reporting 2.0.0's own FSH (the commit whose ids match the package) vs its published package — OperationDefinitions, ConceptMaps, Bundle examples** | `fsh/tests/ig-genomics-test.rkt` (fsh repo) | **0 compile errors; 136/141 exact, 137/141 complete; 254/259 differential elements** (SUSHI-2 type-slice shape, post-publication drift named) |
| **GoFSH 2** | **the published mCODE 4.0.0 package decompiled, recompiled, compared** | `fsh/tests/gofsh-mcode-test.rkt` (fsh repo) | **349/349 paired, 348 exact, 348 complete; 472/473 differential elements** |
| **SUSHI importer** | **SUSHI 3.21.0's own importer tests (515 FSH texts, 111 with the error/warning SUSHI logs) as a parse + lint oracle: errors where SUSHI errs (same line), parses where it accepts** | `fsh/tests/sushi-importer-test.rkt` + `fsh/lint.rkt` (fsh repo) | ****514/515 verdicts agree (95 on SUSHI's line); 0 missed errors, 0 over-reports, 0 crashes**** |
| **invariants on valid resources** | **the whole R5 core package with invariants on, violations by key** | `fhir-validation/conformance/tests/invariants-corpus-test.rkt` | **2957/2968 with no error-level violation; the 11 are the package's own (sdf-27, scs-1)** |
| **Measure server** | **a server generated from CQF Measures 5.0.0: $evaluate-measure over its store, 2 eCQMs, 65 test patients** | `tests/measure-server-r4-test.rkt` | **60/65 individual reports** (5 named); 0 unmet requirements |
| **CQL execution** | **4 eCQMs over 76 test patients (cqframework/ecqm-content-r4-2021): populations vs expected** | `cql/tests/measure-test.rkt` (cql repo) | **71/76** (5 named corpus disagreements) |
| **CQL real libraries** | **32 published libraries (FHIRHelpers, CQF Measures, CQL IG) vs the reference ELM** | `cql/tests/elm-corpus-test.rkt` (cql repo) | **32/32 parse + compile; 786/803 defs ELM-equal** |
| **CQL over QI-Core** | **cqframework/ecqm-content-qicore-2024: 98 libraries vs the reference ELM (3.25.0); 4 eCQMs over 190 MADiE test cases vs their MeasureReports** | `cql/tests/qicore-elm-corpus-test.rkt`, `qicore-measure-test.rkt` (cql repo) | **98/98 compile, 1932/2144 defs ELM-equal; 188/190 cases** (2 named) |
| **CQL over QDM** | **cqm-execution's fixtures: 42 QDM libraries vs their ELM; 19 measures over 33 cqm-models patients vs cqm-execution's own assertions and the stored expected values** | `cql/tests/qdm-elm-corpus-test.rkt`, `qdm-measure-test.rkt` (cql repo) | **41/42 compile, 559/723 defs ELM-equal; 31/31 assertions, 16/26 stored** (10 named) |
| **SQL on FHIR** | **the shared suite from FHIR/sql-on-fhir.js, over the model generated from the 3.0.0-ballot package** | `raco sql-on-fhir tck` (sql-on-fhir repo) | **144/144** |
| **terminology** | **hl7.fhir.uv.tx-ecosystem 1.9.3** | **`raco fhir-tx tck`** (fhir-tx) | **601/601** (319 skipped, each with its reason) |
| **FHIRPath vs HL7's Java engine** | **172,527 pairs: R4 core and US Core search parameters and invariants over US Core's examples, each search expression continued in 116 ways, changed copies; a fifth of the expressions read, the rest held out** | fhir-examples `value-experiment/reference/fhirpath-reference.rkt` (its test, over the kept reference answers) | **129,564/145,371 held-out pairs the same answer (89.1%); 144,123 (99.1%) apart from the reference's departures from the specification. A fresh set (IPS, mCODE: 142,488 pairs, none read): 127,795 (89.7%); 141,834 (99.5%); 66 under no class** |
| **FML vs the validator's StructureMap engine** | **the mapping tutorial's 25 maps over its 18 sources, and both changed in one way: 887 pairs; a third of the maps read** | fhir-examples `value-experiment/reference/map-reference.rkt` (its test); fml `tests/reference-test.rkt` | **544/606 held-out pairs the same result (89.8%); 271/281 read (96.4%). Matchbox's own maps over FHIR resources, both engines as R4 (667 pairs, all read by the fourth pass): 561 the same, every difference classed, none this engine's. HL7's structure-mapping tests under the same changes (199 pairs, none read): 183** |
| **FSH vs SUSHI, text by text** | **SUSHI 3.21.1 as a library and this compiler over 2,802 whole FSH texts: SUSHI's 515 importer test inputs, the golden texts and the guide's blocks, each also changed in one rule line; a third of the published texts read** | fhir-examples `value-experiment/reference/fsh-reference.rkt` (its test, over SUSHI's kept answers); fsh `tests/sushi-reference-test.rkt` | **the same answer on 2,799 texts (99.9%; 98.8% after the second pass, 84.0% after the first, 57.6% as first measured), the same verdict on 2,799; this compiler alone reports an error on none; the 3 left are SUSHI's own failures (2) and one SUSHI quirk** |
| **validator vs HL7's, on changed examples** | **six US Core 9.0.0 profiles: their 28 published examples and 713 single changes to them (an element removed, a code or its system changed, a list entry doubled, a value that is no value, an element the type lacks), each judged by HL7's Java validator** | fhir-examples `value-experiment/verify/profile-cases.rkt` (`ceiling`; its test) | **740/741 verdicts agree (582/583 held out); 0 refused that HL7's passes. The next six profiles (3,145 cases, all read since): 3,145 agree. A third set (20 profiles, 1,118 cases; 1,095 unread): 1,112, one refused by decision. AU Core 2.0.0: 628 of 628, its third set 738 of 740; SDC 4.0.0: 717 of 736; CH Core 6.0.0: 862 of 862 (828 unread); IPS 2.0.1: 565 of 599 (554 unread; 32 of the 34 are HL7's validator offline) (held where those guides are fetched)** |

A later pass closed every remaining gap that needs no external terminology — the corpora drove
these fixes, each one a real defect:
- **tx** (441→**473/553**, and the denominator is now honest): wildcard version pins (`1.x.x`) keep
  the PATTERN as the member version so any matching version validates; expansion members dedup and
  exclude by (system, code, **version**) so two versions of a system coexist; a CodeableConcept is
  invalid when a coding names an unknown code in a *complete* CodeSystem, while still echoing the
  coding that DID resolve; server-level version parameters (`system-version` /
  `force-system-version` / `check-system-version`, carried by 145 tests in a `profile` file) flow
  through BOTH validation and expansion; hierarchical expansion (`excludeNested: false` nests
  children under parents — absent means flat); and **undecidable cases are skipped, not failed** —
  a ValueSet resting entirely on a code system we cannot see (SNOMED/LOINC/OHDSI) is unanswerable
  offline, so counting it as a loss was dishonest.
- **UCUM** reached **573/573** — display-name generation was the last skipped section, implemented
  from the essence's `<name>` data (including XML-entity resolution, so `A2` renders `(ampère ^ 2)`).
- **validator**: the corpus grew 33→**67 cases** (adding the manifest's R5 cases with supporting
  profiles, loaded through a 3rd manifest column) and recall 16→17 via a **JSON-shape check** (a
  decimal written as a JSON *string* is invalid FHIR JSON however well the lexeme parses — a fact
  about the document, so never a false positive). The widened corpus immediately exposed a real
  **fail-open violation**: a profile whose baseDefinition we cannot resolve produced a near-empty
  snapshot, and validating against it flagged every element as undefined. Such an index is now
  discarded. FALSE-POSITIVES back to 0.
- **snapshot**: the comparison now matches elements by `id` (which encodes slices), which exposed
  that a slice was inheriting its base element's `min` — a slice is optional unless its
  differential says otherwise. The residual 5 disagreements are version-induced (prov-fi is an R4
  profile; our resolver reads R5 bases) and documented, not chased.

Two suites drove REAL implementation work rather than just measuring:
- **UCUM** exposed that the engine had no validity notion separate from canonicalizability (a
  special unit like `Cel` is valid but has no linear canonical form) → `ucum-valid?`, plus the
  `10*`/`10^` arbitrary-power atom, numeric factors (`4.s/m`), ASCII-only annotations, and
  "a factor takes no exponent" (`10+3` invalid). 533→564/564. The harness compares at the
  suite's own SIGNIFICANT-DIGIT precision (`value="6.30"` → `outcome="0.160"`).
- **tx-ecosystem** grew the service from a 3-operation stub into most of a real terminology
  server (117/221 → **441/599** executed): `$validate-code`'s three input shapes (bare code /
  Coding / CodeableConcept, the last valid when ANY coding is), **display validation** against
  displays and designations with `lenient-display-validation` downgrading to a warning,
  **version semantics** end to end (a versioned index url→(listof resource) replacing the
  url→resource hash, coding `version`, `systemVersion`, `valueSetVersion`,
  compose.include.version pinning, and `1.x.x` wildcard patterns), **expansion parameters**
  (offset/count paging, activeOnly, filter, displayLanguage, includeDesignations, property — the
  service handle's `expand` closure now takes `(url [version] [params])`, which also closed a
  latent FHIRPath gap where `expand()`'s second argument was parsed and discarded), and the
  CodeSystem-level operations **`$lookup`** and **cs-validate-code**. `$translate` already
  existed and was merely unwired. It also drove `compose.include.filter` support in `$expand` — is-a / descendent-of /
  is-not-a / child-of / = / in / not-in / regex / exists over the CodeSystem's concept tree and
  properties — which VCL needed too (a VCL expression compiles to filters, so before this every
  filter-shaped VCL expression expanded to nothing). Also: `compose.inactive:false`, enumerated
  concepts validated against their CodeSystem, and Java-flavoured filter regexes translated for
  Racket's pregexp (which rejects `\t\r\n\f` inside a character class). 104→117/221. The
  harness SKIPS, and counts, everything unimplemented (external terminologies, other operations,
  expansion parameters like offset/count) rather than scoring it — and a 5s per-test budget keeps
  one unbounded expansion from stalling the run. `make-terminology/table` was added so a suite can
  be served from its OWN setup resources instead of a core package.
- **snapshot-generation** exposed the missing ProfileUtilities step: where a profile DIVES INTO a
  complex element the reference expands that datatype's whole element set under the path
  (`Provenance.meta.*`). `expand-dived-datatypes` (fixed-point, so `agent.who` → `.identifier` →
  its children) plus `fill-missing` (a differential states only what it changes, so the datatype
  definition supplies `type` — without which we could not dive further). Path coverage 51→80/80.

## IG corpora (real Implementation Guides as test oracles)
A published IG is an oracle for free: its examples are valid against the profiles they claim, and
its profiles' invariants hold on them. `fhir-validation/tests/ig-*-harness.rkt` (and fhir-server's search harness) read any IG package and
check that, with the SD index parameterised as `(current-sd-packages (list ig.tgz core.tgz))` (IG
first, then the core it builds on). Defects these corpora found and fixed:
- Resource.language/implicitRules were typed as raw strings (`inherited-field-ftype`), so FHIRPath
  `hasValue()` was false on them and `ele-1` failed; they are `code`/`uri` primitives now (towers regenerated).
- FHIRPath rejected an ANCESTOR type as the path head (`Resource.meta.lastUpdated` on a Condition —
  how FHIR's own `_lastUpdated` SearchParameter is written); navigate + analyze now accept it.
- The SD index resolved a bare type code by name/id, and R4 core has an extension NAMED
  "FamilyMemberHistory"; bare codes now resolve to `http://hl7.org/fhir/StructureDefinition/<code>` first.
- element-index treated elements INSIDE a slice (`component:systolic.code`) as plain children, applying
  slice-only patterns/mins to every repetition; they are now excluded (matched by discriminator only).
- Cardinality ignored extension-only primitives (`_performedDateTime` + data-absent-reason); they
  count as present, per the JSON format.
Known and deliberate: dom-3 uses multi-item `as()`, an execution error per the FHIRPath spec and TCK.

Search is TYPE-DRIVEN (`store/search-index.rkt`): each parameter's declared SearchParameter.type
picks its index table (token / reference / string / date / number / quantity / uri) and its
matching rules — string = case+accent-folded starts-with (`:exact`, `:contains`), date = the value's
implicit RANGE with eq/ne/gt/lt/ge/le/sa/eb/ap (zoned values shifted to UTC), number/quantity =
precision-aware eq + prefixes, comma = OR, `:missing`, token `:not`, `_id`, `_lastUpdated`, `_count`.
`_sort` (by `_id`, `_lastUpdated` or any indexed parameter, `-name` descending, a repeating value
by its smallest) and `_offset` with `_count` page. Unknown parameters and unsupported modifiers are
ignored (FHIR's lenient default) and reported by `fhir-search/ignored`; the derived CapabilityStatement advertises only executable kinds (composite and
special are not). Before this, search guessed token-vs-reference from the VALUE's shape and string/
date/number/quantity parameters silently matched nothing.

## Servers generated from an IG (fhir-server's `store/ig-server.rkt`, `raco fhir-server serve-ig`)
Three modules along the seams: `store/ig-plan.rkt` READS the package as the specification of a
server (the IgPlan: tower, core package, the server CapabilityStatement with search implied, the
IgResources; the dependency packages) — pure over the package, tested on US Core; `store/ig-capability.rkt`
holds the IG's statement against WHAT THE SERVER EXECUTES — an `executes` value of four predicates
(interaction, search parameter, include, operation) — and answers the gaps (`plan-gaps`) and the
instance statement for `/metadata` (`instance-capability`), pure over jsexpr and tested on a small
statement; `store/ig-server.rkt` builds the app (the validating repositories, the operations, the
loader) and supplies the predicates. `make-ig-server store ig.tgz` derives the whole server from the IG package: package.json
`fhirVersions` picks the tower (fhir/r4|r5|r6) and the core package; the IG's server
CapabilityStatement (rest.mode = server) gives the types, interactions, search parameters, includes,
supported profiles and operations; the search catalog is the core SearchParameters overlaid by the
IG's; every create/update (API and example loader alike) is validated against its base type and
claimed profiles over `(current-sd-packages (list ig core))` — errors -> 422. `/metadata` is the IG's
OWN CapabilityStatement as `kind: instance`, trimmed to what this server executes; everything
trimmed is a `gap` (type, what, name, SHALL/SHOULD/MAY, reason). IG operations are a table keyed by
OperationDefinition canonical (the registered operation values, see "Operations as values") — the OD itself comes
from the package and drives input validation. `raco fhir-server serve-ig hl7.fhir.us.core [--db f] [--port n]`
loads the IG's examples and serves; `--gaps` prints the unmet requirements. The loader validates
the examples on every core (`fhir/parallel`: the workers load the server's tower and the packages,
only the JSON text and the issue rows cross) and then writes them in order.
Reading the IG's statement: a server resource that lists search parameters or includes but omits
the `search-type` interaction is read as searchable (`with-implied-search`: mCODE, IPA and SDC all do
this); a bare include name (`formulary-coverage`) is the resource's own (`includes-of`); `Type:*`
includes follow every reference parameter; search parameters and includes are advertised only where
search is (`searchable-only`). Dependencies are resolved transitively, in `current-package-directories`
(fhir/spec-package) before fhir-spec, version patterns (`3.3.x`) included. Six more IGs are held to
their own examples, search parameters, includes and profiles in fhir-examples's `ig-servers/`.
US Core status: NO unmet requirement at any level (SHALL, SHOULD, MAY) except authorization (SMART is
not modelled in the CapabilityStatement's resources). Implemented for it: history-instance/-type
(`GET /T/id/_history`, `GET /T/_history`, `_since`, `_count`; Bundle type history), PATCH as JSON Patch
(RFC 6902, `capability/json-patch.rkt`; read -> apply atomically -> the repository's validated update,
so a patched resource is checked like a PUT; failing `test` / profile violation -> 422; a separate
read/update pair so PATCH does not open PUT), and `ValueSet/$expand` at type and instance level (the
registered operation, over the stored ValueSets, then the IG, its dependencies and core; the core
OperationDefinition drives input validation; unknown ValueSet -> an OperationOutcome). The loader also stores the IG's ValueSets/CodeSystems.

## Measure evaluation: CQL over a data source (`cql/measure.rkt`, `$evaluate-measure`; fhir-server's `store/measure.rkt`)
`evaluate-measure measure periodStart periodEnd [#:subject]` (cql/measure) runs a Measure's CQL
(cql/run.rkt) over `current-data-source` — fhir-server's `store/measure.rkt` binds it to the store: the Measure's Library by url (or the canonical's last
segment = Library.name, so locally loaded CQL serves a published Measure), included libraries by CQL
name, their CQL from Library.content (text/cql, base64; compiled once per library); value sets from
stored ValueSets, then the server's IG + core packages; each patient's data per type through its
`patient`/`subject`/`beneficiary` search parameter (strict patient context; a full scan filtered by
reference when the type has none). Output: an individual MeasureReport with a subject, a summary
(counts over every stored Patient + the proportion measureScore) without. The Measurement Period is
whole days, end inclusive; the evaluation timezone is periodStart's offset, else the server's
(`#:offset`, default UTC).
The server serves the registered `Measure-evaluate-measure` at type (`measure` = url or id) and
instance level, so a server generated from an IG that declares it gets it: CQF Measures 5.0.0's
`measure-calculation-service-example` (`make-ig-server … #:capability <id|url>`, chosen because that IG
ships four server CapabilityStatements) has 0 unmet requirements. System-level CapabilityStatement
operations now count in the gap report. `store/load.rkt` loads Bundles, resources and `.cql` files
(-> Library). CLI: `raco fhir-server serve-ig hl7.fhir.us.cqfmeasures-5.0.0.tgz --capability
measure-calculation-service-example --load <dir> --tz-offset -07:00`, `raco fhir-server load <db> <file|dir>`,
`raco fhir-server evaluate-measure <db> <Measure id|url> --period-start D --period-end D [--subject Patient/x]`.
`tests/measure-server-r4-test.rkt`: two eCQMs and 65 test patients loaded through the generated
server's transaction endpoint, `$evaluate-measure` per patient: **60/65** as expected — the five named
(two cases whose resources reference a bare id / a sibling patient, which a server rightly leaves out
of the patient's data; the three corpus disagreements the cql package documents).

## Quality and performance pass (2026-11-09)
Held to a behaviour dump of everything the foundation and fsh produce over the corpora (fsh's IPS,
mCODE, Genomics and golden projects compiled; `fsh check` on mCODE; the published IPS package
decompiled; every US Core and IPS example validated against its own profiles AND against every other
profile of its type; their profiles' snapshots; R4 and R5 core round-tripped; the validator's
differential corpus): identical before and after, byte for byte. What the profiles showed and what
changed:
- **`sd/sd-index.rkt` indexes lazily.** It parsed every StructureDefinition, CodeSystem and ValueSet
  JSON of every package up front (2-4 s per process; a compile touches tens). `skim-keys` reads a
  resource's top-level url/name/id from its bytes, skipping nested values by bracket depth; the
  resource is parsed when a lookup first reaches it. fsh's golden corpus 6.1 -> 2.6 s, US Core's
  snapshots 3.5 -> 1.9 s. `sd-context` is memoised per package list (it re-normalised every path on
  every datatype jump).
- **String-like primitives match in O(1).** `^(?:[\s\S])+$` walked every character of every string
  (0.5 ms per 5 KB narrative div); `^[\s\S]` is the same set (non-empty). With `from-json`'s field
  index cached per type schema (it was rebuilt for every node) and `_field` keys memoised, the R5
  core round trip went 12.7 -> 1.7 s (profiled).
- **The validator caches what depends only on the profile:** a claimed profile's element index (its
  snapshot was regenerated for every resource claiming it), the elements that carry checkable
  invariants (`invariant-sites`; every element of the index was re-split and re-filtered per
  resource), the primitive constructors by code. US Core's examples against every profile of their
  type 15.9 -> 8.9 s; the differential corpus 5.2 -> 2.2 s.
- Bugs found on the way, each with a test that fails without the fix: `read-fhir-json` crashed on a
  `😀` surrogate pair (legal JSON); `sd/snapshot.rkt`'s base-type cache was keyed by the
  type code alone, so a process that changed packages got the first context's datatype (R4's
  Attachment for R5); `model/introspect`'s `full-field-specs` did not climb a constraint type's
  generated parent (Age, Duration: no fields at all, not even `value`). One helper,
  `fhir/canonical` (`canonical-url`, `canonical-version`), replaces ten spellings of "drop the
  `|version`" (the `string-split` ones failed on "" and read "|v" as "v").
- Quality: the framework's inherited fields are one table (`framework-field`, was four parallel
  `case`s); `shipped-snapshot` and `opaque-type?` have one definition (`sd/snapshot`); validate.rkt
  states its data (Issue, ElementDef, Index, Pin, Membership, InvariantSite) and every function has a
  signature; unused requires dropped across the foundation and fsh (fsh's modules each carried the
  same 20-line block).
- **The ceiling is brag.** fsh lexes 140,000 tokens in 0.3 s and parses them in ~10 s: brag's general
  CFG parser costs ~70 µs a token, and FHIRPath's brag grammar ~1 ms an expression (1,353 distinct
  SearchParameter expressions: 1.35 s, most of `fsh check --capability`'s server step). Parsing is
  now 60-70% of an fsh compile (mCODE: RuleSet bodies re-parsed per distinct instantiation are 3.6 s
  of a 5.2 s compile). A parser derived from the same grammar files (kept as the specification and
  the error reporter) would remove most of it; not done in this pass.

## Claude as the user (2026-11-09)
Two rounds of working a workspace through fhir-mcp the way an agent does (setting it up, writing each
language, reading every reply) drove these. The aim: an agent sets up in one step, states FHIR
compactly, and gets back one precise line per problem.
- **Setup.** `raco fhir-mcp init [dir] [--fhir-version]` (`mcp/init.rkt`) writes what is missing,
  never overwriting: `workspace.yaml`, `data/`, `.mcp.json` (the `fhir` server: the standalone
  `fhir-mcp` when on PATH, else `raco fhir-mcp`), and a three-line `CLAUDE.md` pointing to
  `learn://workspace`. The README's "For agents" section covers it and `claude mcp add`.
  `fhir/lang/workspace` no longer lists the data directory's files as sources (`data: data/`, with
  its slash, was compared as a file path).
- **Replies.** A problem is one line, `file:line:col severity: message`, not an object (a check of 10
  problems went from ~1050 tokens for 4 to ~500); `write` mentions `config` only when it wrote
  workspace.yaml. Suggestions everywhere a name can be wrong (`fhir/suggest`'s `did-you-mean`):
  elements, Parents, InstanceOfs, CQL identifiers and functions, resource types. JSON validation is
  positioned at the key (`fhir/serialize/json-position`).
- **FHIR as compact text.** `describe(ref, as: "fsh")` answers a resource as an FSH Instance (a
  blood-pressure Observation: 480 characters, 692 as JSON; a small Patient of plain values is not shorter) — fsh's decompiler now writes a Coding, single-coding CodeableConcept, UCUM Quantity or
  plain Reference as one rule when that rule compiles back to exactly the JSON. `stage(fsh: …)` takes
  FSH Instances written in the call (compiled as a file of the workspace's project, so its profiles
  apply; the temporary file is removed); its own compile errors refuse the stage, each as
  `fsh:line:col error: …` (an instance that failed to compile used to be dropped silently).
- **Fail-open is for the undecidable, not the misspelt.** The validator reported nothing for
  `{"resourceType": "Observaton"}`: now `` `Observaton` is not a resource type (did you mean
  `Observation`?) `` whenever the packages in context define the base types and nothing (packages,
  towers, logical models) defines that name. fsh reports an `InstanceOf` nothing defines (SUSHI does),
  except an R5 resource in an R4 project (SUSHI allows it; the IG Publisher makes it a Basic — IPS's
  ActorDefinitions). FHIRPath's static check now enters operators' operands (`activ = true`,
  `where(famly = 'x')` were unchecked); `trace`'s projection sees its input's type. TCK floors hold.

## FHIR as a tool for agents (2026-11-09)
The third round: the whole cycle an agent wants — create, store, search, compute, analyze — in one
workspace, and the fhir repository as the place an agent learns it.
- **Search over files** (`mcp/search-index.rkt`). `query("search")` refused a data directory ("files
  have no search engine"). The first search now loads the data into a fhir-server store (a SQLite
  file in the temporary directory) as one transaction of PUTs — ids kept, so references still
  resolve — indexed by the packages' own SearchParameters (core, then the workspace's IGs; the
  catalogue memoised per package list), and answers the ORIGINAL resources by type and id. The index
  is keyed by the hub's data source, which `configure!` replaces when the data is read again (a
  commit), so it follows the data. fhir-server is dynamic-required (a build dependency only).
  It found a search bug in fhir-server: a number or quantity prefix compared against the value's
  PRECISION RANGE (`gt8` meant "above 8.5", so 8.4 was missed); FHIR defines gt/lt/ge/le/sa/eb
  "regardless of precision", the range is for eq/ne/ap (`number-bounds`, store/search-index.rkt).
- **Analysis** (`mcp/sql.rkt`): `query("sql", "SELECT …")` over the workspace's ViewDefinitions as
  tables (by file stem and by `name`) and every earlier result whose rows are a table (`r1`, …: a CQL
  run's defines per patient), so a cohort joins with a view's columns. A throwaway in-memory SQLite
  database per query; one reading statement (SELECT/WITH/VALUES, no `;` outside strings — ATTACH
  would write a file); only the tables the statement names are computed; a list cell is its JSON text,
  a boolean 1/0. `describe(result, as: "csv")` answers a table as CSV (default 1000 rows, a last line
  says how to read on). fhir-mcp now depends on db-lib.
- **Where an agent starts** — in this repository: the `fhir` skill (`.claude/skills/fhir/SKILL.md`:
  setup, the guides, the tools, a whole session from FSH data to SQL, what to do when an answer
  surprises); `fhir-mcp/tests/skill-test.rkt` replays that session as written, in a workspace made
  by `init` (```call blocks, "<the FSH above>" placeholders, ```answer blocks matched as a subset).
  `learn://fhir` (`fhir-mcp/learn/fhir.md`) is FHIR itself for agents — which resource holds which
  fact, the recurring shapes, the code systems, the links — with an FSH example and a FHIRPath line
  the workspace test compiles. `raco fhir-mcp guide [topic]` prints any `learn://` guide (every
  language's own, from its installed package) with no server running. `fhir-authoring` is now
  scoped to writing the languages as Racket modules.
- fsh's decompiler writes a `code` element as `#code` (`* status = #final`), FSH's own idiom; GoFSH
  IPS 117/117 and mCODE 341/349 exact, round trip 22/22, unchanged.

## Everything in SQLite; servers as a workspace language (2026-11-09)
- **The store keeps JSONB** (fhir-server's `store/`): `fhir_resources.resource` and
  `fhir_history.resource` are SQLite JSONB (`jsonb(?)` on write, `json(resource)` on read; SQLite
  3.45.1 here), so SQL reads a resource in place (`resource ->> '$.gender'`). A store with the old
  `raw_resource` TEXT column is migrated when it opens (`migrate-to-jsonb!`). Deleting a resource now
  removes every index row of it (string/date/number/quantity rows used to stay).
- **A workspace's data is a store** (fhir-mcp): `data: fhir.db` (`init` writes it) opens it once per
  process with the packages' search parameters; `commit` is one FHIR transaction (PUT with an id, POST
  without); every language, search and `query("sql")` read it — SQL on a READ-ONLY connection to the
  store, a TEMP view per stored type (`id, versionId, lastUpdated, resource`) and `resources`, the
  workspace's views and results as TEMP tables; a JSONB cell answers as JSON. `describe as fsh` drops
  the store's meta.versionId/lastUpdated. The fhir skill's session runs over it.
- **Capability apps store in SQLite**: `current-repository-factory` (capability/runtime) makes the
  repository of a resource declared without `#:repository`; `capability/store.rkt`'s
  `store-repository-factory` makes store repositories restricted to the declared interactions, the
  declaration's own `[name type "FHIRPath"]` search parameters added to the catalogue. Set by
  `(server #:store "fhir.db")` (beside the module), `raco fhir-server serve app.rkt --store f`, or a
  workspace running the app; outside wins. Without any, in memory as before.
- **`capability` is a workspace language** (`*.capability.rkt`; support `fhir/capability/workspace`,
  mapped in fhir/lang/workspace's `support-module`): the app is compiled and served in its OWN
  process — the capability language types with R6 and a workspace process holds its FHIR version's
  tower; two towers in one process register over each other. `artifacts` = `racket <file>` (the
  derived CapabilityStatement, or the compile error at its line), cached by text; `run` = `raco
  fhir-server serve <file> <port> --store <workspace store>` on a free port (killed when the file runs
  again or the process ends — a plumber flush callback); `explain` = the statement's entry for a type
  or an operation. fhir-mcp's `apply` forwards an operation it cannot resolve to the running apps (a
  Parameters POST). `capability/guide.md` is `learn://capability`; `fhir-mcp/tests/capability-test.rkt`
  runs its worked example: the quoted problem at its line, served over the store (committed data
  found by the app's search, the app's writes seen by the workspace's SQL), `$bmi` applied, explained.

## Constraints and the trail: traceable, computable (2026-11-09)
The goal: Claude as the interface to health data — traceable, precise, token efficient — with
constraints on the data as the standard, repeatable way to do complex things.
- **Constraints are profiles** (fhir/lang/workspace `ws-config-profiles`; workspace.yaml `profiles:
  {Type: canonical…}`). `stage` claims the type's profiles in `meta.profile` (`with-profiles`) before
  validating, so `$validate` holds the resource to them — FSH profiles of the workspace (registered)
  or an IG's; a broken rule (an invariant's human text, a cardinality, a pattern) is the change's
  error and the stage cannot commit. `check(data: true)` (`check-data`) validates every stored
  resource the same way: checked, invalid, by rule (counted), the first problems as lines.
- **The trail** (`mcp/trail.rkt`, pure builders, R4 and R5 shapes): every commit writes, after its
  transaction, a Provenance — targets the versions written (`Type/id/_history/v`, from the
  transaction's locations), `recorded`, the agent (`current-agent`: the MCP client's clientInfo from
  initialize, "claude-code 2.0 via fhir-mcp"), `reason` (commit's new `reason` argument), activity
  CREATE/UPDATE, and the source (`stage-source`: FSH text, a file, a result with its file and define)
  CONTAINED as a DocumentReference with the text base64 and its SHA-1 — and an AuditEvent of the
  transaction. `audit: all` (`ws-config-audit`) adds an AuditEvent per run, query and apply
  (`audited`: outcome, the text as `entity.query`). Written where the data is (`write-trail!`: the
  store, a directory's files; a FHIR server keeps its own). The store indexes a versioned reference
  by type and id, so `Provenance?target=Observation/a1` finds every version's.
- **Computing over it**: SQL's `history` view (fhir_history: every version, JSONB) beside the
  `Provenance` and `AuditEvent` type views; `describe("Type/id/_history")` (`describe-history`:
  versions newest first, `changed` paths since the previous version, the Provenance's agent, reason
  and source); `describe(result)` has `source` (file, SHA-1, entry, over, the data and the store's
  latest write). `fhir-mcp/tests/trail-test.rkt` runs it all: an FSH invariant refusing 64 mmol/mol,
  two commits with reasons, the history, SQL joining versions to Provenance, search, audit counts,
  `check(data: true)` over the store (the trail's own resources validate).

## New users, tested (2026-11-09)
Four fresh agents learned the toolkit from the `fhir` skill alone (a cohort query, a constraint
with SQL and history, a FHIR server with an operation, a Racket pipeline) and logged their friction;
every finding below has a test that reproduces what the agent did.
- **Wrong answers and lost data, fixed.** A capability app's store searched with the engine's few
  built-in parameters, so `[birthdate date]` indexed nothing and `?birthdate=lt1900` answered every
  patient: store-backed apps now search with the core package's SearchParameters (R6;
  `core-search-params`), a `[name type]` FHIR does not define (or types otherwise) is an error at load
  with the nearest name, and a parameter the store cannot apply is reported in the searchset (an
  OperationOutcome entry, mode outcome — `search-result/ignored`). The HTTP layer keeps the body as
  sent (`current-request-json`): `$validate` reads it (the lenient node had dropped a misspelt element
  and a bad date, so the server said "All OK"; a bare resource body is the subject), and store-backed
  apps and IG servers validate it before writing (`store/validated.rkt`, 422 with every issue — a
  create used to store `"femme"` and drop unknown fields silently). An inline operation's inputs are
  typed by its declaration, the same over GET and POST (`typed-inputs`; the guide's `$bmi` broke on
  POST). `#lang fml` runs `check-map` and `#lang cql` translates every define when the module COMPILES
  (the readers; a map writing `tgt.gendr` compiled and produced `{"gendr": …}`).
- **The shell route works.** Stages and results are kept in the workspace (`.fhir-mcp/`), so one
  `raco fhir-mcp call`'s stage is committed by the next (two agents had written their own JSON-RPC
  clients); results and stages count apart; `call` takes `key=value`, `key=@file`, `key:=<json>`, `-`.
- **Docs and messages.** `#lang fsh` compiles with the nearest sushi-config.yaml and provides
  `canonical-of`; `raco fsh check` on a missing path exits 2; stage errors from FSH name the instance's
  line; `ensure-valid` lists every error; a CQL module's run-time error is an `exn:fail`; CQL's `render`
  prints FHIR values as JSON; PUT-creates answer 201, creates carry `Location`, a body of the wrong
  type is a 400. New: a FHIR-versions table (learn://fhir), recipes (a rule for some resources of a
  type, the latest value per patient, the Provenance's fields), `fhir-examples/examples/intake-pipeline`
  (FML + FSH + CQL in one `main.rkt`, tested). `fhir-mcp/tests/docs-commands-test.rkt` runs every
  `raco <tool> [sub]` the skills, guides, READMEs and CLAUDE.md files name with `--help` (it found three
  subcommands of `fhir` the notes still named — the FHIRPath and FML TCK runners and VCL — gone for
  months; a document must not name a command that does not exist, even as an example).

## New users, round 3 (2026-11-09)
The same four agents' second rerun named what still cost them time; each fix has a test that does
what the agent did.
- **A capability server searches with what it declares** (capability/store.rkt `declared-search`):
  FHIR's `name` on an app declaring only `gender` was answered though /metadata did not advertise it;
  it is now ignored and reported in the searchset like any other unsupported parameter. The store
  still indexes with the whole core catalogue, so the workspace's search over the same store loses
  nothing to the app's writes. `_` parameters are every type's.
- **Constraints reach the FSH examples** (`check-fsh-project #:profiles`, fsh/workspace passes
  workspace.yaml's `profiles`), and two Instances of one type (or profile) with one id are an error
  naming the first (`duplicate-id-diagnostics`; data files kept in the workspace beside its examples).
- **The trail reads as values**: a history's and a stage's `changed` lines are `path: old → new`
  (`added`/`removed`; values cut at 60 characters); `describe(Provenance/x, as: "source")` decodes the
  source text; `raco fhir-mcp call key=@file` passes the file's name (`files`), so stage errors read
  `a1c.fsh:12: …` and the Provenance names the file.
- **Messages**: `ensure-valid` names the profiles it held the resource to; a CQL module's
  `evaluate #:define` with a misspelt name suggests the nearest; a `code`/`concept`/`valueset` naming a
  terminology definition the library lacks is a translation error at its line (it failed per patient
  at run time); `#:now`/`--now`/`current-evaluation-time` fix CQL's clock. Docs: the CQL cheat sheet
  sorts by `(effective as dateTime)` as the recipe does; the fhir skill's session asks the
  latest-value question (a search answers "any"); an FML recipe splits one text into several elements.

## New users, round 4 (2026-11-09)
The third rerun of the four agents: every task solved first time, no source read; what remained:
- **Speed of the shell route** (`raco fhir-mcp call`, 4.8–6.6 s a call): the search-parameter
  catalogue (1,714 core SearchParameters parsed and narrowed: ~4.5 s per process) is kept between
  processes in the user's cache directory (fhir-server `store/ig-params.rkt` `cached-catalog`;
  `FHIR_CACHE_DIR`, else Racket's cache-dir; keyed by the package's path, size, mtime and the reader's
  version; unusable cache = not used), and the operation modules load the first time an operation is
  looked up (`fhir/operation`'s `add-operation-loader!`). A SQL query or check: ~1 s; describe of a
  type ~2.4 s; a stage (FSH compile + validation) ~4.6 s.
- **The shell's answers**: a call exits 1 when its answer counts errors (`"errors": n` — a stage that
  cannot commit), 2 for usage; `describe("stages")` lists the stages not committed, `stage(drop:)`
  discards one; a create's `changed` is `"created"`; `… | head` ends quietly (EPIPE).
- **Ad-hoc CQL** (`query("cql", …)`) includes every workspace library over FHIR 4.0.1 by its name
  (`Diabetes."Latest Value"`); its translation error is about the query (line 1 of its text, not the
  wrapper's `define "Query"`) and suggests a workspace library's define (cql/workspace `query-error`).
- **What a lenient read dropped is said** (`fhir/serialize/lenient`: `lenient-drops` compares the JSON
  given with the node read back): FML's `transform`, `raco fml --transform` and a workspace run name
  each value the map never saw (`item[0].answer[0].valueDate ("01/05/1950") not read`); `#:strict?`.
- **Messages**: `exn:fail:diagnostic` is an `exn:fail:user`, so a `#lang` build error is its line
  alone, no stack trace; `ensure-valid` names the FHIR version it validated in (`(FHIR R5 (5.0.0))`).
- **Capability servers**: an undeclared interaction on a served type is 405; an operation whose
  definition returns an OperationOutcome answers it 200 (`$validate` was 200 bare, 400 in Parameters —
  `operation-result?`); an input the declaration does not name is a 400 with the nearest name (it was
  dropped); `GET /OperationDefinition[/<code>]` serves the app's definitions; `Location` is absolute
  (from the Host header); `raco fhir-server sql <db> "SELECT …"` reads a store read-only as CSV.
- CQL's `Combine` joins a model's primitives by their System value (`Combine(name.given, ' ')` gave
  `"Ann" "Marie"` with the quotes); docs: a complete blood-pressure rule (one invariant per
  requirement, tested in `fhir-mcp/tests/bp-rule-test.rkt`), object cells and booleans in SQL, the
  latest-value recipe's number/unit and a patient's name, FHIR versions per step of a Racket
  pipeline, checking FSH examples under `raco test`.

## New users, round 5 (2026-11-09)
The fourth rerun: every task first time, 10–21 calls, no source read. What remained, fixed:
- **A `#lang fsh` typo fails the build** (fsh's reader runs the rule checks; fsh/CLAUDE.md), and
  `exn:fail:operation` is an `exn:fail:user` too, so an uncaught `ensure-valid` prints its message.
- **The trail, finer**: `describe(Type/id/_history)` gives each version's `at` — the source file and
  the line its FSH Instance begins (`source-line`, from the source the Provenance contains); a query's
  result records the file its text came from (`textFile`) and, for SQL, the earlier results it read
  (`reads`); a commit answers the `agent` it names (with a note when the shell left it unnamed); a
  stage WARNS about a literal reference to a resource neither stored nor staged (`dangling-references`).
- **A dropped stage's id is never reused** (kept as `dropped-stage-N`; the rerun found the bug).
- **Rules**: learn://workspace has a tested cookbook (range, unit, not-in-the-future; what is a binding
  or a cardinality instead) and the correction recipe (describe as fsh, edit, stage, commit) —
  `fhir-mcp/tests/bp-rule-test.rkt` runs both. A refusal still quotes the rule, not the value found.
- **Servers**: `serve` prints the store file(s) in use (`opened-store-files`) and its pid; `--log`
  prints one line per request. Docs: `$validate`'s levels, stopping a server, `--workspace` defaults to
  the current directory, `Coalesce` for "never tested", deliberately invalid FSH examples kept apart.

## New users, round 6 (2026-11-09)
The fifth rerun (every task first time, 10–22 calls) found a loophole in our own guide and a few gaps:
- **The guide's blood-pressure rule** checked that SOME systolic was in mm[Hg] (`X.where(…).exists()`),
  so a second one in kPa passed: it is `X.exists() and X.all(…)` now, the guide says why, and
  `bp-rule-test` stages the mixed reading.
- **Capability operation inputs bound to a value set**: `[sex code 1 1 #:binding "<ValueSet url>"]`
  (declare.rkt → `rc-param`'s `binding` → the OperationDefinition's `parameter.binding`, required);
  `validate-inputs` refuses a code outside the expansion (`value-set-codes`, `$expand` through fhir-tx,
  once per url; a value set that does not expand checks nothing). `rc-param` keeps its 5-argument
  constructor (the struct is `rc-param-struct`).
- **`raco fsh check <dir> --context <dir>`** (`check-fsh-project`/`compile-project #:context`): another
  folder's definitions in context, its instances and problems left out — examples meant to fail live
  apart without copying the profile (which made `check .` report duplicate ids).
- **Suggestions**: a qualified CQL name (`Diabetes."Latest Valu"` → `` `Diabetes."Latest Value"` ``)
  and an unknown included function (`unknown function FHIRHelpers.ToStrng (did you mean ToString?)`);
  an FSH unit written bare (`7.1 %` → "a quantity's UCUM unit is quoted"; `hinted` in fsh's parse.rkt);
  a dangling reference's nearest stored id.
- **The trail as a table**: SQL's `trail` view, one row per version a commit wrote (type, id, versionId,
  recorded, agent, reason, source, provenance). `stage drop=all`. `Prefer: handling=strict` makes a
  capability server refuse an unsupported search parameter (400; `current-search-strict?`).
- Docs: the CQL recipe's "No HbA1c", text answers print as text, the shell's `write … text=@file`.
Not done, named: operation canonicals under the server's `#:url` (the
`urn:fhir-capability:operation:<code>` join key is used in several places).

## New users, round 7 (2026-11-10)
The sixth rerun (every task first time) named what still cost a step; each fix has a test doing it:
- **A refusal quotes what it found, at the rule that wrote it.** The validator's invariant issue
  ends with ` (found value.ofType(Quantity) = 300 '/min')` (`found-text`, validate.rkt: the paths the
  rule tests — the consequent of a top-level `implies`, each chain without its final
  `exists`/`all`/… and the `where` it tests — evaluated on the focus and printed compactly: a Quantity
  `300 '/min'`, a Coding `system#code`, an object `{k: v}`). The stage points at the instance's rule
  writing that element (`rule-line`; `fsh:7:` for `* valueQuantity = …`, not the header), errors
  listed once; `raco fsh check` traces it the same way (check.rkt, `tests/invariant-trace-test.rkt`).
- **Server `$validate`**: an Observation POSTed to `/Patient/$validate` is a 400 saying where to send
  it (it was "All OK"; only for operations FHIR defines on Resource, so `$transform`'s content is
  not held to StructureMap); `{}` is no body; a resource given at instance level is the one checked.
  A request's own failure is marked (`refused!`, runtime.rkt) so it is never mistaken for the
  operation's OperationOutcome result (200).
- **Results by name** (fhir-mcp): a run is named by its file (`diabetes.cql` -> `diabetes`), a query by
  `name`; `result://<name>` and SQL's `FROM diabetes` read the latest of the name (saved SQL with
  `r4` read whatever r4 was). `reads` records the numbered result a name meant. Result numbers sort
  numerically (r10 after r9).
- **FML in a pipeline names the rule**: `#lang fml`'s `(transform src #:validate spec)` validates
  the result and raises with each problem at the map rule that wrote the element, or "no rule of
  <group> writes `x`" (fml's `validate-result`; the module keeps its source text, since the quoted
  AST loses positions). `raco fml check --profile` takes an FSH project or a canonical
  (`profiles-from`), applied to results of the profile's type. fhir-examples' intake pipeline uses it.
- Smaller: `write` of FSH notes a profile workspace.yaml's `profiles` does not list (not enforced
  until it is); SQL's unknown column suggests the nearest and lists the named tables' columns; a
  reference parameter takes FHIR's type modifier (`subject:Patient=123`, store/search-index.rkt);
  `_include` on store-backed capability apps documented and tested; CQL explain omits empty
  `retrieves`/`uses`; "must be an integer"; the guide's `bp` view shown and the trail ⋈ history join
  tested from the guide's text.

## New users, round 8 (2026-11-10)
The seventh rerun (every task first time, 11–20 calls) named these; each has a test doing it:
- **A create's id is the server's** (http/router.rkt `without-id`): an id POSTed is ignored, as FHIR
  says; the same id POSTed twice answered a 500 naming `fhir-create!`. PUT creates with a chosen id.
  `POST /$validate` says where `$validate` is served (`served-at`, runtime.rkt).
- **`apply` takes a server's `url`** (fhir-mcp): from the shell each call is a process, so an app `run`
  served is gone with it; `apply(operation, url: …)` POSTs to a server started with `raco fhir-server
  serve`, and an operation found nowhere says so.
- **Refusal evidence follows the rule's structure** (validate.rkt `evidence`, replacing the flat
  selections): `implies` -> its consequent, `and` -> its false parts, `X.where(c).exists()` -> X's
  values when they are values, else `no component matching '8462-4'` (the condition's literals),
  `X[.where(c)].all(p)` -> p's evidence on each failing item by index (`component[0].valueQuantity =
  20 'kPa'`). Selections are named as the JSON names them (`valueQuantity`, `effectiveDateTime`).
  The stage's `rule-line` and fsh's check match a whole path (`component[0].valueQuantity`, or the
  validator's `component.value[x].code` against `* component[0].valueQuantity`), shortening it until
  a rule writes it; "found no …" stays at the instance's header.
- **A Quantity coded in UCUM carries a UCUM code** (validate.rkt `ucum-issues`, through fhirpath's
  `ucum-valid?`): `130 'mmHg'` is a WARNING `` `mmHg` is not a UCUM unit (mercury is written mm[Hg]) ``,
  with the nearest common clinical unit otherwise; a stage lists validation warnings beside its
  errors, at their rules. A warning, because the gate caught it as an error: mCODE's published
  body-surface-area example writes `m^2` (283 -> 282/283 until it was one). Gates unchanged: IG
  validation 260 clean, validator fp 0 / recall 18, published mCODE 283/283.
- **Why nothing was written**: fml's `validate-result` says `(the rule here wrote nothing: its source
  matched nothing in the input)` when the traced rule's element is absent from the result; `raco fsh
  check` says `(no rule of <instance> writes `birthDate`)` for a required element nothing wrote.
- **Results and the trail**: a result name is matched as asked or as kept and in any case
  (`result://a1c-table` reads `a1c_table`, and the answer notes the change); a missing result lists the
  results with their names; `commit stage=latest`; `describe(Type/id/_history)` gives each version's
  `recorded`; `trail.provenance` is `Provenance/<id>`; `check(data: true)` counts `byType`.
- Docs: a route table at the top of the fhir skill; the shell example uses names and `latest`; a
  served app from the shell; `render`'s type; when FHIR versions matter in a pipeline; 140/90 read as
  systolic OR diastolic; why a view's paths use `.first()`.

## New users, round 9 (2026-11-10)
The eighth rerun (every task first time, 12–19 calls); each fix has a test doing what the agent did:
- **What a capability app derives about itself is valid FHIR** (capability/derive.rkt,
  `tests/derived-valid-test.rkt` validates the statement and every OperationDefinition): `drop-absent`
  dropped `#f`, so an OD lost its required `type`/`instance: false`; the OD's `name` is machine-usable
  (`operation-name`: `evaluate-measure` -> EvaluateMeasure, cnl-0); the instance statement carries an
  `implementation` (cpb-2, cpb-14). `(server #:name … #:description …)` (rc-server keeps its six-argument
  constructor, as rc-param did). `raco fhir-validate --fhir-version 4.0.1|5.0.0|6.0.0`, and the version a
  resource names (`fhirVersion`) when none is asked: an app's R6 `/metadata` validates as R6.
- **Messages**: `transform #:validate`'s error names what it held the result to and in which version
  (`invalid against IntakePatient (http://…) (FHIR R5 (5.0.0))`); fsh check cites a profile rule only
  when it imposes the kind of constraint broken (`constraint-kinds`: a cardinality for a minimum, a
  binding for a value set, an assignment for a pattern, an `only` for a type — it cited `* gender 1..1`
  for "femme"); `raco fsh check` prints the canonical it used (the default `http://example.org` too).
- **Workspace**: a `Reference(name)` of no instance (a bare name) is warned with the id it most likely
  meant; staging what is stored unchanged makes no stage; `write(…, enforce: true)` lists the file's
  profiles in workspace.yaml (`enforce-profiles!`); history's `recorded` is the Provenance's (one time,
  as the trail says it); stage answers drop the repeated `target`; CQL explain's `of-type` is
  `patientHas`.
- **`raco fhir-mcp batch [file|-]`**: many calls in one process, one per line, quoted as a shell would
  (`shell-words`), each answer under `### <line>`; every line runs, exit 1 if any failed.
- Docs, each tested: the capability guide's Quantity output and a standalone curl smoke test
  (`tests/capability-guide-test.rkt` runs the guide's block); fhir-examples' intake pipeline laid out as
  a template (`fsh/`, `fsh-invalid/`; the test checks both) with a copy command in fhir-authoring; CQL's
  recipe variations (a window, the last two, their mean). Writing that recipe found a crash: `Take(X
  sort by Y desc, 2)` reads `2` as a second sort item (as cql.g4 does), and `Take` with one argument was
  a `cadr` error; it now says to parenthesize the query.

## New users, round 10 (2026-11-10)
The ninth rerun (every task first time); each fix has a test doing what the agent did:
- **The trail answers what it wrote**: `commit` gives each resource's `version`
  (`Patient/fay/_history/1`) and takes `agent` (`commit … agent="intake desk"`, over
  FHIR_MCP_AGENT and the client's name; the note asking for one shows from `batch` too). A source
  file is named relative to the workspace when inside it, else by its absolute path (`file-label`:
  `../a1c.fsh` named nothing anyone could open). learn://workspace says when a fact happened
  (`effectiveDateTime`, `issued`) versus when it was recorded (the Provenance).
- **Querying**: a search's preview rows are `Type/id` and the columns, no JSON (`describe` gives it);
  CQL explain names a code filter (`code ~ http://loinc.org|4548-4`); every view is also
  `<view>_history` in SQL (the view over every stored version, `history-resources` in mcp/sql.rkt).
- **Errors at the cause**: a capability declaration error is one line at the form
  (`clinic.capability.rkt:7:2: operation: unknown parameter type …`, `decl-error` in declare.rkt; it
  was a syntax error printing the whole form), a lone declaration in a module says the module needs
  its `(server …)`; fsh's `canonical-of` with an unknown name suggests the nearest and lists the
  names; `raco fsh check` names profile rules relative to the current directory; FML's "wrote
  nothing" names the source values the lenient read dropped when that is why.
- **Operation parameters say what they mean**: `[creatinine decimal 1 1 #:documentation "Serum
  creatinine, mg/dL"]` is the derived OperationDefinition's `parameter.documentation` (`rc-param`
  keeps its 5-argument constructor). The capability guide's Quantity output is a real conversion
  (creatinine mg/dL -> µmol/L), tested with the documentation it declares.
- Docs: each language guide shows a `#lang` file and the error Racket gives without the line; a
  `batch -` example with `--workspace`; the store views' columns in the capability guide; dropped
  stage ids are not reused; fhir-authoring runs the intake pipeline's pieces one at a time before
  `main.rkt`, whose template lost requires it did not need (`transform #:validate` loads `$validate`).

## New users, round 11 (2026-11-10)
The tenth rerun (every task first time, 10–16 calls, no source read) found two real defects and a
half-right fix; each change has a test doing what the agent did:
- **A search answers valid FHIR**: a searchset (and history) Bundle carries each entry's `fullUrl`
  (`[base]/Type/id`, a urn:uuid for an OperationOutcome entry) and a `self` link — http/server.rkt's
  `bundle-with-urls`, from the request's Host (the router has no base); it failed bdl-15/bdl-18 under
  the toolkit's own validator. `derived-valid-test` validates a searchset now.
- **No store means a temporary store, not memory** (capability/store.rkt `temporary-store-factory`, the
  module's fallback): the in-memory repository matched parameters by string equality, so
  `patient=Patient/x`, `birthdate=lt1980` and every parameter declared without an expression matched
  every resource or none; it now reports what it cannot apply too (`store-search`). The file is removed
  when the process ends (the default plumber).
- **`(server #:search-handling "strict")`**: every search strict, whatever the client prefers (the app's
  metadata, `strict-search-app?`) — an undeclared `subject` on a research server answered every
  patient's Observations.
- **Inline code subsets**: `#:binding "(http://hl7.org/fhir/administrative-gender)(female;male)"` is
  VCL, turned into FHIR's implicit value set url at compile time (`binding-url`, a VCL that does not
  parse is a declaration error); fhir-server depends on vcl.
- **Paths as given, trail resolvable**: a message names a file as the user wrote it (`argument-file`);
  the Provenance keeps it relative to the workspace or absolute, resolved where the call was made
  (`argument-source`: a bare name relative to the shell's directory was kept bare); history's `at` and a
  result's `file` are shown relative to the current directory when shorter (`shown-path`).
- **Answers for the shell**: hints are written as the shell takes them (`commit stage=stage-2`, not
  `commit("stage-2")`; `call-style`, `call-text`); a table's rows list their keys in column order
  (verbs.rkt `answer-json`); a stage's create no longer repeats `changed: "created"`; `agent=` may be a
  reference (`Practitioner/dr-ng` -> `who.reference`; `trail.agent` reads either).
- **One error for an invalid result**: fml's `transform #:validate` raises `exn:fail:operation` (with an
  OperationOutcome), as `ensure-valid` does, so fhir-authoring's one handler catches both.
- Docs: learn://workspace's "each stored value with where it came from" (a type joined to `trail`,
  tested) and the correction reason reworded; learn://fhir's common UCUM codes (each checked with
  `ucum-valid?`); fhir-authoring's FHIR-version table and what `render` gives for a CQL null; the
  capability guide's strict handling, VCL bindings, temporary store and `urn:` operation canonicals.

## New users, round 12 (2026-11-10)
The eleventh rerun (every task first time, 8–16 calls, no source read, no wrong answer); each fix has
a test doing what the agent did:
- **Declaration errors, all and at their forms**: module-begin checks every declaration before raising
  (`collected`) — a bad interaction and a bad parameter type are two lines, each at its form; a search
  parameter FHIR does not define (decided only when the app is built, from the core package) is
  `study.capability.rkt:3:0: resource Patient: search parameter `birthDate`: … (did you mean
  `birthdate`?)` with every problem of the type (`exn:fail:declaration`, `with-declared-locations`;
  it was a stack trace through store.rkt, and `serve` died without a word).
- **VCL bindings percent-encoded** in the OperationDefinition, as the VCL spec requires
  (`uri-unreserved-encode`); messages show the expression decoded (`shown-value-set`).
- **One path form in the trail**: a source file is kept relative to the workspace up to two levels
  above it (`../src/bad.fsh`), else absolute; history's `source` and `at` are shown alike
  (`shown-display`). Each Provenance target carries the source line that wrote it (an extension,
  `urn:fhir-mcp:source-line`), so SQL's `trail` has an `at` column.
- **Leaner answers**: a change has `errors` only when there are some; `more` only when there is more;
  `describe as=fsh` leaves out the profiles staging claims by itself (workspace.yaml `profiles`); a
  bare reference's suggestion names every near id; answers write `resourceType`, `id`, `meta` first.
- **FHIR JSON as FHIR writes it**: `fhir/serialize/fhir-json` (`fhir-json->string`, `write-fhir-json`
  with `#:indent`, `key-order`); `raco fml --transform` and the intake pipeline print with it.
- Docs: the fhir skill points the Racket route at fhir-authoring's pipeline section (the workspace
  not needed) and names the rules cookbook, the blood-pressure rule, the correction recipe and
  `enforce:=true`; the capability guide's declaration errors, common UCUM codes and decimal inputs
  (a Racket number already); learn://workspace's `trail` column types, `at`, and a view-history ⋈ trail
  join (tested); the CQL recipe adapted to another lab and a yes/no table (run against a workspace).

## New users, round 13 (2026-11-10)
The twelfth rerun (every task first time, 9–17 calls, no source read, no wrong answer); each fix has a
test doing what the agent did:
- **FML: a primitive element takes a primitive** (fml/CLAUDE.md): a Coding assigned to `gender` is an
  error at the rule naming the part that fits (`(a.value.code)`); it was written as an object and
  validation blamed `code.code` with no line.
- **Refusal evidence for a value that is there**: a typed selection (`value.ofType(Quantity)`) that
  fails its condition shows what it holds (`found component[0].valueQuantity = 120 (no unit)`), at the
  rule that wrote it; "no component matching '8462-4'" stays for a list none of whose items match.
- **Capability inputs**: every problem with a request's inputs at once (unknown, missing, mistyped,
  outside a binding or a range: `input-problems`, `typed-inputs/problems`); `#:min`/`#:max` on a
  number (FHIR's minValue/maxValue extensions on the OperationDefinition parameter, `range-problems`);
  a handler that raises answers 500 naming the handler and how to refuse instead; strict search's
  refusal lists what the type does search on (`advertised-search-names`).
- **Messages**: the validator's required-binding error quotes the code (`code `femme` not in required
  value set …`); HTTP answers write `resourceType` first (`fhir-json->string`).
- **The trail**: SQL's `trail` has `source` (the file) and `sha1` apart.
- Docs: the correction recipe writes its file beside the workspace; `init`'s CLAUDE.md and output name
  the shell commands for the guides and tools; fhir-authoring says what `evaluate` returns (`#t`, a
  hash of defines) and that `render` is for printing; `apply url=` needs no workspace; the capability
  guide's ranges and all-at-once input errors.

## New users, round 14 (2026-11-10)
The thirteenth rerun (every task first time, no source read, no wrong answer); each fix has a test
doing what the agent did:
- **One path form in the trail**: history's `source` and `at` are the trail's own (relative to the
  workspace, else absolute — the same text SQL's `trail` has, from any directory), the SHA-1 apart
  (`sha1`); a correction's `at` is the rule it changed (`rule-line` on the first changed path; the
  Provenance target's `urn:fhir-mcp:source-line`, matched by its full versioned reference), not the
  instance's header. `describe ref=Observation/a1[/_history] as=source` answers the FSH that wrote it,
  through its newest Provenance (no id to copy).
- **The shell**: `write text=@../a.fsh` says it keeps a copy (`copied`: later edits go to the
  workspace's file); a refused stage's `next` says how to discard it (`stage drop=stage-3`); `batch`
  marks a failing line in its header (`### [exit 1] …`) and ends with a count naming them.
- **Servers**: `raco fhir-server serve app.rkt --port 0` takes a free port and prints it (serve-app's
  `#:on-listen`; `--port n` as well as the positional port); a port in use is one line, exit 1; the
  banner names the temporary store (it said memory). An app's store is opened lazily (`open-fhir-store
  #:lazy?`: the schema is made by the pool's first connection), so `racket app.rkt` prints the
  statement — now as FHIR writes it, `resourceType` first, indented — and creates no `fhir.db`.
  An operation's input problems are one OperationOutcome issue each, the input in `expression`
  (`inputs-outcome`).
- Docs: fhir-authoring shows `main.rkt` whole (fhir-examples' intake-pipeline-test compares its forms
  with the file) and says every required file starts with its `#lang` line (and the error Racket gives
  otherwise); `raco cql --now` takes a date; the capability guide on `--port 0`, the banner as the
  ready signal and issues per input.

## New users, round 15 (2026-11-10)
The fourteenth rerun (every task first time, 11–16 calls, no source read) found one real defect;
each change has a test doing what the agent did:
- **A bare reference's suggestion names the patient it names**: `Reference(pat-a)` with `Patient/pat-a`
  stored suggested `Patient/pat-b` (`closest-names` leaves the exact name out); an id equal to the
  name now comes first, alone (`bare-suggestion`).
- **The trail**: `describe ref=Type/id as=source` answers the resource's own Instance
  (`instance-block`), the Provenance the whole file; the SHA-1 is all 40 digits; history names its
  fields as SQL's `trail` does (`agent`, not `by`); a change refused for its errors no longer lists
  its dangling references; `stage drop=latest`.
- **Servers**: the banner says the search handling (`search: strict …` / `lenient …`); the guide's
  worked example is strict and its smoke test runs on `--port 0`, reading the url from the banner
  (`capability-guide-test` runs it as written); the WAL files are explained; a value-set error names
  the codes once (`must be female or male, got "other" (value set …)`); input problems come in the
  order the inputs are declared (`in-declared-order`).
- **The Racket route**: the template's `main.rkt` takes `--now`; `raco fml check` names each example
  by its file and says what the results were held to; `raco fsh check` on a folder whose InstanceOf a
  sibling folder defines says `check with --context <dir>` (fsh `with-context-hint`); a CQL error
  about a name is positioned at the name (cql `at-the-name`, in `raco cql`, the `#lang cql` build, the
  editor and the workspace); fhir-authoring says `write-fhir-json` orders the other elements by name.

## New users, round 16 (2026-11-10)
The fifteenth rerun (every task first time, 13–18 calls, no source read, right answers) found one
real defect; each change has a test doing what the agent did:
- **Declaration errors, really at once**: `[age int 1 1 #:min 18]` said only that `#:min` bounds a
  number — the type is checked first now, with the nearest (`int`: "did you mean `integer`?", a
  prefix counts) and the primitives listed (declare.rkt `type-suggestion`); and a search parameter
  FHIR does not define, decided from the core package when the app is built, is checked at expansion
  too whenever other declarations already fail (module-begin `search-param-problems`), so both come in
  one answer.
- **Tables and the trail in one call**: `run`/`query … as=csv columns="Name,Latest Number"` answer the
  rows as CSV with those columns (`as-csv`, `result-csv #:columns`, an unknown column suggested);
  `describe ref=Observation as=trail` is every stored resource of a type at its current version with
  who, when, why and the file and line (`trail-sql`). cql's recipe has `"Above 9"` (`never tested`,
  `yes`, `no`), so the clinic's table is `run … as=csv columns=…`.
- **Refusals that say the fix**: a refused commit lists its errors (it gave a count) and how to drop
  the stage; "found no component matching '8462-4'" adds `: add a component with '8462-4'`
  (`with-missing-hint`); an MCP-style hint names a non-first argument (`stage(drop: "stage-2")`, it read
  as `stage("stage-2")`).
- **Servers' guide**: sub-headings, the operation input/output types, a UCUM code-and-display table.
- **The Racket route**: a quickstart at the top of the fhir skill (copy, the checks, run, `raco test
  tests.rkt` — run as written); the template ships `tests.rkt` (its one gate, run by `raco test -p
  fhir-examples`) and a FHIR-versions note in `main.rkt`; a `#lang` build error names its file
  relative to the current directory (fhir/diagnostic `with-shown-source`); `#:now` takes a date in
  cql's guide too; fhir-authoring says where the language repos are, what `evaluate` returns before
  `render`, and the order of a check report's diagnostics.

## New users, round 17 (2026-11-10)
The sixteenth rerun (every task first time, 12–18 calls, right answers) found one risk and one
defect; each change has a test doing what the agent did:
- **A correction is not undone quietly**: staging the original file again after a committed
  correction answered `140 → 150` as a plain update; the change now warns that it puts back version
  N−1's values on the paths the newest commit changed, naming that commit's reason and how to keep it
  (`reverted-correction`, from the store's history). A stage answers resources stored as they are as
  a count (`unchanged`), not a list burying the change.
- **A decimal is a number too**: `(valueDecimal 57.5)` was refused and `(real->decimal-string v 0)`
  gave "58.", which FHIR refuses — the handler crashed with a hint about refusing inputs. A decimal
  primitive now takes a Racket real (`#:coerce`, `decimal-lexeme` in fhir/primitives), and a 500 from a
  value the handler BUILT says so (`handler-crash-hint`), its regexp left out of the message.
- **Tables**: `describe ref=<Type> as=trail` has the subject, the value and its date beside the
  trail; CSV answers take `sort` (`-Name` descending); a CQL run's rows come in patient order and a
  define answering a few texts is tallied by text (cql `tally`); a wide run answer says how to have it
  as CSV (`table`). `enforce:=true` fills init's commented `profiles:` template (it appended a second
  key). learn://workspace's `bp` view has id, version, date and diastolic, and the 140/90 summary is a
  tested recipe (bp-rule-test runs both as written).
- **Docs**: the capability guide opens with the smallest server (store, two resources, an operation;
  capability-guide-test builds it), the R6 note and the restart loop; the fhir skill's Racket route
  says where to stop and what each of the four files is, and the versions in one sentence; the
  template's `main.rkt` catches `exn:fail:operation?` (exit 1, the message); `raco fsh check`'s
  summary counts in the singular when it is one and its canonical note is one short line.

## New users, round 18 (2026-11-10)
The seventeenth rerun (every task first time, 10–12 calls, right answers) found one real defect;
each change has a test doing what the agent did:
- **A day the calendar lacks is no date** (`fhir/primitives/temporal.rkt` `calendar-problem`): the
  spec's regex allows day 31 in every month, so `birthDate = "1940-02-30"` passed `raco fhir-validate`
  ("All OK") and `raco fsh check`, and CQL computed an age from it. date/dateTime/instant now check the
  day against the month (leap years by 4/100/400); the validator says why (`'1940-02-30' is not a
  valid date (February 1940 has 29 days)`), fsh check at the rule; CQL (literal: a translation error;
  `Date(…)`: a run-time error; `ToDate('…')`: null) and FHIRPath (literal: an error; `toDate()`:
  empty) agree. TCKs unchanged (FHIRPath 1044/1044 and 932/934, CQL 1820/1823).
- **The trail reads more**: `describe ref=<Type> as=trail` has the patient's `name` and a blood
  pressure's components as its `value` (`142 mm[Hg] / 91 mm[Hg]`; it was empty), takes `columns`/`sort`,
  and `ref=Type/id/_history as=trail|csv` is every version of one resource (`trail-sql type [id]`);
  history notes where `source`/`at` are relative to when called from elsewhere; `write`'s `copied`
  names both files from the current directory.
- **`batch`**: a line starting with `!` is expected to fail (`### [failed, as expected] …`; a misspelt
  tool still fails), counted apart in the summary.
- **Capability apps**: a misspelt search-parameter type is said once, with the nearest and the types
  (`tokn`: it was also reported as "a token in FHIR, not a tokn"); a server option given a symbol
  (`#:mode server`) or an unknown option is one line at the value (it was syntax-parse's "expected
  string" and a stack trace); an instance statement without `#:date` is dated when the server
  started (`started-at`, derive.rkt; it was 2025-01-01).
- **`raco fhir new pipeline <dir>`** copies fhir-examples' intake-pipeline template (without compiled/;
  refuses an existing dir) — the docs' copy command was a `racket -e` inside `cp`.
- Docs: the fhir skill opens with a question → recipe table and keeps the Racket quickstart in its own
  last section; its HbA1c example uses 9 % as the CQL recipe does; fhir-authoring has an API card for
  the pipeline, says the mapped Patient needs no id and that `raco make` stops at the first failing
  module (`compilation context...` is the chain of requires); learn://workspace says a stage is all or
  nothing, has a parameterized RuleSet for many readings (tested) and formats means with `printf`;
  the capability guide builds a decimal output from a Racket real and documents a bare-id reference
  search; cql's guide has `Ever Above 9`; `raco fsh check`'s default canonical note is one word.

## New users, round 19 (2026-11-10)
The eighteenth rerun (every task first time, 6–12 calls, right answers, no source read) found two
things close to defects; each change has a test doing what the agent did:
- **FML says which part wrote nothing** (fml/CLAUDE.md): when the rule's source matched but its value
  expression gave nothing (`(a.value.code)` over an answer written as `valueString`), the message
  says so with the value read; it said "its source matched nothing in the input".
- **A correction's source stages again**: `describe ref=Observation/x as=source` of a reading written
  through a parameterized RuleSet answered `* insert Reading(…)` alone, and staging it failed (RuleSet
  not found); the Instance comes with the RuleSets it inserts (transitively) and the Aliases it names
  (`used-definitions`). A create's `at` is its first `* insert` line when it has one (`insert-line`),
  where the values are.
- **Stages**: `describe ref=stages` lists refused stages apart (`refused`, with the call that drops
  them); `stage drop=refused` drops every one with errors.
- **Tables**: a wide run's CSV hint suggests the columns a person reads — text, numbers, booleans, not
  lists or `Type/id` references (`readable-columns`); cql's run summary gives a number define its
  `numbers`, `min`, `max`, `mean` (it read `{"other": 2}`); `describe ref=<Type> as=trail` called from
  another directory ends with a line saying its `source`/`at` are relative to the workspace.
- **Capability inputs**: an `integer` input written as a whole decimal (`60.0`) is that integer; a
  required input absent is `parameter 'x' is required`, naming a misspelt input given in its place
  (`` (`xx` was given: a misspelling of it?) ``).
- **cql**: a null prints as `#<cql:null>` (a REPL showed `(cql-null-type)` in `evaluate`'s hash).
- Docs: the fhir skill has a Racket-in-brief box under its route table (`raco fhir new pipeline`), given
  names in its FSH, rows for "ever above" and 140/90 (systolic OR diastolic), and how `#:store` and
  `--store` relate; the capability guide builds its Quantity output from a rounded real and shows how a
  script takes the id from `Location`; fml's guide filters gender by its code system (tested);
  fhir-authoring says how a hand-written project gets the FSH-examples gate.

## New users, round 20 (2026-11-10)
The nineteenth rerun (every task first time, 8–12 calls, right answers, no source read) found three
slips in round 19's own changes and one older defect; each fix has a test doing what the agent did:
- **The trail CSV is pure CSV**: round 19's `# source and at are relative to …` line after the rows was
  a junk row in a CSV tool, and it printed from inside the workspace too — `ws` and `ws/` compared
  as different directories (`at-root?`, workspace.rkt). History's `paths` note now shows only from
  elsewhere.
- **A correction made through a RuleSet** is at its `* insert` line (`insert-line` for updates as for
  creates); it pointed at the Instance header.
- **The CSV hint names a person's table**: yes/no flags left out when three other columns remain, a
  column with "name" in it preferred to the patient id, columns null for every patient kept
  (`readable-columns`) — for the CQL recipe, `Latest Number,Latest Unit,Latest Date,Above 9,Name`.
- **fsh: a duplicate id's problems at their own instance** (fsh/CLAUDE.md): both instances' errors went
  to the later file.
- **`$validate`'s clean answer names the FHIR it was held to** (`All OK (FHIR R5 (5.0.0))`).
- **`raco fhir guide [topic]`** prints the guides (the same text as `raco fhir-mcp guide`), for the
  Racket route; `raco fml … --transform … --indent` prints indented, as `write-fhir-json` does.
- The template's `tests.rkt` finds the invalid example's line by its text (a copy failed on a
  hard-coded 3).
- Docs: the skill's latest-HbA1c row gives the whole table command and says hand-placed workspace files
  are used; learn://workspace opens with the whole blood-pressure program in order and its correction
  recipe takes `as=source` for RuleSet-written data; the capability guide's stale `#:date` sentence is
  fixed, its smoke test stops the server by the banner's pid (`kill %1` needs one shell), and an input
  options table and the type conversion are stated; the fsh skill says `check` takes every
  subfolder and `.map` file.

## New users, round 21 (2026-11-11)
The twentieth rerun (every task first time, 6–15 calls, right answers, no source read) found one real
inconsistency; the round also found two silent defects while answering the agents' questions. Each
fix has a test doing it:
- **A capability server validates in its own FHIR, R6**: `$validate` and the store's write checks read
  R5 by default and said `All OK (FHIR R5 (5.0.0))` on an R6 server. The app's metadata carries the R6
  core package (`r6-sd-packages`) and `dispatch` sets `current-sd-packages` from it (outside settings
  win); `All OK (FHIR R6 (6.0.0-ballot4))`. capability-guide-test.
- **`write … enforce=true` under a type already listed** wrote a second `Observation:` line; YAML kept the
  last, so the new profile (or the old) was silently not enforced. The new canonical joins the type's
  line, and the reader keeps both when a type is named twice (fhir/lang/workspace). bp-rule-test.
- **CQL without FHIRHelpers compared raw FHIR values**: `Patient.gender = 'female'` answered false for a
  female patient; now a translation error naming the include (cql/CLAUDE.md). cql tests/helpers-test.
- **FHIR JSON in each type's element order** (`fhir/serialize/fhir-json`: the registered tower's field
  order, `_x` after `x`, unknown keys last; by name without a tower): a Quantity reads value, unit,
  system, code. `racket x.fsh|.map|.vcl` prints it indented.
- **`#lang` build errors show the line and a caret** (`raise-diagnostic` reads the source file when it
  can); `raco make` still adds Racket's own `compilation context…` lines.
- **Guides as files**: `raco fhir guide <topic> --blocks` lists a guide's code blocks, `--block N` prints
  one (`raco fhir-mcp guide` too); `raco fhir guide racket` is the Racket route on one page
  (`fhir-mcp/learn/racket.md`; fhir-examples' intake-pipeline-test runs its command blocks as written).
- Smaller: a misspelt interaction gets the nearest (`search` -> `search-type`, a prefix counts); "found no
  subject" says to add a rule for it; the capability guide's smallest server serves `$validate` and its
  decimal outputs are numbers throughout, with one operation using every input option (tested, 57.5);
  learn://workspace's `bp` view matches system and code as the rule does, its `Reading` RuleSet takes no
  unused id, and the correction recipe starts from `as=source`; the CQL guide says how to read an empty
  answer and what needs FHIRHelpers.

## New users, round 22 (2026-11-11)
The twenty-first rerun (every task first time, 10–14 calls, right answers, no source read; three of the
four saved a guide recipe with `--block N`) left small things; each fix has a test doing it:
- **The trail opens from where you are**: `describe ref=<Type> as=trail` called from another folder
  shows `source`/`at` relative to it when the file is there (`paths-from-here!`; SQL's `trail` keeps the
  workspace's form). A created value's `at` is the rule that set it (`* valueQuantity`, else the first
  component), not the Instance header. views-test, skill-batch-test.
- **FHIR JSON in the specification's order, choices included**: the generated schemas list choice members
  last, so `fhir-json` places each element by its core StructureDefinition's snapshot when one can be read
  (`sd-element-order`, sd-index loaded on demand; the schema order otherwise). The shell's answers print
  resources that way too (verbs.rkt `answer-json`): `apply` showed a Quantity as code, system, unit, value.
- **Tables a person reads**: the CQL recipe has `Ever Above 9` beside `Above 9` (latest vs ever: "nobody
  above 9" read as a bug); a run's hint is `run path=… as=csv columns=…` with a name column first; a Quantity
  define is summarised by count/min/max/mean and unit (cql `tally`); an unknown-column hint lists only the
  tables the statement reads (`tables-read`: a column `patient` is not the `Patient` table).
- **Guides**: learn://workspace has the patients view (with a name), the summary by name and one whole
  `readings.fsh` (RuleSet, a Patient, two readings — staged as is in bp-rule-test), and says referenced
  patients should be stored; the fhir skill leads the shell route with one batch of the whole session (run
  as written: skill-batch-test); `--blocks` names each block's section; the capability guide's wait loop
  gives up after 30 s and prints the log, an R4-to-R6 table for common resources, R6's own warnings
  (obs-12); learn://racket's API card reads the input (`json`'s `read-json`), says `#:now #f` is today, and
  says what `raco make` checks and what only `raco fsh check` does.

## New users, round 23 (2026-11-11)
The twenty-second rerun (every task first time, 7–14 calls, right answers, no source read; the server
agent's task now matched the guide's eGFR example, so round 24's asks for a QTc operation instead).
Each fix has a test doing it:
- **One path form in what describe answers**: `describe … /_history` from another folder shows `source`
  and `at` from there, as the trail CSV does (`history-from-here`, `path-from-here`); SQL's `trail`
  keeps the workspace's form (the guide says so).
- **A missing item is placed where it goes**: "found no component matching '8462-4'" is at the last rule
  writing `component`, "add a component with '8462-4' after this line" (`last-rule-line`); "found no
  subject" stays at the header.
- **`stage … keep:=false` checks only**: the same answer, no stage kept (a refusal shown on purpose
  needed `stage drop=refused` after it).
- **Guide blocks by name**: `raco fhir guide <topic> --block <name>` takes the first block whose first line
  has the word (`LatestA1c`, `BloodPressureRule`, `egfr`, a view's `bp`); the docs use names, so a block
  added above does not break a script. One command in the docs: `raco fhir guide`.
- **Tables a person reads**: the CQL recipe's `Latest Result` (`8.9 %`, the value with its unit) replaces
  `Latest Unit`; the run's hint lists a name, then text, then numbers (`Name,Latest Result,Latest
  Date,Above 9,Ever Above 9`, the guide's own table); CQL `explain` explains each define once (`explained:
  "above"` on a second use); the `copied` note is short.
- **Racket route**: `--now` that is not a date is one line (`"01/05/2015" is not a date (2026-01-01) or a
  DateTime`, a user error); FML says when a `where` dropped what the source matched (`its source matched
  1 item, but `where (linkId = 'gender')` held for none (the first: …)`, recorded in transform.rkt
  `source-matches`); learn://racket gives the `main.rkt` shape `tests.rkt` drives and the ~3 s startup.
- Capability guide: the eGFR block is pasted into the smallest server; a create says nothing of
  warnings (validate first).

## New users, round 24 (2026-11-11)
The twenty-third rerun (every task first time, 7–18 calls, right answers, no source read; the server task
was a QTc operation the guide does not contain) found one defect and a gap in our own guide; each fix has
a test doing what the agent did:
- **A search says what it did not apply** (workspace.rkt `run-search`): `Patient?_has:Observation:subject:code=4548-4`
  answered every patient, silently (the store ignores what it cannot apply). The answer now lists
  `ignored` at its top — reverse chaining, chaining, an unsupported modifier, a name the type does not
  search on (with the nearest) — and a `note` that the answer is the search without them;
  `query … strict:=true` refuses such a search (`fhir-search/ignored` over the store, and the file index,
  whose procedure answers `(values resources ignored)`; `search-param-names`). learn://search says so, and
  the skill's table sends "has none" to CQL.
- **The guide's blood-pressure rule wants a number** (`value.exists()` in each component's `where`): a
  unit with no value passed, and the summary's mean would have left the reading out without a word. The
  evidence says `'mm[Hg]' (no number)` (validate.rkt `compact-json`; it printed like a Coding). The guide
  says the rule is about LOINC-coded readings only.
- **`keep:=false` answers say "would create"**, and list every warning (dangling references too);
  `commit` answers the `reason` it recorded; `--blocks` prints the name `--block` takes (`block-name`: an
  FSH entity, a CQL library, a view's `name`), and a name is matched as a block's own name first.
- **Servers**: `(operation $validate)` without its require says which module provides it
  (`capability/op-ref.rkt`, expanded with the body: Racket said `$validate: unbound identifier`); strict
  search's refusal lists `_id, _lastUpdated, _count, _offset, _sort` too; the capability guide has an
  operation with two outputs, one boolean (`$map`, tested), says `#:min`/`#:max` are inclusive and to
  decide on the exact value and round only what is returned; the skill shows curl as the fast call.
- **Racket route**: FML's "where held for none" lists what the tested field held and the nearest
  (`the linkId there: name, gendr — did you mean 'gendr'?`; `where-evidence`, every matched item kept
  in `source-matches`); learn://racket lists the diagnostics API for tests; `init` and its CLAUDE.md
  name `raco fhir guide`; fml's guide writes `raco fml`.
Not done, named: a warning when a CQL library's FHIR version differs from the data's.

## New users, round 25 (2026-11-11)
The twenty-fourth rerun (every task first time, 6–14 calls, right answers, no source read) left one risk
and two missing tools; each fix has a test doing what the agent did:
- **`(server #:references "checked")`** (capability/runtime.rkt `unheld-references`): a create or update
  whose literal reference names a resource of a served type the server does not hold is a 422 naming it
  (a study server stored an Observation of `Patient/nope` without a word); a reference to a type the
  server does not serve, a contained, absolute or urn: one is not decided. Default unchanged.
- **`raco fhir check-files [dir|file …]`** (`fhir/check-files`): every `#lang` `.fsh`/`.map`/`.cql`/`.vcl`
  file compiled on its own in a fresh namespace, each one's problem printed at its line, all in one run,
  exit 1 — `raco make main.rkt` stopped at the first, so three typos took three runs (fhir-examples'
  intake-pipeline-test plants one in each language).
- **The template's `tests.rkt` reads its expectations from the files**: the Instances of `fsh-invalid/`
  and the birth date (the `valueDate` answer, whatever its linkId), so a project of one's own runs it
  unedited (an agent changed it with `sed`).
- **Every guide block has a name**: `block-name` reads a leading `-- name` (or `;; name`) comment and
  the first FSH entity past `Alias:` lines; the workspace guide's SQL blocks are named (`bp-summary`,
  `bp-summary-by-name`, `a1c-trail` …; mcp/sql.rkt's `reading?` skips leading comment lines).
- **Smaller**: `keep:=false` lists dangling references once for the stage (`references`), after the
  errors; `--now` says `write it as 2026-01-01, or 2026-01-01T12:00:00Z` (its examples read as today's
  date); learn://workspace says what `at` points to for each kind of resource; the capability guide's
  UCUM table has heart rate and ECG intervals with their LOINC codes, and says any number is a decimal.

## New users, round 26 (2026-11-11)
The twenty-fifth rerun (every task first time, 4–20 calls, right answers, no source read) found, by
planting mistakes on purpose, two gaps in the capability language; each fix has a test doing it:
- **An operation answers what it declares** (capability/runtime.rkt `output-problems`, for operations an
  app declares inline — `urn:fhir-capability:operation:` canonicals; a registered one is the package's):
  an output the handler gives that `#:out` does not declare (with the nearest), a required one it leaves
  out, or one of another type (`valueString` for a decimal) is a 500 naming each — an undeclared
  `prolonged` was served 200 and the OperationDefinition no longer said what the operation returns.
- **Every mistake of a form at once** (declare.rkt `within-form`/`checked`): a resource's bad interaction
  and its misspelt search-parameter type, an operation's bad `#:in` and `#:out` types, are all said;
  each form raised its first (the round-12 collection was per form).
- **`duplicate field Parameters.parameter`** says the fix (lang-gen/form-syntax.rkt: a repeating field
  takes all its values in ONE form, `(parameter A B …)`).
- **UCUM spellings**: `msec` is `ms`, `bpm` is `/min`, `sec`, `hr`, `lbs`, `degC` … (validate.rkt
  `ucum-spellings`), before the nearest-by-name suggestion.
- **Racket route**: the template's `main.rkt` takes `--now` before or after the file and says a missing
  file in one line (exit 2; fhir-authoring shows it whole, the test compares); `tests.rkt` says what
  `main.rkt` must provide when it lacks `intake`; the fhir skill's Racket section is a pointer to `raco
  fhir guide racket`, the one page.
- Docs: the skill lists `as=csv columns= sort= name= keep:= strict:=`; the guide's 140/90 SQL says in a
  comment that it reads systolic OR diastolic; the capability guide says outputs are held to `#:out`.

## New users, round 27 (2026-11-11)
The twenty-sixth rerun (every task first time, 4–15 calls, right answers, no source read) found a claim
of our own that did not hold and two quiet data-quality gaps; each fix has a test doing what the agent did:
- **The template's `tests.rkt` names its layout at its top** (`profiles-folder`, `invalid-folder`,
  `input-file`, `main-file`) and says in one line when one is not there — "run it as it is" held only
  for the template's own folder names (an agent's `profiles/` got `directory-list: could not open
  directory`); learn://racket says what is required (the `#lang` lines, an invalid example in its own
  folder) and what is the template's choice.
- **A code without its system is said at stage time** (workspace.rkt `systemless-codes`): a blood pressure
  coded `#85354-9` passed the guide's rule (keyed on LOINC) and dropped out of the views without a word;
  each such coding is a warning naming the system its shape suggests (LOINC digits-digit, SNOMED digits).
- **Reverse chaining and chaining are refused** (run-search): answered without them the search listed
  every patient beside a note; `ignored` stays for what a strict search would refuse.
- **Servers**: the smallest server declares `#:references "checked"`; the banner says the store is
  created on the first request when the file is not there yet.
- Smaller: a Quantity or Coding inside an answer reads in FHIR's order (verbs.rkt `answer-json`: an
  explain printed `code, system, unit, value`); the skill shows `explain ref=result://<name>`; fml's
  guide has the text-answer gender rule beside the coded one.

## New users, round 28 (2026-11-11)
The twenty-seventh rerun (every task first time, 7–19 calls, right answers, no source read) found two of
our claims that did not hold; each fix has a test doing what the agent did:
- **A `#lang fsh` file of examples whose profile is in another folder** (fsh/CLAUDE.md): run alone it
  failed with a stack trace through sd.rkt, and `raco fhir check-files` said `ok`. The module now
  raises one line at the Instance's header with where the profile is (`require that module before this
  one, or check this folder with raco fsh check bad --context profiles`); required after the profile's
  module it builds (an InstanceOf found in fhir/registry by name); check-files RUNS each `.fsh` module
  and prints that as a note (`fhir/check-files`).
- **The template's `tests.rkt` takes a `.fml` map** (its last check matched `.map:` only).
- **Smaller**: one unknown operation input beside one missing required input is said as one mistake
  however far apart they are spelt (`(`hr` was given instead: is it this input?)`, runtime.rkt `lone`);
  `raco fhir-mcp call|batch --indent` lays JSON answers out in the answer's own key order
  (`indent-json-text`, mcp-cli.rkt); `--blocks` reads a block's name from the comment after a `#lang`
  line (`;; smallest`, `;; minimal`, `;; clinic`); the rules cookbook has `code-system` (a code without
  its system is refused, a stage alone only warns).
- Docs: the skill's inline SQL batch line (escaped column names, booleans 1/0, empty rows = nobody;
  skill-batch-test runs it), `agent=Practitioner/x`, trail paths in describe vs SQL, write vs a file put
  there; learn://racket's smallest `main.rkt` (run as written in intake-pipeline-test), fhir-authoring
  pointing to it; the capability guide's input types (decimal for measurements), `patient` vs
  `subject` under strict search, the smallest server by `--block smallest`; the bp summary's "both" line.
Not done, named: a handler's output names checked against `#:out` when the module loads (only the
call checks them: the handler is code, its outputs known when it runs).

## New users, round 29 (2026-11-11)
The twenty-eighth rerun (every task first time, 6–20 calls, right answers) found one option that said
what the server did not do and one of round 28's claims that did not hold; each fix has a test:
- **`(server #:fhir-version "4.0.1")` is refused** at the option (declare.rkt): `/metadata` said
  4.0.1 while `$validate` answered R6. A capability server is R6; only its own version is accepted.
- **A misspelt operation input is one issue**: the "required (`hr` was given instead …)" problem
  claims the unknown input, whose own "is not an input" issue is dropped (runtime.rkt `claimed`).
- **The blood-pressure rule refuses `#85354-9`** (`bp-coded`: a 85354-9 coding names LOINC); a
  systolic-only reading coded without its system went through with a warning.
- **`raco fhir check-files`** prints `needs context  bad/bad.fsh — `IntakePatient` is defined in
  …` for an example whose profile another folder defines (it printed "ok … note: … compile error").
- Docs: the skill's rule and correction rows point to learn://workspace's whole-program paragraph,
  SQL as a file first; the capability guide says outputs are checked when an operation runs (call each
  once) and how to choose ids (`update`, PUT); learn://racket's smallest main.rkt names its FHIR
  versions, `.map` or `.fml`, options before the file; fsh's guide says a missing element is at the
  Instance's line; learn://workspace on adapting the rule to another panel.
- The cohort agent's task now differs from the guide's worked example (eGFR below 60, not HbA1c above
  9), so the rerun tests adapting the recipe, not copying it.

## New users, round 30 (2026-11-11)
The twenty-ninth rerun (every task first time; the cohort task now eGFR, not the guide's HbA1c) found a
wrong answer by probing: a CQL quantity literal in a unit that is not UCUM. Each fix has a test:
- **CQL refuses a unit that is not UCUM** (cql/CLAUDE.md): `< 60 'mL/min/1.73m2'` translated, every
  comparison was null, and the recipe's yes/no said "no" for a patient at 48. The suggestion table
  (`ucum-suggestion`: common spellings, then the nearest clinical unit) moved from fhir-validation's
  validate.rkt to `fhirpath/ucum`, one definition for the validator, FSH and CQL; the latest-value
  recipe's `Above 9` answers `unknown` when its comparison is null.
- **`(server #:warnings "refuse")`** (store/validated.rkt `refuse-warnings?`, read from the app's
  metadata): a write whose only problems are warnings (a Quantity in `msec`) is a 422; default stored.
- **`raco fhir-server check <app.rkt>`**: one line per resource and operation, or the mistakes (exit 1)
  — `racket app.rkt` printed 150 lines of CapabilityStatement to say it compiles.
- **A refused check-only stage says its errors alone** (no `references`): two reruns' agents read the
  dangling-reference note beside a rule's refusal as noise (round 25 had listed them; a clean check
  still does).
- **FML: a `where` that held for none is said at its rule's line** (fml/CLAUDE.md), not the nested
  rule's; `raco fhir check-files` leads a needs-context line with the command to run.
- **The template's `tests.rkt` finds a layout of other names** (the one folder declaring a Profile, the
  other holding Instances, the one json naming a QuestionnaireResponse) and says what it used.
- **Batch lines**: `\n` inside double quotes is a newline (inline FSH read `\n` as `n`).
- Docs: learn://workspace's `Reading` block is the RuleSet alone, `readings` the sample file, and a
  `bad-readings` block (the three refusals) is new — `--block` names read `// name` FSH comments; the
  Racket guide opens with what is required when writing your own; the capability guide on `check`,
  `#:warnings`, `patient` vs `subject` beside the smallest server; cql's guide on annotation units.

## New users, round 31 (2026-11-11)
The thirtieth rerun (every task first time, 8–13 calls, right answers; the cohort task now LDL) found no
wrong answer; the one quiet risk left and the small things, each with a test:
- **A run says when a define is null for every patient** (cql/workspace `all-null-notes`, the run
  summary's `notes`), with the units its text compares with — an LDL rule in `'mmol/L'` over mg/dL data
  was null for all three patients and the run said nothing (UCUM converts no molar unit to a mass one).
- **A refusal says what the value is in the rule's unit** (validate.rkt `with-conversion`): `found
  component[0].valueQuantity = 20 'kPa' (= 150 'mm[Hg]')` when the invariant names a unit
  (`code = 'mm[Hg]'`) the found one converts to — so a steward corrects the reading instead of dropping it.
- **Strict search names the other half of `patient`/`subject`** (runtime.rkt `patient-subject-hint`):
  `subject` refused where `patient` is declared says `did you mean patient? it reads the subject when it
  is a Patient`.
- Docs: learn://workspace's whole-program paragraph checks the refused reading with `keep:=false`;
  cql's guide lists the HbA1c-named defines to rename for another lab and `>=`; the fhir skill opens with
  the Racket pointer, gives the server row's first command (`--block smallest`, `check`, `serve`) and
  says which trail view has values; the capability guide's references are R6's; `raco fsh check`'s
  default-canonical note says how to set it.

## New users, round 32 (2026-11-12)
The thirty-first rerun (every task first time, 9–16 calls, right answers; the cohort task now potassium)
found one gap in the UCUM suggestions and one over-reach of round 30's; each fix has a test:
- **`mEq/L` and `IU` get what UCUM writes** (fhirpath/ucum `ucum-spellings`: `meq/L`, `[IU]/L`, …), in
  CQL, FSH and the validator; CQL's error is at the quoted unit (cql error.rkt `at-the-name`). Labs
  write potassium, sodium and chloride in mEq/L; the message pointed at ucum.org.
- **A refused check keeps the references of what passed** (workspace.rkt): round 30 dropped every
  dangling-reference warning when any change was refused, so a passing reading's missing patient took a
  second check. A refused change still says its errors alone.
- **A refusal's non-UCUM unit says what UCUM writes inline** (`130 'mmHg' (mercury is written mm[Hg])`,
  validate.rkt `with-conversion`).
- **The blood-pressure program as one session** (learn://workspace `--block bp-session`, a batch file;
  `block-name` reads `# name`): every file saved from the guide by name, `init`, `batch` — run as written
  in `fhir-mcp/tests/bp-session-test.rkt`. The sample file's block is `readings-sample` (it was
  `readings`, one letter from the RuleSet's `Reading`).
- **`raco fhir new tests [dir]`**: the template's gate alone, saying what it checks (an agent generated
  the whole template for one file). learn://racket's smallest `main.rkt` says a missing file in a line.
- **FML says why a date is unread** (`fhir/serialize/lenient` `drops-message`: `valueDate
  ("1990-02-30") is no date: February 1990 has 28 days`; it said "not a valid value, or not an element").
- Docs: the capability guide on stopping a backgrounded server by the banner's pid.
Not done, named: a lab-neutral, parameterized latest-value recipe (the HbA1c names are listed to
rename); `check --call` and Quantity inputs with unit conversion on capability servers.

## SQL on FHIR where tables are made (2026-11-11)
An audit of where the toolkit flattens FHIR into tables found hand-written JSON SQL doing a
ViewDefinition's job, and under it a load-order defect; both fixed, each with a test doing it:
- **One process, one tower per name** (`fhir/model/registry`): types register by NAME, and the
  sql-on-fhir engine's ViewDefinition model is built over R6 — loading it replaced an R4 workspace's
  Provenance, Observation, MedicationRequest … with R6's, so a correct R4 view was refused (`no element
  MedicationRequest.medicationCodeableConcept`) and R4-only elements read as nothing; which tower won
  depended on what loaded last. `pin-registered-types!` keeps the types registered now against later
  registrations (a new name, ViewDefinition, is still added); the hub pins its tower when it
  configures (`unpin-registered-types!` before loading another). `fhir-mcp/tests/views-test.rkt` fails
  without the pin.
- **The workspace's own tables are ViewDefinitions** (`fhir-mcp/mcp/views.rkt`, run by the
  sql-on-fhir engine like a workspace's `*.view.json`): `trail` is `trail-view` over Provenance (a
  `forEach` over the versioned targets; type/id/versionId by FHIRPath, the reason R4's `reason.text`,
  R5's `why`) — it was ~20 lines of `->>`, `json_each` and string slicing in a SQLite view;
  `describe … as=trail` joins `values-view` (generated per type from the elements the workspace's
  tower gives it: subject, value[x] else components joined by " / ", the first date the type has)
  and `names-view` to it — it was COALESCEs of JSON paths that fitted Observations only.
- **The SHA-1 is its own element**: a Provenance's source is `entity.what.display` (the file) and
  `entity.what.identifier` (system `urn:ietf:rfc:3174`, hex); the display carried both and SQL cut
  them apart. R5 Provenances carry the reason as `why` (R5 has no `reason`).
- **Docs lead with views**: the fhir skill, learn://workspace (the audit queries go through the guide's
  `a1c` view, its JSON read by trail-test), fhir-serving and the capability guide; the JSONB tables
  are the escape hatch for a one-off. Search indexing (SearchParameters), CQL results and the raw
  store views stay as they are: they are not flattening for analysis.

## The store as the codebase; the implementation guide as a language (2026-11-12)
The design is `docs/store-as-codebase.md`: the SQLite store as a CRMI artifact repository (HL7's
Canonical Resource Management Infrastructure 2.0.0, read from its package and guide pages —
status and version rules, manifests, the sixteen repository actions and their operations), the
languages as the text an agent edits, FHIR's own versions, Provenance and transactions as the
version control, git as a mirror of a text export. Built so far, step 0:
- **`sushi-config.yaml` is the seventh workspace language, "ig"** (fsh's `ig.rkt`,
  `ig-workspace.rkt`, `ig-guide.md` — `learn://ig`; fsh/CLAUDE.md). No new syntax: SUSHI's file,
  compiled to the ImplementationGuide that lists what the workspace's other languages define.
- **The workspace reads its guide** (`fhir/lang/workspace` `with-guide`,
  `workspace-implementation-guide`): the canonical, the FHIR version, `dependencies` as packages
  and `global` as profile constraints come from sushi-config.yaml, for every language;
  workspace.yaml keeps the data, audit, parameters, remote writes and models. A fact both state is
  the guide's, with a warning. A dependency `<id>-<version>` is located as fsh locates it
  (`dependency-packages`: also `<id>.tgz` when that package is the version asked for). The hub
  reconfigures when the guide is written, as for workspace.yaml.
- **One reader of the guide file** (`fhir/ig-config`, moved from fsh with `fhir/yaml`; fsh
  re-exports both): the FSH compiler and packer, the ImplementationGuide compiler, the workspace's
  configuration and the staging of artifacts all read the same `ig-config`.
- **A language that composes the others** provides `composes-workspace` (`workspace-composes?`):
  the hub computes it last and again whenever what the earlier languages define changes (its cache
  is keyed by their resources). `fhir/registry`'s `registered-by` enumerates what sources registered.
- `init` ignores `fhir.db` in git (it ignored only the WAL files: `git add .` took a binary that
  could lack the writes still in the WAL).
`fhir-mcp/tests/ig-test.rkt` runs the guide's own session.
Step 1, definitions through stage and commit (CRMI's Submit and Revise):
- **CRMI 2.0.0 is vendored** (`fhir-spec/hl7.fhir.uv.crmi-2.0.0.tgz`; its dependencies are not:
  fsh loads the newest extensions and terminology packages it finds into every project). Its 70
  profiled examples validate against its own profiles (the IG validation gate, 0 false positives).
- **`stage path=sushi-config.yaml` stages the collection** (workspace.rkt `collection-resources`):
  the guide first, then every resource the FSH, CQL, FML, VCL and JSON files define — artifacts and
  examples — one change set; `definitions:=true` stages an FSH file's or text's own definitions.
  Staging a definition without a guide is refused (its version is the guide's).
- **An artifact on its way in** (`mcp/artifacts.rkt`, pure, by CRMI's rule numbers;
  `in-collection`): its status is the collection's (draft when the guide states none — a
  compiler's default `active` is not the author's word), its version, experimental flag and
  publisher the collection's where it states none (3.5); one that states its own version (a CQL
  library) keeps its released state while the collection drafts on; a title and description are
  derived only for languages with no place for them (name; a library's leading comment). These
  authoring rules are for what the workspace's own languages wrote (`authored-language`): a
  definition given as JSON or taken from a result is somebody's published artifact, staged as it
  is. It is held to CRMI's
  Shareable profile of its type through `$validate` with the CRMI package in context (R4; the same
  minimum checked directly otherwise), each missing element saying where it is written. The
  lifecycle (3.1, 3.4): an active artifact does not go back to draft, a retired one does not come
  back, and neither changes content without a new version; retiring changes the status alone.
- **Each version is its own instance**: when another version begins under an id whose stored
  instance is active or retired, that instance is kept as `<id>-<version>` (`archive-of`) in the
  same stage.
- **Which definition a canonical means** (`working-copies-first`, the data source `with-hub`
  sets): a stored artifact a workspace file defines again is left to the file (the working copy,
  found in fhir/registry next); among stored versions of one url the active of the highest version
  answers, else the highest (`current-versions`). Reads by Type/id are the store's own.
  `describe ref=<url>` follows that; `<url>|<version>` names a stored version.
- A stage lists a resource stored unchanged that no longer passes (a rule changed under it) with
  its errors: staging a new rule says which stored examples it breaks.
`fhir-mcp/tests/artifacts-test.rkt` runs the whole sequence.
Quality pass over this work (2026-11-12; behaviour held by the tests above and the full suite):
the guide file had three readers (fsh's ig-config, the workspace's own parse of its facts, the
ImplementationGuide compiler's of dependencies and `global`) — now one; `stage!`'s steps are named
functions (`authored-artifact`, `change-of`, `archive-change`) with no side table; the hub's cache
entry is a struct (`compiled`: files, basis, resources, diagnostics) instead of two keys per
language; ig.rkt threads the instance labels through a fold instead of a mutable counter. One
behaviour corrected with it: the CRMI authoring rules had applied to ANY staged definition, so a
published Questionnaire given as JSON was refused for lacking a title, or turned to draft in a
draft guide. First cut of the hub (`mcp/workspace.rkt`, 2,168 lines, 153 definitions): the nine
functions that read a stage's FSH source as text (where an Instance and its rules are, the block
that stages again, the line an error is about) are `mcp/fsh-source.rkt` — pure, with contracts,
one definition of an entity header (there were three spellings) and the tests they never had.
Step 1, continued — the store alone, and edit (2026-11-12; `tests/artifacts-test.rkt` 5 and 6):
- **The guide read from the store** (`hub.rkt` `stored-guide`, `hub-guide`, `hub-guide-label`):
  with no `sushi-config.yaml` and a store that holds one ImplementationGuide url, its current
  version (the active one, as for any canonical) is the workspace's guide — read as the text it
  is handed back as, so file and store state the same facts (`open-workspace #:guide`, fhir/lang/
  workspace: canonical, FHIR version, dependencies as packages, `global` as profiles; a
  difference from workspace.yaml is a warning naming "the stored ImplementationGuide"). `check`'s
  configuration says where the guide is read from (`guide`). A broken file is still the working
  copy; several stored guides are a warning and none is taken.
- **edit** (`describe.rkt` `artifact-of`, `artifact-text`, `hub-edit!`): `describe ref=<canonical
  | Type/id> as=source` answers a stored definition as the text that states it, and `write
  path=<file> ref=…` writes it as its file (refused under a path of another language): a Library
  as its CQL (its content), the guide as `sushi-config.yaml` — the file its commit kept when that
  states this version and package, else fsh's `implementation-guide->config-text` — the rest as
  FSH without the version, status, experimental flag and publisher the guide gives (stated in the
  text they would no longer follow it). An archived version is written under its own id
  (`unarchived`, artifacts.rkt: the id is its url's last step). The text compiles to what is
  stored: staged unchanged it is "nothing to commit".
- **Definitions are staged under a guide being drafted**: with only a released (active, retired)
  stored guide, a definition's stage is refused with the call that hands the guide back.
- **A Provenance per source file** (`stage.rkt` `collection-sources`; `change` carries its
  `source`): a guide's stage records, for each resource it lists, the file that defines it — an
  FSH file read as text (`fsh-source.rkt` `definition-line`: the entity whose `Id:`, else whose
  name, is the id; `instance-line`), a file of another language asked what it alone defines — and
  the commit writes one Provenance per file (the guide's own first; the answer lists them as
  `provenances`), each target at its line (`lab.fsh:1`). So SQL's `trail` names each resource's own
  file, and **edit hands back the kept text** (`describe.rkt` `kept-text`): for the version its
  commit wrote, the FSH entity that defines it with the RuleSets, Invariants and Aliases it uses
  (`definition-block`; comments included, the file's other entities left out), a library's `.cql`,
  a value set's `.vcl`, a map's `.map`, the guide's file. Written from the resource only where no
  commit kept such a text (an archived release, a definition loaded from elsewhere).
Not yet, named: a definition staged alone in a store-only workspace is not added to the stored
guide's `definition.resource`. (A stored StructureMap with no kept text comes back as the mapping
language since 2026-11-13: `describe.rkt` `map-text`, fml's printer — below.)

Step 2a — pins: which version a canonical means (2026-11-12; `tests/pins-test.rkt`):
- **The pins are CRMI's manifest parameters**: a Parameters resource of `default-canonical-version`
  (any definition), `default-valueset-version`, `default-system-version` (and their deprecated and
  `force-` spellings), each a `url|version`. `mcp/artifacts.rkt`: `pinned-version`,
  `versions-in-force` (one per url: the pinned version when it is stored, else the current one —
  the generalisation of `current-versions`), `guide-manifest`.
- **The guide names its pins as the IG Publisher is told** (`fhir/ig-config`
  `ig-config-expansion-parameters`): `parameters: path-expansion-params: …/Parameters-<id>.json`
  is the Parameters with that id — an FSH instance or a JSON file of the workspace, else the one
  the data holds. fsh's `implementation-guide` contains it in the compiled guide under
  `cqf-expansionParameters` (CRMIImplementationGuide, as CRMI's own example), so a guide read from
  the store brings its pins; a name nothing defines is a warning at its line (`ig-workspace.rkt`).
- **In force for every resolver**: `hub.rkt`'s `hub-manifest` (the call's `current-manifest`,
  else the guide's) decides the view `with-hub` sets as `current-data-source` — among the stored
  versions of a url the pinned one answers; a working copy (a workspace file's definition) still
  comes first. `current-repository` is the data as stored, every version.
- **`manifest` on every tool but write and commit** (`verbs.rkt` `under-manifest`; `data.rkt`
  `manifest-argument`: a Parameters resource, its JSON text, or `Parameters/<id>` the workspace
  defines or stores): one call under other pins — `stage … keep:=false manifest=@pins.json` holds
  a reading to the draft profile, `describe ref=<url> manifest=…` answers the draft.
- **`$resolve`** (`mcp/crmi.rkt`, loaded with the operations): CRMI's operation on its own
  OperationDefinition, read from the vendored package — `canonical`, `resourceType`,
  `manifestParameters` and the version parameters given directly; the version named, else the
  pinned one, else the working copy, the stored version in force, the packages. A manifest
  *library* by canonical is refused, named. It reads the repository through parameters and knows
  no hub.
- `raco fhir-mcp call … key:=@file.json` reads an argument's JSON from a file (an operation's
  inputs, a manifest).
Not yet, named: pins on a dependency PACKAGE's artifacts (the package index resolves an
unversioned canonical to the package in context); the manifest library (composed-of, depends-on);
`X-Manifest` on served repositories; `check-…-version`.

The hub split (2026-11-12): `mcp/workspace.rkt` is now 41 lines — the contracted interface, as
before (verbs.rkt, mcp-cli.rkt and every test are untouched). Under it, each a module along one of
the old file's sections, in dependency order (no cycles): `calls.rkt` (how an answer names the next
call), `json-diff.rkt`, `results.rkt` (a result's name, its answer, its rows as a sorted table, two
results compared) — leaves with contracts and the tests they never had; `hub.rkt` (the Hub: the
structs, opening and configuring, paths, what the files define, the state kept in `.fhir-mcp/`,
results and stages); `data.rkt` (the data read whole, a resource held to the workspace's rules, the
trail written); then one module per verb: `check.rkt` (write, check), `run.rkt` (run, query,
explain, and the hub's own SQL, search and FHIR JSON), `apply.rkt`, `describe.rkt`, `stage.rkt`
(stage, commit; it reads a history from describe, never the reverse). The modules were generated
from the old file form by form (each with its comments), so no definition changed but these: an
unused struct field and an unused function removed, `run-sql` uses `view-names` instead of its
copy. Writing `json-diff`'s tests found a defect: `text` was skipped at every depth, as the
narrative is at the top, so a corrected `note.text` or `code.text` was "unchanged" — the stage said
the resource was stored as it is and nothing was committed. Only a resource's own `meta` and
narrative are left out now (trail-test corrects a note).

## FML as its specification writes it; the printer (2026-11-13)
The user's rule: "Print only the official grammar. My language should match the specified language
as much as possible." fml/CLAUDE.md has the detail ("The specified language; the printer"); in short:
- The specification's text and its formal grammar disagree (the header, url and rule-name quoting,
  string quotes): both are read, the text's form is written.
- Forms the specification has that fml lacked or dropped are implemented (metadata lines, the
  `draft` default, a source's type, cardinality and default, `let` constants, the short form, calls
  with nested rules, bare `share`, backticked names).
- `fml/print` (`fml->text`) writes any map or StructureMap in the specified language only;
  `raco fml --decompile`; fhir-mcp's edit hands a stored StructureMap back as a `.map` file
  (`tests/artifacts-test.rkt` 7). So every workspace language now comes back out of the store as text.
- What fml reads beyond the specification (unparenthesized `where`/`check`, `where` before the
  alias, `share <id>`, `conceptmap`) is a warning at the form from `check-map`; the family's own
  maps, guides and messages are in the specified form. `block-name` (guide blocks) and fml's editor
  outline read the metadata header.

## The store in git; what depends on what (2026-11-13; `docs/store-as-codebase.md` steps 3 and 5, in part)
- **The text export** (`fhir-mcp/mcp/export.rkt`; workspace.yaml `export: export/`, which `init`
  writes; `ws-config-export`). A commit that writes a definition rewrites the directory: the files
  the commits KEPT (each source file a Provenance holds inside the workspace, its newest text, as
  long as it still states a stored resource: the author's own lines), plus one file per current
  definition — and per example the stored guide lists — that no kept file states, written from the
  resource (`<Type>-<id>.fsh|cql|map|vcl`, the guide as `sushi-config.yaml`; describe.rkt's
  `artifact-text`). "Current" leaves out a released version archived beside the next (git has it).
  The directory is never a source (`workspace-files` skips it); only files an earlier export wrote
  are removed (remembered in `.fhir-mcp/export.json`), and `export` naming the workspace itself is
  refused. `raco fhir-mcp export [--check]` writes it, or (CI) says `differs`/`missing`/`stale` and
  exits 1. The law, `tests/export-test.rkt`: the export put back as the workspace's files is
  "nothing to commit".
- **Found by that law**: fsh's workspace support compiled every `.fsh` under the workspace root
  (the data directory and any copy included), so a second copy of a file listed each definition
  twice in the guide. `compile-project`/`check-fsh-project` take `#:files`, and fsh/workspace gives
  the workspace's own (`workspace-files`).
- **Dependencies as CRMI traces them** (`mcp/dependencies.rkt`, pure): the catalogue is DATA —
  `traced-paths`, per type, CRMI's "Dependency Tracing" paths as it writes them (`item..answerValueSet`
  = at any depth of items), `meta.profile` for every resource, the base specification implied.
  `direct-dependencies`, `dependency-closure` (breadth first, each canonical once, the resolver an
  argument; what nothing defines is listed, not followed), `module-definition`, `dependency-rows`.
- **A CQL library states its own** (cql `requirements.rkt`, from the ELM as JSON; cql/workspace's
  Library): each include, codesystem and valueset a `depends-on` relatedArtifact, each retrieve a
  `dataRequirement` (type, the ELM's templateId as profile, the code or value set filter) — what
  CRMI's computable library carries, so tracing reads the resource and needs no CQL.
- **`$data-requirements`** (`mcp/crmi.rkt`, on CRMI's own OperationDefinition): the artifact by
  `url` (+`version`), `id` or as the subject; its closure resolved as `$resolve` resolves
  (`artifactVersion`/`forceArtifactVersion` as pins, else the manifest in force); a
  module-definition Library. `manifest`, `expression`, `parameters`, `checkArtifactVersion` are
  refused, named. **SQL's `dependencies`** (run.rkt `builtin-tables`): one row per stored resource
  and target, so "what depends on X" is a query. `tests/dependencies-test.rkt`.
Not yet, named: `$infer-manifest-parameters`; the impact answer at stage time (dependents
re-checked, results out of date); requirements against a data source's capabilities; the export of
data that is not an example.

## Defects the documentation pass found (2026-11-13)
Rewriting the manuals for a first-time reader meant running every command; about forty things did
not do what a reader would expect. Each fix has a test doing what the writer did. The language
repositories' own are in their CLAUDE.md files (fsh, fml, cql, fhirpath, vcl, sql-on-fhir).
- **What was not checked is said.** A profile a resource claims in `meta.profile` that nothing in
  context defines (or whose base is not there) is a WARNING at `meta.profile[i]`
  (validate.rkt `unchecked-profile-issues`): a Patient claiming US Core, validated with the core
  package alone, was "All OK". `raco fhir-validate --package <name|file.tgz>` (repeatable) puts a
  guide and what it depends on in context, and takes the guide's FHIR version.
- **One reader of packages and their dependencies**: `fhir/package-set` (`package-file`,
  `package-set`, `package-dependencies`, `find-package`, `package-manifest`), moved from
  fhir-server's ig-plan; the validator's command line, the IG server and fsh's dependency lookup
  (fhir/ig-config) use it.
- **Required codes are checked whoever calls.** `$validate` passed the terminology service's
  typed-node closures, which answer nothing when no FHIR version is loaded: `"gender": "florp"` was
  "All OK" from a program that had not required a tower. `tx-member?` takes the resolver itself and
  asks at the JSON level. And a binding the tower has no generated expansion for (a profile's own
  value set, a guide's) is decided from the packages in context (`context-terminology`), so an FSH
  project's `* gender from BinarySex (required)` refuses `#other`. Gates unchanged: IG validation
  330 clean, validator fp 0 / recall 18, corpus 0 over-reported.
- **A required extension is enforced**: a slice of `extension` typed by one extension profile holds
  the entries with that url (`extension-slice-url`, the pin a differential never writes); any
  extension at all used to satisfy `extension contains X named x 1..1`.
- **The terminology service says "cannot say".** `rule-systems-without-content` (service.rkt): the
  code systems a value set selects from by filter or whole, whose content is not here. Such an
  expansion carries FHIR's `valueset-unclosed` extension; `$validate-code` for a code of such a
  system answers false with a message and `x-caused-by-unknown-system` (the reference server's
  parameter), which the validator reads as unknown. `raco fhir-tx` refuses a ValueSet, CodeSystem
  or ConceptMap url no package has (it printed an empty answer, exit 0) and notes an unclosed
  expansion on stderr. Suite 473/553, unchanged.
- **Two definitions, one code**: `build-app` picks an operation's definition by the entry's type
  (`od-for`), so `/ValueSet/$validate-code` is held to ValueSet's inputs (it refused `system`).
- **Servers**: a Bundle's writes are validated as single writes are (`validated-bundle`: a
  transaction with an invalid entry is refused whole, a batch answers that entry 422); a search
  parameter's expression is evaluated one `|` branch at a time (`path-values`: R6's `date` carries
  Appointment's branch unrooted, which failed on an Observation and left every date unindexed); a
  PUT that makes the resource answers 201; `/metadata` lists transaction and batch once; `raco
  fhir-server load` indexes with the core SearchParameters of `--fhir-version` (4.0.1 unless said;
  it used the engine's few built-ins, so a server over the store could not search by birthdate);
  the `serve-ig` and `fhir-tx serve` banners are flushed and name the pid; `raco fhir-lsp serve
  --help` prints usage (it started the server).
- **Form files point at their mistakes**: the generated `#lang` readers read syntax
  (`read-syntax`, codegen `reader-source`; fhir/r6 and sql-on-fhir/model regenerated), and
  `fhir-resource-form` keeps the form as read, so `patient.fhir6:3:36: Patient: "florp" is not in
  the required value set …` (it was located in fhir/kernel/kit.rkt).
- `build-tools.sh` lists what the changed commands load by name (fhir-validate: fhir/r6/types;
  fhir-server: the catalogue reader; sql-on-fhir: the towers and its operations).

## What that pass had left (2026-11-13)
The items the defect pass named as not done, each now done or decided, with a test:
- **`raco fhir-server load --validate [--package <guide>]…`** (server-cli.rkt `validate-before-load!`,
  store/load.rkt `file-resources`): every resource the load would write, a Bundle's entries each on
  their own, held to its type and claimed profiles first; problems as `file: Type/id: error: path:
  message`, warnings printed, one error = nothing loaded, exit 1 (no store is made). Without the
  flag the load checks nothing, as before. `tests/load-cli-test.rkt`.
- **The editor configurations are run in the editors** (`fhir-lsp/tests/editors-test.rkt`): the
  manual's Neovim and Emacs blocks, read out of the manual as written, given to a headless Neovim
  (0.10+) and Emacs (29+) that open the manual's `bp.fsh` — attach, the quoted message at line 5,
  hover, the fix clearing it. Skipped where an editor is not installed (`FHIR_LSP_NVIM`,
  `FHIR_LSP_EMACS` name a binary). Running them found two defects no unit test had:
  - Emacs writes a lock file `.#bp.fsh` (a link to nothing) beside a buffer as soon as it changes;
    fsh's project read it as a source and the whole project failed with "cannot open input file".
    File listings skip dot-files and dot-folders and take only what exists (fsh/project.rkt
    `source-files`, fsh/context-hint.rkt, `fhir/lang/declared` `files-beside`, `fhir/check-files`;
    `fhir/lang/workspace` already did).
  - A mapping-language file had no type findings in an editor (`tgt.gendr` unflagged; `raco fml
    check` flagged it): the server's process has no FHIR version loaded, so every type was unknown.
    fml/support.rkt loads R5 when none is registered, as the `#lang fml` reader does.
  VS Code is not tested: there is no extension of ours to run.
- **sql-on-fhir says what it left silent** (its CLAUDE.md): a JSON view with no `status` runs with
  a warning; a value the lenient read dropped ON A PATH THE VIEW READS is a warning counted over the
  resources (an element the version read lacks, with the `--fhir-version` that reads it; a value that
  is not valid FHIR, with why).
- **vcl**: a workspace problem in a file with a `#lang vcl` line is at its own line (it was one
  early). **fsh**: an instance of a logical model is written to a file named after the Instance, in
  the output folder and in the package (`--pack` wrote every id-less resource to one file).
- **The standalone tools were built and run** (`build-tools.sh`; `tools-smoke-test.sh [dist]` asks
  each of the twelve executables for one real piece of work — 22 checks — with a PATH that holds
  only `dist/bin`, from a scratch folder). The first run passed 19 of 21 and found: the standalone
  `fhir guide` could not load the guides (`fhir/mcp/resources` and the languages' workspace modules
  were not in its `++lib` list), and `serve-ig <ig> --gaps` printed nothing at all for a guide with
  no gap — now `hl7.fhir.us.core: no unmet requirement (…)` on stderr, the rows on stdout unchanged
  (`tests/gaps-cli-test.rkt`). Not in a standalone build, by nature: the capability language's
  guide and apps (they are Racket modules).
- Decided, not changed: a FHIRPath head of another resource type outside a union is an error (HL7's
  suite requires it); the 26 R5 (1 R4) core SearchParameter pairs the static check still refuses are
  the package's own (`date` writes Appointment's branch unrooted) and the store indexes them one
  branch at a time; quantity search does not convert units and string search covers names and
  addresses (read from store/search-index.rkt: the manual's Limits say what the code does).

## Quality, performance and specification pass (2026-11-13)
The pass was run per repository under one brief (baseline and behaviour dump first; HtDP and
Beautiful Racket for the code; a profile before any change for speed; every departure from the
specification fixed, decided against with a reason, or named with what it would take). Each
language repository's CLAUDE.md has its own section; this one is the fhir repository's.

**fhir-server, aligned with FHIR's RESTful API** (https://hl7.org/fhir/http.html; each was a named
Limit of the manual, each has a test doing it):
- **A searchset that is a page says so.** `Bundle.total` is every match, not the page's length
  (`fhir-search/page`: the page and a `COUNT(*)` over the same WHERE, asked only when `_count` or
  `_offset` made the answer a part); `next`/`previous` links are the search with `_offset` moved by
  `_count` (`paging-links`, relative to the base; http/server makes them absolute and puts `self`
  first); `_summary=count` and `_count=0` answer the total alone; `link` and `entry` are left out
  when empty (a search matching nothing answered `"entry":[]`, which is not FHIR JSON).
  `tests/search-paging-test.rkt`.
- **A SearchResult has one reading.** What a repository's search answers was three shapes taken
  apart in three places; it is a stated data definition (a list | `search-result` |
  `search-result/ignored` | `search-page`, the new variant carrying the total) read only by
  `search-facts`, with `with-ignored` for the one transformation (capability/runtime.rkt).
- **Versions on the wire** (`http/conditional.rkt`, pure over headers and the resource's JSON): an
  answer that is one resource carries `ETag: W/"<versionId>"` and `Last-Modified`; a read with
  `If-None-Match`/`If-Modified-Since` the current version satisfies is 304; a PUT, PATCH or DELETE
  with `If-Match` naming another version is 412 and writes nothing. `http/server.rkt`'s `answer`
  is one request answered as a value (a `response`), with no port: `serve-conn` reads, calls it,
  writes — and the tests call it directly. `tests/conditional-http-test.rkt`.
- **410 Gone** for a resource that was deleted (`deleted?`: no current resource, versions kept; a
  repository serving no history cannot say and answers 404); **`POST /{Type}/_search`** with the
  parameters as a form.
- server-cli.rkt's `validate-before-load!` is three functions and a `Finding` (context, one
  resource's finding, the report).
**fhir-mcp, what an agent pays and what a client may run unasked** (the start of "a FHIR
implementation designed to be used by agents" as something measured):
- **Tool annotations** (`mcp/verbs.rkt` `verb-behaviour`, a table; `mcp/tools.rkt` `hinted`,
  `with-hints`): each verb says, in MCP's own terms, whether it only reads (`check`, `explain`,
  `describe`), can replace something (`write`, `apply`, `commit`), is idempotent, and reaches
  beyond the workspace (`apply` always; the others only when the data is a FHIR server —
  `data-remote?`). A client can run the reading verbs without asking its user.
- **Protocol negotiation** (`mcp/server.rkt` `negotiated-version`): 2025-06-18, 2025-03-26 and
  2024-11-05; the server answered 2024-11-05 whatever it was asked.
- **A token budget, ratcheted** (`tests/tool-budget-test.rkt`): the nine tools' definitions are a
  ceiling that only comes down (12,300 bytes; they were 14,041 — and 6 KB thirty rounds earlier,
  which is what this file still claimed). Two repetitions went: the `manifest` property's sentence
  on seven tools, and `run`'s property descriptions repeated on `query` ("as for run").

**A store the size of a hospital's** (2026-11-13; found loading the MIMIC-IV demo on FHIR — 928,935
resources, 813,540 of them Observations, a 4.5 GB store — to run an agent benchmark over it):
- **`raco fhir-server load` reads bulk data** (`store/load.rkt`): `.ndjson` and `.ndjson.gz` (FHIR
  Bulk Data's format), streamed line by line (`call-with-ndjson-lines`, gunzip through a pipe) and
  written in transactions of 2,000 PUTs (`puts-bundle`: ids kept, so references still resolve).
  `tests/load-cli-test.rkt`.
- **A search starts from the index** (`store/search-index.rkt` `exists-in`): each parameter's clause
  was `EXISTS (SELECT 1 FROM <index> x WHERE x.resource_id = r.id AND …)`, which SQLite plans as a
  scan of the type's resources with a probe per row — `Observation?patient=X&_count=1` did not come
  back in two minutes. It is `r.id IN (SELECT x.resource_id FROM <index> x WHERE x.resource_type=?
  AND x.param_name=? AND …)` now: the index is read first. The type is a sentinel in the clause's
  arguments (`the-resource-type`, filled by `clause-args/type`), `_revinclude` reads the same way,
  a sort key names its index (`INDEXED BY`, `owner-index`), and number and quantity values have a
  lookup index. That search: ~2.7 s from the shell (`raco fhir-mcp call`, the process start
  included). The date range with a sort that was still slow then (~6 s), the load itself and the
  indexes are in "Speed, measured on a benchmark", below.

- **A Period is a date** (`store/search-index.rkt` `date-rows`; found by the agent benchmark: "how
  many times did the patient visit the hospital in 2125?" — the search said 0, the data held 2). A
  Period's bounds were read as the parsed value PRINTED (`#(struct:t-datetime …)`), which is no
  date, so no Period was ever indexed: `Encounter?date=…` (and every other Period-valued date
  parameter: `location-period`, a Procedure's `performedPeriod` …) matched nothing and `_sort=date`
  sorted nothing, both silently, while /metadata advertised them. The search oracle could not see
  it — it probes with the values the INDEX holds — and now makes 2468 probes (2446).
  `tests/period-search-test.rkt` (an open period, a zone, both sort orders).

Left, named: `If-Match` is checked just before the write, not atomically with
it; `first`/`last` paging links; `_summary` other than `count`, `_elements`.

## Speed, measured on a benchmark (2026-11-13)
The owner: "Loading this data and running these tests should not have taken nearly this long … I
want to use this benchmark as a measurable baseline for performance improvements." The benchmark is
the MIMIC-IV Clinical Database Demo on FHIR 2.1.0 (PhysioNet, ODbL; 30 `.ndjson.gz` files, 928,935
resources, 813,540 of them Observations — the data FHIR-AgentBench's questions are asked of). It is
not vendored. `fhir-server/bench/store-bench.rkt` measures the same things each time: `sample` (the
first N lines of each file: 61,396 resources at 4,000), `load` (the phases: read, index extraction
in one process, the load itself), `query` (a fixed set of searches and SQL statements about the
patient with the most observations; medians). Compare runs on one machine with nothing else running:
five leftover processes once made every number of an afternoon wrong.

| | before (5a9d601) | after |
|---|---|---|
| load, the whole dataset | not done in 30 min (killed; the first machine) | 3 min 19 s (4,674 /s) |
| load, the sample | 102.2 s (601 /s) | 13.1 s (4,689 /s) |
| a patient's observations, first 10 of 48,554 | 272 ms | 39 ms |
| … of one code (1,362 returned) | 214 ms | 172 ms |
| … from a date on, sorted, first 10 | 3,598 ms | 289 ms |
| a patient's latest observation | 339 ms | 140 ms |
| … of one code | 306 ms | 213 ms |
| every observation of one code, counted | 58 ms | 9 ms |
| SQL: a patient's observations by a JSON path | 1,996 ms | 2,012 ms |
| SQL: the same through the reference index | 93 ms | 56 ms |

Both columns were measured on ONE machine, one after the other, the old code checked out for the
first (the container was replaced during the work by one about 1.4 times slower: indexing a
resource, 118 µs there, is 162 µs here — so a number from another session is not comparable, only
a pair taken together is; on the first machine the whole load took 2 min 15 s before the indexes
carried the id, the sample 9.9 s, and indexing a resource went 202 -> 118 µs). `raco fhir
roundtrip-tck r5` takes 3.5 s (the pool bug below had made its workers take turns).

What was wrong, each found by measuring first (a profile, or timers around the hand-offs):
- **Four workers gave 1.35 times one** (`fhir/parallel`). A worker's answer was written with a
  newline after it; the dispatcher read the datum and left the newline in the pipe, so that
  worker's port was "ready" for ever after. The dispatcher then picked a worker it had only just
  fed and blocked reading its answer for as long as the work took, while the others waited with
  theirs. Messages are fasl now (`send!`, `read-message`: a datum is exactly its bytes; and a
  message of strings reads three to four times faster — the dispatcher's reading is what every
  worker waits on). Every user of `parallel-map` gained (the round-trip corpus, `raco fhir check`,
  example validation in a generated server).
- **A load started its workers 465 times** (once per 2,000 resources, each loading the type tower)
  and gave each resource to them one at a time with the whole catalogue beside it. A **pool**
  (`make-worker-pool`, `pool-map`, `close-worker-pool`) keeps the workers; `#:init` tells each a
  datum once (the export is then a maker of the item function).
- **The loading process did everything but the index rows**: it parsed each resource, wrote it out
  for a worker, stamped it, wrote it out again for the store, and made ~30 SQL statements a
  resource. `store/bulk.rkt`: a worker PREPARES a chunk of the file's bytes end to end (lines,
  JSON, id, meta stamped as version 1, stored text, SHA-1, index rows); this process only writes —
  one SELECT of the version and two INSERTs a resource, index rows 24 to a statement — and a thread
  keeps the next group preparing while one is written, across the files of a load (`bulk-load!`,
  `write-prepared!`, `flush-rows!`). A resource stored before is restamped here (`restamped`). The
  connection of a bulk load (`call-with-bulk-connection`) has a 256 MB page cache and checkpoints
  the log when it has grown; into an EMPTY store the search indexes are built once at the end
  (`drop-indexes!`, `restore-indexes!`: an Indexes value; restored at once when a resource turns out
  to be stored already, and by the schema when a load was killed) and the file is not synced on
  the way. `tests/bulk-test.rkt` holds it to `fhir-update!`: the same resources, history and index
  rows, loaded once and twice, with workers and without.
- **Indexing a resource did the same work for every resource** (`store/fhir-engine.rkt`
  `path-values`): the branches of each search parameter's expression (`path-branches`) and FHIRPath's
  static check of a branch for a type (`branch-applies?`: a quarter of the time) are worked out
  once, for as long as the type registry is what it was (`type-registry-generation`, new in
  fhir/model/registry; fhirpath's `fhir-ancestors` is remembered the same way). `uri` and `code`
  lexemes are checked by a pass over the characters (`pattern-matches?`, fhir/primitives/patterns:
  the regexp took 1.5 µs for a system url; tested equal to the regexps on every string of up to
  five characters over an alphabet with every kind of space).
- **A search asked every condition of its index** (`fhir-search/page`, `clause-forms`): for
  `patient=X&date=ge…` the ids of every Observation on or after the date were collected to be
  intersected with one patient's. An index lookup is an IndexClause now (search-index.rkt: its
  `ids` subquery, the `r.id IN (…)` form, the `EXISTS` form asked of one resource, a rank); the
  engine counts what each finds (to 20,000) and drives from the smallest, asking a lookup that
  finds many more of each candidate instead.
- **Indexes that carry the id** (fhir-sqlite.rkt: `idx_<t>_find`, with `resource_id` last; the old
  `_lookup` ones are dropped when a store is opened, which rebuilds once — 17 s for this store): a
  search reads the ids from the index alone (a page 58 -> 12 ms). The dates' per-resource index
  carries the values (`idx_date_own`: a sort by date and a date condition asked of a candidate).
  A total over one lookup is counted in the index (`WITH m AS MATERIALIZED …`: left to choose,
  SQLite walked the owner index for the DISTINCT, 1.8 s).
- **Without `_sort` the order is the ids'** (it was last_updated then id, which read and sorted
  every match to return ten, and moved under a writer).
- `raco fhir-server reindex <store.db> [--fhir-version]` (bulk.rkt `reindex!`): every stored
  resource's index rows extracted again over the same workers and replaced, in one transaction —
  for a store written before a change to indexing (Period dates, above).
Not faster yet, named: a statement over raw JSON (`resource ->> '$.subject.reference' = …`: 1.9 s
for one patient's observations, 41 ms through the reference index — the store's index tables are not
offered to SQL yet); a count over every resource of a type by a JSON path (2.9 s for 813,540);
a patient's observations of one code (144 ms for 1,362: mostly producing 1,362 resources); the
process start of each shell call. The loading process is now the limit of a load (SQLite and the
hand-offs share one OS thread); the next step there is workers that write shard files to merge
(built on 2026-11-30: "A bulk load's workers write; the store copies", below).

## Data an agent has not seen (2026-11-14)
The FHIR-AgentBench pilot (twenty questions over MIMIC-IV on FHIR, workspace verbs against a plain
REST server: 18/20 against 17/20, about the same tokens) showed where both spent their effort:
learning the data's shape. A search answered ids, ten at a time, its `total` the page's length;
nothing said which codes the data uses or what they are called; a medication's name sat in an
identifier, a stay's kind in an identifier's system. What was built for it, each tested
(`fhir-mcp/tests/data-census-test.rkt` runs them all over one store):
- **What a code is called** (fhir-server, store/search-index.rkt `text-row`, `shared-tables`;
  fhir-sqlite.rkt `fhir_token_text`): a token's index rows bring the Coding's display, its concept's
  text and an Identifier's type text into a dictionary kept once per (type, parameter, system, code,
  text) — rows of no resource, inserted OR IGNORE by the engine's writes and the bulk load (queued
  once per load), emptied and filled again by `reindex`. A token's `:text` modifier
  (`text-clause`) reads it: the codes whose text holds the words (folded, anywhere), then their
  resources in the token index. FHIR asks `:text` for "begins with or is"; this matches anywhere,
  which is what someone looking for "hemoglobin" in "Glycated hemoglobin" needs.
- **A census** (fhir-server, store/census.rkt, pure over the indexes): `store-census` (types and
  counts); `type-census` (per search parameter: a token's commonest codes with their names — or,
  when nearly every value is its own, the identifier systems —, a reference's target types, a
  date's span, a quantity's units, parameters holding the same facts said once; and the elements
  a sample of the resources carries, choice members by their JSON names); `store-find` (where words
  occur: codes called so, code and identifier values, names — with the search that finds each);
  `subject-census` (how many resources of each type name one resource as patient or subject).
- **The workspace** (fhir-mcp): `describe ref=data` and `data/<Type>`; `query language=find`;
  `describe ref=Patient/<id> as=summary` (counts by type, the trail's own records apart, the
  latest encounters); a search answers a PAGE (`fhir-search/page`: 1,000 rows unless `_count`),
  `total` every match, `next` the search for the page after, `_summary=count` the total alone, and
  each row is the resource's digest (mcp/digest.rkt: code, value, effective/date, status, subject,
  encounter … by slot, from the JSON of any FHIR version), its JSON kept in the result; SQL has the
  search indexes as tables (`refs`, `tokens`, `dates`, `quantities`, `numbers`, `strings`,
  `token_text`): "a patient's observations" is a lookup, not a scan of the JSON; a long cell says
  the call that reads it whole, an answer of a row or two is given whole, a CSV cell of FHIR JSON
  is in FHIR's order. The nine tools' definitions stay at 12,300 bytes.
- **Servers**: a searchset's OperationOutcome entry (what the search left out) comes first.
- **Measured, twice** (pilots 2 and 3: the same 20 questions, opus, both arms over the full store;
  the scratchpad's bench/pilot2 and pilot3 RESULT.md): workspace 17/20 then 16/20, REST 18/20;
  precision 0.80 then 0.68 against 0.68; tokens equal. No agent of pilot 2 found the census (the
  workspace guide did not name it); after it led the guide, the server instructions and init's
  CLAUDE.md, every agent of pilot 3 used it and called the Encounter census "the key", and the
  scores did not move: the misses are the questions' own ambiguity ("this hospital stay" that had
  ended), and 20 questions × 4 agents vary by 1-2 answers run to run. One miss was ours: a
  prescription's row showed `authoredOn` as its only date, and the benchmark meant the dispense
  start (now a column, `validityPeriod`). Also from the pilots: workspace search honours
  `_include`/`_revinclude`; a preview says when it is cut; `result://latest`; a dose reads with its
  route; an Identifier reads with its system's last step (`28998349 (encounter-hosp)`); an
  Encounter's row has its identifier and `partOf`; `find` says what refers to a found resource,
  with the search for the referrers.
Not yet, named: a benchmark that can measure this (the whole test split, agents without the
repositories' notes in context — every subagent carried ~240k tokens of them —, several runs per
arm, questions needing joins and counts); `_elements`; chained search; a census
over a FHIR server's data (it reads the store's indexes). (Views kept between processes: done,
next section.)

## A view's rows kept between calls (2026-11-15)
SQL over a workspace view ran the view over the data on every call: over the MIMIC store, a view
of the 17,552 MedicationRequests took ~5 s each time (profiled: reading the typed nodes leniently
~1.2 s and comparing what the read dropped ~0.7 s, the JSON ~0.7 s, the view itself ~0.2 s), for a
statement SQLite answers in milliseconds — and an agent asks one view many statements.
- `fhir-mcp/mcp/view-cache.rkt` (`kept-rows`, `key-of`): a view's rows are written once to
  `.fhir-mcp/views.db` (one table per view and kind, its catalogue `kept`) and read there in place:
  sql.rkt takes a Kept (file, table, columns) where it took a Table, attaches the file (read-only
  on a store's read-only connection) and makes a TEMP view over the table — nothing is loaded. A
  cache that cannot be written answers the rows uncached.
- The key (run.rkt `kept-view`) is everything the rows depend on: the view's text, the FHIR version
  and packages, the data (`data-stamp`: the store's last history rowid — every create and update
  adds one — and the count of the view's type, which a delete changes), the workspace's files
  (a definition a file states is read before the store's) and the engine (`engine-stamp`: size and
  time of the .rkt files of sql-on-fhir, fhirpath, fhir/serialize, fhir/primitives and fhir-mcp's
  mcp/, once per process). Views over files or a FHIR server are not kept: a hub reads a directory
  when it opens, so a stamp of the files on disk could describe rows it did not read.
- `<view>_history` is kept the same way. `tests/view-cache-test.rkt`: kept once, read by a second
  hub, made again after a commit and after the view's text changes, one table per view.
- Measured on the MIMIC store (`count(*)` over the MedicationRequest view): from the shell 5.9 s ->
  1.3 s a call (the process start is most of it); in one process 4.9 s -> 58 ms. The stamp costs
  ~35 ms over the 813,540 Observations.

## Shell calls answered by a warm process (2026-11-15)
A call from the shell cost ~1 s before the tool ran: the dispatch of the `raco` command (~0.2 s), loading the modules
(~0.45 s), reading the workspace with its FHIR version's types and opening its store (~0.35 s). In a
process that has done that once, opening the workspace afresh and answering takes ~60 ms.
- `fhir-mcp/mcp-main.rkt` is now `raco fhir-mcp` (info.rkt): it loads almost nothing, and for `call`
  and `batch` asks the workspace's warm process over a Unix socket (`socket-path`: the SHA-1 of the
  workspace directory, the add-on directory, the collection paths and Racket's version, under
  `<tmp>/fhir-mcp-<user>/`, mode 700); with none, it starts one in the background (`setsid`, its own
  session) and runs the call itself through mcp-cli.rkt, as before. Everything else (serve, tools,
  init, guide, export) is mcp-cli.rkt unchanged; the standalone build still launches mcp-cli.
- `fhir-mcp/mcp-daemon.rkt` (`racket -l- fhir/mcp-daemon <dir>`): one call at a time, each with the
  caller's arguments, working directory, environment and standard input, its output, standard error
  and exit status sent back (`answer-request`: mcp-cli's `call-command`/`batch-command` under
  parameterized ports, directory, environment and `exit-handler`). The commands open a hub per call,
  so files, saved results and stages are read as a new process reads them; what stays warm is the
  loaded modules, the types, the open store and the search catalogue. It stops after
  `idle-seconds` (300) without a call, when the workspace directory is gone, when asked
  (`{stop: true}`), and — checked at each call — when a `compiled` directory of the family changed
  since it started (the call is answered `stale` and runs in the caller).
- `FHIR_MCP_DAEMON=0` keeps every call in its own process; state-test, bp-session-test and
  skill-batch-test set it. `tests/daemon-test.rkt`: two workspaces made alike, the same eleven calls
  through `raco fhir-mcp` with the warm process off and through `answer-request` (results numbered, a stage
  kept and committed, an error, a usage error, a file relative to the caller, standard input, a
  batch): the same output, standard error and exit status (paths, Provenance ids and times aside);
  then the warm process started by a first call answers the second as the first was answered, and
  stops on request.
- Measured (the MIMIC workspace, a SQL statement over a kept view): 1.2-1.3 s a call -> 0.27-0.36 s
  (the first call, which starts it, as before).

## A lenient read is lazy (2026-11-15)
FHIRPath is how the family reads a resource (views, search indexing, invariants, CQL's and FML's
paths, the workspace's queries), and before it can, a resource is read into a typed node. Profiled
on a view of the MIMIC store's 17,552 MedicationRequests (~5 s): reading the typed nodes leniently
~1.2 s, comparing what the read dropped ~0.7 s, the JSON ~0.7 s — the view's FHIRPath ~0.2 s.
- **A lazy node** (`fhir/model/node`: `lazy-fhir`, `fhir-read?`, `fhir-drops`): a lenient read
  (`from-json #:lenient? #t`) answers a node whose fields are read the first time `fhir-fields` asks,
  its nested nodes lazy in turn. A lenient read of an object never fails (a field that does not read
  is left out), so reading it later is the node reading it now: equal (`prop:equal+hash` reads the
  fields), printed as the transparent struct was, written back as the same JSON. A strict read is
  eager as before (its errors are its answer). The `fhir` constructor, `fhir?`, `fhir-type`,
  `fhir-fields`, `fhir-ref`, `fhir-has?` are unchanged; nothing in the family matched on the struct.
  The lenient flag is an argument threaded through the read (a `parameterize` per node cost ~1 µs).
- **What a read left out is recorded on the node** (`serialize/from-json.rkt` `lenient-fields`: the
  keys the type lacks, the values that do not read with their `_key` siblings, a value-less `_key`
  that does not read; a JSON null is not data), and `fhir/serialize/lenient`'s `node-drops` answers
  the Drops from those records — `#:read-only? #t` from the nodes read so far — without writing the
  node back as JSON and comparing (`lenient-drops`, kept: FML's callers use it on small inputs).
- **SQL on FHIR's read log** asks a resource's node for its drops after the view ran
  (`read-log-reads`, `node-drops #:read-only? #t`): what the view read and could not, which
  `unread.rkt`'s chains then filter as before.
- Held to: every resource of the R4 core, US Core, the eCQM data and the MIMIC sample (66,759) and
  of the R5 core and HL7's R5 examples (3,064), read leniently, written back as the same JSON with
  the same `lenient-drops` before and after (a dump, byte-identical); `node-drops` = `lenient-drops`
  on all of them but one R4 StructureDefinition, where the comparison named two `null` placeholders of
  a `_targetProfile` list (not data, by its own rule elsewhere). `fhir/tests/lazy-read-test.rkt`:
  nothing read until asked, a strict read `equal?` to the lenient one and written alike, the two
  drops agreeing with planted mistakes (4,661 checks).
- Measured (one machine): reading the 61,396 MIMIC sample resources leniently 2.5 s -> 0.1 s, and
  2.5 s either way when every node is then read; the MedicationRequest view (uncached, in process)
  4.9 -> ~4.2 s, its typed reading and drops 1.9 -> ~0.9 s; what is left is the JSON (store reads:
  ~1.3 s of the JSON reader, ~0.5 s of SQLite). Search indexing reads nearly all of each resource,
  so it is unchanged (~7 s for the sample, within run-to-run noise).

## JSON and dates read directly (2026-11-15)
With the typed read lazy, reading a resource out of a store was mostly racket/json and date parsing.
- **`fhir/serialize/fast-json`** (`fast-string->jsexpr`, `fast-bytes->jsexpr`, `fast-read-json`):
  scans the string itself — a string without an escape is one `substring`, a number is read from its
  digits as racket/json reads it (exact integers; a fraction or an exponent made inexact by the same
  `n × 10^exp`, the same `safe-exponential->inexact`), an object built from its pairs with
  `make-immutable-hasheq` (a repeated key keeps its last value). It only ACCEPTS one value with JSON
  whitespace around it; anything else (two values, an unknown escape, a lone surrogate, other
  whitespace, a literal run into a name, a malformed number) is racket/json's to read, value or error.
  Used where resources are read in bulk: fhir-server's engine (read, vread, search, history, index
  extraction), bulk load and `load`, the census, `directory->data-source`, fhir-mcp's data and store
  reads. `tests/fast-json-test.rkt`: the same value or the same error message as racket/json over the
  examples and 3,000 package files, 4,000 generated values and 4,000 mutated texts, and the scan reads
  every valid one itself (it caught a slip: a text that is just `false` went to racket/json).
  26,790 MIMIC resources: 870 -> 200 ms.
- **Dates** (`fhir/primitives/temporal.rkt` `full-parts`): the two shapes nearly every value has, a
  full date and a full dateTime with a zone, are read character by character, each field held to the
  range the spec's pattern allows and the day to its month; anything else goes through the regular
  expressions as before (their value or error). Its test compares both ways on the edges (Feb 29, day
  31 of a 30-day month, 0000, 24:00, a second of 60, ±14:00 and ±14:01, nine and ten fraction digits).
- Held to: the 69,823-resource dump (lenient read, written back, drops) byte-identical again.
  Measured: reading the 61,396 MIMIC sample resources and every node of them 2.5 -> 2.0 s; the
  MedicationRequest view uncached 4.9 s (before the lazy read) -> 4.2 -> 3.0 s.

## What the speed work bought an agent (2026-11-15)
The agent pilots (above) were run before the speed work, and 20 questions cannot show it in a score.
So the work was measured on what agents actually DO: the 78 shell commands the four pilot-3 agents
issued (from their transcripts), replayed in order on fresh workspaces over the full MIMIC store, one
machine, back to back, under the code the pilot ran (fhir 9f682fc, fhirpath e24ab32, fsh ee23219, cql
3357306, sql-on-fhir c2a4e46 — built in a copy) and under today's. Every answer is byte-identical
(76 of 78; the other two are `ls -la` timestamps): the work changed nothing an agent reads.

| the 78 commands | old (warm disk) | new, no warm process | new |
|---|---|---|---|
| total | 272.5 s | 199.5 s | 93.3 s |
| `query search` (21) | 40.3 | 37.9 | 13.3 |
| `query find` (8) | 40.7 | 37.7 | 28.1 |
| `query sql` (7) | 55.9 | 16.0 | 6.0 |
| `describe Type/id` (14) | 33.4 | 32.7 | 11.2 |
| a call: median / over 5 s | 2.10 s / 9 | 1.77 s / 3 | 0.61 s / 1 |

(The old code's first, cold-disk run took 319.9 s.) The engine work (views kept, lazy reads, JSON,
parsers) took 73 s off, mostly SQL over views; the warm process took 106 s more, the start of every
call. In the pilot the agents spent 265 s of their 726 s in commands; at a third of that, the same
work takes ~550 s — a quarter less wall time, the same tokens and answers. What is left is model
time, and one slow kind of call: `query find` over a phrase (`"5% dextrose"`, 18.9 s).
The replay: scratchpad `replay/replay.py ARM` and `compare.py` (not vendored, like the store).

## Two third-party agent benchmarks (2026-11-15)
fhir-examples' `agent-bench/` runs FHIR-AgentBench (MIMIC-IV on FHIR; its `evaluation_metrics.py`
unmodified, its litellm calls answered by the claude CLI) and MedAgentBench (the data of its HAPI
image, exported and loaded into our store in 1 min 52 s: 785,902 resources, 1.9 GB against HAPI's
4.2 GB; its `refsol.py`), each item a headless `claude -p` agent in an empty directory. Arms: curl on
a plain FHIR server (HAPI's and ours), the workspace verbs, and MedAgentBench's own one-action-per-turn
protocol against either server. Our server answers the 784 searches its grader makes over the 98
patients with exactly HAPI's resources. Running it found two server defects, fixed:
- **`_format` and `_pretty` are every interaction's** (http/router.rkt `route/format`): MedAgentBench's
  harness appends `&_format=json` to every GET, and the searchset said "search parameter `_format` is
  not supported here: it was ignored". JSON (`json`, `application/json`, `application/fhir+json`, with
  parameters, a `+` decoded as a space) is honoured; anything else is a 406 saying this server writes JSON.
- **A search value the server cannot read is a 400, not an ignored parameter**
  (capability/search-value.rkt; store/search-index.rkt `date-clause`, `number-clause`,
  `quantity-clause`; runtime.rkt's search): `date=ge2023-11-12T10:15:00+00:00` written unencoded
  arrives with a space for the `+`, the date did not parse, and the search answered every
  Observation of the patient as if no date had been asked — the agent reported a value from days
  before the window (HAPI reads it, and answered right). A space where a zone's sign stands is now
  the `+` it was; a date off the calendar (`2125-13-45`, `2024-02-30`: `on-calendar?`) or a number that
  does not read is `search parameter `date`: `…` is not a date: <the forms>`, 400, and the workspace's
  search says the same. `tests/period-search-test.rkt`.

## Fewer calls, fewer tokens: what the benchmarks' misses asked for (2026-11-15)
Sorting the 30 FHIR-AgentBench questions both arms of the baseline missed, and the calls the agents
made (fhir-examples agent-bench), gave four kinds of miss and a cost profile: most of an agent's
tokens are turns (each re-reads ~34k tokens of context), then the guide it read first, then data.
Each change is generic FHIR or generic workspace behaviour, tested:
- **Chained search** (fhir-server `fhir-engine` `unchained`): `medication.identifier=Heparin`,
  `subject:Patient.name=…` — the chain is asked as the search it means and becomes the reference
  (`medication=Medication/a,…`); a target that cannot be searched that way leaves it not applied,
  said. An agent took 12 calls to find a patient's heparin orders through Medication; it takes one.
- **`_profile`, `_tag`, `_security`, `_source` on every type** (ig-params `with-every-type`,
  catalogue format 2): a dataset's kinds of one type (MIMIC: chart events, lab results,
  microbiology tests are all Observations) can be asked for, and the census lists them.
  `raco fhir-server reindex --param <name>` indexes named parameters only (a whole reindex's log
  can be larger than the disk left: MIMIC's took 1 min 29 s for `_profile`).
- **The census** says a reference parameter's few targets by name, and what points at a type
  (`referencedBy`, asked per referring type and parameter through their index: 1 s, where asking
  by target alone read the whole reference index, 20 s).
- **Search rows** (fhir-mcp `digest`, `run` `with-labels`, `results` `shared-cells`): a reference
  to another resource carries its name (`Medication/920f… (63323026201 / HEPA5I / Heparin)`), a
  Quantity's number and unit are two columns (MedAgentBench wanted `94`, agents copied `94 mg/dL`),
  a prescription's `validityPeriod` precedes `authoredOn`, each row has its profile as `profile`,
  and cells every row shares are said once under `every`.
- **A patient as of a time** (`describe ref=Patient/x as=summary asof=…`): the encounters begun by
  then, which were `open` (else "none: no encounter was open"), how many began `later` — "this
  hospital visit" is a question about a time.
- **FSH as the reading format**: `describe ref=result://n as=fsh` is a page as FSH, and a
  resource's FSH names each code system it repeats once (`Alias: $loinc = http://loinc.org`;
  `fsh-aliased`): a 20-Observation page 26.1k -> 16.3k characters, compiled back the same 20
  resources. fsh's decompiler writes a code with spaces as one quoted coding.
- **`raco fhir guide data`** (`learn/data.md`): reading a store on one page, which the benchmarks'
  workspace arms get where the REST arms get their curl lines.
- The REST server's large-search gap to HAPI (the baseline's 2x) is gone with the lazy read and
  the fast JSON reader: a 1,000-Observation page takes about what HAPI's does.
Results: fhir-examples `agent-bench/results/`.

## Compared by tokens (2026-11-16)
The benchmarks are compared by input tokens an item costs (every turn re-reads its context), then
turns; cost last, since prompt caching made the same tokens cost $12.19 in one run and $4.94 in the
next (fhir-examples `agent-bench/report.rkt` leads with tokens, MedAgentBench by task kind too).
By kind, the workspace lost to curl where an answer was "none" (task10: 73k against 38k tokens) or
a patient (task1: 47k against 33k). From the agents' transcripts:
- **An empty search explains itself** (mcp/run.rkt `with-alone`): with the store answering and no
  match, the summary lists what each parameter matches on its own (`patient=Patient/S62…: 4752`,
  `code=A1C: 244`) and says the answer is none, or names the parameter that matches nothing and
  points at `find`. Agents searched five ways (`patient=S…`, `code=http://loinc.org|A1C`,
  `code:text=…`) before believing `rows: []`.
- **A Patient's row carries its identifier** (digest.rkt `type-slots`): finding a patient took a
  second call to read the MRN.
- Harness: each agent works in a short directory of its own (`/tmp/agent-bench/<n>/<id>`, linked
  from the run while it works): under the scratchpad's `…/-home-user/0fe…/` path agents wrote files
  to `…/-home-user-0fe…/` and could not read them back (8 of 300 workspace tasks, 21 of 300 MCP).
  The MedAgentBench prompt's example searched `patient=S…` where the card writes
  `patient=Patient/<id>`, and agents tried both: it writes the card's form now.
Where the tokens are now (round 3, `analysis/tokens.rkt` over the transcripts): on MedAgentBench a
workspace task's tool answers are ~150 tokens; the rest is the ~11k-token context each turn re-reads
(Claude Code's prompt, the benchmark's function list, the card), so turns are what is left to cut.
On FHIR-AgentBench a search answer averaged 2.7k characters, a third of the calls were piped through
`head`/`jq`/`python` (one line of JSON), and the context grows ~4k over a question. So:
- **A table's rows one to a line** (verbs.rkt `row-lines`; `rows` last, after what is said of them
  all): still one JSON text, and `grep`, `head -n` read a row at a time.
- **`raco fhir-mcp --verbs query,describe`** (mcp-cli.rkt `offered`): an MCP client is offered only
  the named tools; every definition is in every turn's context (nine: 12.8k bytes; those two: 3.6k).
  The benchmarks' MCP arm uses it (it only reads; posts and answers are files).
- The card says SQL reads an earlier result (`FROM r2 WHERE …`: count, sum, filter in one call);
  agents did it with a python pass over the JSON.
Measured and not done: rows as arrays (−10%), the type said once (−5%), a legend for repeated long
references (−7%): agents copy `Type/id` from the rows into their answers, so ids stay whole.

## A language against the FHIR it compiles to (2026-11-16)
The owner's thesis: FHIR is the intermediate representation of a family of languages, and a model
should spend fewer tokens and make fewer mistakes in the languages than in the JSON. Measured in
fhir-examples (`results/2026-11-16-dsl-vs-json.md`; `bench.rkt`, `dsl-sizes.rkt`, `edit-bench.rkt`):
- **Sizes, in the model's tokens**: CQL 13% of its ELM, VCL 28% of a compose, FML 52% of a
  StructureMap, an FSH value set 78%, an FSH profile 89%, an FSH instance 96% of compact JSON (as
  the decompiler writes it; 75% as an instance of its profile with aliases). Indented JSON is 31%
  more than compact. The saving is by LEVEL (an expression against its tree), by CONTEXT (what the
  profile fixes, an alias table) and by saying only what CHANGES (an edit as FSH rules: 26 tokens
  against 535 for the whole resource, 50 for a JSON Patch) — not by syntax.
- **Writing a profile from stated requirements**: FSH 1427/1431 facets at 0.9k answer tokens, JSON
  1431/1431 at 1.8k. Before fsh was fixed FSH scored 1202: every loss but a handful was the
  compiler misreading, silently, what a published artifact writes (a canonical with its
  `|version` as Parent, in `only`, `contains`, a binding; a type nothing defines). Correctness
  lives in the compiler and checker, so their defects are the model's errors (fsh/CLAUDE.md, "What
  a model writes").
- **Reading a store** (round 4): workspace and REST level on MedAgentBench (297 and 294 of 300,
  38k tokens a task); on FHIR-AgentBench 118 of 150 at 55k against REST's 109 at 69k. 26 of the 32
  misses are every arm's (15 expect "no answer"); a turn is 11k tokens and a question takes its
  data calls plus two.
Built from that list (2026-11-16, later the same day):
- **A change is the rules that change** (fhir-mcp `fsh-source.rkt` `laid-over`, stage.rkt):
  `stage fsh="Instance: Observation/a1\n* status = #amended"` — an Instance named `Type/id` (no
  FSH name holds a slash) with rules and no `InstanceOf` is laid over the stored resource: its FSH
  (`as-fsh`) then the rules, compiled as any staged FSH, so an assignment replaces and `[+]`
  appends; validated, diffed and committed like any stage, the Provenance holding the rules as
  written. A line of the composed text is mapped back to the text given (errors read `fsh:3:`);
  a resource not stored, or a change that restates `InstanceOf`, is refused at its line. A file
  holding such a change is no source of the workspace (`fhir/lang/workspace` `change-file?`): kept
  beside the sources it was an Instance with no InstanceOf, which broke the project and the stage
  of that very change. No new tool property (the definitions stay under their 12,300 bytes).
  `tests/change-rules-test.rkt`.
- **Data handed back as an author writes it** (describe.rkt `instance-fsh`, fsh's
  `fhir->fsh/of-profile`): `describe ref=Type/id as=source` of data no commit kept a text for
  (loaded, staged as JSON) and the text export's examples are an Instance OF the profile claimed,
  entries by slice, the profile's fixed values not said; it errored ("carries no source text")
  or wrote every value by index. `as=fsh` stays explicit: a reader is shown every value.
- **Rows say what was sampled** (digest.rkt, run.rkt `with-labels`): an Observation's or
  DiagnosticReport's row has `specimen` as the Specimen's type (`PERITONEAL FLUID`, `Blood`), not
  its reference — said once under `every` when a page shares it. Agents opened each Specimen of a
  culture to learn that (the longest call sequences of round 4).
- **Not built, and why**: one call for "the last visit" questions. A recipe joining two named
  searches in SQL was written into the card and taken out: over MIMIC the latest Encounter is an
  ICU stay and the labs point at the hospital stay it is part of, so the blind join answers
  nothing — the second call is orientation the data requires. What removes turns there is still
  open; the closing turn is the harness's.
- The READMEs and the docs front page lead with this: a toolkit for agents on FHIR, the three
  ideas (languages not JSON, say only what changes, checked and traced) and the measurements. Two
  stale Limits went with it: one-step chained search and `_profile`/`_tag` are done; the mapping
  language runs `escape` and `pointer`.

## A question is asked at a time (2026-11-16)
fhir-examples' sorting of FHIR-AgentBench's 30 round-5 misses by cause
(`agent-bench/results/2026-11-16-misses-by-cause.md`) left one defect of ours and nine mistakes of
the agent's, eight of them about time. Each change is generic FHIR or workspace behaviour, tested:
- **A search date with no zone is the day as each record wrote it** (fhir-server
  `store/search-index.rkt`, `store/fhir-sqlite.rkt`). The date index held each value as its UTC
  range alone, and a value without a zone was compared with that: `date=2116-12-17` over readings
  written at `-05:00` answered the evening of the 16th and lost the 17th after 19:00 (an agent
  missed the reading of 23:52). A date row now carries the range as written too
  (`date-row low high local-low local-high`; columns `local_low`, `local_high`, NULL when the
  written range IS the UTC one: no zone, or `Z`). `date-parts` is the one reading of a date text
  (range as written, offset or #f); `date-range` (UTC) and `written-range` come from it. A search
  value WITH a zone is an instant and is compared as before; one without is compared with
  `COALESCE(local_low, low)`/`COALESCE(local_high, high)`, after the same comparisons on the UTC
  columns moved by a zone's reach (14 hours: `written-range-sql`), which is what the by-value
  index is read by. `range-comparisons` is the prefixes as data (it was SQL templates with slot
  lists). The per-resource index `idx_date_own` carries the written range, so a date asked of a
  candidate still reads no row. A store made before this opens with the two columns added and
  that index made again (`add-written-dates!`, `cover-written-dates!`), and answers as it did
  until `raco fhir-server reindex <store> --kind date` (new: every parameter of a kind; the MIMIC
  store, 928,935 resources and 920,000 date rows, took 2 min 19 s). Sorting is by instant, as
  before. No cost in time: on that store the benchmark's dated, sorted search of a patient's
  48,554 observations takes 341 ms, 361 ms with the old clause (one machine, back to back) —
  and answers 48,443, not 48,554: the 111 of the evening before, local time, are not "from that
  day on". The search oracle's date
  probes say `Z` (they are the index's UTC values). fhir-mcp's SQL table `dates` has `local_low`,
  `local_high`. `tests/period-search-test.rkt` (five readings in two zones, with and without a
  zone in the search value).
- **The patient summary says what was open, in a sentence, first** (fhir-mcp `describe.rkt`
  `encounters-at`, `encounters-open`): `describe ref=Patient/x as=summary asof=…` answers `asof` —
  "at <time> NO encounter was open: the last had ended <end>. There is no current stay, visit or
  admission then" (or which were open and since when; how many began after it "and had not
  happened then"). It said `open: "none: no encounter was open …"` after the list of the latest
  encounters, and six agents that had asked for exactly this summary answered a "current stay"
  question from the latest one. Its `next` search ends at the time (`date=le<asof>`). With no
  time named the summary has `current`: the encounters recorded with no end, or "NO encounter is
  open: each has ended, the last <end>" (two of the six questions name no current time).
- **The card** (`learn/data.md`) leads with it: when the summary says no encounter was open, "this visit" has
  no answer; nothing dated after the current time has happened (`date=le…`); "today" is that day
  (`date=2116-12-31`, which the first change makes the record's day). learn://search says how a
  date with and without a zone is read, and no longer says chains are refused (one step is
  followed since 2026-11-15).
- **Measured** (fhir-examples `agent-bench/results/2026-11-16-round4.md`, round 6): the ten
  questions these are about, run three times: six are right every time (the date; five "this
  stay" questions), where round 5 had none of the ten; the other four are the agent's reading
  ("today" taken as an aside, the end of time not applied, "this encounter" with no time named).
  The whole split: 122 of 150 at 57k tokens (round 5: 120 at 56k) — the same questions the
  changes were read from, so a check. One thing the first try taught: an example date in the card
  (`date=le2116-12-31T23:59`) was taken by an agent for the current time; the card writes
  `<the current time>` and `<YYYY-MM-DD>`.
Not built: an `asof` on search itself (every search of a session bounded by one time). It would
be a tenth property on two tools whose definitions are at their byte ceiling, for what one
`date=le…` says.

## A relational schema over FHIR data (2026-11-16)
The owner: "The 3rd party benchmarks are source of truth", and "When given data in a relational
schema that I want to compute against directly, the agent should define the view definitions."
FHIR-AgentBench's answers are SQL over MIMIC-IV's tables (EHRSQL's questions; 15 tables, about 45
columns, 76 templates); its agents get the FHIR export. So the schema's tables are defined over
the store by an agent, and the benchmark's own queries become the test. What the toolkit lacked:
- **A table defined by SQL over the views** (fhir-mcp `sql.rkt` `defined`, `run.rkt` `run-sql`;
  `fhir/lang/workspace` reads `.sql` as the language "sql"). A ViewDefinition reads ONE resource
  type; a schema's `admissions` has the patient's number, which is on the Patient. A workspace file
  `<name>.sql` is the table `<name>`: one reading statement over the views and other such tables
  (a TEMP view made after the tables it names, transitively), so a query written for the schema
  runs unchanged. `run path=x.sql` runs it; a file that is not one reading statement is a problem
  when it is written; a column its views lack is said when the table is used; a view and a `.sql`
  file of one name are refused. `tests/sql-tables-test.rkt`.
- **A kept view's key no longer counts the other views and the `.sql` files** (`definition-files`):
  with every workspace file in the key, an edit to a `.sql` table computed every view again —
  three minutes for a view over the 813,540 Observations (668,862 chart events: 2 min 59 s once,
  5 GB; then 1.4 s a query from the shell).
- **A `.sql` table's rows are kept and indexed** (`view-cache.rkt` `kept-select`, `run.rkt`): when
  every table it reads is kept (views over a store, other such tables), it is computed once inside
  `.fhir-mcp/views.db`, under a key of its statement and of the tables it read, and a table of
  2,000 rows or more is indexed on its columns. As a statement run inside every query, a dictionary
  of items (a GROUP BY over 668,862 chart events) cost 0.8 s a query and the join as much: an
  agent's full check of 2,098 queries took over half an hour. Kept rows are named by the file's
  place in the workspace, so a copy of a workspace with a copy of (or a link to) `views.db` reads
  them. Learned again while building it: the engine stamp counts fhir-mcp's own `mcp/` sources, so
  editing them while another process uses a workspace makes two keys for one view, and the two
  processes drop each other's tables.
- **`raco fhir guide tables`** (`learn/tables.md`): the steps, what goes where (joins, casts and
  renames in `.sql`, which cost nothing to change), a worked example the test takes its files
  from, what goes wrong (a column on another resource, times as the record wrote them).
In fhir-examples (`agent-bench/fab/`): `schema.md` (the schema, in MIMIC's words),
`check-tables.rkt` (the benchmark's train-split queries asked of a workspace, unchanged, each
answer compared; per table, failures grouped by error), `setup-tables.rkt` (the agent that
writes the tables).
**Measured** (fhir-examples `agent-bench/results/2026-11-16-round7.md`): a setup agent defined the
15 tables in 64 minutes (13 views, 15 `.sql` files, 11 KB; 2,074 of the 2,098 train queries give
the benchmark's answer, the 24 others are prescriptions the FHIR export cannot reconstruct); a
second agent added the resource behind each row (`fhir_id`). Question agents answering in SQL over
them: FHIR-AgentBench 144 and 145 of 150 on the development questions (the workspace arm: 122),
145 and 144 on 150 unseen ones, citations at 0.98 precision and 0.9 recall; the tables themselves,
asked the benchmark's own queries, are right for 149 and 150. MedAgentBench: 300 of 300. With
the question prompt's last changes (2026-11-17) the whole test split, 409 questions, scores 400
and 399; the tables are right for 408; the eight missed every time cannot be learnt from the
train split, and that write-up has the plan for them ("Plan for what remains"). That plan
carried out (the tables held to the benchmark's rows and resource ids; an `./answer` command
that runs the query, cites the rows' resources and says what the train split's queries of the
kind would not do, withholding the answer under two of its notes): the whole test split three
times 402, 401 and 402 of 409 as scored, and every question whose recorded answer can be held to
right (fhir-examples' `fab/gate`: PASS; 1202 of 1203, the one an identical answer the
benchmark's judge marked right twice and wrong once), at 45k input tokens and 3.2 turns a
question — the baseline that performance work is compared with. Then (2026-11-18,
fhir-examples `agent-bench/results/2026-11-17-held-out-and-efficiency.md`): on the 274
validation questions nobody had read, 267 of 270 — the misses questions of kinds the train
split lacks, since caught by checks read from the train split (a time selected only where the
question asks when; a first or last row picked from several that differ); and two iterations on
tokens and time, the gate still passing: 29k input tokens and 7.7 s a question (the agent has
the shell tool alone, the time phrases come with the example and not in every turn, and the
session ends when the answer is written with nothing to look at again); then 22k tokens and
6.5 s with the arm's three commands as the three tools of one process and no shell (2026-11-19:
1203 of 1203 in scope over three passes; a call of the model carried 3.3k tokens of shell-tool
definition and runtime system prompt); then 17k tokens and 6.3 s with the prompt holding only
what the first call uses and the tools saying the rest when it is needed (1203 of 1203 again);
then 12k tokens and 4.6 s (2026-11-21, a faster machine: iteration 4's code takes 5.4 s there)
with the names a question gives looked up by the tool that shows the example, the schema given
with it, a note that never changed an answer no longer costing a call, and the agents started
without the hosted session's own reminders (1202 of 1203, the one the judge's); then 10k
tokens (2026-11-22: the list of question kinds and the schema written shorter, 1203 of 1203).
MedAgentBench
by the same moves (its actions as three tools of one process, a prompt of what the first call
uses, what a POST takes said by the tool when one is about to be made): 300 of 300 at 6.2k
tokens and 3.7 s a task, where the workspace verbs from a shell take 40.6k and 6.4 s on the
same machine.
What is left there for
the toolkit is the cold start of a shell call: 0.31 s loading modules and 0.45 s opening a
workspace, half of that the search catalogue a SQL call does not use; and a statement in an
open workspace (200 ms, most of it re-reading the workspace's files for each view). Two
defects the runs found, each with a test that fails without its fix:
- **Kept rows survive a copy and a stray JSON file** (`run.rkt` `definitions-stamp`,
  `states-resource?`): a kept view's key held each definition file's size and time of writing, so
  a copy of a workspace computed every view again, and it counted any `.json` as a definition, so
  an agent writing `answer.json` beside the sources made its next query take two minutes. The key
  holds the files that define something (a JSON file only when it states a `resourceType`) by
  place and SHA-1. `tests/view-cache-test.rkt`.
- **A store being brought up to date can be opened twice** (fhir-server `fhir-sqlite.rkt` `once`):
  three processes opened a store whose date index was being made again (the zone-less date
  change); the first held the write lock for seconds and the others failed with "database is
  locked" after two. A schema change is asked again inside an immediate transaction, so the one
  that waited finds it made, and a writer waits up to a minute (`#:busy-retry-limit 600`).
`learn/tables.md` says to keep the resource behind each row as a last `fhir_id` column
(`tests/sql-tables-test.rkt` reads one back and describes it).
Not built, named: `check-tables` holding a table's `fhir_id`s to the benchmark's resource ids as it
holds answers (the recall misses are three table shapes: transfers cites the Encounter where the
benchmark cites the Location, a microbiology row the test and not the organism, a prescription the
ingredient's Medication); a setup agent told to find what tells `EU OBSERVATION` from
`OBSERVATION ADMIT` (the export keeps only class and priority).

## Every suite run; a false positive only fetched packages showed (2026-11-17)
The owner asked for everything passing before the next performance work. Every package's suite was
run (thirteen packages; all pass, fhir-examples after two fixes of its own) and fhir-examples'
six IGs were fetched (`ig-servers/`, whose test skips an IG that is not there, which is every
machine that did not run its `main.rkt`). One defect showed only with the packages present:
- **An invariant that is false because a reference could not be followed is not decided**
  (fhir-validation `validate.rkt` `rests-on-unresolved?`; fhirpath's
  `current-unresolved-references`). CARIN Blue Button's `provider.all(resolve() is Practitioner)`
  refused the guide's own six ExplanationOfBenefit examples: `resolve()` finds nothing for
  `Practitioner/Practitioner2` (another resource of the server, not contained), `{} is
  Practitioner` is empty, and `all(…)` of an empty criterion is false — a singleton false, which
  the validator reports. It has done so since invariants went on by default (2026-11-05); the
  recorded result was a day older. Now a false of an expression that calls `resolve()` is
  evaluated once more with the misses recorded, and when a reference was looked for and not found
  nothing is reported (fail-open: the cardinal rule). A reference that resolves to something else
  (a contained Organization) is still broken. `validate-test.rkt` has the three cases. Gates
  unchanged: IG validation 330 clean, validator fp 0 / recall 18, corpus 0 over-reported; the six
  IGs of fhir-examples verify with no regression (CARIN: 104 of 104 examples accepted again).

## A statement in an open workspace (2026-11-19)
Found timing the agent benchmark's tool server (fhir-examples `agent-bench/fab/tables-server.rkt`:
one process that opens a workspace once and answers many SQL statements — what the MCP server and
the warm process do too). A statement over fifteen tables took 200 ms where its query takes a
few; a profile put two fifths of it in the kept views' keys, a fifth in making the store's views
and a sixth in looking names up. Each change keeps the answers (`fhir-mcp/mcp/sql.rkt`'s and
`fhir/lang/workspace.rkt`'s tests hold the new ways to the old; the benchmark's 2,098 train
queries over its tables give what they gave):
- **Once a statement** (`mcp/run.rkt` `run-sql`): the workspace's files, the definitions' stamp
  (`definitions-stamp`: it listed the directory and hashed the defining files for EVERY view) and
  each type's data stamp (`stamp-of`); a view's `name` and resource type are remembered by the
  file's text (`view-facts`: each view file was parsed twice a statement).
- **The store's views when named** (`mcp/sql.rkt` `store-views`, `ensure-stored!`): a TEMP view
  per resource type, `resources`, `history` and the search indexes were all made for every
  statement; each is made when the statement, or a table it reads, names it. `resource-types`
  reads the types off the primary key, one at a time (`SELECT DISTINCT resource_type` read all
  930,000 entries).
- **Names by words** (`tables-named`): a name of letters, digits and underscores is looked up
  among the statement's words, read once; it was a pattern compiled and run for each of sixty
  names, for the statement and for every table defined by one.
- **A file's language from its name** (`fhir/lang/workspace` `workspace-language-of`): five
  patterns over the whole path, for every file, several times a statement.
- **The search catalogue when first used** (`mcp/hub.rkt` `open-data`; fhir-server
  `store->data-source #:search-params` takes a procedure): a call that runs SQL never builds it.
Measured, one machine: a statement in an open workspace 200 ms -> 30 to 90 ms (the more tables
defined by statements it reads, the more); the benchmark's `answer` call (four to six statements)
700 -> 360 ms; its whole check of 2,098 queries in one process 609 -> 530 s. A cold shell call is
as it was (1.5 s: loading the modules and the types is what it costs). The engine's sources
changed, so kept views were computed again once (ten minutes for that workspace).

## The validator held to HL7's, case by case (2026-11-22)
fhir-examples' experiment V needed a third party's verdict on whether a resource conforms to a
profile, so HL7's Java validator (validator_cli, offline: `-tx n/a`) judged 741 resources: the 28
published examples of six US Core profiles and 713 copies with ONE change each (an element
removed, a code or its system replaced, a list entry doubled, a value replaced by text, an element
the type lacks). As committed, this validator agreed on 659 (522 of the 583 cases kept apart): it
never refused what HL7's passes, and passed 82 that HL7's refuses. The misses were read on the
sample cases alone (each profile's first example and its changes) and fixed as classes; the
agreement is now 736 of 741 (578 of 583 held out, none of which was read), still refusing nothing
HL7's passes, with every gate where it was (IG validation 330 clean, validator fp 0 / recall 18,
corpus 0 over-reported, the R5 core's invariants 2957/2968). Each has a case in
`fhir-validation/conformance/tests/validate-test.rkt`:
- **Inside an extension.** `Extension` was an opaque type, so nothing in an extension was checked:
  an element the type lacks, a date that is no date, a value of a type that does not exist. An
  extension is walked against the Extension datatype (`fhir/sd/element-index` `extension-index`;
  `type-index` still answers #f for the abstract types) or, when the packages hold the
  StructureDefinition its url names, against that definition (`extension-definition-index`: the
  types its value may take, its slices of nested extensions and their maxima, its bindings). ext-1
  (a value or extensions: one, not both, not neither) is decided on the JSON
  (`extension-content-issues`); it stays out of the FHIRPath invariants.
- **`{}`** is an error (`empty-object-issues`): an element that is there holds something.
- **A code its code system does not have** (`unknown-code-issues`): a Coding whose system the
  packages in context hold WHOLE (content `complete`) with a code that is not one of its concepts
  is an error whatever the binding (case folded when the system is not case sensitive; a system
  nothing defines, a fragment, or a version that is not here decides nothing).
- **A coding's system counts in a required binding** (`member?`): the tower's generated expansion
  holds codes alone, so `active` of any system was Condition's clinical status. A coding is asked
  of the packages in context first; and a code whose system the expansion does not reach is "not
  in the value set" when the value set's definition never names that system (`names-system?`:
  its compose and those of the value sets it includes), and "cannot say" otherwise.
- **A slice told by its value set** (`slice-pins`: a value discriminator on an element with a
  required binding and no pattern — US Core's `Condition.category:us-core`), with membership
  three-valued (`slice-membership`: 'unknown when a value set cannot say, and then nothing is
  reported); and **a slice's maximum** (`slice 'race' allows 1, found 2`).
- **A datatype's own invariants** (`datatype-invariant-issues`): cpt-2, drt-1, per-1 … are on the
  datatype's definition, and an element typed by it does not repeat them. The typed node is
  walked (`node-children`) and each value of a complex datatype is held to its type's constraints
  at its own place (`Organization.telecom[0]`). Over the R5 core package this reports three more
  keys, all warnings and all the package's own (eld-24, eld-25, cod-1).
What the stricter checks found in the family: fsh compiled `extension[race]…` and
`extension[USCoreRace]…` of one instance as two extensions (mCODE's eve-anyperson had two races;
fsh/CLAUDE.md). And what the family's own gates caught in the stricter checks, before anything
was committed: the servers generated from US Core and from mCODE load every conformance resource
of their packages through validation, and 129 of them were refused — each carries the
`structuredefinition-wg` extension with a work group (`cgp`, `cic`) that FHIR 4.0.1's own copy of
that extension's value set does not list. So an extension definition that is a CORE package's
copy (`core-copy?`: its version is the FHIR version's) is held for its shape and its bindings
are left undecided (`bindings-decided?`): those extensions have been maintained in the
extensions package since, and their value sets have grown. And fhir-examples' six fetched guides
(a gate run only AFTER the first commit of this, which was a mistake of order: run
`raco test -p fhir-examples` with the validator's own gates) refused sixteen published examples
of CARIN Blue Button and SDC: the first cut of the rule above read every expansion not marked
unclosed as complete, and a value set that takes a terminology.hl7.org system WHOLE, with that
system's content not in context, expands to the guide's own codes alone and is not marked.
`names-system?` is the rule that holds on both: the 741 cases and those guides.
Not done: an extension definition's own invariants; resource invariants of contained and bundled
resources; the five held-out cases still missed (not read, by the experiment's rule). A risk
that stays, named: the code systems a core package copies from terminology.hl7.org are that
release's snapshot, and a code added since is "not a code of" the copy when no newer terminology
package is in context (no corpus here holds one; the fix for a user is to add the package).

## FHIRPath held to HL7's Java engine (2026-11-23)
The method that found the validator's misses, applied to an engine: fhir-examples' value
experiment H (its `value-experiment/PROTOCOL.md`, `RESULTS.md`, `reference/`). The validator
jar's own FHIRPath engine, driven as a library, and this one were given the same 172,527 pairs
of a published expression (or one continued by a function or an operator) and a published
resource; a fifth of the expressions were read, the rest only counted. Held out, the two agreed
on 85.5% as first measured and 89.1% after three defects of this engine, found in the sample,
were fixed (fhirpath/CLAUDE.md: `toString()` of a complex value raised; `children()` came in a
hash walk's order; `type().name` of a nested element was an internal name). Of the 15,807
held-out differences left, 14,559 are HL7's engine departing from HL7's specification or suite
(no `toDate()`, `single()` and `convertsTo…()` of nothing, a division's digits, `type().name`
capitalised, `resolve()` raising as its command line runs it): set aside, 99.1%. An executable
reference is worth its own agreement with the specification, and here that could be decided
case by case, because there is a text and a suite to appeal to. A second pass opened the
held-out pairs (one more defect of this engine: `hasValue()` of several items; three more of the
reference's) and ran a fresh set nobody read, the same rules over IPS's and mCODE's examples:
142,488 pairs, the same answer on 89.7%, 99.5% with the reference's departures aside, 66 under
no class and none under a class that is this engine's. Part 2, the mapping language, the same
way over the tutorial's maps and sources changed in one small way (887 pairs): held-out agreement
88.0% -> 89.8%, three defects of fml fixed (fml/CLAUDE.md: a text that is no number written into
a number's element; an implicit copy where the target names a variable; `check` tested after
the list mode). Its second pass read the rest (two more fixes: `append`/`truncate` of a complex
value, a check warning for a FHIRPath function that does not exist; one gap named: a `types`
group for a primitive type is never run) and ran matchbox's top-level maps over FHIR resources
as a fresh set: 494 of 667 pairs the same (74.1%), 168 differences under no class — the mapping
engine is not yet covered as FHIRPath is. A third and a fourth pass opened that set, both
engines run as R4 (the version those maps were written for): the six sample maps held two
causes, neither a wrong result here, and did not stand for the other eleven, whose 108
differences were four causes — three this engine's, fixed (fml/CLAUDE.md: `translate` into a
choice element wrote the bare name; a literal given to `copy`/`cast`/`truncate` gave nothing;
FHIR's `memberOf()` was not implemented — it is a FHIRPath function now, answered by the
terminology service given as `%terminologies`, fhirpath/CLAUDE.md). After them: 561 of 667
the same as R4, every difference classed, none this engine's; and HL7's own structure-mapping
tests, the next unread set, 183 of 199. For the mapping language a third of the MAPS is the
wrong sample (a map is one feature); reading by cause covered the set in one sitting.
Part 3, the FSH compiler beside SUSHI 3.21.1 (run as a library, held to SUSHI's own client on
fifty texts) over 2,802 whole texts — SUSHI's importer test inputs, the golden texts, the
guide's blocks, each also changed in one rule line: the same answer on 57.6% as first measured
and the same verdict (error or not) on 75.5% — SUSHI reported an error on 664 texts where this
compiler wrote resources. Read by cause, the sample held ten causes that were this compiler's
and are fixed (fsh/CLAUDE.md: what is written for an entity that states little or for a TU/N/D
flag; a Ratio; and eight kinds of error SUSHI reports — a name that is no value set or code
system, an id that is no FHIR id, a cardinality outside the base's, `contains` without
slicing, an inline extension in a profile, an undefined invariant or Parent), three named and
not fixed, two left open (a quantity's `unit`; required elements, which `raco fsh check`
reports). After: 84.0% and 87.5%, no text on which this compiler alone errs, every IG floor
where it was; 183 of the 1,985 unread texts differ under no class. No difference read was
SUSHI departing from the FSH specification. Next in H, each stated before it is run: the
unread FSH texts opened, SQL on FHIR.

## Views as source text (2026-11-24)
sql-on-fhir gained a source language (its `LANGUAGE.md` and CLAUDE.md): `.sof` files, SQL's clauses
with FHIRPath between them (`CREATE VIEW n WITH (status = 'active') AS SELECT path AS name, (SELECT …
FROM path OR NULL) FROM Patient WHERE …`), each statement compiling to one ViewDefinition and every
ViewDefinition decompiling to one text. So the sixth workspace language now has what the others
have: a text an agent writes, and FHIR as what it compiles to. In this repository:
- `fhir/lang/workspace` `workspace-language-of`: a `.sof` file is language "sql-on-fhir" (as
  `*.view.json` is); sql-on-fhir's workspace support reads either.
- fhir-mcp: `run.rkt` `view-facts` reads a `.sof` file's name and resource type through
  `sql-on-fhir/compile`'s `sof->views` (it parsed every view file as JSON), `view-names` its stem;
  `write`'s description and the server instructions name `.sof` (the tools' definitions are 12,295
  bytes, under their ceiling). `query language=view` takes source text. `tests/sof-test.rkt`:
  written, checked with problems at line and column, run, a table in SQL, asked without a file.
Not done: a `.sof` file that states several views is one table (its first); a stored
ViewDefinition is handed back by edit and the text export as JSON, not yet as `.sof`
(sql-on-fhir's `view->sof` is there for it); a commit's Provenance records a `.sof` source as
`application/json`.

**Its grammar, formally** (2026-12-07; sql-on-fhir's CLAUDE.md, "The grammar, formally"). The
owner asked for the grammar "more formally defined. Maybe with brag and as an altlr file?" The
tokens are regular expressions in data (`parser/lexical.rkt`), and `parser/SqlOnFhir.g4` is
generated from the brag grammar and those rules; the hand-written tokenizer, the brag parser and
ANTLR 4.13.2's generated lexer and parser give the same tokens, the same verdicts and the same
nesting of rules over 8,498 texts (ANTLR is asked in that repository's docs workflow, its jar
pinned by SHA-256). A `.` or `%` with the word after it is one token there now (`MEMBER`);
fhir-mcp's `.sof` tests are unchanged. The pattern, should another language want an ANTLR file:
the tokens as data read by ANTLR's own rules, the file generated by notation alone, and the tool
itself asked through a bridge that only prints.
**What runs is written by hand** (the same day; the owner: "I want the actual parse to be based
on the hand written one for performance. Antlr and brag are means as ways to publish the grammar
and should be shown as equivalent to the faster parser"). sql-on-fhir's parser is
`parser/parse.rkt`, recursive descent with a function to a rule; its brag grammar is loaded by
the tests alone. The parser brag builds from the grammar gives the same tree, token for token,
or refuses at the same token, over 7,085 corpus texts and every sequence of up to three tokens
(52,060); ANTLR's parser nests the rules the same way on the 2,147 it reads and refuses the
other 4,938 at the same token. Tokens to tree for the 166 published statements: 2.7 ms, where
brag took about 346.
**And the same for every language** (the same day; the owner: "I want the same treatment").
fhirpath's, cql's, fsh's and vcl's descent readers only ACCEPTED and handed a text they did not
take — every mistake, and the forms their grammars read two ways — to brag, whose error was the
one reported; the mapping language had no descent reader at all. Now in all six languages the
parser that runs is written by hand, reads every text and refuses what is not the language at
the first token no text could hold there; no program loads a brag grammar; and each brag
grammar is held to its parser by its repository's `tests/descent-test.rkt` (the same tree and
places, or a refusal at the same token: vcl 294,121 texts, fhirpath 41,684, the mapping language
about 43,000, cql 89,876, fsh about 116,000 — the corpora, generated texts, texts with one token
changed, and every short sequence of tokens). `fhir/diagnostic`'s `refusal-diagnostic` makes
the words `exn->diagnostic` made of brag's error ("unexpected comma `,`", "the expression ends
after `(`") from a token. Each language's CLAUDE.md has its section; what they share:
- **A refusal names the right token.** brag names its last token both when that token cannot
  stand and when more is needed after it; the family's old probe (a copy of the last token
  appended) guessed, and guessed wrong where the copy made a sentence (`( ( a )`). The parsers
  know which it is; the tests ask brag exactly (more is needed when a token put after the last
  moves its error past it).
- **Where a brag port was wider than the published grammar, it was narrowed, not imitated.**
  fhirpath, cql and the mapping language let any name, keywords too, be a number's unit (the
  g4s: a calendar word or a string), so `5 is …` and `5 in …` read two ways, and brag's choice
  between two readings follows no rule of the grammar (whichever of its parallel attempts ends
  first: by the parity of a list's length, in one fsh form). cql's alias is a plain name, as
  cql.g4's. Each such change is listed with the texts read differently; no published text is.
- **Where the published grammar itself reads a text two ways** (cql: which query takes a clause,
  which bracket a comma; fsh: `from valueset A and system and where and x`), the parser takes
  the official grammar's reading (ANTLR's: the first alternative, a loop that goes on), and the
  test names and counts those texts instead of comparing them.
- **Measured**: a text with a mistake costs what a right one does (fhirpath: 3,390 short texts
  1.6-2.0 s -> 0.15 s; cql: 433 expressions 1,190 -> 18 ms; fml: a map 290 -> 19 ms for the 58
  corpus maps, right or wrong; fsh: a 112 KB file with a rule cut short at its end 102 s -> 20
  ms; vcl: 2,000 texts 210-360 -> 42-52 ms), and a process's first mistake no longer loads
  brag's tables (30-100 ms).
- ANTLR itself was asked only of sql-on-fhir's generated `.g4` that day. The next ("The
  official grammars asked of ANTLR; tokenizers by hand", below) asks it of every language's own.
A lesson from the same push: `release/family.lock` had fallen behind the languages (its fhirpath
commit had no `fhirpath-procedure`), which nothing shows until a push touches the release
machinery (`build-tools.sh` did) and the wheels workflow installs at the lock: all three wheel
jobs failed at the install. Run `release/lock-family.sh` when a foundation change needs a new
export of a language, and commit the lock with it.

## The docs workflow, read (2026-11-24)
`.github/workflows/docs.yml` is the one place the family is installed from nothing, and its `main`
build failed from 2026-11-08 to 11-24 unread: the published site (oloveluck.github.io/fhir) stood
at the commit before fhir-mcp began to depend on `sql-on-fhir`, which the install step did not
name (`raco pkg install: cannot find package on catalogs`), and behind that a later step ran
`fhir-mcp/tests/tools-test.rkt`, deleted when the nine verbs replaced the per-operation tools.
Both fixed (sql-on-fhir's repository installed; that step runs verbs.rkt, the tool budget, the
workspace test and the `.sof` test). `fhir/tests/workflow-test.rkt` holds the two facts before a
push: every family package an info.rkt here depends on is one the workflow installs, and every
file the workflow names exists. After a push to `main`, LOOK at the run: a green local suite says
nothing about a fresh install.
The first run that got past the install failed further on, on something no run here could show:
the runner is not root. fhir-mcp's workspace test stages FSH in a workspace under `/var/tmp`, and
fsh's hint for a name a folder BESIDE the project defines listed every sibling folder — one of them
a systemd service's private folder, closed to the runner (`could not open directory … Permission
denied` where the not-found message belongs). Fixed in fsh (its CLAUDE.md, "A folder beside the
project that cannot be read"). This container runs as root, which reads anything, so the workflow's
test steps were then run as an unprivileged user with a closed folder in the temporary directory
(`setpriv --reuid=65534 --regid=65534 --clear-groups`, `HOME` and `TMPDIR` of its own, a readable
copy of the add-on directory as `PLTADDONDIR`): that is the nearest thing here to the runner.

## From Python, and from any other language (2026-11-25)
The owner: people who use Python will want to use this easily, without Racket; and "I could do the
same thing later for typescript". So the split is a shared part and thin clients.
- **`fhir-api`** (a package here): one process answering function calls as JSON lines.
  `api/functions.rkt` is the table — twelve functions (compile, run, query, explain, fhirpath,
  translate, decompile, validate, transform, operation, guide, version), each a row of name,
  summary, Params (name, type, required?, doc), what it answers, and its procedure. The server
  dispatches from it and holds a call's arguments to it (`argument-problems`);
  `functions-json-text` writes it as JSON Schema with keys in name order, kept as
  **`clients/functions.json`** (cli-test fails when the file is not the table).
  It is a second hub: built on fhir-mcp's (`hub.rkt` gained `use-data!` — the same workspace over
  other data — and `hub-defined`), so each language is reached through its `<id>/workspace` and
  search, SQL over views and operations come with it. A PROJECT is `files` (name -> text, written
  under the session's temporary directory once per content: its key is the SHA-1 of names and
  texts; eight are kept open) or a `directory`; DATA is resources in the call, or a string (a
  directory, a JSON file, a store, a server's url). A process reads ONE FHIR version
  (`--fhir-version`); a project that states another is refused before its tower could be loaded.
  Problems IN a source given to compile or translate are answers (diagnostics, the source by its
  name in the project); an error is a call that could not be answered (-32601, -32602, -32000 with
  `data.diagnostics` or `data.outcome`). What a library prints goes to stderr, never the protocol.
  Found building it: `$transform` does not check a map (`tgt.gendr = g` wrote a `gendr`): the
  function checks first and refuses at the rule; FHIRPath's renderer gives a date as the literal
  `@1980-02-28`, the function as FHIR JSON writes it; a `.map` beside FSH is defined by fsh's
  project and by fml's support (listed once).
- **`clients/python`** (`fhir-toolkit`, import `fhir_toolkit`; the name was free on PyPI on
  2026-11-25; nothing is published). `generate.py` writes `_functions.py` from the table (a method
  a function, docstrings from the table's words; `--check` in CI); `_server.py` finds and starts
  the process (the command given, `FHIR_API_COMMAND`, the executable a wheel carries, `fhir-api`
  on the PATH, `raco fhir-api`), one call at a time under a lock, a dead process started again;
  `toolkit.py` is the convenient layer (`Toolkit`: fhirpath, validate, fsh, cql, view, sql, search,
  expand, transform, decompile, translate, compile/check/run/query/explain, operation; `Project`;
  `raw` = the generated functions), `results.py` (`Table.to_pandas()`, `Compiled`, `Outcome`),
  `errors.py` (`FhirError` with `Diagnostic`s). Tests are unittest (no dependency):
  `tests/test_toolkit.py` (the generated methods held to the table; every method against the
  server; R5 as a second process; a process killed; another protocol refused) and
  `tests/test_readme.py`, which RUNS the README's examples and compares what they print — the
  manual (`fhir-api/scribblings/fhir-api.scrbl`) reads its examples from that README, and its
  function list from the table, so neither can drift.
- **A wheel that needs no Racket**: `./build-tools.sh dist fhir-api` (the script takes tool names
  now; `fhir-api` is its thirteenth, with what the hub loads by name), then
  `clients/python/build_wheel.py dist` copies the build into the package as `_bin`, builds, tags
  the wheel for the platform and removes the copy. Measured here: the build is 153 MB (59 MB of
  it every FHIR package), the wheel with the R4 and R5 core packages 62 MB — under PyPI's 100 MB.
  Installed into a clean environment with a PATH holding nothing else, the client's tests pass
  (first call 1.5 s, the next 11 ms). The system's own setuptools here cannot build a wheel
  (Debian's, under another Python): build in a fresh venv.
- **A release says what it is made of**: `release/family.lock` (the six language repositories'
  commits; `release/lock-family.sh` writes it from their main branches, `install-family.sh`
  installs at them — `raco pkg install <url>.git#<commit>` works). `.github/workflows/wheels.yml`
  runs on a `v*` tag or by hand, never on a push: Linux (the oldest image) and macOS on both
  processors; each wheel is installed clean and tested. It uploads artifacts and publishes nothing.
  `fhir/tests/workflow-test.rkt` also holds: every package directory here is installed by the docs
  workflow, and the lock names exactly the repositories that workflow installs.
- Not done, named: publishing to PyPI (the owner's account); decimals keep no trailing zeros
  through JSON. (Windows, typed resources and stage/commit: next section.)

## The wheel built on CI; writing, models, notebooks (2026-11-25)
The owner: "Continue with the next steps". Each was the list above; what CI and the examples
showed on the way is the larger part.
- **The wheels workflow had never run** (it starts on a tag or by hand, and this session cannot
  dispatch a workflow). It also runs now on a push to `main` that changes the release machinery
  (`wheels.yml`, `release/**`, `.gitattributes`, `build-tools.sh`, the wheel's builder, its test,
  `pyproject.toml`) and on nothing else. `clients/python/test_wheel.py` is the clean-install test
  as a program (a new environment, the wheel, the tests from an empty directory with that
  environment's programs alone on the PATH; Windows keeps what a program there cannot start
  without). Its first runs found, in order:
  - **The store needs SQLite 3.45 and nothing guaranteed it.** Resources are kept as JSONB.
    Racket's db library loads the SQLite it finds: the system's on Linux (Ubuntu 22.04: 3.37), and
    on macOS the one RACKET'S OWN DISTRIBUTION carries, which lacks `jsonb` too — so on a Mac the
    family installed from source could not open a store at all (`no such function: jsonb`); the
    docs workflow (Ubuntu 24.04, 3.45.1) and this container never showed it.
    `release/build-sqlite.sh` builds SQLite's amalgamation (`release/sqlite.lock`: version, year,
    SHA-256 — the hash two runners each fetched) into Racket's USER library directory
    (`find-user-lib-dir`), which is searched before the installation's and the system's; and
    `raco distribute` copies a library found there into the standalone build (db's `ffi.rkt`
    declares it as a runtime path), so the wheel carries its SQLite. Checked here with a copy of
    the source: the executable answered `sqlite_version()` 3.54.1 with Racket's copy hidden and
    the system's at 3.45.1. sqlite.org is not reachable from this container (the first CI run
    printed the hash, which was then pinned). And fhir-server says it
    (`store/fhir-sqlite.rkt` `check-sqlite!`, `old-sqlite-message`, once a process): `a FHIR store
    needs SQLite 3.45 or newer …; the SQLite found here is 3.37.2`, with the script that fixes it.
  - **An Intel Racket on Apple silicon.** setup-racket installs x64 unless told (`architecture`),
    so the arm64 SQLite was not loadable (Racket fell back to the system's 3.43) and the wheel
    would have been an Intel build under an arm64 name. The workflow asks for arm64 there;
    `build-sqlite.sh` compiles for the processor RACKET runs on (`system-library-subpath`);
    `build_wheel.py` tags a macOS wheel by the executable's own architecture (`lipo -archs`).
  - **Windows** (a trial job, since removed — the owner, 2026-11-25: "I don't care about
    testing windows"; do not add it back unasked. It reached the executable's build, where
    `raco exe` refuses a command line over 1,024 characters, and one fhir-api test could not
    delete its temporary folder while a file in it was open): `release/family.lock` was checked out
    with carriage returns and a commit followed by one names nothing — `.gitattributes` is
    `* -text` (every file as stored, on every system) and `install-family.sh` strips them; and the
    cql repository could not be checked out there at all: two vendored QDM patients had `<` and
    `>` in their file names (renamed in cql, noted in its SOURCE.txt). `raco distribute` puts the
    executable at the top of the build on Windows, not in `bin/`: `fhir/spec-package`,
    `build-tools.sh`, `build_wheel.py` and the client look in both places.
- **A tower's value-set codes are pinned with its types** (`fhir/model/binding.rkt`
  `pin-binding-expansions!`, called by `pin-registered-types!`). A value set is registered by its
  URL, which every FHIR version shares, so when the R6 tower loaded (a ViewDefinition's model) its
  codes replaced R4's: an R4 process said a wrong `Observation.status` was not among "amended,
  appended, cannot-be-obtained, … specimen-in-process" (R6's list), and where nothing else decides
  a plain `code`, decided by it. Found because the Python README's example printed one list in a
  fresh process and another after other calls; the top-level README had quoted the wrong list
  since it was written. The first cut pinned too much: a ViewDefinition is of the model loaded
  AFTER the pin (its `fhirVersion` takes "4.0", which R6's value set holds and R4's does not), and
  sql-on-fhir's cli-test caught it. So the registry keeps both: the codes IN FORCE
  (`binding-expansion`: pinned, what data is validated by) and the LATEST registered for a url
  (`latest-binding-expansion`), which sql-on-fhir's `definition.rkt` asks. Gates unchanged (fhir,
  fhir-validation, fhir-tx: 6,250 tests; fhir-server, fhir-mcp, fhir-api, sql-on-fhir: 4,444).
- **`stage` and `commit` are functions** (fourteen now; `api/functions.rkt` `run-stage`,
  `run-commit`): fhir-mcp's own route (`hub-stage!`, `hub-commit!`) over a project and a place —
  a SQLite store (made when the file is not there) or a directory —, their answers without the
  lines that name another tool's call (`without-hints`, `said-plainly`). A stage is kept with the
  project, in the process that made it. Python: `Toolkit.stage` (a `Stage`: changes, errors,
  `.commit(reason, agent=)`), `.write` (stage and commit, or FhirError and nothing written, the
  refused stage dropped), `Commit`; `sql` needs no project (the store's own `trail`). A problem in
  a file of a project given as `files` names the file as the project does, in sources AND inside
  messages (`shown-message`, `placed`; `in-project` re-raises a positioned error so: a
  temporary directory's path meant nothing to a caller).
- **Typed models** (`fhir_toolkit/models.py` `plain`, `typed`): an object that writes itself as
  JSON goes in wherever a resource does (pydantic 2's `model_dump_json`, pydantic 1's `json`,
  fhirclient's `as_json` — converted in `_Raw._call`, so the generated functions take them too);
  `model=` on `transform`, `operation` and `fsh` gives objects back. No library is named in the
  code; the tests use `fhir.resources` when it is installed.
- **Notebook magics** (`fhir_toolkit/jupyter.py`, `%load_ext fhir_toolkit.jupyter`): `%%fsh`,
  `%%cql`, `%%sof`, `%%fhir_sql`, `%%fhirpath`, `%%vcl`, `%%fml`, `%fhir`. The notebook's project
  is what its cells have defined (a cell is kept as a file named by what it defines; a cell with
  an error defines nothing). `tests/test_jupyter.py` runs them in an IPython shell; the README's
  ```ipython blocks are cells its test runs (`test_readme.py`: an example whose library is
  missing is left out and the test reported as skipped, the others still held).
- **A TypeScript client was written and taken out again** (the owner, the same day: "I don't
  really want typescript yet. Just python"). It was `clients/typescript` in commit b3a5e05: methods
  and argument types generated from `clients/functions.json`, 18 tests, a README held to its
  output. What it showed stays true: the table is enough to generate a typed client from. Do not
  add it back unasked.
- `release/RELEASING.md`: what a wheel is made of and the steps; a `publish` job in `wheels.yml`
  (PyPI's trusted publishing) that runs only on a `v*` tag with the repository variable
  `PUBLISH_TO_PYPI` set — it has NOT run.
- Not done, named: publishing to PyPI (the owner's account); `write` to a FHIR server; a Docker
  image and a `uvx` entry for the MCP server.

## The Python client, fast and pleasant (2026-11-25)
The owner, after seeing it timed beside fhirpathpy and fhir.resources: "I want to improve the
performance and user experience of using the python library. I would expect better performance
not worse since it's using a binary?" It was slower: 6.4 ms for one FHIRPath expression
(fhirpathpy 0.62), 492 ms for a view of 5,000 Observations given in the call. None of it was the
engine. `clients/python/bench/compare.py` is the comparison as a program (the two libraries
optional); its table is in the Python README and the manual ("How fast it is"), made again by
running it. What was wrong, each found by measuring first:
- **A module's export was looked up on disk at every call** (fhir-api `api/functions.rkt` `from`):
  `dynamic-require` resolves the module's name through the collection paths each time, 2.3 ms a
  look-up, and a FHIRPath call makes three — all but 0.03 ms of its 6.2. Remembered per module
  and name; the session's FHIR types are loaded and pinned once (`tower!`: it pinned at every
  call, 0.1 ms). A call is 0.04 ms in the server, 0.11 ms from Python.
- **Resources given in a call were written to a file and read back** (`api/session.rkt`
  `data-place`: a Bundle serialised, hashed, written, then parsed again by the hub): 150 ms of
  the 5,000-resource view. They stay in memory: `opened`, and the hub's `use-source!` (a data
  source the caller holds, with the resources it was made of — `source-resources` — for what
  reads the data whole: a search's index was built from the PLACE's files and found nothing,
  which the client's own test caught). Requests are read by `fhir/serialize/fast-json`.
- **Data used twice was sent twice.** `load` (and `unload`): data opened once and kept under a
  key that a later call gives as `{loaded: key}` — resources held in memory, a directory read
  once, a store or server opened once. The key carries the session's own directory name, so
  given to another process it names nothing there. Over such data a view's rows are kept with
  the data source (`fhir-mcp/mcp/run.rkt` `kept-view`, `rows-in-memory`: it never changes), so
  SQL over a view computes the view once. Python: `fhir.load(...)` answers a `Data` (any call's
  `data`; a context manager; loaded again by itself when the process has started again —
  `Server.generation`).
- **One question of many resources was many calls.** `fhirpath` and `validate` take `resources`
  (a list or a Bundle) and answer `results` / `outcomes` in order; `resource` is optional in
  both now. Python: `fhirpath_each`, `validate_each`.
- **Validation decided the same code again for every resource** (fhir-validation
  `conformance/validate.rkt`): a third of a validation was `tx-expand` for `gender`. The
  terminology resolver of a data source read whole is the same object for as long as the data
  source, the registry (`fhir/registry` `registry-generation`, new) and the packages are
  (fhir-tx `terminology/operations.rkt` `kept-resolvers`; a store's is still made per call: it
  may change), and a verdict is kept with its resolver (`tx-member?`, `resolver-verdicts`).
  Then the walk: an element's leaf, its JSON key and its fixed and pattern values are kept with
  the element (`leaf-facts`, `fixed+pattern`), and a child that is no choice is looked up by its
  key where every key of the object was compared with every child. 2,000 Patients: 365 -> 175 ms
  in the server. Every gate as it was (below).
- **Each node read paid for a contract on its thunk** (`fhir/model/node` `lazy-fhir`: `(-> symbol?
  (-> (values hash? list?)) fhir?)` wraps the thunk it is given; `#:unprotected-submodule
  unchecked`, used by `serialize/from-json.rkt` alone), **and each resource a view had read was
  walked with every path written out to find it had dropped nothing** (`serialize/lenient.rkt`
  `node-drops`: `any-drops?` asked first). `lenient-fields` is one pass over the object (it was
  `field-pairs`, then three passes over its pairs; `lenient-fields/pairs` is kept as the
  definition and the module's test holds the two equal). The view engine over 5,000
  Observations: 128 -> 70 ms.
- **A process's first validation took 2 to 3 s**, its first CQL run 0.9 s: the first call of each
  kind loads what only it needs (the types, the packages' definitions and terminology, the view
  engine, the translator). Two things. The packages are read by the fast JSON scanner
  (`fhir-tx/terminology/index.rkt`, `fhir/sd/sd-index.rkt`: 490 -> 170 ms for the R4 core's
  terminology), and `validate` asks `fhir/conformance/operations` for `$validate` itself
  (`(operation "$validate")` loads every package's operations: 0.3 s). And the server WARMS
  (`api/server.rkt` `serve`, `api/functions.rkt` `warm-steps`): when no request has come for
  0.15 s it takes the next of six steps — a first call of each kind, made of a small resource —
  then listens again. A caller that asks without pause is never made to wait (its calls load
  what they need, as before); a request waits behind at most the step in hand; after a few idle
  seconds every first call takes 1 to 17 ms. `FHIR_API_WARM=0` turns it off. The Python `Server`
  starts the process when the `Toolkit` is made, without waiting for it (`start=False`: at the
  first call), so the warming happens while the program does something else.
- Python, besides: a model object among the arguments is converted while the request is encoded
  (`json.dumps(default=plain)`; `plain(arguments)` walked every resource of every call first);
  `Table` and `Outcome` show as HTML in a notebook (`_repr_html_`), `str(outcome)` is `valid` or
  its lines, `repr(Toolkit)`; `py.typed`. `fhir.raw.fhirpath` and `.validate` take `resource=`
  by name now (it is optional in the table).
Measured from Python (`bench/compare.py`, one machine, before -> after): one FHIRPath expression
6.4 -> 0.10 ms (a compiled fhirpathpy expression over a dict: 0.04); the expression over 5,000
Patients in one call 84 ms (fhirpathpy in a loop: 189); one validation 0.74 -> 0.30 ms, 5,000 in
one call 515 ms (fhir.resources' check of shape, in a loop: 179 — it accepts `gender: florp`);
a view of 5,000 Observations 492 -> 175 ms with the resources sent, 77 ms over loaded data
(fhirpathpy over the dicts: 53), SQL over that view 28 ms; `Toolkit()` returns in 1 ms and a
first answer comes 0.7 s after. So: no longer slower by overhead; quicker than a Python loop
where the work is done in one call; still behind dict-walking for one small thing at a time,
which is the crossing (0.1 ms) and not the engine.
Gates after: every package's suite, all fourteen (fhir 5,995 tests; the validator's 330 IG
examples clean, fp 0 / recall 18, 2957/2968; fhir-examples' 4,795, the 741 HL7 verdicts among
them; the lazy-read test's 4,661 checks; the Python client's 45).
A lesson of measurement, met twice in this file already: a timing taken after a Racket source
was edited and not made measures the compiler (`raco fhir-api` started in 0.83 s with
functions.rkt's compiled file stale, 0.41 s made). `raco make` before any number.
Not done, named: a node's fields are read all together when one is asked (a view that reads two
of an Observation's seven elements parses all seven: reading by field would need the node to
hold its JSON and fill a field at a time, with the drops of a field recorded when it is read —
about a third of a view's time); SQL over a view of loaded data copies the rows into SQLite for
each statement (48 ms for 5,000); a `Data` whose process ends between two calls is given again
at the next call, not in the middle of one.

## The Python client, second pass (2026-11-26)
The owner: "I want to do another pass" (on the Python library's speed and its use). Measured
first, each time; `clients/python/bench/compare.py` is still the comparison as a program and its
table is in the Python README and the manual. What was wrong, in the order found:
- **A large request was read slowly** (fhir-api `api/server.rkt` `line-reader`, `next-line`):
  Racket's `read-line` took 26 to 33 ms for a 700 KB line (5,000 resources in one call); the
  server reads what is waiting into a 256 KB buffer and cuts lines itself (5 ms). The answer is
  written by `fhir/serialize/fast-json`'s `fast-jsexpr->string` (racket/json's writer was 65% of
  a call that does nothing; held to racket/json's text over the corpora and generated values,
  an unwritable value left to it for its error). A `version` call 14.7 -> 8.4 µs in the server.
- **Validating a REAL resource took 7 ms, not the 0.09 ms of the benchmark's small Patient**
  (US Core's 230 examples: 7,446 -> 493 µs each; with the profiles they claim 9,883 -> 613).
  Two things were nearly all of it: the base64Binary pattern (`^(?:(?:\s*[0-9a-zA-Z+/=]{4}\s*)+)?$`:
  40 to 70 ms for one attachment, backtracking) is a one-pass state machine now
  (`fhir/primitives/patterns` `base64-lexeme?`, held to the regexp on every string of up to nine
  characters over an alphabet with a space and a newline: 2,441,406, none differ); and an element
  NAMED like a FHIRPath keyword (`div`, every narrative) made the invariant's focus path fail to
  parse, which `parse-fhirpath` does not remember, so it was parsed and refused again for every
  resource (`focus-path`, validate.rkt: the failure is kept). Then the small things a profile
  showed: tables found by the IDENTITY of the package context (`sd-index` `context-memo`: a
  hash of the paths was computed at every datatype jump), an operation's input facts once an
  operation (`fhir/operation` `input-facts`), an absent non-choice element decided without a
  list made (`child-issues`), `meta.profile` read only when there. A small Patient: 80 -> 50 µs.
  Held to a report of 8,623 validations (US Core, IPS, mCODE examples against their own and each
  other's profiles): byte-identical; making that report went 117 s -> 14.7 s.
- **A node reads one field when one is asked** (`fhir/model/node` `reader`, `fhir-ref`,
  `fhir-has?`; `serialize/from-json` `lenient-reader`): the item named last time as not done.
  A lenient node holds its JSON and a Reader (all | one | read | drops); `fhir-ref` reads the one
  field (kept; `no-field` for a key that does not read), `fhir-fields` reads the rest and takes
  what was read as it was. FHIRPath's navigation asks one field (fhirpath `navigate.rkt`
  `field-values`). What a read left out is now said of the fields READ: SQL on FHIR's read log
  reports a dropped value only when the view read its element (its test says so both ways).
  `fhir/tests/lazy-read-test.rkt` holds field-at-a-time reading to whole reading over the corpora
  (481,972 checks; a planted slip fails 130). A view of two columns over 5,000 Observations
  64 -> 42 ms in the engine.
- **A view over loaded data is computed once; SQL over it copies nothing** (fhir-mcp `run.rkt`
  `kept-run`, `kept-view`; `sql.rkt` `lasting!`, `beside`): rows of a view asked without a file
  are kept with the data source they were computed from, and its tables stay loaded in ONE
  in-memory SQLite database for as long as the data lives (a will executor closes it). A view
  that reads the clock (`now()`, `today()`, `timeOfDay()`: `reads-the-clock?`) is never kept. A
  hub whose files cannot change (a project given as `files`) is not read again at every call
  (`hub.rkt` `settle!`, `refresh-unless-settled!`, by the registry's generation). The same view
  again: 73 -> 0 ms in the server; SQL over a loaded view 29 -> 1 ms.
- **An interrupted call could answer the next one** (Python `_server.py` `_exchange`): Ctrl-C
  while a call waited left its answer in the pipe, and the next call read it as its own — a
  wrong answer, silently. Any exception while a call is out stops the process (the next call
  starts one; loaded `Data` loads again by itself), and a reply's id is checked against the
  call's. `Toolkit(timeout=…)` is a watchdog on the same path.
- **What an answer was made without is a warning at the caller's line** (`errors.py`
  `FhirWarning`, `warn`; `Table.notes`): a view's `unread` notes were in the answer's summary,
  which `Table` did not show. And the server answers `warnings` beside `result`
  (`api/functions.rkt` `with-warnings`, `warn!`, `unread-warning!`): `transform` over a source
  with a value the lenient read left out (a date written `01/05/1950`) answered a Patient without
  a birth date and said nothing. `drops-message` takes `#:fhir` (it said "FHIR R5" in an R4
  process). A resource may be given as JSON text or a path (`_resource`); `Table.to_csv`,
  `to_polars`.
- **A process's first validation took 2.8 s; it is 0.9 s** (`fhir/package-store`, new). The time
  was not parsing: inflating the R4 core package's 13 MB takes 0.7 s in Racket, and it was done
  once for the definitions' index and once for the terminology's. A package's StructureDefinitions,
  CodeSystems, ValueSets, StructureMaps and ConceptMaps are read from the archive ONCE A
  MACHINE: their bytes one after another in `<cache>/packages/<key>.dat`, an index of kind, url,
  name, id, offset and length in `.idx` (written last), keyed by the archive's path, size and
  time. `sd/sd-index` and fhir-tx's `terminology/index` build on `package-entries`; the
  terminology index no longer parses every resource up front (an Entry is a promise).
  `FHIR_CACHE_DIR` moves the cache (it is the directory the search catalogue was already kept
  in: `fhir-cache-directory`), `FHIR_PACKAGE_CACHE=0` keeps the bytes in memory, and a cache that
  cannot be written or read is not used (a cache emptied under a running process: the archive
  answers). 27 MB for R4, 57 MB for R5. The first validation EVER on a machine: 2.1 s.
- **What a process loads before its first answer** (`version`: 497 -> 320 ms; a first FHIRPath
  answer 849 -> 650-700 ms): modules that most processes never use are loaded when first called
  (`racket/lazy-require`: the database library — a quarter of the load — in fhir-mcp's `sql.rkt`,
  `view-cache.rkt`, `hub.rkt`, `run.rkt`, `data.rkt`, `describe.rkt`; staging in fhir-api's
  `functions.rkt`; the REST data source and its HTTP client, with `rest-url?` moved to
  `fhir/data-source`; `xml` in fhirpath's `ucum.rkt`; brag's grammar in fhirpath's
  `parser/parse.rkt`, which descent reads past for every text without a mistake).
  `lazy-require` declares its module as a runtime path, so a standalone build carries it.
- **The standalone executable starts in 1.0 s, not 0.3** (built here and run with nothing else
  on the PATH: all 52 Python tests pass against it; `version` 1.0 s, a first FHIRPath answer
  1.2 s, a first validation 1.5 s). `raco exe` embeds 2,956 modules and reads every one when
  the process starts (`PLT_LINKLET_TIMES`: read 314 ms + 152 of collection), so loading lazily
  buys nothing there. Built with `--collects-dest` (the modules beside the executable, `raco
  distribute ++collects-copy`) it answers in 0.4 s — and then fails at the first guide or model
  file, because a module loaded from that directory looks for its runtime-path files beside
  itself and the layout carries only compiled code (tried with the source trees and the
  installation hidden: `unshare -m` and a tmpfs over them, which is how to test a build here).
  What it takes: the data files of each collection copied into the collects tree at their
  places (guides, ModelInfo `.rktd`, bundled CQL, the generated towers' data), fhir-spec found
  as it is now, the wheel's builder and `tools-smoke-test.sh` over the new layout, and the
  wheels workflow on all three systems. The README and the manual give both sets of numbers.
Measured from Python, one machine, the committed benchmark before -> after: validate one Patient
0.30 -> 0.19 ms; 5,000 in one call 515 -> 350 ms; one expression over 5,000 Patients 84 -> 48 ms;
a view of 5,000 Observations sent in the call 175 -> 133 ms, over loaded data 77 -> 75 ms the
first time and 6 ms asked again; SQL over a loaded view 28 -> 1.2 ms.
Looked at and not done, with what was measured:
- Garbage collection is 40% of a process's start (160 of 400 ms: loaded code is copied through
  the generations). Chez's `collect-trip-bytes` at 256 MB (through `ffi/unsafe/vm`) takes 130 ms
  off and peaks at 300 MB of memory instead of 140: not worth a notebook's memory.
- fhir-api still loads the hub before a first FHIRPath answer (about 100 ms it does not need).
- A view asked for the first time over loaded data is 75 ms from Python where the engine's rows
  take 42: the rest is the view compiled and checked, the read log asked of every node, and
  5,000 rows written and read back. A compiled fhirpathpy loop over dicts is 53 ms.
- A first CQL run is 2 s from a new process (the translator, the ModelInfo, FHIRHelpers).
A lesson the push taught, once more ("After a push to `main`, LOOK at the run"): moving
`rest-url?` to `fhir/data-source` while `fhir/rest-data-source` still exported it under a
contract of its own made two bindings of one name, and the foundation's manual requires both
modules for its labels — "identifier already required for label", in the workflow alone. Every
suite and every `raco scribble` here passed, because a manual built before is loaded from its
compiled copy, which does not look at what its for-label modules export now. The module
re-exports the foundation's binding (`(provide rest-url?)`), and `fhir/tests/manuals-test.rkt`
expands every manual the workflow builds from its SOURCE (it fails without the fix).
A lesson of method, twice in this pass: a benchmark of a SMALL synthetic resource hid both the
largest cost (a narrative, an attachment) and the largest first-call cost (the archive). Time a
published example, and time a new process.

## Said plainly: in Racket, in Python, and beside the other libraries (2026-11-26)
The owner: "The FHIR toolkit should be advertised as available in racket and I want to show
that it performs well compared to other python FHIR libraries as well as being more complete
and powerful." So the README says where it runs in one sentence and the docs front page shows it (a Racket
section with the pipeline of three `#lang` files and its real output and build error; Python; a
shell; an agent), and the comparison is three programs in `clients/python/bench`, each printing the table
the documents quote:
- `fhirpath-suite.rkt` (+ `fhirpathpy_bridge.py`, which only evaluates and prints): HL7's
  FHIRPath suite for R4 asked of fhirpathpy and decided in Racket, by the KINDER comparison (a
  value right when it equals the expected one as a number, a moment or text, whatever its type;
  any error passes a test marked invalid). fhirpathpy 2.2.4: 788 of 934 (102 raise:
  lowBoundary, highBoundary, sort, matchesFull, precision are not implemented there). This
  engine, compared with types: 932.
- `validation.py [--hl7-validator validator_cli.jar]`: US Core 9.0.0's 230 published examples.
  Eight kinds of mistake planted in one of them: the toolkit refuses all eight, as HL7's Java
  validator does; fhir.resources 8.3.0 (the shape of the base specification) three. The 230
  against the profiles they claim, from nothing: 2.1 s (1.2 ms a resource once running); HL7's
  validator as a process 49 s (35 ms a resource by its own account; 79 s the first time, which
  fills its package cache); every one passes all three.
- `compare.py` (as before): one expression over 5,000 Patients 55 ms in one call against a
  fhirpathpy loop's 194; one small expression of one Patient 0.10 ms against 0.036.
What the documents say and do not: more of the standard, and quicker where there is work to do
(many resources, a guide's profiles, SQL over views); NOT quicker for one small question of one
small resource, which they say in the same table. What other tools exist is said as what they
are (HL7's validator: Java; SUSHI, GoFSH: Node; the CQL translator and engines: Java and
JavaScript), not as what Python lacks.
Found by the comparison: `fhirpath`/`validate` given a LIST of resources unpacked a Bundle among
them, so 230 examples gave 236 answers that no longer lined up with the list (fhir-api
`functions.rkt` `asked-resources`: a list's items as they are; a Bundle given alone is its
entries). Data given to a call still unpacks Bundles (`given-resources`): there a Bundle is a
container.
**The README is short, and stays short** (the owner, the same day: "my readme for the fhir repo
is already too verbose"). It had grown to 226 lines against this file's own rule (under about
forty: what it is, one example with its real output, the install, links). It is 58 now: the
four ideas, the measurements and their caveats, the Racket example, the Python comparison and
the table of pieces are on the docs front page and in the Python README, where they already
were or were moved. A new finding goes to the site or a write-up, and the README gets at most
a link.

## The Python client with pydantic; a third pass on speed (2026-11-26)
The owner: "I'm curious if I can easily use my FHIR tooling and python with pydantic? Besides
this I'm interested in once again improving my performance and python integration." Tried as a
newcomer first (a scratch script of every method over `fhir.resources` objects and a model of
one's own): objects already went in everywhere and came back from three methods. What was
missing, now there (`clients/python/tests/test_pydantic.py`; the README's examples are run):
- **Answers as objects**: `model=` on `fhirpath` and `fhirpath_each` too; `Table.to_models(Model)`
  (rows as a pydantic model or a dataclass whose fields are the columns);
  `Table.resources(model=None)` (the resources behind a search's rows). A dataclass goes in as
  its fields (`models.py` `plain`, `typed`).
- **`fhir_toolkit.pydantic`** (needs pydantic 2; imported only when asked for): `Valid(profile)`
  and `Holds(fhirpath, message)` are annotations (`Annotated[Patient, Valid(), Holds(…)]`: a
  `__get_pydantic_core_schema__` that adds an after-validator), `checked(Model, profile)` a
  subclass of a model with a `model_validator` (also a decorator), `use(toolkit)` the Toolkit
  they ask. What is wrong is pydantic's own `ValidationError`, one error for each FHIR issue:
  `loc` from the issue's path (`Patient.name[0].given` -> `("name", 0, "given")`, nested under
  the field by pydantic), `type` `fhir_<issue code>`, `input` the value there (`errors_of`,
  `location`). Not done, named: pydantic classes GENERATED from a profile (the profile is
  enforced when an object is checked).
- **Found by it, fixed after** (next section, "Where an issue is"): the validator said an issue
  inside a datatype by the DATATYPE (`HumanName.given`), so its pydantic `loc` was ().
Speed, measured first each time (`bench/compare.py` has two new rows; its table is the README's):
- **A model object's own JSON goes into the request as it is** (`_server.py` `encode`): a mark
  holding a random number stands for it while the rest is encoded and is replaced after
  (`models.py` `model_json`). It was written, read back into dicts and written again. A plain
  pydantic model: 5,000 through `fhirpath_each` in 29 ms. `fhir.resources` objects are slow by
  their own serializer (0.05 ms each, a Python function per element): 5,000 of them through
  `validate_each` take 673 ms where dicts take 417, and nothing here can change that.
- **`Toolkit(workers=n)`** (`toolkit.py` `_each`, `_parts`, `SHARED_FROM`): `fhirpath_each` and
  `validate_each` cut a list of 64 or more into n runs, each answered by its own process at the
  same time (threads that wait on pipes), the answers put back in order. Validating 5,000
  Patients: 417 -> 100 ms with four on four cores; the same answers (tested). 150 MB a process.
- **The pipes are binary** and a call without a `timeout` makes no Event: a call that does
  nothing 0.096 -> 0.087 ms. Where a no-op call's time goes, measured (`version`, this machine):
  the pipe round trip itself 28 µs (Python to `cat` and back), the server's loop 25 µs, the
  client 35 µs. Looked for and NOT found: anything slow in how Racket waits on a pipe (an echo
  in Racket is 30 µs with every module loaded, a thread sleeping, a will executor).
- Not done, with what was measured: a first view from a new process is 1.6 s, of which the
  loads are 0.19 s (the server), 0.29 s (the types, at the first FHIRPath), 0.15 s (the view
  engine) and 0.37 s (the first view itself: over half of it garbage collection) — the knob
  that trades memory for it was decided against in the second pass.
A new container was started during this work: its first validation took 16 s (a cold disk),
then 0.9 to 1.1 s. Time a second run before believing a first.

## Terminology held to HL7's suite (2026-11-26)
The owner: "I'm interested in closing parity for the validation, fsh compiler, and fhirpath …
Also validation and terminology." Terminology first, by the tx-ecosystem suite (1.9.3): 473/553
with 367 skipped -> **600/600 with 320 skipped**, every skip with its reason (`raco fhir-tx tck
-v`, `tx-results-skips`). Read by cause, the measure itself was wrong in two ways before the
service was: 54 of the suite's files begin with a byte-order mark, which the harness read as no
JSON and skipped silently (52 tests); and in the suites written for SNOMED CT, LOINC and OMOP
servers some "passes" were a "no" answered for lack of content. Now: a general suite runs
everything it sets up (with the R5 core behind it, as the suite's servers hold it); a suite of
another mode is held only where its test names no content that is not here
(`names-absent-content?`). The harness calls the service's JSON functions, and a test that
expects an OperationOutcome passes only when the service refuses (`answered`).
What the service gained (service.rkt, index.rkt; each in its tests):
- **Refusals** (`exn:fail:terminology`: kind and OperationOutcome code; raised where
  `current-terminology-strict?` is set — the operations through `told`, the command line, the
  suite — and answered around elsewhere, so the validator and FHIRPath still never fail on what
  they cannot decide): a value set or import nothing defines, a required supplement not here
  (the value set's `valueset-supplement` extension or `useSupplement`), a pinned code system
  version nothing holds, a version `check-system-version` forbids, a filter without a value, a
  value set that includes itself, a display language that is no tag, an expansion over the
  server's `too-costly` threshold. A validation answers the first three as "no" with the reason.
- **Versions**: an include of several versions of one system keeps members by version, else (or
  with the `versionsMatch` expansion parameter true) one member per code, the newest, and an
  exclude of any version removes it; `default-valueset-version` (the policy's fourth table) pins
  imports; check-system-version is a default for the definition's unpinned includes and is
  held coding by coding; a wildcard pin resolves to its newest version; a display is matched
  against the version it belongs to.
- **Validation** (`check-coding` over an `asked` record): a Coding with no system cannot be
  validated; `activeOnly`, `abstract` false (the `notSelectable` property), `inferSystem`;
  `displayLanguage` (and an Accept-Language header's text, the value set's own expansion
  parameter or language) choosing which displays count, with a code that has none in those
  languages taking any; supplements' designations; a code system with `caseSensitive: false`
  takes a code in any case and answers `normalized-code`; a fragment cannot call a code it
  lacks invalid; UCUM by rule (every valid unit, narrowed by a `canonical =` filter through
  fhirpath/ucum's `ucum-commensurable?`); a supplement is no system a code can be in
  (CodeSystem-level validation).
- **Expansion**: a deprecated code is active (retired and inactive are not); a value set
  contained in the definition is imported by `#id`; `includeDefinition`; `designation`; a
  filter's regular expression is matched with a time limit (`bounded-match?`, 0.2 s), so `(a+)+`
  over "aaa…X" takes nothing instead of never finishing.
- **The operations** ($expand, $validate-code, $lookup) answer a refusal as their
  OperationOutcome with the service's code and forward the new inputs.
- **FHIRPath's `subsumes()`/`subsumedBy()`** (fhirpath/CLAUDE.md): the service gives
  `tx-service` a fourth closure (optional, so fhirpath's three-argument constructor still works).
Gates held: every package's suite (fhir-tx, fhir-validation — IG validation 330 clean, fp 0 /
recall 18, 0 over-reported, 2957/2968 —, fml, vcl, fhir-server, fhir-mcp, fhir-api,
fhir-examples with the 741 HL7 verdicts and the reference comparisons), FHIRPath R5 1044/1044 and
R4 932/934. Not done, named: tx.fhir.org's candidate `$compare` (61 tests), `$batch-validate`
(2), `$translate` by source and target system without a ConceptMap url (2), `excludeNotForUI`,
`exclude-system`, `limit`; LOINC, SNOMED CT, OMOP content (249 tests) is not shipped.

## The validator's test cases: what the reference catches and this did not (2026-11-26)
The eight invalid cases of fhir-test-cases' validator manifest this validator passed were read by
cause (`tests/validate-diff-test.rkt`, the Java outcomes beside them). Four were decidable and are
caught now; recall 18 -> **22 of 26**, false positives still 0. `conformance/resource-rules.rkt`
(pure over the JSON, each rule fail-open; validate.rkt's `resource-rule-issues` makes Issues):
- **dom-3** (`contained-reference-findings`): a contained resource with an id is unreferenced when no
  string of the resource that holds it, outside it, is `#<id>` and none inside it is `#` — any
  string counts, so it can only say less than the definition. FHIR writes dom-3 as FHIRPath calling
  `as()` on several items, an error by FHIRPath's specification, which is why it stays out of the
  FHIRPath invariants. Checked in a Bundle's entries too; under `#:invariants?`.
- **A compose's system is an absolute URI** (`value-set-system-findings`; R4 and R5 define
  include/exclude.system so): `#cs` is refused with how FHIR names a contained code system (its url
  and the `valueset-system` extension).
- **A Questionnaire derived from another** (`derived-questionnaire-findings`): with the
  `questionnaire-derivationType` extension `extends` or `compliesWith` and the base found
  (`questionnaire-at`: fhir/registry, then `current-data-source`), an item it shares by linkId keeps
  the base's type, does not repeat where the base does not, is required where the base is, offers
  only the base's answer options; `compliesWith` adds no item. Decided only when the base is found.
The differential now gives a case's supporting resources other than StructureDefinitions as the
data source (the context the reference resolves canonicals in). Left: the two ctm-1 cases (by
design, above), a LOINC supplement (its codes and property codes need LOINC), and a case whose
only reference error is that the reference could not load the R5 `valueset-system` extension.
Gates unchanged: IG validation 330 clean, 0 over-reported, the R5 core's invariants 2957/2968
(dom-3 reports nothing on it). A lesson of the same day: a change to a language's guide (the
FHIRPath guide's reference link) broke fhir-mcp's workspace test, which checks each guide cites its
specification — run fhir-mcp's tests after a guide changes.

## The validator held to HL7's, second pass (2026-11-26)
fhir-examples' protocol entry "V-profile's validator, second pass", stated first. The four
held-out cases it passed and HL7's refused were read: (1) a coding that names no system is in no
value set (validate.rkt `coding-system` gives 'none, `member?` says 'no — but only where the value
set's members can be known: `member/system?` of the code alone, or `context-codes`; a VSAC set
offline decides nothing, as HL7's does — the first cut refused a race coding HL7's passes and
was narrowed before commit); it also decides a slice told by a value set; (2) a CodeableConcept
under a required binding holds a code (`binding-issues`: text alone, or codings without codes,
is `code-invalid`); (3) named, not changed: an NPI identifier with no value, where `value.matches`
is empty — this validator counts an empty invariant as held, HL7's as failed. 737 -> **740 of
741** (582 of 583), none refused that HL7's passes; every gate as it was. A fresh set — the next
six US Core profiles by the same rule, 3,145 cases judged once by HL7's validator, none read —
agrees on **3,111** both before and after (98.9%), with 5 QuestionnaireResponses refused that
HL7's passes: the next to open, with a protocol entry first.

## FHIRPath 3.0.0 (2026-11-26)
hl7.org answered from the session, and FHIRPath 3.0.0 is the current release: its grammar is now
fhirpath's (Long literals, `sort()` keys with `asc`/`desc`, instance selectors, each ported to the
brag grammar, the descent reader, the evaluator, the static pass and the printer; Long arithmetic
stays Long). Its published test archive is a subset of the vendored suites and not well-formed,
so the specification's own examples are the test (fhirpath `tests/fhirpath3-test.rkt`). fml walks
the new nodes. Gates: R5 1044/1044, R4 932/934, every FHIRPath-reading package's suite, the
HL7-engine comparisons. fhirpath/CLAUDE.md has the detail.

## Where an issue is (2026-11-26)
The validator says each issue where it is in the INSTANCE as well as in the definition
(fhir-validation `validate.rkt`: an Issue's `location`, `Patient.name[1].given[1]`,
`Observation.valueQuantity.value`: the JSON's own keys, every list entry by its index, through
datatype jumps, contained resources and extensions). It said an issue inside a datatype by the
datatype alone (`HumanName.given`), so a person, the Python client's pydantic errors and an agent
could not tell which name. The walk's place (definition path, instance location) is kept in a
thread cell (`current-place`, `at-place`, `re-rooted`; a parameterize per value would cost what
the validation passes saved), and `issue` places what it makes below that path. The `path` stays
the definition's (what fsh's `trace-rule` and fml's `trace-target` read); the OperationOutcome's
`expression` is the location when there is one (fhir-mcp's `rule-line` and the Python client
read it), else the path. Two entries with the same mistake are two issues now (they were merged
by path and message). An issue the walk cannot place (an invariant, a slice's own rule) keeps the
definition path. Every gate as it was (IG validation 330 clean, fp 0 / recall 22/26, 2957/2968).
**A best practice rule is a warning** (the same day; fhir-examples' protocol entry "V-profile's
validator, third pass"): the five fresh-set QuestionnaireResponses this validator refused and
HL7's passes were one cause. SDC's sdcqr-2, which US Core's profile carries at severity error with
the `elementdefinition-bestpractice` extension (a rule "implementers may choose to enforce at
error level"), broken by both validators' reading and reported as a warning by HL7's
(`constraint-severity`, `best-practice?`). The fresh set 3,111 -> 3,116 of 3,145, none refused
that HL7's passes; the first set 740 of 741 as before.
**Where the walk did not go** (2026-11-27; the protocol entry "fourth pass"): the fresh set's 29
cases this validator passed and HL7's refuses were three causes, all this validator's. A
constraint on a choice element (US Core's us-core-3 on `Observation.value[x]`) was evaluated at
the FHIRPath `value[x]`, which finds nothing (`rel-path` drops the `[x]`), so no constraint on a
choice element was ever checked; a nested QuestionnaireResponse item is a `contentReference` to
`#QuestionnaireResponse.item`, which the walk did not follow (`referenced-path`); a primitive's
`_` object was not checked at all (`primitive-element-issues`: `{}`, the element's own children
when a profile describes them, else an id and extensions). The fresh set 3,116 -> 3,145 of 3,145;
the first set 740 of 741; every gate as it was.

## Faster to start, deletes as versions, writes on a condition (2026-11-27)
The owner: "continue improving the performance and correctness of the fhir library". Measured
first, each time.
- **A package's manifest is read up to its entry, once a machine** (`fhir/package-set`
  `package-manifest`, `read-manifest`, `kept-manifest`): it inflated the whole archive to read
  `package.json`, several times per package, so `raco fhir-validate --package hl7.fhir.us.core`
  spent 578 ms finding US Core's dependencies (2 ms now). A guide's archive holds `package.json`
  first; a core package's holds it LAST (R4 0.9 s, R5 1.4 s to reach it), so the manifest is kept
  in the machine's package cache (`<cache>/packages/<sha1>.manifest.json`, keyed like the package
  store; `FHIR_PACKAGE_CACHE=0` reads the archive) and remembered per file in a process. One US
  Core validation from the shell: 1.65 -> 0.61 s (mCODE's whole set: 0.47 s). And UCUM's tables are
  built from a literal made when fhirpath compiles (fhirpath/CLAUDE.md): the first Quantity checked
  cost 90 ms.
- **A delete is a version of its own** (fhir-server `store/fhir-engine.rkt` `delete-in!`,
  `deletion`, `fhir-history-entries`, `fhir-version-deleted?`; `fhir-sqlite.rkt` `deleted` column,
  `add-deleted-column!` for an older store): the next version number, kept in `fhir_history` with
  the type, id and meta alone. The history Bundle lists it as `DELETE` with no resource (and the
  version after it as a create), a vread of it is 410, a resource made again continues after it
  (https://hl7.org/fhir/http.html#delete). `fhir-history` and `fhir-vread` still answer the
  versions WRITTEN, as their readers expect (fhir-mcp's history, staging, views over versions; the
  SQL `history` views leave deletes out on a store that has the column). capability/runtime's
  `deleted-version` is what a repository's history and vread answer for one.
  `tests/conditional-http-test.rkt`.
- **Writes conditional on a search** (fhir-server `http/conditional-writes.rkt`, consulted first by
  `http/server.rkt`'s `answer`): a create with `If-None-Exist` is made only when its search finds
  nothing (one found: 200 and that resource, nothing written); `PUT /Type?search` updates the one
  match or creates; `DELETE /Type?search` deletes the one match; several matches are 412. The
  search is held strictly: a parameter the server does not search on is the client's 400, never
  ignored. `tests/conditional-writes-test.rkt`.
- **The binding in force decides a code** (fhir-validation `validate.rkt` `within-binding`,
  `undecided-binding?`, `partial-value-set?`, `codes-left-to-profiles`; fhir-examples' V-profile
  sixth pass): a coding's code is checked against its code system as part of the binding in force,
  and is left undecided under one whose value set cannot say (nothing here defines it — a VSAC set
  offline — or it imports one nothing defines), as HL7's validator leaves it; with a profile
  walked, the base type's walk leaves codes to the profile, whose snapshot holds the bindings in
  force (US Core's Specimen.type was held to the base's example binding). fhir-tx's
  `missing-imports`: an expansion of a value set with such an import is marked
  `valueset-unclosed`, and `$validate-code` answers "cannot be decided", naming the import. A third
  set of US Core cases (20 profiles, 1,118 cases judged by HL7's validator, measured unread first:
  1,095): 1,100 now, one refused that HL7's passes and kept by decision (text alone under a
  required binding, which FHIR's `required` refuses).

## The Python client: codes, errors, several at once (2026-11-28)
The owner: "continue iterating on making this FHIR implementation the best one for python" (the
boundary, naming, the API surface). Used first as a newcomer would; what that showed, each now
in `clients/python/tests/test_codes_and_concurrency.py` and the README (its examples are run):
- **Terminology was reachable only as Parameters** (`operation("ValueSet/$validate-code", …)`).
  `validate_code(value_set, code, system)` answers a `CodeCheck` (true when held; the value set a
  canonical or a VCL expression, the code a code, a Coding or a CodeableConcept), `lookup` a
  `Concept`, `subsumes` the outcome code, `translate` a list of `Match` (results.py `_params`
  reads a Parameters). **Renamed, before anything is published**: `translate` was CQL→ELM; it is
  `elm` now, and `translate` is FHIR's `$translate` (the server's own function is still named
  `translate`: `raw` keeps the server's names).
- **`$lookup` of a code nothing holds answered an empty Parameters** (no error, no message).
  Under strict mode — the operations, the command line, the suite — it is refused: a code system
  not here, or a code it lacks, `not-found` (service.rkt `tx-lookup`, kinds `'system` and
  `'code`). `raco fhir-tx lookup` says it too (exit 1); elsewhere the answer is as it was.
- **`$translate` without a map** (FHIR: the server chooses): given the source system and/or the
  `targetSystem`, every ConceptMap in context between them, each match with `originMap` (the
  map's canonical and version) — service.rkt `translate-between/json` (maps given as canonicals
  or as resources: the suite has two maps of one canonical), operations.rkt `concept-map-urls`
  (data source, registry, packages). `targetSystem` narrows a named map's matches too;
  `sourceSystem` is read as the source's system. tx-ecosystem 600/600 -> **601/601** (the
  translate suite's `translate-1`; the reverse translation, by `targetCode`, stays skipped).
- **One `FhirError` for everything**: subclasses by what happened (errors.py `failure`, from the
  server's code and data): `FhirSourceError` (diagnostics), `FhirValidationError` (refused by
  validation; `.result`), `FhirNotFound` (also a `LookupError`), `FhirOperationError`
  (`.issue_code`), `FhirUsageError` (also a `ValueError`), `FhirProcessError`, `FhirTimeout` (also
  a `TimeoutError`). `except FhirError` still catches all.
- **Several at once**: `workers=n` served only `fhirpath_each`/`validate_each`; every other call
  waited on one lock. `Toolkit.raw` is a pool (`_Pool`): each call goes to the process with the
  fewest calls in flight; loaded `Data` is loaded into a process the first time a call there uses
  it (`Data._keys`, per process and generation); a stage is committed (or dropped, `Stage.drop`)
  by the process that made it (`held()`). Eight threads validating one resource each: 3,500 a
  second with one process, 6,000 with two (four cores). `AsyncToolkit` (aio.py): every method a
  coroutine through `asyncio.to_thread`; it gains for calls that do work, not for tiny ones
  (asyncio and the thread hand-off cost ~0.4 ms a call in Python).
- Found by the README's own example: a CQL library that fails to translate when RUN (not only
  translated) was placed at its define's first column; cql's workspace now hands the text to
  `at-the-name` there too (`raise-cql`), so `fhir.cql(…)` and a notebook's `%%cql` say `2:11`, as
  `raco cql` does.
Measured and not done: answering tables by column instead of a dict a row (a 20,000-row view:
1.9 MB of JSON decoded in 14.5 ms, 5.5 ms by column — about a fifth of such a call); typed
columns for pandas (FHIR's partial dates do not fit datetime64); a typed stub for `AsyncToolkit`
(its methods are made in a loop, so an editor does not list them).

## Named agentfhir (2026-11-28)
The owner: a FHIR implementation designed for agents, to be marketed as one ("toolkit" named
neither). The Python package is **`agentfhir`** (import and PyPI name; free on PyPI, no GitHub
repository of that name), so every `fhir_toolkit`/`fhir-toolkit` in the sections above is it now:
`clients/python/src/agentfhir/`, `context.py` (was `toolkit.py`), `tests/test_context.py`. The
class is **`FhirContext`** (FHIR at one version; `FhirContext.r4()`, `.r5()`), `AsyncFhirContext`,
`FhirEngineNotFound` (was `ToolkitNotFound`); the pydantic annotations take `context=`, and a
notebook's state is `notebook.context`. Not published, so no aliases were kept. The Racket
packages, collections and `raco` commands keep their names, and the server's own words (the
function table, `raw`) are unchanged.
- **`agentfhir mcp …`** (`cli.py`, a console script): the engine's MCP server with the arguments
  given — the `fhir-mcp` a wheel carries, else `fhir-mcp` on the PATH, else `raco fhir-mcp`
  (`exec`, so the server speaks over the command's own stdin and stdout). `agentfhir version`.
  The wheel does NOT carry `fhir-mcp` yet: built together here, the two executables with the
  twelve packages compress to 122 MB (fhir-api alone 96 MB), over PyPI's 100 MB; the shipped
  wheel carries two core packages (62 MB) and fhir-mcp would add about 26 MB. What it takes: one
  executable answering both protocols, or a wheel of fewer packages.

## agentfhir for agents: classes from a profile, the workspace's tools in Python (2026-11-28)
The owner: "keep iterating on making the FHIR library for agents as good as possible with a clean
python api that uses my racket implementation and has good interoperability with tools like
pydantic". Two things an agent's builder lacked, each with tests; the README's examples are run.
- **`structure`** (fhir-api `api/structure.rkt`, a seventeenth function; pure over a
  StructureDefinition and `fhir/sd/element-index`): what a resource of a type or profile holds as
  a tree — `shapes` by class name (the resource; a backbone element named by where it is,
  `PatientContact`; a datatype once, shared), each with its Fields: JSON key (a choice is a field
  for each type it may take), `min`, `max`, `many` (by the BASE definition's max: a profile that
  allows one entry of a repeating element still has a JSON array), type (primitive | shape | any),
  the `codes` of a required binding to a few codes (asked of `$expand` in the project's context;
  not an unclosed expansion), `fixed`/`pattern`, a Reference's `targets`, and `slices` with what
  each `holds` (the values it assigns inside itself and what it requires, by JSON key:
  `valueQuantity.code`). `compact`: what the definition requires or marks must-support — also
  what a SLICE requires of the elements inside it, of the types the slice allows — and, where it
  marks nothing, what FHIR puts in a summary; no id or extension inside a datatype.
- **`FhirContext.model(of, project=, compact=, validate=, extra=)`** (Python `_classes.py`,
  `pydantic.py` `model_of`; pydantic 2, imported only when asked): the pydantic classes of a
  structure. A `Literal` for a required code's codes and for a primitive the definition assigns;
  a required element the profile assigns (`* status = #final`, `* code = …`) defaults to that
  value, so it is not said; `class_` for a Python keyword, written out as FHIR names it;
  `extra="allow"` (a primitive's `_name` sibling, an element a compact class does not name);
  a required primitive given by its extensions alone reads as None (`_OrOnlyExtensions`); 120
  stays 120 (`Union[int, float]`). The root class runs the engine's validation after pydantic's
  own (`Valid`), against the profile when made from one, so a slice's rules are enforced though a
  class cannot say them. `model_json_schema()` is the profile for a model's structured output or
  a tool's input: the blood-pressure profile of the README is 8 KB compact, 81 KB whole.
  **Held to US Core**: every published example whose profile is in context, read by the class
  made from the profile it claims (whole and compact) and written back, is the same JSON (432 of
  432 here; the test runs a third). That oracle found the three rules above marked BASE,
  `_name` and slices.
- **One executable, both protocols**: `raco fhir-api mcp …` hands its arguments to mcp-cli's
  `main` (now provided; `lazy-require`, so a standalone build carries it). The wheel is the same
  63 MB and carries the MCP server — the size question of the section above is closed.
  `agentfhir mcp` runs the bundled `fhir-api mcp`, else `fhir-mcp`, `fhir-api`, `raco fhir-mcp`.
  `FHIR_MCP_COMMAND` (fhir-mcp `mcp/init.rkt` `carried-command`; a line, or a JSON list of words)
  is the command `init` writes into `.mcp.json` and CLAUDE.md: `agentfhir mcp` when the Python
  package runs it.
- **`agentfhir.Workspace(dir, data=, packages=, tools=, agent=)`** (`workspace.py`): the MCP
  server as plain values for a loop the user writes — `tools("anthropic"|"openai"|"mcp")`,
  `call(name, arguments) -> ToolResult` (a str with `is_error`; an unknown tool is an error
  ANSWER, never an exception), `answer(tool_use)`/`answers(content)` (the Messages API's
  `tool_result` blocks), `instructions`, `reads_only(name)`, `read(uri)`, `Workspace.init`. It
  calls no model. `agent` is the MCP client's name, which a commit's Provenance records. The
  README's Anthropic loop is shown in a fence the test does not run (```` ```py ````).
- **The manual picks README examples by their text** (`fhir-api.scrbl` `example`): by number,
  the Writing-data section had been showing the terminology example since the README gained one.
Not done, named: fields for a profile's slices (a model per slice); pydantic classes for a
choice as one tagged union; `Workspace` over several processes; the structure of an extension
by its definition (an `extension` entry is the base Extension class).

## agentfhir: a class for each slice, writes to a server (2026-11-28)
The owner: "Also continue the suggested next steps" — the four the section above named as not
done, each with a test.
- **A slice has a shape** (fhir-api `api/structure.rkt`): each named slice of an element carries
  `shape`, the class of one entry. `slice-index` reads a slice as an index of its own — what the
  definition says of the element outside its slices, each element the slice says more of in its
  place, ids without the slice's name — so the same `shape!` reads it (a published snapshot holds
  every element under a slice; one made here holds those the differential names). A slice typed
  with an Extension and no elements of its own is that Extension's own structure (`defined-shape`,
  through `#:resolve`; made once a call, its classes merged unless a name would mean two things).
  A choice's slice by type (`value[x]:valueQuantity`) is the member's own constraints (its
  minimum, what it assigns, a class of its own when it constrains inside), and a choice of one
  value with such a slice required offers that member alone. `own-slices`: an element index
  lists slices by PATH, and an element inside a slice has the path of the one outside — the
  unsliced component had been given the systolic slice's type slice (the functions test's
  "any other entry may hold a string"). `whole?`: an inline class only where the snapshot names
  every element of the datatype. Classes are named after their index (`naming`: a datatype's
  backbone is `TimingRepeat`, it was `<Root>Repeat`; a dived choice `…ValueQuantity`, it was
  `…Valuex`). In compact, an element with a named slice is kept.
- **Python** (`_classes.py`): `Model.fhir_slices[element][name]`; `_Plan` works out which classes
  the definition SETTLES (it requires something and every required element has a default) — a
  required element of such a class starts as an object of it, a list as an entry of each slice
  it requires when those are settled (US Core's vital-signs category is never said; a systolic
  entry is `Systolic(valueQuantity={"value": 120, "unit": "mmHg"})`, its code, system and unit
  code filled). Every class-typed
  field takes an object of another class made from FHIR (a slice's, the same datatype of another
  `model()` call) as what it says (`BeforeValidator`, `as_given`). A choice is read by its stem
  (`observation.value`: `_choice`, a property). Oracle, in the test: US Core's examples whole
  (432 of 432 here), and each entry of a named slice read by the slice's class and written back
  (168 of 168).
- **`AsyncFhirContext` is typed** (`generate.py` writes `aio.pyi` from context.py's own source
  text, so the same under any Python; `--check` holds both generated files): mypy sees
  `await fhir.validate(…)` as an `Outcome` and refuses a method that is not there.
- **`commit` to a FHIR server** (`remote`; fhir-mcp `hub.rkt` `call-allowing-remote-writes`, for
  the call alone): a stage is compared with what the server holds; a commit that does not say
  `remote: true` is refused before anything is sent. `tests/remote-write-test.rkt` runs it
  against fhir-server's store behind its HTTP layer in the same process. Python:
  `stage.commit(reason, remote=True)`, `fhir.write(…, remote=True)`.
Taken out again the same day (the owner: "I don't want to add too much unnecessary complexity";
asked which, they named these two): a table answered as cells with dict rows made lazily (a
second answer shape for 20 ms on 20,000 rows), and a partly given element completed with what
the profile assigns inside it (hidden behaviour; the engine's validation says what is missing).
The rule for this package: a new answer shape, or anything a caller did not write appearing in
their data, needs a reason stronger than convenience.
Not done, named: reading sorted into slice classes (which slice an entry is of is the engine's
to decide: a `slices` answer from validation would carry it); a choice as one tagged union; a
transaction Bundle for a server write.

## The Python client, simplified (2026-11-28)
The owner: "Do a simplification pass over the Python client." Four reviewers read it (reuse,
simplification, efficiency, altitude); their verdict was that it is lean, with the excess in
plumbing. Applied, behaviour and public names unchanged (104 tests, the README's output as it was):
- **One way to start and stop the engine's process** (`_server.py` `start`, `stop`): `Server` and
  `Workspace` each had their own Popen wrapper and three shutdown ladders between them
  (`Server._abandon` is `close(grace=0)`, which kills before it waits); `Workspace` writes its
  lines with `encode`; "no MCP server to start" is said once (`cli.NO_SERVER`).
- Said once where it was said twice or more: a pydantic object's JSON text (`models._model_text`),
  an operation's inputs without the ones not given (`context._stated`), url-or-VCL (`_URL`), a
  required single primitive (`_classes._required_primitive`), a magic's kept answer
  (`jupyter._answer(thunk, out)`); `%%fsh` builds the project with the cell and keeps it only on
  success (no roll-back).
- Gone: `_OrOnlyExtensions` (a `WrapValidator` does it), `_many`'s fallback (the engine always
  says `many`), `classes_of(module=)`, `bundled_command(tool=)`, `Data._toolkit`, a branch of the
  stub generator that never ran. `aio.CALLS` is read off `FhirContext` (it was a list kept by
  hand, and `AsyncFhirContext.commit` had no `remote`).
Looked at and left, each for a reason: `_each`'s own threads (a thread pool would move part 0
off the caller's thread: an interrupt would no longer stop it, and a warning would be placed
elsewhere); the per-call `Timer` under `timeout` (it also covers a blocked write; `select` does
not); `expand`'s two routes (one route changes the order of a printed dict's keys); the engine
saying a table's notes as reply warnings (an engine change; `raw` would start warning). Named,
not done: a `FhirContext` is held until the interpreter exits (`atexit`), so a program that
makes many keeps them and the classes `model` cached; the notebook starts its process at the
first magic, not at `%load_ext` (the first cell pays about a second).

## The Python client, third pass: the languages (2026-11-28)
The owner: "Do another pass on improving the performance and api quality for the python access
to the fhir languages." Measured first (each language timed from Python, first call and again),
then used as a newcomer would, mistakes included. `clients/python/bench/compare.py` prints a
second table, "the languages"; the README has it.
What was slow, each found by a profile:
- **A CQL library over many patients** held every record of a class to every patient (cql's
  CLAUDE.md: `patients-data`): 200 patients and 1,000 observations 1.4 s -> 16 ms in the engine,
  32 ms from Python for a library of four defines.
- **A map's text was parsed at every transform** (fml's `parse-fml` remembers it): 5.3 -> 0.5 ms.
- **A first search over loaded data wrote each resource as some thirty statements**
  (fhir-mcp `mcp/search-index.rkt` `build-search-index`): it is written as a bulk load writes
  (fhir-server `store/bulk.rkt`, prepared in this process: a pool of one worker is the process
  itself), and the resources are deduplicated by key (pair by pair, 1,200 took as long as writing
  them). 1,200 resources: 1.6 s -> 0.45 s before the first search answers.
- **First calls the warming did not cover.** `warm-steps` (fhir-api `api/functions.rkt`) gained a
  value set's expansion, a VCL expression and a map: after a few idle seconds a first transform
  is 11 ms (0.9 s) and a first expansion 4 ms (0.7 s). And two loads nobody needed: `$transform`
  loaded R5's types in an R4 process (fml), and vcl's `run` waited for every package's
  operations to find `$expand` (vcl).
What was wrong or awkward, each with a test doing what the newcomer did:
- **CQL said nothing of a misspelt element** (`Patient.gendr` was null for every patient) **and
  made an empty Concept of an inline Coding** — both in cql's CLAUDE.md. The second was a wrong
  answer, silently: `[Observation: code ~ ToConcept(Coding { … })]` found nothing.
- **A source error's message is its problems at their places**, in every language (Python
  `errors.py` `failure`: `file:line:column: error: …` a line each, from the diagnostics the
  server sends). The engine's own sentence named the place for some (FSH) and not for others (a
  map: "unexpected `>`"; CQL when run; a view), and VCL's was wrapped in `VCL: invalid encoding
  "…" (see https://…)`. A `Diagnostic` with no file prints `1:11: error: …` (it began with a
  colon).
- **A view asked without a file says where its misspelt element is** (sql-on-fhir's `run`), and
  **a broken VCL expression given to `$validate-code` or `$expand` is refused for what is wrong
  with it** (fhir-tx `service.rkt` `implicit-vcl-problem`, `operations.rkt` `target-valueset`:
  it was "ValueSet http://fhir.org/VCL?v1=… is not in the data source or the packages").
- **CQL parameters take Python values** (`context.py` `cql_literal`, `_parameters`): a number, a
  boolean, a `date`, `datetime` or `time`, a `Decimal`, a tuple of two as an Interval, a list;
  text is still a CQL expression. `parameters={"Measurement Period": (date(2025, 1, 1),
  date(2025, 12, 31))}`. `cql(…, over="Patient/ann")` asks for one patient.
- **`fsh(text, project=)` answers what the TEXT defines** (it runs the text as a file of the
  project, the fsh workspace's `run`): it handed back the project's own profiles with it.
- **A table's rows read in the columns' order** (`results.py` `_in_order`: the engine writes an
  object's keys by name, so a patient's row printed `patient` last). Done in Python, 3.5 ms for
  20,000 rows of three columns; an ordered object in the engine's JSON writer was weighed and
  left (a new value kind in the foundation for the order of a printed dict).
- **A search index's temporary store is removed with its process** (fhir-mcp `mcp/search-index.rkt`
  `remove-store-files!`, at the plumber's flush): every process that searched data given in a
  call left three files in the temporary directory — 972 of them were there after a day's
  tests, on a disk with 250 MB left. And fhir-server's temporary app store
  (`capability/store.rkt`) had always left two: `path-add-extension` writes the name's own dot
  as `_` (`x_db-wal`), so the log's files were never the ones removed. Both name them by
  appending.
Gates: cql 940 tests, fml 350, vcl 338, sql-on-fhir 1,591, fhir-tx 124 and its suite 601/601,
fhir-api and fhir-mcp 2,041, fhir-server 1,077, fhir-examples 4,802; the Python client 108, its
README's examples run. Every conformance floor where it was. `build-tools.sh` names
`fhir/store/bulk` for the function server (the search index loads it by name).
Not done, named: a descent reader for the mapping language (0.3 s of a process's first map is
loading brag's tables; a cold first transform is 1.8 s); an ad-hoc CQL query's error is placed
at 1:1 of the query; `sql` over resources given in a call (no table per type there) says only
that the statement names none of the tables; a resource's own keys still print by name
(`resourceType` is not first in a dict the engine answers).

## Modules that keep what their build computed (2026-11-29)
The owner asked whether the languages "compile with macro expansion directly to native", then to
build what the answer described. They did not: a `#lang cql` or `#lang fsh` module was CHECKED when
built (the reader translated or compiled it and threw the result away) and compiled again each
time a process loaded it — CQL a third time at its first `evaluate` — with the whole compiler
loaded to do it. Measured first (one machine): a small CQL library 93 ms a load and a measure
library with eight includes 130-150 ms, on top of 0.48 s of module language; a small FSH profile
29 ms and whole mCODE as one module 1.5 s, on top of 0.45 s.
Now a built module holds the result as a literal and loads no compiler (cql/CLAUDE.md, "A built
module runs from the translation its build made"; fsh/CLAUDE.md, "A built module keeps the
resources its build compiled"):
- **CQL** keeps the library's ELM and the ELM of every library its includes reach; `evaluate` links
  runtime libraries from them. Held to the source route over the four eCQMs and 76 patients:
  2,051 definitions, none differ.
- **FSH** keeps the compiled resources when the file compiles on its own (its text, its
  sushi-config.yaml, the packages) under its own FHIR version's types; a file that needs a name
  another module defines, or that defines a Logical model, is compiled when loaded, as before.
  Held to `compile-project`: whole mCODE as one module, 349 of 349 resources the same.
- **What a build read is a dependency** (`register-external-file`, from the module-begin macro):
  included `.cql` files, the bundled FHIRHelpers, `sushi-config.yaml`, dependency packages. `raco
  make` rebuilds a module when one changes; a program run over compiled files without it runs
  what was last built, as any Racket program does (consistently: a CQL module holds its includes'
  translations too).
- **Measured, whole process, best of 5** (Racket alone is 70 ms): a program that only runs a small
  CQL library 474 -> 302 ms; one that only requires a small FSH profile 451 -> ~170 ms;
  fhir-examples' intake pipeline (FSH + the mapping language + CQL) 1,050 -> 824 ms — what is left
  there is the mapping language, which runs a map and validates its result by the FHIR types at
  run time. Compiled files grow (a measure library with eight includes 49 -> 138 KB; mCODE 590 ->
  656 KB).
- **Found on the way, in the old FSH module language**: a module beside a configuration with
  dependencies failed when loaded and its build silently skipped the rule checks (fsh 3f2b34e);
  an R4 project's Instances were compiled by R5's types (39 of mCODE's 349 resources differed), and
  a configured R4 project without dependencies against the R5 core package; a configured module's
  definitions took the compiler's `active`, not the configuration's status. All four follow
  `compile-project` now.
- **Decided against**: generating Racket code from a library (the closure compiler is ~5% over the
  tree walker on the eCQMs, whose time is retrieval and navigation: a third evaluator to hold
  equal to two, for a few percent). The mapping language and VCL modules, named here as not
  done, are the next paragraph.

**Second part: the mapping language, VCL, and what loads to start** (the same day; the owner:
"Continue with the next steps"). Measured first, as before; the larger finding was not in the
modules but in what every process LOADED before doing anything.
- **VCL** (vcl/CLAUDE.md): the reader compiles the expression and the built module quotes its
  source, AST, compose and ValueSet; it requires neither parser nor compiler at any phase.
- **The mapping language** (fml/CLAUDE.md): a built module keeps the AST, the StructureMap and
  WHERE each rule, source and target was written (`fml/located`: the parser keeps places beside
  the AST by node identity, so a quoted copy had none and the module parsed its own text again at
  its first transform). A rule that fails at run time is still named at its line.
- **Loaded when first needed, not to start** (`lazy-require`, which a standalone build carries):
  brag's parser of the grammar in vcl, fml, cql and fsh (44, ~120 with what it brings, 76 and
  43 ms — fhirpath's already was; descent reads every correct text, or nearly); in fml the
  terminology service (130 ms: only `translate` by ConceptMap and `memberOf()` ask it),
  FHIRPath's text reader (50 ms: only a StructureMap read back from JSON has expression text),
  `racket/random` (40 ms, 170 files of the foreign-function library, for `uuid()`) and the
  checker (at the first `#:validate`); in fsh the typed nodes (`resources`) without the compiler
  (`fsh/types`).
- **Measured, one machine, back to back, best of 10, whole process** (Racket alone ~95 ms; the
  two "after" runs given, the machine was not quiet): a program that requires one `.vcl` module
  227 -> 185-188 ms; one `.map` module 399 -> 276-304; fhir-examples' intake pipeline (FSH + map
  + CQL, validated) 864 -> 663-740; `raco cql` running a small library over a patient 589 ->
  ~533; `raco fsh check` on a small project 622 -> 460-527; `raco vcl <expr>` 262 -> 193-214;
  `raco fml --transform` 704 -> 578-612. What a first transform still pays is its FHIR version's
  types (~140 ms) and, validated, the validator with FHIRPath's reader (invariants are text).
- **Tests**: vcl `tests/module-test.rkt` (no test had ever BUILT a `#lang vcl` module: a slip in
  the module language's template passed the whole suite), fml `tests/kept-module-test.rkt` and
  `located.rkt`'s own (the places put back onto copies of all 58 corpus maps; 59 checks fail when
  they are not), fsh's kept-module test (`resources` leaves the compiler undeclared). Suites: vcl
  349, fml 484, cql 950, fsh 884, fhir-tx 124 and 601/601, fhir-mcp + fhir-api + fhir-lsp 2,128,
  fhir-examples 4,802, the Python client 108; every floor where it was.
- **Decided against then, built after** (third part, below): the bundled FHIRHelpers
  precompiled for the routes that run CQL from text. It costs a process about 25 ms (parse 11,
  translation the rest); the grammar those same routes loaded for nothing cost 76 and is one
  line to defer. The objection was a second STORED form with its own staleness rules; the
  owner's answer needs none.
- A lesson of the pattern, met three times in this work: a macro template that names a pattern
  variable like an identifier of the module it writes (`expression`, `document`) substitutes the
  DATA for the name (`(define #s(vcl-sub …) …)`). Name pattern variables apart (`kept-…`).
  And a `for-syntax` require of the compiler still DECLARES it in every process that loads the
  built module: do the build's work in the reader, which only a build loads.

**Third part: the engine's own libraries, and the rule in one place** (the same day; the owner:
"FHIRHelpers could be precompiled in the engine as native code. No need for it to be stored as
ELM or CQL? Just the source can be. I want to do a pass on the quality of the implementation of
this idea").
- **`fhir/lang/kept`** (new, the foundation) states the rule the four module languages follow —
  the reader does the build's work and writes ONE form; the module language quotes it and
  requires no parser or compiler at any phase; what the build read is registered; what only some
  programs ask for is made on first use — and holds what they each had a copy of:
  `define-forced` (a module's value made when first used), `define-reader-form` (the reader's
  form used anywhere else is a syntax error naming the language), and, as `(submod
  fhir/lang/kept testing)`, what a language's build test needs (`build!`, `in-new-namespace`,
  `declared?`, `external-dependencies`). cql, fsh, fml and vcl use them; their four tests no
  longer each carry their own `managed-compile-zo` and `.dep` reading.
- **The engine's own CQL** (cql/CLAUDE.md, "The libraries the engine ships are translated when
  the engine is built"): `cql/bundled` parses and translates `libraries/*.cql` while it is
  compiled, by a macro that loads the parser and the translator only while it expands; the
  repository stores the `.cql` alone, an edit to one rebuilds the module, and a process that
  runs CQL parses and translates no FHIRHelpers (19.5 -> 2.7 ms where it is included; a `#lang
  cql` module that includes it no longer carries a copy: 58 -> 33 KB). Whole commands move
  inside their noise: this is the right shape more than a speed-up.
- **What the pass removed**: cql's `shared-translation` and `library-file`, the dead "no form"
  branches of its module language and an ELM JSON text written at every load; fsh's unused
  `with-config`, a table of canonicals rebuilt at every `canonical-of`, a stale sentence; three
  spellings of the reader-form error.
- **"As native code"**, answered with a measurement: what a build keeps is DATA (ELM, FHIR
  JSON, an AST) inside a compiled module whose Racket code is machine code; the CQL itself is
  run by the closure-compiling evaluator, as before. Machine code for each CQL function means
  generating Racket from ELM — a third evaluator to hold equal to two. What it could win: a
  FHIRHelpers conversion costs about 2 µs a call (`ToString`), 8 µs (`ToConcept`), against a
  measure's retrieval and navigation. Not built.

## A bulk load's workers write; the store copies (2026-11-30)
The owner: "Almost 2 minutes to load under 1 million resources doesn't seem great", then "Profile
the load writer and make it faster too". Measured first, on the 61,396-resource sample (one store
of 305 MB fits on this disk; the whole dataset's does not). What I had said before profiling — the
single SQLite writer is the limit — was wrong in its cause. The writing PROCESS was the limit, and
SQLite was the smaller part of what it did:
- **Where the 14 seconds went.** The workers handed back each resource prepared (its text, hash and
  index rows): 102 MB of answers for 61,396 resources. The one process that writes spent 3.4 s
  reading them off the pipes and about 7 s binding them to statements, value by value, and the
  workers' 8.8 s of preparing (on four cores) barely overlapped with it.
- **A worker writes a shard** (`store/bulk.rkt`: Chunk `(list 'shard now bytes dir)`, `write-shard!`,
  `shard-schema`): the chunk's resources (made JSONB there) and their index rows go into a small
  SQLite file of the worker's own, with the store's table names and columns, no keys and no
  indexes. What crosses back is the file's name, how many resources, and whether an id comes twice.
  The store ATTACHes it and copies table by table (`copied-shard!`, `copy-statements`: `INSERT …
  SELECT … ORDER BY rowid`, the dictionary `INSERT OR IGNORE`), one transaction a shard: no row
  passes through Racket.
- **Only what is new is copied.** A shard holds version 1 of each resource, so it is copied when
  none of them has a version in the store (`stored-already`, asked of `fhir_history`'s key) and
  none comes twice in it. Otherwise that chunk is asked for again PREPARED and written statement by
  statement as before (`write-prepared!`: the version looked up, the text stamped again, the old
  index rows replaced), and so are the groups not yet asked for: a load that meets one stored
  resource is most likely a load of stored resources. The two routes are held to `fhir-update!`
  table by table: `tests/bulk-test.rkt` (each route alone, with workers and in this process) and
  `tests/shard-test.rkt` (a load that meets both: an id again in a later chunk, an id twice in one
  chunk, new resources into a store that is not empty, some stored and some new; nothing left in
  the temporary directory). `tests/store-contents.rkt` is the comparison the two share.
- A worker remembers which dictionary rows (what a code is called) it has put in a shard, for ONE
  load: a load is known by its directory (`prepare-chunks`), since a loader may serve several stores.
- Groups of 32 chunks, not 8: the workers were idle between groups (10.4 s, 9.0 s, and 9.4 s at 128).
- **Index extraction** (a worker's largest part: 113 of its ~270 µs a resource; an Observation 166
  -> 119 µs), by profile: a date was parsed twice (once for its UTC range, once for the range as
  written) by a large regexp and written with `format` — `date-ranges` reads it once,
  `full-parts` reads the two usual forms a character at a time (held to the pattern,
  `pattern-parts`, over 31,360 texts), `pad2` is a table; a reference's target is read from the
  end of the text (`reference-target`, held to `reference-target/pattern` over 24,641 texts); and
  `path-branches` hashed each search parameter's whole expression text for every parameter of
  every resource (FHIR's `date` is 1,500 characters: an eighth of extraction) — remembered by the
  string itself (`branches-of-string`, weak, by identity) before the text.
- **Measured**, one machine, three runs each, one after the other (`store-bench.rkt load`): the
  sample's load 13.6-14.1 s -> 9.3-9.5 s; index extraction in one process 7.2-7.5 s -> 4.9-5.2 s.
  Of the 9.4 s about 1 s is making the loader and another 1 to 1.5 s the workers loading the
  types (fixed costs: a sixth of a sample, nothing of a large load), about 2 s the search indexes
  built at the end and the checkpoint; the rest is four workers and the copying process on four
  cores. NOT measured: the whole MIMIC load (3 min 19 s before, on another machine). From the
  sample's steady rate it should be near half that; that is an estimate until someone loads it.
- Tried and taken out: `PRAGMA threads` for the final index build (no difference on the sample).
- Left, named: fhirpath's contracted `fp-eval` is about a tenth of extraction (its `unchecked`
  interface is for its own modules); each search parameter is evaluated on its own, though many
  share a path's first steps; a worker's JSON is parsed, stamped and written out again where
  splicing `meta` into the bytes would do; the final index build is one thread.
- From the same session, for the server (measured, not changed): the HTTP layer answers
  a read in 1.0 ms (median, a connection a request), about 930 requests a second from one client
  and 1,900 from eight on this machine; a search of ten 2.9 ms; a validated create 3.6 ms. It
  closes the connection after each request and has no time or size limits: what "production
  grade" would take is in the owner's answer of that day, not built.

## A package index reached by two threads at once (2026-11-30)
Found by fhir-examples' value experiment (its B runs score sessions on threads of one process):
`force: reentrant promise` from the terminology index. A package's index (`fhir-tx/terminology/
index.rkt` `index-of`), each of its lazily read entries, the definitions index's entries
(`fhir/sd/sd-index.rkt` `load-index`) and a store data source's lazily built search catalogue
(`fhir-server/store/data-source.rkt`) were plain promises, and a plain promise forced by a second
thread while the first is still inside it raises. Racket's own threads are enough to meet it: the
HTTP layer answers each request on a thread of its own, so two validated writes reaching a cold
index together could fail one of them. They are `delay/sync` now (the second thread waits and
gets the value). The terminology index's test reaches a cold copy of the R4 core package from
twelve threads. Gates as they were (terminology 601/601, the validator's and the server's tests).

## A guide written new, held as HL7's validator holds it (2026-11-30)
fhir-examples' value experiment N (its RESULTS.md, "N"): four use cases invented by an agent that
has not seen the toolkit, each a brief in three versions and 215 to 280 records a version with
whether each meets it; sixteen lineages for each route write the guide and keep it up through the
changes; every guide is judged by HL7's validator on held-out records. **FSH with this toolkit:
86.9% of records right. FHIR JSON with HL7's validator: 99.1%** (−12.2 points, −18.8 to −6.4), at
the same tokens. For the use case the owner named ("developing applications and data models with
FHIR. Creating new IGs for use cases") the toolkit's route was the worse one, and the cause is
one thing: on every one of the 1,061 conforming records HL7's validator refuses under an FSH
guide, this validator had said valid. On published guides the two agree on 99.9% (the gates);
on a guide nobody has published they agreed on 86.5%. Read record by record, 590 were this
validator forgiving or not looking, 471 HL7's validator departing from the specification or
unable to decide offline (fhirpath/CLAUDE.md has those). What changed here, each with a case in
`fhir-validation/conformance/tests/validate-test.rkt` ("a guide written new"), every gate where
it was (IG validation 330 clean; mCODE, CARIN, SDC, AU Core, IPA, Plan-Net, Formulary clean;
validator differential fp 0 / recall 22; corpus 0 over-reported; R5 core invariants 2957/2968;
the generated servers; mCODE from FSH 283/283):
- **A constraint is read by whose it is** (`check-constraint`, `core-constraint?`). A GUIDE's own
  (its `source` is not a definition of FHIR itself) is held as HL7's validator holds it: an
  expression that answers NOTHING is not met (`value > 0` of a record with no value: its author
  means `value.exists() implies …`), one that fails WHILE it is evaluated (an execution error:
  several values given to a function of one, a text function asked of a date) is not met and
  says why, one this engine does not evaluate at all (an element the type lacks, `memberOf()`
  with no terminology server) is a WARNING that it was not checked. A constraint of the CORE
  specification is reported on a plain false only, as before: R4's ref-1 and que-0 answer
  nothing where they hold (R5 rewrote both), eld-11 is no FHIRPath. Tried first for every
  constraint: R4's ref-1 then refused 39 published examples and que-0 warned of every
  Questionnaire without a name; and counting every engine error as a failure refused mCODE's,
  CARIN's and SDC's own examples (us-core-3 asks `value.ofType(Quantity)` of a CodeableConcept,
  which this engine refuses before it runs).
  A constraint is evaluated LENIENTLY (`#:strict? #f`), as HL7's validator reads one: a choice
  element may be named as the JSON names it (`doseNumberPositiveInt <= seriesDosesPositiveInt`,
  which this engine's strict reading refuses and an agent wrote).
- **A snapshot says where each constraint is from** (`fhir/sd/snapshot.rkt` `sourced`): a
  constraint the differential states without a `source` is written with the profile's url, as the
  reference's snapshot generation writes it, so a profile written by hand is read as a guide's.
- **Inside a slice, at every depth** (`slice-member-issues`, now recursive; `entries-of`,
  `placed`). Only a slice's DIRECT children were held, and no constraint on an element of a
  slice was evaluated ("slice membership is not decided here": it has been, since the slice
  checks). Now the elements below a slice's id are walked with the entry — cardinality, fixed
  and pattern values, bindings, a choice's slice by type — and each element's constraints are
  evaluated on the value they are about (`constraint-issues-at`: the walk is over JSON, the
  typed resource is kept beside it in `current-root-node`, and a value is found in it by its
  instance location read as lenient FHIRPath, `node-at`). Issues are placed at the entry.
- **A slicing that cannot be evaluated is an error** (`pinned-beside`): a slice that says
  nothing at a value or pattern discriminator's path while an element BELOW it, or ABOVE it,
  carries a fixed or pattern value. HL7's validator refuses every entry ("the discriminator
  [code] does not have fixed value, binding or existence assertions"); this one matched by what
  the slice did fix, or decided nothing. Said once for the sliced element, with what to write.
  A slice that pins nothing anywhere still claims no entry (fail-open, as it was).
- **A closed slicing holds no entry outside its slices** (`slice-issues`): with `rules: closed`
  and every slice decidable, an entry that is certainly of none of them is an error. It was
  not checked at all.
**Run again** (the same use cases, sixteen FSH lineages, the toolkit as changed; fhir-examples'
RESULTS.md "N, after the fact"): 98.0% against the JSON route's 99.1% (−1.1 points, −1.9 to
−0.2), a conforming record refused under an FSH guide 20 times in 9,384 where it was 1,061, the
two validators the same on 99.2% of that run's records. Measured on the material the changes
were read from: it confirms nothing about another use case (that is N2, below). What is left
is the other direction — 132 records that should be refused for where a reference points, said
in FSH as `only Reference(Patient)`, which HL7's validator given a record alone does not hold
(the JSON arm's agents wrote an invariant on the reference's text), and neither does this one.
Done after it: **the constraints of an extension's own definition are evaluated** on each
extension of that url (`extension-constraint-issues`: `Extension: SalineBolus` with
`* valueQuantity.value obeys ext-saline`; 23 of the rerun's records were passed here and
refused by HL7's validator for one). **Decided against: holding a literal reference to its
element's target types** (`Group/g1` where `only Reference(Patient)`). It was written, and the
gate refused it: HL7's own validator test suite holds `fhirpath-good.json` valid with
`Practitioner/2` where the element takes an Organization, and this validator never flags what
the reference accepts. HL7's does hold it when it can follow the reference or is run with
-assumeValidRestReferences. Named, not changed: a code its code system lacks is not reported
under a binding whose value set nothing defines (the rule exists for terminology.hl7.org
systems a core package copies; a guide's own code system could be told apart by its package).

**N2, on four use cases nobody had seen** (2026-12-01; fhir-examples' RESULTS.md "N2"; the
toolkit fixed at 804ee14 before the author started): FSH with this toolkit 97.2%, JSON with
HL7's validator 99.6% (−2.3 points, −4.8 to −0.6), the two validators the same on 98.7% of
the FSH route's records. So the changes above carry to guides they were not read from, and
the route is still behind. What N2 found in this repository: the validator checks neither an
element's `minValue[x]`/`maxValue[x]` nor where an extension may be used (`context`); and a
value set of codes from a code system nothing defines, bound to an element of type `code`,
passes here and is refused code by code by HL7's validator (75 of the route's 229 wrong
verdicts, one lineage).
**Done after it** (after the fact; each with a case in `validate-test.rkt`, every gate where
it was — seven published guides clean, validator differential fp 0 / recall 22):
- **`minValue[x]` and `maxValue[x]`** (`range-issues`, `compared`): a number against a number, a
  Quantity against a limit of its own unit (another unit is not converted: nothing is said), a
  date or time against one of the same precision and zone. They were not read at all.
- **A choice's slice by type in the ordinary walk** (`type-slice-issues`): what
  `Observation.value[x]:valueQuantity` and the elements below it say (a pattern, a range, a
  binding, constraints, `.code`) was held only inside a named slice, so FSH's `* valueInteger
  ^maxValueInteger = 5` and `* valueQuantity.code = #kg` on a profile's own element held nothing.
- **Where an extension may be used** (`extension-context-issues`): decided when every `context`
  of its definition is an element of a resource by its path and the extension sits on the
  resource or in one of its backbone elements; inside a datatype (the walk is the datatype's),
  or with a FHIRPath, extension, datatype or abstract-type context, nothing is said. A core
  package's copy of an extension decides nothing, as for its bindings.
The value set over an undefined code system is a warning of `raco fsh check` (fsh/CLAUDE.md),
not a refusal here: this validator's answer for such a code is the right one by the
specification, and HL7's is a limit of running it offline.
**Measured after them, on N2's own material** (fhir-examples' RESULTS.md "N2, after the fact"):
the two validators the same on 8,192 of 8,288 records of N2's FSH guides (8,179); the FSH
lineages run again 95.2% against 99.6% (−4.3, −13.2 to +0.3) — fifteen of sixteen right on
every record but 28 wrong-system codes HL7's validator offline passes, one at 39%: a regular
expression with `\.`, which FHIRPath's specification reads as `.` and HL7's engine refuses
(now a note of fhirpath/reference-notes, said by `raco fsh check`). Three runs, each finding
the check silent about the judge somewhere new: the list is not known to be complete.

The lesson is about the gates, not one defect: every oracle this validator was held to was a
PUBLISHED guide with its examples, which measures refusing wrongly; nothing measured passing
wrongly on rules their author has not yet debugged against the reference. N's material
(`fhir-examples/value-experiment/new-guide/tasks/`: briefs, records, HL7's verdicts on agents'
guides) is the first such oracle.

## An application from its guide: what a generated server holds a write to (2026-12-01)
The owner: "I want to find a way to measure the effectiveness of developing software directly with
this tooling. The idea of FHIR IG Driven development." The measurement is fhir-examples' value
experiment I (its PROTOCOL.md; `value-experiment/ig-driven/`): a small FHIR service built from
requirements and kept up through two changes, with the toolkit (a guide in FSH, served by
`serve-ig`) or by hand in Python, judged by scenarios of HTTP requests its developers did not see.
Walking that route by hand BEFORE the experiment's author started (an INR clinic of my own) showed
that a generated server could not be an application yet; changed here, each with a case in
`fhir-server/tests/app-guide-test.rkt`:
- **The system profile** (`store/ig-server.rkt` `system-profiles`, `write-errors`'s Held): a type's
  `rest.resource.profile` in the guide's CapabilityStatement — FHIR's "profile every resource of
  the type on this server meets" — is held on EVERY create and update of the type (single writes,
  a Bundle's entries, the loader's `ig-server-put!`), whatever the resource claims.
  `supportedProfile` stays what a resource may claim. A generated server held a write only to what
  it claimed in `meta.profile`; an application's client claims nothing, so an INR of 24 was stored.
  A system profile nothing defines is a warning when the server starts. The example loader's
  parallel validation does not apply it (the examples are the guide's own; an application runs
  with `--no-examples`).
- **`referencePolicy: enforced`** (`literal-references`, `unheld-references`, `reference-outcome`):
  a create or update of such a type whose `Type/id` reference names a resource of a SERVED type the
  store does not hold is a 422 naming it. Held on single creates and updates; not on delete, not
  inside a transaction Bundle (its entries may refer to one another).
- **`raco fhir-server serve-ig <guide directory>`** (`server-cli.rkt` `guide-package`): a folder
  with a sushi-config.yaml is compiled and packed for the run through fsh (loaded on demand: a
  build dependency only); its problems print as `raco fsh` prints them and an error stops there.
- **`store/app-guide.md`**: the route on one page (a whole small guide; what each line of the
  statement makes the server do; where each kind of rule goes; what a guide cannot say), every
  statement run by `tests/app-guide-test.rkt`. It is what the experiment's toolkit arm is given.
  Not yet a `learn://` topic.
Gates as they were: US Core's server 0 unmet, 2690 search probes, mCODE from FSH 283/283, the
measure server 60/65; the suite's other tests unchanged. After changing `ig-server`'s struct,
`raco make fhir-server/tests/*.rkt`: three tests failed with `instantiate-linklet: mismatch` on
stale compiled files, not on behaviour.
Known and left for the experiment to price: a guide cannot state a rule about other stored
resources (uniqueness, a state that may not go back), and the generated server serves no
operation computed from the guide (CQL behind an OperationDefinition would be the way).
**What the pilot said** (fhir-examples' RESULTS.md, "I"; two use cases, three lineages an arm):
services built with the toolkit right on 99.3% of held-out steps, built by hand in Python on
100.0%, the hand build at about a third of the input tokens (the toolkit's 2.74 times, 2.31 to
3.25). Every toolkit developer wrote a guide and a program in front of the generated server,
because the requirements held rules across records; nothing wrong was the generated server's.
So for one small service with complete requirements, a guide is not the cheaper or the more
correct program. Where it is still to be measured: a guide that already exists (one command
against a hand build), standard requests nobody asked for, and two parties with an incomplete
brief. Do not present the generated server as the cheaper way to build a bespoke service.

## A choice named by its type in a hand-written differential (2026-12-01)
Found reading fhir-examples' N2 guides with both validators (its RESULTS.md, "N-small", last
paragraph): a profile written by hand as JSON stated `Observation.component.valueCodeableConcept`
with `.coding` and `.coding.system` below it. The reference reads a choice named by one of its
types as the type slice `value[x]:valueCodeableConcept` under a slicing by type that is CLOSED
(its messages say so); `fhir/sd/snapshot.rkt` read it as a new element holding only the children
the differential named, so the validator refused every other child of the datatype
(`coding.display` "is not defined") on conforming records. `typed-choices` rewrites such
elements, before the differential is applied, to the slice's path and id (the slice's own
element with its sliceName and its one type) and states the choice element itself as the
reference does — the named types only, required when a named type is — unless the differential
states the choice element, which is then the author's word. A path the base has as written, and
an id that already names a slice there, are left alone; this toolkit's FSH compiler never writes
the typed form, so its guides are unaffected. Cases in
`fhir-validation/conformance/tests/validate-test.rkt`. Gates as they were: snapshot conformance
paths 80/80, cardinality 476/478, types 235/236; IG validation 330 clean; validator fp 0 /
recall 22; mCODE from FSH 283/283; fsh's corpora; `raco test -p fhir-examples` (5,067 tests).

## A datatype profile named by a type; a service over a guide that exists (2026-12-02)
fhir-examples' value experiment J (its RESULTS.md, "J"): a published guide the validator had
never been set beside HL7's on (AU Core 2.0.0), six profiles, 628 records judged by HL7's
validator, and a service that must accept exactly the valid ones. A server generated from the
package AS PUBLISHED refused every write (405): AU Core's own CapabilityStatement asks for read
and search only, and the server does what the statement says. A 25-line guide that depends on
AU Core and states the writes was right on 96.1% of the 493 held-out records with no valid one
refused and no session; Python by hand 94.7%, by hand with HL7's validator to check against
96.8%, with `fhir.resources` and `fhirpathpy` 94.1%, `pyfhircheck` off the shelf 65.9%. The
first comparison of the route that meets the protocol's second bar (not worse by three points
at two thirds of the cost); not the first (five points). Do not say more than that.
- **The validator holds a value to the datatype profile its element's type names**
  (fhir-validation `validate.rkt` `datatype-profile-index`, `datatype-profile-issues`). 17 of
  the 19 records it wrongly passed were one cause: AU Core types the slices of `identifier`
  with AU Base's Identifier profiles (`identifier:hpii` is an Identifier `au-hpii`: a type by
  pattern, a fixed system, a required value, three invariants), the slicing's discriminator
  (`type`) is pinned in that PROFILE, and nothing read it. Now: an element or slice whose one
  type names one profile that the packages hold as a constraint on that complex datatype walks
  each value against the profile (cardinality, fixed and pattern values, bindings, its own
  slices) and evaluates the profile's root constraints on it; `slice-pins` falls back to what
  the profile pins at the discriminator's path, so such a slice is told and its maximum held.
  An Extension's profile is its definition (as before); several profiles on a type, or one
  nothing here defines, decide nothing. AU Core's 628 cases: the same verdict as HL7's on 605
  before, **623** after, none refused that HL7's passes either way (fhir-examples
  `ig-driven/given.rkt`'s test holds 623 as a floor where the guide is fetched; a core-only case
  is in `validate-test.rkt`: SimpleQuantity's `comparator 0..0`). Scored again after the fact,
  the service guide is at 99.6% (491 of 493). Left: three sample cases that need the extensions
  package in context (a nested extension given twice), an extension slice's maximum inside a
  typed choice's coding, a code its terminology.hl7.org system lacks under an undecided binding.
  Gates as they were: IG validation 330 clean, validator fp 0 / recall 22, corpus 0
  over-reported, invariants 2957/2968; fhir-server (mCODE 283/283, US Core 0 unmet, 2690
  probes, measure 60/65); fsh 912 tests with every corpus floor; fhir-examples 5,082 tests (the
  fetched guides, the US Core floors 740/741, 3,145, 1,100).
- **`store/app-guide.md`, "A service over a guide that exists"**: the pattern J's first arm
  lacked, on US Core 6.1.0 (vendored): a sushi-config.yaml naming the guide under
  `dependencies` and one CapabilityStatement in FSH whose `rest.resource.profile` is the
  published profile. `tests/app-guide-test.rkt` builds it as written (a Patient with no
  identifier is a 422 naming us-core-patient; a delete is a 405).
The lesson is the same as N's, a fourth time: a published guide's own examples all passing
says nothing about records that are WRONG; only a third party's verdicts on changed copies
showed this, on the first guide tried that profiles its datatypes.

## A guide's dependencies as it declares them; `raco fhir fetch` (2026-12-02)
The owner, on J: "Deal with the gaps in my toolkit." J left five AU Core cases this validator
passed and HL7's refuses. Two were the walk; three were not the validator at all: AU Core declares
`hl7.fhir.uv.extensions.r4` and `hl7.terminology.r4`, `fhir/package-set` left both out of every
context BY RULE (they were "core packages", never dependencies), and a dependency that is not
installed was dropped without a word. After: AU Core's 628 cases, the same verdict as HL7's on
**628** (623), none refused that HL7's passes; US Core's third set 1,100 -> **1,112** of 1,118, the
one refusal kept by decision as before (fhir-examples' RESULTS.md, "The gaps J left").
- **Dependencies are what the package says** (`fhir/package-set`): `core-package-name?` is the
  core package alone (`hl7.fhir.r4.core`); a terminology or extensions package a guide declares is
  in its `package-set` like any other. `missing-dependencies` (name and version of each declared
  dependency nothing here provides, transitively) and `missing-dependencies-note` (one sentence
  naming them and the command that gets them): `raco fhir-validate --package` and
  `raco fhir-server serve-ig` print it on stderr. `package-file` takes a bare name as its newest
  version in the package directories (`--package hl7.fhir.au.core`).
- **`raco fhir fetch <package> [version] [--into dir]`** (`fhir/package-fetch`, loaded by name:
  `build-tools.sh` lists it): the package and everything it depends on from packages.fhir.org
  (`<registry>/<name>/<version>`; the entry's `dist.tarball` only as a fallback — it is another
  host), each checked against the registry's SHA-1 and written atomically; a version pattern
  (`3.3.x`, `latest`) resolves against the registry's list; what is already here is said as
  `have`. Into `--into`, else `FHIR_PACKAGE_PATH`'s first directory, else
  `<cache>/fhir-racket/fetched` (`fhir/spec-package` `fetched-package-directory`), which
  `current-package-directories` searches when it exists. `fhir-cache-directory` moved to
  spec-package.rkt (package-store.rkt re-exports the same binding: two contracts on one name
  broke a manual once).
- **A slice inside a slice** (fhir-validation `validate.rkt` `slices-by-id`, `slice-issues
  #:slices`): `slice-member-issues` holds the slices declared under the slice's own id
  (`medication[x]:medicationCodeableConcept.coding.extension:medicationClass`), so a nested
  slice's maximum is enforced. `element-slices` finds slices by PATH, which is the unsliced
  element's.
- **A code its code system lacks, under a binding that decides nothing** (`undecided-binding?`,
  `stale-copy?`). The rule had been: under a binding whose value set cannot say, a coding's code is
  left alone. HL7's validator still reports "Unknown code … in the CodeSystem …" there. Now a code
  is held to its code system whenever the packages hold that system whole, EXCEPT a
  terminology.hl7.org system read from a core package's snapshot with no `hl7.terminology*`
  package in context (those copies are years old: a code added since would be refused). A decided
  departure from HL7's, measured on US Core's third set: HL7's validator says nothing of an unknown
  code when a SIBLING coding of the same concept is in a system it cannot check offline (SNOMED
  beside v2-0487); this validator refuses it when the system is FHIR's own, a guide's own, or read
  from the terminology package. The stated plan ("a value set nothing defines still decides
  nothing") was narrower than what the measurements supported and is not what was built; the
  protocol's "as it came out" entry says so.
Named, not done: a guide's invariant that calls `memberOf()` is a warning that it was not checked
(constraints are given no terminology service); HL7's offline passes such records.

## Two guides the validator had not met; R4, R5 and R6 said plainly (2026-12-02)
**AU Core's third set and SDC 4.0.0** (fhir-examples' RESULTS.md, "The gaps J left, and two guides
the validator had not been set beside HL7's on"; HL7's verdicts committed before this validator ran
on them). As first measured, unread: AU Core 721 of 740, SDC 697 of 736. After every disagreement
was read: 738 and 717, the rest named. What was this validator's, each with a case in
`fhir-validation/conformance/tests/validate-test.rkt` (the last block):
- **A slice told by a value pinned inside a slice of its discriminator's path** (`slice-pins`,
  `nested-pins`, `required-slices?`, `unsliced-ids`): FHIR's blood pressure profile tells
  `component` by `code.coding.code` and fixes the code at
  `component:SystolicBP.code.coding:SBPCode.code`. Nothing was read at the discriminator's own
  path, so the slice was undecided. An entry is the slice's when it holds EVERY value pinned in a
  slice that is required all the way down (as HL7's validator decides it: AU Core adds a required
  SNOMED slice beside the LOINC one). `slice-pins` answers several Pins for one discriminator.
- **A `contentReference` is followed into the definition its url names** (`referenced-element`):
  `http://hl7.org/fhir/StructureDefinition/Questionnaire#Questionnaire.item` in a profile's
  snapshot is the BASE type's item, so what the profile says of `item` is not said of an item
  inside an item. (HL7's validator alternates: asked directly, the same doubled extension is
  refused one item deep, passed two deep, refused three deep. Not followed.)
- **What an element says is said of the elements defined as it** (`invariant-sites` =
  `own-sites` + `referenced-sites`): a Questionnaire's que-1 and que-6 on an item inside an item,
  at any depth (`item.repeat(item)`); `ValueSet.compose.exclude` as `include`. They were evaluated
  on the outermost occurrences alone.
- **A Quantity that names a system names a code of it** (`unknown-code-issues`).
- **A canonical written `#id` names a resource contained in this one**
  (`local-canonical-issues`, `current-contained-ids`).
Named, HL7's, not followed: it loads the newest extensions package it has, not the one the guide
declares (SDC's own framingham example is refused by a context invariant that changed between
them); it applies R4's que-12 as corrected (`> 1`; R4 publishes `> 2`). Named, not done: an
extension's `contextInvariant` is not evaluated. Gates as they were (IG validation 330 clean, fp 0
/ recall 22/26, corpus 0 over-reported, invariants 2957/2968, mCODE from FSH 283/283, US Core
server 0 unmet, 2690 probes, measure 60/65; fhir-examples' US Core floors 740/741, 3,145, 1,112).

**R4, R5 and R6.** The owner: "I also want to note that I can handle r4 r5 and r6?" Checked by
running each tool under each version, then written as a table on the docs front page ("FHIR
versions: R4, R5 and R6") and one sentence of the README. R6 is its fourth ballot (6.0.0-ballot4).
- All three: the types and JSON (R6's core package 2,805 of 2,805 round trip:
  `fhir/tests/example-roundtrip-r6.rkt`), the validator, FHIRPath, FSH, a server generated from a
  guide, the store, SQL on FHIR views, terminology (by the core package given).
- R6 only: `#lang fhir/capability`. R4 only: CQL's FHIR model. R4 and R5 only: the mapping
  language, the workspace (fhir-mcp) and fhir-api / the Python package, each of which says so when
  asked for 6.0.0.
- Two things did NOT handle R6 and were said nowhere: `raco fhirpath` had no `--r6` (the engine
  read R6 from Racket), and an FSH project stating `fhirVersion: 6.0.0-ballot4` was compiled, in
  silence, by R5's types against R5's package. Both fixed (fhirpath/CLAUDE.md, fsh/CLAUDE.md).
- **`fhir-server/tests/versions-test.rkt`** (`versions-guide.rkt`, one process a version): the
  same small guide written in FSH for 4.0.1, 5.0.0 and 6.0.0-ballot4 — compiled, packed, served by
  `make-ig-server`; `/metadata` says the version; a record in the version's words is stored and
  found by search; one without the profile's required date is a 422 naming the profile; one in
  another version's words (`medicationCodeableConcept` under R5 or R6, `medication.concept`
  under R4) is a 422 naming the element that version lacks.
What it would take for the workspace and Python: `workspace-r4?` is asked in twelve places (the
tower and the core package, in fhir/lang/workspace, the hub, fml's and the other languages'
workspace supports) and would become a three-way `types-module`/`core-package` as fsh's now is;
`fhir-versions` in fhir-api's session; CQL would stay 4.0.1. Not done: R6 is a ballot and no
guide is published for it, so there is nothing yet to hold a workspace to.
Also from that day: the front page's Limits said the server does no conditional writes (done on
2026-11-27).

## R6 in the mapping language, CQL and the agent workspace (2026-12-02)
The owner, the same day as the versions table: "Can I get FHIR r6 to work with mapping language cql
and the agent workspace?" The table had said no to all three. Each now reads R6 (its fourth
ballot), CQL also R5; Python (fhir-api, `agentfhir`) still does not, and is the only "no" left on
the docs front page beside the capability language's R6-only.
- **The workspace's release is one question** (`fhir/lang/workspace`): `workspace-release` ("R4" |
  "R5" | "R6"), `workspace-types-module` (`fhir/r4/schemas`, `fhir/r5/schemas`, `fhir/r6/types`),
  and `workspace-core-package` three ways; a `fhirVersion` of 6.x is no longer warned about.
  fhir-mcp's hub, search index and commit ask it (they chose between R4 and R5 in four places),
  `raco fhir-mcp init --fhir-version 6.0.0-ballot4`. fhirpath's, fml's and cql's workspace supports
  ask it too (their repositories). `workspace-r4?` stays for what is R4-or-not (CRMI's package).
- **The trail in R6's shapes** (`mcp/trail.rkt`): R6's AuditEvent names the event as R4 did,
  `type` and `subtype`, as CodeableConcepts (R5 has `code`); a commit in an R6 workspace wrote
  R5's shape and `check data:=true` then refused the trail's own record. Found with it, a defect
  in R5 workspaces since `audit: all` existed: a failed run's reason was written as R4's
  `outcomeDesc`, which R5 lacks; from R5 on it is `outcome.detail`.
- **The mapping language** (fml's CLAUDE.md): one loader of a version's types, `raco fml
  --fhir-version 4.0.1|5.0.0|6.0.0`, results validated against that version's package.
- **CQL** (cql's CLAUDE.md): the reference translator publishes a FHIR model for 4.0.1 alone, so
  the models for 5.0.0 and 6.0.0-ballot4 are GENERATED from each version's core package by the
  rules the 4.0.1 document follows (`cql/model/core-package.rkt`), with a FHIRHelpers for each.
  The generator is held to the reference: made from the R4 package, the model is the reference's
  684 classes, each with the same base, elements, types and code path. What cannot be held is the
  ELM of an R5 or R6 library: no reference translator has a model for those versions.
- **`fhir-mcp/tests/r6-workspace-test.rkt`** (since the next section `versions-session.rkt`, run
  for each version by `versions-workspace-test.rkt`) runs one R6 workspace through every language: FSH
  written, staged, committed; an R4-shaped element and a broken profile rule refused; search,
  FHIRPath, a view, SQL's `trail`; the trail's own records valid R6; a change as rules and its
  history; a map writing `medication.concept`; a CQL library and an ad-hoc query through the
  6.0.0-ballot4 model, a library for 4.0.1 told which model reads the workspace.
- `build-tools.sh`: the standalone `fml`, `fsh` and `fhir-mcp` carry `fhir/r6/types`.
- Method: after `fhir/lang/workspace.rkt` changed, the first R6 call failed with an arity error
  deep in a contract wrapper: fsh's compiled workspace support was stale. `raco setup --pkgs` the
  languages after ANY change to the foundation's workspace module, before reading an error.
- Not done, named: fhir-api and the Python package (`fhir-versions` in `api/session.rkt`, the tower
  choice in `api/functions.rkt`, the R6 core package in the wheel); a `uses …|4.0.1` map under R6
  runs against R6's type with a warning, as under R5 (one version to a process).

## Every version from every route (2026-12-02)
The owner: "Get the FHIR library working across all FHIR versions from anywhere." "All versions" is
the three this toolkit has types for: R4 (4.0.1), R5 (5.0.0) and R6 (6.0.0-ballot4). R4B (4.3.0) is
read as R4, whose types it shares but for a few resources; STU3 and earlier are not read. "Anywhere"
is every route: each command line, a Racket program, the agent workspace, the function server and
Python, a server generated from a guide.
- **One table of releases** (`fhir/release`, new): a Release is its name, its version, the module
  that registers its types, its core package and how a message names it. `release-of` reads a
  version as every route writes one ("4.0.1", "4.0", "4.3.0", "6.0.0", "6.0.0-ballot4", "R5", "r6");
  `release-named` raises naming the versions there are; `release-in-force` is the release whose
  types the process has loaded; `fhir-version-choices`/`fhir-version-list` are the usage line and
  the sentence. The workspace (`workspace-release` and the rest), the validator's, server's,
  terminology's and foundation's command lines, `package-set`, `ig-plan`, fhir-api's session, and
  in the language repos fml's `schema.rkt`, fsh's `types.rkt` and `pack.rkt`, fhirpath's and
  sql-on-fhir's command lines, cql's workspace and model generator all read it: there were a dozen
  version tables, each with its own pattern and its own list of what it took.
- **What was wrong, found by asking every route the same thing under each version** (the matrix
  is now three tests, below):
  - **Python and the function server read R4 and R5 only.** `fhir-versions` holds every release's
    version, `tower!` loads R6's types, `FhirContext.r6()` / `AsyncFhirContext.r6()`; a session is
    opened under its release's own version however it is named. The wheel carries R6's core
    package (`build_wheel.py` `CORE`) and the `fhir-api` and `fhir-tx` build rows `fhir/r6/types`.
  - **An R5 workspace's trail wrote its reason as R6's `why`**, which R5 does not have, and SQL's
    `trail` failed on it (`no element Provenance.why`). Each release has its own place: R4
    `reason` (a CodeableConcept's text), R5 `authorization` (a CodeableReference's concept), R6
    `why` (`trail.rkt` `reason-element`); `provenance-reason` reads any of the three (so a trail
    written before this, with R5's `why`, still reads). `views.rkt`'s `trail` view reads each.
  - **A Racket program was validated by R5's definitions whatever it had loaded**: an R4 program's
    R4 resource was refused, an R6 program's said "All OK (FHIR R5)". The definitions index's
    default context is the core package of the release in force (`sd-index.rkt`
    `default-context`, looked up again only when the type registry changes), and `$validate`
    names that release (`operations.rkt` `version-read`).
  - **Command lines**: `--fhir-version` on every one that reads FHIR, taking the same spellings —
    `raco fhirpath` had only `--r4/--r5/--r6` (kept as short forms); `raco fhir roundtrip` read R6
    alone and `snapshot` R5 alone (now the version asked for, else the definition's own); `raco
    fhir-tx` read R5's core whatever was asked (now the version's core after any `--package`);
    `raco fsh --decompile` read every resource by R5's types (now the version asked for, else the
    resource's own); `raco fsh --fhir-version 3.0.2` compiled as R5 without a word and `6.0.0`
    did not name the ballot; `raco sql-on-fhir` took `6.0.0` and refused `6.0.0-ballot4`, `raco
    fhir-mcp init` the reverse; `raco fhir-server evaluate-measure` loaded R4 always.
  - **A package packed for R6 named R4's core package as its dependency** (fsh `pack.rkt`
    `core-of`: R4B keeps its own `hl7.fhir.r4b.core`).
  - **A measure evaluated over a store could not find the shipped FHIRHelpers** (cql `measure.rkt`
    `include-resolver` falls back to `bundled-library`, as every other route does), **and its
    report was R4's shape under every version** (`measureScore` is a Quantity in R4 and a choice
    from R5 on: `measureScoreQuantity`; cql `score-key`, by the release in force).
  - **A built map run by a program that had loaded no FHIR types read its source by a logical model**
    of FHIR's own Patient (fml/CLAUDE.md): fhir-examples' intake pipeline wrote a Patient with no
    gender, which only showed once its modules were built before its test ran (building them in the
    test's process loaded R5's types).
  - **A context for a version the toolkit does not read failed with "the process ended (exit status
    2)"**: the Python client now relays the engine's standard error itself and names its last line
    in the error (`_server.py` `start`, `last_said`).
- **Tests, one a route**: `fhir-examples/tests/family-versions-test.rkt` (every command line under
  each version, and the spellings `6.0.0`, `R6` and a refused `3.0.2` for each: 40 checks);
  `fhir-mcp/tests/versions-workspace-test.rkt` (one workspace session, `versions-session.rkt`, in a
  process a version); `clients/python/tests/test_versions.py` (a context a version, and the
  spellings); `fhir-server/tests/versions-test.rkt` (a guide served, from before). Each turns on
  where a MedicationRequest names its medication (R4's `medicationCodeableConcept`, R5's and R6's
  `medication.concept`), so a route reading the wrong version answers wrongly, not merely
  differently.
- Still R6 only, by design: `#lang fhir/capability` (its declarations are checked against R6's
  types when the module compiles, and its handlers build R6 values). Still R4-or-R6-shaped, named:
  `#lang fhir/r4` and `#lang fhir/r5` do not exist (the R4 and R5 towers are generated without
  form macros, `#:forms? #f`, to keep them small); an R4 or R5 resource is read and written as
  JSON. CQL's QI-Core, US Core and QDM models are 4.0.1's, as published.

## Known deferrals
- Full IG *package* generation (an IG as a `gen-target` with `delegate-base`) — the `#:delegate` seam
  and the sd profiling lang exercise delegation; whole-package IG codegen is not wired yet.
- FML: `dateOp` (the specification leaves its parameters "to be documented"); a map pinned to R4
  (`uses …|4.0.1`) still runs on the R5 tower (one tower per process; the check warns).

## FHIRPath made ready once: what its consumers hold (2026-12-06)
The owner: "Using some programming language techniques to make fhirpath more efficient would be
high leverage. Would impact many of the languages that build on it". The engine's side is
fhirpath's CLAUDE.md and its `EXPERIMENTS.md` (a closure compiler beside the tree walker, an
inline cache at each path step, and `fhirpath-procedure`: an expression checked and compiled once,
then called with the input). Measured first, the cost of a short expression was mostly being
ASKED (contracts on the entry, the environment, the static verdict looked up again), so the gain
reaches a consumer only when it holds the procedure. In this repository:
- **Index extraction** (fhir-server `store/fhir-engine.rkt` `path-values`, `branch-procedures`): a
  search parameter's branches for a type are kept as procedures (by the expression's string, then
  the type; emptied when the type registry changes). And `fold-string` (store/search-index.rkt)
  lower-cases an all-ASCII text directly — the profile showed Unicode folding beside FHIRPath;
  `fold-string/unicode` is the definition and the module's test holds the two equal over every
  text of one to three characters of a mixed alphabet. Every R4 core and US Core parameter over
  US Core's 230 examples: 131 -> 87 µs a resource (three alternating rounds). The search oracle
  2690/2690, US Core's server 0 unmet, mCODE 283/283, measure 60/65, as they were.
- **The validator** (fhir-validation `validate.rkt` `ready`): constraints, the node found at an
  instance location, and the refusal evidence run through procedures kept per AST and mode.
  Validation did NOT get faster (US Core's 222 profiled examples: 1.0–1.1 ms a resource before and
  after): its profile holds no FHIRPath near the top. A sixth is `placed` (an issue's place) and a
  tenth `resources-with-contained` (resource-rules.rkt) — the validator's own, named here as the
  next thing to look at, not changed. Gates as they were: IG validation 330 clean, fp 0 / recall
  22/26, corpus 0 over-reported, invariants 2957/2968.
- sql-on-fhir's views (32 -> 24 µs a resource) and fml's maps (475 -> 355 µs a run) are in their
  repositories' notes. fml showed the trap: it made a new AST for every evaluation, which the
  engine's identity-keyed caches cannot help, and was slower with the compiled evaluator until it
  kept the rewritten expression.
- Not changed: fhir-api's `fhirpath`, the workspace's FHIRPath run and the capability runtime's
  in-memory search still call `eval-fhirpath` (they get the compiled evaluator; the entry's few
  hundred nanoseconds are nothing beside reading each resource).
A full disk again made a suite FAIL (27 failures in fhir-server, 7 in fhir-tx; all gone on a rerun
with space): the bulk-load test needs ~200 MB of temporary stores. Look at `df` before reading a
failure.

## A second pass: branches a resource cannot answer; a type's fields remembered (2026-12-06)
The owner: "I want to do another pass" (on FHIRPath and what builds on it). fhirpath's
`EXPERIMENTS.md` ("Second pass") has the measurements; in this repository:
- **A search parameter's branch is not run in a resource that lacks what it needs** (fhir-server
  `store/fhir-engine.rkt` `path-values`, `branch-procedures`: a Branch is its Need and its
  procedure). Two evaluations in three, over US Core's examples, select nothing (`Patient.deceased`
  of a living patient), and for a path that is which keys the resource's JSON holds:
  `fhirpath/needs` answers them once per branch and type (`birthDate`, `_birthDate`; a choice
  element's members, narrowed by a type test: `value.ofType(Quantity)` needs `valueQuantity`), and
  `need-met?` is a few key probes of the JSON the node was read from. `index-rows #:skip? #f`
  evaluates every branch — the definition — and `fhir-server/tests/index-needs-test.rkt` holds the
  rows to it over US Core's 230 examples (3,789 rows) and 2,805 copies changed where the skip
  turns (a top-level key taken out; a primitive given by its extensions alone). Index extraction,
  CPU time outside collection, three alternations of the arms in one build
  (`FHIRPATH_EXPERIMENT_OFF=NEEDS`): 89-93 -> 74-75 µs a resource.
- **`full-field-specs` is remembered** (`fhir/model/introspect.rkt`: per type, for as long as
  `type-registry-generation` is what it was; its test registers a type again and reads the new
  fields). It rebuilt the list — the framework's inherited fields, each generated ancestor's, the
  type's own, de-duplicated — at every call, and the mapping language asks at every element it
  writes: two fifths of a map run (fml: 350-385 -> 190-210 µs a run with its own change beside).
  Its range contract is `list?` (the answer is shared; checking every spec at every call would
  put back part of what remembering took out).
- Gates as they were: the foundation's 483,756 tests, IG validation 330 clean, validator fp 0 /
  recall 22/26, terminology 601/601, the search oracle 2690/2690, US Core's server 0 unmet, mCODE
  283/283, measure 60/65.
- A lesson of measurement, again: this machine's wall clock moved by a third between two runs of
  one build, and the first pair of runs showed the skip as a loss. Time by the process's CPU time
  outside collection, take the minimum of many rounds, and alternate the arms.

## From Python, beside what else is on PyPI (2026-12-06)
The owner: "Once more I want to evaluate how good my FHIR tooling is compared to alternatives …
maybe compare using FHIR from python?" fhir-examples' `compare/python/` (README.md: the method,
committed before any scored run; RESULTS.md): agentfhir beside fhirpathpy, fhircraft, fhir4ds,
pyfhircheck and fhir.resources, each asked through a bridge that only calls and prints, every
truth a third party's, every verdict decided in Racket. FHIRPath (HL7's R4 suite, 934): 933,
fhir4ds 927, fhirpathpy 788, fhircraft 617. Views (the shared suite, 144): 144, fhir4ds 144.
Validation against a profile (HL7's validator's verdicts, 1,118 and 741 cases): 1,112 and 740 —
on cases this validator has since been held to; as first measured, unread, 1,095 and 659 —
against fhircraft 932 and 548, fhir.resources 912 and 632, pyfhircheck 742 and 499. Classes from
a profile (216 examples read and written back): 216, fhircraft 197, fhir.resources 144. The
mapping tutorial (37): 5 AS FOUND, 37 after the first fix below; fhircraft 11. Speed from
Python: quickest over many resources in one call (44 ms for 5,000 against 68 and 85), five to
six times slower for one small question (0.09 ms against 0.014 to 0.03: the pipe), 0.8 s to a
first answer against 0.07 s for fhirpathpy. What it found here, each with a test:
- **A logical model's type is never pinned** (`fhir/model/registry.rkt` `pin-registered-types!`,
  `logical-model?`). The workspace hub pins the registered types each time it opens a project (so
  a second FHIR version's types replace none of the first's), and that pinned every logical
  model registered so far: in one process — fhir-api, an MCP session, a notebook — a logical
  model defined again, or another project's model of the same name, was read by its FIRST
  definition for good. The mapping tutorial defines `TLeft`/`TRight` anew at each step: from
  Python every step after the first was refused (`a2 is not an element of TLeft`). fml's own
  harness never goes through the hub, so no gate saw it.
- **`fhirpath` with no resource** (fhir-api `run-fhirpath`; `FhirContext.fhirpath(expression)`):
  an expression that reads no resource (`1 + 2.5`, `today()`) is evaluated over nothing; it was
  refused for want of one.
- `clients/python/bench/fhirpath-suite.rkt` takes `--bridge <script> <argument> --name <engine>`:
  any bridge of its protocol (fhir-examples' asks four engines).
Named, not done: the cost of one small call (the process boundary); validating against a heavy
profile is 2.4 ms a resource and no cheaper in one call of a thousand; the Python README's own
comparison table still shows the earlier, narrower run. Lessons of method: three of my adapters
were wrong before any number was kept (fhircraft asked over a dict knows no types; its classes
need the base specification registered; fhir4ds's fast path is its own `create_connection`) —
read a low score's first failures before believing it; and a route only a client takes (the hub
under fhir-api) needs a corpus run through THAT route.

## From Python, second pass: unread guides, where an error is, the wheel (2026-12-06)
fhir-examples' `compare/python/` (PASS2.md, RESULTS-2.md, POSITIONING.md). The number the first
pass could not give: on two guides this validator had never been set beside HL7's on (QI-Core
6.0.0, CH Core 6.0.0; 1,815 published and changed examples, HL7's verdicts committed first, each
library asked once) it gives HL7's verdict on 1,780 (98.1%) and refuses nothing HL7's passes;
fhir.resources 79.8%, pyfhircheck 64.6%, fhircraft 43.4%. Of 978 invalid cases its report
carries a location at the changed element for 92.5% (HL7's own: 83.2%, 97.2% counting a name in
the words). The wheel built here (81 MB, no dependency) gives HL7's FHIRPath suite's 933 of 934
with no Racket on the machine; first answer 1.3 s. What it found to do, none done yet:
- **A resource inside a Bundle is not held to the profile the Bundle names for it**: 33 of the
  35 misses (CH Core's document profiles: an entry slice typed by a profile, a reference whose
  target profile the entry must meet, a datatype profile inside an entry).
- An element the type lacks is reported twice (once for the datatype, once for the element's path).
- `build-tools.sh` says nothing when a module it embeds is not compiled; the executable then
  compiles it at every start (3 s, not 1).
- The Python README's comparison table is the first, narrower run's.
POSITIONING.md is how the package can be described: lead with validation (the measured gap and
the documented pain), then the whole specification in one install, then agents — worded by what
the owner's own experiments support (feedback with a place, tokens, end-to-end results) and not
by "agents are more accurate", which they do not. It is not on PyPI: nothing can be said to a
Python user before that.

## A language derived from each implementation guide (`#lang fhir/ig <guide>`, 2026-12-07)
The owner: "the ability to develop an IG and derive the language for the IG should be an entirely
new capability", and "Derived lang should be a racket lang." A guide's profiles say what a
resource of each holds; that is a language's definition, and `fhir-validation/ig/` derives it.
fhir-examples' RESULTS.md, "G", has the laws and their numbers.
- **The intermediate is `fhir/sd/structure`** (`structure-of`, moved from fhir-api's
  `api/structure.rkt` to the foundation: it needs only the snapshot and the element index): a
  profile as shapes, fields, slices with their own shapes and what each `holds`, codes, fixed and
  pattern values. Python's `FhirContext.model` and this language read the same Structure.
- **`ig/build.rkt`** (pure over a Structure and a form; `build-form`) is the language's meaning. A
  Form is `(word item …)`, data or syntax. A clause's word is an element by its JSON name (a choice
  by its member), `_name` (a primitive's own extensions; for a list an entry a clause, `(_given)` a
  null), or a SLICE's name (`systolic`; `component:systolic` where the bare name is not one thing:
  `slice-table`, `slice-word`). Values: a string, number, boolean; a symbol is a code (`final`) or
  `null`; `#hasheq(…)` is JSON as it stands; `(unquote e)` is asked of `#:escape` (a `hole` when
  nothing is evaluated). A repeating element takes an entry from each clause; an element that
  holds any resource takes a form (`#:nested`). An extension's slice whose Extension holds one
  primitive value takes it (`(arm left)`, `value-field-of`). When an object is finished each
  REQUIRED element the form did not write starts as what the guide settles (`defaults-of`: the
  assigned value; an object of a settled shape; an entry of each required slice when those are
  settled) — the rule of Python's `_Plan`, on purpose, and nothing is added inside what the form
  wrote (the owner's ruling for the Python classes). A resource of a profile claims it
  (`stamped`). A Built is the JSON, the problems (each with its piece) and `places`: where each
  written value is, as the validator writes a location, to its piece.
- **`ig/print.rkt`** (`resource->form`, `form->text`) is the reverse: a slice by its name where
  its words hold in the entry (`agrees?`: the values it `holds`, what its shape assigns; a slice
  that says nothing names none), what the builder would add left out, a code as a word. It
  answers a form only for what the words can state.
- **`ig/guide.rkt`**: a Guide (`open-guide`: a package's name, name and version, a `.tgz`, or a
  folder of FSH — compiled and packed through fsh, loaded by name; the same Guide for the same
  files). Its words are the package's resource profiles by id and by name (`profile-words`: read
  from each definition's bytes) and the release's resource types. `guide-build`,
  `guide-findings` (the form's own problems, else the validator's issues in the guide's package
  context with the profile its word names, each with the piece that wrote the value:
  `piece-at`), `guide-resource` (or `exn:fail:guide`), `guide-form/how` — the form that states a
  resource and how ('words | 'plain | 'type), HELD TO THE LAW: as text, read and built again, it
  is the resource.
- **The module language** (`ig/lang/reader.rkt`, `ig/base.rkt`, `ig/private/words.rkt`,
  `ig/expand.rkt`, `ig/runtime.rkt`). The rest of the `#lang` line is the guide. The body is
  Racket; every word is a macro. A form with no `,expression` is built and validated while the
  module is EXPANDED and expands to a quoted resource; one with computed values has its words and
  written values checked and expands to `(build-open …)`, built and validated when it runs. A
  top-level expression's value that is a resource (or a list of them) is one of the module's
  `resources`; `main` prints them in FHIR's element order (it loads the release's types to do
  so: the build's phase-1 instances are not the program's). A name the module defines itself is
  not made a word. The rule of fhir/lang/kept holds by a different route than the other
  languages: base.rkt requires racket/base alone for syntax and `words.rkt` asks for
  `fhir/ig/expand` by name inside the transformer, so a built module of written forms declares
  neither the guide's reader nor the validator (`tests/ig-module-test.rkt` checks it); the
  guide's files are registered as what the module was built from. Errors are the family's
  diagnostics (`fhir/ig build error`, the line and a caret; every error of a form at once).
- **`raco fhir language <guide> [word [--all]] | <guide> --form <resource.json>…`** (`fhir/cli.rkt`,
  `ig/describe.rkt`): a guide's words; one word's elements and slices with what the guide
  settles and a form to start from; resources written in the language.
- **Held** (`fhir-validation/tests/ig-language-test.rkt`, `ig-language-harness.rkt`,
  `ig-module-test.rkt`; fhir-examples' `ig-servers/language-test.rkt`, `examples/guide-language`,
  `value-experiment/guide-language/verdicts.rkt`): every published resource claiming a profile of
  its guide is stated in the guide's words and built again is itself — 871 of 871 over eleven
  guides, all compiling (869 as first run: FR Core's two, a false positive fixed the same day); a program's verdict
  is HL7's validator's on 2,520 of 2,556 cases, the validator's own agreement exactly, nothing
  HL7 accepts refused, 763 of the 1,290 wrong cases not writable at all; a guide edited three
  ways breaks its program at the line each time.
- **Found on the way, fixed, each with a test**: `sd/snapshot.rkt` `based-on-definition` — an
  element the differential states INSIDE a datatype (`name.family 1..1`) kept the base
  `with-base` gave it (its own path, max `*`) when the datatype's definition filled it in, so
  under every profile without a published snapshot (an FSH guide before it is published)
  `family` read as an element that repeats: the structure reader made it a list and the
  validator passed a list. And `validate.rkt` `partial-children?`: a choice of several types
  whose published snapshot lists under it only the children every type shares had those taken
  for all its elements (QI-Core's own MedicationDispense examples: "element 'text' is not
  defined at MedicationDispense.medication[x]"); the value's own type is walked for which
  elements there are, the listed children for what they add (`walk #:listed-only?`).
- **Named, not done**: a pattern on a whole element is not laid under what a form writes inside
  it (a guide written for its language fixes the parts); no words for datatype profiles, and an
  extension is a word only as a slice where a profile uses it; decimals keep no trailing zeros;
  one FHIR release to a process, as everywhere. (Four more were named here and are dealt with:
  "The gaps the guide language left", below.)
- **The same guide as a CQL data model** is cql's `model/guide-package.rkt` (its CLAUDE.md, "A
  data model derived from a guide's profiles"): held to the reference translator's QI-Core and US
  Core documents (97% of elements the same), with a slice read by its name.
- Method: a build runs in a namespace of its own, so a test cannot catch its error by struct
  type (`exn:fail:diagnostic?` of another instance is false): read the message. Modules required
  for syntax through `dynamic-require` in a transformer are instantiated at phase 1 — the types
  a build loaded are not loaded in the program.

## The gaps the guide language left (2026-12-07)
The owner, of the four things the derived-language work had named as not fixed: "These should be
dealt with." Each was read against a third party before it was changed (HL7's validator 7.0.9,
fetched again; SUSHI 3.21.1, installed again), and two turned out to be other than named.
- **FR Core's two examples were this validator's false positive.** Asked, HL7's validator
  accepts both Organizations. FR Core slices `Organization.identifier` by TWO discriminators
  (`system` and `type`); its `finess` slice pins the system and gives, below `type`, a coding's
  system. Five variants of that profile given to HL7's validator settle the rule: it refuses a
  slicing ("cannot be evaluated") only when a slice says nothing at ANY of its discriminators,
  and otherwise tells the slice by the ones at which it says something. `validate.rkt`
  `slice-pins` answers the pins of the discriminators that have one (#f only when none has); it
  wanted one at every discriminator, so such a slice was undecidable and `pinned-beside` then
  refused every record with an entry. The rule experiment N introduced (one discriminator, the
  value below it) stands as it was. fsh's warning of the same was narrowed with it.
- **A list where one value belongs, and one value where a list belongs**
  (`array-shape-issues`, in `present-child-issues`): FHIR JSON writes an element that may repeat
  as a list whatever a profile narrows it to, and one that holds one value as the value. Which
  an element is, is its BASE definition's maximum (`base.max` in the snapshot; an element with
  no `base` decides nothing). A list of one where one value belongs passed (HL7's: "must be a
  simple value, not an Array"); a list of several was already over the maximum, and is still
  said once. One value where a list belongs passed too (HL7's: "must be a JSON Array, not an
  Object").
- **What the new check found at once**: (1) the lenient reader RAISED on a list where a date
  belongs (`serialize/from-json.rkt` `parse-field`, `parse-value`: the list reached the date's
  constructor, whose contract refused it — "lenient parsing never crashes" did not hold); a
  list, or an object, where an element holds one primitive is an error of a strict read and
  left out by a lenient one. (2) The FSH compiler wrote an element narrowed to `1..1` that may
  repeat as ONE OBJECT (`* category 1..1` with an assigned value): no FHIR JSON, written by
  this toolkit and passed by its own validator until that day (fsh's CLAUDE.md).
- **FSH: what an instance holds beyond what it writes** (fsh's CLAUDE.md, the section of that
  name): a slice's typed choice, an optional element written into, each entry of a list, a
  required choice of one type — each as SUSHI writes it, held by SUSHI's own output.
- **CQL: an element inside an extension** (`Patient.race.text`; cql's CLAUDE.md): the cause was
  the extension's class taken for a FHIR class of its own name, under the SHIPPED US Core model
  as under the derived one.
The lesson is the standing one, twice more: the note "not asked of HL7's on this guide" was a
false positive waiting to be asked, and the cause written beside a gap before it is reproduced
("a mapping whose %parent is itself a mapped value") was not the cause. Ask the reference, and
reproduce, before writing why.

## A resource inside a resource (2026-12-07)
The owner, of the list after the hand-written parsers: "Do all of these"; this is the validator's
item. fhir-examples' comparison from Python had left it at 828 of CH Core 6.0.0's 862 cases
against HL7's validator, and the note there put 33 of the 34 on one gap. Read by cause (HL7's
own message for each case), it was several, and five were not the validator at all: the
harness dropped a case's own `meta.profile` where HL7's validator had been given it. What
changed, each with a case in `fhir-validation/conformance/tests/validate-test.rkt` ("a resource
inside a resource"); fhir-examples' protocol and RESULTS.md have the measurements.
- **A resource inside another is held to more than its base type** (`validate.rkt`, the section
  of that name). A Bundle's entry and a contained resource were walked against their type and
  no more. Now: (1) the profiles it claims itself in `meta.profile` (`claimed-indexes`,
  `held-issues`: walked and its constraints evaluated with the resource as their root, the
  issues put where the resource is — `relocated`); (2) what a reference to it may point at, when
  the reference is resolved INSIDE the instance (`resolved-here`, `reference-target-issues`,
  `conforms`): `#id` is a contained resource of the container; in a Bundle an absolute url or
  urn is the entry with that fullUrl, and `Type/id` the entry at the containing entry's RESTful
  base — only then, which is FHIR's rule for references in a Bundle and what HL7's validator
  does (asked with four small Bundles: a resolved target of the wrong type is "Invalid Resource
  target type"; a relative reference under a urn fullUrl is not resolved). A reference that
  leads out of the instance decides nothing, as before: the standing decision (HL7's own suite
  passes `Practitioner/2` where an Organization belongs) is about those. (3) A slice told by a
  `profile` discriminator, and by a `type` one where the slice's element is a resource
  (`by-profile`, `by-type`, `discriminator-paths`, `slice-pins`, `meets-profile`): an entry is
  the slice's when what stands at the path meets the profile the slice types it with. Such
  slicings were undecidable, so `Bundle.entry:Composition` 1..1 said nothing.
  A verdict of a resource against a profile is decided once a validation (`current-verdicts`),
  holds while it is being decided (a reference that leads back), and is 'unknown — nothing
  said — when the profile is not at hand. The scope a reference is resolved in is two thread
  cells (`current-container`, `current-bundle`), set by `in-scope` where the walk enters a
  resource.
- **A datatype profile named inside a slice, or by a typed choice's slice**
  (`slice-member-issues`, `type-slice-issues`: `datatype-profile-issues` there too):
  `Patient.contact:contact.address` an Address of a profile; an extension's
  `value[x]:valueAddress`.
- **An extension slice typed with a profile OF another extension** (`extension-profile-url`,
  `extension-slice-url`, `datatype-profile-index`): CH Core's place of birth is a profile of
  FHIR's `patient-birthPlace`, so its entries carry THAT url. The slice was told by the
  profile's own canonical, which no entry carries (so its maximum was never held), and its
  entries were read by the definition their url names, not by the profile.
- **A choice element given only by its `_` sibling is walked** (`primitive-element-issues`): a
  date known only by its data-absent-reason (`_onsetDateTime` with no `onsetDateTime`) was
  never looked into — an element the type lacks, an extension with no value, `{}` all passed.
  **An entry of a `_name` list that is null where the values have nothing** is an error.
- **A Bundle entry whose fullUrl is a RESTful url of its resource's type while the resource has
  no id** (`resource-rules.rkt` `bundle-full-url-findings`; R4's definition of the element).
- **Measured.** CH Core 6.0.0 (every case read, so after the fact): 833 -> 862 of 862 with the
  harness asking what HL7's was asked. Then a set nobody had read, HL7's verdicts committed
  before this validator was asked: IPS 2.0.1, every profile two published examples claim, 599
  cases (155 of its document Bundle). As first measured: 554 (the validator as it was the day
  before: 551), nothing refused that HL7's passes; the Bundle profile 122 of 155 — the rules
  read from CH Core moved three of its cases. Read (a second pass, stated first): IPS tells its
  entries by a `type` AND a `profile` discriminator (the first not read at all until then), ten
  cases were the `_` sibling never walked, and 32 of the 34 left are HL7's validator OFFLINE:
  with no terminology server it cannot hold an Observation's LOINC code to the value set a
  profile requires, takes the Observation for every Observation profile's, and refuses the
  entry as matching more than one slice — three of IPS's own published Bundles among them.
  This validator decides those codes from the guide's value sets and finds one slice. After
  the pass: 565 of 599. Every other floor where it was (US Core 740/741, 3,145, 1,112; AU Core
  628; SDC 717; QI-Core 952/953; IG validation 330 clean; fp 0 / recall 22/26; 0 over-reported;
  invariants 2957/2968).
- **Tried and taken out**: an error for an entry that is certainly of two slices (HL7's
  "Element matches more than one slice"). On the only material at hand it would have fired
  nowhere here and everywhere there, for the reason above; a rule no case measures is not kept.
- Named, not done: a profile discriminator whose path follows a reference (`resolve()`); HL7's
  "isn't reachable by traversing links from the Composition" for a document; a resource inside
  another is still not held to its base type's own invariants unless it claims a profile.
The lesson, of the note this started from: "33 of 34 are one gap" was written from HL7's
messages without running the cases through this validator's own question — five were the
harness's, nine were four other causes. Group a miss by reproducing it, not by its message.

## The official grammars asked of ANTLR; tokenizers by hand (2026-12-07)
The owner, of the list after the hand-written parsers: "Do all of these". Two jobs in each of
the five languages (each repository's CLAUDE.md has its entry of that date; the method was one
brief for all five), done by agents and checked here one by one: every floor re-run, a slip
planted by hand in each new tokenizer and caught by its test, then restored.
- **The official grammar, given to ANTLR 4.13.2 and held to the parser that runs**
  (`tests/antlr-test.rkt` in each repository; it runs where `<LANG>_ANTLR` names the jar, and
  each docs workflow fetches the jar from Maven Central pinned by SHA-256, as sql-on-fhir's
  did). The grammar files are HL7's or the steward's own, never edited: FHIRPath's
  `fhirpath.g4` (3.0.0); CQL's `cql.g4` and `fhirpath.g4` from cqframework v3.25.0 (newly
  vendored); the mapping language's `mapping.g4`, with FHIRPath N1's parser rules put where it
  stubs FHIRPath at test time (N1 vendored from hl7.org); SUSHI's `FSH.g4` and modal
  `FSHLexer.g4`; VCL's `vcl.g4`. Held: the same verdict, the same refused token, the same
  nesting of the rules, over each repository's corpus (FHIRPath 156,190 texts, CQL 92,465,
  the mapping language 44,781, FSH 109,713 whole documents, VCL 1,985,890). Every difference is
  in a named, counted class — a form this toolkit reads beyond the grammar on purpose (FHIRPath's
  `;` programs and calendar words as names; CQL's definitions in any order; the mapping
  language's eighteen forms of the specification's TEXT that its g4 lacks; FSH's lexer reading
  `Reference(…)` wider so that lint can say the mistake; VCL's comma that ends a URI) — or the
  grammar's own; none is under no class.
- **What that changed** (in no published text: every corpus, suite and guide reads as it did).
  Read now as the official grammars read them: CQL's two precedence levels (`1 + 2 is null` is
  `(1 + 2) is null`; `difference in days between A and B + 1` takes `B + 1`); FHIRPath and the
  mapping language, what follows a type test applies to the test (`a is T * 2`). Refused now as
  they refuse them: non-ASCII letters in names (FHIRPath read an Arabic digit as `false`);
  form feeds; CQL keywords its grammar does not allow as names, and a multi-word keyword
  wherever the text begins with it (`A or onsetDate` is `or on` + `setDate`: asked of ANTLR
  here, and so cut by the reference translator); FSH's `Reference(A) or Reference(B)` (SUSHI
  fails on it too); the mapping language's `5 kg` is the number 5 and a rule named kg. Defects
  found: the mapping language's block comment ran to the LAST `*/` of a text and swallowed the
  rules between; VCL's printer dropped the brackets of a scope inside a scope; FHIRPath's printer
  dropped those of a type test after an operator.
- **The tokenizers are written by hand** (`parser/lexer.rkt` in each), the generated lexers
  kept as `parser/lexer-rules.rkt`, the published token rules, loaded by tests alone and held
  equal (`tests/lexer-test.rkt`: the corpora and EVERY string of up to four characters of each
  kind the rules tell apart; 0 differ in all five). Tokens are a struct of each package's own
  (`parser/token.rkt`), so no program that reads a language declares brag or br-parser-tools.
  Measured (old and new alternated): tokenizing FHIRPath's suite 12-16 -> 0.7 ms, a new
  process's first parse of 55,361 package expressions 1.8-2.1 -> 0.20-0.28 s; CQL's 190 files
  450 -> 42 ms tokenized, 815 -> 329 ms parsed; the mapping language's 332 inter-version maps
  358 -> 95 ms parsed; FSH's 291 guide files 485 -> 229 ms parsed (compiling all of mCODE
  2.68 -> 2.57 s: parsing is now a small part of it); VCL's corpus 196 -> 18 ms tokenized.
- The agents that began four of the five stopped at a usage limit mid-edit; new ones were told
  to treat the draft as of unknown state and verify it before building on it. Two lessons: a
  stopped agent leaves no notes, so a brief should ask for a progress file kept as it works;
  and `git stash -u` of a repository where a tracked file was renamed and a new one made under
  the old name restores with "already exists" — the files were all back (compared one by one
  with the stash), but check before dropping a stash.


## The grammars as their specifications post them (2026-12-07)
The owner: "the cql and fhirpath and other grammars are posted. These should be the same." Each
language's vendored grammar is now the file its specification posts, byte for byte, with commit and
SHA-256 in its SOURCE.txt: FHIRPath's fhirpath.g4 (hl7.org/fhirpath, 3.0.0), the mapping language's
mapping.g4 (hl7.org/fhir/R5) with FHIRPath N1's, VCL's vcl.g4 (FHIR/ig-guidance) — those three were
already — and, changed today, CQL's cql.g4 and fhirpath.g4 from HL7/cql at tag 2.0.0 (the current
release; 1.5.3's kept beside it and held too: cql/CLAUDE.md) where the translator's copy stood, and
FSH's FSH.g4 as the FSH specification links it, SUSHI v3.8.0's (fsh/CLAUDE.md) where 3.21's stood.
Where a parser reads beyond the posted file (CQL 1.3's `timezone`; FSH's multi-line string in an
Invariant's Expression, as SUSHI 3.21 reads it), the ANTLR test counts the texts in a named class.
cql.hl7.org and hl7.org/cql are not reachable from a session: the HL7/cql repository's tags are.

## A Core IR in the foundation; FHIRPath through it (2026-12-10; `docs/core-ir.md`, phases 0 and 1)
The owner: the languages should compile, and "later I can swap out the compiler backend". The
foundation holds the IR every language will lower into, and depends on no language:
`fhir/ir/ast` (the level `core` as prefab structs, a data definition first: Types, Literals that
keep their lexemes, Exprs whose last field is a source position, Steps, the six Program forms of
which `expr-program` is built, the error rule and each loop kind as an ordered fold),
`fhir/ir/check` (`verify`: errors as values — bound names and their lexical addresses, catalogue
ids and arity, literals, types, positions), `fhir/ir/address` (a core -> core pass giving every
variable its slot), `fhir/ir/catalogue` (entries with effects and traits; implementations
registered per back end against an id), `fhir/ir/backend` (a back end's `supports?` and `compile`,
a Compiled whose run pushes to a sink from a swappable box, the reference fallback whole-program
and per operation, `current-backend` from `FHIR_BACKEND`), `fhir/ir/input` (the Input protocol: what
a back end reads data through), `fhir/ir/print`, `fhir/ir/serialize` (fasl with `ir-version`) and
`fhir/ir/harness` (every case on every arm, whole outcomes compared, programs verified first;
`tlp-partition`). 1,236 lines, 115 tests. FHIRPath lowers into it and runs on two back ends,
`ir-tree` and `ir-closure` (`FHIRPATH_EVALUATOR=ir-tree|ir-closure`; the default is unchanged):
17,727 evaluator outcomes the same as the walker's, every HL7 suite where it was, ir-closure within
5% of the closure compiler. fhirpath's CLAUDE.md, "FHIRPath through the Core IR", has the detail.
**Phase 1b: the facts an optimizer will trust, checked** (the same day). `fhir/ir/check`'s `verify`
takes what a language declares and a caller asks: `#:dialect` (THE TRUTH RULE, now in ir/ast: an
ir-if's test and a filter/all/exists body are calls of the language's truth op, which stands nowhere
else; and the operands that must be literals), `#:backend` (every op implemented for it, so
`supports?` answers from the verifier) and `#:step-check` (type-directed: `fhir/ir/schema-check`
holds a `step-field`, which now names its type — `ir-version` 2 — and a `step-choice` to the
registered schemas). The catalogue's propagation trait is stated precisely (it holds when the other
operands are within their cardinality) and a new effect, `binds`, marks an operation that defines a
name in the environment. `fhir/ir/harness` has `shrink` (delta debugging's greedy half). FHIRPath's
traits are tested as properties of its implementations, and every claim found wrong was narrowed;
the types a lowering claims are held to the items that reach each step; generated expressions run
on every arm; a mutation analysis of the lowering and the back ends kills every mutant.
fhirpath's CLAUDE.md, "The lowering made correct and safe", has the findings and numbers.
**Phase 2: passes over the IR** (the same day; fhirpath's CLAUDE.md, "Optimization passes over the
IR", and its EXPERIMENTS.md have the rules and the measurements). In the foundation:
`fhir/ir/effects` (effect inference per expression: the union of the catalogue's per-op effects,
`may-raise` refined where a language's Facts settle a cause — the several-items cause when every
operand at a 'one/'opt position holds at most one item —, and each node's card; data on the side by
node identity), `fhir/ir/passes` (a Pass as data, `run-passes` verifying after each, `select-passes`
for a switch, `map-children` with each child's Role), and two each kinds that stop early, `any` and
`find` (IR version 3), which only a pass writes, where the body is pure. FHIRPath's passes — types,
fold, scopes, fuse — are fhirpath's (`FHIRPATH_IR_PASSES`, default all for the IR evaluators): with
them ir-closure is level or faster than without on every workload (suite −31%, a multi-base search
expression −64%, a where/first or exists over a 920-entry Bundle 2x and 7x) and, against today's
closure compiler, level on search and constraints and faster on the rest. Since the same day it is FHIRPath's default evaluator (fhirpath's CLAUDE.md, "The IR evaluator is the default": every package's suite passes with it; one defect of the fold found and fixed, an instance selector taken for a constant; effects, passes and address gained an `unchecked` submodule, which took a new expression's passes from 59 to 16 ms over 1,584 expressions). A pass skips a
subexpression only when it is pure AND reads nothing: a navigation reads a lazy node, which records
what its read left out (sql-on-fhir's unread notes); fuse's early exit is the one place a program
reads less.
**Phase 3: views through the IR** (2026-12-10; sql-on-fhir's CLAUDE.md, "Views through the Core IR",
and its EXPERIMENTS.md). `fhir/ir/ast` builds `row-program` (Params Type Wheres Rows; IR version 4)
and the Rows of 3.3 plus `rows-null` (a forEachOrNull's one row over no item); `fhir/ir/check` verifies
it (paths in the program's frame, unique column names, a union's branches and a null row of one
shape), `fhir/ir/address` addresses it (`map-rows-exprs`), `fhir/ir/print` prints it. sql-on-fhir lowers
its plan to it and runs it on two back ends of its own (`sof-tree`, `sof-closure`), opt-in by
`SQL_ON_FHIR_ENGINE=ir` (the default behind a tier since 2026-12-12: the last section): rows, errors, reads and unread notes held to the engine over the suite, the
IG's examples, 29,999 generated views and the eCQM views as R4 and R6. Measured first: the engine's own
share of a view is ~15% (reading the nodes and FHIRPath are the rest), so with a view kept the route
is ~10% faster than the engine, ~20% where its one row pass, `refkey` (getReferenceKey's regular
expressions as string operations), applies, and a view compiled anew costs ~25-35 µs more.
**Phase 4: the mapping language through the IR** (2026-12-11; fml's CLAUDE.md, "The mapping language
through the Core IR", and its EXPERIMENTS.md). `fhir/ir/map` (new) is a map-program's body as data —
groups, rules, sources, targets, calls by group index, constants, FHIRPath sites (FHIRPath's lowered
program and the names bound where the site stands), origins and Locs — with `verify-map` (the shape,
lexical scopes, Locs, each site through a verifier the caller gives). fml lowers a map to it once per
map, keeps it while what it read is what it was, and runs it on a tree back end and a staged one, the
target built by mutation; opt-in by `FML_ENGINE=ir` (the default behind a tier since 2026-12-12: the
last section). Measured first: small maps were the per-run
prologue, filter maps FHIRPath, list-building maps the quadratic immutable target. Results held to the
engine whole (JSON, error message, kind and place, the empty-target records, log, reads) over fml's
corpora, generated maps and fhir-examples' reference pairs: 0 differ. Small maps a fifth to a quarter faster,
filter maps ~27%, a list of 600 entries 3 to 3.6x (linear); FHIRPath's passes inside a map level; no map-level pass
paid.

**Phase 5: validation through the IR, steps 1 and 2** (2026-12-11; `docs/core-ir.md` phase 5's
status). Opt-in then: `FHIR_VALIDATE_ENGINE=ir` (fhir-validation's `current-validate-engine`; the
default since later the same day, `FHIR_VALIDATE_ENGINE=walker` naming the walker: the last
section), `FHIR_VALIDATE_IR=tree` for the reference back end. Measured first: the walk
and the invariants are 50–70% of a validation, and most of the walk was per-value work that depends
only on the element. `fhir/ir/checks` (new: `check-program`'s body — an object's children with
their keys, cardinalities, base max, binding and choice variants; an element's invariant sites —
and `verify-checks`); `fhir-validation/conformance/ir/lower.rkt` (an element index to it, once per
context, index and path) and `ir/run.rkt` (tree and closure back ends; validate.rkt's `walk`,
`invariant-issues`, `extension-constraint-issues` and `datatype-invariant-issues` dispatch to them
through a hook box the module fills, so validate.rkt does not require it). validate.rkt's
`check-constraint` is now `constraint-plan` + `check-planned` (one code for both routes), and its
`rules` submodule gives the back ends the walker's rules uncontracted. Bindings, slicing, datatype
profiles and resources inside resources are the walker's, called. Held: every issue whole and in
order over 26,494 examples and single changes (US Core, IPS, mCODE, CRMI) on three arms, 0 differ
(one named class until the foundation's read was fixed: "A date given as a JSON number", below); every
validator gate, HL7 verdict set present here, fhir-server gate and `raco fsh check` on mCODE the
same under both engines. US Core's examples 40% and IPS's 32% faster a validation; whole commands
level. `tests/ir-validate-test.rkt` (2,805 cases), `tests/ir-bench.rkt`. (A standalone build
carries the route since it became the default: validate.rkt names it by a runtime module path.)

**Phase 6: CQL through the IR** (2026-12-11; cql's CLAUDE.md, "CQL through the Core IR", and its
EXPERIMENTS.md). Measured first: on the population route (the QI-Core measures' MADiE cases) no query
shape a pass could change occurs; on a whole patient a sort's key re-evaluated at every comparison and
a `with`'s condition at every pair were most of the time; the corpora's 408 `with`/`without` hold no
correlated equality, so no hash semijoin. `fhir/ir/library` (new) is a library-program's fields
(`lib-def`, `lib-function`, `lib-param`, `verify-library`). cql lowers ELM to it clause for clause with
its closure compiler (its operator registry and algebra are the catalogue's implementations) and runs
it on `cql-tree` (the reference) and `cql-closure` (staged); opt-in by `CQL_ELM_EVALUATOR=ir`. Two
passes, exact by first use: `decorrelate` (a loop's invariant parts once a run, an inner loop's
item-only parts once an item, outer-only parts once a row) and `sort-keys`. Held: the HL7 suite, the
ELM corpus and the eCQMs on six arms (6,206 results) and 32,000 generated queries, 0 differ; every cql
gate, fhir-server's measure server and fhir-mcp's CQL workspace tests under the route. A whole patient
of 54,427 records 1,007 -> 289 ms with the passes (level without them); the population route 3 to 8%
slower. Constant folding measured and not built.

**Phase 7: value sets through the IR** (2026-12-11; fhir-tx's `terminology/membership.rkt`, vcl's
CLAUDE.md). Measured first: membership is 1-2% of validating US Core's and IPS's examples, the TCK
~1 s in all; but `$validate-code` against a large value set was a linear scan of the expansion (18
ns a member: 124 µs a code in c80-doc-typecodes, 6,401 members). `fhir/ir/membership` (new) is the
table a `membership-program` holds — entries (system code display version), the code systems whose
codes fold, marks (an import nothing defines, a system selected without its content) — with its
lookup rules, `verify-membership` and `undecided-for` (where "cannot say" comes from). fhir-tx
lowers a cached expansion to it and compiles it on two back ends, `membership-scan` (the reference; `FHIR_TX_MEMBERSHIP=ir-scan`)
and `membership-index` (buckets by code, a folded index made when first asked);
`FHIR_TX_MEMBERSHIP=ir` routes `$validate-code` (and so FHIRPath's memberOf and the validator's
binding checks, which ask it) through the index; `membership-verdict` is the validator's
three-valued entry, not wired. Answers held whole to the default route: the TCK 601/601 and its
10,636 validate-code variants, 329,520 generated queries over R4+US Core+IPS and R5 value sets, the
back ends against each other, `membership-verdict` against decide-member's resolver path (219,680),
the validator's gates. Large value sets 3-20x faster (c80-doc-typecodes 137 -> 7 µs a code), small
ones level, IG validation level; a value set's first use pays ~23 µs of lowering. Opt-in.

**The IR as a language: `#lang fhir/ir <dialect>`** (2026-12-11; `fhir/ir/guide.md`, `docs/core-ir.md`
3.6). The owner: "The ir can be a lang?" — then to build it. `fhir/ir/print`'s `ir->text` (the
COMPLETE text: every field, `(#:datum V)` for what has no form; `ir->string` stays the brief one) and
`fhir/ir/read` (`text->ir`, `read-ir`: the program and a place for every node, keyed by the paths
`verify`, `verify-map` and `verify-library` name a problem by; `place-of`). The law `read(print p) =
p`, `print(read t) = t` is held by fhirpath's `tests/ir-text-test.rkt` (58,296 programs),
sql-on-fhir's (1,088) and fml's (357); CQL's 189 libraries and 2,143 suite expressions were measured
once, outside the cql repository: none broke it, none escaped. `fhir/ir/lang/` (reader, module, run,
dialect): the reader reads, holds the version and the program's form to the dialect, and VERIFIES —
the first problem a build error at its line (`bad.ir:11:34: ir compile error: step uze: HumanName
has no element uze`); the module holds the unit as a literal, provides `program unit release
dialect`, loads nothing of the reader, verifier or lowering, and has the dialect's module as a
build dependency; `main` runs it over a JSON resource or Bundle (`--backend`), or prints the
canonical text. Dialects by name (the foundation depends on no language): `fhirpath/ir/dialect`,
`sql-on-fhir/ir/dialect`, `fml/ir/dialect` (verified only). fhirpath's `tests/ir-lang-test.rkt`
builds and runs one and plants six mistakes; `tests/ir-pass-test.rkt` holds each pass to an input
and expected program written as IR text (`tests/ir-passes/*.ir-test`). Left: running a map-program
from its file (it needs the map's structures), constants for a view, one release to a process, a
CQL dialect (cql/** was another agent's), a command-line entry for IR files (none exists: a file runs as `racket file.ir`).

## A date given as a JSON number; compiling into the IR made cheaper (2026-12-11)
The owner: "Fix the bug and think about how the compilation from to the IR can be optimized".
- **A date, dateTime, instant or time given as anything but a string is an invalid encoding**
  (`fhir/primitives/define-primitive.rkt`, the `#:parse` branch, as the `#:pattern` branch already
  was). The parser was called with the JSON number and its contract raised, so a LENIENT read of
  `"birthDate": 1990` raised (it must never), and so did validation wherever the walk read the whole
  node. Now a lenient read leaves the value out (recorded as dropped), a strict read refuses it,
  and the validator says `date must be a JSON string, not a number`. Found by the validation route's
  differential (330 cases), whose class for it (`difference-class`) is gone: 0 differ.
  `primitives.rkt`'s test asks the four constructors with a number, a boolean and an object.
- **Compiling into the IR** (docs/core-ir.md, "What compiling into the IR costs"): measured first,
  most of the cost was the verifier, run after every pass on programs most passes had not changed,
  and its own contract. `map-children` and the addressing hand back an unchanged node as itself;
  `run-passes` verifies each program once (`#:verified?` for an input the caller verified); the
  `#:step-check` contract is flat. A new FHIRPath expression ~86 -> 50–53 µs, a view 51 -> 36.5 µs;
  every language's passes go through the same helpers. Answers unchanged: every gate below.

## The optimization plan, M0 to M4 (2026-12-11; `docs/ir-optimization-plan.md`, section 6)
The owner asked for a plan "for applying the optimizations looking at PL theory ideas", then to
carry it out. Each milestone measured first; what was built is in fhirpath's and cql's notes.
- **FHIRPath** (fhirpath's CLAUDE.md, "Unboxed singletons in the closure back end"): a value of one
  item stands as the item, a loop body that needs no environment gets none, the operations
  published expressions call most answer for the shapes that occur; and three library routines a
  profile by expression found (a node's children by position, a step's plans by type, `distinct`
  of texts through a table). Search −11%, constraints −21%, loops over a Bundle 7.4x.
- **CQL** (cql's CLAUDE.md, "Names and keys resolved once a library"): definitions, parameters,
  terms and includes by slot, call sites keyed by the library, a plan per retrieve with keys
  hashed by identity. A patient of a population run −30%.
- **The foundation**: `(submod fhir/model/registry unchecked)` gives `type-registry-generation`
  without its contract (asked several times an evaluation).
- **The consumers** gain a few percent (validation 4–6%, the eCQM views 8%, a filter-heavy map 11%).
- Not built, each by its own threshold: wider fusion, a path as one operation, CQL function
  inlining and typed operators; a retrieve's date filter from an index has no workload here.
- The lesson, again: the largest wins were on no list. A profile by EXPRESSION (which expression
  is the time) and a COUNT of look-ups a patient found a quadratic distinct, a thrashing one-entry
  cache and a per-patient table keyed by text; none needed an analysis. And after a change to a
  module other packages' compiled files import, `raco setup --no-docs --pkgs` them before reading a
  failure (`instantiate-linklet: mismatch` from `raco test -p cql` was the stale command-line module).

## After the plan: CQL's default, a node's field read, native loops as an opt-in tier (2026-12-11)
The two decisions the optimization plan left; the owner: "Yes do these next".
- **CQL's default evaluator is the route through the Core IR** (cql's CLAUDE.md, "The IR route is
  the default evaluator"): `CQL_ELM_EVALUATOR=compiled|tree` names the others. cql/interp names
  cql/ir/run by `lazy-require`, so standalone builds carry it with no `++lib`. Every gate under
  it. 40 ms more to load a process; 0 to 6% slower on populations of small patients; 3.5x faster
  on a whole patient.
- **A lazy node keeps the fields it has read in a short list** (`fhir/serialize/from-json`
  `lenient-reader`: a Seen — an association list up to eight fields, a mutable table past that;
  `seen-ref`, `seen-set`, `seen-pairs`). It was a mutable table made for EVERY node, and a look-up
  in one takes its lock: about 21 ns in this Racket CS whatever its size, where `assq` over a few
  pairs is 3 to 8. A field read 28.8 -> 16.3 ns. Found measuring what machine code for FHIRPath
  loops would buy (fhirpath's EXPERIMENTS.md, "Native code for loops"): the loop was paying for
  this and for a type test's table, not for closure calls. Tried first and taken back: an
  immutable table past eight fields — 8% slower on fresh resources asked every search parameter's
  element (45 names each: adding to an immutable table costs more than its look-up saves).
- **FHIRPath** (its CLAUDE.md, "Loops: two library look-ups, then machine code as an opt-in tier"):
  the type tests answer from an immutable table with the last answer in front, and by the node's
  type alone for a type nothing is built on; a stopping loop over one step stops. Two loops over a
  920-entry Bundle 54.5 -> 27–29 µs and 17.9 -> 6.2–6.4 µs; its bench's loops workload −24%.
  `ir-chez` is rewritten to write the closures' unboxed forms as code (and to call the closures
  for everything else): 1.12x and 1.41x more on those two loops, nothing elsewhere, 3.5–6.6 ms to
  compile a program — so the tier that would use it (`FHIRPATH_TIER=n`) is off by default. A
  standalone build runs generated code (checked: the `fhirpath` executable with no Racket on the
  PATH under `FHIRPATH_EVALUATOR=ir-chez`).
- Held: every package's suite (fourteen), HL7's FHIRPath suites, UCUM, CQL's, SQL on FHIR's and
  the mapping language's floors where they were. The consumers measured before and after are
  LEVEL (views, a CQL patient, validation): what gained is a FHIRPath loop over many nodes.
- The lesson, for this file's list: a mutable hash table on a path that runs per item is a lock
  taken per item. `assq` for a handful, an immutable table replaced whole with the last answer in
  front otherwise — and measure the insert side before choosing (the 8% above).

## The validator's default is the route through the Core IR; cold paths swept (2026-12-11)
The owner, of the next steps named after the optimization plan: "Do 1 and 3 first" — the
validator's IR route as its default, and a sweep of the paths a resource takes ONCE (read, index,
validate), measured on a benchmark that reads every resource afresh.
- **`FHIR_VALIDATE_ENGINE=walker` names the walker; the route through the Core IR is the default**
  (fhir-validation `conformance/validate.rkt` `current-validate-engine`; phase 5's entry above has
  what the route is). validate.rkt names `conformance/ir/run.rkt` by
  `define-runtime-module-path-index` and loads it at the first validation (`ir-hook`): the two
  modules need each other, and a runtime path is what a standalone build carries with no `++lib`.
  Held under the new default: every package's suite, and fhir-validation's again under
  `FHIR_VALIDATE_ENGINE=walker`; `tests/ir-validate-test.rkt` still holds the two routes to the
  same issues. US Core's examples validate in 537 µs each by the default and 968 by the walker,
  IPS's in 4.8 and 7.5 ms (both after the sweep below).
- **A cold benchmark** (`fhir-server/bench/index-bench.rkt`: `racket bench/index-bench.rkt
  [rounds]`, `--profile`): US Core's 230 examples, each read from its JSON and its index rows
  extracted, as a load's worker does. Warm benchmarks ask one node many questions and hide what a
  node costs to make. 69–70 µs a resource before, 43–46 after; the rows are the same 3,789 (and the
  same over 2,900 changed copies, compared as text at every step).
- **What it was**, by profile, none of it FHIRPath's evaluation:
  - *Contracts between the store's own modules.* `index-rows`, `rows-for` and `row-table+values`
    were called through their contracts once a resource and once a value; the engine, the bulk
    loader and the bench take them from `unchecked` submodules (as fhirpath's modules do), and the
    foundation's registry offers `constructor-of`, `absent-constructor-of`, `type-registered?` and
    `type-schema-of` the same way to the JSON reader, which asks them at every value.
  - *A contract on a function argument.* `result-map` wraps the procedure it is given: 0.7 µs for
    every date, dateTime, instant and time made. `define-primitive`'s parser branch tests `ok?`
    itself (a dateTime 1,346 -> 434 ns).
  - *Regular expressions for questions that need none.* A string, markdown or xhtml value is valid
    when it is not empty (`^[\s\S]+$` was still run to say so: 168 -> 5 ns), an `id` by a scan
    (`id-lexeme?`), a canonical's `|` and a search value's shape by scans (`fhir/canonical`
    `bar-index`, fhir-tx `split-canonical`: a regexp per package per coding). Each is held to its
    pattern over generated strings in its module's test.
  - *Structural equality where identity was enough.* A search parameter's values were
    de-duplicated with `equal?` on nodes, which reads every field of each; index extraction asks
    for them as they come (`path-values #:distinct? #f`) and de-duplicates rows, and only when
    there are two or more.
  - *Tables that take a lock.* A search parameter's branches by type are kept behind the last
    type asked (`branch-procedures`); `_name` and its base name are remembered in immutable
    tables replaced whole.
  - *The lazy node's reader* (`serialize/from-json` `lenient-reader`): a name the object holds
    neither as `name` nor as `_name` is answered from the JSON alone, with nothing remembered
    (two search parameters in three ask for an element the resource lacks); the type's field
    index and whether the object holds any `_` key are worked out when first needed.
  - *The validator*: `resources-with-contained` formatted a path at every key of the resource to
    name the few resources inside it (17% of a small validation); it keeps the steps and writes
    a path only for a resource found (held to the old form in `resource-rules.rkt`'s test).
- **Measured after** (one machine, CPU outside collection): validation by the default route, US
  Core 657 -> 537 µs a resource and IPS 5.3 -> 4.8 ms; the walker 1,093 -> 968 µs and 8.2 -> 7.5
  ms. Left, each a few percent and named in the profile: the validator's lexical check (a
  `with-handlers` and an `equal?`-keyed constructor table per primitive), base64 (inherent), a
  `with-handlers` per search branch.
- cql's interp.rkt names its IR runner the same way (a runtime module path kept in a variable):
  a `lazy-require`d procedure costs about 140 ns at every call, and an evaluator is asked for per
  definition.
- **Before and after the whole programme, on one machine** (`docs/before-after/`: `baseline.sh`
  checks out and compiles the family as of 2026-12-09 beside the installed one — collection paths
  come before package links, so `PLTCOLLECTS` is enough —, `run.sh` runs six scripts on each
  alternately, `commands.sh` times whole commands; `docs/ir-optimization-plan.md` section 7 has
  the tables). By default now: index extraction 1.6x, validation 1.6–2.0x, CQL 1.8–4.0x, FHIRPath
  loops over a Bundle 1.8–36x, short FHIRPath expressions 1.1–1.3x, views 1.2x (2x by their
  opt-in route), maps level (up to 3.8x by theirs). Slower: commands that prepare an expression
  to run it once (3–27%), and maps whose logical models are registered again at every run (15%:
  each registration empties the caches keyed by the type registry, and preparing an expression
  through the IR costs about 50 µs).
The lesson joins the last section's: on a path that runs once per VALUE, a contract on a
higher-order argument, a regular expression for a yes/no question a length answers, and `equal?`
where `eq?` would do each cost more than the work they guard. A warm benchmark shows none of them.

## Preparing only what earns it: tiers before the IR; lazy routes (2026-12-11)
The owner, asked what to improve next for a fast compiler, of the first item ("make preparing an
expression cheap or avoidable"): "Do this". `docs/ir-optimization-plan.md` section 7 has the
tables; fhirpath's and cql's CLAUDE.md and EXPERIMENTS.md their own halves.
- **Measured first**: with the IR taken at once, commands that run each expression once were 3 to
  27% slower than before the IR (`raco cql --tck` 745 ms against 553) and the mapping tutorial 15%
  slower. Preparing a FHIRPath expression costs 18 to 104 µs and saves 0.2 to 0.4 µs an
  evaluation; a CQL node about 28 µs; the validator's route about 25 ms a process.
- **Three tiers, one rule**: the reference walker first; the prepared form once a count of WORK
  (walker nodes, objects walked — the same from run to run) passes a budget. FHIRPath per AST
  (1,000 nodes), CQL per node (1,000 nodes; a node that holds a query over data at once),
  validation per process (`conformance/validate.rkt`: `current-validate-engine` is `'tiered`,
  the walker for the first `compile-after` = 1,000 objects, `FHIR_VALIDATE_COMPILE_AFTER`;
  `FHIR_VALIDATE_ENGINE=ir|walker` name one route for a process). The walkers are the references
  the other routes are held to, so no answer depends on where the switch falls, and each
  differential test has an arm that crosses it.
- **What a validation no longer does**: `conformance/ir/lower.rkt`'s `lower-sites` lowered every
  invariant's FHIRPath into the check-program (`#:programs?`, now #f for the program a
  validation runs: nothing there read it). That was most of the route's fixed cost and loaded
  FHIRPath's IR modules in every validating process.
- **The IR route is loaded in the validator's own namespace** (`ir-hook`): asked while another
  namespace was current, `dynamic-require` made a second instance of the route, which filled the
  hook box of a second instance of validate.rkt, and the first found its box empty.
- **fhir-tx**: the opt-in membership route (`terminology/membership.rkt`, with fhir/ir's modules)
  is `lazy-require`d by service.rkt; `terminology/membership-route.rkt` holds `current-membership`
  alone. What touched the IR's structs moved into membership.rkt (`compiled-lookup`, `with-marks`,
  `undecided-in`). 12 ms of every process that loads the terminology service.
- **Measured** (the baseline of 2026-12-09 / the IR at once / now): `raco fhirpath --tck r5` 643 /
  739 / 630 ms, `raco cql --tck` 553 / 745 / 551, `raco fhir-validate` of one resource 518 / 550 /
  516, `raco sql-on-fhir tck` 534 / 581 / 530; the mapping tutorial 63.1 / 74.0 / 61.7 µs a case.
  Repeated work is where it was (validation 516 µs a US Core resource, CQL 216 µs a patient, index
  extraction 42.8 µs).
- Held: every package's suite (fhirpath 8,741; cql 1,526; fhir-validation 485, also under
  `FHIR_VALIDATE_ENGINE=walker` and `=ir`; fhir-tx 184; sql-on-fhir 1,895; fml 615; vcl 411; fsh
  985; fhir-server 121,561; fhir-mcp 1,545; fhir-api 488; fhir-lsp 82; the foundation 484,116;
  fhir-examples 5,209) and every conformance command's floor.
- Not built: prepared programs kept between processes (nothing left for it to save).

## Standalone tools that start as the installed ones do (2026-12-11)
The second item of the owner's "Do this": the executables a person without Racket runs (and the
one a Python wheel carries) started in 1.0 s where the installed command takes 0.4.
- **Measured first** (`PLT_LINKLET_TIMES`): an executable made by `raco exe` holds every module it
  may need and reads them ALL when the process starts, wanted or not — the `fhirpath` tool read
  2,270 modules to answer one expression, where the installed command reads 515; `fhir-api`
  embeds three FHIR versions' types, six languages and the store.
- **The layout** (`build-tools.sh`): `raco exe --collects-dest` writes the modules as compiled
  files into ONE directory the tools share, and `raco distribute ++collects-copy` puts it at
  `dist/lib/plt/<first tool>/collects`; an executable is a few kilobytes and a module is read
  when it is first required, as in an installation.
- **What `raco exe` does for embedded modules and not for copied ones** is `fhir/standalone`
  (the foundation; `racket -l- fhir/standalone [--missing] <collects>`), found one by one:
  (0) a module named only by a runtime module path is not always copied — the function server's
  `mcp` command (`lazy-require` of `fhir/mcp-cli`) was not, and the wheel's own test caught it:
  `--missing` lists such modules and the script adds them (`++lib`) until none is lacking;
  (1) runtime files: a module's `define-runtime-path` is looked for beside the module, so each
  relative file or directory is copied from beside the source (guides, `fhir/learn`, the skills,
  cql's models and libraries, sql-on-fhir's package: 53 files), and each shared library a module
  names (`(so "libsqlite3" …)`) from Racket's library directories into `collects/../lib`, the
  user's directory first (the SQLite `release/build-sqlite.sh` builds); the specs are read as
  `raco exe` reads them (the `runtime-paths` form); (2) the `test` submodules are written out of
  the copied modules (7 to 8 MB of 57; embedding had stripped every unused submodule).
- **Measured** (one machine, the least of seven; embedded / beside the executable / `raco`): one
  FHIRPath answer 581 / 427 / 444 ms; one validation 637 / 463 / 474; `fhir-api call version` 771
  / 380 / 394; `fhir-mcp tools` 817 / 481 / 492; the function server's first FHIRPath answer 1,015
  / 610 / 570 and first validation 1,093 / 677 / 676. All thirteen tools: 165 MB with the HL7
  packages (the docs said 380), 3 min 44 s to build.
- **Held**: `tools-smoke-test.sh` (25 checks) with `/home/user` and the add-on directory hidden
  (`unshare -m` and a tmpfs over each: no source, no Racket); a SQLite put in Racket's user
  library directory is carried and is the one the built program maps; the wheel built from it
  installed clean and the Python client's tests run against it (112, 31 of them skipped for
  libraries not installed here). `clients/python/build_wheel.py` now refuses a wheel that does
  not carry every file of the build (`not_carried`): the packaging glob skipped the directory
  `.claude/skills`, whose name starts with a dot (pyproject.toml names it).
- **The cost**: the wheel is 88 MB where it was 81 (compiled files compress less well than one
  executable, and some modules are reachable only from submodules no tool runs: the grammars
  the tests load, rackunit). Under PyPI's 100 MB. Not built: pruning those by reachability
  (about 5 MB; it would repeat `raco exe`'s own analysis).
- Method: a build is tested with the sources HIDDEN, not merely off the PATH (the first cut of
  this layout, on 2026-11-26, answered in 0.4 s and failed at its first guide); and macOS is
  seen only by the wheels workflow. On the commit that made the change it built and tested all
  three wheels clean (112 tests each): Linux 88.9 MB, macOS on Apple silicon 89.5, on Intel
  91.2; on macOS the step carries Racket's OpenSSL libraries beside the SQLite.

## Views and maps through the Core IR by default (2026-12-12)
The owner: "Now make the views and maps IR routes the default". Both are, each behind a tier like
the three of "Preparing only what earns it"; sql-on-fhir's and fml's CLAUDE.md and EXPERIMENTS.md
have their halves, `docs/ir-optimization-plan.md` section 7 the table.
- **Measured first**: flipped outright both made short processes slower (`raco sql-on-fhir tck`
  605 -> 792 ms, `raco fml --tck` 885 -> 988, one `fml --transform` 599 -> 724) and the mapping
  tutorial 60% slower. Two fixed costs: a route's modules with FHIRPath's IR are 60 to 100 ms of a
  process that has loaded none of it (37 files, 2 MB of code, and the collection it triggers), and
  a view's or a map's own program is some tens of microseconds to make.
- **Views** (sql-on-fhir `view.rkt`): the engine for a process's first 1,000 resources, then the
  row-program for a call of 16 resources or more (`SQL_ON_FHIR_ENGINE=engine|ir`,
  `SQL_ON_FHIR_COMPILE_AFTER`). The second number is a view's own program: `$sql-run` reads its
  view anew at every call, and for a few resources the engine's plan is cheaper than a program
  used once.
- **Maps** (fml `transform.rkt`): the engine until a map's runs have visited 1,000 rules while the
  type registry stayed what it was, then the map-program (`FML_ENGINE=engine|ir`,
  `FML_COMPILE_AFTER`). A map whose logical models are defined anew between its runs starts
  counting again, so it prepares nothing.
- **Five tiers now, one rule**: the reference first, the prepared form after a count of WORK —
  FHIRPath per expression (nodes), CQL per node, validation per process (objects), views per
  process (resources), maps per map (rules). Each differential test has an arm on both sides of
  its switch.
- **Measured** (one machine; before the IR / the default now): five views over the eCQM patients
  2.45 -> 1.21 ms, two wide ones over 2,860 resources 46.5 -> 24.6 ms; matchbox's maps 67.4 ->
  44.6 µs, a response of 600 items to an Observation 23.2 -> 6.4 ms, a Patient of 200 names 19.8
  -> 6.5 ms; the tutorial level (65.9 and 63.6 µs). The commands above are where they were (598,
  895 and 604 ms).
- **Left on the table, named**: a view node its caller keeps and asks of a few resources at a
  time would be twice as fast by the route and stays the engine's (it needs a count per node; no
  caller in the family does that). A map's first run is always the engine's, whatever its size.
- **Standalone tools**: sql-on-fhir named its IR module by a `dynamic-require` of its collection
  path, which no build carried; it is a runtime module path now (fml's was a `lazy-require`). The
  two tools built with `build-tools.sh` and run with the sources hidden answer the same on both
  sides of each switch.
- Held: sql-on-fhir 1,895 and fml 615 under the default, each route named and a budget of 0; fsh
  985, fhir-lsp 82, fhir-mcp 1,545, fhir-api 488 and fhir-examples 5,209 (those three also with
  both budgets 0); the suites' floors (144/144; the mapping floors).

## A plan: the languages aligned with the FHIR ecosystem (2026-12-12)
The owner: "I want to align my implementation of the languages with the fhir ecosystem create a plan
to do this. Ultimate goal is to be able to have an agent write software entirely in the FHIR
languages or to compile IGs directly to an application." The plan is `docs/ecosystem-alignment-plan.md`;
NOTHING in it is built. In short: FHIR's Clinical Reasoning module already is a model of computation
(a definition + a subject + parameters + where data, content and terminology come from -> resources),
carried by the Expression datatype and the Library resource, and this toolkit has neither as a seam:
each engine reads its own strings; a Library holds `text/cql`, `relatedArtifact` and
`dataRequirement` and no ELM or `parameter`; there is no `$apply`, no Library `$evaluate`, no
`$populate`/`$extract`, no triggers. Phases A (oracles and a reference engine) to J (experiment I
again with a "guide only" arm). Its section 3 is a census of what published content uses, counted
that day over CQL IG 2.0.0, CPG 2.0.0, SDC 4.0.0, CDC's opioid CDS, WHO's immunization guide,
CQF Measures and the Subscriptions backport (fetched into the scratchpad, not vendored): 378
Libraries, 189 PlanDefinitions (182 event-condition-action rules), three expression languages in
five spellings, every one of them R4. The decisions it leaves to the owner are its section 7.

## Ecosystem alignment: phases A and B (2026-12-12; `docs/ecosystem-alignment-plan.md`)
The owner, of the plan: "Go, start with A and B". What stands after them:
- **The seam** (`fhir/fhir/expression.rkt`, `context.rkt`; the foundation's CLAUDE.md). FHIR's
  Expression datatype is asked in ONE place: a table of evaluators by language, each registered
  by its language's package and loaded by name (the foundation depends on none), over a Context
  that is one evaluation (subject, parameters, data, content, variables, focus, a memo). FHIRPath
  (`fhirpath/expression`) and CQL (`cql/expression`) register theirs; `application/x-fhir-query`
  is the foundation's own. Three languages in five spellings, which is everything seven published
  guides use.
- **One consumer moved**: `cql/measure` reads a population's criteria through it. The 80 reports
  of the eCQM corpus are byte-identical, the measure server 60/65 as it was, and the evaluation
  is faster than before (cql's CLAUDE.md: a Library's CQL is decoded once a resource).
- **Held to other people's content** (fhir-examples' `ecosystem/`): 2,249 of the guides' 2,393
  expressions are prepared through the seam, every one finds an evaluator, and what is not
  prepared is read and classed; 359 of the 363 published Libraries that carry their CQL translate
  with no error.
- **The reference engine runs here** (phase A's decision): `cqf-fhir-cr` 4.17.0 as a library,
  offline once its 222 MB of jars are fetched, all six operations callable. One case asked of
  both (WHO's first immunization measure, its example patient): the same populations. Its limits are in
  fhir-examples' `ecosystem/reference/README.md`: usable as a reference for CDC's and WHO's
  content and the CQL IG; not for CPG's own Libraries (found by a naming convention they do not
  follow: the guide's worked examples are the truth there); only in part for SDC (it compiles
  FHIRPath as CQL and never runs `x-fhir-query`).
- **Departures from the plan as written**, each said in its "As built" section: the Context holds
  no clock or time zone yet (CQL's stay its own parameters: nothing reads them through a Context);
  a CQL value has no reading as FHIR JSON yet (that is the CQL IG's mapping, phase C); the case
  sets are made at the start of each operation's phase, their truth committed before this toolkit
  is asked, not all at once in A.
- **Found, for phase C**: the four Libraries cql does not translate (`context Immunization`; a
  choice argument to a function that takes a Concept); FHIRPath lacks `weight()` (two SDC forms).
- `build-tools.sh` lists `fhirpath/expression` and `cql/expression` among what the tools load by
  name; fhir-api's `fhirpath` function renders a date with fhirpath's `item->fhir-json` (it had
  its own copy).
- Method: the seam loads a language's module with `dynamic-require` in ITS OWN namespace
  (`variable-reference->empty-namespace`): asked from another namespace the language would
  register with a second instance of the table. And a seam must be timed on its first consumer
  before it is kept: the first cut made measure evaluation a third slower, for a reason that had
  nothing to do with the seam (base64 decoded twice an include).

## Ecosystem alignment: phase C, the Library as the module (2026-12-12)
The owner, of the plan: "Continue with the next steps". `docs/ecosystem-alignment-plan.md` has the
table ("As built" under phase C); cql's CLAUDE.md, "The Library as the module", the code;
fhir-examples' CLAUDE.md the tests. What stands:
- **A CQL library is a FHIR Library, whole.** cql writes the ELM beside the CQL, `parameter` (what
  the library takes and answers, typed), `relatedArtifact` and `dataRequirement`; the workspace's
  Libraries are made so. Held entry by entry to the 363 Libraries seven published guides carry
  with their CQL, and validated against the CQL IG's and CRMI's Library profiles.
- **`Library/$evaluate` and `$cql`** (`cql/operations`, on the CQL IG's OperationDefinitions; the
  guide's mapping of CQL values to Parameters is `cql/fhir-values`). Loaded by name where
  operations are: fhir-mcp's `apply` (`mcp/tools.rkt` `operation-modules`), a capability app's
  `(operation $evaluate)` (`capability/op-ref.rkt`), the standalone tools (`build-tools.sh`).
- **A Library runs from its ELM** (`cql/elm/read`), its CQL or not: the reference translator's
  published ELM for the CQL IG's and CDC's Libraries answers what their CQL answers.
- **Held to the reference engine** (`cqf-fhir-cr`), 594 cases, its answers committed before ours
  were computed: 8,530 of 9,051 values the same as first measured; after every difference was
  read, 8,557 and 494 named differences of encoding or clock. Ten of the differences read were
  ours; five were defects older than this work — four of the CQL engine, and FHIRPath's `=` of two
  dates of different precision, which answered empty even when the years differ (fhirpath's
  CLAUDE.md).
- **A retrieve by code reads the store's index** (the plan's "a DataRequirement answered by the
  store", measured on the MIMIC-IV demo store before it was kept). A data source may answer a
  patient's resources of a type BY CODE (`fhir/data-source` `data-source/coded`,
  `data-source-coded`; a layered source passes it through); fhir-server's store does
  (`store/data-source.rkt` `coded`: the type's token parameter for exactly that element and its
  patient parameter, where the patient holds more than `coded-threshold` = 2,000 resources of the
  type, at most `coded-limit` = 200 codes); cql's retrieve asks it and still filters what comes
  back. A patient of 48,554 Observations: `Library/$evaluate` with two coded retrieves 1.3-2.1 s
  -> 0.21-0.26 s; all 100 MIMIC patients under twelve coded retrieves each 23 s -> 13.5-14 s.
  `fhir-server/tests/coded-source-test.rkt`. The MIMIC demo (PhysioNet, 30 files, 50 MB) loads
  here in 2 min 2 s into a 5.2 GB store (it was 3 min 19 s before the shard loader: the estimate
  written then, "near half", held).
- **In the foundation**: `layered-data-source` (fhir/data-source) and a fix to
  `parameters->inputs` (a `false` boolean parameter), both in fhir/CLAUDE.md.
- Every package's suite after it: fhir 484,175 tests, fhir-server 121,565, fhirpath 8,771,
  fhir-examples 5,306, sql-on-fhir 1,895, cql 1,706, fhir-mcp 1,545, fsh 985, fml 615, fhir-api
  488, fhir-validation 485, vcl 411, fhir-tx 184, fhir-lsp 82; every conformance floor where it was.
- The lesson, a sixth time in this file: an oracle that is somebody else's EXECUTION finds what
  every corpus of expected values here had passed over. The CQL engine had been held to HL7's
  suite, three ELM corpora and four measure corpora, and the first 594 cases asked of another
  engine found four defects in it.

## Ecosystem alignment: phase E, measures completed (2026-12-12)
The owner: "Continue with the next phases". `docs/ecosystem-alignment-plan.md` has the table ("As
built" under phase E); cql's CLAUDE.md, "Measures, completed", the code; fhir-examples' CLAUDE.md
the tests. What stands:
- **A FHIR Measure of any published kind is evaluated** (`cql/scoring`, `cql/measure`): proportion,
  ratio, continuous variable and cohort; patient- and episode-based; several groups; measure
  observations; stratifiers; supplemental data in an individual report; individual, summary and
  subject-list reports. It was patient-based proportion scoring.
- **Held to all 71 quality measures of the 2024 QI-Core set**, over the 3,509 test cases published
  with them: 2,906 gave the published populations as first measured, 3,378 after the differences
  were read; the other 131 are each under a class (75 one rule left to the owner, 43 two value
  sets the content lacks, 7 where the reference engine answers as this toolkit does, 6 named).
  WHO's 41 measures: the reference engine's populations and scores on 160 of 164 questions. CPG's
  nine published reports: 6.
- **`Measure/$data-requirements`, `$collect-data`, `$care-gaps`** (cql/measure, on FHIR R4's
  definitions), the first held to what each of the 71 Measures publishes of itself: 1,407
  requirements the same, the rest two named rules, none on one side only.
- **What the published cases found in the CQL engine**: ten things four vendored measures had not
  shown, the largest that a query's `return` is distinct unless it says `all` (cql's notes list
  them). The reference engine was a weak reference here: no report for 753 of the 3,509 patients.
- **In this repository**:
  - `fhir/operation`: several registered definitions of one code are told apart by how many
    resource types each names. `Type/$code` is the definition that names the fewest (the type's
    own), `$code` alone the one that names the most; two that name equally many are ambiguous, as
    before. FHIR's `Measure/$data-requirements` (cql) and CRMI's `$data-requirements` of every
    kind of artifact (fhir-mcp) are both registered in a workspace's process: without the rule
    `apply operation=$data-requirements` became "ambiguous" the moment cql registered its own.
  - fhir-server's `capability/op-ref.rkt` names `cql/measure` for the three new operation values.
- Every affected suite after it: cql 1,894 tests, fhir-server 121,565 (the measure server 60/65),
  fhir-mcp and fhir-api 2,033, the foundation with fsh and fml 485,786, fhir-examples 5,334; every
  conformance floor where it was or higher (CQL's ELM corpora 788 of 803 and 1,965 of 2,144).
- **Two decisions left to the owner** (the plan's section 7, items 6 and 7): which rule compares a
  time written to the second with one written to the millisecond, and what a measure whose
  subject is no patient is evaluated over.
- Method: a comparison's FIRST class list is a draft. "Differs from the truth" was 603 cases; read
  by cause it was ten defects, one rule of precision, two missing value sets and six cases of the
  content's own — and the three-way count (ours, MADiE's, the reference's) is what showed which
  differences could not be this toolkit's alone.

## Ecosystem alignment: phase F, forms — a response held to its form (2026-12-13)
The owner: "Continue with the next phases". Phase F of `docs/ecosystem-alignment-plan.md` is forms
(Questionnaire and SDC); this is its first part, the validator's. fhir-examples' CLAUDE.md has the
cases and the tests.
- **A QuestionnaireResponse is held to the Questionnaire it answers**
  (`fhir-validation/conformance/questionnaire-response.rkt`: `questionnaire-response-findings`,
  pure over the two resources' JSON and two questions it is given — whether a coding is in a value
  set, whether an expression switches an item on). Every item is one the form has, where the form
  has it and in its order; a group holds items, a display nothing, a question answers; an item
  that does not repeat is there once and has one answer; each answer is of the question's type
  (`type-values`), one of its `answerOption`s, a code of its `answerValueSet` (a contained one by
  its listed codes, else by its url), within `maxLength`; an item `enableWhen` switches off is not
  answered; and, in a response whose status is `completed` or `amended`, every required item that
  is on is there. A question with no answer satisfies no comparison of an `enableWhen`, `!=`
  included (HL7's validator's reading); an answer counts for an `enableWhen` only where the form
  has its item (a moved item's does not).
- **validate.rkt** (`response-findings`, among `resource-rule-issues`): the form is found as a
  derived Questionnaire's base is (`questionnaire-at`: the registry, then `current-data-source`);
  not found, one WARNING at `QuestionnaireResponse.questionnaire` says the answers were not held
  to it. Membership is the validator's own (`member?`, three-valued: 'unknown decides nothing).
  `enableWhenExpression` (SDC; `text/fhirpath`) is evaluated over the response with `%resource`
  and `%terminologies` (`expression-enabled`); anything but one Boolean, or an error, is unknown
  and decides nothing.
- **A defect found on the way**: a constraint on an element that others are defined AS (a
  `contentReference`) was evaluated at each referrer's own path alone, so qrs-1 ("an item has
  answers or items") was never asked of an item nested through an ANSWER
  (`item.answer.item`). `referenced-sites` makes one set of sites for the referrers below a
  target: `QuestionnaireResponse.item.repeat(item | answer.item)`.
- **Held to HL7's validator, by the KIND of rule broken** (fhir-examples
  `ecosystem/forms-validation.rkt`; HL7's verdicts committed before this was run): 41 published
  responses of SDC, WHO's immunization guide and CPG and single changes to them, two draws. The
  first, 794 cases HL7's validator decides: 739 the same kinds as first measured, unread; after
  the four causes above were read, 790, and the other 4 are HL7's validator offline unable to
  check a LOINC code that the form's own value set lists. The second draw, 611 cases nobody had
  read: 606 as first measured, 608 after one more cause (the moved item), 3 undecided there. No
  case under no class. On 46 cases HL7's validator raises and answers nothing.
- Gates as they were: fhir-validation 514 tests (IG validation 330 clean, fp 0 / recall 22/26,
  0 over-reported), fsh 985, fhir-server 121,565, fhir-mcp and fhir-api 2,033, fhir-examples 5,364
  (every HL7 verdict floor where it was: SDC's own 717 of 736).
- Not done: `answerExpression` and `candidateExpression` (an answer is not held to what they
  would offer); `minValue`/`maxValue`, `minOccurs`/`maxOccurs`, `regex` and the other SDC item
  constraints; `enableBehavior` is read (every condition unless it says `any`), `disabledDisplay` is not.

## Forms: generated from the guide's package where the package says it; `$populate` (2026-12-13)
The owner, seeing the first cut of phase F: "Is the spec being implemented by hand? I thought the
IG packages should be downloaded and used to generate the implementation?" It was, more than it
should have been: three OperationDefinitions copied out of the package, and every extension's url
and `value[x]` key typed as strings. What a package carries is now generated from it; what only
the guide's prose says is written by hand and names the package's things through the generated
modules.
- **`fhir/codegen/guide`** (`guide-target`, `target-sdc`, `guide-files`, `generate-guide`,
  `check-guide`; `raco fhir regen sdc`, `raco fhir check sdc`, and both under `all`). A guide with
  no resource types of its own has no tower; it has, generated into `fhir/questionnaire/sdc/`:
  `operations.rkt` (the package's seven OperationDefinitions as data with the towers' scaffold
  constructors, by gen.rkt's own `operations-source`, without the publisher's narrative) and
  `extensions.rkt` — an `extension-definition` (`fhir/kernel/extension-definition`: name, url, the
  types its value takes, its parts, where it may stand, the package it was read from) for each of
  the 53 extensions the package defines and each of the 46 others its profiles of Questionnaire
  and QuestionnaireResponse use or the code reads (34 read from the R4 core package, 9 from the
  extensions package, 3 cross-version ones no package defines: their url alone). Identifiers are
  `ext:<name>`, so a guide that drops an extension breaks the build.
  `fhir-spec/hl7.fhir.uv.sdc-4.0.0.tgz` is the input (SOURCE-igs.txt), with the packages it is
  built on as a target's `bases` (searched in order; `fhir-spec/inputs/` holds the extensions
  packages: a subfolder, so nothing but codegen finds them); an extension the code reads that no
  profile names is a target's `also` (`ordinalValue`), and generation fails when no base defines
  one. `fhir/tests/guide-codegen-test.rkt` holds the committed files to a fresh generation.
  A language's package may have targets of its own: cql's `target.rkt` generates `cql/guides/`
  (the CQL guide's two operations and extensions; the Quality Measure guide's), so `Library/$evaluate`,
  the mapping of CQL values and a Measure's scoring read their definitions and write no url.
- **Reading by definition** (`extensions-of`, `extension-values`, `extension-value`, `part-value`
  in the same kernel module): the value is read under the key the definition's types name, a
  part by the name and types its definition gives; `extension-json` and `extension-json/parts`
  write one the same way. No url or `valueExpression` is written in the code that implements the
  guide; the validator's `enableWhenExpression` and FHIRPath's `itemWeight` and `ordinalValue`
  read the catalogue too.
- **`fhir/questionnaire/features`** (`racket -l fhir/questionnaire/features` prints it): a row
  for EVERY extension and operation the package gives — what it is for, whether it is done, the
  definition to read. Its test holds it both ways (a row for each and for nothing else; a row
  that says done names a definition its file has; the extensions the hand-written code names are
  the rows that say done). Today: 106 rows — 13 done, 1 in part, 63 not, 29 about showing a
  form, which is not in the plan. A newer package regenerated fails there until a row says what
  is done with what is new.
- **`Questionnaire/$populate`** (`fhir/questionnaire/operations`, on the generated definition;
  loaded by name where operations are: fhir-mcp's `operation-modules`, `capability/op-ref.rkt`,
  `build-tools.sh`). The handler is `fhir/questionnaire/populate` (`populate`, `calculate`): the
  guide's three mechanisms — StructureMap-based (the form's source queries answered as a
  batch-response Bundle, each searchset with its own `link`, given to the map through
  `StructureMap/$transform`; it takes precedence, as the guide says), expression-based
  (`launchContext`, `variable`, `itemPopulationContext`, `initialExpression`; `%questionnaire`),
  observation-based (the subject's latest final Observation of the item's code within
  `observationLinkPeriod`, no `focus`, a value of the item's type and unit) — then the form's
  `initial` values, then `calculatedExpression`s over the response until they settle. Every
  expression goes through the seam (`fhir/expression`); a variable keeps its value as the
  language that made it gave it and as FHIR JSON (a Held: a datatype's JSON does not say its type,
  so a patient's name handed on as JSON read as nothing), and an expression of another language
  reads the JSON. What cannot be populated is an Issue (the operation's `issues`), never a
  failure. `calculate` is the same calculation over a response a caller holds.
- **In the seam** (`fhir/expression`): `value-json` (a value an expression gave, as FHIR JSON,
  without running it again) and `query-url` (an `x-fhir-query` as the search it asks).
- **FHIRPath's `weight()`** (fhirpath's CLAUDE.md): two of the guide's forms score with it.
- **Held** (fhir-examples `ecosystem/forms-populate.rkt`; the reference engine's answers
  committed before this was run): 53 forms populated for a written patient. The reference engine
  (which compiles FHIRPath as CQL and runs no query) gives 23 answers; 21 are the same, and the 2
  others are one named difference: it ignores a form's StructureMap. 27 more answers are given
  only here, each by a mechanism of the guide read off the form (11 a population context, 7 an
  initial expression, 5 an Observation, 1 calculated: the test holds the counts as floors), and
  the answers the written data must give are asserted one by one (the latest FINAL weight, not
  the later preliminary one; the patient's related persons, not another's). The guide's own
  example of map-based population: its map over its published Bundle gives 7 of the 11 published
  answers; the 4 others are the published response's own (a status the map writes as a Coding
  and the response holds as text; a medication given by reference, which has no name to read).
  Through the operation over a store — the form's queries run as searches — the same 10 answers.
- Not done, each a row of the table: `candidateExpression`, `contextExpression`, `cqf-expression`
  (a value computed for an element), `%qitem`, a calculated item nested under an answer,
  `$extract`, `$assemble`. (The CQL guide's two operations were copies of the package's files in
  cql's `definitions/`: generated since the same day, cql's CLAUDE.md.)
- Method: (1) ask what a package can state before writing a line from a guide's page — its
  StructureDefinitions and OperationDefinitions are data, and code that retypes them drifts;
  (2) a foundation module's `contract-out` changed and a dependent's stale compiled file raised
  `arity mismatch` from inside a contract wrapper: `raco setup` the packages before reading it.

## Forms: `Questionnaire/$assemble` (2026-12-13)
Phase F of `docs/ecosystem-alignment-plan.md`, on the generated definition and catalogue. The
guide's page ("Modular Forms") was read from hl7.org (`/fhir/uv/sdc/en/modular.html`: the page at
the guide's root is a language redirect).
- **`fhir/questionnaire/assemble`** (`assemble q #:resolve` -> the assembled Questionnaire or #f,
  and Findings). Three ways a form is written in parts: a display item with `subQuestionnaire`
  gives way to that form's root items, recursively; an item whose `definition` is `<Questionnaire
  url>#<linkId>` takes what that library item says where it says nothing itself, with its
  descendants; one whose `definition` names a StructureDefinition's element takes its label,
  cardinality, maxLength, binding, least and greatest value, its own constraints (as target
  constraints) and the extensions the catalogue allows on an item — and a group with no question
  of its own gets one for each child element (`<group linkId>.<relative path>`). The guide's
  rules, each a case: a `linkIdPrefix` in scope (its value asked through the Expression seam)
  before linkIds, `enableWhen.question`, contained ids and the references to them; a
  sub-questionnaire's library and launch contexts to the root once, its variables and target
  constraints to the item that held the display item; errors for a form not found, one that
  reaches itself, an adaptive one, a modifier extension, an item-level extension at its root,
  disagreement with its parent (security, language, implicit rules, four extensions), a needed
  variable not in scope, a variable defined twice, duplicate linkIds; `assembledFrom` for every
  descendant; the assemble-expectation adjusted. An error refuses the form with EVERY error.
- **`Questionnaire/$assemble`** (`fhir/questionnaire/operations`, on the generated
  `assemble-definition`): `return`, and `outcome` when there are warnings; canonicals are read
  from the data source, the registry and (StructureDefinitions) the packages.
- **`features.rkt` has a fifth state, `carried`**: an extension the code names for what the guide
  says of it in ANOTHER step (assembly refuses `definitionExtract` at a sub-questionnaire's root,
  moves `targetConstraint`) while what it means for a form is not done. 106 rows: 18 done, 1 in
  part, 16 carried, 44 not, 27 about showing a form.
- **Held** (fhir-examples `ecosystem/forms-assemble.rkt`, 28 cases: the guide's one example three
  ways and 25 written, one to a rule; a third party's answers committed before the operation
  existed). The reference is CSIRO's `@aehrc/sdc-assemble` 2.0.3 (npm), and it is a PARTIAL one:
  it reads one layout (placeholders in the first root item), writes `<version>-assembled`, applies
  no linkIdPrefix, and checks neither duplicates nor the needed variables. The same outcome on 16
  of 28 cases; where both assemble, 96 facts the same, 99 stated only here and 45 only there —
  every one of the 12 outcome differences and 144 facts under a class that names what the
  reference does and what the guide says (13 classes); on no case does the reference refuse for
  a rule of the guide while this assembles. The guide's own example cannot be assembled as
  published: its root names its children at 3.0.0 where the package holds 4.0.0, and declares one
  prefix on both groups (duplicate linkIds); with the second prefix as its published assembled
  form has it, 65 facts are that form's and the other 54 are five named ways the published form
  departs from its own inputs (expressions edited by hand, one left unparseable; linkIds with a
  root no input has).
- Not done: `assembleDefinitionRoot`; `cqf-knowledge-capability` and `package-source` on the
  result; slices of a data element's children.
- Method: (1) a published worked example is an oracle only after it is held to its own inputs
  (the PHQ-9 total, and now this one); (2) the first cut of the cases put placeholders at the
  form's root, which the reference refuses for its own reason — 17 of 27 answers said nothing
  about the rule under test until the cases were moved into the layout it reads; (3) a snapshot's
  elements all carry `ele-1`, with a source or without: "the definition's own constraints" needs
  both tests.

## Forms: `QuestionnaireResponse/$extract` (2026-12-13)
Phase F of `docs/ecosystem-alignment-plan.md`, on the generated definition and catalogue; the
guide's page is "Form Data Extraction" (hl7.org `/fhir/uv/sdc/en/extraction.html`).
- **`fhir/questionnaire/extract`** (`extract response form #:transform #:resolve #:new-id` -> the
  resource extracted or #f, and Findings). The guide's four mechanisms. StructureMap-based: a form
  that names a map (`targetStructureMap`) gives the response to `StructureMap/$transform`, and
  what the map makes is the result. The three others make one transaction Bundle (a POST each,
  a PUT for a resource that has an id, the entry's fullUrl and conditions as its extension
  states). Observation-based (`observations`): a coded question marked `observationExtract` — on
  itself, one of its codes, an ancestor or the form; inherited and switched off — is an
  Observation for each answer, with what the guide lists from the response (status, subject,
  encounter, basedOn, partOf, effective and issued from `authored`, performer, derivedFrom), the
  category of `observation-extract-category` (the item's or code's, else the nearest
  ancestor's), a coded group by its relationship (components, members, derived), `isSubject`.
  Template-based (`templated`, `template-bundle-of`, `filled`): a contained resource, or one
  contained Bundle, with `templateExtractContext` (what repeats, left out for no value) and
  `templateExtractValue` (the value where the extension stands; the element left out for none).
  Definition-based (`defined`): `definitionExtract` starts a resource of a type or profile, an
  item's `definition` (`<canonical>#<path>`) says where its answers go, `definitionExtractValue`
  a fixed or computed value; elements are found in the type's definition
  (`fhir/sd/element-index`), a choice by `value[x]`, `value[x]:valueQuantity`, `valueQuantity`
  or its bare name (`Observation.effective`, as the guide's own example writes it: the member
  the answer is, else the one the value reads as — `member-read-as`). `extractAllocateId` puts a
  new `urn:uuid` in a variable. Every expression goes through the seam with the response as
  `%resource`; every extension is read by its generated definition. Extraction goes on past a
  value that cannot be computed (the guide: "log the error and continue"); a result with an
  error is not returned, and a finding is said once.
- **`QuestionnaireResponse/$extract`** (`fhir/questionnaire/operations`, on the generated
  `extract-definition`): the form from `questionnaire`, else by the response's canonical;
  `return`, and `issues` for warnings. Named in `capability/op-ref.rkt`.
- **`extension-json/parts` takes `(of-type type value)`** (kernel/extension-definition) for a
  part whose definition allows several types (a `fixed-value`).
- **`features.rkt`**: 106 rows — 31 done, 1 in part, 11 carried, 36 not, 27 about showing a form.
- **Held** (fhir-examples `ecosystem/forms-extract.rkt`, 53 cases; each reference's answers
  committed before the operation was run on a case). No implementation at hand does all four
  mechanisms: HL7's validator's StructureMap engine for the map-based cases (WHO's immunization
  guide's 33 published responses, SDC's own), CSIRO's `@aehrc/sdc-template-extract` for the
  templates, cqf-fhir-cr for observations and definitions. As first measured, unread: no
  map-based case the same (all 33 of WHO's refused). After reading: **34 of 36 map-based cases
  state the same 2,630 facts as HL7's engine**, the two others WHO's own map writing a Quantity
  into a Quantity's number (refused here, written there); the template cases CSIRO's library
  does, the same 91 facts; cqf-fhir-cr raises on 6 of 13 cases and, where it answers, extracts
  every coded item whatever the form marks — every difference under one of seven named classes.
- **What reading it fixed in fml** (its CLAUDE.md, "Published maps"): a value a target with no
  context makes (`create('<model>') as model`, `cc(…) as coding`) is a target that later groups
  write into and read; `translate`'s output in any case; a choice given a type it does not take.
- Not done, named in extract.rkt: updating the Observation an answer was populated from; a
  profile's fixed values and slices in definition-based extraction; the older
  `itemExtractionContext`; `sdc-questionnaireresponse-isSubject`.
- Method: the guide's own definition-based example names a choice by its bare name and gives
  its third measurement values with no `definitionExtract` to start a resource (the map and
  template versions of the same form extract it): a published example is read as content to be
  handled, and what it leaves out is warned of, not guessed.

## Behaviour: `ActivityDefinition/$apply` and `PlanDefinition/$apply` (2026-12-13)
Phase G of `docs/ecosystem-alignment-plan.md`. The steps are FHIR R4's ("Applying an
ActivityDefinition", "Applying a PlanDefinition": read from hl7.org); the definitions and extensions
are generated; fhir-examples' CLAUDE.md has the cases and the test.
- **Generated** (`raco fhir regen cpg`, `raco fhir check cpg`; `codegen/guide.rkt` `target-cpg`):
  `fhir/reasoning/cpg/` from Clinical Practice Guidelines 2.0.0 (`fhir-spec/inputs/`): its two
  `apply` definitions and `$summary`, the 28 extensions it defines, two its profiles use, and three
  of FHIR's own that applying writes (`cqf-messages`, `resource-pertainsToGoal`,
  `request-doNotPerform`). `fhir/reasoning/features` is the coverage table (36 rows: 5 done, 31
  not), held as SDC's is — the struct and the laws both tables share are now
  `fhir/kernel/feature-table` (`table-problems`: every way a table and the code disagree).
- **`fhir/reasoning/apply`** (`apply-activity`, `apply-plan`, `care-plan`, `bundle`; a Setting is the
  subject, encounter, practitioner, organization, the evaluation Context, a resolver and a
  transformer). An activity: the resource of its `kind`, about the subject, a draft, linked to the
  definition; the structural elements carried to the elements the TYPE has for them — found by the
  type's own `workflow` mapping to the Request pattern (`request-element`: a Task's subject is
  `for`, a MedicationRequest's code its `medication[x]`), else by name; the `transform`; each
  dynamic value written at its path (`fhir/sd/element-step` `write-at`, the path walker `$extract`
  uses too), read in the definition's Libraries through the Expression seam. A plan: a
  RequestGroup whose actions are the plan's applicable ones (the elements a plan's action and a
  group's action share by name and type, found from the two definitions, not listed), each
  activity applied as an OPTION of the group, a nested plan as its own group, a form referenced;
  start and stop conditions carried; the plan's goal definitions as Goals. Two shapes of one
  result: R4's (a CarePlan that contains the group, the goals and the requests) and CPG's (a
  Bundle). What cannot be computed is a finding and the rest goes on; a condition that cannot be
  asked leaves its action out, and the answer says so.
- **`fhir/reasoning/operations`**: FHIR R4's two `$apply` on the core definitions and CPG's two on
  the generated ones (a plan: a Bundle a subject), the findings as a contained OperationOutcome
  named by `cqf-messages`. `fhir/operation`: of two definitions of one code that name equally
  many types, FHIR's own answers `Type/$code` and a guide's is named by its url. Loaded by name
  where operations are (fhir-mcp, `capability/op-ref.rkt`, `build-tools.sh`).
- **The prototype's answer** (the plan asked): `$apply` IS a composition — conditions and values
  through the seam, values written by definition paths, the action tree copied. No new IR form.
- **Held** (fhir-examples `ecosystem/apply.rkt`, 538 cases over CPG's, CDC's and WHO's plans; the
  reference engine's answers committed before the operations existed). As first measured, unread:
  no case the same; where both answered, 19,225 facts the same, 3,636 stated only here, 14,253
  only there. After reading: where both sides decide which actions apply (170 activity cases, 324
  of the 368 plan cases in each shape), every difference is under one of eleven classes that name
  what the reference engine does and what FHIR says (it writes `active` where FHIR says draft;
  copies the definition's extensions onto the request; carries applicability conditions; gives a
  request its definition's id, so two requests of one definition are one; leaves the activity's
  intent where a group's member is an option; invents `order` for an activity with no intent). The
  other 44 plan cases are CPG's, whose conditions the reference engine cannot ask (it does not
  find CPG's Libraries): there CPG's OWN scenarios are the truth — its Library says which
  scenario proposes, and this toolkit proposes for that one and not the others.
- **What reading it found that was this toolkit's**, each with a test: a plan's goals were not
  made; a prohibition (`doNotPerform`) on a request type with no element for it (a Task) was
  dropped — it is FHIR's modifier extension now; an element with no place on the request type
  was dropped without a word (it is said); **a patient's Tasks were not among their data in an
  in-memory data source** (`fhir/data-source` `patient-elements` lacked `for`, which Task's
  `patient` search parameter reads: a store answered them, a Bundle or directory did not — every
  CQL `[Task]` over one was empty); and a CQL run-time error crossed the Expression seam as a
  value that is no exception, so it escaped every handler (cql's CLAUDE.md).
- **Left to the owner** (the plan's section 7): CPG's examples write an activity's `product` as a
  ServiceRequest's code, where FHIR maps the activity's `code` (CPG's: the activity TYPE); both
  engines follow FHIR, and the product is said to have no place. And a condition that cannot be
  asked: left out with a message here, listed as unknown by the reference.
- Not done: `cqf-expression` on an element of the definition is carried, not evaluated; selection
  and grouping behaviours are carried, not acted on (FHIR: "may require input from a user");
  `relatedAction` offsets; R5's RequestOrchestration; the operation's endpoints and prefetch
  (refused by name).
- Method: (1) the reference could not evaluate 40 of 79 CPG plans, and setting two answers beside
  each other there would have "classed" a real defect away: an outcome for "not decided on that
  side" kept those cases out, and the guide's own scenarios found the Task defect; (2) compare
  extensions by url, not by place, and never ids; (3) a class no fact falls under is removed (the
  test holds that every class is used).

## Decision support: CDS Hooks served from plans (2026-12-13)
Phase H of `docs/ecosystem-alignment-plan.md`, first part. The owner asked again whether the
specification is implemented by hand; the answer is the rule this section follows: what a
published artifact carries is generated, what only prose says is written by hand over the
generated names, and a coverage table has a row for everything generated.
- **CDS Hooks is in no package as data** (hl7.fhir.uv.cds-hooks holds a code system and three value
  sets): it is prose with regular tables. So the TABLES are read (`fhir/codegen/hooks-spec.rkt`;
  `raco fhir regen cds-hooks`, `raco fhir check cds-hooks`, both under `all`): the specification's
  Markdown source is vendored (`fhir-spec/inputs/cds-hooks/`, SOURCE.txt: cds-hooks/docs at a
  named commit, CC BY 4.0) and `fhir/reasoning/hooks/spec.rkt` is GENERATED — a `wire-object` for
  each of the 13 objects (the fields, their optionality and JSON kind, the object a Type links
  to) and a `hook-definition` for each of the 12 hooks (its context fields; which may stand in a
  prefetch template). `fhir/kernel/hook-definition.rkt` is the structs and the one question asked
  of them (`wire-problems`, `context-problems`). `fhir/tests/hooks-spec-test.rkt` holds the
  generated tables to the specification's OWN JSON examples: all 25 context examples but five of
  three early pages (a field under another name; a list where the table has a Bundle), all 8
  whole documents but three shorter than their own table — each named.
- **`fhir/reasoning/hooks.rkt`** (by hand: FHIR R4's "CDS on FHIR" page is the mapping).
  `discovery`: a service for each plan with a named-event trigger (id the plan's, prefetch
  templates from what its Libraries retrieve, where the hook's table says patientId may stand in
  one). `hook-call plan request [resolve]`: the request held to its table and its hook's context
  (400), the patient to be in the request or held by the service (412: not "no card"), then
  CPG's `$apply` — subject, encounter and practitioner from the context; `data` every resource
  the request brings (prefetch, an order-sign's draft orders), read before the service's own;
  `parameters` each Library `in` parameter of a resource type given the context's resources of
  that type as a list (CDC's `ContextPrescriptions`: no name is known here, the published
  `Library.parameter` says it) — and `cards` of the RequestGroup: summary the title, detail the
  description, indicator the priority, source and links the documentation (else the plan's),
  suggestions the nested actions with the requests they name. The response is held to its
  generated table before it is answered. FHIR's table has no row for links and names no
  priority-to-indicator mapping: those two are this module's reading, said in its header.
  `reasoning/hook-features.rkt` is the coverage table (12 hooks: 3 called by published content,
  9 served by their context; 13 objects: 1 done, 7 in part, 5 not).
- **Over HTTP** (fhir-server `http/cds-hooks.rkt`, asked first by `http/server.rkt`'s `answer`):
  `GET /cds-services`, `POST /cds-services/{id}`, for an app that holds a `'cds-services` handler
  in its metadata; a server generated from a guide does (`store/ig-server.rkt`), over the plans
  its store holds at each request. 200, 400, 404, 412.
- **The Subscriptions backport's package is the third guide target** (`raco fhir regen backport`:
  `fhir/subscriptions/backport/`, its three operations and seven extensions). Nothing is built
  on it yet.
- **Held** (fhir-examples' `ecosystem/hooks.rkt`): CDC's 38 published hook requests are all
  requests by the generated tables and all answered (one 412); the decision is the expected one
  on 24 of 36 (22 as first measured), the 12 others each read and classed, none this toolkit's.
  It found a defect of the CQL engine older than this work (a dose written `doseQuantity` read
  as null). And the expected cards' wording is of earlier rules: 0 of 17 summaries occur in the
  published content.
- Not done: the client's FHIR server (`fhirServer`, `fhirAuthorization`), feedback, system
  actions, SMART links; subscriptions; periodic triggers and the loop (phase H's second part).
- Method: (1) `raco fhir regen <guide>` needs the output folder to exist (`mkdir` it once);
  (2) a test of `$apply` in a process that has no FHIR definitions in context carries nothing
  from a plan's action to the group's (which elements they share is read from the definitions):
  set `current-sd-packages` in the test; (3) I printed whole files into the session several
  times: cap every command's output.

## Events: a store that notifies, triggers, and the loop (2026-12-13)
Phase H of `docs/ecosystem-alignment-plan.md`, second part. The same rule as its first part: what
the guide's package carries is generated, and the behaviour is written by hand over the generated
names; a coverage table has a row for everything generated.
- **A guide's profiles of Parameters generate too** (`codegen/guide.rkt` `parameters-of`,
  `profiles-source`): a target whose guide profiles `Parameters` gets a `profiles.rkt` — each
  profile's canonical (`profile:<id>`) and each Parameters profile as data (`params:<id>`: a
  `parameters-profile` of `profiled-parameter`s, name, cardinality, the types its value may take,
  its parts; `fhir/kernel/parameters-profile`, with `parameter-entry`, `parameter-entry/parts`,
  `parameter-values`, `profile-problems`). The Subscriptions backport's is
  `fhir/subscriptions/backport/profiles.rkt`: a notification's status is built by the names and
  types its profile gives, and no parameter name is typed in the code.
- **`fhir/subscriptions/notification.rkt`** (by hand: the guide's pages "Notifications" and
  "Payloads"). A `subscribed` is a backport Subscription read by the generated extension
  definitions (topic, filters, channel, endpoint, headers, payload content, heartbeat, timeout,
  max count); an `event` its number, time, focus, interaction and additional context.
  `notification s kind #:base #:timestamp [#:events …]` is the Bundle (type `history`; the status
  Parameters first, its request a GET of `…/Subscription/<id>/$status`; then, by the payload
  content, nothing, each focus's url alone, or each resource with the request that made it).
  `subscriptions/features.rkt` is the coverage table (10 rows: 4 done, 3 carried, 3 not).
- **A commit notifies** (fhir-server `store/subscriptions.rkt`). `make-subscriptions store
  #:topics #:base [#:send #:catalog #:now]`; a Topic was `(topic url types interactions)`, a
  struct of this toolkit's own (since later the same day it is R5's SubscriptionTopic resource:
  "Spec driven, all of it", at the end) — R4 has
  no SubscriptionTopic resource, so a server's topics are given, as the guide says an R4 server
  defines its own. `subscriptions-written! subs type id action`, called after a committed write:
  a Subscription written as `requested` is sent a handshake and becomes `active` (or `error`: the
  topic is not one of the server's, the channel is not rest-hook, the endpoint did not answer
  2xx); any other write is an event for each active Subscription whose topic covers it and whose
  filters it meets (a filter is a search, asked of the store for that one resource), sent as an
  event notification. `subscription-operations` are the guide's `$status` and `$events` on the
  GENERATED definitions. `store-repository` takes a `record` procedure called after each
  committed write; `make-ig-server … #:topics #:send-notification` wires it, single writes and
  transactions alike (`bundle-written!`), and serves the two operations.
  `tests/subscriptions-test.rkt`, `tests/subscriptions-ig-test.rkt` (a guide written in FSH,
  packed, served with a topic: handshake, a POST and a transaction notified, the operations over
  the router).
- **Held to the guide's own examples** (fhir-examples `ecosystem/subscriptions.rkt`): its seven R4
  notification Bundles, the scenario read off each and built again — six of seven fact for fact
  as first measured, seven after additional context was built; what is built is valid against
  the guide's two profiles by this toolkit's validator.
- **Triggers as data** (`fhir/reasoning/triggers.rkt`): `plan-triggers` (every trigger of a plan
  with where its action stands), `named-events` (reasoning/hooks.rkt asks it), `periodic-triggers`,
  `interval-seconds` (a plain repetition: `frequency` times a `period` of a unit) and `due? trigger
  last now` — #t, #f, or 'unknown for a timing that says more (bounds, days of the week, times of
  day, a count). Published content: 15 named events (CDC), 9 periodic (CPG), every one of those
  once a day, so none is unknown (fhir-examples `ecosystem/triggers-test.rkt`). Nothing here runs
  anything: a clock is the application's.
- **What a plan proposed, kept** (`fhir/reasoning/proposals.rkt`): `$apply` answers resources
  whose ids are their definitions', so a second patient's proposals would be written over the
  first's. `proposal-transaction` is the answer (CPG's Bundle, a Parameters of them, or R4's
  CarePlan with what it contains) as a FHIR transaction: each resource a create under a
  `urn:uuid`, references among them following.
- **The loop, from those parts** (fhir-server `tests/loop-test.rkt`): a commit is a topic's event;
  its handler applies a plan for the event's patient over the store; the proposals are stored as
  a transaction (drafts, each naming the definition that made it, the group pointing at its
  request); one is accepted by a write that makes it an order, with a Provenance of who accepted
  and the plan it derives from; a second admission's proposal is its own; a plan with a periodic
  trigger is applied when `due?` says so and not before.
- **Not done, named**: a notification is sent in the writing request's own thread, once, with no
  retry and no queue; heartbeats, the timeout and `max-count` batching are read and not acted on
  (carried); events and their numbers live in the process (a restart starts at 1: `$events`
  answers what this process saw); websocket, email and message channels; `$get-ws-binding-token`;
  topics are not advertised in the CapabilityStatement; `raco fhir-server serve-ig` has no flag
  for topics (they are a Racket argument) — heartbeats, the advertising and the flag were done
  later the same day ("Spec driven, all of it"); the R4B notification examples (R4B's own
  SubscriptionStatus resource, which this toolkit reads as R4 and so lacks); a scheduler; and in
  the agent workspace an `apply`'s answer is not kept as a result, so it cannot be staged by
  name (phase J).
- Method: (1) the handler of a notification runs inside `sent?`, which reads any failure as "not
  delivered" — a handler's own bug is silent there, so run a handler by hand before believing
  an empty store; (2) CPG's `$apply` answers a Parameters of Bundles (one a subject), R4's a
  CarePlan: read an answer through `proposed-resources`, not by its top-level keys.

## A published guide served whole (2026-12-13)
Phase I of `docs/ecosystem-alignment-plan.md` (the plan's G2: a guide compiled to an
application). Measured first, on four guides other people wrote (fhir-examples'
`ecosystem/served.rkt`, which is where every number below is printed from): WHO's immunization
guide and CDC's opioid rules state NO server (no CapabilityStatement), Clinical Practice
Guidelines states one of a single type, SDC four partial ones. So a generated server had nothing
to read where the content is.
- **A guide read from what it holds** (fhir-server `store/ig-plan.rkt`
  `held-capability-statement`, `ig-plan-derived?`): with no server statement — or
  `#:capability "held"`, `raco fhir-server serve-ig <guide> --capability held` — the statement is
  derived: every type the package has a resource of, the types its Libraries read (their
  published data requirements) and its definitions make (an ActivityDefinition's kind; a plan's
  RequestGroup, CarePlan, Goal; a form's QuestionnaireResponse; a measure's MeasureReport), each
  read, searched and written; and per type the operations the guide defines and the registered
  operations for that type (one a code: where FHIR's `$apply` and a guide's share a code, the one
  `Type/$code` means). The gap report then lists the guide's own OperationDefinitions nothing
  implements (SDC: `next-question`, `populatehtml`, `populatelink`, `process-response`; CPG:
  `summary`).
- **The operations a server may serve are loaded by name** (`store/ig-server.rkt`
  `operation-modules`, `load-operation-modules!`, `named-operations`, `held-operations`): the
  terminology, measure, Library, forms, reasoning and mapping operations (the last when fml is
  installed). A statement that names an operation neither the guide's package nor the core
  package defines (another guide's) is served by the registered operation's own definition.
  `build-tools.sh` lists them for the standalone `fhir-server`.
- **A held guide's definitions are stored as published** (`load-ig-examples!`): every resource
  of the package is loaded, and a definition that does not validate is stored and LISTED (its
  reason begins `stored as published: `), because the operations are applied to it; an example
  that is no definition is refused as before. WHO's guide: 748 stored, 47 of them invalid by
  this validator — and by HL7's, asked of the same files (41 Measures without the improvement
  notation their profile requires, two forms with unreferenced contained resources, codes its
  own code system lacks, an extension of the wrong type).
- **A store's definitions are read once a state of the store** (`store/data-source.rkt`
  `definition-types`, `kept`): every request that applies a plan or evaluates a Library read
  every Library of the store (to find includes by name) and every value set, parsed anew — 0.8 s
  a `$apply` and 1.3 s a `$evaluate` over WHO's 279 Libraries, 98% of it that reading — and, the
  resources being new objects each time, nothing an engine keeps by a resource's identity (a
  Library's decoded text, parse and translation) outlived the request. The resources of a
  definition type are kept with the store's stamp (the last history row) and `all`, and a
  search by `url` alone, answer from them until any write. After: 5 ms a plan, 5 ms a Library
  (the first request of a process reads them once: about a second for WHO's). Data is never
  kept. `tests/kept-definitions-test.rkt`.
- **An operation's answer reaches the wire as the operation gave it**
  (`capability/runtime.rkt` `answered-as!`, `answered-json`; `http/router.rkt` `wire-json`). The
  adapter read the answer leniently into the server's types and wrote THAT: whatever the types
  do not hold was lost without a word. WHO's maps write a Coding where a CodeableConcept stands
  (HL7's engine writes the same), and `$extract` over HTTP answered resources with no codes.
  Found by the law below. `tests/answered-json-test.rkt`.
- **A validator false positive** (fhir-validation `validate.rkt` `root-below`; the walker and
  the IR route): a datatype's constraint inside a resource that is a Bundle's entry (or a
  Parameters' resource) was asked with the OUTER resource as `%resource`, so `#id` references
  (ref-1) inside an entry were looked for among what the Bundle contains: two of CPG's own
  Bundles were refused, which HL7's validator passes. A resource that is not contained is its
  own root. `conformance/tests/bundled-root-test.rkt` (4 of 10 checks fail without it).
- **`$extract` finds a form the response contains** (`questionnaire: "#id"`, how SDC publishes
  an adaptive form's response): `fhir/questionnaire/operations.rkt`.
- **Measured** (the four guides, each resource loaded, each definition asked through the
  server's HTTP layer for the guide's own patients; then THE LAW: every answer set, fact for
  fact, beside the same operation in process over the same resources in memory):
  WHO 748 stored; 20 of 20 populations, 31 of 33 extractions (the two: WHO's own map, a
  Quantity into a number), 276 of 276 plan applications, 6 of 6 activities, 41 of 41 measures,
  279 of 279 Libraries — 653 the same as in process, 2 refused both ways. CDC 131 stored; 13 of
  13 plans, 4 of 4 activities, 27 of 28 Libraries (the one is a ModelInfo). CPG 572 stored (2
  examples refused: RequestGroups breaking FHIR's rqg-1, which HL7's validator refuses too); 10
  of 10, 3 of 3, 76 of 76, 100 of 100, 4 of 4 measures, 20 of 21 Libraries (an asset
  collection). SDC 201 stored; 38 of 38 populations, 5 of 8 extractions (three responses name a
  form the guide does not publish), 1 of 1. One answer in all differs from in process: a form
  whose population runs a query, which a store answers and an in-memory source refuses in other
  words. `tests/held-guide-test.rkt` is the same shape on a guide written in the test (no
  fetched package).
- **Not built, the owner's to decide** (the plan's section 7, item 3): an operation a guide
  DEFINES answered by a Library's definition or a plan (the standard names no link between an
  OperationDefinition and logic), and a rule across records that refuses a write. Both need a
  convention of this toolkit's own; neither is invented here. (WRONG, found later the same day:
  the extensions package publishes a construct for each, and both are built on those — "Spec
  driven, all of it".) Also not done: the held statement
  lists no search parameters (search runs by the store's catalogue all the same); a guide's
  examples of types FHIR's release lacks are skipped; `--no-examples` on a held guide loads no
  definition either.
- Method: (1) a law between two routes found three defects no count of 200s could (answers
  that lost content, a reference that unpacked Bundles — mine —, and the false positive);
  (2) the first profile, not a guess, said where a request's second went: reading, not
  computing; (3) HL7's validator was asked about every cause before a refusal was called the
  guide's own — and its one extra refusal (sdc-2) was its loading a newer SDC than the guide
  declares, which this file already names.

## The agent's side of the loop; where each kind of rule goes (2026-12-13)
Phase J of `docs/ecosystem-alignment-plan.md`, its first part: what does not wait on a decision.
- **`apply` keeps what an operation made** (fhir-mcp `mcp/apply.rkt` `keep-answer!`,
  `answered-resources`): the resources of an operation's answer are a result named by the
  operation's code (`result://apply`, `result://extract`, `result://populate`), so
  `stage result=result://apply` and `commit … agent=… reason=…` write what a plan proposed with
  who accepted it (the Provenance), and nothing is pasted back. What `$apply` proposes is kept
  under ids of its own (`fhir/reasoning/proposals` `proposed-with-ids`: the answer's ids are the
  definitions', and a second patient's proposals would be staged as updates of the first's); the
  answer `apply` prints is unchanged. No tool property was added (the definitions' byte ceiling
  holds). `tests/plan-loop-test.rkt`; learn/workspace.md, "What an operation made".
- **`$apply` takes its definition by name** (`fhir/reasoning/operations.rkt` `definition-given`):
  `planDefinition` / `activityDefinition` given as a canonical or `Type/id` is read where
  definitions are — a shell and a workspace hold no resource to hand over.
- **A write to a generated server is validated with the server's own definitions in reach**
  (fhir-server `store/ig-server.rkt` `write-errors #:data`, single writes and transactions): a
  QuestionnaireResponse is held to the form it answers when the server holds it (422 naming the
  item). It was validated with the packages alone, so the form was "not found" and the answers
  were not checked. Found writing the application guide: the sentence was not true until this.
- **`store/app-guide.md`** says where each kind of rule goes now: a record's shape (a profile),
  logic over a patient's records (a Library, `$evaluate`), a decision (a plan, `$apply`, CDS
  Hooks), a count (a Measure), a form; a guide with no CapabilityStatement (served from what it
  holds); and what a guide still cannot say (a rule across records that refuses a write; an
  operation under a name of its own).
- **Waiting on the owner** (the plan's section 7, item 3, and phase J's measurement): experiment
  I again with the arm "guide only" needs a guide to state the two things the pilot's developers
  wrote a program for — a rule across records, an operation of their own — and both need a
  convention the standard does not give. New languages are decided by that measurement.
  (Neither needs one: next section. The measurement is the next step, its protocol entry first.)

## Spec driven, all of it (2026-12-13)
The owner, of the phase H and I work: "Fix all of this... make a note in the agent files about
this. It's the core point of the library to have everything spec driven", and "Don't subscriptions
also have an IG package? Is it being generated from there?" The rule is the first section of this
file now. What it found, measured before it was changed: the modules written from guides' prose
(reasoning, forms, subscriptions, the guide-server's plan, cql's measures) typed about 240
literals that are codes of published code systems, and the subscriptions work had generated the
backport guide's operations, extensions and profiles while typing its codes, a notification's
Bundle type, its topics, and never reading the guide's own server statement or search parameters.
- **Code sets are generated, and a code is checked when the module compiles**
  (`fhir/kernel/code-set.rkt`; `codegen/guide.rkt` `code-sets`, `codes-source` -> each target's
  `codes.rkt`): every ValueSet the guide defines, every one its profiles bind as required (where
  it expands from the packages at hand), and the value sets a target names (`#:codes`: generation
  fails when one does not expand). `(define-code-set name url package (system code display) …)`
  gives `codes:<name>` (the set as data: `code-set-codes`, `code-of?`, `coding-of`, `concept-of`,
  `code-system-of`) and `code:<name>`, a form and a match pattern: `(code:request-status "draft")`
  is the string, and `(code:request-status "drafted")` is a syntax error that lists the codes.
  Backport 14 sets, CPG 23, SDC 22; cql's two targets 15 and 2 (its CLAUDE.md).
- **A profile's fixed values are generated** (`profiles.rkt`: `fixed:<profile id>`, the
  differential's fixed and pattern values by element path): a notification is a `history` Bundle
  because the guide's notification profile fixes it, read from there.
- **A guide's server statement and search parameters are generated** (a target with `#:serving?
  #t` gets `serving.rkt`: `capability:<id>`, `search-parameters`).
- **`fhir/kernel/spec-driven.rkt`** reads a module's SOURCE (`literal-problems`): outside its test
  submodules and outside `(code:… )` forms, a string that is a published url, a code of one of
  the module's code sets, or an issue code that is no issue type is a problem — unless it is
  listed by name with its reason, and a listed exception that no longer occurs is a problem too.
  `fhir/tests/spec-driven-test.rkt` (the foundation's behaviour modules), fhir-server's
  `tests/server-spec-driven-test.rkt` (subscriptions, the guide server's plan and statement), cql's
  `tests/spec-driven-test.rkt` (measures, scoring, the Library operations). The exceptions listed
  are CDS Hooks' own words, datatype names used as table keys, an operation's own parameter
  names, and one system url the R4 core package's copy lacks a code of (CAREGAP).
- **The forms validator too** (fhir-validation `conformance/questionnaire-response.rkt`,
  `resource-rules.rkt`): an item's types, a response's statuses and the issue codes are the SDC
  target's code sets, and `questionnaire-derivationType` is a generated definition (the SDC
  target's `also`: 100 extensions now). `fhir-validation/tests/validation-spec-driven-test.rkt`.
  The modules that implement FHIR's core pages rather than a guide were swept on 2026-12-14
  ("The spec-driven sweep, over the core", at the end).
- **Coverage tables hold the new kinds** (`kernel/feature-table.rkt` `#:more`): a row for every
  generated code set, profile, server statement and search parameter, both ways.
  `racket -l fhir/subscriptions/features` prints 35 rows (28 done, 2 carried, 5 not). An
  `ext:<name>` a table's files name must have a row that says done when it is one of THAT
  guide's extensions (a file such as `store/ig-server.rkt` serves several guides).
- **Subscriptions, from the package and R5's own model.** A topic is the resource FHIR R5
  defines, SubscriptionTopic (`fhir/subscriptions/topic.rkt`: its elements declared by their R5
  ids and held to R5's StructureDefinition; `fhir/tests/vendor/subscription-topics/` holds R5's
  two published examples). `make-subscriptions store #:topics (listof SubscriptionTopic) …`; the
  struct `(topic url types interactions)` is gone. A write is an event by the topic's resource
  triggers: the type and interaction; then the search criteria of the version before and after
  (`queryCriteria`: previous, current, resultForCreate, resultForDelete, requireBoth) WHERE
  STATED, else the FHIRPath criteria over `%previous` and `%current` — R5's page says a trigger
  is met "using either", and the published admission topic states both, its FHIRPath answering
  nothing on a create. A Subscription may filter only by what the topic's `canFilterBy` lists; a
  notification includes what `notificationShape` says. Heartbeats are sent
  (`subscriptions-heartbeat!`, called by whoever owns a clock). A server given topics IMPORTS the
  backport guide's own requirement statement (FHIR's `imports`: `store/ig-plan.rkt` `importing`,
  `ig-plan-imports`), merges its four SearchParameters into the catalogue, names its topics by
  the guide's `capabilitystatement-subscriptiontopic-canonical` extension and `instantiates` the
  guide's statement; the gap report then holds the server to the GUIDE's list, and the one
  requirement not met is `$get-ws-binding-token` (no websocket channel).
  `raco fhir-server serve-ig <guide> --topic <SubscriptionTopic.json>` (repeatable) serves it,
  with a heartbeat thread. `tests/subscription-topics-test.rkt`, `subscriptions-ig-test.rkt`.
- **A rule across records that refuses a write: `targetConstraint`** (the extensions package: "a
  constraint that is enforced on instantiated (or target) resources"; `fhir/reasoning/constraints.rkt`,
  fhir-server `store/ig-server.rkt` `constraint-errors`). A resource names the definition it
  instantiates through the element its type's definition maps to the workflow pattern's
  `instantiatesCanonical` (found from the `workflow` mapping, not listed), or through the
  `workflow-instantiatesCanonical` / `workflow-shallComplyWith` extensions; every create and
  update, single or in a transaction, is held to that definition's constraints of severity error
  (422, the constraint's `human` words with its key and the definition's url). The expression is
  any Expression language through the seam: FHIRPath over `%target`, or a definition of the
  definition's Library asked of the data AS IT WOULD STAND with the write made (the target laid
  over the store: `layered-data-source`). A warning refuses nothing; a constraint that cannot be
  evaluated is a warning that says so.
- **An operation a guide defines, answered by its logic: `cqf-library` and `cqf-expression`**
  (`fhir/reasoning/defined-operation.rkt`; `store/ig-server.rkt` `implementation-of`). An
  OperationDefinition that carries `cqf-library` is served with no handler: each `out` parameter
  is the Library's definition of the parameter's name, or the one its `cqf-expression` names;
  an `in` parameter of a Library parameter's name sets it; the subject is the instance, or the
  `subject` input.
- Both are in `store/app-guide.md` ("A rule across records, and an operation of your own"), and
  `fhir-server/tests/guide-rules-test.rkt` serves the guide's own two blocks: a referral with no
  requester refused; a second open referral for a patient refused, alone and in a transaction,
  and taken once the first is completed; `$open-referrals` answered by the Library.
- **Not done, named**: a target constraint inside an action or an item (only a definition's own
  are held); a type whose definition maps no element to `instantiatesCanonical` and that carries
  neither workflow extension (MeasureReport names its Measure by `measure`, which no mapping
  calls an instantiation); `max-count` batching, channels other than rest-hook, a topic's
  `eventTrigger`s, retries, events kept across a restart; a LOINC code and UCUM units are still
  written as text where a guide's prose names one (no package here holds LOINC).
- Method: (1) before writing "the standard has no construct", search the extensions package
  (`hl7.fhir.uv.extensions.r4`, in `fhir-spec/inputs/`) by what the construct would be called:
  both of phase I's "conventions" were there; (2) a bulk rewrite of literals into `(code:… )`
  forms put forms inside QUOTED lists, where they are data: look for `'((code:` after one;
  (3) a struct that gains a field (`guide-target`, `ig-server`) breaks every stale compiled
  dependent with `instantiate-linklet: mismatch`, in other repositories too: `raco setup` the
  family before reading a failure; (4) the first push failed on CI and nowhere here: fhir-server's
  test was named `tests/spec-driven-test.rkt` like the foundation's, and the two packages share
  the `fhir` collection (`raco pkg install: packages conflict`). Linked packages are not checked
  for that; `fhir/tests/workflow-test.rkt` now holds that no two packages of this repository
  provide one module path.

## SQL on FHIR's queries: SQL, compiled to the guide's Libraries (2026-12-13)
The owner: "I want to extend the sof language more so data scientists don't even need to worry
about creating view definitions resources", and then, of a first cut that added `CREATE QUERY` to
the `.sof` language: "I want to compile it, not run it. I want to help close the mental gap
between writing a sql query in sql and in FHIR." So a query is SQL, in a `.sql` file, and FHIR's
resources are its tables (`FROM fhir.Patient p`, `p.birthDate`); `raco sql-on-fhir compile
q.sql` writes the SQL on FHIR guide's SQLQuery (or SQLView, for `CREATE VIEW name AS …`) and a
ViewDefinition for each resource table, runs nothing, and nobody writes a ViewDefinition.
sql-on-fhir's CLAUDE.md ("Queries, SQL views, and resources as tables") and LANGUAGE.md section 11
have it. Here:
- **`fhir/codegen/guide` takes `#:profiles? #t`**: a guide's profiles are generated as data
  (`profiles.rkt`: `profile:<id>`, `fixed:<id>`) though it profiles no Parameters. sql-on-fhir's
  target uses it (`profile:SQLQuery`, `fixed:SQLView`: the Library type each fixes).
- (Not done then, done the same day, below: a workspace's `.sql` files through `script.rkt`.)
- **A generated server serves SQL on FHIR's operations when asked** (2026-12-13; the owner: "It
  should align with the spec, I just want to make it easier to use"). `make-ig-server #:operations`
  / `raco fhir-server serve-ig … --operation <$code | Type/$code | canonical>` (repeatable): each
  registered operation is put in a requirement statement imported into the guide's own
  (`operations-statement`: system level, or on the types its OperationDefinition names), so it is
  routed, listed in `/metadata` and held by the gap report; one nothing implements is a user error
  naming the operations there are. `sql-on-fhir/operations` is among `asked-operation-modules`:
  loaded only for a server that asks, after the guide's types are registered and pinned (its
  ViewDefinition model is built over R6). Found with it: `/metadata` dropped every SYSTEM-level
  operation of the statement (`instance-capability` removed `rest.operation`); it keeps those that
  run now. `fhir-server/tests/sql-run-server-test.rkt` (a query compiled from SQL, sent as
  `$sql-run`'s inputs, answered over the store as CSV; a parameter of the wrong type a 400; a
  server not asked serves neither). The client is `raco sql-on-fhir run <file> --server <base>`
  (sql-on-fhir's CLAUDE.md).
- **The agent workspace's `.sql` files are SQL on FHIR's** (2026-12-13; the owner, asked whether
  the workspace should follow the guide: "Continue with the next steps"). A workspace `.sql` file
  is compiled by sql-on-fhir's `script.rkt` (fhir-mcp `mcp/sql-files.rkt`: `file-statements`,
  a Stmt a statement's kind, name, SQL as run, derived views and Library). `CREATE VIEW name AS
  SELECT …` is the table `name` (a SQLView), over the views, other such tables and
  `fhir.<Type> alias` (`alias.<FHIRPath>` a column; the ViewDefinition derived for it is a table
  too, its rows kept like a file's view: run.rkt `kept-view/text`). A `SELECT` alone is a query
  (a SQLQuery): `run path=q.sql parameters:={…}` runs it — `entry` names a statement, else the
  file's first query, else its first view — with its `-- @param`s held to their declared types
  (sql-on-fhir/operations' new `library-parameter-values`) and bound as SQLite parameters
  (sql.rkt `current-sql-parameters`; one not given is NULL and said in `notes`); no SQL selects
  from it, and naming it as a table says so (`said-of-tables`). `query language=sql` text that
  reads `fhir.<Type>` is compiled the same way. A file's resources are the workspace's
  (`sql-artifacts` in hub.rkt: each Library at `<canonical>/Library/<name>`, `hub-defined`
  includes them); a file that does not compile is a problem at its place, and a table it would
  make says why when named. It was: a `<name>.sql` file held ONE bare SELECT and was the table
  `<name>`. Rewritten to `CREATE VIEW`: fhir-mcp's tests and guide (`learn/tables.md`, with a
  `fhir.<Type>` form of the worked example and a query with a parameter), the manual, fhir-examples'
  population SQL arm and the two recorded FHIR-AgentBench table workspaces (each file prefixed
  `CREATE VIEW <stem> AS`; their kept rows are computed again once). Found: `sql-on-fhir/operations`
  builds the ViewDefinition model over R6, so required with the hub it registered R6's types
  before an R4 workspace pinned its own (`InsuranceProduct` in an R4 workspace: versions-session);
  run.rkt loads it lazily. And sql-on-fhir's `compile-sql` now requires `@name` of each query in a
  file of several statements (it wrote `name: null`).

## The CQL engine beside the other open-source CQL engines (2026-12-13)
The owner: CQL's performance on measures against the other open-source engines, and how compiling
makes it better. fhir-examples' `compare/cql-engines/` (method committed first) runs the 71 eCQMs
of the 2024 QI-Core set over their 3,509 MADiE cases on one machine:

| engine | cases right | warm per case |
|---|---|---|
| cql | 3,378 | 0.8 ms |
| cqf-fhir-cr (Java) | 2,528 | 8.6 ms |
| cql-execution (JavaScript) | 3,375 | 70.6 ms |

At scale, Breast Cancer Screening's 11,600 patients take cql 1.96 s on one thread, fhir4ds 4.5 s
on four cores, and cql-execution 766 s.

The attribution, with cql's switches:

- walked with every technique off: 2.87 ms;
- compiled to closures: 0.79 ms.

So compiling is about 1.7 times on small patients (3.5 on a 54,427-record one), and even walked
cql is 3 times the Java engine. cql's TESTING.md, "Performance", has the tables.

Found on the way and fixed in cql: `$evaluate-measure` asked one patient at a time rebuilt every
value set's member table and re-prepared the Library at each call (55 ms -> 0.5 ms a case).

## Seconds and milliseconds as the specification says (2026-12-14)
The owner, of the rule cql had left behind a parameter: "Variable precision handled with principle
gives more flexibility", then "Do this". cql's default is CQL's text: a time to the second and one
to the millisecond are one decimal precision, a missing millisecond `.0`, unless the operator names
millisecond precision (then null); FHIRPath reads seconds the same way, so the family's two
expression languages now agree. HL7's CQL suite 1820 -> 1817 (three tests expect null where the
text says otherwise; their twins that name millisecond pass), the 2024 eCQMs 3,378 -> 3,452 of
3,509. `CQL_SUBSECOND=distinct` gives the suite's reading. cql's CLAUDE.md and TESTING.md have the
cases; cql-execution, MADiE's engine, turns out to read seconds as one decimal in a duration and as
two precisions in a comparison.


## Code generated per FHIR type, measured (2026-12-14; `docs/ir-optimization-plan.md` section 8)
The owner asked where compiling straight to Chez might still pay. The method was committed before
any timing (a79bc7d). A reader generated per type from the registered R4 schemas (41 types, every
one an Observation reaches; the scripts are in `docs/per-type/`) gives today's nodes and drops
exactly, on 28,829 MIMIC and US Core Observations and changed copies.
- **Whole resource, every node read:** 2.2x faster (10.4–11.1 µs to 4.6–4.8 µs).
- **A few fields asked of a lazy node:** level (1.9–2.0 µs). That is how FHIRPath, views, search
  indexing and CQL read.
- **Validation (100 µs a resource):** profiled first, and at most 48% of it is lookups, dispatch
  and contracts, under the half the method set, so no checker was written (bound 1.9x).

By the stated rule reading is "worth designing", but only whole reads gain: serialisation, the
round trip, the validator's datatype walk. Cheaper and first: the contract wrappers inside a read
(about 18% of a whole read) and `underscore-base`'s per-key test, in the hand-written reader.

## The reader cleaned (2026-12-14; `docs/ir-optimization-plan.md` section 9)
The cheaper step section 8 named, measured as stated before it ran. Inside a read,
`result-traverse` and the date and time parsers are called without their contracts (their
`unchecked` submodules; the exports keep them), and an object whose keys are all fields of its
type is read with one index look-up a key and no `_` test (`from-json.rkt` `plain-fields`; any
other object as before, `any-fields`). A whole read 10.9 -> 7.9 µs, index extraction 32 -> 30
µs, validation level; held to the generated per-type reader on 28,829 cases. The generated
reader is still 1.86x on whole reads alone, and not recommended.

## The spec-driven sweep, over the core (2026-12-14)
The owner, of the next steps: "Do the reader clean-up and the spec-driven sweep." What the
2026-12-13 sweep left were the modules that implement FHIR's CORE pages (the validator, the
capability runtime, Bundles, the trail, terminology) and the language repositories but cql. Their
codes are a core package's, so the core packages are targets now.
- **`core-r4` and `core-r5`** (`codegen/guide.rkt` `core-target`, `#:named-only? #t`;
  `raco fhir regen core-r4`, `raco fhir check core-r4 core-r5`, both under `all`): only the value
  sets a target names are generated (a CodeSystem url names the whole system), and only the
  extensions it names. `fhir/core/r4/codes.rkt` (41 sets: issue types and severities, Bundle and
  HTTP codes, publication status, binding strength, StructureDefinition kind and derivation,
  discriminator types, slicing rules, extension context types, constraint severity, content
  modes, filter operators, capability and interaction codes, audit and provenance codes, the six
  mapping-language sets, expression languages, subsumption outcomes, concept properties, contact
  point systems, and R4's own: ConceptMap equivalence, identifier type, standards status, type
  characteristics) and `fhir/core/r4/extensions.rkt` (eleven core extensions the code writes or
  reads: best practice, minValue/maxValue, a value set's supplement, expansion parameter and
  unclosed mark, the StructureDefinition annotations, `cqf-expansionParameters`); the extensions
  package for R4 is a base, since several of those are defined there. `fhir/core/r5/codes.rkt`
  (34 sets, ConceptMap relationship among them). No coverage table: these targets generate what
  the code names, not a guide's whole content.
- **What was rewritten**, each module now naming codes as `(code:<set> "x")` (a form and a match
  pattern; `case` over codes became `match`), extensions by `ext:<name>`, and a set's codes by
  `code-set-codes` where a list was typed: fhir-validation's `conformance/validate.rkt`; fhir-server's
  `capability/runtime.rkt`, `store/bundle.rkt`, `http/cds-hooks.rkt`; fhir-mcp's `mcp/trail.rkt`;
  fhir-tx's `service.rkt`, `index.rkt`, `operations.rkt`; fhirpath's `functions.rkt`,
  `expression.rkt`, `weight.rkt`; vcl's `compile.rkt`, `workspace.rkt`; fml's `structuremap.rkt`,
  `transform.rkt`, `check.rkt`, `workspace.rkt`; fsh's `sd.rkt`, `compile.rkt`, `decompile.rkt`,
  `instance.rkt`, `terminology.rkt`, `ig.rkt`, `check.rkt`, `ig-workspace.rkt`, `lint.rkt`. A
  language's own words (its lexer, parser, printer, editor support) are the language's and are
  not held; where a language's word is also a FHIR code (FSH's filter operators) the code set is
  read and the language's spelling added (`descendant-of`).
- **Tests that hold it**, one a package, each listing its exceptions by name with a reason (an
  element's name, a column of a table, a key of `sushi-config.yaml`, a version's digits):
  `fhir-validation/tests/validation-spec-driven-test.rkt`, `fhir-server/tests/server-spec-driven-test.rkt`,
  `fhir-mcp/tests/mcp-spec-driven-test.rkt`, `fhir-tx/terminology/tests/tx-spec-driven-test.rkt`,
  and `tests/spec-driven-test.rkt` in fhirpath, vcl, fml and fsh. The scanner
  (`kernel/spec-driven.rkt`) reads a prefixed form (`r4:code:…`) as a code form;
  `kernel/code-set.rkt` gained `code-set-systems` (an identifier's type system, read from the set).
- **One answer changed, on purpose**: an R5 or R6 workspace's AuditEvent wrote R4's outcome codes
  (`0`, `8`); R5's `outcome.code` is bound to issue severity, so it is `success` / `error` there
  (fhir-mcp `mcp/trail.rkt`). R4 keeps `0` and `8`.
- **Not generated, said**: the IG Publisher's `ig-parameter` extension and `ig-parameters` code
  system (fsh `ig.rkt`) are the tools package's (`hl7.fhir.uv.tools`), which is not vendored;
  they stay text, listed in fsh's test with that reason.

## A guide alone, measured (2026-12-14)
The measurement this file named as owed (fhir-examples' experiment I with the arm "guide only";
its RESULTS.md, "I again: the guide only"). Small FHIR services built by an agent from
requirements, either as a guide served by `serve-ig` and nothing else, or by hand in Python,
judged by hidden HTTP scenarios through two changes. On what a guide can state the two are level
(95.4% against 95.8%); the generated server never answered a request wrongly. Overall the guide is
11.5 points behind (85.1% against 96.6%), at 4.3 times the input tokens, and its whole deficit is
one gap of the standard as this toolkit reads it: `targetConstraint` acts only on a record that
NAMES the definition it instantiates, may stand on no profile, and sees no version before — so a
rule across records ("no second dose of a vaccine", "a reported result is only corrected") cannot
refuse an ordinary client's write, and in these use cases those are a third of the rules that
decide anything. Not changed: the owner chose to measure as it stands. Closing it would need a
construct that applies a definition's constraints to every write of a type, which no published
package has (the spec-driven rule forbids inventing one); that is the owner's decision.

## A server compiled from the whole guide: `build` (2026-12-14)
The owner, after the guide-only measurement and a survey of how FHIR and its servers place
business rules (the specification: "Business rules are made outside the specification"; servers:
code hooks, with HAPI's unique SearchParameters and Medplum's `writeConstraint` the only
declarative ones), then: "The spec is made from structure definitions operation definitions
capabilities and also English descriptions of semantics and behavior. A coding agent can handle the
non deterministic part. It should feel like a standard compiled program, just might take a while to
start the first time to write all the code and test it." Then: "I don't really want the server
code to be written in Python. Use racket or the DSLs": Racket for the code, CQL where a rule reads
as CQL. Then: "I think this can realistically be implemented by one or a few agents": the units
(a resource type, an operation) are what the lock caches and the check reports by, and every
unit that needs work goes to ONE agent session a round, split only past `current-session-size`
(100,000 characters of statement text: US Core's 347 statements are one session, a 76 KB prompt).
- **`raco fhir-server build <guide> -o <dir> [--capability id] [--agent '<command>'] [--rounds 3]
  [--timeout 1800] [--json]`, `build <guide> --list`, `serve <dir>`** (server-cli.rkt `cmd-build`,
  `cmd-serve-build`; fhir-server `store/build.rkt`). Passes: (1) read the guide (`read-guide`: the
  package, the server generated from it, and every statement in English it does not enforce —
  `store/scaffold.rkt`'s finding and quoting, which interprets no prose — plus every operation the
  guide defines that nothing implements); (2) the formal parts are ig-server.rkt's; (3) a coding
  agent writes code for each unit (a resource type, `$code`, or `guide`): any command, run in the
  build directory with the prompt on standard input (`.build/round-<r>-session-<k>.prompt.md`, its
  output in `.build/round-<r>-session-<k>.log`; the units grouped under headings); (4) the check: each file loads; no rule refuses or raises on one of the
  guide's examples; each test answers as it expects; each statement implemented or declined;
  what fails goes back to the agent round by round; (5) `serve <dir>` is `serve-ig` with the
  guide the lock names and `--built <dir>`.
- A Statement's id is `s` + 8 hex of the SHA-1 of where it stands and its words: stable while the
  words are. `build.lock` (keys in order, a level to a line) holds each statement's words, place,
  status and the files that implement it, and each unit's hash; a unit whose hash is the lock's
  and whose code passes is not given to the agent again, so an unchanged guide builds to the same
  lock in two seconds, and without `--agent` a build only checks. A hand edit is kept while it
  passes. `README.md` in the build directory is the contract (`build-readme`).
- **The code**: `rules/*.rkt` (`type satisfies check`; `check : target previous records -> #t | #f
  | message | 'undecided`), `rules/<Type>Rules.cql` (a define per statement id, parameters
  `target`/`previous`; a define in `context Patient` reads the written record's patient's records,
  one after `context Unfiltered` is asked with no subject); `operations/*.rkt` (`operation satisfies run`: inputs as name -> list,
  the subject, records -> the out parameters), `operations/<Code>Operation.cql` (served through
  `cqf-library`); `tests/*.json`; `declined.json`. Records are read through `fhir/store/rule-kit`
  (`records-all`, `records-read`, `records-of-patient`) as they would stand with the write made.
  Python was a third language for a day (a worker process) and was taken out at the owner's word;
  a file of another language in `rules/` or `operations/` is a build error that says what to write.
  Racket rules are loaded in a namespace of their own with the rule kit attached.
- What is not compiled is said: requirements of the server statement the server does not run, and
  obligations of other actors (IPS: 580 obligations of its Creator and Consumer, said in one note;
  its English for a server is one sentence and `$summary`). US Core 8: 347 statements in 30 units;
  built with a stand-in agent in 8 s, checked again without one in 4 s.
- `tests/build-test.rkt` (a school guide in FSH; `tests/build-agent.rkt`, a deterministic stand-in
  agent writing Racket and CQL — the rule that reads a patient's other doses is CQL —, careless
  in its first round): a failure given back and
  fixed (two sessions: every unit, then the one that failed), a rebuild to the same lock without
  the agent, a changed sentence sending only its unit to the agent, a hand edit failing the build at its statement, a file that does not load, and
  the linked server refusing what the code refuses (422 with the statement's words and id) and
  answering `$dose-count` from Racket. `tests/build-list-test.rkt`: US Core and IPS listed.
  `store/fills.rkt` and `scaffold --out/--check`, `serve-ig --fills` (the same day, CQL stubs per
  gap) are gone: the build replaces them.
- **Claude Code as the agent** (2026-12-15; fhir-examples' `examples/build-school/`): the school guide
  built twice with `claude -p --model sonnet --permission-mode bypassPermissions` (in a cloud session
  with the session's variables unset). Both runs had four of four implemented in one session of 6 to 8
  turns, 22 to 46 s and about $0.11. The first run wrote CQL copied from the README's example (it was
  this guide's rule) and could not run the check (the README gave the command with placeholders).
  The prompt now gives the exact check command (`check-command`, `shell-word`), and the README's
  example is an unrelated Encounter rule. The second run wrote Racket and ran the check itself. It
  found that a Racket file implementing two statements reported every refusal under the first id;
  `refused-by` now names the statement whose words the message gives, else every id the file
  implements. `serve <dir>` on a directory with no build.lock says to build it.
- **US Core 8.0.0 with Claude Code** (2026-12-15; fhir-examples' `examples/build-us-core/`): one session
  of 5 turns, about 35 s and $0.25, for all of the guide's statements. Run 1 found two defects:
  - `$docref` was offered as an operation with no code. The build now counts what the generated
    server builds itself (`implemented-url?`) and what a Library answers (`logic-defined?`).
  - A SHOULD NOT became a 422. `advice-refused` fails a rule for a SHOULD, SHOULD NOT or MAY, and
    the README says so.

  Run 2: 2 implemented and 344 declined of 346. The agent says it gave the declines their reasons
  by pattern-matching the text. Read by hand, 3 or 4 of the 33 write-shaped SHALLs could have been
  rules. The check accepts a decline unexamined: that is the open weakness.
- **Run 3, Opus at high effort** (`--model opus --effort high`): 19 turns, 3.9 min, $1.69; 9 implemented,
  337 declined, 37 tests; it found a mistake of the guide (`Device/udi-3` encodes 2019-10-15 and records
  2015-10-15). Use Opus: at this cost the smaller model is the false economy. Its 19 refusing tests,
  validated against US Core alone: 12 the server accepts (the rule adds something), 6 it refuses already
  (two rules repeat the guide; one test breaks obs-7 for another reason), 1 claims no profile.
- **What that led to** (2026-12-15; fhir 481b96d; `tests/build-test.rkt`, build.rkt's module tests):
  - *A rule shows what it adds*: each rule needs a write test it refuses whose record the generated
    server alone accepts (`ig-server-write-errors`, exported by ig-server.rkt: base type, claimed and
    system profiles, target constraints over the test's data). Rechecking run 3 without an agent, the
    check reports exactly the four found by hand.
  - *Tests alone are claims about the generated server*: with no code, a write test must be answered
    by the server as it expects (a refusal it does not make fails: write a rule), and a request test
    (`{statement, data, request: {method, url, body}, expect: {status, ids, total}}`) is answered by
    the whole server (generated server, the build's rules and operations, its Libraries) over its
    HTTP layer, in a store made for the check (`request-server`), each test's data stored and removed.
    A request the server answers otherwise is the statement `unmet`: a gap of the server, said as a
    warning, not given back to the agent. Search statements ("the server SHALL support both") are
    shown this way instead of being declined unexamined.
  - *The compiler sets aside* SHOULD/MAY and requirements of clients alone (`set-aside-reason`, by the
    conformance word and who the sentence names; not a profile's description, where a guide may state
    its rules): US Core's 345 statements, about 144 of them. Not given to the agent; counted as `set-aside`.
  - The school guide's "a completed dose SHALL state when" is now held by a test alone: FHIR R4
    requires Immunization.occurrence[x], and a rule for it adds nothing.
- **Run 4, Opus, under that check** (US Core 8.0.0, from nothing): one session, 52 turns, 15 min, $4.86.
  346 statements: 105 set aside by the compiler, 212 implemented (10 by Racket rules, 202 by tests
  of the generated server alone, 44 test files), 13 declined (was 337), 16 unmet. The unmet are a
  finding about the generated server: a token search `system|code` on an element of type `code`
  (`Observation?status=http://hl7.org/fhir/observation-status|final`) finds nothing, where US Core
  says the server SHALL support both forms (15), and 401 for an unauthorised request (no
  authorization is modelled). Two things of the build it showed, fixed (fhir-server's build.rkt):
  the client rule took "the system and code values" for an actor (only plural "systems" is one);
  and the agent wrote `$docref` as code, which would replace the generated server's own — code
  for an operation the generated server answers fails the check (`guide-served-operations`).
- **Measured end to end** (fhir-examples' experiment I, arm B, RESULTS.md "I again: the build"): a
  developer writes the guide, puts each rule a guide cannot state as a SHALL sentence in it, and
  serves the build: 831 of 831 held-out steps right over two lineages, where the guide alone was
  85.1% and Python by hand 96.6%; rules across records 100% (51.5%). At 5.2 times Python's dollars,
  and with the build's agent on opus where the Python developers were sonnet: a direction, not yet
  a difference shown.
- Not done, named: declines of what remains are still unexamined; the guide-derived CQL model for
  rules; rules of the `guide` unit about one type are written by the agent with that type, which
  nothing checks against the statement.

## A `code` element's system, implied; the search oracle's probes from the specification (2026-12-15)
Found by the build (run 4 of US Core above: 15 request tests unmet). An element of type `code`
was indexed with no system, so `Observation?status=http://hl7.org/fhir/observation-status|final`
found nothing, though FHIR's token table says such a code's "system is defined in the value set"
(R4 search.html#token) and US Core says a server SHALL support both forms.
- **fhir-server `store/implied-system.rkt`**: a search parameter's branch, when it is a plain path
  to a `code` element (backbone elements and datatypes walked through their snapshots: fhir/sd),
  gives that element's required binding; the value set is expanded by fhir-tx over the same
  packages, each code answered with the one system it is listed under (a code under two systems,
  an element of no `code`, no required binding, a value set that does not expand: nothing implied).
  Nothing is typed: element, binding, value set and systems are read from the packages.
- `fhir-engine.rkt`: a Branch carries its Systems; `index-rows` asks `path-values #:systems? #t`
  for a token parameter, which turns such a value into an ImpliedCode (search-index.rkt), indexed
  as `(system, code)`. So `status=final`, `status=<system>|final` and `status=<system>|` find it,
  `status=|final` (no system) does not — the table's own reading. A store indexed before this
  needs `raco fhir-server reindex <store.db> --kind token`.
- **Why no gate saw it**: the IG search oracle derived each probe from the example's OWN index
  rows, so a form the index lacks could never be asked (the Period bug of 2026-11-13 hid the same
  way). `tests/ig-search-harness.rkt` now derives token probes from the values the parameter
  selects, by the specification's table for their datatype (Coding and Identifier: `code`,
  `system|code`, `system|`, or `|code` without a system; a `code` element the same with its implied
  system; other values `value` and `|value`), and asks a reference by its id alone too. US Core
  9.0.0: 2468 -> **5412 probes, all found**; with the old indexing put back, 454 miss.
- Index extraction is not slower (bench/index-bench.rkt: 33 µs a resource, 46 before, run
  back to back on a noisy machine).
- The lesson for the build's two loops: an `unmet` request test is a failing test of the
  generated server; this one became a fix of the engine and a stronger oracle, not code of the app.

## The build in three passes: tests, code, review (2026-12-15)
The owner, of the build's weak points: tests and code written by one session can agree with each
other and not with the statement; declines went unexamined. `store/build.rkt`, each round:
- **A test pass** (`tests-prompt`): the statements and the guide, no code; it writes `tests/*.json`
  only. What it wrote or changed is the test pass's (`build.lock` `tests`: file -> SHA-1).
- **A code pass** (`code-prompt`): makes them pass, or declines. It may add test files; a change to
  a test pass's file is put back after the session and said in the next prompt. It may dispute one
  in `disputes.json` (`{"tests/<file>.json": "why"}`): the next round's test pass is given the units
  those tests name, with the disputes, and corrects or keeps the test (answered disputes are
  removed from the file; one never answered waits for the next build).
- **A review pass** (`review-prompt`), when a decline of these units has a reason not reviewed yet:
  it writes `.build/review.json` (`agree` | `disagree: why`), merged into `reviewed.json` with the
  reason reviewed. A disagreement makes the statement `disputed` (a new State status): not done, so
  the code pass is told the next round; one standing after the last round is a warning, not a
  failure. A changed reason is reviewed again.
- Rounds after the first run the test pass only for disputed tests, the code pass for the units
  not done, the review for new declines. `tests/build-agent.rkt` plays all three passes (a wrong
  test disputed and corrected, a test file deleted and put back, a decline disagreed with and given
  a better reason); `tests/build-test.rkt` holds the sequence, the calls (4, then 9) and the warning.
- **Measured with one model** (fhir-examples' RESULTS.md, "I again: the build and Python with one
  model"): developers on `opus` in both arms, three lineages a use case: the build and Python by
  hand both 100% of held-out steps, the build at 3.9 times the dollars. B's earlier lead was the
  model's. Do not present the build as more correct than an agent writing code alone on a complete
  brief; what it is to be measured on is a published guide's obligations the brief does not state,
  version changes, and what the agent's work can be trusted with.

## The docs lead with the compiler (2026-12-15)
The owner: the selling point is "combining agent spec driven development with deterministic
compilation. Almost like a non deterministic compiler that allows for human prose". So the README
and the docs front page now open with `build`: a guide's formal parts compiled deterministically,
its English given to a coding agent, the agent's code checked like a compiled program. The worked
example is the school guide built by Opus (fhir-examples `examples/build-school`), served and asked
for a second dose: every command and output in the README and on the front page was run
(`docrun` in a scratch directory). The front page's "What has been measured" says what the
experiments show, the null included: on a complete brief, an agent without the harness is as
right, at a quarter of the cost; the build's claim is the result's tie to the specification, not
more correct code. fhir-server's manual has a section, "A server compiled from the whole guide"
(tag `build`), and its command table the three commands. Two stale Limits on the front page went
with it (the Python package reads R6; CQL computes every kind of FHIR Measure but composite).

## Two defects Inferno's US Core data found (2026-12-15)
Setting up fhir-examples' experiment U (US Core 8.0.0 judged by ONC's Inferno test kit, its reference
data loaded into a server generated from the guide):
- **A transaction's PUT entry named by a urn** (fhir-server `store/bundle.rkt` `assign-ids`): only
  POST entries' `urn:uuid` fullUrls were mapped to the server's `Type/id`, so in Inferno's reference
  bundles (`PUT Patient/85` under fullUrl `urn:uuid:…`) every resource kept `subject: urn:uuid:…`
  and no patient search found anything (Inferno: 14 of 544 tests passed, the rest skipped "no
  resources available"). FHIR replaces a reference to an entry's fullUrl with the resource's
  identity whatever the method; a conditional PUT's url is no identity and is left out.
- **A dependency only the second registry holds** (`fhir/package-fetch.rkt`
  `current-package-registries`): US Core 7.0.0 and 8.0.0 declare `us.nlm.vsac` 0.18.0 and 0.23.0,
  which packages.fhir.org does not list and packages2.fhir.org (which HL7's own tools read) does.
  `raco fhir fetch` asks the two in order and takes a release from the first that lists one; an
  archive is followed through a redirect (packages2 serves it from packages-cdn.fhir.org).
- **A transaction rewrote strings that are not links** (`store/bundle.rkt` `rewrite-refs`): every
  string equal to an entry's fullUrl was replaced, so an Identifier (system `urn:ietf:rfc:3986`,
  value the fullUrl of another entry: Inferno's US Core DocumentReferences) came out as
  `DiagnosticReport/…`, and HL7's validator refused it. FHIR's rules (http.html#trules) rewrite
  references, elements of type uri, url, oid, uuid and canonical, and the narrative's links: the
  walk now follows each type's registered schema; a type with no schema has only its `reference`
  keys rewritten.
- **`$docref` with no date range** (`store/ig-server.rkt` `most-recent`): US Core defines start and
  end so that "the most recent or current document is in scope if neither a start date nor an end
  date is provided"; the server answered every document. It answers, of each document type, the
  one with the latest care date (context period, else `date`). Found by the build's own check
  (a request test of US Core 8's statement the generated server did not meet), not by Inferno,
  which does not test `$docref`. `tests/ig-server-r4-test.rkt`.

## SMART on FHIR, step 1: Backend Services and enforcement (2026-12-16; `docs/smart-plan.md`)
The owner: "Authorization I think is the main part. The smart backend services and the smart on fhir
aren't implemented." The plan has four steps, each judged by Inferno's SMART tests; this is the first.
- **Generated from the specification's pages** (SMART App Launch 2.2.0's package holds little of the
  protocol): the Markdown source is vendored (`fhir-spec/inputs/smart-app-launch/`, tag 2.2.0,
  CC-BY-4.0) and read by `fhir/codegen/smart-spec.rkt` (`raco fhir regen smart`, `check smart`, both
  under `all`) into `fhir/smart/spec.rkt` (`fhir/kernel/smart-definition.rkt`): the capabilities, the
  `.well-known/smart-configuration` fields with their obligations, the permissions and the
  interactions each grants, v1's suffixes as v2's, the railroad diagram's contexts and letter order,
  and every HTML table of the app-launch, backend-services and asymmetric-client pages (parameters,
  JWT header and claims, the token response) with their fixed values. `fhir/tests/smart-spec-test.rkt`.
  R4's `restful-security-service` code set joined the core-r4 target.
- **`fhir-server/auth/`** (the `fhir` collection: `fhir/auth/…`): `jose.rkt` (JWS and JWK over
  libcrypto; `libcrypto.rkt` the bindings, apart because the FFI's `->` is not the contract
  library's; held to the openssl command line both ways), `scopes.rkt` (the scope grammar, `letter-for`
  a restful-interaction code, `granting`, `narrow`), `names.rkt` (`config-field`, `capability`, `row`,
  `row-fixed`: SMART's names checked when a module compiles, a table imported under a shorter name
  found through `identifier-binding`), `authority.rkt` (clients from a JSON file in RFC 7591's names;
  the token endpoint for `client_credentials` with a signed assertion, every check of the asymmetric
  profile; opaque tokens of five minutes kept in the process; the discovery document; RFC 6749's
  error codes, listed with their citation), `enforce.rkt` (what a request needs; 401 with
  `WWW-Authenticate`, 403 naming what is not granted; a transaction held entry by entry; restricted
  scopes answered by the store's own search; this toolkit's three decisions where SMART says nothing,
  in its header: an operation needs `r` on its type, `r` on `*` at the system level; a write under a
  restricted scope is refused; a read outside a restriction is 403).
- **The HTTP layer** (`http/server.rkt` `answer #:authority`, `serve-app #:authority`): discovery and
  `/token` answered before anything else, CORS on the public documents, every other request decided
  then screened; `/metadata` names SMART-on-FHIR as its security service. `raco fhir-server serve-ig
  … --auth clients.json` (and `serve <build dir> --auth`); without it nothing changes.
- **Measured** (the plan's "As built"): Inferno's SMART STU2.2 Backend Services group 8 of 10 (TLS,
  and `authorization_endpoint`, which Inferno requires and the specification makes conditional on an
  app launch: step 2); US Core v8's FHIR API group with a `system/*.rs` token 520 of 543, every
  result the same as without auth. `tests/smart-backend-test.rkt` (23 checks) holds the refusals.
- Method: Inferno's own client keys are published in its test kit (`smart_jwks.json`); the clients
  file registers their public halves, and a token for the US Core group was signed with the private
  ES384 key the kit publishes for this purpose. Inferno's `auth_info` refreshes a Backend Services
  token by itself once given `token_url`, `client_id` and `encryption_algorithm`.

## SMART on FHIR, step 2: the standalone launch (2026-12-16; `docs/smart-plan.md`, "As built")
The owner chose the standalone launch of what was left (not EHR launch, `$export`, introspection,
client secrets, TLS). With `--auth` the server is now also the authorization server for an app a
person uses:
- **`fhir-server/auth/launch.rkt`**: `/authorize` (code flow; PKCE S256 only; `aud` must be this
  server; an unknown client or unregistered redirect is said on the page, any other mistake sent
  back to the app with RFC 6749's codes), its page (who signs in, among the Patients and
  Practitioners the store holds, and which patient is in context: a stand-in for a login, said on
  the page and in the manual), `/token` for `authorization_code` (once, with the verifier, the
  same redirect) and `refresh_token` (narrower scopes or the same), the launch context
  (`patient`, `need_patient_banner`), an `id_token` (RS256 by the server's own RSA key:
  `auth/libcrypto.rkt` `rsa-private-der`, `auth/jose.rkt` `rsa-generate`), `/.well-known/jwks.json`
  and `/.well-known/openid-configuration`. Clients may be public (`token_endpoint_auth_method:
  none`, `redirect_uris`: RFC 7591's names).
- **The patient compartment** (`auth/compartment.rkt`), read from the R4 core package's
  CompartmentDefinition for Patient: a `patient/` scope's queries are each compartment parameter
  set to the patient; types in no compartment are not limited; a write under a `patient/` scope to
  a compartment type is refused; a search answer that left a parameter out finds nothing.
- `codegen/smart-spec.rkt` reads the scopes page's Markdown grid tables too (launch/patient,
  online_access, offline_access, the launch context parameters); `compartment-type` joined the
  core-r4 code sets.
- CORS on every answer under `--auth` (a browser app reads the API).
- Inferno (as at step 1): SMART STU2.2 Standalone Launch 24 of 26, Backend Services 9 of 10 (8),
  US Core v8's Standalone Launch 21 of 24 (TLS twice and the introspection endpoint its kit asks
  for), and US Core's FHIR API group for patient 85 with the launched app's patient token: the
  same 544 results, test for test, as with a system token. fhir-examples'
  `value-experiment/results/2026-12-16-smart-step2/` has the runs.
- **TLS by a proxy** (the owner: no introspection; the TLS tests by a proxy): `http/server.rkt`'s
  `base-of` takes the scheme from RFC 7239's `Forwarded: proto=…` (its first element), else
  `X-Forwarded-Proto`, http or https only, so `Location`, the SMART discovery document and a
  search's links are https behind a proxy that ends TLS. fhir-examples' `tls-proxy.rkt` is such a
  proxy (Racket's `openssl`). Over it: SMART group 1 26 of 26, group 3 10 of 10, US Core's 3.5 23 of
  24 (`introspection_endpoint`, not built). Inferno trusts a test CA through `SSL_CERT_FILE` (Puma's
  environment too: it runs the tests); curl through `CURL_CA_BUNDLE`.
- **The user's own resource; granular scopes** (the owner: "Continue"): a token granted `openid
  fhirUser` may read (`GET /Type/id` only) the resource its fhirUser names, whatever its resource
  scopes (`auth/enforce.rkt` `own-user-read?`; SMART's scopes table: "Permission to retrieve
  information about the current logged-in user"); `auth/launch.rkt` puts the user on the grant
  only when both were granted. With `tx.fhir.org` allowed (the validator online): US Core's group
  6, granular scopes, 82 pass, 4 skip, 0 fail (78 and 4 fail before the rule); group 4 over
  patients 85 and 355 with a system token 528 pass, 14 skip, 2 fail (U: 520, 17, 7), the two the
  TLS test of an http run and the reference data's CVX display. Inferno's backend-services refresh
  sends `jku: <inferno>/jwks.json`: register it as the client's `jwks_uri`, or every refresh is
  401 (the spec's rule, which the server follows).
- Method: Inferno's redirect urls are `http://localhost:4567/custom/<suite id>/redirect`; Puma
  wants a UTF-8 locale (`LANG=C.UTF-8`); the browser step of `execute_script` is a command at the
  wait (`authorize.sh`, which posts the page's own form).

## SMART on FHIR, step 3's first half: the EHR launch (2026-12-16; `docs/smart-plan.md`, "As built")
The owner, of what was left: "yes, start on EHR launch". Nothing new was generated: the EHR
launch's `iss` and `launch`, the scopes `launch` and `launch/encounter`, the `encounter` context
and the `launch-ehr` / `context-ehr-*` capabilities were already rows of `fhir/smart/spec`.
- **`/authorize` takes a launch** (`auth/launch.rkt`): with the scope `launch` granted, the
  `launch` parameter names an EHR session open on this server, whose user, patient and encounter
  are the context (the page asks only what it did not say; what the form sends is ignored for the
  rest). The scope without the parameter, or a launch that names nothing open, is `invalid_request`
  sent back to the app. The token answer carries `encounter` beside `patient`; the `id_token`'s
  `fhirUser` is the session's user.
- **The EHR is a stand-in** (`/ehr-launch`, `ehr` in `auth/launch.rkt`; `http/server.rkt` lists
  the store's Encounters with its people): choose who is signed in, the patient, the encounter and
  the app's launch url; posting it opens a launch for ten minutes and redirects to `<launch
  url>?iss=…&launch=…`. Said on the page, as the sign-in page says it.
- Inferno over https: SMART STU2.2 group 2 (EHR Launch) **28 of 28**; US Core v8 3.6 **25 of 26**
  (the `introspection_endpoint`); US Core group 4 with that token the same as the standalone token
  (338 pass, 204 skip, 2 fail, the reference data's). US Core's EHR group as published asks no
  `launch` scope (a standalone launch in all but name): run it with `launch` added.
- Method: Inferno's EHR wait is the test `…2.01` (here `2.2.01` and `3.6.2.01`), its launch uri
  `{wait_outputs.launch_uri}`; `ehr.sh` posts `/ehr-launch` and follows the redirect, then
  `authorize.sh` at the redirect wait (`…2.04`) as before. A capability app is R6: an Encounter's
  period is `actualPeriod` there (the EHR page's label reads either).

## SMART on FHIR: the quality pass (2026-12-16; `docs/smart-plan.md`, "The quality pass")
The owner: "I now want to iterate on improving what was built. Code quality, correctness, safety,
elegance, and api". A read-only security review first, each finding reproduced by a test before it
was changed. Fixed: a transaction entry held to the type of the resource it carries (it was held to
its url: a patient's write could carry another's Observation); histories screened; operations and
CDS Hooks need a scope with no patient context and no `?param`; totals left out when anything counted
could be screened; Bundle and Binary closed to `patient/` scopes; a 304 held as a read; codes, jtis
and refresh tokens taken atomically (`auth/store.rkt`: expiring tables behind a lock; 50 threads, one
code, one token); the assertion's `kid` and `typ` held from the generated header table; `--base-url`
(`serve-app #:base-url`, `current-public-base`) so a request cannot choose the `aud` or the
`id_token`'s issuer; a repeated parameter refused (RFC 6749 3.1); a POSTed page reads its body
only; CORS preflight answered; a form's user only a Patient or Practitioner; a refresh within its
grant; a 500 that says nothing of the exception; a JWKS fetch limited to five seconds. Every Inferno
run made again over https with `--base-url`: SMART 26/26, 28/28, 10/10; US Core 3.5 and 3.6 with
group 4 as before. Left, named in the manual: `/ehr-launch` redirects
anywhere (a stand-in), the tables are bounded by expiry not size, `crit` and RSA key size unchecked.
Method: a `restrictions` answer of `'()` meant both "no grant" and "no restriction" — Bundle leaked
through it; make "none" and "all" values of their own. And do not `git stash` while a suite runs in
the background on the same files (one run was killed and made again for it).

## SMART on FHIR: refresh tokens that expire and rotate (2026-12-16; `docs/smart-plan.md`)
The owner: "Make refresh tokens expire and rotate". `auth/launch.rkt`: a refresh token is used once,
each refresh answering a new one of the grant's whole scope (SMART's response table: the app
"should discard any previous `refresh_token`"; RFC 6749 6). A token used a second time, or two
requests with one token at once, revokes the grant's family (the `revoked` store; spent tokens kept
in `spent` until the grant ends). A grant ends 90 days after the user's decision whatever the
rotations (`grant-seconds`); an `online_access` grant without `offline_access` also ends an hour
after its last refresh (`online-idle-seconds`) — SMART leaves both to "a mechanism that the server
chooses". A refusal before the take spends nothing; the access tokens already issued keep their
five minutes. Tested in the module (rotation, reuse revoking the newest token, both ends, twenty
refreshes at once) and over HTTP (`tests/smart-launch-test.rkt`).


## Bulk Data `$export` (2026-12-16; `docs/smart-plan.md`, "Step 4")
The owner: "Do this" (step 4 of the SMART plan). Generated first: `fhir/bulkdata/guide/` from
`fhir-spec/inputs/hl7.fhir.uv.bulkdata-2.0.0.tgz` (`raco fhir regen bulkdata`, the fourth guide
target: the three `$export` definitions, the codes of `includeAssociatedData`, the guide's server
statement), with `fhir/bulkdata/features.rkt` its table (8 rows, 7 done). By hand, over those
names, fhir-server's `http/bulk-export.rkt`: the guide's asynchronous pattern (kick-off 202 with
`Content-Location`, status 202 then the manifest, DELETE, files as `application/fhir+ndjson`) at
the system, Patient and Group levels, over the store; `_type`, `_since`, `_typeFilter`, `patient`
(POST) done, `_elements` and `includeAssociatedData` refused (with `Prefer: handling=lenient`, said
in the error file). A Patient export is FHIR's Patient compartment (`auth/compartment.rkt`).
`serve-ig … --bulk-export` (`make-ig-server #:bulk-export? #t`) imports the guide's statement.
With SMART, the types exported are those the token reads and searches whole (`auth/enforce.rkt`
`exports?`), and a job is its client's alone. Inferno's Bulk Data kit (`bulk_data_v200`, run as
the SMART runs were; fhir-examples `value-experiment/results/2026-12-16-bulk-data/`, the baseline
committed first): 12 pass, 15 fail, 21 skip before; 45 pass, 3 fail after, the three the reference
data's CVX display. Found on the way: the HTTP layer answered `202 OK`. `tests/bulk-export-test.rkt`.
Not done, named: `_elements`, `includeAssociatedData`, the manifest's `deleted`, jobs that outlive
the process, files split by size, a type read whole into memory before it is written.

## A guide's web site, built here (fhir-site; 2026-12-17/18; `docs/ig-publisher-plan.md`)
The owner: the IG Publisher is "very slow and requires a lot of heavy dependencies"; recreate its
site generation with "all of the same powerful features", JSON and FSH only. The plan has the
steps, each held to an official run of IPS 2.0.1 (fhir-examples `ig-site/`: `data-compare`,
`stubs-compare`, `fragments-compare`, `jekyll-compare`, `incremental-law`). In `fhir-site/`
(collection `fhir`, modules `fhir/site/…`):
- **The pipeline**: `project.rkt` (a project directory read: `open-project`, `project-data`,
  `project-stubs`, `project-units`) -> `data.rkt` (`_data/*.json`), `stubs.rkt` (page stubs),
  `fragments.rkt` (a resource's fragments by kind; `fragment-features.rkt` is the coverage table)
  -> `build.rkt` (`build-site`: Liquid and Markdown in Racket, what Jekyll does) ->
  `build-project.rkt` + `cli.rkt` (`raco fhir-site build <project> [-o out] [--jobs n]
  [--snapshots own|published] [--shell own|template] [--full] [--full-ig-zip]`).
- **Measured on IPS** (4 cores): the official tool 206–213 s; from nothing 11.8 s on four worker
  processes (23.4 s on one); nothing changed 0.3 s; after one edit 2 to 5 s. (Since the pass
  below: 7.3–7.9 s and 19.4 s.)
- **Incremental builds** rest on `reads.rkt`: whatever answers a fragment maker's question
  records a Read (`read!`); a memo must bring its reads to later askers (`tracked`,
  `kept/reads`); a resource looked up is handed out `observed` (a chaperone telling which
  elements are read). THE LAW (a site built again = the site built from nothing, file for file)
  is `tests/build-project-test.rkt` on a small guide and `incremental-law.rkt` on IPS. **When
  adding a fragment kind or a look-up: every way it reaches another resource, a file or a
  generated snapshot must record a Read, or the law breaks** (run the law, it finds it).
- **Lessons**: (1) the IG Publisher's run-wide tree-image table made a fragment's bytes depend on
  drawing order: builds use each row's own image, the comparison harness reproduces the table;
  (2) a file near the end of a core package's archive costs a second to reach: keep what is asked
  of it once a machine (`kept-of`); (3) the package store cached every throwaway archive for ever
  (2.9 GB): an archive under the temporary directory is read into memory; (4) the engine's own
  sources are part of the state's stamp, so editing fhir-site while an incremental build is being
  measured rebuilds everything — measure with the tree at rest; (5) after `project`'s or
  `report`'s struct changes, `raco make` fhir-examples' `ig-site/*.rkt` (`instantiate-linklet:
  mismatch` otherwise).
- **Not done** (the plan's step list): the fragment kinds still read from the official run, other
  resource types' narratives, the QA report, the products (package, zips), more guides; and the
  ImplementationGuide as the template is handed it still comes from an official run.

## The site's own shell; a pass on its speed and code (2026-12-18; `docs/ig-publisher-plan.md`, the section of that name)
The owner: can it "look better"; "Should I be including the official logos and names like hl7
international? I'm not affiliated with them"; then "another pass on improving the code quality,
efficiency, and aesthetics of how it is rendered".
- **Trademarks.** HL7's terms (build.fhir.org/license.html): the names may be used with the ®
  and HL7's notice, the logos not without permission, and a product name that holds "FHIR" needs
  HL7's written consent (the owner's decision: `agentfhir` is not published). The README's first
  line and last paragraph and the docs front page's "Trademarks" section carry the notice;
  nothing this toolkit writes shows a logo unless asked.
- **The shell** (`fhir-site/site/shell/`, `shell.rkt` `shell-files`): a page's frame is two
  includes (`fragment-pagebegin.html`, `fragment-pageend.html`); a build writes this toolkit's
  own into its page source, with `assets/fhir-site/site.css|site.js` beside each folder of pages.
  The guide's menu, stylesheet, language switcher and footer links are kept; Prism (468 KB) is
  loaded only by a page that has highlighted code. `raco fhir-site build --shell template` keeps
  the template's frame. Files under `site/shell/` are the engine's: an edit rebuilds everything.
- **Speed** (IPS, `--jobs 4`: 11.3–13.3 s -> 7.3–7.9 s; one process 23.4 -> 19.4 s; output
  byte-identical): the build's workers render the pages too (`build.rkt` `open-source`,
  `render-files`, `merge-reports`; `build-project.rkt` `site-worker`, `render-on`); what is read
  from a package's archive is kept once a machine (`kept.rkt`: `kept-of`, `kept-package-file` —
  the core's link targets, mapping spaces and search parameters were inflated out of the archive
  in every process and every worker, 1.8 s); a JSON view works out an element's definition link
  once (`json-html.rkt` Context `property-links`) and counts the XML size up to the limit.
- **Lessons.** (1) The sampling profiler's self times were wrong three times here (contract
  wrappers, an attribute sort, an escaper: each "fixed", none measurably faster, all reverted).
  What worked: time a KIND over the whole guide (`project-units … #:kinds`), then put a timer
  around each part of the slow kind; keep a digest of every fragment to prove a change changes
  nothing. (2) A first-use cost hides inside whichever kind asks first: the dictionary and the
  search-parameter tables looked slow and were the archive being inflated. (3) A count summed
  over workers is wrong when workers share what is counted (include files read from the official
  run): a Report carries the NAMES and merging unions them. (4) No test built with `#:jobs`
  until this pass: `tests/build-project-test.rkt` now holds a build with workers to one without.
  (5) A Python `s.replace(a, b)` with `a` empty rewrote a stylesheet into 5 MB: assert the
  anchor is there, once, before replacing.
- **Not done**: the page content is still the IG Publisher's HTML (a profile page is 798 KB of
  inline styles and tree images); search; dark mode; fragments written as bytes rather than
  strings. Tried and taken out: the parsed terminology cache kept once a machine (0.35 s a
  process to parse; its kept form, 5 MB of fasl, reads back in 0.2 to 0.3 s: nothing gained —
  a first trial on part of it had said 13 ms).

## A guide's site with no official run (2026-12-18; `docs/ig-publisher-plan.md`, "A build that needs no official run")
The owner, of the next steps: "Do this" — a site built from SUSHI's output alone. Made here now,
each held byte for byte to the official run's file before it replaced it: the guide's input
folders and the template (`inputs.rkt`, `templates.rkt`), the working ImplementationGuide
(`working-ig.rkt`), the resource lists, the table of contents, the cross-version analysis, the
global profiles, the IP statements and the dependency tables (`lists.rkt`, `toc.rkt`,
`guide-includes.rkt`, `dependency-table.rkt`), a resource's `.json`/`.escaped.json` includes and
the `R.json` a reader downloads (root and each language's folder).
- **A unit may write a file of the pages** (a fragment named `../<file>`, relative to
  `_includes`): `stale-page?` re-copies it when written, a gone one is deleted from the site too.
  The incremental law caught the first omission. Use this for any per-resource download.
- **The JSON writer has three styles** (`json-html.rkt`: 'html, 'compact, 'download): the
  download's arrays keep their items on their line, indented by the objects around them only.
- **A language copy** (`fragments.rkt` `in-language`): translations taken away (one into the
  language in the value's place), a narrative the publisher READ (the source's, any definition's:
  `read-narrative?`) written again by `xhtml.rkt` `rewritten-xhtml` (empty elements closed in
  their tag, attributes in Java HashMap order, the namespace after what the parser read before
  it), a narrative in another language dropped. One the publisher generated keeps its order.
- **An R5 type in an R4 guide** (`cross-version.rkt`, `publisher-types`): its JSON file and
  download are the version converter's Basic (cross-version extensions in R5's order); its JSON
  tab is NOT (the publisher draws its R5 form there).
- **Tree-line images** (`table.rkt` `current-named-backgrounds`, `fragments.rkt` `drawing`): a
  unit writes the `tbl_bck*.png` its tables named and the publication pack lacks, as page files
  (a unit's file content may be BYTES), per the text that named them (a language's text: its
  folder). Recorded where `background-name` runs, not by scanning the text (3.7 s of CPU).
- **Guide-level files beside the pages** are lists or guide includes named `../<file>`
  (`canonicals.json`, `url-literals.json`, `usage-stats.json`): written among the pages, copied
  again when made anew, deleted from the site when no longer made. A JSON file the publisher
  writes with its own writer is `java-json` (data.rkt); one it writes with Gson, `gson-json`
  (usage-stats.rkt, with Gson's HTML escapes).
- What a bare IPS build still lacks is listed in the plan: other types' narratives, server-made
  expansions, the spreadsheets (`.xlsx`), Schematron, the package downloads.
- Method: the publisher's in-memory model of R5 types is part R6 (`capabilities` gone, an R6
  `baseDefinition` added): an official file is evidence of the publisher, not of the
  specification — say such a difference, do not copy it.

## Narratives generated here (2026-12-18; `docs/ig-publisher-plan.md`, step 4)
The owner, of what the site generation still lacked: "I think I can do the remaining features even
if they are ambitious." The first: the narratives the IG Publisher writes into a resource that has
none. `fhir-site/site/narrative.rkt` ports, from the publisher's renderers (HAPI 7.0.10's
`ProfileDrivenRenderer`, `DataRenderer`, `ResourceRenderer`, and the participant and report
renderers), what technical mode does: the type's definition order, children grouped by name, a
choice by `x[x]`, extensions by url labelled by their definitions, a simple value as a line, a list
of complex values as a table (`canDoTable`), the rest as a blockquote; each datatype as
`DataRenderer` writes it; references by their target's summary and page; codes with displays and
links; identifiers by the naming system that holds their system. `narrated?` says which types it
draws (the profile-driven ones and the five ported); `fragments.rkt`'s `made-narrative` writes it
into a resource with no `text` whose type's definition is at hand, so the JSON, the download and
the `html` fragment carry it, read through the Site (each a read: the incremental law holds, with
an edit added that renames a referenced patient). Held, before it was wired, to the official run
over IPS: 38 of 39 narratives byte for byte, every status the same; the one left is a naming
system two loaded packages define, chosen by the publisher through a `HashSet` iterated in
identity-hash order (not reproducible; this build takes the package loaded last). Spec-driven: the
three extensions it reads joined the core-r4 target; the code systems of gender and name use are
found through the element's binding, not typed. A Bundle's entries get theirs too
(`with-entry-narratives`: the entry's `Type_id` anchor first, months as `uuuu-MM`, references to
entries followed to their anchor on the Bundle's page, the first of the guide's Bundles for a full
url): 98 of IPS's 99 the official ones; the language copies rewrite every narrative inside a
resource and drop an inner `xmlns` that repeats its parent's (xhtml.rkt `inner-namespace`). Not
yet: the types with renderers of their own that are not ported (a Consent is IPS's one case).

## The value set and code system lists (2026-12-18; `docs/ig-publisher-plan.md`, the section of that name)
The next of the remaining features. `fhir-site/site/terminology-lists.rkt` writes the publisher's
six lists (`valueset-list`, `valueset-ref-list`, `valueset-ref-all-list` and the three of code
systems), each as a fragment and as `../<name>.json` and `../<name>.csv`, among the guide includes
(`project-guide-includes`, through `fragments.rkt`'s `guide-terminology-lists`, which reads terms
from the site's definitions, then from the terminology server's kept answers). IPS: the guide's own
two lists byte for byte; the four reference lists every entry the same, their "uses" in the order
found (the publisher's is a `HashSet` of resources in identity-hash order); one cell named (R4's
Common Languages shown as not experimental by the publisher). Method: compare a list keyed by its
items first — two misreadings were found that way (a code system's uses are the VALUE SETS that
include it, not the profiles that bind those; a code system named `url|version` resolves only to
that version) — then the order; and check what a lookup returns for a versioned canonical (the
site's definitions answer the url whatever the version).

## The OpenAPI file and the CSV files (2026-12-18; `docs/ig-publisher-plan.md`, the sections of those names)
The next two of the remaining features, each byte for byte on IPS the first time it was built.
`fhir-site/site/openapi.rkt` writes a CapabilityStatement as `<id>.openapi.json` (HAPI's
OpenApiGenerator as Gson prints it); `profile-csv.rkt` writes each StructureDefinition's CSV, its
mappings CSV and `all-profiles.csv` (CSVWriter, generateMappingsCsv), whose fixed and pattern
values are XML from `json-html.rkt`'s `datatype-xml`. Both are kinds of fragments.rkt that make
files beside the site (`fragment-features.rkt` `not-fragments`); `all-profiles.csv` is a guide
include. Spec-driven: the licence's name is the core package's `spdx-license` code set's display,
the server statement's codes (rest mode, versioning, a search parameter's type) are core-r4 code
sets, and a mapping the guide suppresses is read by `ext:elementdefinition-suppress` (the tools
target). Adding code sets to the core target made datatype names in other packages' modules match
codes (`string`, `date`, `uri`, `number` of search-param-type; `server` of the rest mode; `xhtml`
of property-representation, since the narratives commit): each spec-driven test of the family was
run and its exceptions named — after adding a code set to a core target, run every package's
spec-driven test, not only the site's. Method: a fhir-site module edited and recompiled while the
incremental law ran made the law fail with a contract error from the wrong export (a stale
compiled dependent): the rule against editing during a law run is not about timings only.

## The guide's NPM package (2026-12-19; `docs/ig-publisher-plan.md`, "The package")
`fhir-site/site/package.rkt` writes `package.tgz` as HAPI's NPMPackageGenerator does (package.json,
the resources, `openapi/`, `other/spec.internals` and the publication request, `.index.json`,
`.index.db`), with `package.manifest.json` beside it. It is made at the END of a build from what
the build wrote (`project-package` in project.rkt, called by build-project after the pages): the
resources' JSON includes (their `{% raw %}` wrapper taken off), the OpenAPI files, the site's
html pages (spec.internals' targets) — so nothing is derived twice, and a build where nothing
changed skips it. Held to the official IPS package entry by entry: 118 of 124 the same bytes, the
indexes the same, spec.internals the same paths in the same order; the six others named
(`url` is the canonical, not the publisher's local folder; tool-version/tool-build name this
toolkit; three resources already named). Beside it `examples.json.zip` and `csvs.zip` (built
from the site's files: 42/44 and 67/71 entries the same, the others already named);
`full-ig.zip` only with `--full-ig-zip` (10 s more for IPS; removed by a build not asked for it;
the official run's own copy is not carried over); `definitions.json.zip` and the version and
language packages are not made, and the Schematron is out of scope (XML). fhir-site now depends on db-lib (the index), lazily required. Method: a value read from the written JSON lacks what the publisher held in memory for
a resource it writes as another type (an R5 ActorDefinition is a Basic: no url) — read such a
resource's url and version from its published form; and a JSON file the publisher writes with its
own writer ends in a newline, the SQLite schema text in CR LF.

## Rebuilding after an edit, faster (2026-12-19; `docs/ig-publisher-plan.md`, "Rebuilding after an edit, again")
An IPS example edit 5.8 -> 3.2 s, `--full-ig-zip` +10.2 -> +2.7 s; the law holds for all sixteen
edits. Workers start only for 400 units or more (`units-for-workers`); the guide's
`usage-stats.json` is made at the end from the downloads written (`project-usage-stats`);
generated snapshots are kept in `<out>/.fhir-site/snapshots/`, each named by the SHA-1 of what
generating it reads (`snapshot-name`), so no process needs to be told which are valid; archives
are deflated by the system's zlib (`fhir/site/zlib`, file/gzip where there is none).
- **When adding something kept between builds, name it by its inputs.** A file named by the hash
  of everything it is made of needs no validity bookkeeping and is safe across worker processes.
- **Never edit a file of a hard-linked copy in place.** `cp -al` shares inodes: `sed -i` replaces
  the file (safe), but a write that opens it (Python's `open(p,'w')`, a Racket
  `call-with-output-file #:exists 'truncate`) edits the original too. A timing script edited the
  official IPS run's resources this way and the package comparison fell from 118 to 109 identical
  entries until they were restored. Copy the file you edit (`cp --remove-destination`).

## The spreadsheets (2026-12-19; `docs/ig-publisher-plan.md`, "The spreadsheets")
`fhir-site/site/xlsx.rkt` writes a workbook as Apache POI writes one (parts, shared strings,
styles, frozen pane, autofilter, hidden rows and columns), with no Java; `spreadsheets.rkt` is
what the publisher's generators put in each (StructureDefinition, ValueSet, CodeSystem,
ConceptMap, `all-profiles.xlsx`, `observations-summary.xlsx`), and `excels.zip` holds them.
IPS: 70 of 70 workbooks the same cell for cell (fhir-examples `ig-site/xlsx-compare.rkt`). Column
widths are measured by Calibri's advance widths (`calibri-widths.rktd`, read from Carlito, which
is metric-compatible): the publisher's came from Java AWT's fallback font on its machine, so 728
of 1,676 widths are the same and the rest a median 6% wider. The owner: "No need to match the
publisher exactly". A datatype's cell text is the narrative renderer's (`narrative.rkt`
`display-value`, which now draws a ContactDetail too).

## A guide nobody built here before: Da Vinci CRD (2026-12-19; `docs/ig-publisher-plan.md`)
The owner: "Try rendering the da Vinci crd spec and show me some screenshots from it using my IG
publisher". CRD 2.2.1's FSH compiled by `raco fsh` (fsh's CLAUDE.md, the section of that name:
predefined resources, `url only uri`, primitive `_` extensions, the ImplementationGuide with pages
and groups) and built by `raco fhir-site build`: 1,384 pages, about 10 s from nothing on four jobs (130 s
when first measured: the next section but one).
What it found in fhir-site, each in `tests/build-project-test.rkt`:
- **The guide's own extensions have snapshots in the definitions** (project.rkt `drawn-definition`):
  a profile's tables read an extension the guide defines, which had only its differential, and 10
  of CRD's profiles crashed (`car` of an empty `snapshot.element`).
- **The guide's predefined JSON resources** (`predefined-files`) are part of the project, the FSH's
  own resource winning a type and id both state.
- **A page keyword this build does not make** (`{% fragment … %}`) is shown in place as
  `<pre class="not-made">` (inputs.rkt `page-keywords`): left as Liquid it failed the page, and
  CRD's cards and deviations pages were empty.
Not made yet, seen on CRD: the publisher's requirement markup (`§id^actor§`), `{% fragment %}`,
the publish box, the XML/TTL tabs.

## No XML or Turtle tabs (2026-12-19)
The owner: "Remove the xml and turtle tabs since no one uses". A build writes no XML or Turtle
view of a resource, but the template's pages linked them (tabs and a "next" link to pages that
were never made). `template.rkt` `info-json` sets `excludexml` and `excludettl` to "y" whatever
the guide's parameters say, so the template shows neither tab; a page names the JSON view alone
(`build-project.rkt`: formats `'("json")`; `pages.rkt`'s default too). fhir-examples'
`fragments-compare.rkt` still passes all three formats to compare with an official run.

## A dependency's archive read once a machine; the IG Publisher on the same machine (2026-12-19)
The owner asked for the official IG Publisher run on CRD and the slow parts of a CRD build fixed
(`docs/ig-publisher-plan.md`, the section of that name). On one 4-core machine: IPS 217.5 s
official against 14.1–16.7 s here (`--jobs 4`, from nothing); CRD 210.4 s (262.4 s the first time)
against 9.5–10.2 s, 17.8 s in one process. What made CRD look slow (130 s) was not the guide-wide
includes the profile blamed but how a dependency was read when the IG Publisher had not installed
it in `~/.fhir/packages`: every file asked of the package's archive was a pass over it, in every
process (VSAC's: 6–7 s a pass). fhir-site's project.rkt reads the files a site needs of an
archive in one pass and keeps them once a machine (`archive-files`); 137 s -> 18.6 s, the same
site. Lessons: (1) a build's time depends on what OTHER tools have installed on the machine:
measure with and without `~/.fhir/packages` (a HOME whose `.fhir/packages` links only some of the
real ones; PLTADDONDIR and FHIR_CACHE_DIR set to the real ones); (2) Racket's `untar` misreads the
header after an entry the handler leaves unread whose size is a whole number of blocks: read every
entry through, or let `#:filter` skip it; (3) the earlier IPS records were a faster machine: run the
old code (a `git archive` of the module folder first on PLTCOLLECTS) before calling a change slower.

## A session over MCP: the tool `eval` (2026-12-28)
The owner: "I also want to add this eval capability over mcp to my FHIR racket library. I think it can
be valuable there too" (after the same tool in their openEHR repository). One more way into the
workspace, beside the nine verbs: Racket evaluated in a session whose names, words and data stay.
- **`fhir-mcp/mcp/session.rkt`** is the vocabulary, over the hub's own procedures (what is kept is
  staged and committed, so it is validated and leaves its Provenance): `resource resources fhirpath
  cql sql vcl view run explain history describe operation check enforce! keep! write! pick help`.
  Answers are VALUES: a resource its jsexpr, a table a list of rows (the columns' order is kept
  beside a row, `orders`). **A guide's profiles are words** (`use`, over fhir/ig/guide; the core
  types when a form first has a capitalised name): `(us-core-patient (name …))` is a valid resource
  or an error; `use` puts the guide's package in the hub's context (`add-package!`), and `(use ".")`
  makes words of the workspace's own profiles, with or without a sushi-config.yaml.
- **`fhir-mcp/mcp/eval.rkt`**: `evaluate` (forms one by one, output captured, the first failure ends
  them and says how many did not run, 120 s a call, 12,000 characters an answer), the tool, and
  `interact` (`raco fhir-mcp repl`, piped too). **Not a sandbox**: it runs any code with the
  process's permissions, so it is offered only when named (`--eval`, `--verbs eval`, `init --eval`) and
  annotated destructive and open-world. The nine verbs and their byte ceiling are unchanged; `eval`
  alone is about 3.1 KB of definition against 12.3.
- `learn/session.md` (`learn://session`, `raco fhir guide session`) is a whole clinic in the session's
  words; `tests/eval-test.rkt` runs every block of it, and the description's example as written.
- **Two fresh agents** were given a clinic's task with nothing but the tool: the first took 72 calls
  (17 failures it did not want, and a 64 % HbA1c stored because a profile written is not a rule
  until it is enforced and nothing said so); after the fixes the second took 18 for a task of the
  same size (another clinic; 4 unwanted failures in 29 with its probing). Not a controlled
  comparison (the next item is). What the second named is fixed
  since (columns in SELECT order, `check` taking all `keep!` takes, a reference to nobody said, wrong
  arguments answered with the usage line, `help` searching the text) and has not been tried again.
- **Against the nine verbs** (`fhir-mcp/bench/eval-compare/`: PROTOCOL.md committed before the runs,
  RESULTS.md): 40 sessions of one model, five tasks written by `eval`'s author, truth by construction. Both arms 20
  of 20 right (the ceiling: no claim about correctness); `eval` 0.62 of the input tokens (0.55 to 0.69)
  and 0.65 of the dollars, but 1.39 times the seconds and more failed calls (0.8 a session against 0.3).
  Largest for writing (a third of the tokens), a sixth for a question or two. The pilot found that a server offering `eval`
  alone still told its client about the nine tools (`session-instructions`, mcp/server.rkt).
- **Found on the way**: the standalone `fhir-mcp` executable could not open a store — `build-tools.sh`
  did not list the store's modules for it, and `data: fhir.db` read as no data, with a warning only
  `check` shows. Listed now (as fhir-api's were), and `tools-smoke-test.sh` keeps a resource and
  finds it. A session's first answer says such warnings.
- Not done, named: deleting; `enforce!` of a published guide's profile by its word; a shorter way to
  write a Quantity or a coding in a form.

## UCUM its own language (2026-12-30)
The owner: "split out ucum from fhirpath into its own repo and language. fhirpath should build on the
ucum language". `oloveluck/ucum` (collection `ucum`, history kept) sits between `fhir` and `fhirpath`;
its CLAUDE.md has the parts and the comparison with the old engine. In the family:
- fhirpath's quantities, cql, fhir-validation and fhir-tx require `ucum` themselves and name it in
  their `deps`. `fhirpath/ucum` stays as a re-export: rules written by the build's agents require it.
- UCUM's functional tests are `raco ucum --tck` (573/573); `raco fhirpath --ucum-tck` is gone.
- The language server serves `.ucum`; `build-tools.sh` builds a fourteenth tool. No workspace support
  (a unit defines no resource), so no `learn://ucum`: `guide.md` is in the repository.
- **Every repository's docs workflow lists `ucum`**: the packages are on no catalogue, so a new package
  at the bottom of the family has to be named wherever anything above it is installed.
- What changed for the languages: a unit in round brackets (`mg/(kg.d)`) compares and converts, where it
  was valid and compared to nothing; a text that is no unit (`g/12h`) no longer converts, wrongly.

## The tools as a download; docs a person reads first (2026-12-30)
The owner: "Can I have it install as a binary? I want to make this better for users", and "the
measurements and docs are sloppy and need to be improved to be more concise and user readable".
- **`install.sh`** (root) is the install the README leads with: the newest release's archive for the
  system, held to the release's `SHA256SUMS`, unpacked in `~/.local/share/fhir-tools`, a launcher a
  tool in `~/.local/bin` (marked: a file of that name it did not write is left alone).
  `racket release/test-install.rkt <archive>` runs it in a scratch home, on every system in the `wheels`
  workflow; `fhir/tests/workflow-test.rkt` holds its archive names to the workflow's. A release is
  made by the workflow when the version on `main` has no tag (`release/RELEASING.md`).
- **`fhir-site` is a standalone tool too** (fifteen, with `ucum`). It builds with one process there: `fhir/parallel`
  has no `racket` to start workers on.
- **A standalone tool names itself** (`fhir/standalone-names`, required first by build-tools.sh's
  launchers): `raco fsh` is `fsh` in what it writes on standard error, in `--help` and in `fhir guide`.
  Standard output that is an answer is never touched.
- **Documents write the command as a download has it** (`fhir-validate x.json`); `raco` stays only
  where Racket is needed (`build`, a declared server, the generators and suites). The language
  repositories' pages still write `raco fsh`.
- **Measurements are one page** (`docs/measurements.scrbl`, published at `/measurements/`): tables, the
  first count beside today's, what was lost as plainly as what was won. A new finding goes
  there as a row. Since 2026-12-31 the README and the front page hold none of it (next section).
- A session with no Racket: `nix-build <nixos-unstable nixexprs> -A racket` from cache.nixos.org has
  9.3; brag and br-parser-tools are on gitlab.com/mbutterick. Neovim and Emacs come the same way, for
  `fhir-lsp/tests/editors-test.rkt`.

## The pitch, and a guide's site from an empty folder (2026-12-31)
The owner: "talk less about comparison to other tools and have a more concise and clear pitch", "it
isn't clear how the IG publisher code can be used", and "I dont really want to advertise the
performance differences since performance is very dependent on the environment".
- **The pitch** (README, front page): FHIR is a collection of languages; fast, complete, flexible, built
  for agents. Speed is said as a characteristic (native binaries, fast compared to other open-source FHIR
  tools), never as a table of times or a ratio, in any page for users; `docs/measurements.scrbl` holds
  right answers and says how to time one's own case. "Why Racket?" is language-oriented programming:
  the languages in one program, code as data.
- **The front page's "Build a guide's web site" is run as written** from an empty folder, by the tools as
  installed. Walking it found three things that stopped a first user, fixed in fhir-site: `#current` (what
  most guides' `ig.ini` names) was asked of the registry, which holds releases only
  (`templates.rkt`: the newest release; offline, the newest fetched before); no `ig.ini` was an error
  (`default-template`, the HL7 templates' own base); and a guide compiled by `fsh` had no menu, which
  SUSHI writes (`menu.rkt`, from sushi-config.yaml).
- **The thesis, in the owner's words**: "with llms, dsls are more valuable than ever. a set of languages
  constrained to solve problems of health data interoperability". It is the opening line
  of the README and front page, not a section: "Why languages, and why now?" was written and the owner had
  it taken out ("isn't a useful section", "shorten it"). Never "more accurate" (the experiments do not
  show it). The front page's "One clinic, seven languages" is one job across the languages, each
  command run as shown.

## The docs walked with the download (2027-01-01)
The owner: "Continue simplified docs improvements and making sure that everything is seamless and not
sloppy". Every manual, README and guide was read as a first-time user reads it: the released tools in
an empty home, no Racket, each command run in page order. About one in eight did not do what the page
showed. To do it again: `HOME=<empty> sh install.sh`, a PATH of that `~/.local/bin` and `/usr/bin:/bin`.
- **`fhir-mcp/tests/front-page-test.rkt`** runs the front page's and the README's examples and holds
  the output to the page. Change an example there and it tells you what to print.
- **One stylesheet**, `docs/manual.css`, copied to every repository's `scribblings/manual.css`: it hides
  Racket's version (it read as the tool's), the "package: x" links (to a catalogue these packages are
  not in) and, beside a sidebar, the page's second table of contents.
- **A standalone tool never says `raco`**, and never offers what it cannot do without saying so:
  write a message in one piece (`(format …)` then `write-string`), since `fhir/standalone-names`
  reads each write on its own; a command whose module is not in a build goes through
  `run-from-source` (fhir/subcommands), which says it needs the source install. The Racket and
  capability guides keep their `raco`.
- **UCUM has a guide like the others** (`fhir guide ucum`, `ucum/guide`): a language with a guide and no
  workspace support is in `guided-languages` (fhir/lang/workspace).
- Changed in the tools because a page could not be written plainly otherwise: `cql --data` says a
  definition that does not translate at its line and exits 1 (it exited 0); `fsh check` reports a
  mistake in `sushi-config.yaml` (what the file leaves out is none); a map in an FSH project is a file
  of its own name; Python's `packages=[…]` takes a path as the caller wrote it and refuses one that is
  not there; `same millisecond as` is null when one side has no milliseconds; a temporary
  `serve-ig` store is removed when the server stops.

### What that walk had left (2027-01-01)
Each was a known gap; each has a test doing it.
- **A Bundle entry's conditions are kept** (fhir-server `store/bundle.rkt`, `tests/bundle-conditions-test.rkt`):
  `ifNoneExist` (a Settled: found, same-as an earlier entry, refused) and `ifMatch`. Neither was read, so a
  Bundle sent twice stored its patients twice. An entry whose search finds the resource is answered 200,
  writes nothing, and is no event for audit or subscriptions. Left, named: PUT and DELETE by a search, and a
  reference written as a search (`Practitioner?identifier=…`, as Synthea writes them) is stored as written.
- **`$transform` takes content in a logical model's shape** (fml `operations.rkt`: the map's `uses` are
  resolved before the content is read; `capability/runtime.rkt` `unread-resources`: an input of an
  unregistered type was "required" though given). `tests/transform-logical-test.rkt` packs its guide in
  another process: compiling it in the same one registers the model and hides the defect.
- **The downloaded `fhir-mcp` has a warm process too**: it starts itself (`mcp-main.rkt`
  `warm-process-command`). `fhir/standalone-names` `standalone?` says whether a process is a download;
  `as-run` writes a text's commands as they are run there.
- **`fhir-server build` runs from the download**, Racket rules included; the docs asked for the source
  install. `tools-smoke-test.sh` builds a guide with one English rule.
- **A map packed in an R4 guide is R4** (fsh `pack.rkt` `r4-map`; fhir-examples' `tests/r4-map-test.rkt`).
- A count is written with `counted` (fhir/subcommands), never `file(s)`.
