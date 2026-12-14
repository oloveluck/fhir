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
with each side's DEFAULTS as of 2026-12-11; the last column is the two routes that were opt-in then
(views and maps: defaults since 2026-12-12, "Views and maps by default" below). The
tables are of the family WITH THE TIERS of the paragraph after them (the first measurement, of
the IR taken at once, is kept beside the commands).

| work | before | now | | opt-in route |
|---|---|---|---|---|
| FHIRPath, a search expression of a resource (warm) | 0.218 µs | 0.187 µs | 1.2x | |
| FHIRPath, a profile constraint (warm) | 0.978 µs | 0.762 µs | 1.3x | |
| FHIRPath over a Bundle of 920 entries: `…ofType(Observation).where(status = 'final').first()` | 231 µs | 37.0 µs | 6.2x | |
| … `entry.exists(resource.ofType(Encounter).status = 'finished')` | 248 µs | 7.4 µs | 34x | |
| … `entry.where(resource.ofType(Patient).exists()).count()` | 214 µs | 40.9 µs | 5.2x | |
| … `entry.select(resource.id).count()` | 155 µs | 86.3 µs | 1.8x | |
| a resource read and its search index rows extracted | 69.3 µs | 42.8 µs | 1.6x | |
| validation, a US Core example against its profiles | 1,037 µs | 516 µs | 2.0x | |
| validation, an IPS example (documents) | 7.32 ms | 4.66 ms | 1.6x | |
| CQL, Controlling High Blood Pressure, a patient | 404 µs | 216 µs | 1.9x | |
| CQL, Breast Cancer Screening, a patient | 259 µs | 149 µs | 1.7x | |
| CQL, eight rules over a patient of 3,398 records | 61.5 ms | 20.0 ms | 3.1x | |
| … of 6,180 records | 129 ms | 35.9 ms | 3.6x | |
| … of 54,427 records | 1,468 ms | 372 ms | 3.9x | |
| views, five over the eCQM patients | 2.38 ms | 1.98 ms | 1.2x | 1.08 ms (2.2x) |
| views, two wide ones over 2,860 resources | 33.7 ms | 28.4 ms | 1.2x | 18.0 ms (1.9x) |
| maps, matchbox's (a case) | 61.9 µs | 58.5 µs | 1.06x | 43.4 µs (1.4x) |
| maps, a response of 600 items to a Patient | 2.33 ms | 1.76 ms | 1.3x | 1.20 ms (1.9x) |
| maps, the same to an Observation of 600 components | 21.7 ms | 21.2 ms | level | 5.77 ms (3.8x) |
| maps, a Patient of 200 names and telecoms | 19.0 ms | 18.7 ms | level | 6.13 ms (3.1x) |
| maps, the tutorial (a case; its logical models registered again each time) | 63.1 µs | 61.7 µs | level | 92.9 µs (0.68x) |

Whole commands, wall time, the least of seven (`commands.sh`):

| command | before | the IR at once | now (tiered) |
|---|---|---|---|
| `raco fhirpath --tck r5` (1,047 expressions, each run once) | 643 ms | 739 ms | 630 ms |
| `raco fhirpath --tck r4` | 471 ms | 559 ms | 467 ms |
| `raco cql --tck` (3,600 expressions, each run once) | 553 ms | 745 ms | 551 ms |
| `raco sql-on-fhir tck` | 534 ms | 581 ms | 530 ms |
| `raco fhir-validate` of one resource against US Core | 518 ms | 550 ms | 516 ms |
| `raco fml --tck` | 1,342 ms | 864 ms | 822 ms (cause of the gain not traced: neither the evaluator nor the validator route) |

**Preparing only what earns it.** As first measured, with the IR taken at once, work done ONCE
paid for being prepared: the commands were 3 to 27% slower than before the IR, and the mapping
tutorial — whose cases each register their logical models anew, which empties every cache keyed
by the type registry — 15% slower in repeated work. Preparing a FHIRPath expression costs 18 to
104 µs (lower, verify, seven passes, closures) and saves 0.2 to 0.4 µs an evaluation; a CQL node
about 28 µs; the validator's route about 25 ms a process. So each of the three is now TIERED: the
reference walker first, the prepared form when the work done says it will be earned back.
- FHIRPath (`fhirpath/eval.rkt`, `tiered`): an expression is walked until its walks have visited
  1,000 nodes, counted per AST; then ir-closure. The IR's modules are loaded at the first
  preparation.
- CQL (`cql/interp.rkt`, `tiered`): a node that holds a query over data is the IR's at once (that
  is where the route's 3 to 4 times are); any other is walked for 1,000 nodes first.
