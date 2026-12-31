# fhir

A fast, complete toolkit for the [HL7® FHIR®](https://hl7.org/fhir/) health data standard, built for
people and AI agents to use together.

**FHIR is a collection of languages.** Profiles, clinical logic, data mappings, queries and code sets
each have one. This toolkit runs them all, and lets one program use several.

- **Fast.** Native binaries that start quickly, and fast compared to other open-source FHIR tools.
- **Complete.** One install checks data, runs seven languages, and turns an implementation guide into
  a server or a web site. It reads R4, R5 and the R6 ballot.
- **Flexible.** Use it from a terminal, an editor, Python, Racket or an agent.
- **Built for agents.** An agent writes a few lines of a language, not pages of JSON, and each mistake
  comes back at its line, saying what to fix.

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
| run a server | `fhir-server` |
| build a guide's web site | `fhir-site` |
| get help in an editor, or give an [AI agent](docs/agents.md) the tools | `fhir-lsp`, `fhir-mcp` |

**[Documentation](https://oloveluck.github.io/fhir/)**: a first example, guides by task, the reference.

## Publish an implementation guide

`fhir-site` makes a guide's web site from its project folder, with no Java, Ruby or Jekyll:

```sh
fsh my-guide -o my-guide/fsh-generated/resources   # compile the FHIR Shorthand
fhir-site build my-guide -o out                    # the site is in out/site
```

[Build a guide's web site](https://oloveluck.github.io/fhir/#(part._site)) starts from an empty folder.

## Why Racket?

Racket is made for building languages. Each FHIR language here is also a Racket language, so one
program can use a profile, a map and a CQL library together. In Racket code is data, so a program can
read a guide and turn it into a language or a server of its own. The binaries don't need Racket.

How it is tested: [measurements](https://oloveluck.github.io/fhir/measurements/) and
[TESTING.md](TESTING.md).

## Build from source

For writing Racket programs in these languages, for `fhir-server build`, or for a system with no
download: [build from source](https://oloveluck.github.io/fhir/#(part._source)).

## License

MIT. The HL7 packages in `fhir-spec/` are CC0-1.0. HL7, FHIR and the FHIR [FLAME DESIGN] are the
registered trademarks of Health Level Seven International and their use does not constitute
endorsement by HL7. This project is not affiliated with HL7.
