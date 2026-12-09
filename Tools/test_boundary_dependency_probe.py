import base64
import hashlib
import json
from pathlib import Path
import subprocess
import sys
from tempfile import TemporaryDirectory
import unittest
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parent))
from verify_expl_quarks import boundary_dependency_project


class BoundaryDependencyProbeTests(unittest.TestCase):
    def capture(self, original, *, mutate_source=False):
        with TemporaryDirectory() as temporary:
            root = Path(temporary)
            inputs = root / 'inputs'
            inputs.mkdir()
            source = inputs / 'boundary.tex'
            source.write_bytes(original)
            local_style = b'\\ProvidesPackage{local}\n'
            (inputs / 'local.sty').write_bytes(local_style)
            output = root / 'evidence'
            output.mkdir()
            probes = []

            def project(command, **options):
                probe = Path(command[2])
                probes.append(probe.read_bytes())
                self.assertEqual((probe.parent / 'local.sty').read_bytes(), local_style)
                self.assertEqual(command[-2:], ['--latex-engine', 'latex'])
                self.assertTrue(options['check'])
                packet = {
                    'entry': probe.name,
                    'files': {probe.name: probe.read_bytes().decode('utf-8'),
                              'graphicx.sty': 'loaded package'},
                    'byteFiles': {'metric.tfm': base64.b64encode(b'\x00\xff').decode('ascii')},
                    'origins': {probe.name: probe.name, 'graphicx.sty': 'texmf-dist/graphicx.sty',
                                'metric.tfm': 'texmf-dist/metric.tfm'},
                    'distributionFiles': ['graphicx.sty', 'metric.tfm'],
                    'latexEngine': 'latex',
                }
                if mutate_source:
                    source.write_bytes(b'changed')
                return subprocess.CompletedProcess(command, 0, json.dumps(packet).encode(), b'')

            with patch('verify_expl_quarks.subprocess.run', side_effect=project):
                result = boundary_dependency_project(Path('/compiler'), Path('/texmf'), source,
                    'negative/boundary.tex', output, ['--latex-engine', 'latex'])
            self.assertEqual(source.read_bytes(), original)
            self.assertEqual((output / 'dependency-probe-project.json').exists(), True)
            return result, probes

    def test_dependency_probe_never_replaces_the_actual_boundary_input(self):
        preamble = b'\\documentclass{article}\r\n\\usepackage{graphicx}\r\n\\begin{document}% keep\r'
        original = preamble + b'\n\\rotatebox{90}{\\special{}X}\r\n\\end{document}\r\n'
        (request, record), probes = self.capture(original)
        self.assertEqual(probes, [preamble + b'\nX\n\\end{document}\n'])
        self.assertEqual(request['entry'], 'negative/boundary.tex')
        self.assertEqual(request['files']['negative/boundary.tex'].encode(), original)
        for mapping in ('files', 'byteFiles', 'origins'):
            self.assertNotIn('boundary.tex', request.get(mapping, {}))
        self.assertEqual(request['origins']['negative/boundary.tex'], 'negative/boundary.tex')
        self.assertEqual(request['byteFiles']['metric.tfm'], base64.b64encode(b'\x00\xff').decode('ascii'))
        self.assertEqual(request['distributionFiles'], ['graphicx.sty', 'metric.tfm'])
        self.assertEqual(record['dependencyFiles'], ['graphicx.sty', 'metric.tfm'])
        self.assertEqual(record['originalInputSHA256'], hashlib.sha256(original).hexdigest())
        self.assertEqual(record['restoredInputSHA256'], record['originalInputSHA256'])
        self.assertNotEqual(record['probeInputSHA256'], record['originalInputSHA256'])
        self.assertTrue(record['originalEntryRestored'] and record['originalBytesRestored'])

    def test_physical_non_utf8_and_bom_inputs_are_restored_as_bytes(self):
        for original in (
            b'\\begin{document}\n%\xff\n\\unsupported\n\\end{document}\n',
            b'\xef\xbb\xbf\\documentclass{article}\n\\begin{document}\n\\unsupported\n\\end{document}\n',
        ):
            with self.subTest(original=original):
                (request, record), _ = self.capture(original)
                self.assertNotIn('negative/boundary.tex', request['files'])
                self.assertEqual(base64.b64decode(request['byteFiles']['negative/boundary.tex']), original)
                self.assertTrue(record['originalBytesRestored'])

    def test_ambiguous_or_inline_document_start_is_not_guessed(self):
        for original in (b'\\begin{document}X\\end{document}',
                         b'\\begin{document}\n\\begin{document}\n'):
            with self.subTest(original=original), self.assertRaisesRegex(ValueError, 'one literal begin-document'):
                self.capture(original)

    def test_changed_source_during_capture_is_rejected(self):
        with self.assertRaisesRegex(ValueError, 'not restored byte-for-byte'):
            self.capture(b'\\begin{document}\n\\unsupported\n\\end{document}\n', mutate_source=True)


if __name__ == '__main__':
    unittest.main()
