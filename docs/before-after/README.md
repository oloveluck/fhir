# Before and after, on one machine

Scripts that time the same work on two checkouts of the family: the one installed, and a baseline
checked out beside it. Each script names only what both have had for a long time (a FHIRPath
procedure, `index-rows`, `validate-issues`, `eval-view`, `run-map`, a CQL library linked and
evaluated), so it runs unchanged on either, with each one's default evaluators.

```sh
cd ~/Projects                         # the directory that holds fhir, fhirpath, cql, fml, sql-on-fhir, vcl
fhir/docs/before-after/baseline.sh /tmp/baseline        # the commits of 2026-12-09, compiled (two minutes)
fhir/docs/before-after/run.sh /tmp/baseline 2 > results.tsv
fhir/docs/before-after/commands.sh /tmp/baseline 5 > commands.tsv
```

`baseline.sh` names the commits it checks out: change them to compare with another day. A line of
`results.tsv` is the arm (`old`, `new`, and `new-at-once`: views and maps by the Core IR's route from
the first view and the first run, where the default takes it once it has been earned), the
round, what was timed, the value and its unit. A value is CPU time outside garbage collection, the
least of several rounds, each round at least a fifth of a second; the arms alternate, script by
script. `commands.tsv` is wall time of whole commands, the least of the runs.

| script | what it times |
|---|---|
| `fp.rkt` | FHIRPath, warm: every R4 core and US Core search expression and profile constraint over US Core's examples, through a procedure its caller keeps; four loops over a Bundle of 920 entries |
| `index.rkt` | each US Core example read from its JSON and its search index rows extracted |
| `validate.rkt` | US Core's and IPS's examples validated against the profiles they claim |
| `views.rkt` | five ViewDefinitions over the eCQM test patients; two wide ones over US Core's examples twenty times |
| `cql.rkt` | two QI-Core measures over their test patients sixty times; eight decision-support rules over a patient of 3,398, 6,180 and 54,427 records (made here, seeded, in the shape of MIMIC-IV on FHIR) |
| `fml.rkt` | the mapping tutorial's cases, matchbox's maps, and three maps over inputs of hundreds of items |

`views-material.rkt` and `fml-workloads.rkt` are copies of sql-on-fhir's `tests/ir-views.rkt` and
fml's `tests/ir-workloads.rkt` with their file references by collection: the baseline has neither.
The results of 2026-12-11 are in `../ir-optimization-plan.md`, "Before and after".
