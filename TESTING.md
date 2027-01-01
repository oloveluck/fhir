# Testing fhir

Every suite is vendored with its source and license (a `SOURCE.txt` beside it) and gated by a floor
that only rises. The languages' own suites are in their repositories: [fsh](https://github.com/oloveluck/fsh/blob/main/TESTING.md),
[cql](https://github.com/oloveluck/cql/blob/main/TESTING.md), [fml](https://github.com/oloveluck/fml/blob/main/TESTING.md),
[vcl](https://github.com/oloveluck/vcl/blob/main/TESTING.md), [fhirpath](https://github.com/oloveluck/fhirpath/blob/main/TESTING.md),
[ucum](https://github.com/oloveluck/ucum/blob/main/TESTING.md),
[sql-on-fhir](https://github.com/oloveluck/sql-on-fhir/blob/main/TESTING.md).

## Results

| Suite | What it checks | Result |
|---|---|---|
| Round trip: the core packages | every resource is read and written back unchanged | R4 4,581 of 4,581; R5 2,968 of 2,968; R6 2,805 of 2,805 |
| Guide examples: US Core 9, IPS 2 | every published example is read and written back | 274 of 274 |
| Guide validation: US Core, IPS, CRMI | every example is valid against the profiles it claims | 330 of 330 |
| Validator: HL7's test cases | each case's verdict against the Java validator's | no false errors; 22 of 26 invalid cases caught |
| Validator: changed US Core examples | the same verdict as HL7's validator | 740 of 741; the next six profiles, 3,145 of 3,145 |
| Invariants: the R5 core package | no broken rule on a valid resource | 2,957 of 2,968 |
| FHIRPath in guides: US Core, IPS | profiles' rules hold on their examples; search expressions run | 6,082 checks, none fail; 1,330 of 1,330 |
| Snapshots: HL7's test cases | generated snapshots, element by element | paths 80 of 80; cardinality 476 of 478; types 235 of 236 |
| Terminology: HL7's tx-ecosystem 1.9.3 | each operation's answer or refusal | 601 of 601 (319 skipped) |
| Search: US Core 9 | each example is found by its own values | 5,412 of 5,412 |
| Server: US Core 9 | a generated server meets the guide's requirements | none unmet |
| FSH to package to server: mCODE 4 | compiled, packed, served; its examples are valid | 283 of 283 |
| Measures: CQF Measures 5 | `$evaluate-measure`, patient by patient | 60 of 65 |
| Agent workspace | the nine tools over every language; every guide's examples | passes |

Where a first result was not perfect, the code was corrected against those cases, so today's count is
not what to expect on data nobody has seen. [Measurements](https://oloveluck.github.io/fhir/measurements/) gives first
counts, and compares other tools.

## The misses, named

- **Validator, 4 of HL7's cases not caught.** Two are caught by the Java validator only through a
  reading of `is` that FHIRPath does not have. One needs LOINC. One is an error only because the
  Java validator could not load an extension.
- **Validator, 1 changed example.** An NPI identifier with no value: the rule gives no answer, which
  counts as kept here and broken there.
- **Invariants, 11.** Faults in the package itself: ten logical models with no `derivation`
  (sdf-27), and one code system (scs-1).
- **Snapshots, 3.** An R4 profile read against R5 bases.
- **Terminology, 319 skipped.** 251 need content that is not shipped (SNOMED CT, LOINC, OMOP, HGVS);
  the rest ask operations that are not done, or a list of every UCUM unit. `raco fhir-tx tck -v` gives each reason.
- **Measures, 5.** In two, resources name the patient in a way a server cannot follow. The other
  three are disagreements that [cql](https://github.com/oloveluck/cql/blob/main/TESTING.md) explains.

## Speed

The store, on the MIMIC-IV demo data (928,935 resources, 813,540 of them Observations), on four
cores. One run in November 2026, and not a gate:

| Task | Time |
|---|---|
| load everything | 3 min 19 s; about 2 min since the loader was rewritten, on another machine |
| one patient's observations, first 10 of 48,554 | 39 ms |
| …of one code (1,362 returned) | 172 ms |
| …from a date on, sorted, first 10 | 289 ms |
| one patient's latest observation | 140 ms |
| count every observation of one code (19,330) | 9 ms |
| SQL over raw JSON, one patient's observations | 2.0 s (56 ms through the index) |

To run it on data of your own:

```sh
racket fhir-server/bench/store-bench.rkt sample <ndjson-dir> sample/     # the first 4,000 lines of each file
racket fhir-server/bench/store-bench.rkt load sample/                    # read, index and load, timed apart
racket fhir-server/bench/store-bench.rkt query <store.db>                # the questions, the median of 5 runs
```

## Running them

```sh
raco test -p fhir fhir-spec fhir-tx fhir-validation fhir-server fhir-lsp fhir-mcp fhir-api fhir-site   # everything here, with the floors
raco fhir roundtrip-tck r5            # the R5 round trip (or r4, r6)
raco fhir-tx tck                      # the terminology suite
raco fhir check all                   # the generated towers equal a fresh generation
```

The downloaded tools are built, run and installed by the `wheels` workflow on each system
(`tools-smoke-test.sh`, `release/test-install.rkt`).
