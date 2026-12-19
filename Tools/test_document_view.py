"""Exercise DOCVIEW parsing and actual PDF Catalog/OpenAction output separately."""
import importlib.util
import io
import json
import shutil
import subprocess
from pathlib import Path
import tempfile
import unittest

from docview_special import merge_docview, parse_docview

ROOT = Path(__file__).resolve().parents[1]
spec = importlib.util.spec_from_file_location('baren_document_view_bridge', ROOT / 'Sources/BarenCLI/Resources/webkit_pdf.py')
bridge = importlib.util.module_from_spec(spec)
spec.loader.exec_module(bridge)
FIXTURES = ROOT / 'Tests/Fixtures/document-view'


def pdf_view(reader):
    from pypdf.generic import NullObject
    result = {}
    catalog = reader.trailer['/Root']
    if '/PageMode' in catalog:
        result['pageMode'] = str(catalog['/PageMode'])[1:]
    if '/Lang' in catalog:
        result['language'] = str(catalog['/Lang'])
    preferences = catalog.get('/ViewerPreferences')
    if preferences is not None and '/DisplayDocTitle' in preferences.get_object():
        result['displayDocTitle'] = preferences.get_object()['/DisplayDocTitle'].value
    action = catalog.get('/OpenAction')
    if action is not None:
        result['destination'] = {
            'page': next(i + 1 for i, page in enumerate(reader.pages) if page.indirect_reference == action[0]),
            'kind': str(action[1])[1:],
            'parameters': [None if isinstance(v, NullObject) else float(v) for v in action[2:]]}
    return result or None


class DocumentViewParserTests(unittest.TestCase):
    def test_compact_hyperref_fields_and_last_shipped_field_updates(self):
        first = parse_docview(b'ps:SDict begin [/PageMode /UseOutlines/Page 1/View [/Fit] /DOCVIEW pdfmark end')
        second = parse_docview('ps:SDict begin [ /View [/FitV 30] /Page 2 /DOCVIEW pdfmark end')
        self.assertEqual(merge_docview(first, second), {'pageMode': 'UseOutlines', 'destination': {
            'page': 2, 'kind': 'FitV', 'parameters': [30]}})
        mode = parse_docview('ps:SDict begin [ /PageMode /UseNone /DOCVIEW pdfmark end')
        self.assertEqual(merge_docview(first, mode)['destination'], first['destination'])

    def test_finite_nullable_coordinates(self):
        self.assertEqual(parse_docview('ps:SDict begin [/Page 2 /View [/XYZ -.25 null +1.5] /DOCVIEW pdfmark end'),
                         {'destination': {'page': 2, 'kind': 'XYZ', 'parameters': [-.25, None, 1.5]}})

    def test_precision_follows_the_observed_postscript_real(self):
        view = parse_docview('ps:SDict begin [/Page 1 /View [/XYZ .123456 700.123 1.23456] /DOCVIEW pdfmark end')
        self.assertEqual(view['destination']['parameters'], [0.123456, 700.123, 1.23456])
        tiny = '.' + '0' * 30 + '1'
        with self.assertRaisesRegex(ValueError, 'small nonzero'):
            parse_docview('ps:SDict begin [/Page 1 /View [/FitH ' + tiny + '] /DOCVIEW pdfmark end')
        with self.assertRaisesRegex(ValueError, 'decimal precision'):
            parse_docview('ps:SDict begin [/Page 1 /View [/FitH 1.0000000596046447753906250000000001] /DOCVIEW pdfmark end')

    def test_unknown_specials_are_not_broadly_accepted(self):
        self.assertIsNone(parse_docview(b'ps: executeSomething'))
        self.assertIsNone(parse_docview(b'ps:SDict begin [/Title (test) /DOCINFO pdfmark end'))
        for body in ('/Action << /S /JavaScript >>', '/Page 1', '/View [/Fit]',
                     '/Page 0 /View [/Fit]', '/Page 1 /View [/Fit 1]', '/Page 1 /View [/XYZ 1 2]',
                     '/Page 1 /View [/FitH nan]', '/Page 1 /View [/FitH 1e10]',
                     '/Page 1 /View [/FitH 1000001]', '/PageMode /FullScreen',
                     '/PageMode /UseNone /PageMode /UseThumbs', 'x' * 4096):
            with self.subTest(body=body[:60]), self.assertRaises(ValueError):
                parse_docview('ps:SDict begin [ ' + body + ' /DOCVIEW pdfmark end')


