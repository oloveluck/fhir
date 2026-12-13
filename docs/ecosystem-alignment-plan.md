# Aligning the languages with the FHIR ecosystem: a plan

Written 2026-12-12. It follows the family's rules: measure first, a third party's truth for every
phase, a decision point where an idea may be dropped. **Built so far: phases A, B, C and E** (each
has an "As built" paragraph below); everything else is a plan.

## 0. The goal, and how we will know

Two end states, each measurable.

- **G1. An agent writes a whole application in the FHIR languages.** No program beside the guide.
  Measured on the material of the value experiment I (`fhir-examples/value-experiment/ig-driven/`):
  requirements with rules of one record, across records, queries and lives, judged by scenarios of
  HTTP requests. A new arm, "guide only", on the two use cases already run and then on the four
  nobody has seen. The protocol's bars stand: right more often than the hand build by five points,
  or not worse by three at two thirds of the cost.
- **G2. A published guide compiles to an application.** `raco fhir-server serve-ig <guide>` answers
  every operation, form and rule the guide defines. Measured on guides other people wrote (section
  3), held to the guides' own examples and to a reference engine's answers.

In the pilot of I every developer on the toolkit route wrote a guide AND a program in front of the
generated server, because a guide could not state a rule across records or compute an answer. FHIR's
answer to that is its Clinical Reasoning module. This plan is that module, built on the engines.

## 1. The model FHIR already defines

Every Clinical Reasoning operation has one shape:

    a definition (by canonical) + a subject + parameters
      + where data, content and terminology come from   ->   resources

Three abstractions carry it:

- **Expression** (a datatype): a language and a text, or a reference to a named expression of a
  Library. It is the one place logic plugs into any definition: a measure's population, a plan's
  condition, a form's calculated value, a trigger's condition.
- **Library**: the module. Its content (source and compiled forms), its parameters (what goes in,
  what comes out), its data requirements (what it reads), its dependencies.
- **The definitions that use them**: Measure, PlanDefinition, ActivityDefinition, Questionnaire,
  SubscriptionTopic. Each is data with Expressions in it; an operation evaluates it for a subject.

And one rule: an evaluation proposes and never writes. `$apply` answers requests with the intent
"proposal". Our IR has no write effect either, and the workspace already separates stage from
commit. That stays.

## 2. Where the family stands

| Layer | FHIR artifact | Language | Engine | State |
|---|---|---|---|---|
| Data model | StructureDefinition | FSH | validator | done |
| Vocabulary | ValueSet, CodeSystem | VCL, FSH | terminology service | done |
| Logic | Library | CQL, FHIRPath | CQL and FHIRPath engines | engines done; the Library is partial (below) |
| Transformation | StructureMap | mapping language | map engine | done |
| Output | ViewDefinition | `.sof` | view engine | done |
| Output | Measure | none (FSH instance) | `$evaluate-measure` | proportion scoring only |
| API | CapabilityStatement, OperationDefinition | capability language, FSH | generated server | done; no operation computed from a guide |
| Lifecycle | CRMI | `sushi-config.yaml` | store as repository | `$resolve`, `$data-requirements`, pins, export |
| Expression | the datatype | — | none | each engine reads its own strings |
| Behaviour | PlanDefinition, ActivityDefinition | none | none | not built |
| Input | Questionnaire (SDC) | none | none | not built |
| Events | TriggerDefinition, SubscriptionTopic, CDS Hooks | none | none | not built |

The Library today: `text/cql` content, `relatedArtifact`, `dataRequirement`. Not written:
`application/elm+json`, `parameter`. Not possible: running a Library from its ELM (there is no
reader of ELM JSON). The IR's library-program holds definitions, functions and parameter defaults;
the `using`, includes, terminology and context stay in the ELM.

## 3. What published content uses

Counted on 2026-12-12 over seven guides fetched from packages.fhir.org, by fhir-examples'
`ecosystem/census.rkt` (its test holds every number here). This is what sets the scope: build what
content uses, in the order it uses it.

| Guide | Libraries | Plans | Activities | Measures | Questionnaires | Expression languages (count) |
|---|---|---|---|---|---|---|
| CQL IG 2.0.0 (`hl7.fhir.uv.cql`) | 13 | – | – | – | – | – |
| CPG 2.0.0 (`hl7.fhir.uv.cpg`) | 21 | 38 | 50 | 4 | 5 | `text/cql` 163, `text/cql-identifier` 12, `text/cql-expression` 5 |
| SDC 4.0.0 (`hl7.fhir.uv.sdc`) | 1 | – | – | – | 38 | `text/fhirpath` 165, `application/x-fhir-query` 6, `text/cql` 1 |
| CDC opioid CDS (`fhir.cdc.opioid-cds-r4` 2022.1.0) | 28 | 13 | 4 | – | – | `text/cql.identifier` 17 |
| WHO immunizations (`smart.who.int.immunizations` 1.0.0) | 279 | 138 | 3 | 41 | 10 | `text/cql-expression` 959, `text/cql-identifier` 857, `text/fhirpath` 28 |
| CQF Measures 5.0.0 (`hl7.fhir.us.cqfmeasures`) | 36 | – | – | 21 | – | `text/cql-identifier` 180 |
| Subscriptions backport 1.1.0 | – | – | – | – | – | 14 notification Bundles |

What the count says:

