#!/usr/bin/env python3
"""Compare finite literal Catalog PUT with frozen original DVI/PDF and Native/Wasm.

Only the original driver executes PostScript. Baren's output reconstructs
literal declarations from typed, shipped metadata. Actual DVI-derived PDFs are
compared separately from HTML metadata and do not imply fresh WebKit printing.
"""
import argparse
import json
import os
from pathlib import Path
import re
import subprocess
from tempfile import TemporaryDirectory

from catalog_put_special import canonical_payload, parse_catalog_put
from compare_tex_document import ROOT, PhysicalDVI, check, sha
from serve_playground import reference_runtime
from verify_document_view import command, print_dvi
from verify_pdf_glyph_unicode import original_run

FIXTURES = ROOT / 'Tests/Fixtures/empty-catalog-put'


def pdf_catalog(path):
    """Normalize Catalog objects while excluding page trees and generated XMP."""
    from pypdf import PdfReader
    from pypdf.generic import BooleanObject, IndirectObject, NullObject
    pdf = PdfReader(path)

    def value(obj):
        if isinstance(obj, IndirectObject):
            for index, page in enumerate(pdf.pages):
                if page.indirect_reference == obj:
                    return {'page': index + 1}
            return value(obj.get_object())
        if isinstance(obj, NullObject):
            return None
        if isinstance(obj, BooleanObject):
            return bool(obj.value)
        if isinstance(obj, dict):
            return {str(key): value(item) for key, item in sorted(obj.items())}
        if isinstance(obj, list):
            return [value(item) for item in obj]
        if isinstance(obj, (int, float)):
            return float(obj)
        return str(obj)

    return {'pages': len(pdf.pages), 'catalog': {
        key: value(item) for key, item in sorted(pdf.trailer['/Root'].items())
        if key not in ('/Pages', '/Metadata')}}


def emitted_put_pages(path, dist, document):
    """Read emitted DVI instructions and require canonical PS spellings."""
    class EmittedDVI(PhysicalDVI):
        def special(self, payload):
            fields = parse_catalog_put(payload)
            if fields is not None and payload != canonical_payload(fields).encode('ascii'):
                self.reject('Emitted Catalog PUT was not reconstructed canonically')
            super().special(payload)

    def resolve(stem, extension):
        # These fixed inputs use the original public Computer Modern fonts.
        preferred = dist / 'fonts' / extension / 'public/cm' / (stem + '.' + extension)
        if preferred.is_file():
            return preferred
        matches = sorted((dist / 'fonts' / extension).glob('**/' + stem + '.' + extension))
        if len(matches) > 1:
            raise ValueError('Ambiguous emitted DVI metric: ' + stem)
        return matches[0] if matches else None

    papers = [(page.get('mediaWidthSP', page['widthSP']), page.get('mediaHeightSP', page['heightSP'])) for page in document['pages']]
    importer = EmittedDVI(path.read_bytes(), papers[0], resolve, page_media=papers)
    importer.run()
    return importer.empty_catalog_put_pages, importer.catalog_puts


