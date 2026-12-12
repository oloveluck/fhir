# A Core IR for the FHIR languages, and back ends behind it

Status: plan, written 2026-12-10. Phases 0 and 1 are built (2026-12-10): `fhir/ir/*` in the
foundation and FHIRPath through it (fhirpath's `ir.rkt`, `ir/*`; `FHIRPATH_EVALUATOR=ir-tree|ir-closure`);
every gate of section 6 holds (fhirpath's CLAUDE.md, "FHIRPath through the Core IR", has the numbers).
Built with the research survey's rules, which change this plan in four places: a node's source
position is its last field (`loc`), not a `(src …)` wrapper; the IR is a level (`core`) with a
verifier, and lexical addresses are a pass (`fhir/ir/address`); catalogue entries carry traits
(propagation, cardinality, causes of raising, order, monoids); a Compiled pushes its results to a
sink and keeps its run procedure in a box. Phase 1b (2026-12-10) made the lowering correct and safe
before any optimizer trusts it: the traits tested as properties of the implementations (every claim
found wrong narrowed), the truth rule explicit in the IR and verified, a verifier that checks
literal operands, a back end's implementations and every step against the type it names (a
`step-field` names its type: IR version 2), the erasure law, the types a lowering claims held to
what reaches each step, generated expressions on every arm, totality of lowering and a mutation
analysis (fhirpath's CLAUDE.md, "The lowering made correct and
safe"). Phase 2 is built (2026-12-10): effect inference per expression (`fhir/ir/effects`), passes as
data verified after each (`fhir/ir/passes`), the each kinds `any` and `find` (IR version 3), and
FHIRPath's passes types, fold, scopes and fuse (fhirpath's CLAUDE.md, "Optimization passes over the
IR"; its EXPERIMENTS.md has the measurements). Since the same day ir-closure with those passes is
FHIRPath's default evaluator. Phase 3 is built (2026-12-10; the DEFAULT since 2026-12-12 once a
process's views have been asked of 1,000 resources, `SQL_ON_FHIR_ENGINE=engine` names the engine): a view's plan lowered to a `row-program` (IR version 4), two back ends,
one row pass (sql-on-fhir's CLAUDE.md, "Views through the Core IR"; its EXPERIMENTS.md). Phase 4 is
built (2026-12-11; the DEFAULT since 2026-12-12 once a map's runs have visited 1,000 rules,
`FML_ENGINE=engine` names the engine): maps lowered to a map-program (fhir/ir/map), targets built
by mutation (fml's CLAUDE.md, "The mapping language through the Core IR"). Phases 5 to 8 are built
too (2026-12-10/11): validation steps 1 and 2 (the DEFAULT route since 2026-12-11;
`FHIR_VALIDATE_ENGINE=walker` names the walker), CQL (the DEFAULT
evaluator since 2026-12-11; `CQL_ELM_EVALUATOR=compiled|tree` names the others), value-set membership
(opt-in, `FHIR_TX_MEMBERSHIP=ir`) and a native back end for FHIRPath alone (`ir-chez`: since
2026-12-11 the closures' unboxed forms written as code, 1.1 to 1.4x on loops over hundreds of items
and nothing elsewhere; an opt-in tier, `FHIRPATH_TIER=n`); each phase's status is under its heading
in section 6. Since later on 2026-12-11 FHIRPath, CQL and validation each run their reference
walker first and take the IR's route once the work done says its preparation will be earned back
(`docs/ir-optimization-plan.md` section 7, "Preparing only what earns it").
The IR is also a language of its own (`#lang fhir/ir <dialect>`, section 3.6), and compiling into it
was made cheaper (2026-12-11, "What compiling into the IR costs"). What to optimize next, and in what order: `docs/ir-optimization-plan.md`.

The owner: the languages should compile, not only be interpreted, and "this is the backend. This
means later I can swap out the compiler backend." This document is the plan for the boundary that
makes that true: one intermediate representation (IR) that every FHIR language lowers into, and a
back-end interface behind it, so a Chez code generator, a Rust bytecode VM, C, LLVM or Cranelift
can each be added or swapped without touching a language.

## 1. Where things stand

Each language already has an executable form of its own, and two of them already have two
evaluators held equal by test:

| Language | Executable form today | Evaluators |
|---|---|---|
| FHIRPath | `fhirpath/parser/ast.rkt`: 11 prefab nodes and literal tags; 124 functions in a registry (`def!`, `struct fn (proc lazy? min max)`) | `walk` (tree, the reference) and `compile-fp` (closures); `tests/evaluator-test.rkt` holds them equal over 17,727 outcomes |
| CQL | ELM (`cql/elm/ast.rkt`, prefab nodes; n-ary/unary ops by name); ~100 operators in a registry (`def-op!`) | `eval-elm` (tree) and `compile-elm` (closures); `tests/evaluator-test.rkt` over 6,206 results |
| SQL on FHIR views | `view.rkt`'s compiled plan: View, Sel, Iteration (each / repeat), Col, Expr (FHIRPath) | one interpreter over the plan |
| FML | the StructureMap AST, run by `transform.rkt` (target slots, rule scopes, FHIRPath readings) | one interpreter |
| Profiles | snapshot ElementDefinitions as JSON, walked by `validate.rkt` (cardinality, fixed/pattern, bindings, slices, invariants as FHIRPath) | one walker |
| VCL | a ValueSet compose; membership through the terminology service | — |
| FSH | compiles to StructureDefinitions, ValueSets, instances: DATA, not programs | — |

Three facts shape the plan:
- **FHIRPath is under everything that runs.** Views' columns and filters, invariants, FML's
  conditions and values, search parameters: all FHIRPath. CQL is a superset of its expressions.
- **The catalogues are already data.** FHIRPath's functions and CQL's operators are registries
  keyed by name. That is what lets a back end be swapped: each maps the same operation names to
  its own implementation.
- **Two evaluators held equal is already the method.** The plan generalises it to N back ends.

## 2. What the IR is for, and what it is not

The IR is the form of a FHIR program **to be run**: an expression, a view, a validator, a map, a
CQL library. It is what a back end compiles.

Not in the IR (they stay front-end work, in Racket):
- parsing, checking, diagnostics, the language server;
- FSH compiling to profiles, CQL translating to ELM, snapshot generation, terminology expansion:
  their outputs are data, and the IR program is made FROM that data (a validator from a
  snapshot, a membership test from an expansion);
- the store, search and SQL over SQLite.

## 3. The IR, as data

One IR for all languages, in the codebase's style (prefab structs, a data definition first).

### 3.1 Values and types

The IR is typed where the front end knows the type, and says `Any` where it does not.

A Type is one of:
- `(fhir-type Release Symbol)`: a FHIR type of one release (`R4 Observation`, `R5 Quantity`);
- `(system-type Symbol)`: `Boolean`, `Integer`, `Long`, `Decimal`, `String`, `Date`, `DateTime`,
  `Time`, `Quantity`, `Code`, `Concept`, `Ratio`;
- `(coll Type)`: FHIRPath's collection (empty is a value, never null);
- `(opt Type)`: CQL's single value that may be null;
- `(list Type)`, `(interval Type)`, `(tuple ((Symbol . Type) …))`: CQL's structured values;
- `(choice (Type …))`;
- `Any`.

FHIRPath's "everything is a collection" and CQL's "one value or null" are both stated, not
blended: `coll` and `opt` are different types, and moving between them is an explicit operation
(`singleton`, `as-coll`, CQL's `SingletonFrom`/`ToList`), each in the catalogue with its rule
(an error on several items, or empty for null).

### 3.2 Expressions

An Expr is one of:

| Form | Meaning | From |
|---|---|---|
| `(lit Literal Type)` | a literal; a decimal keeps its lexeme, a quantity its unit, a temporal its precision | every language |
| `(var Symbol)` | a bound name: `$this`, `$index`, `$total`, a query alias, a `let`, an FML variable, a CQL operand | every language |
| `(ext Symbol)` | an external: `%resource`, `%context`, `%rowIndex`, a view constant, a CQL parameter | every language |
| `(let ((Symbol Expr) …) Expr)` | bindings | CQL `let`, FHIRPath `defineVariable`, FML |
| `(nav Expr Step)` | one navigation step | FHIRPath paths, ELM `Property` |
| `(call OpId (Expr …))` | an operation of the catalogue, eager | functions, operators |
| `(lazy-call OpId (Expr …))` | an operation that decides which arguments to evaluate | `and`, `or`, `implies`, `iif`, `coalesce` |
| `(if Expr Expr Expr)` | a conditional | FHIRPath `iif`, CQL `if`/`case` |
| `(each Kind Expr Symbol Expr)` | a loop with a bound item: Kind is `map`, `filter`, `all`, `exists`, `repeat`, `repeat-all` | `select`, `where`, `all`, `exists`, `repeat` |
| `(sort Expr ((Expr . Dir) …))` | sorting by keys | FHIRPath `sort`, CQL `sort by` |
| `(aggregate Expr Symbol Expr Expr)` | a fold with an accumulator | FHIRPath `aggregate`, CQL aggregate clause |
| `(query Sources Lets Where Return Sort)` | CQL's query, several sources as nested `each` | CQL queries |
| `(retrieve DataType CodePath Codes Profile)` | a patient's records of a type, filtered by code | CQL `[Observation: "VS"]` |
| `(new Type ((Symbol . Expr) …))` | building a value | FHIRPath selectors, CQL `Tuple`/instances |
| `(src Srcloc Expr)` | a source position around a node | every language |

A Step is one of: `(field Key Many?)` (an element known to the type, its JSON key);
`(choice (Key …))` (a choice element's member keys, narrowed when a type test follows);
`(dyn Symbol)` (a name the type does not settle: resolved at run time, as today's navigator does);
`(children)`, `(descendants)`.

There are no first-class functions. Every loop body is a form with a bound name, known when
compiling. FHIRPath, CQL and FML need nothing more, and it is what lets a native back end
allocate only into an arena reset after each resource, with no garbage collector.

### 3.3 Programs: the structural forms

A Program is one of:

| Form | What it does | From |
|---|---|---|
| `(expr-program Params Type Expr)` | evaluate one expression | a FHIRPath expression, a search parameter, an invariant |
| `(row-program Type Wheres Rows)` | turn each resource into rows | a ViewDefinition |
| `(check-program Type Checks)` | report issues about one resource | a profile's validator |
| `(map-program Groups)` | build target resources from a source | a StructureMap |
| `(library-program Defs Functions Params)` | named definitions, evaluated per subject | a CQL library |
| `(membership-program Table)` | is a code in this value set | an expanded value set (VCL or any) |

Rows (views) is one of: `(columns ((Symbol Expr Collection?) …))`, `(for Iteration Rows)`,
`(product (Rows …))`, `(union (Rows …))`, with Iteration `(each Expr OrNull?)` or
`(repeat (Expr …))`.

Checks (profiles) is one of: `(at Path Checks)`, `(card Min Max)`, `(fixed Value)`,
`(pattern Value)`, `(binding Strength ValueSet)`, `(slices Discriminators (Slice …) Rules)`,
`(invariant Key Severity Expr Human)`, `(type-is (Type …))`, `(call OpId …)` for what is
better left to the runtime (a slice's three-valued membership, a code against its code system).
Every check reports an Issue with the definition path and the instance location, as today.

Groups (maps) is one of: a rule with its sources (each an `each` with `where`/`check`), its
targets (`(set TargetPath Expr)`, `(create Type)`, `(append …)`), dependent group calls.

### 3.4 The catalogue

`fhir/ir/catalogue` is DATA: one entry per operation.

| Field | Example |
|---|---|
| id | `fp.where`, `fp.substring`, `cql.Add`, `cql.IncludedIn`, `rt.member-of` |
| arity, laziness | `(2 . 3)`, lazy or eager |
| signature | argument and result Types; several rows when overloaded |
| effects | `pure`, `clock` (now, today), `data` (resolve, retrieve), `terminology`, `trace`, `may-raise` |
| semantics | a link to the specification's section, and the test suite that pins it |
| owner | the package whose implementation is the reference (`fhirpath`, `cql`) |

Implementations are registered by back ends against ids, as operations register against
`fhir/operation` today: the reference back end registers fhirpath's and cql's own functions.
A back end that lacks an id says so (`supports?`), and a program that uses one runs on the
reference back end instead.

Effects decide what passes may do: nothing marked `clock`, `data` or `terminology` is computed
ahead (the rule the closure compilers already keep: compiling never reads the clock, the data or
the parameters, and never raises).

### 3.5 Errors and positions

- An operation that fails raises a FHIRPath or CQL execution error with its own wording, as
  today; when it raises is part of its meaning (an untaken branch raises nothing).
- `(src …)` nodes carry the DSL source position (file, line, column, span), so every back end can
  say where an error is in the `.cql`, `.sof`, `.fsh` or FHIRPath text, and a native back end can
  emit it as debug information.

### 3.6 Serialised form

Prefab structs, so an IR program is literal data: it can be kept in a compiled module (as
`#lang cql` keeps ELM today), written with `racket/fasl`, or written as JSON for back ends
outside Racket. Versioned (`ir-version`), and tagged with the FHIR release. A printer
(`raco fhir ir <file|expression>`) shows it.

**As built (2026-12-11): the IR is a language of its own, `#lang fhir/ir <dialect>`**
(`fhir/ir/guide.md`). `fhir/ir/print`'s `ir->text` writes a program's COMPLETE text (every field: a
step's type, a literal's lexeme and type, positions, the version and the release; `(#:datum V)` for
what has no form), and `fhir/ir/read` reads it back — the law `read(print p) = p` and
`print(read t) = t`, held over FHIRPath's corpus (58,296 programs: 9,716 ASTs, five types, through
the passes), SQL on FHIR's views (1,088 row-programs: the suite, the IG, LANGUAGE.md, generated),
the mapping language's maps (357 map-programs: the corpus and generated) and, measured once, CQL's
libraries (189 library-programs, 5,640 definitions and functions; 2,143 suite expressions): none
broke it, none needed the escape. The reader keeps a place for every node by the verifier's own
paths, so a `#lang fhir/ir` file is read and verified when it is BUILT and its first problem is a
build error at its line and column; the built module holds the unit as a literal and loads no
reader, verifier or lowering; `racket file.ir input.json [--backend b]` runs it. Dialects
(`fhir/ir/lang/dialect`, found by name): `fhirpath`, `sof`, `fml` (verified only). FHIRPath's pass
tests are written as IR text (`fhirpath/tests/ir-passes/*.ir-test`). The brief printer (`ir->string`)
is unchanged. The `raco fhir ir` command named above was not built.

## 4. The back-end interface

```racket
;; A Backend is (backend name supports? compile)
;;   name      : Symbol                     'tree | 'closure | 'chez | 'rust-vm | …
;;   supports? : Program -> Boolean          every OpId it uses is implemented here
;;   compile   : Program -> Compiled
;; A Compiled is (compiled run bytes)
;;   run   : Input -> Output                 resource(s) or data in; values, rows, issues out
;;   bytes : (or/c #f Bytes)                 a portable form, for back ends that have one
```

- `current-backend` is a parameter, and `FHIR_BACKEND=tree|closure|chez|…` sets it for a process,
  as `CQL_ELM_EVALUATOR` and `FHIRPATH_EVALUATOR` do today.
- Every route calls through it: `#lang` modules, the workspace and MCP, `fhir-api` and Python's
  `FhirContext`, the server's search indexing and validation.
- A `check` mode runs a program on two back ends and compares, for tests and for users who
  suspect an answer.

## 5. Where the code lives

- **`fhir/ir/*` in the foundation** (`fhir` package): the IR's data definition, its checker
  (well-formed, typed where typed), printer, serialiser, the catalogue's entries, and the
  back-end interface and registry. It depends on nothing of the languages.
- **The languages lower into it, in their own repositories**: `fhirpath/ir` (AST to Expr),
  `sql-on-fhir/ir` (view plan to row-program), `fml/ir`, `cql/ir` (ELM to library-program), the
  validator's `conformance/ir` (snapshot to check-program), `vcl` (expansion to
  membership-program).
- **The reference back ends** (tree and closures over the IR) start in `fhirpath`, which owns the
  runtime algebra (decimals, dates, UCUM, equality); CQL's operators register from `cql`.
- **New back ends are packages of their own**: `fhir-chez` (code generation through Chez),
  later `fhir-native` (the Rust VM, its bindings).

The package map's dependency order is kept: the foundation knows the IR, the languages know the
foundation, back ends know the catalogue.

## 6. Phases

Each phase ends at a gate; a phase is done when its gate holds, not before. Every gate includes
the phase's existing suites unchanged (floors only rise) and the differential harness with zero
differences between the new path and the old one.

### Phase 0: the IR in the foundation (small)

The data definition, checker, printer, serialiser, the catalogue format, the back-end interface
and registry, the differential harness (generalised from fhirpath's and cql's evaluator tests:
a program, inputs, every registered back end, every answer compared).
**Gate:** the module tests; the harness runs the existing FHIRPath tree walker and closure
compiler as two "back ends" through an adapter and reproduces the 17,727 outcomes, 0 differ.

### Phase 1: FHIRPath through the IR (the keystone)

- Lower the AST to Expr (`fhirpath/ir`): paths to `nav` steps with choice members resolved where
  the static pass (`analyze.rkt`) knows the type, functions to `call`/`each`, `|` operands
  rewritten as today (`union-branch`), literals read once.
- All 124 functions and the operators in the catalogue, each with its signature and effects.
- Two IR back ends: an IR tree walker (the new reference) and an IR closure compiler.
- `FHIRPATH_EVALUATOR` gains `ir-tree` and `ir-closure`; the old evaluators stay until the gate.
**Gate:** HL7's suites (R5 1044/1044, R4 932/934, UCUM 573/573); the evaluator harness's
17,727 outcomes with the IR back ends as two more arms, 0 differ; the search-parameter static
check (26 refused of 1,980) unchanged; the FHIRPath-vs-HL7 comparisons' floors; the bench
(`tests/bench.rkt`) no slower than the closure compiler by more than 5%.

### Phase 2: passes over the IR

Each pass is a function IR -> IR with a differential test (the program with and without it):
- type annotation from the static pass;
- choice resolution;
- the Need analysis (`fhirpath/needs`) as a pass: the keys a program reads, so a back end can
  skip the rest of a resource;
- constant folding of pure operations;
- dead branches (a type test that cannot hold for the known type).
**Gate:** every phase-1 gate with each pass on and off.

**Status (2026-12-10): built.** The type annotation is `fhirpath/ir/types` (the lowering's own rules
read from the IR, every typed node held to its items); choice resolution was already the lowering's;
constant folding (closed nodes with no effect, computed by the reference back end unless that
raises) and dead type tests are the passes `fold` and `types`; added: effect inference
(`fhir/ir/effects`, the foundation), `scopes` (scopes that bind nothing removed) and `fuse` (a filter
fused with exists/empty/first/[0], stopped at its absorbing element where the body is pure: the each
kinds `any` and `find`). Not built, with the measurement: hoisting loop invariants (no pure
invariant in any benchmark program: each reads an external that may raise) and the Need analysis as
an IR pass. Every gate holds with each pass on and off: the evaluator harness's arms (every pass,
each pass alone), the rules checked exhaustively, 120,000 generated expressions, the HL7 suites
under every arm, the dependents' suites under ir-closure with the passes.

**What compiling into the IR costs (2026-12-11).** Measured before changing anything, over the
1,702 distinct (expression, root type) pairs of FHIRPath's bench (search parameters, constraints,
HL7's suite, the multi-base search expressions), CPU time outside collection: a new expression cost
about 86 µs to lower, pass and verify, and 55 µs of that was the verifier — it ran eight times (after
the lowering and after each of the seven passes), though most passes change nothing (the types pass
leaves 941 of the 1,702 programs as they were, hoist 1,670), and every pass rebuilt the whole tree and
re-addressed it even then. A view's compile (sql-on-fhir, the shared suite's 137 views on fresh
nodes) told the same: 36 of its ~58 µs were verification. Three changes in the foundation, one rule:
- **A node none of whose parts changed is handed back as itself** (`fhir/ir/passes` `map-children`,
  `fhir/ir/address` `address-expr` and `address-program`): a pass that rewrites nothing returns its
  input node for node (FHIRPath's `with-body`, ir/rewrite.rkt, skips the re-addressing then).
- **`run-passes` verifies each program a pass makes once**: an output `equal?` to the last program
  verified is not verified again (`equal?` stops at the first shared node, so the test is cheap), and
  `#:verified? #t` says the caller verified the input. A pass that breaks the program is still
  refused and named.
- **The verifier's `#:step-check` contract is flat** (`procedure-arity-includes/c`): contracted as
  a function, every step check went through a wrapper, 40% of a verification (10.0 -> 7.6 µs).
After: a new FHIRPath expression 50–53 µs (lowering 5, verification ~16, the passes ~25 — the fold
pass most, on the suite's constant expressions, which it computes: 2.5 µs on search and constraint
expressions), a view 36.5 µs (51.1), a closure compiled from the program 2 µs. Tried and taken out:
remembering `closed?` per node in the fold pass (no measured gain). Not built, each measured: verifying
once at the end only (37 µs, but a broken pass would no longer be named); keeping lowered programs
between processes (a process compiles a few hundred expressions: tens of milliseconds, against a
process start of 300 ms or more).

### Phase 3: views

`view.rkt`'s plan lowers to a row-program; the engine runs it through the back end.
**Gate:** the shared suite 144/144; sql-on-fhir's own tests; the dump of every view over the
eCQM and MIMIC sample data byte-identical; the read log's unread notes unchanged; fhir-mcp's
views and kept-view tests.

**Status (2026-12-10): built, opt-in; the default behind a tier since 2026-12-12.** The Rows of 3.3 are fhir/ir/ast's (`rows-columns`,
`rows-for` with `iter-each`/`iter-repeat`, `rows-product`, `rows-union`, and `rows-null` — the one
row a forEachOrNull gives over no item, which 3.3 did not name), a `row-program` carries its Params,
the verifier checks it (every path in the program's frame, column names unique in a row, a union's
branches and a null row of one shape). sql-on-fhir lowers its plan (every path FHIRPath's own lowering
for the focus's type where it is known, the static pass asked at lowering or, where the type is only
known at run time, by the catalogue operation `sof.checked`) and runs it on `sof-tree` (the
reference) and `sof-closure` (staged), rows pushed to a sink. Every row-set of a product is computed
before it is combined, as the engine does: the error rule forbids streaming a product whose parts
may raise. The one row pass that paid is `refkey` (getReferenceKey's regular expressions as string
operations). Held: the shared suite 144/144, the IG's examples, LANGUAGE.md's, 29,999 views grown
at random, the eCQM views as R4 and R6 through $sql-run in every format — rows, errors, reads and
unread notes the engine's, with the passes off and on; sql-on-fhir's suite and fhir-mcp's view tests
under both routes; mutation 38 of 40 killed, 2 shown equivalent. Speed (CPU outside collection, arms
alternated, a shared machine): with the view kept, ~10% faster than the engine without the row
pass and ~20% with it on views that call getReferenceKey; a view compiled anew costs ~25-35 µs
more (lowering, verifying, staging), which a view over a handful of resources does not earn back.
FHIRPath's passes change nothing measurable on views. The MIMIC sample is not on this machine: not measured.

### Phase 4: FML

The StructureMap lowers to a map-program: rules as loops with `where`/`check`, targets as `set`
and `create`, group calls, the transforms (`c`, `cc`, `qty`, `translate`, `append`, …) in the
catalogue.
**Gate:** `raco fml --tck` with every floor of fml's CLAUDE.md; the reference comparisons
(tutorial, matchbox as R4, HL7's structure-mapping tests); the rule-positioned errors
(`validate-result`'s messages) unchanged.

**Status (2026-12-11): built, opt-in (`FML_ENGINE=ir`); the default behind a tier since 2026-12-12.** The map-program's body is fhir/ir/map
(groups, rules with their sources and targets, calls by group index, constants; each FHIRPath
expression a site holding FHIRPath's lowered program and the names bound where it stands; origins
and Locs — the first language whose errors are placed by IR Locs), verified by `verify-map` with each
site by FHIRPath's verifier. fml lowers a map to it (ir/lower.rkt) once per map and keeps it while
the type registry, the registered maps and resources and each unregistered `uses`' definition are
what they were; it runs on a tree back end (the reference) and a staged one. Targets are built BY
MUTATION (the research survey's rule), read back as the engine's immutable value at every step. The
transforms are NOT catalogue operations: a map-program names one and the back ends call the engine's
table (each reads and writes slots; none is more than a few percent of a workload). Measured first:
small maps were their per-run prologue (`uses-types`), filter maps FHIRPath, list-building maps the
quadratic immutable target. Held: 3,800 corpus, changed and generated cases in fml's suite and about
22,000 generated maps one-off, fhir-examples' 1,753 reference pairs, on four arms with the whole
outcome compared (result or error with message, kind and place; empty-target records; log; reads):
0 differ; `raco fml --tck`, fml's and fsh's suites and fhir-examples' map tests the same under both
engines. Speed: small maps a fifth to a quarter faster, filter maps ~27%, a list of 600 entries 3 to 3.6x
(linear now).
FHIRPath's passes inside a map: level. No map-level pass was found to pay. Mutation analysis not
done (stopped by the owner). fml/EXPERIMENTS.md has the profile and the table.

### Phase 5: validation (the hardest)

A profile's snapshot lowers to a check-program, in steps, each keeping the walker for what is
not yet lowered (a check-program may hand a subtree back to the runtime by a catalogue call):
1. invariants (FHIRPath, already lowered by phase 1);
2. cardinality, fixed and pattern values, types, primitive formats;
3. bindings and codes (catalogue calls into the terminology service);
4. slicing: discriminators, three-valued membership, closed slicings, nested slices;
5. resources inside resources (bundles, contained, references resolved inside the instance).
**Gate, at every step:** `validate-test.rkt`; IG validation 330 clean; the validator
differential (fp 0, recall 22/26); 0 over-reported on the R5 corpus; invariants 2957/2968; the
HL7 verdict sets as floors (US Core 740/741, 3,145, 1,112; AU Core 628, its third set 738; SDC
717; QI-Core 952/953; CH Core 862; IPS 565); fhir-server's gates (mCODE 283/283, US Core 0
unmet, measure 60/65); every issue's path and location unchanged.

**Status (2026-12-11): steps 1 and 2 built; the default route since the same day
(`FHIR_VALIDATE_ENGINE=walker` names the walker; every package's suite passes under it, and
fhir-validation's under the walker too).** Measured first
(warm, CPU outside collection): of a validation, the walk (step 2's rules and the recursion) is
45–60% and the invariants 5–14% — US Core's 216 examples 736 µs each (walk 56%, invariants 14%,
terminology 10%, the resource rules 9%, slicing 7%), IPS's 44 Bundles 5.2 ms (walk 45%, slicing 27%,
terminology 9%, resources inside resources 8%, invariants 5%), V-profile's 741 cases 1.4 ms (walk
60%). The rest of a walk's time was the same answers worked out again for every value: a location
written with `format`, a choice key's type, an element's base max, its fixed and pattern values,
its children found by path. So: `fhir/ir/checks` (new) is a check-program's body as data — an
object's children (`check-child`: JSON key, `_key`, min, max, the base max, the binding, the choice
variants each with its type, fixed and pattern values and which value rules apply; `slices?`) and
an element's invariant sites (`check-site`, `check-invariant`: key, expression, severity, guide or
core, its FHIRPath program lowered by phase 1) — with `verify-checks` (a program verified by the
caller's verifier). fhir-validation lowers an element index to it (`conformance/ir/lower.rkt`,
once per package context, index and path, verified when made) and runs it on two back ends
(`conformance/ir/run.rkt`): `tree` (the reference, `FHIR_VALIDATE_IR=tree`) and `closure` (staged:
a child's key, location text, type and rules fixed when compiled). Both are the walker's rules,
called in the walker's order, with the walker's state kept as it keeps it (the place an issue is
made at, the binding in force, the root node, the contained ids, bindings decided, codes left to a
profile); constraints run through one planned form (`constraint-plan`, `check-planned`) that the
walker uses too, so the guide-or-core rule, best-practice severity, evidence and
`rests-on-unresolved?` are one code. Bindings, slicing, datatype profiles, a choice's slice by type
and resources inside resources stay the walker's, called from the program (steps 3–5). Held, every
issue compared whole (code, severity, message, path, location, expression) and in order, on three
arms (walker, closure, tree): US Core, IPS, mCODE and CRMI examples and every single change of
them (26,494 cases; 2,805 in the suite, `tests/ir-validate-test.rkt`), 0 differ. (As first built,
0 differed but one named class: a date, dateTime or instant given as a JSON number, on which the
foundation's lenient read RAISED — `fhir/primitives`' parse contract — when the walker read the
whole node for a datatype's invariants, 330 cases. The read was fixed on 2026-12-11: such a value is
an invalid encoding, left out by a lenient read and refused by a strict one; the class is gone.)
Every gate above under both engines, the same: validate-test
204, IG validation 330 clean, fp 0 / recall 22/26, 0 over-reported, invariants 2957/2968, US Core
740/741, 3,145, 1,112, SDC 717, QI-Core 952/953, CH Core 862, IPS 565, fhir-server's mCODE 283/283,
US Core 0 unmet, measure 60/65, app guide and versions, `raco fsh check` on mCODE byte-identical
(AU Core's package is not on this machine: its sets were not run). Speed (`tests/ir-bench.rkt`,
alternated in one process, the least of ten rounds, a shared machine at load ~2.7): US Core
1,130 -> 676 µs a validation (tree 792), IPS 7,932 -> 5,386 (tree 6,023) — 40% and 32% less;
`raco fsh check` on mCODE level (4.6–4.9 s either way: validation is a small part of it). Kept
opt-in: what is left is steps 3–5's (under the IR route terminology is 9%, slicing 9% on US Core
and 37% on IPS, resources inside resources 4–13%). Step 3 would take: a binding node per bound
element (strength, value set, the coded value's shape), the program's context made explicit
(`bindings-decided?`, codes left to a profile — a property of the call, not the index), membership
through phase 7's membership-program (`membership-verdict`, written and not wired) with its
"cannot say" marks for an import nothing defines, and the walker's own fallbacks carried over
whole (`context-codes`, `undecided-binding?`, `stale-copy?`, `names-system?`, a coding with no
system), in `value-check-order`. Mutation analysis not done (stopped by the owner).

### Phase 6: CQL

ELM lowers to a library-program: definitions, functions (by overload, as today's dispatch caches
pick them), queries as nested `each`, retrieves, terminology; CQL's ~100 operators in the
catalogue with their null rules, the interval and temporal algebra (`cql/interp/*`) registered
as their implementations.
**Gate:** TCK 1820/1823; the evaluator test's 6,206 results; kept translations 0 of 2,051;
eCQM 71/76; QI-Core 188/190; QDM 31/31 and 16/26; the population route's MeasureReports.

**Status (2026-12-11): built, opt-in (`CQL_ELM_EVALUATOR=ir`).** Measured first (cql/EXPERIMENTS.md):
on the population route (the QI-Core measures' MADiE cases) no query shape an IR pass reaches
occurs — no `with`/`without`, sorts of one to three items; on a whole patient (synthetic, the MIMIC
demo being absent) a sort's key evaluated at every comparison and a `with`'s condition evaluated for
every pair were most of the time; the corpora's 408 `with`/`without` hold no correlated equality, so
no hash semijoin can pay. A library-program's fields are fhir/ir/library (`lib-def`, `lib-function`,
`lib-param`, `verify-library`). cql lowers ELM to it clause for clause with its closure compiler
(queries as nested `each` in their phases, relationships as `any`, aggregates and sorts as their
forms; lowering never raises); the catalogue is interp.rkt's own operator registry and algebra, plus
the forms interp.rkt evaluates itself; two back ends, `cql-tree` (the reference) and `cql-closure`
(staged). Two passes, both exact by first use (a part computed where it was first computed, an error
stored nowhere): `decorrelate` (Neumann & Kemper by its general case: a loop's invariant parts once a
run, an inner loop's parts that read only its item once an item, parts that read only the outer row
once a row) and `sort-keys` (a key once an item). Constant folding was measured and not built:
`decorrelate` already keeps a loop's constant parts, and the rest run once a definition. Held: the HL7
suite, the ELM corpus and the eCQMs on six arms, 6,206 results, 0 differ; 32,000 generated queries
(with/without over nulls, duplicates and empty lists; sorts; aggregates; errors), 0 differ; every gate
above under the IR route; fhir-server's measure server 60/65; fhir-mcp's CQL workspace tests. Speed
(a shared machine): a whole patient of 54,427 records 1,007 ms -> 965 without passes -> 289 with them;
the population route 3 to 8% slower, the passes changing nothing — hence opt-in. Mutation analysis not
done (stopped by the owner).

**The default since 2026-12-11** (the owner's decision, once "names and keys resolved once a
library" had brought the route within 0 to 6% of the closure compiler on populations): cql's
`current-elm-evaluator` is `'ir`; `CQL_ELM_EVALUATOR=compiled|tree` for a process. Every gate under
it: cql 1,526, the TCK 1820/1823, fhir-server 121,561, fhir-mcp 1,545, fhir-api 488, fhir-examples
5,209. A process loads 40 ms more; the TCK (every expression compiled to be run once) 645 -> 781 ms.

### Phase 7: value sets

An expansion lowers to a membership-program (a table by system and code, with the version
rules); VCL and bindings use it.
**Gate:** VCL's tests, the terminology suite 601/601, the validator's binding cases.

**Status (2026-12-11): built, opt-in (`FHIR_TX_MEMBERSHIP=ir`).** Measured first: membership is a
small share of every real workload (1–2% of validating US Core's and IPS's examples; the terminology
suite ~1 s in all), but `$validate-code` against a large value set was a scan of its expansion, 18
ns a member a code (124 µs in c80-doc-typecodes, 6,401 members). The table is `fhir/ir/membership`
(entries of system, code, display and version in the expansion's order; the code systems whose codes
fold; marks for an import nothing defines and a system selected without its content, which is where
"cannot say" comes from: `undecided-for`), with its lookup rules stated and `verify-membership`. The
expansion lives in fhir-tx, which depends on vcl, so the lowering is fhir-tx's
(`terminology/membership.rkt`: `lower-membership`, back ends `membership-scan`, the reference, and
`membership-index`, buckets by code with a folded index made when first asked) and vcl's
`vcl->membership` asks it by name. `$validate-code` reads the compiled program in place of the scan
when the switch is on, so FHIRPath's `memberOf()` and the validator's binding checks (both ask it)
take the route without a change of their own; `membership-verdict` is the validator's three-valued
question as one call, written and not wired. Held whole to the default route: the terminology suite
601/601 under both back ends and its 10,636 validate-code requests with code, case, version and
strictness variants; 329,520 generated queries over the R4 core, US Core, IPS and R5 value sets (and
the two back ends on each lowered program); `membership-verdict` against the validator's
decide-member on 219,680; the validator's gates; VCL's tests. Large value sets 3–20x faster
(c80-doc-typecodes, 6,401 members, 137 → 7 µs a code; v3-ActCode, 1,116, 29 → 10 µs), small ones
level; a value set's first use pays ~23 µs of lowering; validating US Core's and IPS's examples is
level (least of five processes 2,143 and 2,083 ms).

### Phase 8: the first new back end, to prove the boundary

Chez code generation (`fhir-chez`): a program becomes one Racket function per expression, row
emitter or checker, compiled by Chez; generated syntax carries the `(src …)` positions so errors
and the profiler point at DSL lines. Large programs are split into small functions (Racket CS
interprets linklets above `PLT_CS_COMPILE_LIMIT`).
**Gate:** the same harness with `chez` as one more arm, 0 differ, over phases 1–7; measured
against the closure back end on the FHIRPath bench, a view over the MIMIC Observations, and US
Core validation, as an EXPERIMENTS.md entry stated before it runs.

**Status (2026-12-10): built for FHIRPath alone, opt-in; it does not pay.** Measured first
(fhirpath's EXPERIMENTS.md, "A native back end"): what a generator removes is ir-closure's calls
between closures, 1.3 to 32 an evaluation at 1.1 ns each — 0.3–1.5% of the bench. Built anyway, to
prove the boundary and to measure rather than estimate: `fhirpath/ir/chez.rkt` (`ir-chez`,
`FHIRPATH_EVALUATOR=ir-chez`), ir-closure's recursion writing Racket code, `eval`ed once a
program in the generator's own namespace, a subexpression over 150 nodes compiled apart. The
harness holds it (26 arms, 0 differ; 102,000 generated expressions; the HL7 suites; fhirpath's,
sql-on-fhir's and fml's suites under it). Level with ir-closure on search, constraints, union-search and
loops, 14% slower on the HL7 suite (every program its own code, where closures share a few dozen
bodies), 0.4–5 ms to compile a program: tiering is not built, as nothing would earn it back.
**Rewritten 2026-12-11** (docs/ir-optimization-plan.md, section 6, "K"): the generator now writes
the closure back end's UNBOXED forms in place — a loop, a step, a test, a comparison, a type test —
and calls ir-closure's own closure for every other node, so there is one definition of each
operation. Measured first by hand, then for real: 1.12x and 1.41x on two loops over a 920-entry
Bundle, level to 11% slower with every program compiled, 3.5–6.6 ms to compile one. So a TIER
exists and is off by default (`FHIRPATH_TIER=n`: a loop program compiled at its n-th evaluation).
Positions in generated code are not written (every Loc is still #f). The default stays
ir-closure; what native code could win lies in the operations (inlined implementations, registers
for `$this`/`$index`, specialised steps), not in dispatch. The ceiling, measured after
(fhirpath's EXPERIMENTS.md, "The ceiling of generated code": twelve expressions and two groups
written by hand as an ideal generator would, held to the walker's answers and the default's
reads): 1.2–15x on what the bench runs, every factor a transformation of the program — a
first-use binding for loop invariants, folding loops over nothing, type-specialized operations,
fusion into stopping consumers, a group entry — that the closure back end can run as well.
Built the next day (2026-12-11; fhirpath's EXPERIMENTS.md, "The ceiling's recommendations,
built"): three passes in the default pipeline — `hoist` (a loop invariant kept at its first use,
`fp.cells`/`fp.once`), `empties` (loops over nothing, unions with `{}`), `variants` (type tests as
catalogue variants, held equal to their bases by the traits test) —, `any`/`find` pulling their
source in ir-closure, a group entry (`fhirpath-procedures`, not wired: under 3% for a store), and a
lean procedure entry. bdl-3 6.2x, the multi-base union 3.6x, `where(…).first()` over 920 entries
1.8x, constraints and the suite −10%; 0 differ over the harness and 100,000 generated expressions.

Only after phase 8 holds are the old per-language evaluators retired, one language at a time.

## 7. How it is held correct

- **One harness, every back end, every suite.** The corpora are language-neutral (an input and
  an expected answer), and the evaluator tests already compare whole answers, not pass counts.
- **The reference is the IR tree walker**, itself held to today's evaluators until they are
  retired.
- **A planted slip per phase** (as every grammar and evaluator change has had): a pass or a back
  end made wrong on purpose must fail the harness, then be restored.
- **Speed is part of the gate**: the IR closure back end within 5% of today's closure compilers
  on their benches; a regression is a failed phase, not a footnote.

## 8. Risks, and what to do about each

| Risk | Answer |
|---|---|
| An extra layer makes today's engines slower | the IR closure back end is today's closure compiler moved, and the 5% gate holds it there |
| FHIRPath's and CQL's value models do not fit one IR | `coll` and `opt` are separate types with explicit conversions; nothing is blended |
| The validator is not a neat program (three-valued slices, issues with two locations) | check-programs may call the runtime for any subtree; lowering is in steps, each gated |
| CQL's operators (temporal uncertainty, intervals) are many and subtle | their existing implementations become the catalogue's reference entries; nothing is rewritten |
| Two evaluators per language during the transition | the old ones are retired only after phase 8, language by language |
| Scope grows | the phases are ordered by value: phase 1 alone gives every FHIRPath consumer the new back ends |

## 9. Sizes (estimates)

| Phase | New code, roughly |
|---|---|
| 0 | 1–2k lines (the foundation's IR, catalogue format, interface, harness) |
| 1 | 2–3k (lowering, catalogue entries, two IR back ends) |
| 2 | 1–2k |
| 3 | 0.5–1k |
| 4 | 1–2k |
| 5 | 2–4k |
| 6 | 2–3k |
| 7 | 0.3k |
| 8 | 1.5–3k |

The rest is moved, not written: the runtime algebra (decimals, dates, UCUM, the CQL operators,
the terminology service) stays where it is and registers against the catalogue.

## 10. First step

Phase 0 and phase 1 together: the IR in the foundation and FHIRPath through it, with today's two
FHIRPath evaluators and the two new IR back ends compared over the same 17,727 outcomes. That
proves the boundary on the language everything else uses, before any other language moves.
