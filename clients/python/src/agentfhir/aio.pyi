"""`AsyncFhirContext`'s methods and their types. GENERATED: do not edit.

Written by clients/python/generate.py from context.py (each call of FhirContext, as a coroutine)
and aio.py (what the class defines itself).
"""
import atexit
import datetime
import decimal
import threading
import json
import os
import re
import urllib.parse
from typing import Any, Dict, List, Mapping, Optional, Sequence, Union
from ._functions import Functions
from ._server import Server
from .errors import Diagnostic, FhirSourceError, FhirUsageError, warn
from .models import typed
from .results import CodeCheck, Commit, Compiled, Concept, Match, Outcome, Stage, Table, _listed, _params
import asyncio
import functools
import inspect
from typing import Any, Optional, Sequence
from .results import Commit, Stage
from .context import FhirContext
from typing import Tuple
from .context import Data, DataLike, FhirContext, Project, ProjectLike, Resource, SHARED_FROM

CALLS: Tuple[str, ...]


class AsyncFhirContext:
    sync: FhirContext

    def __init__(self, fhir_version: str = "4.0.1", *, packages: Sequence[str] = (),
                 command: Optional[Sequence[str]] = None, start: bool = True, timeout: Optional[float] = None,
                 workers: int = 1): ...

    @classmethod
    def r4(cls, **options: Any) -> "AsyncFhirContext":
        """FHIR R4 (4.0.1), as `AsyncFhirContext()` is."""
        ...

    @classmethod
    def r5(cls, **options: Any) -> "AsyncFhirContext":
        """FHIR R5 (5.0.0)."""
        ...

    @classmethod
    def r6(cls, **options: Any) -> "AsyncFhirContext":
        """FHIR R6, its fourth ballot (6.0.0-ballot4)."""
        ...

    def __repr__(self) -> str: ...

    async def commit(self, stage: Stage, reason: Optional[str] = None, *, agent: Optional[str] = None,
                     remote: bool = False) -> Commit:
        """A stage's commit (`stage.commit(reason)`), awaited."""
        ...

    async def aclose(self) -> None:
        """Stop the engine's processes."""
        ...

    def close(self) -> None: ...

    async def __aenter__(self) -> "AsyncFhirContext": ...

    async def __aexit__(self, *exc: Any) -> None: ...

    async def version(self) -> Dict[str, Any]:
        """The protocol, the FHIR version read, the packages in context, the functions."""
        ...

    async def guide(self, topic: Optional[str] = None) -> Union[str, List[str]]:
        """A guide to a language or to FHIR as text; without a topic, the topics."""
        ...

    async def structure(self, of: str, *, project: ProjectLike = None, compact: bool = False) -> Dict[str, Any]:
        """What a resource of a type or profile holds, as data.

        `of` is a resource type or datatype ("Patient"), a profile's canonical,
        or the id or name of a profile the project defines. The answer names
        its `root` and gives `shapes` by name (the resource, the backbone
        elements inside it, the datatypes its elements are of), each with its
        `elements`: JSON key, `min`, `max`, `type`, `short`, and where they
        apply the `codes` a required binding allows, the value the definition
        assigns (`fixed`, `pattern`), what a reference `targets`, the `slices`.
        `compact` keeps what the definition requires or marks must-support
        (where it marks nothing: what FHIR puts in a summary).
        """
        ...

    async def model(self, of: str, *, project: ProjectLike = None, compact: bool = False, validate: bool = True,
              extra: str = "allow") -> Any:
        """A pydantic class made from a resource type or a profile (needs pydantic 2).

            Patient = fhir.model("Patient")
            ann = Patient(id="ann", gender="female", name=[{"family": "Lee"}])
            ann.name[0].family                          # 'Lee'
            Patient.model_json_schema()                 # the definition as a JSON Schema

        A field for each element under its FHIR name (`class_` for `class`),
        a list where it repeats, required where the definition requires it, a
        `Literal` where a required binding allows a few codes, and the value a
        profile assigns to a required element as the field's default. Making
        or reading an object runs the engine's validation after pydantic's own
        (`validate=False`: pydantic's alone), against the profile when `of` is
        one; what is wrong is pydantic's `ValidationError`. `compact=True`
        names only the elements that matter (see `structure`): a smaller class
        and a far smaller schema, which is what a language model wants to be
        given. `extra` is pydantic's: "allow" keeps an element the class does
        not name, "forbid" refuses it. The class is made once and kept.
        """
        ...

    async def fhirpath(self, expression: str, resource: Optional[Resource] = None, *, model: Any = None) -> List[Any]:
        """A FHIRPath expression's values over one resource, or over none
        (`fhir.fhirpath("1 + 2.5")`: an expression that reads no resource).

        An element comes back as its FHIR JSON, a System value as a number,
        a boolean or a string (a date as FHIR writes it: "1980-02-28"). With
        `model` (a class of a model library) each value is an object of it:
        `fhir.fhirpath("name", patient, model=HumanName)`.
        """
        ...

    async def fhirpath_each(self, expression: str, resources: Any, *, model: Any = None) -> List[List[Any]]:
        """A FHIRPath expression's values over each of several resources, in one call.

        `resources` is a list of resources (or a Bundle). The answer has one
        list of values for each, in the order given: far quicker than a call
        for each resource. With `model`, each value is an object of it.
        """
        ...

    async def load(self, data: DataLike, *, project: ProjectLike = None) -> "Data":
        """Data given once and kept by the engine: use the answer as later calls' `data`.

        Resources (a list, one, a Bundle) are sent once and held in memory; a
        directory or file of FHIR JSON is read once; a store or a server is
        opened once. Without this each call sends, or reads, its data again.
        """
        ...

    async def validate(self, resource: Resource, profile: Optional[str] = None, *, project: ProjectLike = None) -> Outcome:
        """A resource held to its type, the profiles it claims and `profile`.

        `profile` is a canonical, or the id or name of a profile the project
        defines. The answer is an `Outcome`: `.ok`, `.errors`, `.messages()`,
        `.raise_for_errors()`.
        """
        ...

    async def validate_each(self, resources: Any, profile: Optional[str] = None, *, project: ProjectLike = None) -> List[Outcome]:
        """Each of several resources validated, in one call: an `Outcome` for each, in the order given."""
        ...

    async def decompile(self, resource: Resource, as_: Optional[str] = None, *, project: ProjectLike = None) -> str:
        """A resource written as source text.

        FSH for a profile, value set, code system or instance; the mapping
        language for a StructureMap; a view's text for a ViewDefinition; CQL for
        a Library that carries it. `as_` picks one: "fsh", "fml", "sof", "vcl"
        (a ValueSet's compose), "cql".
        """
        ...

    async def transform(self, map: str, source: Resource, *, project: ProjectLike = None, model: Any = None) -> Any:
        """A resource converted by a map written in the FHIR Mapping Language.

        With `model` (a class of a model library) the result is an object of it.
        """
        ...

    async def operation(self, operation: str, resource: Optional[Resource] = None, *, inputs: Optional[Dict[str, Any]] = None,
                  project: ProjectLike = None, data: DataLike = None, model: Any = None) -> Any:
        """Any FHIR operation the engine implements: "$expand", "$validate-code", "$lookup", …"""
        ...

    async def compile(self, project: ProjectLike, *, check: bool = True) -> Compiled:
        """What a project's files define, as FHIR resources.

        With `check` (the default) an error in any file raises FhirError, whose
        `diagnostics` say where; `check=False` answers the `Compiled` with its
        diagnostics instead.
        """
        ...

    async def check(self, project: ProjectLike) -> List[Diagnostic]:
        """Every problem in a project's files (errors and warnings); never raises for them."""
        ...

    async def elm(self, text: str, *, name: Optional[str] = None, project: ProjectLike = None, check: bool = True) -> Optional[Dict[str, Any]]:
        """A CQL library translated to ELM, as JSON: the form other CQL engines run.

        Includes are found among the project's .cql files, then among the
        libraries the engine carries (FHIRHelpers). With `check` a translation
        error raises FhirError; without, the answer is None when there are errors.
        """
        ...

    async def run(self, path: str, *, project: ProjectLike, data: DataLike = None, entry: Optional[str] = None,
            over: Optional[str] = None, parameters: Optional[Mapping[str, Any]] = None) -> Table:
        """One file of the project run over the data."""
        ...

    async def query(self, language: str, text: str, *, project: ProjectLike = None, data: DataLike = None,
              entry: Optional[str] = None, over: Optional[str] = None, parameters: Optional[Mapping[str, Any]] = None,
              strict: Optional[bool] = None) -> Table:
        """A text asked of the data: "fhirpath", "cql", "vcl", "search", "find", "view" or "sql"."""
        ...

    async def explain(self, path: str, subject: str, *, project: ProjectLike, data: DataLike = None, entry: Optional[str] = None,
                over: Optional[str] = None, parameters: Optional[Mapping[str, Any]] = None) -> Dict[str, Any]:
        """Why a file answered what it did for one subject, each step at its place in the source."""
        ...

    async def fsh(self, text: str, *, project: ProjectLike = None, canonical: Optional[str] = None, model: Any = None) -> List[Any]:
        """FHIR Shorthand compiled: the resources its entities define.

        The text may name what the project defines (an Instance of one of its
        profiles); the answer is what the TEXT defines, not the project's
        other files. An error (a rule that names no element, an example that
        breaks its profile) raises FhirError with the line it is at.
        """
        ...

    async def cql(self, text: str, data: DataLike, *, project: ProjectLike = None, entry: Optional[str] = None,
            parameters: Optional[Mapping[str, Any]] = None, over: Optional[str] = None) -> Table:
        """A CQL library run over the data: one row per patient, one column per define.

        `entry` answers one define alone; `over` one patient ("Patient/ann").
        `parameters` gives the library's parameters by name: a Python value
        (a number, a boolean, a `date` or `datetime`, a tuple of two for an
        Interval), or a CQL expression as text.

            fhir.cql(library, data, parameters={"Measurement Period": (date(2025, 1, 1), date(2025, 12, 31))})
        """
        ...

    async def view(self, text: str, data: DataLike, *, project: ProjectLike = None) -> Table:
        """A view's rows: SQL on FHIR source text (`SELECT id, birthDate FROM Patient`), or a ViewDefinition as JSON text."""
        ...

    async def sql(self, statement: str, *, project: ProjectLike = None, data: DataLike) -> Table:
        """A SQL statement over the project's views (each view file is a table of its name).

        Over a store the statement also reads what the store keeps itself: a
        table per resource type, `history`, and `trail` (who wrote which
        version, when and why).
        """
        ...

    async def search(self, query: str, data: DataLike, *, strict: Optional[bool] = None) -> Table:
        """A FHIR search (`Observation?code=4548-4&date=ge2025`) over the data."""
        ...

    async def expand(self, value_set: str, *, project: ProjectLike = None) -> List[Dict[str, Any]]:
        """A value set's codes, each {system, code, display}.

        `value_set` is a canonical url, or a VCL expression such as
        `(http://loinc.org)(4548-4;17856-6)`.
        """
        ...

    async def validate_code(self, value_set: str, code: Union[str, Dict[str, Any]], system: Optional[str] = None, *,
                      display: Optional[str] = None, version: Optional[str] = None, project: ProjectLike = None) -> CodeCheck:
        """Whether a value set holds a code (FHIR's ValueSet/$validate-code).

        `value_set` is a canonical url (with `|version` if need be), or a VCL
        expression. `code` is a code (with its `system`), a Coding, or a
        CodeableConcept (held when any of its codings is). With `display`, the
        display is checked too. The answer is a `CodeCheck`, true when the code
        is held: `if fhir.validate_code(vs, "female", gender_system): ...`.
        A value set nothing in context defines raises FhirError.
        """
        ...

    async def lookup(self, system: str, code: str, *, version: Optional[str] = None, project: ProjectLike = None) -> Concept:
        """A code looked up in its code system (FHIR's $lookup): its display, definition,
        designations and properties, as a `Concept`. A code system that is not in context, or
        a code it lacks, raises FhirError."""
        ...

    async def subsumes(self, system: str, code_a: str, code_b: str, *, version: Optional[str] = None,
                 project: ProjectLike = None) -> str:
        """How code A relates to code B in their code system's hierarchy (FHIR's $subsumes):
        "equivalent", "subsumes" (A is broader), "subsumed-by" (A is narrower) or "not-subsumed"."""
        ...

    async def translate(self, code: Union[str, Dict[str, Any]], system: Optional[str] = None, *, concept_map: Optional[str] = None,
                  target: Optional[str] = None, project: ProjectLike = None) -> List[Match]:
        """The codes a code maps to (FHIR's ConceptMap/$translate), each a `Match`.

        `concept_map` is the ConceptMap's canonical; `target` the code system to
        map into (FHIR's `targetSystem`). `code` is a code with its `system`, or
        a Coding. No match is an empty list.
        """
        ...

    async def stage(self, resources: Any = None, *, data: Union[str, "os.PathLike[str]"], fsh: Optional[str] = None,
              project: ProjectLike = None, keep: bool = True) -> Stage:
        """A write prepared and not yet made.

        `resources` (a list, one resource, a Bundle) or `fsh` (FSH Instances as
        text; `Instance: Type/id` with rules alone changes that stored resource)
        are validated in the project's context and compared with what `data`
        holds: a SQLite FHIR store (made when the file is not there), a
        directory of FHIR JSON, or a FHIR server's base url. The answer is a
        `Stage`: `.changes`, `.errors`, `.ok`, and `.commit(reason)`, which
        writes it (to a server only with `remote=True`). `keep=False` only checks.
        """
        ...

    async def write(self, resources: Any = None, *, data: Union[str, "os.PathLike[str]"], fsh: Optional[str] = None,
              reason: Optional[str] = None, agent: Optional[str] = None, project: ProjectLike = None,
              remote: bool = False) -> Commit:
        """Resources written to the data: staged, and committed when nothing is wrong.

        An error in any of them (a code its value set lacks, a rule of a
        profile broken) raises FhirError and nothing is written. The answer is
        a `Commit`: the versions written and the Provenance that records who,
        why and from what (empty when the data already holds them as given).
        `data` may be a FHIR server's base url when `remote=True` says this
        call may write to it: each resource is then sent as a request of its
        own, and the server keeps its own history.
        """
        ...
