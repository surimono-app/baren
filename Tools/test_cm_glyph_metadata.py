"""Check the source-name bridge against packaged font programs and TeX slots."""
import base64
import hashlib
from io import BytesIO
import json
from pathlib import Path
import unittest

from fontTools.ttLib import TTFont

ROOT = Path(__file__).resolve().parents[1]


class ComputerModernGlyphMetadataTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.catalog = json.loads((ROOT / 'Sources/BarenCore/Resources/cm-display.json').read_text())

    def test_every_pinned_type_one_source_has_aligned_metadata(self):
        sources = {line.split()[1].removesuffix('.pfb')
                   for line in (ROOT / 'Notices/AMS-Type1-sources.sha256').read_text().splitlines()}
        self.assertEqual(set(self.catalog), sources)
        for name, face in self.catalog.items():
            with self.subTest(font=name):
                self.assertEqual(len(face['glyphNames']), len(face['slots']))
                self.assertEqual(len(face['glyphNames']), len(face['paths']))
                self.assertEqual(len(face['glyphNames']), 128)
                self.assertTrue(all(isinstance(value, str) and value and '\0' not in value
                                    for value in face['glyphNames']))
                for index, glyph in enumerate(face['glyphNames']):
                    if glyph == '.notdef':
                        self.assertIsNone(face['paths'][index])
                        self.assertEqual(face['slots'][index], {})

    def test_source_names_are_not_guessed_from_unicode_or_the_slot_number(self):
        # These are literal names in the pinned AMS Type 1 Encoding arrays.
        # A single TeX slot can represent entirely different names by font.
        observations = {
            ('cmr10', 12): 'fi', ('cmr10', 17): 'dotlessj',
            ('cmr10', 32): 'suppress', ('cmr10', 65): 'A',
            ('cmmi10', 12): 'beta', ('cmmi10', 32): 'psi',
            ('cmsy10', 0): 'minus', ('cmsy10', 32): 'arrowleft',
            ('cmex10', 0): 'parenleftbig', ('cmex10', 65): 'parenrightbt',
        }
        for (name, slot), expected in observations.items():
            with self.subTest(font=name, slot=slot):
                self.assertEqual(self.catalog[name]['glyphNames'][slot], expected)

    def test_source_names_leave_existing_display_data_byte_identical(self):
        # Pin the pre-metadata catalog, including generated font programs,
        # outlines, slot aliases, and family IDs. Adding source names must not
        # change any glyph rendering or placement.
        previous = {name: {key: value for key, value in face.items() if key != 'glyphNames'}
                    for name, face in self.catalog.items()}
        data = (json.dumps(previous, separators=(',', ':'), ensure_ascii=True) + '\n').encode()
        self.assertEqual(hashlib.sha256(data).hexdigest(),
                         '996a2a6650732948f239a3f55a9f32888c2fcd6688b430638b3992e53673e181')

    def test_pdf_font_family_and_variant_have_unambiguous_scalar_slot_bindings(self):
        families = set()
        for name, face in self.catalog.items():
            for variant, encoded in enumerate(face['fonts']):
                family = face['id'] + 'v' + str(variant)
                with self.subTest(font=name, variant=variant):
                    self.assertNotIn(family, families)
                    families.add(family)
                    font = TTFont(BytesIO(base64.b64decode(encoded)))
                    self.assertEqual(font['name'].getDebugName(6), family)
                    cmap = font.getBestCmap()
                    reverse = {}
                    for slot, aliases in enumerate(face['slots']):
                        for text, selected in aliases.items():
                            if selected != variant or len(text) != 1:
                                continue
                            self.assertNotIn(text, reverse)
                            reverse[text] = slot
                            if text == ' ':
                                # Euler fraktur has an empty source space at
                                # slot 32, but the font builder replaces its
                                # cmap entry with the shared inferred space.
                                # It cannot identify a physical TeX glyph.
                                self.assertEqual(slot, 32)
                                self.assertEqual(face['glyphNames'][slot], 'space')
                                self.assertEqual(face['paths'][slot], '')
                                self.assertEqual(cmap[32], 'space')
                            else:
                                self.assertEqual(cmap.get(ord(text)), 'slot' + str(slot),
                                                 (name, slot, text))
                    # Synthetic combining marks and spacing are not source
                    # glyphs. Their generated names must not be mistaken for
                    # an original accent or glue character.
                    self.assertEqual(cmap[32], 'space')
                    self.assertTrue(cmap[0x0301].startswith('combining'))

    def test_ligature_aliases_select_the_recorded_physical_glyph(self):
        checked = 0
        for name, face in self.catalog.items():
            for variant, encoded in enumerate(face['fonts']):
                aliases = [(slot, text) for slot, items in enumerate(face['slots'])
                           for text, selected in items.items() if selected == variant and len(text) > 1]
                if not aliases:
                    continue
                font = TTFont(BytesIO(base64.b64decode(encoded)))
                cmap = font.getBestCmap()
                substitutions = []
                for lookup in font['GSUB'].table.LookupList.Lookup:
                    for table in lookup.SubTable:
                        for first, ligatures in getattr(table, 'ligatures', {}).items():
                            for ligature in ligatures:
                                substitutions.append(([first] + ligature.Component, ligature.LigGlyph))
                for slot, text in aliases:
                    with self.subTest(font=name, variant=variant, alias=text):
                        expected = ([cmap[ord(char)] for char in text], 'slot' + str(slot))
                        self.assertIn(expected, substitutions)
                        self.assertEqual(face['glyphNames'][slot], text)
                        checked += 1
        self.assertGreater(checked, 0)


if __name__ == '__main__':
    unittest.main()
