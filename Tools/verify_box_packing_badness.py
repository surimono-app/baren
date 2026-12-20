#!/usr/bin/env python3
"""Compare box packing observations with independent DVI and PDF references."""
import argparse
import json
import re
from pathlib import Path
import shutil
import subprocess
from tempfile import TemporaryDirectory

from compare_tex_document import ROOT, sha
from serve_playground import reference_runtime
from verify_expl_quarks import enforce_boundary_diagnostic_parity, observed, original, verify
from verify_native_custom_output import verify_reexport

FIXTURES = ROOT / 'Tests/Fixtures/box-packing-badness'
PREFIX = 'BAREN-PACK-BAD:'
PROFILE_PREFIX = 'BAREN-PACK-PROFILE:'
PROFILE_PROBE = r'''\documentclass{article}\pagestyle{empty}
\begin{document}
\typeout{BAREN-PACK-PROFILE:pdfoutput=\the\pdfoutput}
\noindent X\par
\end{document}
'''
BOUNDARIES = {
    'custom-output.tex': 'Box packing badness after uninitialized backend first-page packing is unsupported',
    'standard-head.tex': 'Changed running material on an empty page style is unsupported',
}


def original_pdf(source, runtime, directory, trace_prefix=PREFIX):
    """Record the PDF driver's trace without replacing the DVI oracle."""
    directory.mkdir(parents=True, exist_ok=True)
    shutil.copy2(source, directory / source.name)
    executable, env = runtime
    command = [executable, '-fmt=pdflatex', '-output-format=pdf', '-recorder',
               '-no-shell-escape', '-halt-on-error', '-interaction=nonstopmode', source.name]
    (directory / 'command.json').write_text(json.dumps(command, indent=2) + '\n')
    passes = []
    for number in (1, 2):
        run = subprocess.run(command, cwd=directory, env=env, capture_output=True,
                             text=True, timeout=45)
        console = run.stdout + run.stderr
        (directory / ('console-pass' + str(number) + '.txt')).write_text(console)
        passes.append({'exit': run.returncode, 'trace': observed([console], trace_prefix),
                       'errors': [line for line in console.splitlines() if line.startswith('!')]})
        if run.returncode:
            break
    result = dict(passes[-1])
    result['passes'] = passes
    output = directory / (source.stem + '.pdf')
    result['pdfSHA256'] = sha(output) if output.is_file() else None
    recorder = directory / (source.stem + '.fls')
    backend = Path(env['TEXMFDIST']) / 'tex/latex/l3backend/l3backend-pdftex.def'
    result['pdfBackend'] = {'path': str(backend), 'sha256': sha(backend),
        'loaded': recorder.is_file() and 'INPUT ' + str(backend) in recorder.read_text().splitlines()}
    return result


def verify_reference_identity(expected, dist, runtime):
    executable, env = runtime
    reference = expected['reference']
    identity = {'executableSHA256': sha(Path(executable)),
                'formatProfilePath': str(dist.resolve()),
                'formatSHA256': sha(Path(env['TEXFORMATS']) / 'pdflatex.fmt'),
                'sources': {name: sha(dist / name) for name in reference['sources']},
                'metricFiles': {name: sha(dist / name) for name in reference['metricFiles']}}
    for key, value in identity.items():
        if value != reference[key]:
            raise ValueError('The pinned original PDF reference changed: ' + key)
    return identity


