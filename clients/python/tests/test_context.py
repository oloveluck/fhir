"""The Python client held to the toolkit: the generated functions to the table, and every
method to what the function server answers. The server is started as `FhirContext()` starts it
(FHIR_API_COMMAND, a bundled executable, `fhir-api` or `raco fhir-api` on the PATH).

    python3 -m unittest discover -s clients/python/tests
"""
import datetime
import decimal
import inspect
import json
import os
import pathlib
import signal
import subprocess
import sys
import tempfile
import threading
import unittest
import warnings

HERE = pathlib.Path(__file__).resolve().parent
ROOT = HERE.parent
# AGENTFHIR_TEST_INSTALLED=1 tests the package as installed (a wheel with its executable), not this source tree
if not os.environ.get("AGENTFHIR_TEST_INSTALLED"):
    sys.path.insert(0, str(ROOT / "src"))

import agentfhir  # noqa: E402
from agentfhir import Commit, Compiled, Data, Diagnostic, FhirError, FhirWarning, Outcome, Project, Stage, Table, FhirContext, FhirEngineNotFound, plain, typed  # noqa: E402
from agentfhir._functions import Functions  # noqa: E402

TABLE = ROOT.parent / "functions.json"

PATIENT = {"resourceType": "Patient", "id": "ann", "gender": "female", "birthDate": "1980-02-28",
           "name": [{"family": "Lee", "given": ["Ann"]}]}
OBSERVATION = {"resourceType": "Observation", "id": "a1", "status": "final",
               "code": {"coding": [{"system": "http://loinc.org", "code": "4548-4"}]},
               "subject": {"reference": "Patient/ann"}, "effectiveDateTime": "2025-03-01",
               "valueQuantity": {"value": 9.4, "unit": "%", "system": "http://unitsofmeasure.org", "code": "%"}}
DATA = [PATIENT, OBSERVATION]
PROFILE = "Profile: AdultPatient\nParent: Patient\n* birthDate 1..1\n"
CQL = """library A1c version '1.0'
using FHIR version '4.0.1'
include FHIRHelpers version '4.0.1'
context Patient
define "Latest": Last([Observation] O sort by (effective as dateTime))
define "Above 9": (Latest.value as Quantity) > 9 '%'
"""
MAP = """/// url = "http://example.org/StructureMap/p2p"
/// name = "p2p"
uses "http://hl7.org/fhir/StructureDefinition/Patient" as source
uses "http://hl7.org/fhir/StructureDefinition/Patient" as target
group main(source src : Patient, target tgt : Patient) {
  src.birthDate as b -> tgt.birthDate = b;
  src.gender as g -> tgt.gender = g;
}
"""
VIEWS = {
    "obs.sof": "CREATE VIEW obs WITH (status = 'active') AS SELECT id, subject.getReferenceKey(Patient) AS patient, "
               "value.ofType(Quantity).value AS value FROM Observation",
    "pts.sof": "CREATE VIEW pts WITH (status = 'active') AS SELECT getResourceKey() AS id, name.family.first() AS family FROM Patient",
}


class GeneratedFromTheTable(unittest.TestCase):
    """The client's functions are the table's: names, parameters, their order, which are required."""

    def setUp(self):
        self.table = json.loads(TABLE.read_text(encoding="utf-8"))

    def test_the_generated_module_is_up_to_date(self):
        done = subprocess.run([sys.executable, str(ROOT / "generate.py"), "--check"], capture_output=True, text=True)
        self.assertEqual(done.returncode, 0, done.stderr)

    def test_protocol_and_names(self):
        self.assertEqual(agentfhir.PROTOCOL, self.table["protocol"])
        self.assertEqual(agentfhir.FUNCTIONS, [f["name"] for f in self.table["functions"]])

    def test_each_function_is_a_method_with_the_tables_parameters(self):
        for f in self.table["functions"]:
            method = getattr(Functions, f["name"])
            given = [p for p in inspect.signature(method).parameters.values() if p.name != "self"]
            self.assertEqual([p.name.rstrip("_") for p in given], f["order"], f["name"])
            required = [p.name.rstrip("_") for p in given if p.default is inspect.Parameter.empty]
            self.assertEqual(required, [p for p in f["order"] if p in f["parameters"]["required"]], f["name"])
            self.assertIn(f["summary"].split(".")[0].split(":")[0][:40], " ".join(method.__doc__.split()), f["name"])

    def test_each_function_sends_what_it_is_given(self):
        sent = []

        class Recorder(Functions):
            def _call(self, name, arguments):
                sent.append((name, arguments))
                return {}

        recorder = Recorder()
        for f in self.table["functions"]:
            arguments = {(p + "_" if p == "as" else p): "value of " + p for p in f["order"]}
            getattr(recorder, f["name"])(**arguments)
            self.assertEqual(sent[-1], (f["name"], {p: "value of " + p for p in f["order"]}))
            # an argument not given is not sent
            getattr(recorder, f["name"])(**{k: v for k, v in arguments.items() if k.rstrip("_") in f["parameters"]["required"]})
            self.assertEqual(sorted(sent[-1][1]), sorted(f["parameters"]["required"]), f["name"])

    def test_the_toolkit_reaches_every_function(self):
        source = (ROOT / "src" / "agentfhir" / "context.py").read_text(encoding="utf-8")
        for name in agentfhir.FUNCTIONS:
            self.assertRegex(source, r"\braw\.%s\(" % name, "FhirContext has no method over the function %s" % name)


    def test_every_test_file_can_test_the_installed_package(self):
        """A wheel is tested with AGENTFHIR_TEST_INSTALLED=1: no test file may then put the source first."""
        for test in sorted(HERE.glob("test_*.py")):
            text = test.read_text(encoding="utf-8")
            if "sys.path.insert" in text:
                self.assertIn('if not os.environ.get("AGENTFHIR_TEST_INSTALLED")', text, test.name)


