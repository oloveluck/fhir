"""The engine's process: found, started, and spoken to a line at a time."""
import collections
import json
import os
import re
import shlex
import shutil
import subprocess
import sys
import threading
from typing import Any, Dict, List, Optional, Sequence

from ._functions import PROTOCOL
from .errors import FhirProcessError, FhirTimeout, FhirEngineNotFound, failure, warn
from .models import model_json, plain

#: the environment variable that names the command to start, e.g. "raco fhir-api"
COMMAND_VARIABLE = "FHIR_API_COMMAND"


def bundled_command() -> Optional[List[str]]:
    """The engine's executable a wheel carries, beside this module, when it does."""
    here = os.path.dirname(os.path.abspath(__file__))
    # bin/fhir-api on Unix and macOS; on Windows the executable is at the top of the build
    for parts in (("bin", "fhir-api"), ("fhir-api.exe",), ("bin", "fhir-api.exe")):
        candidate = os.path.join(here, "_bin", *parts)
        if os.path.isfile(candidate):
            return [candidate]
    return None


def find_command(command: Optional[Sequence[str]] = None) -> List[str]:
    """The command that starts the function server, looked for in this order:

    the one given; the FHIR_API_COMMAND environment variable; the executable
    bundled with this package; `fhir-api` on the PATH (a standalone build);
    `raco fhir-api` (Racket with the engine's packages installed).
    """
    if command:
        return list(command)
    named = os.environ.get(COMMAND_VARIABLE)
    if named:
        return shlex.split(named)
    bundled = bundled_command()
    if bundled:
        return bundled
    if shutil.which("fhir-api"):
        return ["fhir-api"]
    if shutil.which("raco"):
        return ["raco", "fhir-api"]
    raise FhirEngineNotFound(
        "no FHIR engine to start: this installation carries no executable, and neither `fhir-api` nor `raco` "
        "is on the PATH. Install a wheel built for this platform, or set %s to the command that starts it "
        "(for a source checkout with Racket: \"raco fhir-api\")." % COMMAND_VARIABLE
    )


def start(arguments: Sequence[str], what: str = "the FHIR engine") -> "subprocess.Popen[bytes]":
    """A process of the engine, spoken to over its standard input and output.

    What it writes to its standard error (what a library prints, a warning, why it would not
    start) is passed on to this program's, a line at a time, and its last lines are kept as the
    process's `said`, so that an error about the process can give its reason."""
    try:
        process = subprocess.Popen(list(arguments), stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.PIPE)
    except OSError as e:
        raise FhirEngineNotFound("could not start %s (%s): %s" % (what, " ".join(arguments), e)) from e
    process.said = collections.deque(maxlen=5)

    def relay() -> None:
        for raw in process.stderr:
            text = raw.decode("utf-8", "replace")
            process.said.append(text.rstrip("\n"))
            try:
                sys.stderr.write(text)
                sys.stderr.flush()
            except Exception:
                pass

    process.relay = threading.Thread(target=relay, daemon=True)
    process.relay.start()
    return process


def last_said(process: "subprocess.Popen[bytes]") -> str:
    """The last line an ended process wrote to its standard error, as a clause: ": <line>", or ""."""
    relay = getattr(process, "relay", None)
    if relay is not None:
        relay.join(timeout=1)
    said = [line for line in getattr(process, "said", ()) if line.strip()]
    return (": " + said[-1].strip()) if said else ""


def stop(process: "subprocess.Popen[bytes]", grace: float = 10) -> None:
    """End a process `start` made: its input is closed, at which the engine ends by itself; it is
    killed when it has not ended `grace` seconds later (0: at once, before anything is waited for)."""
    try:
        if not grace:
            process.kill()
        if process.stdin and not process.stdin.closed:
            process.stdin.close()
        process.wait(timeout=grace)
    except Exception:
        process.kill()
        process.wait()
    finally:
        if process.stdout and not process.stdout.closed:
            process.stdout.close()
        # the standard error is read to its end by the relay, then closed
        relay = getattr(process, "relay", None)
        if relay is not None:
            relay.join(timeout=1)
        if process.stderr and not process.stderr.closed and not (relay and relay.is_alive()):
            process.stderr.close()


# A model object among a call's arguments is written by its own library (pydantic writes JSON in
# compiled code), and that text goes into the request as it is: a mark stands where it belongs
# while the rest is encoded, and is replaced after. The mark holds a number nobody else knows, so
# no text a caller gives can be taken for one.
_NONCE = os.urandom(8).hex()
_MARK = "\x00fhir:%s:%%d\x00" % _NONCE
_MARKED = re.compile('"\\\\u0000fhir:%s:(\\d+)\\\\u0000"' % _NONCE)


def encode(request: Any) -> bytes:
    """A request as the line the server reads: JSON, UTF-8, a line feed after it."""
    written: List[str] = []

    def default(value: Any) -> Any:
        text = model_json(value)
        if text is None:
            return plain(value)
        written.append(text)
        return _MARK % (len(written) - 1)

    text = json.dumps(request, default=default, separators=(",", ":"))
    if written:
        text = _MARKED.sub(lambda found: written[int(found.group(1))], text)
    return text.encode("utf-8") + b"\n"


