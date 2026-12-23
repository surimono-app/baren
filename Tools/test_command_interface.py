"""Check the documented native command and the version 1 request protocol.

Set BAREN_NATIVE_CLI to a built `baren` executable. Set BAREN_NATIVE_WASM to a
native build of `baren-wasm` to run the same requests through its stdin and
stdout. The two groups are skipped separately when their executable is absent.
These checks do not replace Web/test_wasi.cjs, which runs an actual module.
"""

import base64
import json
import os
from pathlib import Path
import subprocess
from tempfile import TemporaryDirectory
import unittest

ROOT = Path(__file__).resolve().parents[1]
CLI = os.environ.get("BAREN_NATIVE_CLI")
GUEST = os.environ.get("BAREN_NATIVE_WASM")
SAMPLE = r"\documentclass{baren}\begin{document}\section{One}\label{one}See \ref{one}.\end{document}"
CLASSIC = r"\font\test=cmr10 \test\hbox{AV}\end"


def call(executable, *arguments, stdin=b"", cwd=None):
    return subprocess.run([str(Path(executable).resolve()), *map(str, arguments)], input=stdin,
                          capture_output=True, cwd=cwd, timeout=60)


@unittest.skipUnless(CLI, "Set BAREN_NATIVE_CLI to check the native command")
class NativeCommandTests(unittest.TestCase):
    def setUp(self):
        folder = TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.root = Path(folder.name).resolve()
        (self.root / "main.tex").write_text(SAMPLE, encoding="utf-8")

    def baren(self, *arguments, **options):
        return call(CLI, *arguments, cwd=self.root, **options)

    def failed(self, result, name=""):
        """The wording can change. A location or name the user must find stays."""
        self.assertEqual(result.returncode, 1, result)
        self.assertEqual(result.stdout, b"")
        self.assertTrue(result.stderr.strip())
        self.assertIn(name, result.stderr.decode())

    def test_build_publishes_the_documented_layout(self):
        result = self.baren("build", "main.tex")
        self.assertEqual(result.returncode, 0, result)
        output = self.root / "baren-out"
        self.assertEqual(result.stdout.decode().splitlines(),
                         [str(output / "index.html"), "1 page(s), 2 input(s)"])
        for name in ("index.html", "pages.json"):
            self.assertEqual((output / name).read_bytes(), (output / "current" / name).read_bytes())
        self.assertFalse((output / "document.pdf").exists())
        self.assertFalse((output / "current/document.dvi").exists())
        pages = json.loads((output / "pages.json").read_bytes())
        self.assertEqual((pages["version"], pages["units"], pages["producer"]), (1, "sp", "baren-swift"))
        auxiliary = json.loads((output / "current/auxiliary.json").read_bytes())
        self.assertEqual((auxiliary["status"], auxiliary["passes"], auxiliary["unresolved"]), ("stable", 2, []))

    def test_failed_builds_leave_the_published_result(self):
        self.assertEqual(self.baren("build", "main.tex", "-o", "result").returncode, 0)
        output = self.root / "result"
        published = {name: (output / name).read_bytes()
                     for name in ("index.html", "pages.json", "current/auxiliary.json")}
        (self.root / "main.tex").write_text(r"\unknowncommand", encoding="utf-8")
        self.failed(self.baren("build", "main.tex", "-o", "result"), "main.tex:1:1: ")
        self.assertEqual({name: (output / name).read_bytes() for name in published}, published)

        (self.root / "main.tex").write_text(SAMPLE, encoding="utf-8")
        other = self.root / "notes"
        other.mkdir()
        (other / "keep.txt").write_text("keep", encoding="utf-8")
        self.failed(self.baren("build", "main.tex", "-o", "notes"))
        self.assertEqual([path.name for path in other.iterdir()], ["keep.txt"])

    def test_check_reports_a_missing_input_without_writing(self):
        result = self.baren("check", "main.tex")
        self.assertEqual((result.returncode, result.stdout), (0, b"1 page(s), 2 input(s)\n"))
        (self.root / "main.tex").write_text(r"\documentclass{absent}", encoding="utf-8")
        self.failed(self.baren("check", "main.tex"), "absent.cls")
        result = self.baren("check", "main.tex", "--diagnostic-json")
        self.assertEqual((result.returncode, result.stdout), (1, b""))
        report = json.loads(result.stderr)
        self.assertIs(report["ok"], False)
        self.assertIn("absent.cls", report["error"])
        self.assertEqual(report["missingInput"], {"path": "absent.cls", "projectOnly": False})
        self.assertEqual([path.name for path in self.root.iterdir()], ["main.tex"])

    def test_engine_choices_match_the_table(self):
        result = self.baren("engines")
        self.assertEqual(result.returncode, 0)
        self.assertEqual({row["latexEngine"]: row["engineProfile"] for row in json.loads(result.stdout)},
                         {"latex": "dvi", "pdflatex": "standard", "platex": "ptex", "uplatex": "uptex",
                          "xelatex": None, "lualatex": None})
        for name in ("xelatex", "lualatex"):
            self.failed(self.baren("check", "main.tex", "--latex-engine", name), name)
        self.failed(self.baren("check", "main.tex", "--latex-engine", "uplatex", "--engine-profile", "ptex"), "uplatex")
        self.failed(self.baren("build", "main.tex", "--emit", "dvi"), "DVI")
        self.assertFalse((self.root / "baren-out").exists())

    def test_classic_dvi_is_an_additional_output(self):
        (self.root / "main.tex").write_text(CLASSIC, encoding="utf-8")
        result = self.baren("build", "main.tex", "--latex-engine", "latex",
                            "--font-profile", "computer-modern", "--emit", "dvi")
        self.assertEqual(result.returncode, 0, result)
        current = self.root / "baren-out/current"
        for name in ("index.html", "pages.json", "auxiliary.json"):
            self.assertTrue((current / name).is_file(), name)
        self.assertEqual((current / "document.dvi").read_bytes()[:2], b"\xf7\x02")

    def test_package_queries_and_diagnose(self):
        found = json.loads(self.baren("lookup-package", "article.cls").stdout)
        self.assertEqual([row["id"]["package"] for row in found["candidates"]], ["latex-classes"])
        self.assertEqual(json.loads(self.baren("lookup-package", "absent.sty").stdout)["candidates"], [])
        inventory = json.loads(self.baren("list-packages").stdout)
        self.assertEqual(set(inventory), {"formatVersion", "releases"})

        (self.root / "main.tex").write_text(r"\unknowncommand", encoding="utf-8")
        result = self.baren("diagnose", "main.tex", stdin=b"x\n")
        self.assertEqual(result.returncode, 1)
        report = json.loads(result.stdout)
        self.assertEqual(report["status"], "stopped")
        self.assertEqual(report["diagnostics"][0]["point"], {"file": "main.tex", "line": 1, "column": 1})

    def test_help_and_invalid_arguments(self):
        self.assertEqual(self.baren("--help").stdout, self.baren().stdout)
        self.assertTrue(self.baren("--version").stdout.startswith(b"Baren "))
        self.failed(self.baren("unknown"))
        for option in (("--max-passes", "9"), ("--font-profile", "other"), ("--timeout-ms", "0")):
            self.failed(self.baren("check", "main.tex", *option))

    @unittest.skipUnless(GUEST, "Set BAREN_NATIVE_WASM to compare both commands")
    def test_an_exported_project_gives_the_guest_the_same_document(self):
        self.assertEqual(self.baren("build", "main.tex").returncode, 0)
        project = self.baren("project", "main.tex")
        self.assertEqual(project.returncode, 0, project)
        response = json.loads(call(GUEST, stdin=project.stdout).stdout)
        current = self.root / "baren-out/current"
        self.assertEqual(response["document"], json.loads((current / "pages.json").read_bytes()))
        self.assertEqual(response["auxiliary"], json.loads((current / "auxiliary.json").read_bytes()))