class TheContext(unittest.TestCase):
    """Every method against the function server."""

    @classmethod
    def setUpClass(cls):
        cls.fhir = FhirContext()

    @classmethod
    def tearDownClass(cls):
        cls.fhir.close()

    # ---- what it is ---------------------------------------------------------------------------
    def test_version_and_guides(self):
        version = self.fhir.version()
        self.assertEqual(version["fhirVersion"], "4.0.1")
        self.assertEqual(version["functions"], agentfhir.FUNCTIONS)
        self.assertIn("cql", self.fhir.guide())
        self.assertIn("FHIRPath", self.fhir.guide("fhirpath"))
        with self.assertRaisesRegex(FhirError, "no guide nope"):
            self.fhir.guide("nope")

    # ---- one resource -------------------------------------------------------------------------
    def test_fhirpath(self):
        self.assertEqual(self.fhir.fhirpath("name.given.first() + ' ' + name.family.first()", PATIENT), ["Ann Lee"])
        self.assertEqual(self.fhir.fhirpath("name", PATIENT), [{"family": "Lee", "given": ["Ann"]}])
        self.assertEqual(self.fhir.fhirpath("birthDate", PATIENT), ["1980-02-28"])
        self.assertEqual(self.fhir.fhirpath("birthDate < @1990-01-01", PATIENT), [True])
        self.assertEqual(self.fhir.fhirpath("name.where(use = 'old')", PATIENT), [])
        self.assertEqual(self.fhir.fhirpath("1 + 2.5"), [3.5])          # an expression that reads no resource
        with self.assertRaisesRegex(FhirError, "no element HumanName.nmae"):
            self.fhir.fhirpath("name.nmae", PATIENT)
        with self.assertRaises(FhirError) as syntax:
            self.fhir.fhirpath("name.(", PATIENT)
        self.assertEqual(syntax.exception.diagnostics[0].lang, "fhirpath")

    def test_validate(self):
        valid = self.fhir.validate(PATIENT)
        self.assertIsInstance(valid, Outcome)
        self.assertTrue(valid.ok)
        self.assertTrue(valid)
        self.assertIs(valid.raise_for_errors(), valid)
        invalid = self.fhir.validate({"resourceType": "Patient", "gender": "florp"})
        self.assertFalse(invalid)
        self.assertEqual(len(invalid.errors), 1)
        self.assertRegex(invalid.messages()[0], r"^Patient.gender: error: code `florp` not in required value set")
        with self.assertRaises(FhirError) as raised:
            invalid.raise_for_errors()
        self.assertEqual(raised.exception.outcome["resourceType"], "OperationOutcome")

    def test_validate_against_a_profile_of_the_project(self):
        no_birth_date = {"resourceType": "Patient", "gender": "female"}
        for named in ("AdultPatient", "http://example.org/StructureDefinition/AdultPatient"):
            outcome = self.fhir.validate(no_birth_date, named, project={"p.fsh": PROFILE})
            self.assertEqual(outcome.errors[0]["expression"], ["Patient.birthDate"], named)
        self.assertTrue(self.fhir.validate(PATIENT, "AdultPatient", project={"p.fsh": PROFILE}).ok)
        with self.assertRaises(FhirError) as unknown:
            self.fhir.validate(PATIENT, "http://example.org/StructureDefinition/Nope")
        self.assertIsNotNone(unknown.exception.outcome)

    def test_decompile_and_compile_are_inverse(self):
        text = self.fhir.decompile(PATIENT)
        self.assertTrue(text.startswith("Instance: ann\nInstanceOf: Patient"))
        self.assertEqual(self.fhir.fsh(text), [PATIENT])
        structure_map = self.fhir.compile({"p2p.map": MAP}).resource("StructureMap")
        self.assertEqual(self.fhir.compile({"again.map": self.fhir.decompile(structure_map)}).resources, [structure_map])
        view = self.fhir.compile({"pts.sof": VIEWS["pts.sof"]}).resource("ViewDefinition")
        self.assertIn("FROM Patient", self.fhir.decompile(view))
        value_set = {"resourceType": "ValueSet", "compose": {"include": [{"system": "http://loinc.org", "concept": [{"code": "4548-4"}]}]}}
        self.assertEqual(self.fhir.decompile(value_set, "vcl"), "(http://loinc.org)4548-4")
        library = self.fhir.compile({"A1c.cql": CQL}).resource("Library")
        self.assertEqual(self.fhir.decompile(library), CQL)
        with self.assertRaisesRegex(FhirError, "written as fsh, fml, sof, vcl or cql"):
            self.fhir.decompile(PATIENT, "xml")

    def test_transform(self):
        self.assertEqual(self.fhir.transform(MAP, PATIENT), {"resourceType": "Patient", "birthDate": "1980-02-28", "gender": "female"})
        with self.assertRaises(FhirError) as misspelt:
            self.fhir.transform(MAP.replace("tgt.gender", "tgt.gendr"), PATIENT)
        self.assertIn("gendr", str(misspelt.exception))
        self.assertEqual(misspelt.exception.diagnostics[0].line, 7)

    def test_operation_and_expand(self):
        value_set = self.fhir.operation("$expand", inputs={"url": "http://hl7.org/fhir/ValueSet/administrative-gender"})
        self.assertEqual([c["code"] for c in value_set["expansion"]["contains"]], ["male", "female", "other", "unknown"])
        self.assertEqual([c["code"] for c in self.fhir.expand("http://hl7.org/fhir/ValueSet/administrative-gender")],
                         ["male", "female", "other", "unknown"])
        self.assertEqual(self.fhir.expand("(http://hl7.org/fhir/administrative-gender)(female;male)"),
                         [{"system": "http://hl7.org/fhir/administrative-gender", "code": "female", "display": "Female"},
                          {"system": "http://hl7.org/fhir/administrative-gender", "code": "male", "display": "Male"}])
        with self.assertRaises(FhirError):
            self.fhir.operation("$nope")

    # ---- a project ----------------------------------------------------------------------------
    def test_fsh_and_its_errors(self):
        resources = self.fhir.fsh(PROFILE)
        self.assertEqual([(r["resourceType"], r["url"]) for r in resources],
                         [("StructureDefinition", "http://example.org/StructureDefinition/AdultPatient")])
        self.assertEqual(self.fhir.fsh(PROFILE, canonical="http://clinic.example/fhir")[0]["url"],
                         "http://clinic.example/fhir/StructureDefinition/AdultPatient")
        with self.assertRaises(FhirError) as raised:
            self.fhir.fsh("Profile: P\nParent: Patient\n* nmae 1..1\n")
        problem = raised.exception.diagnostics[0]
        self.assertEqual((problem.source, problem.line, problem.column, problem.severity), ("input.fsh", 3, 3, "error"))
        self.assertIn("`nmae` is not an element of Patient (did you mean `name`?)", problem.message)
        self.assertTrue(str(problem).startswith("input.fsh:3:3: error: "))
        # an example that breaks its profile, with the profile it instantiates given as the project
        with self.assertRaisesRegex(FhirError, "Patient.birthDate: minimum required = 1"):
            self.fhir.fsh("Instance: bo\nInstanceOf: AdultPatient\n* gender = #male\n", project={"p.fsh": PROFILE})
        # the answer is what the TEXT defines: the project's own definitions are not handed back with it
        made = self.fhir.fsh("Instance: bo\nInstanceOf: AdultPatient\n* birthDate = \"1990-01-01\"\n", project={"p.fsh": PROFILE})
        self.assertEqual([(r["resourceType"], r["id"]) for r in made], [("Patient", "bo")])
        self.assertEqual(made[0]["meta"]["profile"], ["http://example.org/StructureDefinition/AdultPatient"])
        self.assertEqual(self.fhir.fsh("Alias: $L = http://loinc.org\n"), [])

    def test_compile_and_check(self):
        project = {"p.fsh": PROFILE, "A1c.cql": CQL, "p2p.map": MAP,
                   "sexes.vcl": "(http://hl7.org/fhir/administrative-gender)(female;male)", **VIEWS}
        compiled = self.fhir.compile(project)
        self.assertIsInstance(compiled, Compiled)
        self.assertEqual(sorted(r["resourceType"] for r in compiled),
                         ["Library", "StructureDefinition", "StructureMap", "ValueSet", "ViewDefinition", "ViewDefinition"])
        self.assertEqual(len(compiled), 6)
        self.assertTrue(compiled.ok)
        self.assertEqual(compiled.resource("ViewDefinition", "pts")["resource"], "Patient")
        with self.assertRaises(KeyError):
            compiled.resource("ViewDefinition")
        broken = {"p.fsh": PROFILE + "\nInstance: bo\nInstanceOf: AdultPatient\n* gender = #male\n"}
        unchecked = self.fhir.compile(broken, check=False)
        self.assertFalse(unchecked.ok)
        self.assertEqual(len(unchecked.resources), 2)
        problems = self.fhir.check(broken)
        self.assertEqual([(d.source, d.line) for d in problems], [("p.fsh", 5)])
        self.assertIsInstance(problems[0], Diagnostic)
        with self.assertRaises(FhirError) as raised:
            self.fhir.compile(broken)
        self.assertEqual(len(raised.exception.result.resources), 2)
        self.assertEqual(self.fhir.check({"p.fsh": PROFILE}), [])

    def test_elm(self):
        elm = self.fhir.elm(CQL)
        self.assertEqual(elm["library"]["identifier"], {"id": "A1c", "version": "1.0"})
        with self.assertRaises(FhirError) as raised:
            self.fhir.elm(CQL.replace("Last(", "Lst("), name="A1c.cql")
        problem = raised.exception.diagnostics[0]
        self.assertEqual((problem.source, problem.line, problem.column), ("A1c.cql", 5, 18))
        self.assertIsNone(self.fhir.elm(CQL.replace("Last(", "Lst("), check=False))
        uses = "library Uses\nusing FHIR version '4.0.1'\ninclude A1c version '1.0' called A\ncontext Patient\ndefine X: A.\"Above 9\"\n"
        self.assertIn("library", self.fhir.elm(uses, project={"A1c.cql": CQL}))

    def test_cql_over_data(self):
        table = self.fhir.cql(CQL, DATA)
        self.assertIsInstance(table, Table)
        self.assertEqual((table.kind, table.columns), ("patients", ["patient", "Latest", "Above 9"]))
        self.assertEqual(table.rows, [{"patient": "ann", "Latest": "Observation/a1", "Above 9": True}])
        self.assertEqual(table.column("Above 9"), [True])
        self.assertEqual(len(table), 1)
        self.assertEqual(table[0]["patient"], "ann")
        lower = dict(OBSERVATION, valueQuantity=dict(OBSERVATION["valueQuantity"], value=6.1))
        self.assertEqual(self.fhir.cql(CQL, [PATIENT, lower]).column("Above 9"), [False])
        self.assertEqual(self.fhir.cql(CQL, DATA, entry="Above 9").columns, ["patient", "Above 9"])
        self.assertEqual(self.fhir.query("cql", "AgeInYearsAt(@2026-01-01)", data=DATA).rows, [{"patient": "ann", "Query": 45}])
        with self.assertRaises(KeyError):
            table.column("Nope")

    def test_cql_parameters_are_python_values_or_cql_text(self):
        library = ("library P\nusing FHIR version '4.0.1'\ninclude FHIRHelpers version '4.0.1'\nparameter Threshold Decimal default 9.0\n"
                   "parameter \"As Of\" Date\nparameter Period Interval<Date>\n"
                   "context Patient\ndefine \"Above\": exists([Observation] O where (O.value as Quantity).value > Threshold)\n"
                   "define \"Age\": AgeInYearsAt(\"As Of\")\ndefine \"Days\": difference in days between start of Period and end of Period\n")
        self.assertEqual(self.fhir.cql(library, DATA, entry="Above").column("Above"), [True])
        # a CQL expression as text, as ever
        self.assertEqual(self.fhir.cql(library, DATA, entry="Above", parameters={"Threshold": "10.0"}).column("Above"), [False])
        # Python values: a number, a date, a tuple of two for an Interval
        answered = self.fhir.cql(library, DATA, parameters={"Threshold": 10, "As Of": datetime.date(2026, 1, 1),
                                                           "Period": (datetime.date(2025, 1, 1), datetime.date(2025, 12, 31))})
        self.assertEqual(answered.rows, [{"patient": "ann", "Above": False, "Age": 45, "Days": 364}])
        with self.assertRaisesRegex(TypeError, "CQL parameter 'Threshold' is a number, a boolean, a date"):
            self.fhir.cql(library, DATA, parameters={"Threshold": object()})

    def test_python_values_as_cql_writes_them(self):
        from agentfhir.context import cql_literal
        east = datetime.timezone(datetime.timedelta(hours=-5))
        for value, written in [(8, "8"), (8.0, "8.0"), (1e-7, "0.0000001"), (decimal.Decimal("9.50"), "9.50"), (True, "true"), (None, "null"),
                               (datetime.date(2026, 1, 1), "@2026-01-01"),
                               (datetime.datetime(2026, 1, 1, 12, 30, 5, 120000), "@2026-01-01T12:30:05.120"),
                               (datetime.datetime(2026, 1, 1, 12, tzinfo=datetime.timezone.utc), "@2026-01-01T12:00:00.000Z"),
                               (datetime.datetime(2026, 1, 1, 12, tzinfo=east), "@2026-01-01T12:00:00.000-05:00"),
                               (datetime.time(8, 30), "@T08:30:00.000"), ((1, 3), "Interval[1, 3]"), ([1, 2], "{ 1, 2 }"), ("it's", "'it\\'s'")]:
            self.assertEqual(cql_literal(value), written, repr(value))

    def test_cql_over_one_patient(self):
        other = dict(PATIENT, id="bob")
        self.assertEqual(self.fhir.cql(CQL, DATA + [other]).column("patient"), ["ann", "bob"])
        self.assertEqual(self.fhir.cql(CQL, DATA + [other], over="Patient/bob").rows, [{"patient": "bob", "Latest": None, "Above 9": None}])

    def test_a_tables_rows_read_in_the_columns_order(self):
        table = self.fhir.view("SELECT id, name.family.first() AS family, birthDate AS born FROM Patient", DATA)
        self.assertEqual(table.columns, ["id", "family", "born"])
        self.assertEqual([list(row) for row in table.rows], [["id", "family", "born"]])
        self.assertEqual(list(self.fhir.cql(CQL, DATA).rows[0]), ["patient", "Latest", "Above 9"])
        # what a row holds besides its columns comes after them
        self.assertEqual(list(Table({"columns": ["b", "a"], "rows": [{"a": 1, "b": 2, "z": 3, "c": 4}]}).rows[0]), ["b", "a", "z", "c"])

    def test_a_source_error_says_where_in_every_language(self):
        mistakes = {
            "fhirpath": (lambda: self.fhir.fhirpath("name.given.", PATIENT), "1:11: error: the expression ends after `.`"),
            "cql": (lambda: self.fhir.cql(CQL.replace("Last(", "Lst("), DATA), "A1c.cql:5:18: error: in define \"Latest\": unknown function 'Lst' (did you mean `Last`?)"),
            "cql element": (lambda: self.fhir.cql(CQL + 'define "G": Patient.gendr\n', DATA),
                            "A1c.cql:7:21: error: in define \"G\": Patient has no element 'gendr' (did you mean `gender`?)"),
            "fsh": (lambda: self.fhir.fsh("Profile: P\nParent: Patient\n* nmae 1..1\n"),
                    "input.fsh:3:3: error: profile: P: `nmae` is not an element of Patient (did you mean `name`?)"),
            "fml": (lambda: self.fhir.transform(MAP.replace("tgt.gender", "tgt.gendr"), PATIENT),
                    "map:7:22: error: `gendr` is not an element of Patient (did you mean `gender`?)"),
            "fml syntax": (lambda: self.fhir.transform(MAP.replace("as g ->", "as g =>"), PATIENT), "map:7:19: error: unexpected `=`"),
            "vcl": (lambda: self.fhir.expand("(http://hl7.org/fhir/administrative-gender)(female;"), "1:51: error: the expression ends after `;`"),
            "view": (lambda: self.fhir.view("SELECT id, gendr FROM Patient", DATA), "1:12: error: no element Patient.gendr (did you mean `gender`?)"),
            "view syntax": (lambda: self.fhir.view("SELECT id, FROM Patient", DATA), "1:12: error: unexpected `FROM`"),
        }
        for language, (mistake, said) in mistakes.items():
            with self.assertRaises(agentfhir.FhirSourceError, msg=language) as raised:
                mistake()
            self.assertEqual(str(raised.exception), said, language)
            self.assertEqual(str(raised.exception.diagnostics[0]), said, language)

    def test_run_and_explain(self):
        project = Project({"A1c.cql": CQL})
        self.assertEqual(self.fhir.run("A1c.cql", project=project, data=DATA).rows[0]["Above 9"], True)
        explained = self.fhir.explain("A1c.cql", "ann", project=project, data=DATA, entry="Above 9")
        self.assertEqual((explained["value"], explained["uses"][0]["define"]), (True, "Latest"))
        with self.assertRaisesRegex(FhirError, "no file nope.cql in the project"):
            self.fhir.run("nope.cql", project=project, data=DATA)

    def test_views_tables_and_data_frames(self):
        view = self.fhir.view("SELECT id, name.family.first() AS family, birthDate FROM Patient", DATA)
        self.assertEqual(view.rows, [{"id": "ann", "family": "Lee", "birthDate": "1980-02-28"}])
        joined = self.fhir.sql("SELECT o.id, p.family, o.value FROM obs o JOIN pts p ON p.id = o.patient", project=VIEWS, data=DATA)
        self.assertEqual((joined.columns, joined.rows), (["id", "family", "value"], [{"id": "a1", "family": "Lee", "value": 9.4}]))
        try:
            import pandas
        except ImportError:
            self.skipTest("pandas is not installed")
        frame = joined.to_pandas()
        self.assertIsInstance(frame, pandas.DataFrame)
        self.assertEqual(list(frame.columns), ["id", "family", "value"])
        self.assertEqual(frame.to_dict("records"), [{"id": "a1", "family": "Lee", "value": 9.4}])
        # no rows is a frame with the view's columns
        empty = self.fhir.view("SELECT id FROM Encounter", DATA).to_pandas()
        self.assertEqual((list(empty.columns), len(empty)), (["id"], 0))

    def test_search(self):
        found = self.fhir.search("Observation?code=4548-4", DATA)
        self.assertEqual(found.column("resource"), ["Observation/a1"])
        self.assertEqual(found.rows[0]["json"]["id"], "a1")
        self.assertEqual(len(self.fhir.search("Observation?code=nope", DATA)), 0)

    # ---- projects and data in other forms -------------------------------------------------------
    def test_a_project_that_is_a_directory_and_data_on_disk(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = pathlib.Path(tmp)
            (root / "project").mkdir()
            (root / "data").mkdir()
            (root / "project" / "p.fsh").write_text("Profile: P1\nParent: Patient\n")
            (root / "data" / "Patient-ann.json").write_text(json.dumps(PATIENT))
            self.assertEqual([r["id"] for r in self.fhir.compile(root / "project")], ["P1"])
            (root / "project" / "q.fsh").write_text("Profile: P2\nParent: Patient\n")
            self.assertEqual(sorted(r["id"] for r in self.fhir.compile(Project(directory=root / "project"))), ["P1", "P2"])
            self.assertEqual(self.fhir.view("SELECT id FROM Patient", root / "data").rows, [{"id": "ann"}])
            self.assertEqual(self.fhir.view("SELECT id FROM Patient", str(root / "data")).rows, [{"id": "ann"}])
            with self.assertRaisesRegex(FhirError, "does not exist"):
                self.fhir.view("SELECT id FROM Patient", root / "nope")
            with self.assertRaisesRegex(ValueError, "takes its files from the directory"):
                self.fhir.cql(CQL, DATA, project=root / "project")

    def test_data_in_every_form(self):
        bundle = {"resourceType": "Bundle", "type": "collection", "entry": [{"resource": PATIENT}]}
        for data in (PATIENT, [PATIENT], (PATIENT,), bundle):
            self.assertEqual(self.fhir.view("SELECT id FROM Patient", data).rows, [{"id": "ann"}])

    def test_what_a_project_may_not_be(self):
        with self.assertRaisesRegex(ValueError, "files or a directory, not both"):
            Project({"a.fsh": PROFILE}, directory=".")
        with self.assertRaisesRegex(FhirError, "is not a file name inside the project"):
            self.fhir.compile({"../x.fsh": PROFILE})
        with self.assertRaisesRegex(FhirError, "the project is FHIR 5.0.0 and this process reads FHIR 4.0.1"):
            self.fhir.compile({"sushi-config.yaml": "id: x\ncanonical: http://x.org\nfhirVersion: 5.0.0\nversion: 1.0.0\n"})

    # ---- writing: stage, commit, write ----------------------------------------------------------
    def test_stage_then_commit_and_the_trail(self):
        with tempfile.TemporaryDirectory() as tmp:
            store = pathlib.Path(tmp) / "clinic.db"
            staged = self.fhir.stage(DATA, data=store)
            self.assertIsInstance(staged, Stage)
            self.assertTrue(staged.ok)
            self.assertEqual(staged.of("create"), ["Patient/ann", "Observation/a1"])
            self.assertEqual(len(self.fhir.search("Patient", store)), 0, "nothing is written until commit")
            written = staged.commit("first load", agent="intake desk")
            self.assertIsInstance(written, Commit)
            self.assertEqual(written.versions, ["Patient/ann/_history/1", "Observation/a1/_history/1"])
            self.assertTrue(written.provenance.startswith("Provenance/"))
            self.assertEqual((written.reason, written.agent), ("first load", "intake desk"))
            # the same resources again differ in nothing: no stage, and nothing to commit
            again = self.fhir.stage(DATA, data=store)
            self.assertIsNone(again.id)
            self.assertEqual(again.of("unchanged"), ["Patient/ann", "Observation/a1"])
            with self.assertRaisesRegex(FhirError, "nothing to commit"):
                again.commit()
            # a change said as the FSH rules that change
            change = self.fhir.stage(fsh="Instance: Observation/a1\n* status = #amended\n* valueQuantity = 9.1 '%'", data=store)
            self.assertEqual(change.changes[0]["changed"], ['status: "final" → "amended"', "valueQuantity.value: 9.4 → 9.1"])
            self.assertEqual(change.commit("corrected against the lab's report").versions, ["Observation/a1/_history/2"])
            trail = self.fhir.sql("SELECT type, id, versionId, agent, reason FROM trail ORDER BY type, id, versionId", data=store)
            self.assertEqual([(r["type"], r["id"], r["versionId"], r["agent"], r["reason"]) for r in trail.rows],
                             [("Observation", "a1", 1, "intake desk", "first load"),
                              ("Observation", "a1", 2, "fhir-api", "corrected against the lab's report"),
                              ("Patient", "ann", 1, "intake desk", "first load")])

    def test_write_is_stage_and_commit_and_refuses_whole(self):
        with tempfile.TemporaryDirectory() as tmp:
            store = pathlib.Path(tmp) / "clinic.db"
            bad = dict(OBSERVATION, id="a2", status="finl")
            with self.assertRaisesRegex(FhirError, r"Observation/a2: Observation.status: code `finl` not in required value set"):
                self.fhir.write([PATIENT, bad], data=store, reason="load")
            self.assertEqual(len(self.fhir.search("Patient", store)), 0, "one error and nothing is written")
            self.assertEqual(self.fhir.raw.stage(str(store), drop="all")["stages"], [], "the refused stage was dropped")
            written = self.fhir.write([PATIENT, OBSERVATION], data=store, reason="load")
            self.assertEqual(len(written), 2)
            self.assertEqual(len(self.fhir.write(PATIENT, data=store)), 0)
            # a check only: the same answer, nothing kept
            check = self.fhir.stage(bad, data=store, keep=False)
            self.assertFalse(check.ok)
            self.assertIsNone(check.id)
            self.assertIn("did you mean `final`?", check.errors[0])
            # a profile of the project is what an instance written in FSH is held to
            with self.assertRaisesRegex(FhirError, "birthDate"):
                self.fhir.write(fsh="Instance: bo\nInstanceOf: AdultPatient\n* gender = #male", data=store, project={"p.fsh": PROFILE})
            with self.assertRaisesRegex(FhirError, "give one of `resources`, `fsh`"):
                self.fhir.stage(data=store)

    # ---- typed models -------------------------------------------------------------------------
    def test_a_model_object_goes_in_as_the_json_it_writes(self):
        class Pydantic2:                                   # what pydantic 2 models offer
            def model_dump_json(self, **options):
                self.options = options
                return json.dumps(PATIENT)

            @classmethod
            def model_validate(cls, resource):
                made = cls()
                made.read = resource
                return made

        class Pydantic1:                                   # what pydantic 1 models offer
            def json(self):
                return json.dumps(PATIENT)

            def dict(self):
                return PATIENT

            @classmethod
            def parse_obj(cls, resource):
                made = cls()
                made.read = resource
                return made

        class Fhirclient:                                  # what fhirclient's models offer
            def __init__(self, jsondict=None):
                self.read = jsondict

            def as_json(self):
                return PATIENT

        model = Pydantic2()
        self.assertEqual(plain(model), PATIENT)
        self.assertEqual(model.options, {"exclude_none": True, "by_alias": True})
        for model in (Pydantic2(), Pydantic1(), Fhirclient()):
            self.assertEqual(plain({"resource": model, "list": [model]}), {"resource": PATIENT, "list": [PATIENT]})
            self.assertEqual(self.fhir.fhirpath("name.family", model), ["Lee"])
            self.assertTrue(self.fhir.validate(model).ok)
            self.assertEqual(self.fhir.view("SELECT id FROM Patient", [model]).rows, [{"id": "ann"}])
            self.assertEqual(self.fhir.view("SELECT id FROM Patient", model).rows, [{"id": "ann"}])
            self.assertEqual(typed(type(model), {"resourceType": "Patient"}).read, {"resourceType": "Patient"})
            self.assertEqual(self.fhir.transform(MAP, model, model=type(model)).read, {"resourceType": "Patient", "birthDate": "1980-02-28", "gender": "female"})
        self.assertEqual([m.read["id"] for m in typed(Fhirclient, [PATIENT, PATIENT])], ["ann", "ann"])
        import datetime
        import decimal
        self.assertEqual(plain({"when": datetime.date(1980, 2, 28), "value": decimal.Decimal("7.20"), "count": decimal.Decimal("3"),
                                "where": pathlib.PurePosixPath("a/b")}),
                         {"when": "1980-02-28", "value": 7.2, "count": 3, "where": "a/b"})
        with self.assertRaisesRegex(TypeError, "object is not FHIR JSON"):
            plain(object())

    def test_fhir_resources_models(self):
        try:
            from fhir.resources.R4B.patient import Patient
        except ImportError:
            self.skipTest("fhir.resources is not installed")
        ann = Patient(id="ann", gender="female", birthDate="1980-02-28", name=[{"family": "Lee", "given": ["Ann"]}])
        self.assertEqual(plain(ann), PATIENT)
        self.assertEqual(self.fhir.fhirpath("name.given", ann), ["Ann"])
        self.assertTrue(self.fhir.validate(ann).ok)
        copy = self.fhir.transform(MAP, ann, model=Patient)
        self.assertIsInstance(copy, Patient)
        self.assertEqual(copy.birthDate.isoformat(), "1980-02-28")
        made = self.fhir.fsh('Instance: bo\nInstanceOf: Patient\n* birthDate = "1990-01-01"\n', model=Patient)
        self.assertEqual([(type(m).__name__, m.id) for m in made], [("Patient", "bo")])
        with tempfile.TemporaryDirectory() as tmp:
            self.assertEqual(self.fhir.write(ann, data=pathlib.Path(tmp) / "s.db").versions, ["Patient/ann/_history/1"])

    # ---- many resources in one call; data given once --------------------------------------------
    def test_one_call_for_many_resources(self):
        patients = [dict(PATIENT, id="p%d" % i, name=[{"family": "Lee%d" % i}]) for i in range(50)]
        self.assertEqual(self.fhir.fhirpath_each("name.family", patients), [["Lee%d" % i] for i in range(50)])
        self.assertEqual(self.fhir.fhirpath_each("name.family", []), [])
        # a Bundle's entries are its resources; a tuple or a generator is a list
        bundle = {"resourceType": "Bundle", "type": "collection", "entry": [{"resource": p} for p in patients[:3]]}
        self.assertEqual(self.fhir.fhirpath_each("id", bundle), [["p0"], ["p1"], ["p2"]])
        self.assertEqual(self.fhir.fhirpath_each("id", (p for p in patients[:2])), [["p0"], ["p1"]])
        # each answer is what the call for one gives
        mixed = [PATIENT, dict(PATIENT, gender="florp"), dict(PATIENT, birthDate="1980-02-30")]
        each = self.fhir.validate_each(mixed)
        self.assertEqual([o.ok for o in each], [True, False, False])
        self.assertEqual([o.messages() for o in each], [self.fhir.validate(r).messages() for r in mixed])
        held = self.fhir.validate_each([PATIENT, {"resourceType": "Patient"}], "AdultPatient", project={"p.fsh": PROFILE})
        self.assertEqual([o.ok for o in held], [True, False])
        with self.assertRaisesRegex(FhirError, "`resource` \\(one\\) or `resources`"):
            self.fhir.raw.fhirpath("id", resource=PATIENT, resources=[PATIENT])
        with self.assertRaisesRegex(FhirError, "resource 1 does not read as FHIR"):
            self.fhir.fhirpath_each("id", [PATIENT, {"resourceType": "Nope"}])

    def test_data_loaded_once_is_any_calls_data(self):
        with self.fhir.load(DATA) as people:
            self.assertIsInstance(people, Data)
            self.assertEqual((len(people), people.count, repr(people)), (2, 2, "Data(2 resources)"))
            self.assertIs(self.fhir.load(people), people)
            self.assertEqual(self.fhir.view("SELECT id FROM Patient", people).rows, [{"id": "ann"}])
            self.assertEqual(self.fhir.cql(CQL, people).rows, self.fhir.cql(CQL, DATA).rows)
            self.assertEqual(self.fhir.search("Observation?code=4548-4", people).column("resource"), ["Observation/a1"])
            self.assertEqual(self.fhir.sql("SELECT p.family, o.value FROM obs o JOIN pts p ON p.id = o.patient", project=VIEWS, data=people).rows,
                             [{"family": "Lee", "value": 9.4}])
            # other data in between does not disturb it
            self.assertEqual(self.fhir.view("SELECT id FROM Patient", [dict(PATIENT, id="bo")]).rows, [{"id": "bo"}])
            self.assertEqual(self.fhir.view("SELECT id FROM Patient", people).rows, [{"id": "ann"}])
        self.assertEqual(repr(people), "Data(closed)")
        with self.assertRaisesRegex(FhirError, "the data was closed"):
            self.fhir.view("SELECT id FROM Patient", people)
        # a place is opened once; it has no count
        with tempfile.TemporaryDirectory() as tmp:
            (pathlib.Path(tmp) / "ann.json").write_text(json.dumps(PATIENT), encoding="utf-8")
            folder = self.fhir.load(tmp)
            self.assertIsNone(folder.count)
            with self.assertRaises(TypeError):
                len(folder)
            self.assertEqual(self.fhir.view("SELECT id FROM Patient", folder).rows, [{"id": "ann"}])
            self.assertEqual(self.fhir.search("Patient?gender=female", folder).column("resource"), ["Patient/ann"])
            folder.close()
        with self.assertRaisesRegex(FhirError, "does not exist|not a directory|cannot"):
            self.fhir.load("/nonexistent/place")

    def test_loaded_data_is_one_process_s(self):
        with FhirContext() as other:
            theirs = other.load(DATA)
            # asked of another process, the key names nothing there
            with self.assertRaisesRegex(FhirError, "no data is loaded as"):
                self.fhir.raw.query("view", "SELECT id FROM Patient", data=theirs._argument(other._raws[0]))
            # the process gone, the data is given again at the next call that names it
            other._server._process.kill()
            other._server._process.wait()
            self.assertEqual(other.view("SELECT id FROM Patient", theirs).rows, [{"id": "ann"}])

    def test_how_answers_show(self):
        table = self.fhir.view("SELECT id, name.family.first() AS family FROM Patient", [dict(PATIENT, id="p%d" % i) for i in range(25)])
        shown = table._repr_html_()
        self.assertIn("<th>id</th><th>family</th>", shown)
        self.assertEqual(shown.count("<tr>"), 21)                   # the header and twenty rows
        self.assertIn("5 more rows (25 in all)", shown)
        self.assertIn("&lt;b&gt;", Table({"columns": ["a"], "rows": [{"a": "<b>"}]})._repr_html_())
        self.assertEqual(str(self.fhir.validate(PATIENT)), "valid")
        bad = self.fhir.validate(dict(PATIENT, gender="florp"))
        self.assertTrue(str(bad).startswith("Patient.gender: error: code `florp`"))
        self.assertIn("<li>Patient.gender: error", bad._repr_html_())
        self.assertRegex(repr(self.fhir), r"FhirContext\(FHIR 4\.0\.1, running\)")

    # ---- the plain functions, and calls from several threads ------------------------------------
    def test_a_resource_as_json_text_or_a_file(self):
        with tempfile.TemporaryDirectory() as d:
            file = pathlib.Path(d) / "ann.json"
            file.write_text(json.dumps(PATIENT), encoding="utf-8")
            self.assertEqual(self.fhir.fhirpath("name.family", json.dumps(PATIENT)), ["Lee"])
            self.assertEqual(self.fhir.fhirpath("name.family", file), ["Lee"])
            self.assertTrue(self.fhir.validate(file).ok)
            self.assertTrue(self.fhir.validate(json.dumps(PATIENT).encode("utf-8")).ok)
            self.assertEqual(self.fhir.fhirpath_each("id", [PATIENT, json.dumps(OBSERVATION), file]), [["ann"], ["a1"], ["ann"]])
            self.assertEqual([o.ok for o in self.fhir.validate_each((file, PATIENT))], [True, True])
            self.assertIn("Instance:", self.fhir.decompile(file))
        with self.assertRaisesRegex(FhirError, "a resource is FHIR JSON .* not the text 'ann.json'"):
            self.fhir.validate("ann.json")
        with self.assertRaisesRegex(FhirError, "the resource is not JSON"):
            self.fhir.validate('{"resourceType": ')

    def test_what_was_not_read_is_a_warning_at_the_caller_s_line(self):
        zoneless = dict(OBSERVATION, effectiveDateTime="2025-03-01T08:00:00")
        view = "SELECT id, effective.ofType(dateTime) AS at FROM Observation"
        with warnings.catch_warnings(record=True) as caught:
            warnings.simplefilter("always")
            table = self.fhir.view(view, [zoneless])
            self.fhir.view("SELECT id FROM Observation", [zoneless])       # a view that does not read it says nothing
            self.fhir.view(view, [OBSERVATION])
        self.assertEqual(table.rows, [{"id": "a1", "at": None}])
        self.assertEqual(len(caught), 1)
        self.assertIs(caught[0].category, FhirWarning)
        self.assertRegex(str(caught[0].message), "1 of 1 Observation resources holds a value at `effectiveDateTime` .* a time needs a time zone")
        self.assertEqual(caught[0].filename, __file__)
        self.assertEqual(table.notes, [str(caught[0].message)])
        self.assertEqual(self.fhir.view(view, [OBSERVATION]).notes, [])
        # made an error by whoever wants no such data
        with warnings.catch_warnings():
            warnings.simplefilter("error", FhirWarning)
            with self.assertRaises(FhirWarning):
                self.fhir.view(view, [zoneless])

    def test_a_map_says_what_it_could_not_read_of_its_source(self):
        fml = """/// url = 'http://example.org/StructureMap/born'
/// name = 'born'
uses "http://hl7.org/fhir/StructureDefinition/QuestionnaireResponse" alias QR as source
uses "http://hl7.org/fhir/StructureDefinition/Patient" alias Patient as target
group main(source src : QR, target tgt : Patient) {
  src.item as i where (linkId = 'born') -> tgt.birthDate = (i.answer.value);
}
"""
        def answers(date):
            return {"resourceType": "QuestionnaireResponse", "status": "completed",
                    "item": [{"linkId": "born", "answer": [{"valueDate": date}]}]}
        with warnings.catch_warnings(record=True) as caught:
            warnings.simplefilter("always")
            good = self.fhir.transform(fml, answers("1950-05-01"))
            bad = self.fhir.transform(fml, answers("01/05/1950"))
        self.assertEqual(good, {"resourceType": "Patient", "birthDate": "1950-05-01"})
        self.assertEqual(bad, {"resourceType": "Patient"})
        self.assertEqual(len(caught), 1)
        self.assertIs(caught[0].category, FhirWarning)
        self.assertEqual(str(caught[0].message),
                         'the source\'s item[0].answer[0].valueDate ("01/05/1950") not read: '
                         'not a valid value, or not an element of QuestionnaireResponse in FHIR R4')
        self.assertEqual(caught[0].filename, __file__)

    def test_one_answer_a_resource_of_a_list_a_bundle_among_them(self):
        bundle = {"resourceType": "Bundle", "type": "collection", "entry": [{"resource": PATIENT}, {"resource": PATIENT}]}
        self.assertEqual(len(self.fhir.validate_each([PATIENT, bundle, PATIENT])), 3)
        self.assertEqual(len(self.fhir.fhirpath_each("id", [bundle, PATIENT])), 2)

    def test_a_table_as_csv(self):
        table = self.fhir.view("SELECT id, name.given AS given, birthDate AS born, name.family.first() AS family FROM Patient",
                               [PATIENT, {"resourceType": "Patient", "id": "bo", "name": [{"family": 'O"Hara, Bo'}]}])
        self.assertEqual(table.to_csv(), 'id,given,born,family\nann,Ann,1980-02-28,Lee\nbo,,,"O""Hara, Bo"\n')
        # a cell that is a list or an object is its JSON text
        nested = Table({"columns": ["id", "codes", "q"], "rows": [{"id": "a", "codes": ["x", "y"], "q": {"value": 1}}, {"id": "b"}]})
        self.assertEqual(nested.to_csv(), 'id,codes,q\na,"[""x"", ""y""]","{""value"": 1}"\nb,,\n')
        with tempfile.TemporaryDirectory() as d:
            self.assertIsNone(table.to_csv(pathlib.Path(d) / "t.csv"))
            self.assertEqual((pathlib.Path(d) / "t.csv").read_text(encoding="utf-8"), table.to_csv())
        try:
            import polars  # noqa: F401
        except ImportError:
            return
        self.assertEqual(table.to_polars().columns, ["id", "given", "born", "family"])

    def test_raw_is_the_table_as_it_is(self):
        self.assertEqual(self.fhir.raw.fhirpath("name.family", resource=PATIENT), {"values": ["Lee"]})
        answer = self.fhir.raw.compile(files={"p.fsh": PROFILE})
        self.assertEqual(sorted(answer), ["diagnostics", "resources"])
        with self.assertRaises(FhirError) as refused:
            self.fhir.raw._call("fhirpath", {"expresion": "name"})
        self.assertEqual(refused.exception.code, -32602)
        with self.assertRaises(FhirError) as unknown:
            self.fhir.raw._call("nope", {})
        self.assertEqual(unknown.exception.code, -32601)

    def test_calls_from_several_threads(self):
        answers = {}

        def ask(i):
            answers[i] = self.fhir.fhirpath("name.family.first() + '%d'" % i, PATIENT)

        threads = [threading.Thread(target=ask, args=(i,)) for i in range(16)]
        for t in threads:
            t.start()
        for t in threads:
            t.join()
        self.assertEqual(answers, {i: ["Lee%d" % i] for i in range(16)})


class TheProcess(unittest.TestCase):
    """Starting, stopping, another FHIR version, and what goes wrong before a call is answered."""

    def test_a_toolkit_starts_when_it_is_made_and_again_after_close(self):
        fhir = FhirContext()
        self.assertTrue(fhir._server.running)                       # started, and not waited for
        self.assertEqual(fhir.fhirpath("gender", PATIENT), ["female"])
        fhir.close()
        self.assertFalse(fhir._server.running)
        self.assertEqual(repr(fhir), "FhirContext(FHIR 4.0.1, not started)")
        self.assertEqual(fhir.fhirpath("gender", PATIENT), ["female"])
        fhir.close()
        fhir.close()
        late = FhirContext(start=False)                                 # left until the first call
        self.assertFalse(late._server.running)
        self.assertEqual(late.fhirpath("gender", PATIENT), ["female"])
        self.assertTrue(late._server.running)
        late.close()

    def test_a_process_that_dies_is_said_and_started_again(self):
        with FhirContext() as fhir:
            fhir.version()
            fhir._server._process.kill()
            fhir._server._process.wait()
            self.assertEqual(fhir.fhirpath("gender", PATIENT), ["female"])
            process = fhir._server._process
            process.stdout.close()
            with self.assertRaisesRegex(FhirError, "process ended .* it starts again at the next call"):
                fhir.version()
            self.assertEqual(fhir.fhirpath("gender", PATIENT), ["female"])

    def test_a_call_that_is_interrupted_is_not_the_next_call_s_answer(self):
        # Ctrl-C (a notebook's stop button) while the toolkit is answering: its answer, still on
        # its way, was read as the answer to the NEXT call
        many = [dict(PATIENT, id="p%d" % i) for i in range(60000)]
        with FhirContext() as fhir:
            fhir.version()
            before = fhir._server.generation
            timer = threading.Timer(0.2, lambda: os.kill(os.getpid(), signal.SIGINT))
            timer.start()
            try:
                with self.assertRaises(KeyboardInterrupt):
                    fhir.validate_each(many)
            finally:
                timer.cancel()
            # (where the interrupt lands is the machine's: while the request is still being
            # written out nothing is on its way and the process is kept; while it is answering,
            # the process is stopped. Either way the next answer is the next call's.)
            self.assertEqual(fhir.fhirpath("name.family", PATIENT), ["Lee"])
            self.assertIn(fhir._server.generation, (before, before + 1))

    def test_a_call_interrupted_while_it_waits_stops_the_process(self):
        # the same, with the interrupt exactly where it matters: the request sent, the answer awaited
        with FhirContext() as fhir:
            fhir.version()
            before = fhir._server.generation
            process = fhir._server._process
            awaited = process.stdout

            class Interrupted:
                def readline(self):
                    raise KeyboardInterrupt()

                def __getattr__(self, name):
                    return getattr(awaited, name)
            process.stdout = Interrupted()
            with self.assertRaises(KeyboardInterrupt):
                fhir.fhirpath("gender", PATIENT)
            self.assertFalse(fhir._server.running)
            self.assertEqual(fhir.fhirpath("name.family", PATIENT), ["Lee"])       # not "female": that answer is gone
            self.assertEqual(fhir._server.generation, before + 1)

    def test_a_call_may_be_given_so_long(self):
        many = [dict(PATIENT, id="p%d" % i) for i in range(60000)]
        with FhirContext(timeout=120) as fhir:
            self.assertEqual(fhir._server.timeout, 120)
            fhir.version()
            fhir._server.timeout = 0.2
            with self.assertRaisesRegex(FhirError, "validate did not answer within 0.2 s: .* starts again at the next call"):
                fhir.validate_each(many)
            fhir._server.timeout = 120
            self.assertEqual(fhir.fhirpath("name.family", PATIENT), ["Lee"])
        # the wait for the process to start is not a call's time
        with FhirContext(timeout=0.001, start=False) as quick:
            with self.assertRaisesRegex(FhirError, "did not answer within 0.001 s"):
                quick.validate_each(many)

    def test_an_answer_to_another_call_is_refused_and_warnings_are_said(self):
        fake = ("import sys, json\nfor line in sys.stdin:\n    r = json.loads(line)\n"
                "    late = 7 if r['method'] == 'validate' else 0\n"
                "    print(json.dumps({'jsonrpc': '2.0', 'id': r['id'] + late, 'result': {'protocol': %d, 'values': [1]},"
                " 'warnings': ['careful'] if r['method'] == 'fhirpath' else []}), flush=True)\n" % agentfhir.PROTOCOL)
        with tempfile.NamedTemporaryFile("w", suffix=".py", delete=False) as script:
            script.write(fake)
        try:
            with FhirContext(command=[sys.executable, script.name]) as stub:
                with warnings.catch_warnings(record=True) as caught:
                    warnings.simplefilter("always")
                    self.assertEqual(stub.fhirpath("x", PATIENT), [1])
                self.assertEqual([(str(w.message), w.category, w.filename) for w in caught], [("careful", FhirWarning, __file__)])
                with self.assertRaisesRegex(FhirError, "answered another call than validate"):
                    stub.validate(PATIENT)
                self.assertEqual(stub.fhirpath("x", PATIENT), [1])
        finally:
            os.unlink(script.name)

    def test_fhir_r5_is_another_process(self):
        encounter = {"resourceType": "Encounter", "status": "completed", "actualPeriod": {"start": "2025-01-01"}}
        with FhirContext("5.0.0") as r5:
            self.assertEqual(r5.version()["fhirVersion"], "5.0.0")
            self.assertEqual(r5.fhirpath("actualPeriod.start", encounter), ["2025-01-01"])
            self.assertEqual(r5.fsh("Profile: P\nParent: Patient\n")[0]["fhirVersion"], "5.0.0")
        with self.assertRaisesRegex(FhirError, "FHIR version 3.0.2 is not one this toolkit reads|ended"):
            FhirContext("3.0.2").version()

    def test_no_engine_to_start(self):
        environment = dict(os.environ)
        try:
            os.environ["PATH"] = ""
            os.environ.pop("FHIR_API_COMMAND", None)
            if agentfhir._server.bundled_command():
                self.skipTest("this installation carries the executable")
            with self.assertRaisesRegex(FhirEngineNotFound, "no FHIR engine to start"):
                FhirContext().version()
        finally:
            os.environ.clear()
            os.environ.update(environment)
        with self.assertRaisesRegex(FhirEngineNotFound, "could not start the FHIR engine"):
            FhirContext(command=["/nonexistent/fhir-api"]).version()

    def test_the_command_can_be_named(self):
        self.assertEqual(agentfhir.find_command(["x", "y"]), ["x", "y"])
        environment = dict(os.environ)
        try:
            os.environ["FHIR_API_COMMAND"] = "raco fhir-api"
            self.assertEqual(agentfhir.find_command(), ["raco", "fhir-api"])
        finally:
            os.environ.clear()
            os.environ.update(environment)

    def test_a_toolkit_of_another_protocol_is_refused(self):
        fake = "import sys, json\nfor line in sys.stdin:\n    r = json.loads(line)\n    print(json.dumps({'jsonrpc': '2.0', 'id': r['id'], 'result': {'protocol': 99}}), flush=True)\n"
        with tempfile.NamedTemporaryFile("w", suffix=".py", delete=False) as script:
            script.write(fake)
        try:
            with self.assertRaisesRegex(FhirError, "speaks protocol 99 and this package protocol %d" % agentfhir.PROTOCOL):
                FhirContext(command=[sys.executable, script.name]).version()
        finally:
            os.unlink(script.name)


if __name__ == "__main__":
    unittest.main()
