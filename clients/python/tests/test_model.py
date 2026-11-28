"""pydantic classes made from a FHIR definition: `FhirContext.structure` and `FhirContext.model`.

Skipped where pydantic 2 is not installed.
"""
import json
import os
import pathlib
import sys
import unittest

HERE = pathlib.Path(__file__).resolve().parent
if not os.environ.get("AGENTFHIR_TEST_INSTALLED"):
    sys.path.insert(0, str(HERE.parent / "src"))

try:
    import pydantic
    from pydantic import ValidationError
    HAVE = pydantic.VERSION.startswith("2.")
except ImportError:                                         # pragma: no cover
    HAVE = False

from agentfhir import FhirContext  # noqa: E402

LOINC = "http://loinc.org"
BP = """
Profile: BloodPressure
Parent: Observation
Id: blood-pressure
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
* component[systolic].value[x] only Quantity
* component[systolic].valueQuantity 1..1 MS
* component[diastolic].code = http://loinc.org#8462-4
* component[diastolic].value[x] only Quantity
* component[diastolic].valueQuantity 1..1 MS
"""
PROJECT = {"bp.fsh": BP}


def reading(code, value):
    return {"code": {"coding": [{"system": LOINC, "code": code}]},
            "valueQuantity": {"value": value, "unit": "mmHg", "system": "http://unitsofmeasure.org", "code": "mm[Hg]"}}


class TheStructure(unittest.TestCase):
    """What the engine answers of a definition (no pydantic needed)."""

    @classmethod
    def setUpClass(cls):
        cls.fhir = FhirContext()

    @classmethod
    def tearDownClass(cls):
        cls.fhir.close()

    def field(self, structure, shape, name):
        return next(f for f in structure["shapes"][shape]["elements"] if f["name"] == name)

    def test_a_resource_type(self):
        patient = self.fhir.structure("Patient")
        self.assertEqual((patient["root"], patient["type"], patient["profile"]), ("Patient", "Patient", False))
        self.assertEqual(self.field(patient, "Patient", "gender")["codes"], ["male", "female", "other", "unknown"])
        self.assertEqual(self.field(patient, "Patient", "name")["type"], {"shape": "HumanName"})
        self.assertEqual(self.field(patient, "Patient", "deceasedBoolean")["choice"], "deceased[x]")
        self.assertIn("PatientContact", patient["shapes"])

    def test_compact_is_smaller(self):
        whole, compact = self.fhir.structure("Patient"), self.fhir.structure("Patient", compact=True)
        self.assertLess(len(compact["shapes"]), len(whole["shapes"]))
        self.assertNotIn("text", [f["name"] for f in compact["shapes"]["Patient"]["elements"]])

    def test_what_is_not_defined(self):
        with self.assertRaisesRegex(Exception, "nothing in context defines `Patiant`"):
            self.fhir.structure("Patiant")


