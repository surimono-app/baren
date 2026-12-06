#!/usr/bin/env python3
"""Compare shipout positions, unchanged drawing, and explicit boundaries with pdfTeX."""
import argparse
import json
from pathlib import Path
import shutil
import subprocess
from tempfile import TemporaryDirectory

from compare_tex_document import ROOT, check, sha
from serve_playground import reference_runtime
from verify_expl_quarks import observed

FIXTURES = ROOT / 'Tests/Fixtures/save-positions'
BOUNDARIES = {
    'media-zero.tex': 'Saved positions with an automatic page height',
    'negative-global-prefix.tex': 'Invalid assignment after global prefix',
    'unsupported-headings-positions.tex': 'Unsupported running head template',
    'unsupported-magnification.tex': 'Non-default physical page magnification',
    'whatsits-internal-vertical-box.tex': r'Unsupported material in a packed vbox: \pdfsavepos',
}
EMPTY_CASES = {'no-shipout.tex', 'only-vertical-node.tex'}


def original(source, runtime, directory, mode, prefix='BAREN-POS:'):
    directory.mkdir(parents=True, exist_ok=True)
    shutil.copy2(source, directory / source.name)
    executable, env = runtime
    command = [executable, '-fmt=pdflatex', '-output-format=' + mode, '-recorder',
               '-no-shell-escape', '-halt-on-error', '-interaction=nonstopmode', source.name]
    run = subprocess.run(command, cwd=directory, env=env, capture_output=True, text=True, timeout=45)
    console = run.stdout + run.stderr
    (directory / 'console.txt').write_text(console)
    (directory / 'command.json').write_text(json.dumps(command, indent=2) + '\n')
    return {'exit': run.returncode, 'trace': observed([console], prefix),
            'errors': [line for line in console.splitlines() if line.startswith('!')]}


