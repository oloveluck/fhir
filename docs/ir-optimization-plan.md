# Optimizing through the Core IR: a plan from programming-language ideas

Status: plan, written 2026-12-11; section 6 says what has been done of it since. It follows
`docs/core-ir.md` (the IR, its passes, its back ends, all built) and the measurements in fhirpath's
and cql's EXPERIMENTS.md.

The owner: "Create a plan for applying the optimizations looking at PL theory ideas." The question
behind it: native code did not pay (fhirpath EXPERIMENTS.md, "A native back end"), so what must
happen to the IR first, and in what order?

## 1. What the measurements already say

- **Dispatch is not the cost.** A closure call is 0.3–1.5% of a FHIRPath evaluation and 1–2% of a
  CQL patient. ir-chez, which compiles a program to Chez code, was level with the closures on
  repeated work and 14% slower on HL7's suite (compiling costs 0.4–5 ms a program).
- **The cost is inside the operations**: walking to a field, reading a lazy node, generic
  equality and decimal arithmetic on boxed values, a new list at every step, an environment
  allocated for every item of a loop (`proj-env` in fhirpath's ir/closure.rkt).
- **The ceiling** (fhirpath tests/ceiling: the best code, written by hand, held to the walker's
  answers, errors and reads) against today's default, the least µs an evaluation:

  | case | today | hand-written | gap | what the gap is |
  |---|---|---|---|---|
  | l2 `entry.exists(resource.ofType(Encounter).status = 'finished')`, 920 entries | 26.5 | 3.1 | 8x | generic `=`, field reads, a list per step |
  | l1 `entry.resource.ofType(Observation).where(status = 'final').first()` | 45.9 | 17 | 2.7x | the same, inside a stopping loop |
  | c5 bdl-3 over the Bundle | 110 | 48 | 2.3x | per-item operations after the invariant is hoisted |
  | constraints (obs-6, obs-7, que-12) | 0.2–0.7 | | 1.3–2x | singleton lists, generic Booleans |
  | s1–s3 one-step search paths | 0.17–0.44 | | 1.1–1.3x | the entry, one field read |

  Each gap is a TRANSFORMATION of the program (specialize an operation by type, don't build a
  list, pass the item without an environment). The closure back end can run every one.
- **CQL after native FHIRHelpers**: FHIRHelpers is about a tenth of a patient; the rest is
  finding a patient's records, reading their elements, and value-set membership. Operands and
  query aliases are still string-keyed immutable hashes in the default evaluator (the IR route uses
  vector frames).

So: build the transformations in the IR, where every back end and every language gains; build
native code last, and only if what is left is dispatch.

## 2. The rules every step keeps

The ones `docs/core-ir.md` set, which held for nine phases:
- **Measure first.** No idea is built because the literature says it pays. Each starts with a
  count of how many programs it changes and a timing of the cases it changes.
- **A pass is `core -> core`, verified after it runs**; a program it leaves alone is handed back
  as itself.
- **A specialized operation is a catalogue variant**: the base entry under a new id (its traits,
  effects, arity), held equal to the base over the traits material in `tests/traits-test.rkt`.
- **Held by the harness**: every pass alone and all together as arms of the evaluator harness
  (answers, error messages AND kinds, and what each lenient node read); generated programs;
  each rewrite rule checked exhaustively over small inputs (the Alive-style tests of
  `tests/optimize-test.rkt`).
- **The error rule and the reads rule**: an error is raised where and when the walker raises it;
  a program reads what the default reads (unread notes depend on it). A transformation that
  would change either is refused, or said and decided by the owner.
- **A kill criterion**, stated before building: what number makes the idea not worth keeping.
- **No mutation analysis** (the owner stopped it).

## 3. The ideas, by what they change

Each item: the idea and where it comes from; what it would be here; the evidence it pays; what it
costs; how it is held.

### A. Precise facts first: type, cardinality and nullness inference (abstract interpretation)
*Cousot & Cousot 1977; the IR's `types` and `effects` passes are instances already.*
Everything below asks "what is this value?". Today `ir/types.rkt` knows a node's FHIR type where
the lowering knew it, and `fhir/ir/effects` knows its card (none, one, opt, many) and whether it may
raise. Extend the lattice:
- **Kind**: a node of a FHIR type T, a FHIR primitive, a System value (String, Integer, Decimal,
  Boolean, date), or unknown. `=` of two System Strings is the case worth specializing.
- **Provenance**: read from data (lazy, may have been dropped) or computed. Only computed values
  may skip the read rules.
- **Nullness for CQL**: definitely null, definitely not null, maybe. CQL's three-valued logic and
  null-propagating operators check every operand; ELM already carries `resultTypeName`, so CQL's
  types are static and only nullness needs inferring.
Evidence: needed by B–F; nothing to time alone. Held by `check-step-types`, extended to the new
facts (every value reaching a node is of the kind claimed).

### B. Type-directed specialization of operations (monomorphization; partial evaluation)
*Partial evaluation of an interpreter with respect to static data (Futamura; Jones, Gomard &
Sestoft 1993); monomorphization as compilers of ML and Rust do it.*
The `variants` pass already does it for `ofType`/`is`/`as`. Widen it to what the ceiling's gaps
are made of:
- `=`, `!=`, `<` … of two System Strings, Integers, Booleans, or a code with a text: a direct
  comparison (no equality tower, no unit or precision logic).
- `and`/`or`/`not` of singleton Booleans; `exists()`/`empty()` of something whose card is known.
- String functions (`startsWith`, `matches` with a literal pattern already compiled) on a known
  String.
- CQL: arithmetic and comparison chosen by ELM's operand types (Integer+Integer is fixnum
  addition with the 32-bit overflow check; no promotion lookup).