@unittest.skipUnless(HAVE, "pydantic 2 is not installed")
class TheClasses(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.fhir = FhirContext()
        cls.Patient = cls.fhir.model("Patient")
        cls.BloodPressure = cls.fhir.model("BloodPressure", project=PROJECT, compact=True)

    @classmethod
    def tearDownClass(cls):
        cls.fhir.close()

    def test_a_class_is_made_once(self):
        self.assertIs(self.fhir.model("Patient"), self.Patient)
        self.assertIsNot(self.fhir.model("Patient", compact=True), self.Patient)
        self.assertEqual((self.Patient.__name__, self.Patient.fhir_type, self.Patient.fhir_profile), ("Patient", "Patient", None))
        self.assertEqual(self.Patient.fhir_definition, "http://hl7.org/fhir/StructureDefinition/Patient")

    def test_objects_in_and_out(self):
        ann = self.Patient(id="ann", gender="female", birthDate="1980-02-28", name=[{"family": "Lee", "given": ["Ann"]}])
        self.assertEqual(ann.resourceType, "Patient")
        self.assertEqual(type(ann.name[0]).__name__, "HumanName")
        self.assertIs(type(ann.name[0]), self.Patient.fhir_classes["HumanName"])
        self.assertEqual(ann.name[0].given, ["Ann"])
        # written out it is FHIR JSON: FHIR's names, nothing unset
        self.assertEqual(ann.model_dump(), {"resourceType": "Patient", "id": "ann", "gender": "female", "birthDate": "1980-02-28",
                                            "name": [{"family": "Lee", "given": ["Ann"]}]})
        self.assertEqual(json.loads(ann.model_dump_json()), ann.model_dump())
        # and it goes wherever a resource does
        self.assertEqual(self.fhir.fhirpath("name.given", ann), ["Ann"])
        self.assertTrue(self.fhir.validate(ann).ok)
        HumanName = self.Patient.fhir_classes["HumanName"]
        self.assertEqual(self.fhir.fhirpath("name", ann, model=HumanName)[0].family, "Lee")
        # a resource read keeps what it held, a primitive's extensions included
        read = self.Patient.model_validate({"resourceType": "Patient", "birthDate": "1980-02-28", "_birthDate": {"id": "b"}})
        self.assertEqual(read.model_dump()["_birthDate"], {"id": "b"})

    def test_pydantic_says_what_a_type_can_say(self):
        with self.assertRaises(ValidationError) as e:
            self.Patient(gender="florp", active="perhaps", name={"family": "Lee"})
        errors = {x["loc"]: x["type"] for x in e.exception.errors()}
        self.assertEqual(errors[("gender",)], "literal_error")            # a required binding's codes are the type
        self.assertEqual(errors[("active",)], "bool_parsing")
        self.assertEqual(errors[("name",)], "list_type")

    def test_the_engine_says_the_rest(self):
        with self.assertRaises(ValidationError) as e:
            self.Patient(id="x", birthDate="1980-02-30", contact=[{}])
        errors = {x["loc"]: (x["type"], x["msg"]) for x in e.exception.errors()}
        self.assertEqual(errors[("birthDate",)][0], "fhir_invalid")
        self.assertIn("February 1980 has 29 days", errors[("birthDate",)][1])
        self.assertTrue(any(loc[:2] == ("contact", 0) for loc in errors), errors)     # pat-1: a contact holds something
        # validate=False: pydantic's checks alone
        Loose = self.fhir.model("Patient", validate=False)
        self.assertEqual(Loose(birthDate="1980-02-30").birthDate, "1980-02-30")

    def test_a_keyword_is_a_field_with_an_underscore(self):
        Encounter = self.fhir.model("Encounter", validate=False)
        seen = Encounter(status="finished", class_={"system": "http://terminology.hl7.org/CodeSystem/v3-ActCode", "code": "AMB"})
        self.assertEqual(seen.class_.code, "AMB")
        self.assertEqual(seen.model_dump()["class"]["code"], "AMB")
        self.assertEqual(Encounter.model_validate({"resourceType": "Encounter", "status": "finished", "class": {"code": "AMB"}}).class_.code, "AMB")

    def test_a_profile_assigns_what_it_fixes(self):
        BloodPressure = self.BloodPressure
        self.assertEqual(BloodPressure.fhir_profile, "http://example.org/StructureDefinition/blood-pressure")
        self.assertEqual(BloodPressure.fhir_type, "Observation")
        taken = BloodPressure(subject={"reference": "Patient/ann"}, effectiveDateTime="2026-01-05",
                              component=[reading("8480-6", 120), reading("8462-4", 80)])
        # status and code are the profile's own: not said, and there
        self.assertEqual(taken.status, "final")
        self.assertEqual(taken.code.coding[0].code, "85354-9")
        self.assertEqual(taken.model_dump()["code"], {"coding": [{"system": LOINC, "code": "85354-9"}]})
        self.assertEqual(taken.component[0].valueQuantity.value, 120)          # 120, not 120.0
        self.assertTrue(self.fhir.validate(taken, "BloodPressure", project=PROJECT).ok)

    def test_a_profile_is_enforced(self):
        BloodPressure = self.BloodPressure
        with self.assertRaises(ValidationError) as e:                       # pydantic's own: required by the profile
            BloodPressure(subject={"reference": "Patient/ann"}, effectiveDateTime="2026-01-05")
        self.assertEqual([(x["loc"], x["type"]) for x in e.exception.errors()], [(("component",), "missing")])
        with self.assertRaises(ValidationError) as e:                       # the engine's: the slices
            BloodPressure(subject={"reference": "Patient/ann"}, effectiveDateTime="2026-01-05",
                          component=[reading("8480-6", 120), reading("8480-6", 121)])
        self.assertTrue(any("diastolic" in x["msg"] for x in e.exception.errors()), e.exception.errors())
        with self.assertRaises(ValidationError):                             # a status the profile does not allow
            BloodPressure(status="amended", subject={"reference": "Patient/ann"}, effectiveDateTime="2026-01-05",
                          component=[reading("8480-6", 120), reading("8462-4", 80)])

    def test_the_schema_a_language_model_is_given(self):
        schema = self.BloodPressure.model_json_schema()
        self.assertEqual(schema["required"], ["subject", "effectiveDateTime", "component"])
        self.assertEqual(schema["properties"]["status"]["const"], "final")
        self.assertEqual(schema["properties"]["resourceType"]["const"], "Observation")
        said = schema["properties"]["component"]["description"]
        self.assertIn("systolic (1..1: code = http://loinc.org#8480-6; valueQuantity required)", said)
        self.assertIn("A reference to Patient.", schema["properties"]["subject"]["description"])
        self.assertEqual(sorted(schema["$defs"]["BloodPressureComponent"]["properties"]), ["code", "valueQuantity"])
        # compact: a schema a model can be handed (the whole Observation's is ten times the size)
        whole = self.fhir.model("BloodPressure", project=PROJECT).model_json_schema()
        self.assertLess(len(json.dumps(schema)) * 5, len(json.dumps(whole)))
        # extra="forbid": no element the class does not name
        Strict = self.fhir.model("Patient", compact=True, extra="forbid", validate=False)
        self.assertFalse(Strict.model_json_schema()["additionalProperties"])
        with self.assertRaises(ValidationError):
            Strict(nmae=[{"family": "Lee"}])

    def test_a_list_stays_a_list_and_an_absent_value_is_read(self):
        # a profile that allows one name still has FHIR's list of names
        One = self.fhir.model("OneName", project={"one.fsh": "Profile: OneName\nParent: Patient\n* name 1..1\n"})
        self.assertEqual(One(name=[{"family": "Lee"}]).name[0].family, "Lee")
        with self.assertRaises(ValidationError):
            One(name={"family": "Lee"})
        # a required primitive given by its extensions alone (a reason it is absent) is there, as FHIR counts it
        Observation = self.fhir.model("Observation", validate=False)
        absent = {"resourceType": "Observation", "code": {"text": "x"},
                  "_status": {"extension": [{"url": "http://hl7.org/fhir/StructureDefinition/data-absent-reason", "valueCode": "unknown"}]}}
        read = Observation.model_validate(absent)
        self.assertIsNone(read.status)
        self.assertEqual(read.model_dump(), absent)
        with self.assertRaises(ValidationError):                             # neither: required, as before
            Observation.model_validate({"resourceType": "Observation", "code": {"text": "x"}})
        self.assertEqual(Observation.model_json_schema()["properties"]["status"]["type"], "string")

    def test_every_us_core_example_reads_and_writes_as_itself(self):
        """US Core's published examples, each read by the class made from the profile it claims
        (whole and compact), held to the profile by the engine, and written back: the same JSON."""
        package = HERE.parent.parent.parent / "fhir-spec" / "hl7.fhir.us.core.tgz"
        if not package.exists():
            self.skipTest("the US Core package is not here")
        import tarfile
        with tarfile.open(package) as archive:
            examples = [json.load(archive.extractfile(m)) for m in archive.getmembers()
                        if "/example/" in m.name and m.name.endswith(".json")]
        with FhirContext(packages=[str(package)]) as fhir:
            read = entries = 0
            for example in examples[::3]:                                    # a third of them: every profile is still met
                for profile in (example.get("meta", {}).get("profile") or [])[:1]:
                    if "/us/core/" not in profile:
                        continue
                    for compact in (False, True):
                        made = fhir.model(profile, compact=compact)
                        self.assertEqual(made.model_validate(example).model_dump(), example,
                                         "%s/%s as %s" % (example["resourceType"], example.get("id"), made.__name__))
                        read += 1
                        structure = fhir.structure(profile, compact=compact)
                        entries += self.entries_by_their_slices(structure, made.fhir_classes, structure["root"], example)
            self.assertGreater(read, 100)
            self.assertGreater(entries, 30)

    def entries_by_their_slices(self, structure, classes, shape, value):
        """Each entry of `value` that is of a slice the definition names, read by the slice's
        class and written back: the same JSON. How many were."""
        from agentfhir._classes import _holds

        def at(value, path):
            values = [value]
            for step in path.split("."):
                values = [inner for v in values if isinstance(v, dict) and step in v
                          for inner in (v[step] if isinstance(v[step], list) else [v[step]])]
            return values

        def of_slice(entry, found):
            if found.get("profile"):
                return isinstance(entry, dict) and entry.get("url") == found["profile"]
            said = [h for h in found.get("holds", []) if "value" in h]
            return bool(said) and all(any(_holds(v, h["value"]) for v in at(entry, h["path"])) for h in said)

        count = 0
        for field in structure["shapes"][shape]["elements"]:
            given = value.get(field["name"]) if isinstance(value, dict) else None
            for entry in (given if isinstance(given, list) else []):
                for found in field.get("slices", []):
                    if found.get("shape") and of_slice(entry, found):
                        self.assertEqual(classes[found["shape"]].model_validate(entry).model_dump(), entry,
                                         "%s.%s:%s" % (shape, field["name"], found["name"]))
                        count += 1 + self.entries_by_their_slices(structure, classes, found["shape"], entry)
        return count

    def test_a_class_for_each_slice(self):
        BloodPressure = self.fhir.model("BloodPressure", project=PROJECT, compact=True)
        slices = BloodPressure.fhir_slices["component"]
        self.assertEqual(sorted(slices), ["diastolic", "systolic"])
        Systolic, Diastolic = slices["systolic"], slices["diastolic"]
        # a slice's class holds what the slice says: its code need not be said, its one kind of value is required
        self.assertEqual(list(Systolic.model_fields), ["code", "valueQuantity"])
        with self.assertRaises(ValidationError):
            Systolic()
        quantity = {"value": 120, "unit": "mmHg", "system": "http://unitsofmeasure.org", "code": "mm[Hg]"}
        self.assertEqual(Systolic(valueQuantity=quantity).model_dump(), reading("8480-6", 120))
        # its objects go in the list as any entry does, and the whole is held to the profile
        taken = BloodPressure(subject={"reference": "Patient/ann"}, effectiveDateTime="2026-01-05",
                              component=[Systolic(valueQuantity=quantity), Diastolic(valueQuantity=dict(quantity, value=80))])
        self.assertEqual(taken.model_dump()["component"], [reading("8480-6", 120), reading("8462-4", 80)])
        with self.assertRaises(ValidationError) as refused:                 # two systolic readings
            BloodPressure(subject={"reference": "Patient/ann"}, effectiveDateTime="2026-01-05",
                          component=[Systolic(valueQuantity=quantity), Systolic(valueQuantity=quantity)])
        self.assertIn("diastolic", str(refused.exception))
        # a slice's schema is small: what a language model is asked for one entry
        self.assertLess(len(json.dumps(Systolic.model_json_schema())), 4000)

    def test_a_choice_is_read_by_its_name(self):
        Observation = self.fhir.model("Observation", validate=False)
        self.assertEqual(Observation(status="final", code={"text": "x"}, valueString="high").value, "high")
        self.assertEqual(Observation(status="final", code={"text": "x"}, valueQuantity={"value": 7}).value.value, 7)
        self.assertEqual(Observation(status="final", code={"text": "x"}, effectiveDateTime="2026-01-05").effective, "2026-01-05")
        self.assertIsNone(Observation(status="final", code={"text": "x"}).value)

    def test_what_a_definition_assigns_is_laid_under_what_is_given(self):
        BloodPressure = self.fhir.model("BloodPressure", project=PROJECT, compact=True)
        taken = BloodPressure(subject={"reference": "Patient/ann"}, effectiveDateTime="2026-01-05",
                              code={"text": "Blood pressure"},              # the profile's coding is not said again
                              component=[reading("8480-6", 120), reading("8462-4", 80)])
        self.assertEqual(taken.model_dump()["code"], {"coding": [{"system": LOINC, "code": "85354-9"}], "text": "Blood pressure"})

    def test_an_object_of_another_model_is_read_as_what_it_says(self):
        Quantity = self.fhir.model("Quantity")
        Observation = self.fhir.model("Observation", validate=False)
        made = Observation(status="final", code={"text": "x"}, valueQuantity=Quantity(value=7, unit="mg"))
        self.assertEqual(made.model_dump()["valueQuantity"], {"value": 7, "unit": "mg"})
        self.assertIsInstance(made.valueQuantity, Observation.fhir_classes["Quantity"])

    def test_us_core_slices_and_extensions(self):
        """A profile of a published guide: what it settles is not said (the vital-signs category,
        the codes and units of a blood pressure's components), and an extension it names is a class
        made from the extension's own definition."""
        package = HERE.parent.parent.parent / "fhir-spec" / "hl7.fhir.us.core.tgz"
        if not package.exists():
            self.skipTest("the US Core package is not here")
        core = "http://hl7.org/fhir/us/core/StructureDefinition/"
        with FhirContext(packages=[str(package)]) as fhir:
            Pressure = fhir.model(core + "us-core-blood-pressure", compact=True)
            Systolic, Diastolic = (Pressure.fhir_slices["component"][name] for name in ("systolic", "diastolic"))
            taken = Pressure(status="final", subject={"reference": "Patient/example"}, effectiveDateTime="2026-01-05",
                             component=[Systolic(valueQuantity={"value": 120, "unit": "mmHg"}),
                                        Diastolic(valueQuantity={"value": 80, "unit": "mmHg"})]).model_dump()
            self.assertEqual(taken["category"][0]["coding"][0]["code"], "vital-signs")
            self.assertEqual(taken["code"]["coding"][0]["code"], "85354-9")
            self.assertEqual([c["code"]["coding"][0]["code"] for c in taken["component"]], ["8480-6", "8462-4"])
            self.assertEqual(taken["component"][0]["valueQuantity"],
                             {"value": 120, "unit": "mmHg", "system": "http://unitsofmeasure.org", "code": "mm[Hg]"})
            Patient = fhir.model(core + "us-core-patient", compact=True)
            Race = Patient.fhir_slices["extension"]["race"]
            race = Race(extension=[
                Race.fhir_slices["extension"]["ombCategory"](valueCoding={"system": "urn:oid:2.16.840.1.113883.6.238", "code": "2106-3"}),
                Race.fhir_slices["extension"]["text"](valueString="White")])
            self.assertEqual(race.model_dump(), {
                "extension": [{"url": "ombCategory", "valueCoding": {"system": "urn:oid:2.16.840.1.113883.6.238", "code": "2106-3"}},
                              {"url": "text", "valueString": "White"}],
                "url": core + "us-core-race"})
            ann = Patient(identifier=[{"system": "http://example.org/mrn", "value": "1"}], name=[{"family": "Shaw"}],
                          gender="female", extension=[race])
            self.assertEqual(ann.model_dump()["extension"][0]["url"], core + "us-core-race")

    def test_other_versions_and_datatypes(self):
        HumanName = self.fhir.model("HumanName")
        self.assertEqual(HumanName(family="Lee", use="official").model_dump(), {"use": "official", "family": "Lee"})
        with self.assertRaises(ValidationError):
            HumanName(use="nickname-ish")
        with FhirContext.r5(start=True) as r5:
            Encounter = r5.model("Encounter", validate=False)
            self.assertIn("subjectStatus", Encounter.model_fields)             # R5's element
            self.assertNotIn("subjectStatus", self.fhir.model("Encounter", validate=False).model_fields)


if __name__ == "__main__":
    unittest.main()