- **Five spellings, three languages.** `text/cql-identifier` (also written `text/cql.identifier`),
  `text/cql-expression` (also the older `text/cql`), `text/fhirpath`, and a few
  `application/x-fhir-query`. Nothing else occurs.
- **Nearly every Library carries its CQL, its ELM, its parameters and its data requirements.**
  363 of the 378 Libraries have `text/cql`; ELM is beside it as XML, JSON or both; 359 state
  `parameter`. Two Libraries carry ELM without their CQL. So writing ELM and parameters is what
  everyone publishes; reading ELM serves other people's content rarely.
- **Plans are event-condition-action rules.** 182 of 189 PlanDefinitions are `eca-rule`. Their
  triggers are `named-event` (15, the CDS Hooks hooks) and `periodic` (9). No data trigger occurs.
- **Forms are FHIRPath.** In SDC the expressions are initial values (54), template and definition
  extraction (52 and 42), calculated values (10), population contexts (8).
- **One published guide holds every layer.** WHO's immunization guide has libraries, plans,
  measures, questionnaires with responses, and 16 StructureMaps, five of them wired to forms for
  extraction. It is the whole-application corpus for G2.
- All of it is FHIR R4.

## 4. Principles

1. **FHIR's abstractions are the seams.** Expression, Library, DataRequirement and the evaluation
   context become first-class values in the foundation. No engine keeps a private reading of them.
2. **Every operation is the published one.** Built on its OperationDefinition from its package, as
   `$evaluate-measure`, `$transform` and `$resolve` are today.
3. **Evaluation proposes; a commit writes.** No write effect in the IR. Requests come out as
   proposals; the store's transaction and its Provenance are where they become facts.
4. **A third party's truth for every phase,** committed before our engine is asked: the guides' own
   examples, and a reference engine run case by case (the method of experiments V and H).
5. **Make the resource run before inventing syntax for it.** Plans, forms and measures are authored
   as FSH instances first. A new language is a decision taken on measurements (phase J).
6. **Where the standard has no construct, say so.** Two were thought known (section 7); both
   turned out to have a published construct in the extensions package, found only when the claim
   was checked against it. "The standard has no construct" is checked against the packages first.
