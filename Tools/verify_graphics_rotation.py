#!/usr/bin/env python3
"""Verify finite graphics rotations against original TeX DVI geometry.

The oracle decodes the exact dvips rotation specials from original TeX and
applies their integer matrices to glyph origins and rule corners. It compares
orientation explicitly, including the DVI re-export. This is not a pixel or
WebKit PDF acceptance test.
"""
import argparse
import copy
import json
from pathlib import Path
import subprocess
from tempfile import TemporaryDirectory

from compare_tex_document import PhysicalDVI, ROOT, sha
from serve_playground import reference_runtime
from verify_expl_quarks import observed, original

FIXTURES = ROOT / 'Tests/Fixtures/graphics-rotation'
PAPER = (40258437, 52099153)


class RotationDVI(PhysicalDVI):
    def __init__(self, path, dist):
        def resolve(name, extension):
            return next(dist.glob('fonts/' + extension + '/**/' + name + '.' + extension), None)
        super().__init__(path.read_bytes(), PAPER, resolve)
        self.matrix = (1, 0, 0, 1, 0, 0)
        self.rotation_stack = []
        self.quarters = 0

    def point(self, x, y):
        a, b, c, d, tx, ty = self.matrix
        return a * x + c * y + tx, b * x + d * y + ty

    def special(self, payload):
        words = payload.split()
        if words[:5] == [b'ps:', b'gsave', b'currentpoint', b'currentpoint', b'translate']:
            if len(words) != 13 or words[6:] != [b'neg', b'rotate', b'neg', b'exch', b'neg', b'exch', b'translate']:
                self.reject('unexpected original rotation protocol')
            angle = float(words[5])
            if angle % 90 or abs(angle) > 360000:
                self.reject('oracle supports only finite quarter turns')
            quarter = int(angle / 90) % 4
            cosine, sine = (1, 0, -1, 0)[quarter], (0, -1, 0, 1)[quarter]
            x, y = self.position()
            a, b, c, d, tx, ty = self.matrix
            self.rotation_stack.append((self.matrix, self.quarters))
            self.matrix = (a*cosine+c*sine, b*cosine+d*sine,
                           -a*sine+c*cosine, -b*sine+d*cosine,
                           tx+a*(x-cosine*x+sine*y)+c*(y-sine*x-cosine*y),
                           ty+b*(x-cosine*x+sine*y)+d*(y-sine*x-cosine*y))
            self.quarters = (self.quarters + quarter) % 4
            return
        if words == [b'ps:', b'currentpoint', b'grestore', b'moveto']:
            if not self.rotation_stack:
                self.reject('unmatched original rotation restore')
            self.matrix, self.quarters = self.rotation_stack.pop()
            return
        super().special(payload)

    def mark(self, kind, mark):
        if kind == 'runs':
            mark['xSP'], mark['ySP'] = self.point(mark['xSP'], mark['ySP'])
            if self.quarters:
                mark['quarterTurns'] = self.quarters
        elif kind == 'rules':
            x, y, width, height = (mark[k] for k in ('xSP', 'ySP', 'widthSP', 'heightSP'))
            corners = [self.point(x, y), self.point(x+width, y),
                       self.point(x, y+height), self.point(x+width, y+height)]
            xs, ys = zip(*corners)
            mark.update(xSP=min(xs), ySP=min(ys), widthSP=max(xs)-min(xs), heightSP=max(ys)-min(ys))
        super().mark(kind, mark)

    def run(self):
        pages = super().run()
        if self.rotation_stack:
            self.reject('unclosed original rotation scope')
        return pages


def geometry(pages):
    """Compare physical data, including axes; source/text labels are separate."""
    result = []
    for page in pages:
        runs = []
        for run in page['runs']:
            item = {key: run[key] for key in ('texFont', 'texSlot', 'sizeSP', 'xSP', 'ySP', 'advanceSP')}
            item.update(quarterTurns=run.get('quarterTurns', 0), fillRGB=run.get('fillRGB', 0))
            runs.append(item)
        rules = [{**{key: rule[key] for key in ('xSP', 'ySP', 'widthSP', 'heightSP')},
                  'fillRGB': rule.get('fillRGB', 0)} for rule in page['rules']]
        order = page.get('paintOrder')
        if order is None:
            order = ([{'kind': 'rule', 'index': i} for i in range(len(rules))]
                     + [{'kind': 'run', 'index': i} for i in range(len(runs))])
        result.append({'widthSP': page['widthSP'], 'heightSP': page['heightSP'],
                       'runs': runs, 'rules': rules, 'paintOrder': order})
    return result


