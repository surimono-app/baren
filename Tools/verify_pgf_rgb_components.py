#!/usr/bin/env python3
"""Compare unquantized PGF RGB ink with pinned original DVI/PDF observations."""
import argparse
import copy
import json
from pathlib import Path
import re
import shutil
import subprocess
from tempfile import TemporaryDirectory
import xml.etree.ElementTree as ET

from compare_tex_document import PhysicalDVI, ROOT, paint_steps, sha
from dvi_paths import verify_vector_export
from serve_playground import reference_runtime
from verify_document_view import command
from verify_graphics_rotation import geometry
from verify_pdf_glyph_unicode import original_run
from verify_pgf_text_box import DVIPS_ARGUMENTS, PAPER, compare_pdf, pdf_paint
from verify_postscript_black import driver_environment

FIXTURES = ROOT / 'Tests/Fixtures/pgf-rgb-components'


class LayoutDVI(PhysicalDVI):
    def __init__(self, path, dist):
        def resolve(name, extension):
            return next(dist.glob('fonts/' + extension + '/**/' + name + '.' + extension), None)
        super().__init__(path.read_bytes(), PAPER, resolve)

    def special(self, payload):
        # This pass observes TeX placement, not PostScript painting. The fixed
        # original driver executes the same complete DVI in the paint pass.
        if payload.strip() == b'ps:' or payload.strip().startswith(b'ps::'):
            return
        super().special(payload)


def layout(pages):
    result = geometry(pages)
    for page in result:
        for kind in ('runs', 'rules'):
            for item in page[kind]:
                item.pop('fillRGB')
        page['paintOrder'] = [item for item in page['paintOrder'] if item['kind'] != 'path']
    return result


def original_paint(path):
    import fitz
    result = pdf_paint(path)
    with fitz.open(path) as document:
        for page, records in zip(document, result, strict=True):
            colors = []
            for span in page.get_texttrace():
                for _ in span['chars']:
                    colors.append((span['seqno'], list(span['color'])))
            for item in page.get_drawings():
                colors.append((item['seqno'], list(item['color'])))
            colors.sort(key=lambda item: item[0])
            for record, (_, color) in zip(records, colors, strict=True):
                if len(color) != 3:
                    raise ValueError('Expected RGB original paint')
                record['rgb'] = color
    return result


def observe(source, runtime, driver_env, dist, directory):
    result = original_run(source, 'dvi', runtime, directory / 'dvi')
    if result['exit']:
        raise ValueError('Original input failed: ' + source.name)
    dvi, ps, pdf = directory / 'dvi/main.dvi', directory / 'printed.ps', directory / 'printed.pdf'
    command(['dvips', *DVIPS_ARGUMENTS, '-o', ps, dvi], directory, 'dvips', driver_env)
    command(['ps2pdf', '-dSAFER', '-dAutoRotatePages=/None', ps, pdf], directory, 'ghostscript')
    import fitz
    with fitz.open(pdf) as document:
        media = [list(page.mediabox) for page in document]
    return {'layout': layout(LayoutDVI(dvi, dist).run()), 'paint': original_paint(pdf),
            'mediaBoxesBP': media, 'dviSHA256': sha(dvi)}


def components(item, packed_key, precise_key):
    return item.get(precise_key) or [((item.get(packed_key, 0) >> shift) & 255) / 255 for shift in (16, 8, 0)]


def geometry_comparison(actual, expected):
    # Keep geometry observable even when Ghostscript's PDF paint colors differ
    # from the nominal PostScript operands. The separate exact RGB gate remains
    # mandatory for the combined physical-PDF result.
    geometry_only = copy.deepcopy(actual)
    if len(geometry_only) != len(expected):
        return False, None
    for page, reference in zip(geometry_only, expected, strict=True):
        if len(page) != len(reference):
            return False, None
        for item, frozen in zip(page, reference, strict=True):
            item['rgb'] = frozen['rgb']
    return compare_pdf(geometry_only, expected, 0.02)


def native_paint(document):
    result = []
    for page in document['pages']:
        rows = []
        order = page.get('paintOrder')
        if order is None:
            if page.get('paths'):
                raise ValueError('Vector paths require explicit paint order')
            order = paint_steps(page)
        for step in order:
            kind, index = step['kind'], step['index']
            item = page[{'run': 'runs', 'rule': 'rules', 'path': 'paths'}[kind]][index]
            row = {'kind': kind, 'rgb': components(item, 'rgb', 'rgbComponents') if kind == 'path'
                   else components(item, 'fillRGB', 'fillRGBComponents')}
            if kind == 'run':
                row.update(slot=item['texSlot'], positionSP=[item['xSP'], item['ySP']], sizeSP=item['sizeSP'])
            elif kind == 'rule':
                row['boundsSP'] = [item[key] for key in ('xSP', 'ySP', 'widthSP', 'heightSP')]
            elif kind == 'path':
                if item['style'] != 'stroke' or [s['kind'] for s in item['segments']] != ['move', 'line'] or item['clips']:
                    raise ValueError('Unexpected native path')
                row.update(pointsSP=[n for segment in item['segments'] for n in segment['pointsSP']], widthSP=item['widthSP'])
            rows.append(row)
        result.append(rows)
    return result