def package_argument(package: Any) -> str:
    """A package as the engine takes it: a file by its full path, anything else as a name."""
    text = os.fspath(package)
    return os.path.abspath(text) if os.path.isfile(text) else text


class Server:
    """One process of the function server.

    It is started when this is made, without waiting for it: the process
    loads while the program goes on, so the first call waits less (or not at
    all). `start=False` leaves it until the first call. A process reads one
    version of FHIR; calls are answered one at a time (a lock makes it safe
    to share between threads).

    `timeout` is how many seconds a call may take (None: as long as it
    takes). A call that takes longer, or that is interrupted (Ctrl-C, a
    notebook's stop button), ends the process: its answer would otherwise
    still be on its way, to be read as the NEXT call's. The process starts
    again at the next call (data loaded into it is loaded again by itself).
    """

    def __init__(self, fhir_version: str = "4.0.1", packages: Sequence[str] = (), command: Optional[Sequence[str]] = None,
                 start: bool = True, timeout: Optional[float] = None):
        self.fhir_version = fhir_version
        self.packages = list(packages)
        self.timeout = timeout
        self._command = command
        self._process: Optional[subprocess.Popen] = None
        self._greeted = False
        self._lock = threading.Lock()
        self._id = 0
        #: how many processes this has started: what one process was told (data it loaded) is
        #: gone with it, and a holder of such a thing compares this number to know
        self.generation = 0
        if start:
            with self._lock:
                self._spawn()

    # ---- the process --------------------------------------------------------------------------
    def _spawn(self) -> None:
        """Start the process and return at once; `_greet` (the first call) checks what it is."""
        arguments = find_command(self._command) + ["serve", "--fhir-version", self.fhir_version]
        for package in self.packages:
            arguments += ["--package", package_argument(package)]
        self._process = start(arguments)
        self._greeted = False
        self.generation += 1

    def _greet(self) -> None:
        # (not held to `timeout`: this is where a call waits for the process to have started)
        version = self._exchange("version", {}, timed=False)
        if version.get("protocol") != PROTOCOL:
            self.close()
            raise FhirProcessError(
                "the engine that was started speaks protocol %s and this package protocol %s: install matching versions"
                % (version.get("protocol"), PROTOCOL)
            )
        self._greeted = True

    @property
    def running(self) -> bool:
        return self._process is not None and self._process.poll() is None

    def close(self, grace: float = 10) -> None:
        """Stop the process (it starts again at the next call)."""
        process, self._process = self._process, None
        if process is not None:
            stop(process, grace)

    # ---- a call ---------------------------------------------------------------------------------
    def _exchange(self, name: str, arguments: Dict[str, Any], timed: bool = True) -> Any:
        process = self._process
        assert process is not None and process.stdin is not None and process.stdout is not None
        self._id += 1
        # an object of a model library among the arguments goes as the JSON it writes
        line_out = encode({"jsonrpc": "2.0", "id": self._id, "method": name, "params": arguments})
        timed_out = None
        watchdog = None
        if timed and self.timeout is not None:
            timed_out = threading.Event()

            def stop() -> None:
                timed_out.set()
                process.kill()
            watchdog = threading.Timer(self.timeout, stop)
            watchdog.daemon = True
            watchdog.start()
        try:
            process.stdin.write(line_out)
            process.stdin.flush()
            line = process.stdout.readline()
        except (OSError, ValueError):
            line = b""
        except BaseException:
            # interrupted with the answer still on its way: it must not be the next call's, so the
            # process is stopped without waiting on what it was doing
            self.close(grace=0)
            raise
        finally:
            if watchdog is not None:
                watchdog.cancel()
        if not line:
            self.close()
            if timed_out is not None and timed_out.is_set():
                raise FhirTimeout("%s did not answer within %s s: the FHIR engine's process was stopped; it starts again at the "
                                "next call" % (name, self.timeout))
            status = process.poll()
            raise FhirProcessError("the FHIR engine's process ended%s while answering %s%s; it starts again at the next call"
                            % ("" if status is None else " (exit status %s)" % status, name, last_said(process)))
        reply = json.loads(line)
        if reply.get("id") != self._id:
            self.close()
            raise FhirProcessError("the FHIR engine answered another call than %s (answer %r to call %r): its process was stopped; "
                            "it starts again at the next call" % (name, reply.get("id"), self._id))
        said = reply.get("warnings")
        if said:
            warn(said)
        error = reply.get("error")
        if error:
            raise failure(error.get("message", "the call failed"), error.get("code"), error.get("data") or {})
        return reply.get("result")

    def call(self, name: str, arguments: Dict[str, Any]) -> Any:
        """One function called by name: its answer as JSON values, or FhirError."""
        with self._lock:
            if not self.running:
                self.close()  # a process that ended by itself: its pipes are closed before another starts
                self._spawn()
            if not self._greeted:
                self._greet()
            return self._exchange(name, arguments)
