#!/usr/bin/env python3
"""Compare finite PGF text boxes with original dvips painting and DVI layout.

The independent PDF observation measures glyph origins, rule edges, path
vertices, ink and paint order. It allows the documented dvips device rounding.
Original DVI layout is compared separately in exact scaled points after the
fixture's known translation is removed from Baren's resolved text and rules.
"""
import argparse
from decimal import Decimal, ROUND_HALF_UP
import json
from pathlib import Path
import re
import shutil
import subprocess
from tempfile import TemporaryDirectory
import xml.etree.ElementTree as ET

from compare_tex_document import PhysicalDVI, ROOT, sha
from dvi_paths import verify_vector_export
from serve_playground import reference_runtime
from verify_document_view import command
from verify_graphics_rotation import geometry
from verify_pdf_glyph_unicode import original_run
from verify_postscript_black import driver_environment

FIXTURES = ROOT / 'Tests/Fixtures/pgf-text-box'
SP_PER_BP = 65536 * 72.27 / 72
PAPER = (40258437, 52099153)
TRACE = 'PGF-TEXT-POS:'
DVIPS_ARGUMENTS = ['-R2', '-Ppdf', '-u', 'cm.map', '-t', 'letter']
PGF_PROGRAMS = {
    b'ps:', b'ps::[begin]', b'ps::[end]', b'ps:: pgfo', b'ps:: pgfc', b'ps:: pgfs', b'ps:: pgfr',
    b'ps: 0 setgray', b'ps:: 1 0 0 setrgbcolor 0 0 moveto 8 0 lineto pgfstr',
    b'ps: 0 0 1 setrgbcolor',
    b'ps:: [1 0 0 1 12 8] concat 1 0 0 setrgbcolor 0 0 moveto 8 0 lineto pgfstr',
    b'ps:: 0 2 moveto 8 2 lineto pgfstr',
}


class LayoutDVI(PhysicalDVI):
    """Read TeX placement only; the real PostScript driver supplies painting."""
    def __init__(self, path, dist):
        def resolve(name, extension):
            return next(dist.glob('fonts/' + extension + '/**/' + name + '.' + extension), None)
        super().__init__(path.read_bytes(), PAPER, resolve)

    def special(self, payload):
        if payload.strip() in PGF_PROGRAMS:
            return
        super().special(payload)


def tex_layout(pages, label_slots=(), translation=(0, 0)):
    result = geometry(pages)
    dx, dy = [int((Decimal(str(n)) * Decimal(7227) * 65536 / 7200)
                  .to_integral_value(rounding=ROUND_HALF_UP)) for n in translation]
    for page in result:
        for run in page['runs']:
            run.pop('fillRGB')
            if run['texSlot'] in label_slots:
                run['xSP'] -= dx
                run['ySP'] += dy
        for rule in page['rules']:
            rule.pop('fillRGB')
            rule['xSP'] -= dx
            rule['ySP'] += dy
        page['paintOrder'] = [step for step in page['paintOrder'] if step['kind'] != 'path']
    return result


def rgb(channels):
    if len(channels) != 3:
        raise ValueError('Reference paint is not RGB')
    return sum(round(n * 255) << shift for n, shift in zip(channels, (16, 8, 0)))


def pdf_paint(path):
    import fitz
    pages = []
    with fitz.open(path) as document:
        for page in document:
            painted = []
            for span in page.get_texttrace():
                if span['dir'] != (1.0, 0.0) or span['opacity'] != 1:
                    raise ValueError('Unexpected original text transform or opacity')
                for char in span['chars']:
                    painted.append((span['seqno'], {'kind': 'run', 'slot': char[0],
                        'positionBP': list(char[2]), 'sizeBP': span['size'], 'rgb': rgb(span['color'])}))
            for drawing in page.get_drawings():
                if drawing['type'] != 's' or len(drawing['items']) != 1 or drawing['items'][0][0] != 'l':
                    raise ValueError('Unexpected original line drawing')
                _, first, last = drawing['items'][0]
                if first.x == last.x:
                    # Pinned dvips prints these solid TeX rules as vertical
                    # butt-cap strokes. Measure their visible rectangle.
                    item = {'kind': 'rule', 'boundsBP': [first.x - drawing['width'] / 2,
                        min(first.y, last.y), drawing['width'], abs(last.y - first.y)], 'rgb': rgb(drawing['color'])}
                elif first.y == last.y:
                    item = {'kind': 'path', 'pointsBP': [first.x, first.y, last.x, last.y],
                        'widthBP': drawing['width'], 'rgb': rgb(drawing['color'])}
                else:
                    raise ValueError('Unexpected original path direction')
                painted.append((drawing['seqno'], item))
            pages.append([item for _, item in sorted(painted, key=lambda row: row[0])])
    return pages