- Validation (`fhir-validation/conformance/validate.rkt`): the walker for the first 1,000 objects
  a process walks (some twenty resources), then the route through the IR. Its check-programs no
  longer hold each invariant's FHIRPath lowered (nothing a validation runs read it: lowering them
  was most of the route's fixed cost and loaded FHIRPath's IR in every validating process).
- And fhir-tx's opt-in membership route is loaded when a route is named (12 ms of every process
  that loads the terminology service).
A count of WORK, not of time or of calls: the same from run to run, and the three walkers are the
references every other route is held to, so a result cannot depend on when the switch falls
(each differential test has an arm that crosses it). `FHIRPATH_EVALUATOR=ir-closure`,
`CQL_ELM_EVALUATOR=ir` and `FHIR_VALIDATE_ENGINE=ir` prepare at once, as before;
`FHIRPATH_COMPILE_AFTER`, `CQL_COMPILE_AFTER` and `FHIR_VALIDATE_COMPILE_AFTER` move the budgets.

What the two tables say together: work that is repeated — a store indexing, a server validating,
a measure over a population, a view over a table's worth of resources — is 1.2 to 4 times faster by
default, loops over long lists more, and a command that runs an expression once costs what it did
before the IR. Not built: keeping prepared programs between processes (with the tiers, a short
process prepares nothing and a long one pays microseconds once an expression).