7. **Everything a package states is generated** (added 2026-12-13, the owner's rule: "It's the
   core point of the library to have everything spec driven"): definitions, extensions, profiles,
   code sets, the server statement, search parameters. Hand-written code is what prose says, and
   names the rest through the generated modules; a test fails on a published url or code typed
   as text (`fhir/tests/spec-driven-test.rkt`).

## 5. Phases

Each phase: what is built, what it is held to, and what decides whether it stays.

### A. The oracles and a reference engine

No engine code. The cost of every later phase is set here.

- Fetch and pin the guides of section 3 (`raco fhir fetch`, SHA-1 checked), into fhir-examples'
  `ig-servers/packages` as the others are.
- The reference: `org.opencds.cqf.fhir:cqf-fhir-cr` 4.17.0 (Maven Central; the engine behind HAPI's
  clinical reasoning operations), driven as a library through a bridge that only calls and prints.
- Case sets by operation: each guide's published examples, and each changed in one way (a
  condition's data removed, a parameter left out, an answer changed).
- **Decision.** If the reference cannot be run offline here (its classpath is large and the disk is
  small), truth is the guides' own examples plus the expected outputs in the reference's test
  fixtures, and each phase says which it had.

**As built (2026-12-12).** The seven guides are fetched and pinned (fhir-examples'
`ecosystem/guides.rkt`, `ig-servers/packages.lock`), and section 3 is counted by committed code.
**The decision: the reference runs here.** `cqf-fhir-cr` 4.17.0 as a library, 130 jars (222 MB)
from Maven Central, offline once fetched, all six operations callable through a bridge that only
calls and prints (fhir-examples' `ecosystem/reference/`, `reference.rkt`). Its README lists what to
know before trusting an answer. In short: it is a reference for CDC's and WHO's content and the CQL
IG; it finds none of CPG's Libraries (it looks a Library up by a naming convention CPG's do not
follow), so for CPG the guide's own worked examples are the truth; for forms it is evidence only
where it answers (it compiles FHIRPath as CQL and never runs `x-fhir-query`); and its errors arrive
as answers, to be looked for before values are compared. **Not as planned:** the case sets are not
made here. Each is made at the start of its operation's phase, its truth committed before this
toolkit is asked.

### B. The seam: Expression and Context

- `fhir/expression`: a table of evaluators by language. `(evaluate-expression expression context)`
  answers values. A language's package registers its evaluator, so the foundation depends on none.
  `text/fhirpath` is FHIRPath's procedure; `text/cql-identifier` a definition of the Library the
  definition names; `text/cql-expression` an ad-hoc expression with those libraries included;
  `application/x-fhir-query` a search of the data source. The two older spellings are aliases.
- `fhir/context`: one value for subject, parameters, data, content, terminology and the clock.
  Today's parameters (`current-data-source`, the registry, the resolver) become its parts.
- `cql/measure` reads its criteria through the seam.
- **Held to:** every measure floor unchanged (QI-Core 188/190, eCQM 71/76, the measure server
  60/65); and a census test: every Expression of the section 3 guides finds an evaluator and
  compiles (about 2,400 expressions).
- Small. Everything after depends on it.

**As built (2026-12-12).** `fhir/expression` and `fhir/context` in the foundation;
`fhirpath/expression` and `cql/expression` register their evaluators and are loaded by name;
`application/x-fhir-query` is the foundation's own. `cql/measure` asks a population's criteria
through the seam: the eCQM corpus's 80 reports are byte-identical, every measure floor is where it
was, and the evaluation is faster than before (138-153 ms for the 80, where it was 193-246).
Over the guides (fhir-examples' `ecosystem/census-test.rkt`):

| Guide | Expressions | Prepared | Not prepared |
|---|---|---|---|
| WHO immunizations | 1,844 | 1,844 | – |
| CPG | 180 | 78 | 96 need what applies them; 6 name a definition their Library lacks |
| CQF Measures | 180 | 143 | 20 name a definition their Library lacks; 17 name no Library |
| SDC | 172 | 167 | 2 call `weight()`; a typo; a query of another server; 1 names no Library |
| CDC opioid | 17 | 17 | – |

Every expression finds an evaluator. The 26 that name a missing definition were read one by one:
all are the guides' own (an example Measure naming `Denominator Exclusion` where its Library says
`Denominator Exclusions`; a Library that is one comment from its third line on). CPG's 96 are
ActivityDefinitions, which name no Library of their own and read `Patient`, `Encounter`, `code`:
names `$apply` gives them (phase G).

A name is only FOUND when an expression is prepared, so the guides' Libraries were also translated
whole: **359 of the 363 that carry their CQL translate with no error.** The four are this
translator's, and are phase C's first work: `context Immunization`, a context the FHIR model does
not declare (two of WHO's measure libraries), and a `Choice<CodeableConcept, Reference>` argument
given to a function that takes a `Concept` (two of CDC's).

**Not as planned:** a Context holds no clock or time zone (CQL's stay parameters of its own
package: nothing reads them through a Context yet), and a CQL value has no reading as FHIR JSON
(that reading is the CQL IG's mapping to Parameters: phase C). A function's name is recognised and
not applied (a measure observation: phase E).

### C. The Library as the module

- Write `application/elm+json` beside `text/cql`. Write `parameter`: each CQL parameter as `in`,
  each definition as `out`, with its type.
- **Held to the published Libraries:** for each of the 363 that carry their CQL, translate the CQL
  and compare our `parameter` and `dataRequirement` with the published ones, element by element.
  Differences sorted by cause, as the ELM corpus test sorts them.
- Library `$evaluate` and `$cql`, on the CQL IG's two OperationDefinitions, with its mapping from
  CQL values to Parameters (`cqf-cqlType`, `cqf-isEmptyList`). Held to the IG's examples.
- A reader of ELM JSON, so a Library runs from its ELM. Held to the corpora: each measure evaluated
  from the reference translator's ELM gives what it gives from the CQL.
- A DataRequirement answered by the store: type, code filter and date filter become a search, so a
  retrieve over a large store reads an index. Measured on the MIMIC store before it is kept.
- Our Libraries validate against the CQL IG's and CRMI's Library profiles.

**As built (2026-12-12).** cql's CLAUDE.md, "The Library as the module", has the code; fhir-examples'
`ecosystem/` the tests. In the plan's order:

| Item | Held to | Result |
|---|---|---|
| The four Libraries the translator refused | the guides' own CQL | 363 of 363 translate |
| `parameter`, `dataRequirement`, `relatedArtifact` written | the 363 published Libraries, entry by entry | `parameter` 5,609 the same, 35 in three named classes; `dataRequirement` 300 the same; `relatedArtifact` 1,659 the same; nothing under no class |
| `application/elm+json` beside the CQL | the CQL IG's and CRMI's Library profiles | nothing written is an error; one CQL and one ELM content in all 363 (75 as published) |
| CQL values as Parameters | the CQL IG's published example (46 definitions) | 39 identical, 1 differs in which entries carry the type, 6 the published result's own |
| `Library/$evaluate`, `$cql` | the reference engine, 594 cases, truth committed first | as first measured 8,530 of 9,051 values the same; after reading 8,557, and the other 494 each a named difference of encoding or clock; no error here |
| A reader of ELM JSON | this translator's ELM (round trip), the reference's 172 files, QI-Core's measures | 5,646 statements round trip; every file read; 3,020 definitions from the reference's ELM, 0 differ from the CQL |
| A Library run from its ELM | the CQL IG's and CDC's 36 Libraries, CQL taken out | 534 definitions the same as from the CQL |
| A retrieve by code answered by the store's index | measured first on the MIMIC-IV demo store; the eCQM and QI-Core corpora read both ways | a patient of 48,554 Observations: 1.3-2.1 s -> 0.21-0.26 s an evaluation; 2,051 definitions and 190 cases the same as read whole |

Reading the differences with the reference engine was the most productive hour of the phase: ten
things were this toolkit's, four of them defects of the CQL engine that no corpus here had shown
(an included library's own parameter default; the type of an instance built by a selector; a
`Ratio { … }` selector; equality of intervals with a closed bound that is not there) and one of
FHIRPath's shared date equality. The ELM reader's law found one of the translator (a property of a
list of tuples). The reference's ENCODING of values was not followed where it is not FHIR (an empty
string as nothing, a time as `@T10:00`, a null and an empty list inside a tuple written alike): the
guide's text and its published example decide the encoding, the engine the values.

**Not as planned.** The store answers a retrieve's type and CODE filter, not its date: CQL states a
date in the query's `where`, not in the retrieve, and a DataRequirement's date filter would have
to be read out of that condition. A Library held by its ELM answers its definitions by name; no expression is
read in it, and a CQL library that INCLUDES one published as ELM alone does not translate (that
needs the included library's declarations read from ELM). `Library.parameter` carries no
`cqf-cqlType` extension. A `#lang cql` module's registered Library and fhir-server's `.cql` loader
still make Libraries with the CQL alone (the workspace's, and the seam's `library-computed`, are
complete).

### D. The IR unit as a FHIR resource

The owner's wish that the IR be easy to represent as FHIR. Not on the path to G1 or G2; it runs
beside the others.

- The library-program made complete: `using`, includes, terminology, context; a retrieve as an IR
  form (it is an ELM node carried as a literal today).
- An IR unit to a Library and back, for all six program forms: header facts as FHIR elements, the
  program as one attachment of IR text, `derived-from` the resource it was compiled from. One law:
  the round trip is the identity.
- The operation catalogue as a CodeSystem (arity and effects as concept properties).
- A CQL dialect for `#lang fhir/ir`.
- **Decision.** If nothing reads an IR held in a Library (no second back end, no program kept
  between processes), stop after the header: the alignment is the value, the attachment is not.

### E. Measures, completed

- Scoring beyond proportion: ratio, continuous variable, cohort; stratifiers; supplemental data;
  subject-list and population reports. `cql/cqm` already computes these for QDM documents.
- `Measure/$data-requirements`, `$collect-data`, `$care-gaps`.
- **Held to:** more of `ecqm-content-qicore-2024` (four of its measures are vendored; take those
  with stratifiers and ratio scoring), WHO's 41 Measures, CPG's 9 MeasureReports.

**As built (2026-12-12).** cql's CLAUDE.md, "Measures, completed", has the code (`cql/scoring`,
`cql/measure`); fhir-examples' `ecosystem/` the tests. The plan said "more of" the 2024 eCQMs: all
71 were taken, with every test case.

| Item | Held to | Result |
|---|---|---|
| Ratio, continuous variable, cohort; episode-based populations; several groups; measure observations | MADiE's expected individual reports for 3,509 test cases of the 71 eCQMs | as first measured 2,906 the same (32 measures whole); after reading 3,378 (59 whole); the other 131 each under a class |
| Stratifiers, supplemental data, subject-list and population reports | the Quality Measure guide's conformance rules (written tests); the reference engine's summaries where it gives one | written; strata are held by written tests alone: ten of the 71 measures declare stratifiers, MADiE's expected reports state no stratum, and the reference engine writes strata of no count |
| `Measure/$data-requirements` | the effective data requirements each of the 71 Measures publishes of itself (1,773) | 1,407 the same; 180 published with more filters, 63 for a medication by reference; none on one side only |
| `$collect-data`, `$care-gaps` | FHIR R4's OperationDefinitions (written tests) | no third party's answers exist here for either |
| WHO's 41 Measures | the reference engine, 164 questions, asked first | 160 the same populations and scores; 4 one measure, named |
| CPG's 9 MeasureReports | the published reports | 6 the same; 3 the published library's own contradiction, named |

The eCQM cases did for the CQL engine what the reference engine's answers did in phase C: ten
defects of the engine and the translator that four vendored measures (188 of 190 cases agreeing)
had not shown — a query's `return` is distinct unless it says `all`; a precision on `overlaps`,
`meets`, `starts` and `ends`; a retrieve by profile keeps what the profile fixes (QI-Core's
"request" against its "request not to"); `Avg` and `Median` of quantities; and six more (cql's
notes).

**The reference engine is a weak reference for reports**, which section 7's second decision did
not foresee: asked for the 3,509 patients' individual reports it gives none for 753, MADiE's
populations for 2,528 and others for 228. MADiE's expected results, the content's own, are the
truth the phase rests on; the reference engine decided nothing against them.

**Two things left to the owner** (added to section 7): which rule compares a time written to the
second with one written to the millisecond (75 cases turn on it); and what a measure whose library
is in a context that is no patient's is evaluated over (WHO's IMMZIND44).

**Not as planned.** Composite scoring, a subject that is a Group or a Practitioner, and
`$care-gaps` as Da Vinci DEQM defines it (the R4 base operation is what is built) are not done.
`$collect-data` gathers by resource type, not by code filter. 43 cases cannot be decided at all: two
value sets their measures name are not in the content.

### F. Forms: Questionnaire and SDC

- The expression extensions, through the seam: `variable`, `initialExpression`,
  `calculatedExpression`, `enableWhenExpression`, `answerExpression`, `candidateExpression`,
  `itemPopulationContext`, `launchContext`.
- `$populate` (by expression, by observation link, by StructureMap).
- `$extract` (definition-based, template-based, StructureMap-based: the mapping language is there).
- `$assemble` (sub-questionnaires).
- A QuestionnaireResponse held to its Questionnaire: required, repeats, types, answer options,
  `enableWhen`. Truth: HL7's validator, case by case, as for profiles.
- **Held to:** SDC's 38 Questionnaires, 8 responses and 3 maps; WHO's 10 Questionnaires, 33
  responses and the five forms wired to StructureMaps; the reference engine.
- Rendering a form is not in this plan (section 8).

**As built so far (2026-12-13; F is not finished: `$extract` and `$assemble` are next).**

| | |
|---|---|
| What the guide's package states | generated from it (`raco fhir regen sdc`): its 7 OperationDefinitions, and a catalogue of the 53 extensions it defines and the 46 others its form profiles use or the code reads (43 read from the R4 core and extensions packages). The hand-written code names them through the generated modules |
| Coverage | `fhir/questionnaire/features`: a row for each of those 106 things — 31 done, 1 in part, 11 carried by another step, 36 not, 27 about showing a form |
| A response held to its form | in the validator. Against HL7's validator by the kind of rule broken, its verdicts committed first: 739 of 794 cases as first measured, 790 after reading (the other 4 it cannot decide offline); a second draw nobody had read: 606 of 611, then 608 |
| Assembly | `Questionnaire/$assemble` (sub-questionnaires with linkIdPrefix, library items, data elements). 28 cases beside CSIRO's `@aehrc/sdc-assemble` (a partial reference: one layout, no prefix): the same outcome on 16, every difference of outcome or fact under a named class; the guide's own example is not what its inputs assemble to (two defects of the published root, five of the published result) |
| Extraction | `QuestionnaireResponse/$extract`, the guide's four mechanisms (a StructureMap, observations, templates, definitions). 53 cases beside the third party that does each mechanism, answers committed first: HL7's StructureMap engine over WHO's 33 published responses and SDC's maps — none the same as first measured, 34 of 36 after four fixes in the mapping engine (the two others WHO's map writing a Quantity into a Quantity's number); CSIRO's template extraction — the same facts on the cases it does; cqf-fhir-cr — raises on 6 of 13 and extracts every coded item whatever the form marks, each difference under a named class |
| `Questionnaire/$populate` | the three mechanisms, initial values, calculated values; 53 published forms populated for a written patient. The reference engine's 23 answers: 21 the same, 2 one named difference; the guide's own map-based example: 7 of 11 published answers, the 4 others the publication's |
| `weight()` | in the FHIRPath engine |

The first cut wrote the extensions' urls and copied the OperationDefinitions by hand; the owner
asked why the package was not generating them, and it now does. What cannot be generated is what
the guide says only in prose (how a form is populated, how a response is held to its form): that
is the hand-written part, and the coverage table is the index between the two.

### G. Behaviour: `$apply`

- `ActivityDefinition/$apply`: the request resource its `kind` names, its fields carried over, each
  `dynamicValue` (a path and an Expression) set, its `transform` (a StructureMap) applied.
- `PlanDefinition/$apply`: applicability conditions, nested actions, definitions followed, the
  result as R4 writes it (a CarePlan and a RequestGroup) and as CPG's operation returns it (a
  Bundle); R5's RequestOrchestration after.
- **A prototype decides the shape.** The hypothesis: `$apply` is a composition, with conditions
  through the seam and dynamic values as the map engine's target writes, the action tree copied.
  A seventh IR program form is added only for something the composition is measured not to express.
- **Held to:** CPG (38 plans, 50 activities, 97 patients, with the Tasks and MedicationRequests its
  worked examples produce), CDC's 13 rules, WHO's 138, the reference engine.

**As built (2026-12-13).**

| | |
|---|---|
| What the guide's package states | generated (`raco fhir regen cpg`): CPG's two `apply` definitions and `$summary`, its 28 extensions, two its profiles use, and three of FHIR's own that applying writes. `fhir/reasoning/features`: 36 rows — 5 done, 31 not |
| An activity applied | the request of its `kind`: each structural element at the element the TYPE has for it, read from the type's own mapping to FHIR's Request pattern; the `transform`; the dynamic values written at their paths, each read through the seam |
| A plan applied | the applicable actions (conditions through the seam), each activity an option of the group, nested plans, goals; as R4 writes the result (a CarePlan) and as CPG's operation returns it (a Bundle) |
| The prototype's answer | a composition: no seventh IR program form |
| Beside the reference engine | 538 cases over CPG's, CDC's and WHO's plans, its answers committed first. As first measured, unread: 19,225 facts the same, 3,636 only here, 14,253 only there, no case the same. After reading: on the 170 activity cases and the 324 plan cases both sides decide, every difference under one of eleven classes that name what the engine does and what FHIR says |
| Where the reference cannot decide | 44 of CPG's 79 plan cases (it does not find CPG's Libraries). There CPG's own scenarios are the truth: its Library says which scenario proposes, and the plan proposes for that one and not the others |
| Beside CPG's 63 worked examples | written by hand at a later moment of each request's life: 456 facts the same, every other under one of six classes |
| What reading it found that was ours | five things: goals not made; a prohibition dropped on a Task; an element with no place dropped in silence; a patient's Tasks missing from in-memory data (so every CQL `[Task]` over a Bundle was empty); a CQL run-time error escaping every handler |

