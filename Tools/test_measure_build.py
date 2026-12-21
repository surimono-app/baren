import json
from pathlib import Path
import signal
import sys
from tempfile import TemporaryDirectory
import unittest
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parent))
import measure_build as meter


class BuildMeasurementTests(unittest.TestCase):
    def make_cli(self, root, name, *, message="", code=0):
        for target in ("BarenCLI", "BarenHTMLAssets"):
            folder = root / f"Baren_{target}.bundle"
            folder.mkdir(exist_ok=True)
            (folder / "mock").write_bytes(b"resource")
        path = root / name
        path.write_text(
            "#!/usr/bin/env python3\n"
            "from pathlib import Path\n"
            "import sys\n"
            "out = Path(sys.argv[sys.argv.index('-o') + 1])\n"
            "(out / 'current').mkdir(parents=True)\n"
            "(out / 'pages.json').write_bytes(b'{\"pages\":[{}]}')\n"
            "(out / 'current' / 'auxiliary.json').write_bytes("
            "b'{\"passes\":1,\"status\":\"singlePass\",\"unresolved\":[]}')\n"
            "(out / 'index.html').write_bytes(b'html')\n"
            f"sys.stderr.write({message!r})\n"
            f"sys.exit({code})\n", encoding="utf-8")
        path.chmod(0o700)
        return path

    def test_resource_inventory_requires_both_directories(self):
        with TemporaryDirectory() as tmp:
            root = Path(tmp)
            cli = self.make_cli(root, "baren")
            self.assertEqual(len(meter.inventory(cli)["resources"]), 2)
            (root / "Baren_BarenHTMLAssets.bundle" / "mock").unlink()
            with self.assertRaisesRegex(ValueError, "BarenHTMLAssets"):
                meter.inventory(cli)

    @unittest.skipUnless(sys.platform in ("darwin", "linux"), "wait4 measurements require macOS or Linux")
    def test_actual_child_output_diagnostics_and_nonzero_exit(self):
        with TemporaryDirectory() as tmp:
            root = Path(tmp)
            cli = self.make_cli(root, "ok")
            changed = self.make_cli(root, "changed", message="a new warning")
            failed = self.make_cli(root, "failed", code=3)
            sample, = meter.measure({"cli": cli}, "minimal", 1)["samples"]
            self.assertGreater(sample["wallNS"], 0)
            self.assertGreater(sample["peakRSSBytes"], 0)
            self.assertGreaterEqual(sample["controlPeakRSSBytes"], 0)
            with self.assertRaisesRegex(ValueError, "Different output"):
                meter.measure({"a": cli, "b": changed}, "minimal", 1)
            with self.assertRaisesRegex(ValueError, "exited with 3"):
                meter.measure({"cli": failed}, "minimal", 1)

    @unittest.skipUnless(sys.platform in ("darwin", "linux"), "wait4 measurements require macOS or Linux")
    def test_stalled_child_times_out_and_restores_the_handler(self):
        previous = signal.getsignal(signal.SIGALRM)
        with self.assertRaisesRegex(TimeoutError, "exceeded"):
            meter.run_child([sys.executable, "-c", "import time; time.sleep(3)"], timeout=0.1)
        self.assertIs(signal.getsignal(signal.SIGALRM), previous)
        self.assertEqual(signal.getitimer(signal.ITIMER_REAL), (0, 0))
        meter.run_child([sys.executable, "-c", "pass"])

    def test_platform_units(self):
        self.assertEqual(meter.peak_bytes(1024, "Darwin"), 1024)
        self.assertEqual(meter.peak_bytes(1, "Linux"), 1024)
        with self.assertRaises(ValueError):
            meter.peak_bytes(1, "unknown")

    def test_examples_need_no_external_assets(self):
        self.assertIn(b"\\ref{target}", meter.sample("references"))
        self.assertIn(b"\\begin{document}", meter.sample("minimal"))
        self.assertEqual(meter.sample("hundred").count(b"\\newpage"), 99)

    def test_output_checks(self):
        with TemporaryDirectory() as tmp:
            root = Path(tmp)
            (root / "current").mkdir()
            (root / "pages.json").write_bytes(b'{"pages":[{}]}')
            (root / "index.html").write_bytes(b"first")
            aux = root / "current" / "auxiliary.json"
            aux.write_bytes(b'{"passes":2,"status":"stable","unresolved":[]}')
            a = meter.inspect_output(root, 1)
            (root / "index.html").write_bytes(b"second")
            self.assertNotEqual(meter.inspect_output(root, 1), a)
            with self.assertRaises(ValueError):
                meter.inspect_output(root, 2)
            for status, unresolved in [("cycle", []), ("passLimit", []), ("stable", ["key"])]:
                aux.write_text(json.dumps({"status": status, "passes": 2, "unresolved": unresolved}),
                               encoding="utf-8")
                with self.assertRaises(ValueError):
                    meter.inspect_output(root, 1)

    def test_alternates_and_reports_separate_medians(self):
        with TemporaryDirectory() as tmp:
            a = self.make_cli(Path(tmp), "a")
            b = self.make_cli(Path(tmp), "b")
            seen = []

            def trial(cli, entry, count):
                self.assertEqual(entry.read_bytes(), meter.sample("references"))
                self.assertEqual(count, 2)
                seen.append(cli)
                return {"pages": count}, {
                    "wallNS": len(seen), "cpuUS": 15 if cli == a else 9, "peakRSSBytes": 512,
                }

            with patch.object(meter, "trial", trial):
                report = meter.measure({"a": a, "b": b}, "references", 3)
            self.assertEqual(seen, [a, b, b, a, a, b])
            self.assertEqual(report["medians"]["a"], {"wallNS": 4, "cpuUS": 15, "peakRSSBytes": 512})
            self.assertEqual(report["medians"]["b"], {"wallNS": 3, "cpuUS": 9, "peakRSSBytes": 512})

    def test_changed_output_is_not_a_speedup(self):
        with patch.object(meter, "trial", side_effect=[({"html": "one"}, {}), ({"html": "two"}, {})]):
            with TemporaryDirectory() as tmp:
                cli = self.make_cli(Path(tmp), "candidate")
                with self.assertRaisesRegex(ValueError, "Different output"):
                    meter.measure({"candidate": cli}, "minimal", 2)


if __name__ == "__main__":
    unittest.main()
