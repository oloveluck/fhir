---
name: fhir-cli
description: Command-line reference for this repo — `raco fhir` (regenerate/check the R4/R5/R6 towers, roundtrip JSON, snapshots, the round-trip suite), `raco fhir-validate` (validate resources against profiles), the terminology suite, and where the language and server commands live. Use when running the CLI or the conformance harnesses.
---

# Command reference

Every command prints usage with `-h`/`--help` (exit 0); a usage error, unknown option or missing file
exits 2 with one line on stderr; a validation or language error exits 1.

## `raco fhir` — the foundation (package `fhir`, `fhir/cli.rkt`)

| command | what it does |
|---|---|
| `raco fhir regen [r6\|r4\|r5\|…\|all]` | regenerate a tower, or a guide's modules (`sdc`, `cpg`, `backport`, `bulkdata`, `tools`, `cds-hooks`, `smart`; `--help` lists them), from the vendored packages |
| `raco fhir check [r6\|r4\|r5\|…\|all]` | regenerate purely and byte-diff vs disk (CI determinism guard) |
| `raco fhir roundtrip <file.json> [Type] [--fhir-version v]` | parse FHIR JSON → typed node → re-serialize (R6 types unless said) |
| `raco fhir roundtrip-tck [r4\|r5\|r6]` | round-trip the HL7 examples + the whole core package |
| `raco fhir snapshot <sd.json> [--fhir-version v]` | generate a StructureDefinition snapshot (the definition's own version unless said, else R5) |
| `raco fhir guide [topic [--blocks\|--block N\|name]]` | the guides, one, its code blocks, or one block to save |
| `raco fhir language <guide> [word [--all]]`, `… --form <r.json>` | the words a guide defines (`#lang fhir/ig`), one word, or a resource written in them |
| `raco fhir new pipeline <dir>`, `new tests [dir]`, `raco fhir check-files [dir\|file …]` | Racket only: the pipeline template, its tests, every `#lang` language file compiled in one run |
| `raco fhir fetch <package> [version] [--into dir]` | a published package (a guide) with everything it depends on, from packages.fhir.org, sha1-checked, into the directory the commands search (`FHIR_PACKAGE_PATH`'s first directory, else the user's cache); `raco fhir fetch hl7.fhir.au.core 2.0.0`, then `--package hl7.fhir.au.core` and `serve-ig hl7.fhir.au.core` find it |

Generated files (`r4/ r5/ r6/`) carry a `DO NOT EDIT` banner — never hand-edit; run `regen`. Targets
are defined in `fhir/codegen/target.rkt` and `guide.rkt` (an IG can be a target too: whitelist + delegate base).

## `raco fhir-validate` — validation (package `fhir-validation`)

| command | what it does |
|---|---|
| `raco fhir-validate <resource.json> [profile.json…] [--package <name\|file.tgz>]… [--format outcome\|text\|json] [--fhir-version 4.0.1\|5.0.0\|6.0.0]` | validate against the base type, the supplied profiles and those in `meta.profile` → OperationOutcome (exit 1 on error). `--package hl7.fhir.us.core-6.1.0` puts a guide and what it depends on in context, so a claimed profile is found; one found nowhere is a WARNING saying the resource was not checked against it (read the warnings before trusting a clean answer). A dependency the guide declares that is not installed is a `note:` on stderr naming it and the `raco fhir fetch` that gets it: what it defines (extensions, code systems) is not checked until then. The version: the one asked for, else the resource's own (`fhirVersion`), else the first package's, else R5 |
| `raco fhir-tx tck` | the hl7.fhir.uv.tx-ecosystem terminology suite (601/601; `-v` says why each skipped case is skipped) |

For a whole FSH project use `raco fsh check <dir>` (fhir-authoring skill): it validates every example
against the project's own profiles and positions each problem in the FSH.

## Conformance suites (every floor only rises)

| command | suite | current |
|---|---|---|
| `raco fhirpath --tck r5\|r4` | HL7 FHIRPath | 1044/1044 (R5), 932/934 (R4) |
| `raco ucum --tck` | UCUM functional tests | 573/573 |
| `raco cql --tck` | cqframework/cql-tests | 1817/1823 |
| `raco fml --tck` | fhir-test-cases structure-mapping | 6/6 exec, 15/15 parse |
| `raco fhir-tx tck` | hl7.fhir.uv.tx-ecosystem | 601/601 (319 skipped) |
| `raco fhir roundtrip-tck r6\|r5\|r4` | core packages + HL7 examples | R6 2805, R5 2968+77, R4 4581+72 |

## Standalone executables (`build-tools.sh`, repo root)
`./build-tools.sh dist` builds every installed tool (`fsh cql fml vcl fhirpath ucum sql-on-fhir fhir
fhir-validate fhir-tx fhir-server fhir-lsp fhir-mcp fhir-api fhir-site`) into `dist/bin`, runnable without Racket; packages
go to `dist/share/fhir-packages`, more are found through `FHIR_PACKAGE_PATH`. The commands are the
`raco` ones without the prefix (`fsh check ig/`); `--tck`/`tck`, `regen`/`check`, `new`, `check-files` and loading a
`.rkt` or `#lang` file stay `raco`-only.

## Elsewhere

The languages ship their own commands: `raco fsh <dir|file>`, `raco fsh check <dir>`,
`raco fsh --decompile <file.json>`, `raco cql <file.cql>`, `raco vcl '<expr>'`, `raco fml <file.map>`,
`raco fhirpath '<expr>' [resource.json]` — see **fhir-authoring**. Servers: `raco fhir-server
serve-ig|serve|load|evaluate-measure` — see **fhir-serving**. The benchmark: `raco spec-bench`
(fhir-examples repo).

## Tests

```sh
raco test -p fhir fhir-spec ucum fhirpath vcl fhir-tx fhir-validation cql fml fsh sql-on-fhir fhir-server fhir-lsp fhir-mcp fhir-api fhir-site fhir-examples
```
