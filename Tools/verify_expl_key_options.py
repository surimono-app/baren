#!/usr/bin/env python3
"""Compare unchanged l3keys2e option processing against fixed original inputs."""
import argparse
import json
from pathlib import Path
import re
import shutil
import subprocess
from tempfile import TemporaryDirectory

from compare_tex_document import ROOT, check, sha
from serve_playground import reference_runtime
from verify_expl_quarks import observed

FIXTURES = ROOT / 'Tests/Fixtures/expl-key-options'
PREFIX = 'NEXT-OPTIONS:'
BOUNDARIES = {'unknown-local': "Package keyvalue Error: Unknown option 'missing' for package probe."}


def unused_options(messages):
    return [value for message in messages for value in
            re.findall(r'Unused global option\(s\):\s*\[([^\]]*)\]', message)]


def original(source, files, runtime, directory):
    directory.mkdir(parents=True, exist_ok=True)
    for name in files:
        destination = directory / name
        destination.parent.mkdir(parents=True, exist_ok=True)
        shutil.copy2(source / name, destination)
    executable, environment = runtime
    run = subprocess.run([executable, '-fmt=pdflatex', '-output-format=dvi', '-no-shell-escape',
                          '-halt-on-error', '-interaction=nonstopmode', 'main.tex'],
                         cwd=directory, env=environment, capture_output=True, text=True, timeout=45)
    console = run.stdout + run.stderr
    (directory / 'console.txt').write_text(console)
    return dict(exit=run.returncode, trace=observed([console], PREFIX),
                unusedGlobalOptions=unused_options([console]),
                errors=[line for line in console.splitlines() if line.startswith('!')])


def verify(cli, dist, wasm=None, keep=None):
    expected = json.loads((FIXTURES / 'expected.json').read_bytes())
    for name, digest in expected['reference']['sources'].items():
        if sha(dist / name) != digest:
            raise ValueError('Original dependency differs from the pinned observation: ' + name)
    for name, case in expected['cases'].items():
        source = FIXTURES / name
        actual = {p.relative_to(source).as_posix(): sha(p) for p in source.rglob('*') if p.is_file()}
        if actual != case['sourceFiles']:
            raise ValueError('Option fixture files differ from the original observation: ' + name)
    rows, boundaries, seed = [], [], None
    with TemporaryDirectory(prefix='baren-key-options-') as temporary, reference_runtime(dist, bundled_fonts=False) as runtime:
        work = keep or Path(temporary)
        work.mkdir(parents=True, exist_ok=True)
        runtime[1]['max_print_line'] = '4096'
        names = sorted(set(expected['cases']) - set(BOUNDARIES)) + sorted(BOUNDARIES)
        for name in names:
            source, frozen = FIXTURES / name, expected['cases'][name]
            directory = work / name
            reference = original(source, frozen['sourceFiles'], runtime, directory / 'reference')
            row = dict(case=name, reference=reference,
                       referenceMatchesFrozen=reference == {key: frozen[key] for key in reference})
            if name in BOUNDARIES:
                native = subprocess.run([str(cli), 'build', str(source / 'main.tex'), '--texmf', str(dist),
                                         '--font-profile', 'computer-modern', '--emit', 'json',
                                         '-o', str(directory / 'out')], capture_output=True, text=True, timeout=45)
                row.update(nativeExit=native.returncode, nativeDiagnostic=native.stderr.strip(),
                           nativeMatchesExpected=native.returncode == 1 and BOUNDARIES[name] in native.stderr,
                           compatibility='both-rejected' if frozen['exit'] else 'unsupported-original-valid-input')
                if wasm:
                    if seed is None:
                        row['wasmMatchesExpected'] = False
                        row['wasmLimitation'] = 'No successful dependency capture is available.'
                    else:
                        request, old_files = json.loads(json.dumps(seed))
                        for field in ('files', 'byteFiles', 'origins'):
                            for old in old_files:
                                request.get(field, {}).pop(old, None)
                        request['entry'] = 'main.tex'
                        for filename in frozen['sourceFiles']:
                            request['files'][filename] = (source / filename).read_text()
                            request.setdefault('origins', {})[filename] = filename
                        path = directory / 'project.json'
                        path.write_text(json.dumps(request))
                        run = subprocess.run(['node', str(ROOT / 'Tools/run_wasm.cjs'), '--full', str(path), str(wasm)],
                                             capture_output=True, text=True, timeout=45)
                        diagnostic = run.stdout + run.stderr
                        row.update(wasmExit=run.returncode, wasmDiagnostic=diagnostic.strip(),
                                   wasmMatchesExpected=run.returncode == 1 and BOUNDARIES[name] in diagnostic)
                row['allChecksPass'] = row['referenceMatchesFrozen'] and row['nativeMatchesExpected'] and row.get('wasmMatchesExpected', True)
                boundaries.append(row)
                continue
            comparison = check(source / 'main.tex', cli, dist, runtime, directory / 'physical', 'computer-modern')
            row['output'] = comparison
            if comparison['status'] not in ('exact', 'different'):
                row['allChecksPass'] = False
                rows.append(row)
                continue
            output = directory / 'physical/out'
            document = json.loads((output / 'pages.json').read_bytes())
            row['nativeTrace'] = observed(document['messages'], PREFIX)
            row['nativeMatchesFrozen'] = row['nativeTrace'] == frozen['trace']
            row['nativeUnusedGlobalOptions'] = unused_options(document['messages'])
            row['unusedGlobalOptionsMatch'] = row['nativeUnusedGlobalOptions'] == frozen['unusedGlobalOptions']
            if wasm:
                captured = subprocess.run([str(cli), 'project', str(source / 'main.tex'), '--texmf', str(dist),
                                           '--font-profile', 'computer-modern'], capture_output=True, timeout=45, check=True)
                request = json.loads(captured.stdout)
                path = directory / 'project.json'
                path.write_bytes(captured.stdout)
                run = subprocess.run(['node', str(ROOT / 'Tools/run_wasm.cjs'), '--full', str(path), str(wasm)],
                                     capture_output=True, timeout=45, check=True)
                value = json.loads(run.stdout)
                auxiliary = json.loads((output / 'current/auxiliary.json').read_bytes())
                row['wasmDocumentAndAuxiliaryEqual'] = value['document'] == document and value['auxiliary'] == auxiliary
                seed = (request, list(frozen['sourceFiles']))
            row['allChecksPass'] = comparison['status'] == 'exact' and row['referenceMatchesFrozen'] and row['nativeMatchesFrozen'] and row['unusedGlobalOptionsMatch'] and row.get('wasmDocumentAndAuxiliaryEqual', True)
            rows.append(row)
    return dict(schema=1, nativeSHA256=sha(cli), wasmSHA256=sha(wasm) if wasm else None,
                frozenExpectationsSHA256=sha(FIXTURES / 'expected.json'), cases=rows, boundaries=boundaries,
                originalValidSupportedCases=len(rows),
                originalValidUnsupportedCases=[r['case'] for r in boundaries if r['compatibility'] != 'both-rejected'],
                originalRejectedCases=[r['case'] for r in boundaries if r['compatibility'] == 'both-rejected'],
                allChecksPass=all(r['allChecksPass'] for r in rows + boundaries),
                scope='The pinned unmodified l3keys2e package processes recognized class, passed and local options in order, preserves braced values, supports package-only and class processing, retains existing unknown handlers, removes temporary handlers, matches unused-option warnings, and rejects unknown local options. Other package workflows are not inferred from these cases.')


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