class StaticPaperTests(unittest.TestCase):
    @unittest.skipUnless(shutil.which('node'), 'node is required to execute the WebKit callback')
    def test_measurement_uses_page_sp_and_keeps_legacy_css_fallback(self):
        # Execute the actual browser callback. The CSS width and height are
        # deliberately rounded, as in WebKit's quantized layout rectangles.
        program = r"""
const assert = require('node:assert/strict');
const measure = new Function('document', 'requestAnimationFrame', 'inspectSelection',
                             require('node:fs').readFileSync(0, 'utf8'));
async function read(sheet) {
    const page = {getBoundingClientRect:() => ({width:396.84375, height:559.359375}),
        getAttribute:key => key === 'data-baren-sheet-sp' ? sheet : null,
        querySelectorAll:() => []};
    const dom = {fonts:[], images:[], documentElement:{dataset:{}}, getElementById:() => null,
        querySelectorAll:query => query === '[data-baren-page]' ? [page] : [],
        head:{append() {}}, createElement:() => ({})};
    return JSON.parse(await measure(dom, done => done(), false)).pages[0];
}
(async () => {
    const q = await read("27597261 39158276 19579138 27597261");
    const bp = n => n/65536*72/72.27;
    assert.equal(q.logicalWidthBP, bp(27597261));
    assert.equal(q.logicalHeightBP, bp(39158276));
    assert.equal(q.mediaWidthBP, bp(19579138));
    assert.equal(q.mediaHeightBP, bp(27597261));
    assert.equal((await read(null)).mediaWidthBP, 396.84375 * .75);
    const limit = await read("262144000 262144000 262144000 262144000");
    assert.equal(limit.mediaWidthBP, bp(4000 * 65536));
    for (const s of ["","1 2 3","1.5 2 3 4","1 2 0 4","1 2 3 -4","1 2 3 4 5",
                     "1 2 3 262144001","1 2 3 NaN","1e2 3 4 5","1  2 3 4"]) {
        await assert.rejects(read(s), /Invalid Baren sheet dimensions/);
    }
})().catch(error => { console.error(error); process.exitCode = 1; });
"""
        subprocess.run(['node', '-e', program], input=bridge.MEASURE_PAGES, text=True, check=True, timeout=15)


