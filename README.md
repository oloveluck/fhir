# fhir

Command-line tools for the [HL7® FHIR®](https://hl7.org/fhir/) standard for exchanging health data.

They check FHIR data, run FHIR's languages (FHIR Shorthand, CQL, FHIRPath, the mapping language,
VCL, SQL on FHIR), and turn an implementation guide into a working server or a web site. They read
R4, R5 and the R6 ballot.

## Install

```sh
curl -fsSL https://raw.githubusercontent.com/oloveluck/fhir/main/install.sh | sh
```

This puts ready-made programs in `~/.local/bin`, for macOS and for Linux on x64 (Ubuntu 22.04,
Debian 12, Fedora 36 or newer). You need nothing else: no Racket, no Java, no sudo. Run it again to
update; `… | sh -s -- --uninstall` removes it. The archives are also on the
[releases page](https://github.com/oloveluck/fhir/releases).

From Python, see [agentfhir](clients/python/README.md).

## Try it

```
$ echo '{"resourceType":"Patient","gender":"femle","birthDate":"1990-02-30"}' > patient.json
$ fhir-validate --format text patient.json
patient.json: error code-invalid at Patient.gender: code `femle` not in required value set http://hl7.org/fhir/ValueSet/administrative-gender (did you mean `female`?); it holds female, male, other, unknown
patient.json: error invalid at Patient.birthDate: '1990-02-30' is not a valid date (February 1990 has 28 days)
```

| To | Use |
|---|---|
| check data | `fhir-validate` |
| write profiles and examples | [`fsh`](https://github.com/oloveluck/fsh) |
| compute over patient records | [`cql`](https://github.com/oloveluck/cql) |
| convert data | [`fml`](https://github.com/oloveluck/fml) |
| query a resource, or make tables of many | [`fhirpath`](https://github.com/oloveluck/fhirpath), [`sql-on-fhir`](https://github.com/oloveluck/sql-on-fhir) |
| work with codes and value sets | `fhir-tx`, [`vcl`](https://github.com/oloveluck/vcl) |
| check or convert a unit of measure | [`ucum`](https://github.com/oloveluck/ucum) |
| run a server, or build a guide's web site | `fhir-server`, `fhir-site` |
| get help in an editor, or give an [AI agent](docs/agents.md) the tools | `fhir-lsp`, `fhir-mcp` |

**[Documentation](https://oloveluck.github.io/fhir/)**: a first example, guides by task, the reference.

## How it compares

| | This toolkit | The best other tool tested |
|---|---|---|
| FHIRPath: HL7's test suite for R4 | 933 of 934 | 927 (fhir4ds) |
| Validation: HL7's validator's verdict on two guides, before any miss was read | 98.1% | 79.8% (fhir.resources) |
| CQL: test cases of 71 US quality measures | 3,452 of 3,509 (2,906 before its misses were read) | 3,375 (cql-execution) |
| CQL: median time a case | 0.65 ms | 7.5 ms (cqf-fhir-cr) |
| A guide's web site (IPS 2.0.1) | about 15 s, on four cores from source | 218 s (HL7's IG Publisher, which also validates) |

It is not always ahead: from Python, one small FHIRPath question takes 0.10 ms, and 0.01 ms in
`fhirpathpy`. [Measurements](https://oloveluck.github.io/fhir/measurements/) has the rest, with what
each number does not show. [TESTING.md](TESTING.md) lists the test suites.

## Build from source

You need [Racket 9](https://racket-lang.org). Each tool is then also a `raco` command
(`raco fsh`), and each language a `#lang`.

```sh
for r in fhir ucum fhirpath vcl cql fml fsh sql-on-fhir; do git clone https://github.com/oloveluck/$r.git; done
raco pkg install --link --auto --batch --no-docs fhir/fhir fhir/fhir-spec ucum fhirpath vcl fhir/fhir-tx \
  fhir/fhir-validation cql fml fsh fhir/fhir-server fhir/fhir-lsp fhir/fhir-mcp fhir/fhir-api \
  fhir/fhir-site sql-on-fhir
fhir/build-tools.sh dist            # optional: the standalone programs, in dist/bin
```

## License

MIT. The HL7 packages in `fhir-spec/` are CC0-1.0. HL7, FHIR and the FHIR [FLAME DESIGN] are the
registered trademarks of Health Level Seven International and their use does not constitute
endorsement by HL7. This project is not affiliated with HL7.
