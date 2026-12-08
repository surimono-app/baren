#!/usr/bin/env python3
"""Compare bounded raw black with original dvips and direct PDF behavior.

Raw black is not a dvips color-stack operation. DVI geometry is checked in
integer scaled points; actual original and reconstructed PDFs independently
supply painted colors. Direct-PDF color semantics are observed separately.
"""
import argparse
import copy
import json
import os
from pathlib import Path
import re
import shutil
import subprocess
from tempfile import TemporaryDirectory

from compare_tex_document import ROOT, PhysicalDVI, sha
from dvi_import import Importer
from serve_playground import reference_runtime
from verify_document_view import print_dvi
from verify_graphics_rotation import geometry
from verify_pdf_glyph_unicode import original_run

FIXTURES = ROOT / 'Tests/Fixtures/postscript-black'
PAPER = (40258437, 52099153)


class BlackDVI(PhysicalDVI):
    """Keep dvips' logical color stack separate from raw PostScript ink."""
    def __init__(self, path, dist):
        def resolve(name, extension):
            return next(dist.glob('fonts/' + extension + '/**/' + name + '.' + extension), None)
        super().__init__(path.read_bytes(), PAPER, resolve)
        self.raw_black = False

    def begin(self):
        self.raw_black = False
        super().begin()

    def special(self, payload):
        if payload.split() == [b'ps:', b'0', b'setgray']:
            self.raw_black = True
            return
        if payload.split(maxsplit=1)[:1] == [b'color']:
            self.raw_black = False
        super().special(payload)

    def mark(self, kind, mark):
        ink = 0 if self.raw_black else self.ink
        if ink is not None:
            mark['fillRGB'] = ink
        Importer.mark(self, kind, mark)


def pdf_ink(path):
    import fitz
    result = []
    with fitz.open(path) as document:
        for page in document:
            characters = []
            for block in page.get_text('dict')['blocks']:
                if block['type'] != 0:
                    continue
                for line in block['lines']:
                    for span in line['spans']:
                        characters.extend([character, span['color']] for character in span['text']
                                          if not character.isspace())
            rules = []
            for drawing in page.get_drawings():
                color = drawing['fill'] if drawing['fill'] is not None else drawing['color']
                if color is None or len(color) != 3:
                    raise ValueError('Reference rule has no RGB color')
                rules.append(sum(round(component * 255) << shift for component, shift in zip(color, (16, 8, 0))))
            result.append({'characters': characters, 'rules': rules})
    return result


def document_ink(document):
    return [{'characters': [[character, run.get('fillRGB', 0)] for run in page['runs']
                            for character in run['text'] if not character.isspace()],
             'rules': [rule.get('fillRGB', 0) for rule in page['rules']]}
            for page in document['pages']]


def without_ink(pages):
    value = copy.deepcopy(pages)
    for page in value:
        for mark in page['runs'] + page['rules']:
            mark.pop('fillRGB', None)
    return value


def driver_environment(environment, dist, driver_dist):
    return dict(environment,
        TEXCONFIG=os.pathsep.join(str(driver_dist / p) for p in ('dvips/config', 'dvips/tetex')),
        TEXPSHEADERS=f'{driver_dist}/dvips//:{dist}/fonts/enc//:{dist}/fonts/type1//',
        T1FONTS=f'{dist}/fonts/type1//', ENCFONTS=f'{dist}/fonts/enc//', VFFONTS=f'{dist}/fonts/vf//')


def reference_observation(source, profile, runtime, driver_env, dist, directory, dvi_type=BlackDVI):
    result = original_run(source, 'dvi', runtime, directory / 'dvi')
    if result['exit']:
        raise ValueError('Original DVI input failed: ' + source.name)
    original_dvi = directory / 'dvi/main.dvi'
    shape = geometry(dvi_type(original_dvi, dist).run())
    if profile == 'latex':
        pdf = print_dvi(original_dvi, directory / 'pdf', driver_env)
    else:
        result = original_run(source, 'pdf', runtime, directory / 'pdf')
        if result['exit']:
            raise ValueError('Original direct-PDF input failed: ' + source.name)
        pdf = directory / 'pdf/main.pdf'
    return {'geometry': shape, 'ink': pdf_ink(pdf)}


