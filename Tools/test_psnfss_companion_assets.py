"""Verify the original TS1 metrics and the finite PSNFSS display inventory."""
import base64
import hashlib
from io import BytesIO
import json
from pathlib import Path
import unittest
from zipfile import ZipFile

from fontTools.ttLib import TTFont

from build_psnfss_companion import DISPLAY, MANIFEST, RES, SUPPORTED
from companion_display import symbol_inventory

NAMES = {'ptmr8c', 'ptmri8c', 'ptmro8c', 'ptmb8c', 'ptmbi8c', 'ptmbo8c',
         'pcrr8c', 'pcrro8c', 'pcrb8c', 'pcrbo8c'}


class PSNFSSCompanionAssetsTests(unittest.TestCase):
    def test_ts1_programs_and_metrics_match_the_original_distribution(self):
        pins = dict(line.split()[::-1] for line in MANIFEST.read_text().splitlines())
        with ZipFile(MANIFEST.parent / 'PSNFSS-Times/psnfss-original.zip') as archive:
            payload = archive.read('psnfss/lw35nfss.zip')
        with ZipFile(BytesIO(payload)) as package:
            for path, checksum in pins.items():
                if '/adobe/' not in path and not path.endswith('.fd'):
                    continue
                name = Path(path).name
                original, = [item for item in package.namelist() if Path(item).name == name]
                data = package.read(original)
                if name.endswith('.fd'):
                    data = data.replace(b'\r\n', b'\n')
                self.assertEqual(hashlib.sha256(data).hexdigest(), checksum)
                if name.endswith('8c.tfm'):
                    self.assertEqual(data, (RES / name).read_bytes())
        for ext in ('8c.vf', '8c.tfm'):
            self.assertEqual({Path(k).stem for k in pins if k.endswith(ext)}, NAMES)

    def test_render_catalog_keeps_companions_separate(self):
        from render_pages import stock_display
        names = {'pcrbo8c', 'ptmri8c', 'ptmr7t'}
        faces, notice = stock_display(RES, names)
        self.assertEqual(set(faces), names)
        self.assertEqual(faces['ptmri8c']['id'], 'BarenTermesptmri8c')
        self.assertEqual(faces['pcrbo8c']['id'], 'BarenCursorpcrbo8c')
        self.assertIn('GUST Font License', notice)
        with self.assertRaisesRegex(ValueError, 'Unsupported TeX font or slot'):
            stock_display(RES, {'pcrri8c'})

    def test_display_slots_and_cmaps_are_restricted_to_selected_symbols(self):
        data = json.loads((RES / DISPLAY).read_bytes())
        self.assertEqual(set(data), NAMES)
        self.assertEqual(len(SUPPORTED), 38)
        symbols = symbol_inventory(RES.parent / 'TextCompanion.swift')
        for name, face in data.items():
            with self.subTest(name=name):
                prefix = 'BarenTermes' if name.startswith('ptm') else 'BarenCursor'
                self.assertEqual(face['id'], prefix + name)
                fonts = [TTFont(BytesIO(base64.b64decode(raw))) for raw in face['fonts']]
                self.assertEqual({i for i, path in enumerate(face['paths']) if path}, SUPPORTED)
                self.assertEqual({i for i, mapping in enumerate(face['slots']) if mapping}, SUPPORTED)
                for slot in SUPPORTED:
                    char = symbols[slot]
                    font = fonts[face['slots'][slot][char]]
                    self.assertIn(ord(char), font.getBestCmap())
                    self.assertIn('GUST', font['name'].getDebugName(13))


if __name__ == '__main__':
    unittest.main()
