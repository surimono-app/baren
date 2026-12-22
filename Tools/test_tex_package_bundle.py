"""Exercise the local bundle generator without any network or project fixtures."""

from __future__ import annotations

from hashlib import sha256, sha512
from io import BytesIO, StringIO
import json
import os
from pathlib import Path
import shutil
import subprocess
import tarfile
import tempfile
import unittest
from unittest.mock import patch
from zipfile import ZipFile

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

    def test_optional_graphics_inventory(self):
        original, _ = bundle.plan(texlive=True, graphics=False)
        files, pins = bundle.plan(texlive=True, graphics=True)
        self.assertEqual(len(pins), 12)
        key = Path("catalog.json")
        releases = json.loads(files[key])["releases"]
        unchanged = [r for r in releases if r["id"]["package"] not in bundle.GRAPHICS_PACKAGES]
        self.assertEqual(unchanged, json.loads(original[key])["releases"])
        additions = [r for r in releases if r["id"]["package"] in bundle.GRAPHICS_PACKAGES]
        graphics, cfg, drivers, ifthen = additions
        self.assertEqual([r["id"]["package"] for r in additions], list(bundle.GRAPHICS_PACKAGES))
        self.assertEqual([len(r["files"]) for r in additions], [21, 2, 6, 1])
        self.assertEqual(graphics["dependencies"],
                         [dict(package=r["id"]["package"], version=r["id"]["version"]) for r in (cfg, drivers, ifthen)])
        self.assertFalse(cfg["dependencies"] or drivers["dependencies"] or ifthen["dependencies"])
        self.assertEqual(ifthen["files"][0]["path"], "ifthen.sty")
        self.assertEqual(len(bundle.inputs(files[key])), 49)
        self.assertEqual(len(bundle.members(files)), 52)  # 49 inputs and three notices
        with self.assertRaisesRegex(ValueError, "TeX Live"):
            bundle.plan(texlive=False, graphics=True)

    def test_real_graphics_archives_when_supplied(self):
        directory = os.environ.get("BAREN_TEXLIVE_GRAPHICS_ARCHIVES")
        if directory is None:
            self.skipTest("Set BAREN_TEXLIVE_GRAPHICS_ARCHIVES to check the twelve real archives")
        with tempfile.TemporaryDirectory() as temp:
            root = Path(temp) / "graphics bundle"
            bundle.build(root, archives=Path(directory), graphics=True)
            bundle.verify(root, texlive=True, graphics=True)
            with self.assertRaisesRegex(ValueError, "Unexpected"):
                bundle.verify(root, texlive=True)
            assets = root / bundle.ARCHIVE_FOLDER
            for index in (bundle.PINS, bundle.GRAPHICS_PINS):
                for name, entry in json.loads(index.read_bytes())["archives"].items():
                    self.assertEqual(sha512((assets / name).read_bytes()).hexdigest(), entry["containerSHA512"])
            self.assertEqual(len(list((root / "texmf").rglob("*.*"))), 49)

    def test_document_essentials_preserve_existing_releases(self):
        key = Path("catalog.json")
        previous, previous_pins = bundle.plan(texlive=True, graphics=True)
        files, pins = bundle.plan(texlive=True, graphics=True, essentials=True)
        self.assertEqual(len(pins), 26)
        self.assertLess(previous_pins.items(), pins.items())
        old = json.loads(previous[key])["releases"]
        releases = json.loads(files[key])["releases"]
        self.assertEqual([r for r in releases if r["id"]["package"] not in bundle.ESSENTIALS], old)
        inputs = bundle.inputs(files[key])
        self.assertEqual(len(inputs), 67)
        self.assertEqual(len(bundle.members(files)), 79)
        self.assertIn(Path("texmf/tex/generic/iftex/ifvtex.sty"), inputs)
        self.assertNotIn("multicol.sty", {path.name for path in inputs})
        self.assertTrue({"amsthm.sty", "geometry.sty", "longtable.sty", "array.sty", "tabularx.sty",
                         "booktabs.sty", "keyval.sty", "iftex.sty"} <= {path.name for path in inputs})
        versions = {r["id"]["package"]: r["id"]["version"] for r in releases}
        for release in releases:
            for dep in release["dependencies"]:
                self.assertEqual(versions[dep["package"]], dep["version"])
        with self.assertRaisesRegex(ValueError, "with-graphics"):
            bundle.plan(texlive=True, graphics=False, essentials=True)
        with self.assertRaisesRegex(ValueError, "TeX Live"):
            bundle.plan(texlive=False, graphics=True, essentials=True)

    def test_essentials_validate_package_identity_dependencies_and_notices(self):
        changes = {
            "archive list": lambda s: s["archives"].pop("tools.source.tar.xz"),
            "archive revisions": lambda s: s["archives"]["geometry.doc.tar.xz"].update(revision=1),
            "notices": lambda s: s["notices"].pop("doc/latex/amscls/00LICENSE.txt"),
            "releases": lambda s: s["releases"].append(s["releases"][0]),
            "release or dependency": lambda s: s["releases"][2]["dependencies"].pop(),
            "release or dependency for iftex": lambda s: s["releases"][3]["id"].update(version="1.0f"),
            "files": lambda s: s["releases"][4]["files"][0].update(path="multicol.sty"),
        }
        for reason, change in changes.items():
            with self.subTest(reason=reason), tempfile.TemporaryDirectory() as temp:
                extra = json.loads(bundle.ESSENTIALS_PINS.read_bytes())
                change(extra)
                index = Path(temp) / "essentials.json"
                index.write_text(json.dumps(extra))
                with patch.object(bundle, "ESSENTIALS_PINS", index), self.assertRaisesRegex(ValueError, reason):
                    bundle.plan(texlive=True, graphics=True, essentials=True)

    def test_real_document_essentials_when_supplied(self):
        directory = os.environ.get("BAREN_TEXLIVE_ESSENTIALS_ARCHIVES")
        if directory is None:
            self.skipTest("Set BAREN_TEXLIVE_ESSENTIALS_ARCHIVES to check the 26 real archives")
        with tempfile.TemporaryDirectory() as temp, patch.object(bundle.subprocess, "run") as run:
            root = Path(temp) / "document bundle"
            catalog = bundle.build(root, archives=Path(directory), graphics=True, essentials=True)
            self.assertEqual(catalog, bundle.verify(root, texlive=True, graphics=True, essentials=True))
            self.assertEqual(len(list((root / "texmf").rglob("*.*"))), 67)
            with self.assertRaisesRegex(ValueError, "Unexpected"):
                bundle.verify(root, texlive=True, graphics=True)
            assets = root / bundle.ARCHIVE_FOLDER
            for name, entry in json.loads(bundle.ESSENTIALS_PINS.read_bytes())["archives"].items():
                self.assertEqual(sha512((assets / name).read_bytes()).hexdigest(), entry["containerSHA512"])
            for path in (root / "catalog.json", root / "texmf/tex/generic/iftex/iftex.sty",
                         assets / "doc/latex/tools/manifest.txt", assets / "geometry.source.tar.xz"):
                original = path.read_bytes()
                path.write_bytes(original[:-1])
                with self.subTest(path=path.name), self.assertRaisesRegex(ValueError, "SHA-256"):
                    bundle.verify(root, texlive=True, graphics=True, essentials=True)
                path.write_bytes(original)
            run.assert_not_called()

    def test_publications_preserve_the_old_inventory_and_require_essentials(self):
        flags = dict(texlive=True, graphics=True, essentials=True)
        original, pins = bundle.plan(**flags)
        extended, more = bundle.plan(**flags, publications=True)
        self.assertEqual((original, pins), bundle.plan(**flags))
        self.assertEqual((len(pins), len(more)), (26, 60))
        self.assertEqual({name: more[name] for name in pins}, pins)
        self.assertEqual(len(bundle.inputs(extended[Path("catalog.json")])), 90)
        old = {r["id"]["package"]: r for r in json.loads(original[Path("catalog.json")])["releases"]}
        new = {r["id"]["package"]: r for r in json.loads(extended[Path("catalog.json")])["releases"]}
        self.assertEqual(len(new), 23)
        self.assertIn("ueuf.fd", {f["path"] for f in new["amsfonts"]["files"]})
        for name, release in old.items():
            if name == "amscls":
                self.assertNotEqual(new[name]["id"], release["id"])
                self.assertIn(release["files"][0], new[name]["files"])
            else:
                self.assertEqual(new[name], release)
        for release in new.values():
            for dep in release["dependencies"]:
                self.assertEqual(dep["version"], new[dep["package"]]["id"]["version"])
        with self.assertRaisesRegex(ValueError, "essentials"):
            bundle.plan(texlive=True, graphics=True, publications=True)

    def test_publication_inventory_rejects_incomplete_and_mixed_sets(self):
        def package(index, name):
            return next(r for r in index["releases"] if r["id"]["package"] == name)

        changes = (
            ("distributions", lambda s: s.update(databaseSHA256="0" * 64)),
            ("archive list", lambda s: s["archives"].pop("xcolor.source.tar.xz")),
            ("revisions", lambda s: s["archives"]["amsfonts.doc.tar.xz"].update(revision=0)),
            ("notices", lambda s: s["notices"].pop("doc/fonts/amsfonts/OFL.txt")),
            ("releases", lambda s: s["releases"].append(package(s, "colortbl"))),
            ("release or dependency", lambda s: package(s, "amscls")["id"].update(location="texlive-2024-r55378")),
            ("replace", lambda s: package(s, "amscls")["files"][-1].update(sha256="0" * 64)),
            ("dependency", lambda s: package(s, "epstopdf-pkg")["dependencies"].pop()),
            ("files", lambda s: package(s, "pdftexcmds")["files"][0].update(path="pdftexcmds.lua")),
        )
        for reason, change in changes:
            with self.subTest(reason=reason), tempfile.TemporaryDirectory() as temp:
                inventory = json.loads(bundle.PUBLICATION_PINS.read_bytes())
                change(inventory)
                index = Path(temp) / bundle.PUBLICATION_PINS.name
                index.write_text(json.dumps(inventory))
                with patch.object(bundle, "PUBLICATION_PINS", index), self.assertRaisesRegex(ValueError, reason):
                    bundle.plan(texlive=True, graphics=True, essentials=True, publications=True)

    def test_bibtex_and_latex_base_archives_are_distinct(self):
        def unpack(folder, *, duplicate=False, wrong_owner=False):
            # The BibTeX archive includes texmf-dist/ whereas the LaTeX archive does not.
            paths = {
                "latex.tar.xz": ["tex/latex/base/article.cls"],
                "amsmath.tar.xz": [],
                "bibtex.tar.xz": ["texmf-dist/bibtex/bst/base/plain.bst"],
                "natbib.tar.xz": ["bibtex/bst/natbib/plainnat.bst"],
                "bibtex.doc.tar.xz": ["texmf-dist/doc/bibtex/base/README"],
                "natbib.doc.tar.xz": ["doc/latex/natbib/README.1st", "doc/latex/natbib/README.v831b"],
            }
            digest = sha256(b"data").hexdigest()
            catalog = {"releases": [
                {"id": {"package": owner}, "files": [{"path": name, "sha256": digest}]}
                for owner, name in (("latex-classes", "article.cls"), ("bibtex", "plain.bst"), ("natbib", "plainnat.bst"))
            ]}
            notices = {"notices": dict.fromkeys(bundle.BIBLIOGRAPHY_NOTICES, digest)}
            files = {
                Path("catalog.json"): json.dumps(catalog).encode(),
                bundle.ARCHIVE_FOLDER / bundle.BIBLIOGRAPHY_PINS.name: json.dumps(notices).encode(),
            }
            if duplicate:
                paths["bibtex.tar.xz"].append("bibtex/bst/base/plain.bst")
            if wrong_owner:
                paths["latex.tar.xz"].append("bibtex/bst/base/plain.bst")
            pins = {}
            for name, members in paths.items():
                with tarfile.open(folder / name, "w:xz", preset=0) as archive:
                    for path in members:
                        member = tarfile.TarInfo(path)
                        member.size = 4
                        archive.addfile(member, BytesIO(b"data"))
                raw = (folder / name).read_bytes()
                pins[name] = sha256(raw).hexdigest(), len(raw)
            bundle.from_texlive(folder, files, pins)
            return files

        with tempfile.TemporaryDirectory() as temp:
            folder = Path(temp)
            files = unpack(folder)
            for path in ("tex/latex/base/article.cls", "bibtex/bst/base/plain.bst", "bibtex/bst/natbib/plainnat.bst"):
                self.assertEqual(files[Path("texmf") / path], b"data")
            with self.assertRaisesRegex(ValueError, "Unexpected TeX Live member"):
                unpack(folder, duplicate=True)
            with self.assertRaisesRegex(ValueError, "Wrong archive"):
                unpack(folder, wrong_owner=True)

    def test_bibliography_adds_independent_releases_and_keeps_publications(self):
        flags = dict(texlive=True, graphics=True, essentials=True, publications=True)
        old, fewer = bundle.plan(**flags)
        extended, more = bundle.plan(**flags, bibliography=True)
        catalog = Path("catalog.json")
        previous = json.loads(old[catalog])["releases"]
        current = json.loads(extended[catalog])["releases"]
        self.assertEqual([r for r in current if r in previous], previous)
        self.assertEqual([r["id"]["package"] for r in current if r not in previous], ["bibtex", "natbib"])
        self.assertEqual(len(more), 65)
        self.assertEqual({k: more[k] for k in fewer}, fewer)
        self.assertEqual(len(bundle.inputs(extended[catalog])), 98)
        with self.assertRaisesRegex(ValueError, "publications"):
            bundle.plan(texlive=True, graphics=True, essentials=True, bibliography=True)

    def test_bibliography_requires_one_release_per_package_and_its_originals(self):
        changes = (
            ("distributions", lambda s: s.update(databaseSHA256="0" * 64)),
            ("archive list", lambda s: s["archives"].pop("natbib.source.tar.xz")),
            ("revisions", lambda s: s["archives"]["bibtex.doc.tar.xz"].update(revision=0)),
            ("notices", lambda s: s["notices"].pop("doc/bibtex/base/README")),
            ("releases", lambda s: s["releases"].append(s["releases"][0])),
            ("release or dependency", lambda s: s["releases"][0]["id"].update(origin="downloaded")),
            ("dependency", lambda s: s["releases"][0]["dependencies"].append({"package": "natbib"})),
            ("files", lambda s: s["releases"][1]["files"][0].update(path="plain.bst")),
            ("files", lambda s: s["releases"][0]["files"].pop()),
        )
        for reason, change in changes:
            with self.subTest(reason=reason), tempfile.TemporaryDirectory() as temp:
                inventory = json.loads(bundle.BIBLIOGRAPHY_PINS.read_bytes())
                change(inventory)
                index = Path(temp) / bundle.BIBLIOGRAPHY_PINS.name
                index.write_text(json.dumps(inventory))
                with patch.object(bundle, "BIBLIOGRAPHY_PINS", index), self.assertRaisesRegex(ValueError, reason):
                    bundle.plan(texlive=True, graphics=True, essentials=True, publications=True, bibliography=True)

    def test_real_bibliography_archives_when_supplied(self):
        directory = os.environ.get("BAREN_TEXLIVE_BIBLIOGRAPHY_ARCHIVES")
        if not directory:
            self.skipTest("Set BAREN_TEXLIVE_BIBLIOGRAPHY_ARCHIVES to check all 65 archives")
        with tempfile.TemporaryDirectory() as temp, patch.object(bundle.subprocess, "run") as run:
            root = Path(temp) / "references"
            flags = dict(graphics=True, essentials=True, publications=True, bibliography=True)
            catalog = bundle.build(root, archives=Path(directory), **flags)
            self.assertEqual(catalog, bundle.verify(root, texlive=True, **flags))
            self.assertEqual(len([p for p in (root / "texmf").rglob("*") if p.is_file()]), 98)
            self.assertFalse((root / "texmf/bibtex/bib").exists())
            self.assertFalse((root / "texmf/tex/latex/natbib/bibentry.sty").exists())
            assets = root / bundle.ARCHIVE_FOLDER
            for name, entry in json.loads(bundle.BIBLIOGRAPHY_PINS.read_bytes())["archives"].items():
                self.assertEqual(sha512((assets / name).read_bytes()).hexdigest(), entry["containerSHA512"])
            with tarfile.open(assets / "natbib.source.tar.xz") as archive:
                self.assertIn("source/latex/natbib/natbib.dtx", archive.getnames())
            for path in (root / "texmf/bibtex/bst/base/alpha.bst", root / "texmf/bibtex/bst/natbib/plainnat.bst",
                         root / "texmf/tex/latex/natbib/natbib.sty", assets / "doc/bibtex/base/README",
                         assets / "natbib.source.tar.xz"):
                original = path.read_bytes()
                path.write_bytes(original[:-1])
                with self.assertRaises(ValueError):
                    bundle.verify(root, texlive=True, **flags)
                path.write_bytes(original)
            run.assert_not_called()

    def test_bibtex_styles_when_cli_and_archives_supplied(self):
        directory = os.environ.get("BAREN_TEXLIVE_BIBLIOGRAPHY_ARCHIVES")
        cli = os.environ.get("BAREN_BUNDLE_CLI")
        if not directory or not cli:
            self.skipTest("Set BAREN_BUNDLE_CLI and BAREN_TEXLIVE_BIBLIOGRAPHY_ARCHIVES for BibTeX")
        with tempfile.TemporaryDirectory() as temp:
            root = Path(temp)
            bundle.build(root / "bundle", archives=Path(directory), graphics=True, essentials=True,
                         publications=True, bibliography=True)
            for name, package in (("alpha.bst", "bibtex"), ("plainnat.bst", "natbib"), ("natbib.sty", "natbib")):
                query = subprocess.run(
                    [Path(cli).resolve(strict=True), "lookup-package", name, "--catalog", "bundle/catalog.json"],
                    cwd=root, capture_output=True, timeout=30, check=True,
                )
                answer = json.loads(query.stdout)
                self.assertFalse(answer["ambiguous"])
                self.assertEqual([item["id"]["package"] for item in answer["candidates"]], [package])
            (root / "refs.bib").write_text(
                "@book{entry, author={Jane Doe}, title={A Sample}, publisher={Press}, year={2025}}\n",
                encoding="ascii",
            )
            for style in ("abbrv", "alpha", "plain", "unsrt", "abbrvnat", "plainnat", "unsrtnat"):
                with self.subTest(style=style):
                    (root / "main.aux").write_text(
                        "\\citation{entry}\n\\bibstyle{" + style + "}\n\\bibdata{refs}\n", encoding="ascii"
                    )
                    result = subprocess.run(
                        [Path(cli).resolve(strict=True), "bibtex", "main.aux", "--texmf", "bundle/texmf"],
                        cwd=root, capture_output=True, timeout=30,
                    )
                    self.assertEqual(result.returncode, 0, result.stderr)
                    self.assertIn(b"\\bibitem", result.stdout)
                    self.assertIn(b"{entry}", result.stdout)
                    self.assertIn(b"Doe", result.stdout)
                    self.assertIn(b"2025", result.stdout)
            (root / "main.aux").unlink()
            (root / "main.tex").write_text(
                r"\documentclass{article}\usepackage{natbib}\begin{document}"
                r"\citet{entry}.\bibliographystyle{plainnat}\bibliography{refs}\end{document}" + "\n",
                encoding="ascii",
            )
            result = subprocess.run(
                [Path(cli).resolve(strict=True), "build", "main.tex", "--latex-engine", "pdflatex",
                 "--bibtex", "--texmf", "bundle/texmf", "--font-profile", "computer-modern",
                 "--emit", "json", "-o", "out"],
                cwd=root, capture_output=True, timeout=30,
            )
            self.assertEqual(result.returncode, 0, result.stderr)
            doc = json.loads((root / "out/pages.json").read_bytes())
            self.assertIn("natbib.sty", doc["inputs"])
            text = "".join(run["text"] for page in doc["pages"] for run in page["runs"])
            self.assertGreaterEqual(text.count("Doe"), 2)
            self.assertGreaterEqual(text.count("2025"), 2)

    def test_ams_class_fraktur_when_cli_and_archives_supplied(self):
        directory = os.environ.get("BAREN_TEXLIVE_PUBLICATION_ARCHIVES")
        cli = os.environ.get("BAREN_BUNDLE_CLI")
        if not directory or not cli:
            self.skipTest("Set BAREN_BUNDLE_CLI and BAREN_TEXLIVE_PUBLICATION_ARCHIVES for layout")
        with tempfile.TemporaryDirectory() as temp:
            root = Path(temp)
            bundle.build(root / "bundle", archives=Path(directory), graphics=True, essentials=True, publications=True)
            (root / "main.tex").write_text(
                r"\documentclass{amsart}\begin{document}$\mathfrak{g}$\end{document}" + "\n", encoding="ascii"
            )
            subprocess.run(
                [Path(cli).resolve(strict=True), "build", "main.tex", "--latex-engine", "latex",
                 "--texmf", "bundle/texmf", "--font-profile", "computer-modern", "--emit", "json", "-o", "out"],
                cwd=root, check=True, capture_output=True, timeout=30,
            )
            doc = json.loads((root / "out/pages.json").read_bytes())
            self.assertIn("amsfonts.sty", doc["inputs"])
            runs = [run for page in doc["pages"] for run in page["runs"] if run["role"] == "math"]
            self.assertEqual([(run["texFont"], run["texSlot"]) for run in runs], [("eufm10", 103)])

    def test_previous_catalog_digests(self):
        # Captured at bc39b058, 1b89d261 and 622f4a4b. A saved package
        # selection must see the same releases, dependency versions and file hashes.
        previous = (
            ("texlive", 5, "cf20b2369abf39c9966a816de78f9da23c20d5152c7113523d7378f49c38b48f"),
            ("graphics", 12, "ba82b8f8c29dc6ce1f33bf2ca11f4856d54dc219871d1e22a681c286934e0e95"),
            ("essentials", 26, "311e1866759bd65def354566f5416cfa9a4ed4d7aecbf7a1d4b143f634fa87b7"),
            ("publications", 60, "e652b3d6b9023d9398580211dd03ba0ccf833f8fdc0f74f8e28096a89ef8221b"),
            ("bibliography", 65, "857bba220b22bf1a454e84aa8debc724ccc2da78b66d68a25d1a90c96f0fb496"),
            ("documents", 80, "54388a59be34edd42b93f1e8f32e04dcc104e2c1546827d55d51adc3898604ed"),
            ("extra_classes", 83, "4e82475bf3e89361938e9dddf3e657c8eb99ddbc908c9cf2f9da9307cbef4247"),
        )
        flags = dict(texlive=False, graphics=False)
        files, pins = bundle.plan(**flags)
        self.assertFalse(pins)
        self.assertEqual(sha256(files[Path("catalog.json")]).hexdigest(), previous[0][2])
        for option, count, digest in previous:
            with self.subTest(option=option):
                flags[option] = True
                files, pins = bundle.plan(**flags)
                self.assertEqual(len(pins), count)
                self.assertEqual(sha256(files[Path("catalog.json")]).hexdigest(), digest)

    def test_documents_extend_tools_without_changing_smaller_inventories(self):
        flags = dict(texlive=True, graphics=True, essentials=True, publications=True, bibliography=True)
        original, pins = bundle.plan(**flags)
        extended, more = bundle.plan(**flags, documents=True)
        self.assertEqual((original, pins), bundle.plan(**flags))
        self.assertEqual((len(pins), len(more)), (65, 80))
        self.assertEqual({name: more[name] for name in pins}, pins)
        self.assertEqual(len(bundle.inputs(extended[Path("catalog.json")])), 117)
        old = {r["id"]["package"]: r for r in json.loads(original[Path("catalog.json")])["releases"]}
        new = {r["id"]["package"]: r for r in json.loads(extended[Path("catalog.json")])["releases"]}
        self.assertEqual(set(new) - set(old), {"jsclasses", "type1cm", "listings", "caption", "fancyhdr"})
        for name, release in old.items():
            if name != "tools":
                self.assertEqual(new[name], release)
                continue
            self.assertNotEqual(new[name]["id"], release["id"])
            self.assertEqual(new[name]["id"]["version"], release["id"]["version"])
            self.assertEqual(len(new[name]["files"]), 10)
            self.assertEqual([f for f in new[name]["files"] if f["path"] != "multicol.sty"], release["files"])
        for release in new.values():
            for dep in release["dependencies"]:
                self.assertEqual(dep["version"], new[dep["package"]]["id"]["version"])
        with self.assertRaisesRegex(ValueError, "bibliography"):
            bundle.plan(texlive=True, graphics=True, essentials=True, publications=True, documents=True)

    def test_documents_reject_missing_sources_wrong_versions_and_mixed_tools(self):
        def package(index, name):
            return next(r for r in index["releases"] if r["id"]["package"] == name)

        changes = (
            ("distributions", lambda s: s.update(databaseSHA256="0" * 64)),
            ("archive list", lambda s: s["archives"].pop("listings.source.tar.xz")),
            ("revisions", lambda s: s["archives"]["jsclasses.doc.tar.xz"].update(revision=0)),
            ("notices", lambda s: s["notices"].pop("doc/platex/jsclasses/LICENSE")),
            ("releases", lambda s: s["releases"].append(package(s, "jsclasses"))),
            ("release or dependency", lambda s: package(s, "tools")["id"].update(location="texlive-2024-r72739")),
            ("replace", lambda s: package(s, "tools")["files"][0].update(sha256="0" * 64)),
            ("dependency", lambda s: package(s, "jsclasses")["dependencies"].pop()),
            ("files", lambda s: package(s, "caption")["files"][0].update(path="caption2.sty")),
        )
        for reason, change in changes:
            with self.subTest(reason=reason), tempfile.TemporaryDirectory() as temp:
                inventory = json.loads(bundle.DOCUMENT_PINS.read_bytes())
                change(inventory)
                index = Path(temp) / bundle.DOCUMENT_PINS.name
                index.write_text(json.dumps(inventory))
                with patch.object(bundle, "DOCUMENT_PINS", index), self.assertRaisesRegex(ValueError, reason):
                    bundle.plan(texlive=True, graphics=True, essentials=True, publications=True,
                                bibliography=True, documents=True)

    def test_academic_inventory_preserves_all_existing_releases(self):
        flags = dict(texlive=True, graphics=True, essentials=True, publications=True, bibliography=True, documents=True)
        with self.assertRaisesRegex(ValueError, "extra-classes"):
            bundle.plan(**flags, academic=True)
        flags["extra_classes"] = True
        original, old = bundle.plan(**flags)
        extended, pins = bundle.plan(**flags, academic=True)
        self.assertEqual((original, old), bundle.plan(**flags))
        self.assertEqual((len(old), len(pins)), (83, 123))
        self.assertEqual({k: pins[k] for k in old}, old)
        catalog = extended[Path("catalog.json")]
        paths = bundle.inputs(catalog)
        self.assertEqual(len(paths), 176)
        self.assertIn(Path("texmf/tex/latex/l3packages/xparse/xparse.sty"), paths)
        self.assertIn(Path("texmf/tex/latex/base/shortvrb.sty"), paths)
        self.assertIn(Path("texmf/tex/generic/gettitlestring/gettitlestring.sty"), paths)
        self.assertNotIn(Path("texmf/tex/latex/hyperref/hyperref.sty"), paths)
        now = {r["id"]["package"]: r for r in json.loads(catalog)["releases"]}
        self.assertEqual(len(now), 47)
        self.assertEqual(json.loads(original[Path("catalog.json")])["formatVersion"], 1)
        self.assertEqual(json.loads(catalog)["formatVersion"], 2)
        self.assertIn("hyperref.sty", now["hyperref"]["projectMembers"])
        self.assertNotIn("nameref.sty", now["hyperref"]["projectMembers"])
        for release in json.loads(original[Path("catalog.json")])["releases"]:
            self.assertEqual(now[release["id"]["package"]], release)
        self.assertEqual(now["etoolbox"]["id"]["version"], "2.5l")
        self.assertEqual(now["etoolbox"]["id"]["location"], "texlive-2024-r73895")
        self.assertEqual(now["latex-base"]["id"]["version"], "2024-r73643")
        self.assertNotIn("hyperref", {d["package"] for d in now["memoir"]["dependencies"]})
        for name, deps in (("llncs", ["latex-classes", "oberdiek", "tools"]),
                           ("xpatch", ["etoolbox", "l3packages"]),
                           ("hyperref", ["gettitlestring", "refcount"])):
            self.assertEqual(now[name]["dependencies"],
                             [{"package": p, "version": now[p]["id"]["version"]} for p in deps])

    def test_academic_inventory_rejects_drift(self):
        def release(s, name):
            return next(r for r in s["releases"] if r["id"]["package"] == name)

        flags = dict(texlive=True, graphics=True, essentials=True, publications=True, bibliography=True,
                     documents=True, extra_classes=True, academic=True)
        changes = (
            ("archive list", lambda s: s["archives"].pop("l3kernel.source.tar.xz")),
            ("revisions", lambda s: s["archives"]["llncs.doc.tar.xz"].update(revision=0)),
            ("notices", lambda s: s["notices"].pop("doc/latex/llncs/README.md")),
            ("release or dependency", lambda s: release(s, "xpatch")["dependencies"].clear()),
            ("release or dependency", lambda s: release(s, "etoolbox")["id"].update(version="2.5")),
            ("release or dependency", lambda s: release(s, "latex-base")["id"].update(version="2024-r1")),
            ("files", lambda s: release(s, "hyperref")["files"][0].update(path="hyperref.sty")),
            ("project members", lambda s: release(s, "hyperref")["projectMembers"].pop()),
            ("project members", lambda s: release(s, "memoir").update(projectMembers=["other.sty"])),
        )
        for reason, edit in changes:
            with self.subTest(reason=reason), tempfile.TemporaryDirectory() as temp:
                data = json.loads(bundle.ACADEMIC_PINS.read_bytes())
                edit(data)
                index = Path(temp) / bundle.ACADEMIC_PINS.name
                index.write_text(json.dumps(data))
                with patch.object(bundle, "ACADEMIC_PINS", index), self.assertRaisesRegex(ValueError, reason):
                    bundle.plan(**flags)

    def test_academic_sources_and_integrity(self):
        directory = os.environ.get("BAREN_TEXLIVE_ACADEMIC_ARCHIVES")
        if not directory:
            self.skipTest("Set BAREN_TEXLIVE_ACADEMIC_ARCHIVES to check all 123 archives")
        flags = dict(graphics=True, essentials=True, publications=True, bibliography=True,
                     documents=True, extra_classes=True, academic=True)
        with tempfile.TemporaryDirectory() as temp:
            root = Path(temp) / "academic"
            with patch.object(bundle.subprocess, "run") as run:
                catalog = bundle.build(root, archives=Path(directory), **flags)
                self.assertEqual(catalog, bundle.verify(root, texlive=True, **flags))
                run.assert_not_called()
            assets = root / bundle.ARCHIVE_FOLDER
            for name, entry in json.loads(bundle.ACADEMIC_PINS.read_bytes())["archives"].items():
                self.assertEqual(sha512((assets / name).read_bytes()).hexdigest(), entry["containerSHA512"])
            self.assertIn(b"CC BY", (assets / "doc/latex/llncs/README.md").read_bytes())
            with tarfile.open(assets / "hyperref.tar.xz", "r:xz") as archive:
                members = sorted(Path(f.name).name for f in archive
                                 if f.isfile() and Path(f.name).parent == Path("tex/latex/hyperref"))
            release = next(r for r in json.loads(catalog)["releases"] if r["id"]["package"] == "hyperref")
            self.assertEqual(sorted([f["path"] for f in release["files"]] + release["projectMembers"]), members)
            self.assertEqual([p.name for p in (root / "texmf/tex/latex/hyperref").iterdir()], ["nameref.sty"])
            for path in (root / "texmf/tex/latex/l3packages/xparse/xparse.sty",
                         root / "texmf/tex/latex/elsarticle/elsarticle.cls",
                         root / "texmf/tex/latex/base/t1cmr.fd", assets / "doc/latex/llncs/README.md",
                         assets / "oberdiek.source.tar.xz"):
                data = path.read_bytes()
                path.write_bytes(data[:-1])
                with self.subTest(name=path.name), self.assertRaises(ValueError):
                    bundle.verify(root, texlive=True, **flags)
                path.write_bytes(data)

    def test_academic_documents_when_cli_and_archives_supplied(self):
        directory = os.environ.get("BAREN_TEXLIVE_ACADEMIC_ARCHIVES")
        cli = os.environ.get("BAREN_BUNDLE_CLI")
        if not directory or not cli:
            self.skipTest("Set BAREN_TEXLIVE_ACADEMIC_ARCHIVES and BAREN_BUNDLE_CLI to typeset academic documents")
        with tempfile.TemporaryDirectory() as temp:
            root = Path(temp) / "academic"
            catalog = bundle.build(root, archives=Path(directory), graphics=True, essentials=True,
                                   publications=True, bibliography=True, documents=True,
                                   extra_classes=True, academic=True)
            releases = {r["id"]["package"]: r for r in json.loads(catalog)["releases"]}

            def planned_inputs(*roots):
                pending, seen, paths = list(roots), set(), set()
                while pending:
                    name = pending.pop()
                    if name not in seen:
                        seen.add(name)
                        paths.update(f["path"] for f in releases[name]["files"])
                        pending.extend(d["package"] for d in releases[name].get("dependencies", []))
                return paths

            title = r"\title{Blue Ocean}\author{Ada Moon}"
            abstract = r"\begin{abstract}Calm Water\end{abstract}"
            documents = (
                ("llncs", "", {"aliascnt.sty", "remreset.sty", "multicol.sty"},
                 title + r"\institute{Wave Lab}\maketitle" + abstract,
                 "BlueOceanAdaMoonWaveLabAbstract.CalmWater1ProofPaper"),
                ("memoir", "", {"mem10.clo", "shortvrb.sty", "nameref.sty"},
                 abstract, "AbstractCalmWater0.1ProofPaper"),
                ("elsarticle", "", {"article.cls", "natbib.sty", "etoolbox.sty"},
                 r"\begin{frontmatter}" + title + abstract + r"\end{frontmatter}",
                 "BlueOceanAdaMoonAbstractCalmWater1.ProofPaper"),
                ("elsarticle", "[3p]", {"geometry.sty", "iftex.sty", "natbib.sty"},
                 r"\begin{frontmatter}" + title + abstract + r"\end{frontmatter}",
                 "BlueOceanAdaMoonAbstractCalmWater1.ProofPaper"),
            )
            for cls, option, deps, front, expected in documents:
                with self.subTest(document=cls, option=option):
                    source = (rf"\documentclass{option}{{{cls}}}\begin{{document}}" + front
                              + r"\section{Proof}Paper\end{document}" + "\n")
                    (Path(temp) / "main.tex").write_text(source, encoding="utf-8")
                    output = Path(temp) / ("out-" + cls + option)
                    result = subprocess.run(
                        [Path(cli).resolve(strict=True), "build", "main.tex", "--latex-engine", "pdflatex",
                         "--texmf", str(root / "texmf"), "--font-profile", "computer-modern",
                         "--emit", "json", "-o", str(output)], cwd=temp, capture_output=True, timeout=30)
                    self.assertEqual(result.returncode, 0, result.stderr)
                    doc = json.loads((output / "pages.json").read_bytes())
                    self.assertTrue((deps | {cls + ".cls"}).issubset(doc["inputs"]), doc["inputs"])
                    # memoir resolves nameref from the selected hyperref release on demand.
                    # Geometry is an option of elsarticle, not required by the default layout.
                    extra = ["hyperref"] if cls == "memoir" else ["geometry"] if option == "[3p]" else []
                    observed = set(doc["inputs"]) - {"main.tex", "main.aux"}
                    self.assertEqual(observed - planned_inputs(cls, *extra), set())
                    self.assertIn(expected, "".join(r["text"] for p in doc["pages"] for r in p["runs"]))

    def test_psnfss_is_optional_and_preserves_existing_releases(self):
        with self.assertRaisesRegex(ValueError, "graphics"):
            bundle.plan(texlive=True, graphics=False, psnfss=True)
        for options in ({}, dict(essentials=True, publications=True, bibliography=True, documents=True,
                                 extra_classes=True, academic=True)):
            flags = dict(texlive=True, graphics=True, **options)
            before, pins = bundle.plan(**flags)
            after, enlarged = bundle.plan(**flags, psnfss=True)
            self.assertEqual((before, pins), bundle.plan(**flags))
            self.assertEqual({k: enlarged[k] for k in pins}, pins)
            self.assertEqual(len(enlarged), len(pins) + 3)
            self.assertEqual(json.loads(after[Path("catalog.json")])["formatVersion"], 2)
            previous = json.loads(before[Path("catalog.json")])["releases"]
            current = json.loads(after[Path("catalog.json")])["releases"]
            self.assertEqual([r for r in current if r["id"]["package"] != "psnfss"], previous)
            paths = bundle.inputs(after[Path("catalog.json")])
            self.assertEqual(len(paths), len(bundle.inputs(before[Path("catalog.json")])) + 12)
            self.assertIn(Path("texmf/tex/latex/psnfss/ot1ptm.fd"), paths)
            self.assertNotIn(Path("texmf/tex/latex/psnfss/mathptmx.sty"), paths)
            self.assertNotIn(Path("texmf/tex/latex/psnfss/ot1ppl.fd"), paths)

    def test_psnfss_inventory_rejects_drift(self):
        def change_owner(data):
            data["releases"][0]["projectMembers"][0] = "unknown.sty"

        def add_input(data):
            data["releases"][0]["files"].append({"path": "dummy.sty", "sha256": "1" * 64})

        def mix_sources(data):
            data["archives"]["psnfss.source.tar.xz"]["revision"] += 1

        for change, error in ((change_owner, "project members"), (add_input, "files"), (mix_sources, "revision")):
            with self.subTest(change=change.__name__), tempfile.TemporaryDirectory() as temp:
                data = json.loads(bundle.PSNFSS_PINS.read_bytes())
                change(data)
                index = Path(temp) / bundle.PSNFSS_PINS.name
                index.write_text(json.dumps(data))
                with patch.object(bundle, "PSNFSS_PINS", index), self.assertRaisesRegex(ValueError, error):
                    bundle.plan(texlive=True, graphics=True, psnfss=True)

    def test_psnfss_keeps_the_original_and_only_exposes_selected_inputs(self):
        directory = os.environ.get("BAREN_TEXLIVE_PSNFSS_ARCHIVES")
        if not directory:
            self.skipTest("Set BAREN_TEXLIVE_PSNFSS_ARCHIVES to check PSNFSS originals")
        with tempfile.TemporaryDirectory() as temp:
            root = Path(temp) / "bundle"
            flags = dict(graphics=True, psnfss=True)
            with patch.object(bundle.subprocess, "run") as run:
                catalog = bundle.build(root, archives=Path(directory), **flags)
                self.assertEqual(catalog, bundle.verify(root, texlive=True, **flags))
                run.assert_not_called()
            assets = root / bundle.ARCHIVE_FOLDER
            for name, entry in json.loads(bundle.PSNFSS_PINS.read_bytes())["archives"].items():
                self.assertEqual(sha512((assets / name).read_bytes()).hexdigest(), entry["containerSHA512"])
            release = next(r for r in json.loads(catalog)["releases"] if r["id"]["package"] == "psnfss")
            with tarfile.open(assets / "psnfss.tar.xz", "r:xz") as archive:
                members = sorted(Path(m.name).name for m in archive
                                 if m.isfile() and Path(m.name).parent == Path("tex/latex/psnfss"))
            active = [item["path"] for item in release["files"]]
            self.assertEqual(sorted(active + release["projectMembers"]), members)
            path = root / "texmf/tex/latex/psnfss"
            self.assertEqual(sorted(p.name for p in path.iterdir()), active)
            original = root / "Notices/PSNFSS-Times/psnfss-original.zip"
            with ZipFile(original) as archive:
                manifest = archive.read("psnfss/manifest.txt").decode("ascii").split("\n\n")[1]
                for line in manifest.strip().splitlines():
                    self.assertIn("psnfss/" + line.split()[0], archive.namelist())
                with ZipFile(BytesIO(archive.read("psnfss/lw35nfss.zip"))) as fonts:
                    for fd in path.glob("*.fd"):
                        source = fonts.read("lw35nfss/tex/latex/psnfss/" + fd.name)
                        self.assertEqual(fd.read_bytes(), source.replace(b"\r\n", b"\n"))
            for target in (original, path / "ot1ptm.fd", assets / "doc/latex/psnfss/manifest.txt"):
                saved = target.read_bytes()
                target.write_bytes(saved[:-1])
                with self.assertRaisesRegex(ValueError, "SHA-256"):
                    bundle.verify(root, texlive=True, **flags)
                target.write_bytes(saved)
            with self.assertRaisesRegex(ValueError, "Unexpected"):
                bundle.verify(root, texlive=True, graphics=True)

    def test_psnfss_text_faces(self):
        directory = os.environ.get("BAREN_TEXLIVE_PSNFSS_ARCHIVES")
        cli = os.environ.get("BAREN_BUNDLE_CLI")
        if not directory or not cli:
            self.skipTest("Set BAREN_TEXLIVE_PSNFSS_ARCHIVES and BAREN_BUNDLE_CLI to test text faces")
        with tempfile.TemporaryDirectory() as temp:
            def typeset(root, name, preamble, body):
                source = (r"\documentclass{article}" + preamble
                          + r"\usepackage{times,helvet,courier}\begin{document}"
                          + body + r"\end{document}" + "\n")
                (Path(temp) / "main.tex").write_text(source, encoding="utf-8")
                output = Path(temp) / name
                run = subprocess.run(
                    [Path(cli).resolve(strict=True), "build", "main.tex", "--latex-engine", "pdflatex",
                     "--texmf", str(root / "texmf"), "--font-profile", "computer-modern",
                     "--emit", "json", "-o", str(output)], cwd=temp, capture_output=True, timeout=30)
                return run, output / "pages.json"

            basic = Path(temp) / "basic"
            complete = Path(temp) / "complete"
            bundle.build(basic, archives=Path(directory), graphics=True, psnfss=True)
            bundle.build(complete, archives=Path(directory), graphics=True, essentials=True, publications=True,
                         bibliography=True, documents=True, extra_classes=True, academic=True, psnfss=True)
            sample = r"Orchid \textsf{Tulip} \texttt{Pine} \emph{Elm} \textbf{Fir}."
            for root, encoding, option, suffix in ((basic, "ot1", "", "7t"), (complete, "ot1", "", "7t"),
                                                   (complete, "t1", r"\usepackage[T1]{fontenc}", "8t")):
                result, pages = typeset(root, root.name + "-" + encoding, option, sample)
                self.assertEqual(result.returncode, 0, result.stderr[-512:])
                doc = json.loads(pages.read_bytes())
                self.assertIn("keyval.sty", doc["inputs"])
                for family in ("ptm", "pcr", "phv"):
                    self.assertIn(encoding + family + ".fd", doc["inputs"])
                runs = [r for page in doc["pages"] for r in page["runs"]]
                expected = (("Orchid", "ptmr"), ("Tulip", "phvr"), ("Pine", "pcrr"),
                            ("Elm", "ptmri"), ("Fir", "ptmb"), (".", "ptmr"))
                self.assertEqual([(r["role"], r["text"], r["texFont"]) for r in runs],
                                 [("body", c, font + suffix) for word, font in expected for c in word]
                                 + [("footer", "1", "ptmr" + suffix)])

            result, pages = typeset(basic, "symbols", "", r"\texteuro{}\texttt{\textdegree{}}")
            self.assertEqual(result.returncode, 0, result.stderr[-512:])
            doc = json.loads(pages.read_bytes())
            self.assertTrue({"ts1ptm.fd", "ts1pcr.fd"}.issubset(doc["inputs"]))
            self.assertEqual([(r["text"], r["texFont"], r["texSlot"]) for page in doc["pages"]
                              for r in page["runs"] if r["role"] == "body"],
                             [("€", "ptmr8c", 191), ("°", "pcrr8c", 176)])
            result, pages = typeset(basic, "missing-symbols", "", r"Before \textsf{\texteuro{}} after")
            self.assertNotEqual(result.returncode, 0)
            self.assertIn(b"Unavailable PSNFSS TS1 companion: phvr8c", result.stderr)
            self.assertFalse(pages.exists())
            result, pages = typeset(basic, "scaled", r"\usepackage[scaled=0.5]{helvet}", r"A\textsf{A}")
            self.assertNotEqual(result.returncode, 0)
            self.assertIn(b"Fixed-size NFSS text is unsupported", result.stderr)
            self.assertFalse(pages.exists())

    def test_additional_classes_keep_the_earlier_releases(self):
        flags = dict(texlive=True, graphics=True, essentials=True, publications=True, bibliography=True)
        with self.assertRaisesRegex(ValueError, "documents"):
            bundle.plan(**flags, extra_classes=True)
        original, old = bundle.plan(**flags, documents=True)
        extended, pins = bundle.plan(**flags, documents=True, extra_classes=True)
        self.assertEqual((original, old), bundle.plan(**flags, documents=True))
        self.assertEqual((len(old), len(pins)), (80, 83))
        self.assertEqual({k: pins[k] for k in old}, old)
        catalog = extended[Path("catalog.json")]
        self.assertEqual(len(bundle.inputs(catalog)), 131)
        now = {r["id"]["package"]: r for r in json.loads(catalog)["releases"]}
        self.assertEqual(len(now), 32)
        for release in json.loads(original[Path("catalog.json")])["releases"]:
            self.assertEqual(now[release["id"]["package"]], release)
        for name, deps in (("exam", ["ifthen", "latex-classes"]), ("koma-script", ["graphics"])):
            self.assertEqual(now[name]["dependencies"],
                             [{"package": p, "version": now[p]["id"]["version"]} for p in deps])
        changes = (
            ("archive list", lambda s: s["archives"].pop("exam.doc.tar.xz")),
            ("revisions", lambda s: s["archives"]["exam.doc.tar.xz"].update(revision=0)),
            ("notices", lambda s: s["notices"].pop("doc/latex/koma-script/MANIFEST.md")),
            ("release or dependency", lambda s: s["releases"][0]["dependencies"].clear()),
            ("files", lambda s: s["releases"][1]["files"][0].update(path="scrletter.sty")),
        )
        for reason, edit in changes:
            with self.subTest(reason=reason), tempfile.TemporaryDirectory() as temp:
                data = json.loads(bundle.EXTRA_CLASS_PINS.read_bytes())
                edit(data)
                index = Path(temp) / bundle.EXTRA_CLASS_PINS.name
                index.write_text(json.dumps(data))
                with patch.object(bundle, "EXTRA_CLASS_PINS", index), self.assertRaisesRegex(ValueError, reason):
                    bundle.plan(**flags, documents=True, extra_classes=True)

    def test_combined_archive_keeps_only_selected_members(self):
        source = "source/latex/koma-script/scrmain.ins"
        cls = "tex/latex/koma-script/scrartcl.cls"
        info = "doc/latex/koma-script/MANIFEST.md"
        names = (source, cls, info)
        expected = {Path("texmf") / cls: sha256(cls.encode()).hexdigest(),
                    bundle.ARCHIVE_FOLDER / info: sha256(info.encode()).hexdigest()}
        name = "koma-script.tar.xz"
        with tempfile.TemporaryDirectory() as temp:
            archive = Path(temp) / name
            with tarfile.open(archive, mode="w:xz") as tar:
                for path in names:
                    member = tarfile.TarInfo(path)
                    member.size = len(path.encode())
                    tar.addfile(member, BytesIO(path.encode()))
            data = archive.read_bytes()
            pins = {name: (sha256(data).hexdigest(), len(data))}
            files = {}
            with patch.object(bundle, "members", return_value=expected), patch.object(bundle, "RUNTIME", (name,)):
                bundle.from_texlive(Path(temp), files, pins)
            self.assertEqual(files, {bundle.ARCHIVE_FOLDER / name: data, Path("texmf") / cls: cls.encode(),
                                     bundle.ARCHIVE_FOLDER / info: info.encode()})

    def test_real_extra_class_archives_when_supplied(self):
        directory = os.environ.get("BAREN_TEXLIVE_CLASS_ARCHIVES")
        if not directory:
            self.skipTest("Set BAREN_TEXLIVE_CLASS_ARCHIVES to check the complete 83 archives")
        flags = dict(graphics=True, essentials=True, publications=True, bibliography=True,
                     documents=True, extra_classes=True)
        with tempfile.TemporaryDirectory() as temp:
            root = Path(temp) / "classes"
            with patch.object(bundle.subprocess, "run") as run:
                catalog = bundle.build(root, archives=Path(directory), **flags)
                self.assertEqual(catalog, bundle.verify(root, texlive=True, **flags))
                run.assert_not_called()
            assets = root / bundle.ARCHIVE_FOLDER
            for name, entry in json.loads(bundle.EXTRA_CLASS_PINS.read_bytes())["archives"].items():
                self.assertEqual(sha512((assets / name).read_bytes()).hexdigest(), entry["containerSHA512"])
            with tarfile.open(assets / "exam.doc.tar.xz") as archive:
                self.assertIn("doc/latex/exam/examdoc.tex", archive.getnames())
            with tarfile.open(assets / "koma-script.tar.xz") as archive:
                for name in ("source/latex/koma-script/scrmain.ins", "source/latex/koma-script/scrkernel-pseudolengths.dtx",
                             "doc/latex/koma-script/MANIFEST.md", "doc/latex/koma-script/lppl.txt"):
                    self.assertIn(name, archive.getnames())
            self.assertFalse((root / "texmf/doc").exists())
            self.assertFalse((root / "texmf/tex/latex/koma-script/scrlttr2.cls").exists())
            for path in (root / "texmf/tex/latex/koma-script/scrlfile-hook.sty",
                         root / "texmf/tex/latex/exam/exam.cls", assets / "doc/latex/koma-script/MANIFEST.md",
                         assets / "exam.doc.tar.xz"):
                data = path.read_bytes()
                path.write_bytes(data[:-1])
                with self.subTest(name=path.name), self.assertRaises(ValueError):
                    bundle.verify(root, texlive=True, **flags)
                path.write_bytes(data)

    def test_extra_class_inputs_when_cli_and_archives_supplied(self):
        directory = os.environ.get("BAREN_TEXLIVE_CLASS_ARCHIVES")
        cli = os.environ.get("BAREN_BUNDLE_CLI")
        if not directory or not cli:
            self.skipTest("Set BAREN_TEXLIVE_CLASS_ARCHIVES and BAREN_BUNDLE_CLI to typeset the four classes")
        with tempfile.TemporaryDirectory() as temp:
            root = Path(temp) / "classes"
            bundle.build(root, archives=Path(directory), graphics=True, essentials=True, publications=True,
                         bibliography=True, documents=True, extra_classes=True)
            for cls in ("scrartcl", "scrreprt", "scrbook", "exam"):
                with self.subTest(document=cls):
                    deps = {"scrbase.sty", "keyval.sty", "scrsize11pt.clo", "tocbasic.sty", "typearea.sty"}
                    body, text = r"\section{Alpha}Paper", "AlphaPaper"
                    if cls in ("scrreprt", "scrbook"):
                        body = r"\tableofcontents\chapter{Seed}" + body
                    elif cls == "exam":
                        body = r"\begin{questions}\question[5] What is $x$?\end{questions}"
                        text, deps = "(5points)Whatisx?", {"article.cls", "ifthen.sty", "size10.clo"}
                    source = rf"\documentclass{{{cls}}}\begin{{document}}{body}\end{{document}}" + "\n"
                    (Path(temp) / "main.tex").write_text(source, encoding="utf-8")
                    output = Path(temp) / ("out-" + cls)
                    result = subprocess.run(
                        [Path(cli).resolve(strict=True), "build", "main.tex", "--latex-engine", "pdflatex",
                         "--texmf", str(root / "texmf"), "--font-profile", "computer-modern",
                         "--emit", "json", "-o", str(output)], cwd=temp, capture_output=True, timeout=30)
                    self.assertEqual(result.returncode, 0, result.stderr)
                    doc = json.loads((output / "pages.json").read_bytes())
                    self.assertTrue((deps | {cls + ".cls"}).issubset(doc["inputs"]), doc["inputs"])
                    rendered = "".join(r["text"] for p in doc["pages"] for r in p["runs"])
                    self.assertIn(text, rendered)
                    if cls in ("scrreprt", "scrbook"):
                        self.assertIn("main.toc", doc["inputs"])
                        self.assertIn("Contents", rendered)
                        self.assertEqual(rendered.count("Seed"), 2)
                        self.assertEqual(rendered.count("Alpha"), 2)

            # A heading alone works in this class. Its contents path must
            # diagnose the unsupported material instead of dropping entries.
            source = r"\documentclass{scrartcl}\begin{document}\tableofcontents\section{A}B\end{document}"
            (Path(temp) / "main.tex").write_text(source + "\n", encoding="utf-8")
            result = subprocess.run(
                [Path(cli).resolve(strict=True), "build", "main.tex", "--latex-engine", "pdflatex",
                 "--texmf", str(root / "texmf"), "--font-profile", "computer-modern",
                 "--emit", "json", "-o", str(Path(temp) / "article-toc")], cwd=temp, capture_output=True, timeout=30)
            self.assertNotEqual(result.returncode, 0)
            self.assertIn(b"Removing vertical glue with unskip is unsupported", result.stderr)

    def test_real_document_archives_when_supplied(self):
        directory = os.environ.get("BAREN_TEXLIVE_DOCUMENT_ARCHIVES")
        if directory is None:
            self.skipTest("Set BAREN_TEXLIVE_DOCUMENT_ARCHIVES to check the 80 real archives")
        with tempfile.TemporaryDirectory() as temp, patch.object(bundle.subprocess, "run") as run:
            root = Path(temp) / "documents"
            flags = dict(graphics=True, essentials=True, publications=True, bibliography=True, documents=True)
            catalog = bundle.build(root, archives=Path(directory), **flags)
            self.assertEqual(catalog, bundle.verify(root, texlive=True, **flags))
            self.assertEqual(len([p for p in (root / "texmf").rglob("*") if p.is_file()]), 117)
            self.assertFalse((root / "texmf/tex/latex/jsclasses").exists())
            self.assertFalse((root / "texmf/tex/platex/jsclasses/jspf.cls").exists())
            assets = root / bundle.ARCHIVE_FOLDER
            for name, entry in json.loads(bundle.DOCUMENT_PINS.read_bytes())["archives"].items():
                self.assertEqual(sha512((assets / name).read_bytes()).hexdigest(), entry["containerSHA512"])
            with tarfile.open(assets / "jsclasses.source.tar.xz") as archive:
                self.assertIn("source/platex/jsclasses/jsclasses.dtx", archive.getnames())
            # The complete Tools Bundle and the additional statement travel with multicol.
            manifest = (assets / "doc/latex/tools/manifest.txt").read_text().splitlines()
            required = {line for line in manifest if line and line[0].isalnum() and "." in line}
            self.assertIn("multicol.dtx", required)
            available = set()
            for name in ("tools.tar.xz", "tools.doc.tar.xz", "tools.source.tar.xz"):
                with tarfile.open(assets / name) as archive:
                    available.update(Path(m.name).name for m in archive if m.isfile())
            self.assertFalse(required - available)
            columns = root / "texmf/tex/latex/tools/multicol.sty"
            self.assertIn(b"Moral obligation for using multicol", columns.read_bytes())
            for path in (root / "texmf/tex/platex/jsclasses/jsarticle.cls", root / "texmf/tex/latex/listings/listings.cfg",
                         root / "texmf/tex/latex/caption/subcaption.sty", root / "texmf/tex/latex/caption/caption-ams-smf.sto",
                         assets / "doc/platex/jsclasses/LICENSE",
                         assets / "type1cm.source.tar.xz", columns):
                original = path.read_bytes()
                path.write_bytes(original[:-1])
                with self.subTest(path=path.name), self.assertRaises(ValueError):
                    bundle.verify(root, texlive=True, **flags)
                path.write_bytes(original)
            run.assert_not_called()

    def test_document_inputs_when_cli_and_archives_supplied(self):
        directory = os.environ.get("BAREN_TEXLIVE_DOCUMENT_ARCHIVES")
        cli = os.environ.get("BAREN_BUNDLE_CLI")
        if not directory or not cli:
            self.skipTest("Set BAREN_BUNDLE_CLI and BAREN_TEXLIVE_DOCUMENT_ARCHIVES for document builds")
        cases = (
            ("uplatex", "{jsarticle}", r"", "日本語の本文", "日本語の本文", ["jsarticle.cls", "jslogo.sty"]),
            ("uplatex", "[uplatex,nomag*,11pt]{jsarticle}", r"", "日本語", "日本語",
             ["jsarticle.cls", "jslogo.sty", "type1cm.sty"]),
            ("uplatex", "[uplatex,nomag*,10pt]{jsarticle}", r"", "日本語", "日本語",
             ["jsarticle.cls", "jslogo.sty", "type1cm.sty"]),
            ("uplatex", "[uplatex,nomag*,10pt]{jsreport}", r"", "日本語", "日本語",
             ["jsreport.cls", "jslogo.sty", "type1cm.sty"]),
            ("uplatex", "[uplatex,nomag*,11pt]{jsreport}", r"", "日本語", "日本語",
             ["jsreport.cls", "jslogo.sty", "type1cm.sty"]),
            ("uplatex", "[uplatex]{jsbook}", r"", r"\pagestyle{plain}日本語", "日本語", ["jsbook.cls", "jslogo.sty"]),
            ("uplatex", "{jsreport}", r"", "和文の本文", "和文の本文", ["jsreport.cls", "jslogo.sty"]),
            ("pdflatex", "{amsart}", r"\usepackage{caption}",
             r"\begin{figure}[h]A\caption{Fruit}\end{figure}", "AFigure1.Fruit",
             ["amsart.cls", "caption.sty", "caption3.sty", "caption-ams-smf.sto"]),
            ("pdflatex", "{amsbook}", r"\usepackage{caption}",
             r"{\captionof{figure}{Fruit}\par}", "Figure1.Fruit",
             ["amsbook.cls", "caption.sty", "caption3.sty", "caption-ams-smf.sto"]),
            ("pdflatex", "{article}", r"\usepackage{subcaption}",
             r"\begin{figure}\centering A\caption{Fruit}\end{figure}", "Figure1:Fruit",
             ["subcaption.sty", "caption.sty", "caption3.sty"]),
            ("pdflatex", "{article}", r"\usepackage{listings}",
             "\\begin{lstlisting}[language=Python]\nprint(42)\n\\end{lstlisting}\n", "print(42)",
             ["listings.sty", "listings.cfg", "lstpatch.sty", "lstmisc.sty", "lstlang1.sty"]),
            ("pdflatex", "{article}", r"\usepackage{fancyhdr,multicol}\pagestyle{fancy}\fancyhead[L]{Paper}",
             r"\begin{multicols}{2}Alpha\par Beta\end{multicols}", "PaperAlphaBeta",
             ["fancyhdr.sty", "multicol.sty"]),
        )
        with tempfile.TemporaryDirectory() as temp:
            root = Path(temp)
            pack = root / "bundle"
            bundle.build(pack, archives=Path(directory), graphics=True, essentials=True,
                         publications=True, bibliography=True, documents=True)
            for i, (engine, cls, setup, body, expected, inputs) in enumerate(cases):
                with self.subTest(engine=engine, inputs=inputs):
                    output = root / f"out{i}"
                    source = rf"\documentclass{cls}" + setup + "\\begin{document}\n" + body + "\n\\end{document}\n"
                    (root / "main.tex").write_text(source, encoding="utf-8")
                    result = subprocess.run(
                        [Path(cli).resolve(strict=True), "build", "main.tex", "--latex-engine", engine,
                         "--texmf", str(pack / "texmf"), "--font-profile", "computer-modern",
                         "--emit", "json", "-o", str(output)],
                        cwd=root, capture_output=True, timeout=30,
                    )
                    self.assertEqual(result.returncode, 0, result.stderr)
                    doc = json.loads((output / "pages.json").read_bytes())
                    runs = [run for page in doc["pages"] for run in page["runs"]]
                    text = "".join(run["text"] for run in runs)
                    self.assertIn(expected, text)
                    self.assertTrue(set(inputs).issubset(doc["inputs"]), doc["inputs"])
                    if engine == "uplatex":
                        # The jsbook page number precedes the first Japanese glyph in paint order.
                        first = runs[1] if "jsbook.cls" in inputs else runs[0]
                        self.assertEqual(first["japaneseFont"], "upjisr-h")
                    if "multicol.sty" in inputs:
                        first, second = (next(run for run in runs if run["text"] == letter) for letter in "AB")
                        self.assertEqual(first["ySP"], second["ySP"])
                        self.assertGreater(second["xSP"] - first["xSP"], 100 * 65536)

    def test_real_publication_archives_when_supplied(self):
        directory = os.environ.get("BAREN_TEXLIVE_PUBLICATION_ARCHIVES")
        if directory is None:
            self.skipTest("Set BAREN_TEXLIVE_PUBLICATION_ARCHIVES to check the 60 real archives")
        with tempfile.TemporaryDirectory() as temp, patch.object(bundle.subprocess, "run") as run:
            root = Path(temp) / "publications"
            flags = dict(graphics=True, essentials=True, publications=True)
            catalog = bundle.build(root, archives=Path(directory), **flags)
            self.assertEqual(catalog, bundle.verify(root, texlive=True, **flags))
            self.assertEqual(len([p for p in (root / "texmf").rglob("*") if p.is_file()]), 90)
            with self.assertRaisesRegex(ValueError, "Unexpected"):
                bundle.verify(root, texlive=True, graphics=True, essentials=True)
            assets = root / bundle.ARCHIVE_FOLDER
            for name, entry in json.loads(bundle.PUBLICATION_PINS.read_bytes())["archives"].items():
                self.assertEqual(sha512((assets / name).read_bytes()).hexdigest(), entry["containerSHA512"])
            with tarfile.open(assets / "xcolor.source.tar.xz") as archive:
                self.assertIn("source/latex/xcolor/xcolor.dtx", archive.getnames())
            for path in (root / "texmf/tex/generic/pdftexcmds/pdftexcmds.sty",
                         root / "texmf/tex/latex/amscls/amsart.cls", root / "texmf/tex/latex/amsfonts/umsa.fd",
                         assets / "doc/fonts/amsfonts/OFL.txt", assets / "xcolor.source.tar.xz"):
                original = path.read_bytes()
                path.write_bytes(original[:-1])
                with self.subTest(path=path.name), self.assertRaisesRegex(ValueError, "SHA-256"):
                    bundle.verify(root, texlive=True, **flags)
                path.write_bytes(original)
            run.assert_not_called()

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
                if directory == "base" and omit != "ifthen.sty":
                    member = tarfile.TarInfo("tex/latex/base/ifthen.sty")
                    member.size = len(b"ifthen.sty")
                    output.addfile(member, BytesIO(b"ifthen.sty"))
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

    def graphics_archives(self, *, omit_notice=False, omit=""):
        self.archives(omit=omit)
        extra = json.loads(bundle.GRAPHICS_PINS.read_bytes())
        ordinary = json.loads(bundle.PINS.read_bytes())
        ordinary["archives"]["latex.tar.xz"]["revision"] = 73643
        ordinary.update({key: extra[key] for key in ("distribution", "databaseSHA256")})
        bundle.PINS.write_text(json.dumps(ordinary))
        notice = b"upstream README"
        for release in extra["releases"]:
            name = release["id"]["package"]
            if name == "ifthen":
                release["files"][0]["sha256"] = sha256(b"ifthen.sty").hexdigest()
                continue
            with tarfile.open(self.root / (name + ".tar.xz"), "w:xz", preset=0) as runtime:
                for item in release["files"]:
                    data = item["path"].encode()
                    item["sha256"] = sha256(data).hexdigest()
                    member = tarfile.TarInfo(f"tex/latex/{name}/{item['path']}")
                    member.size = len(data)
                    runtime.addfile(member, BytesIO(data))
            extra["readmeSHA256"][name] = sha256(notice).hexdigest()
            with tarfile.open(self.root / (name + ".doc.tar.xz"), "w:xz", preset=0) as docs:
                if not omit_notice or name != "graphics-cfg":
                    member = tarfile.TarInfo(f"doc/latex/{name}/README.md")
                    member.size = len(notice)
                    docs.addfile(member, BytesIO(notice))
        (self.root / "graphics.source.tar.xz").write_bytes(b"source archive")
        for name, entry in extra["archives"].items():
            data = (self.root / name).read_bytes()
            entry.update(bytes=len(data), sha256=sha256(data).hexdigest())
        index = self.root / "graphics.json"
        index.write_text(json.dumps(extra))
        return index

    def test_alternate_layout_requires_all_files_and_notices(self):
        index = self.graphics_archives(omit="ifthen.sty")
        with patch.object(bundle, "GRAPHICS_PINS", index):
            with self.assertRaisesRegex(ValueError, "Missing TeX Live member.*ifthen"):
                bundle.build(self.output, archives=self.root, graphics=True)
        self.assertFalse(self.output.exists())
        index = self.graphics_archives(omit_notice=True)
        with patch.object(bundle, "GRAPHICS_PINS", index):
            with self.assertRaisesRegex(ValueError, "Missing TeX Live member"):
                bundle.build(self.output, archives=self.root, graphics=True)
        self.assertFalse(self.output.exists())
        index = self.graphics_archives()
        with patch.object(bundle, "GRAPHICS_PINS", index):
            bundle.build(self.output, archives=self.root, graphics=True)
            bundle.verify(self.output, texlive=True, graphics=True)
            with self.assertRaisesRegex(ValueError, "Unexpected"):
                bundle.verify(self.output, texlive=True)
            for path in ["texmf/tex/latex/graphics-def/pdftex.def", "texmf/tex/latex/graphics/graphicx.sty",
                         "texmf/tex/latex/graphics-cfg/color.cfg",
                         "Notices/texlive-2024/doc/latex/graphics-def/README.md",
                         "Notices/texlive-2024/graphics.source.tar.xz"]:
                with self.subTest(file=path):
                    p = self.output / path
                    original = p.read_bytes()
                    p.write_bytes(b"!" + original[1:])
                    with self.assertRaisesRegex(ValueError, "SHA-256"):
                        bundle.verify(self.output, texlive=True, graphics=True)
                    p.write_bytes(original)

    def test_graphics_command_checks_the_selected_inventory_and_reports_versions(self):
        index = self.graphics_archives()
        plain = self.root / "plain"
        expected = ["amsmath 2024-11-01-pl2", "graphics 2024-r72739", "graphics-cfg 2024-r41448",
                    "graphics-def 2024-r70970", "ifthen 2024-r73643", "latex-classes 2024-11-01-pl2"]
        with patch.object(bundle, "GRAPHICS_PINS", index):
            bundle.build(plain, archives=self.root)
            command = ["builder", "--check-texlive", "--with-graphics"]
            with patch("sys.argv", [*command, str(plain)]), patch("sys.stderr", new_callable=StringIO), \
                    self.assertRaises(SystemExit) as error:
                bundle.main()
            self.assertEqual(error.exception.code, 2)
            commands = [["builder", "--from-texlive", str(self.root), "--with-graphics"], command]
            for flags in commands:
                with patch("sys.argv", [*flags, str(self.output)]), patch("sys.stdout", new_callable=StringIO) as report:
                    bundle.main()
                self.assertEqual([row.strip() for row in report.getvalue().splitlines()[1:]], expected)

    def test_graphics_versions_have_to_match_the_archives_and_dependencies(self):
        index = self.graphics_archives()
        original = index.read_bytes()
        for part in ("driver", "source", "identity", "dependency", "ifthen", "duplicate"):
            with self.subTest(part=part):
                data = json.loads(original)
                if part == "driver":
                    data["archives"]["graphics-def.doc.tar.xz"]["revision"] += 1
                elif part == "source":
                    data["archives"]["graphics.source.tar.xz"]["revision"] += 1
                elif part == "identity":
                    data["releases"][1]["id"]["version"] = "2024-r1"
                elif part == "dependency":
                    data["releases"][0]["dependencies"][0]["version"] = "2024-r1"
                elif part == "ifthen":
                    data["releases"][-1]["id"]["version"] = "2024-r1"
                else:
                    data["releases"].append(data["releases"][0])
                index.write_text(json.dumps(data))
                with patch.object(bundle, "GRAPHICS_PINS", index), self.assertRaisesRegex(ValueError, "graphics"):
                    bundle.plan(texlive=True, graphics=True)

    def test_graphics_revision_and_delivery_are_checked_before_use(self):
        index = self.graphics_archives()
        with patch.object(bundle, "GRAPHICS_PINS", index), \
                patch.object(bundle.tarfile, "open", side_effect=AssertionError("unexpected extraction")):
            (self.root / "graphics-def.doc.tar.xz").write_bytes(b"changed")
            with self.assertRaisesRegex(ValueError, "SHA-256"):
                bundle.build(self.output, archives=self.root, graphics=True)
            extra = json.loads(index.read_bytes())
            extra["databaseSHA256"] = "c" * 64
            index.write_text(json.dumps(extra))
            with self.assertRaisesRegex(ValueError, "Mixed TeX Live"):
                bundle.build(self.output, archives=self.root, graphics=True)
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