def page_paint(document):
    pages = []
    for page in document['pages']:
        records = []
        for step in page['paintOrder']:
            kind, index = step['kind'], step['index']
            if kind == 'run':
                run = page['runs'][index]
                records.append({'kind': kind, 'slot': run['texSlot'],
                    'positionSP': [run['xSP'], run['ySP']], 'sizeSP': run['sizeSP'], 'rgb': run.get('fillRGB', 0)})
            elif kind == 'rule':
                rule = page['rules'][index]
                records.append({'kind': kind, 'boundsSP': [rule[key] for key in ('xSP', 'ySP', 'widthSP', 'heightSP')],
                    'rgb': rule.get('fillRGB', 0)})
            elif kind == 'path':
                path = page['paths'][index]
                if path['style'] != 'stroke' or [part['kind'] for part in path['segments']] != ['move', 'line'] or path['clips']:
                    raise ValueError('Unexpected native vector shape')
                records.append({'kind': kind, 'pointsSP': [p for part in path['segments'] for p in part['pointsSP']],
                    'widthSP': path['widthSP'], 'rgb': path.get('rgb', 0)})
            else:
                raise ValueError('Unresolved paint step: ' + kind)
        pages.append(records)
    return pages


def svg_paint(html):
    pages = []
    def dimension(text):
        return round(float(text) * 65536)
    def ink(node, field='fill'):
        color = node.attrib.get(field, 'currentColor')
        return 0 if color == 'currentColor' else int(color.removeprefix('#'), 16)
    for markup in re.findall(r'<svg\b.*?</svg>', html, re.S):
        records = []
        for node in ET.fromstring(markup):
            tag = node.tag.split('}')[-1]
            if tag == 'text':
                for glyph in node:
                    if 'data-tex-slot' not in glyph.attrib:
                        raise ValueError('Unexpected non-glyph SVG text')
                    records.append({'kind': 'run', 'slot': int(glyph.attrib['data-tex-slot']),
                        'positionSP': [dimension(glyph.attrib[key]) for key in ('x', 'y')],
                        'sizeSP': dimension(node.attrib['font-size']), 'rgb': ink(node)})
            elif tag == 'rect':
                records.append({'kind': 'rule', 'boundsSP': [dimension(node.attrib[key]) for key in ('x', 'y', 'width', 'height')],
                    'rgb': ink(node)})
            elif tag == 'path':
                if not re.fullmatch(r'M[-.0-9]+ [-.0-9]+ L[-.0-9]+ [-.0-9]+', node.attrib['d']):
                    raise ValueError('Unexpected SVG path')
                records.append({'kind': 'path', 'pointsSP': [dimension(n) for n in re.findall(r'[-.0-9]+', node.attrib['d'])],
                    'widthSP': dimension(node.attrib['stroke-width']), 'rgb': ink(node, 'stroke')})
            else:
                raise ValueError('Unexpected SVG element: ' + tag)
        pages.append(records)
    return pages


def compare_pdf(actual, expected, tolerance, *, scale=1.0, offset=(0.0, 0.0)):
    errors = []
    if len(actual) != len(expected):
        return False, None
    for page, reference in zip(actual, expected):
        if len(page) != len(reference):
            return False, None
        for item, frozen in zip(page, reference):
            if item['kind'] != frozen['kind'] or item['rgb'] != frozen['rgb'] or item.get('slot') != frozen.get('slot'):
                return False, None
            for key, value in item.items():
                if not key.endswith('SP'):
                    continue
                reference_value = frozen[key[:-2] + 'BP']
                pairs = zip(value, reference_value, strict=True) if isinstance(value, list) else [(value, reference_value)]
                for index, (a, b) in enumerate(pairs):
                    target = a / SP_PER_BP * scale
                    if key in ('pointsSP', 'positionSP') or (key == 'boundsSP' and index < 2):
                        # dvips magnifies coordinates around the DVI origin and
                        # applies a physical driver offset after magnification.
                        target += 72 * (1 - scale) + offset[index % 2]
                    errors.append(abs(target - b))
    maximum = max(errors, default=0)
    return maximum <= tolerance, maximum


