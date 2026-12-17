"""Reviewable controls for raw VF/TFM binding; no TeX or outlines are needed."""
from hashlib import sha256
import json
from io import BytesIO
from pathlib import Path
from struct import pack
import unittest
from zipfile import ZipFile

from psnfss_f0 import Missing, Piece, Recipe, Role, _fold, operator_recipes
from psnfss_f1 import Letter, LetterFace, _letter, letter_recipes
from psnfss_vf import (MappedFont, VFBindingError, bind_physical_tfms, checked_vpl_fonts,
                       read_vf_binding, read_vf_packets)


ROOT = Path(__file__).resolve().parents[1]
ARCHIVE = ROOT / "Notices/PSNFSS-Times/psnfss-original.zip"
RESOURCES = ROOT / "Sources/BarenCore/Resources"
TIMES_TEXT = tuple("ptm" + style + encoding + "t"
                   for style in ("r", "rc", "ri", "ro", "b", "bc", "bi", "bo")
                   for encoding in ("7", "8"))
PALATINO_TEXT = tuple("ppl" + style + "8t" for style in ("r", "rc", "ri", "ro", "b", "bc", "bi", "bo"))
TIMES_MATH = tuple("zptmcm7" + role for role in "tmyv")
ONE = 1 << 20


def digest(data):
    return sha256(data).hexdigest()


def transform(index, name, scale="1.0", design="10.0", checksum=0):
    result = ["MAPFONT", "D", str(index), ["FONTNAME", name],
              ["FONTAT", "R", scale], ["FONTDSIZE", "R", design]]
    if checksum:
        result.append(["FONTCHECKSUM", "O", format(checksum, "o")])
    return result


def first_packet_offsets(vf):
    # This authentic source has only three fnt_def1 declarations and no area.
    start = 11 + vf[2]
    fonts = []
    while vf[start] == 243:
        fonts.append(start)
        start += 16 + vf[start + 15]
    return fonts, start


def packet_offsets(vf, slot):
    _, start = first_packet_offsets(vf)
    while vf[start] < 242:
        length, actual = vf[start:start + 2]
        if slot == actual:
            return start, start + 5, start + 5 + length
        start += length + 5
    raise AssertionError(f"Expected original short VF packet for slot {slot}")


class PSNFSSRawVFBindingTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        public = ARCHIVE.read_bytes()
        if digest(public) != "c289f1e38254201e4d16a2782814cb4d41c5ce8beed5cd193164493c72adbe71":
            raise AssertionError("Unexpected bundled upstream PSNFSS original archive")
        with ZipFile(BytesIO(public)) as upstream:
            cls.psnfss_map = upstream.read("psnfss/psnfss.map")
            component = upstream.read("psnfss/lw35nfss.zip")
        if digest(component) != "829f309489f00a81f1b27ab35a000ef405eeaa521afc54033a7ea4f0fe821b07":
            raise AssertionError("Unexpected upstream lw35nfss component")
        cls.faces = {}
        cls.component = component
        with ZipFile(BytesIO(component)) as fonts:
            for directory, names in (("times", TIMES_TEXT + TIMES_MATH), ("palatino", PALATINO_TEXT)):
                for name in names:
                    cls.faces[name] = tuple(fonts.read(f"lw35nfss/fonts/{kind}/adobe/{directory}/{name}.{kind}")
                                            for kind in ("tfm", "vf"))

    def load_stock_physical(self, prefix, name):
        directory = {"ptm": "times", "ppl": "palatino"}[prefix]
        with ZipFile(BytesIO(self.component)) as archive:
            return archive.read(f"lw35nfss/fonts/tfm/adobe/{directory}/{name}.tfm")

    def load_stock_symbol(self):
        with ZipFile(BytesIO(self.component)) as archive:
            return archive.read("lw35nfss/fonts/tfm/adobe/symbol/psyr.tfm")

    def test_all_current_times_and_palatino_faces_keep_exact_virtual_widths(self):
        total_slots = 0
        for name in TIMES_TEXT + PALATINO_TEXT:
            with self.subTest(name=name):
                binding = read_vf_binding(*self.faces[name])
                self.assertEqual(len(binding.slots), 130 if name.endswith("7t") else 256)
                total_slots += len(binding.slots)
                small_caps = name[4] == "c"
                self.assertEqual([face.scale for face in binding.fonts], [838861, ONE] if small_caps else [ONE])
                self.assertEqual([face.name for face in binding.fonts],
                                 [name[:-2 - int(small_caps)] + "8r"] * len(binding.fonts))
                names = {face.name for face in binding.fonts}
                data = {physical: self.load_stock_physical(name[:3], physical) for physical in names}
                checksums = bind_physical_tfms(binding, data)
                self.assertTrue(all(checksums))  # historic VF zeros are not the TFM checksums
                self.assertEqual(checksums, tuple(int.from_bytes(data[face.name][24:28], "big")
                                                  for face in binding.fonts))
                maps = [transform(index, face.name, "0.8" if face.scale == 838861 else "1.0",
                                  checksum=checksum)
                        for index, (face, checksum) in enumerate(zip(binding.fonts, checksums))]
                self.assertEqual(len(checked_vpl_fonts(maps, binding, checksums)), len(binding.fonts))
        self.assertEqual(total_slots, 5136)

    def test_actual_math_faces_keep_heterogeneous_roles_and_repeat_scaled_ids(self):
        expected = {
            "zptmcm7t": [("psyr", ONE), ("ptmr8r", ONE), ("cmr10", ONE)],
            "zptmcm7m": [("psyro", ONE), ("cmmi10", ONE), ("ptmri8r", ONE)],
            "zptmcm7y": [("cmsy10", ONE), ("psyr", ONE), ("ptmr8r", ONE), ("rsfs10", ONE)],
            "zptmcm7v": [("cmex10", ONE), ("cmex10", 943718), ("psyr", ONE), ("psyr", 1509939)],
        }
        for name in TIMES_MATH:
            with self.subTest(name=name):
                result = read_vf_binding(*self.faces[name])
                self.assertEqual(len(result.slots), 130 if name == "zptmcm7t" else 128)
                self.assertEqual(result.fonts, tuple(MappedFont(index, font, 0, scale, 10 * ONE)
                                                     for index, (font, scale) in enumerate(expected[name])))
        tfm, vf = self.faces["zptmcm7t"]
        self.assertEqual(digest(vf), "4319d91345df11738d3cb665168c8136d1c1850477ade75d3897b2989e6dba0a")
        self.assertEqual(digest(tfm), "366b0b709ad0ebed1389ea6e73f99bd377f02ba03cddc53ade9730771b499b13")
        _, p, q = packet_offsets(vf, 0)
        self.assertEqual(vf[p:q], bytes([71]))  # implicit first font: psyr
        _, p, q = packet_offsets(vf, 11)
        self.assertEqual(vf[p:q], bytes([172, 102, 149, 153, 154, 102]))  # ptmr8r, signed move, ptmr8r
        start, p, q = packet_offsets(vf, 43)
        self.assertEqual(vf[p:q], bytes([173, 43]))  # cmr10, not Times kerning or geometry
        self.assertEqual(int.from_bytes(vf[start + 2:p], "big"), 814733)  # virtual advance, not cmr10

    def test_exact_f0_physical_tfms_fill_zero_checksum_without_approving_substitution(self):
        binding = read_vf_binding(*self.faces["zptmcm7t"])
        cmr = (RESOURCES / "cmr10.tfm").read_bytes()
        self.assertEqual(digest(cmr), "87f2d8981927644cbecaf3d639e96e348ea4e7be49d8804468bd8ba9ff3f5244")
        actual = {"cmr10": cmr, "psyr": self.load_stock_symbol(),
                  "ptmr8r": self.load_stock_physical("ptm", "ptmr8r")}
        checksums = bind_physical_tfms(binding, actual)
        self.assertEqual(checksums, (1926324976, 668967195, int.from_bytes(cmr[24:28], "big")))
        self.assertEqual(len(set(checksums)), 3)
        good = [transform(index, role.name, checksum=checksum)
                for index, (role, checksum) in enumerate(zip(binding.fonts, checksums))]
        self.assertEqual(checked_vpl_fonts(good, binding, checksums),
                         [(0, "psyr", 1.0), (1, "ptmr8r", 1.0), (2, "cmr10", 1.0)])
        with self.assertRaisesRegex(VFBindingError, "Missing physical TFM psyr"):
            bind_physical_tfms(binding, {name: data for name, data in actual.items() if name != "psyr"})
        wrong_design = actual["psyr"][:28] + pack(">I", 11 * ONE) + actual["psyr"][32:]
        with self.assertRaisesRegex(VFBindingError, "identity differs for psyr"):
            bind_physical_tfms(binding, dict(actual, psyr=wrong_design))
        # Different wrong decoded metadata is refused even though the raw
        # physical checksum was unspecified; no zero wildcard after binding.
        good[0] = transform(0, "psyr", checksum=checksums[1])
        with self.assertRaisesRegex(VFBindingError, "identities differ for mapped font 0"):
            checked_vpl_fonts(good, binding, checksums)

    def operator_inputs(self):
        tfm, vf = self.faces["zptmcm7t"]
        return dict(tfm=tfm, vf=vf, psnfss_map=self.psnfss_map,
                    psyr=self.load_stock_symbol(), ptmr8r=self.load_stock_physical("ptm", "ptmr8r"),
                    cmr10=(RESOURCES / "cmr10.tfm").read_bytes())

    def letters(self, **overrides):
        tfm, vf = self.faces["zptmcm7m"]
        inputs = dict(tfm=tfm, vf=vf, psnfss_map=self.psnfss_map,
                      psyro=self.load_stock_physical("ptm", "psyro"),
                      ptmri8r=self.load_stock_physical("ptm", "ptmri8r"),
                      cmmi10=(RESOURCES / "cmmi10.tfm").read_bytes())
        inputs.update(overrides)
        return letter_recipes(**inputs)

    def test_letter_recipes_match_original_vpl_positions_and_tfm_advances(self):
        result = self.letters()
        self.assertEqual(sorted(result), list(range(128)))
        self.assertEqual(result[124], Missing(291494, "Warning: missing glyph `dotlessj'"))
        self.assertEqual(result[0], Letter(474994, LetterFace.SLANTED_SYMBOL, 71, -26214, 632281, 474995))
        self.assertEqual(result[86], Letter(535821, LetterFace.TIMES_ITALIC, 86, -52429, 640679, 535821))
        self.assertEqual(result[102], Letter(474994, LetterFace.TIMES_ITALIC, 102, 157286, 291494, 474994))
        self.assertEqual(result[126], Letter(524288, LetterFace.CM_ITALIC, 126, -104858, 524290, 524290))
        # Independent vftovp -charcode-format=octal trace with tftopl physical
        # advances. Each real on the control side is rounded to 12.20 before
        # accumulating. Slant is the map directive in thousandths, not a motion.
        rows = []
        for slot, recipe in sorted(result.items()):
            if isinstance(recipe, Missing):
                rows.append([slot, recipe.virtual_advance, "missing"])
            else:
                rows.append([slot, recipe.virtual_advance, recipe.face.value, recipe.slot,
                             recipe.x, recipe.advance, recipe.face.map_slant_milli, recipe.end_x])
        self.assertEqual(digest(json.dumps(rows, separators=(",", ":")).encode("ascii")),
                         "a1a800237a8703a395a37db2bb2778f3ff5a8781a48eb5b4b2a41ca7b2659a80")

    def test_letter_virtual_width_is_not_the_ink_width_or_final_cursor(self):
        ink = [recipe for recipe in self.letters().values() if isinstance(recipe, Letter)]
        self.assertEqual(len(ink), 127)
        self.assertEqual(sum(letter.x != 0 for letter in ink), 18)
        self.assertEqual(sum(letter.virtual_advance != letter.advance for letter in ink), 63)
        self.assertEqual(sum(letter.virtual_advance != letter.end_x for letter in ink), 44)
        self.assertEqual(sum(letter.face.map_slant_milli == 167 for letter in ink), 42)
        with self.assertRaisesRegex(VFBindingError, "Wrong letter input: psyro"):
            self.letters(psyro=self.load_stock_symbol())

    def test_letter_input_bindings_do_not_accept_substitutions(self):
        tfm, vf = self.faces["zptmcm7m"]
        for key, data in (("tfm", tfm), ("vf", vf), ("psnfss_map", self.psnfss_map),
                          ("psyro", self.load_stock_physical("ptm", "psyro")),
                          ("ptmri8r", self.load_stock_physical("ptm", "ptmri8r")),
                          ("cmmi10", (RESOURCES / "cmmi10.tfm").read_bytes())):
            with self.subTest(input=key), self.assertRaises(VFBindingError):
                self.letters(**{key: data[:-1] + bytes([data[-1] ^ 1])})
        with self.assertRaises(VFBindingError):
            self.letters(psnfss_map=self.psnfss_map.replace(b".167 SlantFont", b".000 SlantFont"))

    def test_letter_packet_rejects_unproved_or_ambiguous_ink(self):
        faces = {0: (LetterFace.SLANTED_SYMBOL, {71: 632281})}
        for raw in (b"", b"GG", bytes([149, 0]), bytes([172, 71]), b"H", bytes([147]), bytes([71, 152])):
            with self.subTest(program=raw), self.assertRaises(VFBindingError):
                _letter(474994, raw, faces)

    def test_operator_recipes_native_slots_virtual_advance_and_explicit_missing_ink(self):
        recipes = operator_recipes(**self.operator_inputs())
        self.assertEqual(set(recipes), set(range(128)) | {138, 170})
        self.assertEqual(recipes[17], Missing(291494, "Warning: missing glyph `dotlessj'"))
        self.assertEqual(recipes[32], Missing(524288, "Warning: missing glyph `lslashslash'"))
        ink = {n: r for n, r in recipes.items() if isinstance(r, Recipe)}
        self.assertEqual(len(ink), 128)
        self.assertEqual(sum(r.end_x != r.virtual_advance for r in ink.values()), 20)
        by_role = {role: [p.slot for r in ink.values() for p in r.pieces if p.role == role] for role in Role}
        self.assertEqual(by_role[Role.SYMBOL_NATIVE], [71, 68, 81, 76, 88, 80, 83, 161, 70, 89, 87])
        self.assertEqual(by_role[Role.CM_NATIVE], [40, 41, 43, 61, 91, 93])
        times = by_role[Role.TIMES_8R]
        self.assertEqual((len(times), len(set(times))), (114, 108))
        self.assertEqual(ink[0], Recipe(632281, 632291, (Piece(Role.SYMBOL_NATIVE, 71, 0, 632291),)))
        self.assertEqual(ink[43], Recipe(814733, 815562, (Piece(Role.CM_NATIVE, 43, 0, 815562),)))

    def test_operator_signed_w2_and_w3_followed_by_w0_keep_raw_positions(self):
        recipes = operator_recipes(**self.operator_inputs())
        times = Role.TIMES_8R
        for slot, second, advance, width in ((11, 102, 349172, 672128),
                                              (14, 2, 583002, 905959),
                                              (15, 3, 583002, 905959)):
            with self.subTest(slot=slot):
                x = 349172 - 26214
                self.assertEqual(recipes[slot], Recipe(width, x + advance, (
                    Piece(times, 102, 0, 349172), Piece(times, second, x, advance))))
        self.assertEqual(recipes[23], Recipe(756019, 756008, (Piece(times, 9, 203418, 349172),)))

    def test_operator_times_routes_match_original_text_programs_not_native_replacements(self):
        recipes = operator_recipes(**self.operator_inputs())
        _, original = read_vf_packets(*self.faces["ptmr7t"])
        _, operators = read_vf_packets(*self.faces["zptmcm7t"])
        compared = 0
        for slot, result in recipes.items():
            if isinstance(result, Missing) or result.pieces[0].role != Role.TIMES_8R:
                continue
            # The text VF implicitly selects its sole face. In the operator
            # VF, the corresponding selection follows w3 for slot 23 only.
            offset = 4 if slot == 23 else 0
            width, program = operators[slot]
            self.assertEqual(program[offset], 172)
            self.assertEqual((width, program[:offset] + program[offset + 1:]), original[slot])
            self.assertEqual(result.virtual_advance, width)
            if slot not in (11, 14, 15, 23):  # simple one-piece set or set1
                text_program = original[slot][1]
                self.assertEqual(len(text_program), 2 if text_program[0] == 128 else 1)
                self.assertEqual([(p.role, p.slot, p.x) for p in result.pieces],
                                 [(Role.TIMES_8R, text_program[-1], 0)])
            compared += 1
        self.assertEqual(compared, 111)

    def test_operator_input_pins_reject_same_header_substitution_and_map_changes(self):
        inputs = self.operator_inputs()
        for key, data in inputs.items():
            # Even with untouched checksum and design size, local overrides
            # may change a glyph, metric or map. Do not resolve by name.
            changed = data[:-1] + bytes([data[-1] ^ 1])
            with self.subTest(key=key), self.assertRaisesRegex(VFBindingError, "Wrong operator input"):
                operator_recipes(**{**inputs, key: changed})
        for bad in (None, inputs["ptmr8r"], bytearray(inputs["psyr"])):
            with self.assertRaisesRegex(VFBindingError, "Wrong operator input: psyr.tfm"):
                operator_recipes(**dict(inputs, psyr=bad))

    def test_operator_fold_refuses_missing_physical_ink_unknown_or_truncated_programs(self):
        faces = {2: (Role.CM_NATIVE, {43: 815562}), 0: (Role.SYMBOL_NATIVE, {71: 632291})}
        self.assertEqual(_fold(814733, bytes([43]), faces).pieces[0].role, Role.CM_NATIVE)
        for program in ([], [71], [171, 43], [172, 43], [128], [149, 255], [132], [239, 0]):
            with self.subTest(program=program), self.assertRaises(VFBindingError):
                _fold(814733, bytes(program), faces)

    def test_rejects_same_slots_with_an_altered_raw_width_or_virtual_header(self):
        tfm, original = self.faces["zptmcm7t"]
        start, _, _ = packet_offsets(original, 43)
        altered = bytearray(original)
        altered[start + 4] ^= 1
        with self.assertRaisesRegex(VFBindingError, "width differs for slot 43"):
            read_vf_binding(tfm, altered)
        for offset in (3 + original[2], 7 + original[2]):
            altered = bytearray(original)
            altered[offset] ^= 1
            with self.assertRaisesRegex(VFBindingError, "checksum or design size differs"):
                read_vf_binding(tfm, altered)

    def test_rejects_duplicate_or_missing_raw_slots(self):
        tfm, original = self.faces["zptmcm7t"]
        start, _, end = packet_offsets(original, 43)
        with self.assertRaisesRegex(VFBindingError, "duplicate virtual slot 43"):
            read_vf_binding(tfm, original[:end] + original[start:end] + original[end:])
        with self.assertRaisesRegex(VFBindingError, "slot sets differ"):
            read_vf_binding(tfm, original[:start] + original[end:])

    def test_rejects_unknown_and_duplicate_raw_font_ids_before_decoding(self):
        tfm, original = self.faces["zptmcm7t"]
        _, payload, _ = packet_offsets(original, 43)
        unknown = bytearray(original)
        unknown[payload] = 174
        with self.assertRaisesRegex(VFBindingError, "Undefined raw VF font ID 3"):
            read_vf_binding(tfm, unknown)
        offsets, _ = first_packet_offsets(original)
        duplicate = bytearray(original)
        duplicate[offsets[1] + 1] = original[offsets[0] + 1]
        with self.assertRaisesRegex(VFBindingError, "Duplicate raw VF font ID 0"):
            read_vf_binding(tfm, duplicate)

    def test_rejects_packet_truncation_illegal_opcode_and_stack_repairs(self):
        tfm, original = self.faces["zptmcm7t"]
        _, payload, _ = packet_offsets(original, 0)
        for opcode, diagnostic in ((143, "Truncated VF"), (243, "Unsupported raw VF opcode"),
                                   (141, "Unbalanced VF position stack"), (142, "Unbalanced VF position stack")):
            altered = bytearray(original)
            altered[payload] = opcode
            with self.subTest(opcode=opcode), self.assertRaisesRegex(VFBindingError, diagnostic):
                read_vf_binding(tfm, altered)

    def test_preserves_raw_definition_order_instead_of_sorting_on_id_or_name(self):
        # A tiny one-slot format control, independent of the archive. A
        # four-byte fnt_def/fnt pair tests signed local IDs, not a mapped TFM.
        tfm = pack(">12H2I4B2i", 11, 2, 43, 43, 2, 0, 0, 0, 0, 0, 0, 0,
                   1, 10 * ONE, 1, 0, 0, 0, 0, 500000)
        vf = bytes([247, 202, 0]) + pack(">2I", 1, 10 * ONE)
        vf += bytes([243, 9]) + pack(">3I2B", 0, ONE, 10 * ONE, 0, 4) + b"firs"
        vf += bytes([246]) + pack(">i3I2B", -1, 7, ONE, 10 * ONE, 0, 6) + b"second"
        program = bytes([43, 238]) + pack(">i", -1) + bytes([43])
        vf += bytes([len(program), 43]) + (500000).to_bytes(3, "big") + program + bytes([248])
        binding = read_vf_binding(tfm, vf)
        self.assertEqual([font.local_id for font in binding.fonts], [9, -1])
        second_tfm = tfm[:24] + pack(">I", 7) + tfm[28:]
        checksums = bind_physical_tfms(binding, {"firs": tfm, "second": second_tfm})
        self.assertEqual(checksums, (1, 7))
        with self.assertRaisesRegex(VFBindingError, "identity differs for second"):
            bind_physical_tfms(binding, {"firs": tfm, "second": tfm})
        self.assertEqual(checked_vpl_fonts([transform(0, "firs", checksum=1),
                                           transform(1, "second", checksum=7)], binding, checksums),
                         [(0, "firs", 1.0), (1, "second", 1.0)])

    def test_rejects_the_documented_vftovp_repair_marker_with_valid_mapfonts(self):
        binding = read_vf_binding(*self.faces["ptmr7t"])
        physical = {"ptmr8r": self.load_stock_physical("ptm", "ptmr8r")}
        checksums = bind_physical_tfms(binding, physical)
        mapping = transform(0, "ptmr8r", checksum=checksums[0])
        advisory = ["COMMENT", "ordinary", "unrelated", "comment"]
        self.assertEqual(checked_vpl_fonts([advisory, mapping], binding, checksums),
                         [(0, "ptmr8r", 1.0)])
        repair = "COMMENT THE TFM AND/OR VF FILE WAS BAD, SO THE DATA HAS BEEN CHANGED!".split()
        with self.assertRaisesRegex(VFBindingError, "reported repaired output"):
            checked_vpl_fonts([advisory, mapping, repair], binding, checksums)

    def test_rejects_vpl_reordered_role_substitution_scale_or_duplicate_fields(self):
        binding = read_vf_binding(*self.faces["zptmcm7v"])
        cmex = (RESOURCES / "cmex10.tfm").read_bytes()
        self.assertEqual(digest(cmex), "0890bccea1dd4d27f001ac30e86c63af35bc803e0557c35aafb1903c8d208e92")
        checksums = bind_physical_tfms(binding, {"cmex10": cmex, "psyr": self.load_stock_symbol()})
        c, c2, p, p2 = checksums
        self.assertEqual((c, p), (c2, p2))
        self.assertNotEqual(c, p)
        first, second = transform(0, "cmex10", checksum=c), transform(1, "cmex10", "0.9", checksum=c)
        third, fourth = transform(2, "psyr", checksum=p), transform(3, "psyr", "1.43999", checksum=p)
        good = [first, second, third, fourth]
        self.assertEqual(checked_vpl_fonts(good, binding, checksums),
                         [(0, "cmex10", 1.0), (1, "cmex10", 0.9), (2, "psyr", 1.0), (3, "psyr", 1.43999)])
        changed = ([second, first, third, fourth], [first, second, third], good + [first],
                   [first, transform(1, "cmex10", checksum=c), third, fourth],
                   [first, transform(1, "cmr10", "0.9", checksum=c), third, fourth],
                   [first, transform(1, "cmex10", "0.9", "10.1", checksum=c), third, fourth],
                   [first, transform(1, "cmex10", "0.9", checksum=p), third, fourth],
                   [first, transform(1, "cmex10", "0.9"), third, fourth],
                   [first, second + [["FONTNAME", "cmex10"]], third, fourth])
        for nodes in changed:
            with self.subTest(nodes=nodes), self.assertRaises(VFBindingError):
                checked_vpl_fonts(nodes, binding, checksums)


if __name__ == "__main__":
    unittest.main()
