"""Offline checks for the two-release upLaTeX comparison."""

import io
import json
import os
from pathlib import Path
import sys
import tarfile
from tempfile import TemporaryDirectory
from types import SimpleNamespace
import unittest
from unittest.mock import patch

import measure_jlreq as measure
from test_upstream_dvi import REPORT


class ArchiveTests(unittest.TestCase):
    def setUp(self):
        folder = TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.root = Path(folder.name)
        self.archive = self.root / "example.tar.xz"

    def package(self, names, link=False):
        with tarfile.open(self.archive, "w:xz") as archive:
            for name in names:
                entry = tarfile.TarInfo(name)
                if link:
                    entry.type = tarfile.SYMTYPE
                    entry.linkname = "existing"
                else:
                    entry.size = 2
                archive.addfile(entry, io.BytesIO(b"ok"))
        raw = self.archive.read_bytes()
        return dict(members=names, sha256=measure.digest(raw), bytes=len(raw))

    def test_only_selected_basenames_and_explicit_executables(self):
        package = self.package(["bin/euptex", "bin/updvitype", "a/sample.cls", "b/unwanted"])
        package["members"].pop()
        measure.unpack(self.archive, package, self.root)
        for name, mode in [("uptex", 0o500), ("updvitype", 0o500), ("sample.cls", 0o400)]:
            self.assertEqual((self.root / name).read_bytes(), b"ok")
            self.assertEqual((self.root / name).stat().st_mode & 0o777, mode)
        self.assertFalse((self.root / "unwanted").exists())
        self.assertFalse((self.root / "bin").exists())

    def test_container_size_and_digest_are_checked_before_writing(self):
        package = self.package(["source.tex"])
        for edit in [dict(bytes=0), dict(bytes=package["bytes"] - 1),
                     dict(bytes=package["bytes"] + 1), dict(sha256="0" * 64)]:
            with self.subTest(edit=edit), self.assertRaises(ValueError):
                measure.unpack(self.archive, {**package, **edit}, self.root)
            self.assertFalse((self.root / "source.tex").exists())

    def test_missing_duplicate_link_and_colliding_basename(self):
        package = self.package(["a.cls"])
        for names in [["missing"], ["a.cls", "a.cls"]]:
            with self.subTest(names=names), self.assertRaises(ValueError):
                measure.unpack(self.archive, {**package, "members": names}, self.root)
        with self.assertRaises(ValueError):
            measure.unpack(self.archive, self.package(["alias"], link=True), self.root)
        self.assertFalse((self.root / "alias").is_symlink())
        with self.assertRaises(FileExistsError):
            measure.unpack(self.archive, self.package(["p/a.cls", "q/a.cls"]), self.root)

    def test_actual_lock_identifies_each_member_and_dependency(self):
        lock = json.loads(measure.ENGINES.read_bytes())
        refs = json.loads(measure.REFERENCE.read_bytes())
        self.assertEqual(set(lock), set(measure.YEARS))
        for year, release in lock.items():
            for item in ("executable", "updvitype", "format", "hyphenation"):
                self.assertRegex(release[item], r"^[a-f0-9]{64}$")
            flat = set()
            for name, package in release["packages"].items():
                self.assertRegex(name, r"^[a-z0-9][a-z0-9_.-]+$")
                self.assertRegex(package["sha256"], r"^[a-f0-9]{64}$")
                self.assertTrue(0 < package["bytes"] <= measure.MAX_ARCHIVE)
                for member in package["members"]:
                    filename = Path(member).name
                    filename = "uptex" if filename == "euptex" else filename
                    self.assertNotIn(filename, flat)
                    flat.add(filename)
            kernel = refs["kernels"][year + "-11-01"]
            self.assertTrue(set(kernel["files"]) | set(kernel["metrics"]) <= flat)
            self.assertTrue({"uptex", "updvitype", "uplatex.ini", "language.dat", "texmf.cnf"} <= flat)
            if year == "2024":
                self.assertTrue(set(refs["classes"][measure.CLASS_DATE]["files"]) <= flat)


