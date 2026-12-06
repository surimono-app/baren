#!/usr/bin/env python3
"""Compare protected expl3 x variants with frozen original pdfTeX observations."""
import argparse
import json
from pathlib import Path
import shutil
import subprocess
from tempfile import TemporaryDirectory

from compare_tex_document import ROOT, check, sha
from serve_playground import reference_runtime

FIXTURES = ROOT / 'Tests/Fixtures/expl-x-variants'
BOUNDARIES = {'negative/bare-parameter.tex': 'Undefined parameter in macro definition',
              'negative/invalid-conversion.tex': 'Unsupported expl3 variant',
              'negative/undefined-expansion.tex': 'Undefined control sequence',
              'negative/ninth-conversion.tex': 'An argument adapter may convert at most eight arguments',
              'negative/declaration-hook.tex': 'Pending afterassignment is unsupported during expl3 x variant generation',
              'negative/declaration-globaldefs.tex': 'Nonzero globaldefs is unsupported during expl3 x variant generation'}


def verify(cli, dist, wasm=None, keep=None):
    expected = json.loads((FIXTURES / 'expected.json').read_bytes())
    for name, digest in expected['sources'].items():
        if sha(dist / name) != digest:
            raise ValueError('Original source differs from frozen x-variant observations: ' + name)
    for name, frozen in expected['cases'].items():
        if sha(FIXTURES / name) != frozen['sha256']:
            raise ValueError('Input differs from frozen observation: ' + name)
    rows, boundaries, seed = [], [], None
    with TemporaryDirectory(prefix='baren-x-variants-') as temporary, reference_runtime(dist, bundled_fonts=False) as runtime:
        work = keep or Path(temporary)
        work.mkdir(parents=True, exist_ok=True)
        tex, env = runtime
        env['max_print_line'] = '4096'
        names = sorted(set(expected['cases']) - set(BOUNDARIES)) + sorted(BOUNDARIES)
        for name in names:
            frozen = expected['cases'][name]
            source, directory = FIXTURES / name, work / Path(name).stem
            if name not in BOUNDARIES:
                comparison = check(source, cli, dist, runtime, directory, 'computer-modern')
                if comparison['status'] not in ('exact', 'different'):
                    raise ValueError({name: comparison})
                document = json.loads((directory / 'out/pages.json').read_bytes())
                reference = (directory / 'oracle' / source.with_suffix('.log').name).read_text()
                original = [line for line in reference.splitlines() if line.startswith(('BAREN-XVAR:', 'NEXT036:'))]
                actual = [line for line in document['messages'] if line.startswith(('BAREN-XVAR:', 'NEXT036:'))]
                row = {'case': source.stem, 'sourceSHA256': sha(source), 'output': comparison,
                       'referenceObservations': original, 'actualObservations': actual,
                       'referenceMatchesFrozenTrace': original == frozen['trace'],
                       'observationsEqual': original == actual}
                if wasm:
                    request = subprocess.run([str(cli), 'project', str(source), '--texmf', str(dist),
                                              '--font-profile', 'computer-modern'], capture_output=True, timeout=90, check=True)
                    request_path = directory / 'project.json'
                    request_path.write_bytes(request.stdout)
                    portable = subprocess.run(['node', str(ROOT / 'Tools/run_wasm.cjs'), '--full', str(request_path), str(wasm)],
                                              capture_output=True, timeout=90, check=True)
                    value = json.loads(portable.stdout)
                    auxiliary = json.loads((directory / 'out/current/auxiliary.json').read_bytes())
                    row['wasmDocumentAndAuxiliaryEqual'] = value['document'] == document and value['auxiliary'] == auxiliary
                    seed = json.loads(request.stdout)
                row['allExact'] = comparison['status'] == 'exact' and row['referenceMatchesFrozenTrace'] and row['observationsEqual'] and row.get('wasmDocumentAndAuxiliaryEqual', True)
                rows.append(row)
                continue
            oracle = directory / 'oracle'
            oracle.mkdir(parents=True, exist_ok=True)
            shutil.copy2(source, oracle / source.name)
            reference = subprocess.run([tex, '-fmt=pdflatex', '-output-format=dvi', '-no-shell-escape',
                                        '-halt-on-error', '-interaction=nonstopmode', source.name],
                                       cwd=oracle, env=env, capture_output=True, text=True, timeout=90)
            (oracle / 'console.txt').write_text(reference.stdout + reference.stderr)
            errors = [line for line in reference.stdout.splitlines() if line.startswith('!')]
            observations = [line for line in reference.stdout.splitlines() if line.startswith(('BAREN-XVAR:', 'NEXT036:'))]
            native = subprocess.run([str(cli), 'build', str(source), '--texmf', str(dist), '--font-profile',
                                     'computer-modern', '--emit', 'json', '-o', str(directory / 'out')],
                                    capture_output=True, text=True, timeout=90)
            row = {'case': name, 'sourceSHA256': sha(source), 'referenceExit': reference.returncode,
                   'referenceErrors': errors, 'referenceObservations': observations,
                   'referenceMatchesFrozenResult': reference.returncode == frozen['exit'] and errors == frozen['errors'] and observations == frozen['trace'],
                   'nativeExit': native.returncode, 'nativeDiagnostic': native.stderr.strip(),
                   'nativeMatchesExpected': native.returncode == 1 and BOUNDARIES[name] in native.stderr,
                   'compatibility': 'unsupported-original-valid-input' if frozen['exit'] == 0 else 'both-rejected'}
            if wasm:
                if seed is None:
                    raise ValueError('A successful request is needed for boundary dependencies')
                request = json.loads(json.dumps(seed))
                old = request['entry']
                for key in ('files', 'byteFiles', 'origins'):
                    request.get(key, {}).pop(old, None)
                request['entry'] = name
                request['files'][name] = source.read_text()
                request.setdefault('origins', {})[name] = name
                request_path = directory / 'project.json'
                request_path.write_text(json.dumps(request))
                portable = subprocess.run(['node', str(ROOT / 'Tools/run_wasm.cjs'), '--full', str(request_path), str(wasm)],
                                          capture_output=True, text=True, timeout=90)
                diagnostic = portable.stdout + portable.stderr
                row.update(wasmExit=portable.returncode, wasmDiagnostic=diagnostic.strip(),
                           wasmMatchesExpected=portable.returncode == 1 and BOUNDARIES[name] in diagnostic)
            row['expectedBoundaryObserved'] = row['referenceMatchesFrozenResult'] and row['nativeMatchesExpected'] and row.get('wasmMatchesExpected', True)
            boundaries.append(row)
    return {'schema': 1, 'nativeSHA256': sha(cli), 'wasmSHA256': sha(wasm) if wasm else None,
            'referenceSources': expected['sources'], 'frozenExpectationsSHA256': sha(FIXTURES / 'expected.json'),
            'cases': rows, 'boundaries': boundaries,
            'allExact': all(row['allExact'] for row in rows),
            'allBoundaryChecksPass': all(row['expectedBoundaryObserved'] for row in boundaries),
            'allReferenceValidInputsCompleted': False,
            'scope': 'Protected x variants, definition-time expansion, assignment hooks at invocation, current base lookup, and mixed arguments through the eighth converted argument. Ninth-argument conversion and generation under pending afterassignment or nonzero globaldefs remain explicitly unsupported.'}


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--cli', required=True, type=Path)
    parser.add_argument('--texmf-dist', type=Path, default=Path('/usr/share/texlive/texmf-dist'))
    parser.add_argument('--wasm', type=Path)
    parser.add_argument('--keep', type=Path)
    args = parser.parse_args()
    report = verify(args.cli.resolve(), args.texmf_dist.resolve(), args.wasm.resolve() if args.wasm else None,
                    args.keep.resolve() if args.keep else None)
    print(json.dumps(report, indent=2))
    raise SystemExit(0 if report['allExact'] and report['allBoundaryChecksPass'] else 1)
