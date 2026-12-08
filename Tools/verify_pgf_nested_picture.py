#!/usr/bin/env python3
"""Compare nested PGF pictures with independent dvips PDF and exact DVI layout."""
import argparse
from decimal import Decimal, ROUND_HALF_UP
import json
import math
from pathlib import Path
import re
import shutil
import subprocess
from tempfile import TemporaryDirectory
import xml.etree.ElementTree as ET

from compare_tex_document import PhysicalDVI, ROOT, sha
from serve_playground import reference_runtime
from verify_document_view import command
from verify_graphics_rotation import geometry
from verify_pdf_glyph_unicode import original_run
from verify_pgf_text_box import (DVIPS_ARGUMENTS, PAPER, compare_pdf, page_paint,
                                 pdf_paint, svg_paint as glyph_svg_paint)
from verify_postscript_black import driver_environment

FIXTURES = ROOT / 'Tests/Fixtures/pgf-nested-picture'
PROGRAMS = {
    b'ps:', b'ps::[begin]', b'ps::[end]', b'ps:: pgfo', b'ps:: pgfc', b'ps:: pgfs', b'ps:: pgfr',
    b'ps:: 12 8 translate 1 0 0 setrgbcolor 0 0 moveto 8 0 lineto pgfstr',
    b'ps:: 3 4 translate 0 0 1 setrgbcolor 0 0 moveto 8 0 lineto pgfstr',
    b'ps:: 12 8 translate 1 0 0 setrgbcolor 2 pgfw 0 0 moveto 8 0 lineto pgfstr',
    b'ps:: 0 0 moveto 8 0 lineto pgfstr',
    b'ps:: 1 0 0 setrgbcolor 0 0 moveto 8 0 lineto pgfstr',
    b'ps:: 1 0 1 setrgbcolor 0 0 moveto 8 0 lineto pgfstr',
    b'ps:: -2 1 translate 0 1 0 setrgbcolor 0 0 moveto 8 0 lineto pgfstr',
    b'ps:: 0 2 moveto 8 2 lineto pgfstr',
}


def svg_paint(html):
    # The renderer adds selectable spaces across explicit TeX gaps. Such a
    # space has no glyph paint. Keep checking both adjacent glyph positions;
    # reject any other non-glyph text through the shared strict parser.
    def remove_space(match):
        node = ET.fromstring(match.group(0))
        if (set(node.attrib) != {'x', 'y', 'data-inferred-space'}
                or node.attrib['data-inferred-space'] != 'true'
                or node.text != ' ' or len(node)
                or not all(math.isfinite(float(node.attrib[key])) for key in ('x', 'y'))):
            raise ValueError('Unexpected inferred SVG space')
        return ''
    return glyph_svg_paint(re.sub(r'<tspan\b[^>]*\bdata-inferred-space="[^"]*"[^>]*>.*?</tspan>',
                                  remove_space, html, flags=re.S))


class LayoutDVI(PhysicalDVI):
    def __init__(self, path, dist):
        def resolve(name, extension):
            return next(dist.glob('fonts/' + extension + '/**/' + name + '.' + extension), None)
        super().__init__(path.read_bytes(), PAPER, resolve)

    def special(self, payload):
        if b' '.join(payload.split()) in PROGRAMS:
            return
        super().special(payload)


def unpainted_layout(pages, translations=None, rule_translations=()):
    result = geometry(pages)
    def sp(bp):
        return int((Decimal(str(bp)) * Decimal(7227) * 65536 / 7200)
                   .to_integral_value(rounding=ROUND_HALF_UP))
    index = 0
    for page in result:
        for run in page['runs']:
            run.pop('fillRGB')
            dx, dy = (translations or {}).get(str(run['texSlot']), (0, 0))
            run['xSP'] -= sp(dx)
            run['ySP'] += sp(dy)
        for rule in page['rules']:
            rule.pop('fillRGB')
            if rule_translations:
                dx, dy = rule_translations[index]
                rule['xSP'] -= sp(dx)
                rule['ySP'] += sp(dy)
            index += 1
        page['paintOrder'] = [step for step in page['paintOrder'] if step['kind'] != 'path']
    if rule_translations and index != len(rule_translations):
        raise ValueError('Unexpected number of translated rules')
    return result


def observe(source, runtime, driver_env, dist, directory):
    result = original_run(source, 'dvi', runtime, directory / 'dvi')
    if result['exit'] != 0:
        raise ValueError('Original nested PGF input failed: ' + source.name)
    dvi = directory / 'dvi/main.dvi'
    postscript, pdf = directory / 'printed.ps', directory / 'printed.pdf'
    command(['dvips', *DVIPS_ARGUMENTS, '-o', postscript, dvi], directory, 'dvips', driver_env)
    command(['ps2pdf', '-dSAFER', '-dAutoRotatePages=/None', postscript, pdf], directory, 'ghostscript')
    import fitz
    with fitz.open(pdf) as document:
        media = [list(page.mediabox) for page in document]
    return {'layout': unpainted_layout(LayoutDVI(dvi, dist).run()),
            'paint': pdf_paint(pdf), 'mediaBoxesBP': media}