def svg_colors(html):
    def ink(node, key):
        value = node.attrib.get(key, 'currentColor')
        if value == 'currentColor':
            return [0, 0, 0]
        if re.fullmatch(r'#[0-9a-f]{6}', value):
            return [(int(value[1:], 16) >> shift & 255) / 255 for shift in (16, 8, 0)]
        match = re.fullmatch(r'rgb\(([^,]+)%,([^,]+)%,([^,]+)%\)', value)
        if not match:
            raise ValueError('Unexpected SVG ink: ' + value)
        return [float(channel) / 100 for channel in match.groups()]
    pages = []
    for markup in re.findall(r'<svg\b.*?</svg>', html, re.S):
        colors = []
        for node in ET.fromstring(markup):
            kind = node.tag.split('}')[-1]
            if kind == 'text':
                for glyph in node:
                    if glyph.attrib.get('data-inferred-space') == 'true':
                        continue
                    if 'data-tex-slot' not in glyph.attrib:
                        raise ValueError('Unexpected SVG glyph')
                    colors.append(('run', ink(node, 'fill')))
            elif kind == 'rect':
                colors.append(('rule', ink(node, 'fill')))
            elif kind == 'path':
                colors.append(('path', ink(node, 'stroke')))
            else:
                raise ValueError('Unexpected SVG element: ' + kind)
        pages.append(colors)
    return pages