def verify(cli, dist, wasm=None, keep=None):
    frozen = json.loads((FIXTURES / 'expected.json').read_bytes())
    for name, digest in frozen['reference']['sources'].items():
        if sha(dist / name) != digest:
            raise ValueError('Original source differs from frozen observation: ' + name)
    if {p.name for p in FIXTURES.glob('*.tex')} != set(frozen['cases']):
        raise ValueError('Fixture set differs from frozen observations')
    rows, seed = [], None
    with TemporaryDirectory(prefix='baren-rotation-') as temporary, reference_runtime(dist, bundled_fonts=False) as runtime:
        work = keep or Path(temporary)
        work.mkdir(parents=True, exist_ok=True)
        runtime[1]['max_print_line'] = '4096'
        for name, expected in frozen['cases'].items():
            source = FIXTURES / name
            if sha(source) != expected['sha256']:
                raise ValueError('Input differs from frozen observation: ' + name)
            directory = work / source.stem
            reference = original(source, runtime, directory / 'reference', 'ROTATION:')
            row = {'case': name, 'reference': reference,
                   'referenceMatchesFrozen': reference == {key: expected[key] for key in reference}}
            rejection = expected.get('nativeDiagnostic')
            if not rejection:
                reference_geometry = geometry(RotationDVI(directory / 'reference' / (source.stem + '.dvi'), dist).run())
                row['referenceGeometryMatchesFrozen'] = reference_geometry == expected['geometry']
            output = directory / 'native'
            native = subprocess.run([str(cli), 'build', str(source), '--texmf', str(dist),
                                     '--latex-engine', 'latex', '--font-profile', 'computer-modern',
                                     '--emit', 'json,dvi', '-o', str(output)], capture_output=True, text=True, timeout=45)
            row['nativeExit'] = native.returncode
            if rejection:
                row['nativeDiagnostic'] = native.stderr.strip()
                row['nativeMatchesExpected'] = native.returncode == 1 and rejection in native.stderr
            elif native.returncode == 0:
                document = json.loads((output / 'pages.json').read_bytes())
                row['nativeGeometry'] = geometry(document['pages'])
                row['nativeDVI'] = geometry(RotationDVI(output / 'current/document.dvi', dist).run())
                row['nativeTrace'] = observed(document['messages'], 'ROTATION:')
                row['nativeMatchesExpected'] = (row['nativeGeometry'] == reference_geometry
                                                and row['nativeDVI'] == reference_geometry
                                                and row['nativeTrace'] == expected['trace'])
            else:
                row.update(nativeMatchesExpected=False, nativeDiagnostic=native.stderr.strip())
            if wasm:
                path = directory / 'project.json'
                if rejection:
                    if seed is None:
                        raise ValueError('A successful fixture must supply boundary dependencies')
                    request = copy.deepcopy(seed)
                    old = request['entry']
                    for key in ('files', 'byteFiles', 'origins'):
                        request.get(key, {}).pop(old, None)
                    request['entry'] = name
                    request['files'][name] = source.read_text()
                    request.setdefault('origins', {})[name] = name
                    path.write_text(json.dumps(request))
                else:
                    request = subprocess.run([str(cli), 'project', str(source), '--texmf', str(dist),
                                              '--latex-engine', 'latex', '--font-profile', 'computer-modern'],
                                             capture_output=True, timeout=45, check=True)
                    path.write_bytes(request.stdout)
                    seed = json.loads(request.stdout)
                portable = subprocess.run(['node', str(ROOT / 'Tools/run_wasm.cjs'), '--full', str(path), str(wasm)],
                                          capture_output=True, text=True, timeout=45)
                if rejection:
                    row['wasmMatchesExpected'] = portable.returncode == 1 and rejection in portable.stdout + portable.stderr
                elif portable.returncode == 0 and native.returncode == 0:
                    value = json.loads(portable.stdout)
                    auxiliary = json.loads((output / 'current/auxiliary.json').read_bytes())
                    row['wasmMatchesExpected'] = value['document'] == document and value['auxiliary'] == auxiliary
                else:
                    row.update(wasmMatchesExpected=False, wasmDiagnostic=(portable.stdout + portable.stderr)[-2000:])
            row['allChecksPass'] = (row['referenceMatchesFrozen'] and row.get('referenceGeometryMatchesFrozen', True)
                                    and row['nativeMatchesExpected'] and row.get('wasmMatchesExpected', True))
            rows.append(row)
    return {'schema': 1, 'nativeSHA256': sha(cli), 'wasmSHA256': sha(wasm) if wasm else None,
            'frozenExpectationsSHA256': sha(FIXTURES / 'expected.json'), 'cases': rows,
            'allChecksPass': all(row['allChecksPass'] for row in rows),
            'scope': 'Orthogonal graphics/graphicx boxes: exact original DVI geometry and glyph direction, Native DVI re-export, and optional Native/Wasm parity. Pixel equality, WebKit PDF, general angles and lscape output routines are not accepted by this test.'}


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--cli', required=True, type=Path)
    parser.add_argument('--texmf-dist', required=True, type=Path)
    parser.add_argument('--wasm', type=Path)
    parser.add_argument('--keep', type=Path)
    args = parser.parse_args()
    report = verify(args.cli.resolve(), args.texmf_dist.resolve(),
                    args.wasm.resolve() if args.wasm else None, args.keep.resolve() if args.keep else None)
    print(json.dumps(report, indent=2))
    raise SystemExit(0 if report['allChecksPass'] else 1)
