# fhir

A toolkit for the [HL7® FHIR®](https://hl7.org/fhir/) standard for exchanging health data.

It validates FHIR data, runs FHIR's own languages (FHIR Shorthand, CQL, FHIRPath, the mapping
language, VCL, SQL on FHIR), turns an implementation guide into a working server, and builds a
guide's web site the way HL7's IG Publisher does, in seconds. It reads R4, R5 and the R6 ballot,
and is written in [Racket](https://racket-lang.org).

- **Faster and more complete** than the other open-source engines it has been measured against
  ([measurements](https://github.com/oloveluck/fhir-examples/tree/main/compare)).
- **Usable from any language**: each tool compiles to a standalone binary, Python has a package,
  and other languages can call it as a JSON server.
- **Made for agents too**: see [docs/agents.md](docs/agents.md).

## A first look

```
$ raco fhir-validate --format text patient.json
patient.json: error code-invalid at Patient.gender: code `femle` not in required value set http://hl7.org/fhir/ValueSet/administrative-gender (did you mean `female`?); it holds female, male, other, unknown
patient.json: error invalid at Patient.birthDate: '1990-02-30' is not a valid date (February 1990 has 28 days)
```

## Install

There are no downloads yet. With [Racket 9](https://racket-lang.org):

```sh
for r in fhir ucum fhirpath vcl cql fml fsh sql-on-fhir; do git clone https://github.com/oloveluck/$r.git; done
raco pkg install --link --auto --batch --no-docs fhir/fhir fhir/fhir-spec ucum fhirpath vcl fhir/fhir-tx \
  fhir/fhir-validation cql fml fsh fhir/fhir-server fhir/fhir-lsp fhir/fhir-mcp fhir/fhir-api \
  fhir/fhir-site sql-on-fhir
fhir/build-tools.sh dist            # optional: the tools as standalone binaries in dist/bin
```

From Python, see [agentfhir](clients/python/README.md).

## Learn more

- [The documentation site](https://oloveluck.github.io/fhir/): a first example, guides by task, and the reference.
- [Using it with a coding agent](docs/agents.md).
- The languages: [fsh](https://github.com/oloveluck/fsh), [cql](https://github.com/oloveluck/cql),
  [fml](https://github.com/oloveluck/fml), [vcl](https://github.com/oloveluck/vcl),
  [fhirpath](https://github.com/oloveluck/fhirpath), [sql-on-fhir](https://github.com/oloveluck/sql-on-fhir),
  [ucum](https://github.com/oloveluck/ucum).
- [How it is tested](TESTING.md).

License: MIT. The HL7 packages in `fhir-spec/` are CC0-1.0.

HL7, FHIR and the FHIR [FLAME DESIGN] are the registered trademarks of Health Level Seven
International and their use does not constitute endorsement by HL7. This project is not affiliated
with HL7.
