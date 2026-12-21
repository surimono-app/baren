"""Exercise the local bundle generator without any network or project fixtures."""

from __future__ import annotations

from hashlib import sha256, sha512
from io import BytesIO
import json
import os
from pathlib import Path
import shutil
import tarfile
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

    def test_texlive_archive_metadata(self):
        inventory, pins = bundle.texlive_pins()
        record = json.loads(inventory)
        self.assertRegex(record["databaseSHA256"], r"^[a-f0-9]{64}$")
        for name, entry in record["archives"].items():
            self.assertEqual(entry["revision"], 73643 if name.startswith("latex.") else 72779)
            self.assertRegex(entry["containerSHA512"], r"^[a-f0-9]{128}$")
        self.assertEqual(len(pins), 5)
        for digest, size in pins.values():
            self.assertRegex(digest, r"^[a-f0-9]{64}$")
            self.assertGreater(size, 0)
        # This optional input is never fetched by the tests. If supplied,
        # require the actual tlnet member paths and every catalogued digest.
        directory = os.environ.get("BAREN_TEXLIVE_ARCHIVES")
        if directory is not None:
            with tempfile.TemporaryDirectory() as name:
                root = Path(name) / "from TeX Live"
                bundle.build(root, archives=Path(directory))
                bundle.verify(root, texlive=True)
                for name, entry in record["archives"].items():
                    path = root / bundle.ARCHIVE_FOLDER / name
                    self.assertEqual(sha512(path.read_bytes()).hexdigest(), entry["containerSHA512"])

    def test_generate_from_the_original_release(self):
        if not shutil.which("pdftex") and os.environ.get("BAREN_REQUIRE_PDFTEX") != "1":
            self.skipTest("Regenerating LaTeX inputs requires pdftex")
        with tempfile.TemporaryDirectory() as name:
            root = Path(name) / "real bundle"
            bundle.build(root)
            bundle.verify(root)


class TeXLiveTests(unittest.TestCase):
    def setUp(self):
        temporary = tempfile.TemporaryDirectory()
        self.addCleanup(temporary.cleanup)
        self.root = Path(temporary.name)
        self.output = self.root / "bundle"
        self.meta = bundle.metadata()
        catalog = json.loads(self.meta[Path("catalog.json")])
        for release in catalog["releases"]:
            for item in release["files"]:
                item["sha256"] = sha256(item["path"].encode()).hexdigest()
        self.meta[Path("catalog.json")] = json.dumps(catalog).encode()
        pins = self.root / "pins.json"
        for mock in [patch.object(bundle, "metadata", side_effect=self.meta.copy),
                     patch.object(bundle, "PINS", pins),
                     patch.object(bundle.shutil, "which", side_effect=AssertionError("unexpected tool lookup")),
                     patch.object(bundle.subprocess, "run", side_effect=AssertionError("unexpected process"))]:
            mock.start()
            self.addCleanup(mock.stop)
        for name in bundle.ORIGINALS:
            (self.root / name).write_bytes(name.encode())

    def archives(self, *, omit="", change="", duplicate="", link=""):
        for directory, name in zip(("base", "amsmath"), bundle.RUNTIME):
            with tarfile.open(self.root / name, "w:xz", preset=0) as output:
                for path in bundle.inputs(self.meta[Path("catalog.json")]):
                    if path.parent.name != directory or path.name == omit:
                        continue
                    member = tarfile.TarInfo(path.relative_to("texmf").as_posix())
                    data = b"changed" if path.name == change else path.name.encode()
                    if path.name == link:
                        member.type = tarfile.SYMTYPE
                        member.linkname = "article.cls"
                        output.addfile(member)
                    else:
                        member.size = len(data)
                        for _ in range(2 if path.name == duplicate else 1):
                            output.addfile(member, BytesIO(data))
                output.addfile(tarfile.TarInfo("tex/latex/base/unused.sty"))
        pins = {}
        for name in bundle.RUNTIME + bundle.ORIGINALS:
            data = (self.root / name).read_bytes()
            pins[name] = dict(bytes=len(data), sha256=sha256(data).hexdigest())
        bundle.PINS.write_text(json.dumps(dict(archives=pins)))

    def test_without_tex_preserves_originals_and_limits_inputs(self):
        self.archives()
        bundle.build(self.output, archives=self.root)
        bundle.verify(self.output, texlive=True)
        self.assertEqual(len(list((self.output / "texmf").rglob("*.*"))), 19)
        self.assertFalse((self.output / "texmf/tex/latex/base/unused.sty").exists())
        with self.assertRaisesRegex(ValueError, "Unexpected"):
            bundle.verify(self.output)
        folder = self.output / bundle.ARCHIVE_FOLDER
        for name in (*bundle.RUNTIME, *bundle.ORIGINALS, bundle.PINS.name):
            path = folder / name
            original = (self.root / name).read_bytes()
            self.assertEqual(path.read_bytes(), original)
            path.write_bytes(b"!" + original[1:])
            with self.assertRaisesRegex(ValueError, "SHA-256"):
                bundle.verify(self.output, texlive=True)
            path.write_bytes(original)
        shutil.rmtree(folder)
        with self.assertRaises(ValueError):
            bundle.verify(self.output, texlive=True)

    def test_archive_hash_is_checked_before_any_member_is_read(self):
        self.archives()
        (self.root / "amsmath.doc.tar.xz").write_bytes(b"bad")
        with patch.object(bundle.tarfile, "open", side_effect=AssertionError("unexpected unpack")):
            with self.assertRaisesRegex(ValueError, "SHA-256"):
                bundle.build(self.output, archives=self.root)
        self.assertFalse(self.output.exists())

    def test_wrong_archive_members_are_rejected_before_output(self):
        for args in (dict(omit="amstext.sty"), dict(change="size11.clo"),
                     dict(duplicate="article.cls"), dict(link="book.cls")):
            with self.subTest(**args):
                self.archives(**args)
                with self.assertRaises(ValueError):
                    bundle.build(self.output, archives=self.root)
                self.assertFalse(self.output.exists())

    def test_missing_and_linked_archives(self):
        self.archives()
        path = self.root / bundle.RUNTIME[0]
        moved = path.rename(self.root / "elsewhere")
        for linked in (False, True):
            if linked:
                path.symlink_to(moved)
            with self.assertRaises(ValueError):
                bundle.build(self.output, archives=self.root)
            self.assertFalse(self.output.exists())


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
