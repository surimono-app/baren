"""Position conversion and one-run XDV records from the optional bridge."""
import ctypes.util
import importlib.util
import json
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[1]
HELPER = ROOT / 'Sources/BarenCLI/Resources/harfbuzz_shape.py'
FONT = ROOT / 'Sources/BarenCore/Resources/cmunrm.otf'
spec = importlib.util.spec_from_file_location('harfbuzz_shape', HELPER)
bridge = importlib.util.module_from_spec(spec)
previous = sys.dont_write_bytecode
try:
    sys.dont_write_bytecode = True
    spec.loader.exec_module(bridge)
finally:
    sys.dont_write_bytecode = previous


class XeTeXPositionTests(unittest.TestCase):
    def test_single_precision_and_signed_conversion(self):
        # XeTeX's unitsToPoints uses float arithmetic. D2Fix adds 0.5
        # and then truncates toward zero, including for negative offsets.
        self.assertEqual(bridge.xetex_sp(0, 655360, 1000), 0)
        self.assertEqual(bridge.xetex_sp(21, 852119, 1000), 17895)
        self.assertEqual(bridge.xetex_sp(278, 852119, 2048), 115669)
        self.assertEqual(bridge.xetex_sp(-512, 655360, 2048), -163839)
        self.assertEqual(bridge.xetex_sp(512, 655360, 2048), 163840)


