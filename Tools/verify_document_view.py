#!/usr/bin/env python3
"""Compare DOCVIEW shipout, physical DVI, PDF Catalog, and optional Native/Wasm.

The PostScript route and PDF post-processing are measured independently of a
fresh WebKit print. No arbitrary source PostScript is copied into Baren DVI.
"""
import argparse
import importlib.util
import json
import os
from pathlib import Path
import subprocess
from tempfile import TemporaryDirectory

from compare_tex_document import ROOT, check, sha
from serve_playground import reference_runtime
from verify_pdf_glyph_unicode import original_run

FIXTURES = ROOT / 'Tests/Fixtures/document-view'


def pdf_view(path):
    from pypdf import PdfReader
    from pypdf.generic import NullObject
    pdf = PdfReader(path)
    catalog = pdf.trailer['/Root']
    result = {}
    if '/PageMode' in catalog:
        result['pageMode'] = str(catalog['/PageMode'])[1:]
    action = catalog.get('/OpenAction')
    if action is not None:
        result['destination'] = {
            'page': next((i + 1 for i, page in enumerate(pdf.pages) if page.indirect_reference == action[0]), None),
            'kind': str(action[1])[1:],
            'parameters': [None if isinstance(v, NullObject) else float(v) for v in action[2:]]}
    return {'pages': len(pdf.pages), 'documentView': result or None}


def command(args, directory, name, env=None, timeout=90):
    run = subprocess.run([str(a) for a in args], cwd=directory, env=env, capture_output=True, timeout=timeout)
    (directory / (name + '.stdout')).write_bytes(run.stdout)
    (directory / (name + '.stderr')).write_bytes(run.stderr)
    if run.returncode:
        raise ValueError(name + ' failed: ' + (run.stderr + run.stdout)[-1600:].decode(errors='replace'))
    return run


def print_dvi(dvi, directory, env):
    directory.mkdir(parents=True, exist_ok=True)
    postscript, pdf = directory / 'printed.ps', directory / 'printed.pdf'
    command(['dvips', '-R2', '-Ppdf', '-u', 'cm.map', '-o', postscript, dvi], directory, 'dvips', env)
    command(['ps2pdf', '-dSAFER', '-dAutoRotatePages=/None', postscript, pdf], directory, 'ghostscript')
    return pdf


def verify(cli, dist, driver_dist, wasm=None, keep=None):
    frozen = json.loads((FIXTURES / 'expected.json').read_bytes())
    for name, digest in frozen['reference']['driverPrologs'].items():
        if sha(driver_dist / name) != digest:
            raise ValueError('Original dvips support changed: ' + name)
    for name, digest in frozen['reference']['inputs'].items():
        if sha(dist / name) != digest:
            raise ValueError('Original TeX input changed: ' + name)
    module = importlib.util.spec_from_file_location('baren_docview_bridge', ROOT / 'Sources/BarenCLI/Resources/webkit_pdf.py')
    bridge = importlib.util.module_from_spec(module)
    module.loader.exec_module(bridge)
    rows, seed = [], None
    with TemporaryDirectory(prefix='baren-document-view-') as temporary, reference_runtime(dist, bundled_fonts=False) as runtime:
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
                raise ValueError('Frozen DOCVIEW source changed: ' + name)
            directory = work / source.stem
            directory.mkdir(parents=True, exist_ok=True)
            oracle = original_run(source, 'dvi', runtime, directory / 'reference')
            if oracle['exit']:
                raise ValueError('Original DOCVIEW input failed: ' + name)
            oracle_pdf = print_dvi(directory / 'reference/main.dvi', directory / 'reference-pdf', driver_env)
            oracle_view = pdf_view(oracle_pdf)
            row = {'case': name, 'supported': expected['supported'], 'referencePDF': oracle_view,
                   'referenceMatchesFrozen': oracle_view == {'pages': expected['referencePages'],
                                                             'documentView': expected['referenceDocumentView']}}
            base = [str(cli), 'build', str(source), '--texmf', str(dist), '--font-profile', 'computer-modern', '--latex-engine', 'latex']
            native = subprocess.run(base + ['--emit', 'json,html,dvi', '-o', str(directory / 'native')],
                                    capture_output=True, text=True, timeout=90)
            (directory / 'native.stdout').write_text(native.stdout)
            (directory / 'native.stderr').write_text(native.stderr)
            if expected['supported']:
                if native.returncode:
                    raise ValueError('Native DOCVIEW input failed: ' + name + ': ' + native.stderr[-1600:])
                output = directory / 'native'
                document = json.loads((output / 'pages.json').read_bytes())
                view = document.get('documentView')
                row['nativeMatchesFrozen'] = view == expected['referenceDocumentView']
                row['physical'] = check(source, cli, dist, runtime, directory / 'physical',
                                        'computer-modern', latex_engine='latex')
                row['physicalDVIEqual'] = row['physical']['status'] == 'exact'
                actual_pdf = print_dvi(output / 'current/document.dvi', directory / 'native-pdf', driver_env)
                row['nativeDVIPDF'] = pdf_view(actual_pdf)
                row['nativeDVIPDFEqual'] = row['nativeDVIPDF'] == oracle_view
                plan = bridge.document_view_plan((output / 'index.html').read_text())
                row['dynamicHTMLPreservesView'] = plan == view
                from pypdf import PdfReader, PdfWriter
                writer = PdfWriter()
                writer.append(PdfReader(oracle_pdf))
                # Use a fresh Catalog, as the WebKit print adapter does, so an
                # inherited reference value cannot mask a missing assignment.
                for key in ('/PageMode', '/OpenAction'):
                    if key in writer._root_object:
                        del writer._root_object[key]
                if plan is not None:
                    bridge.apply_document_view(writer, plan)
                with (directory / 'bridge.pdf').open('wb') as f:
                    writer.write(f)
                row['PDFBridgeEqual'] = pdf_view(directory / 'bridge.pdf') == oracle_view
                request = command([cli, 'project', source, '--texmf', dist, '--font-profile', 'computer-modern', '--latex-engine', 'latex'],
                                  directory, 'project')
                project = json.loads(request.stdout)
                seed = project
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
                        raise ValueError('No successful DOCVIEW seed for boundary dependencies')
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
            required = (['nativeMatchesFrozen', 'physicalDVIEqual', 'nativeDVIPDFEqual', 'dynamicHTMLPreservesView', 'PDFBridgeEqual']
                        + (['nativeWasmEqual'] if wasm else [])) if expected['supported'] else (
                            ['explicitBoundaryMatches'] + (['wasmBoundaryMatches'] if wasm else []))
            row['allChecksPass'] = row['referenceMatchesFrozen'] and all(row[key] for key in required)
            rows.append(row)
    return {'scope': 'Finite DOCVIEW through shipped boxes, DVI, PDF Catalog, HTML and PDF post-processing; no fresh WebKit print.',
            'freshWebKitPrint': False, 'referenceFormatSHA256': format_sha,
            'referenceFormatMatchesObserved': format_sha == frozen['reference']['formatSHA256'],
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
