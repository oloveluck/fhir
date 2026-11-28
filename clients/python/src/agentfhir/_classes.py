"""pydantic classes made from a FHIR definition (`FhirContext.model`).

The engine reads a resource type's or a profile's definition and answers its structure
(`FhirContext.structure`): the resource, the backbone elements inside it and the datatypes its
elements are of, each with its fields. This module makes a pydantic class of each: a field for
each element under its JSON key, a list where the element repeats, required where the
definition requires it, a `Literal` where a required binding allows a few codes, the value the
definition assigns as the field's default.

Needs pydantic 2; imported only when a model is asked for.
"""
import copy
import json
import keyword
from typing import Annotated, Any, Callable, ClassVar, Dict, ForwardRef, List, Literal, Optional, Tuple, Union

from pydantic import BaseModel, BeforeValidator, ConfigDict, Field, GetCoreSchemaHandler, create_model, model_validator
from pydantic_core import core_schema

__all__ = ["FhirModel", "classes_of"]

#: how a FHIR primitive is written in JSON (any not named here: a string)
PRIMITIVES: Dict[str, Any] = {
    "boolean": bool,
    "integer": int, "positiveInt": int, "unsignedInt": int,
    "decimal": Union[int, float],            # 120 and 120.0 are different statements of precision: kept as given
}


class FhirModel(BaseModel):
    """What every class made from a FHIR definition is.

    An element the class does not name is kept as it was given (`extra="allow"`): a class made
    with `compact=True` names only what matters, and a primitive's extensions (`_birthDate`) have
    no field. Written out, an object is FHIR JSON: elements by their FHIR names, none that are unset.
    """

    model_config = ConfigDict(extra="allow", populate_by_name=True, protected_namespaces=())

    #: the FHIR type the class's objects are of ("Patient", "HumanName", "BackboneElement")
    fhir_type: ClassVar[str] = ""
    #: the canonical of the definition a root class was made from
    fhir_definition: ClassVar[Optional[str]] = None
    #: the profile a root class holds its objects to, when the definition is a profile
    fhir_profile: ClassVar[Optional[str]] = None
    #: the required primitive elements, by their FHIR names (each may be given by `_name` alone)
    fhir_required_primitives: ClassVar[Tuple[str, ...]] = ()
    #: the elements the definition assigns a value inside: (FHIR name, field name, the value)
    fhir_assigned: ClassVar[Tuple[Any, ...]] = ()
    #: on a root class: every class made with it, by name (`Patient.fhir_classes["HumanName"]`)
    fhir_classes: ClassVar[Dict[str, type]] = {}
    #: the classes of the entries a definition names in a list, by element and slice:
    #: `BloodPressure.fhir_slices["component"]["systolic"]`. An object of one starts with what
    #: the slice assigns, and goes in the list as any entry does.
    fhir_slices: ClassVar[Dict[str, Dict[str, type]]] = {}

    def model_dump(self, **options: Any) -> Dict[str, Any]:
        """As pydantic's, with FHIR's names and without unset elements unless asked otherwise."""
        options.setdefault("by_alias", True)
        options.setdefault("exclude_none", True)
        return super().model_dump(**options)

    def model_dump_json(self, **options: Any) -> str:
        """As pydantic's, with FHIR's names and without unset elements unless asked otherwise."""
        options.setdefault("by_alias", True)
        options.setdefault("exclude_none", True)
        return super().model_dump_json(**options)


class _Absent:
    """Stands for a required primitive given only by its extensions (`_status` and no `status`)."""

    def __repr__(self) -> str:
        return "<only extensions>"


_ABSENT = _Absent()


class _OrOnlyExtensions:
    """On a required primitive: FHIR counts the element as there when its `_name` sibling is
    (a value that is absent for a stated reason). Such a field reads as None; the schema is the
    primitive's own."""

    def __get_pydantic_core_schema__(self, source: Any, handler: GetCoreSchemaHandler) -> core_schema.CoreSchema:
        inner = handler(source)
        return core_schema.no_info_wrap_validator_function(
            lambda value, validate: None if value is _ABSENT else validate(value), inner,
            serialization=core_schema.plain_serializer_function_ser_schema(lambda value: value, when_used="unless-none"))

    def __get_pydantic_json_schema__(self, schema: core_schema.CoreSchema, handler: Any) -> Dict[str, Any]:
        return handler(schema["schema"])


