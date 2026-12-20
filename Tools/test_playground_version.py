import base64
import hashlib
import json
import subprocess
import unittest

from build_playground import ROOT, build, read, source_version
from compiler_source import MANIFEST


class PlaygroundVersionTests(unittest.TestCase):
    def test_current_source_has_one_cli_version(self):
        cli = read(ROOT / "Sources/BarenCLI/main.swift")
        self.assertIn(f'private let version = "{source_version(cli)}"', cli)

    def test_release_and_prerelease_versions(self):
        for value in ("1.2.3", "0.43.0-prototype", "1.2.3-rc.1"):
            self.assertEqual(source_version(f'private let version = "{value}"\n'), value)

    def test_missing_ambiguous_and_unsafe_versions_fail_the_build(self):
        line = 'private let version = "1.2.3"\n'
        for source in ("", line * 2, line.replace("1.2.3", "1.2.3-<tag>")):
            with self.assertRaisesRegex(ValueError, "one Baren CLI version"):
                source_version(source)

    @unittest.skipUnless((ROOT / ".git").exists(), "Only a Git checkout has an index")
    def test_all_tracked_notices_are_in_the_public_manifest(self):
        listed = {row["path"] for row in json.loads(read(ROOT / MANIFEST))["files"]}
        tracked = subprocess.check_output(["git", "-C", str(ROOT), "ls-files", "-z", "--",
                                           "Notices", "Sources/BarenCore/Resources",
                                           "Sources/BarenCore/JapaneseTables"])
        self.assertEqual({name for name in tracked.decode().split("\0") if name} - listed, set())

    def test_offline_licenses_and_archives_before_loading_wasm(self):
        html = build(None)
        assets = json.loads(html.split('<script id="assets" type="application/json">', 1)[1]
                            .split("</script>", 1)[0])
        self.assertIsNone(assets["wasm"])
        self.assertEqual(assets["sourceVersion"], source_version(read(ROOT / "Sources/BarenCLI/main.swift")))
        manifest = {row["path"] for row in json.loads(read(ROOT / MANIFEST))["files"]}
        sources = {"LICENSE", "THIRD_PARTY_NOTICES.md", "Examples/japanese-chapters/LICENSE-jsclasses.txt",
                   "Sources/BarenCore/Resources/CMU-Fonts-OFL.txt",
                   "Sources/BarenCore/Resources/BarenLatinModern-License.txt"}
        self.assertTrue(assets["notices"].startswith("Baren\n\nLICENSE\n\n" + read(ROOT / "LICENSE")))
        sources.update(name for name in manifest if name.startswith("Sources/BarenCore/")
                       and name.endswith(".txt"))
        sources.update(name for name in manifest if name.startswith("Notices/"))
        lines = set(assets["notices"].splitlines())
        archives = {item["source"]: item for item in assets["noticeArchives"]}
        self.assertEqual(len(archives), len(assets["noticeArchives"]))
        self.assertEqual(set(archives), {name for name in sources if name.endswith(".zip")})
        for name in sorted(sources):
            with self.subTest(name=name):
                self.assertTrue(name in lines, name)
                if name in archives:
                    raw = base64.b64decode(archives[name]["base64"], validate=True)
                    self.assertEqual(raw, (ROOT / name).read_bytes())
                    self.assertEqual(archives[name]["sha256"], hashlib.sha256(raw).hexdigest())
                else:
                    self.assertTrue(read(ROOT / name) in assets["notices"], name)
