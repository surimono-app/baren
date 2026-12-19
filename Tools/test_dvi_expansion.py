"""Physical pdfTeX DVI font expansion and Page IR comparison."""
import unittest

from compare_tex_document import PhysicalDVI, compare, marks
from dvi_import import DVIError, Importer
from test_dvi_import import PAPER, TFM_DIR, font_record, synthetic


def resolve(stem, ext):
    file = TFM_DIR / (stem + '.' + ext)
    return file if file.is_file() else None


class ExpansionDVIComparisonTests(unittest.TestCase):
    @staticmethod
    def read(name, checksum=0, lookup=resolve, design=655360):
        header = bytearray(font_record(name=name))
        header[2:6] = checksum.to_bytes(4, 'big')
        header[10:14] = design.to_bytes(4, 'big')
        data = synthetic(bytes([171, 65, 65]), prefont=header)
        return PhysicalDVI(data, PAPER, lookup).run()[0]

    def test_real_physical_widths_and_rate_identity(self):
        # pdfTeX cmr10 at10pt, A = 491521sp. Signed suffix and zero
        # checksum from \pdffontexpand\font 20 20 1 autoexpand.
        for name, scale, advance in [(b'cmr10+20', 1020, 501351), (b'cmr10-20', 980, 481691)]:
            page = self.read(name)
            first, second = page['runs']
            self.assertEqual(first['advanceSP'], advance)
            self.assertEqual(second['xSP'] - first['xSP'], advance)
            actual = dict(page, runs=[dict(g, texFont='cmr10', horizontalPermille=scale) for g in page['runs']])
            result = compare({'pages': [page]}, {'pages': [actual]})
            self.assertEqual(result['status'], 'exact')
            # Do not accept equal advances and origins when the ink scale differs.
            del actual['runs'][0]['horizontalPermille']
            diff = compare({'pages': [page]}, {'pages': [actual]})
            self.assertEqual(diff['status'], 'different')
            self.assertEqual(diff['fontDifferences'], 1)
            for value in (499, 2001, 980.5, '980', True):
                actual['runs'][0]['horizontalPermille'] = value
                with self.assertRaisesRegex(ValueError, 'invalid glyph expansion'):
                    marks(actual)

    def test_ec_widths_use_the_original_design_and_the_selected_size(self):
        # Original latex DVI. All five faces are loaded at 10pt.
        for name, width in [(b'ecrm1000+20', 501228), (b'ecrm1000-20', 481572),
                            (b'ecsl1095+20', 498209), (b'ecbx1000+20', 581053),
                            (b'ecti1000+20', 496772), (b'ecbi1000+20', 578453)]:
            design = 717619 if name == b'ecsl1095+20' else 655360
            first, second = self.read(name, design=design)['runs']
            self.assertEqual(first['advanceSP'], width)
            self.assertEqual(second['xSP'] - first['xSP'], width)
        for name in (b'ecss1000+20', b'ecrm0000+20', b'ptmr8t+20', b'ecrm1000-501'):
            with self.assertRaises(DVIError):
                self.read(name)

    def test_inclusive_limits_and_half_sp_tie(self):
        # 491521 / 2 is exactly 245760.5sp, rounded up after TFM scaling.
        self.assertEqual(self.read(b'cmr10-500')['runs'][0]['advanceSP'], 245761)
        self.assertEqual(self.read(b'cmr10+1000')['runs'][0]['advanceSP'], 983042)

    def test_no_guessing_separate_or_unverified_metrics(self):
        for name in (b'cmr10+1001', b'cmr10-501', b'cmr10+05', b'cmr10+0', b'custom+10'):
            with self.assertRaises(DVIError):
                self.read(name)
        with self.assertRaisesRegex(DVIError, 'nonzero checksum'):
            self.read(b'cmr10+20', 0x4bf16079)
        for ext in ('tfm', 'vf'):
            def duplicate(stem, kind):
                return TFM_DIR / 'cmr10.tfm' if (stem, kind) == ('cmr10-20', ext) else resolve(stem, kind)
            with self.assertRaisesRegex(DVIError, 'ambiguous autoexpanded'):
                self.read(b'cmr10-20', lookup=duplicate)
        def virtual(stem, kind):
            return TFM_DIR / 'cmr10.tfm' if (stem, kind) == ('cmr10', 'vf') else resolve(stem, kind)

        with self.assertRaisesRegex(DVIError, 'autoexpanded virtual font'):
            self.read(b'cmr10+20', lookup=virtual)
        # The ordinary import profile still admits only its bundled faces.
        data = synthetic(bytes([171, 65]), prefont=font_record(name=b'cmr10+20'))
        with self.assertRaisesRegex(DVIError, 'unsupported font'):
            Importer(data, TFM_DIR, PAPER, (0, 0)).run()


if __name__ == '__main__':
    unittest.main()
