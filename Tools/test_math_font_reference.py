import hashlib
import json
from pathlib import Path
import struct
import tempfile
import unittest

from dvi_import import DVIError, scale_fix_word, tfm_width_table
from test_dvi_import import TFM_DIR, font_record, synthetic

from verify_math_font_reference import ReferenceError, distinct_entries, measure, verify


class OriginalMathFontReferenceTests(unittest.TestCase):
    def setUp(self):
        self.directory = tempfile.TemporaryDirectory()
        self.addCleanup(self.directory.cleanup)
        self.root = Path(self.directory.name)
        self.path = self.root / 'cmr10.tfm'
        self.raw = (TFM_DIR / 'cmr10.tfm').read_bytes()
        self.path.write_bytes(self.raw)
        self.pins = {'cmr10': ['cmr10.tfm', hashlib.sha256(self.raw).hexdigest()]}
        self.font = font_record(name=b'cmr10')

    def test_direct_dvi_geometry_uses_slots_sizes_and_exact_paint_order(self):
        size = 655360
        # Paint a glyph (put), a rule (put), move right, then paint a glyph
        # (set). All positions and rule order are independent of any outline.
        data = synthetic(bytes([171, 133, 65, 137]) + struct.pack('>ii', 1000, 2000)
                         + bytes([143, 2, 66]), prefont=self.font)
        _, _, widths = tfm_width_table(self.raw)
        expected = [{
            'runs': [['cmr10', 65, size, 0, 0, scale_fix_word(widths[65], size)],
                     ['cmr10', 66, size, 2, 0, scale_fix_word(widths[66], size)]],
            'rules': [{'xSP': 0, 'ySP': -1000, 'widthSP': 2000, 'heightSP': 1000}],
            'paintOrder': [{'kind': 'run', 'index': 0}, {'kind': 'rule', 'index': 0},
                           {'kind': 'run', 'index': 1}],
        }]
        encoded = json.dumps(expected, sort_keys=True, separators=(',', ':')).encode()
        self.assertEqual(measure(data, self.root, self.pins), {
            'virtualGeometrySHA256': hashlib.sha256(encoded).hexdigest(),
            'glyphsPerPage': [2], 'rulesPerPage': [1],
            'sizesAndGlyphCounts': [['cmr10', 655360, 2]], 'observedTFMs': ['cmr10'],
        })

    def test_missing_and_substituted_metrics_are_never_guessed(self):
        data = synthetic(bytes([171, 65]), prefont=self.font)
        with self.assertRaisesRegex(DVIError, 'No pinned original TFM: cmr10'):
            measure(data, self.root, {})
        self.path.write_bytes(self.raw[:-1] + bytes((self.raw[-1] ^ 1,)))
        with self.assertRaisesRegex(ReferenceError, 'Reference file digest differs: cmr10.tfm'):
            measure(data, self.root, self.pins)

    def test_metric_files_must_resolve_inside_the_given_tree(self):
        with tempfile.TemporaryDirectory() as other:
            outside = Path(other) / 'cmr10.tfm'
            outside.write_bytes(self.raw)
            self.path.unlink()
            self.path.symlink_to(outside)
            with self.assertRaisesRegex(ReferenceError, 'not an in-tree file: cmr10.tfm'):
                measure(synthetic(bytes([171, 65]), prefont=self.font), self.root, self.pins)

    def test_original_layout_does_not_execute_or_ignore_unknown_driver_special(self):
        data = b'example driver directive'
        with self.assertRaisesRegex(DVIError, 'unrecognized DVI special'):
            measure(synthetic(bytes([171, 65, 239, len(data)]) + data, prefont=self.font),
                    self.root, self.pins)

    def test_duplicate_manifest_keys_are_rejected_instead_of_rebound(self):
        with self.assertRaisesRegex(ReferenceError, 'Duplicate reference manifest key'):
            json.loads('{"metrics":{"cmr10":1,"cmr10":2}}', object_pairs_hook=distinct_entries)

    def test_metric_identity_is_not_inferred_from_a_different_filename(self):
        with self.assertRaisesRegex(ReferenceError, 'Pinned metric filename differs: cmr10'):
            measure(synthetic(bytes([171, 65]), prefont=self.font), self.root,
                    {'cmr10': ['cmr11.tfm', self.pins['cmr10'][1]]})

    def test_inert_header_leaves_geometry_unchanged_and_empty_special_is_out_of_scope(self):
        commands = bytes([171, 65])
        header = b'header=l3backend-dvips.pro'
        decorated = commands + bytes([239, len(header)]) + header
        plain = measure(synthetic(commands, prefont=self.font), self.root, self.pins)
        self.assertEqual(measure(synthetic(decorated, prefont=self.font), self.root, self.pins), plain)
        with self.assertRaisesRegex(DVIError, 'unrecognized DVI special'):
            measure(synthetic(commands + bytes([239, 0]), prefont=self.font), self.root, self.pins)

    def test_complete_retained_case_checks_pins_and_distinguishes_declared_bindings(self):
        fixture = self.root / 'fixture'
        fixture.mkdir()
        retained = self.root / 'retained' / 'synthetic' / 'reference'
        retained.mkdir(parents=True)
        package = self.root / 'tex' / 'package.sty'
        package.parent.mkdir()
        package_bytes = b'% synthetic dependency only; never loaded or executed\n'
        package.write_bytes(package_bytes)
        source = b'% synthetic source identity only\n'
        fixture_source = fixture / 'synthetic.tex'
        retained_source = retained / 'main.tex'
        fixture_source.write_bytes(source)
        retained_source.write_bytes(source)
        data = synthetic(bytes([171, 65]), prefont=self.font)
        dvi = retained / 'main.dvi'
        dvi.write_bytes(data)
        trace = b'F0=cmr10;cmr7;cmr5\n'
        stdout = retained / 'stdout'
        stdout.write_bytes(trace)
        sha = lambda b: hashlib.sha256(b).hexdigest()
        _, _, widths = tfm_width_table(self.raw)
        advance = scale_fix_word(widths[65], 655360)
        marks = [{'runs': [['cmr10', 65, 655360, 0, 0, advance]], 'rules': [],
                  'paintOrder': [{'kind': 'run', 'index': 0}]}]
        geometry = {'virtualGeometrySHA256': sha(json.dumps(
            marks, sort_keys=True, separators=(',', ':')).encode()),
            'glyphsPerPage': [1], 'rulesPerPage': [0],
            'sizesAndGlyphCounts': [['cmr10', 655360, 1]], 'observedTFMs': ['cmr10']}
        unused = self.root / 'cmmi5.tfm'
        unused_bytes = (TFM_DIR / unused.name).read_bytes()
        unused.write_bytes(unused_bytes)
        self.pins['cmmi5'] = [unused.name, sha(unused_bytes)]
        declared = {'programSHA256': '0' * 64, 'formatSHA256': '1' * 64}
        (fixture / 'reference.json').write_text(json.dumps({
            'format': 'baren-original-math-font-reference-v1', 'declaredReferenceBindings': declared,
            'texmfSources': {'tex/package.sty': sha(package_bytes)}, 'metrics': self.pins,
            'cases': {'synthetic': {'sourceSHA256': sha(source), 'dviSHA256': sha(data),
                                   'semanticTrace': [trace.decode().strip()], 'geometry': geometry}},
        }))
        verified = verify(fixture, self.root / 'retained', self.root)
        self.assertEqual(verified['cases'], {'synthetic': geometry})
        self.assertEqual(verified['declaredReferenceBindings'], declared)
        self.assertIs(verified['referenceBindingsVerified'], False)
        self.assertIs(verified['rendererVerified'], False)
        self.assertNotIn('referenceBindings', verified)
        self.assertNotIn('cmmi5', verified['cases']['synthetic']['observedTFMs'])

        with self.subTest(file='unused pinned metric absent'):
            unused.unlink()
            try:
                with self.assertRaisesRegex(ReferenceError, 'Missing pinned original TFM: cmmi5'):
                    verify(fixture, self.root / 'retained', self.root)
            finally:
                unused.write_bytes(unused_bytes)

        for path, bad, diagnostic in (
                (unused, unused_bytes[:-1] + bytes([unused_bytes[-1] ^ 1]),
                 'Reference file digest differs: cmmi5.tfm'),
                (package, b'% different package\n', 'Reference file digest differs: tex/package.sty'),
                (retained_source, b'% changed retained source\n', 'Reference file digest differs: synthetic/reference/main.tex'),
                (dvi, data[:-1], 'Reference file digest differs: synthetic/reference/main.dvi'),
                (stdout, b'F0=cmr5;cmr7;cmr10\n', 'Original math register/box trace differs: synthetic')):
            with self.subTest(file=path.name):
                original = path.read_bytes()
                try:
                    path.write_bytes(bad)
                    with self.assertRaisesRegex(ReferenceError, diagnostic):
                        verify(fixture, self.root / 'retained', self.root)
                finally:
                    path.write_bytes(original)

if __name__ == '__main__':
    unittest.main()