Not done: `cqf-expression` inside a definition's element; acting on selection behaviours;
`relatedAction` offsets; R5's RequestOrchestration; the operation's endpoints and prefetch.

### H. Events and decision support

- Triggers as content has them: `named-event` and `periodic`. And the store's own: a commit.
- CDS Hooks: `/cds-services` derived from the plans with named-event triggers; a hook call is
  `$apply` with its prefetch as the data; the answer as cards (the package
  `hl7.fhir.uv.cds-hooks-library` 1.0.1 is published for this and is to be read first).
- Subscriptions: SubscriptionTopic, with the backport's shapes for R4; a commit notifies.
- The loop an application runs: commit, triggers, `$apply`, proposals staged, accepted, commit.
  Each proposal names the definition that made it; the Provenance records who accepted.
- **Held to:** the backport's 14 notification Bundles, CDC's rules through their hooks, the CDS
  Hooks specification's examples.

**As built, first part (2026-12-13): CDS Hooks.**

| what | where | held to |
|---|---|---|
| the objects on the wire and each hook's context, GENERATED from the specification's tables | `fhir/codegen/hooks-spec.rkt` -> `fhir/reasoning/hooks/spec.rkt` (13 objects, 12 hooks) | the specification's own JSON examples: 25 contexts (5 named), 8 documents (3 named) |
| discovery, a hook call as `$apply`, the RequestGroup as cards | `fhir/reasoning/hooks.rkt` | FHIR R4's "CDS on FHIR" tables; CDC's 38 published requests |
| `/cds-services` | fhir-server `http/cds-hooks.rkt`; a server generated from a guide serves it | its test, through the HTTP layer |
| the Subscriptions backport's operations and extensions, generated | `fhir/subscriptions/backport/` | a fresh generation |