def verify(cli, dist, driver_dist, wasm=None, keep=None):
    import fitz
    frozen = json.loads((FIXTURES / 'expected.json').read_bytes())
    reference = frozen['reference']
    if str(dist) != reference['formatProfilePath'] or fitz.VersionBind != reference['pdfObservationPyMuPDFVersion']:
        raise ValueError('Original profile or PDF observer changed')
    if not frozen['cases'] or set(frozen['cases']) != {p.name for p in FIXTURES.glob('*.tex')}:
        raise ValueError('The frozen fixture set changed')
    for key, root in [('inputs', dist), ('driverPrologs', driver_dist)]:
        for name, digest in reference[key].items():
            if sha(root / name) != digest:
                raise ValueError('Original dependency changed: ' + name)
    for name, digest in reference['executables'].items():
        path = shutil.which(name)
        if not path or sha(Path(path)) != digest:
            raise ValueError('Original executable changed: ' + name)
    if sha(ROOT / 'Notices/PGF-standard-prologs.json') != reference['pgfStandardPrologsSHA256']:
        raise ValueError('Original PGF declarations changed')
    rows = []
    with TemporaryDirectory(prefix='baren-pgf-rgb-') as temporary, reference_runtime(dist, bundled_fonts=False) as runtime:
        work = keep or Path(temporary)
        work.mkdir(parents=True, exist_ok=True)
        if sha(Path(runtime[1]['TEXFORMATS']) / 'pdflatex.fmt') != reference['formatSHA256']:
            raise ValueError('Original format changed')
        driver_env = driver_environment(runtime[1], dist, driver_dist)
        for name, expected in frozen['cases'].items():
            source, directory = FIXTURES / name, work / Path(name).stem
            if sha(source) != expected['sha256']:
                raise ValueError('Original fixture changed: ' + name)
            original = observe(source, runtime, driver_env, dist, directory / 'reference')
            row = {'case': name, 'referenceMatchesFrozen': original == expected['observation']}
            output = directory / 'native'
            options = ['--texmf', str(dist), '--latex-engine', 'latex', '--font-profile', 'computer-modern']
            native = subprocess.run([str(cli), 'build', str(source), *options, '--emit', 'json,html,dvi', '-o', str(output)],
                                    capture_output=True, text=True, timeout=90)
            row['nativeExit'] = native.returncode
            if native.returncode:
                rows.append(dict(row, nativeDiagnostic=native.stderr[-2400:], allChecksPass=False))
                continue
            document = json.loads((output / 'pages.json').read_bytes())
            count = verify_vector_export(output / 'current/document.dvi', document, dist)
            row['exportedVectorCount'] = count
            row['exportedVectorPaintEqual'] = count == sum(
                item['kind'] == 'path' for page in expected['observation']['paint'] for item in page)
            painted = native_paint(document)
            row['originalDVILayoutEqual'] = layout(document['pages']) == original['layout']
            row['originalPaintMatchesTolerance'], row['maximumPDFPositionErrorBP'] = compare_pdf(painted, original['paint'], 0.02)
            row['originalGeometryMatchesTolerance'], row['maximumPDFGeometryErrorBP'] = geometry_comparison(painted, original['paint'])
            row['originalRGBComponentsEqual'] = [[item['rgb'] for item in page] for page in painted] == [[item['rgb'] for item in page] for page in original['paint']]
            row['nominalPostScriptComponentsEqual'] = [[item['rgb'] for item in page] for page in painted] == expected['nominalPostScriptComponents']
            row['paintedElements'] = sum(len(page) for page in painted)
            row['physicalMediaMatchesExpected'] = bool(original['mediaBoxesBP']) and all(box == [0, 0, 612, 792] for box in original['mediaBoxesBP'])
            html = (output / 'index.html').read_text()
            embedded = re.search(r'<script type="application/json" id="baren-document">(.*?)</script>', html, re.S)
            row['htmlDocumentEqual'] = bool(embedded) and json.loads(embedded.group(1)) == document
            static = directory / 'static.html'
            subprocess.run(['node', str(ROOT / 'Tools/prerender.mjs'), str(output / 'index.html'), '-o', str(static)],
                           capture_output=True, timeout=90, check=True)
            svg = svg_colors(static.read_text())
            row['svgComponentsEqual'] = (len(svg) == len(painted) and all(len(a) == len(b) and
                all(kind == item['kind'] and max(abs(x-y) for x,y in zip(color,item['rgb'],strict=True)) <= 1e-15
                    for (kind,color),item in zip(a,b,strict=True)) for a,b in zip(svg,painted,strict=True)))
            if wasm:
                request = subprocess.run([str(cli), 'project', str(source), *options], capture_output=True, timeout=90, check=True)
                packet = directory / 'project.json'
                packet.write_bytes(request.stdout)
                response = subprocess.run(['node', str(ROOT / 'Tools/run_wasm.cjs'), '--full', str(packet), str(wasm)],
                                          capture_output=True, timeout=90, check=True)
                portable = json.loads(response.stdout)
                auxiliary = json.loads((output / 'current/auxiliary.json').read_bytes())
                row['wasmDocumentAndAuxiliaryEqual'] = portable['document'] == document and portable['auxiliary'] == auxiliary
            representation_keys = ['referenceMatchesFrozen', 'originalDVILayoutEqual',
                'nominalPostScriptComponentsEqual', 'physicalMediaMatchesExpected',
                'htmlDocumentEqual', 'svgComponentsEqual', 'exportedVectorPaintEqual']
            if wasm:
                representation_keys.append('wasmDocumentAndAuxiliaryEqual')
            row['representationChecksPass'] = all(row[key] is True for key in representation_keys)
            row['originalPhysicalPDFGatePass'] = row['originalPaintMatchesTolerance']
            row['allChecksPass'] = row['representationChecksPass'] and row['originalPhysicalPDFGatePass']
            rows.append(row)
    return {'schema':1, 'nativeSHA256':sha(cli), 'wasmSHA256':sha(wasm) if wasm else None,
            'frozenExpectationsSHA256':sha(FIXTURES / 'expected.json'), 'cases':rows,
            'representationChecksPass':bool(rows) and all(row.get('representationChecksPass') is True for row in rows),
            'originalPhysicalPDFGatePass':bool(rows) and all(row.get('originalPhysicalPDFGatePass') is True for row in rows),
            'allChecksPass':bool(rows) and all(row['allChecksPass'] for row in rows),
            'scope':'Finite nominal PGF RGB operands, exact original DVI layout, SVG components and optional full Native/Wasm parity. The separate original physical PDF gate requires unrounded RGB equality and 0.02bp geometry; known Ghostscript PDF color differences remain failures. Vector DVI preserves nominal inks. DeviceGray/CMYK color management is outside this scope.'}


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--cli', required=True, type=Path)
    parser.add_argument('--texmf-dist', required=True, type=Path)
    parser.add_argument('--driver-dist', required=True, type=Path)
    parser.add_argument('--wasm', type=Path)
    parser.add_argument('--keep', type=Path)
    args = parser.parse_args()
    result = verify(args.cli.resolve(), args.texmf_dist.resolve(), args.driver_dist.resolve(),
                    args.wasm.resolve() if args.wasm else None, args.keep.resolve() if args.keep else None)
    print(json.dumps(result, indent=2))
    raise SystemExit(0 if result['allChecksPass'] else 1)