@unittest.skipUnless(ctypes.util.find_library('harfbuzz'), 'requires the optional HarfBuzz library')
class HarfBuzzRunTests(unittest.TestCase):
    def invoke(self, text, *args, failure=False, font=FONT, script='Latn'):
        result = subprocess.run([sys.executable, '-B', HELPER, font, text,
                                 '--script', script, *args],
                                capture_output=True, text=True, timeout=30)
        if failure:
            self.assertEqual(result.returncode, 1, result.stderr)
            self.assertEqual(result.stdout, '')
            return result.stderr
        self.assertEqual(result.returncode, 0, result.stderr)
        return json.loads(result.stdout)

    def test_default_still_uses_scaled_harfbuzz_positions(self):
        output = self.invoke('drifts')
        self.assertNotIn('positioning', output['shaping'])
        run = output['pages'][0]['runs'][0]
        self.assertEqual(run['widthSP'], 1513883)
        self.assertEqual([g['xSP'] for g in run['glyphs']],
                         [0, 363725, 619971, 801506, 1001391, 1255671])

    def test_xetex_uses_accumulated_design_units(self):
        # XeTeX 0.999996, fontspec 2.9e, \XeTeXgenerateactualtext=1,
        # the bundled cmunrm.otf at 10 pt and 13.0023 pt.
        for size, text, width, ids, positions in [
            (655360, 'drifts', 1513882, [69, 83, 74, 71, 85, 84],
             [0, 363725, 619971, 801505, 1001390, 1255670]),
            (852119, 'drifts', 1968395, [69, 83, 74, 71, 85, 84],
             [0, 472926, 806105, 1042142, 1302038, 1632660]),
            (852119, 'AVATAR', 3468125, [34, 55, 34, 53, 34, 51],
             [0, 544504, 1089008, 1657371, 2201876, 2840965]),
            (655360, 'office', 1455555, [80, 2234, 68, 70],
             [0, 327680, 873595, 1164575]),
            (852119, 'q' + '\u0301', 449067, [82, 683], [0, 371524]),
        ]:
            with self.subTest(text=text, size=size):
                output = self.invoke(text, '--xetex-positions', '--size-sp', str(size))
                self.assertEqual(output['shaping']['positioning'], 'xetex')
                self.assertEqual(output['fonts'][0]['sizeSP'], size)
                self.assertEqual(output['maximumWidthSP'], width)
                run = output['pages'][0]['runs'][0]
                self.assertEqual((run['actualText'], run['widthSP']), (text, width))
                self.assertEqual(run['glyphs'], [
                    {'id': i, 'xSP': x, 'ySP': 0} for i, x in zip(ids, positions)
                ])

    def test_features_and_clusters_survive_positioning(self):
        args = ('--feature', 'liga=0')
        old = self.invoke('office', *args)
        new = self.invoke('office', *args, '--xetex-positions')
        self.assertEqual(new['shaping']['utf8Clusters'], list(range(6)))
        self.assertEqual({k: v for k, v in new['shaping'].items() if k != 'positioning'},
                         old['shaping'])
        ligature = self.invoke('office', '--xetex-positions')
        self.assertEqual(ligature['shaping']['utf8Clusters'], [0, 1, 4, 5])

    def test_combining_marks_above_and_below_the_baseline(self):
        for text, clusters, marks, default_y, xetex_y in [
            ('éq\u0323x', [0, 2, 2, 5], [(714, 531497)], 138281, 138281),
            ('T\u0301X\u0302', [0, 0, 3, 3], [(683, 363069), (684, 883425)], -168428, -168427),
        ]:
            for flags, y in [((), default_y), (('--xetex-positions',), xetex_y)]:
                with self.subTest(text=text, flags=flags):
                    result = self.invoke(text, *flags)
                    self.assertEqual(result['shaping']['utf8Clusters'], clusters)
                    glyphs = result['pages'][0]['runs'][0]['glyphs']
                    self.assertEqual([(g['id'], g['xSP'], g['ySP']) for g in glyphs if g['ySP']],
                                     [(glyph, x, y) for glyph, x in marks])

    def test_rtl_uses_the_selected_collection_face_and_scale(self):
        try:
            from fontTools.fontBuilder import FontBuilder
            from fontTools.pens.ttGlyphPen import TTGlyphPen
            from fontTools.ttLib import TTCollection
        except ImportError:
            self.skipTest('requires FontTools to create a two-face collection')

        def face(upem):
            builder = FontBuilder(upem, isTTF=True)
            names = ['.notdef', 'alef', 'bet']
            builder.setupGlyphOrder(names)
            builder.setupCharacterMap({0x05D0: 'alef', 0x05D1: 'bet'})
            builder.setupGlyf({name: TTGlyphPen(None).glyph() for name in names})
            builder.setupHorizontalMetrics({'.notdef': (500, 0), 'alef': (731, 0), 'bet': (911, 0)})
            builder.setupHorizontalHeader(ascent=800, descent=-200)
            builder.setupNameTable({'familyName': 'Test ' + str(upem), 'styleName': 'Regular'})
            builder.setupOS2()
            builder.setupPost()
            return builder.font

        with tempfile.TemporaryDirectory() as temp:
            path = Path(temp) / 'faces.ttc'
            collection = TTCollection()
            collection.fonts = [face(1000), face(2048)]
            collection.save(path)
            output = self.invoke('אב', '--face', '1', '--direction', 'rtl',
                                 '--xetex-positions', font=path, script='Hebr')
            self.assertEqual(output['fonts'][0]['faceIndex'], 1)
            self.assertEqual(output['shaping']['utf8Clusters'], [2, 0])
            [run] = output['pages'][0]['runs']
            self.assertEqual(run['actualText'], 'אב')
            # 10 pt / 2048 = 320 sp per design unit.
            self.assertEqual(run['widthSP'], (911 + 731) * 320)
            self.assertEqual(run['glyphs'], [dict(id=2, xSP=0, ySP=0),
                                              dict(id=1, xSP=911 * 320, ySP=0)])

    def test_pen_accumulation_crosses_the_single_precision_boundary(self):
        # XeTeX, cmunrm.otf at 0.5 pt, one hbox. Each W advances 1027
        # design units. The pen stops representing every integer.
        run = self.invoke('W' * 16380, '--xetex-positions', '--size-sp', '32768')['pages'][0]['runs'][0]
        self.assertEqual(len(run['glyphs']), 16380)
        self.assertEqual(run['glyphs'][-1]['xSP'], 551199552)
        self.assertEqual(run['widthSP'], 551233280)

    def test_invalid_design_scale_cannot_use_a_substitute(self):
        data = bytearray(FONT.read_bytes())
        count = int.from_bytes(data[4:6], 'big')
        index = next(i for i in range(12, 12 + 16 * count, 16) if data[i:i+4] == b'head')
        head = int.from_bytes(data[index+8:index+12], 'big')
        self.assertEqual(data[head+18:head+20], (1000).to_bytes(2, 'big'))
        with tempfile.TemporaryDirectory() as temp:
            path = Path(temp) / 'invalid.otf'
            for value in [8, 16385]:
                data[head+18:head+20] = value.to_bytes(2, 'big')
                path.write_bytes(data)
                error = self.invoke('A', '--xetex-positions', font=path, failure=True)
                self.assertIn('unitsPerEm', error)
            data[head+18:head+20] = (1000).to_bytes(2, 'big')
            for tag, length in [(b'head', 19), (b'head', 0), (b'absn', 54)]:
                with self.subTest(tag=tag, head_length=length):
                    data[index:index+4] = tag
                    data[index+12:index+16] = length.to_bytes(4, 'big')
                    path.write_bytes(data)
                    error = self.invoke('A', '--xetex-positions', font=path, failure=True)
                    self.assertIn('Missing OpenType unitsPerEm', error)

    def test_converted_width_must_fit_xdv(self):
        message = self.invoke('WWW', '--size-sp', '2147483647', '--xetex-positions', failure=True)
        self.assertIn('XDV field range', message)


if __name__ == '__main__':
    unittest.main()
