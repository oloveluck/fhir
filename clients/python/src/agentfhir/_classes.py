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

from pydantic import BaseModel, ConfigDict, Field, GetCoreSchemaHandler, create_model, model_validator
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
    #: on a root class: every class made with it, by name (`Patient.fhir_classes["HumanName"]`)
    fhir_classes: ClassVar[Dict[str, type]] = {}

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


def _extension_only(cls: Any, data: Any) -> Any:
    """Before a class reads a dict: a required primitive that is there only as `_name` is marked."""
    if isinstance(data, dict):
        absent = [name for name in cls.fhir_required_primitives if name not in data and "_" + name in data]
        if absent:
            data = dict(data, **{name: _ABSENT for name in absent})
    return data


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


def _annotation(field: Dict[str, Any]) -> Any:
    """One value of the field, as a type."""
    kind = field["type"]
    if "shape" in kind:
        return ForwardRef(kind["shape"])
    if "any" in kind:
        return Dict[str, Any]
    assigned = field["fixed"] if "fixed" in field else field.get("pattern")
    if isinstance(assigned, (str, bool, int)):       # the one value the definition allows (a primitive's pattern is its value)
        return Literal[assigned]
    if field.get("codes"):
        return Literal[tuple(field["codes"])]
    return PRIMITIVES.get(kind["primitive"], str)


def _definition(field: Dict[str, Any]) -> Tuple[Any, Any]:
    """A field as pydantic's `create_model` takes it: (annotation, Field(...))."""
    one = _annotation(field)
    many = field.get("many", field["max"] not in ("0", "1"))
    required = field["min"] >= 1
    if required and not many and "primitive" in field["type"]:
        one = Annotated[one, _OR_ONLY_EXTENSIONS]
    whole = List[one] if many else one
    assigned = field["fixed"] if "fixed" in field else field.get("pattern")
    options: Dict[str, Any] = {"description": _described(field) or None}
    name = field["name"]
    if _field_name(name) != name:
        options["alias"] = name
    if required and assigned is not None:
        # what the definition assigns need not be said again: the field starts as that value
        value = [assigned] if many else assigned
        return whole, Field(default_factory=lambda value=value: copy.deepcopy(value), validate_default=True, **options)
    if required:
        return whole, Field(..., **options)
    return Optional[whole], Field(None, **options)


def classes_of(structure: Dict[str, Any], *, check: Optional[Callable[[Any], Any]] = None, extra: str = "allow",
               module: str = "agentfhir.pydantic") -> Dict[str, type]:
    """The classes of a structure, by name; `structure["root"]` names the one asked for.

    `check`, when given, is run on each object of the root class after pydantic has read it
    (the engine's validation). `extra` is pydantic's: "allow" keeps an element the class does
    not name, "forbid" refuses it, "ignore" drops it.
    """
    classes: Dict[str, type] = {}
    root = structure["root"]
    for name, shape in structure["shapes"].items():
        fields: Dict[str, Any] = {}
        if shape["kind"] == "resource" and name == root:
            fields["resourceType"] = (Literal[shape["type"]], Field(shape["type"], description="The resource's type."))
        for field in shape["elements"]:
            fields[_field_name(field["name"])] = _definition(field)
        required = tuple(f["name"] for f in shape["elements"]
                         if f["min"] >= 1 and "primitive" in f["type"] and not f.get("many", f["max"] not in ("0", "1")))
        attributes: Dict[str, Any] = {"fhir_required_primitives": required}
        if required:
            attributes["_extension_only"] = model_validator(mode="before")(classmethod(_extension_only))
        if name == root and check is not None:
            attributes["_held_to_fhir"] = model_validator(mode="after")(lambda self, check=check: check(self))
        base = type(name + "Base", (FhirModel,), {
            "__module__": module, "__annotations__": {"fhir_required_primitives": ClassVar[Tuple[str, ...]]},
            "model_config": ConfigDict(extra=extra), **attributes})
        made = create_model(name, __base__=base, __module__=module, __doc__=shape.get("doc") or None, **fields)
        made.fhir_type = shape["type"]
        classes[name] = made
    for made in classes.values():
        made.model_rebuild(_types_namespace=dict(classes))
    return classes
