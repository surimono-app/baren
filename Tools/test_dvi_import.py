import contextlib
import io
import os
from pathlib import Path
import re
import shutil
import struct
import subprocess
import sys
import tempfile
import unittest

sys.path.insert(0, str(Path(__file__).resolve().parent))
import dvi_import as dvi


TFM_DIR = Path(__file__).resolve().parents[1] / 'Sources/BarenCore/Resources'
PAPER = (360 * 65536, 180 * 65536)


def font_record(key=0, name=b'barenroman', size=655360):
    return bytes((243, key)) + struct.pack('>IIIBB', 0, size, 655360, 0, len(name)) + name


def synthetic(commands, stack=0, prefont=None, postfont=None, depth=1):
    if prefont is None:
        prefont = font_record()
    if postfont is None:
        postfont = prefont
    buf = bytearray((247, 2))
    units = struct.pack('>III', *dvi.STANDARD_UNITS)
    buf += units + b'\0' + prefont
    bop = len(buf)
    buf += bytes([139]) + bytes(40) + struct.pack('>i', -1)
    buf += commands + bytes([140])
    post = len(buf)
    buf += bytes([248]) + struct.pack('>i', bop) + units + struct.pack('>IIHH', 0, 0, stack, depth)
    buf += postfont + bytes([249]) + struct.pack('>iB', post, 2) + bytes([223]*4)
    return bytes(buf)


def page(data, origin=(0, 0)):
    return dvi.Importer(data, TFM_DIR, PAPER, origin).run()[0]


