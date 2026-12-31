#lang scribble/manual

@; tt : code inside a sentence, exactly as typed (scribble's own tt would turn -- into a dash and
@; 'x' into curly quotes)
@(require (only-in scribble/core element))
@(define (tt . text) (element 'tt text))

@title{fhir: tools for HL7® FHIR®}

A fast, complete toolkit for @hyperlink["https://hl7.org/fhir/"]{FHIR}, the standard most health
systems use to exchange data. It is built for people and AI agents to use together.

@bold{FHIR is a collection of languages.} There is one for the rules data must follow, one for clinical
logic, one for converting data, and others for queries, code sets and units. This toolkit runs them
all, and lets one program use several.

@itemlist[
@item{@bold{Fast.} The tools are native binaries. They start quickly, and are fast compared to other
open-source FHIR tools.}
@item{@bold{Complete.} One install checks data, runs seven languages, and turns an implementation guide
(a published set of rules for one use of FHIR) into a server or a web site.}
@item{@bold{Flexible.} Use it from a terminal, an editor, Python, Racket or an agent.}
@item{@bold{Built for agents.} An agent writes a few lines of a language, not pages of JSON, and each
mistake comes back at its line, saying what to fix.}]

@section[#:tag "install"]{Install}

@verbatim{
curl -fsSL \
  https://raw.githubusercontent.com/oloveluck/fhir/main/install.sh | sh
}

This downloads the newest release for your system, checks it against the release's checksums, and
puts the tools in @tt{~/.local/bin}. If that folder is not on your @tt{PATH}, the last lines it
prints say what to add. The tools need nothing else installed.

@tabular[#:style 'boxed #:sep @hspace[1]
(list (list @bold{System} @bold{Needs})
      (list "macOS, Apple silicon or Intel" "macOS 11 or newer")
      (list "Linux on x64" "glibc 2.35 or newer: Ubuntu 22.04, Debian 12, Fedora 36")
      (list "Windows" "WSL, as Linux")
      (list "Linux on ARM" @elem{no download yet: @secref["source"]}))]

Run the same line again to update. To remove everything it installed:

@verbatim{
curl -fsSL \
  https://raw.githubusercontent.com/oloveluck/fhir/main/install.sh \
  | sh -s -- --uninstall
}

For Python, see @hyperlink["fhir-api/index.html"]{agentfhir}.

@section[#:tag "first"]{A first example}

Save this patient as @tt{patient.json}. It has two mistakes:

@verbatim|{
{"resourceType": "Patient", "gender": "femle", "birthDate": "1990-02-30"}
}|

Check it:

@verbatim|{
$ fhir-validate --format text patient.json
patient.json: error code-invalid at Patient.gender: code `femle` not in required value set http://hl7.org/fhir/ValueSet/administrative-gender (did you mean `female`?); it holds female, male, other, unknown
patient.json: error invalid at Patient.birthDate: '1990-02-30' is not a valid date (February 1990 has 28 days)
}|

Each line says where the mistake is and what is wrong. The command exits with 1 when there is an
error, so a script can stop on it.

Now write a rule of your own. A @italic{profile} adds rules to a kind of resource. This one, in
FHIR Shorthand, says every patient has a birth date; the example under it does not follow the rule.
Save it as @tt{patients/adult.fsh}:

@verbatim|{
Profile: ClinicPatient
Parent: Patient
* birthDate 1..1

Instance: ann
InstanceOf: ClinicPatient
* name.family = "Lee"
}|

@verbatim|{
$ fsh check patients
patients/adult.fsh:5:1: fsh validate error: instance ann: Patient.birthDate: minimum required = 1, but found 0 (no rule of ann writes `birthDate`) (constrained by profile ClinicPatient at line 3)
 5 | Instance: ann
   | ^^^^^^^^^
fsh check: 1 example, 1 with errors; 1 error, 0 warnings
}|

Give Ann a birth date (@tt{* birthDate = "1980-02-01"}) and the check passes.

@section[#:tag "tools"]{Which tool for what}

@tabular[#:style 'boxed #:sep @hspace[1]
(list (list @bold{You want to} @bold{Tool} @bold{Language})
      (list "check that a resource is valid" @hyperlink["fhir-validation/index.html"]{fhir-validate} "")
      (list "say what valid data looks like, and write examples" @hyperlink["https://oloveluck.github.io/fsh/"]{fsh} "FHIR Shorthand")
      (list "compute over patient records: rules, cohorts, quality measures" @hyperlink["https://oloveluck.github.io/cql/"]{cql} "Clinical Quality Language (CQL)")
      (list "convert data from one shape to another" @hyperlink["https://oloveluck.github.io/fml/"]{fml} "FHIR Mapping Language")
      (list "ask a question of one resource" @hyperlink["https://oloveluck.github.io/fhirpath/"]{fhirpath} "FHIRPath")
      (list "turn resources into tables" @hyperlink["https://oloveluck.github.io/sql-on-fhir/"]{sql-on-fhir} "SQL on FHIR")
      (list "name a set of codes" @hyperlink["https://oloveluck.github.io/vcl/"]{vcl} "ValueSet Compose Language (VCL)")
      (list "check or convert a unit of measure" @hyperlink["https://oloveluck.github.io/ucum/"]{ucum} "UCUM")
      (list "look up a code, or list a value set" @hyperlink["fhir-tx/index.html"]{fhir-tx} "")
      (list "run a FHIR server" @hyperlink["fhir-server/index.html"]{fhir-server} "")
      (list "publish a guide as a web site" @seclink["site"]{fhir-site} "")
      (list "see mistakes in your editor as you type" @hyperlink["fhir-lsp/index.html"]{fhir-lsp} "")
      (list "give an AI agent a workspace" @hyperlink["fhir-mcp/index.html"]{fhir-mcp} "")
      (list "fetch a published guide, or read a language’s cheat sheet" @hyperlink["fhir/index.html"]{fhir} "")
      (list "use all of it from Python" @hyperlink["fhir-api/index.html"]{agentfhir} ""))]

Every tool prints its options with @tt{--help}. Some pages write a command as @tt{raco fsh}: that is
the same tool installed from source, and @tt{fsh} takes the same options.
@hyperlink["https://oloveluck.github.io/fhir-examples/"]{fhir-examples} has programs that use several
tools together.

@section[#:tag "site"]{Build a guide's web site}

@tt{fhir-site} turns an implementation guide's project folder into the web site its readers use: a
page for each profile, value set and example, your own pages, and the downloads. It does the
publishing half of HL7's IG Publisher, with no Java, Ruby or Jekyll.

@bold{1. Make the folder.} It is laid out as other FHIR guides are, so one you already have works as it
is.

@verbatim|{
my-guide/
  sushi-config.yaml          the guide's name, version and menu
  input/fsh/patient.fsh      profiles and examples, in FHIR Shorthand
  input/pagecontent/index.md the home page, in Markdown
}|

@tt{sushi-config.yaml}:

@verbatim|{
id: example.clinic
canonical: http://example.org/clinic
name: ClinicGuide
title: Clinic Guide
status: draft
version: 0.1.0
fhirVersion: 4.0.1
menu:
  Home: index.html
  Artifacts: artifacts.html
}|

@tt{input/fsh/patient.fsh}:

@verbatim|{
Profile: ClinicPatient
Parent: Patient
Id: clinic-patient
Title: "Clinic Patient"
Description: "A patient the clinic can contact."
* birthDate 1..1
* name 1..*

Instance: ann
InstanceOf: ClinicPatient
Usage: #example
* name.family = "Lee"
* birthDate = "1980-02-01"
}|

@tt{input/pagecontent/index.md}:

@verbatim|{
How our clinic writes a patient.
}|

@bold{2. Compile the FHIR Shorthand, then build the site.}

@verbatim|{
$ fsh my-guide -o my-guide/fsh-generated/resources
$ fhir-site build my-guide -o out
}|

@bold{3. Open @tt{out/site/en/index.html}.} The site is plain files, so any web host can serve
@tt{out/site}. It includes the guide's package, @tt{package.tgz}, which other guides and tools can load.

After an edit, run the same two commands. The build keeps what your edit does not reach.

@itemlist[
@item{@bold{Check it first.} @tt{fsh check my-guide} checks the profiles and examples. @tt{fhir-site} does
not, and writes no QA report.}
@item{@bold{The page template} is the one named in the folder's @tt{ig.ini}
(@tt{template = hl7.fhir.template#current}), or a plain one when there is no @tt{ig.ini}. It is
downloaded on the first build. For @tt{#current}, that is the newest release.}
@item{@bold{The look.} Pages have a plain frame with no logo. @tt{--shell template} uses the template's
own.}
@item{@bold{Guides that use SUSHI} need only the second command, after SUSHI has run.}]

@secref["limits"] says what the site leaves out.

@section[#:tag "build"]{A guide compiled to a server}

@verbatim{
fhir-server serve-ig hl7.fhir.us.core
}

starts a server that follows a published guide, here US Core. It accepts the resources the guide
describes, refuses invalid ones, and answers the searches the guide requires.

A guide also makes demands in plain English, which no generated server can read. For example:
"A pupil SHALL NOT have two completed doses of one vaccine." @tt{fhir-server build} finds those
sentences and gives them to a coding agent of your choice, then checks the code the agent writes:

@verbatim|{
$ raco fhir-server build guide -o app \
    --agent 'claude -p --model opus --effort high --permission-mode bypassPermissions --output-format json'
agent round 1 (tests, code): $dose-count, Immunization, Patient (4 statements): 4 implemented
example.school 0.1.0: 4 statements: 4 implemented
$ raco fhir-server serve app --port 8765
}|

A second dose is then refused, in the guide's own words:

@verbatim|{
{"severity":"error","code":"business-rule","diagnostics":"A pupil SHALL NOT have two completed doses of one vaccine. (sa61ec8ac)","expression":["Immunization"]}
}|

The agent writes code, and the compiler decides what is accepted:

@itemlist[
@item{Tests are written in one session and code in another, and the code session cannot change the
tests.}
@item{A rule must refuse something the generated server would have accepted, and must accept the
guide's own examples.}
@item{Each sentence ends as implemented, declined with a reason a third session reviewed, set aside
(advice, or a duty of the client), or reported as a gap in the server.}
@item{@tt{build.lock} records all of it. An unchanged guide builds again in seconds without the
agent, and a changed sentence rebuilds only its own part.}]

The example took two sessions, about two minutes and $0.80. US Core 8 has 346 such sentences: one
session, 15 minutes and $4.86, and it found a real gap in the server's search, since fixed. The code
is Racket or CQL, so @tt{build} needs the @seclink["source"]{source install}.
@hyperlink["fhir-server/index.html"]{fhir-server} has the details.

@section[#:tag "agent"]{Working with an AI agent}

@verbatim{
fhir-mcp init my-workspace
}

makes a folder that Claude Code, or any client of the Model Context Protocol, can work in. The agent
writes FHIR's languages instead of long JSON, is told of each mistake at its line, and can store
only data that passes your rules. Every change records who made it, when and why.

To change a stored record, the agent states only what changes:

@verbatim|{
$ cat fix.fsh
Instance: Observation/a1c-1
* status = #amended
* valueQuantity = 9.1 '%'
$ fhir-mcp call stage fsh=@fix.fsh
$ fhir-mcp call commit stage=latest reason="repeat sample" agent=Practitioner/dr-ng
}|

@tt{stage} checks the change and shows what it would do; @tt{commit} writes it.
@hyperlink["fhir-mcp/index.html"]{fhir-mcp} starts from an empty folder.

@section[#:tag "guide-language"]{A language from each guide}

A guide names the parts of its records and fixes their codes and units. @tt{#lang fhir/ig} turns
those names into a language, for any guide:

@verbatim|{
#lang fhir/ig hl7.fhir.us.core

(us-core-blood-pressure
  (id "bp1")
  (status final)
  (subject (reference "Patient/ann"))
  (effectiveDateTime "2026-01-05")
  (systolic (valueQuantity (value 120) (unit "mmHg")))
  (diastolic (valueQuantity (value 80) (unit "mmHg"))))
}|

The names are US Core's own. The file becomes a 66-line FHIR Observation, with the codes and
units the guide fixes filled in. It is checked when it is built, and a mistake stops the build at its
line:

@verbatim|{
wrong.rkt:5:11: fhir/ig build error: `status` is "finl", which is not one of its codes (did you mean `final`?): registered, preliminary, final, amended, corrected, cancelled, entered-in-error, unknown
 5 |   (status finl)
   |           ^^^^
}|

The file is a Racket module, so this needs the @seclink["source"]{source install}.
@tt{fhir language hl7.fhir.us.core} lists a guide's words with either install.

@section[#:tag "python"]{From Python}

@hyperlink["fhir-api/index.html"]{agentfhir} is one package with the tools inside it:

@verbatim|{
from agentfhir import FhirContext

fhir = FhirContext()
print(fhir.validate({"resourceType": "Patient", "gender": "florp"}).messages())
}|

It also makes pydantic classes from a guide's profiles, and gives an agent loop of your own the
workspace's tools.

@section[#:tag "racket"]{Why Racket?}

Racket is made for building languages, and FHIR is a collection of them.

@itemlist[
@item{@bold{The languages work together.} Each one is a Racket @tt{#lang}, and a file in it is a module.
One program can load a profile, a map and a CQL library, and a mistake in any of them stops the
build.}
@item{@bold{Code is data.} A Racket program can read a FHIR definition as data and turn it into code.
That is how a guide becomes @seclink["guide-language"]{a language of its own}, or
@seclink["build"]{a server}.}]

The binaries don't need Racket. To write programs like this one, @seclink["source"]{install from
source}:

@verbatim|{
#lang racket/base
(require json
         (only-in "fsh/intake.fsh" canonical-of) ; a profile
         (only-in "qr2patient.map" transform)    ; a map
         (only-in "Intake.cql" evaluate)         ; clinical logic
         (only-in cql/value render))

(define answers (call-with-input-file "qr.json" read-json))
(define patient
  (transform answers #:validate (canonical-of "IntakePatient")))
(printf "~a, 65 or older: ~a\n"
        (hash-ref (car (hash-ref patient 'name)) 'text)
        (render (evaluate (list patient) #:define "Is 65 Or Older")))
}|

@verbatim|{
$ racket main.rkt
Ana Rivera, 65 or older: true
}|

@tt{raco fhir new pipeline my-pipeline} writes that project, and @tt{raco fhir guide racket} explains
it.

How all of this is tested is on @hyperlink["measurements/index.html"]{Measurements}.

@section[#:tag "versions"]{FHIR versions}

A record written for one version of FHIR is not a record of another. Most published guides are for R4
(4.0.1). R5 (5.0.0) is the current release. R6 is not finished: what is read here is its fourth
ballot (6.0.0-ballot4).

Every tool reads all three, one at a time. A guide or a workspace states its own version; otherwise
say it with @tt{--fhir-version 4.0.1} (or @tt{R4}). The exceptions:

@itemlist[
@item{A server declared in @tt{#lang fhir/capability} is always R6.}
@item{CQL's models for QI-Core, US Core and QDM are for 4.0.1. Its FHIR models for R5 and R6 are made
here, because the reference translator publishes one for 4.0.1 only.}
@item{When you do not say, @tt{fhir-validate}, @tt{fhir-tx}, @tt{fhirpath} and
@tt{fml} read R5.}]

R4 is the best tested: it is held to the published guides and to HL7's validator. R5 is held to
HL7's test suites. R6 has neither yet, so only this project's own tests hold it.

@section[#:tag "source"]{Build from source}

Do this to use the languages from Racket, to run @tt{fhir-server build}, or on a system with no
download. You need @hyperlink["https://racket-lang.org"]{Racket 9}.

@verbatim{
for r in fhir ucum fhirpath vcl cql fml fsh sql-on-fhir; do
  git clone https://github.com/oloveluck/$r.git
done
raco pkg install --link --auto --batch --no-docs \
  fhir/fhir fhir/fhir-spec ucum fhirpath vcl fhir/fhir-tx fhir/fhir-validation \
  cql fml fsh fhir/fhir-server fhir/fhir-lsp fhir/fhir-mcp fhir/fhir-api \
  fhir/fhir-site sql-on-fhir
}

Each tool is then a @tt{raco} command: @tt{raco fsh}, @tt{raco cql}. To make the standalone programs
yourself, run @tt{fhir/build-tools.sh dist}; they go in @tt{dist/bin}, and
@tt{fhir/tools-smoke-test.sh dist} tries each one. The store needs SQLite 3.45 or newer, and
@tt{fhir/release/build-sqlite.sh} builds one if yours is older.

The languages each have a repository. This one holds what they share:

@itemlist[
@item{@hyperlink["fhir/index.html"]{fhir}: reading, checking and writing resources; what the rest is
built on.}
@item{@hyperlink["fhir-validation/index.html"]{fhir-validation},
@hyperlink["fhir-tx/index.html"]{fhir-tx}, @hyperlink["fhir-server/index.html"]{fhir-server},
@hyperlink["fhir-lsp/index.html"]{fhir-lsp}, @hyperlink["fhir-mcp/index.html"]{fhir-mcp},
@hyperlink["fhir-api/index.html"]{fhir-api} and @tt{fhir-site}: the tools of those names.}
@item{@tt{fhir-spec}: the HL7 packages the tools read.}]

@section{Words used here}

@itemlist[
@item{@bold{Resource}: one FHIR document, such as a Patient or an Observation, written as JSON.}
@item{@bold{Profile}: a set of rules a resource must follow in some setting, on top of FHIR's own
(a StructureDefinition resource).}
@item{@bold{Implementation Guide} (IG): a published set of profiles, value sets and examples for
one purpose, such as US Core or the International Patient Summary. It is distributed as a
@italic{package}, a @tt{.tgz} file.}
@item{@bold{Value set}: a named set of codes, such as "the codes that mean a blood-pressure
reading". A @bold{code system} is where the codes come from (LOINC, SNOMED CT).}
@item{@bold{Canonical url}: the web address that names a definition, such as
@tt{http://hl7.org/fhir/ValueSet/administrative-gender}. It is a name; nothing needs to be served
there.}
@item{@bold{Operation}: a named service FHIR defines, written with a dollar sign (@tt{$validate}).}
@item{@bold{Terminology}: everything to do with codes: value sets, code systems, and the maps
between them.}]

@section[#:tag "limits"]{Limits}

Each tool's page ends with its own list. The largest:

@itemlist[
@item{JSON only, never XML.}
@item{SNOMED CT and LOINC are not included. A value set that lists its codes works; one defined by a
rule over them cannot be listed.}
@item{The validator does not follow a reference to another record to check what it points at.}
@item{CQL computes every published kind of FHIR Measure but composite, for patients only.}
@item{@tt{fsh} reproduces most, not all, of what HL7's compiler SUSHI writes for the guides it is
tested on.}
@item{@tt{fhir-site} does not make value set expansions that need a terminology server, the generated
text of some resource types, the QA report, or XML and Turtle views.}
@item{@tt{fhir-server build} is only as good as its check: a wrong test, or a decline wrongly
accepted by the review, is not caught.}]

@section{Trademarks}

HL7, FHIR and the FHIR [FLAME DESIGN] are the registered trademarks of Health Level Seven
International and their use does not constitute endorsement by HL7. This project is not affiliated
with HL7.
