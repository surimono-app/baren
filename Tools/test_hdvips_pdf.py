"""Read the raw name tree, without pypdf's Unicode destination lookup."""
import importlib.util
from pathlib import Path
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[1]
spec = importlib.util.spec_from_file_location('baren_hdvips_pdf', ROOT / 'Sources/BarenCLI/Resources/webkit_pdf.py')
bridge = importlib.util.module_from_spec(spec)
spec.loader.exec_module(bridge)


class HDvipsBridgeTests(unittest.TestCase):
    def test_driver_and_ordinary_destinations_share_a_sorted_binary_tree(self):
        from pypdf import PdfReader, PdfWriter
        from pypdf.generic import NullObject
        with tempfile.TemporaryDirectory() as folder:
            raw = Path(folder) / 'original.pdf'
            target = Path(folder) / 'final.pdf'
            writer = PdfWriter()
            for _ in range(2):
                writer.add_blank_page(width=220, height=140)
            with raw.open('wb') as stream:
                writer.write(stream)
            frame = dict(width=280, height=160, links=[], mediaHeightBP=120, mediaWidthBP=210)
            report = dict(pages=[
                dict(frame, namedDestinations=['B'], anchors=[dict(id='B', x=4, y=4)], hdvipsDocInfo='default',
                     driverDestinations=[dict(nameHex='ff0028', xBP=136.802094, yBP=-5.75)]),
                dict(frame, anchors=[dict(id='baren-hdvips-1', x=17, y=14)],
                     driverDestinations=[dict(nameHex='c3a9', xBP=0, yBP=12.3),
                                         dict(nameHex='', xBP=-4.125, yBP=716.894531)])])
            bridge.finalize_logical_pdf(raw, target, report)
            self.assertEqual(report['pdf_named_destinations'], 4)
            result = PdfReader(target)
            self.assertEqual(report['pdf_hdvips_document_info'], 'default')
            self.assertEqual(result.metadata.creator, 'LaTeX with hyperref')
            for key in ['/Title', '/Subject', '/Author', '/Keywords']:
                self.assertEqual(result.metadata[key], '')
            tree = result.trailer['/Root']['/Names']['/Dests']['/Names']
            names = [bytes(item) if isinstance(item, bytes) else item.original_bytes for item in tree[::2]]
            self.assertEqual(names, [b'', b'B', bytes.fromhex('c3a9'), bytes.fromhex('ff0028')])
            for index, (page, x, y) in enumerate([(1, -4.125, 716.894531), (0, 3, 117),
                                                  (1, 0, 12.3), (0, 136.802094, -5.75)]):
                view = tree[2 * index + 1].get_object()
                self.assertEqual(view[0].idnum, result.pages[page].indirect_reference.idnum)
                self.assertEqual(view[1], '/XYZ')
                self.assertEqual(tuple(map(float, view[2:4])), (x, y))
                self.assertIsInstance(view[4], NullObject)

    def test_ordinary_anchor_uses_dvi_bytes_in_a_mixed_tree(self):
        from pypdf import PdfWriter
        from pypdf.generic import TextStringObject
        writer = PdfWriter()
        writer.add_blank_page(width=210, height=140)
        writer.add_named_destination(TextStringObject('é'), 0)
        def merge(key):
            return bridge.install_driver_destinations(writer, [
                dict(driverDestinations=[dict(nameHex=key, xBP=0, yBP=1)])])
        with self.assertRaisesRegex(ValueError, 'Conflicting PDF destination names'):
            merge('c3a9')
        self.assertEqual(merge('e9'), 1)
        self.assertEqual([bytes(key) for key in writer.get_named_dest_root()[::2]],
                         [bytes.fromhex('c3a9'), bytes.fromhex('e9')])

    def test_reject_invalid_or_conflicting_data_before_serialization(self):
        from pypdf import PdfWriter
        from pypdf.generic import TextStringObject
        writer = PdfWriter()
        writer.add_blank_page(width=210, height=140)
        writer.add_named_destination(TextStringObject('B'), 0)
        good = dict(nameHex='ff', xBP=12, yBP=13)
        for rows in ([good, good], None, [{'nameHex': ''}], [dict(good, nameHex='42')],
                     [dict(good, nameHex='Ff')], [dict(good, nameHex='f')], [dict(good, nameHex='00' * 1025)],
                     [dict(good, xBP=True)], [dict(good, yBP=float('inf'))], [dict(good, xBP=float('nan'))]):
            with self.subTest(rows=rows), self.assertRaises(ValueError):
                bridge.install_driver_destinations(writer, [{'driverDestinations': rows}])


if __name__ == '__main__':
    unittest.main()
