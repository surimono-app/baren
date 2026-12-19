"""Independent byte checks for the embedded resource representation."""
import base64
import hashlib
import io
import zipfile
import json
from pathlib import Path
import re
import subprocess
import sys
from tempfile import TemporaryDirectory
import unittest


ROOT = Path(__file__).resolve().parents[1]
GENERATOR = ROOT / "Tools/generate_packed_resources.py"
MANIFEST = ROOT / "Notices/MANIFEST-CoreResources.json"
PACKED = ROOT / "Sources/BarenCore/PackedResources.swift"


class PackedResourcesTests(unittest.TestCase):
    def test_psnfss_math_original_distribution_and_independent_reference(self):
        archive = (ROOT / "Notices/PSNFSS-Times/psnfss-original.zip").read_bytes()
        self.assertEqual(hashlib.sha256(archive).hexdigest(),
                         "c289f1e38254201e4d16a2782814cb4d41c5ce8beed5cd193164493c72adbe71")
        with zipfile.ZipFile(io.BytesIO(archive)) as bundle:
            source = bundle.read("psnfss/lw35nfss.zip")
        reference = json.loads((ROOT / "Tests/Fixtures/mathptmx-reference/reference.json").read_bytes())
        entries = {row["symbol"]: row for row in json.loads(MANIFEST.read_bytes())["resources"]}
        with zipfile.ZipFile(io.BytesIO(source)) as fonts:
            for name in ("zptmcm7t", "zptmcm7m", "zptmcm7y", "zptmcm7v"):
                with self.subTest(metric=name):
                    path, digest = reference["metrics"][name]
                    data = fonts.read("lw35nfss/" + path)
                    self.assertEqual(hashlib.sha256(data).hexdigest(), digest)
                    row = entries[name + "_tfm"]
                    self.assertEqual(row["sha256"], digest)
                    self.assertEqual((ROOT / row["path"]).read_bytes(), data)

    def test_every_embedded_resource_matches_its_original_bytes(self):
        # Decode committed Swift literals independently: do not call the
        # generator's renderer or reuse its manifest-validation code.
        manifest = json.loads(MANIFEST.read_text())
        pattern = re.compile(
            r'static let ([A-Za-z_][A-Za-z_0-9]*): \[UInt8\] = decode\(\s*'
            r'"""\n([A-Za-z0-9+/=\s]*)\n\s*""", count: (\d+), name: "([A-Za-z_][A-Za-z_0-9]*)"\s*\)'
        )
        rows = pattern.findall(PACKED.read_text())
        symbols = [row[0] for row in rows]
        self.assertEqual(len(symbols), len(set(symbols)), "Duplicate embedded resource symbol")
        self.assertEqual(set(symbols), {row["symbol"] for row in manifest["resources"]})
        decoded = {}
        for symbol, encoded, count, diagnostic_name in rows:
            self.assertEqual(symbol, diagnostic_name)
            value = base64.b64decode("".join(encoded.split()), validate=True)
            self.assertEqual(len(value), int(count), symbol)
            decoded[symbol] = value
        for row in manifest["resources"]:
            with self.subTest(resource=row["path"]):
                original = (ROOT / row["path"]).read_bytes()
                self.assertEqual(len(original), row["bytes"])
                self.assertEqual(hashlib.sha256(original).hexdigest(), row["sha256"])
                self.assertEqual(decoded[row["symbol"]], original)

    def test_check_rejects_changed_original_or_generated_source_without_rewriting(self):
        with TemporaryDirectory(prefix="baren-packed-check-") as directory:
            root = Path(directory)
            relative = "Sources/BarenCore/Resources/example.tfm"
            original = bytes(range(256)) + b"\x00\xff\x80"
            resource = root / relative
            resource.parent.mkdir(parents=True)
            resource.write_bytes(original)
            manifest = root / "manifest.json"
            manifest.write_text(json.dumps({"schemaVersion": 1, "module": "BarenCore", "resources": [
                {"path": relative, "symbol": "example_tfm", "bytes": len(original),
                 "sha256": hashlib.sha256(original).hexdigest()}
            ]}))
            output = root / "Packed.swift"
            command = [sys.executable, str(GENERATOR), "--root", str(root), "--manifest", str(manifest), "--output", str(output)]
            made = subprocess.run(command, capture_output=True, text=True, timeout=15)
            self.assertEqual(made.returncode, 0, made.stderr)
            committed = output.read_bytes()
            checked = subprocess.run(command + ["--check"], capture_output=True, text=True, timeout=15)
            self.assertEqual(checked.returncode, 0, checked.stderr)

            resource.write_bytes(original[:-1] + b"\x81")
            changed = subprocess.run(command + ["--check"], capture_output=True, text=True, timeout=15)
            self.assertNotEqual(changed.returncode, 0)
            self.assertIn("differs from the fixed manifest", changed.stderr)
            self.assertEqual(output.read_bytes(), committed)

            resource.write_bytes(original)
            output.write_bytes(committed + b"// Unreviewed change\n")
            stale = output.read_bytes()
            changed = subprocess.run(command + ["--check"], capture_output=True, text=True, timeout=15)
            self.assertNotEqual(changed.returncode, 0)
            self.assertIn("missing or stale", changed.stderr)
            self.assertEqual(output.read_bytes(), stale)


if __name__ == "__main__":
    unittest.main()
