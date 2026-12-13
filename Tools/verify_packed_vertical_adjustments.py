#!/usr/bin/env python3
"""Compare packed paragraph adjustments, unchanged drawing, and explicit boundaries with pdfTeX."""
import argparse
import json
from pathlib import Path
import shutil
import subprocess
from tempfile import TemporaryDirectory

from compare_tex_document import ROOT, check, sha
from serve_playground import reference_runtime
from verify_expl_quarks import enforce_boundary_diagnostic_parity, observed

FIXTURES = ROOT / 'Tests/Fixtures/packed-vertical-adjustments'
EMPTY_CASES = {'unshipped-adjustment.tex'}


def original(source, runtime, directory, mode, prefix='BAREN-ADJ:'):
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


def boundary_reasons(expected):
    boundaries_by_name = {name: item['diagnostic'] for name, item in expected['cases'].items() if 'diagnostic' in item}
    # The frozen file predates support for penalties in outer paragraphs.
    # Keep its original traces and input hashes. This case still stops on
    # a kern and a box, just as in verify_outer_paragraph_adjustments.
    boundaries_by_name['outer-paragraph.tex'] = (
        'Outer paragraph vertical adjustments support only penalties and plain glue')
    return boundaries_by_name


def verify(cli, dist, wasm=None, keep=None):
    expected = json.loads((FIXTURES / 'expected.json').read_bytes())
    boundaries_by_name = boundary_reasons(expected)
    for name, digest in expected['reference']['sources'].items():
        if sha(dist / name) != digest:
            raise ValueError('Original source differs from frozen observations: ' + name)
    for name, frozen in expected['cases'].items():
        if sha(FIXTURES / name) != frozen['sha256']:
            raise ValueError('Input differs from frozen observation: ' + name)
    if {p.relative_to(FIXTURES).as_posix() for p in FIXTURES.rglob('*.tex')} != set(expected['cases']):
        raise ValueError('Fixture inputs and frozen observations differ')
    rows, boundaries = [], []
    with TemporaryDirectory(prefix='baren-packed-vertical-adjustments-') as temporary, reference_runtime(dist, bundled_fonts=False) as runtime:
        work = keep or Path(temporary)
        work.mkdir(parents=True, exist_ok=True)
        runtime[1]['max_print_line'] = '4096'
        for name, frozen in sorted(expected['cases'].items(), key=lambda item: (item[0] != 'boxed-kern-rule.tex', item[0])):
            source = FIXTURES / name
            prefix = frozen.get('tracePrefix', 'BAREN-ADJ:')
            directory = work / Path(name).stem
            reference = original(source, runtime, directory / 'reference-dvi', 'dvi', prefix)
            pdf = original(source, runtime, directory / 'reference-pdf', 'pdf', prefix)
            row = {'case': name, 'reference': reference, 'referencePDF': pdf,
                   'referenceMatchesFrozen': reference == {key: frozen[key] for key in reference},
                   'referencePDFMatchesFrozen': pdf == {key: frozen.get('pdf', frozen)[key] for key in pdf}}
            output = directory / 'out'
            if name in boundaries_by_name or name in EMPTY_CASES:
                native = subprocess.run([str(cli), 'build', str(source), '--texmf', str(dist),
                                         '--font-profile', 'computer-modern', '--emit', 'json', '-o', str(output)],
                                        capture_output=True, text=True, timeout=45)
                (directory / 'native-stdout.txt').write_text(native.stdout)
                (directory / 'native-stderr.txt').write_text(native.stderr)
                row.update(nativeExit=native.returncode, nativeDiagnostic=native.stderr.strip())
                if name in boundaries_by_name:
                    row.update(frozenDiagnostic=frozen['diagnostic'], expectedDiagnostic=boundaries_by_name[name],
                               nativeMatchesExpected=(native.returncode == 1
                                                      and not (output / 'pages.json').exists()
                                                      and boundaries_by_name[name] in native.stderr),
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
                    seed = json.loads((work / 'boxed-kern-rule' / 'project.json').read_bytes())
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
                if name in boundaries_by_name:
                    row.update(wasmExit=portable.returncode, wasmDiagnostic=portable.stderr.strip(),
                               wasmMatchesExpected=(portable.returncode == 1 and not portable.stdout.strip()
                                                    and boundaries_by_name[name] in portable.stderr))
                elif portable.returncode == 0 and (output / 'pages.json').exists():
                    value = json.loads(portable.stdout)
                    document = json.loads((output / 'pages.json').read_bytes())
                    auxiliary = json.loads((output / 'current/auxiliary.json').read_bytes())
                    row['wasmDocumentAndAuxiliaryEqual'] = value['document'] == document and value['auxiliary'] == auxiliary
                else:
                    row['wasmDocumentAndAuxiliaryEqual'] = False
            supported = row.get('output', {}).get('status') in ('exact', 'empty') and row.get('nativeMatchesFrozen', False)
            row['allChecksPass'] = (row['referenceMatchesFrozen'] and row['referencePDFMatchesFrozen'] and
                                   (row.get('nativeMatchesExpected', False) if name in boundaries_by_name else supported) and
                                   row.get('wasmMatchesExpected', True) and row.get('wasmDocumentAndAuxiliaryEqual', True))
            (boundaries if name in boundaries_by_name else rows).append(row)
    report = {'schema': 1, 'nativeSHA256': sha(cli), 'wasmSHA256': sha(wasm) if wasm else None,
              'frozenExpectationsSHA256': sha(FIXTURES / 'expected.json'), 'cases': rows, 'boundaries': boundaries,
              'originalValidSupportedCases': len(rows),
              'originalValidUnsupportedCases': [r['case'] for r in boundaries if r['compatibility'] == 'unsupported-original-valid-input'],
              'originalRejectedCases': [r['case'] for r in boundaries if r['compatibility'] == 'both-rejected'],
              'originalOutputModesCompared': ['dvi', 'pdf'],
              'allChecksPass': all(r['allChecksPass'] for r in rows + boundaries),
              'scope': 'Post-line vertical adjustments inside paragraphs packed into vbox/vtop, '
                       'including multiple and nested adjustments, original group/aftergroup ordering, '
                       'everyvbox suppression, line previous-depth preservation, copied and unused boxes. '
                       'Horizontal unboxing starts packed paragraphs even for empty or void boxes, runs '
                       'everypar before reading the source, and retains breakable material, font state, '
                       'delayed operations and following adjustments. '
                       'The outer adjustment with a kern and a box and the restricted hbox remain explicit '
                       'original-valid unsupported inputs. '
                       'Vertical-mode use and an extent keyword are rejected by the original as well. '
                       'The original input that reads prevdepth during write expansion is retained only as '
                       'exploration evidence; the public state fixture reads it in normal vertical mode.'}
    return enforce_boundary_diagnostic_parity(report)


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
