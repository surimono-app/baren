"""Verify glyph registrations change PDF text maps without changing painted pages."""
import importlib.util
import hashlib
import io
from contextlib import redirect_stderr
import json
from pathlib import Path
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[1]
spec = importlib.util.spec_from_file_location('baren_webkit_glyph_bridge',
    ROOT / 'Sources/BarenCLI/Resources/webkit_pdf.py')
bridge = importlib.util.module_from_spec(spec)
spec.loader.exec_module(bridge)


def html(registrations, *, font='cmr10', slot=65, text='A', catalog=None, generation=None):
    if catalog is None:
        catalog = json.loads((ROOT / 'Sources/BarenCore/Resources/cm-display.json').read_text())
    document = {'pdfGlyphToUnicodeMappings': registrations,
                'pages': [{'runs': [{'texFont': font, 'texSlot': slot, 'text': text}]}]}
    if generation is not None:
        document['pdfGenerateUnicode'] = generation
    encode = lambda value: json.dumps(value).replace('<', '\\u003c')
    return ('<script type="application/json" id="baren-document">' + encode(document) + '</script>'
            '<script>window.BarenCM=' + encode(catalog) + ';</script>')


def make_pdf(cmap, *, family='BarenForms5v0', subtype='/Type1'):
    from pypdf import PdfWriter
    from pypdf.generic import ArrayObject, DecodedStreamObject, DictionaryObject, NameObject
    writer = PdfWriter()
    writer.add_blank_page(width=200, height=100)
    stream = DecodedStreamObject()
    stream.set_data(cmap)
    descriptor = DictionaryObject({NameObject('/FontName'): NameObject('/ABCDEF+' + family)})
    font = DictionaryObject({NameObject('/Type'): NameObject('/Font'),
                             NameObject('/Subtype'): NameObject(subtype),
                             NameObject('/ToUnicode'): writer._add_object(stream)})
    if subtype == '/Type0':
        child = DictionaryObject({NameObject('/FontDescriptor'): writer._add_object(descriptor)})
        font[NameObject('/DescendantFonts')] = ArrayObject([writer._add_object(child)])
    else:
        font[NameObject('/FontDescriptor')] = writer._add_object(descriptor)
    fonts = DictionaryObject({NameObject('/F1'): writer._add_object(font)})
    resources = DictionaryObject({NameObject('/Font'): writer._add_object(fonts)})
    writer.pages[0][NameObject('/Resources')] = writer._add_object(resources)
    content = DecodedStreamObject()
    content.set_data(b'BT /F1 10 Tf 20 30 Td <01> Tj ET')
    writer.pages[0][NameObject('/Contents')] = writer._add_object(content)
    return writer, font, resources