class EvidenceTests(unittest.TestCase):
    def test_fixed_language_subset(self):
        data = b"a\nb\nc\nd\ne\nf\n"
        source = "% header\n\na\nb\nc\nd\n% comment\ne\nf\ng\n"
        sha = measure.digest(data)
        self.assertEqual(measure.patterns(source, sha), data)
        with self.assertRaises(ValueError):
            measure.patterns(source.replace("b", "z"), sha)

    def test_recorder_requires_source_and_output_and_rejects_external_paths(self):
        with TemporaryDirectory() as temp:
            root = Path(temp).resolve()
            job, tree = root / "job", root / "tree"
            job.mkdir()
            tree.mkdir()
            log = job / "main.fls"
            valid = f"PWD {job}\nINPUT main.tex\nINPUT {tree}/x.cls\nOUTPUT main.dvi\n"
            args = job, [tree], "main", [job / "main.tex", tree / "x.cls"], job / "main.dvi"
            log.write_text(valid)
            measure.check_inputs(*args)
            (job / "link").symlink_to(root)
            for invalid in ["", valid.split("\n", 1)[1], valid.replace("main.tex", "other.tex"),
                            valid.replace("main.dvi", "main.aux"), valid + "OTHER x\n",
                            valid + "INPUT ../x\n", valid + "INPUT link/x\n", valid + "OUTPUT ../tree/y\n"]:
                log.write_text(invalid)
                with self.subTest(invalid=invalid), self.assertRaises(ValueError):
                    measure.check_inputs(*args)

    def test_auxiliary_boundaries_and_trace(self):
        aux = b"\\relax \nx\n\\gdef \\@abspage@last{2}\n"
        log = "noise BAREN-ignore=1\nBAREN-abc=-2\n"
        record, counts, specials = measure.observations(log, aux, REPORT)
        self.assertEqual(specials, [[0, 5522419, 4736283, "test"]])
        self.assertNotEqual(specials, measure.EXPECTED_SPECIALS)
        self.assertEqual(record["auxiliary"], measure.digest(b"x\n"))
        self.assertEqual(record["observations"], {"abc": "-2"})
        self.assertEqual(counts, dict(pages=2, glyphs=4, rules=2))
        for badlog, badaux in [(log * 2, aux), ("BAREN-z=PASS!", aux), (log, aux[1:]),
                               (log, aux.replace(b"{2}", b"{3}")), (log, aux + b"\n")]:
            with self.subTest(log=badlog, aux=badaux), self.assertRaises(ValueError):
                measure.observations(badlog, badaux, REPORT)


class ManifestRegressions(unittest.TestCase):
    @patch.object(measure.platform, "system", return_value="Linux")
    @patch.object(measure.platform, "machine", return_value="x86_64")
    def test_result_digests_describe_manifests_loaded_for_this_run(self, *_):
        with TemporaryDirectory() as temp:
            manifests = Path(temp)
            engine_lock = manifests / "jlreq-engines.json"
            reference = manifests / "jlreq-reference.json"
            original_lock = json.dumps({year: {"original": True} for year in measure.YEARS}).encode()
            original_reference = b'{"original":true}'
            engine_lock.write_bytes(original_lock)
            reference.write_bytes(original_reference)

            def release(year, directory, _archives, lock, references):
                self.assertEqual(lock[year], {"original": True})
                self.assertEqual(references, {"original": True})
                path = directory / (year + ".fmt")
                path.write_bytes(b"TeX format")
                return SimpleNamespace(fmt=path, info={"format": measure.digest(b"TeX format")})

            def compare(_releases, refs, _trials):
                self.assertEqual(refs, {"original": True})
                engine_lock.write_bytes(b'{}')
                reference.write_bytes(b'{}')
                return {year: {"cases": {}, "trials": []} for year in measure.YEARS}

            with (patch.object(measure, "ENGINES", engine_lock),
                  patch.object(measure, "REFERENCE", reference),
                  patch.object(measure, "Release", side_effect=release),
                  patch.object(measure, "compare", side_effect=compare)):
                result = measure.measure(manifests, 0)
            self.assertEqual((result["lock"], result["reference"]),
                             (measure.digest(original_lock), measure.digest(original_reference)))


