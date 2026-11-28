#!/usr/bin/env python3
"""Write src/agentfhir/_functions.py from ../functions.json.

clients/functions.json is the toolkit's table of functions (written by
`raco fhir-api functions --json`). This script turns it into one Python method
per function, so the client cannot drift from the server: run it after the
table changes. `--check` writes nothing and exits 1 when the file is stale.
"""
import ast
import json
import keyword
import pathlib
import sys
import textwrap

HERE = pathlib.Path(__file__).resolve().parent
TABLE = HERE.parent / "functions.json"
TARGET = HERE / "src" / "agentfhir" / "_functions.py"

HEADER = '''"""The toolkit's functions, one method each. GENERATED: do not edit.

Written by clients/python/generate.py from clients/functions.json, the table
the function server answers from (`raco fhir-api functions`). Each method sends
its arguments as they are and returns the server's answer as plain JSON values;
`agentfhir.FhirContext` builds the friendlier interface on top.
"""
from typing import Any, Dict, Optional

PROTOCOL = {protocol}
FUNCTIONS = {names!r}


class Functions:
    """One method per function of the table. A subclass provides `_call`."""

    def _call(self, name: str, arguments: Dict[str, Any]) -> Any:
        raise NotImplementedError
'''


def python_name(name):
    """A parameter's name in Python: `as` is a keyword, so it is `as_`."""
    return name + "_" if keyword.iskeyword(name) else name


def annotation(schema):
    if schema.get("type") == "string":
        return "str"
    if schema.get("type") == "boolean":
        return "bool"
    if schema.get("type") == "object":
        return "Dict[str, str]" if "additionalProperties" in schema else "Dict[str, Any]"
    return "Any"


def wrapped(text, indent):
    return textwrap.fill(text, width=96, initial_indent=indent, subsequent_indent=indent + "    ")


def method(function):
    schema = function["parameters"]
    required = [p for p in function["order"] if p in schema["required"]]
    optional = [p for p in function["order"] if p not in schema["required"]]
    signature = ["self"]
    signature += ["%s: %s" % (python_name(p), annotation(schema["properties"][p])) for p in required]
    if optional:
        signature.append("*")
        signature += ["%s: Optional[%s] = None" % (python_name(p), annotation(schema["properties"][p])) for p in optional]
    lines = ["", "    def %s(%s) -> Any:" % (function["name"], ", ".join(signature))]
    lines.append(textwrap.fill(function["summary"], width=96, initial_indent='        """', subsequent_indent="        "))
    if function["order"]:
        lines += ["", "        Args:"]
        lines += [wrapped("%s: %s" % (python_name(p), schema["properties"][p]["description"]), "            ")
                  for p in function["order"]]
    lines += ["", "        Returns:", wrapped(function["returns"], "            "), '        """']
    if function["order"]:
        lines.append("        arguments = {")
        lines += ["            %r: %s," % (p, python_name(p)) for p in function["order"]]
        lines.append("        }")
        lines.append("        return self._call(%r, {k: v for k, v in arguments.items() if v is not None})" % function["name"])
    else:
        lines.append("        return self._call(%r, {})" % function["name"])
    return "\n".join(lines)


def generated():
    table = json.loads(TABLE.read_text(encoding="utf-8"))
    names = [f["name"] for f in table["functions"]]
    return HEADER.format(protocol=table["protocol"], names=names) + "\n".join(method(f) for f in table["functions"]) + "\n"


# ---- the asyncio class's types -------------------------------------------------------------------
# `AsyncFhirContext` gets a coroutine for each of FhirContext's calls when its module loads, which
# an editor or a type checker cannot see. The stub says them: each call's own signature and
# docstring, read from context.py's source as written (so it is the same text under any Python).
CONTEXT = HERE / "src" / "agentfhir" / "context.py"
ASYNC = HERE / "src" / "agentfhir" / "aio.py"
STUB = HERE / "src" / "agentfhir" / "aio.pyi"

STUB_HEADER = '''"""`AsyncFhirContext`'s methods and their types. GENERATED: do not edit.

Written by clients/python/generate.py from context.py (each call of FhirContext, as a coroutine)
and aio.py (what the class defines itself).
"""
'''


def signature_of(lines, node):
    """A function's `def` line(s) and docstring, as written, with `...` for its body."""
    first = node.body[0]
    documented = ast.get_docstring(node, clean=False) is not None
    end = first.end_lineno if documented else first.lineno - 1
    return "".join(lines[node.lineno - 1:end]).rstrip("\n") + ("\n        ...\n" if documented else " ...\n")


def stub():
    context_source, async_source = CONTEXT.read_text(encoding="utf-8"), ASYNC.read_text(encoding="utf-8")
    context, asynchronous = ast.parse(context_source), ast.parse(async_source)
    context_lines, async_lines = context_source.splitlines(keepends=True), async_source.splitlines(keepends=True)
    imports = [ast.get_source_segment(context_source, node) for node in context.body
               if isinstance(node, (ast.Import, ast.ImportFrom))]
    imports += [text for text in (ast.get_source_segment(async_source, node) for node in asynchronous.body
                                  if isinstance(node, (ast.Import, ast.ImportFrom))) if text not in imports]
    sync = next(node for node in context.body if isinstance(node, ast.ClassDef) and node.name == "FhirContext")
    # the calls: FhirContext's public methods but `close`, as aio.py's CALLS takes them from the class
    calls = [node for node in sync.body if isinstance(node, ast.FunctionDef) and not node.decorator_list
             and not node.name.startswith("_") and node.name != "close"]
    own = next(node for node in asynchronous.body if isinstance(node, ast.ClassDef) and node.name == "AsyncFhirContext")
    # the names context.py defines for its own signatures (ProjectLike, Data, …) are the stub's too
    defined = sorted({node.name for node in context.body if isinstance(node, ast.ClassDef) and not node.name.startswith("_")} |
                     {target.id for node in context.body if isinstance(node, ast.Assign)
                      for target in node.targets if isinstance(target, ast.Name) and not target.id.startswith("_")})
    imports += ["from typing import Tuple", "from .context import " + ", ".join(defined)]
    out = [STUB_HEADER + "\n".join(imports), "", "CALLS: Tuple[str, ...]", "", "", "class AsyncFhirContext:",
           "    sync: FhirContext", ""]
    for node in own.body:
        if isinstance(node, (ast.FunctionDef, ast.AsyncFunctionDef)):
            decorators = "".join("    @%s\n" % ast.get_source_segment(async_source, d) for d in node.decorator_list)
            out.append(decorators + signature_of(async_lines, node))
    for node in calls:
        out.append(signature_of(context_lines, node).replace("    def ", "    async def ", 1))
    return "\n".join(out)


def main(argv):
    text = generated()
    stubbed = stub()
    if "--check" in argv:
        stale = [target for target, wanted in ((TARGET, text), (STUB, stubbed))
                 if not target.exists() or target.read_text(encoding="utf-8") != wanted]
        for target in stale:
            print("%s is not what clients/python/generate.py writes: run it" % target, file=sys.stderr)
        return 1 if stale else 0
    TARGET.write_text(text, encoding="utf-8")
    STUB.write_text(stubbed, encoding="utf-8")
    print("wrote %s and %s" % (TARGET.relative_to(HERE), STUB.relative_to(HERE)))
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
