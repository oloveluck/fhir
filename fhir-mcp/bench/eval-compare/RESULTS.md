# `eval` against the nine tools: results

2026-12-28, by `PROTOCOL.md` (committed before the runs): 40 sessions of `claude -p --model sonnet`, $3.87.
The numbers are `racket report.rkt results/2026-12-28.jsonl`; token counts are means a session.

| Task | Arm | Right | Input tokens | Output tokens | Calls | Failed calls | Seconds | Cost |
|---|---|---|---|---|---|---|---|---|
| lookup | eval | 4 of 4 | 27.0k | 0.7k | 3.0 | 0.2 | 9.0 | $0.021 |
| lookup | nine tools | 4 of 4 | 32.9k | 0.5k | 3.5 | 0 | 7.0 | $0.018 |
| record | eval | 4 of 4 | 53.6k | 2.0k | 4.5 | 0.8 | 22.0 | $0.051 |
| record | nine tools | 4 of 4 | 167.4k | 2.7k | 12.2 | 0.8 | 22.0 | $0.131 |
| analysis | eval | 4 of 4 | 88.7k | 3.0k | 6.5 | 0.8 | 29.0 | $0.09 |
| analysis | nine tools | 4 of 4 | 105.8k | 2.1k | 7.2 | 0.8 | 18.0 | $0.091 |
| rule | eval | 4 of 4 | 114.6k | 4.2k | 7.0 | 0.5 | 71.0 | $0.132 |
| rule | nine tools | 4 of 4 | 165.5k | 5.8k | 10.8 | 0 | 45.0 | $0.214 |
| correct | eval | 4 of 4 | 103.0k | 2.7k | 7.2 | 1.8 | 26.0 | $0.087 |
| correct | nine tools | 4 of 4 | 155.8k | 2.4k | 9.5 | 0 | 22.0 | $0.132 |
| **all** | eval | 20 of 20 | 77.4k | 2.5k | 5.6 | 0.8 | 31.0 | $0.076 |
| **all** | nine tools | 20 of 20 | 125.5k | 2.7k | 8.6 | 0.3 | 23.0 | $0.117 |

eval / nine tools, input: 0.62 (95% interval 0.55 to 0.69)
eval / nine tools, output: 0.94 (95% interval 0.86 to 1.03)
eval / nine tools, calls: 0.65 (95% interval 0.59 to 0.72)
eval / nine tools, seconds: 1.39 (95% interval 1.16 to 1.63)
eval / nine tools, usd: 0.65 (95% interval 0.59 to 0.71)


**By the protocol's own rules**: `eval` is cheaper (0.62 of the input tokens, interval 0.55 to 0.69), and
the arms are the same in correctness: every session of both was right. So these tasks are at the
ceiling and cannot say which arm errs less on harder ones.

**What else shows.**
- `eval` took longer, 31 s a session against 23, though it cost a third less. Why was not looked into.
- It failed more calls (0.8 a session against 0.3), each corrected within the session: mostly SQL that
  named a column the resource table lacks, and `apply` given `#:why`, which Racket takes in another form.
- The gain is largest where there is much to write (`record`: 54k against 167k tokens) and small
  where one or two questions are asked (`lookup`, `analysis`: about a sixth less).
- The nine-tools sessions read guides 22 times, the `eval` sessions never: its description was enough
  for these tasks. Part of the difference in tokens is that reading.

**What it cannot say** is in the protocol: the author of `eval` wrote the tasks; one model; five tasks.