class EngineTests(unittest.TestCase):
    def test_process_failure_reports_the_program(self):
        with TemporaryDirectory() as directory:
            command = [sys.executable, "-I", "-S", "-c", "raise SystemExit('fixture failure')"]
            with self.assertRaisesRegex(ValueError, "fixture failure") as caught:
                measure.run(command, Path(directory), {})
            self.assertIn(Path(sys.executable).name, str(caught.exception))

    @patch.object(measure, "wait_for_usage", side_effect=TimeoutError("fixture deadline"))
    @patch.object(measure.subprocess, "Popen")
    def test_timeout_stops_the_child(self, start, wait):
        child = start.return_value.__enter__.return_value
        with self.assertRaisesRegex(TimeoutError, "fixture deadline"):
            measure.run(["uptex"], Path("."), {}, timeout=30)
        wait.assert_called_once_with(child.pid, 30)
        child.kill.assert_called_once_with()

    @unittest.skipUnless(os.environ.get("BAREN_TEST_JLREQ_ARCHIVES"), "TeX Live snapshots not configured")
    def test_real_distributions(self):
        root = Path(os.environ["BAREN_TEST_JLREQ_ARCHIVES"]).resolve()
        result = measure.measure(root, 0)
        self.assertEqual(result["passes"], 2)
        self.assertEqual(result["comparison"]["verifiedLayouts"], 10)
        self.assertEqual(len(result["comparison"]["dviBytesChanged"]), 10)
        self.assertEqual(result["comparison"]["auxiliaryBytesChanged"], [])
        for year in measure.YEARS:
            self.assertEqual(result["releases"][year]["counts"], dict(pages=26, glyphs=746, rules=8))


class TrialTests(unittest.TestCase):
    def simulate(self, trials, unstable=False):
        sequence = []
        with TemporaryDirectory() as name:
            root = Path(name)
            (root / "example.tex").write_bytes(b"X")
            (root / "a.cls").write_bytes(b"common")

            class Engine:
                tree = root
                data = {}
                identity = {}

                def __init__(self, year):
                    self.year = year

                def compile(self, case, raw, inputs):
                    turn = len(sequence) // 20
                    sequence.append((case["number"], self.year, raw, inputs["a.cls"]))
                    return dict(wallNS=turn, cpuUS=3 * turn, counts=dict(pages=1, glyphs=2, rules=0),
                                dvi=turn if unstable else self.year, auxiliary="common")

            releases = {year: Engine(year) for year in measure.YEARS}
            cases = {str(i): dict(number=i, source="example.tex", sha256=measure.digest(b"X"))
                     for i in range(10)}
            classes = {measure.CLASS_DATE: {"files": {"a.cls": measure.digest(b"common")}}}
            references = dict(classes=classes, fixtures=cases, commonInputs=["a.cls"])
            with patch.object(measure, "ROOT", root):
                return sequence, measure.compare(releases, references, trials)

    def test_balanced_pairs_and_warmup_exclusion(self):
        sequence, result = self.simulate(2)
        self.assertEqual(len(sequence), 60)
        for turn in range(3):
            for index in range(10):
                start = turn * 20 + index * 2
                expected = ["2025", "2024"] if (turn + index) % 2 else ["2024", "2025"]
                self.assertEqual(sequence[start:start + 2], [(index, y, b"X", b"common") for y in expected])
        for row in result.values():
            self.assertEqual(row["counts"], dict(pages=10, glyphs=20, rules=0))
            self.assertEqual(row["trials"], [dict(wallNS=10, cpuUS=30), dict(wallNS=20, cpuUS=60)])
            self.assertEqual(row["median"], dict(wallNS=15, cpuUS=45))
        result["2025"]["median"] = dict(wallNS=18, cpuUS=36)
        change = measure.comparison(result)
        self.assertEqual(change["verifiedLayouts"], 10)
        self.assertEqual(change["dviBytesChanged"], [str(i) for i in range(10)])
        self.assertEqual(change["auxiliaryBytesChanged"], [])
        self.assertEqual(change["medianChangePercent"], dict(wallNS=20, cpuUS=-20))

    def test_warmup_only_and_byte_instability(self):
        sequence, result = self.simulate(0)
        self.assertEqual(len(sequence), 20)
        for row in result.values():
            self.assertEqual(row["trials"], [])
            self.assertNotIn("median", row)
        self.assertNotIn("medianChangePercent", measure.comparison(result))
        with self.assertRaisesRegex(ValueError, "Unstable output"):
            self.simulate(2, unstable=True)

    @patch("measure_jlreq.platform.system", return_value="Linux")
    @patch("measure_jlreq.platform.machine", return_value="x86_64")
    def test_trial_count_before_reading_archives(self, *_):
        for count in (-2, 1, 19, 22):
            with self.subTest(count=count), self.assertRaisesRegex(ValueError, "even trial count"):
                measure.measure(Path("."), count)


if __name__ == "__main__":
    unittest.main()
