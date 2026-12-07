#!/usr/bin/env python3
"""Compile the original OT1 and T1 PSNFSS Times virtual fonts with bundled Termes or a local ps2pk35 font map."""
import argparse
import hashlib
import json
import os
import re
import subprocess
from dataclasses import dataclass
from pathlib import Path
from tempfile import TemporaryDirectory

from fontTools import agl
from fontTools.pens.transformPen import TransformPen
from fontTools.tfmLib import TFM
from fontTools.t1Lib import T1Font
from fontTools.ttLib import TTFont

from build_cm_glyph_assets import RES, ROOT, display_face

NAMES = ('ptmr7t', 'ptmri7t', 'ptmro7t', 'ptmrc7t', 'ptmb7t', 'ptmbi7t', 'ptmbo7t', 'ptmbc7t', 'ptmr8t', 'ptmri8t', 'ptmro8t', 'ptmrc8t', 'ptmb8t', 'ptmbi8t', 'ptmbo8t', 'ptmbc8t')
DISPLAY = 'BarenPSNFSSTimesDisplay.json'
MANIFEST = 'MANIFEST-BarenPSNFSSTimes.sha256'
FACES = {'Times-Roman': 'regular', 'Times-Italic': 'italic',
         'Times-Bold': 'bold', 'Times-BoldItalic': 'bolditalic'}


@dataclass(frozen=True)
class FontFamily:
    names: tuple
    directory: str
    face_names: dict
    outline_stem: str
    display_prefix: str
    display_file: str
    definitions: tuple


TIMES = FontFamily(NAMES, 'times', FACES, 'texgyretermes', 'BarenTermes', DISPLAY,
                   ('ot1ptm.fd', 't1ptm.fd'))


def encoding(path):
    source = re.sub(r'%[^\n]*', '', path.read_text('ascii'))
    names = re.findall(r'/([^\s/]+)', source.split('[', 1)[1].split(']', 1)[0])
    if len(names) != 256:
        raise ValueError(f'Expected a 256-slot encoding in {path}')
    return names


def vpl_tree(text):
    """Read the property list emitted by TeX Live vftovp, retaining nested MAP blocks."""
    stack = [[]]
    for token in re.findall(r'\(|\)|[^\s()]+', text):
        if token == '(':
            stack.append([])
        elif token == ')':
            node = stack.pop()
            stack[-1].append(node)
        else:
            stack[-1].append(token)
    if len(stack) != 1:
        raise ValueError('Unbalanced VPL')
    return stack[0]


class VirtualGlyph:
    def __init__(self, width):
        self.width = 1000 * width
        self.parts = []

    def draw(self, pen):
        for part, position in self.parts:
            if part is not None:
                part.draw(TransformPen(pen, position))
            else:
                x, y, w, h = position
                if w > 0 and h > 0:
                    pen.moveTo((x, y))
                    pen.lineTo((x+w, y))
                    pen.lineTo((x+w, y+h))
                    pen.lineTo((x, y+h))
                    pen.closePath()