class DocumentViewPDFTests(unittest.TestCase):
    def test_every_supported_frozen_original_view_roundtrips_through_real_pdf(self):
        from pypdf import PdfReader, PdfWriter
        expected = json.loads((FIXTURES / 'expected.json').read_text())
        for name, frozen in expected['cases'].items():
            if not frozen['supported']:
                continue
            with self.subTest(case=name):
                writer = PdfWriter()
                for _ in range(frozen['referencePages']):
                    writer.add_blank_page(width=595, height=842)
                view = frozen['referenceDocumentView']
                if view is not None:
                    bridge.apply_document_view(writer, view)
                stream = io.BytesIO()
                writer.write(stream)
                reader = PdfReader(stream)
                self.assertEqual(pdf_view(reader), view)
                self.assertEqual(len(reader.pages), frozen['referencePages'])
                self.assertTrue(all(tuple(p.mediabox) == (0, 0, 595, 842) for p in reader.pages))

    def test_logical_page_finalization_applies_catalog_without_moving_view_coordinates(self):
        from pypdf import PdfReader, PdfWriter
        with tempfile.TemporaryDirectory() as directory:
            raw, output = Path(directory) / 'raw.pdf', Path(directory) / 'final.pdf'
            writer = PdfWriter()
            for _ in range(2):
                writer.add_blank_page(width=210, height=110)
            with raw.open('wb') as f:
                writer.write(f)
            view = {'pageMode': 'UseOutlines', 'language': 'en-US', 'displayDocTitle': True,
                    'destination': {'page': 2, 'kind': 'XYZ', 'parameters': [-10.25, 20.5, 1.25]}}
            report = {'pages': [{'width': 200 * 4 / 3, 'height': 100 * 4 / 3, 'links': []} for _ in range(2)],
                      'pdf_document_view': view}
            bridge.finalize_logical_pdf(raw, output, report)
            pdf = PdfReader(output)
            self.assertEqual(pdf_view(pdf), view)
            self.assertTrue(all(tuple(page.mediabox) == (0, 0, 200, 100) for page in pdf.pages))
            self.assertEqual(report['pdf_document_view_applied'], view)

    def test_language_and_title_preference_survive_serialization(self):
        from pypdf import PdfReader, PdfWriter
        from pypdf.generic import BooleanObject, DictionaryObject, NameObject
        for language, display in [('en', True), ('ja-JP', False)]:
            writer = PdfWriter()
            writer.add_blank_page(200, 100)
            writer._root_object[NameObject('/ViewerPreferences')] = DictionaryObject({
                NameObject('/HideToolbar'): BooleanObject(True)})
            view = {'language': language, 'displayDocTitle': display, 'pageMode': 'UseOutlines'}
            self.assertEqual(bridge.apply_document_view(writer, view), view)
            out = io.BytesIO()
            writer.write(out)
            root = PdfReader(out).trailer['/Root']
            self.assertEqual(root['/Lang'], language)
            self.assertEqual(root['/PageMode'], '/UseOutlines')
            prefs = root['/ViewerPreferences']
            self.assertIs(prefs['/DisplayDocTitle'].value, display)
            self.assertIs(prefs['/HideToolbar'].value, True)

    def test_static_and_dynamic_metadata_have_identical_plans(self):
        view = {'pageMode': 'UseThumbs', 'language': 'ja', 'displayDocTitle': False,
                'destination': {'page': 1, 'kind': 'FitH', 'parameters': [None]}}
        dynamic = '<script type="application/json" id="baren-document">' + json.dumps({'pages': [{}, {}], 'documentView': view}) + '</script>'
        static = '<script type="application/json" id="baren-document-view">' + json.dumps({'pageCount': 2, 'documentView': view}) + '</script>'
        self.assertEqual(bridge.document_view_plan(dynamic), view)
        self.assertEqual(bridge.document_view_plan(static), view)
        with self.assertRaisesRegex(ValueError, 'Conflicting'):
            bridge.document_view_plan(dynamic + static)
        self.assertIsNone(bridge.document_view_plan('<html/>'))

    def test_malformed_metadata_and_unshipped_destinations_cannot_reach_pdf(self):
        values = [{}, [], {'pageMode': 'FullScreen'}, {'Action': {'S': 'JavaScript'}},
                  {'language': None}, {'language': 'a'}, {'language': 'en_US'}, {'language': 'en)/X('},
                  {'displayDocTitle': 0}, {'displayDocTitle': 'true'}, {'displayDocTitle': None},
                  {'destination': {'page': 3, 'kind': 'Fit', 'parameters': []}},
                  {'destination': {'page': True, 'kind': 'Fit', 'parameters': []}},
                  {'destination': {'page': 1, 'kind': 'FitH', 'parameters': [float('inf')]}},
                  {'destination': {'page': 1, 'kind': 'FitH', 'parameters': [True]}},
                  {'destination': {'page': 1, 'kind': 'FitH', 'parameters': ['1']}}]
        for value in values:
            with self.subTest(value=value), self.assertRaises(ValueError):
                bridge.validate_document_view(value, 2)


if __name__ == '__main__':
    unittest.main()