**Views and maps by default (2026-12-12).** The two routes of the table's last column are
defaults now, each behind a tier of its own, because flipped outright both made short processes
slower (the route's modules with FHIRPath's IR cost 60 to 100 ms to load; a view's or a map's
program some tens of microseconds to make) and the tutorial 60% slower:
- views (`sql-on-fhir/view.rkt`): the engine for a process's first 1,000 resources, then the
  row-program for a call of 16 resources or more (a view read anew for a few resources is cheaper
  by the engine's plan than by a program used once);
- maps (`fml/transform.rkt`): the engine until a map's runs have visited 1,000 rules with the type
  registry unchanged between them, then the map-program — a map whose logical models are defined
  anew between its runs (the tutorial) starts counting again and prepares nothing.
Measured again on one machine (another than the table's; the family of 2026-12-09, today's engine
named, the default, the route from the first view or run):

| work | before | engine | default | at once |
|---|---|---|---|---|
| views, five over the eCQM patients | 2.45 ms | 2.06 | 1.21 | 1.14 |
| views, two wide ones over 2,860 resources | 46.5 ms | 33.8 | 24.6 | 23.1 |
| maps, matchbox's (a case) | 67.4 µs | 63.7 | 44.6 | 45.5 |
| maps, a response of 600 items to a Patient | 2.31 ms | 1.80 | 1.21 | 1.18 |
| maps, the same to an Observation of 600 components | 23.2 ms | 26.0 | 6.4 | 5.5 |
| maps, a Patient of 200 names and telecoms | 19.8 ms | 23.5 | 6.5 | 6.1 |
| maps, the tutorial (a case) | 65.9 µs | 63.1 | 63.6 | 100.8 |
| `raco sql-on-fhir tck` (CPU) | | 600 ms | 598 | 784 |
| `raco sql-on-fhir run` of a view over 267 files (CPU) | | 925 ms | 952 | 1,045 |
| … over 2,120 files (CPU) | | 1,200 ms | 1,185 | 1,215 |
| `raco fml --tck` (CPU) | | 885 ms | 895 | 988 |
| `raco fml <map> --transform <one resource>` (CPU) | | 599 ms | 604 | 724 |

Nothing measured is slower by default than by the engine. Left on the table: a view node its
caller keeps and asks of a few resources at a time (twice as fast by the route; it stays the
engine's), and a map's first run, which is always the engine's.

## 8. Code generated per FHIR type, measured first (2026-12-14; stated before any timing)

The owner, of where compiling straight to Chez might still pay: "do this". The FHIRPath native back
end compiled programs at run time and removed only closure calls, which were cheap. What is left
in reading and validating a resource is the family interpreting a SCHEMA as data — a field found
in a type's field index by name, a rule found in an element index — and a schema is known when the
core package is generated. So the question: would Racket code generated per type ahead of time,
compiled with the towers (machine code at no cost when a process runs), make reading a resource
and checking it against its base type several times faster, with every answer the same?

**Material.** FHIR R4. Observations: the first 1,000 lines of each of the nine Observation files
of the MIMIC-IV demo on FHIR (9,000, fewer where a file is shorter), and US Core 9.0.0's
Observation examples; `meta.profile` taken out of every one (the base type alone is checked).

**Workloads** (per resource; CPU time outside collection, the least of the rounds, the arms
alternated round by round in one process, everything compiled first, nothing else running):
- W-parse: JSON text to a jsexpr (`fast-string->jsexpr`). Shared by both arms; given for scale,
  and as the bound on what a reader that scans the text itself could add.
- W-read: the jsexpr to the resource with EVERY node read. Today: `from-json #:lenient? #t`, then
  every field of every node asked for. Generated: a reader per type.
- W-validate: `validate-issues` against the base type. Today: the default (warm, so the Core IR
  route). Generated: a checker per type.

**Step 1, attribution, before a generator is written.** W-read and W-validate profiled (the
sampling profiler), and each sample put under what a generator removes (a field or rule found by
name, a schema or index read as data, closure dispatch) or what stays (primitive constructors,
JSON values, FHIRPath invariants, value-set membership, issues made).

**Step 2, the reader.** A generator written in the scratchpad (not in the repository) writes one
reader per complex type an Observation reaches: an eager node, a `case` on each key, the field's
constructor or reader called directly. Held: `equal?` to today's node with every field read, and
the same drops (`node-drops`), over the material and over copies with one change each (a key the
type lacks, a value that does not read, a `_name` alone). Timed against today.

**Step 3, the checker**: written only if step 1 puts at least half of W-validate's time under
what a generator removes (2x or more possible); otherwise reported as bounded by step 1. Held:
the same issues (severity, code, place, message), in order.

**Verdict.** Generating per-type code is worth designing if W-read or W-validate is 2x faster or
more with the same answers; not, if both are under 1.3x; between, reported and left to the owner.

**As measured** (the same day; `docs/per-type/`, one machine, nothing else running). The
material is 8,477 Observations (8,338 MIMIC, 139 US Core). Per resource, the least of the rounds:

| work | today | generated |
|---|---|---|
| W-parse: text to jsexpr (shared) | 5.1 µs | — |
| W-read, every node read | 10.4–11.1 µs | 4.6–4.8 µs (2.2–2.3x) |
| W-read, four fields asked of a lazy node | 1.89–2.01 µs | 1.89–2.01 µs (level) |
| W-validate against the base type | 99.6–100.4 µs | not built |

- **Step 2 held.** The eager readers (41 types, every one an Observation reaches) give `equal?`
  nodes and the same `node-drops` on all 28,829 cases. That is the 8,477 resources and 20,352
  copies with one change each: a key the type lacks; a value that does not read; a date off the
  calendar; a `_status` alone; a `_name` of no element; a list where one value belongs, and one
  value where a list belongs; contained resources; a coding's code given as a number; a key
  removed.
- **The check has teeth.** Two planted slips fail it: unknown keys not recorded (3,392 cases
  differ), and one element's value replaced (14,386).
- **Lazy reading held too.** The lazy variant, read field by field, agrees on all 1,297,305
  (field, case) pairs. Its first cut missed a field given by its `_name` alone (1,696 pairs), and
  it was fixed before it was timed.
- **Step 1, reading.** Of W-read, about half was reading the schema as data:
  - `underscore-base` 10%, `underscore-map` 5%;
  - the per-value dispatch `parse-value` 6%, `parse-node` 4%, `parse-field` 3%;
  - contract wrappers about 18%.

  What stayed was the primitive constructors (a code's lexeme, an instant's parse) and the
  values themselves.
- **Step 1, validation.** By self time:
  - lookups and schema or index interpretation 35% (`child-elements`, `type-index`,
    `kept-object`, `sd-context`, `complex-children` …);
  - the closure back end's dispatch 8%;
  - contracts 6%;
  - the rest is work a generator would keep: lexical checks of primitives, the JSON shape,
    membership, references, the place of each value, FHIRPath, issues made.

  At most 48% removable, under the half the method set, so the checker was not written. The
  bound is 1.9x if every lookup vanished; realistically less.

**Verdict, by the rule stated.** W-read is 2.2x, so code generated per type is "worth
designing". But the gain is narrow, and the owner should weigh it:
- **Where it does not apply.** It is for reading a WHOLE resource. Every hot path of the family
  reads lazily, a field at a time: FHIRPath, views, search indexing, CQL. There the generated
  reader is level, because the lazy node's own per-field cost is what is left.
- **Where it would apply.** Whole reads are serialisation, the round-trip corpus, and the
  validator's walk of a datatype's own invariants (`datatype-issues`, 21% of a validation, part
  of it reading).
- **The cost.** A second reader to hold equal to the table-driven one for every type of every
  release. The 41 types are 400 KB of generated source, compiled in under a second.
- **Cheaper than a generator.** The contract wrappers inside the read (about 18% of W-read, 6% of
  W-validate) and `underscore-base`'s per-key test can be taken out of the hand-written code.
  That is the next thing worth doing here.

## 9. The reader cleaned, before a generator (2026-12-14; stated before any timing)

Section 8 found that a whole read loses most of what a generated reader saves to three things in
the hand-written reader (`fhir/fhir/serialize/from-json.rkt`), not to its design. This step takes
them out, changes no answer, and is measured the way section 8 was.

**What the profile of W-read showed** (section 8's run):
- `result-traverse`'s contract: about 11–14%. Called once per list field through
  `fhir/result/result`'s keyword contract, which also checks each element as a result.
- The date and time parsers' contracts: about 5–7%. `define-fhir-primitive #:parse` is given
  `parse-t-date`, `parse-t-time`, `parse-t-datetime` and `parse-fhir-instant` through
  `temporal.rkt`'s contracts.
- The `_` test: about 10%. `underscore-map` and the main loop each look every key up in a table,
  twice per key per object.

**The changes.**
1. `fhir/result/result` gets an `unchecked` submodule (the family's pattern); the reader takes
   `result-traverse` from it.
2. `temporal.rkt` gets an `unchecked` submodule; `primitives.rkt` gives its four parsers to
   `define-fhir-primitive` from there. The exported parsers keep their contracts.
3. One look-up per key: a type's field index also holds each field's `_name` key, so one look-up
   says field, `_` partner of a field, or neither; the table of `_` partners is made in that pass,
   and only for an object that has one; only a key the index lacks gets the string test (a `_` key
   of no element, a lone `_`), so those read as they do now. The same in the field-at-a-time
   Reader and the strict `parse-node`.

Not changed: `fhir-fields`'s own contract (the node module's interface); the primitives' lexical
checks (work the generated reader did too); what is read or recorded as dropped.

**Correctness.** `docs/per-type/compare.rkt` (the generated reader as an independent oracle: all
28,829 cases the same nodes and drops); `fhir/tests/lazy-read-test.rkt`; from-json's own test
(`lenient-fields` held to `lenient-fields/pairs`); the JSON reader's test; the round-trip suites
(R4, R5, R6); a test that the exported `from-json`, `parse-t-datetime` and `result-traverse` still
refuse a bad argument and blame the caller. Two slips planted one at a time and restored (a `_`
partner given to the wrong field; a `_` key dropped): each must fail. Then every package's suite
after `raco setup` of the dependents, every floor where it was.

**Measurement.** The material of section 8. Workloads: W-parse (a control: unchanged), W-read
(every node), the lazy four-field read; and the users of a read: index extraction
(`fhir-server/bench/index-bench.rkt`), validation (`fhir-validation/tests/ir-bench.rkt`) and
`raco fhir roundtrip-tck r5`. Arms: before is a `git archive` copy of this commit loaded through
`PLTCOLLECTS`, after the working tree. CPU time outside collection, the least of the rounds, the
arms alternated, nothing else running.

**Predictions.** W-read from about 10.7 µs to 7.5–8 µs; the lazy four-field read about level;
index extraction and validation a few percent faster; W-parse unchanged.

**Decision rule.** Kept when W-read reaches 8 µs or less and no workload is slower. Under a 10%
gain on W-read, reported as it is and nothing else changed. Either way the generated reader's
remaining advantage on whole reads is written down here.

**As measured** (2026-12-14; three rounds, the arms alternated, nothing else running; least of
the rounds unless said; the "before" arm is 863ea8a's `serialize/from-json.rkt`,
`serialize/read-json.rkt`, `result/result.rkt` and `primitives/` loaded through `PLTCOLLECTS`):

| workload | before | after |
|---|---|---|
| W-parse (control) | 5.2 µs | 5.1 µs |
| W-read, every node | 10.9 µs | 7.9 µs (1.38x) |
| lazy, four fields | 2.01 µs | 1.89 µs |
| index extraction (US Core's 230 examples) | 32.2 µs | 29.6 µs |
| validation, US Core (IR route / walker) | 407 / 727 µs | 394 / 718 µs |
| validation, IPS (IR route / walker) | 3,386 / 5,295 µs | 3,432 / 5,273 µs |
| `raco fhir roundtrip-tck r5` (wall) | 3.14 s | 3.02 s |

- **Kept, by the rule stated:** W-read is 7.9 µs, under 8, and no workload is slower (validation
  is level within the rounds' spread).
- **Correctness:** in every round of both arms the generated reader and today's give the same
  nodes and drops on all 28,829 cases, and the lazy reads agree on all 1,297,305 (field, case)
  pairs. The planted slips failed: a key the index lacks skipped (8,480 cases differ), a `_`
  partner dropped in the strict path (30 of the lazy-read test's checks). The family's suites
  pass (two stale compiled files and one stale test aside, each read and fixed).
- **What a generator would still buy:** the generated reader, measured in the same runs, takes
  4.25 µs, so 1.86x on whole reads (it was 2.2x), and nothing on lazy reads. Not recommended:
  the rest of the gap is per-key dispatch through a table and a Result per value, which a
  second implementation per type per release would remove for the narrow case of whole reads.
- **Named, not done:** the field index is found per node in a weak mutable table (a lock taken
  per node, a few percent of a whole read).