class DVIImportTests(unittest.TestCase):
    def test_tex_register_motion_and_set_vs_put(self):
        # w=-3, w0, x=8, x0; y=5, y0, z=-2, z0; save and restore.
        commands = bytes([171, 148, 253, 147, 153, 8, 152,
                          162, 5, 161, 167, 254, 166, 141, 143, 3, 157, 252,
                          133, 65, 142, 65, 133, 66])
        items = page(synthetic(commands, stack=1))['runs']
        self.assertEqual([(g['xSP'], g['ySP']) for g in items],
                         [(13, 2), (10, 6), (10+items[1]['advanceSP'], 6)])

    def test_put_and_nonpainted_set_rules(self):
        op = lambda code, height, width: bytes([code]) + struct.pack('>ii', height, width)
        commands = bytes([171]) + op(132, 0, 3) + op(132, 4, -10)
        commands += op(137, 4, 5) + op(132, 6, 7) + b'A'
        p = page(synthetic(commands))
        self.assertEqual(p['rules'], [
            {'xSP': -7, 'ySP': -4, 'widthSP': 5, 'heightSP': 4},
            {'xSP': -7, 'ySP': -6, 'widthSP': 7, 'heightSP': 6}])
        self.assertEqual(p['runs'][0]['xSP'], 0)
        self.assertEqual(p['paintOrder'], [{'kind': 'rule', 'index': 0},
                                            {'kind': 'rule', 'index': 1},
                                            {'kind': 'run', 'index': 0}])

    def test_pop_does_not_restore_font(self):
        fonts = font_record() + font_record(1, size=1310720)
        p = page(synthetic(bytes([171, 141, 172, 142, 65]), stack=1, prefont=fonts))
        self.assertEqual(p['runs'][0]['sizeSP'], 1310720)

    def test_invalid_documents_rejected(self):
        bad = [synthetic(bytes([65])), synthetic(bytes([142])), synthetic(bytes([141])),
               synthetic(bytes([171, 133, 128])), synthetic(bytes([239, 1, 32])),
               synthetic(bytes([171, 65]), depth=2),
               synthetic(bytes([172])),
               synthetic(bytes([171, 65]), postfont=b''),
               synthetic(bytes([171, 65]), postfont=font_record(size=1310720)),
               synthetic(b'', prefont=font_record(name=b'../font'))]
        valid = synthetic(bytes([171, 65]))
        bad += [valid[:-1], valid[:3], valid + b'X']
        for sample in bad:
            with self.subTest(sample=sample), self.assertRaises(dvi.DVIError):
                page(sample)

    def test_exact_latex_prologue_declaration_is_reported_without_io(self):
        declaration = b'header=l3backend-dvips.pro'
        special = bytes([239, len(declaration)]) + declaration
        importer = dvi.Importer(synthetic(special + special, prefont=b''), '/nonexistent',
                                PAPER, (0, 0))
        self.assertEqual(importer.run()[0]['runs'], [])
        self.assertEqual(len(importer.messages), 1)
        for payload in (b'header=../l3backend-dvips.pro', declaration + b' ', declaration[:-1] + b'X'):
            with self.subTest(payload=payload), self.assertRaises(dvi.DVIError):
                page(synthetic(bytes([239, len(payload)]) + payload))

    def test_empty_special_opcodes_preserve_position_order_and_stack(self):
        empty = lambda length_bytes: bytes([238 + length_bytes]) + bytes(length_bytes)
        commands = bytes([171, 133, 65, 143, 19, 157, 249]) + empty(1)
        commands += bytes([141, 143, 5]) + empty(2) + bytes([142]) + empty(3) + empty(4)
        p = page(synthetic(commands, stack=1), origin=(100, 200))
        self.assertEqual([(r['xSP'], r['ySP']) for r in p['rules']],
                         [(119, 193), (124, 193), (119, 193), (119, 193)])
        self.assertEqual(p['paintOrder'], [{'kind': 'run', 'index': 0}]
                         + [{'kind': 'rule', 'index': i} for i in range(4)])
        self.assertTrue(all(r['dviEmptySpecial'] == 'empty'
                            and r['widthSP'] == r['heightSP'] == 0 for r in p['rules']))

    def test_empty_special_does_not_accept_whitespace_or_unknown_payload(self):
        for payload in (b' ', b'\t', b'\0', b'unknown'):
            with self.subTest(payload=payload), self.assertRaises(dvi.DVIError):
                page(synthetic(bytes([239, len(payload)]) + payload))

    def test_truncated_inputs_have_controlled_errors(self):
        good = synthetic(bytes([171, 65]))
        for n in range(len(good)):
            with self.subTest(n=n), self.assertRaises(dvi.DVIError):
                page(good[:n])

    def test_used_metric_manifest_and_source_protection(self):
        with tempfile.TemporaryDirectory() as tmp:
            directory = Path(tmp)
            for name in ('cmcsc10','cmti10'):
                tfm = directory/(name+'.tfm')
                shutil.copyfile(TFM_DIR/tfm.name,tfm)
                original = tfm.read_bytes()
                font = font_record(name=name.encode())
                source = directory/(name+'.dvi')
                source.write_bytes(synthetic(bytes([171, 65]), prefont=font, postfont=font))
                document = dvi.read_document(source,directory,PAPER)
                self.assertEqual(document['inputs'],[source.name,tfm.name])
                with contextlib.redirect_stderr(io.StringIO()):
                    self.assertEqual(dvi.main([str(source),'--tfm-dir',str(directory),'-o',str(tfm)]),1)
                self.assertEqual(tfm.read_bytes(),original)

    def test_output_is_preserved_on_error(self):
        with tempfile.TemporaryDirectory() as root:
            source, target = (Path(root) / n for n in ('a.dvi', 'out.json'))
            source.write_bytes(b'broken')
            target.write_bytes(b'old')
            with contextlib.redirect_stderr(io.StringIO()):
                result = dvi.main([str(source), '--tfm-dir', str(TFM_DIR), '-o', str(target)])
            self.assertEqual(result, 1)
            self.assertEqual(target.read_bytes(), b'old')

    @unittest.skipUnless(shutil.which('pdftex'), 'TeX width oracle not installed')
    def test_all_fixture_advances_at_six_sizes_match_tex(self):
        _, _, widths = dvi.tfm_width_table((TFM_DIR / 'barenroman.tfm').read_bytes())
        sizes = (65536, 655360, 1122304, 8388609, 13115261, 134217727)
        lines = [r'\catcode123=1 \catcode125=2']
        for size in sizes:
            lines.append(fr'\font\ff=barenroman at {size}sp \ff')
            for slot in widths:
                lines.append(r'\setbox0=\hbox{\char' + str(slot)
                             + r'}\immediate\write16{ADV ' + f'{size} {slot} '
                             + r'\number\wd0}')
        lines.append(r'\end')
        with tempfile.TemporaryDirectory() as root:
            root = Path(root)
            (root / 'widths.tex').write_text('\n'.join(lines), encoding='ascii')
            env = dict(os.environ, TFMFONTS=str(TFM_DIR), MKTEXTFM='0')
            subprocess.run(['pdftex', '-ini', '-no-shell-escape', '-halt-on-error',
                            '-interaction=nonstopmode', 'widths.tex'], cwd=root, env=env,
                           stdout=subprocess.PIPE, stderr=subprocess.STDOUT, check=True, timeout=20)
            matches = re.findall(r'(?m)^ADV (\d+) (\d+) (-?\d+)', (root/'widths.log').read_text())
        self.assertEqual(len(matches), len(sizes) * len(widths))
        for size, slot, advance in matches:
            self.assertEqual(dvi.scale_fix_word(widths[int(slot)], int(size)), int(advance))

    @unittest.skipUnless(shutil.which('pdftex') and shutil.which('dvitype'),
                         'independent TeX and DVItype oracle not installed')
    def test_real_pdftex_and_dvitype_oracle(self):
        with tempfile.TemporaryDirectory() as root:
            root = Path(root)
            (root / 'ref.tex').write_text(
                r'''\catcode123=1 \catcode125=2 \pdfoutput=0
\font\demo=barenroman at 10pt \demo
\setbox0=\hbox{A}\message{BAREN-A=\number\wd0,\number\ht0}
\shipout\vbox{\hbox{AB\kern5pt C}\hrule width4pt height2pt depth0pt}
\shipout\hbox{Z}\end
''', encoding='ascii')
            env = dict(os.environ, TFMFONTS=str(TFM_DIR), MKTEXTFM='0', SOURCE_DATE_EPOCH='1735689600')
            subprocess.run(['pdftex', '-ini', '-no-shell-escape', '-halt-on-error',
                            '-interaction=nonstopmode', 'ref.tex'], cwd=root, env=env,
                           stdout=subprocess.PIPE, stderr=subprocess.STDOUT, check=True, timeout=20)
            trace = subprocess.run(['dvitype', '-output-level=4', 'ref.dvi'], cwd=root, env=env,
                                   capture_output=True, text=True, check=True, timeout=20).stdout
            doc = dvi.read_document(root / 'ref.dvi', TFM_DIR, PAPER, (0, 0))
            first, second = doc['pages']
            width_a, height_a = map(int, re.search(
                r'BAREN-A=(\d+),(\d+)', (root / 'ref.log').read_text()).groups())
            self.assertEqual(first['runs'][0]['advanceSP'], width_a)
            self.assertEqual(first['runs'][0]['ySP'], height_a)
            positions = [(chr(int(char)), int(h), int(advance))
                         for char, h, advance in re.findall(
                             r'setchar(\d+) h:=(-?\d+)\+(-?\d+)=', trace)]
            self.assertEqual([(g['text'], g['xSP'], g['advanceSP'])
                              for g in first['runs'] + second['runs']], positions)
            self.assertEqual(len(positions), 4)
            self.assertEqual(first['rules'][0]['widthSP'], 4 * 65536)
            self.assertEqual(first['rules'][0]['heightSP'], 2 * 65536)


if __name__ == '__main__':
    unittest.main()
