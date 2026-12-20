import json
import os
import subprocess
from pathlib import Path
import sys
import tempfile
import unittest

sys.path.insert(0, str(Path(__file__).resolve().parent))
from verify_jlreq import REFERENCE, ROOT, checked_file, observation


class HorizontalJLReqTests(unittest.TestCase):
    def test_all_existing_document_heading_and_column_sources_are_locked(self):
        lock = json.loads(REFERENCE.read_bytes())
        paths = [ROOT / 'Tests/Fixtures/uptex-documents/jlreq.tex']
        for group in ('jlreq-headings', 'two-column/jlreq'):
            paths += list((ROOT / 'Tests/Fixtures' / group).glob('*.tex'))
        self.assertEqual(len(lock['fixtures']), 10)
        self.assertCountEqual(paths, [ROOT / row['source'] for row in lock['fixtures'].values()])
        for row in lock['fixtures'].values():
            checked_file(ROOT / row['source'], row['sha256'])
        for kernel in lock['kernels'].values():
            for cls in lock['classes'].values():
                names = set(kernel['files']) | set(cls['files'])
                for row in lock['fixtures'].values():
                    self.assertTrue(set(lock['commonInputs'] + row.get('extra', [])) <= names)

    @unittest.skipUnless(os.environ.get('BAREN_TEST_JLREQ_ROOT'), 'pinned horizontal class files not configured')
    def test_external_uptex_native_wasm_and_reader(self):
        lock = json.loads(REFERENCE.read_bytes())
        classes = ['2024-10-04']
        if os.environ.get('BAREN_TEST_JLREQ_ALL_CLASSES') == '1':
            classes = sorted(lock['classes'])
        for kernel in lock['kernels']:
            for cls in classes:
                with self.subTest(kernel=kernel, cls=cls):
                    directory = Path(os.environ['BAREN_TEST_JLREQ_ROOT']) / kernel / cls
                    subprocess.run([sys.executable, ROOT / 'Tools/verify_jlreq.py',
                                    '--resources', directory, '--kernel', kernel, '--class-date', cls,
                                    '--native', os.environ['BAREN_TEST_JLREQ_NATIVE'],
                                    '--wasm', os.environ['BAREN_TEST_JLREQ_WASM'], '--reader'], check=True)

    def test_modified_resource_fails_before_compilation(self):
        with tempfile.TemporaryDirectory() as directory:
            resource = Path(directory) / 'example.cls'
            resource.write_bytes(b'edited')
            with self.assertRaisesRegex(ValueError, 'SHA-256 mismatch'):
                checked_file(resource, '0' * 64)

    def test_single_sp_move_duplicate_trace_and_missing_reference_are_observable(self):
        run = dict(texFont='cmr10', texSlot=65, sizeSP=655360, xSP=10, ySP=20, advanceSP=42)
        page = dict(runs=[run], rules=[])
        aux = {'main.aux': '\\newlabel{sec}{{1}{1}}\n'}
        messages = ['BAREN-columnA=1']
        result = dict(document=dict(pages=[page], messages=messages), auxiliary=dict(files=aux))
        initial = observation(result)
        for field in ('xSP', 'ySP', 'advanceSP', 'sizeSP', 'texSlot'):
            run[field] += 1
            self.assertNotEqual(observation(result)['glyphs'], initial['glyphs'])
            run[field] -= 1
        aux.clear()
        self.assertNotEqual(observation(result)['auxiliary'], initial['auxiliary'])
        messages.append('BAREN-columnA=1')
        with self.assertRaisesRegex(ValueError, 'unexpected trace'):
            observation(result)


if __name__ == '__main__':
    unittest.main()
