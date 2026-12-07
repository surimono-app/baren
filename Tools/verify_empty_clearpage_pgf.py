#!/usr/bin/env python3
"""Verify clear-page transport of PGF declarations and a finite driver probe.

Original TeX supplies the shipped declaration order, special positions, and
ordinary glyph/rule geometry. The Native/Wasm driver probe checks a single
fixed line; this report does not claim an arbitrary PostScript/PDF comparison.
"""
import argparse
import copy
import json
from pathlib import Path
import subprocess
from tempfile import TemporaryDirectory

from compare_tex_document import PhysicalDVI, ROOT, compare, sha
from dvi_import import DVIError, MAX_INPUT, read_limited
from serve_playground import reference_runtime
from verify_expl_quarks import observed, original

FIXTURES = ROOT / 'Tests/Fixtures/empty-clearpage-pgf'
PAPER = (40258437, 52099153)
DECLARATIONS = {
    b'! /pgf1{gsave exec 2 pgfw 0 0 moveto 8 0 lineto pgfstr grestore} bind def': (131564, 526254),
    b'! /pgf1{gsave exec 4 pgfw 0 0 moveto 4 0 lineto pgfstr grestore} bind def': (263127, 263127),
}
DRAWING = {b'ps: ', b'ps::[begin]', b'ps:: pgfo', b'ps:: {} pgf1', b'ps:: pgfc', b'ps::[end]'}


class DeclarationDVI(PhysicalDVI):
    """Record only these fixture declarations and their fixed line probe."""
    def __init__(self, data, dist):
        def resolve(name, extension):
            if name != 'cmr10':
                raise DVIError('Unexpected font in the fixed declaration probe: ' + name)
            if extension == 'vf':
                return None
            if extension != 'tfm':
                raise DVIError('Unexpected reference font resource')
            return dist / 'fonts/tfm/public/cm/cmr10.tfm'
        super().__init__(data, PAPER, resolve)
        self.declarations = []
        self.probe_origins = []
        self.specials = []

    def special(self, payload):
        if payload in DECLARATIONS or payload in DRAWING:
            self.specials.append(payload.decode('ascii'))
            if payload in DECLARATIONS:
                self.declarations.append(payload.decode('ascii'))
            if payload == b'ps: ':
                self.probe_origins.append(list(self.position()))
            return
        super().special(payload)


def reference_nodes(path, dist):
    importer = DeclarationDVI(read_limited(path, MAX_INPUT), dist)
    pages = importer.run()
    return {'shippedDeclarations': importer.declarations, 'probeOriginsSP': importer.probe_origins,
            'specials': importer.specials}, {'pages': pages}


def probe_matches(document, nodes):
    paths = [path for page in document['pages'] for path in page.get('paths', [])]
    origins = nodes['probeOriginsSP']
    if not origins:
        return not paths
    declarations = nodes['shippedDeclarations']
    if not declarations or len(origins) != 1 or len(paths) != 1:
        return False
    width, length = DECLARATIONS[declarations[-1].encode('ascii')]
    x, y = origins[0]
    return paths[0] == {
        'style': 'stroke', 'widthSP': width, 'lineCap': 0, 'lineJoin': 0,
        'miterLimit': 10, 'dashSP': [], 'dashPhaseSP': 0, 'clips': [],
        'segments': [{'kind': 'move', 'pointsSP': [x, y]},
                     {'kind': 'line', 'pointsSP': [x + length, y]}],
    }


def ordinary_geometry(document):
    value = copy.deepcopy(document)
    for page in value['pages']:
        page.pop('paths', None)
        if page.get('paintOrder') is not None:
            page['paintOrder'] = [step for step in page['paintOrder'] if step['kind'] != 'path']
    return value


