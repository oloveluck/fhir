# Using the toolkit with a coding agent

The toolkit is made to be driven by an agent as much as by a person. There are three ways in.

## 1. A server compiled from a guide, its prose written by an agent

A FHIR implementation guide specifies software in two ways. Its formal parts (profiles,
operations, value sets, a CapabilityStatement, CQL) say what data and services look like. Its
prose says the rest: "a pupil SHALL NOT have two completed doses of one vaccine."

`raco fhir-server build` compiles the formal parts into a working server, deterministically. It
then hands each sentence of the prose to a coding agent, and checks the agent's code the way a
compiler checks a program. Every rule of the resulting server is traced to the sentence it
implements.

```
$ raco fhir-server build guide -o app \
    --agent 'claude -p --model opus --effort high --permission-mode bypassPermissions --output-format json'
agent round 1 (tests, code): $dose-count, Immunization, Patient (4 statements): 4 implemented
example.school 0.1.0: 4 statements: 4 implemented
$ raco fhir-server serve app --port 8765 &
$ curl -s -X POST -H 'Content-Type: application/fhir+json' --data @second-dose.json localhost:8765/Immunization
{"resourceType":"OperationOutcome","issue":[…,{"severity":"error","code":"business-rule","diagnostics":"A pupil SHALL NOT have two completed doses of one vaccine. (sa61ec8ac)","expression":["Immunization"]}]}
```

How it works:

- Before the agent runs, the compiler sets aside the sentences no server can hold (SHOULDs, a
  client's duties).
- In separate sessions, the agent writes tests from the sentences, then code (Racket or CQL) that
  passes them, or declines a sentence with a reason that is then reviewed.
- The compiler holds that code to the guide's own examples and to the generated server: a rule
  must refuse something the generated server alone would accept.
- `build.lock` pins the result, so an unchanged guide builds again in seconds, with no agent.

On US Core 8, one session dealt with all 346 of its English requirements, and its tests found a
gap in the generated server's search, since fixed.

More: [fhir-server/store/app-guide.md](../fhir-server/store/app-guide.md), and two worked builds
in [fhir-examples](https://github.com/oloveluck/fhir-examples/tree/main/examples)
(`build-school`, `build-us-core`). What has been measured, including where an agent alone does as
well, is on the [docs site](https://oloveluck.github.io/fhir/).

## 2. A workspace an agent works in (MCP)

`fhir-mcp` is a [Model Context Protocol](https://modelcontextprotocol.io) server over a folder
of FHIR files and data. An agent writes FHIR Shorthand, CQL, maps, value sets and views; checks
them; runs them over the data; searches and queries it with SQL; and stages and commits changes,
each with a record of who made it and why.

```sh
raco fhir-mcp init my-workspace      # workspace.yaml, a SQLite store, and .mcp.json for the agent
```

The agent then learns the workspace from its own guides (`raco fhir guide` lists them).

## 3. Without MCP: skills and the command line

Each language has a skill an agent can follow with the command line alone. Start with
[.claude/skills/fhir/SKILL.md](../.claude/skills/fhir/SKILL.md), which says which language does
what and where each one's guide is.

From Python, [`agentfhir`](../clients/python/README.md) gives the same tools, and its
`Workspace` hands the MCP tools to an agent loop you write.
