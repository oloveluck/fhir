# fhir

Health data interoperability as a set of small languages, for people and AI agents. It is a toolkit
for [HL7® FHIR®](https://hl7.org/fhir/), the standard health systems use to exchange data.

- **Fast.** Native binaries that start quickly, and fast compared to other open-source FHIR tools.
- **Complete.** One install runs seven languages, checks data, and turns an implementation guide into
  a server or a web site. It reads R4, R5 and the R6 ballot.
- **Flexible.** Use it from a terminal, an editor, Python, Racket or an agent. One program can use
  several of the languages.
- **Language oriented.** Each problem gets the language made for it, and every language gets a checker.

## Why languages, and why now?

An LLM can write code for anything. That makes a language that can only say the right kind of thing
more valuable, not less:

- **Short.** A few lines stand for pages of JSON, so an agent reads and writes less.
- **Constrained.** A profile can only describe data, and a map can only convert it. There is less to
  get wrong, and a mistake comes back at its line.
- **Readable.** A person can review what the agent wrote.

FHIR already has these languages. This toolkit makes them work as one.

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
