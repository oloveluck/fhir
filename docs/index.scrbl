#lang scribble/manual

@; tt : code inside a sentence, exactly as typed (scribble's own tt would turn -- into a dash and
@; 'x' into curly quotes)
@(require (only-in scribble/core element))
@(define (tt . text) (element 'tt text))

@title{fhir: implementation guides compiled to servers, the prose by a coding agent}

@hyperlink["https://hl7.org/fhir/"]{HL7® FHIR®} is the standard most health systems use to exchange data:
a patient, a lab result, a prescription are each a small document called a @italic{resource}. An
@italic{implementation guide} says what the software of one use case must do with them. Part of a
guide is formal: profiles, operations, value sets, a CapabilityStatement, CQL. The rest is
English: "a pupil SHALL NOT have two completed doses of one vaccine".

This project compiles a guide to a working server. The formal parts are compiled deterministically,
the way any compiler works. Each English sentence the generated server does not already enforce
goes to a coding agent, and the agent's code is checked the way a compiler checks a program: it
must load, pass tests written in another session, leave the guide's own examples alone, and add
something the generated server did not already do. Think of it as a compiler whose source is the
whole specification, prose included: an agent writes the part no formal language states, and the
compiler decides what is accepted.

Underneath are FHIR's own languages, each implemented here with its tools: a validator, a
terminology service, a store, servers, and a workspace an agent works through. You do not need to
know Racket (the language this is written in) to use them. Each language has a command-line tool,
and everything here works for a person at a terminal too.

@table-of-contents[]

@section[#:tag "build"]{A guide compiled to a server}

Here is a small guide, written in FHIR Shorthand, for a school's vaccination records. Its profiles
and its operation are formal. Its descriptions say four things in English:

@verbatim|{
Profile: Pupil
Parent: Patient
Id: pupil
Description: "A pupil of the school. A pupil SHALL have a birth date."

Profile: Dose
Parent: Immunization
Id: dose
Description: "A vaccination given at school. A pupil SHALL NOT have two completed doses of one vaccine. A completed dose SHALL state when it was given."
}|

The fourth is the description of the @tt{$dose-count} operation. The compiler finds the sentences
the generated server does not enforce on its own:

@verbatim|{
$ raco fhir-server build guide --list
se03fff4c $dose-count - OperationDefinition/dose-count: $dose-count: How many doses a pupil has had.
sa61ec8ac Immunization SHALL StructureDefinition/dose description: A pupil SHALL NOT have two completed doses of one vaccine.
s31ba8cb3 Immunization SHALL StructureDefinition/dose description: A completed dose SHALL state when it was given.
s7c16f06c Patient SHALL StructureDefinition/pupil description: A pupil SHALL have a birth date.
}|

It then builds the server, with Claude Code as the agent. Any command that reads a prompt and
edits files would do:

@verbatim|{
$ raco fhir-server build guide -o app \
    --agent 'claude -p --model opus --effort high --permission-mode bypassPermissions --output-format json'
agent round 1 (tests, code): $dose-count, Immunization, Patient (4 statements): 4 implemented
example.school 0.1.0: 4 statements: 4 implemented
}|

That took two agent sessions, about two minutes and $0.80. In @tt{app/} the agent left tests (JSON),
two rules and the operation's code (Racket), and @tt{build.lock}. The lock records, for each
sentence, where it stands and what implements it. This is one of the rules:

@verbatim|{
(define type "Immunization")
(define satisfies '("sa61ec8ac"))
...
(define (check target previous records)
  (define pat (patient-ref target))
  (cond
    [(not (completed-dose? target)) #t]
    [(not (string? pat)) #t]
    [else
     (define keys (vaccine-keys target))
     (define clash
       (for/or ([other (in-list (records-of-patient records "Immunization" pat))])
       ...
}|

The third sentence needed no code. FHIR already requires an Immunization to say when it happened,
and the agent's tests show the generated server refusing one that does not. @tt{serve} runs the
generated server with the code in front of it:

@verbatim|{
$ raco fhir-server serve app --port 8765 &
$ curl -s -X POST -H 'Content-Type: application/fhir+json' --data @second-dose.json localhost:8765/Immunization
{"resourceType":"OperationOutcome","issue":[{"severity":"error","code":"processing","diagnostics":"Immunization does not conform to http://example.org/school/StructureDefinition/dose"},{"severity":"error","code":"business-rule","diagnostics":"A pupil SHALL NOT have two completed doses of one vaccine. (sa61ec8ac)","expression":["Immunization"]}]}
}|

A refusal quotes the sentence it enforces and its id. Run again on an unchanged guide, the build
gives nothing to the agent. It checks the code against the lock in a few seconds and prints the
same last line.

@subsection{What the compiler does, and what the agent does}

@itemlist[#:style 'ordered
@item{@bold{Read the guide.} Its profiles, operations, value sets, search parameters and server
statement make the generated server, as @tt{serve-ig} does. Every sentence of English the guide
states, which that server does not already enforce, is listed with a stable id.}
@item{@bold{Set aside what no server can hold.} A SHOULD or a MAY, and a duty of a client, are
recorded as set aside and never given to the agent.}
@item{@bold{Tests, in a session of their own.} The agent writes tests from the sentences alone:
writes the server must accept or refuse, and requests with the answers they must get.}
@item{@bold{Code, in another session.} The agent writes code that passes those tests: rules (in
Racket, or in CQL where a rule reads as CQL), each asked of every create and update of its type,
and code for operations that have no logic in the guide. It may decline a sentence with a reason.
It cannot change the tests: a changed test is put back. It may dispute a test, and the dispute goes
back to the test session.}
@item{@bold{Review.} A third session reads each new decline and agrees or disagrees. A disagreement
goes back to the code session. If it is still standing after the last round, the build reports it.}
@item{@bold{The check.} Each file loads. No rule refuses or raises on one of the guide's own
examples. Every test answers as it expects. A rule must have a test it refuses whose record the
generated server alone accepts, so a rule that only repeats the guide fails. A rule for a SHOULD
fails, because refusing it refuses what the guide allows. What fails goes back to the agent, for up
to three rounds.}
@item{@bold{The lock.} Every sentence ends implemented (and by what), declined (with a reviewed
reason), set aside, or @italic{unmet}: a request test the generated server answers wrongly is a gap
in the server, reported as one. Sentences whose words have not changed, and whose code still
passes, are not given to the agent again. A change to one sentence rebuilds only its resource type.}]

So the agent never decides what is accepted. The generated server enforces the formal parts
whatever the agent writes, and the agent's code can only refuse a write or answer an operation the
guide defines. Tests and code come from different sessions, and every rule is tied to a sentence.
The @hyperlink["fhir-server/index.html"]{fhir-server} page has the commands and the files, in its
section on building a server from a whole guide.

@subsection{What has been measured}

@bold{A published guide.} US Core 8.0.0 states 346 requirements in English that its generated
server does not enforce, most of them about search. One Opus session took 15 minutes and $4.86
for all of them. The compiler set 105 aside. Of the rest, 212 were shown implemented (202 by tests
the generated server passes, 10 by rules), and 13 were declined with reasons. The agent's request
tests left 16 unmet. Fifteen of those were one real gap in the server's search: a code searched
together with its system was not found. That gap was fixed in the engine, and the server's own
search tests, which had never asked that form, were made stronger. Checked again with no agent: 225
implemented.

@bold{Small services, judged by scenarios the developers did not see.}
This is experiment I in @hyperlink["https://github.com/oloveluck/fhir-examples/tree/main/value-experiment"]{fhir-examples}.
Agents built six small services from written requirements, through two changes each, and were held
to hidden HTTP scenarios. The results:
@itemlist[
@item{@bold{A guide alone}, served as it is generated, was right on 85% of steps. It cannot state a
rule across records, and those rules made up the whole of its deficit.}
@item{@bold{A guide plus @tt{build}} was right on all 831 steps of its two lineages.}
@item{@bold{Python written by hand}, with the same model as the build's agent, was also right on
every step: 2,493 of 2,493, the same as the build, at a quarter of the build's cost.}]

So on a complete brief, judged by its own scenarios, a capable agent without the harness does
just as well. That is what a good model can do now, and these docs do not claim otherwise. What
@tt{build} gives is a different kind of result. The server is held to the published specification,
not to a brief. Every requirement is traced to code, a test, a reviewed decline or a reported gap.
A guide's next version rebuilds only what changed. And the formal parts cannot be got wrong,
because no agent writes them. Measuring the build against an agent alone on a published guide that
no brief restates, judged by a third party's conformance tests, is the next experiment.

@section{Why the languages suit an agent}

An agent pays for every word it reads and writes, makes fewer mistakes the less it has to write,
and needs to be told plainly when it is wrong. Four choices follow from that.

@itemlist[
@item{@bold{Languages, not JSON.} A FHIR resource is JSON, and the definitions FHIR works with
(a profile, a value set, a map, a library of logic) are long JSON documents. Each of FHIR's
languages is a shorter way to say one of them, and the tools compile the language to the JSON. So
the agent reads and writes the language. Counted in a model's own tokens over published material:
a CQL library is 13% of the JSON it compiles to, a value set written in VCL 28%, a map 52%.}
@item{@bold{Say only what changes.} A stored resource is changed by the rules that change it, not
by sending the whole resource back: 26 tokens in a test of sixty changes where the resource as
JSON was 535, with the same result every time.}
@item{@bold{The data as tables.} A patient's facts are spread over many resources, and most
questions are about a table: the latest result per patient, the stays of a year. The agent defines
the tables once over the stored data (a SQL on FHIR view for each kind of resource, a @tt{.sql}
file for a join) and a question is then one SQL statement. A table can keep, in a column, the
resource each row came from, so an answer can still be traced to the record. The
@hyperlink["fhir-mcp/index.html"]{fhir-mcp} page shows one.}
@item{@bold{Checked before it is written, traced after.} Nothing reaches the data without being
validated against FHIR and against your own rules, and every write records who made it, when, why
and from which line of which text. A mistake comes back as one line, at its place, saying what was
found and what would fix it.}]

Measured with Claude Sonnet on two benchmarks other people published, graded by their own
graders, against the same data served as plain FHIR REST calls. On MedAgentBench (300 clinical
tasks): 300 right at 6 thousand tokens a task, where an agent making REST calls got 294 right at
38 thousand. On FHIR-AgentBench (questions about a hospital's records): 147 of 150 right at 10
thousand tokens a question, against 109 at 69 thousand; over its whole test split of 409
questions, asked three times, 402 are marked right each time, and every question whose recorded
answer can be held to is right every time.

How those numbers were reached says what matters. Through the workspace's nine tools from a
shell, the same agent got 300 of MedAgentBench's tasks right at 41 thousand tokens and 122 of the
150 questions at 57 thousand: more right answers than REST, for tokens of the same order. The
tokens went when the agent was given the few actions a task needs as the tools of one process, and
a prompt holding only what its first step uses. The answers came when the benchmark's own
relational schema was defined over the FHIR store by an agent, as views, and its questions were
answered in SQL beside an example query of the same kind from the benchmark's training questions
(the REST agents, run in an earlier round, had the data alone).

What those numbers do not show is that the tools alone beat REST. Tested on its own (one
harness, the data alone, 150 questions neither side had been run on, the protocol written
before the run) the workspace's reading tools and a plain REST server with Python are level:
125 and 126 right, at 25 and 30 thousand tokens a question. The difference above comes from the
tables defined over the store, given with examples from the benchmark's training questions,
and the two have since been separated on those 150 questions. The training questions carry
most of it: given them, and an agent to prepare with them, REST and Python go from 126 right
to 144, and the tables from 133 to 148. The tables themselves are three to five questions in a
hundred, and a quarter of the tokens before anything is prepared (7 thousand against 30). And
what the agent preparing the REST route built from the training questions was the same tables,
in Python: the schema is the idea, whichever language states it. The protocol and the results are in
@hyperlink["https://github.com/oloveluck/fhir-examples/tree/main/value-experiment"]{fhir-examples}.

Where a language does show is in what is built from it. Four published quality measures were
implemented by independent agents, five from each measure's English narrative and five from its
CQL (its formal specification), and held to the authors' test cases: 93% right from the
narrative, 98% from the CQL, 99% with the CQL run by the engine; the implementers agree with
each other on 88% of cases from the narrative and 96% from the CQL. The English left open what
the specification states: which encounters count as "a visit", whether a diagnosis "during" a
period must start in it. Four measures and one model, so a result to repeat, in the same place.

It was repeated on another kind of artifact: six profiles of a published guide (US Core),
implemented as validators by independent agents from the words of the guide's page or from the
profile written in FHIR Shorthand, and held to HL7's validator. Over every single change to the
guide's examples the two are level (97%), because nearly all of those cases turn on FHIR itself,
which both were given alike. On the 80 cases that turn on the profile, the narrative's
implementers were right on 89% and the language's on 97%: the page says a prescription
"supports" a requester, the profile says an order must have one. The first comparison, as it
was stated before the run, showed no difference; the second was stated after it and before its
cases were made, so it is a second look, and both are reported.

Where a declaration did not show: three operations were built as servers by independent agents,
five declared in the capability language and five by hand in Python each, kept up through three
changes to the operation's definition, and held to requests written by an agent that had not
seen the toolkit. The hand-built servers answered every request as the definition says; the
declared ones 94%, at two and a half times the tokens. Every miss was one leniency of the
framework (a value sent under another type's key was converted), since fixed; with it fixed the
same servers are level. An agent writes those checks by hand correctly, so there the declaration
is no advantage to it.

And where the route as a whole did not show. Two experiments were built to be what a claim
rests on: tasks and their answers written by an agent that had not seen the toolkit, each route
tuned by an agent whose only goal was that route's win, a sealed set run three times. In one an
agent records clinic notes in a store under the clinic's rules, with traps (80 notes); in the
other it answers a question about every patient of a population of messy records (60 questions).
The languages, and FHIR JSON with REST and Python under the same harness, were right as often:
99.2% and 99.6% of the writing sessions, every one of 5,406 patients' answers under each. The
language route cost one and a half times the tokens when writing and a fifth to a quarter more
when computing. No check fired under either route: with the rules in its prompt this model wrote
conforming records the first time, so there was nothing to catch, and the tasks are at the
ceiling for it. Run with a larger model the result is the same; with a smaller one the
languages are ahead by two to three points, less than the experiment counts as a difference,
and what the other route missed there was the hand-off (a long JSON body that did not parse, an
answer computed rightly and never handed in), not the data. What made each route right and
cheap was the same thing: the rules stated once in a form a machine applies.

And where it lost, and what that changed. Asked to write a new guide for a new use case (four
invented by an agent that had not seen the toolkit: a home dialysis programme, a school nurse's
screening, a wound-care service, a travel clinic; each a brief that changes twice, with 600
records held out), agents writing FHIR Shorthand with this toolkit produced guides that HL7's
validator judged right on 87% of the records; agents writing the JSON directly, checking with
HL7's validator, on 99%. Every record lost was one this toolkit's validator had passed: it
forgave what the reference refuses in rules their author had not yet debugged (a constraint that
answers nothing, a slice told by a value beside its discriminator, anything said inside a
slice), and it knew nothing of where the reference departs from the specification (a negative
number before @tt{and}, a function it lacks). The validator now holds a guide's own rules as
the reference does, and the check says where the reference would differ. Run again on the same
use cases the Shorthand route is at 98%, a point behind; and on four use cases nobody had seen
(a physiotherapy clinic, a blood donation service, a pharmacy, a dental practice), with the
toolkit fixed beforehand, at 97% against the JSON route's 99.6%: the fix carries, and writing
the JSON directly is still right more often, by two points, at the same cost. Run once more
after what that showed was fixed, fifteen of sixteen Shorthand guides were as right as the JSON
ones, and the sixteenth lost most of its records to a regular expression that the reference's
engine refuses and this toolkit took without a word: each run has found one more such silence,
and each is now said.

And asked to write 24 published profiles from their stated requirements, a model got
1427 of 1431 constraints right in FHIR Shorthand at half the tokens of the JSON. The harnesses, the
runs and every miss are in @hyperlink["https://github.com/oloveluck/fhir-examples"]{fhir-examples}.

A correction, as an agent makes it (the first file was written when the reading was stored):

@verbatim|{
$ cat fix.fsh
Instance: Observation/a1c-1
* status = #amended
* valueQuantity = 9.1 '%'
* note.text = "repeat sample"
$ raco fhir-mcp call stage fsh=@fix.fsh
{"changes":[{"action":"update","changed":["note: added [{\"text\":\"repeat sample\"}]","status: \"final\" → \"amended\"","valueQuantity.value: 9.4 → 9.1"],"resource":"Observation/a1c-1"}],"errors":0,"next":"commit stage=stage-2 writes the 1 change(s) to the store fhir.db","stage":"stage-2"}
$ raco fhir-mcp call commit stage=latest reason="repeat sample" agent=Practitioner/dr-ng
$ raco fhir-mcp call describe ref=Observation/a1c-1/_history as=csv columns=versionId,agent,reason,value,at
versionId,agent,reason,value,at
2,Practitioner/dr-ng,repeat sample,9.1 %,fix.fsh:4
1,Practitioner/dr-ng,clinic intake,9.4 %,readings.fsh:15
}|

The first line of the file names the stored resource; the lines under it are what changes. The
answer to @tt{stage} says what would change and that nothing is wrong; @tt{commit} writes it; the
last command reads the resource's history back as a table. The @hyperlink["fhir-mcp/index.html"]{fhir-mcp}
page starts from an empty folder.

@section{What you can do}

@tabular[#:style 'boxed #:sep @hspace[2]
(list (list @bold{You want to} @bold{Language} @bold{Tool and documentation})
      (list "say what valid data looks like, and write examples of it" "FHIR Shorthand" @hyperlink["https://oloveluck.github.io/fsh/"]{fsh})
      (list "compute over a patient's record: rules, cohorts, quality measures" "Clinical Quality Language (CQL)" @hyperlink["https://oloveluck.github.io/cql/"]{cql})
      (list "convert data from one shape to another" "FHIR Mapping Language" @hyperlink["https://oloveluck.github.io/fml/"]{fml})
      (list "name a set of codes" "ValueSet Compose Language (VCL)" @hyperlink["https://oloveluck.github.io/vcl/"]{vcl})
      (list "check or convert a unit of measure" "UCUM" @hyperlink["https://oloveluck.github.io/ucum/"]{ucum})
      (list "ask a question of one resource" "FHIRPath" @hyperlink["https://oloveluck.github.io/fhirpath/"]{fhirpath})
      (list "turn resources into tables you can query" "SQL on FHIR" @hyperlink["https://oloveluck.github.io/sql-on-fhir/"]{sql-on-fhir})
      (list "write data in the words of an implementation guide" "the guide's own language" @secref["guide-language"])
      (list "check that a resource is valid" "" @hyperlink["fhir-validation/index.html"]{fhir-validate})
      (list "look up codes and expand value sets" "" @hyperlink["fhir-tx/index.html"]{fhir-tx})
      (list "build a server from a guide, its English implemented by a coding agent" "" @secref["build"])
      (list "run a FHIR server" "" @hyperlink["fhir-server/index.html"]{fhir-server})
      (list "publish a guide's web site, as HL7's IG Publisher does" "" @secref["site"])
      (list "see mistakes in your editor as you type" "" @hyperlink["fhir-lsp/index.html"]{fhir-lsp})
      (list "let an AI agent do the work, with a record of what it did" "" @hyperlink["fhir-mcp/index.html"]{fhir-mcp})
      (list "use all of it from Python" "" @hyperlink["fhir-api/index.html"]{agentfhir}))]

Worked examples that use several of these together are in
@hyperlink["https://oloveluck.github.io/fhir-examples/"]{fhir-examples}.

@section{In Racket, and in Python}

The toolkit is written in @hyperlink["https://racket-lang.org"]{Racket}, and it is a set of Racket
packages before it is anything else: the command-line tools, the agent's workspace and the
Python package are built from them. Each language is a @tt{#lang}, so a @tt{.fsh}, @tt{.cql},
@tt{.map}, @tt{.vcl} or @tt{.sof} file is a module that is checked when it compiles and that a
program requires like any other; beside them are the libraries (@tt{fhirpath/eval},
@tt{cql/run}, @tt{fhir/operation}) and a @tt{raco} command for each language.
A profile, a map and a library of logic, used by one program:

@verbatim|{
#lang racket/base
(require json
         (only-in "fsh/intake.fsh" canonical-of)     ; a profile, in FHIR Shorthand
         (only-in "qr2patient.map" transform)        ; a map, in the FHIR Mapping Language
         (only-in "Intake.cql" evaluate)             ; clinical logic, in CQL
         (only-in cql/value render))

(define answers (call-with-input-file "qr.json" read-json))
(define patient (transform answers #:validate (canonical-of "IntakePatient")))
(printf "~a, 65 or older: ~a\n"
        (hash-ref (car (hash-ref patient 'name)) 'text)
        (render (evaluate (list patient) #:define "Is 65 Or Older")))
}|

@verbatim|{
$ racket main.rkt
Ana Rivera, 65 or older: true
}|

A mistake in one of those files stops the build, at its line:

@verbatim|{
qr2patient.map:14:49: fml check error: `gendr` is not an element of Patient (did you mean `gender`?)
}|

@tt{raco fhir new pipeline my-pipeline} writes that project (the profile, the map, the library,
a form's answers and a test), and @tt{raco fhir guide racket} is the Racket route on one page.

From Python it is one package, @hyperlink["fhir-api/index.html"]{agentfhir}, with nothing
else to install. It is made for agents: @tt{agentfhir mcp} is the workspace's server for any MCP
client, @tt{Workspace} hands the same nine tools to a loop you write, and @tt{fhir.model(profile)}
is a pydantic class made from a profile, whose JSON Schema is what a language model is given to
fill in and whose objects the engine validates. Beside the Python libraries people use for FHIR today, each measured by a
program you can run:

@itemlist[
@item{@bold{More of the standard.} Of the 934 expressions in HL7's FHIRPath test suite it
answers 932 as the suite requires; @tt{fhirpathpy} answers 788. And where a Python library does
one thing (FHIRPath, or a class for each resource), this is FHIRPath, validation against an
implementation guide's profiles, terminology, FHIR Shorthand, CQL, the mapping language, SQL on
FHIR, search and a store. The usual tools for the rest are Java and Node programs.}
@item{@bold{Checks that catch what a validator catches.} Eight kinds of mistake planted in a
published example: it refuses all eight, as HL7's validator does; @tt{fhir.resources}, which
checks a resource's shape, refuses three.}
@item{@bold{Quick where there is work to do.} US Core's 230 published examples against the
guide's profiles: 2.1 s, where HL7's Java validator run as a process takes 49 s. One
expression over 5,000 Patients in one call: 55 ms, where a @tt{fhirpathpy} loop takes 194 ms.
For one small question of one small resource a pure-Python library is quicker (0.04 ms against
0.10 ms): nothing crosses between two processes there.}]

@section[#:tag "guide-language"]{A language from each implementation guide}

An implementation guide says what a resource of each of its profiles holds: which elements, the
names of its slices, the codes and units it fixes. That is the definition of a language, and
@tt{#lang fhir/ig} derives it. The rest of the first line names the guide: a published package,
or the folder of a guide you are writing.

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

@tt{us-core-blood-pressure}, @tt{systolic} and @tt{diastolic} are US Core's own names: nothing
was written for them. Run, the file prints the Observation as 66 lines of FHIR JSON; the
vital-signs category, the LOINC code of the panel and of each pressure, and the UCUM unit are
there because the guide fixes them. Built (@tt{raco make}), the resource is checked against the
profile by the validator, and a mistake stops the build where it was made:

@verbatim|{
wrong.rkt:5:11: fhir/ig build error: `status` is "finl", which is not one of its codes (did you mean `final`?): registered, preliminary, final, amended, corrected, cancelled, entered-in-error, unknown
 5 |   (status finl)
   |           ^^^^
}|

The file is a Racket module, so a form can compute its values (@tt{(value ,systolic)}), stand in a
function or a loop, and be required by a program. @tt{raco fhir language hl7.fhir.us.core} lists
a guide's words, @tt{raco fhir language hl7.fhir.us.core us-core-blood-pressure} one word's
elements and slices with a form to start from, and @tt{--form resource.json} writes any resource
in the language.

Three things were measured, each over published material:

@itemlist[
@item{@bold{The language says what the guide's authors wrote.} Every published example that
claims a profile of its guide — 871 resources of eleven guides (US Core 9.0.0 and 6.1.0, IPS,
mCODE, QI-Core, CH Core, CARIN Blue Button, SDC, Plan-Net, FR Core, BE Core) — is written as a form
in the guide's words, and that form, as text, read and built again, is the resource. Every one
compiles.}
@item{@bold{A program compiles when HL7's validator would accept the resource.} On 2,556
published and changed examples of US Core, QI-Core and CH Core, each judged by HL7's Java
validator beforehand: the same verdict on 2,520 (98.6%), and no program refused that HL7's
validator accepts. Of the 1,290 wrong resources, 763 cannot be written in the language at all.}
@item{@bold{A change to the guide breaks the programs it concerns, at their lines.} A guide's
files are what a module is built from: rename a slice, require an element or take a code out of
a value set, and the next build fails at the form that used it
(@hyperlink["https://github.com/oloveluck/fhir-examples/tree/main/examples/guide-language"]{a guide written new, with a program in its language}).}]

The same guide can be read as well as written: the cql package derives a CQL data model from
a guide's profiles, so a library retrieves @tt{[HomeReading]} and reads @tt{R.systolic} by the
guide's names (@hyperlink["https://oloveluck.github.io/cql/"]{cql}). Made from US Core and
QI-Core, it gives 97% of the elements the reference translator's own models for those guides
have, with the same types and mappings.

@section[#:tag "site"]{A guide's web site}

HL7 publishes every implementation guide as a web site made by its IG Publisher, a Java program
that runs Jekyll (Ruby) at the end. @tt{raco fhir-site build} makes the same site from the same
project folder (the guide's FSH output, its pages and its template) with neither Java nor Ruby:

@verbatim{
$ raco fhir-site build crd -o out --jobs 4
crd -> out/site
  1384 pages rendered, 1701 files copied
  made here: 9908 fragments, 1380 page stubs, 13 data files
  42 warnings (41 kinds), the commonest:
    x1 input/pagecontent/cards.md: the page keyword {% fragment %} is not done here
  ...
  11.0 s (changes 0.0, data 0.7, stubs 0.9, lists 0.7, files 0.5, fragments 6.3, pages 1.1, package 0.7, state 0.1)
$ raco fhir-site build crd -o out --jobs 4
crd -> out/site
  0 pages rendered, 0 files copied
  made here: 0 fragments (9908 kept from the last build), 0 page stubs, 0 data files
  ...
  0.6 s (changes 0.1, files 0.2, fragments 0.0, pages 0.1, state 0.1)
}

That is Da Vinci Coverage Requirements Discovery (CRD 2.2.1), compiled from its FSH by
@tt{raco fsh}, on four cores. On the same machine the official publisher takes 210 seconds for
it (262 the first time), and 218 for the International Patient Summary guide (IPS 2.0.1), which
builds here in about 15 seconds. The publisher also validates the guide and writes a QA report,
which this build does not. A second build makes only what a change reaches: nothing above, about
six seconds after an edit to one resource. Built again after any edit, the site is the site
built from nothing, file for file; that is tested for fifteen kinds of edit on IPS.

What it makes is held to an official run of IPS, file by file: the data files, the page stubs,
the profile tables and snapshots, the JSON views and downloads, the tree images, the guide's
lists, and the rendered pages. By default each page has a lighter frame of this toolkit's own,
with no HL7 logo; @tt{--shell template} keeps the guide template's frame. Limits below say what
it does not make yet.

@section{Install}

There are no downloads yet, so you build the tools once. You need
@hyperlink["https://racket-lang.org"]{Racket 9} to build them; the result runs without Racket on any
machine of the same kind.

@verbatim{
for r in fhir ucum fhirpath vcl cql fml fsh sql-on-fhir; do
  git clone https://github.com/oloveluck/$r.git
done
raco pkg install --link --auto --batch --no-docs \
  fhir/fhir fhir/fhir-spec ucum fhirpath vcl fhir/fhir-tx fhir/fhir-validation \
  cql fml fsh fhir/fhir-server fhir/fhir-lsp fhir/fhir-mcp fhir/fhir-api \
  fhir/fhir-site sql-on-fhir
fhir/build-tools.sh dist
export PATH="$PWD/dist/bin:$PATH"
}

The first two commands fetch the source and install it as Racket packages; after them every tool
already works as @tt{raco <tool>} (@tt{raco fsh}, @tt{raco cql}, …). @tt{build-tools.sh} builds the
standalone tools (@tt{fsh}, @tt{cql}, …) into @tt{dist/}, about 165 MB with the HL7 packages they
read; a standalone tool starts as quickly as its @tt{raco} form. The two forms take the same arguments; these pages write @tt{raco <tool>}.
@tt{fhir/tools-smoke-test.sh dist} then asks each of the fourteen for one piece of real work, with
nothing but the tools on the path, and prints a line for each.

@tt{fhir-server} needs the system's SQLite library. A tool also looks for FHIR packages in the
directories named by the environment variable @tt{FHIR_PACKAGE_PATH}.

@section{First steps}

Pick the one closest to what you came for. Each is a few lines and takes a few minutes.

@itemlist[
@item{@bold{Check a resource.} @tt{raco fhir-validate patient.json} reads a FHIR resource and lists
what is wrong with it: a code that is not allowed, a date that is not a date, a required field left
out. See @hyperlink["fhir-validation/index.html"]{fhir-validation}.}
@item{@bold{Write a rule for your data.} A @italic{profile} says what a valid resource looks like
in your setting ("every lab result names its patient"). You write it in FHIR Shorthand, with an
example, and @tt{raco fsh check} tells you whether the example passes, pointing at the line that
does not. Start with the @hyperlink["https://oloveluck.github.io/fsh/"]{fsh} quick start.}
@item{@bold{Ask a question of patient data.} A CQL library such as "who has had an HbA1c test, and
was the latest above 9 %?" runs over a folder of patient resources. See
@hyperlink["https://oloveluck.github.io/cql/"]{cql}.}
@item{@bold{Build a server from a guide, prose and all.} @tt{raco fhir-server build guide --list}
lists what a guide says in English that its generated server does not enforce; with
@tt{-o app --agent '<command>'} a coding agent implements it and the compiler checks it, and
@tt{raco fhir-server serve app} serves the result (@secref["build"]).}
@item{@bold{Run a server.} @tt{raco fhir-server serve-ig hl7.fhir.us.core} starts a FHIR server
that follows a published Implementation Guide: it accepts the resources the guide describes,
refuses invalid ones and answers the searches the guide requires. See
@hyperlink["fhir-server/index.html"]{fhir-server}.}
@item{@bold{Work through an AI agent.} @tt{raco fhir-mcp init my-workspace} (from Python's package: @tt{agentfhir mcp init my-workspace}) makes a folder that
Claude (or another agent) can work in: it writes the languages, checks them, stores data and
answers questions, and every change it makes is recorded with who, when and why. See
@hyperlink["fhir-mcp/index.html"]{fhir-mcp}.}
@item{@bold{See it all together.} @tt{fhir-examples/screening} is one small program written in seven
of the languages, from an intake form to a screening result. See
@hyperlink["https://oloveluck.github.io/fhir-examples/"]{fhir-examples}.}]

@section{How the pieces fit}

@itemlist[
@item{@bold{Everything is a FHIR resource.} A profile, a value set, a map, a library of logic are
themselves FHIR resources; each language is a shorter way to write one. So what one language
produces another can use: a profile written in FHIR Shorthand checks the patient a map produced; a
CQL library reads the same records a SQL on FHIR view turns into a table.}
@item{@bold{Things find each other by address.} Every definition has a web address (its
@italic{canonical url}). When one file refers to a value set or a profile by that address, the
tools find it, whether it is in another of your files, in a published package or in a store.}
@item{@bold{Mistakes are reported where they are.} Every tool reports a problem as
@tt{file:line:column}, with the line and a marker under the place. The same report is available as
JSON or as a FHIR OperationOutcome (@litchar{--format json|outcome}), so an editor or an agent can
read it too.}
@item{@bold{FHIR's operations are ordinary functions.} FHIR names its services with a dollar sign:
@tt{$validate}, @tt{$expand}, @tt{$transform}, @tt{$evaluate-measure}. Here each is a function you
can call from a program, and the same function is what the server answers with over HTTP.}
@item{@bold{For programmers: each file is a module.} In Racket, a file in one of the languages can
be required like any other module: @racket[(require "profile.fsh")] gives its compiled resources,
@racket[(require "screening.cql")] a function over a patient's data. A mistake in the file stops
the build, at its line. The @hyperlink["fhir/index.html"]{fhir} page has the details.}]

@section[#:tag "versions"]{FHIR versions: R4, R5 and R6}

FHIR comes in versions, and a record written for one is not a record of another: a prescription
names its medicine as @tt{medicationCodeableConcept} in R4 and as @tt{medication.concept} in R5 and
R6. Most published guides are written for R4 (version 4.0.1). R5 (5.0.0) is the current release. R6
is still being balloted; what ships here is its fourth ballot (6.0.0-ballot4), so "R6" on this page
means that ballot. A program reads one version at a time: you say which, or the guide you name
says it. Every command says it the same way, @tt{--fhir-version}, and takes the version
(@tt{4.0.1}), the release (@tt{R4}) or, for the ballot, @tt{6.0.0}; one the toolkit does not read is
refused with the list of those it does.

@tabular[#:style 'boxed #:sep @hspace[2]
(list (list @bold{what} @bold{R4} @bold{R5} @bold{R6} @bold{how the version is said})
      (list "read, check and write resources" "yes" "yes" "yes" @elem{the version's types: @tt{fhir/r4}, @tt{fhir/r5}, @tt{fhir/r6}})
      (list "validate, against FHIR and against a guide's profiles" "yes" "yes" "yes" @elem{@tt{raco fhir-validate --fhir-version …}; else the guide's or the resource's own; a program's own loaded version})
      (list "FHIRPath" "yes" "yes" "yes" @elem{@tt{raco fhirpath … --fhir-version …} (R5 when not said)})
      (list "FHIR Shorthand: profiles, examples, a whole guide" "yes" "yes" "yes" @elem{@tt{fhirVersion} in @tt{sushi-config.yaml}, or @tt{--fhir-version}})
      (list "a server generated from a guide" "yes" "yes" "yes" "the guide's own version")
      (list @elem{a server declared in @tt{#lang fhir/capability}} "no" "no" "yes" "always R6")
      (list "the store: load, index, search" "yes" "yes" "yes" @elem{@tt{raco fhir-server load --fhir-version …}})
      (list "measures: CQL evaluated over a store" "yes" "yes" "yes" @elem{@tt{raco fhir-server evaluate-measure --fhir-version …}; the report in the version's shape})
      (list "SQL on FHIR views" "yes" "yes" "yes" @elem{@tt{raco sql-on-fhir run --fhir-version …}})
      (list "terminology: value sets and code systems" "yes" "yes" "yes" @elem{@tt{raco fhir-tx … --fhir-version …} (the version's core package), with any @tt{--package}})
      (list "the mapping language" "yes" "yes" "yes" @elem{@tt{raco fml … --fhir-version …} (R5 when not said); a workspace's own version})
      (list "CQL" "yes" "yes" "yes" @elem{@tt{using FHIR version '4.0.1'}, @tt{'5.0.0'} or @tt{'6.0.0-ballot4'}; QI-Core, US Core and QDM read 4.0.1})
      (list @elem{the agent workspace (@tt{fhir-mcp})} "yes" "yes" "yes" @elem{@tt{fhirVersion} in @tt{workspace.yaml} or @tt{sushi-config.yaml}; @tt{raco fhir-mcp init --fhir-version …}})
      (list @elem{Python (@tt{agentfhir}), and the function server under it} "yes" "yes" "yes" @elem{@tt{FhirContext.r4()}, @tt{.r5()}, @tt{.r6()}; @tt{raco fhir-api --fhir-version …}}))]

How far each is held to someone else's answers differs, and it is the honest order of trust. R4 is
where the published guides are, so R4 is held to their own packages and examples and, case by
case, to HL7's Java validator. R5 is held to HL7's test suites (FHIRPath, the validator's cases,
the terminology suite). R6 has no published suites or guides yet: it is held by this project's own
tests alone. One of them writes the same small guide in FHIR Shorthand for each of the three
versions, packs it, serves it, and checks that each server stores a record written in its
version's words and refuses one written in another's
(@tt{fhir-server/tests/versions-test.rkt}); another reads, writes and reads again every resource of
the R6 package (2,805; R5's 2,968 and R4's 4,581 the same way); a third runs one workspace session
in each version through every language: FHIR Shorthand staged and committed, search, FHIRPath, a
view, SQL and the trail, a map and a CQL library (@tt{fhir-mcp/tests/versions-workspace-test.rkt});
a fourth asks every command line the same things under each version, a measure evaluated over a
store among them (@tt{fhir-examples/tests/family-versions-test.rkt}); and the Python package asks a
context of each version the same things (@tt{clients/python/tests/test_versions.py}). Writing them
found the R5 trail's reason written in an element R5 does not have, and a measure's report in R4's
shape under every version.

CQL needs one more sentence. CQL reads data through a model of it, and the reference CQL
translator publishes a FHIR model for 4.0.1 only. The models for 5.0.0 and 6.0.0-ballot4 are made
here, from each version's core package, by the rules the 4.0.1 model follows: made from the R4
package the same way, the result is the reference's model class for class. So a library written
for R5 or R6 runs, but what it is translated to cannot be compared with a reference translator's,
because there is none for those versions.

@section{The packages in this repository}

Each language lives in a repository of its own (the links in the table above). This repository
holds what they share and the tools around them.

@itemlist[
@item{@hyperlink["fhir/index.html"]{fhir}: the foundation. FHIR resources read, checked and written
as JSON, for FHIR versions R4, R5 and R6; the machinery the other packages build on. @tt{raco fhir}.}
@item{@tt{fhir-spec}: the HL7 packages the tools read (the FHIR specification itself and the
Implementation Guides the tests use). Data only.}
@item{@hyperlink["fhir-validation/index.html"]{fhir-validation}: the validator. @tt{raco fhir-validate}.}
@item{@hyperlink["fhir-tx/index.html"]{fhir-tx}: the terminology service: which codes a value set
holds, whether a code is in it, what a code means. @tt{raco fhir-tx}.}
@item{@hyperlink["fhir-server/index.html"]{fhir-server}: FHIR servers, generated from an
Implementation Guide or declared in a short file, over a SQLite store. @tt{raco fhir-server}.}
@item{@hyperlink["fhir-lsp/index.html"]{fhir-lsp}: a language server, so an editor underlines
mistakes in the five text languages as you type. @tt{raco fhir-lsp}.}
@item{@hyperlink["fhir-mcp/index.html"]{fhir-mcp}: the workspace an AI agent works in.
@tt{raco fhir-mcp}.}
@item{@hyperlink["fhir-api/index.html"]{fhir-api}: the toolkit from Python (the @tt{agentfhir}
package) and from any other language: its functions over one small protocol. @tt{raco fhir-api}.}
@item{@tt{fhir-site}: a guide's web site, as the IG Publisher makes it (@secref["site"]).
@tt{raco fhir-site}.}]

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

@section{Limits}

Each page ends with a list of what its package does not do. The largest across the project:

@itemlist[
@item{FHIR is read and written as JSON only, never XML.}
@item{@tt{build} trusts the agent's tests and declines as far as the check goes: a test that holds
the wrong thing, or a decline the review accepts wrongly, is not caught. The code it writes is
Racket or CQL, run by @tt{raco}: a built server needs Racket.}
@item{R6 is its fourth ballot, held by this project's own tests. CQL's FHIR models for R5 and R6
are made here, not published by the reference translator (@secref["versions"]).}
@item{The validator does not follow references to check what they point at.}
@item{The terminology service only knows the code systems in the packages it is given. SNOMED CT and
LOINC are not shipped, so a value set defined by a rule over them cannot be listed out, though a
value set that lists its codes works.}
@item{CQL computes FHIR Measures of every published kind but composite scoring, for subjects that
are patients.}
@item{The mapping language runs every transform but @tt{dateOp}.}
@item{A guide's web site lacks, without an official run beside it, the value set expansions
only a terminology server makes, the narratives of the resource types the IG Publisher draws with
renderers of their own that are not ported yet, and the QA report. Its spreadsheets size their
columns by Calibri's metrics, so widths differ a little from the IG Publisher's. The XML and
Turtle views, and the Schematron, are not made.}
@item{FHIR Shorthand reproduces most, not all, of what the reference compiler (SUSHI) writes for the
published guides it is tested on; @tt{TESTING.md} in each repository has the numbers.}]

@section{Trademarks}

HL7, FHIR and the FHIR [FLAME DESIGN] are the registered trademarks of Health Level Seven
International and their use does not constitute endorsement by HL7. This project is not affiliated
with HL7.
