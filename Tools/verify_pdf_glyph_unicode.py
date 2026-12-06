#!/usr/bin/env python3
"""Compare explicit glyph registrations with frozen original DVI and PDF observations.

The original PDF CMap is an oracle for registration semantics. Baren retains the
same explicit registrations in PageDocument metadata and its embedded HTML JSON.
Drawing does not apply them. The bounded WebKit text-map bridge is verified
separately; metadata, physical DVI output, and native/Wasm results are checked
independently below.
"""
import argparse
import json
from pathlib import Path
import re
import shutil
import subprocess
from tempfile import TemporaryDirectory

from compare_tex_document import ROOT, check, sha
from serve_playground import reference_runtime

FIXTURES = ROOT / 'Tests/Fixtures/pdf-glyph-unicode'
UNSUPPORTED = ROOT / 'Tests/Fixtures/pdf-glyph-unicode-boundaries'


def trace(lines):
    return [line for line in lines if line.startswith('BAREN-') and not line.startswith('BAREN-PAPER-SP=')]


def warnings(lines, *, native=False):
    prefix = 'ToUnicode warning: ' if native else 'ToUnicode: '
    return [line.split(prefix, 1)[1] for line in lines if prefix in line]


def cmap_destination(text, character):
    for line in text.splitlines():
        match = re.fullmatch(r'<([0-9A-F]+)> <([0-9A-F]+)>', line)
        if match and int(match[1], 16) == character:
            return match[2]
        match = re.fullmatch(r'<([0-9A-F]+)> <([0-9A-F]+)> <([0-9A-F]+)>', line)
        if match and int(match[1], 16) <= character <= int(match[2], 16):
            value = int(match[3], 16) + character - int(match[1], 16)
            return format(value, '0' + str(len(match[3])) + 'X')
    return None


def original_run(source, mode, runtime, directory):
    directory.mkdir(parents=True, exist_ok=True)
    shutil.copy2(source, directory / 'main.tex')
    tex, env = runtime
    run = subprocess.run([tex, '-fmt=pdflatex', '-output-format=' + mode,
                          '-no-shell-escape', '-halt-on-error', '-interaction=nonstopmode', 'main.tex'],
                         cwd=directory, env=env, capture_output=True, text=True, timeout=90)
    console = run.stdout + run.stderr
    (directory / 'console.txt').write_text(console)
    lines = console.splitlines()
    return {'exit': run.returncode, 'trace': trace(lines), 'warnings': warnings(lines),
            'errors': [line for line in lines if line.startswith('!')]}


def original_pdf(source, runtime, directory, frozen):
    from pypdf import PdfReader

    result = original_run(source, 'pdf', runtime, directory)
    if result['exit'] != 0:
        return dict(result, matchesFrozen=False)
    reader = PdfReader(directory / 'main.pdf')
    maps = []
    for page in reader.pages:
        resources = page.get('/Resources')
        fonts = resources.get_object().get('/Font') if resources else None
        for ref in fonts.get_object().values() if fonts else []:
            font = ref.get_object()
            if str(font.get('/BaseFont')).endswith('CMR10') and '/ToUnicode' in font:
                maps.append(font['/ToUnicode'].get_data().decode('ascii'))
    if len(maps) != 1:
        raise ValueError('Expected one original CMR10 ToUnicode map: ' + source.name)
    (directory / 'cmap.txt').write_text(maps[0])
    destinations = {'A': cmap_destination(maps[0], 0x41)}
    matches = destinations['A'] == frozen['originalCMR10DestinationForA']
    if 'fi' in frozen['mappings']:
        destinations['fi'] = cmap_destination(maps[0], 0x0C)
        matches = matches and destinations['fi'] == frozen['mappings']['fi']
    result.update(destinations=destinations,
                  matchesFrozen=matches and result['trace'] == frozen['trace'] and result['warnings'] == frozen['warnings'])
    return result


def portable_result(cli, source, dist, wasm, directory):
    request = subprocess.run([str(cli), 'project', str(source), '--texmf', str(dist),
                              '--font-profile', 'computer-modern'], capture_output=True, timeout=90, check=True)
    path = directory / 'project.json'
    path.write_bytes(request.stdout)
    portable = subprocess.run(['node', str(ROOT / 'Tools/run_wasm.cjs'), '--full', str(path), str(wasm)],
                              capture_output=True, timeout=90, check=True)
    return json.loads(request.stdout), json.loads(portable.stdout)


