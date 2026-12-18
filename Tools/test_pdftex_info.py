"""Direct PDF information survives the WebKit sheet conversion."""
import importlib.util
from pathlib import Path
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[1]
spec = importlib.util.spec_from_file_location('baren_pdftex_info', ROOT / 'Sources/BarenCLI/Resources/webkit_pdf.py')
bridge = importlib.util.module_from_spec(spec)
spec.loader.exec_module(bridge)


class PDFTeXInformationTests(unittest.TestCase):
    def test_supported_text_fields_roundtrip(self):
        from pypdf import PdfReader, PdfWriter
        with tempfile.TemporaryDirectory() as folder:
            raw, output = Path(folder) / 'input.pdf', Path(folder) / 'output.pdf'
            writer = PdfWriter()
            for _ in range(2):
                writer.add_blank_page(width=200, height=400)
            writer.write(raw)
            fields = dict(Author='A', Title='印刷 📄', Subject='Ink (A)', Keywords='', Creator='B',
                          Producer='Example', TemplateVersion='2027.1')
            page = dict(width=200, height=400, anchors=[], links=[])
            report = dict(pages=[dict(page, pdfInfo=fields), page])
            bridge.finalize_logical_pdf(raw, output, report)
            metadata = PdfReader(output).metadata
            self.assertEqual(fields, {key: metadata['/' + key] for key in fields})
            for pages in [[page, dict(page, pdfInfo=fields)],
                          [dict(page, pdfInfo=fields, hdvipsDocInfo='default'), page]]:
                with self.assertRaisesRegex(ValueError, 'Conflicting PDF'):
                    bridge.finalize_logical_pdf(raw, output, dict(pages=pages))

    def test_invalid_fields_are_rejected(self):
        for fields in [{}, [], {'Unexpected': 'text'}, {'Creator': 2}, {'Author': '\n'}, {'Title': '\ud800'},
                       {'Title': 'x'*1025}, {'Keywords': '字'*512}, {'Title': '📄'*256}, {'Producer': None}]:
            with self.subTest(fields=fields), self.assertRaisesRegex(ValueError, 'Invalid PDF'):
                bridge.pdftex_information(fields)
