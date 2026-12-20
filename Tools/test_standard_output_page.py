import json
from pathlib import Path
import subprocess
from tempfile import TemporaryDirectory
import unittest
from unittest.mock import patch

from verify_standard_output_page import portable_input


class StandardOutputPassTests(unittest.TestCase):
    @patch('verify_standard_output_page.subprocess.run')
    def test_export_uses_frozen_pass_limit(self, run):
        for passes in (1, 2, 3):
            with self.subTest(passes=passes):
                run.return_value = subprocess.CompletedProcess([], 0, stdout=b'project')
                result = portable_input('baren', Path('example.tex'), 'dist', passes, None, {}, None)
                args = run.call_args.args[0]
                self.assertEqual(args[args.index('--max-passes') + 1], str(passes))
                self.assertEqual(result, b'project')

    @patch('verify_standard_output_page.subprocess.run')
    def test_boundary_uses_its_own_limit(self, run):
        run.return_value = subprocess.CompletedProcess([], 1, stderr=b'baren: unsupported case')
        with TemporaryDirectory() as temporary:
            work = Path(temporary)
            path = work / 'package-load-only' / 'project.json'
            path.parent.mkdir()
            path.write_text(json.dumps({'entry': 'old.tex', 'maxPasses': 1,
                                        'files': {'old.tex': 'old', 'base.sty': 'keep'}}))
            source = work / 'stop.tex'
            source.write_text('stop')
            result = json.loads(portable_input('baren', source, work, 3, work, {}, 'unsupported case'))
            self.assertEqual(result['maxPasses'], 3)
            self.assertEqual(result['files'], {'stop.tex': 'stop', 'base.sty': 'keep'})
            self.assertEqual(json.loads(path.read_text())['maxPasses'], 1)

    @patch('verify_standard_output_page.subprocess.run')
    def test_unexpected_export_failures_are_not_replaced(self, run):
        for code, diagnostic in ((1, None), (1, 'other stop'), (2, 'stop'), (-9, 'stop')):
            with self.subTest(code=code, diagnostic=diagnostic):
                run.return_value = subprocess.CompletedProcess([], code, stderr=b'baren: stop')
                with self.assertRaises(subprocess.CalledProcessError):
                    portable_input('baren', Path('example.tex'), 'dist', 1, None, {}, diagnostic)


if __name__ == '__main__':
    unittest.main()