_OR_ONLY_EXTENSIONS = _OrOnlyExtensions()


def _field_name(key: str) -> str:
    """A field's Python name: the JSON key, with `_` after it where the key is a Python keyword
    (`class`, `for`, `global`) or a name pydantic's own classes use (`copy`, `json`)."""
    if keyword.iskeyword(key) or hasattr(BaseModel, key) or key.startswith("model_"):
        return key + "_"
    return key


def _said(value: Any) -> str:
    """A value a definition assigns, as briefly as it can be said: a coding as system#code."""
    if isinstance(value, dict):
        codings = value.get("coding") if isinstance(value.get("coding"), list) else ([value] if "code" in value and "system" in value else None)
        if codings and all(isinstance(c, dict) and "code" in c for c in codings) and set(value) <= {"coding", "system", "code", "display"}:
            return " + ".join("%s#%s" % (c.get("system", ""), c["code"]) for c in codings)
    return json.dumps(value, separators=(",", ":")) if not isinstance(value, str) else value


def _slice(found: Dict[str, Any]) -> str:
    """A slice in words: its name, how many, what its entries hold."""
    held = ["%s = %s" % (h["path"], _said(h["value"])) if "value" in h else "%s required" % h["path"] for h in found.get("holds", [])]
    if found.get("profile"):
        held.insert(0, "an extension %s" % found["profile"])
    return "%s (%s..%s%s)" % (found["name"], found["min"], found["max"], ": " + "; ".join(held) if held else "")


def _described(field: Dict[str, Any]) -> str:
    """What a field's description says: the definition's own words, then what a class cannot
    say as a type — what a reference may point to, the value set a coded value comes from, the slices."""
    parts = [field.get("short") or ""]
    if field.get("targets"):
        parts.append("A reference to %s." % " or ".join(field["targets"]))
    binding = field.get("binding")
    if binding:
        codings = binding.get("codings")
        if codings:
            listed = ", ".join("%s#%s" % (c.get("system", ""), c["code"]) + (" (%s)" % c["display"] if c.get("display") else "")
                               for c in codings)
            parts.append("Codes (%s): %s." % (binding.get("strength"), listed))
        else:
            parts.append("Value set (%s): %s." % (binding.get("strength"), binding.get("valueSet")))
    if field.get("slices"):
        parts.append("Entries the definition names: %s." % ", ".join(_slice(s) for s in field["slices"]))
    if field.get("choice") and field.get("choiceMin") and not field["min"]:
        parts.append("One of the %s elements is required." % field["choice"])
    return " ".join(p.strip() if p.strip().endswith((".", "?", "!")) else p.strip() + "." for p in parts if p and p.strip())


def _laid_under(assigned: Any, given: Any) -> Any:
    """What was given, with what the definition assigns there filled in where it says nothing:
    a key it lacks, an entry of a list that none of its entries holds (those come first)."""
    if isinstance(assigned, dict) and isinstance(given, dict):
        laid = dict(given)
        for key, value in assigned.items():
            laid[key] = _laid_under(value, given[key]) if key in given else copy.deepcopy(value)
        return laid
    if isinstance(assigned, list) and isinstance(given, list):
        missing = [copy.deepcopy(a) for a in assigned if not any(_holds(g, a) for g in given)]
        return missing + list(given)
    return given


def _holds(given: Any, assigned: Any) -> bool:
    """Does a value hold everything a pattern says (and whatever else)?"""
    if isinstance(assigned, dict):
        return isinstance(given, dict) and all(key in given and _holds(given[key], value) for key, value in assigned.items())
    if isinstance(assigned, list):
        return isinstance(given, list) and all(any(_holds(g, a) for g in given) for a in assigned)
    return given == assigned


