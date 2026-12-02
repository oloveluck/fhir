"""The engine for asyncio programs (a web server, an async pipeline).

    from agentfhir import AsyncFhirContext

    async with AsyncFhirContext(workers=4) as fhir:
        outcome = await fhir.validate(resource)
        rows = (await fhir.view("SELECT id FROM Patient", data)).rows

Every method of `FhirContext` is here, as a coroutine with the same arguments and answer. A call runs
in a thread of its own and waits for the engine's process without holding the event loop, so the
loop serves other work meanwhile. With `workers=n`, up to n calls are answered at the same time,
each by its own process; more wait their turn.

A call that is cancelled (a client disconnects, `asyncio.wait_for` runs out) stops waiting at once;
the engine finishes it and its answer is dropped, so nothing it computed reaches another call.
Give the FhirContext a `timeout` to stop a call itself.
"""
import asyncio
import functools
import inspect
from typing import Any, Optional, Sequence

from .results import Commit, Stage
from .context import FhirContext

#: the FhirContext's methods that are calls of the engine (each is a coroutine here): its public
#: methods, but `close`, which has its own forms below
CALLS = tuple(name for name, value in vars(FhirContext).items()
              if inspect.isfunction(value) and not name.startswith("_") and name != "close")


class AsyncFhirContext:
    """`FhirContext` for asyncio: the same methods, each awaited. See `FhirContext` for the arguments.

    `sync` is the FhirContext underneath, for what needs no waiting (`Project`, a `Table`'s methods).
    """

    def __init__(self, fhir_version: str = "4.0.1", *, packages: Sequence[str] = (),
                 command: Optional[Sequence[str]] = None, start: bool = True, timeout: Optional[float] = None,
                 workers: int = 1):
        self.sync = FhirContext(fhir_version, packages=packages, command=command, start=start, timeout=timeout,
                                workers=workers)

    @classmethod
    def r4(cls, **options: Any) -> "AsyncFhirContext":
        """FHIR R4 (4.0.1), as `AsyncFhirContext()` is."""
        return cls("4.0.1", **options)

    @classmethod
    def r5(cls, **options: Any) -> "AsyncFhirContext":
        """FHIR R5 (5.0.0)."""
        return cls("5.0.0", **options)

    @classmethod
    def r6(cls, **options: Any) -> "AsyncFhirContext":
        """FHIR R6, its fourth ballot (6.0.0-ballot4)."""
        return cls("6.0.0-ballot4", **options)

    def __repr__(self) -> str:
        return "Async" + repr(self.sync)

    async def commit(self, stage: Stage, reason: Optional[str] = None, *, agent: Optional[str] = None,
                     remote: bool = False) -> Commit:
        """A stage's commit (`stage.commit(reason)`), awaited."""
        return await asyncio.to_thread(stage.commit, reason, agent=agent, remote=remote)

    async def aclose(self) -> None:
        """Stop the engine's processes."""
        await asyncio.to_thread(self.sync.close)

    def close(self) -> None:
        self.sync.close()

    async def __aenter__(self) -> "AsyncFhirContext":
        return self

    async def __aexit__(self, *exc: Any) -> None:
        await self.aclose()


def _coroutine(name: str):
    method = getattr(FhirContext, name)

    @functools.wraps(method)
    async def call(self: AsyncFhirContext, *args: Any, **kwargs: Any) -> Any:
        return await asyncio.to_thread(getattr(self.sync, name), *args, **kwargs)
    return call


for _name in CALLS:
    setattr(AsyncFhirContext, _name, _coroutine(_name))
