"""Regression checks for the separate color-transport and physical-PDF gates."""
import unittest

from verify_pgf_rgb_components import geometry_comparison, native_paint, svg_colors
from verify_pgf_text_box import compare_pdf, SP_PER_BP


class PGFRGBComparisonTests(unittest.TestCase):
    def test_implicit_paint_order_matches_the_renderer_on_a_following_page(self):
        page = {'runs': [{'texSlot': 65, 'xSP': 1, 'ySP': 2, 'sizeSP': 3}],
                'rules': [{'xSP': 4, 'ySP': 5, 'widthSP': 6, 'heightSP': 7}]}
        result = native_paint({'pages': [page]})
        self.assertEqual([row['kind'] for row in result[0]], ['rule', 'run'])
        self.assertTrue(all(row['rgb'] == [0, 0, 0] for row in result[0]))

    def test_missing_vector_paint_order_is_not_reconstructed(self):
        with self.assertRaisesRegex(ValueError, 'explicit paint order'):
            native_paint({'pages': [{'runs': [], 'rules': [], 'paths': [{}]}]})

    def test_geometry_observation_does_not_turn_color_mismatch_into_a_pdf_pass(self):
        actual = [[{'kind': 'run', 'slot': 65, 'positionSP': [100, 200],
                    'sizeSP': 300, 'rgb': [0.5, 0.5, 0.5]}]]
        original = [[{'kind': 'run', 'slot': 65, 'positionBP': [100/SP_PER_BP, 200/SP_PER_BP],
                      'sizeBP': 300/SP_PER_BP, 'rgb': [128/255, 128/255, 128/255]}]]
        self.assertEqual(geometry_comparison(actual, original), (True, 0))
        self.assertEqual(compare_pdf(actual, original, 0.02), (False, None))
        self.assertEqual(actual[0][0]['rgb'], [0.5, 0.5, 0.5])
        actual[0][0]['positionSP'][0] += 10_000
        self.assertFalse(geometry_comparison(actual, original)[0])
        original[0][0]['slot'] = 66
        self.assertEqual(geometry_comparison(actual, original), (False, None))

    def test_svg_observation_keeps_fractional_components_and_legacy_ink(self):
        html = ('<svg xmlns="http://www.w3.org/2000/svg">'
                '<path stroke="rgb(25%,50%,75%)"/>'
                '<rect fill="#ff0000"/>'
                '<text fill="rgb(50%,50%,50%)"><tspan data-tex-slot="65">A</tspan></text>'
                '</svg>')
        self.assertEqual(svg_colors(html), [[('path', [0.25, 0.5, 0.75]),
                                            ('rule', [1, 0, 0]), ('run', [0.5, 0.5, 0.5])]])


if __name__ == '__main__':
    unittest.main()
