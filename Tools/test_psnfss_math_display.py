"""Offline checks of the PSNFSS math VF decoder and optional local display data."""
import json
import os
from pathlib import Path
import subprocess
import sys
from tempfile import TemporaryDirectory
import unittest
from unittest.mock import patch

from build_psnfss_math_display import logical_name, virtual_glyph
from psnfss_f0 import Missing
from psnfss_f23 import ONE, Symbol, SymbolPiece, _piece
from psnfss_math_catalog import BYTE_COUNT, checked_catalog
from psnfss_vf import VFBindingError, MappedFont


class MathDisplayTests(unittest.TestCase):
    def test_symbol_packet_is_exactly_one_ink_operation(self):
        fonts = {0: (MappedFont(0, "cmsy10", 0, ONE, 10 * ONE), {11: 0}),
                 1: (MappedFont(1, "psyr", 0, 1509939, 10 * ONE), {229: 0})}
        self.assertEqual(_piece(bytes([11]), fonts), SymbolPiece("cmsy10", ONE, 11))
        self.assertEqual(_piece(bytes([172, 128, 229]), fonts), SymbolPiece("psyr", 1509939, 229))
        for packet in ([], [12], [128], [11, 11], [173, 11], [172, 11], [129, 0, 11]):
            with self.subTest(packet=packet), self.assertRaises(VFBindingError):
                _piece(bytes(packet), fonts)

    def test_extended_alias_requires_exact_8r_address(self):
        physical = {"ptmr8r": ({6: "Lslash", 7: "lslash"}, {}, "")}
        piece = SymbolPiece("ptmr8r", ONE, 6)
        self.assertEqual(logical_name(0, 138, Symbol(ONE, (piece,)), {}, physical), "Lslash")
        for pieces in ((piece, piece), (SymbolPiece("psyr", ONE, 6),), (SymbolPiece("ptmr8r", ONE, 7),)):
            with self.assertRaises(VFBindingError):
                logical_name(0, 138, Symbol(ONE, pieces), {}, physical)

    def test_matrix_keeps_vf_offset_independent_of_ink_scale(self):
        physical = {"psyro": ({97: "alpha"}, {"alpha": object()}, "")}
        recipe = Symbol(ONE // 2, (SymbolPiece("psyro", 1509939, 97, -ONE // 4),))
        with patch("build_psnfss_math_display._glyph_ink", return_value="ink"):
            glyph = virtual_glyph(recipe, physical)
        scale = 1509939 / ONE
        self.assertEqual(glyph.parts, [("ink", (scale, 0, .167 * scale, scale, -250, 0))])
        self.assertEqual(glyph.width, 500)

    def test_cli_does_not_overwrite_catalog_or_accept_duplicate_options(self):
        with TemporaryDirectory() as directory:
            root = Path(directory)
            source, font = root / "input.json", root / "font.json"
            source.write_text("{}", encoding="utf-8")
            font.write_bytes(b"untouched")
            command = [sys.executable, Path(__file__).with_name("render_pages.py"), source, "-o"]
            option = ["--psnfss-math-catalog", font]
            for args, diagnostic in [
                ([font, *option], "PSNFSS math catalog and output refer to the same file"),
                ([root / "out.html", *option, *option], "Supply one --psnfss-math-catalog"),
            ]:
                result = subprocess.run(command + args, capture_output=True, text=True)
                self.assertNotEqual(result.returncode, 0)
                self.assertIn(diagnostic, result.stderr)
                self.assertEqual(font.read_bytes(), b"untouched")

    def test_export_requires_caller_selected_display_data(self):
        from render_pages import export
        run = {"texFont": "zptmcm7v", "texSlot": 88, "text": "∑"}
        doc = {"version": 1, "units": "sp", "pages": [{"runs": [run]}], "psnfss_math_catalog": __file__}
        with self.assertRaisesRegex(ValueError, "PSNFSS math display catalog required"):
            export(doc)
        with self.assertRaisesRegex(ValueError, "Unexpected PSNFSS math"):
            export(doc, psnfss_math_catalog=__file__)
        face = {"paths": [None] * 88 + ["M0 0"], "slots": [{}] * 89}
        with patch("psnfss_math_catalog.load_catalog", return_value={
                "faces": {"zptmcm7v": face, "zptmcm7t": face}, "notice": "local math notice"}):
            html = export(doc, psnfss_math_catalog="demo")
            self.assertIn("local math notice", html)
            self.assertNotIn("zptmcm7t", html)
            for bad in [87, 256, -1, True, None, "88"]:
                run["texSlot"] = bad
                with self.assertRaisesRegex(ValueError, "Unavailable PSNFSS math display slot"):
                    export(doc, psnfss_math_catalog="demo")

    def test_rejects_unrecognized_catalog_before_json(self):
        with patch("psnfss_math_catalog.json.loads") as decoder:
            for n in (BYTE_COUNT - 1, BYTE_COUNT, BYTE_COUNT + 1):
                with self.assertRaisesRegex(ValueError, "Unexpected PSNFSS math"):
                    checked_catalog(b" " * n)
            decoder.assert_not_called()


@unittest.skipUnless(os.environ.get("BAREN_TEST_PSNFSS_MATH_TEXMF"), "explicit PSNFSS tree not configured")
class LocalMathDisplayTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        import build_psnfss_math_display as builder
        cls.builder = builder
        cls.root = Path(os.environ["BAREN_TEST_PSNFSS_MATH_TEXMF"])
        cls.files = builder.checked_sources(cls.root)
        cls.physical = builder.physical_faces(cls.files)
        cls.roles = {s: builder.recipes(cls.files, "zptmcm7" + s) for s in "tmyv"}

    def test_map_binds_all_physical_sources(self):
        data = self.files["pdftex.map"]
        row = next(r for r in data.splitlines() if r.startswith(b"psyro "))
        for altered in (data.replace(row, b""), data + b"\n" + row, data.replace(b".167", b".166"),
                        data.replace(b"utmri8a.pfb", b"utmr8a.pfb")):
            with self.assertRaises(VFBindingError):
                self.builder.check_mapping(altered)

    def test_source_is_checked_before_parsing_outlines(self):
        with patch.object(Path, "read_bytes", return_value=b"changed"), \
                patch.object(self.builder, "_evaluate_type1") as parse:
            with self.assertRaisesRegex(VFBindingError, "Mismatched"):
                self.builder.build(self.root)
            parse.assert_not_called()

    def test_virtual_ink_and_advance(self):
        def glyph(role, slot):
            return self.builder.virtual_glyph(self.roles[role][slot], self.physical)
        self.assertEqual(glyph("t", 11).parts[1][1][4], 322958000 / ONE)
        self.assertEqual(glyph("m", 11).parts[0][1], (1, 0, .167, 1, 0, 0))
        self.assertEqual(glyph("m", 65).parts[0][1][2], 0)
        empty = self.roles["y"][59]
        self.assertEqual(empty.pieces, (SymbolPiece("ptmr8r", ONE, 47, 116391), SymbolPiece("ptmr8r", ONE, 48)))
        self.assertEqual(glyph("y", 59).width, 500)
        self.assertEqual([t[4] for _, t in glyph("y", 59).parts], [116391000 / ONE, 0])
        self.assertEqual(glyph("v", 70).parts[0][1][0], 943718 / ONE)
        self.assertEqual(glyph("v", 88).parts[0][1][3], 1509939 / ONE)

    def test_all_slots_and_exact_serialization(self):
        value = self.builder.build(self.root)
        data = json.dumps(value, ensure_ascii=False, sort_keys=True, separators=(",", ":")).encode() + b"\n"
        self.assertEqual(checked_catalog(data), value)
        expected = {"t": {17, 32}, "m": {124}, "y": {113}, "v": {96, 97}}
        for role, missing in expected.items():
            face = value["faces"]["zptmcm7" + role]
            recipes = self.roles[role]
            self.assertEqual({i for i, r in recipes.items() if isinstance(r, Missing)}, missing)
            self.assertEqual({i for i, path in enumerate(face["paths"]) if path}, set(recipes) - missing)
            self.assertTrue(all(not face["slots"][i] for i in missing))
        self.assertEqual(value["faces"]["zptmcm7t"]["slots"][10], {"Ω": 0})
        self.assertIn("∅", value["faces"]["zptmcm7y"]["slots"][59])
        self.assertIn("∑", value["faces"]["zptmcm7v"]["slots"][88])


if __name__ == "__main__":
    unittest.main()
