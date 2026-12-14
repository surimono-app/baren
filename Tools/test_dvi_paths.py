"""Check that the export observer rejects incomplete or extra PostScript."""
from pathlib import Path
import shutil
import tempfile
import unittest

from dvi_import import ONE_INCH_SP
from dvi_paths import parse_path, PREFIX, VectorDVI, verify_vector_export
from test_dvi_import import PAPER, TFM_DIR, font_record, synthetic


class ExportedGlyphMatrixTests(unittest.TestCase):
    start = b'ps: gsave currentpoint currentpoint translate [0.8 -0.6 0.6 0.8 0 0] concat neg exch neg exch translate'
    stop = b'ps: currentpoint grestore moveto'

    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.root = Path(folder.name)
        self.file = self.root / 'oblique.dvi'
        metrics = self.root / 'fonts/tfm'
        metrics.mkdir(parents=True)
        shutil.copyfile(TFM_DIR / 'barenroman.tfm', metrics / 'barenroman.tfm')

    @staticmethod
    def special(s):
        return bytes([239, len(s)]) + s

    def write(self, body, size=655360):
        commands = self.special(b'papersize=360pt,180pt') + bytes([171]) + body
        self.file.write_bytes(synthetic(commands, prefont=font_record(size=size)))
        return VectorDVI(self.file, self.root, [PAPER])

    def test_baseline_direction_anchor_and_natural_advance(self):
        driver = self.write(self.special(self.start) + b'A' + self.special(self.stop) + b'B')
        pages = driver.run()
        first, second = pages[0]['runs']
        self.assertEqual((first['xSP'], first['ySP']), (ONE_INCH_SP, ONE_INCH_SP))
        self.assertEqual(first['glyphMatrix'], {'x': 0.8, 'y': -0.6})
        self.assertNotIn('glyphMatrix', second)
        self.assertEqual(second['xSP'], ONE_INCH_SP + first['advanceSP'])
        self.assertEqual(second['ySP'], ONE_INCH_SP)
        document = {'pages': pages}
        self.assertEqual(verify_vector_export(self.file, document, self.root), 0)
        for matrix in (None, {'x': 0.8, 'y': 0.6}, {'x': 0.80001, 'y': -0.6}):
            if matrix is None:
                first.pop('glyphMatrix')
            else:
                first['glyphMatrix'] = matrix
            with self.subTest(matrix=matrix), self.assertRaisesRegex(ValueError, 'paint changed'):
                verify_vector_export(self.file, document, self.root)

    def test_reader_rescales_metrics_but_keeps_the_oblique_font_size_and_matrix(self):
        # ClassicDVI prints integral Double coefficients with a decimal point.
        start = (b'ps: gsave currentpoint currentpoint translate [1.0 1.0 -1.0 1.0 0 0] '
                 b'concat neg exch neg exch translate')
        data = self.special(start) + b'C' + self.special(self.stop)
        logical = self.write(data).run()[0]['runs'][0]
        pages = self.write(data, size=(655360 * 137 + 50) // 100).run()
        glyph = pages[0]['runs'][0]
        self.assertEqual(glyph['glyphMatrix'], {'x': 1.0, 'y': 1.0})
        self.assertEqual(glyph['advanceSP'], 648242)
        glyph['advanceSP'] = (logical['advanceSP'] * 137 + 50) // 100
        self.assertEqual(glyph['advanceSP'], 648243)
        document = {'pages': pages}
        with self.assertRaisesRegex(ValueError, 'paint changed'):
            verify_vector_export(self.file, document, self.root)
        self.assertEqual(verify_vector_export(self.file, document, self.root, reader=True), 0)
        # Make the alternative metric available so a missing file cannot
        # masquerade as successful detection of the wrong font.
        metric = self.root / 'fonts/tfm/barenroman.tfm'
        shutil.copyfile(metric, metric.with_name('otherscaled.tfm'))
        for field, changed in [('sizeSP', glyph['sizeSP'] + 1),
                               ('texFont', 'otherscaled'),
                               ('glyphMatrix', {'x': 1.0, 'y': -1.0})]:
            with self.subTest(field=field), self.assertRaisesRegex(ValueError, 'paint changed'):
                changed_page = {**pages[0], 'runs': [{**glyph, field: changed}]}
                verify_vector_export(self.file, {'pages': [changed_page]}, self.root, reader=True)
        self.assertEqual(glyph['advanceSP'], 648243)

    def test_oblique_glyph_cannot_hide_an_incompatible_attribute(self):
        data = self.special(self.start) + b'A' + self.special(self.stop)
        page = self.write(data).run()[0]
        for field, value in [('quarterTurns', 0), ('glyphOffsetsSP', [0]), ('inkOffsetSP', 0),
                             ('link', 'https://example.org/')]:
            with self.subTest(field=field), self.assertRaisesRegex(ValueError, 'oblique glyph'):
                changed = {**page, 'runs': [{**page['runs'][0], field: value}]}
                verify_vector_export(self.file, {'pages': [changed]}, self.root)

    def test_oblique_coefficient_and_size_boundaries(self):
        for fields, x, y in ((b'1 1 -1 1', 1, 1),
                             (b'-0.8 0.6 -0.6 -0.8', -0.8, 0.6),
                             (b'1 1e-05 -1e-05 1', 1, 1e-5)):
            start = self.start.replace(b'0.8 -0.6 0.6 0.8', fields)
            with self.subTest(fields=fields):
                data = self.special(start) + b'A' + self.special(self.stop)
                self.assertEqual(self.write(data).run()[0]['runs'][0]['glyphMatrix'], {'x': x, 'y': y})

        # A baseline of length 4/3 reaches the exclusive size limit at 3*2^25.
        start = self.start.replace(b'0.8 -0.6 0.6 0.8', b'0.8 1.0666666666666667 -1.0666666666666667 0.8')
        data = self.special(start) + b'A' + self.special(self.stop)
        limit = 3 << 25
        self.assertEqual(self.write(data, limit - 1).run()[0]['runs'][0]['sizeSP'], limit - 1)
        with self.assertRaisesRegex(ValueError, 'oblique glyph dimensions'):
            self.write(data, limit).run()

    def test_invalid_transform_and_glyph_extent(self):
        for bad in (
            b'0 -1 1 0 0 0', b'1 0 0 1 0 0', b'1 1 1 1 0 0', b'0.8 -0.6 0.6 -0.8 0 0',
            b'1 1.1 -1.1 1 0 0', b'1e-7 1e-7 -1e-7 1e-7 0 0', b'0.8 -0.6 0.6 0.8 0 1',
            b'nan 1 -1 nan 0 0', b'1e309 1 -1 1e309 0 0', b'1 1 -1 1 0 0 0', b'1 1 0 0'
        ):
            changed = self.start.replace(b'0.8 -0.6 0.6 0.8 0 0', bad)
            with self.subTest(bad=bad), self.assertRaises(ValueError):
                self.write(self.special(changed) + b'A' + self.special(self.stop)).run()

    def test_scope_must_contain_exactly_one_set_character(self):
        start, stop = self.special(self.start), self.special(self.stop)
        paint = self.special(b'color rgb 1 0 0')
        rotate = self.special(b'ps: gsave currentpoint currentpoint translate 90 neg rotate neg exch neg exch translate')
        for body in (start, start + b'A', start + stop, start + b'AB' + stop, start + b'A' + stop + stop,
                     start + b'\x85A' + stop, start + b'\x8f\0A' + stop, start + b'A\x8a' + stop,
                     start + paint + b'A' + stop, start + b'A' + paint + stop, start + start + b'A' + stop + stop,
                     rotate + start + b'A' + stop + stop, start + b'A' + self.special(self.stop + b' showpage')):
            with self.subTest(body=body), self.assertRaises(ValueError):
                self.write(body).run()


class ExportedPathTests(unittest.TestCase):
    def setUp(self):
        self.start = (PREFIX + b'0 1 moveto 3 5 lineto closepath eoclip newpath '
                      b'1e-05 0.5 0.25 setrgbcolor ')
        self.style = (b'43 setlinewidth 1 setlinecap 2 setlinejoin 3.25 setmiterlimit '
                      b'[ 0 81 ] -24 setdash ')
        self.shape = b'5 6 moveto 7 8 3 -21 123 12 curveto closepath '

    def test_ink_clips_curve_and_signed_dimensions(self):
        path = parse_path(self.start + self.style + self.shape + b'stroke grestore')
        self.assertEqual(path['style'], 'stroke')
        self.assertEqual(path['rgb'], [0.00001, 0.5, 0.25])
        self.assertTrue(path['clips'][0]['evenOdd'])
        self.assertEqual(path['clips'][0]['segments'][1], {'kind':'line', 'pointsSP':[3, 5]})
        self.assertEqual(path['segments'][1], {'kind':'curve', 'pointsSP':[7, 8, 3, -21, 123, 12]})
        self.assertEqual((path['widthSP'], path['lineCap'], path['lineJoin'], path['miterLimit']),
                         (43, 1, 2, 3.25))
        self.assertEqual((path['dashSP'], path['dashPhaseSP']), ([0, 81], -24))

    def test_fill_rules_do_not_gain_a_stroke(self):
        for op, style in ((b'fill', 'fill'), (b'eofill', 'evenOdd')):
            path = parse_path(self.start + self.shape + op + b' grestore')
            self.assertEqual(path['style'], style)
            self.assertNotIn('widthSP', path)
        self.assertFalse(parse_path(self.start.replace(b'eoclip', b'clip')
                                   + self.shape + b'fill grestore')['clips'][0]['evenOdd'])

    def test_operator_order_and_graphics_scope(self):
        original = self.start + self.style + self.shape + b'stroke grestore'
        for pattern, replacement in (
            (b'currentpoint translate', b''), (b'DVImag', b'1'), (b'4736286.72', b'4736287'),
            (b' moveto', b' lineto'), (b'eoclip newpath', b'eoclip'), (b'5 6 moveto', b''),
            (b'1e-05', b'1.2'), (b'1e-05', b'nan'), (b'1e-05', b'1e3080'), (b'-21', b'-2147483649'),
            (b'3 -21', b'3'), (b'curveto', b'lineto'), (b'43 setlinewidth', b'0 setlinewidth'),
            (b'1 setlinecap', b'3 setlinecap'), (b'0 81', b'0 0'), (b'0 81', b'-1 81'),
            (b'3.25', b'0.25'), (b'stroke', b'fill'), (b'stroke', b'1 stroke'),
            (b'grestore', b''), (b'grestore', b'grestore grestore'), (b'grestore', b'1 grestore'),
            (b'closepath', b'extraoperator closepath')
        ):
            with self.subTest(pattern=pattern, replacement=replacement), self.assertRaises(ValueError):
                parse_path(original.replace(pattern, replacement, 1))


if __name__ == '__main__':
    unittest.main()