def print_dvi(dvi, directory, driver_env, options=()):
    printed = directory / 'pdf'
    printed.mkdir(parents=True, exist_ok=True)
    postscript, pdf = printed / 'printed.ps', printed / 'printed.pdf'
    # article's default media is US letter. Pin the physical driver media too;
    # an A4 default would introduce a separate page-origin rounding offset.
    command(['dvips', *DVIPS_ARGUMENTS, *options, '-o', postscript, dvi],
            printed, 'dvips', driver_env)
    command(['ps2pdf', '-dSAFER', '-dAutoRotatePages=/None', postscript, pdf], printed, 'ghostscript')
    import fitz
    with fitz.open(pdf) as document:
        media = [list(page.mediabox) for page in document]
    return pdf_paint(pdf), media


def check_export(directory, document, dist, driver_env, original, tolerance):
    dvi = directory / 'native/current/document.dvi'
    count = verify_vector_export(dvi, document, dist)
    paint, boxes = print_dvi(dvi, directory / 'export', driver_env)
    passed, error = compare_pdf(page_paint(document), paint, tolerance)
    expected_count = sum(item['kind'] == 'path' for page in original['paint'] for item in page)
    checks = {'exportedVectorCount': count,
              'exportedDVIMatchesExpected': count == expected_count,
              'exportedMediaEqual': boxes == original['mediaBoxesBP'],
              'exportedPDFPaintMatchesTolerance': passed, 'maximumExportedPDFErrorBP': error}
    if directory.name == 'translated':
        # Exercise a shifted driver origin and a non-unit conversion together.
        moved, media = print_dvi(dvi, directory / 'shifted', driver_env,
                                 ('-O', '0.25in,0.125in', '-x', '1370'))
        ok, delta = compare_pdf(page_paint(document), moved, tolerance, scale=1.37, offset=(18, 9))
        checks.update(shiftedMediaEqual=media == boxes, shiftedPDFPaintMatchesTolerance=ok,
                      maximumShiftedPDFErrorBP=delta)
    return checks


def reference_observation(source, runtime, driver_env, dist, directory):
    result = original_run(source, 'dvi', runtime, directory / 'dvi')
    if result['exit']:
        raise ValueError('Original PGF input failed: ' + source.name)
    dvi = directory / 'dvi/main.dvi'
    paint, media = print_dvi(dvi, directory, driver_env)
    log = (directory / 'dvi/main.log').read_text(errors='replace')
    return {'layout': tex_layout(LayoutDVI(dvi, dist).run()), 'paint': paint,
            'mediaBoxesBP': media,
            'positions': [line for line in log.splitlines() if line.startswith(TRACE)]}


