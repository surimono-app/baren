import math
import unittest

from psnfss_vpl import GlyphPlacement, RulePlacement, VPLPacketError, compile_packet


class PSNFSSVPLPacketTests(unittest.TestCase):
    def compile(self, operations, advances=None):
        return compile_packet(operations, {0, 1, 2}, lambda font, slot: (advances or {}).get((font, slot), 500.0))

    def test_composite_roman_ligature_preserves_advancing_set_characters(self):
        # Shape of the two-ink zptmcm7t slot 11; use a synthetic advance to
        # distinguish ink origins from the virtual glyph's separate advance.
        result = self.compile([['SELECTFONT', 'D', '1'], ['SETCHAR', 'O', '146'],
                               ['MOVERIGHT', 'R', '-0.025'], ['SETCHAR', 'O', '146']],
                              {(1, 102): 330.0})
        self.assertEqual(result.placements, (GlyphPlacement(1, 102, 0, 0),
                                             GlyphPlacement(1, 102, 305, 0)))
        self.assertIsNone(result.warning)

    def test_stack_restores_position_but_not_active_font(self):
        result = self.compile([['PUSH'], ['MOVERIGHT', 'R', '0.11'], ['MOVEDOWN', 'R', '0.03'],
                               ['SELECTFONT', 'D', '2'], ['SETCHAR', 'O', '57'], ['POP'],
                               ['SETCHAR', 'O', '60']])
        self.assertEqual(result.placements, (GlyphPlacement(2, 47, 110, -30),
                                             GlyphPlacement(2, 48, 0, 0)))

    def test_rule_and_warnings_stay_data_for_no_outline_fallback(self):
        result = self.compile([['MOVEDOWN', 'R', '0.125'],
                               ['SETRULE', 'R', '0.5', 'R', '0.25'],
                               ['SPECIAL', 'Warning:', 'missing', 'glyph', "dotlessj"],
                               ['SETCHAR', 'O', '1']])
        self.assertEqual(result.placements, (RulePlacement(0, -125, 250, 500),
                                             GlyphPlacement(0, 1, 250, -125)))
        self.assertEqual(result.warning, 'Warning: missing glyph dotlessj')

    def test_scaled_advance_from_resolver_then_move_again(self):
        result = self.compile([['SELECTFONT', 'D', '1'], ['SETCHAR', 'O', '4'],
                               ['MOVERIGHT', 'R', '-0.125'], ['SETCHAR', 'O', '5']],
                              {(1, 4): 720})
        self.assertEqual(result.placements, (GlyphPlacement(1, 4, 0, 0),
                                             GlyphPlacement(1, 5, 595, 0)))

    def test_invalid_commands_fail_before_an_outline_can_be_placed(self):
        for operations in ([['POP']], [['PUSH']], [['SETCHAR', 'O', '400']],
                           [['SETCHAR', 'O', '8']], [['SELECTFONT', 'D', '3']],
                           [['SELECTFONT', 'D', '1', 'extra']], [['SETRULE', 'R', '1', 'R']],
                           [['MOVEDOWN', 'R', 'nan']], [['MOVERIGHT', 'R', '1e309']],
                           [['SPECIAL', 'Warning:', 'missing', 'glyph']],
                           [['SPECIAL', 'execute', 'something']], [['PUTCHAR', 'O', '67']]):
            with self.subTest(operations=operations):
                with self.assertRaises(VPLPacketError):
                    self.compile(operations)

    def test_stack_is_bounded(self):
        with self.assertRaises(VPLPacketError):
            self.compile([['PUSH']] * 513 + [['POP']] * 513)

    def test_coordinates_and_rules_reject_finite_overflow(self):
        operations = [[['MOVERIGHT', 'R', '2048']],
                      [['MOVERIGHT', 'R', '2047.999'], ['SETCHAR', 'O', '4']],
                      [['MOVEDOWN', 'R', '-2047.5'], ['SETRULE', 'R', '1', 'R', '1']]]
        for program in operations:
            with self.subTest(program=program), self.assertRaises(VPLPacketError):
                self.compile(program)

    def test_operation_budget_is_bounded(self):
        # Zero moves cannot trip a coordinate limit before the operation cap.
        with self.assertRaisesRegex(VPLPacketError, r'VF operation budget exceeded$'):
            self.compile([['MOVERIGHT', 'R', '0']] * 65536)

    def test_physical_advance_must_be_available_and_finite(self):
        with self.assertRaises(VPLPacketError):
            self.compile([['SETCHAR', 'O', '0']], {(0, 0): math.inf})
        with self.assertRaises(VPLPacketError):
            compile_packet([['SETCHAR', 'O', '0']], {0},
                           lambda _, slot: {1: 100}[slot])


if __name__ == '__main__':
    unittest.main()
