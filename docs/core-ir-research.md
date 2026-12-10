# Research for the Core IR plan (`fhir/docs/core-ir.md`)

Written 2026-12-10, against the plan as it stands (status "plan, nothing built"). Section numbers
(§3.2, §4 …) are the plan's. Each finding says what it changes in the plan, what it costs, and
when: **NOW** (phases 0–1: the IR in the foundation, FHIRPath through it), **LATER** (named
phase), or **NOT**.

A note on what the citations are: the papers central to the recommendations (MLIR, Nanopass,
Perceus, Lean's IR, egg/egglog, Neumann, Umbra, LB2, SQL-to-C, LegoBase, Truffle, tagless final,
Fegaras–Maier, Cheney et al., stream fusion, Ferry, Mison, simdjson On-Demand, JSONSki, Blaze, the
JSON Schema complexity paper, Csmith, YARPGen, TLP, copy-and-patch, Guagliardo–Libkin,
compiled-vs-vectorised, unnesting, join points, V8's Turboshaft post) were looked up in this
session and their links checked against search results. DOIs given for the older classics (Wadler
1990, Buneman et al., Gill et al., LINQ, LMS, Reynolds, Danvy–Nielsen, Futamura, Tate et al., ANF,
Kennedy, Click, Appel, Lucassen–Gifford, QuickCheck, Necula, EMI, Alive, Gay–Aiken, Zeller) are
from memory and should be spot-checked before they are quoted elsewhere. The claims I attribute to
a paper are its central claims, not details from deep inside it.

---

## (a) The recommendations that matter most, ranked

1. **Put source positions in a field of every node, not in a `(src …)` wrapper node** (§3.2,
   §3.5, §3.6). MLIR makes `Location` a mandatory attribute of every operation, merged ("fused")
   when passes combine ops. A wrapper form means every pass and every back end must see through
   `src` at every `match`, and passes that rebuild nodes drop or misplace it; a side table keyed by
   node identity (today's `attach-loc!`) does not survive `fasl` or a JSON round trip — the
   mapping language learned this (`fml/located`). NOW, because it is the shape of every node.

2. **Define the IR as a small number of explicit levels, each a grammar with its own verifier,
   and run the verifier after every pass under test** (§3, §5, §6). This is the Nanopass discipline
   (the method Chez Scheme itself was rebuilt with) and MLIR's dialects plus per-op verifiers. The
   plan has one IR; it will need at least two: a **Core** (the plan's §3.2–3.3: semantic forms,
   `each`, `query`, `retrieve`, Rows, Checks) and a **Low** level (explicit loops with sinks,
   explicit empty/null tests, explicit input access, slot-addressed variables, explicit copies out
   of a region) that native back ends compile. NOW: define the level mechanism and Core with its
   verifier; reserve Low (define it in phase 2/8).

3. **Make the catalogue carry the algebraic traits that generic passes and back ends need, not
   only signature and effects** (§3.4). Add: *propagation* (empty in → empty out; null in → null
   out; none), *cardinality contract* per argument and result (singleton required? error or empty
   on several?), a finer *may-raise* (which arguments' cardinality or value can raise),
   *order-sensitivity*, and algebraic properties (commutative, idempotent, absorbing element).
   MLIR's op traits (`NoSideEffect`, `Commutative`, …) and its ODS declarations are the model;
   fhirpath's `needs.rkt` `strict-call?` list is this trait already, hard-coded. With it, a back end
   emits the empty/null guard once and implements only the non-empty case; constant folding,
   dead-code and the Need analysis become generic. NOW (the entries are written in phase 1 anyway;
   adding fields later means touching 124 + ~100 entries twice).

4. **State the evaluation-order and error rule as part of the reference semantics, and make every
   reordering or skipping pass prove it may not raise** (§3.4, §3.5, §7). The plan already says
   "when it raises is part of its meaning". Comprehension fusion, short-circuiting `exists()`,
   predicate pushdown and dead-branch removal all skip evaluation; each is legal only when the
   skipped part is `pure` and cannot raise (cql's notes already record "`exists` fusion not built:
   it would skip errors the tree walker raises"). Without an effect analysis at expression level
   (inferred from the catalogue), phase 2 cannot do much. NOW: write the rule; LATER (phase 2):
   the inference.

5. **Treat the collection forms as one comprehension/fold with a declared monoid** (§3.2 `each`,
   `aggregate`, `query`, §3.3 Rows). Monoid comprehensions (Fegaras & Maier) and the normalisation
   theorem for language-integrated query (Cheney, Lindley & Wadler) say that nested comprehensions
   over flat output normalise to one flat comprehension, i.e. one loop nest — exactly what a view's
   `forEach`/`unionAll` and a CQL multi-source query are. `map`/`filter`/`exists`/`all`/`count`/
   `first`/`sum`/`aggregate` are folds into a monoid; `exists`, `all`, `first` have an absorbing
   element (early exit). FHIRPath collections are ordered, so the monoid is the *list* monoid, not
   the bag. NOW: give each `each` Kind its monoid in the catalogue/semantics; LATER (phase 2): the
   normaliser and fusion.

6. **Back ends produce into a sink (push), not return lists** (§4). Neumann's data-centric
   produce/consume compilation removes the materialisation between operators; for views (rows),
   checks (issues) and maps (target writes), a `run : Input Sink -> Void` interface lets the
   closure and native back ends stream, and lets a native back end copy rows out of a per-resource
   arena as they are made. The list-returning form is a trivial sink. NOW (the interface is phase
   0).

7. **Generate the code-generating back ends from the interpreter, one pass, not a pipeline of
   rewrites** (§4, phase 8). LB2 ("How to architect a query compiler, revisited") and "A SQL-to-C
   compiler in 500 lines" show that a staged interpreter (the first Futamura projection, by hand)
   gives a compiler as good as multi-IR pipelines with far less code. Today's closure compilers
   are already hand-staged interpreters. NOW: write the IR closure compiler with an explicit
   static/dynamic split per clause (binding-time discipline) and lexical addressing of variables
   (slots, not hash lookups by name), so the Chez back end in phase 8 is the same function emitting
   syntax instead of closures. LATER: the Chez back end.

8. **Tier the back ends by use, as Umbra does** (§4, phase 8). Racket CS's `compile` of generated
   code costs milliseconds; cql measured its closure compiler 5–8% *slower* than the tree walker
   on the HL7 suite, where each expression runs once. Umbra interprets/fast-compiles first and
   moves long-running work to the optimising compiler. Add an `auto` back end that starts on
   closures and swaps in Chez code after N inputs (search indexing, a view over 813,540
   Observations, validation of a whole guide). LATER (phase 8); NOW only that `Compiled` can swap
   its `run`.

9. **The Need analysis is projection pushdown; make it a path trie and hand it to the input
   layer** (§3.2 `nav`, phase 2). Mison and simdjson On-Demand show that parsing dominates
   analytics over JSON and that pushing the projection into the parser is the remedy. NOW: the IR's
   `nav` must go through an abstract Input protocol (field by JSON key, iterate a list, a
   primitive's value, its `_key` sibling) and never assume `hasheq`; LATER: the projection as a
   trie, and a native input built from raw bytes plus a structural index.

10. **Testing: add generators, a metamorphic oracle for three-valued filters, and a reducer to the
    differential harness** (§7). The harness is McKeeman's differential testing; Csmith/YARPGen
    show the next step is generating well-defined programs; SQLancer's Ternary Logic Partitioning
    is a ready-made oracle for exactly the three-valued `where`/`and`/`or` the IR has. NOW: harness
    API that takes generated programs and inputs; TLP-style checks for `where`; LATER: an IR
    program generator and a delta-debugging reducer.

Not recommended: sea of nodes, CPS as the IR, Truffle/Graal, equality saturation now, Presburger
or tree automata for slicing, a garbage-collected native runtime, and the Racket nanopass library
as the *representation* (fine to evaluate for passes; see §1.2).

---

## (b) Findings by area

### 1. IR design for several front ends and back ends

#### 1.1 MLIR: dialects, progressive lowering, verifiers, locations
*Lattner, Amini, Bondhugula, Cohen, Davis, Pienaar, Riddle, Shpeisman, Vasilache, Zinenko, "MLIR:
Scaling Compiler Infrastructure for Domain Specific Computation", CGO 2021.*
[research.google](https://research.google/pubs/mlir-scaling-compiler-infrastructure-for-domain-specific-computation/),
[arXiv 2002.11054](https://arxiv.org/abs/2002.11054), DOI 10.1109/CGO51591.2021.9370308.

What it establishes: an IR is a *family* of dialects at different levels, mixed in one program
during lowering; each op is declared once (ODS) and that declaration yields its verifier, builder,
printer and docs; every op carries a `Location`; lowering is "progressive" and partial (a
conversion target declares which ops are legal, the rest may stay).

For this plan:
- **Agree** with the catalogue-as-data (§3.4): it is ODS. **Add** traits (rec. 3) and generate the
  verifier's arity/type checks from the entries.
- **Change** §3.2's `(src Srcloc Expr)` to a location field on every node (rec. 1). MLIR also has
  "fused" locations for an op made from several (constant folding, fusion): give the field a
  `(fused Loc …)` form now so phase 2 needs no format change.
- **Change** one IR to levels (rec. 2). The plan's Program forms (§3.3: row/check/map/library)
  are high-level "dialects" already; what is missing is the low level a native back end wants.
- **Add** per-op legality for in-process back ends (§4 `supports?`): MLIR's partial conversion
  lets unsupported ops stay as calls. A Chez back end can always call the Racket implementation
  of an op it does not inline; only an out-of-process back end (Rust VM) needs the plan's
  whole-program fallback. Cost: none; it is a policy line in §4.
- **Not** MLIR itself (C++, no Racket binding, its value is the infrastructure, not a format we
  need to interoperate with).

#### 1.2 Nanopass
*Keep & Dybvig, "A nanopass framework for commercial compiler development", ICFP 2013.*
[author copy](https://www.cs.tufts.edu/~nr/cs257/archive/icfp13.pdf), DOI 10.1145/2500365.2500618.
Racket package: [docs.racket-lang.org/nanopass](https://docs.racket-lang.org/nanopass) (Keep,
Andersen). Chez Scheme's compiler, which Racket CS runs on, was rebuilt with it
(*Flatt et al., "Rebuilding Racket on Chez Scheme (experience report)", ICFP 2019*,
[PDF](https://users.cs.utah.edu/~mflatt/tmp/rkt-on-chez.pdf), DOI 10.1145/3341642).

What it establishes: many small passes, each between two *declared* intermediate languages (one a
small extension or restriction of the other), with the framework generating the traversal
boilerplate and checking that output conforms to the target language. Keep & Dybvig show this
discipline is fast enough for a commercial compiler.

For this plan: **adopt the discipline NOW**: each level has a grammar, every pass names its source
and target level, the verifier checks conformance after each pass in tests (rec. 2). **The library
itself**: its records are its own, not prefab; the plan wants prefab so programs are literal data
in compiled modules and `fasl`-able (§3.6), and the family's style is `match` over prefab
structs. Recommendation: spend at most a day in phase 0 checking whether nanopass records can be
written with `racket/fasl` and matched with `match`; if not, hand-write the level definitions as
prefab structs with a generated checker (the catalogue already gives most of it). Phase 2 is where
the library would pay (many small passes); decide then.

#### 1.3 ANF, CPS, SSA, join points
- *Flanagan, Sabry, Duba, Felleisen, "The essence of compiling with continuations", PLDI 1993*,
  DOI [10.1145/155090.155113](https://doi.org/10.1145/155090.155113): A-normal form gives CPS's
  benefits for optimisation in direct style.
- *Kennedy, "Compiling with continuations, continued", ICFP 2007*,
  DOI [10.1145/1291151.1291179](https://doi.org/10.1145/1291151.1291179): argues for CPS.
- *Maurer, Downen, Ariola, Peyton Jones, "Compiling without continuations", PLDI 2017*,
  [MSR page](https://www.microsoft.com/en-us/research/publication/compiling-without-continuations/):
  add *join points* to a direct-style IR and you get what CPS was wanted for (no code duplication
  at a branch that rejoins; better fusion). In GHC.
- *Appel, "SSA is functional programming", SIGPLAN Notices 1998*,
  DOI [10.1145/278283.278285](https://doi.org/10.1145/278283.278285): SSA and nested-let ANF are the
  same thing seen twice.

For this plan: **agree** that Core is a direct-style, expression-tree IR with `let` (§3.2); for
expression languages with no first-class control (no `call/cc`, no exceptions caught inside a
program) CPS buys nothing and costs readability and differential-testing clarity. **Add LATER**
(Low level, phase 8): ANF with join points — every intermediate named (a slot), which is what a
register-based bytecode VM and an arena allocator want, and what source positions and debug info
attach to. One NOW consequence: resolve `var` to lexical addresses (slot indices) in a Core pass
(rec. 7); both the closure compiler and the Rust VM need it, and cql's own profile names
string-keyed environments as remaining cost.

#### 1.4 Sea of nodes
*Click & Paleczny, "A simple graph-based intermediate representation", IR '95*,
DOI [10.1145/202529.202534](https://doi.org/10.1145/202529.202534). V8's TurboFan used it and is
leaving it for a CFG IR (Turboshaft): *Mercadier, "Land ahoy: leaving the Sea of Nodes"*, V8 blog,
2025, [v8.dev](https://v8.dev/blog/leaving-the-sea-of-nodes) — citing hard-to-read graphs, poor
cache behaviour of the compiler and effect chains that pin most nodes anyway.

For this plan: **NOT**. These programs are small trees whose operations mostly have effects or
ordering constraints the plan cares about (errors, `trace`, terminology); a floating graph would
buy nothing and cost the plan's best property: a program you can print and diff.

#### 1.5 Lean 4 and Koka
- *Ullrich & de Moura, "Counting immutable beans: reference counting optimized for purely
  functional programming", IFL 2019*, [arXiv 1908.05647](https://arxiv.org/abs/1908.05647):
  Lean 4's λpure — a first-order ANF IR with explicit `inc`/`dec` and `reset`/`reuse`; no cycles
  possible, so RC is exact.
- *Reinking, Xie, de Moura, Leijen, "Perceus: garbage free reference counting with reuse", PLDI
  2021*, [MSR](https://www.microsoft.com/en-us/research/publication/perceus-garbage-free-reference-counting-with-reuse-2/):
  Koka inserts precise RC from an explicit-control functional core; reuse analysis turns
  functional updates into in-place ones.
- *Lorenzen, Leijen, Swierstra, "FP²: Fully in-place functional programming", ICFP 2023*,
  [MSR](https://www.microsoft.com/en-us/research/publication/fp2-fully-in-place-functional-programming-2/).
- *Leijen, "Koka: programming with row polymorphic effect types", MSFP 2014*,
  [arXiv 1406.2061](https://arxiv.org/abs/1406.2061).

For this plan: both compilers lower a typed functional core to a *first-order, ANF, explicit
memory* IR and then to C — the same shape as the plan's Core → Low → native. Their lesson for the
memory story is in §6 below. Koka's effect types are the model for rec. 4: effects inferred
bottom-up from the operations used, so a pass can ask "may this raise / read the clock?" of any
subexpression.

### 2. Collections and queries as comprehensions

- *Wadler, "Comprehending monads", LFP 1990*, DOI
  [10.1145/91556.91592](https://doi.org/10.1145/91556.91592).
- *Buneman, Naqvi, Tannen, Wong, "Principles of programming with complex objects and collection
  types", TCS 149(1), 1995*, DOI
  [10.1016/0304-3975(95)00024-Q](https://doi.org/10.1016/0304-3975(95)00024-Q) — the nested
  relational calculus (NRC) and structural recursion on collections.
- *Fegaras & Maier, "Optimizing object queries using an effective calculus", TODS 25(4), 2000*
  ([summary/PDF](https://typeset.io/pdf/optimizing-object-queries-using-an-effective-calculus-4lszxhvu5w.pdf)):
  the *monoid comprehension calculus* — one form `⊕{ e | q₁,…,qₙ }` for every collection
  operation and aggregate, with normalisation and unnesting rules; OQL through it.
- *Cheney, Lindley, Wadler, "A practical theory of language-integrated query", ICFP 2013*,
  [PDF](https://www.cs.tufts.edu/~nr/cs257/archive/phil-wadler/linq-theory.pdf), DOI
  10.1145/2500365.2500586: normalisation always turns a query of flat result type into one flat
  comprehension (one SQL query).
- *Meijer, Beckman, Bierman, "LINQ: reconciling object, relations and XML in the .NET framework",
  SIGMOD 2006*, DOI [10.1145/1142473.1142552](https://doi.org/10.1145/1142473.1142552).
- *Grust, Mayr, Rittinger, Schreiber, "FERRY: database-supported program execution", SIGMOD
  2009*, [Tübingen](https://db.cs.uni-tuebingen.de/publications/2009/ferry-database-supported-program-execution/);
  DSH, [Hackage](https://hackage.haskell.org/package/DSH-0.8.2.3);
  *Ulrich & Grust, "The flatter, the better: query compilation based on the flattening
  transformation", SIGMOD 2015*,
  [Tübingen](https://db.cs.uni-tuebingen.de/publications/2015/the-flatter-the-better-query-compilation-based-on-the-flattening-transformation/):
  nested, *ordered* comprehensions compiled to flat, set-oriented plans.
- *Alexandrov et al., "Implicit parallelism through deep language embedding" (Emma), SIGMOD 2015*,
  DOI 10.1145/2723372.2750543 ([TU Delft record](https://research.tudelft.nl/en/publications/implicit-parallelism-through-deep-language-embedding)):
  bag comprehensions as the IR of a dataflow compiler, folds fused.
- Fusion: *Gill, Launchbury, Peyton Jones, "A short cut to deforestation", FPCA 1993*, DOI
  [10.1145/165180.165214](https://doi.org/10.1145/165180.165214); *Coutts, Leshchinskiy, Stewart,
  "Stream fusion: from lists to streams to nothing at all", ICFP 2007*
  ([record](https://bibtex.github.io/ICFP-2007-CouttsLS.html)).

What this says about the plan:
- **The plan's `each` Kinds, `aggregate`, `query` and Rows are all comprehensions** (rec. 5). A
  FHIRPath path `a.b.c` is `[c | x ← a, y ← x.b, c ← y.c]`; `where`/`select`/`exists`/`all` are
  comprehensions folded into list, list, `or`, `and` monoids; a view is a comprehension whose
  generators are `forEach`es and whose head is a row, `unionAll` is the monoid's ⊕; a CQL query is
  a comprehension with several generators, `with … such that` a nested `exists`. Stating them as
  one form with a monoid gives phase 2 one normaliser instead of five rewriters, and gives the
  native back end one loop-nest generator.
- **Ordered, not bag.** FHIRPath is ordered and duplicates matter; normalisation rules valid for
  bags (reordering generators) are *not* valid here, except under `distinct`/set operations or a
  final aggregate that is commutative (`count`, `exists`, `sum` over exact numbers). The catalogue
  trait "commutative monoid" says when generators may be reordered. Ferry/DSH handle order
  explicitly (positions as data); that is the precedent.
- **`exists()`, `all()`, `first()` have absorbing elements**; a fold that has met its absorbing
  element can stop. This is the payoff most visible in FHIRPath (`where(...).exists()` on long
  lists) — *legal only when the rest cannot raise* (rec. 4).
- **Normalisation for views** (phase 3): Cheney et al.'s result means any `forEach`/`select`/
  `unionAll` nesting with flat rows normalises to one loop nest; the plan's Rows forms (§3.3) can
  be lowered to it mechanically. Agree with the plan's Rows; add that it is a comprehension.
- **Fusion**: short-cut/stream fusion is what you get for free once collection ops are folds with
  a uniform producer interface. In an IR (not in Haskell library code) you do it directly in the
  normaliser; no need for GHC-style rewrite RULES.
- **Cost**: the comprehension form is cheap to state now (each Kind maps to a monoid in the
  catalogue). The normaliser is phase 2 work, ~500–1,000 lines, and needs the effect analysis.

### 3. Query compilation

- **Data-centric produce/consume.** *Neumann, "Efficiently compiling efficient query plans for
  modern hardware", PVLDB 4(9) 2011*,
  [PDF](https://faculty.cc.gatech.edu/~jarulraj/courses/4420-s19/papers/03-compilation/p539-neumann.pdf).
  Code is generated so each tuple is pushed through the whole pipeline in registers; operators
  have `produce`/`consume` and no intermediate materialisation. → rec. 6 (sinks). For row-programs
  the "pipeline" is the loop nest of `forEach`es with the row emitter at the bottom; for
  check-programs the consumer is the issue sink; for map-programs, the target writer.
- **Interpret/compile tiers.** *Kersten, Leis, Neumann, "Tidy Tuples and Flying Start: fast
  compilation and fast execution of relational queries in Umbra", VLDB Journal 30(5) 2021*,
  [PDF](https://db.cit.tum.de/people/sites/kersten/Tidy%20Tuples%20and%20Flying%20Start%20Fast%20Compilation%20and%20Fast%20Execution%20of%20Relational%20Queries%20in%20Umbra.pdf),
  DOI 10.1007/s00778-020-00643-4: a fast single-pass backend (Flying Start) from Umbra IR, with
  adaptive switching to LLVM for long-running queries. → rec. 8. The Racket analogue: closures
  (instant) → Chez `compile` (ms) → later Rust/Cranelift. Cranelift and copy-and-patch play
  Flying Start's role for the native VM: *Xu & Kjolstad, "Copy-and-patch compilation", OOPSLA
  2021*, [arXiv 2011.13127](https://arxiv.org/abs/2011.13127), DOI 10.1145/3485513 (used by
  CPython 3.13's JIT).
- **Compiled vs vectorised.** *Kersten, Leis, Kemper, Neumann, Pavlo, Boncz, "Everything you always
  wanted to know about compiled and vectorized queries but were afraid to ask", PVLDB 11(13) 2018*,
  [PDF](https://ir.cwi.nl/pub/28470/28470.pdf): both are efficient; vectorised hides cache misses,
  compiled executes fewer instructions on cache-resident data. FHIR resources are small, nested,
  heterogeneous and cache-resident: the compiled (tuple-at-a-time, here resource-at-a-time) model
  fits. A *batch* interpreter (one IR op over a batch of resources) could amortise dispatch for
  search indexing, but heterogeneous nesting makes it awkward. **NOT now**; note it as the
  alternative to code generation if phase 8 disappoints.
- **Staging and the Futamura projection.** *Futamura, "Partial evaluation of computation process —
  an approach to a compiler-compiler" (1971; reprinted HOSC 12(4), 1999)*, DOI
  [10.1023/A:1010095604496](https://doi.org/10.1023/A:1010095604496). *Rompf & Odersky,
  "Lightweight modular staging", GPCE 2010*, DOI
  [10.1145/1868294.1868314](https://doi.org/10.1145/1868294.1868314). *Klonatos, Koch, Rompf,
  Chafi, "Building efficient query engines in a high-level language" (LegoBase), PVLDB 7(10)
  2014*, [PDF](https://infoscience.epfl.ch/record/198693/files/801-klonatos.pdf?version=1).
  *Rompf & Amin, "A SQL to C compiler in 500 lines of code", ICFP 2015 pearl / JFP 29 e9 2019*,
  [ICFP PDF](https://www.cs.purdue.edu/~rompf/papers/rompf-icfp15.pdf),
  [JFP](https://www.cambridge.org/core/journals/journal-of-functional-programming/article/sql-to-c-compiler-in-500-lines-of-code/C38B40C78B6A9C55232D4A850587FC64).
  *Shaikhha et al., "How to architect a query compiler", SIGMOD 2016*
  ([EPFL](https://infoscience.epfl.ch/record/218087)) vs *Tahboub, Essertel, Rompf, "How to
  architect a query compiler, revisited", SIGMOD 2018*
  ([PDF](https://www.cs.purdue.edu/homes/rompf/papers/tahboub-sigmod18.pdf)): DBLAB used up to five
  intermediate languages and many passes; LB2 gets equal or better code in *one* generation pass
  by staging an interpreter written in a natural style.
  → rec. 7. The plan's phase 8 "a program becomes one Racket function … compiled by Chez" is a
  staged interpreter whose target is Racket syntax; in Racket, staging is `quasisyntax` and the
  object language is Racket itself, so LMS's machinery is unnecessary. The design rule that
  matters is *binding-time separation in the closure compiler*: every lookup that depends only on
  the program (operator found, arity checked, literal read, slot index, navigation key, choice
  member set, static verdict) happens when compiling; only data-dependent work is in the closure.
  Today's closure compilers mostly do this; writing it as a rule now means the Chez back end is
  the same function with `#'(lambda …)` in place of `(lambda …)`. **Agree** with the plan's
  phase-8 note on splitting large programs (`PLT_CS_COMPILE_LIMIT`).
- **Self-specialising interpreters / partial evaluation.** *Würthinger et al., "One VM to rule them
  all", Onward! 2013*, [PDF](https://lafo.ssw.uni-linz.ac.at/pub/papers/2013_Onward_OneVMToRuleThemAll.pdf);
  *Würthinger et al., "Practical partial evaluation for high-performance dynamic language
  runtimes", PLDI 2017*, DOI 10.1145/3062341.3062381
  ([JKU](https://research.jku.at/en/publications/practical-partial-evaluation-for-high-performance-dynamic-languag/)).
  Nodes rewrite themselves to specialised versions (inline caches, type feedback), and the
  specialised tree is partially evaluated to machine code with deoptimisation. The family already
  uses the first half: fhirpath's `navigator` inline cache, cql's call-site and dispatch caches.
  **Keep** those as *runtime* behaviour of the `dyn` step and of overloaded calls (`(dyn Symbol)`
  in §3.2 is right). **NOT** Truffle itself (JVM) and **NOT** general deoptimisation: the
  front end's static pass already knows most types, and a native back end can specialise
  statically from IR types. **LATER, maybe**: feed observed types from the closure tier into the
  Chez tier (Umbra-style tiering plus type feedback) — only if the bench shows `dyn` steps
  matter after static resolution.

### 4. Several back ends from one definition

- *Carette, Kiselyov, Shan, "Finally tagless, partially evaluated: tagless staged interpreters for
  simpler typed languages", JFP 19(5) 2009*,
  [PDF](https://www.cas.mcmaster.ca/~carette/publications/jfp.pdf), DOI
  10.1017/S0956796809007205; *Kiselyov, "Typed tagless final interpreters", lecture notes 2012*,
  [PDF](https://okmij.org/ftp/tagless-final/course/lecture.pdf). A program written against an
  abstract set of constructors can be *interpreted*, *compiled (staged)*, *partially evaluated*
  and *printed* by giving different instances; the "initial" encoding (data) is needed when you
  want to pattern-match and transform.
- *Reynolds, "Definitional interpreters for higher-order programming languages" (1972; HOSC 1998)*,
  DOI [10.1023/A:1010027404223](https://doi.org/10.1023/A:1010027404223); *Danvy & Nielsen,
  "Defunctionalization at work", PPDP 2001*, DOI
  [10.1145/773184.773202](https://doi.org/10.1145/773184.773202).

For this plan:
- **Agree: the IR is initial (data)**: passes, printing, `fasl`/JSON serialisation (§3.6) and a
  checker all need it. Finally-tagless would make the IR a set of procedures and lose those.
- **Use the tagless idea inside the back ends**: write the evaluator once against a small "code
  algebra" (`lit`, `call`, `nav`, `loop`, `if`, `emit`), with two instances — *now* (closure:
  compute at compile time, return a closure) and *later* (syntax: return Racket code). That is
  rec. 7 in Carette et al.'s terms. Measure before committing: in Racket an algebra passed as a
  struct of procedures costs an indirect call per node *at compile time only*, which is fine.
- **Agree: no first-class functions** (§3.2). The catalogue's OpIds are exactly a
  defunctionalised function space (Reynolds): every "function value" a program could have is a
  named entry with its arguments. This is what makes a bytecode VM and arena allocation simple.
  Keep it a hard rule; a front-end feature that wants a lambda (FML dependent groups, CQL
  functions) is a *named* top-level definition called by `call`, never a value.

### 5. Optimisation

- **Equality saturation.** *Tate, Stepp, Tatlock, Lerner, "Equality saturation: a new approach to
  optimization", POPL 2009*, DOI [10.1145/1480881.1480915](https://doi.org/10.1145/1480881.1480915);
  *Willsey, Nandi, Wang, Flatt, Tatlock, Panchekha, "egg: fast and extensible equality
  saturation", POPL 2021*, [arXiv 2004.03082](https://arxiv.org/abs/2004.03082), DOI
  10.1145/3434304; *Zhang et al., "Better together: unifying Datalog and equality saturation"
  (egglog), PLDI 2023*, [arXiv 2304.04332](https://arxiv.org/abs/2304.04332). E-graphs solve the
  phase-ordering problem of many interacting rewrites.
  **NOT now, probably not at all.** The rewrites phase 2 lists (types, choices, Need, constant
  folding, dead branches) do not interact much, the programs are small, and most algebraic laws one
  would feed an e-graph are *false* under the semantics here (below). Revisit only if a rule
  set of dozens of interacting rules appears (CQL timing phrases might be one).
- **Three-valued logic.** *Guagliardo & Libkin, "A formal semantics of SQL queries, its validation,
  and applications", PVLDB 11(1) 2017*,
  [PDF](https://www.pure.ed.ac.uk/ws/files/46755003/Guagliardo_Libkin_2017_A_Formal_Semantics.pdf):
  a formal semantics of SQL with nulls, validated against PostgreSQL and Oracle on random queries;
  shows SQL's 3VL can be translated to two-valued logic with explicit null tests. FHIRPath's
  `and`/`or`/`not`/`implies` over empty and CQL's over null are Kleene logic. Under Kleene logic
  De Morgan and distributivity hold; excluded middle, `x and not x = false`, `x = x` and
  `not (a = b) ⇔ a != b`-style "obvious" simplifications do not (empty/null in, empty/null out).
  **NOW**: the truth-value type is explicit in the IR (`(coll Boolean)` or `(opt Boolean)`,
  never a host boolean); `where` keeps exactly the items for which the predicate is `[true]`.
  **LATER (phase 2)**: every Boolean rewrite rule is checked *exhaustively* over the small value
  domain {empty, [true], [false], several items, error} for each variable (3–5ⁿ cases, a few
  hundred) — a cheap, complete check for rules over 2–3 variables, in the spirit of *Lopes et al.,
  "Provably correct peephole optimizations with Alive", PLDI 2015*, DOI
  [10.1145/2737924.2737965](https://doi.org/10.1145/2737924.2737965), without needing an SMT solver.
- **Effect systems for reordering.** *Lucassen & Gifford, "Polymorphic effect systems", POPL 1988*,
  DOI [10.1145/73560.73564](https://doi.org/10.1145/73560.73564); Koka (above). The plan's §3.4
  effects are per operation; passes need them per *expression*, inferred as the union over
  sub-expressions, with `may-raise` refined by the cardinality contract (a `single()` over a
  navigation whose element has max 1 cannot raise for cardinality). **NOW**: the per-op fields;
  **phase 2**: inference.
- **Unnesting / decorrelation** (for CQL's `with … such that`, `without`, and correlated
  definitions). *Neumann & Kemper, "Unnesting arbitrary queries", BTW 2015*,
  [PDF](https://btw-2015.informatik.uni-hamburg.de/res/proceedings/Hauptband/Wiss/Neumann-Unnesting_Arbitrary_Querie.pdf).
  A `with B such that A.x = B.y` over a patient's records is a nested loop today; equality
  conditions can become a hash semijoin. cql's notes show whole MIMIC patients have up to 54,427
  records, where this matters. **LATER (phase 6)**, as a Core pass producing a `join` form.

### 6. Memory without a garbage collector

- *Tofte & Talpin, "Region-based memory management", Information and Computation 132, 1997*,
  [PDF](https://scispace.com/pdf/region-based-memory-management-1eqb1hevbb.pdf);
  *Tofte, Birkedal, Elsman, Hallenberg, "A retrospective on region-based memory management",
  Higher-Order and Symbolic Computation 17(3), 2004*: inferred regions for all of
  Standard ML work but are fragile — small program changes can make memory grow — and the ML Kit
  eventually combined regions with a collector.
- Arenas by explicit lifetime: *Hanson, "Fast allocation and deallocation of memory based on object
  lifetimes", SPE 20(1) 1990*; *Gay & Aiken, "Memory management with explicit regions", PLDI 1998*,
  DOI [10.1145/277650.277748](https://doi.org/10.1145/277650.277748).
- Reference counting with reuse: Perceus, Counting Immutable Beans, FP² (§1.5).
- Rust ownership: Rust's borrow checker gives arenas with lifetimes checked at compile time (e.g.
  the `bumpalo` crate's `Bump` arena with values borrowing `&'arena`).

For this plan: the plan's claim (§3.2, last paragraph) that "no first-class functions … lets a
native back end allocate only into an arena reset after each resource" is the *easy* case of
Tofte–Talpin — one region per unit of work, known statically, as in web servers' per-request pools.
It is right, with four qualifications to write into the plan:
1. **What outlives the resource.** Rows, issues, map targets and CQL definition results are
   outputs; they must be *copied out* (or streamed to a sink, rec. 6) before the reset. The Low
   level should have an explicit `export`/`emit` so no value silently escapes.
2. **More than one region.** A *program* region (compiled constants, literal tables, catalogue
   data, value-set membership tables — immutable, lives as long as the program), a *subject*
   region for CQL (a library's definitions are memoised per patient and read many times across
   that patient's records: a resource-level arena is too short), and the *resource* region. Caches
   (inline caches, the terminology verdict cache) live in the program region and must hold no
   pointer into a shorter one. Three static lifetimes, nesting; no inference needed.
3. **Big allocations inside one resource.** `descendants()`, `repeat()`, `repeat-all` (bounded at
   100,000 items today) and CQL `expand` can allocate a lot within one region; fine with a bump
   arena, but the arena must grow in chunks and the program must not be quadratic in it.
4. **FML targets are built by update.** A map writes into a target tree many times; functional
   updates in an arena leak old versions until reset. Either build targets by mutation in the
   arena (the Low level's `set` on a mutable target node — simplest) or use FP²/Perceus-style reuse.
   Mutation is enough; Perceus is **NOT** needed while every value's lifetime is one of the three
   regions.
RC (Perceus/Lean) becomes relevant only if a value must be shared across resources with no static
owner (e.g. a long-lived cache of computed results across patients). **LATER/NOT** unless that
appears. The Racket back ends keep Racket's GC; none of this changes phases 0–1 except rule 1
(sinks) and that the IR never relies on sharing mutable state between iterations.

### 7. JSON processing

- *Li, Katsipoulakis, Chandramouli, Goldstein, Kossmann, "Mison: a fast JSON parser for data
  analytics", PVLDB 10(10) 2017*,
  [PDF](https://research-collection.ethz.ch/bitstream/handle/20.500.11850/234616/2/p1118-li.pdf):
  parsing was >80% of query cost in their Spark measurement; Mison pushes the query's projection
  and filters into the parser, builds a bitwise structural index and speculates where fields are.
- *Palkar et al., "Filter before you parse: faster analytics on raw data with Sparser", PVLDB 11
  2018* ([Stanford DAWN post](https://dawn.cs.stanford.edu/2018/08/07/sparser)): cheap raw-byte
  filters before parsing.
- *Langdale & Lemire, "Parsing gigabytes of JSON per second", VLDB Journal 2019*
  ([arXiv 1902.08318](https://arxiv.org/abs/1902.08318)); *Keiser & Lemire, "On-demand JSON: a
  better way to parse documents?", Software: Practice and Experience 54(6) 2024*,
  [arXiv 2312.17149](https://arxiv.org/abs/2312.17149): a structural index built in one SIMD pass,
  values parsed only when accessed; On-Demand is forward-only (fields in document order).
- *Jiang & Zhao, "JSONSki: streaming semi-structured data with bit-parallel fast-forwarding",
  ASPLOS 2022*, [PDF](https://par.nsf.gov/servlets/purl/10323318): skip irrelevant substructures
  without parsing them, given the query.

For this plan:
- **The Need analysis (`fhirpath/needs`) is projection pushdown.** In phase 2, generalise it from
  "top-level keys one of which must be present" to a *projection*: a trie of the paths a program
  can read (with choice members, `_key` siblings and "everything below" for `children()`,
  `descendants()`, `repeat`, `resolve()`, `%resource` passed to the terminology). It serves three
  consumers: skipping (today's use), lazy reads (the Racket lazy node already reads field by
  field), and a native parser that indexes or materialises only the projected paths.
- **NOW**: the IR's `nav`/`each` access the input only through an abstract Input protocol
  (look up a JSON key on an object, iterate an array, read a primitive and its `_key` sibling, the
  `resourceType`). The reference back end implements it on today's lazy nodes; no IR form or
  catalogue entry may assume `hasheq` or the `fhir` struct.
- **LATER (native)**: raw bytes + a structural index (simdjson-style) + the projection. On-Demand's
  forward-only rule does not fit programs that read keys out of document order (FHIRPath reads
  `code` before `value` whatever the JSON order) — use an index (Mison) or a small tape of the
  projected keys rather than pure streaming. Measure first: FHIR resources are typically a few KB,
  where a full DOM parse in Rust is microseconds; projection pays most on large Bundles, MIMIC-sized
  patients and NDJSON bulk loads.
- **Schema-specialised parsing** (a parser generated from the StructureDefinition: known keys,
  known primitive types): **LATER, maybe**; the type information is in the IR, but the gain over
  an index plus projection is unproven for small documents.

### 8. Validation as compilation

- *Viotti & Mior, "Blaze: compiling JSON Schema for 10× faster validation", PVLDB 19 (2025)*,
  [arXiv 2503.02770](https://arxiv.org/abs/2503.02770),
  [PVLDB PDF](https://www.vldb.org/pvldb/vol19/p279-viotti.pdf): schemas compiled ahead of time to
  a flat instruction representation run by a tight evaluator; reported orders of magnitude over
  other validators in some cases (authors' claim; an Oracle benchmark found it fastest on about a
  third of shared cases, [report](https://blogs.oracle.com/developers/schemabench-fast-validator-benchmark-report)).
- *Ajv* compiles a schema to a JavaScript function (code generation, cached; "standalone" mode
  emits a module) — [ajv.js.org](https://ajv.js.org/) (README mirrored at
  [chromium.googlesource](https://chromium.googlesource.com/devtools/devtools-frontend/+/HEAD/node_modules/ajv/)).
- *Attouche, Baazizi, Colazzo, Ghelli, Sartiani, Scherzinger, "Validation of modern JSON Schema:
  formalization and complexity", POPL 2024*, [arXiv 2307.10034](https://arxiv.org/abs/2307.10034),
  DOI 10.1145/3632891: validation is PSPACE-complete in general (dynamic references), polynomial
  for a fixed schema.
- Counting and unordered content in tree languages: *Seidl, Schwentick, Muscholl, "Numerical
  document queries", PODS 2003* (Presburger tree automata) — the theory for "slice A 1..1, slice B
  0..*" style constraints.

For this plan (phase 5, with one NOW item):
- **Agree** with compiling a snapshot into a check-program and with handing subtrees back to the
  runtime (`(call OpId …)`) while lowering in steps — Blaze and Ajv are existence proofs that the
  compiled form is where the speed is, and both started from a tree-walking validator.
- **Add two modes** to check-programs: *report* (every issue with both locations — what users get)
  and *decide* (a Boolean, stop at the first failure). Slice membership ("is this entry of slice
  X?"), `conformsTo`, profile discriminators and "does the target meet the profile" (resources
  inside resources) ask *decide*, and short-circuit freely; Blaze's large wins are largely this
  mode. Generate both from one check-program. **NOW** only as a note in §3.3; **phase 5** to build.
- **Slicing is classification, not search.** With value/pattern discriminators the pinned values
  are known when compiling, so each entry is classified by a hash lookup (or a short decision tree
  for several discriminators) instead of testing every slice; three-valued membership (`'unknown`)
  is an extra leaf. Min/max per slice are counters. `rules: closed` is "classified as none". Only
  `ordered: true` slicing needs more: the sequence of slice names must match a regular language —
  compile it to a DFA. Presburger/tree automata are **NOT** needed: FHIR's constraints are counts
  per slice plus optional order, which counters and a DFA decide.
- **Order checks by cost and dependency** (Blaze): cheap structural checks first in *decide* mode;
  invariants (FHIRPath) last. In *report* mode order must not change which issues are reported, and
  issue order is part of the gate ("every issue's path and location unchanged") — so the report
  mode keeps the walker's order.
- Complexity: FHIR profiles have no dynamic references; a fixed profile is polynomial, so the
  compiled program's cost is linear in the resource times the profile — no surprises expected.

### 9. Testing several back ends

- *McKeeman, "Differential testing for software", Digital Technical Journal 10(1), 1998, pp.
  100–107* (bibliographic record; I found no stable online copy — see
  [Wikipedia's reference](https://en.wikipedia.org/wiki/Differential_testing)).
- *Yang, Chen, Eide, Regehr, "Finding and understanding bugs in C compilers" (Csmith), PLDI 2011*,
  [PDF](https://www-old.cs.utah.edu/~regehr/papers/pldi11-preprint.pdf): generate programs that
  avoid undefined behaviour, so any disagreement between compilers is a bug.
- *Livinskii, Babokin, Regehr, "Random testing for C and C++ compilers with YARPGen", OOPSLA 2020*,
  [PDF](https://users.cs.utah.edu/~regehr/yarpgen-oopsla20.pdf), DOI 10.1145/3428264: generation
  policies that steer programs towards optimisation opportunities.
- *Le, Afshari, Su, "Compiler validation via equivalence modulo inputs", PLDI 2014*, DOI
  [10.1145/2594291.2594334](https://doi.org/10.1145/2594291.2594334): mutate code not executed on
  an input; outputs must not change.
- *Rigger & Su, "Finding bugs in database systems via query partitioning" (TLP), OOPSLA 2020*, DOI
  [10.1145/3428279](https://doi.org/10.1145/3428279): a predicate is TRUE, FALSE or NULL for every
  row, so `Q where p ∪ Q where not p ∪ Q where p is null = Q`; 77 logic bugs found in mature DBMSs.
- *Claessen & Hughes, "QuickCheck: a lightweight tool for random testing of Haskell programs", ICFP
  2000*, DOI [10.1145/351240.351266](https://doi.org/10.1145/351240.351266): generators and
  shrinking.
- *Pnueli, Siegel, Singerman, "Translation validation", TACAS 1998*; *Necula, "Translation
  validation for an optimizing compiler", PLDI 2000*, DOI
  [10.1145/349299.349314](https://doi.org/10.1145/349299.349314): check each compilation, not the
  compiler.
- Test-case reduction: *Zeller & Hildebrandt, "Simplifying and isolating failure-inducing input",
  TSE 28(2) 2002*, DOI [10.1109/32.988498](https://doi.org/10.1109/32.988498); C-Reduce (Regehr et
  al., PLDI 2012) for programs.

For this plan:
- **Agree** with one harness, all back ends, whole answers compared (§7). That is differential
  testing, and the family's planted-slip habit is mutation testing of the harness.
- **Add generated programs** (Csmith/YARPGen): an IR program generator driven by the catalogue's
  signatures, cardinality contracts and effects (that is what makes generated programs
  *well-defined*: no clock, no `trace`, no terminology unless stubbed), over resources generated
  from StructureDefinitions (the parser work already has seeded generators). The corpora are biased
  towards what published guides write; generated programs reach operator combinations no guide
  uses. Phase 1: generate FHIRPath *ASTs* (a generator exists for parser testing; extend it to
  well-typed expressions) and compare old evaluators with IR back ends; phase 2: generate IR.
- **Add a three-valued partitioning oracle** (TLP) — almost free and aimed at exactly what IR
  passes will get wrong: for any collection `X` and predicate `p`,
  `X.where(p) | X.where(p.not()) | X.where(p.empty())`, as a multiset, equals `X` (when `p` is
  singleton-valued per item and cannot raise), and analogous identities for CQL `where` with
  `is null`, and for views' `where`. Needs no expected answers, so it runs over every generated
  program.
- **EMI-style** checks for passes that remove code: dead-branch elimination and Need-based skipping
  must give the same answer when the skipped branch is replaced by anything well-typed.
- **Translation validation per pass** is already the plan's phase-2 gate ("the program with and
  without it"); keep it per pass, per program, in the harness.
- **A reducer**: when a generated program disagrees, shrink it (ddmin over the IR tree, plus
  QuickCheck-style shrinking of the input resource) before reporting; otherwise generated failures
  are unreadable.
- **Error comparison policy**: decide now (rec. 4) whether a back end must reproduce the reference
  error *message* or only that an error of the same kind occurred at the same point. The family's
  standard (messages are part of the product) argues for the message; then the harness compares
  messages and every pass that may change which error is raised first is illegal.

---

## (c) What to adopt

### NOW — design rules for phases 0–1

1. **Locations are a field.** Every Core node has a `loc` field (`#f`, a srcloc, or `(fused loc
   …)`); no `(src …)` wrapper form. Serialised with the node. Passes that build a node from others
   fuse their locations. (MLIR `Location`.)
2. **Levels with verifiers.** The IR is defined as named levels, each a grammar (prefab structs
   plus a data definition) and a verifier generated from it and the catalogue (arity, laziness,
   argument types where typed, bound variables in scope, effects legal at that level). Phase 0
   ships Core and its verifier; the harness runs the verifier on every lowered and every passed
   program. Low is reserved, not designed. (Nanopass, MLIR.)
3. **Catalogue entries carry traits**, beyond the plan's §3.4: `propagates` (`empty`, `null`,
   `none`), per-argument and result cardinality (`one`, `opt`, `many`) with what happens on
   violation (`raise`, `empty`), `may-raise` and its causes, `order-sensitive`, and for folds the
   monoid (`unit`, `combine`, `absorbing`, `commutative?`). The Need analysis's `strict-call?` list
   becomes a query on `propagates`.
4. **The error rule is written down in phase 0**: the reference evaluation order is the tree
   walker's; a pass or back end may skip or reorder evaluation only of subexpressions whose
   inferred effects are `pure` and not `may-raise`; the harness compares error messages. (Effect
   inference itself is phase 2; phase 1 does no such optimisation.)
5. **`each` Kinds are monoid folds** in the reference semantics: `map`, `filter` → list;
   `exists` → `or` with absorbing `true`; `all` → `and` with absorbing `false`; `aggregate` → user
   monoid. Ordered (list) monoid by default. Phase 1 implements them directly; phase 2 normalises.
6. **Input is abstract.** `nav`, `children`, `descendants`, choice members and primitive access go
   through an Input protocol (key lookup, array iteration, primitive and `_key` sibling,
   `resourceType`); nothing in the IR or the catalogue names `hasheq`, jsexpr or the `fhir` node.
7. **Variables are resolved to slots** by a Core pass (lexical addressing: depth, index) before any
   back end; closures index a vector, never look up a name. (Needed by the Rust VM too.)
8. **The closure compiler is written as a staged interpreter**: each clause does all
   program-dependent work (operator lookup, arity, literal parsing, slot, key, choice set, static
   verdict) before returning its closure, and the closure does only data-dependent work — so the
   phase-8 Chez back end is the same structure emitting syntax. Caches are keyed by the program
   object the back end was given (passes run once, at lowering time, never per evaluation — the
   fml lesson about new ASTs defeating identity caches).
9. **Back-end outputs go to a sink.** `run : Input Sink -> Void` (with a list-collecting sink as
   the convenience); `Compiled` holds its `run` in a box so an `auto` back end can swap tiers later.
   Add per-op fallback for in-process back ends (call the reference implementation) beside the
   plan's whole-program `supports?`.
10. **Truth values are explicit**: `where`/`if`/`all` test for `[true]` (FHIRPath) or `true`
    (CQL) through catalogue ops; no host-boolean coercion in a back end.
11. **Harness inputs may be generated**: the harness takes (program, input) pairs from corpora *or*
    generators; add the TLP partitioning check for `where` over the existing corpora in phase 1
    (no expected answers needed).
12. **Keep** from the plan: initial (data) IR, first-order and defunctionalised (no lambdas; the
    catalogue is the function space), direct style with `let`, `coll`/`opt` separate, prefab +
    `fasl` + JSON serialisation with `ir-version`, the 5% speed gate.

### LATER — by phase

- **Phase 2**: effect inference per expression; comprehension normaliser and fusion (ordered,
  effect-guarded, absorbing-element early exit); the Need analysis as a projection trie; Boolean
  rewrite rules checked exhaustively over {empty, [true], [false], several, error}; per-pass
  translation validation; an IR program generator and a reducer; decide on the Racket nanopass
  library for passes.
- **Phase 3 (views)**: Rows as a normalised comprehension → one loop nest pushing rows to the sink
  (produce/consume).
- **Phase 5 (validation)**: *report* and *decide* modes from one check-program; slices compiled to
  classification (hash on pinned values, decision tree for several discriminators, counters, DFA
  only for ordered slicing); cheap-first ordering in *decide* mode only.
- **Phase 6 (CQL)**: unnesting of `with`/`without … such that` into hash semijoins on equality;
  subject-level region/lifetime for memoised definitions.
- **Phase 8 (Chez)**: the staged closure compiler emitting syntax (LB2-style single pass), split
  under `PLT_CS_COMPILE_LIMIT`; an `auto` tier (closures first, Chez after N inputs, Umbra-style),
  measured on the three benches the plan names.
- **Native (Rust VM and after)**: Low level = ANF with join points and explicit regions (program,
  subject, resource) and explicit `export`; bump arenas; mutation for FML targets; input from raw
  bytes with a structural index restricted to the projection; copy-and-patch or Cranelift as the
  fast native tier; type-feedback from the closure tier only if `dyn` steps show in profiles.

### NOT — and why

- **Sea of nodes**: V8 is leaving it; small, effect-ordered programs gain nothing and lose
  printability.
- **CPS as the IR**: no first-class control in any of the six languages; ANF + join points covers
  the low level.
- **Truffle/Graal or general deoptimisation**: JVM-bound; static types from the front ends cover
  most of what speculation would.
- **Equality saturation (egg/egglog) now**: few interacting rules, and most "obvious" laws are
  false under Kleene logic and ordered collections; revisit only if a large interacting rule set
  appears.
- **Finally-tagless as the IR's representation**: passes, printing and serialisation need data;
  use the idea only inside back ends.
- **Tree/Presburger automata for slicing**: counters + hash classification + a DFA for ordered
  slicing decide FHIR's constraints.
- **Region inference or reference counting in the native runtime** (for now): three static
  lifetimes suffice; Perceus/FP² only if cross-resource sharing without a static owner appears.
- **A vectorised/batch back end**: heterogeneous nested resources fit resource-at-a-time compiled
  execution better; keep as the fallback idea if phase 8's code generation disappoints on search
  indexing.