class GlyphRegistrationPlanTests(unittest.TestCase):
    def test_disabled_generation_is_rejected_even_without_explicit_registrations(self):
        for value in [0, -1, -2147483647]:
            for registrations in [{}, {'A': '03A9'}]:
                with self.subTest(value=value, registrations=registrations), \
                     self.assertRaisesRegex(ValueError, 'does not support disabling ToUnicode'):
                    bridge.glyph_unicode_plan(html(registrations, generation=value))
        self.assertIsNotNone(bridge.glyph_unicode_plan(html({'A': '03A9'}, generation=2)))

    def test_generation_setting_requires_a_raw_tex_integer(self):
        for value in [True, 1.0, '1', [], 2147483648]:
            with self.subTest(value=value), self.assertRaisesRegex(ValueError, 'generation setting'):
                bridge.glyph_unicode_plan(html({}, generation=value))

    def test_disabled_generation_preserves_existing_pdf_before_display_initialization(self):
        with tempfile.TemporaryDirectory() as directory:
            source, target = Path(directory) / 'input.html', Path(directory) / 'output.pdf'
            source.write_text(html({}, generation=0, catalog={}))
            target.write_bytes(b'previous PDF bytes')
            errors = io.StringIO()
            with redirect_stderr(errors):
                status = bridge.main([str(source), str(target)])
            self.assertEqual(status, 1)
            self.assertIn('does not support disabling ToUnicode', errors.getvalue())
            self.assertEqual(target.read_bytes(), b'previous PDF bytes')
            self.assertEqual(sorted(p.name for p in Path(directory).iterdir()), ['input.html', 'output.pdf'])

    def test_exact_original_glyph_and_font_variant(self):
        plan = bridge.glyph_unicode_plan(html({'A': '03A9'}))
        self.assertEqual(plan, {'fonts': {'BarenForms5v0': {
            'texFont': 'cmr10', 'destinations': {'0041': '03A9'}, 'glyphs': {'65': ['0041']}}}})

    def test_font_specific_registration_and_suppression_block_generic_fallback(self):
        plan = bridge.glyph_unicode_plan(html({'A': '03A9', 'tfm:cmr10/A': None}))
        self.assertIsNone(plan['fonts']['BarenForms5v0']['destinations']['0041'])
        plan = bridge.glyph_unicode_plan(html({'A': '03A9', 'tfm:cmr10/A': '00580059'}))
        self.assertEqual(plan['fonts']['BarenForms5v0']['destinations']['0041'], '00580059')

    def test_ligature_keeps_presentation_and_logical_identifiers(self):
        plan = bridge.glyph_unicode_plan(html({'ffi': 'D83DDE00'}, slot=14, text='ffi'))
        destinations = next(iter(plan['fonts'].values()))['destinations']
        self.assertEqual(destinations['FB03'], 'D83DDE00')
        self.assertEqual(destinations['006600660069'], 'D83DDE00')

    def test_unregistered_and_static_documents_have_no_plan(self):
        self.assertIsNone(bridge.glyph_unicode_plan(html({})))
        self.assertIsNone(bridge.glyph_unicode_plan('<html><svg/></html>'))
        self.assertEqual(bridge.glyph_unicode_plan(html({'Z': '0059'})), {'fonts': {}})

    def test_unverified_font_and_path_only_glyph_are_explicitly_rejected(self):
        with self.assertRaisesRegex(ValueError, 'unavailable for TeX font'):
            bridge.glyph_unicode_plan(html({'A': '0058'}, catalog={'cmr10': {}}))
        with self.assertRaisesRegex(ValueError, 'path-only glyph'):
            bridge.glyph_unicode_plan(html({'A': '0058'}, text=''))
        with self.assertRaisesRegex(ValueError, 'verified TeX font'):
            bridge.glyph_unicode_plan(html({'A': '0058'}, font=None))

    def test_irrelevant_font_specific_entries_do_not_require_other_fonts(self):
        self.assertEqual(bridge.glyph_unicode_plan(html({'tfm:cmbx10/A': '0058'}, catalog={})), {'fonts': {}})

    def test_synthetic_space_cannot_be_mapped_as_a_physical_glyph(self):
        with self.assertRaisesRegex(ValueError, 'synthetic PDF space'):
            bridge.glyph_unicode_plan(html({'space': '0058'}, font='eufm10', slot=32, text=' '))

    def test_malformed_destinations_are_rejected_before_printing(self):
        for value in ['D800', '004', '', '03a9', '004100', 65, [], 'A' * 4100]:
            with self.subTest(value=repr(value)[:30]), self.assertRaisesRegex(ValueError, 'UTF-16BE'):
                bridge.glyph_unicode_plan(html({'A': value}))