CDC's rules through their hooks: all 38 requests are requests by the generated tables and are
answered (one 412: a patient nobody holds). The decision — a card or none — is the expected one
on 22 of 36 as first measured and 24 after reading; each of the 12 others has a cause checked
against the published material (7: the record is not in the request and was on the authors'
server; 2: the request is not what its page describes; 2: the page excludes by a rule the
published Library lacks; 1: the response contradicts its page), none this toolkit's. One defect
found was the CQL engine's: a dose written `doseQuantity` read as null. The expected cards'
words are not held: 0 of 17 summaries occur in the published plans (they are of the 2016
rules). The reference engine has no CDS Hooks (its jar lacks them).

Departures from the plan as written: `hl7.fhir.uv.cds-hooks-library` holds nothing to read
(a code system, value sets); the specification's examples are held as examples of the
generated TABLES, there being no implementation at hand to ask. Still to do in H: subscriptions
(a commit notifies; the backport's 14 notification Bundles), periodic triggers, the loop.

**As built, second part (2026-12-13): subscriptions, triggers, the loop.**

| what | where | held to |
|---|---|---|
| the backport's profiles, generated: canonicals, and its Parameters profile (a notification's status) as data | `fhir/codegen/guide.rkt` -> `fhir/subscriptions/backport/profiles.rkt`; `fhir/kernel/parameters-profile.rkt` | a fresh generation |
| a Subscription read, a notification built | `fhir/subscriptions/notification.rkt` | the guide's seven R4 notification Bundles: 6 of 7 fact for fact as first measured, 7 of 7 after additional context; valid against the guide's profiles |
| a commit notifies; `$status`, `$events` | fhir-server `store/subscriptions.rkt`; `make-ig-server #:topics` | its tests, through a generated server's router |
| triggers as data; is a periodic one due | `fhir/reasoning/triggers.rkt` | CDC's 15 named events (each a hook of the specification), CPG's 9 periodic triggers (each decided) |
| what a plan proposed as a transaction | `fhir/reasoning/proposals.rkt` | its tests |
| the loop | fhir-server `tests/loop-test.rkt` | commit, event, `$apply`, proposals stored with ids of their own, one accepted with a Provenance; a periodic plan applied when due |

