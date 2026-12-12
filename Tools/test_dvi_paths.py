"""Check that the export observer rejects incomplete or extra PostScript."""
import unittest

from dvi_paths import parse_path, PREFIX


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
