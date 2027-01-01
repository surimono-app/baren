"""Position conversion and one-run XDV records from the optional bridge."""
import ctypes.util
import importlib.util
import json
from pathlib import Path
from types import SimpleNamespace
import subprocess
import sys
import tempfile
import unittest
from unittest.mock import patch

ROOT = Path(__file__).resolve().parents[1]
HELPER = ROOT / 'Sources/BarenCLI/Resources/harfbuzz_shape.py'
FONT = ROOT / 'Sources/BarenCore/Resources/cmunrm.otf'
spec = importlib.util.spec_from_file_location('harfbuzz_shape', HELPER)
bridge = importlib.util.module_from_spec(spec)
previous = sys.dont_write_bytecode
try:
    sys.dont_write_bytecode = True
    spec.loader.exec_module(bridge)
finally:
    sys.dont_write_bytecode = previous

HAS_ICU = bool(ctypes.util.find_library('icuuc') or ctypes.util.find_library('icucore'))


requires_paragraph = unittest.skipUnless(ctypes.util.find_library('fribidi'), 'requires FriBidi')


class ParagraphTests(unittest.TestCase):
    def test_missing_fribidi_is_a_diagnostic(self):
        with patch.object(bridge, 'find_library', return_value=None):
            with self.assertRaisesRegex(ValueError, 'requires FriBidi'):
                bridge.bind_paragraph()

        # The library may exist but lack bracket-aware resolution.
        old = SimpleNamespace(fribidi_get_bidi_types=SimpleNamespace(),
                              fribidi_get_bracket_types=SimpleNamespace())
        with patch.object(bridge, 'find_library', return_value='libfribidi.so'), \
             patch.object(bridge.ct, 'CDLL', return_value=old):
            with self.assertRaisesRegex(ValueError, 'requires FriBidi with bracket support'):
                bridge.bind_paragraph()

    def test_icu_diagnostics_name_the_requested_mode(self):
        with patch.object(bridge, 'find_library', return_value=None):
            for words, purpose in [(True, 'Paragraph layout'), (False, 'Font fallback')]:
                with self.assertRaisesRegex(ValueError, purpose + ' requires the ICU common library'):
                    bridge.font_spans(None, [], 'A', b'A', words=words)

    @requires_paragraph
    def test_nonadjacent_embedding_levels(self):
        # The central numbers are one level above the Hebrew letter.
        # The outer paragraph is level zero, with no intervening runs.
        for depth in (1, 2, 3, 10):
            text = 'A' + '\u202b' * depth + '1א2' + '\u202c' * depth + 'B'
            raw = text.encode()
            base, order = bridge.paragraph_order(text, False, None)
            self.assertEqual(base, 0)
            parts = [(raw[a:b].decode().strip('\u202b\u202c'), d) for a, b, d in order(0, len(raw))]
            self.assertEqual(parts, [('A', 'ltr'), ('2', 'ltr'), ('א', 'rtl'), ('1', 'ltr'), ('B', 'ltr')])

    @requires_paragraph
    def test_overrides_and_isolates(self):
        # BidiCharacterTest 15.1.0, isolates flanked by embeddings.
        text = '\u202ea\u202ab\u202c\u2066c\u2069\u202ad\u202ce\u202c'
        level, order = bridge.paragraph_order(text, False, None)
        self.assertEqual(level, 0)
        offsets = {len(text[:i].encode()): i for i in range(len(text)+1)}
        visual = []
        for a, b, direction in order(0, len(text.encode())):
            part = range(offsets[a], offsets[b])
            visual.extend(reversed(part) if direction == 'rtl' else part)
        self.assertEqual([i for i in visual if text[i] not in '\u202a\u202c\u202e'], [11, 9, 7, 6, 5, 3, 1])


class XeTeXPositionTests(unittest.TestCase):
    def test_no_icu_is_a_diagnostic(self):
        with patch.object(bridge, 'find_library', return_value=None):
            with self.assertRaisesRegex(ValueError, 'ICU common library'):
                bridge.visual_runs('A', False)

    def test_icu_symbol_resolution_and_fallback(self):
        names = ('open', 'close', 'setPara', 'countRuns', 'getVisualRun')
        symbols = [SimpleNamespace() for _ in names]
        versioned = SimpleNamespace(**{'ubidi_'+k+'_76': v for k, v in zip(names, symbols)})
        self.assertEqual(bridge.bind_bidi(versioned, 'libicuuc.so.76'), tuple(symbols))
        self.assertEqual(bridge.bind_bidi(versioned, 'libicuuc.76.dylib'), tuple(symbols))
        entries = ('ubrk_open', 'ubrk_close', 'ubrk_first', 'ubrk_next', 'u_hasBinaryProperty')
        bound = [SimpleNamespace() for _ in entries]
        chars = SimpleNamespace(**{k+'_76': v for k, v in zip(entries, bound)})
        self.assertEqual(bridge.bind_characters(chars, 'libicuuc.so.76'), tuple(bound))
        plain = SimpleNamespace(**{'ubidi_'+k: v for k, v in zip(names, symbols)})
        with patch.object(bridge, 'find_library', side_effect=['libicuuc.dylib', 'libicucore.dylib']), \
             patch.object(bridge.ct, 'CDLL', side_effect=[versioned, plain]):
            self.assertEqual(bridge.icu_bidi(), tuple(symbols))

    @unittest.skipUnless(HAS_ICU, 'requires the optional ICU common library')
    def test_visual_order_and_original_utf8_ranges(self):
        # Numbers inside the RTL span remain in logical order. Offsets
        # after the supplementary character count UTF-8 bytes, not units.
        self.assertEqual(bridge.visual_runs('\U0001f600ABC\u05d0\u05d112', False),
                         [(0, 7, 'ltr'), (11, 13, 'ltr'), (7, 11, 'rtl')])
        self.assertEqual(bridge.visual_runs('سلام123٤٥', False),
                         [(8, 15, 'ltr'), (0, 8, 'rtl')])
        self.assertEqual(bridge.visual_runs('()', False), [(0, 2, 'ltr')])
        self.assertEqual(bridge.visual_runs('()', True), [(0, 2, 'rtl')])
        self.assertEqual(bridge.visual_runs('a', True), [(0, 1, 'ltr')])

    @unittest.skipUnless(HAS_ICU, 'requires the optional ICU common library')
    def test_limit_before_shaping(self):
        alternating = 'a\u05d0' * 512
        self.assertEqual(len(bridge.visual_runs(alternating, False)), 1024)
        with self.assertRaisesRegex(ValueError, '1024'):
            bridge.visual_runs(alternating + 'a', False)

    def test_single_precision_and_signed_conversion(self):
        # XeTeX's unitsToPoints uses float arithmetic. D2Fix adds 0.5
        # and then truncates toward zero, including for negative offsets.
        self.assertEqual(bridge.xetex_sp(0, 655360, 1000), 0)
        self.assertEqual(bridge.xetex_sp(21, 852119, 1000), 17895)
        self.assertEqual(bridge.xetex_sp(278, 852119, 2048), 115669)
        self.assertEqual(bridge.xetex_sp(-512, 655360, 2048), -163839)
        self.assertEqual(bridge.xetex_sp(512, 655360, 2048), 163840)