def verify(cli, dist, driver_dist, wasm=None, keep=None):
    import fitz
    frozen = json.loads((FIXTURES / 'expected.json').read_bytes())
    reference = frozen['reference']
    if str(dist) != reference['formatProfilePath']:
        raise ValueError('Mount the reference profile at ' + reference['formatProfilePath'])
    if reference['dvipsArguments'] != DVIPS_ARGUMENTS:
        raise ValueError('The original driver arguments changed')
    if sha(ROOT / 'Notices/PGF-standard-prologs.json') != reference['pgfStandardPrologsSHA256']:
        raise ValueError('The original PGF declarations changed')
    if not frozen['cases'] or set(frozen['cases']) != {p.name for p in FIXTURES.glob('*.tex')}:
        raise ValueError('The fixed nested PGF input set changed')
    for name, digest in reference['inputs'].items():
        if sha(dist / name) != digest:
            raise ValueError('Original input changed: ' + name)
    for name, digest in reference['driverPrologs'].items():
        if sha(driver_dist / name) != digest:
            raise ValueError('Original driver input changed: ' + name)
    for name, digest in reference['executables'].items():
        path = shutil.which(name)
        if not path or sha(Path(path)) != digest:
            raise ValueError('Original executable changed: ' + name)
    rows = []
    with TemporaryDirectory(prefix='baren-pgf-nested-') as temporary, reference_runtime(dist, bundled_fonts=False) as runtime:
        work = keep or Path(temporary)
        work.mkdir(parents=True, exist_ok=True)
        driver_env = driver_environment(runtime[1], dist, driver_dist)
        if sha(Path(runtime[1]['TEXFORMATS']) / 'pdflatex.fmt') != reference['formatSHA256']:
            raise ValueError('Original format changed')
        for name, expected in frozen['cases'].items():
            source, directory = FIXTURES / name, work / Path(name).stem
            if sha(source) != expected['sha256']:
                raise ValueError('Fixed nested PGF input changed: ' + name)
            original = observe(source, runtime, driver_env, dist, directory / 'reference')
            row = {'case': name, 'referenceMatchesFrozen': original == expected['observation'],
                   'physicalMediaMatchesExpected': bool(original['mediaBoxesBP']) and
                    all(box == [0, 0] + reference['physicalMediaBP'] for box in original['mediaBoxesBP'])}
            output = directory / 'native'
            options = ['--texmf', str(dist), '--latex-engine', 'latex', '--font-profile', 'computer-modern']
            native = subprocess.run([str(cli), 'build', str(source), *options, '--emit', 'json,html', '-o', str(output)],
                                    capture_output=True, text=True, timeout=90)
            row['nativeExit'] = native.returncode
            if native.returncode:
                row.update(nativeDiagnostic=native.stderr[-2400:], allChecksPass=False)
                rows.append(row)
                continue
            document = json.loads((output / 'pages.json').read_bytes())
            row['originalDVILayoutEqual'] = unpainted_layout(document['pages'], expected['translationsBP'],
                                                            expected['ruleTranslationsBP']) == original['layout']
            painted = page_paint(document)
            row['originalPDFPaintMatchesTolerance'], row['maximumPDFErrorBP'] = compare_pdf(painted, original['paint'], reference['pdfToleranceBP'])
            html = (output / 'index.html').read_text()
            embedded = re.search(r'<script type="application/json" id="baren-document">(.*?)</script>', html, re.S)
            row['htmlDocumentEqual'] = bool(embedded) and json.loads(embedded.group(1)) == document
            static = directory / 'static.html'
            subprocess.run(['node', str(ROOT / 'Tools/prerender.mjs'), str(output / 'index.html'), '-o', str(static)],
                           capture_output=True, timeout=90, check=True)
            row['svgPaintEqual'] = svg_paint(static.read_text()) == painted
            export = subprocess.run([str(cli), 'build', str(source), *options, '--emit', 'dvi', '-o', str(directory / 'dvi-export')],
                                    capture_output=True, text=True, timeout=90)
            row['dviBoundaryMatchesExpected'] = export.returncode == 1 and 'vector' in export.stderr.lower()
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
            'frozenExpectationsSHA256': sha(FIXTURES / 'expected.json'), 'cases': rows,
            'allChecksPass': bool(rows) and all(row['allChecksPass'] for row in rows),
            'scope': 'Nested PGF pictures inside suspended translation-only text boxes; exact untransformed DVI placement, independent original PDF paint with the frozen device tolerance, exact SVG/IR paint and optional Native/Wasm document and auxiliary parity. Direct-PDF PGF and WebKit PDF are not accepted by this family.'}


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
