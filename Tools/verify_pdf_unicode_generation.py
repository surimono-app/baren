#!/usr/bin/env python3
"""Compare final Unicode-generation state with fixed original PDF observations.

The original PDF is the oracle for the final parameter's meaning. Baren page
data, physical DVI positions, and optional native/Wasm equality are measured
separately. This verifier exercises the PDF bridge's plan, not a fresh WebKit
print. Nonpositive values are an explicit unsupported WebKit output boundary.
"""
import argparse
import importlib.util
import json
from pathlib import Path
from tempfile import TemporaryDirectory

from compare_tex_document import ROOT, check, sha
from serve_playground import reference_runtime
from verify_pdf_glyph_unicode import cmap_destination, original_run, portable_result, trace

FIXTURES = ROOT / 'Tests/Fixtures/pdf-unicode-generation/portable'


def original_pdf(source, runtime, directory):
    from pypdf import PdfReader
    result = original_run(source, 'pdf', runtime, directory)
    if result['exit']:
        return result
    reader = PdfReader(directory / 'main.pdf')
    destinations, present = [], []
    for page in reader.pages:
        fonts = page['/Resources']['/Font']
        matched = 0
        for reference in fonts.values():
            font = reference.get_object()
            if not str(font.get('/BaseFont', '')).endswith('CMR10'):
                continue
            matched += 1
            present.append('/ToUnicode' in font)
            cmap = font.get('/ToUnicode')
            destinations.append(cmap_destination(cmap.get_object().get_data().decode('ascii'), 65)
                                if cmap else None)
        if matched != 1:
            raise ValueError('Expected exactly one original CMR10 font on each page')
    if len(set(present)) != 1 or len(set(destinations)) != 1:
        raise ValueError('The original final generation state differs between pages')
    result.update(pageCount=len(reader.pages), hasToUnicode=present[0],
                  originalCMR10DestinationForA=destinations[0],
                  extractedText=[page.extract_text() for page in reader.pages],
                  pdfSHA256=sha(directory / 'main.pdf'))
    return result


def verify(cli, dist, wasm=None, keep=None):
    expected = json.loads((FIXTURES.parent / 'portable-expected.json').read_bytes())
    reference = expected['reference']
    for name, digest in reference['inputs'].items():
        if sha(dist / name) != digest:
            raise ValueError('Original reference input changed: ' + name)
    for name, frozen in expected['cases'].items():
        if sha(FIXTURES / name) != frozen['sha256']:
            raise ValueError('Frozen input changed: ' + name)
    module = importlib.util.spec_from_file_location('baren_pdf_generation_bridge',
        ROOT / 'Sources/BarenCLI/Resources/webkit_pdf.py')
    bridge = importlib.util.module_from_spec(module)
    module.loader.exec_module(bridge)
    rows = []
    with TemporaryDirectory(prefix='baren-pdf-generation-') as temporary, \
         reference_runtime(dist, bundled_fonts=False) as runtime:
        work = keep or Path(temporary)
        work.mkdir(parents=True, exist_ok=True)
        tex, environment = runtime
        environment['max_print_line'] = '4096'
        if sha(Path(tex)) != reference['engineSHA256']:
            raise ValueError('Original pdfTeX executable changed')
        if sha(Path(environment['TEXFORMATS']) / 'pdflatex.fmt') != reference['formatSHA256']:
            raise ValueError('Original pdfLaTeX format changed')
        for name, frozen in sorted(expected['cases'].items()):
            source, directory = FIXTURES / name, work / Path(name).stem
            directory.mkdir(parents=True, exist_ok=True)
            oracle = original_pdf(source, runtime, directory / 'pdf')
            oracle_keys = ('exit', 'trace', 'pageCount', 'hasToUnicode',
                           'originalCMR10DestinationForA', 'extractedText')
            row = {'case': name, 'sourceSHA256': sha(source), 'referencePDF': oracle,
                   'referenceMatchesFrozen': all(oracle.get(key) == frozen[key] for key in oracle_keys)}
            comparison = check(source, cli, dist, runtime, directory / 'physical', 'computer-modern')
            row['physicalOutput'] = comparison
            if comparison['status'] not in ('exact', 'different'):
                row['nativeMatchesFrozen'] = False
                rows.append(row)
                continue
            output = directory / 'physical/out'
            document = json.loads((output / 'pages.json').read_bytes())
            row['nativeMatchesFrozen'] = (
                document.get('pdfGenerateUnicode', 1) == frozen['finalGenerateUnicode']
                and trace(document['messages']) == frozen['trace']
                and len(document['pages']) == frozen['pageCount'])
            row['defaultMetadataOmitted'] = (frozen['finalGenerateUnicode'] != 1
                                             or 'pdfGenerateUnicode' not in document)
            try:
                plan = bridge.glyph_unicode_plan((output / 'index.html').read_text())
                row['bridgeBoundaryMatches'] = frozen['finalGenerateUnicode'] > 0 and bool(plan['fonts'])
                row['bridgePlan'] = plan
            except ValueError as error:
                row['bridgeDiagnostic'] = str(error)
                row['bridgeBoundaryMatches'] = (frozen['finalGenerateUnicode'] <= 0
                    and 'does not support disabling ToUnicode' in str(error))
            if wasm:
                _, portable = portable_result(cli, source, dist, wasm, directory)
                auxiliary = json.loads((output / 'current/auxiliary.json').read_bytes())
                row['wasmDocumentAndAuxiliaryEqual'] = (portable['document'] == document
                                                       and portable['auxiliary'] == auxiliary)
            rows.append(row)
    required = ['referenceMatchesFrozen', 'nativeMatchesFrozen',
                'defaultMetadataOmitted', 'bridgeBoundaryMatches']
    if wasm:
        required.append('wasmDocumentAndAuxiliaryEqual')
    passed = all(all(row.get(key) is True for key in required)
                 and row['physicalOutput']['status'] == 'exact' for row in rows)
    return {'scope': 'Final pdfgentounicode state across pages and groups; verified PDF map or explicit WebKit boundary',
            'freshWebKitPrint': False, 'referenceCases': len(rows),
            'frozenExpectationsSHA256': sha(FIXTURES.parent / 'portable-expected.json'),
            'supportedRegistrationPlanCases': sum('bridgePlan' in row for row in rows),
            'explicitWebKitOutputBoundaries': sum('bridgeDiagnostic' in row for row in rows),
            'nativeSHA256': sha(cli), 'wasmSHA256': sha(wasm) if wasm else None,
            'cases': rows, 'allChecksPass': passed}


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