@unittest.skipUnless(ctypes.util.find_library('harfbuzz'), 'requires the optional HarfBuzz library')
class HarfBuzzRunTests(unittest.TestCase):
    def invoke(self, text, *args, failure=False, font=FONT, script='Latn'):
        script_options = ['--script', script] if script else []
        result = subprocess.run([sys.executable, '-B', HELPER, font, text,
                                 *script_options, *args],
                                capture_output=True, text=True, timeout=30)
        if failure:
            self.assertEqual(result.returncode, 1, result.stderr)
            self.assertEqual(result.stdout, '')
            return result.stderr
        self.assertEqual(result.returncode, 0, result.stderr)
        return json.loads(result.stdout)

    def test_luahbtex_rounds_nominal_width_kerning_and_offsets_separately(self):
        # LuaHBTeX 1.18.0 with luaotfload 3.29 in Harf mode, bundled CMU
        # Roman. At 655500 sp the mark offset falls on a negative half sp.
        for size, text, direction, width, clusters, ids, x in [
            (852119, 'AVATAR', 'ltr', 3468124, [0, 1, 2, 3, 4, 5], [34, 55, 34, 53, 34, 51],
             [0, 544504, 1089008, 1657371, 2201875, 2840964]),
            (655360, 'drifts', 'ltr', 1513883, [0, 1, 2, 3, 4, 5], [69, 83, 74, 71, 85, 84],
             [0, 363725, 619971, 801506, 1001391, 1255671]),
            (655361, 'office', 'ltr', 1455557, [0, 1, 4, 5], [80, 2234, 68, 70],
             [0, 327681, 873597, 1164577]),
            (655375, 'II II', 'ltr', 1201302, [0, 1, 3, 4], [42] * 4,
             [0, 254941, 709771, 964712]),
            (655500, 'q\u0301', 'ltr', 345449, [0, 1], [82, 683], [0, 285799]),
            (655500, 'q\u0301', 'rtl', 345449, [0, 0], [82, 683], [0, 285798]),
            (655360, 'q \u0301', 'ltr', 563610, [0, 2], [82, 683], [0, 563610]),
        ]:
            with self.subTest(text=text, size=size, direction=direction):
                output = self.invoke(text, '--luahbtex-positions', '--size-sp', str(size),
                                     '--direction', direction)
                self.assertEqual(output['shaping']['positioning'], 'luahbtex')
                self.assertNotIn('glueAdjustSP', output['shaping'])
                self.assertEqual(output['shaping']['utf8Clusters'], clusters)
                self.assertEqual(output['maximumWidthSP'], width)
                [run] = output['pages'][0]['runs']
                self.assertEqual((run['actualText'], run['widthSP']), (text, width))
                self.assertEqual(run['glyphs'], [dict(id=g, xSP=p, ySP=0) for g, p in zip(ids, x)])

    def test_luahbtex_space_glue_retains_input_and_accepts_sentence_adjustment(self):
        opts = ['--luahbtex-positions']
        plain = self.invoke('To. To', *opts)
        spaced = self.invoke('To. To', *opts, '--glue-adjust-sp', '72745')
        self.assertEqual(spaced['shaping']['glueAdjustSP'], [72745])
        for output, width, last in [(plain, 1893335, [1146880, 1565655]),
                                    (spaced, 1966080, [1219625, 1638400])]:
            self.assertEqual(output['shaping']['utf8Clusters'], [0, 1, 2, 4, 5])
            [run] = output['pages'][0]['runs']
            self.assertEqual((run['widthSP'], run['actualText']), (width, 'To. To'))
            self.assertEqual([g['xSP'] for g in run['glyphs']], [0, 418775, 746455] + last)
        # Deltas follow logical spaces even when the leftmost space in
        # the output is the last one in the original UTF-8 string.
        text = 'É B C'
        original = self.invoke(text, *opts, '--direction', 'rtl')
        changed = self.invoke(text, *opts, '--direction', 'rtl', '--glue-adjust-sp=-8,25')
        self.assertEqual(changed['shaping']['utf8Clusters'], [5, 3, 0])
        before, after = [x['pages'][0]['runs'][0] for x in (original, changed)]
        self.assertEqual(after['widthSP'] - before['widthSP'], 17)
        self.assertEqual([b['xSP'] - a['xSP'] for a, b in zip(before['glyphs'], after['glyphs'])],
                         [0, 25, 17])

    def test_luahbtex_rtl_kerns_and_replacement_origins(self):
        # In a TRT box the invisible handler's cancelling kern lands to
        # the left of the replacement, unlike an ordinary pair kern.
        for text, size, ids, clusters, xs, width in [
            ('\u200b', 655360, [1], [0], [-218235], 0),
            ('\u200b', 655500, [1], [0], [-218281], 1),
            ('A\u200bB', 655360, [35, 1, 34], [4, 1, 0], [0, 245760, 463995], 955515),
            ('A\u200cB', 655500, [35, 1, 34], [4, 1, 0], [0, 245813, 464095], 955720),
            ('A\u00adB', 655360, [35, 109, 34], [3, 1, 0], [0, 463995, 573440], 1064960),
            ('AVA', 655360, [34, 55, 34], [2, 1, 0], [0, 418775, 837550], 1329070),
        ]:
            with self.subTest(text=text, size=size):
                data = self.invoke(text, '--luahbtex-positions', '--direction', 'rtl',
                                   '--size-sp', str(size))
                [run] = data['pages'][0]['runs']
                self.assertEqual((run['actualText'], run['widthSP']), (text, width))
                self.assertEqual(data['shaping']['utf8Clusters'], clusters)
                self.assertEqual(run['glyphs'], [dict(id=g, xSP=x, ySP=0) for g, x in zip(ids, xs)])

    def test_luahbtex_control_widths_and_soft_hyphen(self):
        # A flat box retains U+00AD. For an invisible, luaotfload replaces
        # its glyph with a space plus a kern. At 655500 sp, +218282 and
        # -218281 move the next glyph by one sp even for a zero-width input.
        for text, size, ids, clusters, xs, width in [
            ('\u00ad', 655360, [109], [0], [0], 109445),
            ('A\u00adB', 655360, [34, 109, 35], [0, 1, 3], [0, 491520, 600965], 1064960),
            ('A\u200bB', 655360, [34, 1, 35], [0, 1, 4], [0, 491520, 491520], 955515),
            ('A\u200cB', 655500, [34, 1, 35], [0, 1, 4], [0, 491625, 491626], 955720),
            ('A\u200dB', 655500, [34, 1, 35], [0, 1, 4], [0, 491625, 491626], 955720),
            ('A\u00ad\u200bB', 655500, [34, 109, 1, 35], [0, 1, 3, 6],
             [0, 491625, 601094, 601095], 1065189),
        ]:
            with self.subTest(text=text, size=size):
                data = self.invoke(text, '--luahbtex-positions', '--size-sp', str(size))
                [run] = data['pages'][0]['runs']
                self.assertEqual((run['actualText'], run['widthSP']), (text, width))
                self.assertEqual(data['shaping']['utf8Clusters'], clusters)
                self.assertEqual(run['glyphs'], [dict(id=g, xSP=x, ySP=0) for g, x in zip(ids, xs)])
        # A replacement glyph never consumes a caller's ASCII space adjustment.
        data = self.invoke('A\u200b B', '--luahbtex-positions', '--glue-adjust-sp=34')
        self.assertEqual(data['pages'][0]['runs'][0]['glyphs'][-1]['xSP'], 709789)

    def test_luahbtex_rejects_missing_and_merged_controls(self):
        for text, reason in [('A\u2060B', 'covering'), ('A\ufe0fB', 'covering'),
                             ('f\u200di', 'invisible cluster')]:
            error = self.invoke(text, '--luahbtex-positions', failure=True)
            self.assertIn(reason, error)

    def test_luahbtex_negative_kern_tie_and_width_limits(self):
        for size, expected in [(655374, -18350), (655375, -18350), (655376, -18351)]:
            opts = ['--luahbtex-positions', '--size-sp', str(size)]
            a = self.invoke('AC', *opts)
            b = self.invoke('AC', *opts, '--feature=kern=0')
            first = a['pages'][0]['runs'][0]['glyphs'][1]['xSP']
            second = b['pages'][0]['runs'][0]['glyphs'][1]['xSP']
            self.assertEqual(first - second, expected)
        natural = self.invoke('A B ', '--luahbtex-positions')['maximumWidthSP']
        for delta in (-1, 0, 1):
            for limit in (-2147483648, 2147483647):
                target = limit + delta
                part = (target - natural) // 2
                args = ['--luahbtex-positions', f'--glue-adjust-sp={part},{target - natural - part}']
                if -2147483648 <= target <= 2147483647:
                    data = self.invoke('A B ', *args)
                    self.assertEqual(data['maximumWidthSP'], abs(target))
                    self.assertEqual(data['pages'][0]['runs'][0]['widthSP'], target)
                else:
                    self.assertIn('XDV field range', self.invoke('A B ', *args, failure=True))

    @unittest.skipUnless(HAS_ICU, 'requires the optional ICU common library')
    def test_luahbtex_auto_preserves_logical_text(self):
        text = 'A\u200b\u00adB'
        result = self.invoke(text, '--luahbtex-positions', '--direction', 'auto')
        self.assertEqual(result['shaping']['utf8Clusters'], [0, 1, 4, 6])
        self.assertEqual([r['direction'] for r in result['shaping']['visualRuns']], ['ltr'])
        self.assertEqual(result['pages'][0]['runs'][0]['actualText'], text)

    def test_luahbtex_kerned_spaces_and_ligatures(self):
        try:
            from fontTools.feaLib.builder import addOpenTypeFeaturesFromString
            from fontTools.fontBuilder import FontBuilder
            from fontTools.pens.ttGlyphPen import TTGlyphPen
            from fontTools.ttLib import newTable
            from fontTools.ttLib.tables._k_e_r_n import KernTable_format_0
        except ImportError:
            self.skipTest('requires FontTools to create the test fonts')
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        path = Path(temp.name) / 'Spaces.ttf'
        widths = {'.notdef': 500, 'space': 333, 'P': 550, 'A': 620, 'B': 640,
                  'alef': 590, 'bet': 610, 'spaceA': 777, 'Aspace': 799, 'zwsp': 0}
        builder = FontBuilder(1000, isTTF=True)
        builder.setupGlyphOrder(list(widths))
        cmap = dict(zip(map(ord, ' PABאב'), list(widths)[1:7]))
        builder.setupCharacterMap({**cmap, 0x200B: 'zwsp'})
        builder.setupGlyf({name: TTGlyphPen(None).glyph() for name in widths})
        builder.setupHorizontalMetrics({name: (w, 0) for name, w in widths.items()})
        builder.setupHorizontalHeader(ascent=800, descent=-200)
        builder.setupNameTable({'familyName': 'Spaces', 'styleName': 'Regular'})
        builder.setupOS2()
        builder.setupPost()
        opts = ['--luahbtex-positions', '--size-sp', '655360']

        # The legacy pair kern moves the space and shifts both advances.
        kern = newTable('kern')
        kern.version = 0
        pairs = KernTable_format_0()
        pairs.coverage = 1
        pairs.kernTable = {('P', 'space'): -101}
        kern.kernTables = [pairs]
        builder.font['kern'] = kern
        builder.save(path)
        data = self.invoke('P A', *opts, font=path)
        [run] = data['pages'][0]['runs']
        self.assertEqual(run['widthSP'], 918815)
        self.assertEqual([g['xSP'] for g in run['glyphs']], [0, 512492])

        if HAS_ICU:
            mixed = self.invoke('AאבB', *opts, '--direction', 'auto', font=path)
            self.assertEqual(mixed['shaping']['utf8Clusters'], [0, 3, 1, 5])
            self.assertEqual([r['direction'] for r in mixed['shaping']['visualRuns']], ['ltr', 'rtl', 'ltr'])
            self.assertEqual(mixed['pages'][0]['runs'][0]['actualText'], 'AאבB')
            [run] = mixed['pages'][0]['runs']
            self.assertEqual([g['xSP'] for g in run['glyphs']], [0, 406323, 806093, 1192755])
            self.assertEqual(run['widthSP'], 1612185)
            spaced = self.invoke('A א ב B', *opts, '--direction', 'auto',
                                 '--glue-adjust-sp=4,7,-8', font=path)
            [run] = spaced['pages'][0]['runs']
            self.assertEqual([g['xSP'] for g in run['glyphs']], [0, 624562, 1242574, 1847463])
            self.assertEqual(run['widthSP'], 2266893)
            hidden = self.invoke('Aא\u200bבB', *opts, '--direction', 'auto', font=path)
            [run] = hidden['pages'][0]['runs']
            self.assertEqual([g['xSP'] for g in run['glyphs']], [0, 406323, 587858, 806093, 1192755])
            self.assertEqual(run['widthSP'], 1612185)

        del builder.font['kern']
        addOpenTypeFeaturesFromString(builder.font, """
            languagesystem DFLT dflt;
            languagesystem hebr dflt;
            languagesystem latn dflt;
            lookup SpacePair { pos space <47 29 121 0> bet <0 0 0 0>; } SpacePair;
            lookup AlefBet { pos alef <41 -27 -101 0> bet <-33 19 0 0>; } AlefBet;
            lookup BetAlef { pos bet <-17 23 43 0> alef <29 -31 0 0>; } BetAlef;
            feature kern { lookup SpacePair; lookup AlefBet; lookup BetAlef; } kern;
            feature liga { sub space A by spaceA; sub A space by Aspace; } liga;
            feature ss01 { sub zwsp by A; } ss01;
            feature ss02 { sub zwsp by A B; } ss02;
            feature ss03 { sub zwsp A by spaceA; } ss03;
        """)
        builder.save(path)
        for feature in ('ss01', 'ss02', 'ss03'):
            with self.subTest(feature=feature):
                error = self.invoke('P\u200bA', *opts, '--feature', feature+'=1', font=path, failure=True)
                self.assertIn('Unsupported invisible cluster', error)
        data = self.invoke('א ב', *opts, '--direction', 'rtl', script='Hebr', font=path)
        [run] = data['pages'][0]['runs']
        self.assertEqual(run['widthSP'], 1083965)
        self.assertEqual([g['xSP'] for g in run['glyphs']], [0, 697303])
        # The reference rounds 454 design units of glue to 297533 sp.
        # Visible glyphs instead have independent pair kerns and offsets.
        for text, width, points in [
            ('אב', 720241, [(6, -21627, -12452), (5, 426640, 17695)]),
            ('אבא', 1135083, [(5, 19005, 20316), (6, 353894, -27525), (5, 841482, 17695)]),
        ]:
            data = self.invoke(text, *opts, '--direction', 'rtl', script='Hebr', font=path)
            [run] = data['pages'][0]['runs']
            self.assertEqual(run['widthSP'], width)
            self.assertEqual(run['glyphs'], [dict(id=g, xSP=x, ySP=y) for g, x, y in points])
        for text in ('P AB', 'PA B'):
            with self.subTest(text=text):
                error = self.invoke(text, *opts, font=path, failure=True)
                self.assertIn('Unsupported space cluster', error)
                data = self.invoke(text, *opts, '--feature', 'liga=0', font=path)
                self.assertEqual([g['id'] for g in data['pages'][0]['runs'][0]['glyphs']], [2, 3, 4])

    def test_luahbtex_limits_and_old_language_abbreviation(self):
        self.assertEqual(self.invoke('AV', '--l', 'en'), self.invoke('AV', '--language', 'en'))
        self.assertNotIn('positioning', self.invoke('AV')['shaping'])
        for text, args, message in [
            ('A', ['--xetex-positions'], 'one positioning mode'),
            ('A', ['--fallback-font', str(FONT)], '--xetex-positions'),
            ('A B', ['--direction', 'auto', '--wrap-sp', '42'], '--xetex-positions'),
            ('A', ['--glue-adjust-sp', '1'], 'per ASCII space'),
            ('A B C', ['--glue-adjust-sp', '17'], 'per ASCII space'),
            ('A B', ['--glue-adjust-sp', '2,5'], 'per ASCII space'),
            ('A B', ['--glue-adjust-sp', '2147483648'], 'signed Int32'),
            ('A B', ['--glue-adjust-sp', '1.5'], 'signed Int32'),
            ('A B', ['--glue-adjust-sp', '2147483647'], 'XDV field range'),
            ('A\u2028B', [], 'single line'),
            ('A\U0001f642', [], 'covering'),
            ('   ', [], 'Glyph count'),
        ]:
            with self.subTest(text=text, args=args):
                error = self.invoke(text, '--luahbtex-positions', *args, failure=True)
                self.assertIn(message, error)
        self.assertIn('--luahbtex-positions', self.invoke('A B', '--glue-adjust-sp', '1', failure=True))

    def test_auto_requires_xetex_and_one_line(self):
        error = self.invoke('ABC', '--direction', 'auto', failure=True)
        self.assertIn('--xetex-positions', error)
        for ch in ('\u0085', '\u2028', '\u2029'):
            error = self.invoke('A'+ch+'B', '--direction', 'auto', '--xetex-positions', failure=True)
            self.assertIn('single line', error)

    @unittest.skipUnless(HAS_ICU, 'requires the optional ICU common library')
    def test_mixed_run_preserves_text_and_cumulative_positions(self):
        # An explicit right-to-left override lets the bundled Roman face
        # cover the visible glyphs. XeTeX 0.999996, script=latn, 852119 sp.
        text = 'X\u202e123\u202cY'
        output = self.invoke(text, '--direction', 'auto', '--xetex-positions', '--size-sp', '852119')
        self.assertEqual(output['shaping']['visualRuns'], [
            dict(utf8Start=0, utf8Length=1, direction='ltr'),
            dict(utf8Start=1, utf8Length=6, direction='rtl'),
            dict(utf8Start=7, utf8Length=4, direction='ltr'),
        ])
        self.assertEqual(output['shaping']['utf8Clusters'], [0, 6, 5, 4, 1, 7, 10])
        [run] = output['pages'][0]['runs']
        self.assertEqual((run['actualText'], run['widthSP']), (text, 2556357))
        self.assertEqual(run['glyphs'], [dict(id=g, xSP=x, ySP=0) for g, x in [
            (57, 0), (20, 639089), (19, 1065149), (18, 1491208),
            (1, 1917268), (1, 1917268), (58, 1917268),
        ]])
        # At 655361 sp, rounding the origin of the RTL run separately
        # would place the second digit at 819202 sp instead of 819201.
        other = self.invoke(text, '--direction', 'auto', '--xetex-positions', '--size-sp', '655361')
        [run] = other['pages'][0]['runs']
        self.assertEqual(run['widthSP'], 1966083)
        self.assertEqual([g['xSP'] for g in run['glyphs']],
                         [0, 491521, 819201, 1146882, 1474562, 1474562, 1474562])

    @unittest.skipUnless(HAS_ICU, 'requires the optional ICU common library')
    def test_visual_run_without_visible_glyphs(self):
        try:
            from fontTools.ttLib import TTFont
        except ImportError:
            self.skipTest('requires FontTools for the space-less test font')
        flags = ('--direction', 'auto', '--xetex-positions')
        with tempfile.TemporaryDirectory() as temp:
            path = Path(temp) / 'no-space.otf'
            with TTFont(FONT) as font:
                for subtable in font['cmap'].tables:
                    subtable.cmap.pop(32, None)
                self.assertNotIn(32, font.getBestCmap())
                font.save(path)
            normal = self.invoke('abc', *flags, font=path)
            mixed = self.invoke('abc\u200f', *flags, font=path)
            [run] = mixed['pages'][0]['runs']
            [letters] = normal['pages'][0]['runs']
            self.assertEqual(run, dict(letters, actualText='abc\u200f'))
            self.assertEqual(len(mixed['shaping']['visualRuns']), 2)
            self.assertIn('Glyph count', self.invoke('\u200f', *flags, font=path, failure=True))

    @unittest.skipUnless(HAS_ICU, 'requires the optional ICU common library')
    def test_strong_direction_and_script_default(self):
        flags = ('--direction', 'auto', '--xetex-positions', '--script', 'Arab')
        for text, expected in [('()', 'rtl'), ('abc', 'ltr')]:
            result = self.invoke(text, *flags)
            self.assertEqual(result['shaping']['visualRuns'], [
                dict(utf8Start=0, utf8Length=len(text), direction=expected)])
        explicit = self.invoke('abc', '--direction', 'rtl', '--xetex-positions')
        self.assertNotIn('visualRuns', explicit['shaping'])
        self.assertEqual(explicit['shaping']['utf8Clusters'], [2, 1, 0])

    @unittest.skipUnless(HAS_ICU, 'requires the optional ICU common library')
    def test_mixed_font_features_and_output_limit(self):
        try:
            from fontTools.fontBuilder import FontBuilder
            from fontTools.feaLib.builder import addOpenTypeFeaturesFromString
            from fontTools.pens.ttGlyphPen import TTGlyphPen
        except ImportError:
            self.skipTest('requires FontTools to create the test font')

        # A self-contained fixture with Hebrew letters, a supplementary
        # character, a ligature, and a one-to-many substitution.
        builder = FontBuilder(2048, isTTF=True)
        names = ['.notdef', 'A', 'alef', 'bet', 'doubleA', 'lig', 'X']
        builder.setupGlyphOrder(names)
        builder.setupCharacterMap({65: 'A', 0x05D0: 'alef', 0x05D1: 'bet',
                                   0x1D538: 'doubleA', 88: 'X'})
        builder.setupGlyf({name: TTGlyphPen(None).glyph() for name in names})
        builder.setupHorizontalMetrics({name: (500, 0) for name in names})
        builder.setupHorizontalHeader(ascent=800, descent=-200)
        builder.setupNameTable({'familyName': 'Mixed text', 'styleName': 'Regular'})
        builder.setupOS2()
        builder.setupPost()
        addOpenTypeFeaturesFromString(builder.font, '''
            feature liga { sub A A by lig; } liga;
            feature ccmp { sub X by X X; } ccmp;
        ''')
        with tempfile.TemporaryDirectory() as temp:
            path = Path(temp) / 'mixed.ttf'
            builder.save(path)
            flags = ('--direction', 'auto', '--xetex-positions')
            text = 'AAאב𝔸AA'
            for features, ids, clusters in [
                ((), [5, 3, 2, 4, 5], [0, 4, 2, 6, 10]),
                (('--feature', 'liga[10:12]=0'), [5, 3, 2, 4, 1, 1], [0, 4, 2, 6, 10, 11]),
            ]:
                with self.subTest(features=features):
                    output = self.invoke(text, *flags, *features, font=path)
                    self.assertEqual(output['shaping']['utf8Clusters'], clusters)
                    [run] = output['pages'][0]['runs']
                    self.assertEqual((run['actualText'], run['widthSP']), (text, 160000 * len(ids)))
                    self.assertEqual(run['glyphs'], [
                        dict(id=gid, xSP=160000 * i, ySP=0) for i, gid in enumerate(ids)
                    ])

            # Both visual segments fit on their own. The combined output
            # exceeds 65535 glyphs even at a size that keeps the width small.
            message = self.invoke('X' * 32767 + 'אב', *flags, '--size-sp', '2048',
                                  font=path, failure=True)
            self.assertIn('Glyph count is outside the XDV field range', message)

    def test_default_still_uses_scaled_harfbuzz_positions(self):
        output = self.invoke('drifts')
        self.assertNotIn('positioning', output['shaping'])
        run = output['pages'][0]['runs'][0]
        self.assertEqual(run['widthSP'], 1513883)
        self.assertEqual([g['xSP'] for g in run['glyphs']],
                         [0, 363725, 619971, 801506, 1001391, 1255671])

    def test_xetex_uses_accumulated_design_units(self):
        # XeTeX 0.999996, fontspec 2.9e, \XeTeXgenerateactualtext=1,
        # the bundled cmunrm.otf at 10 pt and 13.0023 pt.
        for size, text, width, ids, positions in [
            (655360, 'drifts', 1513882, [69, 83, 74, 71, 85, 84],
             [0, 363725, 619971, 801505, 1001390, 1255670]),
            (852119, 'drifts', 1968395, [69, 83, 74, 71, 85, 84],
             [0, 472926, 806105, 1042142, 1302038, 1632660]),
            (852119, 'AVATAR', 3468125, [34, 55, 34, 53, 34, 51],
             [0, 544504, 1089008, 1657371, 2201876, 2840965]),
            (655360, 'office', 1455555, [80, 2234, 68, 70],
             [0, 327680, 873595, 1164575]),
            (852119, 'q' + '\u0301', 449067, [82, 683], [0, 371524]),
        ]:
            with self.subTest(text=text, size=size):
                output = self.invoke(text, '--xetex-positions', '--size-sp', str(size))
                self.assertEqual(output['shaping']['positioning'], 'xetex')
                self.assertEqual(output['fonts'][0]['sizeSP'], size)
                self.assertEqual(output['maximumWidthSP'], width)
                run = output['pages'][0]['runs'][0]
                self.assertEqual((run['actualText'], run['widthSP']), (text, width))
                self.assertEqual(run['glyphs'], [
                    {'id': i, 'xSP': x, 'ySP': 0} for i, x in zip(ids, positions)
                ])

    def test_features_and_clusters_survive_positioning(self):
        args = ('--feature', 'liga=0')
        old = self.invoke('office', *args)
        new = self.invoke('office', *args, '--xetex-positions')
        self.assertEqual(new['shaping']['utf8Clusters'], list(range(6)))
        self.assertEqual({k: v for k, v in new['shaping'].items() if k != 'positioning'},
                         old['shaping'])
        ligature = self.invoke('office', '--xetex-positions')
        self.assertEqual(ligature['shaping']['utf8Clusters'], [0, 1, 4, 5])

    def test_combining_marks_above_and_below_the_baseline(self):
        for text, clusters, marks, default_y, xetex_y in [
            ('éq\u0323x', [0, 2, 2, 5], [(714, 531497)], 138281, 138281),
            ('T\u0301X\u0302', [0, 0, 3, 3], [(683, 363069), (684, 883425)], -168428, -168427),
        ]:
            for flags, y in [((), default_y), (('--xetex-positions',), xetex_y)]:
                with self.subTest(text=text, flags=flags):
                    result = self.invoke(text, *flags)
                    self.assertEqual(result['shaping']['utf8Clusters'], clusters)
                    glyphs = result['pages'][0]['runs'][0]['glyphs']
                    self.assertEqual([(g['id'], g['xSP'], g['ySP']) for g in glyphs if g['ySP']],
                                     [(glyph, x, y) for glyph, x in marks])

    def test_rtl_uses_the_selected_collection_face_and_scale(self):
        try:
            from fontTools.fontBuilder import FontBuilder
            from fontTools.pens.ttGlyphPen import TTGlyphPen
            from fontTools.ttLib import TTCollection
        except ImportError:
            self.skipTest('requires FontTools to create a two-face collection')

        def face(upem):
            builder = FontBuilder(upem, isTTF=True)
            names = ['.notdef', 'alef', 'bet']
            builder.setupGlyphOrder(names)
            builder.setupCharacterMap({0x05D0: 'alef', 0x05D1: 'bet'})
            builder.setupGlyf({name: TTGlyphPen(None).glyph() for name in names})
            builder.setupHorizontalMetrics({'.notdef': (500, 0), 'alef': (731, 0), 'bet': (911, 0)})
            builder.setupHorizontalHeader(ascent=800, descent=-200)
            builder.setupNameTable({'familyName': 'Test ' + str(upem), 'styleName': 'Regular'})
            builder.setupOS2()
            builder.setupPost()
            return builder.font

        with tempfile.TemporaryDirectory() as temp:
            path = Path(temp) / 'faces.ttc'
            collection = TTCollection()
            collection.fonts = [face(1000), face(2048)]
            collection.save(path)
            output = self.invoke('אב', '--face', '1', '--direction', 'rtl',
                                 '--xetex-positions', font=path, script='Hebr')
            self.assertEqual(output, self.invoke('אב', '--fa', '1', '--direction', 'rtl',
                                                  '--xetex-positions', font=path, script='Hebr'))
            self.assertEqual(output['fonts'][0]['faceIndex'], 1)
            self.assertEqual(output['shaping']['utf8Clusters'], [2, 0])
            [run] = output['pages'][0]['runs']
            self.assertEqual(run['actualText'], 'אב')
            # 10 pt / 2048 = 320 sp per design unit.
            self.assertEqual(run['widthSP'], (911 + 731) * 320)
            self.assertEqual(run['glyphs'], [dict(id=2, xSP=0, ySP=0),
                                              dict(id=1, xSP=911 * 320, ySP=0)])

    def test_pen_accumulation_crosses_the_single_precision_boundary(self):
        # XeTeX, cmunrm.otf at 0.5 pt, one hbox. Each W advances 1027
        # design units. The pen stops representing every integer.
        run = self.invoke('W' * 16380, '--xetex-positions', '--size-sp', '32768')['pages'][0]['runs'][0]
        self.assertEqual(len(run['glyphs']), 16380)
        self.assertEqual(run['glyphs'][-1]['xSP'], 551199552)
        self.assertEqual(run['widthSP'], 551233280)

    def test_invalid_design_scale_cannot_use_a_substitute(self):
        data = bytearray(FONT.read_bytes())
        count = int.from_bytes(data[4:6], 'big')
        index = next(i for i in range(12, 12 + 16 * count, 16) if data[i:i+4] == b'head')
        head = int.from_bytes(data[index+8:index+12], 'big')
        self.assertEqual(data[head+18:head+20], (1000).to_bytes(2, 'big'))
        with tempfile.TemporaryDirectory() as temp:
            path = Path(temp) / 'invalid.otf'
            for value in [8, 16385]:
                data[head+18:head+20] = value.to_bytes(2, 'big')
                path.write_bytes(data)
                error = self.invoke('A', '--xetex-positions', font=path, failure=True)
                self.assertIn('unitsPerEm', error)
            data[head+18:head+20] = (1000).to_bytes(2, 'big')
            for tag, length in [(b'head', 19), (b'head', 0), (b'absn', 54)]:
                with self.subTest(tag=tag, head_length=length):
                    data[index:index+4] = tag
                    data[index+12:index+16] = length.to_bytes(4, 'big')
                    path.write_bytes(data)
                    error = self.invoke('A', '--xetex-positions', font=path, failure=True)
                    self.assertIn('Missing OpenType unitsPerEm', error)

    def test_converted_width_must_fit_xdv(self):
        message = self.invoke('WWW', '--size-sp', '2147483647', '--xetex-positions', failure=True)
        self.assertIn('XDV field range', message)


