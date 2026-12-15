# fhir — FHIR implementation guides compiled to servers, the prose by a coding agent

A [FHIR](https://hl7.org/fhir/) implementation guide specifies software in two ways. Its formal
parts (profiles, operations, value sets, a CapabilityStatement, CQL) say what data and services
look like. Its prose says the rest: "a pupil SHALL NOT have two completed doses of one vaccine."
This toolkit compiles the formal parts into a working server, deterministically. It then hands each
sentence of the prose to a coding agent, and checks the agent's code the way a compiler checks a
program. The result is a server whose every rule is traced to the sentence it implements.

```
$ raco fhir-server build guide -o app \
    --agent 'claude -p --model opus --effort high --permission-mode bypassPermissions --output-format json'
agent round 1 (tests, code): $dose-count, Immunization, Patient (4 statements): 4 implemented
example.school 0.1.0: 4 statements: 4 implemented
$ raco fhir-server serve app --port 8765 &
$ curl -s -X POST -H 'Content-Type: application/fhir+json' --data @second-dose.json localhost:8765/Immunization
{"resourceType":"OperationOutcome","issue":[…,{"severity":"error","code":"business-rule","diagnostics":"A pupil SHALL NOT have two completed doses of one vaccine. (sa61ec8ac)","expression":["Immunization"]}]}
```

Before the agent runs, the compiler sets aside the sentences no server can hold (SHOULDs, a
client's duties). In separate sessions, the agent writes tests from the sentences, then code (Racket
or CQL) that passes them, or declines a sentence with a reason that is then reviewed. The compiler
holds that code to the guide's own examples and to the generated server: a rule must refuse
something the generated server alone would accept. `build.lock` pins the result, so an unchanged
guide builds again in seconds, with no agent. On US Core 8, one session dealt with all 346 of its
English requirements, and its tests found a gap in the generated server's search, since fixed.
What has been measured, including where an agent alone does as well, is in the
[docs](https://oloveluck.github.io/fhir/).

Under it are FHIR's own languages (FHIR Shorthand, CQL, the mapping language, VCL, FHIRPath,
SQL on FHIR), a validator, a terminology service, a store and an agent workspace (`fhir-mcp`). It
is written in [Racket](https://racket-lang.org): each language is a `#lang`, each tool a `raco`
command. It is also usable from Python ([`agentfhir`](clients/python/README.md)), and it reads
FHIR R4, R5 and the R6 ballot.

## Install

There are no downloads yet. With [Racket 9](https://racket-lang.org):

```sh
for r in fhir fhirpath vcl cql fml fsh sql-on-fhir; do git clone https://github.com/oloveluck/$r.git; done
raco pkg install --link --auto --batch --no-docs fhir/fhir fhir/fhir-spec fhirpath vcl fhir/fhir-tx \
  fhir/fhir-validation cql fml fsh fhir/fhir-server fhir/fhir-lsp fhir/fhir-mcp sql-on-fhir
fhir/build-tools.sh dist            # optional: the tools as programs that run without Racket
```

## Documentation

**[oloveluck.github.io/fhir](https://oloveluck.github.io/fhir/)**: how a guide is compiled, what each
piece is for, the measurements, and the reference.

- Building a server from a guide: [fhir-server/store/app-guide.md](fhir-server/store/app-guide.md), and two worked builds in
  [fhir-examples](https://github.com/oloveluck/fhir-examples/tree/main/examples) (`build-school`, `build-us-core`).
- The languages: [fsh](https://github.com/oloveluck/fsh), [cql](https://github.com/oloveluck/cql),
  [fml](https://github.com/oloveluck/fml), [vcl](https://github.com/oloveluck/vcl),
  [fhirpath](https://github.com/oloveluck/fhirpath), [sql-on-fhir](https://github.com/oloveluck/sql-on-fhir).
- For agents: the `fhir` skill, [.claude/skills/fhir/SKILL.md](.claude/skills/fhir/SKILL.md), and `fhir guide`.
- How it is tested and measured: [TESTING.md](TESTING.md), [fhir-examples](https://github.com/oloveluck/fhir-examples).
- How it is built: [CLAUDE.md](CLAUDE.md).

License: MIT. The HL7 packages in `fhir-spec/` are CC0-1.0.