def execution_profile_probe(cli, dist, wasm, runtime, work, latex_engine):
    """Observe the execution mode independently of the selected entry name."""
    directory = work / 'execution-profile-probe'
    directory.mkdir(parents=True, exist_ok=True)
    source = directory / 'profile.tex'
    source.write_text(PROFILE_PROBE)
    zero = [PROFILE_PREFIX + 'pdfoutput=0']
    dvi = original(source, runtime, directory / 'reference-dvi', PROFILE_PREFIX)
    pdf = original_pdf(source, runtime, directory / 'reference-pdf', PROFILE_PREFIX)
    pdf_values = []
    for observation in pdf['passes']:
        trace = observation['trace']
        match = re.fullmatch(re.escape(PROFILE_PREFIX) + r'pdfoutput=([0-9]+)', trace[0]) if len(trace) == 1 else None
        pdf_values.append(int(match[1]) if match else None)
    output = directory / 'out'
    arguments = ['--texmf', str(dist), '--font-profile', 'computer-modern',
                 '--latex-engine', latex_engine]
    native = subprocess.run([str(cli), 'build', str(source), *arguments,
                             '--max-passes', '2', '--emit', 'json', '-o', str(output)],
                            capture_output=True, text=True, timeout=45)
    (directory / 'native.stdout').write_text(native.stdout)
    (directory / 'native.stderr').write_text(native.stderr)
    row = {'inputSHA256': sha(source), 'candidateLatexEngine': latex_engine,
           'referenceDVI': dvi, 'referencePDF': pdf,
           'referenceDVIOutputZero': dvi['exit'] == 0 and not dvi['errors'] and dvi['trace'] == zero,
           'referencePDFOutputValues': pdf_values,
           'referencePDFOutputPositive': pdf['exit'] == 0 and pdf['pdfSHA256'] is not None
               and pdf['pdfBackend']['loaded'] and len(pdf['passes']) == 2
               and all(p['exit'] == 0 and not p['errors'] for p in pdf['passes'])
               and all(value is not None and value > 0 for value in pdf_values),
           'nativeExit': native.returncode, 'nativeDiagnostic': native.stderr.strip()}
    if native.returncode == 0:
        document = json.loads((output / 'pages.json').read_bytes())
        row['nativeTrace'] = observed(document['messages'], PROFILE_PREFIX)
        row['nativePDFOutputZero'] = row['nativeTrace'] == zero
        if wasm:
            capture = subprocess.run([str(cli), 'project', str(source), *arguments],
                                     capture_output=True, timeout=45, check=True)
            request = directory / 'project.json'
            request.write_bytes(capture.stdout)
            portable = subprocess.run(['node', str(ROOT / 'Tools/run_wasm.cjs'), '--full', str(request), str(wasm)],
                                      capture_output=True, timeout=45, check=True)
            (directory / 'wasm-full.json').write_bytes(portable.stdout)
            value = json.loads(portable.stdout)
            auxiliary = json.loads((output / 'current/auxiliary.json').read_bytes())
            row['wasmTrace'] = observed(value['document']['messages'], PROFILE_PREFIX)
            row['wasmPDFOutputZero'] = row['wasmTrace'] == zero
            row['nativeWasmDocumentAndAuxiliaryEqual'] = value['document'] == document and value['auxiliary'] == auxiliary
    row['allChecksPass'] = (row['referenceDVIOutputZero'] and row['referencePDFOutputPositive']
        and row.get('nativePDFOutputZero', False) and row.get('wasmPDFOutputZero', wasm is None)
        and row.get('nativeWasmDocumentAndAuxiliaryEqual', wasm is None))
    return row


