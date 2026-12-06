"""Keep unlisted local files out of the editor's corresponding-source archive."""
import hashlib
from io import BytesIO
import json
from pathlib import Path
from tempfile import TemporaryDirectory
import unittest
from zipfile import ZipFile

from compiler_source import MANIFEST, source_archive


class CompilerSourceTests(unittest.TestCase):
    def make_project(self, root):
        (root / "Tools").mkdir()
        (root / "Sources").mkdir()
        data = b"// Public source\n"
        (root / "Sources/Main.swift").write_bytes(data)
        document = {"schema": 1, "files": [{"path": "Sources/Main.swift", "bytes": len(data),
                    "sha256": hashlib.sha256(data).hexdigest(), "mode": "100644"}]}
        (root / MANIFEST).write_text(json.dumps(document))

    def test_unlisted_files_are_excluded_without_git(self):
        with TemporaryDirectory() as temporary:
            root = Path(temporary)
            self.make_project(root)
            (root / "Sources/local-notes.txt").write_text("Private local content")
            (root / ".git").mkdir()
            (root / ".git/config").write_text("Local configuration")
            first = source_archive(root)
            self.assertEqual(first, source_archive(root))
            with ZipFile(BytesIO(first)) as archive:
                self.assertEqual(archive.namelist(), ["Baren/Sources/Main.swift", "Baren/" + MANIFEST])
                self.assertEqual(archive.read("Baren/Sources/Main.swift"), b"// Public source\n")

    def test_changed_bytes_and_symbolic_links_are_rejected(self):
        with TemporaryDirectory() as temporary:
            root = Path(temporary)
            self.make_project(root)
            source = root / "Sources/Main.swift"
            source.write_text("Changed source")
            with self.assertRaisesRegex(ValueError, "Public source changed"):
                source_archive(root)
            source.unlink()
            external = root / "external.swift"
            external.write_bytes(b"// Public source\n")
            source.symlink_to(external)
            with self.assertRaisesRegex(ValueError, "symbolic links"):
                source_archive(root)


if __name__ == "__main__":
    unittest.main()