def verify(cli, dist, wasm=None, keep=None):
    frozen = json.loads((FIXTURES / 'expected.json').read_bytes())
    for name, digest in frozen['reference']['sources'].items():
        if sha(dist / name) != digest:
            raise ValueError('Original source differs from frozen observations: ' + name)
    if {path.name for path in FIXTURES.glob('*.tex')} != set(frozen['cases']):
        raise ValueError('Fixture inputs and frozen observations differ')
    rows, seed = [], None
    with TemporaryDirectory(prefix='baren-clear-pgf-') as temporary, reference_runtime(dist, bundled_fonts=False) as runtime:
        work = keep or Path(temporary)
        work.mkdir(parents=True, exist_ok=True)
        runtime[1]['max_print_line'] = '4096'
        for name, expected in frozen['cases'].items():
            source = FIXTURES / name
            if sha(source) != expected['sha256']:
                raise ValueError('Input differs from frozen observation: ' + name)
            directory = work / source.stem
            ref = original(source, runtime, directory / 'reference', 'EMPTY-PGF:')
            nodes, geometry = reference_nodes(directory / 'reference' / (source.stem + '.dvi'), dist)
            row = {'case': name, 'reference': ref, 'referenceNodes': nodes,
                   'referenceMatchesFrozen': ref == {key: expected[key] for key in ref} and nodes == expected['nodes']}
            output = directory / 'out'
            native = subprocess.run([str(cli), 'build', str(source), '--texmf', str(dist),
                                     '--font-profile', 'computer-modern', '--emit', 'json', '-o', str(output)],
                                    capture_output=True, text=True, timeout=45)
            row['nativeExit'] = native.returncode
            rejection = expected.get('nativeDiagnostic')
            if rejection:
                row['nativeDiagnostic'] = native.stderr.strip()
                row['nativeMatchesExpected'] = native.returncode == 1 and rejection in native.stderr
                row['scope'] = 'Original DVI omits the discarded declaration; the typed driver rejects its later use.'
            elif native.returncode:
                row.update(nativeDiagnostic=native.stderr.strip(), nativeMatchesExpected=False)
            else:
                document = json.loads((output / 'pages.json').read_bytes())
                row['nativeTrace'] = observed(document['messages'], 'EMPTY-PGF:')
                row['ordinaryGeometry'] = compare(geometry, ordinary_geometry(document))
                row['nativeDriverProbeMatches'] = probe_matches(document, nodes)
                row['nativeMatchesExpected'] = (row['nativeTrace'] == expected['trace']
                                                and row['ordinaryGeometry']['status'] == 'exact'
                                                and row['nativeDriverProbeMatches'])
            if wasm:
                path = directory / 'project.json'
                if rejection:
                    if seed is None:
                        raise ValueError('A successful project must supply the fixed class dependencies')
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
                                              '--font-profile', 'computer-modern'],
                                             capture_output=True, timeout=45, check=True)
                    path.write_bytes(request.stdout)
                    seed = json.loads(request.stdout)
                portable = subprocess.run(['node', str(ROOT / 'Tools/run_wasm.cjs'), '--full', str(path), str(wasm)],
                                          capture_output=True, text=True, timeout=45)
                if rejection:
                    row['wasmMatchesExpected'] = portable.returncode == 1 and rejection in (portable.stdout + portable.stderr)
                elif portable.returncode == 0 and native.returncode == 0:
                    value = json.loads(portable.stdout)
                    auxiliary = json.loads((output / 'current/auxiliary.json').read_bytes())
                    row['wasmMatchesExpected'] = value['document'] == document and value['auxiliary'] == auxiliary
                else:
                    row.update(wasmMatchesExpected=False, wasmDiagnostic=(portable.stdout + portable.stderr)[-2000:])
            row['allChecksPass'] = row['referenceMatchesFrozen'] and row['nativeMatchesExpected'] and row.get('wasmMatchesExpected', True)
            rows.append(row)
    return {'schema': 1, 'nativeSHA256': sha(cli), 'wasmSHA256': sha(wasm) if wasm else None,
            'frozenExpectationsSHA256': sha(FIXTURES / 'expected.json'), 'cases': rows,
            'allChecksPass': all(row['allChecksPass'] for row in rows),
            'scope': 'Original DVI declaration transport and fixed typed-driver line probe; arbitrary PGF painting and PostScript/PDF equivalence are not asserted.'}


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
