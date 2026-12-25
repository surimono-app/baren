"""Check direct PDF named GoTo actions independently of the CSS layout grid."""
import importlib.util
import json
from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[1]
spec = importlib.util.spec_from_file_location('baren_pdftex_links', ROOT / 'Sources/BarenCLI/Resources/webkit_pdf.py')
bridge = importlib.util.module_from_spec(spec)
spec.loader.exec_module(bridge)


class PDFTeXLinkTests(unittest.TestCase):
    def setUp(self):
        from pypdf import PdfWriter
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.raw = Path(folder.name) / 'raw.pdf'
        self.output = Path(folder.name) / 'output.pdf'
        writer = PdfWriter()
        for _ in range(2):
            writer.add_blank_page(width=600, height=844)
        writer.write(self.raw)
        # Measured integer edges from pdfTeX's single-line link with a 1pt
        # margin. DOM rectangles here are deliberately unusable for printing.
        self.data = dict(target='part*:test', leftSP=10163035, rightSP=10621788, topSP=8351691,
                         bottomSP=8930591, appearance=dict(borderWidthBP=0, color=[1, 0, 0], highlight='I', flags=4))
        self.record = dict(href='#part*%3Atest', pdfLink=self.data, rect=[0, 0, 0, 0])
        page = dict(width=790, height=1110, mediaHeightBP=55380990 / 65536 * 72 / 72.27, mediaHeightSP=55380990)
        self.report = dict(pages=[
            dict(page, anchors=[], links=[self.record]),
            dict(page, anchors=[dict(id='part*:test', x=0, y=0, pdfSP=[8799519, 9651487])],
                 links=[], namedDestinations=['part*:test']),
        ])

    def write(self):
        from pypdf import PdfReader
        bridge.finalize_logical_pdf(self.raw, self.output, self.report)
        return PdfReader(self.output)

    def test_bookmarks_use_actions_and_visible_counts_without_annotations(self):
        first = self.report['pages'][0]
        first['links'] = []
        first['pdfOutlines'] = [dict(title=title, target='part*:test', count=count)
                                for title, count in [('A', 2), ('B', -1), ('深い', 0), ('C', 0), ('D', 0)]]
        first['pdfOutlines'][0]['titleUTF16BE'] = True
        doc = self.write()
        root = doc.trailer['/Root']['/Outlines']
        self.assertEqual(root['/First']['/Title'].original_bytes, b'\xfe\xff\x00A')
        self.assertEqual(root['/First']['/First']['/Title'].original_bytes, b'B')
        self.assertEqual((root['/Count'], root['/First']['/Count'], root['/First']['/First']['/Count']), (4, 2, -1))
        leaf = root['/First']['/First']['/First']
        self.assertEqual(leaf['/Title'], '深い')
        self.assertNotIn('/Count', leaf)
        self.assertEqual(leaf['/A'], {'/S': '/GoTo', '/D': 'part*:test'})
        self.assertNotIn('/Dest', leaf)
        self.assertEqual(self.report['pdf_pdftex_outlines'], 5)

    def test_missing_bookmark_target_keeps_the_item_without_an_action(self):
        first = self.report['pages'][0]
        first['links'] = []
        lost = dict(title='A', target='lost', count=1, unresolved=True)
        leaf = dict(title='B', target='part*:test', count=0)
        first['pdfOutlines'] = [lost, leaf]
        doc = self.write()
        root = doc.trailer['/Root']['/Outlines']
        self.assertEqual((root['/First']['/Title'], root['/First']['/Count'], root['/Count']), ('A', 1, 2))
        self.assertFalse({'/A', '/Dest'} & set(root['/First']))
        self.assertEqual(root['/First']['/First']['/A'], {'/S': '/GoTo', '/D': 'part*:test'})
        self.assertNotIn('lost', doc.named_destinations)
        for change in [dict(unresolved=False), dict(unresolved=1), dict(target='part*:test'), dict(target='a b')]:
            first['pdfOutlines'] = [dict(lost, **change), leaf]
            with self.subTest(change=change), self.assertRaisesRegex(ValueError, 'Invalid PDF outline'):
                self.write()

    def test_finalized_closed_branch_has_only_one_visible_child_in_parent(self):
        first = self.report['pages'][0]
        # The engine finalized the declared [1, -3, 0, 0] at end of input.
        first['pdfOutlines'] = [dict(title=title, target='part*:test', count=count)
                                for title, count in [('A', 1), ('B', -2), ('C', 0), ('D', 0)]]
        root = self.write().trailer['/Root']['/Outlines']
        parent = root['/First']
        branch = parent['/First']
        self.assertEqual((root['/Count'], parent['/Count'], branch['/Count']), (2, 1, -2))
        self.assertEqual((branch['/First']['/Title'], branch['/Last']['/Title']), ('C', 'D'))
        self.assertEqual(root['/Last']['/Title'], 'A')

    def test_utf16_size_includes_the_byte_order_mark_and_surrogate_pairs(self):
        first = self.report['pages'][0]
        item = dict(target='part*:test', title='A' * 509 + '😀', titleUTF16BE=True, count=0)
        first['pdfOutlines'] = [item]
        title = self.write().trailer['/Root']['/Outlines']['/First']['/Title']
        self.assertEqual(title.original_bytes, b'\xfe\xff' + item['title'].encode('utf-16-be'))
        item['title'] += 'A'
        with self.assertRaisesRegex(ValueError, 'Invalid PDF outline'):
            self.write()

    def test_invalid_bookmarks_cannot_disappear(self):
        first, second = self.report['pages']
        item = dict(target='part*:test', title='T', count=0)
        for bad in [[], [dict(item, count=1)], [dict(item, target='missing')], [dict(item, title='\x00')],
                    [dict(item, titleUTF16BE=False)], [dict(item, titleUTF16BE=1)],
                    [dict(item, titleUTF16BE=True, title='a' * 512)], [dict(item, titleUTF16BE=None)],
                    [dict(item, action='/Launch')], [dict(item, count=True)], [dict(item, count=-1)] * 65 + [item]]:
            first['pdfOutlines'] = bad
            with self.subTest(bad=bad), self.assertRaisesRegex(ValueError, 'Invalid PDF outline'):
                self.write()
        first.pop('pdfOutlines')
        second['pdfOutlines'] = [item]
        with self.assertRaisesRegex(ValueError, 'Invalid PDF outline'):
            self.write()

    def test_page_labels_reach_the_catalog(self):
        first, second = self.report['pages']
        first['links'] = []
        labels = [dict(index=0, style='blank', start=1), dict(index=1, style='D', start=4, prefixHex='feff0041002d')]
        first['pdfPageLabels'] = labels
        doc = self.write()
        nums = doc.trailer['/Root']['/PageLabels']['/Nums']
        self.assertEqual([nums[0], nums[2]], [0, 1])
        self.assertEqual((nums[1]['/P'], set(nums[1])), ('', {'/P'}))
        self.assertEqual((nums[3]['/P'].original_bytes, nums[3]['/S'], nums[3]['/St']),
                         (b'\xfe\xff\x00A\x00-', '/D', 4))
        self.assertEqual(doc.page_labels, ['', 'A-4'])
        self.assertEqual(self.report['pdf_pdftex_label_ranges'], 2)

    def test_invalid_page_labels_cannot_disappear(self):
        first, second = self.report['pages']
        first['links'] = []
        self.assertNotIn('/PageLabels', self.write().trailer['/Root'])
        row = dict(index=0, style='D', start=1)
        for bad in [None, [], [row, dict(row, index=2)]]:
            first['pdfPageLabels'] = bad
            with self.subTest(bad=bad), self.assertRaisesRegex(ValueError, 'Invalid PDF page labels'):
                self.write()
        first['pdfPageLabels'] = [row]
        for page in (first, second):
            for key, value in [('hdvipsNavigation', dict(outlines=[])), ('hdvipsDocInfo', '{}'),
                               ('driverDestinations', [dict(nameHex='61', xBP=1, yBP=1)])]:
                page[key] = value
                with self.subTest(key=key), self.assertRaisesRegex(ValueError, 'Invalid PDF page labels'):
                    bridge.install_pdftex_page_labels(None, self.report['pages'], {})
                del page[key]
            page['links'].append(dict(href='https://example.org/', hdvipsLink=dict(nameHex='')))
            with self.assertRaisesRegex(ValueError, 'Invalid PDF page labels'):
                bridge.install_pdftex_page_labels(None, self.report['pages'], {})
            page['links'].pop()
        second['pdfPageLabels'] = first.pop('pdfPageLabels')
        with self.assertRaisesRegex(ValueError, 'Invalid PDF page labels'):
            self.write()

    def test_page_label_rows_follow_the_shared_table(self):
        from pypdf import PdfWriter
        table = json.loads((ROOT / 'Tests/Fixtures/pdf-page-labels/cases.json').read_text())
        for rows in table['accept']:
            self.assertEqual(bridge.write_page_labels(PdfWriter(), rows, table['pages'], 'labels'), len(rows))
        # Swift ignores an unknown field. This writer reads pages of its own version.
        for rows in [None, *table['unknownFields'], *table['rejectDecoding'], *table['rejectExport']]:
            with self.subTest(rows=str(rows)[:200]), self.assertRaisesRegex(ValueError, 'labels'):
                bridge.write_page_labels(PdfWriter(), rows, table['pages'], 'labels')

    def test_page_label_limits_accept_their_last_value(self):
        from pypdf import PdfWriter
        def ranges(count, **extra):
            return [dict(index=i, style='blank', start=1, **extra) for i in range(count)]
        self.assertEqual(bridge.write_page_labels(PdfWriter(), ranges(4096), 5000, 'labels'), 4096)
        self.assertEqual(bridge.write_page_labels(PdfWriter(), ranges(1024, prefixHex='41' * 1024), 5000, 'labels'), 1024)
        for bad in [ranges(4097), ranges(1025, prefixHex='41' * 1024)]:
            with self.assertRaisesRegex(ValueError, 'labels'):
                bridge.write_page_labels(PdfWriter(), bad, 5000, 'labels')

    def test_page_destination_survives_without_links(self):
        page, other = self.report['pages']
        page['links'] = []
        other['anchors'][0]['id'] = 'page.2'
        other['namedDestinations'] = ['page.2']
        doc = self.write()
        target = doc.named_destinations['page.2']
        self.assertEqual(doc.get_destination_page_number(target), 1)
        self.assertEqual([target.left, target.top], [133.768, 695.17])
        self.assertFalse(any(p.get('/Annots') for p in doc.pages))

    def test_cross_page_target_uses_tex_coordinates_and_physical_sheet(self):
        self.check_cross_page_target()

    def check_cross_page_target(self):
        doc = self.write()
        self.assertEqual(self.report['pdf_link_annotations'], 1)
        self.assertEqual(self.report['pdf_pdftex_links'], 1)
        link = doc.pages[0]['/Annots'][0].get_object()
        self.assertNotIn('/Dest', link)
        self.assertEqual(link['/A'], {'/S': '/GoTo', '/D': 'part*:test'})
        self.assertEqual(link['/Rect'], [154.496, 706.129, 161.47, 714.929])
        self.assertEqual(link['/H'], '/I')
        self.assertEqual(link['/F'], 4)
        self.assertEqual(link['/C'], [1, 0, 0])
        self.assertEqual(link['/Border'], [0, 0, 0])
        target = doc.named_destinations['part*:test']
        self.assertEqual(doc.get_destination_page_number(target), 1)
        self.assertEqual([target.left, target.top], [133.768, 695.17])

    @unittest.skipUnless(shutil.which('node'), 'node is required to run the page measurement callback')
    def test_static_html_measurement_keeps_named_target_without_page_json(self):
        # Static HTML only has the sheet, <a> and <g> attributes. Execute the
        # real WebKit callback and feed its JSON into the normal PDF writer.
        program = r"""
const {body, data} = JSON.parse(require('node:fs').readFileSync(0, 'utf8'));
const measure = new Function('document', 'requestAnimationFrame', 'inspectSelection', body);
global.SVGGraphicsElement = class {};
const box = () => ({left:0, top:0, width:790, height:1110, right:790, bottom:1110});
const node = attrs => ({id:attrs.id, getBoundingClientRect:box, hasAttribute:k => k in attrs,
                       getAttribute:k => attrs[k] ?? null});
const a = node({...(data.uri || data.unresolved ? {'aria-disabled':'true'} : {href:'#part*%3Atest'}),
                'data-baren-pdf-link':JSON.stringify(data)});
const dest = node({id:data.target, 'data-baren-pdf-anchor-sp':'8799519 9651487'});
const pages = [{'a':[a]}, {'[id]':data.uri || data.unresolved ? [] : [dest]}].map(children => ({
    ...node({'data-baren-sheet-sp':'39000000 52099153 39000000 55380990'}),
    querySelectorAll:q => children[q] ?? []
}));
const doc = {fonts:[], images:[], documentElement:{dataset:{}},
    querySelectorAll:q => q === '[data-baren-page]' ? pages : [],
    getElementById:id => id === dest.id && !data.unresolved ? dest : null, head:{append() {}}, createElement:() => ({})};
measure(doc, done => done(), false).then(report => console.log(report));
"""
        result = subprocess.run(['node', '-e', program], text=True, capture_output=True, timeout=15, check=True,
                                input=json.dumps(dict(body=bridge.MEASURE_PAGES, data=self.data)))
        self.report = json.loads(result.stdout)
        # --inspect prints these pages. A page without labels has no field.
        self.assertTrue(all('pdfPageLabels' not in page for page in self.report['pages']))
        labels = [dict(index=0, style='r', start=1)]
        labeled = program.replace("'data-baren-sheet-sp':", "'data-baren-pdf-page-labels':data.labels, 'data-baren-sheet-sp':", 1)
        marked = subprocess.run(['node', '-e', labeled], text=True, capture_output=True, timeout=15, check=True,
                                input=json.dumps(dict(body=bridge.MEASURE_PAGES, data=dict(self.data, labels=json.dumps(labels)))))
        self.assertEqual(json.loads(marked.stdout)['pages'][0]['pdfPageLabels'], labels)
        self.check_cross_page_target()

        # pdfLaTeX, article 10 pt, empty style, hsize 275 pt, no indent.
        # "ABC " followed by the hyperref user action around "Read".
        # Run the same measurement callback on an <a> without any href.
        data = dict(target='', uri='editor@example.org', leftSP=10447024, rightSP=11912484,
                    topSP=8409944, bottomSP=8865055, appearance=dict(borderWidthBP=1, highlight='N', color=[1, 0, 0]))
        result = subprocess.run(['node', '-e', program], text=True, capture_output=True, timeout=15, check=True,
                                input=json.dumps(dict(body=bridge.MEASURE_PAGES, data=data)))
        self.report = json.loads(result.stdout)
        link = self.write().pages[0]['/Annots'][0].get_object()
        self.assertEqual(link['/A'], {'/Type': '/Action', '/S': '/URI', '/URI': 'editor@example.org'})
        self.assertEqual(link['/Rect'], [158.813, 707.125, 181.091, 714.044])

        data = dict(self.data, target='lost', unresolved=True)
        result = subprocess.run(['node', '-e', program], text=True, capture_output=True, timeout=15, check=True,
                                input=json.dumps(dict(body=bridge.MEASURE_PAGES, data=data)))
        self.report = json.loads(result.stdout)
        link = self.write().pages[0]['/Annots'][0].get_object()
        self.assertFalse({'/A', '/Dest'} & set(link))

    def test_missing_target_keeps_the_appearance_without_an_action(self):
        # A name without a destination could start to work after a merge
        # with another file. Keep only the rectangle and its attributes.
        self.data.update(target='lost', unresolved=True)
        self.record['href'] = ''
        doc = self.write()
        link = doc.pages[0]['/Annots'][0].get_object()
        self.assertEqual(link['/Subtype'], '/Link')
        self.assertFalse({'/A', '/Dest'} & set(link))
        self.assertEqual(link['/Rect'], [154.496, 706.129, 161.47, 714.929])
        self.assertEqual((link['/H'], link['/F'], link['/C'], link['/Border']), ('/I', 4, [1, 0, 0], [0, 0, 0]))
        self.assertEqual(set(doc.named_destinations), {'part*:test'})
        for changes, href in [(dict(unresolved=False), ''), (dict(unresolved=1), ''), ({}, '#lost'),
                              (dict(target='part*:test'), ''), (dict(target='a b'), ''),
                              (dict(uri='https://example.org'), ''),
                              (dict(target='', uri='https://example.org'), 'https://example.org')]:
            self.record.update(href=href, pdfLink=dict(self.data, **changes))
            with self.subTest(changes=changes), self.assertRaisesRegex(ValueError, 'Invalid PDF link'):
                self.write()

    def test_missing_text_link_has_no_annotation(self):
        # The renderer leaves such text in an <a> without any href.
        links = self.report['pages'][0]['links']
        links.append(dict(href='', rect=[10, 10, 40, 20]))
        self.assertEqual(len(self.write().pages[0]['/Annots']), 1)
        links[-1]['href'] = '#part*%3Atest'
        self.assertEqual(len(self.write().pages[0]['/Annots']), 2)

    def test_absent_attributes_stay_absent(self):
        self.data['appearance'] = {}
        link = self.write().pages[0]['/Annots'][0].get_object()
        self.assertFalse({'/F', '/H', '/Border', '/C', '/Dest'} & set(link))

    def test_line_number_without_margin_preserves_an_empty_annotation(self):
        self.data.update(zeroAreaContinuation=True, rightSP=self.data['leftSP'], bottomSP=self.data['topSP'])
        link = self.write().pages[0]['/Annots'][0].get_object()
        left, bottom, right, top = link['/Rect']
        self.assertEqual(left, right)
        self.assertEqual(bottom, top)
        for change in [dict(zeroAreaContinuation=1), dict(leftSP=self.data['rightSP'] + 1)]:
            self.record['pdfLink'] = dict(self.data, **change)
            with self.assertRaisesRegex(ValueError, 'Invalid PDF link'):
                self.write()

    def test_direct_uri_keeps_the_literal_pdf_action(self):
        for uri, href in [('https://example.org/a(b)', 'https://example.org/a(b)'),
                          ('mailto:editor@example.org', 'mailto:editor@example.org'),
                          ('editor@example.org', '')]:
            self.record.update(href=href, pdfLink=dict(self.data, target='', uri=uri))
            link = self.write().pages[0]['/Annots'][0].get_object()
            self.assertEqual(link['/A'], {'/Type': '/Action', '/S': '/URI', '/URI': uri})
            self.assertEqual(link['/Rect'], [154.496, 706.129, 161.47, 714.929])
            self.assertEqual(link['/C'], [1, 0, 0])
            self.assertEqual(link['/F'], 4)
            self.assertNotIn('/Dest', link)

    def test_uri_and_html_must_describe_the_same_action(self):
        for uri, href in [('https://example.org', ''), ('file:///a', 'file:///a'), (None, ''),
                          ('editor@example.org', 'mailto:editor@example.org'),
                          ('editor@example.org', 'editor@example.org'), ('https://a', 'https://b')]:
            self.record.update(href=href, pdfLink=dict(self.data, target='', uri=uri))
            with self.assertRaisesRegex(ValueError, 'Invalid PDF link'):
                self.write()

    def test_only_the_supported_goto_shape_is_accepted(self):
        for changes in [dict(uri='x'), dict(zeroAreaContinuation=True), dict(topSP=True), dict(leftSP=10163035.25), dict(rightSP=10163035),
                        dict(bottomSP=8351691), dict(topSP=2**40 + 1), dict(target='missing'), dict(target='pages'),
                        dict(appearance=[]), dict(appearance={'/A': {}}), dict(appearance=dict(flags=True)),
                        dict(appearance=dict(flags=8)), dict(appearance=dict(borderWidthBP=True)),
                        dict(appearance=dict(borderWidthBP=2)), dict(appearance=dict(highlight='X')),
                        dict(appearance=dict(color=[0, 1])), dict(appearance=dict(color=[0, None, 1])),
                        dict(appearance=dict(color=[True, 0, 0])), dict(appearance=dict(color=[float('nan'), 1, 1]))]:
            self.record['pdfLink'] = dict(self.data, **changes)
            with self.subTest(changes=changes), self.assertRaisesRegex(ValueError, 'Invalid PDF link'):
                self.write()
        self.record['pdfLink'] = self.data
        for changes in [dict(href='https://example.org/'), dict(href='#other'), dict(hdvipsLink={})]:
            self.report['pages'][0]['links'] = [dict(self.record, **changes)]
            with self.subTest(changes=changes), self.assertRaisesRegex(ValueError, 'Invalid PDF link'):
                self.write()
        self.report['pages'][0]['links'] = [self.record]
        self.report['pages'][1]['anchors'][0].pop('pdfSP')
        with self.assertRaisesRegex(ValueError, 'Invalid PDF link'):
            self.write()
