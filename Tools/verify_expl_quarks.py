#!/usr/bin/env python3
"""Compare quarks and scan marks with frozen original pdfTeX observations."""
import argparse
import base64
import hashlib
import json
from pathlib import Path
import re
import shutil
import subprocess
from tempfile import TemporaryDirectory

from compare_tex_document import ROOT, check, sha, stage_project
from serve_playground import reference_runtime

FIXTURES = ROOT / 'Tests/Fixtures/expl-quarks'
BOUNDARIES = {
    'negative/duplicate-quark.tex': 'Control sequence already defined',
    'negative/defined-scan.tex': 'Control sequence already defined',
    'negative/duplicate-scan.tex': 'Scan mark',
    'negative/reused-scan-name.tex': 'Scan mark',
    'negative/kernel-scan-name.tex': 'Scan mark',
    'negative/missing-recursion-stop.tex': 'Unexpected end of input while reading delimited macro argument',
    'negative/protected-undefined-target.tex': 'Undefined control sequence',
}


def observed(messages, prefix='BAREN-QUARK:'):
    return [line for message in messages for line in message.splitlines()
            if line.startswith(prefix)]


def original(source, runtime, directory, trace_prefix='BAREN-QUARK:'):
    directory.mkdir(parents=True, exist_ok=True)
    shutil.copy2(source, directory / source.name)
    executable, env = runtime
    run = subprocess.run([executable, '-fmt=pdflatex', '-output-format=dvi', '-no-shell-escape',
                          '-halt-on-error', '-interaction=nonstopmode', source.name],
                         cwd=directory, env=env, capture_output=True, text=True, timeout=45)
    console = run.stdout + run.stderr
    (directory / 'console.txt').write_text(console)
    return {'exit': run.returncode, 'trace': observed([console], trace_prefix),
            'errors': [line for line in console.splitlines() if line.startswith('!')]}


def enforce_boundary_diagnostic_parity(report):
    """Opt in to complete stopped-diagnostic parity for an identified pair.

    Native runs a fixture relative to its parent directory. The boundary
    request instead retains the fixture-relative path as its entry/origin.
    Normalize exactly that recorded location path and the two CLI prefixes;
    retain reason text, source lines/columns, and the complete call stack.
    Existing families keep their previous behavior unless they call this.
    """
    if report.get('wasmSHA256') is None:
        return report
    for row in report['boundaries']:
        name = row['case']
        native = row['nativeDiagnostic']
        portable = row['wasmDiagnostic']
        prefixes_match = native.startswith('baren: ') and portable.startswith('baren-wasm: ')
        native = native.removeprefix('baren: ')
        portable = portable.removeprefix('baren-wasm: ')
        location = re.escape(name) + r'(?=:\d+:\d+\b)'
        portable = re.sub(location, lambda _: Path(name).name, portable)
        equal = prefixes_match and native == portable
        row['diagnosticEntryPathRelocation'] = {'wasm': name, 'native': Path(name).name}
        row['nativeWasmFullDiagnosticEqualAfterEntryRelocation'] = equal
        row['allChecksPass'] = row['allChecksPass'] and equal
    report['boundaryFullDiagnosticParityRequired'] = True
    report['allChecksPass'] = report['allChecksPass'] and all(
        row['allChecksPass'] for row in report['cases'] + report['boundaries'])
    return report


def boundary_dependency_project(cli, dist, source, name, directory, engine_arguments):
    """Capture a selected stopped case's preamble dependencies, then restore it.

    A successful sibling may not load a package needed by a rejected input.
    This probe is used only to collect dependencies; the actual Wasm run must
    receive the original complete input, including its unsupported operation.
    The opt-in profile requires one standalone, literal begin-document line.
    """
    original_bytes = source.read_bytes()
    beginnings = list(re.finditer(rb'(?m)^[ \t]*\\begin\{document\}[ \t]*(?:%[^\r\n]*)?\r?$',
                                 original_bytes))
    if len(beginnings) != 1:
        raise ValueError('Boundary dependency probe needs one literal begin-document line: ' + name)
    probe_bytes = original_bytes[:beginnings[0].end()] + b'\nX\n\\end{document}\n'
    probe_root = directory / 'dependency-probe'
    probe_root.mkdir(parents=True, exist_ok=True)
    stage_project(source, probe_root)
    probe_source = probe_root / source.name
    probe_source.write_bytes(probe_bytes)
    capture = subprocess.run([str(cli), 'project', str(probe_source), '--texmf', str(dist),
                              '--font-profile', 'computer-modern', *engine_arguments],
                             capture_output=True, timeout=45, check=True)
    (directory / 'dependency-probe-project.json').write_bytes(capture.stdout)
    request = json.loads(capture.stdout)
    old = request['entry']
    for key in ('files', 'byteFiles', 'origins'):
        request.get(key, {}).pop(old, None)
        request.get(key, {}).pop(name, None)
    if 'distributionFiles' in request:
        request['distributionFiles'] = [path for path in request['distributionFiles']
                                        if path not in (old, name)]
    request['entry'] = name
    request.setdefault('origins', {})[name] = name
    try:
        original_text = original_bytes.decode('utf-8')
    except UnicodeDecodeError:
        original_text = None
    # Native retains a physical BOM in byteFiles because Foundation's UTF-8
    # decoder can consume it. Preserve that same spelling and decoding mode.
    if original_text is None or original_bytes.startswith(b'\xef\xbb\xbf'):
        request.setdefault('byteFiles', {})[name] = base64.b64encode(original_bytes).decode('ascii')
        restored_bytes = base64.b64decode(request['byteFiles'][name], validate=True)
    else:
        request.setdefault('files', {})[name] = original_text
        restored_bytes = request['files'][name].encode('utf-8')
    if restored_bytes != original_bytes or source.read_bytes() != original_bytes:
        raise ValueError('Boundary input was not restored byte-for-byte: ' + name)
    record = {
        'method': 'same-preamble-with-standard-body',
        'probeOnlyForDependencyCapture': True,
        'probeInputSHA256': hashlib.sha256(probe_bytes).hexdigest(),
        'probeProjectSHA256': hashlib.sha256(capture.stdout).hexdigest(),
        'originalInputSHA256': hashlib.sha256(original_bytes).hexdigest(),
        'restoredInputSHA256': hashlib.sha256(restored_bytes).hexdigest(),
        'originalEntryRestored': request['entry'] == name and request['origins'][name] == name,
        'originalBytesRestored': True,
        'dependencyFiles': sorted((set(request.get('files', {}))
                                   | set(request.get('byteFiles', {}))) - {name}),
    }
    return request, record


