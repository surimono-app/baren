#!/usr/bin/env python3
"""Compare expl3 stream allocation and lifecycle with frozen original-engine results."""
import argparse
from collections import Counter
import json
from pathlib import Path
import shutil
import subprocess
from tempfile import TemporaryDirectory

from compare_tex_document import ROOT, check, sha
from serve_playground import reference_runtime

FIXTURES = ROOT / 'Tests/Fixtures/expl-output-streams'
ORIGINAL_VALID_UNSUPPORTED = {'unicode-normalization-collision.tex'}
BOUNDARIES = {'unicode-normalization-collision.tex': 'Canonically equivalent Unicode filenames are unsupported',
              'capacity-exhausted.tex': 'No room for a new',
              'duplicate-new.tex': 'already defined',
              'filename-endcsname.tex': 'Unexpected endcsname in expl3 filename',
              'undefined-open.tex': 'Undefined control sequence',
              'unbalanced-quote.tex': 'Unbalanced quotes in expl3 filename'}


def observed(messages):
    return [line for message in messages for line in message.splitlines()
            if line.startswith('BAREN-') and not line.startswith('BAREN-PAPER-SP=')]


def original(source, runtime, directory):
    directory.mkdir(parents=True, exist_ok=True)
    shutil.copy2(source, directory / source.name)
    tex, env = runtime
    run = subprocess.run([tex, '-fmt=pdflatex', '-output-format=dvi', '-no-shell-escape',
                          '-halt-on-error', '-interaction=nonstopmode', source.name],
                         cwd=directory, env=env, capture_output=True, text=True, timeout=90)
    console = run.stdout + run.stderr
    (directory / 'console.txt').write_text(console)
    terminal = observed([console])
    remaining = Counter(terminal)
    log_only = []
    for line in observed([(directory / (source.stem + '.log')).read_text()]):
        if remaining[line]:
            remaining[line] -= 1
        else:
            log_only.append(line)
    result = {'exit': run.returncode, 'terminal': terminal, 'logOnly': log_only,
              'errors': [line for line in console.splitlines() if line.startswith('!')]}
    omitted = {source.name, 'console.txt'} | {source.stem + ext for ext in ('.aux', '.log', '.dvi')}
    result['files'] = {file.name: file.read_text() for file in sorted(directory.iterdir())
                       if file.is_file() and file.name not in omitted}
    if run.returncode == 0: result['dviSHA256'] = sha(directory / (source.stem + '.dvi'))
    return result


