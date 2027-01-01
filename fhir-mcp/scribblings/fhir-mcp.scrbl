#lang scribble/manual
@(require (for-label racket/base racket/contract fhir/mcp/tools fhir/mcp/server fhir/mcp/workspace fhir/mcp/verbs))

@; tt : code inside a sentence, exactly as typed (scribble's own tt would turn -- into a dash and
@; 'x' into curly quotes)
@(require (only-in scribble/core element))
@(define (tt . text) (element 'tt text))

@title{fhir-mcp: a FHIR workspace for an AI agent}

@tt{fhir-mcp} gives an AI agent such as Claude a place to work with health data: files to write in, a
checker, a store for the data, and a record of what it did. You say what you want ("record these lab results", "who has an
HbA1c above 9 %?", "no result may be entered without a patient"); the agent writes it in one of
FHIR's languages, the tools check it and run it, and every change to the data is kept with who made
it, when, why and from what.

The @hyperlink["https://modelcontextprotocol.io"]{Model Context Protocol} (MCP) is the standard way an
agent is given tools. This is an MCP server whose tools work on a @italic{workspace}, a folder on your
machine. You can run the same tools yourself from the shell.

Part of the @hyperlink["https://oloveluck.github.io/fhir/"]{fhir} family of FHIR languages and tools.

@table-of-contents[]

@section{What you can do with it}

Things you can ask an agent that has a workspace, and what happens:

@itemlist[
@item{@bold{Record data.} The agent writes the resources (a patient, a result), each is validated,
and nothing invalid is stored.}
@item{@bold{Find its way around data it has not seen}: what kinds of record there are, which codes
they use and what those are called, what is recorded about one patient.}
@item{@bold{Ask questions of the data}: find records by FHIR search, compute per patient with CQL
("the latest HbA1c for each patient"), turn records into tables and ask those in SQL.}
@item{@bold{Correct data} by writing only what changes, with the reason kept.}
@item{@bold{Make rules the data must keep.} A rule is a FHIR profile; once it is in force, a change
that breaks it is refused, with the value that broke it.}
@item{@bold{See why.} Why one patient got the answer they did; who changed a value, when, why, and
what it was before.}
@item{@bold{Convert data}: a filled-in form into a Patient, one shape into another, with a map.}
@item{@bold{Publish definitions}: profiles, value sets and libraries with versions, kept in the same
store, mirrored as text for git.}
@item{@bold{Stand up a server}: a FHIR server over the same data, declared in a short file. (This one
needs the @hyperlink["https://oloveluck.github.io/fhir/#(part._source)"]{source install}.)}]

@section[#:tag "first"]{A first example}

@bold{1. Install} the tools as the @hyperlink["https://oloveluck.github.io/fhir/"]{family's front
page} describes.

@bold{2. Make a workspace.}

@verbatim{
$ fhir-mcp init clinic
wrote clinic/workspace.yaml
wrote clinic/.mcp.json
wrote clinic/CLAUDE.md
wrote clinic/.gitignore
}

@tt{workspace.yaml} is its settings; @tt{.mcp.json} is what tells Claude Code how to start the
server; @tt{CLAUDE.md} is a short note telling the agent where to begin. The data will live in
@tt{clinic/fhir.db}, created the first time something is stored.

@bold{3. Open the folder with your agent.} With Claude Code, run @tt{claude} inside @tt{clinic/}: it
reads @tt{.mcp.json} and starts the server. For another client, the entry is:

@verbatim|{{ "mcpServers": {
    "fhir": { "command": "fhir-mcp",
              "args": ["--workspace", "/path/to/clinic"] } } }}|

Each step below shows what you ask, what the agent writes, and the command that does the same from the
shell. To follow without an agent, keep the @tt{.fsh} files beside @tt{clinic/} and run the commands
inside it.

@bold{4. Ask for something.} For example: @italic{"Record a patient, Ann Lee, born 25 December 1974,
and her HbA1c of 9.4 % on 1 September 2025. It is from the lab report."} The agent writes the two
resources in FHIR Shorthand, here @tt{results.fsh}:

@verbatim|{Instance: ann
InstanceOf: Patient
* name.given = "Ann"
* name.family = "Lee"
* gender = #female
* birthDate = "1974-12-25"

Instance: a1c-1
InstanceOf: Observation
* status = #final
* code = http://loinc.org#4548-4 "Hemoglobin A1c"
* subject = Reference(Patient/ann)
* effectiveDateTime = "2025-09-01"
* valueQuantity = 9.4 '%'}|

It then @italic{stages} them, which checks each one and says what would change, and @italic{commits}
the stage, which writes them:

@verbatim|{$ fhir-mcp call stage fsh=@../results.fsh
{"changes":[{"action":"create","resource":"Patient/ann"},
            {"action":"create","resource":"Observation/a1c-1"}],"errors":0,
 "next":"commit stage=stage-1 writes the 2 change(s) to the store fhir.db","stage":"stage-1"}
$ fhir-mcp call commit stage=latest agent="Dr Ng" reason="entered from the lab report"
{"agent":"Dr Ng", … "reason":"entered from the lab report","stage":"stage-1",
 "written":[{"ok":true,"resource":"Patient/ann","status":"201 Created","version":"Patient/ann/_history/1"},
            {"ok":true,"resource":"Observation/a1c-1","status":"201 Created","version":"Observation/a1c-1/_history/1"}]}}|

@bold{5. Add a rule.} @italic{"An HbA1c must be between 3 and 20 %."} The agent writes a profile with
that rule, here @tt{rule.fsh}:

@verbatim|{Profile: A1cResult
Parent: Observation
Id: a1c-result
* obeys a1c-range

Invariant: a1c-range
Description: "An HbA1c is between 3 % and 20 %"
Severity: #error
Expression: "code.coding.where(system = 'http://loinc.org' and code = '4548-4').exists() implies (value.ofType(Quantity).value >= 3 and value.ofType(Quantity).value <= 20)"}|

Then it puts the rule in force:

@verbatim|{$ fhir-mcp call write path=rule.fsh text=@../rule.fsh enforce:=true
{ … "enforced":["Observation: http://example.org/fhir/StructureDefinition/a1c-result"], … "problems":[], … "written":true}}|

From then on a result that breaks it is refused. Here @tt{bad.fsh} holds a second HbA1c of Ann's,
@tt{a1c-2} on 3 November 2025, typed as 94 %:

@verbatim|{$ fhir-mcp call stage fsh=@../bad.fsh
{"changes":[{"action":"create","errors":["../bad.fsh:7: Observation: a1c-range: An HbA1c is between 3 % and 20 %
  (found valueQuantity.value = 94)"],"resource":"Observation/a1c-2"}],"errors":1, …}}|

The message names the rule, the value it found, and the line that wrote it.

@bold{6. Correct something, and look back.} Say @tt{a1c-2} was stored as 9.9 %, and the report says 8.9.
The agent writes only what changes, here @tt{fix.fsh}:

@verbatim|{Instance: Observation/a1c-2
* valueQuantity = 8.9 '%'}|

It stages that and commits it with the reason:

@verbatim|{$ fhir-mcp call stage fsh=@../fix.fsh
{"changes":[{"action":"update","changed":["valueQuantity.value: 9.9 → 8.9"],"resource":"Observation/a1c-2"}],"errors":0, …}
$ fhir-mcp call commit stage=latest agent="Dr Ng" reason="typing error: the report says 8.9"}|

@tt{fhir-mcp call describe ref=Observation/a1c-2/_history} then says, in short:

@verbatim|{version 2  Dr Ng  "typing error: the report says 8.9"  value: 9.9 → 8.9
version 1  Dr Ng  "November result"                    created}|

Nothing is overwritten: every version is kept, each with who made it, when, why, and the text it
was written from.

@section{What is in a workspace}

@tabular[#:style 'boxed #:sep @hspace[2]
(list (list @bold{In the folder} @bold{What it is})
      (list @tt{workspace.yaml} @elem{the settings (@secref["config"])})
      (list @tt{fhir.db} "the store: a SQLite database holding every resource, every earlier version of it, and the record of each change")
      (list "your files" @elem{programs in the languages (@secref["files"]); they can be deleted and got back from the store})
      (list @tt{sushi-config.yaml} "optional: the implementation guide, which gives your definitions a name, a version and a status")
      (list @tt{export/} "the definitions in the store written out as text, for git (a SQLite file cannot be compared or merged)")
      (list @tt{.fhir-mcp/} "what the tools remember between calls: results and stages")
      (list @elem{@tt{.mcp.json}, @tt{CLAUDE.md}, @tt{.gitignore}} "how an agent starts, and what git should leave out (the store)"))]

@section[#:tag "tools"]{The nine tools}

The agent has nine tools, the same nine whatever the language. A person can run any of them from
the shell too (@secref["shell"]).

@tabular[#:style 'boxed #:sep @hspace[2]
(list (list @bold{Tool} @bold{What it does})
      (list @tt{write} "saves a file and answers its problems in the same call, each at its line; can also bring a stored definition back as a file")
      (list @tt{check} "lists every problem in the workspace; with the data too, every stored resource that breaks a rule")
      (list @tt{run} @elem{runs a file against the data and keeps the result under a name (@tt{result://…})})
      (list @tt{query} "asks once without a file: a FHIRPath or CQL expression, a FHIR search, where a word occurs in the data, a value set, or SQL over the views, the tables and earlier results")
      (list @tt{explain} "says why one patient or one resource got the answer it did, step by step")
      (list @tt{describe} "reads anything back: what the data holds, one patient's record in brief, a result, a resource (as JSON or as FHIR Shorthand), its history, a definition, what an element or an operation is")
      (list @tt{apply} @elem{applies a FHIR operation (@tt{$validate}, @tt{$expand}, @tt{$transform}, @tt{$evaluate-measure} …)})
      (list @tt{stage} "prepares a change to the data: each resource checked and compared with what is stored")
      (list @tt{commit} "writes a stage, all of it or none, and records who, when, why and from what"))]

The split between @tt{stage} and @tt{commit} is deliberate. Staging shows what would change and
whether it is allowed, and changes nothing; only a stage with no errors can be committed.

@section[#:tag "session"]{One tool instead: a session}

Each of the nine tools answers with text, so an agent that wants to use one answer in the next
question has to copy it. There is a tenth tool, @tt{eval}, that works differently: it evaluates Racket in
a session over the same workspace, where names and data stay from one call to the next.

@verbatim|{(use "hl7.fhir.us.core")
(define ann (us-core-patient (id "ann") (identifier (system "http://clinic.example/mrn") (value "1"))
                             (name (given "Ann") (family "Lee")) (gender female)))
(keep! ann #:why "registered at the front desk" #:by "Front desk")
(fhirpath "name.family" (resources "Patient?gender=female"))}|

The profiles of an implementation guide are words here, so a mistake in a resource is refused when
it is written. What is kept is checked and recorded just as @tt{stage} and @tt{commit} do it.

It is off unless you ask for it, because it is not a sandbox: @bold{the code an agent sends runs with your files
and your permissions}, as it would in a shell. Give it to an agent you would trust with one.

@verbatim|{fhir-mcp init --eval my-workspace     # register it for an agent, beside the nine tools
fhir-mcp --eval                       # the server with it
fhir-mcp --verbs eval                 # the server with it alone: a quarter of the tool text
fhir-mcp repl                         # the same session at your own terminal}|

@tt{fhir guide session} is one page that goes from a rule to a corrected result.

@section[#:tag "files"]{The files an agent writes}

The file's ending says which language it is in.

@tabular[#:style 'boxed #:sep @hspace[2]
(list (list @bold{File} @bold{Language} @bold{Running it gives} @bold{Explaining it gives})
      (list @tt{*.fsh} "FHIR Shorthand: profiles, value sets, example resources" "the resources it defines, each example checked" "a resource's problems, each at the rule that caused it")
      (list @tt{*.cql} "Clinical Quality Language: logic over a patient's record" "every definition's value for every patient, with counts" "one patient's answer, down to the records that were used")
      (list @tt{*.fhirpath} "one FHIRPath expression" "its value over each resource" "the value of each part of it")
      (list @tt{*.vcl} "one VCL expression: a value set" "the codes it holds" "which part of it holds a given code")
      (list @elem{@tt{*.map}, @tt{*.fml}} "FHIR Mapping Language: a conversion" "each source converted, the result checked" "one conversion, its problems at the map's rules")
      (list @elem{@tt{*.sof}, @tt{*.view.json}} "a SQL on FHIR view: a table over resources" "its rows" "the rows one resource gives, and why")
      (list @tt{*.sql} "SQL, as SQL on FHIR writes it: CREATE VIEW makes a table over the views, a SELECT alone is a query" "the query's rows, with its parameters" "")
      (list @tt{*.json} "any FHIR resource" "its validation" "its problems")
      (list @tt{sushi-config.yaml} "the implementation guide" "what the workspace defines, as a list" "")
      (list @tt{*.capability.rkt} "a FHIR server, declared (source install only)" "the server, started over the workspace's store" "what it supports"))]

What one file defines, the others can use by its address: a CQL library reads a value set written
in VCL; examples are checked against the profiles beside them; what a map produces is checked as it
is produced.

@section[#:tag "reading"]{Data the agent has not seen}

Often the data is already there: a store loaded from a hospital's export, with codes and shapes nobody
has described to the agent. @tt{fhir-server load fhir.db <folder>} loads FHIR JSON or a bulk export
into the workspace's store. Three questions then show what is in it, and each answer names the next
call. The answers here are from the example above, after a second patient, Bo Ruiz, and his result were
added.

@italic{What is here?}

@verbatim|{$ fhir-mcp call describe ref=data
{"data":"the SQLite store /home/you/clinic/fhir.db (resources as JSONB; FHIR search; SQL)",
 "next":"describe ref=\"data/<Type>\": what a type's resources hold (its codes with their names,
         references, dates, elements); query language=find text=\"<words>\": where a word occurs
         and the search that finds it",
 "resources":13,"types":{"AuditEvent":4,"Observation":3,"Patient":2,"Provenance":4}}}|

@tt{describe ref=data/Observation} then says what the Observations hold: the codes they use with
their names and how often (@tt{4548-4 "Hemoglobin A1c" ×3}), what they refer to, the span of their
dates, the units of their values, and which elements every one of them carries.

@italic{Where is the thing I was asked about?}

@verbatim|{$ fhir-mcp call query language=find text=hemoglobin
{"columns":["where","value","text","resources","search","referencedBy"],"kind":"table",
 "result":"result://r1","summary":{"found":1},"total":1,"rows":[
{"where":"Observation.code, combo-code","value":"http://loinc.org|4548-4","text":"Hemoglobin A1c",
 "resources":3,"search":"Observation?code=http://loinc.org|4548-4","referencedBy":null}
]}}|

The words were found as the name of a code; the row gives the code and the search that finds its
resources.

@italic{What is recorded about this patient?}

@verbatim|{$ fhir-mcp call describe ref=Patient/ann as=summary
{"holds":{"Observation":2},"is":{"birthDate":"1974-12-25","gender":"female","name":"Ann Lee"},
 "next":"query language=search text=\"<Type>?patient=Patient/ann&_sort=-date&_count=20\" for a
         page of one type, newest first …",
 "resource":"Patient/ann","trail":{"AuditEvent":1,"Provenance":1}}}|

With @tt{asof=<a time>} the summary also says which hospital stays were open at that time, which
is what "the current visit" means in a question asked at a time. A search answers a page of rows,
one resource to a row, with what each holds (its code, value, date, subject) rather than its JSON,
and @tt{total}, every match. @tt{fhir guide data} is the one page an agent reads for this.

@section[#:tag "tables"]{Tables over the data}

Some questions are easier asked of a table. A @italic{view} (a SQL on FHIR ViewDefinition) turns
one kind of resource into rows. It is written in a @tt{.sof} file, whose columns are FHIRPath
expressions, or as the standard's JSON. A @tt{.sql} file holds plain SQL over the views: @tt{CREATE
VIEW} there makes a table that a single view cannot, such as a join.
Here two views give the HbA1c results and the patients, and a SQL view joins them:

@verbatim|{$ cat a1c.sof
CREATE VIEW a1c WITH (status = 'active') AS
SELECT subject.getReferenceKey(Patient) AS patient,
       effective.ofType(dateTime) AS date,
       value.ofType(Quantity).value AS value
FROM Observation
WHERE code.coding.where(system = 'http://loinc.org' and code = '4548-4').exists()
$ cat patients.sof
CREATE VIEW patients WITH (status = 'active') AS
SELECT getResourceKey() AS id,
       name.first().given.first() + ' ' + name.first().family AS name
FROM Patient
$ cat latest_a1c.sql
CREATE VIEW latest_a1c AS
SELECT p.name, a.date, a.value
FROM a1c a JOIN patients p ON p.id = a.patient
WHERE a.date = (SELECT max(date) FROM a1c WHERE patient = a.patient)
$ fhir-mcp call query language=sql text="SELECT * FROM latest_a1c ORDER BY name" as=csv
name,date,value
Ann Lee,2025-11-03,8.9
Bo Ruiz,2025-10-10,6.1}|

@tt{latest_a1c} is now a table like any other. A @tt{SELECT} alone in a @tt{.sql} file is a
@italic{query}: no table, but run, with the parameters it declares:

@verbatim|{$ cat above.sql
-- @param: limit decimal
SELECT name, value FROM latest_a1c WHERE value > :limit
$ fhir-mcp call run path=above.sql 'parameters:={"limit": 8}' as=csv
name,value
Ann Lee,8.9}|

And a resource type is a table with no view written: @tt{FROM fhir.Observation o} reads the
Observations, and @tt{o.<FHIRPath>} is a column (a view is made for it):

@verbatim|{$ fhir-mcp call query language=sql text="SELECT o.value.ofType(Quantity).value AS value FROM fhir.Observation o WHERE o.subject.getReferenceKey(Patient) = 'bo'" as=csv
value
6.1}|

Each @tt{.sql} file is also what the standard defines: its SQL views and queries are SQLView and
SQLQuery Libraries of the workspace, found by their canonicals. Over a store, a view's rows are computed
once and kept until the data or the view changes, so a view over a million resources is slow the first
time only.

If you already have queries written for a relational schema, the agent can define the schema's tables
over the FHIR store once, and the queries then run as they stand. @tt{fhir guide tables} is the
agent's page for it.

@section[#:tag "changes"]{Saying only what changes}

To change a stored resource the agent does not send the resource back. It names it (@tt{Type/id}) and
writes the rules that change, as in the correction above. A rule can also add something:

@verbatim|{$ cat ../note.fsh
Instance: Observation/a1c-2
* valueQuantity = 8.7 '%'
* note.text = "typing error: the report says 8.7"
$ fhir-mcp call stage fsh=@../note.fsh
{"changes":[{"action":"update","changed":["note: added [{\"text\":\"typing error: the report says 8.7\"}]",
 "valueQuantity.value: 8.9 → 8.7"],"resource":"Observation/a1c-2"}],"errors":0,
 "next":"commit stage=stage-6 writes the 1 change(s) to the store fhir.db","stage":"stage-6"}}|

The rules are laid over the stored resource, the result is checked like any other change, and the
record of the commit keeps the three lines as they were written. After the commit the table above
reads @tt{Ann Lee,2025-11-03,8.7}.

@section{Rules the data must keep}

A rule is a FHIR @italic{profile}, written in FHIR Shorthand: "an HbA1c is between 3 and 20 %", "a
blood pressure has a systolic and a diastolic value in mm[Hg]", "every result names its patient".
Putting it in force is one line in @tt{workspace.yaml} (@tt{profiles:}), or
@tt{write … enforce:=true}, or a @tt{global:} line in the implementation guide.

Once in force, a rule is applied whenever data is staged, so a change that breaks it cannot be
committed. @tt{check data:=true} applies the rules to everything already stored and counts what
breaks which rule, so you can see what a new rule would catch. The workspace guide
(@tt{fhir guide workspace}) has a cookbook of common rules.

@section{The record of every change}

Each commit leaves two FHIR resources in the store beside the data: a @italic{Provenance}, which
says which versions it wrote, who the agent was, the reason given, and the source text it wrote
them from (kept whole, with its SHA-1); and an @italic{AuditEvent}, a plain log entry. With @tt{audit: all} in the settings, every run and query leaves an AuditEvent too.

Because the record is data, it can be asked about like any other:

@verbatim|{$ fhir-mcp call query language=sql \
    text="SELECT type, id, versionId, agent, reason, at FROM trail ORDER BY recorded" as=csv
type,id,versionId,agent,reason,at
Patient,ann,1,Dr Ng,entered from the lab report,../results.fsh:1
Observation,a1c-1,1,Dr Ng,entered from the lab report,../results.fsh:14
Observation,a1c-2,1,Dr Ng,November result,../november.fsh:7
Observation,a1c-2,2,Dr Ng,typing error: the report says 8.9,../fix.fsh:2
Patient,bo,1,Dr Ng,"Bo Ruiz registered, with his result",../bo.fsh:1
Observation,bo-a1c,1,Dr Ng,"Bo Ruiz registered, with his result",../bo.fsh:14
Observation,a1c-2,3,Dr Ng,typing error: the report says 8.7,../note.fsh:3}|

@tt{trail} is one row for each version a commit wrote; @tt{at} is the file and line it came from.
@tt{describe ref=Observation/a1c-2/_history} gives one resource's versions with what changed in each.

@section{Definitions, versions and git}

Profiles, value sets, libraries and maps are FHIR resources too, and the store keeps them with the
data. An @italic{implementation guide} (@tt{sushi-config.yaml}) gives them a shared name, version
and status: @tt{draft} while you work, @tt{active} once released. A released definition does not
change; changing it means a new version, and the old one is kept.

The files are working copies. Delete one and the definition is still in the store;
@tt{write path=lab.fsh ref=<its address>} brings it back as text. Because git cannot compare a
database, every commit of a definition also rewrites @tt{export/}: the same definitions as text
files, which is what you put in git. @tt{fhir-mcp export --check} tells a build whether that
folder is up to date.

@tt{fhir guide ig} is the full account: versions, pinning a version, what depends on what.

@section{Guides the agent reads}

The server carries short guides written for an agent. An agent reads them as @tt{learn://<topic>}; you can print the same text with @tt{fhir guide <topic>}.

@tabular[#:style 'boxed #:sep @hspace[2]
(list (list @tt{fhir} "FHIR itself: which resource holds which fact, the shapes that recur, the usual code systems")
      (list @tt{workspace} "the workspace: the tools, which language for which question, rules, the record of changes")
      (list @tt{data} "reading a store in one page: what a type holds, a patient as of a time, words to codes, search, rows")
      (list @tt{tables} "a relational schema defined over the data, as views and SQL")
      (list @elem{@tt{fsh}, @tt{cql}, @tt{fhirpath}, @tt{vcl}, @tt{fml}, @tt{sql-on-fhir}} "each language: a cheat sheet, a worked example, common problems")
      (list @tt{ig} "the implementation guide: definitions, versions, the store in git")
      (list @tt{session} @elem{the workspace as a Racket session (@secref["session"])})
      (list @tt{capability} "FHIR servers you declare (source install only)")
      (list @tt{search} "FHIR search")
      (list @tt{racket} "the same languages in a Racket program, with no workspace (source install only)"))]

The repository's
@hyperlink["https://github.com/oloveluck/fhir/blob/main/.claude/skills/fhir/SKILL.md"]{@tt{fhir} skill}
is where an agent without MCP starts: which tool for which job, and a whole session from creating data
to a table.

@section[#:tag "config"]{Settings: workspace.yaml}

Every line is optional.

@verbatim|{fhirVersion: 4.0.1                 # or 5.0.0, or 6.0.0-ballot4; every language follows it
canonical: http://example.org/fhir # where the addresses of your definitions begin
data: fhir.db                      # the store; or a folder of JSON, or a FHIR server
export: export/                    # where the definitions are written as text for git
packages:                          # published FHIR packages to work against
  - hl7.fhir.us.core-6.1.0
profiles:                          # the rules in force, by resource type
  Observation: http://example.org/fhir/StructureDefinition/a1c-result
audit: commits                     # or all: also record every run and query
parameters:                        # values for CQL parameters
  Measurement Period: Interval[@2025-01-01T00:00:00.000, @2025-12-31T23:59:59.999]
allowRemoteWrites: false           # a FHIR server is only written to when this is true
models:                            # a CQL data model made from your own logical models
  Clinic: http://example.org/fhir patient=Member birthDate=born version=1.0}|

When there is a @tt{sushi-config.yaml}, the FHIR version, the canonical, the packages and the rules
it states are taken from it, since they belong to the guide.

A FHIR server that needs a token reads it from the environment variable @tt{FHIR_AUTHORIZATION}
(the whole header value). A token is never kept in a file.

@section[#:tag "shell"]{Without an agent: from the shell}

Every tool can be run by hand, which is how you check what an agent did, or script it.

@verbatim|{fhir-mcp call stage fsh=@results.fsh     # one tool; @file passes a file's text
fhir-mcp call commit stage=latest reason="from the lab report" agent="Dr Ng"
fhir-mcp call describe ref=Observation/a1c-2/_history
fhir-mcp batch session.txt                # many calls in one go, one per line
fhir-mcp tools                            # the nine tools and their arguments
fhir-mcp export --check                   # is export/ up to date?}|

Run them inside the workspace folder, or add @litchar{--workspace <dir>}. An argument is
@tt{name=value}; @tt{name=@"@"file} gives a file's contents; @tt{name:=<json>} gives a number, true or
false, or a JSON object. A call that finds errors exits with status 1.

With the downloaded tools each call takes two or three seconds, most of it starting the program. Put many
calls in one @tt{batch}, which starts once.

With the source install (@tt{raco fhir-mcp}) the first call starts a background process that answers
the next ones in about a third of a second. It reads the workspace afresh for every call, so the answers
are the same, and it stops after five minutes without one. Set @tt{FHIR_MCP_DAEMON=0} to turn it off.

@section{Words used here}

@itemlist[
@item{@bold{MCP} (Model Context Protocol): the standard by which an AI agent is offered tools.}
@item{@bold{Workspace}: the folder an agent works in, with its settings, files and store.}
@item{@bold{Store}: the SQLite database (@tt{fhir.db}) that holds the resources and their history.}
@item{@bold{Resource}: one FHIR document, such as a Patient or an Observation.}
@item{@bold{Profile}: a set of rules for a kind of resource. Here, the rules the data must keep.}
@item{@bold{Stage}, @bold{commit}: a change prepared and checked, then written.}
@item{@bold{Provenance}, @bold{AuditEvent}: the FHIR resources that record who changed what and
why, and that something happened.}
@item{@bold{Implementation guide}: the named, versioned collection of a workspace's definitions.}
@item{@bold{Canonical}: the web address that names a definition.}
@item{@bold{View}: a SQL on FHIR ViewDefinition, which turns resources into the rows of a table.}]

@section{Limits}

@itemlist[
@item{One workspace to a server, one request at a time, over standard input and output.}
@item{A CQL library names the FHIR version the workspace's data is (@tt{using FHIR version
'4.0.1'}, @tt{'5.0.0'} or @tt{'6.0.0-ballot4'}); one that names another is told so at its @tt{using}
line. Only the 4.0.1 model is the reference CQL translator's: the other two are made here from the
version's core package.}
@item{R6 is not final: this is its fourth ballot, and no published guide or suite is written for it
yet.}
@item{Listing a value set's codes uses the code systems in the packages. SNOMED CT and LOINC are not
shipped, so a value set defined by a rule over them cannot be listed, though one that lists its
codes works.}
@item{Each stored version is a whole resource. A change can be given as only the rules that differ
(@secref["changes"]); given as a whole resource, it replaces the stored one, and the staged change
lists every path that differs, including what the new version leaves out.}
@item{SQL is one reading statement (@tt{SELECT}, @tt{WITH}, @tt{VALUES}); it cannot change the data.}
@item{FHIR search follows one step of a chain (@tt{subject.name=…}, @tt{medication.code=…}) but
not a reverse chain (@tt{_has}) or a longer one; such a search is refused rather than answered
wrongly. The same question is a CQL library.}
@item{A server declared in the workspace (@tt{*.capability.rkt}) is a Racket file, so it needs the source
install. It runs in a process of its own, speaks FHIR R6, and stops when the workspace's server stops.}
@item{Data kept as a folder of JSON files or on a FHIR server can be read, searched and written, but
the history of versions and SQL over the stored resources themselves need the store
(@tt{data: fhir.db}).}]

@section{How it is tested}

The sessions in the guides and in the @tt{fhir} skill are replayed by tests: the commands, and the
answers they quote. Each rule in the cookbook is tested with a resource that
passes and one that is refused. A further test runs every command these documents name.

@section{Reference}

@subsection[#:style 'unnumbered]{@tt{fhir/mcp/workspace}}
@defmodule[fhir/mcp/workspace]
@defproc[(open-hub [dir path-string?] [#:data data (or/c string? #f) #f] [#:packages packages (listof string?) '()]) hub?]{
The workspace in @racket[dir]: @tt{workspace.yaml} read, the packages and the core package of its FHIR
version found, the data source opened, the operation modules loaded.}
@defproc[(with-hub [h hub?] [thunk (-> any)]) any]{Runs @racket[thunk] with the hub's packages and data source in context.}
The verbs' procedures (@racket[hub-write!], @racket[hub-check], @racket[hub-run], @racket[hub-query],
@racket[hub-explain], @racket[hub-describe], @racket[hub-apply], @racket[hub-stage!],
@racket[hub-commit!]) answer JSON or raise. Each language is reached through its @tt{<id>/workspace}
module, under the contract in @tt{fhir/lang/workspace}.

@subsection[#:style 'unnumbered]{@tt{fhir/mcp/verbs}}
@defmodule[fhir/mcp/verbs]
@defproc[(workspace-tools [h hub?]) list?]{The nine tools over a hub.}

@subsection[#:style 'unnumbered]{@tt{fhir/mcp/tools}}
@defmodule[fhir/mcp/tools]

@defstruct*[tool ([name string?] [description string?] [input-schema hash?] [run procedure?])]{
A tool: @racket[(run arguments)] answers @racket[(values text error?)].}
@defproc[(call-tool [t tool?] [arguments hash?]) (values string? boolean?)]{Runs a tool; never raises.}
@defproc[(tool->jsexpr [t tool?]) hash?]{The protocol's tool description.}
@defproc[(load-operations!) (listof symbol?)]{Loads each operation module whose package is installed, so its operations register; the modules loaded.}
@defproc[(apply-json [o operation?] [inputs hash?] [resource (or/c hash? #f)]) hash?]{An operation applied to inputs by name; the resource fills its subject input, or is what it applies to.}
@defproc[(element-info [type string?] [path (or/c string? #f)]) (or/c list? string?)]{An element's definition from a type or profile in the packages (@tt{valueQuantity} finds @tt{value[x]}); without a path, the type's top-level elements; a string says why there is none.}
@defproc[(find-definitions [fragment string?] [resource-type (or/c string? #f)] [limit exact-positive-integer?]) list?]{Definitions in the packages whose id, name or url contains the fragment.}

@subsection[#:style 'unnumbered]{@tt{fhir/mcp/server}}
@defmodule[fhir/mcp/server]

@defproc[(serve [tools (listof tool?)] [in input-port? (current-input-port)] [out output-port? (current-output-port)]) void?]{The loop: one JSON message per line, until the stream ends.}
@defproc[(dispatch [message hash?] [st state?]) (values (or/c hash? #f) state?)]{One message: the response (none for a notification) and the next state. Pure.}
@defstruct*[state ([tools (listof tool?)] [initialized? boolean?])]
@defthing[protocol-version string?]
