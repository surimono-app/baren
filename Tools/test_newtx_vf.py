import struct
from types import SimpleNamespace
import unittest

from newtx_vf import glyph_packet, virtual_slots


class NewTXVirtualFontTests(unittest.TestCase):
    @staticmethod
    def font():
        header = b"\xf7\xca\0" + struct.pack(">II", 1, 10 << 20)
        physical = b"\xf3\x04" + struct.pack(">III", 0, 1 << 20, 10 << 20) + b"\0\x01A"
        packet = b"\x05\x41\x08\0\0" + bytes([148, 253, 147, 128, 191])
        return header + physical + packet + b"\xf8\xf8"

    def testReadsSingleGlyphWithSignedOffsetAndRepeatedMovement(self):
        metrics = SimpleNamespace(checksum=1, designsize=10, chars={65: {"width": .5}})
        self.assertEqual(virtual_slots(self.font(), metrics), {65: ("A", 191, -6)})

    def testFirstFontOrderSelectionAndPostCharacterMovements(self):
        fonts = {4: "B", 1: "A"}
        self.assertEqual(glyph_packet(b"A", fonts), ("B", 65, 0))
        data = bytes([172, 153, 5, 152, 143, 254, 65, 148, 255])
        self.assertEqual(glyph_packet(data, fonts), ("A", 65, 8))

    def testRejectsOtherPacketSemantics(self):
        for data in [b"", b"A\x84", b"AB", bytes([171, 65]), bytes([129, 1, 0]), bytes([150, 1])]:
            with self.subTest(data=data), self.assertRaises(ValueError):
                glyph_packet(data, {1: "A"})

    def testRejectsDisagreementWithMetricsAndIncompleteData(self):
        data = self.font()
        metrics = SimpleNamespace(checksum=1, designsize=10, chars={65: {"width": .5}})
        for n in range(len(data) - 1):
            with self.subTest(length=n), self.assertRaises(ValueError):
                virtual_slots(data[:n], metrics)
        for damaged in [data + b"x", data[:6] + b"\2" + data[7:], data[:-8] + b"\1" + data[-7:]]:
            with self.assertRaises(ValueError):
                virtual_slots(damaged, metrics)
        metrics.chars[66] = {"width": .5}
        with self.assertRaises(ValueError):
            virtual_slots(data, metrics)


if __name__ == "__main__":
    unittest.main()
