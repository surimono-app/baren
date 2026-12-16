"""Mixed F0 shape composition with synthetic ink and genuine VF geometry."""
from dataclasses import replace
from io import BytesIO
import re
import unittest
from zipfile import ZipFile

from psnfss_f0 import Missing, OperatorOutlineSource, Piece, Recipe, Role, compose_operator, operator_recipes
from psnfss_vf import VFBindingError
from psnfss_vpl import VirtualGlyph
import test_psnfss_vf as raw_vf

ONE = 1 << 20
MATRIX = (0.001, 0, 0, 0.001, 0, 0)
SYMBOL = {71: "Gamma", 68: "Delta", 81: "Theta", 76: "Lambda", 88: "Xi",
          80: "Pi", 83: "Sigma", 161: "Upsilon1", 70: "Phi", 89: "Psi", 87: "Omega"}
CM = {40: "parenleft", 41: "parenright", 43: "plus", 61: "equal", 91: "bracketleft", 93: "bracketright"}


class SyntheticGlyph:
    def __init__(self, role, name):
        self.role = role
        self.name = name

    def draw(self, _pen):
        raise AssertionError("Composition must not draw or materialize ink")


class OperatorOutlineTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        archive = raw_vf.PSNFSSRawVFBindingTests
        archive.setUpClass()
        cls.recipes = operator_recipes(**archive().operator_inputs())
        with ZipFile(BytesIO(raw_vf.ARCHIVE.read_bytes())) as z:
            encoding = re.sub(rb"%[^\n]*", b"", z.read("psnfss/8r.enc"))
        names = re.findall(rb"/([^\s/]+)", encoding.split(b"[", 1)[1].split(b"]", 1)[0])
        if len(names) != 256:
            raise AssertionError("Expected complete original 8r encoding")
        cls.times = {i: name.decode("ascii") for i, name in enumerate(names)}

    def faces(self):
        specifications = {
            Role.SYMBOL_NATIVE: ("StandardSymL", "2038021a7b6330936fea8562232b48796968fc913c1fd952d29e23bb1fdc891e", SYMBOL),
            Role.TIMES_8R: ("NimbusRomNo9L-Regu", "2ef9d47303d25f3c9553a43255dae8c39160e130ad5ed34444e39dee03d796a1", self.times),
            Role.CM_NATIVE: ("CMR10", "fdcede8794018df5f2b58f0905fb20a2b418ed8f67b73ee12445855dfbe5b1be", CM),
        }
        return {role: OperatorOutlineSource(name, digest, MATRIX, encoding,
                  {glyph: SyntheticGlyph(role, glyph) for glyph in encoding.values() if glyph != ".notdef"})
                for role, (name, digest, encoding) in specifications.items()}

    def test_real_recipe_emits_131_pieces_without_using_packet_end_as_width(self):
        faces = self.faces()
        counts = dict.fromkeys(Role, 0)
        for slot, recipe in self.recipes.items():
            if isinstance(recipe, Missing):
                with self.subTest(slot=slot), self.assertRaisesRegex(VFBindingError, "missing operator"):
                    compose_operator(recipe, faces)
                continue
            glyph = compose_operator(recipe, faces)
            self.assertIsInstance(glyph, VirtualGlyph)
            self.assertEqual(glyph.width, recipe.virtual_advance * 1000 / ONE)
            self.assertEqual(len(glyph.parts), len(recipe.pieces))
            for (shape, transform), piece in zip(glyph.parts, recipe.pieces):
                counts[shape.role] += 1
                self.assertEqual(shape.role, piece.role)
                self.assertEqual(shape.name, faces[piece.role].encoding[piece.slot])
                self.assertEqual(transform, (1, 0, 0, 1, piece.x * 1000 / ONE, 0))
        self.assertEqual(counts, {Role.SYMBOL_NATIVE: 11, Role.TIMES_8R: 114, Role.CM_NATIVE: 6})

    def test_w2_composite_agrees_with_independent_pdf_position_to_pdf_precision(self):
        glyph = compose_operator(self.recipes[11], self.faces())
        self.assertEqual(glyph.width, 672128 * 1000 / ONE)
        self.assertNotEqual(glyph.width, 672130 * 1000 / ONE)
        self.assertEqual([(e.name, t[4]) for e, t in glyph.parts],
                         [("f", 0), ("f", 322958 * 1000 / ONE)])
        # The authentic captured pdfTeX PDF places the second f at 308
        # units (/Widths and TJ), rounded in its 1000-units/em convention.
        self.assertLess(abs(glyph.parts[1][1][4] - 308), 0.01)

    def test_signed_offsets_and_order_are_kept_across_explicit_roles(self):
        # Artificial mixed-glyph case; this is not an upstream F0 packet.
        recipe = Recipe(800000, 700000, (Piece(Role.TIMES_8R, 102, 0, 349172),
                                         Piece(Role.SYMBOL_NATIVE, 71, -26214, 632291)))
        glyph = compose_operator(recipe, self.faces())
        self.assertEqual(glyph.width, 800000 * 1000 / ONE)
        self.assertEqual([(g.role, g.name, t[4]) for g, t in glyph.parts],
                         [(Role.TIMES_8R, "f", 0), (Role.SYMBOL_NATIVE, "Gamma", -26214 * 1000 / ONE)])

    def test_different_face_matrix_and_encodings_fail_even_if_not_used_by_slot(self):
        faces = self.faces()
        source = faces[Role.TIMES_8R]
        symbol = faces[Role.SYMBOL_NATIVE]
        cm = faces[Role.CM_NATIVE]
        for replacement in ({**faces, Role.TIMES_8R: replace(source, name="TeXGyreTermes-Regular")},
                            {**faces, Role.TIMES_8R: replace(source, source_sha256="0" * 64)},
                            {**faces, Role.TIMES_8R: replace(source, matrix=(0.001, 0, 0.167, 0.001, 0, 0))},
                            {**faces, Role.TIMES_8R: replace(source, encoding={**source.encoding, 102: "F"})},
                            {**faces, Role.SYMBOL_NATIVE: replace(symbol, encoding={**symbol.encoding, 161: "Upsilon"})},
                            {**faces, Role.CM_NATIVE: replace(cm, encoding={**cm.encoding, 43: "arbitrary"})},
                            {k: v for k, v in faces.items() if k != Role.TIMES_8R}):
            with self.subTest(index=len(replacement)), self.assertRaises(VFBindingError):
                compose_operator(self.recipes[0], replacement)

    def test_no_unicode_or_other_role_fallback_for_a_missing_glyph(self):
        faces = self.faces()
        source = faces[Role.TIMES_8R]
        wrong_glyphs = {n: p for n, p in source.glyphs.items() if n != "f"}
        wrong_glyphs["U+0066"] = SyntheticGlyph(Role.TIMES_8R, "U+0066")
        with self.assertRaisesRegex(VFBindingError, "Missing operator outline"):
            compose_operator(self.recipes[11], {**faces, Role.TIMES_8R: replace(source, glyphs=wrong_glyphs)})
        for recipe in (Recipe(0, 0, ()), Recipe(-1, 0, self.recipes[0].pieces),
                       Recipe(1, 1, (Piece(Role.SYMBOL_NATIVE, 71, -(1 << 31) - 1, 0),)),
                       Recipe(1, 1, (Piece(Role.SYMBOL_NATIVE, 71, 0, 0),) * 3),
                       Recipe(1, 1, (Piece(Role.SYMBOL_NATIVE, 31, 0, 0),))):
            with self.subTest(recipe=recipe), self.assertRaises(VFBindingError):
                compose_operator(recipe, faces)


if __name__ == "__main__":
    unittest.main()
