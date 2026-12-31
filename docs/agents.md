# Using the toolkit with a coding agent

An agent works best where it can say little and be checked on all of it. FHIR's languages give it that:
each is small, made for one problem, and has a checker that answers with a line and a reason. The
text it leaves behind is short enough for a person to review.

There are three ways in. The [README](../README.md#install) has the install.

## 1. A workspace (MCP)

```sh
fhir-mcp init my-workspace      # settings, a SQLite store, and .mcp.json for the agent
```

Open the folder with Claude Code, or any client of the
[Model Context Protocol](https://modelcontextprotocol.io). The agent can then write FHIR Shorthand,
CQL, maps, value sets and views, check and run them, search the data or query it with SQL, and store
changes. Each mistake comes back at its line. Data that breaks your rules is not stored, and every
change records who made it, when and why.

The agent learns the workspace from its own guides; `fhir guide` lists them for you.

## 2. The command line, with a skill

Without MCP, an agent can follow [.claude/skills/fhir/SKILL.md](../.claude/skills/fhir/SKILL.md). It
says which language does what and where each one's guide is.

From Python, [`agentfhir`](../clients/python/README.md) has the same tools, and its `Workspace` hands
them to an agent loop you write.

## 3. A server built from a guide, its English included

A guide's profiles, operations and value sets can be compiled to a server. Its English ("a pupil
SHALL NOT have two completed doses of one vaccine") cannot, so `build` gives each such sentence to a
coding agent and checks the code that comes back. This needs the
[source install](https://oloveluck.github.io/fhir/#(part._source)).

```
$ raco fhir-server build guide -o app \
    --agent 'claude -p --model opus --effort high --permission-mode bypassPermissions --output-format json'
agent round 1 (tests, code): $dose-count, Immunization, Patient (4 statements): 4 implemented
example.school 0.1.0: 4 statements: 4 implemented
$ raco fhir-server serve app --port 8765
```

- Tests and code are written in separate sessions, and the code session cannot change the tests.
- A rule must refuse something the generated server would accept, and accept the guide's examples.
- `build.lock` ties every rule to its sentence, so an unchanged guide builds again without the agent.

More: [an application from your own guide](../fhir-server/store/app-guide.md), and two worked builds,
[build-school](https://github.com/oloveluck/fhir-examples/tree/main/examples/build-school) and
[build-us-core](https://github.com/oloveluck/fhir-examples/tree/main/examples/build-us-core).

## Does it help?

It saves tokens where FHIR's JSON is long. With a capable model and a complete brief, it does not make
the agent more accurate. [Measurements](https://oloveluck.github.io/fhir/measurements/#(part._agents))
has the experiments.