@unittest.skipUnless(HAS_ICU and ctypes.util.find_library('harfbuzz'),
                     'requires the optional ICU and HarfBuzz libraries')
class FontFallbackTests(unittest.TestCase):
    invoke = HarfBuzzRunTests.invoke

    def setUp(self):
        try:
            from fontTools.fontBuilder import FontBuilder
            from fontTools.pens.ttGlyphPen import TTGlyphPen
        except ImportError:
            self.skipTest('requires FontTools to create the test fonts')
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)

        def make(name, characters, upem, width):
            path = Path(temp.name) / (name + '.ttf')
            builder = FontBuilder(upem, isTTF=True)
            cmap = {ord(c): 'g' + str(ord(c)) for c in characters}
            names = ['.notdef', *cmap.values()]
            builder.setupGlyphOrder(names)
            builder.setupCharacterMap(cmap)
            builder.setupGlyf({n: TTGlyphPen(None).glyph() for n in names})
            builder.setupHorizontalMetrics({n: (width, 0) for n in names})
            builder.setupHorizontalHeader(ascent=800, descent=-200)
            builder.setupNameTable({'familyName': name, 'styleName': 'Regular'})
            builder.setupOS2()
            builder.setupPost()
            builder.save(path)
            return path

        self.main = make('Primary', 'ABx12א👩', 2048, 500)
        self.first = make('First', 'x⃗אבג𝔸👩💻', 1024, 300)
        self.second = make('Second', 'אבג𝔸⃗', 2048, 700)
        self.make = make

    def shape(self, text, *fonts, direction='auto', **kwargs):
        args = ['--direction', direction, '--xetex-positions']
        for font in fonts:
            args.extend(['--fallback-font', font])
        return self.invoke(text, *args, font=self.main, **kwargs)

    def wrap(self, text, width, *fonts, args=(), font=None, failure=False):
        options = ['--direction', 'auto', '--xetex-positions', '--wrap-sp', str(width)]
        for fallback in fonts:
            options.extend(['--fallback-font', fallback])
        return self.invoke(text, *options, *args, font=font or self.main, script=None, failure=failure)

    @requires_paragraph
    def test_line_fit_uses_fallback_advances_and_paragraph_levels(self):
        # The second line starts with Hebrew when three words do not fit.
        # Its base direction still comes from the first word on line one.
        for width, first, other, advances, lengths, order, x in [
            (576000, self.first, self.second, [576000, 160000], [7, 1], [0, 5, 2, 8], [0, 176000, 384000, 0]),
            (575999, self.first, self.second, [368000, 368000], [4, 4], [0, 2, 5, 8], [0, 176000, 0, 208000]),
            (576000, self.second, self.first, [400000, 400000], [4, 4], [0, 2, 5, 8], [0, 176000, 0, 240000]),
        ]:
            with self.subTest(width=width, first=first.name):
                result = self.wrap('A ב ג B', width, first, other, args=('--space-sp', '16000'))
                sh = result['shaping']
                p = sh['paragraph']
                self.assertEqual((p['baseLevel'], p['widthSP'], p['baselineSkipSP']), (0, width, 786432))
                self.assertEqual([line['utf8Length'] for line in p['lines']], lengths)
                self.assertEqual([line['widthSP'] for line in p['lines']], advances)
                self.assertEqual(sh['utf8Clusters'], order)
                runs = result['pages'][0]['runs']
                self.assertEqual([r['xSP'] for r in runs], x)
                self.assertEqual([r['fontID'] for r in runs], [0, 1, 1, 0])
                for line in p['lines']:
                    i = line['firstRun']
                    for run in runs[i:i+line['runCount']]:
                        self.assertEqual(run['ySP'], line['ySP'])
                        self.assertEqual(run['glyphs'][0]['ySP'], line['ySP'])
                        self.assertEqual(run['glyphs'][0]['xSP'], run['xSP'])
                self.assertEqual(result['maximumWidthSP'], max(advances))
                self.assertEqual(result['maximumHeightSP'], 655360 + 786432)
        rtl = self.wrap('A ב ג B', 576000, self.first,
                        args=('--space-sp', '16000', '--paragraph-direction', 'rtl'))
        self.assertEqual(rtl['shaping']['paragraph']['baseLevel'], 1)
        self.assertEqual(rtl['shaping']['utf8Clusters'], [5, 2, 0, 8])

    @requires_paragraph
    def test_original_bytes_and_clusters_across_spaces_and_lines(self):
        text = '\t א  A\r\n 𝔸\t x⃗ \n'
        out = self.wrap(text, 380000, self.first, args=('--space-sp', '16000', '--baseline-skip-sp', '765431'))
        sh = out['shaping']
        self.assertEqual(sh['uncoveredClusters'], [])
        self.assertEqual(sh['utf8Clusters'], [6, 2, 10, 16, 16])
        p = sh['paragraph']
        self.assertEqual((p['text'], p['baseLevel']), (text, 1))
        self.assertEqual([(r['utf8Start'], r['utf8Length'], r['ySP'], r['firstRun'], r['runCount'])
                          for r in p['lines']], [(2, 5, 0, 0, 2), (10, 4, 765431, 2, 1), (16, 4, 1530862, 3, 1)])
        self.assertEqual([r['actualText'] for r in out['pages'][0]['runs']], ['A', 'א', '𝔸', 'x⃗'])
        self.assertEqual(out['maximumHeightSP'], 2186222)
        for sep in ('\r', '\n', '\r\n', '\t', ' '):
            value = 'A' + sep + '\u0301B'
            lines = self.wrap(value, 160000)['shaping']['paragraph']['lines']
            if sep == ' ':
                self.assertEqual(len(lines), 1)
                self.assertGreater(lines[0]['overflowSP'], 0)
            else:
                self.assertEqual([line['utf8Start'] for line in lines], [0, 1 + len(sep)])
        incomplete = self.wrap('AA 🧪', 160000)
        self.assertEqual(incomplete['shaping']['uncoveredClusters'], [dict(utf8Start=3, utf8Length=4)])
        self.assertEqual(incomplete['shaping']['paragraph']['lines'][0]['overflowSP'], 160000)

    @requires_paragraph
    def test_prepend_character_before_a_gap(self):
        # The alternative has the Prepend character but no space.
        # The gap should not participate in the coverage check.
        prefix = '\u06dd'
        face = self.make('Prefix', prefix, 2048, 500)
        for gap in (' ', '  ', '\n'):
            out = self.wrap('A' + prefix + gap + 'B', 1, face)
            sh = out['shaping']
            self.assertEqual([line['utf8Start'] for line in sh['paragraph']['lines']], [0, 3 + len(gap)])
            self.assertEqual(sh['uncoveredClusters'], [])
            self.assertEqual([r['fontID'] for r in sh['fontRuns']], [0, 1, 0])
        trimmed = self.wrap('A' + prefix + ' ', 1, face)
        [line] = trimmed['shaping']['paragraph']['lines']
        self.assertEqual((line['utf8Length'], line['widthSP']), (3, 320000))
        for extension in ['\u0301', '\u200c', '\u200d']:
            text = 'A' + prefix + ' ' + extension + 'B'
            wrapped = self.wrap(text, 1, face)
            [line] = wrapped['shaping']['paragraph']['lines']
            self.assertEqual(line['utf8Length'], len(text.encode()))
        # Unwrapped fallback retains ICU's whole Prepend + space cluster.
        before = self.shape('A' + prefix + ' B', face)
        self.assertEqual(before['shaping']['uncoveredClusters'], [dict(utf8Start=1, utf8Length=3)])

    @requires_paragraph
    def test_line_end_whitespace_can_change_width_by_one_sp(self):
        from fontTools.ttLib import TTFont
        font = self.make('Odd', 'aر\u2001', 2048, 989)
        with TTFont(font) as f:
            for c, width in [('a', 1255), ('\u2001', 2048)]:
                f['hmtx'].metrics[f.getBestCmap()[ord(c)]] = (width, 0)
            f.save(font)
        # The RTL segment including U+2001 measures 971842 sp in the
        # paragraph and 971841 sp when L1 moves the space to base level.
        for text, target, expected in [
            ('a ر\u2001 ر', 1389442, [1389442, 316480]),
            ('a ر\u2001 ر', 1389441, [401601, 1304322]),
            ('a ر\u2001 \u2001 ر', 2060803, [2060803, 316480]),
        ]:
            with self.subTest(text=text, target=target):
                out = self.wrap(text, target, font=font, args=('--space-sp', '16000', '--size-sp', '655361'))
                self.assertEqual([r['widthSP'] for r in out['shaping']['paragraph']['lines']], expected)

    @requires_paragraph
    def test_reset_suffix_can_cross_a_word_space(self):
        from fontTools.ttLib import TTFont
        font = self.make('Split', '0\u2008\u3000 ', 2048, 1000)
        with TTFont(font) as f:
            for c, width in [('0', 1303), ('\u2008', 651), ('\u3000', 2048)]:
                f['hmtx'].metrics[f.getBestCmap()[ord(c)]] = (width, 0)
            f.save(font)
        # At 7 sp the digit and U+2008 together round to 7 sp.
        # The prior word space can separate them, giving 4 + 2 sp.
        for width, expected in [(6678, [3340, 3340]), (6679, [6679, 0])]:
            out = self.wrap('\u3000\n\u202e\n0\u2008 \u061c', width, font=font,
                            args=('--paragraph-direction', 'ltr', '--size-sp', '7', '--space-sp', '3333'))
            self.assertEqual([r['widthSP'] for r in out['shaping']['paragraph']['lines']], expected)

    @requires_paragraph
    def test_paragraph_direction_without_strong_characters(self):
        for args, expected in [(('--script', 'Arab'), 1),
                               (('--script', 'Arab', '--paragraph-direction', 'ltr'), 0),
                               (('--script', 'Latn'), 0)]:
            result = self.wrap('1 2', 1, args=args)
            self.assertEqual(result['shaping']['paragraph']['baseLevel'], expected)
            self.assertEqual(result['shaping']['utf8Clusters'], [0, 2])

    @requires_paragraph
    def test_visual_run_limit_before_line_breaks(self):
        # Even if each line would have just one run, ordering the
        # complete paragraph must handle the intervening RTL gaps.
        args = ('--paragraph-direction', 'rtl')
        exact = self.wrap('1 ' * 512, 1, args=args)
        self.assertEqual(len(exact['shaping']['paragraph']['lines']), 512)
        message = self.wrap('1 ' * 513, 1, args=args, failure=True)
        self.assertIn('1024 visual runs before wrapping', message)
        ltr = self.wrap('1 ' * 513, 1, args=('--paragraph-direction', 'ltr'))
        self.assertEqual(len(ltr['shaping']['paragraph']['lines']), 513)

    @requires_paragraph
    def test_paragraph_limits_and_diagnostics(self):
        for text, width, args, message in [
            ('  \r\n', 1, (), 'at least one word'),
            ('A\u2028B', 1, (), 'separators'),
            ('A\vB', 1, (), 'ASCII controls'),
            ('A', 0, (), 'Invalid paragraph'),
            ('A', 2147483648, (), 'Invalid paragraph'),
            ('A B', 1, ('--space-sp', '-1'), 'Invalid paragraph'),
            ('A B', 1, ('--baseline-skip-sp', '0'), 'Invalid paragraph'),
            ('A B', 1, ('--baseline-skip-sp', '2147483647'), 'Paragraph height'),
            ('A ' * 1025, 1, (), '1024 font runs'),
            ('Aא' * 513, 1, (), '1024 visual runs'),
        ]:
            with self.subTest(n=len(text), width=width, args=args):
                self.assertIn(message, self.wrap(text, width, args=args, failure=True))
        self.assertIn('--direction auto', self.invoke('A', '--wrap-sp', '1', failure=True))
        self.assertIn('require --wrap-sp', self.invoke('A', '--space-sp', '1', failure=True))
        exact = self.wrap('A ' * 1024, 160000)
        self.assertEqual(len(exact['shaping']['paragraph']['lines']), 1024)
        self.assertEqual(exact['shaping']['paragraph']['spaceSP'], 218453)
        self.assertEqual(self.wrap('A B', 320000, args=('--space-sp', '0'))['maximumWidthSP'], 320000)

    def test_priority_supplementary_offsets_and_per_face_scale(self):
        for fonts, width in [((self.first, self.second), 192000), ((self.second, self.first), 224000)]:
            with self.subTest(first=fonts[0].name):
                result = self.shape('A𝔸B', *fonts)
                self.assertEqual(result['shaping']['uncoveredClusters'], [])
                self.assertEqual(result['shaping']['utf8Clusters'], [0, 1, 5])
                self.assertEqual(result['shaping']['fontRuns'], [
                    dict(utf8Start=0, utf8Length=1, fontID=0),
                    dict(utf8Start=1, utf8Length=4, fontID=1),
                    dict(utf8Start=5, utf8Length=1, fontID=0),
                ])
                [page] = result['pages']
                self.assertEqual(page['order'], ['run'] * 3)
                self.assertEqual([r['widthSP'] for r in page['runs']], [160000, width, 160000])
                self.assertEqual([r['glyphs'][0]['xSP'] for r in page['runs']],
                                 [0, 160000, 160000 + width])
                self.assertEqual(result['maximumWidthSP'], 320000 + width)

    def test_whole_graphemes_and_nominal_coverage(self):
        # The second face has the mark but lacks x. The first covers
        # both. The ZWJ in the final cluster needs no nominal glyph.
        for text in ['x⃗', '👩\u200d💻']:
            with self.subTest(text=text):
                result = self.shape(text, self.second, self.first)
                [run] = result['pages'][0]['runs']
                self.assertEqual((run['fontID'], run['actualText']), (2, text))
                self.assertEqual(result['shaping']['uncoveredClusters'], [])
        result = self.shape('Ax⃗🧪B', self.second)
        [run] = result['pages'][0]['runs']
        self.assertEqual((run['actualText'], run['fontID']), ('Ax⃗🧪B', 0))
        self.assertEqual(result['shaping']['uncoveredClusters'], [
            dict(utf8Start=1, utf8Length=4), dict(utf8Start=5, utf8Length=4),
        ])
        self.assertIn(0, [g['id'] for g in run['glyphs']])

    def test_mixed_visual_order_and_font_changes_inside_rtl(self):
        text = 'Aאב12גB'
        result = self.shape(text, self.first)
        runs = result['pages'][0]['runs']
        self.assertEqual([(r['actualText'], r['fontID']) for r in runs],
                         [('A', 0), ('ג', 1), ('12', 0), ('ב', 1), ('א', 0), ('B', 0)])
        self.assertEqual(result['shaping']['utf8Clusters'], [0, 7, 5, 6, 3, 1, 9])
        # An unused candidate must not split the original XDV record.
        before = self.shape('Aא12B')
        after = self.shape('Aא12B', self.first)
        self.assertEqual(after['pages'], before['pages'])

    def test_invisible_clusters_do_not_split_a_fallback_run(self):
        for text in ('ב\u200fג', '\u2060בג', 'בג\u00ad', '\ufeff\u200fב\u2060ג\u200f'):
            with self.subTest(text=text):
                result = self.shape(text, self.first)
                self.assertEqual(result['shaping']['uncoveredClusters'], [])
                self.assertEqual(result['shaping']['fontRuns'], [
                    dict(utf8Start=0, utf8Length=len(text.encode()), fontID=1),
                ])
                [run] = result['pages'][0]['runs']
                direct = self.invoke(text, '--direction', 'auto', '--xetex-positions', font=self.first)
                self.assertEqual(dict(run, fontID=0), direct['pages'][0]['runs'][0])
        # Check the logical spans independently of visual reordering.
        text = '\u2060💻A\u2060ב'
        result = self.shape(text, self.first, direction='ltr')
        self.assertEqual(result['shaping']['uncoveredClusters'], [])
        self.assertEqual(result['shaping']['fontRuns'], [
            dict(utf8Start=0, utf8Length=7, fontID=1),
            dict(utf8Start=7, utf8Length=4, fontID=0),
            dict(utf8Start=11, utf8Length=2, fontID=1),
        ])
        # The control can be in a different visual run from A. Its font
        # and logical position still come from the same assignment.
        mixed = self.shape(text, self.first)
        parts = sorted((s['utf8Start'], s['fontID'], r['actualText'])
                       for s, r in zip(mixed['shaping']['fontRuns'], mixed['pages'][0]['runs']))
        self.assertEqual(''.join(t for _, _, t in parts), text)
        self.assertEqual([i for _, i, t in parts for _ in t], [1, 1, 0, 0, 1])
        result = self.shape('\u200f🦉', self.first)
        self.assertEqual(result['shaping']['uncoveredClusters'], [dict(utf8Start=3, utf8Length=4)])
        result = self.invoke('\u200f\u2060', '--xetex-positions', '--fallback-font', self.first)
        self.assertEqual(result['shaping']['fontRuns'], [dict(utf8Start=0, utf8Length=6, fontID=0)])

    def test_fallback_limits_and_diagnostics(self):
        message = self.invoke('A', '--fallback-font', self.first, failure=True)
        self.assertIn('--xetex-positions', message)
        self.assertIn('8 fallback fonts', self.shape('A', *([self.first] * 9), failure=True))
        self.assertIn('1024 font runs', self.shape('A𝔸' * 513, self.first, failure=True))
        self.assertIn('font file', self.shape('A', self.first.with_suffix('.absent'), failure=True))
        # Each font width fits independently. Their sum does not.
        error = self.invoke('AAAA𝔸', '--xetex-positions', '--fallback-font', self.first,
                            '--size-sp', '2147483647', font=self.main, failure=True)
        self.assertIn('XDV field range', error)

    def test_ignorable_characters_that_require_a_glyph(self):
        fillers = '\u115f\u1160\u180f\u3164\uffa0\U0001bca0\U0001bca1\U0001bca2\U0001bca3'
        covered = self.make('Fillers', 'A' + fillers, 1024, 500)
        for ch in fillers:
            with self.subTest(code=hex(ord(ch))):
                # FVS4 is part of the preceding grapheme. A covering
                # face for the whole cluster must include the A as well.
                prefix = 'A' if ch == '\u180f' else ''
                text = prefix + ch
                result = self.shape(text, covered, script=None)
                self.assertEqual(result['shaping']['uncoveredClusters'], [])
                [run] = result['pages'][0]['runs']
                self.assertEqual(run['fontID'], 1)
                self.assertNotIn(0, [g['id'] for g in run['glyphs']])
                missing = self.shape(text, self.first, script=None)
                self.assertEqual(missing['shaping']['uncoveredClusters'], [
                    dict(utf8Start=0, utf8Length=len(text.encode())),
                ])

    def test_combined_file_and_output_limits(self):
        # Neither the visual nor the font partition exceeds the limit,
        # but their intersection has 1,025 runs.
        text = 'Aא𝔸' * 341 + 'A'
        result = self.shape(text, self.first)
        self.assertEqual(len(result['shaping']['fontRuns']), 1024)
        self.assertIn('1024 font runs',
                      self.shape(text + 'א', self.first, failure=True))
        with tempfile.TemporaryDirectory() as temp:
            # A single sparse file at the size limit. The aggregate
            # check must run before the helper tries to load either font.
            path = Path(temp) / 'limit.ttf'
            with path.open('wb') as f:
                f.truncate(128 * 1024 * 1024)
            self.assertIn('Combined font size', self.shape('A', path, failure=True))


if __name__ == '__main__':
    unittest.main()
