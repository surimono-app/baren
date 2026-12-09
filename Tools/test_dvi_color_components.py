#!/usr/bin/env python3
"""Keep malformed paint data from passing the finite color verifier.

These are verifier controls, not compiler or original-engine expectations.
Run with: python3 Tools/test_dvi_color_components.py
"""
import copy
import unittest

from verify_dvi_color_components import named_paint_group_checks, validated_native_paint


def finite_document():
    return {'pages': [{'widthSP': 100, 'heightSP': 100, 'runs': [], 'rules': [],
        'paths': [{'style': 'stroke', 'widthSP': 1, 'clips': [],
            'segments': [{'kind': 'move', 'pointsSP': [0, 0]},
                         {'kind': 'line', 'pointsSP': [1, 1]}],
            'rgbComponents': [0.25, 0.5, 0.75], 'rgb': 0x4080bf}],
        'paintOrder': [{'kind': 'path', 'index': 0}]}]}


class DVIColorVerifierTests(unittest.TestCase):
    def test_finite_control_preserves_all_coordinates_and_components(self):
        document = finite_document()
        before = copy.deepcopy(document)
        self.assertEqual(validated_native_paint(document), [[{
            'kind': 'path', 'rgb': [0.25, 0.5, 0.75],
            'pointsSP': [0, 0, 1, 1], 'widthSP': 1}]])
        self.assertEqual(document, before)

    def test_malformed_output_is_rejected_before_coordinate_comparison(self):
        # Missing/extra coordinates would otherwise be paired with zip by the
        # shared physical comparison. A repeated index or an omitted path can
        # likewise hide a paint record unless the complete order is checked.
        mutations = {
            'omitted-paint': lambda page: page.update(paintOrder=[]),
            'duplicate-paint': lambda page: page['paintOrder'].append({'kind': 'path', 'index': 0}),
            'negative-index': lambda page: page['paintOrder'][0].update(index=-1),
            'short-coordinate': lambda page: page['paths'][0]['segments'][0].update(pointsSP=[0]),
            'extra-coordinate': lambda page: page['paths'][0]['segments'][0].update(pointsSP=[0, 0, 99]),
            'nan-coordinate': lambda page: page['paths'][0]['segments'][0].update(pointsSP=[0, float('nan')]),
            'nan-rgb': lambda page: page['paths'][0].update(rgbComponents=[0, float('nan'), 1]),
            'incomplete-rgb': lambda page: page['paths'][0].update(rgbComponents=[0, 1]),
            'outside-rgb': lambda page: page['paths'][0].update(rgbComponents=[0, 1, 2]),
            'fractional-sp': lambda page: page['paths'][0].update(widthSP=0.5),
            'invalid-packed': lambda page: page['paths'][0].update(rgb=-1),
        }
        for name, mutate in mutations.items():
            with self.subTest(mutation=name):
                document = finite_document()
                mutate(document['pages'][0])
                with self.assertRaises(ValueError):
                    validated_native_paint(document)

    def test_page_style_groups_detect_color_and_position_changes_independently(self):
        groups = [[{'name': 'body', 'paintIndices': [0]}, {'name': 'folio', 'paintIndices': [1]}]]
        original = [{'runs': [{'texSlot': 65, 'xSP': 100, 'ySP': 200},
                              {'texSlot': 49, 'xSP': 300, 'ySP': 400}], 'rules': [],
                     'paintOrder': [{'kind': 'run', 'index': 0}, {'kind': 'run', 'index': 1}]}]
        colors = [[[1, 0, 0], [0.25, 0.5, 0.75]]]
        painted = [[{'rgb': color} for color in colors[0]]]
        checks = named_paint_group_checks(groups, original, original, painted, colors)
        self.assertTrue(all(row['nominalComponentsEqual'] and row['originalDVILayoutEqual'] for row in checks))

        wrong_ink = copy.deepcopy(painted)
        wrong_ink[0][1]['rgb'] = [0.25, 128 / 255, 0.75]
        checks = named_paint_group_checks(groups, original, original, wrong_ink, colors)
        self.assertTrue(checks[0]['nominalComponentsEqual'])
        self.assertFalse(checks[1]['nominalComponentsEqual'])
        self.assertTrue(all(row['originalDVILayoutEqual'] for row in checks))

        moved = copy.deepcopy(original)
        moved[0]['runs'][0]['xSP'] += 1
        checks = named_paint_group_checks(groups, moved, original, painted, colors)
        self.assertFalse(checks[0]['originalDVILayoutEqual'])
        self.assertTrue(checks[1]['originalDVILayoutEqual'])
        self.assertTrue(all(row['nominalComponentsEqual'] for row in checks))
        with self.assertRaises(ValueError):
            named_paint_group_checks([[groups[0][0]]], original, original, painted, colors)


if __name__ == '__main__':
    unittest.main()