class GlyphCMapTests(unittest.TestCase):
    def test_only_destination_changes_and_unregistered_entries_remain(self):
        original = b'2 beginbfchar\n<0041> <0042>\n<01> <0041>\nendbfchar'
        after, counts = bridge.rewrite_glyph_cmap(original, {'0041': '03A9'})
        self.assertIn(b'<0041> <0042>', after)
        self.assertIn(b'<01> <03A9>', after)
        self.assertEqual(counts, {'mapped': 1, 'suppressed': 0})

    def test_multi_character_and_supplementary_destinations(self):
        original = b'2 beginbfchar\n<01> <0041>\n<02> <0042>\nendbfchar'
        after, _ = bridge.rewrite_glyph_cmap(original, {'0041': '006600660069', '0042': 'D83DDE00'})
        self.assertIn(b'<01> <006600660069>', after)
        self.assertIn(b'<02> <D83DDE00>', after)

    def test_suppression_removes_only_selected_mapping(self):
        original = b'2 beginbfchar\n<01> <0041>\n<02> <0042>\nendbfchar'
        after, counts = bridge.rewrite_glyph_cmap(original, {'0041': None})
        self.assertEqual(after, b'1 beginbfchar\n<02> <0042>\nendbfchar')
        self.assertEqual(counts, {'mapped': 0, 'suppressed': 1})

    def test_ranges_and_arrays_use_each_original_destination(self):
        original = (b'2 beginbfrange\n<01> <03> <0041>\n'
                    b'<10> <12> [<FB01> <FB02> <FB03>]\nendbfrange')
        after, counts = bridge.rewrite_glyph_cmap(original, {'0042': '03A9', 'FB02': None},
                                                 normalize_ligatures=True)
        self.assertEqual(counts, {'mapped': 1, 'suppressed': 1})
        self.assertIn(b'<02> <03A9>', after)
        self.assertIn(b'<10> <00660069>', after)
        self.assertNotIn(b'<11>', after)
        self.assertIn(b'<12> <006600660069>', after)

    def test_explicit_ligature_destination_is_not_normalized_away(self):
        original = b'2 beginbfchar\n<01> <0041>\n<02> <FB03>\nendbfchar'
        after, _ = bridge.rewrite_glyph_cmap(original, {'0041': 'FB01'}, normalize_ligatures=True)
        self.assertIn(b'<01> <FB01>', after)
        self.assertIn(b'<02> <006600660069>', after)

    def test_unmodified_stream_and_comments_remain_byte_identical(self):
        original = b'% untouched\n1 beginbfchar\n% preserved\n<01> <0041>\nendbfchar\n'
        after, counts = bridge.rewrite_glyph_cmap(original, {'0042': '0058'})
        self.assertEqual(after, original)
        self.assertEqual(counts, {'mapped': 0, 'suppressed': 0})

    def test_comment_mapping_syntax_is_not_processed(self):
        original = (b'% 1 beginbfchar <01> <0041> endbfchar\n'
                    b'1 beginbfchar\n% endbfchar\n<02> <0042>\nendbfchar\n')
        after, counts = bridge.rewrite_glyph_cmap(original, {'0041': '03A9'})
        self.assertEqual(after, original)
        self.assertEqual(counts, {'mapped': 0, 'suppressed': 0})

    def test_malformed_ranges_and_duplicate_source_codes_fail(self):
        cases = [b'2 beginbfchar\n<01> <0041>\nendbfchar',
                 b'1 beginbfrange\n<03> <01> <0041>\nendbfrange',
                 b'1 beginbfrange\n<01> <03> [<0041>]\nendbfrange',
                 b'1 beginbfrange\n<01> <03> <FFFF>\nendbfrange',
                 b'2 beginbfchar\n<01> <0041>\n<01> <0042>\nendbfchar']
        for original in cases:
            with self.subTest(original=original), self.assertRaises(ValueError):
                bridge.rewrite_glyph_cmap(original, {'0041': '0058'})

    def test_incomplete_or_unparsed_blocks_cannot_follow_a_valid_prefix(self):
        valid = b'1 beginbfchar\n<01> <0041>\nendbfchar\n'
        for tail in [b'1 beginbfrange\n<02> <03> <0042>',
                     b'1 beginbfchar\n<02> <0042>\nendbfrange',
                     b'beginbfchar\n<02> <0042>\nendbfchar', b'endbfchar']:
            with self.subTest(tail=tail), self.assertRaises(ValueError):
                bridge.rewrite_glyph_cmap(valid + tail, {'0041': '0058'})
        after, _ = bridge.rewrite_glyph_cmap(valid + b'% beginbfchar is only a comment\n',
                                             {'0041': '0058'})
        self.assertIn(b'<01> <0058>', after)

    def test_large_changed_range_uses_cmap_blocks_of_at_most_one_hundred(self):
        original = b'1 beginbfrange\n<0000> <00C7> <0041>\nendbfrange'
        after, _ = bridge.rewrite_glyph_cmap(original, {'0041': '0058'})
        self.assertEqual(after.count(b'100 beginbfchar'), 2)