def verify_packing(cli, dist, wasm, work, latex_engine):
    expected = json.loads((FIXTURES / 'expected.json').read_bytes())
    pdf_expected_path = FIXTURES / 'expected-pdf.json'
    pdf_expected = json.loads(pdf_expected_path.read_bytes())
    if set(pdf_expected['cases']) != set(expected['cases']):
        raise ValueError('The DVI and PDF reference input sets differ')
    for name, frozen in expected['cases'].items():
        if sha(FIXTURES / name) != pdf_expected['cases'][name]['sha256'] or frozen['sha256'] != pdf_expected['cases'][name]['sha256']:
            raise ValueError('The DVI and PDF reference inputs differ: ' + name)
    executable = shutil.which('pdftex')
    if executable is None or sha(Path(executable)) != expected['reference']['executableSHA256']:
        raise ValueError('The pinned original executable changed')
    for name, digest in expected['reference']['metricFiles'].items():
        if sha(dist / name) != digest:
            raise ValueError('The pinned font metric changed: ' + name)

    report = verify(cli, dist, wasm, work, fixtures=FIXTURES, boundary_reasons=BOUNDARIES,
                    trace_prefix=PREFIX, zero_page_cases=expected['zeroPageCases'],
                    require_reference_format=True, latex_engine=latex_engine,
                    scope='Actual finite horizontal and vertical box packs, split heads, paragraph final lines, '
                          'nested packs and live custom output update one nonlocal observation per job. '
                          'Internal measurements and box reuse do not update it. An uninitialized default '
                          'backend at first physical shipout, standard physical output '
                          'fields and unmodeled math or alignment packs remain explicit boundaries. '
                          'Both entry profiles retain the DVI macro-execution contract (pdfoutput=0); '
                          'true-PDF driver observations are retained separately and grant no execution acceptance. '
                          'This finite family does not complete the broader box-packing or multicol ticket.')
    with reference_runtime(dist, bundled_fonts=False) as runtime:
        runtime[1]['max_print_line'] = '4096'
        identity = verify_reference_identity(pdf_expected, dist, runtime)
        dvi_identity = verify_reference_identity(expected, dist, runtime)
        for row in report['cases'] + report['boundaries']:
            name = row['case']
            source = FIXTURES / name
            reference = original_pdf(source, runtime, work / Path(name).stem / 'reference-pdf')
            frozen = pdf_expected['cases'][name]
            matches = (reference['pdfSHA256'] is not None and reference['pdfBackend']['loaded']
                and len(reference['passes']) == pdf_expected['reference']['referencePasses']
                and all(all(observation[key] == frozen[key] for key in ('exit', 'trace', 'errors'))
                        for observation in reference['passes']))
            row.update(referencePDF=reference, referencePDFMatchesFrozen=matches,
                       referenceDVIAndPDFTraceEqual=reference['trace'] == row['reference']['trace'],
                       inputSHA256=sha(source))
            if row in report['cases']:
                # Entry names do not change this interpreter's pdfoutput=0
                # execution contract. Keep true-PDF disagreement observable;
                # it is not a numeric tolerance or a replacement DVI oracle.
                if 'nativeMatchesFrozen' in row:
                    row['nativeTraceMatchesFrozenDVI'] = row['nativeMatchesFrozen']
                row['nativeMatchesExecutionReference'] = row.get('nativeTrace') == expected['cases'][name]['trace']
                row['nativeTraceMatchesFrozenTruePDF'] = row['nativeTrace'] == frozen['trace'] if 'nativeTrace' in row else None
                row['candidateTraceReference'] = 'dvi-pdfoutput-zero'
                row['allChecksPass'] = (row['output']['status'] in ('exact', 'exact-empty')
                    and row['referenceMatchesFrozen'] and matches
                    and row['nativeMatchesExecutionReference']
                    and row.get('wasmDocumentAndAuxiliaryEqual', True))
            else:
                row['allChecksPass'] = row['allChecksPass'] and matches
        report['executionProfileProbe'] = execution_profile_probe(cli, dist, wasm, runtime, work, latex_engine)
    report['referencePDFIdentity'] = identity
    report['referenceDVIIdentity'] = dvi_identity
    report['frozenPDFExpectationsSHA256'] = sha(pdf_expected_path)
    report['candidateLatexEngine'] = latex_engine
    report['originalGeometryOutput'] = 'dvi'
    report['originalTraceOutputs'] = ['dvi', 'pdf']
    report['candidateExecutionContract'] = 'DVI macro execution with pdfoutput=0 for both latex and pdflatex entry profiles'
    report['originalDVIAndPDFTraceDifferenceCases'] = [row['case'] for row in report['cases'] + report['boundaries']
        if not row['referenceDVIAndPDFTraceEqual']]
    report['truePDFTraceMismatchCases'] = [row['case'] for row in report['cases']
                                          if row.get('nativeTraceMatchesFrozenTruePDF') is False]
    report['truePDFExecutionAcceptanceGranted'] = False
    report['directPDFPhysicalAcceptanceGranted'] = False
    report['allChecksPass'] = all(row['allChecksPass'] for row in report['cases'] + report['boundaries'])
    if latex_engine == 'latex':
        verify_reexport(report, cli, dist, work, expected)
    else:
        report['nativeDVIReexport'] = {'status': 'not-applicable',
            'reason': 'This comparison reexports classic DVI only for the latex profile'}
    enforce_boundary_diagnostic_parity(report)
    report['allChecksPass'] = report['allChecksPass'] and report['executionProfileProbe']['allChecksPass']
    return report


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--cli', type=Path, required=True)
    parser.add_argument('--texmf-dist', type=Path, required=True)
    parser.add_argument('--wasm', type=Path)
    parser.add_argument('--keep', type=Path)
    parser.add_argument('--latex-engine', choices=('latex', 'pdflatex'), default='latex')
    args = parser.parse_args()
    with TemporaryDirectory(prefix='baren-box-packing-badness-') as temporary:
        work = args.keep.resolve() if args.keep else Path(temporary)
        report = verify_packing(args.cli.resolve(), args.texmf_dist.resolve(),
                                args.wasm.resolve() if args.wasm else None,
                                work, args.latex_engine)
    print(json.dumps(report, indent=2))
    raise SystemExit(0 if report['allChecksPass'] else 1)
