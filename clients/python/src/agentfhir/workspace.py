"""A FHIR workspace as tools for an agent.

A workspace is a folder: files in the FHIR languages (profiles, value sets, CQL, views, maps),
and data (a SQLite FHIR store, a folder of JSON, or a FHIR server). The engine gives an agent
nine tools over it, whatever the number of languages: `write` and `check` (a file, and every
problem at its line), `run` and `query` (FHIRPath, CQL, FHIR search, views, SQL), `explain`,
`describe`, `apply` (any FHIR operation), and `stage` and `commit` (validated writes that leave
a record of who changed what and why).

`agentfhir mcp --workspace <dir>` serves them to any MCP client. `Workspace` here is the same
server for a loop you write yourself: the tools as the dicts a model API takes, and one method
that runs a call.

    from agentfhir import Workspace

    with Workspace("clinic") as clinic:
        clinic.tools()                                      # what to hand the model
        clinic.call("query", {"language": "search", "text": "Patient?gender=female"})

Nothing here calls a model: the loop, and the model, are yours.
"""
import atexit
import json
import os
import subprocess
import threading
from typing import Any, Dict, Iterable, List, Mapping, Optional, Sequence

from .errors import FhirEngineNotFound, FhirProcessError, FhirUsageError

__all__ = ["Workspace", "ToolResult"]

#: the versions of the Model Context Protocol this client speaks, newest first
PROTOCOLS = ("2025-06-18", "2025-03-26", "2024-11-05")


class ToolResult(str):
    """What a tool answered: text (JSON, or the text asked for), and whether it is an error.

    It is the string itself (`json.loads(result)` reads a JSON answer); `is_error` says the
    call failed, which a model should be told (`Workspace.answer` does).
    """

    is_error: bool = False

    def __new__(cls, text: str, is_error: bool = False) -> "ToolResult":
        made = super().__new__(cls, text)
        made.is_error = is_error
        return made

    def json(self) -> Any:
        """The answer read as JSON."""
        return json.loads(self)


def _field(block: Any, name: str) -> Any:
    """A tool-use block's field, whether the block is an SDK's object or a dict."""
    return block.get(name) if isinstance(block, Mapping) else getattr(block, name, None)