Departures from the plan as written. The "14 notification Bundles" are seven for R4 and the same
seven for R4B; the R4B ones use R4B's SubscriptionStatus resource, which this toolkit (R4B read as
R4) does not have, so seven are held. R4 has no SubscriptionTopic resource: a server's topics are
given to it as data (url, resource types, interactions). The loop is not a framework: which plan
answers which topic, for whom a periodic plan is applied, and what accepting does to a request are
the application's, because no published content says them — the toolkit gives the parts (the
event, the trigger's verdict, `$apply`, the transaction, the Provenance a write leaves) and a test
that runs them end to end. Not done: retries and queues, heartbeats and batching, other channels
than rest-hook, events kept across a restart, a scheduler, a `serve-ig` flag for topics.

**As built, third part (2026-12-13): subscriptions from the package, all of it.** The owner:
"Don't subscriptions also have an IG package? Is it being generated from there?" It has
(`hl7.fhir.uv.subscriptions-backport.r4` 1.1.0, vendored), and until this part only its
operations, extensions and profiles were generated: the codes (notification types, payload
content, channel types, statuses), a notification's `Bundle.type`, the topics, and the guide's own
server CapabilityStatement and SearchParameters were typed by hand or not used.

| what | where | held to |
|---|---|---|
| the guide's code sets, with a compile-time check; a profile's fixed values (`Bundle.type` is `history` because the notification profile fixes it) | `fhir/kernel/code-set.rkt`; `subscriptions/backport/codes.rkt`, `profiles.rkt` (`fixed:<id>`) | a fresh generation; a code its set lacks does not compile |
| a topic is R5's SubscriptionTopic resource (the backport's own model of one), its elements declared by R5's definition | `fhir/subscriptions/topic.rkt` | R5's StructureDefinition; R5's two published example topics |
| which write is an event: query criteria before and after, FHIRPath criteria, `canFilterBy`, `notificationShape` | fhir-server `store/subscriptions.rkt` | `tests/subscription-topics-test.rkt` (the published admission topic) |
| the server is held to the guide's own CapabilityStatement (imported), its four SearchParameters, topics advertised by the guide's extension | `subscriptions/backport/serving.rkt`; `store/ig-plan.rkt` `importing`; `store/ig-server.rkt` | `tests/subscriptions-ig-test.rkt`: the one requirement not met is `$get-ws-binding-token` |
| heartbeats; `serve-ig --topic <SubscriptionTopic.json>` | `subscriptions-heartbeat!`; `server-cli.rkt` | their tests; the command run |

