# The Core IR as a language: `#lang fhir/ir <dialect>`

A file in this language holds ONE program of the family's Core IR (`docs/core-ir.md`), written as
the IR's own text. It is read and VERIFIED when it is built, so a mistake is a build error at its
line; the built module holds the program as a literal; and `racket file.ir input.json` runs it on a
back end of its dialect. It is for the people who work on the languages and their back ends: a
lowering's output written down, a pass's input and expected output, a program a back end is held to.

## The two texts

`fhir/ir/print` writes a program two ways:
- **brief** (`ir->string`): for a person reading a lowering. It leaves out what a person need not
  see (most types, positions, the version) and cannot be read back.
- **complete** (`ir->text`, `ir->string #:mode 'complete`): every field of every node — a step's
  type, a literal's lexeme and type, a position, the IR's version and the FHIR release — so that
  `fhir/ir/read` reads it back as the same program. The law, held over every corpus below:
  `(text->ir (ir->text p))` is `p` (`equal?`), and `(ir->text (text->ir t))` is `t` for a text the
  printer wrote.

What has no form of its own (a value no literal holds, a CQL query's fields, a membership table) is
written `(#:datum V)` and read back as V. No corpus program of FHIRPath, SQL on FHIR, the mapping
language or CQL needs it.

## A worked example

`given.ir`: FHIRPath's `name.where(use = 'official').given.first()` over a Patient, as its lowering
makes it (a step's type is the type it was resolved against; `(var $this)` with no slot is read as
the reader finds it, and the verifier addresses it).

```
#lang fhir/ir fhirpath
;; name.where(use = 'official').given.first(), over a Patient
(ir-unit 4 R5
  (expr-program ($focus $this $index $total)
    (coll Any)
    (call fp.first
      (nav (each filter
                 (nav (var $focus) (field name many Patient))
                 $this
                 (call fp.is-true
                   (call fp.op.= (nav (var $this) (field use HumanName)) (lit "official" (system String)))))
           (field given many HumanName)))))
```

`pat.json`:

```
{"resourceType":"Patient","id":"a","name":[{"use":"usual","given":["Bo"]},{"use":"official","given":["Ann","Marie"]}]}
```

Built, run on the dialect's default back end and on another, and printed (no input):

```
$ raco make given.ir
$ racket given.ir pat.json
[
  "Ann"
]
$ racket given.ir --backend ir-tree pat.json
[
  "Ann"
]
$ racket given.ir
(ir-unit 4
  R5
  (expr-program ($focus $this $index $total)
    (coll Any)
    (call fp.first
      (nav (each
            filter
            (nav (var $focus) (field name many Patient))
            $this
            (call fp.is-true
              (call fp.op.=
                (nav (var $this) (field use HumanName))
                (lit "official" (system String)))))
        (field given many HumanName)))))
```

The same file with `(field uze HumanName)`:

```
$ raco make bad.ir
bad.ir:11:34: ir compile error: step uze: HumanName has no element uze
 11 |                    (call fp.op.= (nav (var $this) (field uze HumanName)) (lit "official" (system String)))))
    |                                  ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^
```

## What a build checks

The reader (`fhir/ir/read`) refuses, at the part that is wrong, a form that is no IR (a head it does
not know, a literal that is none — `(lit 1.5)`: write `(decimal "1.5")` —, a list of the wrong
length). Then, in the dialect's terms (`fhir/ir/check`'s `verify`, or the dialect's own verifier):
the unit's IR version (this reader reads version 4), the program's form (`expr-program` for
`fhirpath`, `row-program` for `sof`, `map-program` for `fml`), every name bound and every operation
in the catalogue at its arity, the truth rule, literal operands where the dialect asks for them,
every operation implemented by the dialect's back end, and each `field`/`choice` step held to the
registered FHIR types. The first problem is the error, at the node's line and column, with how many
more there are.

## Dialects

A dialect is found by name (`fhir/ir/lang/dialect`; the foundation depends on no language):
- `fhirpath` (`fhirpath/ir/dialect`): expr-programs; back ends `ir-closure` (default), `ir-tree`,
  `ir-chez`; the input is one resource, the answer the collection as JSON.
- `sof` (`sql-on-fhir/ir/dialect`): row-programs (a view's IR); back ends `sof-closure` (default),
  `sof-tree`; the input a resource, a list or a Bundle, the answer the rows.
- `fml` (`fml/ir/dialect`): map-programs, verified only (running one needs the map's structures).
The release is the unit's (`R4`, `R5`, `R6`), else the dialect's default; one release to a process.

## The module

A built module provides `program`, `unit`, `release` and `dialect`, holds the unit as a literal, and
loads neither the reader, the verifier nor the language's lowering (fhir/lang/kept's rule). The
dialect's module is a dependency of the build, so `raco make` builds the file again when the
language changes.