Evidence: l2 is 8x off and its body is one `=` and two field reads; the ceiling's `b` arm got
1.3–2x on constraints from this alone. Cost: one variant per (operation, kinds) pair worth having;
the traits test holds each. Kill: under 10% on the constraint and loop workloads.

### C. Unboxed singletons (worker/wrapper; unboxing analysis)
*Peyton Jones & Launchbury 1991 (unboxed values); Leroy 1992 (representation analysis).*
FHIRPath's every value is a list. Where card is `one` (or `opt`), a closure could return the item
itself (or a sentinel for none), and only the boundary of a list-valued context wraps it. In the
closure back end this is a second calling convention per node, chosen at compile time from A's
card.
Evidence: the ceiling's `b` unwrapped single values; its share of the 1.3–2x is not separated.
Measure the allocation of one constraint first. Cost: the back end's compile functions gain a
"scalar" mode. Kill: under 5% on constraints.

### D. Environments that do not escape (escape analysis; closure conversion)
*Escape analysis (Park & Goldberg 1992; Choi et al. 1999); flat closure conversion (Appel 1992).*
Every item of `where`/`select`/`all`/`exists` allocates an environment (`proj-env e x i`) to hold
`$this`, `$index`, sometimes `$total`. When the body binds no variable (effects: no `binds`) and
nothing captures the environment (no `defineVariable`, no `trace` of the environment, no lazy
operation that keeps it), `$this` and `$index` can be arguments of the body's closure: no
allocation per item. CQL's IR route already uses vector frames; the default CQL evaluator's
string-keyed alias hashes are the same idea there (a slot per alias, decided when the closure is
built).
Evidence: the per-item cost of l1, l2, bdl-3 after B; measure allocation per item first. Kill:
under 10% on the loop workload.

### E. Superoperators: a path as one operation
*Proebsting 1995 (superoperators); superinstructions in threaded interpreters (Ertl & Gregg).*
A chain of field steps on known types (`code.coding.code`, `subject.reference`) is today one
closure per step and one list per step. One closure that walks the keys, with the navigator's
inline caches inside it, removes the intermediate lists. Selected by the back end, not a pass.
Evidence: s1–s3 and every search parameter are such chains; the one-step gap is 1.1–1.3x and
most of it was the entry (built). Measure on the 36 search branches of an Observation. Kill:
under 5% on index extraction.

### F. Fusion beyond stopping consumers (deforestation; stream fusion)
*Wadler 1990 (deforestation); Gill, Launchbury & Peyton Jones 1993 (foldr/build); Coutts,
Leshchinskiy & Stewart 2007 (stream fusion).*
`fuse` and the pulled source of `any`/`find` are built. Widen to every consumer that folds:
`count()`, `sum()`, `select(…)`, `where(…).count()`, `distinct()` (a seen-set as it goes),
`exists()` without a stop. A pipeline of steps, filters and projections becomes one loop with no
intermediate list. The reads rule applies: a consumer that stops early must still read what the
default reads, so the source is drained (as `push-source` does).
Evidence: l1 3x in the ceiling's `a` arm; nothing on short paths. Count how many published
expressions have a pipeline of two or more stages before building. Kill: fewer than 5% of
published expressions change.