Still not done: `max-count` batching, channels other than rest-hook, a topic's `eventTrigger`s,
retries, events kept across a restart.

### I. A guide compiled to an application (G2)

- `serve-ig` serves what phases C to H built, for the definitions the guide holds, and its gap
  report lists what it does not.
- An operation computed from the guide: an OperationDefinition the guide defines, answered by a
  Library's definition or a plan. The standard does not link the two (section 7).
- A rule across records that refuses a write (section 7).
- **Measured:** WHO's immunization guide served whole. Every example loads; every questionnaire
  populates and extracts as its published responses show; every plan applies for the guide's
  patients; every measure reports. Then CPG, CDC's guide and SDC. The number is unmet requirements
  and examples reproduced, as for US Core today.

**As built (2026-12-13).**

| what | where | held to |
|---|---|---|
| a guide that states no server, read from what it holds (types, the types its definitions read and make, operations); `--capability held` | fhir-server `store/ig-plan.rkt`, `store/ig-server.rkt` | `tests/held-guide-test.rkt`; four published guides |
| the operations of phases C to H served by a generated server, by name | `store/ig-server.rkt` `operation-modules` | the same |
| a held guide's definitions stored as published, the invalid ones listed | `load-ig-examples!` | each cause asked of HL7's validator |
| a store's definitions kept between requests until a write | `store/data-source.rkt` | `tests/kept-definitions-test.rkt`; 0.8 s -> 5 ms a `$apply` over WHO's guide |
| an operation's answer on the wire as the operation gave it | `capability/runtime.rkt`, `http/router.rkt` | `tests/answered-json-test.rkt`; the law below |
| the measurement | fhir-examples `ecosystem/served.rkt`, `served-test.rkt` | every call's answer beside the in-process operation's |

Measured over HTTP, for each guide's own patients (answered 200 of asked; every other answer has a
named cause):

| guide | stored | populate | extract | plans | activities | measures | Libraries |
|---|---|---|---|---|---|---|---|
| WHO immunization | 748 (47 as published though invalid) | 20/20 | 31/33 | 276/276 | 6/6 | 41/41 | 279/279 |
| CDC opioid rules | 131 (1) | — | — | 13/13 | 4/4 | — | 27/28 |
| Clinical Practice Guidelines | 572 (2 examples refused) | 10/10 | 3/3 | 76/76 | 100/100 | 4/4 | 20/21 |
| Structured Data Capture | 201 | 38/38 | 5/8 | — | — | — | 1/1 |

Every answer but one is, fact for fact, the in-process operation's (which phases C to G hold to
third parties); the one is a query's refusal worded by who was asked. What the walk found that
was this toolkit's: a request re-read every definition (two orders of magnitude of its time),
an answer lost on the wire what the server's types do not hold, a validator false positive on
references inside a Bundle's entry, and `$extract` not finding a form its response contains.

Departures from the plan as written: "every questionnaire populates and extracts as its
published responses show" is held as answered-and-equal-to-in-process (the content of an
extraction is phase F's comparison with HL7's engine); the "number of unmet requirements" is
empty by construction for a guide that states no server, so the gap report lists instead the
operations the guide itself defines that nothing implements (SDC 4, CPG 1). NOT built: the two
conventions of section 7, item 3 (an operation a guide defines computed from its logic; a rule
across records that refuses a write) — they are the owner's to decide and nothing was invented.

**As built, later the same day: both are published constructs, and are served.** Checked
against the extensions package (which the claim "the standard has no construct" had not been):
`targetConstraint` ("a constraint that is enforced on instantiated (or target) resources": a key,
a severity, an Expression in any language, human words) and `cqf-library` with `cqf-expression`.

| what | where | held to |
|---|---|---|
| a write is held to the target constraints of the definition it instantiates; a CQL constraint is asked of the patient's records as they would stand | `fhir/reasoning/constraints.rkt`; fhir-server `store/ig-server.rkt` `constraint-errors` | `tests/guide-rules-test.rkt`: one open referral a patient, alone and in a transaction |
| an OperationDefinition that names a Library (`cqf-library`) is served with no handler: each output the Library's definition of its name, or the one its `cqf-expression` names | `fhir/reasoning/defined-operation.rkt` | the same test: `$open-referrals` |

Both are generated definitions of the CPG target (`also`), read by `ext:…`. Not done: a
constraint inside an action or an item; a type with no element or workflow extension that says
what a resource instantiates.

### J. The agent's side (G1)

- The workspace knows the new artifacts: `check`, `run` and `explain` for a plan, a form and a
  measure; problems positioned in the FSH that wrote them; a guide page for each.
