"""Keep historical TeX observations separate from current Baren stop reasons."""
import json
import unittest

from verify_expl_quarks import enforce_boundary_diagnostic_parity
from verify_packed_vertical_adjustments import FIXTURES, boundary_reasons


class PackedAdjustmentBoundaryTests(unittest.TestCase):
    def test_only_outer_paragraph_has_a_new_reason(self):
        frozen = (FIXTURES / 'expected.json').read_bytes()
        expected = json.loads(frozen)
        current = boundary_reasons(expected)
        historical = {name: item['diagnostic'] for name, item in json.loads(frozen)['cases'].items()
                      if 'diagnostic' in item}
        self.assertEqual(expected, json.loads(frozen))
        self.assertEqual(current.keys(), historical.keys())
        self.assertEqual([k for k in current if current[k] != historical[k]], ['outer-paragraph.tex'])
        self.assertEqual(current['outer-paragraph.tex'],
                         'Non-penalty material in an outer paragraph vertical adjustment is unsupported')

    def test_matching_stop_reason_does_not_hide_call_stack_drift(self):
        name = 'outer-paragraph.tex'
        reason = boundary_reasons(json.loads((FIXTURES / 'expected.json').read_bytes()))[name]
        location = f'{name}:6:2: {reason}\n  while reading source.tex:'
        for line, passes in [('7:3', True), ('8:3', False)]:
            row = dict(case=name, allChecksPass=True,
                       nativeDiagnostic='baren: ' + location + '7:3',
                       wasmDiagnostic='baren-wasm: ' + location + line)
            report = dict(cases=[], boundaries=[row], wasmSHA256='pair', allChecksPass=True)
            enforce_boundary_diagnostic_parity(report)
            self.assertEqual(report['allChecksPass'], passes)
            self.assertEqual(row['allChecksPass'], passes)
