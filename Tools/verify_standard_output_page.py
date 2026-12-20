#!/usr/bin/env python3
"""Compare standard output callbacks, unchanged drawing, and explicit boundaries with pdfTeX."""
import argparse
import json
from pathlib import Path
import shutil
import subprocess
from tempfile import TemporaryDirectory

from compare_tex_document import ROOT, check, sha
from serve_playground import reference_runtime
from verify_expl_quarks import observed

FIXTURES = ROOT / 'Tests/Fixtures/standard-output-page'
EMPTY_CASES = {'empty-output.tex'}
PREINSTRUMENTED_CASES = {'package-load-only.tex', 'shipout-tail-order.tex', 'tail-group-effects.tex',
                         'one-margin-note.tex', 'twoside-three-notes.tex'}
BOUNDARY_DEPENDENCIES = {
    'wrapfig-load-only.tex': {'wrapfig.sty': 'tex/latex/wrapfig/wrapfig.sty'},
    **{name: {'amstext.sty': 'tex/latex/amsmath/amstext.sty',
              'amsgen.sty': 'tex/latex/amsmath/amsgen.sty'} for name in (
        'array-counter-02-amstext-false-skips-page.tex',
        'array-counter-04-amstext-global-after-false.tex',
        'array-counter-05-amstext-current-one.tex',
    )},
    **{name: {
        'color.sty': 'tex/latex/graphics/color.sty',
        'color.cfg': 'tex/latex/graphics-cfg/color.cfg',
        'dvips.def': 'tex/latex/graphics-def/dvips.def',
        'dvipsnam.def': 'tex/latex/graphics/dvipsnam.def',
        'mathcolor.ltx': 'tex/latex/graphics/mathcolor.ltx',
    } for name in ('array-restore-23-color-change.tex', 'array-restore-24-direct-color-change.tex')},
}


def original(source, runtime, directory, mode, prefix='BAREN-MN:', passes=1):
    directory.mkdir(parents=True, exist_ok=True)
    shutil.copy2(source, directory / source.name)
    executable, env = runtime
    command = [executable, '-fmt=pdflatex', '-output-format=' + mode, '-recorder',
               '-no-shell-escape', '-halt-on-error', '-interaction=nonstopmode', source.name]
    (directory / 'command.json').write_text(json.dumps(command, indent=2) + '\n')
    observations = []
    for number in range(1, passes + 1):
        run = subprocess.run(command, cwd=directory, env=env, capture_output=True, text=True, timeout=45)
        console = run.stdout + run.stderr
        (directory / 'console.txt').write_text(console)
        result = {'exit': run.returncode, 'trace': observed([console], prefix),
                  'errors': [line for line in console.splitlines() if line.startswith('!')]}
        if source.name.startswith('hook-warning-'):
            result['incompatibleWarningCount'] = console.count('are incompatible in hook')
        if passes > 1:
            (directory / ('pass-' + str(number) + '-console.txt')).write_text(console)
            auxiliary = {p.name: p.read_text() for p in directory.glob('*.aux')}
            (directory / ('pass-' + str(number) + '-auxiliary.json')).write_text(json.dumps(auxiliary, indent=2) + '\n')
            observations.append({**result, 'auxiliary': auxiliary})
        if run.returncode:
            break
    if passes > 1:
        result['passObservations'] = observations
    return result


