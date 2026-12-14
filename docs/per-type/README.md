# Code generated per FHIR type: the measurement (docs/ir-optimization-plan.md, section 8)

Scratch material, kept so the numbers can be made again; nothing here is part of a package.

```
racket material.rkt <MIMIC-IV demo on FHIR data directory>   # material.ndjson
raco make gen.rkt && racket gen.rkt                           # readers.rkt (eager, 41 types)
racket -l racket/base -e '(require (submod (file "gen.rkt") lazy))'   # lazy-readers.rkt
raco make baseline.rkt compare.rkt
racket baseline.rkt [rounds]                  # W-parse, W-read, W-validate today
racket baseline.rkt profile read|validate     # the sampling profiler's report
racket compare.rkt [rounds]                   # held equal, then timed
```
