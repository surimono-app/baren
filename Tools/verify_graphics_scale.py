#!/usr/bin/env python3
"""Read original dvips graphicx scopes with rational arithmetic and compare the physical page."""
import argparse
from fractions import Fraction
import hashlib
import json
from pathlib import Path
import re
import struct
from tempfile import TemporaryDirectory

from compare_tex_document import PhysicalDVI, ROOT, sha
from dvi_paths import nominal, verify_vector_export
from serve_playground import reference_runtime
from verify_expl_quarks import observed, original
from verify_graphics_drivers import check, check_portable, execute
from verify_graphics_rotation import geometry, PAPER

FIXTURES = ROOT / 'Tests/Fixtures/graphics-scale'


def rounded(q):
    """Nearest scaled point, ties away from zero. No binary float intermediates."""
    return int(q + (-1 if q < 0 else 1) * Fraction(1, 2))


class ScaledDVI(PhysicalDVI):
    def __init__(self, file, dist, media=None):
        def resolve(name, ext):
            return next((dist/'fonts'/ext).rglob(name+'.'+ext), None)
        super().__init__(file.read_bytes(), media[0] if media else PAPER, resolve, page_media=media)
        self.scopes = []
        self.factors = []
        self.ink = [0, 0, 0]

    def begin(self):
        if self.scopes:
            self.reject('graphics state at page break')
        if self.page_media is not None:
            if len(self.pages) >= len(self.page_media):
                self.reject('missing media')
            self.paper = self.page_media[len(self.pages)]
        super().begin()

    def color_special(self, payload):
        words = payload.split()[1:]
        if words == [b'pop'] and self.color_stack:
            self.ink = self.color_stack.pop()
            return
        if words[:1] == [b'push']:
            self.color_stack.append(self.ink)
            words = words[1:]
        if words == [b'Black']:
            self.ink = [0, 0, 0]
            return
        if not words or len(words) != {b'gray':2, b'rgb':4}.get(words[0]):
            self.reject('expected ordinary gray or RGB')
        values = [struct.unpack('>f', struct.pack('>f', float(t)))[0] for t in words[1:]]
        if not all(0 <= v <= 1 for v in values):
            self.reject('invalid channel')
        self.ink = values * 3 if len(values) == 1 else values

    def special(self, payload):
        text = b' '.join(payload.split())
        point = self.position()
        if text == b'ps: currentpoint grestore moveto':
            if not self.scopes or self.scopes.pop()[0] != 'rotate':
                self.reject('mismatched angle')
            return
        turn = re.fullmatch(rb'ps: gsave currentpoint currentpoint translate ([+-]?\d+(?:\.0*)?) '
                            rb'neg rotate neg exch neg exch translate', text)
        if turn:
            angle = Fraction(turn[1].decode('ascii'))
            if angle % 90:
                self.reject('not a quarter turn')
            self.scopes.append(('rotate', point, (angle // 90) % 4))
            return
        factor = rb'(\+?(?:\d+(?:\.\d*)?|\.\d+))'
        head = rb'ps: currentpoint currentpoint translate '
        tail = rb' scale neg exch neg exch translate'
        begin = re.fullmatch(head + factor + b' ' + factor + tail, text)
        end = re.fullmatch(head + b'1 ' + factor + b' div 1 ' + factor + b' div' + tail, text)
        if not (begin or end):
            return super().special(payload)
        a, b = [Fraction(v.decode('ascii')) for v in (begin or end).groups()]
        if a <= 0 or a != b:
            self.reject('not a positive uniform scale')
        record = ('scale', point, a)
        if begin:
            self.scopes.append(record)
            self.factors.append((len(self.pages)+1, point, str(a)))
        elif not self.scopes or self.scopes.pop() != record:
            self.reject('mismatched inverse')

    def mark(self, kind, mark):
        x, y = mark['xSP'], mark['ySP']
        if kind == 'rules':
            w, h = mark['widthSP'], mark['heightSP']
        else:
            size, advance, quarters = mark['sizeSP'], mark['advanceSP'], 0
        for operation, (u, v), value in reversed(self.scopes):
            if operation == 'scale':
                x, y = u + value*(x-u), v + value*(y-v)
                if kind == 'rules':
                    w, h = value*w, value*h
                else:
                    size, advance = value*size, value*advance
            else:
                for _ in range(value):
                    x, y = u + y-v, v - (x-u)
                    if kind == 'rules':
                        y -= w
                        w, h = h, w
                    else:
                        quarters = (quarters+1) % 4
        mark.update(xSP=rounded(x), ySP=rounded(y))
        if kind == 'rules':
            mark.update(widthSP=rounded(w), heightSP=rounded(h))
        else:
            mark.update(sizeSP=rounded(size), advanceSP=rounded(advance), quarterTurns=quarters)
        mark['nominal'] = self.ink
        super().mark(kind, mark)
        mark['fillRGB'] = sum(int(channel * 255 + .5) << shift for channel, shift in zip(self.ink, (16,8,0)))

    def run(self):
        result = super().run()
        # LaTeX color may leave one outer default-black push active at EOF.
        if self.scopes or self.color_stack not in ([], [[0, 0, 0]]) or any(self.ink) or not self.factors:
            self.reject('incomplete scale observation')
        return result


def ink_geometry(pages):
    result = geometry(pages)
    for page, physical in zip(pages, result, strict=True):
        if page.get('paths') or page.get('anchors'):
            raise ValueError('Unexpected additional content in the scale fixture')
        for table in ('runs', 'rules'):
            for mark, target in zip(page[table], physical[table], strict=True):
                target['nominal'] = mark.get('nominal', nominal(mark, 'fillRGB'))
    return result


def verify(cli, wasm, dist, keep):
    frozen = json.loads((FIXTURES/'expected.json').read_bytes())
    for file, digest in frozen['sourceHashes'].items():
        check(sha(dist/file) == digest, 'Reference changed: ' + file)
    check(set(frozen['cases']) == {f.name for f in FIXTURES.glob('*.tex')}, 'Scale fixtures changed')
    rows = []
    if keep:
        keep.mkdir(parents=True, exist_ok=False)
    with TemporaryDirectory(prefix='baren-scale-') as tmp, reference_runtime(dist, bundled_fonts=False) as runtime:
        for name, expected in frozen['cases'].items():
            source = FIXTURES/name
            check(sha(source) == expected['sha256'], 'Fixture changed: ' + name)
            directory = (keep or Path(tmp))/source.stem
            reference = directory/'reference'
            result = original(source, runtime, reference, 'SCALE-BOX:')
            check(result == dict(exit=0, trace=expected['trace'], errors=[]), 'Original trace differs: ' + name)
            rejection = expected.get('diagnostic')
            if not rejection:
                importer = ScaledDVI(reference/(source.stem + '.dvi'), dist)
                pages = ink_geometry(importer.run())
                encoded = json.dumps(pages, sort_keys=True, separators=(',', ':')).encode()
                check(hashlib.sha256(encoded).hexdigest() == expected['geometrySHA256'], 'Original geometry changed')
                check(json.loads(json.dumps(importer.factors)) == expected['scopes'], 'Scale or origin changed')
                check(len(pages) == expected['pages'] and sum(len(p['runs']) for p in pages) == expected['glyphs']
                      and sum(len(p['rules']) for p in pages) == expected['rules'], 'Unexpected mark count')
            for engine, profile in [('latex','dvi'), ('pdflatex','standard')]:
                folder = directory/profile
                output = folder/'native'
                folder.mkdir()
                args = [source, '--texmf', dist, '--latex-engine', engine, '--font-profile', 'computer-modern']
                export = profile == 'dvi'
                native = execute([cli, 'build', *args, '--emit', 'json,dvi' if export else 'json', '-o', output])
                outputs = None
                row = dict(case=name, profile=profile, expectedDiagnostic=rejection)
                if rejection:
                    check(native.returncode == 1 and native.stderr.startswith(b'baren: ')
                          and rejection.encode() in native.stderr and not (output/'pages.json').exists(),
                          'Missing rejection: ' + name)
                else:
                    check(native.returncode == 0, repr(native.stderr[:300]))
                    doc = json.loads((output/'pages.json').read_bytes())
                    aux = json.loads((output/'current/auxiliary.json').read_bytes())
                    check(aux['status'] in ('stable','singlePass') and not aux['unresolved'], 'Non-terminal build')
                    check('dvips.def' in doc['inputs'] and 'pdftex.def' not in doc['inputs'], 'Unexpected driver')
                    check(ink_geometry(doc['pages']) == pages, 'Original geometry differs: ' + name)
                    check(observed(doc['messages'], 'SCALE-BOX:') == expected['trace'], 'Box trace differs: ' + name)
                    if export:
                        # Scaled fonts have their own TFM advances. The position
                        # of every subsequent glyph must still be exact.
                        path = output/'current/document.dvi'
                        check(verify_vector_export(path, doc, dist, reader=True) == 0, 'Unexpected paths')
                    outputs = doc, aux
                    row.update(pages=len(pages), originalGeometryEqual=True, checkedDVIExport=export)
                if wasm:
                    check_portable(cli, wasm, args, folder, engine, profile, native, outputs)
                    row['nativeWasmMatch'] = True
                rows.append(row)
    return dict(schema=1, nativeSHA256=sha(cli), wasmSHA256=sha(wasm) if wasm else None, cases=rows,
                frozenExpectationsSHA256=sha(FIXTURES/'expected.json'), allChecksPass=True)


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--cli', type=Path, required=True)
    parser.add_argument('--texmf-dist', type=Path, required=True)
    parser.add_argument('--wasm', type=Path)
    parser.add_argument('--keep', type=Path)
    args = parser.parse_args()
    print(json.dumps(verify(args.cli.resolve(), args.wasm.resolve() if args.wasm else None,
                            args.texmf_dist.resolve(), args.keep.resolve() if args.keep else None), indent=2))
