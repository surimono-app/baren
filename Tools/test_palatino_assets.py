"""Validate the distributable T1 Palatino catalog, fonts and licenses."""
import base64
import hashlib
from io import BytesIO
import json
from pathlib import Path
import unittest
from zipfile import ZipFile

from fontTools.pens.boundsPen import BoundsPen
from fontTools.svgLib.path import parse_path
from fontTools.ttLib import TTFont

from render_pages import stock_display

ROOT = Path(__file__).resolve().parents[1]
ASSETS = ROOT / 'Sources/BarenCore/Resources'
NAMES = {'pplr8t', 'pplri8t', 'pplro8t', 'pplrc8t',
         'pplb8t', 'pplbi8t', 'pplbo8t', 'pplbc8t'}


class PalatinoAssetsTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.catalog = json.loads((ASSETS / 'BarenPSNFSSPalatinoDisplay.json').read_text())

    def test_every_face_contains_painted_outlines_and_original_missing_slots(self):
        self.assertEqual(set(self.catalog), NAMES)
        for name, face in self.catalog.items():
            with self.subTest(font=name):
                self.assertEqual(len(face['paths']), 256)
                self.assertEqual(len(face['slots']), 256)
                self.assertTrue(all(isinstance(path, str) for path in face['paths']))
                for slot in [65, 97, 27, 30, 233]:
                    pen = BoundsPen(None)
                    parse_path(face['paths'][slot], pen)
                    self.assertIsNotNone(pen.bounds)
                    x0, y0, x1, y1 = pen.bounds
                    self.assertGreater(x1, x0)
                    self.assertGreater(y1, y0)
                missing = {'24', '141', '173'}
                if name not in {'pplrc8t', 'pplbc8t'}:
                    missing.add('26')
                self.assertEqual(set(face['upstreamWarnings']), missing)

    def test_mechanical_slant_and_small_caps_are_distinct_from_italic(self):
        def bounds(name, slot):
            pen = BoundsPen(None)
            parse_path(self.catalog[name]['paths'][slot], pen)
            return pen.bounds
        # Original VF places small-cap A at x=25 and scales it by 0.8.
        roman = bounds('pplr8t', 65)
        caps = bounds('pplrc8t', 97)
        for actual, expected in zip(caps, (25 + .8 * roman[0], .8 * roman[1],
                                          25 + .8 * roman[2], .8 * roman[3])):
            self.assertAlmostEqual(actual, expected)
        self.assertEqual(bounds('pplro8t', 65)[1::2], roman[1::2])
        self.assertNotEqual(self.catalog['pplro8t']['paths'][65], self.catalog['pplri8t']['paths'][65])
        self.assertNotEqual(self.catalog['pplro8t']['paths'][65], self.catalog['pplr8t']['paths'][65])

    def test_embedded_fonts_use_derivative_names_and_cork_unicode_bindings(self):
        for name, face in self.catalog.items():
            for variant, encoded in enumerate(face['fonts']):
                with self.subTest(font=name, variant=variant):
                    font = TTFont(BytesIO(base64.b64decode(encoded)))
                    self.assertEqual(font['name'].getDebugName(6), face['id'] + 'v' + str(variant))
                    self.assertTrue(face['id'].startswith('BarenPagella'))
                    self.assertIn('GUST', font['name'].getDebugName(13))
                    cmap = font.getBestCmap()
                    for slot in [34, 65, 92, 95, 123, 233]:
                        for text, selected in face['slots'][slot].items():
                            if selected == variant and len(text) == 1:
                                self.assertIn(ord(text), cmap)
        self.assertIn('ffi', self.catalog['pplr8t']['slots'][30])
        self.assertIn('é', self.catalog['pplr8t']['slots'][233])

    def test_original_archive_and_metric_files_match_published_digests(self):
        notices = ROOT / 'Notices/PSNFSS-Palatino'
        sources = json.loads((notices / 'sources.json').read_text())
        self.assertEqual(sources['upstreamVersion'], '2.501')
        for item in sources['files']:
            data = (notices / item['name']).read_bytes()
            self.assertEqual(len(data), item['bytes'])
            self.assertEqual(hashlib.sha256(data).hexdigest(), item['sha256'])
        with ZipFile(notices / 'qpl2_501otf.zip') as archive:
            for item in sources['archiveFonts']:
                name, = [name for name in archive.namelist() if Path(name).name == item['name']]
                data = archive.read(name)
                self.assertEqual(len(data), item['bytes'])
                self.assertEqual(hashlib.sha256(data).hexdigest(), item['sha256'])
                font = TTFont(BytesIO(data))
                self.assertIn('2.501', font['name'].getDebugName(5))
        pins = dict(line.split()[::-1] for line in
                    (ROOT / 'Notices/MANIFEST-BarenPSNFSSPalatino.sha256').read_text().splitlines())
        for name in NAMES:
            self.assertEqual(hashlib.sha256((ASSETS / (name + '.tfm')).read_bytes()).hexdigest(),
                             pins['fonts/tfm/adobe/palatino/' + name + '.tfm'])

    def test_python_html_catalog_selects_only_requested_faces_and_notice(self):
        fonts, notice = stock_display(ASSETS, ['pplr8t', 'pplri8t'])
        self.assertEqual(set(fonts), {'pplr8t', 'pplri8t'})
        self.assertIn('Pagella 2.501', notice)
        self.assertIn('GUST Font License', notice)
        self.assertIn('not claimed to be identical', notice)
        with self.assertRaisesRegex(ValueError, 'Unsupported TeX font or slot: pplr7t'):
            stock_display(ASSETS, ['pplr7t'])


if __name__ == '__main__':
    unittest.main()