def verify(cli, dist, wasm=None, keep=None):
    expected = json.loads((FIXTURES / 'expected.json').read_bytes())
    for name, digest in expected['reference']['sources'].items():
        if sha(dist / name) != digest:
            raise ValueError('Original source differs from frozen observations: ' + name)
    for name, frozen in expected['cases'].items():
        if sha(FIXTURES / name) != frozen['sha256']:
            raise ValueError('Input differs from frozen observation: ' + name)
    if {p.relative_to(FIXTURES).as_posix() for p in FIXTURES.rglob('*.tex')} != set(expected['cases']):
        raise ValueError('Fixture inputs and frozen observations differ')
    rows, boundaries = [], []
    with TemporaryDirectory(prefix='baren-save-positions-') as temporary, reference_runtime(dist, bundled_fonts=False) as runtime:
        work = keep or Path(temporary)
        work.mkdir(parents=True, exist_ok=True)
        runtime[1]['max_print_line'] = '4096'
        for name, frozen in sorted(expected['cases'].items()):
            source = FIXTURES / name
            prefix = frozen.get('tracePrefix', 'BAREN-POS:')
            directory = work / Path(name).stem
            reference = original(source, runtime, directory / 'reference-dvi', 'dvi', prefix)
            pdf = original(source, runtime, directory / 'reference-pdf', 'pdf', prefix)
            row = {'case': name, 'reference': reference, 'referencePDF': pdf,
                   'referenceMatchesFrozen': reference == {key: frozen[key] for key in reference},
                   'referencePDFMatchesFrozen': pdf == {key: frozen.get('pdf', frozen)[key] for key in pdf}}
            output = directory / 'out'
            if name in BOUNDARIES or name in EMPTY_CASES:
                native = subprocess.run([str(cli), 'build', str(source), '--texmf', str(dist),
                                         '--font-profile', 'computer-modern', '--emit', 'json', '-o', str(output)],
                                        capture_output=True, text=True, timeout=45)
                (directory / 'native-stdout.txt').write_text(native.stdout)
                (directory / 'native-stderr.txt').write_text(native.stderr)
                row.update(nativeExit=native.returncode, nativeDiagnostic=native.stderr.strip())
                if name in BOUNDARIES:
                    row.update(nativeMatchesExpected=native.returncode == 1 and BOUNDARIES[name] in native.stderr,
                               compatibility='both-rejected' if frozen['exit'] else 'unsupported-original-valid-input')
                else:
                    document = json.loads((output / 'pages.json').read_bytes()) if native.returncode == 0 else None
                    trace = observed(document['messages'], prefix) if document else []
                    empty = (document is not None and not document['pages'] and
                             not (directory / 'reference-dvi' / source.with_suffix('.dvi').name).exists() and
                             not (directory / 'reference-pdf' / source.with_suffix('.pdf').name).exists())
                    row.update(nativeTrace=trace, nativeMatchesFrozen=trace == frozen['trace'],
                               emptyPhysicalOutputsEqual=empty,
                               output={'status': 'empty' if empty else 'different',
                                       'scope': 'No shipped pages or original DVI/PDF file; not a DVI byte comparison.'})
            else:
                comparison = check(source, cli, dist, runtime, directory / 'physical', 'computer-modern')
                row['output'] = comparison
                output = directory / 'physical/out'
                if comparison['status'] in ('exact', 'different'):
                    document = json.loads((output / 'pages.json').read_bytes())
                    actual = observed(document['messages'], prefix)
                    row.update(nativeTrace=actual, nativeMatchesFrozen=actual == frozen['trace'])
            if wasm:
                request = subprocess.run([str(cli), 'project', str(source), '--texmf', str(dist),
                                          '--font-profile', 'computer-modern'], capture_output=True, timeout=45)
                # Boundary inputs stop before project export. Reuse the unchanged
                # dependencies of a successful article and replace only its entry.
                if request.returncode:
                    seed = json.loads((work / 'basic' / 'project.json').read_bytes())
                    previous = seed['entry']
                    for key in ('files', 'byteFiles', 'origins'):
                        seed.get(key, {}).pop(previous, None)
                    seed['entry'] = name
                    seed['files'][name] = source.read_text()
                    seed.setdefault('origins', {})[name] = name
                    request_bytes = json.dumps(seed).encode()
                else:
                    request_bytes = request.stdout
                path = directory / 'project.json'
                path.write_bytes(request_bytes)
                portable = subprocess.run(['node', str(ROOT / 'Tools/run_wasm.cjs'), '--full', str(path), str(wasm)],
                                          capture_output=True, text=True, timeout=45)
                (directory / 'wasm-stdout.txt').write_text(portable.stdout)
                (directory / 'wasm-stderr.txt').write_text(portable.stderr)
                if name in BOUNDARIES:
                    diagnostic = portable.stdout + portable.stderr
                    row.update(wasmExit=portable.returncode, wasmDiagnostic=diagnostic.strip(),
                               wasmMatchesExpected=portable.returncode == 1 and BOUNDARIES[name] in diagnostic)
                elif portable.returncode == 0 and (output / 'pages.json').exists():
                    value = json.loads(portable.stdout)
                    document = json.loads((output / 'pages.json').read_bytes())
                    auxiliary = json.loads((output / 'current/auxiliary.json').read_bytes())
                    row['wasmDocumentAndAuxiliaryEqual'] = value['document'] == document and value['auxiliary'] == auxiliary
                else:
                    row['wasmDocumentAndAuxiliaryEqual'] = False
            supported = row.get('output', {}).get('status') in ('exact', 'empty') and row.get('nativeMatchesFrozen', False)
            row['allChecksPass'] = (row['referenceMatchesFrozen'] and row['referencePDFMatchesFrozen'] and
                                   (row.get('nativeMatchesExpected', False) if name in BOUNDARIES else supported) and
                                   row.get('wasmMatchesExpected', True) and row.get('wasmDocumentAndAuxiliaryEqual', True))
            (boundaries if name in BOUNDARIES else rows).append(row)
    return {'schema': 1, 'nativeSHA256': sha(cli), 'wasmSHA256': sha(wasm) if wasm else None,
            'frozenExpectationsSHA256': sha(FIXTURES / 'expected.json'), 'cases': rows, 'boundaries': boundaries,
            'originalValidSupportedCases': len(rows),
            'originalValidUnsupportedCases': [r['case'] for r in boundaries if r['compatibility'] == 'unsupported-original-valid-input'],
            'originalRejectedCases': [r['case'] for r in boundaries if r['compatibility'] == 'both-rejected'],
            'originalOutputModesCompared': ['dvi', 'pdf'],
            'allChecksPass': all(r['allChecksPass'] for r in rows + boundaries),
            'scope': 'Physical shipout positions and delayed write order, copied boxes, columns, bottom floats, '
                     'stream suppression and position updates in visible leaders, math, offsets, independent page heights, '
                     'vertical glue and depth, copied/unboxed leader nodes, immediate prefix and unused boxes. '
                     'Empty output is checked separately from physical DVI equality. Automatic page height remains '
                     'an explicit original-valid unsupported input, as do running-head positions and non-default physical '
                     'magnification and direct save nodes in the packed vertical-list parser. '
                     'No custom shipout or pLaTeX/upLaTeX format or Japanese-glyph claim.'}


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--cli', required=True, type=Path)
    parser.add_argument('--texmf-dist', type=Path, default=Path('/usr/share/texlive/texmf-dist'))
    parser.add_argument('--wasm', type=Path)
    parser.add_argument('--keep', type=Path)
    args = parser.parse_args()
    report = verify(args.cli.resolve(), args.texmf_dist.resolve(),
                    args.wasm.resolve() if args.wasm else None, args.keep.resolve() if args.keep else None)
    print(json.dumps(report, indent=2))
    raise SystemExit(0 if report['allChecksPass'] else 1)