def _before(cls: Any, data: Any) -> Any:
    """Before a class reads a dict: a required primitive that is there only as `_name` is marked,
    and an element the definition assigns a value inside holds that value under what was given."""
    if isinstance(data, dict):
        absent = [name for name in cls.fhir_required_primitives if name not in data and "_" + name in data]
        if absent:
            data = dict(data, **{name: _ABSENT for name in absent})
        for key, name, assigned in cls.fhir_assigned:
            at = key if key in data else name if name in data else None
            if at is not None and isinstance(data[at], dict):
                laid = _laid_under(assigned, data[at])
                if laid != data[at]:
                    data = dict(data, **{at: laid})
    return data


def _assigned(field: Dict[str, Any]) -> Any:
    """The value a definition assigns the field (fixed or pattern), or None."""
    return field["fixed"] if "fixed" in field else field.get("pattern")


def _many(field: Dict[str, Any]) -> bool:
    return field.get("many", field["max"] not in ("0", "1"))


class _Plan:
    """What is worked out over a whole structure before any class is made: which classes can be
    made from nothing (the definition assigns every element it requires), so that an element of
    such a class, when required, need not be said either."""

    def __init__(self, structure: Dict[str, Any], classes: Dict[str, type]):
        self.shapes = structure["shapes"]
        self.classes = classes
        self._determined: Dict[str, bool] = {}

    def determined(self, name: str) -> bool:
        """Is a value of the class settled by the definition alone: it requires something, and
        everything it requires has a default?"""
        if name not in self._determined:
            self._determined[name] = False          # a class that holds itself is not settled by itself
            required = [f for f in self.shapes[name]["elements"] if f["min"] >= 1]
            self._determined[name] = bool(required) and all(self.default(f) is not None for f in required)
        return self._determined[name]

    def default(self, field: Dict[str, Any]) -> Optional[Callable[[], Any]]:
        """What a required field starts as when it is not said, as a function that makes it, or
        None when the definition does not settle it: the value it assigns; an object of a class
        that is settled; for a list, an entry of each slice it requires when those are settled,
        else one entry of a settled class."""
        if field["min"] < 1:
            return None
        assigned, many, shape = _assigned(field), _many(field), field["type"].get("shape")
        if assigned is not None:
            value = [assigned] if many else assigned
            return lambda: copy.deepcopy(value)
        if shape is None:
            return None
        classes = self.classes
        if not many:
            return (lambda: classes[shape]()) if self.determined(shape) else None
        demanded = [s for s in field.get("slices", []) if s["min"] >= 1]
        if demanded:
            if all(s.get("shape") and self.determined(s["shape"]) for s in demanded) and sum(s["min"] for s in demanded) >= field["min"]:
                names = [s["shape"] for s in demanded for _ in range(s["min"])]
                return lambda: [classes[name]() for name in names]
            return None
        return (lambda: [classes[shape]()]) if field["min"] == 1 and self.determined(shape) else None


def _annotation(field: Dict[str, Any], classes: Dict[str, type]) -> Any:
    """One value of the field, as a type."""
    kind = field["type"]
    if "shape" in kind:
        name = kind["shape"]

        def as_given(value: Any) -> Any:
            # an object of another class made from FHIR (a slice's class; the same datatype made
            # with another model) is read as what it says, by this field's own class
            if isinstance(value, FhirModel) and not isinstance(value, classes[name]):
                return value.model_dump()
            return value
        return Annotated[ForwardRef(name), BeforeValidator(as_given)]
    if "any" in kind:
        return Dict[str, Any]
    assigned = _assigned(field)
    if isinstance(assigned, (str, bool, int)):       # the one value the definition allows (a primitive's pattern is its value)
        return Literal[assigned]
    if field.get("codes"):
        return Literal[tuple(field["codes"])]
    return PRIMITIVES.get(kind["primitive"], str)


