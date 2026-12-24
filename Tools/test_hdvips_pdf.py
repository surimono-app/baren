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
    def test_unresolved_link_retains_name_without_fabricated_destination(self):
        from pypdf import PdfReader, PdfWriter
        with tempfile.TemporaryDirectory() as folder:
            raw = Path(folder) / 'original.pdf'
            target = Path(folder) / 'final.pdf'
            writer = PdfWriter()
            writer.add_blank_page(width=210, height=120)
            with raw.open('wb') as stream:
                writer.write(stream)
            payload = dict(nameHex='616263', unresolved=True, highlight='I', borderWidth=0,
                           rectBP=[10, 30, 14, 40], color=[1, 0, 0])
            record = dict(href='', rect=[0, 0, 1, 1], hdvipsLink=payload)
            report = dict(pages=[dict(width=280, height=160, links=[record], anchors=[])])
            bridge.finalize_logical_pdf(raw, target, report)
            pdf = PdfReader(target)
            link = pdf.pages[0]['/Annots'][0].get_object()
            self.assertEqual(link['/Dest'].original_bytes, b'abc')
            self.assertEqual(link['/Rect'], payload['rectBP'])
            self.assertNotIn('/A', link)
            self.assertEqual(pdf.named_destinations, {})
            record['href'] = '#baren-hdvips-1'
            with self.assertRaisesRegex(ValueError, 'Invalid hdvips link target'):
                bridge.finalize_logical_pdf(raw, target, report)
            for extra in [dict(unresolved=1), dict(nameHex='00'), dict(nameHex='0x00'),
                          dict(nameHex='ff' * 1025), dict(nameHex=''), dict(uri='https://example.org/')]:
                with self.assertRaisesRegex(ValueError, 'Invalid hdvips link'):
                    bridge.install_driver_link(writer, 0, dict(payload, **extra), {})
            with self.assertRaisesRegex(ValueError, 'Invalid hdvips link'):
                bridge.install_driver_link(writer, 0, payload, {'616263': 0})
    def test_literal_uri_actions_keep_the_physical_hit_box(self):
        from pypdf import PdfReader, PdfWriter
        with tempfile.TemporaryDirectory() as folder:
            raw = Path(folder) / 'original.pdf'
            target = Path(folder) / 'final.pdf'
            writer = PdfWriter()
            writer.add_blank_page(width=210, height=120)
            with raw.open('wb') as stream:
                writer.write(stream)
            for uri in ['https://example.org/a%20b?x=two&b=3#c', 'http://localhost:8080/a_~',
                        'mailto:name.test+two@example.org', 'HTTPS://EXAMPLE.ORG', 'http://example.org/%C3%A9']:
                payload = dict(nameHex='', uri=uri, highlight='I', borderWidth=1, rectBP=[70.375, 3, 90, 17], color=[0, 1, 1])
                record = dict(href=uri, rect=[0, 0, 1, 1], hdvipsLink=payload)
                report = dict(pages=[dict(width=280, height=160, links=[record], anchors=[])])
                bridge.finalize_logical_pdf(raw, target, report)
                self.assertEqual(report['pdf_hdvips_links'], 1)
                reader = PdfReader(target)
                link = reader.pages[0]['/Annots'][0].get_object()
                self.assertNotIn('/Dest', link)
                self.assertEqual(link['/A']['/S'], '/URI')
                self.assertEqual(link['/A']['/URI'], uri)
                self.assertEqual(link['/Rect'], payload['rectBP'])
                self.assertEqual(link['/C'], [0, 1, 1])
                self.assertEqual(link['/Border'], [0, 0, 1])
                record['href'] = 'https://other.example/'
                with self.assertRaisesRegex(ValueError, 'Invalid hdvips link target'):
                    bridge.finalize_logical_pdf(raw, target, report)
        for uri in ['', 'javascript:alert(1)', 'file:///a', 'https://u@host', 'https:///missing', 'http://:80',
                    'http://0x7f.1', 'https://2130706433/', 'https://1.2.3.4/', 'https://a.0xff/',
                    'https://a:0', 'http://a:65536', 'mailto:missing', 'mailto:a@b?cc=c', 'mailto:a..b@c',
                    'http://a/#a b', 'https://a/%0d', 'https://a/%7F', 'https://a/%5C', 'https://a/%', 'https://a/%+1',
                    'https://a/é', 'https://a/' + 'b'*1025, None, 1, {}]:
            with self.subTest(uri=uri), self.assertRaisesRegex(ValueError, 'Invalid hdvips link'):
                bridge.install_driver_link(writer, 0, dict(payload, uri=uri), {})
        with self.assertRaisesRegex(ValueError, 'Invalid hdvips link'):
            bridge.install_driver_link(writer, 0, dict(payload, nameHex='61'), {'61': 0})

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
            for page, value in [(0, 'custom'), (1, 'default')]:
                broken = dict(pages=[dict(row) for row in report['pages']])
                broken['pages'][page]['hdvipsDocInfo'] = value
                with self.assertRaisesRegex(ValueError, 'Invalid hdvips document information'):
                    bridge.finalize_logical_pdf(raw, target, broken)
            stamp = "D:20250101000000Z00'00'"
            bridge.finalize_logical_pdf(raw, target, report, pdf_date=stamp)
            self.assertEqual(report['pdf_named_destinations'], 4)
            result = PdfReader(target)
            self.assertEqual(report['pdf_hdvips_document_info'], 'default')
            self.assertEqual(result.metadata.creator, 'LaTeX with hyperref')
            self.assertEqual(result.metadata['/CreationDate'], stamp)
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

    def test_link_rectangles_stay_in_driver_units_when_the_dom_has_different_bounds(self):
        from pypdf import PdfReader, PdfWriter
        with tempfile.TemporaryDirectory() as folder:
            raw, target = Path(folder) / 'raw.pdf', Path(folder) / 'links.pdf'
            writer = PdfWriter()
            for _ in range(2):
                sheet = writer.add_blank_page(width=210, height=120)
                sheet.mediabox.lower_left = (12, 5)
                sheet.mediabox.upper_right = (222, 125)
            with raw.open('wb') as stream:
                writer.write(stream)
            payload = dict(nameHex='61', highlight='I', borderWidth=1, rectBP=[70.375, 3, 90, 17], color=[1, 0, 0])
            record = dict(href='#baren-hdvips-1', rect=[0, 0, 1, 1], hdvipsLink=payload)
            pages = [dict(width=280, height=160, links=[record], anchors=[]),
                     dict(width=280, height=160, links=[], anchors=[dict(id='baren-hdvips-1', x=8, y=17)],
                          driverDestinations=[dict(nameHex='61', xBP=40, yBP=75)])]
            report = dict(pages=pages)
            bridge.finalize_logical_pdf(raw, target, report)
            self.assertEqual(report['pdf_link_annotations'], 1)
            self.assertEqual(report['pdf_hdvips_links'], 1)
            pdf = PdfReader(target)
            link = pdf.pages[0]['/Annots'][0].get_object()
            self.assertNotIn('/A', link)
            self.assertEqual(link['/Dest'], 'a')
            self.assertEqual(link['/H'], '/I')
            self.assertEqual(link['/Rect'], payload['rectBP'])
            self.assertEqual(list(pdf.pages[0].mediabox), [0, 0, 210, 120])
            record['href'] = 'https://example.org/'
            with self.assertRaisesRegex(ValueError, 'Invalid hdvips link target'):
                bridge.finalize_logical_pdf(raw, target, report)
            self.assertEqual(link['/C'], [1, 0, 0])
            self.assertEqual(link['/Border'], [0, 0, 1])
            self.assertEqual(pdf.get_destination_page_number(pdf.named_destinations['a']), 1)
        for fields in [dict(nameHex='62'), dict(highlight='P /URI'), dict(borderWidth=-1), dict(action='bad'),
                       dict(color=[1, -1, 0]), dict(rectBP=[1, 0, 1, 2]), dict(rectBP=[0, 0, 2, float('inf')])]:
            with self.subTest(fields=fields), self.assertRaisesRegex(ValueError, 'Invalid hdvips link'):
                bridge.install_driver_link(writer, 0, dict(payload, **fields), {'61': 1})

    def test_outline_tree_reuses_driver_byte_names_and_label_ranges(self):
        from pypdf import PdfReader, PdfWriter
        with tempfile.TemporaryDirectory() as folder:
            raw, target = Path(folder) / 'raw.pdf', Path(folder) / 'result.pdf'
            source = PdfWriter()
            for _ in range(3):
                source.add_blank_page(width=210, height=120)
            with raw.open('wb') as stream:
                source.write(stream)
            def entry(title, count, key='61'):
                return dict(nameHex=key, count=count, titleHex='feff' + title.encode('utf-16-be').hex())
            outline = [entry('One', 2), entry('あ', -1, '62'), entry('Leaf', 0), entry('Sibling', 0), entry('End', 0)]
            labels = [dict(index=0, style='r', start=1), dict(index=1, style='D', start=10),
                      dict(index=2, style='D', start=1, prefixHex='feff0041')]
            pages = [dict(width=280, height=160, links=[], anchors=[]) for _ in range(3)]
            pages[0].update(hdvipsNavigation=dict(outlines=outline, labels=labels),
                            driverDestinations=[dict(nameHex='61', xBP=4, yBP=55)])
            pages[1].update(driverDestinations=[dict(nameHex='62', xBP=8, yBP=12)])
            report = dict(pages=pages)
            bridge.finalize_logical_pdf(raw, target, report)
            self.assertEqual(report['pdf_hdvips_outlines'], 5)
            self.assertEqual(report['pdf_hdvips_label_ranges'], 3)
            pdf = PdfReader(target)
            catalog = pdf.trailer['/Root']
            root = catalog['/Outlines']
            first = root['/First']
            child = first['/First']
            self.assertEqual(root['/Count'], 4)
            self.assertEqual(first['/Count'], 2)
            self.assertEqual(child['/Count'], -1)
            self.assertEqual(first['/Title'].original_bytes, bytes.fromhex(outline[0]['titleHex']))
            self.assertEqual(child['/Title'], 'あ')
            self.assertEqual(child['/Dest'], 'b')
            self.assertNotIn('/A', child)
            self.assertEqual(child['/Next']['/Title'], 'Sibling')
            self.assertEqual(first['/Next']['/Title'], 'End')
            self.assertEqual(pdf.get_destination_page_number(pdf.named_destinations['b']), 1)
            nums = catalog['/PageLabels']['/Nums']
            self.assertEqual(nums[1]['/S'], '/r')
            self.assertEqual(nums[3]['/St'], 10)
            self.assertNotIn('/P', nums[3])
            self.assertEqual((nums[5]['/P'].original_bytes, nums[5]['/S']), (b'\xfe\xff\x00A', '/D'))

    def test_navigation_rejects_unshipped_and_invalid_records(self):
        from pypdf import PdfWriter
        entry = dict(nameHex='61', titleHex='41', count=0)
        label = dict(index=0, style='D', start=1)
        for obj in [dict(outlines=[]), dict(outlines=[dict(entry, nameHex='62')]),
                    dict(outlines=[dict(entry, titleHex='feffd800')]), dict(outlines=[dict(entry, count=1)]),
                    dict(outlines=[dict(entry, count=True)]), dict(outlines=[dict(entry, action='x')]),
                    dict(outlines=[dict(entry, count=1)] * 65 + [entry]),
                    dict(outlines=[], labels=[dict(label, style='D/Bad')]),
                    dict(outlines=[], labels=[dict(label, start=0)]),
                    dict(outlines=[], labels=[dict(label, index=1)]),
                    dict(outlines=[], labels=[dict(label, prefixHex='')]),
                    dict(outlines=[], labels=[label, label])]:
            with self.subTest(data=obj), self.assertRaisesRegex(ValueError, 'Invalid hdvips navigation'):
                bridge.install_driver_navigation(PdfWriter(), [dict(hdvipsNavigation=obj,
                                                     driverDestinations=[dict(nameHex='61')])], {})

    def test_document_fields_remain_text(self):
        from pypdf import PdfReader, PdfWriter
        with tempfile.TemporaryDirectory() as folder:
            raw, target = (Path(folder) / name for name in ('raw.pdf', 'out.pdf'))
            writer = PdfWriter()
            writer.add_blank_page(width=220, height=140)
            with raw.open('wb') as stream:
                writer.write(stream)
            info = 'hex:feff6e2f//41284229/feffd83dde80'
            report = dict(pages=[dict(width=280, height=160, links=[], mediaHeightBP=120,
                                      mediaWidthBP=210, hdvipsDocInfo=info)])
            bridge.finalize_logical_pdf(raw, target, report)
            result = PdfReader(target)
            self.assertEqual(report['pdf_hdvips_document_info'], 'custom')
            self.assertEqual(result.metadata.creator, 'LaTeX with hyperref')
            self.assertEqual([result.metadata[k] for k in ['/Title', '/Subject', '/Author', '/Keywords']],
                             ['港', '', 'A(B)', '\U0001f680'])
            for creator, expected in [('feff6771', '東'), ('41', 'A'), ('', '')]:
                report['pages'][0]['hdvipsDocInfo'] = 'hex5:' + info[4:] + '/' + creator
                bridge.finalize_logical_pdf(raw, target, report)
                self.assertEqual(PdfReader(target).metadata.creator, expected)
        full = 'hex5:' + ('61' * 1024 + '/') * 4 + '62' * 226
        self.assertEqual(bridge.driver_info_fields(full)[-1], 'b' * 226)
        for malformed in [full + '62', 'hex5:////feffd800', 'hex5:////4c615465582077697468206879706572726566',
                          'hex5:////41/42', 'hex:///', 'hex:feff6e2f//', 'hex:feff///', 'hex:00///', 'hex:ff///',
                          'hex://feffd800/', 'hex:61/6/7/8', 'hex:' + '61' * 1025 + '///',
                          'hex:feff0001///', 'hex:6F///', 'hex:feffd8000062///']:
            with self.assertRaisesRegex(ValueError, 'Invalid hdvips document information'):
                bridge.driver_info_fields(malformed)

    def test_mixed_tree_and_rebuilt_link_share_the_physical_target(self):
        from pypdf import PdfReader, PdfWriter
        with tempfile.TemporaryDirectory() as folder:
            raw, target = (Path(folder) / name for name in ('raw.pdf', 'out.pdf'))
            writer = PdfWriter()
            writer.add_blank_page(width=220, height=140)
            with raw.open('wb') as stream:
                writer.write(stream)
            entry = dict(nameHex='e9', xBP=0, yBP=1)
            frame = dict(width=280, height=160, mediaHeightBP=120, mediaWidthBP=210,
                         namedDestinations=['é'], anchors=[dict(id='é', x=4, y=4)],
                         links=[dict(href='#%C3%A9', rect=[1, 2, 3, 4])], driverDestinations=[entry])
            bridge.finalize_logical_pdf(raw, target, dict(pages=[frame]))
            result = PdfReader(target)
            tree = result.trailer['/Root']['/Names']['/Dests']['/Names']
            keys = [bytes(item) if isinstance(item, bytes) else item.original_bytes for item in tree[::2]]
            self.assertEqual(keys, [bytes.fromhex('c3a9'), bytes.fromhex('e9')])
            link = result.pages[0]['/Annots'][0].get_object()['/Dest']
            self.assertEqual(link[0].idnum, tree[1][0].idnum)
            self.assertEqual(link[1:4], tree[1][1:4])
            self.assertEqual(type(link[4]).__name__, 'NullObject')
            entry['nameHex'] = 'c3a9'
            with self.assertRaisesRegex(ValueError, 'Conflicting PDF destination names'):
                bridge.finalize_logical_pdf(raw, target, dict(pages=[frame]))

    def test_existing_pdf_keys_and_indirect_references_survive_the_merge(self):
        from io import BytesIO
        from pypdf import PdfReader, PdfWriter
        from pypdf.generic import ArrayObject, ByteStringObject, DictionaryObject, NameObject
        def raw(item):
            return bytes(item) if isinstance(item, bytes) else item.original_bytes
        for key in [bytes.fromhex(code) for code in ['e9', 'c3a9', 'feff00e9', 'feff3042']]:
            writer = PdfWriter()
            page = writer.add_blank_page(width=210, height=140)
            tree = writer.get_named_dest_root()
            tree.extend([ByteStringObject(key), ArrayObject([page.indirect_reference, NameObject('/Fit')])])
            page[NameObject('/AA')] = DictionaryObject({NameObject('/O'): DictionaryObject({
                NameObject('/S'): NameObject('/GoTo'), NameObject('/D'): ByteStringObject(key)})})
            buf = BytesIO()
            writer.write(buf)
            copy = PdfWriter(clone_from=PdfReader(buf))
            row = dict(nameHex=key.hex(), xBP=0, yBP=1)
            title = copy.get_named_dest_root()[0]
            if key == bytes.fromhex('feff00e9') and bytes(title.get_encoded_bytes()) != key:
                with self.assertRaisesRegex(ValueError, 'would change a UTF-16'):
                    bridge.install_driver_destinations(copy, [dict(driverDestinations=[row])])
                continue
            with self.assertRaisesRegex(ValueError, 'Conflicting PDF destination names'):
                bridge.install_driver_destinations(copy, [dict(driverDestinations=[row])])
            row['nameHex'] = '01'
            bridge.install_driver_destinations(copy, [dict(driverDestinations=[row])])
            out = BytesIO()
            copy.write(out)
            reloaded = PdfReader(out)
            values = reloaded.trailer['/Root']['/Names']['/Dests']['/Names']
            self.assertEqual([raw(item) for item in values[::2]], [bytes([1]), key])
            self.assertEqual(raw(reloaded.pages[0]['/AA']['/O']['/D']), key)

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