- `app-guide.md` rewritten: where each kind of rule goes, now that every kind has a place.
- **The measurement:** experiment I again with the arm "guide only". First the two use cases
  already run (a pilot, after phase G), then the four unseen ones, sealed.
- **New languages, decided here.** Published plans, forms and measures of section 3 measured as
  FSH instances against a candidate syntax, in tokens and in an agent's errors
  (`dsl-sizes.rkt`, the spec bench). A language is written only where that shows a gain.

**As built, first part (2026-12-13): what does not wait on a decision.** The workspace's side
of the loop — `apply` keeps what an operation made as a result (`result://apply`), `stage
result=…`, `commit` with who accepted (fhir-mcp `tests/plan-loop-test.rkt`); `$apply` takes its
plan by name; a write to a generated server is validated with the server's own definitions in
reach (a response held to its form); `app-guide.md` says where each kind of rule goes. NOT done:
`check`, `run` and `explain` of a plan, a form and a measure as workspace verbs of their own (they
are FSH instances, checked as such, and applied with `apply`); the measurement (experiment I with
the arm "guide only") and the decision on new languages. The measurement no longer waits on a
decision: a guide can state a rule across records and an operation of its own (phase I, "later
the same day"), which is what the pilot's developers wrote a program for. It costs agent
sessions, so it is stated in the experiment's protocol before it is run.

## 6. Order and size

    A  ->  B  ->  C  ->  E, F, G (independent of one another)  ->  H  ->  I  ->  J
                   \->  D (beside them)

J's pilot can run as soon as G exists.

| Phase | Size | Why |
|---|---|---|
| A | medium | fetching is small; the reference engine's bridge is the risk |
| B | small | a table and a struct; one consumer moved |
| C | medium to large | ELM reader, parameters, two operations, the store's search |
| D | medium | a design change to the library-program |
| E | medium | the scoring exists for QDM |
| F | large | three extraction methods, two population methods, many extensions |
| G | large | the semantics are spread over two guides and a reference implementation |
| H | medium | three small protocols over `$apply` |
| I | medium | wiring, plus the two conventions |
| J | medium, plus runs | the experiment's harness exists |

## 7. Decisions that are the owner's

1. **R4 first.** All the content of section 3 is R4. R5's shapes (RequestOrchestration,
   SubscriptionTopic as a resource) follow.
2. **The reference engine.** `cqf-fhir-cr` plays the part HL7's validator and SUSHI play elsewhere.
   Where it departs from the specifications, the specification wins and the departure is named.
3. **(Closed, 2026-12-13: neither needed a convention.)** The standard HAS both constructs, in
   the extensions package: `cqf-library`/`cqf-expression` on an OperationDefinition, and
   `targetConstraint` on the definition a resource instantiates. Both are built on those (phase
   I). What was proposed, kept for the record — two conventions of our own, because the standard
   was thought to have no construct:
   - which logic answers an operation a guide defines. Proposed: the OperationDefinition names a
     Library and a definition through an extension, as CRMI's artifacts name theirs.
   - a rule across records that refuses a write. Proposed: a PlanDefinition triggered by the write,
     whose applicable action carries an OperationOutcome; the server answers 422 with it.
4. **Forms are computed, not drawn.** A renderer (LHC-Forms, for one) shows a Questionnaire; this
   plan answers `$populate` and `$extract` and checks responses.
5. **How far D goes** (its decision point).
6. **A time to the second beside a time to the millisecond** (from phase E). CQL's text says the
   two are one precision, so the comparison is decided; HL7's test suite and the reference engine
   answer null; MADiE's engine, whose expected results the published measures carry, decides it.
   cql follows the suite (six of its tests turn on it) and 75 of the 3,509 published cases then
   differ; `CQL_SUBSECOND=combined` is the other rule. One of the two has to be the default.
7. **A measure whose subject is no patient** (from phase E): WHO's IMMZIND44 counts immunization
   events, its library in `context Immunization`, its Measure stating no subject type. Proposed:
   the library's context is the measure's subject type when the Measure states none.

8. **An activity's `product` on a request with no product** (from phase G). CPG's definitions give
   the activity's TYPE as `code` (`order-service`) and the service as `product`; its worked
   examples write the product as the ServiceRequest's code. FHIR maps the activity's code to the
   request's. Both engines follow FHIR; here the product is said to have no place. Following CPG's
   examples would be a rule for CPG's profiles alone.
9. **A condition that cannot be asked** (from phase G): the action is left out and the answer says
   why. The reference engine lists the action with its condition marked unknown and makes nothing
   for it.

## 8. Not in this plan

- Authorization (SMART App Launch).
- ELM as XML: every Library that has it also carries its CQL.
- Drawing a form or any other user interface.
- Evidence, EvidenceVariable and the research resources.
- Languages for plans, forms and measures, until phase J's measurement.

## 9. Next step

Phases A, B, C, E, F, G, H and I are done. What F leaves is in `fhir/questionnaire/features` (36
rows that say "not"); what G leaves is in its table above and in `fhir/reasoning/features`; what H
leaves is in `fhir/reasoning/hook-features`, `fhir/subscriptions/features` and its two "As built"
sections; I is done (the two things a guide could not say are said with published extensions).
J is begun (the workspace's side of the loop, `app-guide.md`); its measurement — experiment I
again with the arm "guide only" — is the next step: protocol entry first, then the two use cases
already run as a pilot. D runs beside them and is the owner's to weigh: its "Decision" stands.