def verify(cli, dist, wasm=None, keep=None):
    expected = json.loads((FIXTURES / 'expected.json').read_bytes())
    for name, digest in expected['reference']['sources'].items():
        if sha(dist / name) != digest:
            raise ValueError('Original source differs from frozen output-stream observations: ' + name)
    for name, frozen in expected['cases'].items():
        if sha(FIXTURES / name) != frozen['sha256']:
            raise ValueError('Input differs from frozen observation: ' + name)
    rows, boundaries, seed = [], [], None
    with TemporaryDirectory(prefix='baren-expl-streams-') as temporary, reference_runtime(dist, bundled_fonts=False) as runtime:
        work = keep or Path(temporary)
        work.mkdir(parents=True, exist_ok=True)
        if sha(Path(runtime[0])) != expected['reference']['binarySHA256']:
            raise ValueError('Reference executable differs from the frozen output-stream observations')
        if sha(Path(runtime[1]['TEXFORMATS']) / 'pdflatex.fmt') != expected['reference']['formatSHA256']:
            raise ValueError('Reference format differs from the frozen output-stream observations')
        runtime[1]['max_print_line'] = '4096'
        for name in sorted(set(expected['cases']) - set(BOUNDARIES)) + sorted(BOUNDARIES):
            source, frozen = FIXTURES / name, expected['cases'][name]
            directory = work / source.stem
            reference = original(source, runtime, directory / 'reference')
            keys = ['exit', 'terminal', 'logOnly', 'errors', 'files'] + (['dviSHA256'] if 'dviSHA256' in frozen else [])
            row = {'case': name, 'reference': reference,
                   'classification': ('original-valid-unsupported' if name in ORIGINAL_VALID_UNSUPPORTED else
                                      'original-invalid' if name in BOUNDARIES else 'supported'),
                   'referenceMatchesFrozen': reference == {key: frozen[key] for key in keys}}
            if name in BOUNDARIES:
                native = subprocess.run([str(cli), 'build', str(source), '--texmf', str(dist), '--font-profile',
                                         'computer-modern', '--emit', 'json', '-o', str(directory / 'out')],
                                        capture_output=True, text=True, timeout=90)
                row.update(nativeExit=native.returncode, nativeDiagnostic=native.stderr.strip(),
                           nativeMatchesExpected=native.returncode == 1 and BOUNDARIES[name] in native.stderr)
                if wasm:
                    if seed is None: raise ValueError('A successful request is needed for boundary dependencies')
                    request = json.loads(json.dumps(seed))
                    old = request['entry']
                    for key in ('files', 'byteFiles', 'origins'): request.get(key, {}).pop(old, None)
                    request['entry'] = name
                    request['files'][name] = source.read_text()
                    request.setdefault('origins', {})[name] = name
                    path = directory / 'project.json'
                    path.write_text(json.dumps(request))
                    portable = subprocess.run(['node', str(ROOT / 'Tools/run_wasm.cjs'), '--full', str(path), str(wasm)],
                                              capture_output=True, text=True, timeout=90)
                    diagnostic = portable.stdout + portable.stderr
                    row.update(wasmExit=portable.returncode, wasmDiagnostic=diagnostic.strip(),
                               wasmMatchesExpected=portable.returncode == 1 and BOUNDARIES[name] in diagnostic)
                row['allChecksPass'] = row['referenceMatchesFrozen'] and row['nativeMatchesExpected'] and row.get('wasmMatchesExpected', True)
                boundaries.append(row)
                continue
            comparison = check(source, cli, dist, runtime, directory / 'physical', 'computer-modern')
            row['output'] = comparison
            if comparison['status'] not in ('exact', 'different'):
                row['allChecksPass'] = False
                rows.append(row)
                continue
            output = directory / 'physical/out'
            document = json.loads((output / 'pages.json').read_bytes())
            auxiliary = json.loads((output / 'current/auxiliary.json').read_bytes())
            actual = {'terminal': observed(document['messages']), 'logOnly': observed(auxiliary.get('logOnly') or [])}
            actual['files'] = {name: value for name, value in auxiliary['files'].items()
                               if name != source.stem + '.aux'}
            row['native'] = actual
            row['nativeMatchesFrozen'] = actual == {key: frozen[key] for key in actual}
            if wasm:
                request = subprocess.run([str(cli), 'project', str(source), '--texmf', str(dist), '--font-profile', 'computer-modern'],
                                         capture_output=True, timeout=90, check=True)
                path = directory / 'project.json'
                path.write_bytes(request.stdout)
                portable = subprocess.run(['node', str(ROOT / 'Tools/run_wasm.cjs'), '--full', str(path), str(wasm)],
                                          capture_output=True, timeout=90, check=True)
                value = json.loads(portable.stdout)
                row['wasmDocumentAndAuxiliaryEqual'] = value['document'] == document and value['auxiliary'] == auxiliary
                seed = json.loads(request.stdout)
            row['allChecksPass'] = comparison['status'] == 'exact' and row['referenceMatchesFrozen'] and row['nativeMatchesFrozen'] and row.get('wasmDocumentAndAuxiliaryEqual', True)
            rows.append(row)
    return {'schema': 1, 'nativeSHA256': sha(cli), 'wasmSHA256': sha(wasm) if wasm else None,
            'frozenExpectationsSHA256': sha(FIXTURES / 'expected.json'), 'cases': rows, 'boundaries': boundaries,
            'originalValidUnsupportedCases': sorted(ORIGINAL_VALID_UNSUPPORTED),
            'allChecksPass': all(row['allChecksPass'] for row in rows + boundaries),
            'scope': 'iow_new/open/close with c and V variants, generated e/x open variants, virtual output files, slot reuse, names, scope, saved primitives, and assignment hooks. No shell access or host output paths are added.'}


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
    raise SystemExit(0 if report['allChecksPass'] else 1)
