"""Every FHIR version the toolkit reads, from Python: R4 (4.0.1), R5 (5.0.0) and R6 (its fourth
ballot, 6.0.0-ballot4). One context a version (a process reads one), each asked the same things.
What they ask turns on where a MedicationRequest names its medication — R4's
`medicationCodeableConcept`, R5's and R6's `medication.concept` — so a context that read by the
wrong version's types would answer wrongly, not merely differently.

    python3 -m unittest discover -s clients/python/tests -p test_versions.py
"""
import os
import pathlib
import sys
import tempfile
import unittest

HERE = pathlib.Path(__file__).resolve().parent
if not os.environ.get("AGENTFHIR_TEST_INSTALLED"):
    sys.path.insert(0, str(HERE.parent / "src"))

from agentfhir import FhirContext, FhirError  # noqa: E402

RXNORM = "http://www.nlm.nih.gov/research/umls/rxnorm"
CODED = {"coding": [{"system": RXNORM, "code": "860975"}]}
PATIENT = {"resourceType": "Patient", "id": "p1", "gender": "female", "birthDate": "1980-02-28"}


def request(r4):
    """A MedicationRequest as R4 writes it, or as R5 and R6 do."""
    base = {"resourceType": "MedicationRequest", "id": "m1", "status": "active", "intent": "order",
            "subject": {"reference": "Patient/p1"}, "authoredOn": "2025-03-01"}
    base.update({"medicationCodeableConcept": CODED} if r4 else {"medication": {"concept": CODED}})
    return base


class Version:
    def __init__(self, name, make, version, r4):
        self.name, self.make, self.version, self.r4 = name, make, version, r4

    @property
    def path(self):
        return "medication.ofType(CodeableConcept)" if self.r4 else "medication.concept"

    @property
    def rule(self):
        return "medicationCodeableConcept" if self.r4 else "medication.concept"


VERSIONS = [Version("R4", FhirContext.r4, "4.0.1", True),
            Version("R5", FhirContext.r5, "5.0.0", False),
            Version("R6", FhirContext.r6, "6.0.0-ballot4", False)]


class EachVersion(unittest.TestCase):
    def check_version(self, v):
        with v.make() as fhir:
            mine, other = request(v.r4), request(not v.r4)
            self.assertEqual(fhir.raw.version()["fhirVersion"], v.version)
            # FHIRPath and validation: the version's shape is read and valid, another's is not
            self.assertEqual(fhir.fhirpath(v.path + ".coding.code", mine), ["860975"])
            self.assertTrue(fhir.validate(mine).ok, str(fhir.validate(mine)))
            self.assertFalse(fhir.validate(other).ok)
            self.assertIn("is not defined at MedicationRequest", str(fhir.validate(other)))
            # a profile and an instance of it in FSH, by the version's definitions
            fsh = ("Profile: DatedOrder\nParent: MedicationRequest\n* authoredOn 1..1\n\n"
                   "Instance: o1\nInstanceOf: DatedOrder\n* status = #active\n* intent = #order\n"
                   "* subject = Reference(Patient/p1)\n* authoredOn = \"2025-03-01\"\n"
                   "* %s = %s#860975\n" % (v.rule, RXNORM))
            resources = fhir.fsh(fsh)
            self.assertEqual([r.get("fhirVersion") for r in resources if r["resourceType"] == "StructureDefinition"], [v.version])
            self.assertEqual(fhir.check({"orders.fsh": fsh}), [])
            # a view and a search over the data
            data = [PATIENT, mine]
            self.assertEqual(fhir.view("SELECT id, %s.coding.code.first() AS code FROM MedicationRequest" % v.path, data).rows,
                             [{"id": "m1", "code": "860975"}])
            self.assertEqual([r["resource"] for r in fhir.search("MedicationRequest?status=active", data).rows],
                             ["MedicationRequest/m1"])
            # CQL through the version's FHIR model and its FHIRHelpers
            cql = ("library Rx version '1'\nusing FHIR version '%s'\ninclude FHIRHelpers version '%s'\ncontext Patient\n"
                   "define \"Female\": Patient.gender = 'female'\n"
                   "define \"Active\": exists ([MedicationRequest] M where M.status = 'active')\n") % (v.version, v.version)
            self.assertEqual(fhir.cql(cql, data).rows, [{"patient": "p1", "Female": True, "Active": True}])
            # terminology from the version's core package
            self.assertTrue(fhir.validate_code("http://hl7.org/fhir/ValueSet/administrative-gender", "female",
                                               "http://hl7.org/fhir/administrative-gender"))
            # the structure of a type: the medication is where the version has it
            elements = [e["name"] for e in fhir.structure("MedicationRequest")["shapes"]["MedicationRequest"]["elements"]]
            self.assertIn("medicationCodeableConcept" if v.r4 else "medication", elements)
            # written to a store and read back through the trail, whose reason each version keeps
            # in its own element (R4 reason, R5 authorization, R6 why)
            with tempfile.TemporaryDirectory() as d:
                store = os.path.join(d, "fhir.db")
                commit = fhir.write(fsh=fsh, data=store, reason="first load")
                self.assertTrue(commit)
                self.assertEqual(fhir.sql("SELECT type, id, reason FROM trail", data=store).rows,
                                 [{"type": "MedicationRequest", "id": "o1", "reason": "first load"}])

    def test_r4(self):
        self.check_version(VERSIONS[0])

    def test_r5(self):
        self.check_version(VERSIONS[1])

    def test_r6(self):
        self.check_version(VERSIONS[2])

    def test_names_of_a_version(self):
        """6.0.0 and R6 name the ballot; a version the toolkit does not read is refused, saying which there are."""
        for spelling in ("6.0.0", "R6"):
            with FhirContext(spelling) as fhir:
                self.assertEqual(fhir.raw.version()["fhirVersion"], "6.0.0-ballot4")
        with self.assertRaises(FhirError) as caught:
            with FhirContext("3.0.2") as fhir:
                fhir.raw.version()
        self.assertIn("4.0.1, 5.0.0 or 6.0.0-ballot4", str(caught.exception))


if __name__ == "__main__":
    unittest.main()
