# agentfhir

A FHIR implementation designed for agents. [FHIR](https://hl7.org/fhir/) is the standard for
health data, and it comes with small languages: one for what valid data looks like (FSH), one for
clinical logic (CQL), one for questions of a record (FHIRPath), one for converting data (the
mapping language), one for sets of codes (VCL), one for tables (SQL on FHIR). This package is all
of them, from Python and as an MCP server: compile, check, run and validate, with every problem
reported at its line, in words a model can act on.

It is not on the Python Package Index yet. A wheel is built by the repository's `wheels`
workflow (its artifacts), and it carries the engine itself, so nothing else has to be installed:

```sh
pip install agentfhir-0.1.0-py3-none-<your platform>.whl
```

A `FhirContext` is FHIR at one version (`FhirContext()` is R4, `FhirContext.r5()` R5,
`FhirContext.r6()` R6's fourth ballot). Calls go
to one process of the engine. It starts in the background when you make the context (making one
does not wait for it) and answers each call in well under a millisecond of overhead. While your
program does something else, it loads what your first calls will need, so that they do not wait
for it.

Three things in it are made for agents, each below: the engine's tools over a folder of FHIR
(`agentfhir mcp`, an MCP server the wheel carries, and `Workspace` for a loop of your own);
pydantic classes made from a resource type or a profile, whose JSON Schema is what a language
model is handed; and answers that are small, with a problem as one line at its place.

## A first example

```python
from agentfhir import FhirContext

fhir = FhirContext()

patient = {
    "resourceType": "Patient", "id": "ann", "gender": "female", "birthDate": "1980-02-28",
    "name": [{"family": "Lee", "given": ["Ann"]}],
}

print(fhir.fhirpath("name.given.first() + ' ' + name.family.first()", patient))
print(fhir.validate(patient).ok)
print(fhir.validate({"resourceType": "Patient", "gender": "florp"}).messages())
```

```text
['Ann Lee']
True
['Patient.gender: error: code `florp` not in required value set http://hl7.org/fhir/ValueSet/administrative-gender; it holds female, male, other, unknown']
```

## Tools for an agent

An agent works in a *workspace*: a folder of files in the FHIR languages, with its data (a SQLite
FHIR store unless you say otherwise). The engine gives it nine tools there, whatever the number
of languages: `write` and `check` (a file, with every problem at its line), `run` and `query`
(FHIRPath, CQL, FHIR search, views, SQL), `explain`, `describe`, `apply` (any FHIR operation),
and `stage` and `commit` — validated writes that record who changed what, and why.

For an MCP client (Claude Code, Claude Desktop, any other), the package is the server:

```sh
agentfhir mcp init clinic                                  # workspace.yaml, .mcp.json, CLAUDE.md
claude mcp add fhir -- agentfhir mcp --workspace clinic    # or let the client read clinic/.mcp.json
```

For a loop you write yourself, `Workspace` is the same server as plain values: the tools as the
dicts a model API takes, and a method that runs a call.

```python
import os, tempfile
from agentfhir import Workspace

clinic = Workspace.init(os.path.join(tempfile.mkdtemp(), "clinic"), agent="intake-assistant")
print([tool["name"] for tool in clinic.tools()])

wrong = clinic.call("stage", {"fsh": 'Instance: ann\nInstanceOf: Patient\n* gender = #femal\n'})
print(wrong.json()["errors"], "error:", wrong.json()["changes"][0]["errors"][0])

staged = clinic.call("stage", {"fsh": 'Instance: ann\nInstanceOf: Patient\n* gender = #female\n* name.family = "Lee"\n'})
written = clinic.call("commit", {"stage": staged.json()["stage"], "reason": "intake"}).json()
print(written["agent"], "wrote", written["written"][0]["version"])
print(clinic.call("query", {"language": "search", "text": "Patient?gender=female"}).json()["rows"])
clinic.close()
```

```text
['write', 'check', 'run', 'query', 'explain', 'describe', 'apply', 'stage', 'commit']
1 error: fsh:3: Patient.gender: code `femal` not in required value set http://hl7.org/fhir/ValueSet/administrative-gender (did you mean `female`?); it holds female, male, other, unknown
intake-assistant 0.1.0 via fhir-mcp wrote Patient/ann/_history/1
[{'resource': 'Patient/ann', 'name': 'Lee', 'gender': 'female'}]
```

What is wrong comes back as an answer, not an exception: a write that cannot be made says its
errors at their lines, and a call that fails (`is_error`) says why, which is what the model needs
in order to put it right. `clinic.instructions` is what the server says
of itself (a system prompt's worth), `clinic.tools("openai")` the function-calling shape other
APIs take, `Workspace(folder, tools=["query", "describe"])` an agent that only reads (every
tool's definition is sent with every request, so offer what the agent needs), and
`clinic.reads_only(name)` says which calls a loop may run without asking anyone.

With the Anthropic SDK the loop is this (`clinic.answers` runs every tool call of a response and
gives back the `tool_result` blocks for the one message that answers them):

```py
import anthropic
from agentfhir import Workspace

client = anthropic.Anthropic()

with Workspace("clinic", agent="intake-assistant") as clinic:
    messages = [{"role": "user", "content": "Which patients have no blood pressure reading this year?"}]
    while True:
        response = client.beta.messages.create(
            model="claude-opus-5-5",
            max_tokens=16000,
            system=clinic.instructions,
            tools=clinic.tools(),
            output_config={"effort": "medium"},          # raise it for harder questions
            betas=["server-side-fallback-2026-07-01"],   # a declined request is retried on a fallback model
            fallbacks="default",
            messages=messages,
        )
        messages.append({"role": "assistant", "content": response.content})
        if response.stop_reason != "tool_use":           # end_turn, or max_tokens, or a refusal
            break
        messages.append({"role": "user", "content": clinic.answers(response.content)})

    print(next((block.text for block in response.content if block.type == "text"), response.stop_reason))
```

The SDK's own MCP helpers (`anthropic[mcp]`) work too, with
`StdioServerParameters(command="agentfhir", args=["mcp", "--workspace", "clinic"])`. And when
what you want from a model is a resource rather than a conversation, give it a class:
`fhir.model(profile, compact=True)` ([below](#classes-made-from-a-type-or-a-profile)) is a
pydantic model whose JSON Schema is the profile, for structured output or a tool's input, and
whose objects the engine validates.

## Say what valid means, then hold data to it

A profile written in FSH is a project: a dict of file name to text. Give it to `validate` and
name the profile.

```python
profile = """
Profile: AdultPatient
Parent: Patient
* birthDate 1..1
"""

outcome = fhir.validate({"resourceType": "Patient", "gender": "female"}, "AdultPatient", project={"rules.fsh": profile})
print(outcome.ok)
print(outcome.messages())
```

```text
False
['Patient.birthDate: error: minimum required = 1, but found 0']
```

A mistake in the FSH itself is an exception that knows its line:

```python
from agentfhir import FhirError

try:
    fhir.fsh("Profile: P\nParent: Patient\n* nmae 1..1\n")
except FhirError as error:
    print(error.diagnostics[0])
```

```text
input.fsh:3:3: error: profile: P: `nmae` is not an element of Patient (did you mean `name`?)
```

## Tables from FHIR, as a DataFrame

A view is a `SELECT` whose columns are FHIRPath. `to_pandas()` needs pandas.

```python
observation = {
    "resourceType": "Observation", "id": "a1", "status": "final",
    "code": {"coding": [{"system": "http://loinc.org", "code": "4548-4"}]},
    "subject": {"reference": "Patient/ann"}, "effectiveDateTime": "2025-03-01",
    "valueQuantity": {"value": 9.4, "unit": "%", "system": "http://unitsofmeasure.org", "code": "%"},
}
data = [patient, observation]

frame = fhir.view("SELECT id, name.family.first() AS family, birthDate FROM Patient", data).to_pandas()
print(frame.to_string())
```

```text
    id family   birthDate
0  ann    Lee  1980-02-28
```

Several views are tables you can join in SQL:

```python
views = {
    "patients.sof": "CREATE VIEW patients WITH (status = 'active') AS "
                    "SELECT getResourceKey() AS id, name.family.first() AS family FROM Patient",
    "results.sof": "CREATE VIEW results WITH (status = 'active') AS "
                   "SELECT subject.getReferenceKey(Patient) AS patient, value.ofType(Quantity).value AS value FROM Observation",
}
table = fhir.sql("SELECT p.family, r.value FROM results r JOIN patients p ON p.id = r.patient", project=views, data=data)
print(table.columns, table.rows)
```

```text
['family', 'value'] [{'family': 'Lee', 'value': 9.4}]
```

`data` is resources as here, or the path of a directory of FHIR JSON, a JSON file, a SQLite FHIR
store, or the base url of a FHIR server.

## Clinical logic in CQL

```python
library = """
library A1c version '1.0'
using FHIR version '4.0.1'
include FHIRHelpers version '4.0.1'
context Patient
define "Latest": Last([Observation] O sort by (effective as dateTime))
define "Above 9": (Latest.value as Quantity) > 9 '%'
"""

print(fhir.cql(library, data).rows)
print(fhir.elm(library)["library"]["identifier"])
```

```text
[{'patient': 'ann', 'Latest': 'Observation/a1', 'Above 9': True}]
{'id': 'A1c', 'version': '1.0'}
```

`cql` answers one row per patient and one column per define; `elm` gives the library translated to ELM.
A library's parameters are given by name, as Python values — a number, a `date` or `datetime`, a
tuple of two for an Interval — or as CQL text; `over` asks for one patient:

```python
from datetime import date

measure = """
library Adults version '1.0'
using FHIR version '4.0.1'
parameter "Measurement Period" Interval<Date>
parameter "Adult From" Integer default 18
context Patient
define "Age": AgeInYearsAt(end of "Measurement Period")
define "Adult": "Age" >= "Adult From"
"""

year = (date(2025, 1, 1), date(2025, 12, 31))
print(fhir.cql(measure, data, parameters={"Measurement Period": year}).rows)
print(fhir.cql(measure, data, parameters={"Measurement Period": year, "Adult From": 65}, over="Patient/ann").rows)
```

```text
[{'patient': 'ann', 'Age': 45, 'Adult': True}]
[{'patient': 'ann', 'Age': 45, 'Adult': False}]
```

## The other languages

```python
print(fhir.expand("(http://hl7.org/fhir/administrative-gender)(female;male)"))

mapping = """
/// url = "http://example.org/StructureMap/copy"
/// name = "copy"
uses "http://hl7.org/fhir/StructureDefinition/Patient" as source
uses "http://hl7.org/fhir/StructureDefinition/Patient" as target
group main(source src : Patient, target tgt : Patient) {
  src.birthDate as b -> tgt.birthDate = b;
}
"""
print(fhir.transform(mapping, patient))
print(fhir.decompile(patient))
```

```text
[{'system': 'http://hl7.org/fhir/administrative-gender', 'code': 'female', 'display': 'Female'}, {'system': 'http://hl7.org/fhir/administrative-gender', 'code': 'male', 'display': 'Male'}]
{'birthDate': '1980-02-28', 'resourceType': 'Patient'}
Instance: ann
InstanceOf: Patient
Usage: #example
* birthDate = "1980-02-28"
* gender = #female
* name[0].family = "Lee"
* name[0].given[0] = "Ann"
```

`fhir.guide("cql")` (or `fsh`, `fhirpath`, `fml`, `vcl`, `sql-on-fhir`, `fhir`) prints a guide
to each language, written for an AI agent and useful to a person.

## Codes, value sets and maps

FHIR's terminology operations answer Python values. `validate_code` is true when the value set
holds the code; the value set is a canonical url or a VCL expression, and the code may be given
with its system, as a Coding or as a CodeableConcept.

```python
gender = "http://hl7.org/fhir/administrative-gender"
genders = "http://hl7.org/fhir/ValueSet/administrative-gender"

print(bool(fhir.validate_code(genders, "female", gender)))
print(fhir.validate_code(genders, "femme", gender))
print(bool(fhir.validate_code("(%s)(female;male)" % gender, "other", gender)))
print(fhir.lookup(gender, "female").display)
print(fhir.subsumes("http://terminology.hl7.org/CodeSystem/v3-ActCode", "AMB", "_ActEncounterCode"))
print(fhir.translate("female", gender, target="http://terminology.hl7.org/CodeSystem/v2-0001"))
```

```text
True
CodeCheck(http://hl7.org/fhir/administrative-gender|femme: not held; Unknown code 'femme' in the CodeSystem 'http://hl7.org/fhir/administrative-gender')
False
Female
subsumed-by
[Match(equal http://terminology.hl7.org/CodeSystem/v2-0001|F)]
```

`lookup` answers a `Concept` (display, definition, designations, properties); `subsumes` says how
code A relates to code B in their hierarchy; `translate` answers the codes a code maps to, by the
ConceptMap you name (`concept_map=`) or, given only the system to map into, by every map in
context between the two systems (each `Match` says which in `.source`). The code systems and
value sets are those of the FHIR packages in context and of your project (an FSH `ValueSet:` is
one): SNOMED CT and LOINC are not shipped, and asking for them is an error that says so.

## Write data, with a record of who and why

`write` puts resources into a store: a SQLite file, made the first time. Each resource is
validated first, and one error means nothing is written. What is written leaves a trail in the
store: who wrote which version, when and why.

```python
import os
import tempfile

from agentfhir import FhirError

store = os.path.join(tempfile.mkdtemp(), "clinic.db")
a1c = {
    "resourceType": "Observation", "id": "a1c-1", "status": "final",
    "code": {"coding": [{"system": "http://loinc.org", "code": "4548-4"}]},
    "subject": {"reference": "Patient/ann"}, "effectiveDateTime": "2025-03-01",
    "valueQuantity": {"value": 9.4, "unit": "%", "system": "http://unitsofmeasure.org", "code": "%"},
}

written = fhir.write([patient, a1c], data=store, reason="first load", agent="intake desk")
print(written.versions)

try:
    fhir.write(dict(a1c, id="a1c-2", status="finl"), data=store)
except FhirError as refused:
    print(refused)
```

```text
['Patient/ann/_history/1', 'Observation/a1c-1/_history/1']
Observation/a1c-2: Observation.status: code `finl` not in required value set http://hl7.org/fhir/ValueSet/observation-status (did you mean `final`?); it holds amended, cancelled, corrected, entered-in-error, final, preliminary, registered, unknown
```

`stage` is the first half alone: it says what would change and writes nothing until you
`commit`. A correction can be said as the FSH rules that change, laid over the stored resource.
The trail is a table SQL reads.

```python
change = fhir.stage(fsh="""
Instance: Observation/a1c-1
* status = #amended
* valueQuantity = 9.1 '%'
""", data=store)
print(change.changes)
print(change.commit("corrected against the lab's report").versions)

trail = fhir.sql("SELECT type, id, versionId, agent, reason FROM trail ORDER BY type, id, versionId", data=store)
for row in trail:
    print(row["type"], row["id"], row["versionId"], row["agent"], "-", row["reason"])
```

```text
[{'action': 'update', 'changed': ['status: "final" → "amended"', 'valueQuantity.value: 9.4 → 9.1'], 'resource': 'Observation/a1c-1'}]
['Observation/a1c-1/_history/2']
Observation a1c-1 1 intake desk - first load
Observation a1c-1 2 fhir-api - corrected against the lab's report
Patient ann 1 intake desk - first load
```

With a `project`, what is written is held to the project's profiles too: an FSH instance to the
profile it is `InstanceOf`, any resource to the profiles it claims.

`data` may also be a FHIR server's base url. A stage is then compared with what the server
holds, and nothing is sent until the commit says it may be: `stage.commit(reason, remote=True)`,
or `fhir.write(resources, data="https://fhir.example.org/r4", remote=True)`. Each resource is a
request of its own (a PUT when it has an id, else a POST), with the `Authorization` header the
environment variable `FHIR_AUTHORIZATION` gives; the server keeps its own history, and no
Provenance is written from here. Without `remote=True` the commit is refused and says so.

## With pydantic, and other model libraries

Values are FHIR JSON, and you can give objects instead. Anything that writes itself as JSON goes
in as it is: a pydantic model (so `fhir.resources`, and models of your own), a dataclass,
`fhirclient`'s models. `model=` gives an answer back as objects.

```python
from fhir.resources.R4B.humanname import HumanName
from fhir.resources.R4B.patient import Patient

ann = Patient(id="ann", gender="female", birthDate="1980-02-28", name=[{"family": "Lee", "given": ["Ann"]}])
print(fhir.fhirpath("name.given", ann))
print(fhir.validate(ann).ok)
print(fhir.fhirpath("name", ann, model=HumanName)[0].family)

made = fhir.fsh("""
Instance: bo
InstanceOf: Patient
* birthDate = "1990-01-01"
""", model=Patient)
print(type(made[0]).__name__, made[0].birthDate.year)
```

```text
['Ann']
True
Lee
Patient 1990
```

`fhirpath`, `fhirpath_each`, `transform`, `operation` and `fsh` take `model=`. A table's rows
become objects of a model whose fields are its columns, and a search's rows the resources
behind them:

```python
import datetime
from typing import Optional
from pydantic import BaseModel

class Born(BaseModel):
    id: str
    born: Optional[datetime.date] = None

print(fhir.view("SELECT id, birthDate AS born FROM Patient", [patient]).to_models(Born))
print(fhir.search("Patient?gender=female", [patient]).resources(model=Born)[0].id)
```

```text
[Born(id='ann', born=datetime.date(1980, 2, 28))]
ann
```

pydantic checks the shape a model declares. FHIR asks more: a code its value set holds, the
rules of the base specification, whatever a profile adds. `agentfhir.pydantic` runs the
toolkit's validation, and FHIRPath, where pydantic runs its own, and what is wrong is a pydantic
`ValidationError` whose `loc` is the element:

```python
from typing import Annotated
from fhir.resources.R4B.patient import Patient
from pydantic import ValidationError
from agentfhir.pydantic import Holds, Valid, checked, use

use(fhir)                                   # the FhirContext these ask

class Intake(BaseModel):
    patient: Annotated[Patient, Valid(), Holds("birthDate.exists()", "a birth date is required")]
    note: str = ""

for given in ({"resourceType": "Patient", "gender": "florp", "birthDate": "1980-02-28"},
              {"resourceType": "Patient", "gender": "female"}):
    try:
        Intake(patient=given)
    except ValidationError as e:
        print([(error["loc"], error["type"]) for error in e.errors()])

# a class every object of which is held to a profile: here one written in FHIR Shorthand
Adult = checked(Patient, "Adult", project={"adult.fsh": "Profile: Adult\nParent: Patient\n* birthDate 1..1\n* name 1..*\n"})
try:
    Adult(id="cy", gender="female")
except ValidationError as e:
    print(sorted((error["loc"], error["msg"]) for error in e.errors()))
print(Adult(id="cy", birthDate="1990-01-01", name=[{"family": "Ito"}]).name[0].family)
```

```text
[(('patient', 'gender'), 'fhir_code_invalid')]
[(('patient',), 'fhir_invariant')]
[(('birthDate',), 'minimum required = 1, but found 0'), (('name',), 'minimum required = 1, but found 0')]
Ito
```

`Valid(profile)` and `checked(Model, profile)` take a canonical too, with the guide's package in
context (`FhirContext(packages=[...])`). Each check is one call of the engine, so in a loop over
thousands of objects use `validate_each`. An error's `loc` is where it is in the resource, inside a
datatype too (`Patient.name[0].given[1]` is `("name", 0, "given", 1)`).
`agentfhir.plain(obj)` and `agentfhir.typed(Model, resource)` are the two conversions.

### Classes made from a type or a profile

Where you have no class, the engine makes one from the definition itself: a resource type, a
profile of an implementation guide in context, or a profile you wrote. A field for each element
under its FHIR name, a list where it repeats, required where the definition requires it, a
`Literal` where a required binding allows a few codes — and what a profile assigns is already
there, so it need not be said:

```python
import json

rule = """
Profile: BloodPressure
Parent: Observation
* status = #final
* code = http://loinc.org#85354-9
* subject 1..1 MS
* subject only Reference(Patient)
* effective[x] 1..1 MS
* effective[x] only dateTime
* component 2..* MS
* component ^slicing.discriminator.type = #pattern
* component ^slicing.discriminator.path = "code"
* component ^slicing.rules = #open
* component contains systolic 1..1 MS and diastolic 1..1 MS
* component[systolic].code = http://loinc.org#8480-6
* component[systolic].valueQuantity 1..1 MS
* component[diastolic].code = http://loinc.org#8462-4
* component[diastolic].valueQuantity 1..1 MS
"""
BloodPressure = fhir.model("BloodPressure", project={"bp.fsh": rule}, compact=True)

def reading(code, value):
    return {"code": {"coding": [{"system": "http://loinc.org", "code": code}]},
            "valueQuantity": {"value": value, "unit": "mmHg", "system": "http://unitsofmeasure.org", "code": "mm[Hg]"}}

taken = BloodPressure(subject={"reference": "Patient/ann"}, effectiveDateTime="2026-01-05",
                      component=[reading("8480-6", 120), reading("8462-4", 80)])
print(taken.status, taken.code.coding[0].code, taken.component[0].valueQuantity.value)

try:                                        # two systolic readings: the profile's slices say no
    BloodPressure(subject={"reference": "Patient/ann"}, effectiveDateTime="2026-01-05",
                  component=[reading("8480-6", 120), reading("8480-6", 121)])
except ValidationError as e:
    print([(error["loc"], error["msg"]) for error in e.errors()])

# each entry the profile names has a class of its own, which starts with what the entry must hold
Systolic, Diastolic = (BloodPressure.fhir_slices["component"][name] for name in ("systolic", "diastolic"))
mmhg = {"unit": "mmHg", "system": "http://unitsofmeasure.org", "code": "mm[Hg]"}
same = BloodPressure(subject={"reference": "Patient/ann"}, effectiveDateTime="2026-01-05",
                     component=[Systolic(valueQuantity={"value": 120, **mmhg}), Diastolic(valueQuantity={"value": 80, **mmhg})])
print(list(Systolic.model_fields), same.model_dump() == taken.model_dump(), same.component[1].value.value, same.effective)

schema = BloodPressure.model_json_schema()
print(schema["required"], schema["properties"]["status"]["const"])
print(schema["properties"]["component"]["description"])
print(len(json.dumps(schema)) // 1000, "KB;", len(json.dumps(fhir.model("BloodPressure", project={"bp.fsh": rule}).model_json_schema())) // 1000, "KB with every element;",
      len(json.dumps(Systolic.model_json_schema())) // 1000, "KB for one systolic entry")
```

```text
final 85354-9 120
[(('component',), "slice 'systolic' allows 1, found 2"), (('component',), "slice 'diastolic' requires 1, found 0")]
['code', 'valueQuantity'] True 80 2026-01-05
['subject', 'effectiveDateTime', 'component'] final
Component results. Entries the definition names: systolic (1..1: code = http://loinc.org#8480-6; valueQuantity required), diastolic (1..1: code = http://loinc.org#8462-4; valueQuantity required).
8 KB; 80 KB with every element; 2 KB for one systolic entry
```

Making or reading an object (`model_validate`, `model_validate_json`) runs the engine's
validation after pydantic's own, against the profile when the class was made from one;
`validate=False` leaves pydantic's alone. `compact=True` names only what the definition requires
or marks must-support (for a plain resource type: what FHIR puts in a summary), which is what you
want to hand a language model: `model_json_schema()` is then the profile as a JSON Schema small
enough to be a tool's input or a structured output, and the description of a sliced element says
what each named entry holds. An element the class does not name is kept as given
(`extra="forbid"` refuses it). `fhir.model("Patient")` is the whole resource type,
`Patient.fhir_classes["HumanName"]` a datatype's class, and `fhir.structure("Patient")` the data
the classes are made from. A Python keyword gets an underscore (`Encounter(class_=…)`), written
out as FHIR names it. A choice is read by its own name: `observation.value` is whichever of
`valueQuantity`, `valueString`, … is there, `observation.effective` likewise.

**What the definition settles need not be said.** A required element the profile assigns starts
as that value; so does a required element whose class is settled entirely (a category that must
be exactly one coding), and a list whose required entries are. `Model.fhir_slices[element][name]` is the class of one named entry of a list, made from
the slice's own rules; for an extension the profile names, it is made from the extension's own
definition, with its url already there. With US Core in context:

```py
core = "http://hl7.org/fhir/us/core/StructureDefinition/"
us = FhirContext(packages=["hl7.fhir.us.core.tgz"])

Pressure = us.model(core + "us-core-blood-pressure", compact=True)
Systolic, Diastolic = (Pressure.fhir_slices["component"][name] for name in ("systolic", "diastolic"))
taken = Pressure(status="final", subject={"reference": "Patient/example"}, effectiveDateTime="2026-01-05",
                 component=[Systolic(valueQuantity={"value": 120, "unit": "mmHg"}),
                            Diastolic(valueQuantity={"value": 80, "unit": "mmHg"})])
print(taken.category[0].coding[0].code, taken.code.coding[0].code, taken.component[0].model_dump())

Patient = us.model(core + "us-core-patient", compact=True)
Race = Patient.fhir_slices["extension"]["race"]
race = Race(extension=[Race.fhir_slices["extension"]["ombCategory"](valueCoding={"system": "urn:oid:2.16.840.1.113883.6.238", "code": "2106-3"}),
                       Race.fhir_slices["extension"]["text"](valueString="White")])
print(race.model_dump())
```

```text
vital-signs 85354-9 {'code': {'coding': [{'system': 'http://loinc.org', 'code': '8480-6'}]}, 'valueQuantity': {'value': 120, 'unit': 'mmHg', 'system': 'http://unitsofmeasure.org', 'code': 'mm[Hg]'}}
{'extension': [{'url': 'ombCategory', 'valueCoding': {'system': 'urn:oid:2.16.840.1.113883.6.238', 'code': '2106-3'}}, {'url': 'text', 'valueString': 'White'}], 'url': 'http://hl7.org/fhir/us/core/StructureDefinition/us-core-race'}
```

An object of one of these classes goes wherever the element's own class goes, and so does an
object of the same datatype made by another `fhir.model(…)`: it is read as what it says.
Reading works the other way round only as far as FHIR does: `model_validate` gives the entries
of a list as the element's class, not sorted into the slices' classes.

## Many resources, and data you use more than once

A call crosses to the engine's process and back, so ask one question of many resources in one
call, not in a loop:

```python
patients = [patient, dict(patient, id="bo", gender="florp", name=[{"family": "Ng"}])]

print(fhir.fhirpath_each("name.family", patients))
for outcome in fhir.validate_each(patients):
    print(outcome)
```

```text
[['Lee'], ['Ng']]
valid
Patient.gender: error: code `florp` not in required value set http://hl7.org/fhir/ValueSet/administrative-gender; it holds female, male, other, unknown
```

On a machine with several cores, `FhirContext(workers=4)` answers such a list with four processes at
once, each taking a part, and puts the answers back in order: about three times quicker for
validation, for four times the memory (some 150 MB a process).

Data that several calls read is given once. `load` sends the resources (or reads the directory,
or opens the store) and answers a handle that any call takes as its `data`. Nothing is sent or
read again, and a view over it is computed once for all the SQL you ask of it.

```python
clinic = fhir.load(data)
print(clinic)
print(fhir.view("SELECT id, birthDate FROM Patient", clinic).rows)
print(fhir.sql("SELECT count(*) AS results, max(value) AS highest FROM results", project=views, data=clinic).rows)
print(fhir.search("Observation?code=4548-4", clinic).column("resource"))
clinic.close()
```

```text
Data(2 resources)
[{'id': 'ann', 'birthDate': '1980-02-28'}]
[{'results': 1, 'highest': 9.4}]
['Observation/a1']
```

## From several threads, and from asyncio

A `FhirContext` is safe to share between threads. With `workers=n` it keeps n processes, and calls
made at the same time are answered each by its own: a web server's requests do not wait for one
another. `AsyncFhirContext` has the same methods as coroutines, for asyncio programs:

```python
import asyncio
from agentfhir import AsyncFhirContext

async def main():
    async with AsyncFhirContext(workers=2) as tk:
        outcomes = await asyncio.gather(*(tk.validate(p) for p in patients))
        print([outcome.ok for outcome in outcomes])
        print((await tk.lookup(gender, "male")).display)

asyncio.run(main())
```

```text
[True, False]
Male
```

An editor and a type checker see each coroutine with `FhirContext`'s own arguments and answer
(`await tk.validate(…)` is an `Outcome`): the package carries a stub written from them.

Measured on four cores, eight threads validating one resource at a time: 3,500 a second with one
process, 6,000 with two. Calls that do more each (a list, a view) gain more; for very small calls
the Python side is what limits, and asyncio adds about 0.4 ms a call of its own. Data you `load`
is loaded into each process the first time a call there uses it, and a `Stage` is committed by
the process that made it.

## Files, warnings, and calls that take too long

A resource may be given as a dict, as JSON text, or as the path of a file that holds it:

```python
import json, pathlib, tempfile

folder = pathlib.Path(tempfile.mkdtemp())
(folder / "ann.json").write_text(json.dumps(patient))
print(fhir.fhirpath("name.family", folder / "ann.json"))
print(fhir.validate('{"resourceType": "Patient", "gender": "florp"}'))
```

```text
['Lee']
Patient.gender: error: code `florp` not in required value set http://hl7.org/fhir/ValueSet/administrative-gender; it holds female, male, other, unknown
```

When an answer was made without something in the data, the call says so with a `FhirWarning`,
raised at your line like any Python warning. Here a time has no time zone, which FHIR requires,
so the view has no value for it; the table keeps the sentence as its `notes`. A map says the same
of a value in its source that it could not read.

```python
import warnings
from agentfhir import FhirWarning

reading = {"resourceType": "Observation", "id": "w1", "status": "final", "code": {"text": "weight"},
           "effectiveDateTime": "2025-03-01T08:00:00"}
with warnings.catch_warnings(record=True) as said:
    warnings.simplefilter("always")
    table = fhir.view("SELECT id, effective.ofType(dateTime) AS at FROM Observation", [reading])
print(table.rows)
print(said[0].category.__name__ + ":", said[0].message)
print(table.notes == [str(said[0].message)])
```

```text
[{'id': 'w1', 'at': None}]
FhirWarning: 1 of 1 Observation resources holds a value at `effectiveDateTime` that is not valid FHIR and was not read (the first: Observation/w1: "2025-03-01T08:00:00" — a time needs a time zone, such as Z or +01:00)
True
```

`warnings.simplefilter("error", FhirWarning)` makes such data an error, for a program that
wants none of it.

A table goes where tables go: `to_pandas()`, `to_polars()`, or CSV as text (or to a file, given
a path):

```python
print(fhir.view("SELECT id, name.given AS given, birthDate AS born FROM Patient", [patient]).to_csv(), end="")
```

```text
id,given,born
ann,Ann,1980-02-28
```

`FhirContext(timeout=30)` gives every call 30 seconds. A call that takes longer, or that you
interrupt (Ctrl-C, a notebook's stop button), stops the engine's process: the call raises, the
next call starts a new process, and data you loaded is loaded again by itself. Nothing an
interrupted call was computing is ever taken for a later call's answer.

## When something is wrong

Every error is a `FhirError`, and each kind is its own class, so you catch what you mean:

```python
from agentfhir import FhirNotFound, FhirSourceError

try:
    fhir.lookup("http://loinc.org", "4548-4")
except FhirNotFound as e:
    print(type(e).__name__ + ":", e)

try:
    fhir.cql("library Bad\ndefine A: Lst(1)\n", data)
except FhirSourceError as e:
    print(type(e).__name__ + ":", e.diagnostics[0])
```

```text
FhirNotFound: The code system http://loinc.org is not here (no package in context defines it)
FhirSourceError: Bad.cql:2:11: error: in define "A": unknown function 'Lst' (did you mean `Last`?)
```

| class | when | also a |
|---|---|---|
| `FhirSourceError` | a source you gave (FSH, CQL, a map, a view, an expression) has errors: its message is each one as `file:line:column: error: …`, and `.diagnostics` has them as values | |
| `FhirValidationError` | a resource was refused: `write` wrote nothing, or `raise_for_errors()` was asked; `.result` is the `Outcome` or `Stage` | |
| `FhirNotFound` | a value set, code system, ConceptMap or profile nothing in context defines, or a code its system lacks | `LookupError` |
| `FhirOperationError` | an operation refused otherwise; `.outcome` is FHIR's OperationOutcome, `.issue_code` its code | |
| `FhirUsageError` | a call the engine does not take: an argument it has no use for, a resource that is not JSON | `ValueError` |
| `FhirTimeout` | a call took longer than the FhirContext's `timeout` (its process is started again) | `TimeoutError` |
| `FhirProcessError` | the engine's process ended or could not start | |

## Beside other FHIR libraries for Python

Most Python libraries for FHIR do one thing: `fhirpathpy` evaluates FHIRPath, `fhir.resources`
gives each resource a class and checks its shape. The other standard tools are programs in other
runtimes that a Python program starts as a process: HL7's validator (Java), SUSHI and GoFSH for
FHIR Shorthand (Node), the CQL translator and engines (Java, JavaScript), the mapping engine
(Java). This package is one install, and each row below is a method on one object:

| | agentfhir | fhirpathpy | fhir.resources |
|---|---|---|---|
| FHIRPath | yes | yes | — |
| check a resource against the base specification | yes: shape, codes, rules | — | shape |
| check it against the profiles of an implementation guide | yes | — | — |
| value sets: expand, check a code, look one up | yes | — | — |
| FHIR Shorthand: profiles and data from text, and back | yes | — | — |
| CQL: translate to ELM, and run over patients | yes | — | — |
| mapping language: convert one shape to another | yes | — | — |
| SQL on FHIR views, and SQL over them | yes | — | — |
| FHIR search over data in memory, a folder or a store | yes | — | — |
| a store that records who wrote what, and why | yes | — | — |
| a class for each resource type | no: values are JSON; it takes theirs | — | yes |

**How much of FHIRPath.** HL7 publishes a test suite for FHIRPath: 934 expressions over
resources, each with the answer it must give. This engine gives 932 of them, compared with their
types. `fhirpathpy` 2.2.4, asked the same expressions and counted right whenever its values equal
the expected ones whatever their type, gives 788; of the rest, 102 raise an error (`lowBoundary`,
`highBoundary`, `sort`, `matchesFull`, `precision` are not implemented there).
`racket bench/fhirpath-suite.rkt` is that count as a program.

**What a check catches.** One published US Core example, changed in one way, eight ways
(`python bench/validation.py`):

| one published example, with | agentfhir | fhir.resources | HL7's validator (Java) |
|---|---|---|---|
| a code its required value set does not hold (`gender: florp`) | refused | accepted | refused |
| a day the calendar lacks (`birthDate: 1980-02-30`) | refused | refused | refused |
| an element the type does not have (`nmae`) | refused | refused | refused |
| a value of another type (`active: "yes"`) | refused | accepted | refused |
| an element the base type requires, left out (an Observation's `status`) | refused | refused | refused |
| a rule of the base specification broken (a contact with no name, address or telecom) | refused | accepted | refused |
| an element the profile requires, left out (a US Core Patient's `name`) | refused | accepted | refused |
| a code the profile fixes, changed (a blood pressure's `code`) | refused | accepted | refused |

The engine decides as HL7's validator does on all eight. On a larger set — 741 changed copies of
US Core examples, each judged by HL7's validator — the two agree on 740, and the engine refuses
nothing that HL7's passes.

**What a check costs.** The 230 examples US Core 9.0.0 publishes, each held to the profiles it
claims, from nothing to an answer for every one:

| checked by | against | the whole run | a resource, once running | passed |
|---|---|---|---|---|
| agentfhir | the base specification and US Core's profiles | 2.1 s | 1.2 ms | 230 of 230 |
| HL7's validator (Java), as a process | the same | 49 s | 35 ms | 230 of 230 |
| fhir.resources | the base specification's shape | 0.4 s | 1.8 ms | 230 of 230 |

(HL7's validator spends most of its run loading the guide; the time for a resource is its own
account of validating. Its first run on a machine, which fills its package cache, took 79 s
here. Versions: fhirpathpy 2.2.4, fhir.resources 8.3.0, HL7's validator_cli as downloaded in
November 2026, with its terminology server off, as the engine's checks are offline.)

## How fast it is

The engine is a compiled program in a process of its own. Work done inside one call is quick;
each call also pays for crossing to that process and back (about 0.1 ms). So one call over many
resources beats a loop of calls, and data you use twice is worth loading once.

`python bench/compare.py` times it beside two pure-Python libraries. On the machine this was
written on (medians; 5,000 resources where it says many):

| task | agentfhir | fhirpathpy | fhir.resources |
|---|---|---|---|
| making a `FhirContext`; then its first answer | 4 ms; 0.72 s | no start | no start |
| a new `FhirContext`'s first validation | 1.1 s | no start | no start |
| one FHIRPath expression, one Patient | 0.15 ms | 0.050 ms | — |
| the same expression over 5,000 Patients | 68 ms (one call) | 227 ms (a loop) | — |
| validate one Patient | 0.22 ms | — | 0.034 ms |
| validate 5,000 Patients | 417 ms (one call) | — | 195 ms (a loop) |
| …with `FhirContext(workers=4)` | 100 ms (one call) | — | — |
| …the Patients given as `fhir.resources` objects | 673 ms (one call) | — | 266 ms (writing them as JSON) |
| one value from each of 5,000 Observations | 152 ms (a view) | 54 ms (a loop) | 343 ms (a loop) |
| the same, the data loaded once | 85 ms (a view) | — | — |
| that view asked again | 7 ms | — | — |
| a SQL aggregate over that view, data loaded | 1.4 ms | — | — |

Read a row as what the task costs each way, not as one engine against another: they do not do
the same work. `fhirpathpy` is timed with its expression compiled once, walking Python dicts.
`fhir.resources` checks that the data has the right shape; the engine's validation also checks
codes against their value sets and the rules of profiles (it refuses `"gender": "florp"`, which
`fhir.resources` accepts). An object costs what its library takes to write it as JSON: about
0.05 ms each for `fhir.resources`, which is most of that row; a plain pydantic model writes
itself in a thousandth of a millisecond, and its text goes into the call as it is. The machine
these were taken on varies by about a fifth from run to run.

The languages, from the same script (one machine, medians; 200 patients with 1,000 results
loaded once):

| the languages | agentfhir |
|---|---|
| CQL: a library of four defines over the 200 patients | 32 ms |
| …the library edited between runs (translated again) | 35 ms |
| CQL: a library translated to ELM | 1.0 ms |
| FSH: a profile and an example of it, compiled and checked | 16 ms |
| mapping language: a map over one resource | 0.5 ms |
| VCL: a value set expanded from its expression | 2 ms |
| …a code checked against it | 0.5 ms |
| search: the first over that data (its index is built) | 0.43 s |
| …and each search after | 3 ms |

A text you give twice is read once: a map, a library or a view asked again costs the run, not
the parse.

The first call of each kind loads what only it needs. Counted from the start of a new process,
a first FHIRPath answer comes after about 0.7 s, a first validation after 0.9 s, a first view
after 1.3 s, a first CQL run after 2 s and a first map after 1.8 s. The process does that
loading by itself whenever nobody is asking, so after a few idle seconds (a notebook between
cells, a program reading its input) each first call takes milliseconds — a map, a value set and
a CQL library among them.

Those starting times are from a source checkout. The executable a wheel carries starts the same
way — its code is compiled files beside it, each read when it is first needed — and takes the
same time within a few percent: built on one machine and timed one after the other, a first
FHIRPath answer after 0.61 s (the checkout: 0.57 s) and a first validation after 0.68 s (0.68 s).

Validation reads FHIR's own definitions from the core package. The first time that happens on a
machine the engine unpacks them into your cache directory (27 MB for FHIR R4, about a second
more, once); later processes read from there. `FHIR_CACHE_DIR` names another directory, and
`FHIR_PACKAGE_CACHE=0` keeps the definitions in memory and writes nothing.

The real cost of validating is the resource, not the call: a small Patient takes 0.05 ms inside
the engine, a US Core example with its narrative and profile about 0.6 ms.

## In a notebook

`%load_ext agentfhir.jupyter` adds a cell magic for each language. What a cell defines stays
for the cells after it, so a profile written in one cell is what a later cell validates against,
and a view written in one is a table the next joins.

```ipython
%load_ext agentfhir.jupyter
people = [patient, a1c]
```

```ipython
%%fsh
Profile: AdultPatient
Parent: Patient
* birthDate 1..1

Instance: cy
InstanceOf: AdultPatient
* gender = #male
```

```text
AdultPatient.fsh:5:1: error: instance cy: Patient.birthDate: minimum required = 1, but found 0 (no rule of cy writes `birthDate`) (constrained by profile AdultPatient at line 3)
```

The mistake is said at its line in the cell (the cell is kept under the name of the first thing
it defines). A view's rows come back as a DataFrame:

```ipython
%%sof -d people
CREATE VIEW a1c WITH (status = 'active') AS
SELECT subject.getReferenceKey(Patient) AS patient, value.ofType(Quantity).value AS percent
FROM Observation
```

```text
  patient  percent
0     ann      9.4
```

| cell | what it does |
|---|---|
| `%%fsh` | compiles FHIR Shorthand and validates its examples |
| `%%cql -d data` | runs a CQL library over the data: a row a patient, a column a define |
| `%%sof -d data` | a view's rows; `CREATE VIEW name …` keeps it as a table |
| `%%fhir_sql -d data` | SQL over the views the notebook has defined |
| `%%fhirpath -d resource` | FHIRPath over one resource, an expression a line |
| `%%vcl` | a value set's codes; `-n name` keeps it for CQL and bindings |
| `%%fml -d resource` | applies a map |
| `%fhir` | lists what the notebook has defined; `%fhir reset` forgets it |

`-o name` keeps a cell's answer in a variable, and `-d` takes loaded data as well
(`clinic = notebook.context.load(resources)`). From Python cells the same state is
`agentfhir.jupyter.notebook` (`.context`, `.project`). A `Table` and a validation's `Outcome`
show themselves as HTML in a notebook, with or without pandas.

## What is where

| you have | call |
|---|---|
| one resource and a question | `fhirpath(expression, resource)` |
| many resources and a question | `fhirpath_each(expression, resources)`, or a view |
| a resource to check | `validate(resource, profile=None, project=None)` |
| many resources to check | `validate_each(resources, profile=None, project=None)` |
| data several calls read | `clinic = load(resources_or_place)`, then `data=clinic` |
| FSH | `fsh(text)` gives resources; `decompile(resource)` gives FSH back |
| a CQL library | `cql(text, data)` runs it; `elm(text)` gives ELM |
| a view | `view(text, data)`; `sql(statement, project=views, data=data)` |
| a map | `transform(map, source)` |
| a value set | `expand(url_or_vcl)`; `validate_code(value_set, code, system)` |
| a code | `lookup(system, code)`, `subsumes(system, a, b)`, `translate(code, system, target=…)` |
| a FHIR search | `search("Observation?code=4548-4", data)` |
| any FHIR operation | `operation("$expand", inputs={...})` |
| resources to store | `write(resources, data=store, reason=…)`; `stage(…)` then `.commit(reason)` |
| threads or asyncio | `FhirContext(workers=n)`; `AsyncFhirContext` (every method awaited) |
| pydantic models | give them as resources; `model=` for answers; `Valid`, `Holds`, `checked` from `agentfhir.pydantic` |
| a type or profile, and no class | `model("Patient")`, `model(profile, compact=True)`; `.model_json_schema()`; `structure(of)` is the data |
| an agent | `agentfhir mcp --workspace dir` (an MCP server); `Workspace(dir)`: `.tools()`, `.call(name, arguments)`, `.answers(content)` |
| several files in several languages | `compile(project)`, `check(project)`, `run(path, project=…, data=…)`, `explain(…)` |

A resource is a dict, an object of a model library, JSON text, or the path of a JSON file.
A `Table` has `.rows`, `.columns`, `.notes`, `.column(name)`, `.to_pandas()`, `.to_polars()`,
`.to_csv()`, `.to_models(Model)` and, for a search, `.resources(model=None)`.

`fhir.raw` has every function exactly as the engine defines it, answering plain JSON.

## Limits

- Values are JSON, and objects of a model library are converted at the edge (above). A class
  the engine makes from a profile has a class for each named entry of a sliced list, for writing;
  read, a list's entries are the element's class, and the engine checks which slice each is of.
  A choice is a field for each type it may take (and a property that reads whichever is there),
  not one field of a union.
- `Workspace` runs the tools and calls no model: the loop, and the model, are yours.
- Writing to a FHIR server is a request for each resource, not one transaction, and leaves no
  Provenance of its own there.
- A `FhirContext` reads one version of FHIR: `FhirContext.r5()` and `FhirContext.r6()` are
  other processes, for R5 and for R6 (its fourth ballot, 6.0.0-ballot4). R4 (4.0.1) is the
  default.
- Numbers pass through JSON, so a decimal written `1.50` arrives as `1.5`.
- A wheel carries the FHIR R4, R5 and R6 core packages. An implementation guide is given by its
  package file: `FhirContext(packages=["hl7.fhir.us.core-6.1.0.tgz"])`.

## From a source checkout

Without a wheel, the package starts the engine it finds: the `FHIR_API_COMMAND` environment
variable, `fhir-api` on the PATH, or `raco fhir-api` when Racket and the engine's packages are
installed ([how](https://github.com/oloveluck/fhir#install-from-source)).

The engine is [oloveluck/fhir](https://github.com/oloveluck/fhir); this package is its
`clients/python`.