def verify(cli, dist, driver_dist, wasm=None, keep=None):
    import fitz
    frozen = json.loads((FIXTURES / 'expected.json').read_bytes())
    if str(dist) != frozen['reference']['formatProfilePath']:
        raise ValueError('Mount the reference profile at ' + frozen['reference']['formatProfilePath']
                         + '; see Tests/Fixtures/pgf-text-box/README.md')
    if sha(ROOT / 'Notices/PGF-standard-prologs.json') != frozen['reference']['pgfStandardPrologsSHA256']:
        raise ValueError('Original PGF standard declarations changed')
    if frozen['reference']['dvipsArguments'] != DVIPS_ARGUMENTS:
        raise ValueError('Original dvips arguments changed')
    if set(frozen['cases']) != {path.name for path in FIXTURES.glob('*.tex')}:
        raise ValueError('The fixed PGF input set changed')
    for name, digest in frozen['reference']['inputs'].items():
        if sha(dist / name) != digest:
            raise ValueError('Original input changed: ' + name)
    for name, digest in frozen['reference']['driverPrologs'].items():
        if sha(driver_dist / name) != digest:
            raise ValueError('Original driver input changed: ' + name)
    for name, digest in frozen['reference']['executables'].items():
        path = shutil.which(name)
        if not path or sha(Path(path)) != digest:
            raise ValueError('Original executable changed: ' + name)
    rows = []
    with TemporaryDirectory(prefix='baren-pgf-text-') as temporary, reference_runtime(dist, bundled_fonts=False) as runtime:
        work = keep or Path(temporary)
        work.mkdir(parents=True, exist_ok=True)
        driver_env = driver_environment(runtime[1], dist, driver_dist)
        if sha(Path(runtime[1]['TEXFORMATS']) / 'pdflatex.fmt') != frozen['reference']['formatSHA256']:
            raise ValueError('Original format changed')
        for name, expected in frozen['cases'].items():
            source = FIXTURES / name
            if sha(source) != expected['sha256']:
                raise ValueError('Fixed PGF text input changed: ' + name)
            directory = work / source.stem
            reference = reference_observation(source, runtime, driver_env, dist, directory / 'reference')
            row = {'case': name, 'referenceMatchesFrozen': reference == expected['observation'],
                   'referenceMediaBoxesBP': reference['mediaBoxesBP'],
                   'physicalMediaMatchesExpected': all(box == [0, 0] + frozen['reference']['physicalMediaBP']
                                                       for box in reference['mediaBoxesBP'])}
            output = directory / 'native'
            options = ['--texmf', str(dist), '--latex-engine', 'latex', '--font-profile', 'computer-modern']
            native = subprocess.run([str(cli), 'build', str(source), *options, '--emit', 'json,html,dvi', '-o', str(output)],
                                    capture_output=True, text=True, timeout=90)
            row['nativeExit'] = native.returncode
            if native.returncode:
                row.update(nativeDiagnostic=native.stderr[-2400:], allChecksPass=False)
                rows.append(row)
                continue
            document = json.loads((output / 'pages.json').read_bytes())
            row['originalDVILayoutEqual'] = tex_layout(document['pages'], expected['labelSlots'], expected['translationBP']) == reference['layout']
            row['savedPositionsEqual'] = [line for line in document['messages'] if line.startswith(TRACE)] == reference['positions']
            painted = page_paint(document)
            row['originalPDFPaintMatchesTolerance'], row['maximumPDFErrorBP'] = compare_pdf(painted, reference['paint'], frozen['reference']['pdfToleranceBP'])
            html = (output / 'index.html').read_text()
            embedded = re.search(r'<script type="application/json" id="baren-document">(.*?)</script>', html, re.S)
            row['htmlDocumentEqual'] = bool(embedded) and json.loads(embedded.group(1)) == document
            static = directory / 'static.html'
            subprocess.run(['node', str(ROOT / 'Tools/prerender.mjs'), str(output / 'index.html'), '-o', str(static)],
                           capture_output=True, timeout=90, check=True)
            row['svgPaintEqual'] = svg_paint(static.read_text()) == painted
            row.update(check_export(directory, document, dist, driver_env,
                                    reference, frozen['reference']['pdfToleranceBP']))
            if wasm:
                request = subprocess.run([str(cli), 'project', str(source), *options], capture_output=True, timeout=90, check=True)
                path = directory / 'project.json'
                path.write_bytes(request.stdout)
                response = subprocess.run(['node', str(ROOT / 'Tools/run_wasm.cjs'), '--full', str(path), str(wasm)],
                                          capture_output=True, timeout=90, check=True)
                portable = json.loads(response.stdout)
                auxiliary = json.loads((output / 'current/auxiliary.json').read_bytes())
                row['wasmDocumentAndAuxiliaryEqual'] = portable['document'] == document and portable['auxiliary'] == auxiliary
            row['allChecksPass'] = all(value for key, value in row.items() if key.endswith(('Equal', 'MatchesFrozen', 'MatchesExpected', 'MatchesTolerance')))
            rows.append(row)
    return {'schema': 1, 'nativeSHA256': sha(cli), 'wasmSHA256': sha(wasm) if wasm else None,
            'pdfObservationPyMuPDFVersion': fitz.VersionBind,
            'dvipsArguments': DVIPS_ARGUMENTS,
            'frozenExpectationsSHA256': sha(FIXTURES / 'expected.json'), 'cases': rows,
            'allChecksPass': bool(rows) and all(row['allChecksPass'] for row in rows),
            'scope': 'Translation-only PGF text-box save/restore, original integer DVI layout, original dvips PDF paint with explicit device tolerance, exact SVG/IR paint, saved-position chronology and optional Native/Wasm parity. Re-exported DVI geometry and nominal ink are exact, with a separate dvips PDF measurement. Direct-PDF PGF rendering and WebKit PDF are not accepted here.'}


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
