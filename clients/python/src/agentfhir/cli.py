"""The `agentfhir` command.

    agentfhir mcp [--workspace DIR] [--verbs query,describe] …   the MCP server over a workspace
    agentfhir mcp init [DIR]                                      a workspace an agent can open
    agentfhir version

`agentfhir mcp …` is the engine's MCP server with the arguments `fhir-mcp` takes: the engine
this package carries when it carries one, else a standalone build on the PATH, else
`raco fhir-mcp` (Racket with the engine's packages installed). For Claude Code:
`claude mcp add fhir -- agentfhir mcp --workspace <dir>`. In a program, `agentfhir.Workspace`
is the same server as the tools of a loop you write.
"""
import json
import os
import shutil
import subprocess
import sys
from typing import List, Optional, Sequence

from ._server import bundled_command

USAGE = __doc__.split("\n\n")[1]


def mcp_command() -> Optional[List[str]]:
    """The command that starts the MCP server, or None when there is none to start: the engine
    this package carries (one executable answers both protocols), else `fhir-mcp` or `fhir-api`
    on the PATH (a standalone build), else `raco fhir-mcp` (Racket with the engine installed)."""
    bundled = bundled_command("fhir-api")
    if bundled:
        return bundled + ["mcp"]
    if shutil.which("fhir-mcp"):
        return ["fhir-mcp"]
    if shutil.which("fhir-api"):
        return ["fhir-api", "mcp"]
    if shutil.which("raco"):
        return ["raco", "fhir-mcp"]
    return None


def carried_environment() -> dict:
    """The environment the server is started in: it is told the command line that reaches it
    through this package, so that what `init` writes (.mcp.json, CLAUDE.md) names a command the
    user has. `agentfhir` when that is this program on the PATH, else this program's full path."""
    environment = dict(os.environ)
    if "FHIR_MCP_COMMAND" not in environment:
        here = os.path.abspath(sys.argv[0]) if sys.argv and sys.argv[0] else ""
        found = shutil.which("agentfhir")
        if found and (not here or os.path.basename(here) != "agentfhir" or os.path.realpath(found) == os.path.realpath(here)):
            command = ["agentfhir", "mcp"]
        elif here and os.path.basename(here) == "agentfhir":
            command = [here, "mcp"]
        else:
            command = ["agentfhir", "mcp"]
        environment["FHIR_MCP_COMMAND"] = json.dumps(command)
    return environment


def main(argv: Optional[Sequence[str]] = None) -> int:
    """Run the command line; the exit status."""
    args = list(sys.argv[1:] if argv is None else argv)
    if not args or args[0] in ("-h", "--help", "help"):
        print("usage:\n" + USAGE)
        return 0 if args else 2
    if args[0] in ("version", "--version"):
        from . import __version__
        print("agentfhir " + __version__)
        return 0
    if args[0] == "mcp":
        command = mcp_command()
        if command is None:
            print("agentfhir: no MCP server to start: this installation carries none, and neither `fhir-mcp` nor "
                  "`raco` is on the PATH (a standalone build's `fhir-mcp`, or Racket with the engine installed)",
                  file=sys.stderr)
            return 1
        environment = carried_environment()
        if os.name == "nt":                      # no exec there: run it and pass its status on
            return subprocess.call(command + args[1:], env=environment)
        os.execvpe(command[0], command + args[1:], environment)  # the server speaks over this process's own stdin and stdout
    print("agentfhir: unknown command `%s`\nusage:\n%s" % (args[0], USAGE), file=sys.stderr)
    return 2


if __name__ == "__main__":
    sys.exit(main())
