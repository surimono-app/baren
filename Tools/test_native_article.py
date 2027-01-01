"""Exercise the Experimental native article command with the bundled CMU Serif."""

import ctypes.util
import json
import os
from pathlib import Path
import subprocess
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[1]
FONT = ROOT / 'Sources/BarenCore/Resources/cmunrm.otf'
EXAMPLE = ROOT / 'Examples/native-article/river.tex'
CLI = os.environ.get('BAREN_NATIVE_CLI')
requires_shaping = unittest.skipUnless(
    ctypes.util.find_library('harfbuzz') and
    (ctypes.util.find_library('icuuc') or ctypes.util.find_library('icucore')),
    'The native article command needs HarfBuzz and ICU')


@unittest.skipUnless(CLI, 'Set BAREN_NATIVE_CLI to a built baren executable')
class NativeArticleCommandTests(unittest.TestCase):
    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.directory = Path(folder.name).resolve()
        self.source = self.directory / 'reading notes.tex'
        self.source.write_bytes(EXAMPLE.read_bytes())
        self.output = self.directory / 'notes.xdv'
        self.binding = ('--font', 'cmunrm.otf', str(FONT))

    def baren(self, *arguments):
        return subprocess.run([str(Path(CLI).resolve()), *map(str, arguments)],
                              capture_output=True, cwd=self.directory, timeout=60)

    def build(self, *arguments):
        return self.baren('shape-article', self.source.name, *arguments, '-o', self.output.name)

    def rejected(self, result):
        self.assertEqual(result.returncode, 1, result)
        self.assertTrue(result.stderr, result)
        self.assertFalse(result.stdout, result)
        self.assertFalse(self.output.exists())

    def test_bindings_are_unique_and_explicit(self):
        self.rejected(self.build('--font', 'Another face', FONT))
        self.rejected(self.build(*self.binding, *self.binding))
        self.rejected(self.build('--font', 'cmunrm.otf', self.directory))
        self.rejected(self.build(*self.binding, '--other'))

    def test_excess_bindings_report_the_limit(self):
        bindings = [item for i in range(33) for item in ('--font', f'Family {i}', FONT)]
        result = self.build(*bindings)
        self.rejected(result)
        self.assertIn(b'32 font bindings', result.stderr)

    def test_no_output_over_an_input_or_font(self):
        local = self.directory / 'font.otf'
        local.write_bytes(FONT.read_bytes())
        for path in [local, self.source]:
            with self.subTest(path=path):
                self.rejected(self.baren('shape-article', self.source, '--font',
                                         'cmunrm.otf', local.name, '-o', path.name))
        self.assertEqual(local.read_bytes(), FONT.read_bytes())
        self.assertEqual(self.source.read_bytes(), EXAMPLE.read_bytes())

    def test_output_does_not_replace_an_alias_of_an_input(self):
        font = self.directory / 'font.otf'
        font.write_bytes(FONT.read_bytes())
        for path in [font, self.source]:
            for link in [os.link, os.symlink]:
                with self.subTest(path=path, kind=link.__name__):
                    alias = self.directory / (path.name + '.' + link.__name__)
                    link(path, alias)
                    result = self.baren('shape-article', self.source, '--font',
                                        'cmunrm.otf', font.name, '-o', alias.name)
                    self.rejected(result)
                    self.assertIn(b'output different', result.stderr)
                    self.assertTrue(alias.samefile(path))
        self.assertEqual(font.read_bytes(), FONT.read_bytes())
        self.assertEqual(self.source.read_bytes(), EXAMPLE.read_bytes())

    def test_source_limit_and_unsupported_material(self):
        self.source.write_bytes(EXAMPLE.read_bytes().ljust(262145, b' '))
        self.rejected(self.build(*self.binding))
        for command in (r'\input{unlisted.tex}', r'\special{unsupported}', r'\section{One}'):
            with self.subTest(command=command):
                source = EXAMPLE.read_text(encoding='utf-8').replace('At six', command)
                self.source.write_text(source, encoding='utf-8')
                self.rejected(self.build(*self.binding))

    @requires_shaping
    def test_example_page_records(self):
        result = self.build(*self.binding)
        self.assertEqual(result.returncode, 0, result)
        self.assertEqual(json.loads(result.stdout), dict(pages=2, paragraphs=6, lines=9,
                                                         runs=81, glyphs=288, messages=['Notes complete']))
        result = self.baren('inspect-xdv', self.output)
        self.assertEqual(result.returncode, 0, result)
        document = json.loads(result.stdout)
        self.assertEqual(document['version'], 7)
        self.assertEqual({f['name'] for f in document['fonts']}, {str(FONT.resolve())})
        self.assertEqual([page['counters'][0] for page in document['pages']], [1, 2])
        # XeLaTeX, the bundled cmunrm.otf, and unmodified river.tex.
        # The three script changes exercise the positioning and text records.
        expected = {'νερό': (1246495, 6533284, 5925110),
                    'Волна': (1846805, 16058941, 8546550),
                    'café': (1664287, 6083051, 4373873)}
        seen = {}
        for page in document['pages']:
            for run in page['runs']:
                text = run['actualText']
                if text in expected:
                    self.assertNotIn(text, seen)
                    seen[text] = (run['widthSP'], run['xSP'], run['ySP'])
        self.assertEqual(seen, expected)

    @requires_shaping
    def test_missing_glyph_leaves_old_output_intact(self):
        self.output.write_bytes(b'previous result')
        source = EXAMPLE.read_text(encoding='utf-8').replace('At six', '🧭')
        self.source.write_text(source, encoding='utf-8')
        result = self.build(*self.binding)
        self.assertEqual(result.returncode, 1, result)
        self.assertIn(b'missing glyph', result.stderr)
        self.assertFalse(result.stdout)
        self.assertEqual(self.output.read_bytes(), b'previous result')


if __name__ == '__main__':
    unittest.main()