@unittest.skipUnless(GUEST, "Set BAREN_NATIVE_WASM to check the request protocol")
class RequestProtocolTests(unittest.TestCase):
    def send(self, **request):
        result = call(GUEST, stdin=json.dumps(request).encode())
        self.assertEqual((result.returncode, result.stderr), (0, b""))
        return json.loads(result.stdout)

    def test_each_operation_returns_only_its_documented_payload(self):
        job = {"entry": "a.tex", "files": {"a.tex": SAMPLE}}
        ordinary = self.send(**job)
        self.assertEqual(set(ordinary), {"ok", "document", "auxiliary"})
        self.assertIs(ordinary["ok"], True)
        for selector in ({"operation": None}, {"operation": "compileProject"}, {"protocolVersion": 1}):
            self.assertEqual(self.send(**job, **selector), ordinary)
        self.assertEqual(self.send(**job, maxPasses=5, fontProfile="bundled", engineProfile="standard",
                                   generateBibliography=False, generateIndex=False), ordinary)
        binary = self.send(entry="a.tex", files={"a.tex": CLASSIC}, operation="classicDVI",
                           latexEngine="latex", fontProfile="computer-modern")
        self.assertEqual(set(binary), {"ok", "dvi"})
        self.assertEqual(base64.b64decode(binary["dvi"], validate=True)[:2], b"\xf7\x02")
        self.assertEqual(set(self.send(**job, operation="inspectExpansion")), {"ok", "inspection"})
        lookup = self.send(operation="lookupPackage", path="article.cls")
        self.assertEqual(set(lookup), {"ok", "packageLookup"})
        inventory = self.send(operation="listPackages")
        self.assertEqual(set(inventory), {"ok", "packageInventory"})

    def test_unsupported_requests_are_not_treated_as_typesetting(self):
        job = {"entry": "a.tex", "files": {"a.tex": SAMPLE}}
        for change in ({"operation": "later"}, {"protocolVersion": 2}, {"protocolVersion": None},
                       {"latexEngine": "xelatex"}, {"operation": "classicDVI"},
                       {"operation": "listPackages"}):
            with self.subTest(change):
                response = self.send(**job, **change)
                self.assertEqual(set(response), {"ok", "error"})
                self.assertIs(response["ok"], False)

    def test_missing_inputs_are_added_only_on_request(self):
        job = {"entry": "a.tex", "files": {"a.tex": r"\documentclass{absent}"}}
        self.assertEqual(set(self.send(**job)), {"ok", "error"})
        self.assertEqual(self.send(**job, includeMissingInput=True)["missingInput"],
                         {"path": "absent.cls", "projectOnly": False})


if __name__ == "__main__":
    unittest.main()