### G. Speculation with guards where types are unknown (type feedback; self-specializing trees)
*Hölzle & Ungar 1994 (type feedback, polymorphic inline caches); Würthinger et al. 2012–2013
(Truffle: node rewriting, deoptimization).*
Some programs are lowered without a type: `fp-eval` with no root type, union branches, `repeat`,
CQL choice elements. A site records the kinds it has met (the navigator's inline cache does this
for steps already); after a few, it picks the variant of B for those kinds behind a guard, and
falls back to the generic operation when the guard fails. The answer is the same either way; only
the speed differs.
Evidence: none yet; measure how many evaluations in the consumers run untyped programs (the
validator types every constraint; the store's index extraction types every branch). Kill: if
under a tenth of hot evaluations are untyped, do not build.

### H. Function inlining and specialization in CQL (beta reduction; partial evaluation)
*The FHIRHelpers natives are a hand-written instance; the general one is inlining a function
body at a call site and specializing it by the argument types (Jones, Gomard & Sestoft).*
Libraries call small functions of other libraries constantly (CQMCommon's `Normalize Interval`,
`prevalenceInterval`, the QI-Core helpers). A non-recursive function under a size bound, called
with arguments of known types, can be inlined into the caller's IR, so B, D and the IR passes see
through it. Each call today binds operands in a hash and copies the environment (the measurement
behind the FHIRHelpers natives: 8.4 µs a call, most of it binding).
Evidence: count calls by function over the four QI-Core measures' MADiE cases and the whole
patients first. Kill: under 10% a patient on the population route.

### I. Moving work into the retrieve (selection pushdown)
*Predicate pushdown in query optimization (Selinger et al. 1979; the relational optimizer's
first rule).*
A CQL retrieve filters only by type and code (`code-groups`, the code index, built); the date
range of a retrieve is not implemented, and `where E.period during "Measurement Period"` filters
every record of the class after the retrieve. With a date index per class (built once per patient,
as the code index is), a `where` over a retrieve whose condition is a timing relation to a
parameter fixed for the run can be answered from the index. Must keep CQL's semantics exactly
(uncertainty intervals, nulls, a choice of period or dateTime), so it is a rewrite with a test
over every such `where` in the corpora.
Evidence: the whole patients (54,427 records) are where it shows; the MADiE cases have a handful
of records and will not. Kill: under 20% on whole patients.

### J. Shapes for records, and reading on demand (hidden classes; projection)
*Self's maps (Chambers, Ungar & Lee 1989), V8's hidden classes; projection pushdown.*
A resource's elements are read by key through a lazy node. Two ideas, the second risky:
- A reader per (type, field) resolved once (the navigator and cql's `element-reader` already do
  most of this): measure what is left.
- Reading only the fields a SET of programs needs (the `Needs` analysis widened from "is anything
  there" to "which keys"), for cold data such as a store indexing a resource it has just read.
  The ceiling's raw-JSON arm was 33x on cold data and changed answers where a value the lenient
  read would drop was present. Only with a validity check per value read, measured again with it.
Kill: the first if under 5%; the second if the validity check takes back more than half its gain.

### K. Native code, last (inlining intrinsics; registers; tiering)
*Tiered compilation (HotSpot, Paleczny, Vick & Click 2001); inlining across the runtime.*
Only once B–F are built does an operation become small enough for call overhead to matter.
Then ir-chez can inline the specialized variants' bodies (written as templates the generator
can paste) and keep `$this`/`$index` in registers. Compile only programs that become hot: a
counter on a Compiled, compiled when it passes a threshold, the closures until then. Never
for a program run once.
Evidence to start: after M1–M3, a profile showing closure calls back above ~10% of a hot
workload. Kill: under 10% on index extraction, validation of US Core's examples, and a measure
over 200 copies.

### Considered and not planned
- **Equality saturation** (Willsey et al. 2021, egg): it chooses among conflicting rewrites. The
  passes here do not conflict yet; revisit if they do.
- **Supercompilation, whole-program specialization**: more machinery than any measured gap.
- **Ahead-of-time native code for everything**: measured, level or slower.
- **Raw JSON without a validity check**: changes answers.

## 4. Order, with the numbers to beat

| milestone | contents | measured on | target |
|---|---|---|---|
| M0 | Measure: the ceiling against today's default; a profile per hot consumer (index extraction, US Core validation, CQL population and whole patient, a view over 5,000 resources, a list-building map); allocation per evaluation | the existing benches | a table of gaps, and which idea each gap belongs to |
| M1 | A (kinds, provenance), B for comparisons and Booleans, D, C | fhirpath bench (constraints, loops), the ceiling's l2, l1, bdl-3 | l2 26.5 → under 8 µs; constraints 0.745 → under 0.55 µs |
| M2 | E, F | search, union-search, index extraction | index extraction −10% |
| M3 | CQL: A (nullness), B by ELM types, H, I | QI-Core population, whole patients | population −15%; whole patient −30% |
| M4 | The consumers re-measured: views, FML, validation call FHIRPath and gain without a change of their own | their benches | report; no target |
| M5 | G, if M0 shows untyped programs are hot | the consumers' untyped share | — |
| M6 | K, if M1–M5 leave dispatch above ~10% | the three hot workloads | −10% or not kept |

Each milestone ends with every gate of `docs/core-ir.md` section 7 (the suites, the corpora, the
harness arms, generated programs), commits per repository, the release lock, and the numbers
written in the language's EXPERIMENTS.md, kept or not.

## 5. Sizes (estimates)

A: ~400 lines in fhirpath and the foundation's effects; nullness ~300 in cql. B: ~60 variants,
~500 lines and their trait tests. C: ~400 in each closure back end. D: ~150 in fhirpath's
closure back end, ~200 in cql's default evaluator. E: ~200. F: ~400. G: ~300. H: ~500 in cql's
lowering. I: ~600 with its tests. J (first half): ~200. K: ~800. M0 is a day; M1 the largest.

## 6. Status

**M0 to M2, FHIRPath (2026-12-11; fhirpath's EXPERIMENTS.md, "Unboxed singletons, no environment
for an item, and three library routines").**
- M0: the ceiling's gaps were where section 1 has them (7.6x, 2.6x, 2.2x on the loops; 1.5–1.9x
  on small constraints). The environment for an item is about 13% of a loop; the rest is lists and
  operations that take any value. And a profile by expression found what no item of this plan
  named: a third of the constraints workload was one Questionnaire constraint spending its time in
  three library routines (a node's children, a step's one-entry cache, a quadratic distinct).
- M1, built: C, D and B together as an *unboxed mode* of the closure back end, with no analysis
  (A): a value's form is tested where it is used, a loop body's need of an environment is read off
  its form, and each specialized operation falls back to the catalogue's implementation for any
  shape it does not name. The three routines fixed. Search −11%, constraints −21%, multi-base
  search −13%, loops 7.4x (most of it the distinct), the ceiling's bdl-3 at the hand-written
  speed, its `exists` loop from 7.6x to 3.3x off. Targets: the loop under a third of its time, not
  met (47%); constraints −26%, not met (−21%).
- M2, measured and not built: F changes 2 of 734 published programs; E's lists are already gone
  with the unboxed mode, and one closure call a step is under its threshold.
- What it says for K: in a loop over hundreds of items the gap that is left IS closure calls
  (seven an item, about 13 of 19 ns). That is the condition K waits for, for that kind of
  program only. (Refuted the same day, when K was measured: "After M4", at the end.)

**M3, CQL (2026-12-11; cql's EXPERIMENTS.md, "Names and keys resolved once, not hashed for every
patient").** Measured first, the population route's time was none of this plan's four CQL ideas.
A patient of the MADiE cases has four records and runs 26 retrieves and 54 references, and nearly
every one looked something up by hashing text (a definition's name, a cache key built of the model
and two strings: 200 to 280 ns each), again for every patient. Built: the plan's "a slot per name"
(section 3, D) applied to a library's own names — definitions, parameters, terms and included
libraries by slot, a call site's choice kept for the library, a retrieve's plan with keys hashed by
identity. Controlling High Blood Pressure 305–322 -> 215–218 µs a patient, Breast Cancer Screening
216–243 -> 148–155 (target: −15%; met, −30%). The IR route reads the same slots and is now 0 to 5%
behind the default on populations (it was 3 to 8%) and 3.5x ahead on a whole patient. Of the
plan's four: function inlining is 4% of a patient (under its 10%), typed operators are not in the
profile, and a date filter from an index has no workload here to be measured on. None built.

**M4, the consumers re-measured** (the committed FHIRPath shadowing the new one, one machine):
validating US Core's examples 1,218 -> 1,171 µs a validation and IPS's 8,545 -> 8,023 (the
walker); the eCQM views 61 -> 56 ms, the wide and suite views level; a filter-heavy map of 600
items 1.69 -> 1.50 ms, the others level. A few percent each, as the plan expected: FHIRPath is a
small part of what they cost.

**What the three milestones say about the plan.** (1) The largest wins were not on the list: a
quadratic `distinct`, a one-entry cache met by many types, a table keyed by text rebuilt for every
patient. A profile by expression and a count of look-ups found each in an afternoon; no analysis
(A) was needed for any of them, nor for the unboxed mode, which tests a value's form where it is
used. (2) Of eleven ideas, four were built (B, C, D, and G as a table of plans by type), three were
measured under their thresholds and not built (E, F, H), CQL's typed operators showed in no
profile, one has no workload (I), A and J were not needed, and K's condition now holds for one
kind of program: a loop over hundreds of items, where seven closure calls an item are most of
what is left. (3) So the next step, if one
is wanted, is K for loops alone — ir-chez with the unboxed forms inlined and the loop variable in
a register, compiled only when a program has run a few hundred times — measured first on the
ceiling's two loop cases, whose hand-written floor is 2.1x and 3.3x below today.

**After M4: the two decisions left to the owner, both taken ("Yes do these next", 2026-12-11).**

*CQL's default evaluator is the route through the Core IR* (cql's CLAUDE.md, "The IR route is the
default evaluator"). Measured before the switch: a process loads 40 ms more; the TCK, every
expression compiled to be run once, 645 -> 781 ms; a measure over one patient from the command
line level; populations of small patients 0 to 6% slower; a whole patient of 54,427 records 3.5x
faster. Every gate under it (cql, the TCK, fhir-server, fhir-mcp, fhir-api, fhir-examples).

*K, native code for loops* (fhirpath's EXPERIMENTS.md, "Native code for loops: measured first,
then built"). Measured first, as this plan asks: the code a generator would write was written by
hand for the ceiling's two loop cases and timed — 1.06x and 1.47x over the closures. So the
statement above, that seven closure calls an item were most of what was left, was WRONG: it
divided a loop's time by all 920 items when the loop had its answer at the 165th. What the loop
was paying for was two look-ups in mutable hash tables, about 21 ns each here whatever the table's
size: the lazy node's record of the fields it has read (a table made for every node), and the type
test's table of answers by node type. And two things beside: a stopping loop that went on handing
items to a test after it had its answer, and nothing = a text sent to the general `=`.
- Fixed in the libraries, for every program: the foundation's lazy node keeps a short list (a
  field read 28.8 -> 16.3 ns), the type tests an immutable table with the last answer in front and
  a plain comparison for a type nothing is built on. The two loop cases 54.5 -> 27–29 µs and 17.9
  -> 6.2–6.4 µs on the closures; the bench's loops workload −24%; short expressions level to −5%.
- Then K, built: `ir-chez` rewritten to write the closures' unboxed forms as code and to call
  ir-closure's closure for every node it does not write. Real output: 1.12x and 1.41x on the two
  loop cases; level to 11% slower when every program is compiled; 3.5–6.6 ms to compile one.
- So the tier exists and is OFF by default (`FHIRPATH_TIER=n`): 5 ms earns back after two to three
  thousand evaluations over a 920-entry Bundle, and never for the lists of one or two items that
  published `where(…)` expressions mostly walk.

What this adds to "what the milestones say": the fourth time the largest win was a library routine
found by measuring a part at a time, and the first time a measurement refuted an attribution
written into this very document. An attribution is a hypothesis until a part is taken out and the
time goes with it.

*The validator's default, and the cold paths* (CLAUDE.md, "The validator's default is the route
through the Core IR; cold paths swept"). The route through the Core IR is the validator's default
(`FHIR_VALIDATE_ENGINE=walker` names the walker), every suite under it. And a benchmark that reads
each resource afresh (`fhir-server/bench/index-bench.rkt`) found what warm benchmarks hide: 69–70
µs a resource to read it and extract its index rows, 43–46 after. None of it was evaluation:
contracts between the store's own modules and on a function handed to `result-map`, regular
expressions asked whether a string is empty, `equal?` on nodes to drop duplicates, a path formatted
at every key of a resource. Validation gained from the same changes (US Core 657 -> 537 µs).

## 7. Before and after, on one machine (2026-12-11)

`docs/before-after/` holds the scripts: the family as it was on 2026-12-09, before any of this
(`baseline.sh` checks those commits out and compiles them), and as it is now, each script run on
one and then the other, twice; CPU time outside collection, the least round. Every number below is
with each side's DEFAULTS; the last column switches on the two routes that are still opt-in.

| work | before | now | | opt-in route |
|---|---|---|---|---|
| FHIRPath, a search expression of a resource (warm) | 0.211 µs | 0.186 µs | 1.1x | |
| FHIRPath, a profile constraint (warm) | 0.982 µs | 0.749 µs | 1.3x | |
| FHIRPath over a Bundle of 920 entries: `…ofType(Observation).where(status = 'final').first()` | 235 µs | 36.4 µs | 6.5x | |
| … `entry.exists(resource.ofType(Encounter).status = 'finished')` | 258 µs | 7.1 µs | 36x | |
| … `entry.where(resource.ofType(Patient).exists()).count()` | 226 µs | 38.9 µs | 5.8x | |
| … `entry.select(resource.id).count()` | 161 µs | 88.1 µs | 1.8x | |
| a resource read and its search index rows extracted | 70.2 µs | 43.5 µs | 1.6x | |
| validation, a US Core example against its profiles | 1,074 µs | 539 µs | 2.0x | |
| validation, an IPS example (documents) | 7.50 ms | 4.64 ms | 1.6x | |
| CQL, Controlling High Blood Pressure, a patient | 414 µs | 221 µs | 1.9x | |
| CQL, Breast Cancer Screening, a patient | 260 µs | 149 µs | 1.8x | |
| CQL, eight rules over a patient of 3,398 records | 64.0 ms | 20.1 ms | 3.2x | |
| … of 6,180 records | 130 ms | 36.5 ms | 3.5x | |
| … of 54,427 records | 1,556 ms | 385 ms | 4.0x | |
| views, five over the eCQM patients | 2.41 ms | 1.98 ms | 1.2x | 1.12 ms (2.2x) |
| views, two wide ones over 2,860 resources | 36.2 ms | 31.3 ms | 1.2x | 20.4 ms (1.8x) |
| maps, matchbox's (a case) | 62.8 µs | 59.6 µs | 1.05x | 44.6 µs (1.4x) |
| maps, a response of 600 items to a Patient | 2.32 ms | 1.78 ms | 1.3x | 1.21 ms (1.9x) |
| maps, the same to an Observation of 600 components | 22.0 ms | 21.3 ms | level | 5.78 ms (3.8x) |
| maps, a Patient of 200 names and telecoms | 19.1 ms | 18.7 ms | level | 6.03 ms (3.2x) |
| maps, the tutorial (a case; its logical models registered again each time) | 62.8 µs | 74.0 µs | **0.85x** | 108 µs (0.58x) |

Whole commands, wall time, the least of five (`commands.sh`): work done ONCE pays for being
prepared.

| command | before | now | |
|---|---|---|---|
| `raco fhirpath --tck r5` (1,047 expressions, each run once) | 637 ms | 739 ms | 16% slower |
| `raco fhirpath --tck r4` | 489 ms | 559 ms | 14% slower |
| `raco cql --tck` (3,600 expressions, each run once) | 585 ms | 745 ms | 27% slower |
| `raco sql-on-fhir tck` | 562 ms | 581 ms | 3% slower |
| `raco fhir-validate` of one resource against US Core | 524 ms | 550 ms | 5% slower |
| `raco fml --tck` | 1,375 ms | 864 ms | 37% faster (cause not traced: neither the evaluator nor the validator route) |

What the two tables say together: work that is repeated — a store indexing, a server validating,
a measure over a population, a view over a table's worth of resources — is 1.2 to 4 times faster by
default, loops over long lists more; a command that compiles an expression to run it once is 3 to
27% slower, because an expression costs more to prepare through the IR (about 50 µs) than it did.
The one regression in repeated work is the same cost met again and again: the mapping tutorial's
cases each register their logical models anew, which empties every cache keyed by the type
registry, so each case prepares its FHIRPath afresh (with `FHIRPATH_EVALUATOR=compiled` it is the
64 µs it was). A program that registers types once does not meet it. Where the opt-in routes win
most (maps that build long lists, views) they are not yet defaults, and the tutorial shape is why
the mapping route is not: it would be slower still there.