class Workspace:
    """A workspace's tools, served by one process of the engine.

    Args:
        directory: the workspace's folder (made by `Workspace.init`, or any folder).
        data: where its data is, when not what its workspace.yaml says: a SQLite
            FHIR store, a folder or file of FHIR JSON, or a FHIR server's url.
        packages: implementation guides in context, by name or .tgz.
        tools: the tools to offer, by name (`["query", "describe"]` for an agent
            that only reads); all nine when not given. Every definition is in
            every request to a model, so offer what the agent needs.
        agent: who the agent is, as the record of a commit names it.
        command: the command that starts the server, when it should not be found
            (see `agentfhir.cli.mcp_command`).
    """

    def __init__(self, directory: "str | os.PathLike[str]" = ".", *, data: "str | os.PathLike[str] | None" = None,
                 packages: Sequence[str] = (), tools: Optional[Sequence[str]] = None, agent: Optional[str] = None,
                 command: Optional[Sequence[str]] = None):
        self.directory = os.fspath(directory)
        if not os.path.isdir(self.directory):
            raise FhirUsageError("no such folder: %s (Workspace.init makes a workspace)" % self.directory)
        self.agent = agent
        self._arguments = self._command(command) + ["--workspace", self.directory]
        if data is not None:
            self._arguments += ["--data", os.fspath(data)]
        for package in packages:
            self._arguments += ["--package", str(package)]
        if tools is not None:
            self._arguments += ["--verbs", ",".join(tools)]
        self._lock = threading.Lock()
        self._process: Optional[subprocess.Popen] = None
        self._id = 0
        self._tools: Optional[List[Dict[str, Any]]] = None
        self.instructions = ""
        self._start()
        atexit.register(self.close)                      # a workspace left open ends with the program, quietly

    @staticmethod
    def _command(given: Optional[Sequence[str]]) -> List[str]:
        if given:
            return list(given)
        from .cli import mcp_command
        found = mcp_command()
        if found is None:
            raise FhirEngineNotFound(
                "no MCP server to start: this installation carries none, and neither `fhir-mcp`, `fhir-api` nor "
                "`raco` is on the PATH. Install a wheel built for this platform.")
        return found

    @classmethod
    def init(cls, directory: "str | os.PathLike[str]", *, fhir_version: str = "4.0.1", **options: Any) -> "Workspace":
        """Make a folder a workspace (what is there is kept), and open it.

        Written when missing: `workspace.yaml` (the FHIR version, and `data: fhir.db`, a SQLite
        FHIR store made at the first write), `.mcp.json` (the server, for an MCP client),
        `CLAUDE.md` (where an agent starts) and `.gitignore`.
        """
        from .cli import carried_environment
        arguments = cls._command(options.get("command")) + ["init", os.fspath(directory), "--fhir-version", fhir_version]
        done = subprocess.run(arguments, capture_output=True, text=True, env=carried_environment())
        if done.returncode != 0:
            raise FhirUsageError((done.stderr or done.stdout).strip() or "could not make the workspace")
        return cls(directory, **options)

    # ---- the process ----------------------------------------------------------------------------
    def _start(self) -> None:
        try:
            self._process = subprocess.Popen(self._arguments, stdin=subprocess.PIPE, stdout=subprocess.PIPE)
        except OSError as e:
            raise FhirEngineNotFound("could not start the MCP server (%s): %s" % (" ".join(self._arguments), e)) from e
        from . import __version__
        greeting = self._exchange("initialize", {
            "protocolVersion": PROTOCOLS[0], "capabilities": {},
            "clientInfo": {"name": self.agent or "agentfhir", "version": __version__}})
        if greeting.get("protocolVersion") not in PROTOCOLS:
            self.close()
            raise FhirProcessError("the server speaks MCP %s, which this package does not" % greeting.get("protocolVersion"))
        self.instructions = greeting.get("instructions") or ""
        self._send({"jsonrpc": "2.0", "method": "notifications/initialized"})

    def _send(self, message: Dict[str, Any]) -> None:
        assert self._process is not None and self._process.stdin is not None
        self._process.stdin.write(json.dumps(message, separators=(",", ":")).encode("utf-8") + b"\n")
        self._process.stdin.flush()

    def _exchange(self, method: str, params: Dict[str, Any]) -> Dict[str, Any]:
        """One request and its answer. Anything that goes wrong on the way stops the process:
        an answer left in the pipe would be read as the next call's."""
        process = self._process
        if process is None or process.poll() is not None:
            raise FhirProcessError("the workspace's process has ended%s" % (
                "" if process is None else " (exit status %s)" % process.returncode))
        self._id += 1
        try:
            self._send({"jsonrpc": "2.0", "id": self._id, "method": method, "params": params})
            assert process.stdout is not None
            while True:
                line = process.stdout.readline()
                if not line:
                    raise FhirProcessError("the workspace's process ended while answering %s (exit status %s)"
                                           % (method, process.wait()))
                reply = json.loads(line)
                if reply.get("id") == self._id:
                    break                                    # (a notification from the server has no id: read on)
        except BaseException:
            self.close()
            raise
        if "error" in reply:
            raise FhirUsageError(str(reply["error"].get("message") or reply["error"]))
        return reply.get("result") or {}

    def close(self) -> None:
        """Stop the process. The folder, and what was written to its data, stay."""
        process, self._process = self._process, None
        if process is not None:
            for pipe in (process.stdin, process.stdout):
                try:
                    if pipe is not None:
                        pipe.close()
                except OSError:
                    pass
            try:
                process.wait(timeout=3)                  # its input has ended: it ends by itself
            except subprocess.TimeoutExpired:
                process.terminate()
                try:
                    process.wait(timeout=5)
                except subprocess.TimeoutExpired:
                    process.kill()
                    process.wait()
        atexit.unregister(self.close)

    def __enter__(self) -> "Workspace":
        return self

    def __exit__(self, *exc: Any) -> None:
        self.close()

    def __repr__(self) -> str:
        return "Workspace(%r, %s)" % (self.directory, "closed" if self._process is None else "%d tools" % len(self.definitions()))

    # ---- the tools ------------------------------------------------------------------------------
    def definitions(self) -> List[Dict[str, Any]]:
        """The tools as the server defines them (MCP's shape: name, description, inputSchema, annotations)."""
        with self._lock:
            if self._tools is None:
                self._tools = self._exchange("tools/list", {}).get("tools") or []
            return self._tools

    def tools(self, format: str = "anthropic") -> List[Dict[str, Any]]:
        """The tools as dicts to hand a model.

        `format` is the shape: "anthropic" (`name`, `description`, `input_schema`: the Messages
        API's `tools`), "openai" (`{"type": "function", "function": {name, description,
        parameters}}`: the function-calling shape many APIs and frameworks take), or "mcp"
        (as the server defines them, with each tool's annotations: which only read, which write).
        """
        defined = self.definitions()
        if format == "anthropic":
            return [{"name": t["name"], "description": t.get("description", ""), "input_schema": t["inputSchema"]} for t in defined]
        if format == "openai":
            return [{"type": "function", "function": {"name": t["name"], "description": t.get("description", ""),
                                                      "parameters": t["inputSchema"]}} for t in defined]
        if format == "mcp":
            return [dict(t) for t in defined]
        raise FhirUsageError("format is \"anthropic\", \"openai\" or \"mcp\" (got %r)" % (format,))

    def reads_only(self, name: str) -> bool:
        """Whether a tool only reads (a loop may run such a call without asking anyone)."""
        for tool in self.definitions():
            if tool["name"] == name:
                return bool((tool.get("annotations") or {}).get("readOnlyHint"))
        raise FhirUsageError("no tool %s (the tools: %s)" % (name, ", ".join(t["name"] for t in self.definitions())))

    def call(self, name: str, arguments: Optional[Mapping[str, Any]] = None) -> ToolResult:
        """Run one tool call: its answer as text, `is_error` set when the call failed.

        A call that fails is an answer, not an exception: the text says what was wrong (a
        problem at its line, a refused write with its reasons), which is what the model needs
        to see to put it right.
        """
        if isinstance(arguments, str):                   # a model's arguments as the JSON text an API hands over
            arguments = json.loads(arguments or "{}")
        try:
            with self._lock:
                result = self._exchange("tools/call", {"name": name, "arguments": dict(arguments or {})})
        except FhirUsageError as refused:                # no such tool, arguments the server cannot take
            return ToolResult(json.dumps({"error": str(refused), "tools": [t["name"] for t in self.definitions()]}), True)
        text = "\n".join(part.get("text", "") for part in result.get("content") or [] if part.get("type") == "text")
        return ToolResult(text, bool(result.get("isError")))

    def answer(self, tool_use: Any) -> Dict[str, Any]:
        """A model's tool call run, as the `tool_result` block the Messages API takes back.

        `tool_use` is a `tool_use` content block: an SDK's object or a dict with `id`, `name`
        and `input`.
        """
        result = self.call(_field(tool_use, "name"), _field(tool_use, "input") or {})
        block: Dict[str, Any] = {"type": "tool_result", "tool_use_id": _field(tool_use, "id"), "content": str(result)}
        if result.is_error:
            block["is_error"] = True
        return block

    def answers(self, content: Iterable[Any]) -> List[Dict[str, Any]]:
        """Every tool call in a response's content run, in order: the content of the one user
        message that answers them all."""
        return [self.answer(block) for block in content if _field(block, "type") == "tool_use"]

    def read(self, uri: str) -> str:
        """A resource the server offers, as text: a guide (`learn://workspace`, `learn://cql`),
        an earlier result (`result://r1`)."""
        with self._lock:
            contents = self._exchange("resources/read", {"uri": uri}).get("contents") or []
        return "\n".join(part.get("text", "") for part in contents)