def portable_input(cli, source, dist, passes, work, expected, expected_diagnostic):
    request = subprocess.run([str(cli), 'project', str(source), '--texmf', str(dist),
                              '--font-profile', 'computer-modern', '--max-passes', str(passes)],
                             capture_output=True, timeout=45)
    if request.returncode == 0:
        return request.stdout
    if (not expected_diagnostic or request.returncode != 1 or
            expected_diagnostic.encode('utf-8') not in request.stderr):
        request.check_returncode()

    # An expected boundary may stop before project export. Reuse only the
    # dependencies of a successful article, with this case's own pass limit.
    seed = json.loads((work / 'package-load-only' / 'project.json').read_bytes())
    previous = seed['entry']
    for key in ('files', 'byteFiles', 'origins'):
        seed.get(key, {}).pop(previous, None)
    name = source.name
    seed['entry'] = name
    seed['maxPasses'] = passes
    seed['files'][name] = source.read_text(encoding='utf-8')
    seed.setdefault('origins', {})[name] = name
    for logical, relative in BOUNDARY_DEPENDENCIES.get(name, {}).items():
        if relative not in expected['reference']['sources']:
            raise ValueError('Boundary dependency is not frozen: ' + relative)
        seed['files'][logical] = (dist / relative).read_text(encoding='utf-8')
        seed['origins'][logical] = 'texmf-dist/' + relative
    return json.dumps(seed).encode()


