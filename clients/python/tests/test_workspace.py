"""A workspace's tools for an agent loop: `agentfhir.Workspace`.

Runs against the MCP server the package finds (the engine a wheel carries, a standalone build,
or `raco fhir-mcp`); skipped where there is none.
"""
import json
import os
import pathlib
import sys
import tempfile
import threading
import unittest

HERE = pathlib.Path(__file__).resolve().parent
if not os.environ.get("AGENTFHIR_TEST_INSTALLED"):
    sys.path.insert(0, str(HERE.parent / "src"))

from agentfhir import FhirContext, FhirUsageError, ToolResult, Workspace  # noqa: E402
from agentfhir.cli import mcp_command  # noqa: E402

ANN = 'Instance: ann\nInstanceOf: Patient\n* gender = #female\n* birthDate = "1980-02-28"\n* name.family = "Lee"\n'


class Block:
    """A tool-use block as an SDK hands it over: an object with attributes."""

    def __init__(self, id, name, input):
        self.type, self.id, self.name, self.input = "tool_use", id, name, input


@unittest.skipUnless(mcp_command(), "no MCP server here")
class TheWorkspace(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.folder = tempfile.TemporaryDirectory()
        cls.clinic = Workspace.init(os.path.join(cls.folder.name, "clinic"), agent="intake-assistant")

    @classmethod
    def tearDownClass(cls):
        cls.clinic.close()
        cls.folder.cleanup()

    def test_init_makes_the_folder_a_workspace(self):
        made = set(os.listdir(self.clinic.directory))
        self.assertLessEqual({"workspace.yaml", ".mcp.json", "CLAUDE.md", ".gitignore"}, made)
        entry = json.loads(pathlib.Path(self.clinic.directory, ".mcp.json").read_text())["mcpServers"]["fhir"]
        # an MCP client is given the command this package answers to
        self.assertEqual(([entry["command"]] + entry["args"])[-3:], ["mcp", "--workspace", "."])
        self.assertIn("agentfhir", entry["command"])
        self.assertIn("mcp guide workspace", pathlib.Path(self.clinic.directory, "CLAUDE.md").read_text())
        with self.assertRaisesRegex(FhirUsageError, "no such folder"):
            Workspace(os.path.join(self.folder.name, "nowhere"))

    def test_the_tools_as_a_model_takes_them(self):
        names = ["write", "check", "run", "query", "explain", "describe", "apply", "stage", "commit"]
        tools = self.clinic.tools()
        self.assertEqual([t["name"] for t in tools], names)
        for tool in tools:
            self.assertEqual(sorted(tool), ["description", "input_schema", "name"])
            self.assertEqual(tool["input_schema"]["type"], "object")
        functions = self.clinic.tools("openai")
        self.assertEqual(functions[3]["function"]["name"], "query")
        self.assertEqual(functions[3]["function"]["parameters"], tools[3]["input_schema"])
        self.assertIn("annotations", self.clinic.tools("mcp")[0])
        self.assertTrue(self.clinic.reads_only("describe"))
        self.assertFalse(self.clinic.reads_only("commit"))
        with self.assertRaises(FhirUsageError):
            self.clinic.tools("xml")
        # what the server says of itself is what a system prompt wants
        self.assertIn("FHIR workspace", self.clinic.instructions)
        self.assertIn("learn://workspace", self.clinic.instructions)

    def test_a_call_and_its_answer(self):
        wrong = self.clinic.call("write", {"path": "bo.fsh", "text": "Instance: bo\nInstanceOf: Patient\n* gender = #femal\n"})
        self.assertIsInstance(wrong, ToolResult)
        self.assertFalse(wrong.is_error)                               # the file was written; its problem is the answer
        self.assertIn("bo.fsh:3:3 error", wrong.json()["problems"][0])
        self.assertIn("did you mean `female`?", wrong)
        os.remove(os.path.join(self.clinic.directory, "bo.fsh"))
        # a call that fails is an answer the model can read, marked as an error
        failed = self.clinic.call("query", {"language": "fhirpath", "text": "Patient.nmae"})
        self.assertTrue(failed.is_error)
        self.assertIn("did you mean `name`?", failed)
        unknown = self.clinic.call("frobnicate", {})
        self.assertTrue(unknown.is_error)
        self.assertIn("query", unknown.json()["tools"])
        # arguments as the JSON text some APIs hand over
        self.assertEqual(self.clinic.call("describe", '{"ref": "Patient.gender"}').json()[0]["id"], "Patient.gender")

    def test_a_write_names_the_agent(self):
        staged = self.clinic.call("stage", {"fsh": ANN}).json()
        self.assertEqual((staged["errors"], staged["changes"][0]["resource"]), (0, "Patient/ann"))
        written = self.clinic.call("commit", {"stage": staged["stage"], "reason": "intake"}).json()
        self.assertRegex(written["agent"], "^intake-assistant ")
        self.assertEqual(written["written"][0]["version"], "Patient/ann/_history/1")
        found = self.clinic.call("query", {"language": "search", "text": "Patient?gender=female"}).json()
        self.assertEqual(found["rows"], [{"resource": "Patient/ann", "name": "Lee", "birthDate": "1980-02-28", "gender": "female"}])
        # the store is a FHIR store like any other: the Python API reads what the agent wrote
        with FhirContext() as fhir:
            store = os.path.join(self.clinic.directory, "fhir.db")
            self.assertEqual(fhir.sql("SELECT agent, reason FROM trail", data=store).rows, [{"agent": written["agent"], "reason": "intake"}])

    def test_tool_use_blocks_answered(self):
        blocks = [Block("tu_1", "describe", {"ref": "Patient.birthDate"}),
                  {"type": "text", "text": "let me look"},
                  {"type": "tool_use", "id": "tu_2", "name": "query", "input": {"language": "fhirpath", "text": "Patient.nmae"}}]
        answers = self.clinic.answers(blocks)
        self.assertEqual([a["tool_use_id"] for a in answers], ["tu_1", "tu_2"])
        self.assertEqual(answers[0]["type"], "tool_result")
        self.assertNotIn("is_error", answers[0])
        self.assertEqual(json.loads(answers[0]["content"])[0]["id"], "Patient.birthDate")
        self.assertTrue(answers[1]["is_error"])

    def test_only_the_tools_asked_for(self):
        with Workspace(self.clinic.directory, tools=["query", "describe"]) as reader:
            self.assertEqual([t["name"] for t in reader.tools()], ["query", "describe"])
            self.assertTrue(reader.call("commit", {"stage": "latest"}).is_error)
            self.assertLess(len(json.dumps(reader.tools())) * 2, len(json.dumps(self.clinic.tools())))

    def test_a_guide_and_calls_from_threads(self):
        self.assertIn("workspace", self.clinic.read("learn://workspace").lower())
        elements = ["gender", "birthDate", "name", "telecom", "address", "active"]
        answers = [None] * 6

        def ask(i):
            answers[i] = self.clinic.call("describe", {"ref": "Patient." + elements[i]}).json()[0]["id"]
        threads = [threading.Thread(target=ask, args=(i,)) for i in range(6)]
        for t in threads:
            t.start()
        for t in threads:
            t.join()
        self.assertEqual(answers, ["Patient." + e for e in elements])

if __name__ == "__main__":
    unittest.main()
