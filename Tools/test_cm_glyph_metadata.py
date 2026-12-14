"""Check the source-name bridge against packaged font programs and TeX slots."""
import base64
import hashlib
from io import BytesIO
import json
from pathlib import Path
import unicodedata
import unittest

from fontTools.ttLib import TTFont

ROOT = Path(__file__).resolve().parents[1]

# Frozen R39 additions, independently checked against the original AMS PFB
# Encoding arrays and TFM bytes. Keep these outside the unchanged 89-face pin.
TYPEWRITER_SHAPES = {
    'cmitt10': {
        'id': 'BarenForms89', 'currencyName': 'sterling',
        'displaySHA256': '6254fc7e663b4ef7f0ebbb9ca65294d4de4bdfd5ba4b3526d78bc75ef3ed970c',
        'tfmSHA256': 'bef521b29b7f2cd162767471db15078e30fd2df5a4bb1e1293a1a4c081ed3f6a',
        'pfbSHA256': '3f2478a72dd208e15491869d806694854d4f700de103363f398a32043b761087',
    },
    'cmsltt10': {
        'id': 'BarenForms90', 'currencyName': 'dollar',
        'displaySHA256': 'cb3b0287795e502b27eaf36bba4a6bcbc17474416915ba769719cc48f5f9b032',
        'tfmSHA256': 'c093023e8958e30678808a843f4f4248f5ab609f8994182fded845590fe19cc3',
        'pfbSHA256': 'e2fb64ccb390ca467c6b42c43d79eab19083bbf67e15a0810ff282f7bcd31859',
    },
}


def catalog_bytes(value):
    return (json.dumps(value, separators=(',', ':'), ensure_ascii=True) + '\n').encode()


class DisplayCatalogKeyTests(unittest.TestCase):
    def test_times_catalog_can_be_modified_through_swift_string_keys(self):
        # The optional ps2pk35 overlay reserializes the original face after
        # replacing its outlines. Check every object before key normalization.
        def distinct(pairs):
            names = [unicodedata.normalize('NFC', k) for k, _ in pairs]
            self.assertEqual(len(set(names)), len(pairs), names)
            return dict(pairs)

        path = ROOT / 'Sources/BarenCore/Resources/BarenPSNFSSTimesDisplay.json'
        self.assertTrue(json.loads(path.read_text(), object_pairs_hook=distinct))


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
        # change any glyph rendering or placement. The two independently pinned
        # R39 additions do not replace the existing 89-face baseline.
        existing = {name: face for name, face in self.catalog.items() if name not in TYPEWRITER_SHAPES}
        self.assertEqual(len(existing), 89)
        # Full catalog bytes at R38 commit 111fabdde7e6f853f5f81f5ae66d102060b84f3b;
        # preserve the original glyphNames as well as the pre-metadata data.
        self.assertEqual(hashlib.sha256(catalog_bytes(existing)).hexdigest(),
                         'be200aafc1f094324cb0802cdf69625bab5d1c49548cc1d19cd144c4ea0f31d0')
        previous = {name: {key: value for key, value in face.items() if key != 'glyphNames'}
                    for name, face in existing.items()}
        self.assertEqual(hashlib.sha256(catalog_bytes(previous)).hexdigest(),
                         '996a2a6650732948f239a3f55a9f32888c2fcd6688b430638b3992e53673e181')

    def test_added_typewriter_shapes_match_pinned_source_and_display_records(self):
        sources = {line.split()[1].removesuffix('.pfb'): line.split()[0]
                   for line in (ROOT / 'Notices/AMS-Type1-sources.sha256').read_text().splitlines()}
        for name, expected in TYPEWRITER_SHAPES.items():
            with self.subTest(font=name):
                face = self.catalog[name]
                self.assertEqual(face['id'], expected['id'])
                self.assertEqual(face['glyphNames'][36], expected['currencyName'])
                self.assertEqual(hashlib.sha256(catalog_bytes(face)).hexdigest(), expected['displaySHA256'])
                self.assertEqual(sources[name], expected['pfbSHA256'])
                metric = ROOT / 'Sources/BarenCore/Resources' / (name + '.tfm')
                self.assertEqual(hashlib.sha256(metric.read_bytes()).hexdigest(), expected['tfmSHA256'])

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
