#!/usr/bin/env python3
"""Check expl3 file lookup and input against frozen original-engine fixtures."""
import argparse
import json
from pathlib import Path
import shutil
import subprocess
from tempfile import TemporaryDirectory

import compare_tex_document as physical
from serve_playground import reference_runtime

FIXTURES = physical.ROOT / 'Tests/Fixtures/expl-files'


def observed(messages):
    return [line for message in messages for line in message.splitlines()
            if line.startswith('BAREN-') and not line.startswith('BAREN-PAPER-SP=')]


def verify(cli, dist, wasm=None, keep=None):
    expected = json.loads((FIXTURES / 'expected.json').read_bytes())
    for path, digest in expected['reference']['sources'].items():
        if physical.sha(dist / path) != digest:
            raise ValueError('Original source differs from frozen file observations: ' + path)
    rows = []
    with TemporaryDirectory(prefix='baren-expl-files-') as temporary, reference_runtime(dist, bundled_fonts=False) as runtime:
        work = keep or Path(temporary)
        work.mkdir(parents=True, exist_ok=True)
        if physical.sha(Path(runtime[0])) != expected['reference']['binarySHA256']:
            raise ValueError('Original executable differs from frozen file observations')
        if physical.sha(Path(runtime[1]['TEXFORMATS']) / 'pdflatex.fmt') != expected['reference']['formatSHA256']:
            raise ValueError('Original format differs from frozen file observations')
        runtime[1]['max_print_line'] = '4096'
        for name, frozen in sorted(expected['cases'].items()):
            source = FIXTURES / name / 'main.tex'
            directory = work / name
            reference = directory / 'reference'
            reference.mkdir(parents=True, exist_ok=True)
            for path, digest in frozen['sources'].items():
                incoming = source.parent / path
                if physical.sha(incoming) != digest:
                    raise ValueError('Input differs from frozen file observation: ' + name + '/' + path)
                destination = reference / path
                destination.parent.mkdir(parents=True, exist_ok=True)
                shutil.copyfile(incoming, destination)
            run = subprocess.run([runtime[0], '-fmt=pdflatex', '-output-format=dvi', '-no-shell-escape',
                                  '-halt-on-error', '-interaction=nonstopmode', 'main.tex'],
                                 cwd=reference, env=runtime[1], capture_output=True, text=True, timeout=90)
            console = run.stdout + run.stderr
            (reference / 'console.txt').write_text(console)
            original = {'exit': run.returncode, 'terminal': observed([console]),
                        'errors': [line for line in console.splitlines() if line.startswith('!')]}
            if run.returncode == 0:
                original['dviSHA256'] = physical.sha(reference / 'main.dvi')
            row = {'case': name, 'reference': original,
                   'referenceMatchesFrozen': original == {key: frozen[key] for key in original}}
            # These fixtures intentionally include extensionless and .ltd inputs.
            # Stage exactly the hash-checked manifest, rather than the general
            # document comparison tool's conservative extension whitelist.
            previous = physical.stage_project
            def stage_manifest(entry, target):
                for path in frozen['sources']:
                    destination = target / path
                    destination.parent.mkdir(parents=True, exist_ok=True)
                    shutil.copyfile(entry.parent / path, destination)
            physical.stage_project = stage_manifest
            try:
                output = physical.check(source, cli, dist, runtime, directory / 'physical', 'computer-modern')
            finally:
                physical.stage_project = previous
            row['output'] = output
            if output['status'] not in ('exact', 'different'):
                row['allChecksPass'] = False
                rows.append(row)
                continue
            out = directory / 'physical/out'
            document = json.loads((out / 'pages.json').read_bytes())
            auxiliary = json.loads((out / 'current/auxiliary.json').read_bytes())
            row['nativeTerminal'] = observed(document['messages'])
            row['nativeMatchesFrozen'] = row['nativeTerminal'] == frozen['terminal']
            if wasm:
                project = subprocess.run([str(cli), 'project', str(source), '--texmf', str(dist),
                                          '--font-profile', 'computer-modern'], capture_output=True, timeout=90, check=True)
                request = directory / 'project.json'
                request.write_bytes(project.stdout)
                portable = subprocess.run(['node', str(physical.ROOT / 'Tools/run_wasm.cjs'), '--full', str(request), str(wasm)],
                                          capture_output=True, timeout=90, check=True)
                value = json.loads(portable.stdout)
                row['wasmDocumentAndAuxiliaryEqual'] = value['document'] == document and value['auxiliary'] == auxiliary
            row['allChecksPass'] = output['status'] == 'exact' and row['referenceMatchesFrozen'] and row['nativeMatchesFrozen'] and row.get('wasmDocumentAndAuxiliaryEqual', True)
            rows.append(row)
    return {'schema': 1, 'nativeSHA256': physical.sha(cli), 'wasmSHA256': physical.sha(wasm) if wasm else None,
            'frozenExpectationsSHA256': physical.sha(FIXTURES / 'expected.json'), 'cases': rows,
            'allChecksPass': all(row['allChecksPass'] for row in rows),
            'scope': 'Virtual file lookup, default extensions, explicit search paths, nested current-file context, assignment order and same-line endinput. No host search path or shell access.'}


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