def verify(cli, dist, wasm=None, keep=None):
    expected = json.loads((FIXTURES / 'expected.json').read_bytes())
    boundaries_by_name = {name: item['diagnostic'] for name, item in expected['cases'].items() if 'diagnostic' in item}
    for name, digest in expected['reference']['sources'].items():
        if sha(dist / name) != digest:
            raise ValueError('Original source differs from frozen observations: ' + name)
    for name, frozen in expected['cases'].items():
        if sha(FIXTURES / name) != frozen['sha256']:
            raise ValueError('Input differs from frozen observation: ' + name)
    if {p.relative_to(FIXTURES).as_posix() for p in FIXTURES.rglob('*.tex')} != set(expected['cases']):
        raise ValueError('Fixture inputs and frozen observations differ')
    rows, boundaries = [], []
    with TemporaryDirectory(prefix='baren-standard-output-page-') as temporary, reference_runtime(dist, bundled_fonts=False) as runtime:
        work = keep or Path(temporary)
        work.mkdir(parents=True, exist_ok=True)
        runtime[1]['max_print_line'] = '4096'
        for name, frozen in sorted(expected['cases'].items(), key=lambda item: (item[0] != 'package-load-only.tex', item[0])):
            source = FIXTURES / name
            prefix = frozen.get('tracePrefix', 'BAREN-MN:')
            passes = frozen.get('referencePasses', 1)
            directory = work / Path(name).stem
            reference = original(source, runtime, directory / 'reference-dvi', 'dvi', prefix, passes)
            pdf = original(source, runtime, directory / 'reference-pdf', 'pdf', prefix, passes)
            row = {'case': name, 'reference': reference, 'referencePDF': pdf,
                   'referenceMatchesFrozen': reference == {key: frozen[key] for key in reference},
                   'referencePDFMatchesFrozen': pdf == {key: frozen.get('pdf', frozen)[key] for key in pdf}}
            output = directory / 'out'
            if name in boundaries_by_name or name in EMPTY_CASES:
                native = subprocess.run([str(cli), 'build', str(source), '--texmf', str(dist),
                                         '--font-profile', 'computer-modern', '--max-passes', str(passes),
                                         '--emit', 'json', '-o', str(output)],
                                        capture_output=True, text=True, timeout=45)
                (directory / 'native-stdout.txt').write_text(native.stdout)
                (directory / 'native-stderr.txt').write_text(native.stderr)
                row.update(nativeExit=native.returncode, nativeDiagnostic=native.stderr.strip())
                if name in boundaries_by_name:
                    row.update(nativeMatchesExpected=native.returncode == 1 and boundaries_by_name[name] in native.stderr,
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
                comparison = check(source, cli, dist, runtime, directory / 'physical', 'computer-modern',
                                   passes=passes, inject_paper_probe=name not in PREINSTRUMENTED_CASES)
                row['output'] = comparison
                output = directory / 'physical/out'
                if comparison['status'] in ('exact', 'different'):
                    document = json.loads((output / 'pages.json').read_bytes())
                    actual = observed(document['messages'], prefix)
                    row.update(nativeTrace=actual, nativeMatchesFrozen=actual == frozen['trace'])
                    if record_prefix := frozen.get('auxiliaryRecordPrefix'):
                        auxiliary = json.loads((output / 'current/auxiliary.json').read_bytes())
                        path = source.with_suffix('.aux').name
                        def records(text):
                            return ''.join(line for line in text.splitlines(keepends=True)
                                           if line.startswith(record_prefix))
                        native_records = records(auxiliary['files'].get(path, ''))
                        reference_records = records(reference['passObservations'][-1]['auxiliary'].get(path, ''))
                        pdf_records = records(pdf['passObservations'][-1]['auxiliary'].get(path, ''))
                        row.update(nativeAuxiliaryPasses=auxiliary['passes'], nativeAuxiliaryStatus=auxiliary['status'],
                                   nativeAuxiliaryRecords=native_records,
                                   nativeAuxiliaryRecordsEqual=native_records == reference_records == pdf_records,
                                   nativeAuxiliaryStable=auxiliary['status'] == 'stable',
                                   auxiliaryComparisonScope='Exact bytes of records beginning with ' + record_prefix +
                                   '; format boilerplate outside those records is not compared.')
                    if 'incompatibleWarningCount' in frozen:
                        count = sum('Incompatible LaTeX hook labels in ' in message for message in document['messages'])
                        row.update(nativeIncompatibleWarningCount=count,
                                   nativeWarningCountMatchesFrozen=count == frozen['incompatibleWarningCount'])
            if wasm:
                request_bytes = portable_input(cli, source, dist, passes, work, expected,
                                               boundaries_by_name.get(name))
                path = directory / 'project.json'
                path.write_bytes(request_bytes)
                portable = subprocess.run(['node', str(ROOT / 'Tools/run_wasm.cjs'), '--full', str(path), str(wasm)],
                                          capture_output=True, text=True, timeout=45)
                (directory / 'wasm-stdout.txt').write_text(portable.stdout)
                (directory / 'wasm-stderr.txt').write_text(portable.stderr)
                if name in boundaries_by_name:
                    diagnostic = portable.stdout + portable.stderr
                    row.update(wasmExit=portable.returncode, wasmDiagnostic=diagnostic.strip(),
                               wasmMatchesExpected=portable.returncode == 1 and boundaries_by_name[name] in diagnostic)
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
                                   row.get('nativeAuxiliaryRecordsEqual', True) and row.get('nativeAuxiliaryStable', True) and
                                   row.get('nativeWarningCountMatchesFrozen', True) and
                                   row.get('wasmMatchesExpected', True) and row.get('wasmDocumentAndAuxiliaryEqual', True))
            (boundaries if name in boundaries_by_name else rows).append(row)
    return {'schema': 1, 'nativeSHA256': sha(cli), 'wasmSHA256': sha(wasm) if wasm else None,
            'frozenExpectationsSHA256': sha(FIXTURES / 'expected.json'), 'cases': rows, 'boundaries': boundaries,
            'originalValidSupportedCases': len(rows),
            'originalValidUnsupportedCases': [r['case'] for r in boundaries if r['compatibility'] == 'unsupported-original-valid-input'],
            'originalRejectedCases': [r['case'] for r in boundaries if r['compatibility'] == 'both-rejected'],
            'originalOutputModesCompared': ['dvi', 'pdf'],
            'allChecksPass': all(r['allChecksPass'] for r in rows + boundaries),
            'scope': 'Current standard output-page wrappers, saved aliases, local restoration, aftergroup, '
                     'shipout before/after and next-use hooks, delayed body writes and page-counter ordering. '
                     'Native page geometry remains independently compared with original DVI. Empty output is '
                     'checked without inventing a DVI file. Custom auxiliary records repeat until stable; '
                     'unchanged one-note and three-page margin-note inputs compare original drawing and the '
                     'exact bytes of their note records after consecutive original runs. Format boilerplate '
                     'outside those note records is not claimed equal. Replaced selectfont during output, '
                     'suppressed/repeated shipout, nonzero globaldefs and layout or delayed I/O in '
                     'output callbacks remain explicit original-valid unsupported inputs. This does not '
                     'implement the full original output macro body or arbitrary output routines.'}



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
