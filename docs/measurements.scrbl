#lang scribble/manual

@; tt : code inside a sentence, exactly as typed (scribble's own tt would turn -- into a dash and
@; 'x' into curly quotes)
@(require (only-in scribble/core element))
@(define (tt . text) (element 'tt text))
@(define examples "https://github.com/oloveluck/fhir-examples/tree/main/")

@title{Measurements}

How the toolkit compares with other FHIR software, and what has been learned about using it with
an AI agent. Every number was held to someone else's answers: HL7's test suites, HL7's own
validator, or the published test cases of the content. The programs that produced them are in
@hyperlink["https://github.com/oloveluck/fhir-examples"]{fhir-examples}; each section links its
write-up.

Two things to know when reading:

@itemlist[
@item{@bold{First and now.} When a measurement showed a mistake, the mistake was fixed, so today's
count is on cases the toolkit has been corrected against. Where it matters, the first count is
given too: that is the one to expect on data nobody here has seen.}
@item{@bold{Times} are from one four-core machine. Compare them within a table, not between tables.}]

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
@item{@bold{Validation.} The toolkit refused nothing that HL7's validator accepts. Of the 978
invalid resources, it named the place of the mistake in 926; HL7's validator did in 814.
@tt{fhir.resources} checks a resource's shape and not a guide's profiles, which is what most of
these cases break.}
@item{@bold{CQL.} Of the 57 cases still wrong, 43 need value sets the published content does not
include.}
@item{@bold{Terminology.} The skipped tests need SNOMED CT, LOINC or other content that is not
shipped, or operations that are not done.}]

Write-ups: @hyperlink[(string-append examples "compare/python")]{Python libraries},
@hyperlink[(string-append examples "compare/cql-engines/RESULTS.md")]{CQL engines},
@hyperlink[(string-append examples "value-experiment/RESULTS.md")]{the reference implementations}.

@section[#:tag "speed"]{Speed}

@subsection{From Python}

@tabular[#:style 'boxed #:sep @hspace[1]
(list (list @bold{Task} @bold{This toolkit} @bold{Others})
      (list "one FHIRPath expression, one Patient" "0.10 ms" "fhir4ds 0.012 ms, fhirpathpy 0.013 ms")
      (list "the same expression, 5,000 Patients" "44 ms" "fhir4ds 61 ms, fhirpathpy 68 ms")
      (list "one US Core example against its profile" "1.8 ms" "pyfhircheck 6.1 ms")
      (list "US Core’s 230 examples, from a standing start" "2.1 s" "HL7’s validator 49 s")
      (list "a table from 5,000 Observations" "77 ms" "fhir4ds 2,427 ms")
      (list "the same table, data already loaded" "32 ms" "fhir4ds 129 ms")
      (list "a new process’s first answer" "0.79 s" "fhirpathpy 0.07 s, fhir4ds 0.45 s"))]

The toolkit runs in a process of its own, so each call costs about 0.1 ms to get there and back. One
call about many resources is quick; many calls about one small resource are quicker in a library
inside your own process.

@subsection{CQL over patients}

@tabular[#:style 'boxed #:sep @hspace[1]
(list (list @bold{Task} @bold{cql} @bold{cqf-fhir-cr (Java)} @bold{cql-execution (JavaScript)} @bold{fhir4ds (DuckDB)})
      (list "one test case, median" "0.65 ms" "7.5 ms" "70.6 ms" "—")
      (list "breast cancer screening, 11,600 patients" "2.0 s" "—" "766 s" "4.5 s, on four cores"))]

@subsection{Building a guide's web site}

@tabular[#:style 'boxed #:sep @hspace[1]
(list (list @bold{Guide} @bold{@tt{fhir-site}} @bold{HL7’s IG Publisher})
      (list "International Patient Summary 2.0.1" "15 s" "218 s")
      (list "Da Vinci Coverage Requirements Discovery 2.2.1" "10 s" "210 s"))]

The IG Publisher also validates the guide and writes a QA report, which @tt{fhir-site} does not. These
times use four worker processes, which need the toolkit installed from source; the downloaded
program uses one, and took 17.8 s for the second guide when it was timed that way.

@subsection{Loading and searching a store}

A hospital data set of 928,935 resources (MIMIC-IV demo) loads in about two minutes. The first ten
of one patient's 48,554 observations take 39 ms to find.
@hyperlink["https://github.com/oloveluck/fhir/blob/main/TESTING.md"]{TESTING.md} has the rest.

@section[#:tag "agents"]{With an AI agent}

@subsection{Published benchmarks}

Claude Sonnet, graded by each benchmark's own grader:

@tabular[#:style 'boxed #:sep @hspace[1]
(list (list @bold{Benchmark} @bold{How the agent worked} @bold{Right} @bold{Tokens a task})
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
