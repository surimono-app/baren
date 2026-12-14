"""Check the narrow destination protocol used by the minipage DVI oracle."""
import unittest

from dvi_import import DVIError
from test_dvi_import import PAPER, synthetic
from verify_native_custom_output import DestinationDVI


class ReexportDestinationTests(unittest.TestCase):
    record = b'ps: [ /Dest <6b6579> /View [/XYZ 17.11756 64.79868 null] /DEST pdfmark'
    marker = [1, 'key', '17.11756', '64.79868']

    def read(self, records, markers):
        commands = b''.join(bytes([239, len(record)]) + record for record in records)
        data = synthetic(commands, prefont=b'', postfont=b'')
        return DestinationDVI(data, PAPER, None, destinations=markers).run()

    def test_only_the_expected_marker_is_accepted(self):
        self.assertEqual(self.read([self.record], [self.marker]), self.read([], []))
        for records, markers in [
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
