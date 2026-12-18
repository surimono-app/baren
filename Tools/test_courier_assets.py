"""Check the Cursor derivatives against the original Courier virtual fonts."""
import base64
import hashlib
from io import BytesIO
import json
from pathlib import Path
import unittest
from zipfile import ZipFile

from fontTools.tfmLib import TFM
from fontTools.ttLib import TTFont

from render_pages import stock_display

ROOT = Path(__file__).resolve().parents[1]
ASSETS = ROOT / 'Sources/BarenCore/Resources'
NOTICES = ROOT / 'Notices'
NAMES = {'pcr' + style + enc for style in ('r', 'ro', 'rc', 'b', 'bo', 'bc')
         for enc in ('7t', '8t')}


class CourierAssetsTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.catalog = json.loads((ASSETS / 'BarenPSNFSSCourierDisplay.json').read_bytes())
        cls.pins = dict(line.split()[::-1] for line in
                        (NOTICES / 'MANIFEST-BarenPSNFSSCourier.sha256').read_text().splitlines())

    def test_input_metrics_and_virtual_fonts_are_the_original_psnfss_bytes(self):
        with ZipFile(NOTICES / 'PSNFSS-Times/psnfss-original.zip') as outer:
            package = outer.read('psnfss/lw35nfss.zip')
        with ZipFile(BytesIO(package)) as archive:
            for path, digest in self.pins.items():
                if '/adobe/courier/' not in path and not path.endswith('pcr.fd'):
                    continue
                name = Path(path).name
                original, = [item for item in archive.namelist() if Path(item).name == name]
                data = archive.read(original)
                if name.endswith('.fd'):
                    data = data.replace(b'\r\n', b'\n')
                self.assertEqual(hashlib.sha256(data).hexdigest(), digest, name)
                if Path(path).stem in NAMES and name.endswith('.tfm'):
                    self.assertEqual(data, (ASSETS / name).read_bytes(), name)
        for name in NAMES:
            for kind in ('tfm', 'vf'):
                self.assertIn(f'fonts/{kind}/adobe/courier/{name}.{kind}', self.pins)

    def test_html_selects_only_requested_faces_and_includes_the_notice(self):
        fonts, notice = stock_display(ASSETS, ['pcrr7t', 'pcrbo8t'])
        self.assertEqual(set(fonts), {'pcrr7t', 'pcrbo8t'})
        self.assertIn('TeX Gyre Cursor 2.609', notice)
        self.assertIn('GUST Font License', notice)
        self.assertNotIn('TeX Gyre Pagella', notice)
        with self.assertRaisesRegex(ValueError, 'Unsupported TeX font or slot: pcrr8r'):
            stock_display(ASSETS, ['pcrr8r'])

    def test_cursor_archive_and_outline_sources_match_the_recorded_input(self):
        source = NOTICES / 'PSNFSS-Courier'
        meta = json.loads((source / 'sources.json').read_bytes())
        item, = meta['files']
        package = (source / item['name']).read_bytes()
        self.assertEqual(len(package), item['bytes'])
        self.assertEqual(hashlib.sha256(package).hexdigest(), item['sha256'])
        self.assertEqual(len(meta['archiveFonts']), 4)
        with ZipFile(BytesIO(package)) as archive:
            for entry in meta['archiveFonts']:
                name = entry['name']
                data = archive.read('fonts/opentype/public/tex-gyre/' + name)
                self.assertEqual(len(data), entry['bytes'])
                self.assertEqual(hashlib.sha256(data).hexdigest(), entry['sha256'])
                self.assertEqual(self.pins['tex-gyre/' + name], entry['sha256'])
                self.assertEqual(TTFont(BytesIO(data))['name'].getDebugName(5), '2.609')

    def test_logical_slots_and_missing_glyphs_follow_the_original_encoding(self):
        self.assertEqual(set(self.catalog), NAMES)
        self.assertEqual({p.stem for p in ASSETS.glob('pcr*[78]t.tfm')}, NAMES)
        for name, face in self.catalog.items():
            with self.subTest(font=name):
                cork = name.endswith('8t')
                caps = name.endswith(('c7t', 'c8t'))
                missing = {24, 141, 173} if cork else set(range(11))
                if not caps:
                    missing.add(26 if cork else 17)
                self.assertEqual(set(map(int, face['upstreamWarnings'])), missing)
                tfm = TFM(str(ASSETS / (name + '.tfm')))
                visible = {n for n, path in enumerate(face['paths']) if path}
                # T1 slot 23 is the zero-width compound word mark.
                self.assertEqual(visible, set(tfm.chars) - ({23} if cork else set()))
                self.assertIn('␣', face['slots'][32])
                for variant, encoded in enumerate(face['fonts']):
                    font = TTFont(BytesIO(base64.b64decode(encoded)))
                    self.assertEqual(font['name'].getDebugName(6), 'BarenCursor' + name + 'v' + str(variant))
                    self.assertIn('GUST', font['name'].getDebugName(13))


if __name__ == '__main__':
    unittest.main()