class GlyphPDFTests(unittest.TestCase):
    @staticmethod
    def append_subset(writer, resources, cmap):
        from pypdf.generic import DecodedStreamObject, DictionaryObject, NameObject
        stream = DecodedStreamObject()
        stream.set_data(cmap)
        descriptor = DictionaryObject({NameObject('/FontName'): NameObject('/GHIJKL+BarenForms5v0')})
        font = DictionaryObject({NameObject('/Type'): NameObject('/Font'),
                                 NameObject('/Subtype'): NameObject('/Type1'),
                                 NameObject('/ToUnicode'): writer._add_object(stream),
                                 NameObject('/FontDescriptor'): writer._add_object(descriptor)})
        resources['/Font'][NameObject('/F2')] = writer._add_object(font)
        return font

    def test_registered_glyph_can_be_present_in_only_one_of_several_font_subsets(self):
        writer, font, resources = make_pdf(b'1 beginbfchar\n<01> <0041>\nendbfchar')
        second = self.append_subset(writer, resources, b'1 beginbfchar\n<01> <0042>\nendbfchar')
        before = second['/ToUnicode'].get_data()
        summary = bridge.restore_ligatures(writer, {'fonts': {'BarenForms5v0': {
            'destinations': {'0041': '03A9'}, 'glyphs': {'65': ['0041']}}}})
        self.assertEqual(summary, {'fonts': 1, 'mapped': 1, 'suppressed': 0})
        self.assertIn(b'<01> <03A9>', font['/ToUnicode'].get_data())
        self.assertEqual(second['/ToUnicode'].get_data(), before)

    def test_every_used_registered_glyph_must_be_found_across_all_subsets(self):
        plan = {'fonts': {'BarenForms5v0': {'destinations': {'0041': '03A9', '0042': '0059'},
                                           'glyphs': {'65': ['0041'], '66': ['0042']}}}}
        writer, _, _ = make_pdf(b'1 beginbfchar\n<01> <0041>\nendbfchar')
        with self.assertRaisesRegex(ValueError, 'slots 66'):
            bridge.restore_ligatures(writer, plan)
        writer, _, resources = make_pdf(b'1 beginbfchar\n<01> <0041>\nendbfchar')
        self.append_subset(writer, resources, b'1 beginbfchar\n<01> <0042>\nendbfchar')
        self.assertEqual(bridge.restore_ligatures(writer, plan)['mapped'], 2)

    def test_one_equivalent_ligature_spelling_satisfies_glyph_coverage(self):
        writer, font, _ = make_pdf(b'1 beginbfchar\n<01> <FB03>\nendbfchar')
        summary = bridge.restore_ligatures(writer, {'fonts': {'BarenForms5v0': {
            'destinations': {'FB03': '0058', '006600660069': '0058'},
            'glyphs': {'14': ['006600660069', 'FB03']}}}})
        self.assertEqual(summary['mapped'], 1)
        self.assertIn(b'<01> <0058>', font['/ToUnicode'].get_data())

    def test_shared_font_is_changed_once_without_touching_page_stream(self):
        from pypdf.generic import NameObject
        writer, font, resources = make_pdf(b'1 beginbfchar\n<01> <0041>\nendbfchar')
        writer.add_blank_page(width=200, height=100)
        writer.pages[1][NameObject('/Resources')] = writer.pages[0]['/Resources']
        before = writer.pages[0].get_contents().get_data()
        descriptor = font['/FontDescriptor']
        result = bridge.restore_ligatures(writer, {'fonts': {'BarenForms5v0': {
            'texFont': 'cmr10', 'destinations': {'0041': '03A9'}}}})
        self.assertEqual(result, {'fonts': 1, 'mapped': 1, 'suppressed': 0})
        self.assertEqual(writer.pages[0].get_contents().get_data(), before)
        self.assertIs(font['/FontDescriptor'], descriptor)
        self.assertIn(b'<01> <03A9>', font['/ToUnicode'].get_data())

    def test_type_zero_descendant_descriptor_and_nested_form(self):
        from pypdf.generic import DecodedStreamObject, DictionaryObject, NameObject
        writer, font, resources = make_pdf(b'1 beginbfchar\n<01> <0041>\nendbfchar', subtype='/Type0')
        form = DecodedStreamObject()
        form.set_data(b'')
        form[NameObject('/Subtype')] = NameObject('/Form')
        form[NameObject('/Resources')] = writer.pages[0]['/Resources']
        outer = DictionaryObject({NameObject('/XObject'): DictionaryObject({NameObject('/X'): writer._add_object(form)})})
        writer.pages[0][NameObject('/Resources')] = writer._add_object(outer)
        result = bridge.restore_ligatures(writer, {'fonts': {'BarenForms5v0': {
            'texFont': 'cmr10', 'destinations': {'0041': '03A9'}}}})
        self.assertEqual(result['mapped'], 1)
        self.assertIn(b'<01> <03A9>', font['/ToUnicode'].get_data())

    def test_unknown_font_and_unmatched_selected_glyph_cannot_pass_silently(self):
        for family, destination in [('UnexpectedFont', '0041'), ('BarenForms5v0', '0042')]:
            writer, _, _ = make_pdf(b'1 beginbfchar\n<01> <0041>\nendbfchar', family=family)
            with self.subTest(family=family), self.assertRaises(ValueError):
                bridge.restore_ligatures(writer, {'fonts': {'BarenForms5v0': {
                    'texFont': 'cmr10', 'destinations': {destination: '03A9'}}}})

    def test_no_registration_keeps_existing_ligature_behavior(self):
        writer, font, _ = make_pdf(b'1 beginbfchar\n<01> <FB03>\nendbfchar')
        bridge.restore_ligatures(writer)
        self.assertIn(b'<01> <006600660069>', font['/ToUnicode'].get_data())


