#lang scribble/manual

@; tt : code inside a sentence, exactly as typed (scribble's own tt would turn -- into a dash and
@; 'x' into curly quotes)
@(require (only-in scribble/core element))
@(define (tt . text) (element 'tt text))
@(define examples "https://github.com/oloveluck/fhir-examples/tree/main/")

@title{Measurements}

How often the tools give the right answer, and what has been learned about using them with an AI
agent. Every answer was checked against someone else's: HL7's test suites, HL7's own validator, or the
test cases published with the content. The programs that produced them are in
@hyperlink["https://github.com/oloveluck/fhir-examples"]{fhir-examples}; each section links its
write-up.

@bold{First and now.} When a measurement showed a mistake, the mistake was fixed, so today's
count is on cases the toolkit has been corrected against. Where it matters, the first count is
given too: that is the one to expect on data nobody here has seen.

@section[#:tag "correct"]{Right answers}

@tabular[#:style 'boxed #:sep @hspace[1]
(list (list @bold{What was asked} @bold{Cases} @bold{This toolkit} @bold{Others})
      (list "FHIRPath: HL7’s test suite for R4" "934" "933" "fhir4ds 927, fhirpathpy 796, fhircraft 624")
      (list "Validation: HL7’s validator’s verdict, on two guides (QI-Core, CH Core)" "1,815" "1,780 first, 1,814 now" "fhir.resources 1,449, pyfhircheck 1,177, fhircraft 788")
      (list "CQL: 71 US quality measures, their published test cases" "3,509" "2,906 first, 3,452 now" "cql-execution 3,375, cqf-fhir-cr 2,528")
      (list "SQL on FHIR: the shared test suite" "144" "144" "fhir4ds 144")
      (list "Mapping language: HL7’s tutorial, from Python" "37" "5 first, 37 now" "fhircraft 11")
      (list "FHIR Shorthand: the same answer as SUSHI, HL7’s compiler" "2,802" "57.6% first, 2,799 now" "—")
      (list "Terminology: HL7’s test suite" "601" "601 (319 more skipped)" "—"))]

@itemlist[
@item{@bold{FHIRPath.} Values are compared by number here, for every library alike. The suite wants one
answer written @tt{-0.0}, and this engine writes @tt{0.0}; its own test run counts that as wrong, which
is the 932 you will see elsewhere. fhirpathpy is version 3.0.2; an earlier one had 788.}
@item{@bold{Validation.} On these two guides the toolkit refused nothing that HL7's validator accepts.
Of the 978 invalid resources, it named the place of the mistake in 926; HL7's validator did in 814.
@tt{fhir.resources} checks a resource's shape and not a guide's profiles, which is what most of
these cases break.}
@item{@bold{CQL.} Of the 57 cases still wrong, 43 need value sets the published content does not
include.}
@item{@bold{Terminology.} Most of the skipped tests need SNOMED CT, LOINC or other content that is not
shipped; the others ask operations that are not done.}]

Write-ups: @hyperlink[(string-append examples "compare/python")]{Python libraries},
@hyperlink[(string-append examples "compare/cql-engines/RESULTS.md")]{CQL engines},
@hyperlink[(string-append examples "value-experiment/RESULTS.md")]{the reference implementations}.

@section[#:tag "speed"]{Speed}

The tools are native binaries, and in our own runs they were fast compared to other open-source FHIR
tools. How fast depends on the machine, the data and how often you ask, so there is no table of times
here. To measure your own case, run @tt{clients/python/bench/compare.py} from Python, or
@tt{fhir-server/bench/store-bench.rkt} for loading and searching a store.

From Python, ask about many resources in one call. Each call crosses to another process, so for many
small questions one at a time, a library inside your own process is quicker.

@section[#:tag "agents"]{With an AI agent}

@subsection{Published benchmarks}

Claude Sonnet, graded by each benchmark's own grader:

@tabular[#:style 'boxed #:sep @hspace[1]
(list (list @bold{Benchmark} @bold{How the agent worked} @bold{Right} @bold{Input tokens a task})
      (list "MedAgentBench, 300 tasks" "the task’s actions, as three tools" "300" "6k")
      (list "" "the workspace, from a shell" "300" "41k")
      (list "" "plain FHIR REST calls" "294" "38k")
      (list "FHIR-AgentBench, 150 questions" "SQL over tables an agent defined first" "147" "10k")
      (list "" "the workspace, from a shell" "122" "57k")
      (list "" "plain FHIR REST calls" "109" "69k"))]

@bold{This does not show that the tools beat REST.} The best rows also had the benchmark's training
questions to prepare with. In a controlled comparison on 150 new questions, with the data alone, the
workspace and REST with Python were level: 125 and 126 right.

@subsection{Controlled experiments}

Each protocol was written before its run.

@tabular[#:style 'boxed #:sep @hspace[1]
(list (list @bold{Question} @bold{Result})
      (list "Is it better to build from a formal specification than from its English?" "Yes. Quality measures built from CQL were right on 98.4% of cases, from the English 93.0%.")
      (list "Is an agent more often right writing FHIR’s languages than FHIR JSON?" "No. Recording clinic notes: 99.2% with the languages, 99.6% without. Computing over a population: 100% both ways.")
      (list "Writing a new guide: FHIR Shorthand here, or JSON with HL7’s validator?" "JSON, by two points: 99.6% of records judged rightly, against 97.2%.")
      (list "Building a small service from a complete brief: this compiler, or Python by hand?" "Level: every step right both ways, and Python cost a quarter as much.")
      (list "Is a FHIR language shorter than the JSON it stands for?" "Yes. In tokens: CQL 13% of its JSON, VCL 28%, a map 52%. A correction to a stored resource: 26 tokens, not 535."))]

So the languages save tokens where the JSON is long, and a formal specification helps an agent more
than prose does. With a capable model and a complete brief, the toolkit does not make the agent
more accurate.

Write-ups: @hyperlink[(string-append examples "agent-bench")]{the benchmarks},
@hyperlink[(string-append examples "value-experiment/RESULTS.md")]{the experiments}.