class PhysicalFont:
    def __init__(self, name, scale, inputs, map_text, vector, tree, termes, family=TIMES):
        line, = [line for line in map_text.splitlines() if line.startswith(name+' ')]
        if termes is None:
            match = re.fullmatch(r'(\w+) ([\w-]+) "\s*(?:(\.[0-9]+) SlantFont )?TeXBase1Encoding ReEncodeFont" <8r.enc <(\w+\.pfb)\s*', line)
            if not match:
                raise ValueError(f'Unsupported ps2pk35 map entry: {line}')
            rel = 'fonts/type1/urw/' + family.directory + '/' + match[4]
            path = inputs[rel] = tree / rel
            font = T1Font(str(path))
            if font['FontName'] != match[2] or font['FontMatrix'] != [.001, 0, 0, .001, 0, 0]:
                raise ValueError(f'Unexpected Type 1 face or font matrix in {path.name}')
            self.glyphs = font.getGlyphSet()
            self.cmap = {}
            info = font['FontInfo']
            self.notice = info['Notice']
            self.license = dict(copyright_text=info['Copyright'], license_text=self.notice,
                                license_url='')
        else:
            match = re.fullmatch(r'(\w+) ([A-Za-z]+-[A-Za-z]+) "\s*(?:(\.[0-9]+) SlantFont )?TeXBase1Encoding ReEncodeFont" <8r.enc\s*', line)
            if not match or match[2] not in family.face_names:
                raise ValueError(f'Unsupported encoding or font transform in {line}')
            path = termes / (family.outline_stem + '-' + family.face_names[match[2]] + '.otf')
            inputs['tex-gyre/'+path.name] = path
            font = TTFont(path)
            if font['head'].unitsPerEm != 1000:
                raise ValueError('TeX Gyre outlines should have 1000 design units per em')
            self.glyphs = font.getGlyphSet()
            self.cmap = font.getBestCmap()
            self.license = dict(copyright_text=font['name'].getDebugName(0), license_text='GUST Font License',
                                license_url='https://tug.org/fonts/licenses/GUST-FONT-LICENSE.txt')
        raw = f'fonts/tfm/adobe/{family.directory}/{name}.tfm'
        inputs[raw] = tree/raw
        self.chars = TFM(str(tree/raw)).chars
        self.scale = scale
        self.slant = float(match[3] or 0)
        self.vector = vector

    def place(self, virtual, slot, x, y):
        name = self.vector[slot]
        if name not in self.glyphs:
            # Termes uses Unicode ligature names (f_i, f_l) in its CFF.
            char = agl.toUnicode(name)
            if len(char) != 1 or ord(char) not in self.cmap:
                raise ValueError(f'No TeX Gyre outline for 8r slot {slot} ({name})')
            name = self.cmap[ord(char)]
        if name == '.notdef':
            raise ValueError(f'Unassigned physical slot {slot}')
        transform = (self.scale, 0, self.slant*self.scale, self.scale, x, y)
        virtual.parts.append((self.glyphs[name], transform))
        return 1000 * self.scale * self.chars[slot]['width']