def _definition(field: Dict[str, Any], plan: _Plan) -> Tuple[Any, Any]:
    """A field as pydantic's `create_model` takes it: (annotation, Field(...))."""
    one = _annotation(field, plan.classes)
    many = _many(field)
    required = field["min"] >= 1
    if required and not many and "primitive" in field["type"]:
        one = Annotated[one, _OR_ONLY_EXTENSIONS]
    whole = List[one] if many else one
    options: Dict[str, Any] = {"description": _described(field) or None}
    name = field["name"]
    if _field_name(name) != name:
        options["alias"] = name
    default = plan.default(field)
    if default is not None:
        # what the definition settles need not be said again: the field starts as that value
        return whole, Field(default_factory=default, validate_default=True, **options)
    if required:
        return whole, Field(..., **options)
    return Optional[whole], Field(None, **options)


def _choice(stem: str, members: List[str]) -> property:
    """A choice element read by its own name (`observation.value`): whichever member is there."""
    names = [_field_name(member) for member in members]

    def chosen(self: Any) -> Any:
        for name in names:
            value = getattr(self, name, None)
            if value is not None:
                return value
        for key, value in (self.model_extra or {}).items():      # a member the class does not name
            if key.startswith(stem) and key[len(stem):len(stem) + 1].isupper():
                return value
        return None
    chosen.__doc__ = "The %s[x] element: whichever of %s is there, else None." % (stem, ", ".join(members))
    return property(chosen)


def classes_of(structure: Dict[str, Any], *, check: Optional[Callable[[Any], Any]] = None, extra: str = "allow",
               module: str = "agentfhir.pydantic") -> Dict[str, type]:
    """The classes of a structure, by name; `structure["root"]` names the one asked for.

    `check`, when given, is run on each object of the root class after pydantic has read it
    (the engine's validation). `extra` is pydantic's: "allow" keeps an element the class does
    not name, "forbid" refuses it, "ignore" drops it.
    """
    classes: Dict[str, type] = {}
    plan = _Plan(structure, classes)
    root = structure["root"]
    for name, shape in structure["shapes"].items():
        fields: Dict[str, Any] = {}
        if shape["kind"] == "resource" and name == root:
            fields["resourceType"] = (Literal[shape["type"]], Field(shape["type"], description="The resource's type."))
        for field in shape["elements"]:
            fields[_field_name(field["name"])] = _definition(field, plan)
        required = tuple(f["name"] for f in shape["elements"] if f["min"] >= 1 and "primitive" in f["type"] and not _many(f))
        assigned = tuple((f["name"], _field_name(f["name"]), _assigned(f)) for f in shape["elements"]
                         if isinstance(_assigned(f), dict) and not _many(f))
        attributes: Dict[str, Any] = {"fhir_required_primitives": required, "fhir_assigned": assigned}
        if required or assigned:
            attributes["_before_reading"] = model_validator(mode="before")(classmethod(_before))
        if name == root and check is not None:
            attributes["_held_to_fhir"] = model_validator(mode="after")(lambda self, check=check: check(self))
        choices: Dict[str, List[str]] = {}
        for field in shape["elements"]:
            if field.get("choice"):
                choices.setdefault(field["choice"][:-3], []).append(field["name"])
        for stem, members in choices.items():
            if stem not in fields and _field_name(stem) == stem:
                attributes[stem] = _choice(stem, members)
        base = type(name + "Base", (FhirModel,), {
            "__module__": module,
            "__annotations__": {"fhir_required_primitives": ClassVar[Tuple[str, ...]], "fhir_assigned": ClassVar[Tuple[Any, ...]]},
            "model_config": ConfigDict(extra=extra), **attributes})
        made = create_model(name, __base__=base, __module__=module, __doc__=shape.get("doc") or None, **fields)
        made.fhir_type = shape["type"]
        classes[name] = made
    for made in classes.values():
        made.model_rebuild(_types_namespace=dict(classes))
    for name, shape in structure["shapes"].items():
        classes[name].fhir_slices = {
            field["name"]: {found["name"]: classes[found["shape"]] for found in field["slices"] if found.get("shape") in classes}
            for field in shape["elements"] if any(found.get("shape") in classes for found in field.get("slices", []))}
    return classes
