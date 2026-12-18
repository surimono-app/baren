"""Check the dedicated DvipsEncoding display catalog and its native routing."""
import base64
from io import BytesIO
import json
from pathlib import Path
import unittest

from fontTools.ttLib import TTFont
from render_pages import stock_display


ROOT = Path(__file__).resolve().parents[1]
ASSETS = ROOT / 'Sources/BarenCore/Resources'


class DvipsDisplayTests(unittest.TestCase):
    def test_each_legacy_selector_uses_its_own_renamed_font(self):
        for name, prefix in [('phvb', 'BarenDvipsHeros'), ('ptmb', 'BarenDvipsTermes')]:
            faces, notice = stock_display(ASSETS, [name])
            self.assertEqual(set(faces), {name})
            self.assertIn('GUST Font License', notice)
            face = faces[name]
            self.assertEqual(face['id'], prefix + name)
            self.assertFalse(face['upstreamWarnings'])
            self.assertEqual(sum(path is not None for path in face['paths']), 212)
            for idx, encoded in enumerate(face['fonts']):
                font = TTFont(BytesIO(base64.b64decode(encoded)))
                self.assertEqual(font['name'].getDebugName(6), face['id'] + 'v' + str(idx))
                self.assertIn('GUST', font['name'].getDebugName(13))
                cmap = font.getBestCmap()
                for slot in face['slots']:
                    for text, group in slot.items():
                        if group == idx and len(text) == 1:
                            self.assertIn(ord(text), cmap)
            for slot, char in [(14, '¡'), (15, '¿'), (34, '"'), (60, '<'), (62, '>'),
                               (92, '\\'), (95, '_'), (123, '{'), (124, '|'), (125, '}'),
                               (170, '“'), (174, 'fi'), (175, 'fl'), (177, '–'), (186, '”'),
                               (208, '—'), (232, 'Ł'), (248, 'ł')]:
                self.assertIn(char, face['slots'][slot])

    def test_metric_and_program_names_are_not_matched_by_prefix(self):
        for name in ['ptmb8r', 'phvb8r', 'phvbx']:
            with self.assertRaisesRegex(ValueError, 'Unsupported TeX font or slot'):
                stock_display(ASSETS, [name])

    def test_visible_notice_and_pins_follow_the_catalog(self):
        faces = json.loads((ASSETS / 'BarenDvipsDisplay.json').read_bytes())
        self.assertEqual(set(faces), {'phvb', 'ptmb'})
        inputs = (ROOT / 'Notices/MANIFEST-BarenDvips.sha256').read_text()
        swift = (ROOT / 'Sources/BarenCore/DvipsTextFace.swift').read_text()
        for name in faces:
            pin, = [line.split()[0] for line in inputs.splitlines() if line.endswith('/' + name + '.tfm')]
            self.assertIn(pin, swift)
            self.assertIn('/' + name + '.vf', inputs)


if __name__ == '__main__':
    unittest.main()