class SavedWebKitPDFTests(unittest.TestCase):
    """Exercise a real saved Type 3 PDF independently of synthetic font maps."""

    @staticmethod
    def visible_data(writer):
        from pypdf.generic import ArrayObject, DictionaryObject, StreamObject

        def value(obj):
            obj = obj.get_object()
            if isinstance(obj, StreamObject):
                return {'bytes': obj.get_data(), 'dictionary': {
                    str(k): value(v) for k, v in obj.items()
                    if k not in ('/Length', '/Filter', '/DecodeParms', '/ToUnicode')}}
            if isinstance(obj, DictionaryObject):
                return {str(k): value(v) for k, v in obj.items() if k != '/ToUnicode'}
            if isinstance(obj, ArrayObject):
                return [value(v) for v in obj]
            return obj

        return {
            'pages': [(list(page.mediabox), list(page.cropbox),
                       page.get_contents().get_data()) for page in writer.pages],
            'fonts': [value(font) for font in bridge.pdf_fonts(writer)],
        }

    def test_saved_pdf_changes_extracted_text_and_preserves_all_painting_data(self):
        from pypdf import PdfReader, PdfWriter
        fixture = ROOT / 'Tests/Fixtures/pdf-glyph-bridge'
        provenance = json.loads((fixture / 'provenance.json').read_text())
        for filename, identity in provenance['files'].items():
            self.assertEqual(hashlib.sha256((fixture / filename).read_bytes()).hexdigest(),
                             identity['sha256'])
        for filename, digest in provenance['sourceFiles'].items():
            self.assertEqual(hashlib.sha256((ROOT / filename).read_bytes()).hexdigest(), digest)
        original = (fixture / 'reader-code.pdf').read_bytes()
        document = json.loads((fixture / 'pages.json').read_text())
        document['pdfGlyphToUnicodeMappings'] = {
            'A': '03A9', 'tfm:cmtt10/one': 'D83DDE00', 'fi': '00580059'}
        catalog = json.loads((ROOT / 'Sources/BarenCore/Resources/cm-display.json').read_text())
        markup = ('<script type="application/json" id="baren-document">'
                  + json.dumps(document) + '</script><script>window.BarenCM='
                  + json.dumps(catalog) + ';</script>')
        writer = PdfWriter(clone_from=io.BytesIO(original))
        before = self.visible_data(writer)
        summary = bridge.restore_ligatures(writer, bridge.glyph_unicode_plan(markup))
        self.assertEqual(summary, {'fonts': 3, 'mapped': 4, 'suppressed': 0})
        self.assertEqual(self.visible_data(writer), before)
        target = io.BytesIO()
        writer.write(target)
        rewritten = target.getvalue()
        reader = PdfReader(io.BytesIO(rewritten))
        self.assertEqual(self.visible_data(reader), before)
        expected = PdfReader(io.BytesIO(original)).pages[0].extract_text()
        expected = expected.replace('A', 'Ω').replace('1', '😀').replace('file', 'XYle')
        self.assertEqual(reader.pages[0].extract_text(), expected)
        # Optional independent rasterizer: the structural checks above remain
        # mandatory even in an environment without this package.
        try:
            import fitz
        except ImportError:
            return
        with fitz.open(stream=original, filetype='pdf') as a, \
             fitz.open(stream=rewritten, filetype='pdf') as b:
            self.assertEqual(a[0].get_pixmap(matrix=fitz.Matrix(2, 2)).samples,
                             b[0].get_pixmap(matrix=fitz.Matrix(2, 2)).samples)
            fitz_expected = a[0].get_text().replace('A', 'Ω').replace('1', '😀').replace('file', 'XYle')
            self.assertEqual(b[0].get_text(), fitz_expected)


if __name__ == '__main__':
    unittest.main()