def build(tree, termes, target, family=TIMES):
    inputs = {}
    def source(relative):
        inputs[relative] = tree/relative
        return tree/relative
    ot1 = encoding(source('fonts/enc/dvips/base/7t.enc'))
    t1 = encoding(source('fonts/enc/dvips/base/ec.enc'))
    base = encoding(source('fonts/enc/dvips/base/8r.enc'))
    map_file = 'psnfss/psnfss.map' if termes is not None else 'tetex/ps2pk35.map'
    fontmap = source('fonts/map/dvips/' + map_file).read_text('ascii')
    notices = set()
    for definition in family.definitions:
        source('tex/latex/psnfss/' + definition)
    result = {}
    for name in family.names:
        cork = name.endswith('8t')
        vector = t1 if cork else ot1
        raw = source(f'fonts/tfm/adobe/{family.directory}/{name}.tfm')
        vf = source(f'fonts/vf/adobe/{family.directory}/{name}.vf')
        result_file = subprocess.run(['vftovp', '-charcode-format=octal', vf, raw], check=True,
                                     capture_output=True, text=True,
                                     env=dict(os.environ, TFMFONTS=str(tree/'fonts/tfm')+'//', LC_ALL='C'))
        chars = TFM(str(raw)).chars
        nodes = vpl_tree(result_file.stdout)
        fonts, glyphs, slots, missing = {}, {}, ['.notdef']*256, {}
        for node in (n for n in nodes if n[0] == 'MAPFONT'):
            prop = {n[0]: n[1:] for n in node[3:]}
            fonts[int(node[2])] = PhysicalFont(prop['FONTNAME'][0], float(prop['FONTAT'][1]),
                                               inputs, fontmap, base, tree, termes, family)
        for node in (n for n in nodes if n[0] == 'CHARACTER'):
            slot = int(node[2], 8)
            label = vector[slot] if cork else {138: 'Lslash', 170: 'lslash'}.get(slot, vector[slot])
            if cork and label in glyphs: label += '.slot' + str(slot)
            if label == '.notdef' or label in glyphs:
                raise ValueError(f'Missing or duplicate logical encoding label: {name}/{slot}')
            slots[slot] = label
            glyphs[label] = glyph = VirtualGlyph(chars[slot]['width'])
            program, = (n[1:] for n in node[3:] if n[0] == 'MAP')
            current = min(fonts)
            x = y = 0.0
            positions = []
            for op, *args in program:
                if op == 'SETCHAR' and args[0] == 'O':
                    x += fonts[current].place(glyph, int(args[1], 8), x, y)
                elif op == 'SELECTFONT' and args[0] == 'D':
                    current = int(args[1])
                elif op == 'MOVERIGHT' and args[0] == 'R':
                    x += 1000*float(args[1])
                elif op == 'MOVEDOWN' and args[0] == 'R':
                    y -= 1000*float(args[1])
                elif op == 'PUSH' and not args:
                    positions.append((x, y))
                elif op == 'POP' and not args and positions:
                    # DVI push/pop restores positions, not the selected font.
                    x, y = positions.pop()
                elif op == 'SETRULE' and args[::2] == ['R', 'R']:
                    height, width = 1000*float(args[1]), 1000*float(args[3])
                    glyph.parts.append((None, (x, y, width, height)))
                    x += width
                elif op == 'SPECIAL' and args[:3] == ['Warning:', 'missing', 'glyph']:
                    missing[slot] = ' '.join(args)
                else:
                    raise ValueError(f'Unsupported VF operation in {name} slot {slot}: {op} {args}')
            if positions:
                raise ValueError(f'Unbalanced VF position stack in {name} slot {slot}')
        if {i for i, label in enumerate(slots) if label != '.notdef'} != chars.keys():
            raise ValueError(f'VF and TFM slots disagree for {name}')
        # Cork glyph names supply their own Unicode mapping. The "cmr" aliases
        # apply only to OT1; applying them to Cork would corrupt punctuation.
        physical = next(iter(fonts.values()))
        prefix = family.display_prefix if termes is not None else 'BarenLocalNimbus'
        aliases = {('t1pt', 23): ['\u200b'], ('t1pt', 26): ['\u0237'],
                   ('t1pt', 32): ['\u2423'], ('t1pt', 223): ['\u1e9e']} if cork else {}
        result[name] = display_face('t1pt' if cork else 'cmr', prefix + name, glyphs, slots, None, {}, {}, aliases,
                                    **physical.license)
        result[name]['upstreamWarnings'] = missing
        if termes is None:
            notices.update(face.notice for face in fonts.values())
        else:
            (target/raw.name).write_bytes(raw.read_bytes())
    if termes is None:
        outlines = {name: {'fonts': face['fonts'], 'paths': face['paths']} for name, face in result.items()}
        catalog = {'format': 'baren-ps2pk35-v1', 'faces': outlines, 'notice': '\n'.join(sorted(notices)),
                   'inputs': {key: hashlib.sha256(path.read_bytes()).hexdigest() for key, path in sorted(inputs.items())}}
        (target/'BarenLocalPS2PK35.json').write_text(json.dumps(catalog, separators=(',', ':'))+'\n')
    else:
        (target/family.display_file).write_text(json.dumps(result, separators=(',', ':'))+'\n')
    return ''.join(f'{hashlib.sha256(p.read_bytes()).hexdigest()}  {key}\n' for key, p in sorted(inputs.items()))


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--texmf-dist', type=Path, default=Path('/usr/share/texlive/texmf-dist'))
    face = parser.add_mutually_exclusive_group(required=True)
    face.add_argument('--ps2pk35-catalog', type=Path, metavar='FILE',
                      help='Generate an optional local print catalog from the ps2pk35 map and its Type 1 fonts')
    face.add_argument('--termes', type=Path, help='Directory containing the four original Termes OpenType faces')
    parser.add_argument('--check', action='store_true')
    parser.add_argument('--output', type=Path, default=RES)
    args = parser.parse_args()
    with TemporaryDirectory() as tmp:
        generated = Path(tmp)
        manifest = build(args.texmf_dist, args.termes, generated)
        if args.ps2pk35_catalog is not None:
            if args.check or args.output != RES:
                parser.error('--ps2pk35-catalog writes only FILE and cannot be combined with --check or --output')
            args.ps2pk35_catalog.write_bytes((generated/'BarenLocalPS2PK35.json').read_bytes())
            return
        manifest_path = ROOT/'Notices'/MANIFEST
        if args.check:
            if manifest_path.read_text() != manifest:
                raise SystemExit('Original PSNFSS/Termes inputs differ from recorded digests')
            for p in generated.iterdir():
                if p.read_bytes() != (args.output/p.name).read_bytes():
                    raise SystemExit('Rebuilt asset differs: '+p.name)
            print('Sixteen original TFMs and virtual-font outline catalogs match.')
        else:
            for p in generated.iterdir():
                (args.output/p.name).write_bytes(p.read_bytes())
            manifest_path.write_text(manifest)


if __name__ == '__main__':
    main()
