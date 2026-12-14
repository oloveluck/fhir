"""rule-worker.py — runs the Python code a guide's build wrote (store/build.rkt), for the server.

One request a line on standard input, one answer a line on standard output, both JSON:

  {"call": "describe", "file": path}  -> {"result": {"type", "operation", "satisfies"}}
  {"call": "check", "file": path, "target": resource, "previous": resource|null}
                                      -> {"result": true | false | "message" | null}
  {"call": "run", "file": path, "inputs": {name: [value...]}, "subject": resource|null}
                                      -> {"result": {name: value | [value...]}}
  anything that goes wrong            -> {"error": "message"}

While code runs it may read records; each read is a line out ({"ask": "all", "type": t},
{"ask": "read", "type": t, "id": i}, {"ask": "of_patient", "type": t, "patient": p}) answered by a
line in ({"result": ...}). What the code prints goes to standard error. A file is loaded again when
it has changed on disk.
"""

import importlib.util
import json
import os
import sys
import traceback

PROTOCOL = sys.stdout
sys.stdout = sys.stderr


def send(message):
    PROTOCOL.write(json.dumps(message) + "\n")
    PROTOCOL.flush()


def receive():
    line = sys.stdin.readline()
    if not line:
        sys.exit(0)
    return json.loads(line)


class Records:
    """The server's records as they would stand with the write made."""

    def _ask(self, message):
        send(message)
        return receive().get("result")

    def all(self, type):
        return self._ask({"ask": "all", "type": type})

    def read(self, type, id):
        return self._ask({"ask": "read", "type": type, "id": id})

    def of_patient(self, type, patient):
        return self._ask({"ask": "of_patient", "type": type, "patient": patient})


LOADED = {}


def load(path):
    stamp = os.stat(path).st_mtime_ns
    held = LOADED.get(path)
    if held and held[0] == stamp:
        return held[1]
    name = "rule_" + str(abs(hash((path, stamp))))
    spec = importlib.util.spec_from_file_location(name, path)
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    LOADED[path] = (stamp, module)
    return module


def where(error, path):
    """The error, with the line of the file it was raised in."""
    if isinstance(error, SyntaxError) and error.filename == path:
        return f"{os.path.basename(path)}:{error.lineno}: SyntaxError: {error.msg}"
    frames = [f for f in traceback.extract_tb(error.__traceback__) if f.filename == path]
    at = f"{os.path.basename(path)}:{frames[-1].lineno}: " if frames else ""
    return f"{at}{type(error).__name__}: {error}"


def answer(request):
    path = request["file"]
    try:
        module = load(path)
        call = request["call"]
        if call == "describe":
            return {"result": {"type": getattr(module, "TYPE", None),
                               "operation": getattr(module, "OPERATION", None),
                               "satisfies": list(getattr(module, "SATISFIES", []))}}
        if call == "check":
            verdict = module.check(request["target"], request.get("previous"), Records())
            if not (verdict is None or isinstance(verdict, (bool, str))):
                return {"error": f"check answered {verdict!r}: answer True, False, a message or None"}
            return {"result": verdict}
        if call == "run":
            outputs = module.run(request["inputs"], request.get("subject"), Records())
            if not isinstance(outputs, dict):
                return {"error": f"run answered {outputs!r}: answer a dict of the out parameters"}
            return {"result": outputs}
        return {"error": f"no call {call}"}
    except Exception as error:  # the code's own failure is an answer, not the worker's end
        return {"error": where(error, path)}


while True:
    send(answer(receive()))
