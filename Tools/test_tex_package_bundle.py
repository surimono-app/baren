"""Exercise the local bundle generator without any network or project fixtures."""

from __future__ import annotations

from hashlib import sha256
import json
import os
from pathlib import Path
import shutil
import tempfile
import unittest
from unittest.mock import patch

import build_tex_package_bundle as bundle


class PackageMetadataTests(unittest.TestCase):
    def test_source_and_package_ownership(self):
        self.assertEqual(sha256(bundle.SOURCE.read_bytes()).hexdigest(), bundle.SOURCE_HASH)
        data = bundle.metadata()[Path("catalog.json")]
        self.assertEqual(len(bundle.inputs(data)), 19)
        catalog = json.loads(data)
        self.assertEqual(catalog["formatVersion"], 1)
        self.assertEqual(len(catalog["releases"]), 2)
        owners = {}
        for release in catalog["releases"]:
            identity = release["id"]
            self.assertEqual(identity["origin"], "bundled")
            self.assertEqual(identity["version"], "2024-11-01-pl2")
            self.assertNotEqual(identity["location"], "latex2e-2024-11-01-pl2")
            self.assertEqual(release["dependencies"], [])
            for file in release["files"]:
                self.assertRegex(file["sha256"], r"^[0-9a-f]{64}$")
                owners[file["path"]] = identity["package"]
        for name in "article.cls report.cls book.cls letter.cls size10.clo bk12.clo fleqn.clo leqno.clo".split():
            self.assertEqual(owners[name], "latex-classes")
        for name in "amsmath amsgen amstext amsbsy amscd amsopn amsxtra".split():
            self.assertEqual(owners[name + ".sty"], "amsmath")

    def test_invalid_archive_never_reaches_pdftex(self):
        with tempfile.TemporaryDirectory() as name:
            root = Path(name)
            fake = root / bundle.SOURCE_NAME
            fake.write_bytes(b"invalid")
            with patch.object(bundle, "SOURCE", fake), patch.object(shutil, "which", return_value="pdftex"), \
                    patch.object(bundle, "unpack") as unpack:
                with self.assertRaisesRegex(ValueError, "SHA-256"):
                    bundle.build(root / "out")
                unpack.assert_not_called()
            self.assertFalse((root / "out").exists())

    def test_existing_directory_is_never_overwritten(self):
        with tempfile.TemporaryDirectory() as name:
            target = Path(name)
            (target / "catalog.json").write_bytes(b"existing")
            with self.assertRaises(FileExistsError):
                bundle.build(target)
            self.assertEqual((target / "catalog.json").read_bytes(), b"existing")


    def test_missing_parent_skips_extraction(self):
        with tempfile.TemporaryDirectory() as name, patch.object(bundle, "unpack") as unpack:
            with self.assertRaises(NotADirectoryError):
                bundle.build(Path(name) / "absent" / "bundle")
            unpack.assert_not_called()

    def test_generate_from_the_original_release(self):
        if not shutil.which("pdftex") and os.environ.get("BAREN_REQUIRE_PDFTEX") != "1":
            self.skipTest("Regenerating LaTeX inputs requires pdftex")
        with tempfile.TemporaryDirectory() as name:
            root = Path(name) / "real bundle"
            bundle.build(root)
            bundle.verify(root)


class OfflineVerificationTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        temporary = tempfile.TemporaryDirectory()
        cls.addClassCleanup(temporary.cleanup)
        cls.root = Path(temporary.name) / "generated"
        # Exercise every verifier branch on machines without a TeX toolchain.
        meta = bundle.metadata()
        catalog = json.loads(meta[Path("catalog.json")])
        for release in catalog["releases"]:
            for item in release["files"]:
                item["sha256"] = sha256(item["path"].encode()).hexdigest()
        meta[Path("catalog.json")] = json.dumps(catalog).encode()
        fixture = patch.object(bundle, "metadata", return_value=meta)
        fixture.start()
        cls.addClassCleanup(fixture.stop)
        for path, data in meta.items():
            (cls.root / path).parent.mkdir(parents=True, exist_ok=True)
            (cls.root / path).write_bytes(data)
        for path in bundle.inputs(meta[Path("catalog.json")]):
            (cls.root / path).parent.mkdir(parents=True, exist_ok=True)
            (cls.root / path).write_bytes(path.name.encode())

    def test_check_without_tex_or_network(self):
        with patch.object(bundle.subprocess, "run", side_effect=AssertionError("unexpected process")):
            bundle.verify(self.root)

    def test_tampered_catalog_member_or_missing_source(self):
        for name in ("catalog.json", "Notices/base/legal.txt", "Notices/required/amsmath/README.md",
                     "texmf/tex/latex/base/size10.clo",
                     "texmf/tex/latex/amsmath/amsgen.sty", "Notices/" + bundle.SOURCE_NAME):
            with self.subTest(name=name):
                path = self.root / name
                original = path.read_bytes()
                try:
                    path.write_bytes(b"!" + original[1:])
                    with self.assertRaisesRegex(ValueError, "SHA-256"):
                        bundle.verify(self.root)
                    path.unlink()
                    with self.assertRaises(ValueError):
                        bundle.verify(self.root)
                finally:
                    path.write_bytes(original)

    def test_extra_input_and_linked_subtree(self):
        folder = self.root / "texmf/tex/latex/base"
        extra = folder / "amsgen.sty"
        try:
            extra.write_bytes(b"other edition")
            with self.assertRaisesRegex(ValueError, "Unexpected"):
                bundle.verify(self.root)
        finally:
            extra.unlink()
        saved = self.root.parent / "original"
        folder.rename(saved)
        try:
            folder.symlink_to(saved, target_is_directory=True)
            with self.assertRaisesRegex(ValueError, "linked"):
                bundle.verify(self.root)
        finally:
            folder.unlink(missing_ok=True)
            saved.rename(folder)