def verify(cli, dist, driver_dist, wasm=None, keep=None, *, fixtures=FIXTURES, dvi_type=BlackDVI, scope=None):
    frozen = json.loads((fixtures / 'expected.json').read_bytes())
    if str(dist) != frozen['reference']['formatProfilePath']:
        raise ValueError('Mount the reference profile at ' + frozen['reference']['formatProfilePath']
                         + '; see Tests/Fixtures/postscript-black/README.md')
    if set(frozen['cases']) != {path.name for path in fixtures.glob('*.tex')}:
        raise ValueError('The fixed input set changed')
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
    with TemporaryDirectory(prefix='baren-raw-black-') as temporary, reference_runtime(dist, bundled_fonts=False) as runtime:
        work = keep or Path(temporary)
        work.mkdir(parents=True, exist_ok=True)
        driver_env = driver_environment(runtime[1], dist, driver_dist)
        if sha(Path(runtime[1]['TEXFORMATS']) / 'pdflatex.fmt') != frozen['reference']['formatSHA256']:
            raise ValueError('Original format changed')
        for name, expected in frozen['cases'].items():
            source = fixtures / name
            if sha(source) != expected['sha256']:
                raise ValueError('Fixed raw-black input changed: ' + name)
            directory = work / source.stem
            reference = reference_observation(source, expected['profile'], runtime, driver_env, dist, directory / 'reference', dvi_type)
            row = {'case': name, 'profile': expected['profile'], 'referenceMatchesFrozen': reference == expected['observation']}
            output = directory / 'native'
            options = ['--texmf', str(dist), '--latex-engine', expected['profile'], '--font-profile', 'computer-modern']
            emit = 'json,html,dvi' if expected['profile'] == 'latex' else 'json,html'
            native = subprocess.run([str(cli), 'build', str(source), *options, '--emit', emit, '-o', str(output)],
                                    capture_output=True, text=True, timeout=90)
            row['nativeExit'] = native.returncode
            if native.returncode:
                row.update(nativeDiagnostic=native.stderr[-2400:], allChecksPass=False)
                rows.append(row)
                continue
            document = json.loads((output / 'pages.json').read_bytes())
            actual_geometry = geometry(document['pages'])
            # Direct PDF and DVI differ in the raw special's ink effect. Their
            # zero-size whatsits do not change these fixed inputs' placement.
            compare = without_ink if expected['profile'] == 'pdflatex' else lambda value: value
            row['nativeGeometryEqual'] = compare(actual_geometry) == compare(reference['geometry'])
            row['nativeInkEqual'] = document_ink(document) == reference['ink']
            if expected['profile'] == 'latex':
                emitted_geometry = geometry(dvi_type(output / 'current/document.dvi', dist).run())
                row['emittedDVIGeometryEqual'] = emitted_geometry == actual_geometry
                pdf = print_dvi(output / 'current/document.dvi', directory / 'native-pdf', driver_env)
                row['emittedPDFInkEqual'] = pdf_ink(pdf) == reference['ink']
            else:
                row['dviExport'] = 'not-requested-direct-pdf-profile'
            html = (output / 'index.html').read_text()
            embedded = re.search(r'<script type="application/json" id="baren-document">(.*?)</script>', html, re.S)
            row['htmlDocumentEqual'] = bool(embedded) and json.loads(embedded.group(1)) == document
            if wasm:
                request = subprocess.run([str(cli), 'project', str(source), *options], capture_output=True, timeout=90, check=True)
                path = directory / 'project.json'
                path.write_bytes(request.stdout)
                response = subprocess.run(['node', str(ROOT / 'Tools/run_wasm.cjs'), '--full', str(path), str(wasm)],
                                          capture_output=True, timeout=90, check=True)
                portable = json.loads(response.stdout)
                auxiliary = json.loads((output / 'current/auxiliary.json').read_bytes())
                row['wasmDocumentAndAuxiliaryEqual'] = portable['document'] == document and portable['auxiliary'] == auxiliary
            row['allChecksPass'] = all(value for key, value in row.items() if key.endswith(('Equal', 'MatchesFrozen')))
            rows.append(row)
    return {'schema': 1, 'nativeSHA256': sha(cli), 'wasmSHA256': sha(wasm) if wasm else None,
            'frozenExpectationsSHA256': sha(fixtures / 'expected.json'), 'cases': rows,
            'allChecksPass': bool(rows) and all(row['allChecksPass'] for row in rows),
            'scope': scope or 'Exact raw black grammar; DVI glyph/rule ink, logical color stack, page reset and saved boxes; direct-PDF no-effect; normalized DVI/HTML; optional Native/Wasm. Active PGF drawing sections and rotation combinations remain bounded diagnostics; suspended PGF text boxes have a separate comparison. New WebKit printing is not tested.'}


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
