"""Check the narrow destination protocol used by the minipage DVI oracle."""
import unittest

from deferred_destinations import pdf_point
from dvi_import import DVIError
from test_dvi_import import PAPER, synthetic
from verify_native_custom_output import DestinationDVI


class ReexportDestinationTests(unittest.TestCase):
    record = b'ps: [ /Dest <6b6579> /View [/XYZ 17.11756 64.79868 null] /DEST pdfmark'
    marker = [1, 'key', '17.11756', '64.79868']
    dynamic = ('ps: gsave currentpoint translate Resolution 72 div VResolution 72 div scale DVImag dup scale'
               f' [ /Dest <6b6579> /View [/XYZ 17.11756 72 sub {pdf_point(PAPER[1])} '
               '64.79868 sub 72 sub transform matrix defaultmatrix itransform null] /DEST pdfmark grestore'
               ).encode('ascii')

    def read(self, records, markers):
        commands = b''.join(bytes([242]) + len(record).to_bytes(4, 'big') + record for record in records)
        data = synthetic(commands, prefont=b'', postfont=b'')
        return DestinationDVI(data, PAPER, None, destinations=markers).run()

    def test_only_the_expected_marker_is_accepted(self):
        self.assertEqual(self.read([self.record], [self.marker]), self.read([], []))
        self.assertEqual(self.read([self.dynamic], [self.marker]), self.read([], []))
        for records, markers in [
            ([self.dynamic.replace(b'DVImag', b'1')], [self.marker]),
            ([self.dynamic.replace(b'transform matrix', b'exch matrix')], [self.marker]),
            ([self.dynamic.replace(pdf_point(PAPER[1]).encode(), b'180.00000')], [self.marker]),
            ([self.dynamic, self.record], [self.marker]),
            ([], [self.marker]),
            ([self.record], []),
            ([self.record] * 2, [self.marker]),
            ([self.record], [[2, *self.marker[1:]]]),
            ([self.record.replace(b'6b6579', b'6b657a')], [self.marker]),
            ([self.record.replace(b'11756', b'11757')], [self.marker]),
            ([self.record.replace(b'79868', b'79867')], [self.marker]),
            ([self.record + b' '], [self.marker]),
            ([b'ps: unknown'], []),
        ]:
            with self.subTest(records=records, markers=markers), self.assertRaises(DVIError):
                self.read(records, markers)

    def test_transformed_destination_must_start_at_dvi_origin(self):
        # right1 1 changes the logical pen position, so the very same
        # operands would no longer refer to the probed physical position.
        command = bytes([143, 1, 242]) + len(self.dynamic).to_bytes(4, 'big') + self.dynamic
        data = synthetic(command, prefont=b'', postfont=b'')
        with self.assertRaises(DVIError):
            DestinationDVI(data, PAPER, None, destinations=[self.marker]).run()
