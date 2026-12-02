#lang scribble/manual
@(require (for-label racket/base)
          racket/runtime-path racket/file racket/list racket/string
          fhir/api/functions)

@; tt : code inside a sentence, exactly as typed (scribble's own tt would turn -- into a dash and
@; 'x' into curly quotes)
@(require (only-in scribble/core element))
@(define (tt . text) (element 'tt text))

@; The Python examples are the Python README's own (clients/python/README.md), which a test runs
@; and holds to the output shown: this page reads them from that file, so there is one copy.
@(define-runtime-path python-readme "../../clients/python/README.md")
@(define readme-blocks
   (if (file-exists? python-readme)
       (regexp-match* #px"```(python|ipython|py|text)\n(.*?)```" (file->string python-readme) #:match-select cdr)
       '()))
@; example : string|n [kind] -> block   the README's Python example that holds this text (so that an
@; example added to the README moves none of these), or the n-th of its kind, with what it prints.
@; Kinds: "python" (run by the README's test), "ipython" (a notebook cell, run too), "py" (shown, not run).
@(define (example which [kind "python"])
   (define programs (for/list ([b (in-list readme-blocks)] [i (in-naturals)] #:when (equal? (car b) kind)) i))
   (define i
     (cond [(string? which) (for/first ([i (in-list programs)] #:when (string-contains? (cadr (list-ref readme-blocks i)) which)) i)]
           [(< which (length programs)) (list-ref programs which)]
           [else #f]))
   (cond
     [i
      (define printed (and (< (add1 i) (length readme-blocks)) (equal? (car (list-ref readme-blocks (add1 i))) "text")
                           (cadr (list-ref readme-blocks (add1 i)))))
      (apply verbatim #:indent 2
             (append (list (cadr (list-ref readme-blocks i)))
                     (if printed (list "\n" (string-join (map (lambda (l) (string-append "# " l)) (string-split printed "\n")) "\n")) '())))]
     [else (verbatim #:indent 2 "(the example is in clients/python/README.md)")]))

@title{agentfhir: FHIR for agents, from Python (and fhir-api, from any other language)}

The toolkit is written in Racket. Most people who work with health data, and most people who
build agents, write Python. This page is how they meet: a Python package, @tt{agentfhir}, whose
functions compile, check, run and validate FHIR and its languages, which hands an agent its
tools over a folder of FHIR, and under it a small server that any other language can speak to in
the same way.

Part of the @hyperlink["https://oloveluck.github.io/fhir/"]{fhir} family of FHIR languages and tools.

@table-of-contents[]

@section{What you can do with it}

@itemlist[
@item{Give an agent nine tools over a folder of FHIR and its data: as an MCP server, or as plain values in a loop you write.}
@item{Have a pydantic class made from a resource type or a profile, and hand a language model its JSON Schema.}
@item{Ask a question of a resource in FHIRPath, and get Python values back.}
@item{Check that a resource is valid FHIR, or valid against a profile you wrote in a few lines of FSH.}
@item{Turn FHIR resources into a table (a pandas DataFrame) with a view, and join tables in SQL.}
@item{Run clinical logic written in CQL over patients' data, or get its ELM.}
@item{Convert a resource with a map, expand a value set, write a resource back as FSH.}
@item{Get every problem as a value with its file, line and column, so your program can point at it.}]

@section{A first example}

Install the package. It is not on the Python Package Index yet: a wheel is built by this
repository's @tt{wheels} workflow, and @secref["source"] says how to use a source checkout
meanwhile. A wheel carries the toolkit itself, so nothing else is needed.

@verbatim[#:indent 2]{pip install agentfhir-0.1.0-py3-none-<your platform>.whl}

Then make a @tt{FhirContext} and call it. Each line under a @tt{#} is what the example prints.

@(example "fhir = FhirContext()")

@tt{FhirContext()} starts one process of the toolkit in the background and returns at once; the
process is kept for every call. A call adds about a tenth of a millisecond to the work it asks
for. @tt{fhirpath} answers a list, because a FHIRPath
expression answers a collection. @tt{validate} answers an outcome: @tt{.ok} is true when no issue
is an error, and @tt{.messages()} is one line for each issue, starting with the element it is about.

@section{Tools for an agent}

An agent works in a @bold{workspace}: a folder of files in the FHIR languages, with its data (a
SQLite FHIR store unless you say otherwise). The engine gives it nine tools there, whatever the
number of languages: @tt{write} and @tt{check} (a file, with every problem at its line), @tt{run}
and @tt{query} (FHIRPath, CQL, FHIR search, views, SQL), @tt{explain}, @tt{describe}, @tt{apply}
(any FHIR operation), and @tt{stage} and @tt{commit}, validated writes that record who changed
what, and why. The @hyperlink["../fhir-mcp/index.html"]{workspace's manual} says what each does.

For an MCP client the package is the server:

@verbatim[#:indent 2]{agentfhir mcp init clinic
claude mcp add fhir -- agentfhir mcp --workspace clinic}

@tt{init} writes @tt{workspace.yaml}, a @tt{.mcp.json} that names this command, and a
@tt{CLAUDE.md} that tells an agent where to start. A wheel carries the server: the one program
it holds answers both this protocol and the Python functions.

For a loop you write yourself, @tt{Workspace} is the same server as plain values: the tools as
the dicts a model API takes, and a method that runs a call.

@(example "Workspace.init(")

What is wrong comes back as an answer, not an exception: a write that cannot be made says its
errors at their lines, and a call that fails (@tt{is_error}) says why, which is what the model
needs in order to put it right. @tt{clinic.instructions} is what the server says of itself (a
system prompt's worth); @tt{clinic.tools("openai")} is the function-calling shape other APIs
take; @tt{Workspace(folder, tools=["query", "describe"])} is an agent that only reads (every
tool's definition is sent with every request, so offer what the agent needs); and
@tt{clinic.reads_only(name)} says which calls a loop may run without asking anyone.

With the Anthropic SDK the loop is this (it is shown, not run by the tests: it needs a key).
@tt{clinic.answers} runs every tool call of a response and gives back the @tt{tool_result}
blocks for the one message that answers them.

@(example "anthropic.Anthropic()" "py")

@section{Projects and data}

Two words carry the rest of the package.

A @bold{project} is the sources a call may refer to: a profile in FSH, a CQL library, a map, a
value set, a view, a FHIR definition as JSON. You give it as a dictionary of file name to text
(the name's ending says the language: @tt{.fsh}, @tt{.cql}, @tt{.map}, @tt{.vcl}, @tt{.sof},
@tt{.json}), or as the path of a directory. What the project defines is in context for the call.
Here a profile is the project, and a resource is held to it:

@(example "Profile: AdultPatient")

A mistake in a source is an exception, @tt{FhirError}, whose @tt{diagnostics} say where:

@(example "from agentfhir import FhirError")

@bold{Data} is the FHIR a call reads. Give resources (a list, one resource, a Bundle), or a
string: the path of a directory of FHIR JSON, of a JSON file or of a SQLite FHIR store, or the
base url of a FHIR server.

@section{Tables}

A view is a @tt{SELECT} whose columns are FHIRPath expressions; it turns resources of one type
into rows. @tt{to_pandas()} gives a DataFrame (it needs pandas installed).

@(example "observation = {")

Several views in a project are tables of their names, and @tt{sql} runs a statement over them:

@(example "views = {")

@section{Clinical logic}

@tt{cql} runs a library over the data and answers one row for each patient, one column for each
definition. @tt{elm} answers the library's ELM, the form other CQL engines run.

@(example "library A1c version")

A library's parameters are given by name as Python values: a number, a boolean, a @tt{date} or
@tt{datetime}, a tuple of two for an Interval (or as CQL text). @tt{over} asks for one patient.

@(example "measure = \"\"\"")

A mistake in a library is a @tt{FhirSourceError} whose message says where: an element its type
does not have (@tt{A1c.cql:7:21: error: in define "G": Patient has no element 'gendr' (did you
mean `gender`?)}), a function or a name that is not there.

@section{Writing data}

@tt{write} puts resources into a store, a SQLite file made the first time. Each resource is
validated first, and one error means nothing is written. What is written leaves a trail in the
store: who wrote which version, when and why.

@(example "fhir.write([patient, a1c]")

@tt{stage} is the first half alone: it says what would be created or changed, and writes nothing
until you @tt{commit}. A correction can be said as the FSH rules that change, laid over the
stored resource. The trail is a table SQL reads.

@(example "change = fhir.stage(fsh=")

The data may also be a FHIR server's base url. A stage is then compared with what the server
holds, and nothing is sent until the commit says it may be: @tt{stage.commit(reason, remote=True)}
or @tt{fhir.write(resources, data=url, remote=True)}. Each resource is a request of its own (a
PUT with an id, a POST without), with the @tt{Authorization} header the environment variable
@tt{FHIR_AUTHORIZATION} gives. The server keeps its own history; no Provenance is written from
here.

With a project, what is written is held to the project's profiles too.

@section{With pydantic, and other model libraries}

Values are FHIR JSON, and you can give objects instead: anything that writes itself as JSON goes
in as it is (a pydantic model, so @tt{fhir.resources} and models of your own; a dataclass;
@tt{fhirclient}'s models). @tt{model=} gives an answer back as objects.

@(example "from fhir.resources.R4B.humanname import HumanName")

A table's rows become objects of a model whose fields are its columns, and a search's rows the
resources behind them:

@(example "class Born(BaseModel)")

pydantic checks the shape a model declares. FHIR asks more: a code its value set holds, the
rules of the base specification, whatever a profile adds. @tt{agentfhir.pydantic} runs the
toolkit's validation, and FHIRPath, where pydantic runs its own. @tt{Valid()} and
@tt{Holds(expression)} annotate a field of any model; @tt{checked(Model, profile)} answers a
class every object of which is held to a profile. What is wrong is a pydantic
@tt{ValidationError}, one error for each FHIR issue, its @tt{loc} the element:

@(example "class Intake(BaseModel)")

Each check is one call of the toolkit, so in a loop over thousands of objects use
@tt{validate_each}. An error's @tt{loc} is where it is in the resource, inside a datatype too
(@tt{Patient.name[0].given[1]} is @tt{("name", 0, "given", 1)}).

@subsection{Classes made from a type or a profile}

Where you have no class, the engine makes one from the definition itself: a resource type, a
profile of an implementation guide in context, or a profile you wrote. A field for each element
under its FHIR name, a list where it repeats, required where the definition requires it, a
@tt{Literal} where a required binding allows a few codes. What a profile assigns is already
there, so it need not be said:

@(example "BloodPressure = fhir.model(")

Making or reading an object runs the engine's validation after pydantic's own, against the
profile when the class was made from one (@tt{validate=False}: pydantic's alone).
@tt{compact=True} names only what the definition requires or marks must-support (for a plain
resource type: what FHIR puts in a summary). That is the class to hand a language model:
@tt{model_json_schema()} is then the profile as a JSON Schema small enough to be a tool's input
or a structured output, and the description of a sliced element says what each named entry
holds. An element the class does not name is kept as given. @tt{fhir.structure("Patient")} is
the data the classes are made from, for a program that wants to make something else of it.

What the definition settles need not be said: a required element the profile assigns starts as
that value, and so does a required element (or a list's required entries) whose class is settled
entirely. Each entry a profile names in a list has a class of its own,
@tt{Model.fhir_slices[element][name]}, made from the slice's rules; for an extension the profile
names it is made from the extension's own definition, its url already there. An object of one
goes in the list as any entry does. A choice is read by its own name: @tt{observation.value} is
whichever of @tt{valueQuantity}, @tt{valueString}, … is there. With US Core in context:

@(example "Race = Patient.fhir_slices" "py")

The classes are held to US Core: each of its published examples, read by the class made from
the profile it claims and written back, is the same JSON, and so is each entry of a named slice
read by the slice's class.

@section{Codes, value sets and maps}

Is a code in a value set, what is it called, what does it map to: each is one call, and each
answer is a small Python value.

@(example "genders = \"http://hl7.org/fhir/ValueSet/administrative-gender\"")

@section{Many resources, and data you use more than once}

A call crosses to the toolkit's process and back. So ask one question of many resources in one
call: @tt{fhirpath_each} and @tt{validate_each} take a list and answer a list, in the same order.

@(example "patients = [patient, dict(patient")

Data that several calls read is given once. @tt{load} sends the resources (or reads the
directory, or opens the store) and answers a handle that any call takes as its @tt{data}.
Nothing is sent or read again, a search's index over it is built once, and a view over it is
computed once for all the SQL you ask of it.

@(example "clinic = fhir.load(data)")

@section{Files, warnings, and calls that take too long}

A resource may be given as a dict, as JSON text, or as the path of a file that holds it.

@(example "folder = pathlib.Path(tempfile.mkdtemp())")

When an answer was made without something in the data, the call says so with a
@tt{FhirWarning}, raised at your line like any Python warning. Here a time has no time zone,
which FHIR requires, so the view has no value for it; the table keeps the sentence as its
@tt{notes}. A map says the same of a value in its source that it could not read.
@tt{warnings.simplefilter("error", FhirWarning)} makes such data an error.

@(example "from agentfhir import FhirWarning")

A table goes where tables go: @tt{to_pandas()}, @tt{to_polars()}, or CSV.

@(example "to_csv(), end=")

@tt{FhirContext(timeout=30)} gives every call 30 seconds. A call that takes longer, or that you
interrupt (Ctrl-C, a notebook's stop button), stops the toolkit's process: the call raises, the
next call starts a new process, and data you loaded is loaded again by itself. Nothing an
interrupted call was computing is ever taken for a later call's answer.

@section{How fast it is}

The toolkit is a compiled program, and it runs in a process of its own. That decides what is
fast: work done inside one call is quick, and many small calls each pay for the crossing. The
numbers below are from @tt{clients/python/bench/compare.py}, which you can run; it also times
two pure-Python libraries on the same tasks. They do not do the same work (the toolkit's
validation checks codes and profiles, a model library's checks shape), so read them as what each
task costs, not as one engine against another.

@itemlist[
@item{@bold{Starting.} Making a @tt{FhirContext} takes about a millisecond: the process starts
behind it. While your program does something else, the process loads what first calls need
(the FHIR types, the definitions, the view engine, CQL). Asked straight away instead, a first
call waits for what it needs. Counted from making the @tt{FhirContext}: about 0.7 s to a first
FHIRPath answer, 0.9 s to a first validation, 1.3 s to a first view, 2 s to a first CQL run,
1.8 s to a first map.
Asked after a pause of a few seconds, each first call takes milliseconds. (Those are from a
source checkout; the executable a wheel carries reads all of its code when it starts, about
0.6 s more: 1.2 s to a first FHIRPath answer, 1.5 s to a first validation.)}
@item{@bold{The definitions, once a machine.} Validation reads FHIR's own definitions from the
core package. The first time, the toolkit unpacks them into your cache directory (27 MB for
FHIR R4, about a second more, once); later processes read from there. @tt{FHIR_CACHE_DIR}
names another directory; @tt{FHIR_PACKAGE_CACHE=0} keeps them in memory and writes nothing.}
@item{@bold{One call.} About 0.1 ms for a FHIRPath expression over one resource, 0.2 ms to
validate a small Patient. The resource is what costs, not the call: a US Core example with its
narrative and profile takes about 0.6 ms.}
@item{@bold{Many resources.} One call for all of them: one expression over 5,000 Patients
takes 68 ms, validating them 417 ms. A loop of single calls costs the crossing each time.
@tt{FhirContext(workers=4)} shares such a list between four processes: 100 ms for that
validation, for four times the memory.}
@item{@bold{Objects.} An object costs what its library takes to write it as JSON: about
0.05 ms each for @tt{fhir.resources}, a thousandth of a millisecond for a plain pydantic
model, whose text goes into the call as it is.}
@item{@bold{The same data again.} @tt{load} it: a view over 5,000 Observations takes 152 ms
with the resources sent in the call and 85 ms over loaded data; the same view asked again
takes 7 ms (its rows are kept), and SQL over it about 1 ms.}
@item{@bold{The languages.} A CQL library of four defines over 200 patients and their 1,000
results takes about 30 ms (data loaded), a map over one resource 0.5 ms, a profile and an
example of it in FHIR Shorthand 16 ms to compile and check, a value set expanded from a VCL
expression 2 ms. A text given twice is read once: a map, a library or a view asked again costs
the run, not the parse. The first search over loaded data builds its index (0.4 s for 1,200
resources); each one after takes about 3 ms.}
@item{@bold{Beside pure Python.} Walking dicts in the same process, a compiled @tt{fhirpathpy}
expression answers one resource in 0.04 ms and a model library checks a Patient's shape in
0.03 ms: for one small in-memory thing at a time they are quicker, and they check less.}]

@section{Beside other FHIR libraries for Python}

Most Python libraries for FHIR do one thing: @tt{fhirpathpy} evaluates FHIRPath,
@tt{fhir.resources} gives each resource a class and checks its shape. The other standard tools
are programs in other runtimes that a Python program starts as a process: HL7's validator
(Java), SUSHI and GoFSH for FHIR Shorthand (Node), the CQL translator and engines (Java,
JavaScript), the mapping engine (Java). This package is one install: FHIRPath, validation
against an implementation guide's profiles, terminology, FHIR Shorthand, CQL, the mapping
language, SQL on FHIR views, search and a store. Three measurements, each a program in
@tt{clients/python/bench} that you can run:

@itemlist[
@item{@bold{How much of FHIRPath.} HL7's test suite for FHIRPath has 934 expressions with the
answers they must give. The toolkit gives 932, compared with their types. @tt{fhirpathpy} 2.2.4,
counted right whenever its values equal the expected ones whatever their type, gives 788
(@tt{racket bench/fhirpath-suite.rkt}).}
@item{@bold{What a check catches.} A published US Core example with one mistake planted in it,
eight kinds of mistake: a code outside its value set, an impossible date, an unknown element, a
value of the wrong type, a required element missing, a rule of the base specification broken, an
element the profile requires missing, a code the profile fixes changed. The toolkit refuses all
eight, as HL7's validator does; @tt{fhir.resources} refuses three
(@tt{python bench/validation.py}).}
@item{@bold{What a check costs.} US Core's 230 published examples, each held to the profiles it
claims, from nothing to an answer for every one: 2.1 s. HL7's validator, a Java program run as a
process: 49 s (35 ms a resource once it has loaded the guide; the toolkit: 1.2 ms).}]

The Python package's README has the tables.

@section{In a notebook}

@tt{%load_ext agentfhir.jupyter} adds a cell magic for each language: @tt{%%fsh},
@tt{%%cql}, @tt{%%sof}, @tt{%%fhir_sql}, @tt{%%fhirpath}, @tt{%%vcl} and @tt{%%fml}. What a
cell defines stays for the cells after it, so a profile written in one cell is what a later
cell validates against, and a view written in one is a table the next joins. A mistake is said
at its line in the cell.

@(example 0 "ipython")

@(example 1 "ipython")

@(example 2 "ipython")

@tt{-d} names the variable that holds the data (resources, a path, or data you loaded) and
@tt{-o} a variable for the answer; @tt{%fhir} lists what the notebook has defined. A table and a
validation's outcome show as HTML. It needs IPython, which a notebook has.

@section[#:tag "source"]{From a source checkout}

Without a wheel, the package looks for the toolkit in this order: the command the
@tt{FHIR_API_COMMAND} environment variable names; an executable bundled with the package;
@tt{fhir-api} on the PATH (the standalone build, @tt{./build-tools.sh dist fhir-api}); and
@tt{raco fhir-api}, which is there once Racket and the family's packages are installed. From a
checkout of this repository:

@verbatim[#:indent 2]{
pip install ./clients/python
python3 -m unittest discover -s clients/python/tests
}

@section{Another language than Python}

The Python package is a thin client. The work is done by a process, @tt{raco fhir-api serve}
(or the standalone @tt{fhir-api serve}), that reads one request on each line of its standard
input and writes one answer on each line of its output, as JSON-RPC 2.0:

@verbatim[#:indent 2]{
$ echo '{"jsonrpc":"2.0","id":1,"method":"fhirpath","params":{"expression":"name.family","resource":{"resourceType":"Patient","name":[{"family":"Lee"}]}}}' | raco fhir-api serve
{"id":1,"jsonrpc":"2.0","result":{"values":["Lee"]}}
}

A request's @tt{method} is a function's name and its @tt{params} are the arguments by name.
@tt{raco fhir-api functions} prints every function; @tt{raco fhir-api functions --json} prints
them with a JSON Schema for each one's arguments. That text is kept in this repository as
@tt{clients/functions.json}, and the Python client's functions are generated from it
(@tt{clients/python/generate.py}): a client for another language starts from the same file.
@tt{raco fhir-api call fhirpath '<json arguments>'} makes one call from a shell.

A call that cannot be answered is an error with a code: @tt{-32601} for a function that does not
exist, @tt{-32602} for arguments that are not the function's, @tt{-32000} when the function
failed, with @tt{data.diagnostics} when the failure has a place in a source and @tt{data.outcome}
when it is a FHIR OperationOutcome. Problems in a source you gave to @tt{compile} or
@tt{translate} are not errors: those functions answer their diagnostics.

@section{Words used here}

@itemlist[
@item{@bold{FHIR}: the standard for health data. A @italic{resource} is one record (a Patient, an Observation) as JSON.}
@item{@bold{Profile}: rules a kind of resource must keep, beyond FHIR's own.}
@item{@bold{FSH} (FHIR Shorthand): the language profiles and example resources are written in.}
@item{@bold{FHIRPath}: a small language for reading values out of a resource.}
@item{@bold{CQL} (Clinical Quality Language): the language of clinical rules and measures; @bold{ELM} is what it compiles to.}
@item{@bold{View}: a table defined over resources (SQL on FHIR).}
@item{@bold{Value set}: a named set of codes; @bold{VCL} is a short way to write one.}
@item{@bold{OperationOutcome}: FHIR's own resource for the result of a check, a list of issues.}
@item{@bold{Wheel}: the file @tt{pip} installs.}]

@section{Limits}

@itemlist[
@item{Values are JSON. Objects of a model library are converted on the way in and out, and a class the engine makes from a definition (@tt{fhir.model}) is a pydantic class.}
@item{A class made from a profile has a class for each named entry of a sliced list, for writing; read, a list's entries are the element's own class, and the engine checks which slice each is of. A choice is a field for each type it may take, not one field of a union.}
@item{@tt{Workspace} runs the tools; it calls no model. The loop, and the model, are yours.}
@item{A process reads one version of FHIR: 4.0.1, 5.0.0 or 6.0.0-ballot4 (R6's fourth ballot). @tt{FhirContext.r5()} and @tt{FhirContext.r6()} are other processes.}
@item{Numbers pass through JSON: a decimal written @tt{1.50} arrives as @tt{1.5}.}
@item{A wheel carries the FHIR R4, R5 and R6 core packages. Any other implementation guide is given by its package file.}
@item{Writing to a FHIR server is a request for each resource, not one transaction, and leaves no Provenance there. A stage is kept by the process that made it: commit it from the same @tt{FhirContext}.}
@item{Wheels are built for Linux and macOS. Windows has not been built.}
@item{A table defined over a large SQLite store is computed again by each new process: for that, use a workspace.}]

@section{How it is tested}

The server's functions are each called as a client calls them, in every language, in
@tt{fhir-api/tests} (among them a process for FHIR 5.0.0). The Python package's
tests (@tt{clients/python/tests}) hold its generated functions to the table and call every
method against the server, and ask the same things of a context of each version, R4, R5 and R6; they are run again against a built wheel, in a clean environment
with nothing else on the PATH. Every example on this page is run by a test and compared with the
output shown, the notebook cells in an IPython shell.

@section{The functions}

What the server offers, from its own table (@tt{fhir-api/api/functions.rkt}). A name followed
by @tt{?} is optional.

@(apply itemlist
        (for/list ([f (in-list functions)])
          (item (bold (fn-name f)) ": " (literal (fn-summary f))
                (apply itemlist
                       (append
                        (for/list ([p (in-list (fn-params f))])
                          (item (tt (param-name p) (if (param-required? p) "" "?")) ": " (literal (param-doc p))))
                        (list (item "answers " (literal (fn-returns f)))))))))
