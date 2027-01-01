# fhir

[![CI](https://img.shields.io/github/actions/workflow/status/oloveluck/fhir/docs.yml?branch=main&label=CI)](https://github.com/oloveluck/fhir/actions/workflows/docs.yml)
[![Latest release](https://img.shields.io/github/v/release/oloveluck/fhir?label=release&color=orange)](https://github.com/oloveluck/fhir/releases/latest)
[![raco pkg install fhir](https://img.shields.io/badge/raco_pkg_install-fhir-aa00ff)](https://pkgs.racket-lang.org/package/fhir)
[![Documentation](https://img.shields.io/badge/read-documentation-blue)](https://oloveluck.github.io/fhir/)
[![MIT License](https://img.shields.io/badge/license-MIT-green)](https://github.com/oloveluck/fhir/blob/main/LICENSE)

Health data interoperability as a set of small languages, for people and AI agents. It is a toolkit
for [HL7® FHIR®](https://hl7.org/fhir/), the standard health systems use to exchange data.

- **Fast:** native binaries, fast compared to other open-source FHIR tools.
- **Complete:** seven languages, a validator, servers and guide web sites. R4, R5 and the R6 ballot.
- **Flexible:** a terminal, an editor, Python, Racket or an agent.
- **Built for agents:** a few lines instead of pages of JSON, and each mistake comes back at its line.

## Install

```sh
curl -fsSL https://raw.githubusercontent.com/oloveluck/fhir/main/install.sh | sh
```

For macOS, and for Linux on x64. It needs nothing else installed. Run it again to update, or add
`-s -- --uninstall` after `sh` to remove it. From Python, see [agentfhir](clients/python/README.md).

Each language and tool is also a Racket package: `raco pkg install --auto fsh` for one, or
`raco pkg install --auto fhir-api fhir-site` for them all.

## Try it

A lab result must say which patient it is about. In FHIR Shorthand, with an example that forgets
(`clinic/a1c.fsh`):

```
Profile: HbA1cResult
Parent: Observation
* code = http://loinc.org#4548-4
* subject 1..1
* value[x] only Quantity
* valueQuantity = '%'

Instance: ann-a1c
InstanceOf: HbA1cResult
* status = #final
* effectiveDateTime = "2026-11-02"
* valueQuantity = 9.4 '%'
```

```
$ fsh check clinic
clinic/a1c.fsh:8:1: fsh validate error: instance ann-a1c: Observation.subject: minimum required = 1, but found 0 (no rule of ann-a1c writes `subject`) (constrained by profile HbA1cResult at line 4)
 8 | Instance: ann-a1c
   | ^^^^^^^^^
fsh check: 1 example, 1 with errors; 1 error, 0 warnings
```

[See the same clinic in every language](https://oloveluck.github.io/fhir/#(part._languages)).

| The problem | The language |
|---|---|
| say what valid data looks like | FHIR Shorthand: [`fsh`](https://github.com/oloveluck/fsh) |
| decide something from a patient's record | Clinical Quality Language: [`cql`](https://github.com/oloveluck/cql) |
| convert data from one shape to another | FHIR Mapping Language: [`fml`](https://github.com/oloveluck/fml) |
| ask one record a question | FHIRPath: [`fhirpath`](https://github.com/oloveluck/fhirpath) |
| turn records into tables | SQL on FHIR: [`sql-on-fhir`](https://github.com/oloveluck/sql-on-fhir) |
| name a set of codes | ValueSet Compose Language: [`vcl`](https://github.com/oloveluck/vcl) |
| write a unit of measure | UCUM: [`ucum`](https://github.com/oloveluck/ucum) |

Around them: `fhir-validate` checks data, `fhir-tx` looks up codes, `fhir-server` serves a guide,
`fhir-site` publishes one, `fhir-lsp` works in your editor, and `fhir-mcp` gives an
[AI agent](docs/agents.md) a workspace.

**[Documentation](https://oloveluck.github.io/fhir/)**: a first example, guides by task, the reference.

## Publish an implementation guide

```sh
fsh my-guide -o my-guide/fsh-generated/resources   # compile the FHIR Shorthand
fhir-site build my-guide -o out                    # the web site, in out/site
```

[The full steps](https://oloveluck.github.io/fhir/#(part._site)) start from an empty folder.

## Why Racket?

It is made for building languages. Each FHIR language here is also a Racket language, so one program
can use several, and code is data, so a guide can become a language or a server of its own. The
binaries don't need Racket; [building from source](https://oloveluck.github.io/fhir/#(part._source))
does. [How it is tested](https://oloveluck.github.io/fhir/measurements/).

## License

MIT. The HL7 packages in `fhir-spec/` are CC0-1.0. HL7, FHIR and the FHIR [FLAME DESIGN] are the
registered trademarks of Health Level Seven International and their use does not constitute
endorsement by HL7. This project is not affiliated with HL7.
