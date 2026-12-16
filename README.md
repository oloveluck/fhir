# fhir

A toolkit for [FHIR](https://hl7.org/fhir/), the standard for exchanging health data.

It checks FHIR data and the specifications written for it, runs FHIR's own languages, and
turns a published implementation guide into a working server. It is written in
[Racket](https://racket-lang.org), can be used from Python, and reads FHIR R4, R5 and the R6
ballot.

## What you can do with it

- **Validate** a resource against FHIR itself or against an implementation guide's profiles.
- **Write in FHIR's languages**: FHIR Shorthand, CQL, FHIRPath, the mapping language, VCL and
  SQL on FHIR. Mistakes are reported at the line that caused them.
- **Serve a guide**: run a FHIR server generated from a guide's package, with search,
  operations, SMART on FHIR authorization and bulk export.
- **Work with a coding agent**: let an agent write the parts of a guide that are only prose, or
  give it a workspace for FHIR data. See [docs/agents.md](docs/agents.md).

## Why use it

- **It follows the specifications.** Its types, operations, codes and extensions are generated
  from HL7's published packages, and it is checked against other people's implementations: it
  gives HL7's own validator's verdict on 1,814 of 1,815 test cases.
- **It is fast.** On 71 published quality measures it evaluates a patient in about 0.8 ms, ten
  times faster than the reference Java CQL engine.
- **It is flexible.** One toolkit covers many standards, reads R4, R5 and R6, and works with any
  implementation guide. Use it as a library, a command line, a server, or an agent's workspace.
- **It is meant to be used from other languages.** Every tool is a command, a function server
  answers JSON over a pipe, the tools can be built to run without Racket, and Python has a
  ready-made package.

Measurements and how they were made: [fhir-examples](https://github.com/oloveluck/fhir-examples/tree/main/compare).

## A first look

```
$ raco fhir-validate --format text patient.json
patient.json: error code-invalid at Patient.gender: code `femle` not in required value set http://hl7.org/fhir/ValueSet/administrative-gender (did you mean `female`?); it holds female, male, other, unknown
patient.json: error invalid at Patient.birthDate: '1990-02-30' is not a valid date (February 1990 has 28 days)
```

## Install

There are no downloads yet. With [Racket 9](https://racket-lang.org):

```sh
for r in fhir fhirpath vcl cql fml fsh sql-on-fhir; do git clone https://github.com/oloveluck/$r.git; done
raco pkg install --link --auto --batch --no-docs fhir/fhir fhir/fhir-spec fhirpath vcl fhir/fhir-tx \
  fhir/fhir-validation cql fml fsh fhir/fhir-server fhir/fhir-lsp fhir/fhir-mcp sql-on-fhir
```

From Python, see [agentfhir](clients/python/README.md).

## Learn more

- [The documentation site](https://oloveluck.github.io/fhir/): a first example, guides by task, and the reference.
- [Using it with a coding agent](docs/agents.md).
- The languages: [fsh](https://github.com/oloveluck/fsh), [cql](https://github.com/oloveluck/cql),
  [fml](https://github.com/oloveluck/fml), [vcl](https://github.com/oloveluck/vcl),
  [fhirpath](https://github.com/oloveluck/fhirpath), [sql-on-fhir](https://github.com/oloveluck/sql-on-fhir).
- [How it is tested](TESTING.md).

License: MIT. The HL7 packages in `fhir-spec/` are CC0-1.0.