def native_boundary(cli, source, dist, directory, diagnostic, wasm, seed):
    native = subprocess.run([str(cli), 'build', str(source), '--texmf', str(dist), '--font-profile',
                             'computer-modern', '--emit', 'json', '-o', str(directory / 'out')],
                            capture_output=True, text=True, timeout=90)
    result = {'nativeExit': native.returncode, 'nativeDiagnostic': native.stderr.strip(),
              'nativeMatchesFrozen': native.returncode == 1 and diagnostic in native.stderr}
    if wasm:
        if seed is None:
            raise ValueError('A successful request is needed for boundary dependencies')
        request = json.loads(json.dumps(seed))
        old = request['entry']
        for key in ('files', 'byteFiles', 'origins'):
            request.get(key, {}).pop(old, None)
        request['entry'] = source.name
        request['files'][source.name] = source.read_text()
        request.setdefault('origins', {})[source.name] = source.name
        path = directory / 'project.json'
        path.write_text(json.dumps(request))
        portable = subprocess.run(['node', str(ROOT / 'Tools/run_wasm.cjs'), '--full', str(path), str(wasm)],
                                  capture_output=True, text=True, timeout=90)
        text = portable.stdout + portable.stderr
        result.update(wasmExit=portable.returncode, wasmDiagnostic=text.strip(),
                      wasmMatchesFrozen=portable.returncode == 1 and diagnostic in text)
    return result