def verify(cli, dist, driver_dist, wasm=None, keep=None):
    frozen = json.loads((FIXTURES / 'expected.json').read_bytes())
    for name, digest in frozen['reference']['driverPrologs'].items():
        if sha(driver_dist / name) != digest:
            raise ValueError('Original dvips support changed: ' + name)
    for name, digest in frozen['reference']['inputs'].items():
        if sha(dist / name) != digest:
            raise ValueError('Original TeX input changed: ' + name)
    rows, seed = [], None
    with TemporaryDirectory(prefix='baren-empty-catalog-') as temporary, reference_runtime(dist, bundled_fonts=False) as runtime:
        work = keep or Path(temporary)
        work.mkdir(parents=True, exist_ok=True)
        tex, environment = runtime
        if sha(Path(tex)) != frozen['reference']['engineSHA256']:
            raise ValueError('Original pdfTeX executable changed')
        format_sha = sha(Path(environment['TEXFORMATS']) / 'pdflatex.fmt')
        if format_sha != frozen['reference']['formatSHA256']:
            raise ValueError('Original pdfLaTeX format changed')
        driver_env = dict(environment,
            TEXCONFIG=os.pathsep.join(str(driver_dist / p) for p in ('dvips/config', 'dvips/tetex')),
            TEXPSHEADERS=f'{driver_dist}/dvips//:{dist}/fonts/enc//:{dist}/fonts/type1//',
            T1FONTS=f'{dist}/fonts/type1//', ENCFONTS=f'{dist}/fonts/enc//', VFFONTS=f'{dist}/fonts/vf//')
        for name, expected in sorted(frozen['cases'].items()):
            source = FIXTURES / name
            if sha(source) != expected['sha256']:
                raise ValueError('Frozen Catalog PUT source changed: ' + name)
            directory = work / source.stem
            directory.mkdir(parents=True, exist_ok=True)
            oracle = original_run(source, 'dvi', runtime, directory / 'reference')
            if oracle['exit']:
                raise ValueError('Original Catalog PUT TeX input failed: ' + name)
            row = {'case': name, 'supported': expected['supported']}
            try:
                oracle_pdf = print_dvi(directory / 'reference/main.dvi', directory / 'reference-pdf', driver_env)
                row['referenceDriverAccepted'] = True
                row['referencePDF'] = pdf_catalog(oracle_pdf)
            except ValueError as exc:
                row['referenceDriverAccepted'] = False
                row['referenceDriverDiagnostic'] = str(exc)
            row['referenceMatchesFrozen'] = (row['referenceDriverAccepted'] == expected['referenceDriverAccepted']
                and row.get('referencePDF') == expected.get('referencePDF'))
            direct = original_run(source, 'pdf', runtime, directory / 'reference-direct-pdf')
            row['referenceDirectPDFMatches'] = (direct['exit'] == 0 and
                pdf_catalog(directory / 'reference-direct-pdf/main.pdf') == expected['referenceDirectPDF'])
            base = [str(cli), 'build', str(source), '--texmf', str(dist), '--font-profile', 'computer-modern']
            native = subprocess.run(base + ['--latex-engine', 'latex', '--emit', 'json,html,dvi', '-o', str(directory / 'native')],
                                    capture_output=True, text=True, timeout=90)
            (directory / 'native.stdout').write_text(native.stdout)
            (directory / 'native.stderr').write_text(native.stderr)
            if expected['supported']:
                if native.returncode:
                    raise ValueError('Native Catalog PUT input failed: ' + name + ': ' + native.stderr[-1600:])
                output = directory / 'native'
                document = json.loads((output / 'pages.json').read_bytes())
                puts = expected.get('referenceCatalogPuts', [])
                empty = expected.get('referenceEmptyPUTPages', expected['referencePUTPages'])
                if sorted(empty + [event['page'] for event in puts]) != expected['referencePUTPages']:
                    raise ValueError('Inconsistent frozen preference declarations')
                row['nativeMatchesFrozen'] = (document.get('dviEmptyCatalogPuts', []) == empty
                    and document.get('dviCatalogPuts', []) == puts
                    and document.get('documentView') == expected['referenceDocumentView'])
                row['physical'] = check(source, cli, dist, runtime, directory / 'physical',
                                        'computer-modern', latex_engine='latex')
                row['physicalDVIEqual'] = row['physical']['status'] == 'exact'
                row['emittedPUTPages'], row['emittedCatalogPuts'] = emitted_put_pages(output / 'current/document.dvi', dist, document)
                row['emittedPUTPagesEqual'] = row['emittedPUTPages'] == empty and row['emittedCatalogPuts'] == puts
                actual_pdf = print_dvi(output / 'current/document.dvi', directory / 'native-pdf', driver_env)
                row['nativeDVIPDF'] = pdf_catalog(actual_pdf)
                row['nativeDVIPDFEqual'] = row['nativeDVIPDF'] == row['referencePDF']
                html = (output / 'index.html').read_text()
                embedded = re.search(r'<script type="application/json" id="baren-document"[^>]*>(.*?)</script>', html, re.DOTALL)
                page_data = json.loads(embedded[1]) if embedded else None
                row['HTMLPreservesMetadata'] = (page_data is not None and page_data.get('dviEmptyCatalogPuts', []) == empty
                    and page_data.get('dviCatalogPuts', []) == puts
                    and page_data.get('documentView') == expected['referenceDocumentView'])
                direct_native = subprocess.run(base + ['--latex-engine', 'pdflatex', '--emit', 'json', '-o', str(directory / 'native-direct-pdf')],
                                               capture_output=True, text=True, timeout=90)
                (directory / 'native-direct.stdout').write_text(direct_native.stdout)
                (directory / 'native-direct.stderr').write_text(direct_native.stderr)
                direct_document = (json.loads((directory / 'native-direct-pdf/pages.json').read_bytes())
                                   if direct_native.returncode == 0 else {})
                row['directPDFProfileIgnoresSpecials'] = (direct_native.returncode == 0
                    and 'documentView' not in direct_document and 'dviEmptyCatalogPuts' not in direct_document
                    and 'dviCatalogPuts' not in direct_document)
                request = command([cli, 'project', source, '--texmf', dist, '--font-profile', 'computer-modern', '--latex-engine', 'latex'],
                                  directory, 'project')
                seed = json.loads(request.stdout)
                if wasm:
                    request_path = directory / 'project.json'
                    request_path.write_bytes(request.stdout)
                    response = command(['node', ROOT / 'Tools/run_wasm.cjs', '--full', request_path, wasm], directory, 'wasm')
                    portable = json.loads(response.stdout)
                    auxiliary = json.loads((output / 'current/auxiliary.json').read_bytes())
                    row['nativeWasmEqual'] = portable['document'] == document and portable['auxiliary'] == auxiliary
            else:
                row['explicitBoundaryMatches'] = native.returncode == 1 and expected['diagnostic'] in native.stderr
                if wasm:
                    if seed is None:
                        raise ValueError('No successful Catalog PUT seed for boundary dependencies')
                    project = json.loads(json.dumps(seed))
                    old = project['entry']
                    for key in ('files', 'byteFiles', 'origins'):
                        project.get(key, {}).pop(old, None)
                    project['entry'] = source.name
                    project['files'][source.name] = source.read_text()
                    project.setdefault('origins', {})[source.name] = source.name
                    request_path = directory / 'project.json'
                    request_path.write_text(json.dumps(project))
                    response = subprocess.run(['node', str(ROOT / 'Tools/run_wasm.cjs'), '--full', str(request_path), str(wasm)],
                                              capture_output=True, text=True, timeout=90)
                    (directory / 'wasm.stdout').write_text(response.stdout)
                    (directory / 'wasm.stderr').write_text(response.stderr)
                    row['wasmBoundaryMatches'] = response.returncode == 1 and expected['diagnostic'] in response.stdout + response.stderr
            required = (['nativeMatchesFrozen', 'physicalDVIEqual', 'emittedPUTPagesEqual', 'nativeDVIPDFEqual',
                         'HTMLPreservesMetadata', 'directPDFProfileIgnoresSpecials']
                        + (['nativeWasmEqual'] if wasm else [])) if expected['supported'] else (
                            ['explicitBoundaryMatches'] + (['wasmBoundaryMatches'] if wasm else []))
            row['allChecksPass'] = row['referenceMatchesFrozen'] and row['referenceDirectPDFMatches'] and all(row[key] for key in required)
            rows.append(row)
    return {'scope': 'Finite literal Catalog PUT through shipped boxes, physical DVI, actual DVI-derived PDF Catalog and optional Native/Wasm; no fresh WebKit print.',
            'freshWebKitPrint': False, 'referenceFormatSHA256': format_sha,
            'nativeSHA256': sha(cli), 'wasmSHA256': sha(wasm) if wasm else None,
            'referenceCases': len(rows), 'supportedCases': sum(r['supported'] for r in rows),
            'explicitBoundaries': sum(not r['supported'] for r in rows), 'cases': rows,
            'allChecksPass': all(r['allChecksPass'] for r in rows)}


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--cli', type=Path, required=True)
    parser.add_argument('--texmf-dist', type=Path, required=True)
    parser.add_argument('--driver-dist', type=Path, default=Path('/usr/share/texlive/texmf-dist'))
    parser.add_argument('--wasm', type=Path)
    parser.add_argument('--keep', type=Path)
    args = parser.parse_args()
    report = verify(args.cli.resolve(), args.texmf_dist.resolve(), args.driver_dist.resolve(),
                    args.wasm.resolve() if args.wasm else None, args.keep.resolve() if args.keep else None)
    print(json.dumps(report, indent=2))
    raise SystemExit(0 if report['allChecksPass'] else 1)