def verify(cli, dist, wasm=None, keep=None, *, fixtures=FIXTURES, boundary_reasons=BOUNDARIES,
           trace_prefix='BAREN-QUARK:', scope=None, zero_page_cases=(), require_reference_format=False,
           latex_engine=None, expectations_file='expected.json', boundary_probe_cases=()):
    expectations_path = fixtures / expectations_file
    expected = json.loads(expectations_path.read_bytes())
    for name, digest in expected['reference']['sources'].items():
        if sha(dist / name) != digest:
            raise ValueError('Original source differs from frozen quark observations: ' + name)
    for name, frozen in expected['cases'].items():
        if sha(fixtures / name) != frozen['sha256']:
            raise ValueError('Input differs from frozen observation: ' + name)
    if {path.relative_to(fixtures).as_posix() for path in fixtures.rglob('*.tex')} != set(expected['cases']):
        raise ValueError('Fixture inputs and frozen observations differ')
    if not expected['cases'] or not set(boundary_reasons).issubset(expected['cases']):
        raise ValueError('Missing fixture observations or rejection cases')
    boundary_probe_cases = set(boundary_probe_cases)
    if not boundary_probe_cases.issubset(boundary_reasons):
        raise ValueError('Dependency probes must select identified boundary cases')
    if not set(zero_page_cases).issubset(expected['cases']) or set(zero_page_cases) & set(boundary_reasons):
        raise ValueError('Invalid zero-page fixture selection')
    if any(expected['cases'][name]['exit'] != 0 for name in zero_page_cases):
        raise ValueError('Zero-page observations require original-engine success')
    rows, boundaries, seed = [], [], None
    engine_arguments = ['--latex-engine', latex_engine] if latex_engine is not None else []
    reference_format = None
    with TemporaryDirectory(prefix='baren-quarks-') as temporary, reference_runtime(dist, bundled_fonts=False) as runtime:
        work = keep or Path(temporary)
        work.mkdir(parents=True, exist_ok=True)
        runtime[1]['max_print_line'] = '4096'
        if require_reference_format:
            reference_format = {'profilePath': str(dist.resolve()),
                                'formatSHA256': sha(Path(runtime[1]['TEXFORMATS']) / 'pdflatex.fmt')}
            if (reference_format['profilePath'] != expected['reference'].get('formatProfilePath')
                    or reference_format['formatSHA256'] != expected['reference'].get('formatSHA256')):
                raise ValueError('The reference profile path or format bytes differ from the frozen observations')
        for name in sorted(set(expected['cases']) - set(boundary_reasons)) + sorted(boundary_reasons):
            source, frozen = fixtures / name, expected['cases'][name]
            directory = work / Path(name).stem
            reference = original(source, runtime, directory / 'reference', trace_prefix)
            row = {'case': name, 'reference': reference,
                   'referenceMatchesFrozen': reference == {key: frozen[key] for key in reference}}
            if name in boundary_reasons:
                native = subprocess.run([str(cli), 'build', str(source), '--texmf', str(dist),
                                         '--font-profile', 'computer-modern', '--emit', 'json',
                                         '-o', str(directory / 'out'), *engine_arguments],
                                        capture_output=True, text=True, timeout=45)
                row.update(nativeExit=native.returncode, nativeDiagnostic=native.stderr.strip(),
                           nativeMatchesExpected=native.returncode == 1 and boundary_reasons[name] in native.stderr,
                           compatibility='both-rejected' if frozen['exit'] else 'unsupported-original-valid-input')
                if wasm:
                    if name in boundary_probe_cases:
                        request, probe = boundary_dependency_project(
                            cli, dist, source, name, directory, engine_arguments)
                        row['boundaryDependencyProbe'] = probe
                    else:
                        if seed is None:
                            raise ValueError('A successful request is needed for boundary dependencies')
                        request = json.loads(json.dumps(seed))
                        old = request['entry']
                        for key in ('files', 'byteFiles', 'origins'):
                            request.get(key, {}).pop(old, None)
                        request['entry'] = name
                        request['files'][name] = source.read_text()
                        request.setdefault('origins', {})[name] = name
                    path = directory / 'project.json'
                    path.write_text(json.dumps(request))
                    portable = subprocess.run(['node', str(ROOT / 'Tools/run_wasm.cjs'), '--full', str(path), str(wasm)],
                                              capture_output=True, text=True, timeout=45)
                    diagnostic = portable.stdout + portable.stderr
                    row.update(wasmExit=portable.returncode, wasmDiagnostic=diagnostic.strip(),
                               wasmMatchesExpected=portable.returncode == 1 and boundary_reasons[name] in diagnostic)
                row['allChecksPass'] = row['referenceMatchesFrozen'] and row['nativeMatchesExpected'] and row.get('wasmMatchesExpected', True)
                boundaries.append(row)
                continue
            if name in zero_page_cases:
                # No DVI exists for a genuinely empty document. This opt-in
                # profile checks the absence of output explicitly; a missing
                # paper observation never makes other fixtures pass.
                output = directory / 'physical/out'
                native = subprocess.run([str(cli), 'build', str(source), '--texmf', str(dist),
                                         '--font-profile', 'computer-modern', '--emit', 'json',
                                         '--max-passes', '2', '-o', str(output), *engine_arguments],
                                        capture_output=True, text=True, timeout=45)
                empty = (not native.returncode and
                         json.loads((output / 'pages.json').read_bytes())['pages'] == [])
                reference_output = directory / 'reference'
                reference_empty = (reference['exit'] == 0
                    and 'No pages of output.' in (reference_output / 'console.txt').read_text()
                    and not (reference_output / (source.stem + '.dvi')).exists()
                    and not (reference_output / (source.stem + '.pdf')).exists())
                comparison = {'status': 'exact-empty' if empty and reference_empty else 'empty-output-mismatch',
                              'referencePages': 0 if reference_empty else None,
                              'barenPages': 0 if empty else None,
                              'nativeDiagnostic': native.stderr.strip()}
            else:
                comparison = check(source, cli, dist, runtime, directory / 'physical', 'computer-modern',
                                   latex_engine=latex_engine)
            row['output'] = comparison
            if comparison['status'] not in ('exact', 'different', 'exact-empty'):
                row['allChecksPass'] = False
                rows.append(row)
                continue
            output = directory / 'physical/out'
            document = json.loads((output / 'pages.json').read_bytes())
            actual = observed(document['messages'], trace_prefix)
            row.update(nativeTrace=actual, nativeMatchesFrozen=actual == frozen['trace'])
            if wasm:
                request = subprocess.run([str(cli), 'project', str(source), '--texmf', str(dist),
                                          '--font-profile', 'computer-modern', *engine_arguments],
                                         capture_output=True, timeout=45, check=True)
                path = directory / 'project.json'
                path.write_bytes(request.stdout)
                portable = subprocess.run(['node', str(ROOT / 'Tools/run_wasm.cjs'), '--full', str(path), str(wasm)],
                                          capture_output=True, timeout=45, check=True)
                value = json.loads(portable.stdout)
                auxiliary = json.loads((output / 'current/auxiliary.json').read_bytes())
                row['wasmDocumentAndAuxiliaryEqual'] = value['document'] == document and value['auxiliary'] == auxiliary
                seed = json.loads(request.stdout)
            row['allChecksPass'] = comparison['status'] in ('exact', 'exact-empty') and row['referenceMatchesFrozen'] and row['nativeMatchesFrozen'] and row.get('wasmDocumentAndAuxiliaryEqual', True)
            rows.append(row)
    unsupported = [row['case'] for row in boundaries if row['compatibility'] == 'unsupported-original-valid-input']
    rejected = [row['case'] for row in boundaries if row['compatibility'] == 'both-rejected']
    report = {'schema': 1, 'nativeSHA256': sha(cli), 'wasmSHA256': sha(wasm) if wasm else None,
            'frozenExpectationsSHA256': sha(expectations_path), 'cases': rows, 'boundaries': boundaries,
            'originalValidSupportedCases': len(rows), 'originalValidUnsupportedCases': unsupported,
            'originalRejectedCases': rejected,
            'allChecksPass': all(row['allChecksPass'] for row in rows + boundaries),
            'scope': scope or 'Public quark and scan construction, nil/no-value comparisons, their pinned variants, recursion stop/do/break functions, and delimiter helpers. Private kernel quark-function generators are not included.'}
    if require_reference_format:
        report['referenceFormat'] = reference_format
    if latex_engine is not None:
        report['latexEngine'] = latex_engine
    if boundary_probe_cases:
        report['boundaryDependencyProbeCases'] = sorted(boundary_probe_cases)
    return report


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
