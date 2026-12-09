import copy
from pathlib import Path
import sys
import unittest

sys.path.insert(0, str(Path(__file__).resolve().parent))
from compare_tex_document import compare, marks, painted_colors


def document():
    return {'pages': [{
        'widthSP': 1000, 'heightSP': 2000,
        'runs': [{'texFont': 'cmr10', 'texSlot': 65, 'sizeSP': 655360,
                  'xSP': 50, 'ySP': 100, 'advanceSP': 30}],
        'rules': [
            {'xSP': 50, 'ySP': 100, 'widthSP': 0, 'heightSP': 0,
             'dviEmptySpecial': 'empty'},
            {'xSP': 80, 'ySP': 120, 'widthSP': 20, 'heightSP': 5}],
        'paintOrder': [{'kind': 'rule', 'index': 0}, {'kind': 'run', 'index': 0},
                       {'kind': 'rule', 'index': 1}],
    }]}


class EmptyDVISpecialComparisonTests(unittest.TestCase):
    def test_identical_nonpainting_node_is_counted_separately(self):
        result = compare(document(), document())
        self.assertEqual(result['status'], 'exact')
        self.assertEqual(result['referenceRules'], 1)
        self.assertEqual(result['barenRules'], 1)
        self.assertEqual(result['referenceEmptySpecials'], 1)
        self.assertEqual(result['barenEmptySpecials'], 1)
        self.assertEqual(result['emptySpecialDifferences'], 0)
        self.assertEqual(marks(document()['pages'][0])[2], ['e', 'g', 'r'])
        self.assertEqual(painted_colors(document()['pages'][0], 'rule'), [0])

    def test_coordinate_difference_is_not_hidden_by_zero_dimensions(self):
        actual = document()
        actual['pages'][0]['rules'][0]['ySP'] += 1
        result = compare(document(), actual)
        self.assertEqual(result['status'], 'different')
        self.assertEqual(result['emptySpecialDifferences'], 1)
        self.assertEqual(result['positionDifferences'], 0)
        self.assertEqual(result['ruleDifferences'], 0)

    def test_missing_node_and_changed_order_are_detected(self):
        actual = document()
        actual['pages'][0]['rules'].pop(0)
        actual['pages'][0]['paintOrder'] = [{'kind': 'run', 'index': 0},
                                          {'kind': 'rule', 'index': 0}]
        missing = compare(document(), actual)
        self.assertEqual(missing['status'], 'different')
        self.assertEqual(missing['emptySpecialDifferences'], 1)
        actual = document()
        actual['pages'][0]['paintOrder'][:2] = reversed(actual['pages'][0]['paintOrder'][:2])
        reordered = compare(document(), actual)
        self.assertEqual(reordered['status'], 'different')
        self.assertEqual(reordered['emptySpecialDifferences'], 0)
        self.assertEqual(reordered['paintOrderDifferences'], 1)

    def test_ordinary_zero_rule_is_not_reclassified_as_special(self):
        actual = document()
        del actual['pages'][0]['rules'][0]['dviEmptySpecial']
        result = compare(document(), actual)
        self.assertEqual(result['status'], 'different')
        self.assertEqual(result['barenEmptySpecials'], 0)
        self.assertEqual(result['barenRules'], 2)

    def test_invalid_carriers_and_incomplete_order_are_rejected(self):
        for changes in ({'widthSP': 1}, {'heightSP': -1}, {'xSP': 0.5},
                        {'dviEmptySpecial': 'unknown'}, {'dviEmptySpecial': None}):
            with self.subTest(changes=changes):
                actual = document()
                actual['pages'][0]['rules'][0].update(changes)
                with self.assertRaises(ValueError):
                    compare(document(), actual)
        for order in ([{'kind': 'run', 'index': 0}, {'kind': 'rule', 'index': 1}],
                      document()['pages'][0]['paintOrder'] + [{'kind': 'rule', 'index': 0}]):
            actual = document()
            actual['pages'][0]['paintOrder'] = copy.deepcopy(order)
            with self.assertRaises(ValueError):
                compare(document(), actual)


if __name__ == '__main__':
    unittest.main()