def verify(cli, dist, wasm=None, keep=None):
    expected = json.loads((FIXTURES / 'expected.json').read_bytes())
    unsupported_expected = json.loads((UNSUPPORTED / 'expected.json').read_bytes())
    supported_boundaries = json.loads((UNSUPPORTED / 'supported.json').read_bytes())['cases']
    if not set(supported_boundaries) <= set(unsupported_expected['cases']):
        raise ValueError('A supported boundary must retain its original frozen observation')
    for name, digest in expected['reference']['sources'].items():
        if sha(dist / name) != digest:
            raise ValueError('Original source differs from frozen glyph observations: ' + name)
    for name, frozen in expected['cases'].items():
        if sha(FIXTURES / name) != frozen['sha256']:
            raise ValueError('Input differs from frozen glyph observation: ' + name)
    for name, frozen in unsupported_expected['cases'].items():
        if sha(UNSUPPORTED / name) != frozen['sha256']:
            raise ValueError('Input differs from frozen unsupported glyph boundary: ' + name)
    if sha(FIXTURES / 'stock-mapping-input.tex') != expected['stockMappingInput']['sha256']:
        raise ValueError('Stock mapping input differs from its frozen source')

    rows, boundaries, unsupported, completed, seed = [], [], [], [], None
    with TemporaryDirectory(prefix='baren-glyph-unicode-') as temporary, reference_runtime(dist, bundled_fonts=False) as runtime:
        work = keep or Path(temporary)
        work.mkdir(parents=True, exist_ok=True)
        tex, env = runtime
        env['max_print_line'] = '4096'
        if sha(Path(tex)) != expected['reference']['binarySHA256']:
            raise ValueError('Original pdfTeX binary differs from the frozen reference')
        if sha(Path(env['TEXFORMATS']) / 'pdflatex.fmt') != expected['reference']['formatSHA256']:
            raise ValueError('Original LaTeX format differs from the frozen reference')

        normal = sorted(name for name, value in expected['cases'].items() if value['exit'] == 0)
        rejected = sorted(set(expected['cases']) - set(normal))
        for name in normal:
            frozen = expected['cases'][name]
            source, directory = FIXTURES / name, work / Path(name).stem
            directory.mkdir(parents=True, exist_ok=True)
            row = {'case': name, 'sourceSHA256': sha(source)}
            row['referencePDF'] = original_pdf(source, runtime, directory / 'pdf', frozen)
            if cli:
                comparison = check(source, cli, dist, runtime, directory / 'physical', 'computer-modern')
                row['physicalOutput'] = comparison
                log = directory / ('physical/oracle/' + source.stem + '.log')
                original = log.read_text().splitlines() if log.is_file() else []
                row['referenceMatchesFrozen'] = trace(original) == frozen['trace'] and warnings(original) == frozen['warnings']
                if comparison['status'] not in ('exact', 'different'):
                    row['nativeMatchesFrozen'] = False
                    rows.append(row)
                    continue
                output = directory / 'physical/out'
                document = json.loads((output / 'pages.json').read_bytes())
                actual = [line for item in document['messages'] for line in item.splitlines()]
                row['nativeMatchesFrozen'] = trace(actual) == frozen['trace'] and warnings(actual, native=True) == frozen['warnings']
                row['nativeMappingsMatchFrozen'] = document.get('pdfGlyphToUnicodeMappings', {}) == frozen['mappings']
                row['metadataAbsentWhenUnregistered'] = bool(frozen['mappings']) or 'pdfGlyphToUnicodeMappings' not in document
                if wasm:
                    seed, portable = portable_result(cli, source, dist, wasm, directory)
                    auxiliary = json.loads((output / 'current/auxiliary.json').read_bytes())
                    row['wasmDocumentAndAuxiliaryEqual'] = portable['document'] == document and portable['auxiliary'] == auxiliary
            else:
                reference = original_run(source, 'dvi', runtime, directory / 'dvi')
                row['referenceDVI'] = reference
                row['referenceMatchesFrozen'] = reference == {key: frozen[key] for key in ('exit', 'trace', 'warnings', 'errors')}
            rows.append(row)

        for name in rejected:
            frozen = expected['cases'][name]
            source, directory = FIXTURES / name, work / Path(name).stem
            reference = original_run(source, 'dvi', runtime, directory / 'dvi')
            row = {'case': name, 'referenceDVI': reference,
                   'referenceMatchesFrozen': reference == {key: frozen[key] for key in ('exit', 'trace', 'warnings', 'errors')}}
            if cli:
                row.update(native_boundary(cli, source, dist, directory, frozen['nativeDiagnostic'], wasm, seed))
            boundaries.append(row)

        for name, frozen in unsupported_expected['cases'].items():
            source, directory = UNSUPPORTED / name, work / ('unsupported-' + Path(name).stem)
            reference = original_run(source, 'dvi', runtime, directory / 'dvi')
            pdf = original_pdf(source, runtime, directory / 'pdf', dict(frozen, mappings={}))
            promoted = name in supported_boundaries
            row = {'case': name, 'compatibility': 'supported-original-boundary' if promoted else frozen['compatibility'], 'referenceDVI': reference,
                   'referencePDF': pdf, 'sourceSHA256': sha(source),
                   'referenceMatchesFrozen': reference == {key: frozen[key] for key in ('exit', 'trace', 'warnings', 'errors')} and pdf['matchesFrozen']}
            if cli and promoted:
                comparison = check(source, cli, dist, runtime, directory / 'physical', 'computer-modern')
                row['physicalOutput'] = comparison
                if comparison['status'] in ('exact', 'different'):
                    output = directory / 'physical/out'
                    document = json.loads((output / 'pages.json').read_bytes())
                    actual = [line for item in document['messages'] for line in item.splitlines()]
                    row['nativeMatchesFrozen'] = trace(actual) == frozen['trace'] and warnings(actual, native=True) == frozen['warnings']
                    row['nativeMappingsMatchFrozen'] = document.get('pdfGlyphToUnicodeMappings', {}).get('A') == frozen['originalCMR10DestinationForA']
                    if wasm:
                        _, portable = portable_result(cli, source, dist, wasm, directory)
                        auxiliary = json.loads((output / 'current/auxiliary.json').read_bytes())
                        row['wasmDocumentAndAuxiliaryEqual'] = portable['document'] == document and portable['auxiliary'] == auxiliary
                else:
                    row['nativeMatchesFrozen'] = False
            elif cli:
                row.update(native_boundary(cli, source, dist, directory, frozen['nativeDiagnostic'], wasm, seed))
            (completed if promoted else unsupported).append(row)

        source = FIXTURES / 'stock-mapping-input.tex'
        directory = work / 'stock-mapping-input'
        directory.mkdir(parents=True, exist_ok=True)
        stock = {'sourceSHA256': sha(source)}
        if cli:
            comparison = check(source, cli, dist, runtime, directory / 'physical', 'computer-modern')
            stock['physicalOutput'] = comparison
            log = directory / ('physical/oracle/' + source.stem + '.log')
            original = log.read_text().splitlines() if log.is_file() else []
            stock['referenceMatchesFrozen'] = trace(original) == expected['stockMappingInput']['trace']
            if comparison['status'] in ('exact', 'different'):
                output = directory / 'physical/out'
                document = json.loads((output / 'pages.json').read_bytes())
                stock['nativeMatchesFrozen'] = trace(document['messages']) == expected['stockMappingInput']['trace']
                mappings = document.get('pdfGlyphToUnicodeMappings', {})
                stock['metadataRegistrationCount'] = len(mappings)
                stock['nativeMappingsMatchFrozen'] = (len(mappings) == 5505
                    and mappings.get('A') == '0041' and mappings.get('fi') == '00660069'
                    and mappings.get('Omega') == '2126' and None not in mappings.values())
                if wasm:
                    _, portable = portable_result(cli, source, dist, wasm, directory)
                    auxiliary = json.loads((output / 'current/auxiliary.json').read_bytes())
                    stock['wasmDocumentAndAuxiliaryEqual'] = portable['document'] == document and portable['auxiliary'] == auxiliary
            else:
                stock['nativeMatchesFrozen'] = False
        else:
            reference = original_run(source, 'dvi', runtime, directory / 'dvi')
            stock['referenceDVI'] = reference
            stock['referenceMatchesFrozen'] = reference['exit'] == 0 and reference['trace'] == expected['stockMappingInput']['trace']

    reference_ok = all(row['referenceMatchesFrozen'] and row.get('referencePDF', {}).get('matchesFrozen', False) for row in rows)
    reference_ok = reference_ok and all(row['referenceMatchesFrozen'] for row in boundaries + unsupported + completed) and stock.get('referenceMatchesFrozen', True)
    native_ok = (all(row.get('nativeMatchesFrozen', False) and row.get('nativeMappingsMatchFrozen', False)
                     and row.get('metadataAbsentWhenUnregistered', False)
                     and row['physicalOutput']['status'] == 'exact' for row in rows)
                 and all(row.get('nativeMatchesFrozen', False) for row in boundaries + unsupported)
                 and all(row.get('nativeMatchesFrozen', False) and row.get('nativeMappingsMatchFrozen', False)
                         and row['physicalOutput']['status'] == 'exact' for row in completed)
                 and stock.get('nativeMatchesFrozen', False) and stock.get('nativeMappingsMatchFrozen', False)
                 and stock['physicalOutput']['status'] == 'exact') if cli else None
    wasm_ok = (all(row.get('wasmDocumentAndAuxiliaryEqual', False) for row in rows)
               and all(row.get('wasmDocumentAndAuxiliaryEqual', False) for row in completed)
               and all(row.get('wasmMatchesFrozen', False) for row in boundaries + unsupported)
               and stock.get('wasmDocumentAndAuxiliaryEqual', False)) if wasm else None
    return {'schema': 1, 'nativeSHA256': sha(cli) if cli else None, 'wasmSHA256': sha(wasm) if wasm else None,
            'frozenExpectationsSHA256': sha(FIXTURES / 'expected.json'), 'referenceSources': expected['reference']['sources'],
            'cases': rows, 'boundaries': boundaries, 'unsupportedOriginalValidInputs': unsupported,
            'completedOriginalBoundaryInputs': completed, 'supportedBoundariesSHA256': sha(UNSUPPORTED / 'supported.json'), 'stockMappingInput': stock,
            'allReferenceChecksPass': reference_ok, 'allNativeChecksPass': native_ok, 'allWasmChecksPass': wasm_ok,
            'allChecksPass': reference_ok and native_ok is not False and wasm_ok is not False,
            'allReferenceValidInputsCompleted': bool(native_ok and not unsupported) if cli else None,
            'originalScope': expected['scope'],
            'scope': 'Explicit pdfTeX glyph registrations and supported final auxiliary replay, retained as raw hexadecimal strings or null suppressions in PageDocument metadata. Native/Wasm metadata and physical DVI output are compared. Dynamic HTML embeds the metadata; drawing and WebKit PDF text extraction do not yet apply it. Original PDF CMaps are registration oracles, not new Baren PDF output measurements.'}


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--cli', type=Path)
    parser.add_argument('--reference-only', action='store_true')
    parser.add_argument('--texmf-dist', type=Path, default=Path('/usr/share/texlive/texmf-dist'))
    parser.add_argument('--wasm', type=Path)
    parser.add_argument('--keep', type=Path)
    args = parser.parse_args()
    if not args.reference_only and args.cli is None:
        parser.error('--cli is required unless --reference-only is selected')
    if args.reference_only and (args.cli or args.wasm):
        parser.error('--reference-only cannot be combined with --cli or --wasm')
    report = verify(args.cli.resolve() if args.cli else None, args.texmf_dist.resolve(),
                    args.wasm.resolve() if args.wasm else None, args.keep.resolve() if args.keep else None)
    print(json.dumps(report, indent=2))
    raise SystemExit(0 if report['allChecksPass'] else 1)
