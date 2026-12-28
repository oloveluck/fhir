# `eval` against the nine tools: the protocol

Written 2026-12-28, before any scored run. The question: does an agent given the one tool `eval`
(`raco fhir-mcp --verbs eval`) do FHIR work as rightly as one given the nine tools (`raco fhir-mcp`),
and for how many tokens and calls?

**Arms.** The same server over the same workspace, offering `eval` alone, or the nine tools. Both have
the server's own instructions and may read its guides as MCP resources. No other tool: no shell, no
files, no web, no repository notes in context.

**Agent.** `claude -p --model sonnet`, a new session for each run, in an empty directory, at most 10 minutes.

**Tasks** (`tasks.rkt`; the same words in both arms). The data are made: 40 patients with potassium,
creatinine and weight results, from a fixed seed.
1. `lookup`: one patient's latest potassium, its date, and how many there are.
2. `record`: three new patients and five results, from a paragraph.
3. `rule`: a rule for potassium results that holds from now on; which stored results break it.
4. `analysis`: who had a rise of 1.5 mmol/L or more between consecutive results within 14 days; the
   median of the latest creatinine per patient.
5. `correct`: weights one ward recorded in pounds as kilograms, converted, with the reason.

**Right** is decided by program, all or nothing: the answer's JSON against the truth computed when the
data were made, and the store read afterwards (what should be there, and that nothing else changed; for the
rule, eight records it has not seen, three it must take and five it must refuse).
The grader is held to a reference solution of each task (right) and to an untouched workspace (wrong).

**Runs.** Four of each task in each arm: 40 sessions, four at a time, the arms interleaved. One pilot
session of each task and arm comes first, to test the harness and the wording; pilots are not
counted. After them nothing is changed but this file's last section.

**Reported.** Tasks right of 20 an arm; input tokens (all of them, cached or not: every turn reads its
context again), output tokens, tool calls, failed calls, seconds, dollars at list price; by task and in all. For
tokens, the ratio of the arms' means with a 95% interval, resampling runs within tasks.
`eval` is called cheaper (or dearer) only if that interval excludes 1, and more (or less) right only if
the arms differ by 4 or more of 20.

**What it cannot say.** The tasks were written by the author of `eval`, who also wrote its guide; one model;
five tasks; 20 runs an arm tell a large difference from none, not a small one.

## Changes after the pilot

None to the tasks, the wording, the tools or the grader: all ten pilot sessions were right. (The runner
waited for ever on its first try, before any session was graded: `timeout` needed `--foreground`.)
