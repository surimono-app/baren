#!/usr/bin/env python3
"""Recheck frozen lscape output-column observations in PDF and DVI modes.

The oracle records live make-column/rotate ordering, real box dimensions,
physical glyph directions and rule geometry. An oracle match establishes the
original behavior only; it is not a Baren landscape acceptance result.
"""
import argparse
import json
from pathlib import Path
import shutil
import subprocess
from tempfile import TemporaryDirectory

from compare_tex_document import ROOT, sha
from serve_playground import reference_runtime
from verify_expl_quarks import observed
from verify_graphics_rotation import RotationDVI, geometry

FIXTURES = ROOT / 'Tests/Fixtures/landscape-output'
CASES = ('body-rule', 'empty', 'page-switch', 'multiple-pages', 'float-page', 'saved-box', 'split-reuse')
SOURCES = ('tex/latex/base/latex.ltx', 'tex/latex/base/article.cls', 'tex/latex/base/size10.clo',
           'tex/latex/graphics/lscape.sty', 'tex/latex/graphics/graphics.sty',
           'tex/latex/graphics/trig.sty', 'tex/latex/graphics-def/dvips.def',
           'tex/latex/graphics-def/pdftex.def')


def pdf_geometry(path):
    import fitz
    from pypdf import PdfReader
    reader = PdfReader(path)
    result = []
    with fitz.open(path) as document:
        if len(document) != len(reader.pages):
            raise ValueError('PDF observers disagree on the page count')
        for page, raw_page in zip(document, reader.pages):
            glyphs = []
            for block in page.get_text('rawdict')['blocks']:
                for line in block.get('lines', []):
                    for span in line['spans']:
                        for char in span['chars']:
                            glyphs.append({'text': char['c'],
                                           'origin': [round(x, 6) for x in char['origin']],
                                           'direction': [round(x, 6) for x in line['dir']]})
            rules = []
            for path in page.get_drawings():
                rules.append({'rect': [round(x, 6) for x in path['rect']],
                              'fill': list(path['fill']) if path['fill'] is not None else None,
                              'color': list(path['color']) if path['color'] is not None else None,
                              'type': path['type']})
            result.append({'mediaBox': [float(x) for x in raw_page.mediabox],
                           'rotation': int(raw_page.get('/Rotate', 0)),
                           'glyphs': glyphs, 'rules': rules})
    return result


def observe(dist, work):
    import fitz
    import pypdf
    version = subprocess.run(['pdftex', '--version'], capture_output=True, text=True,
                             check=True, timeout=10).stdout.splitlines()[0]
    result = {'schema': 1, 'reference': {'engine': version,
                                      'engineSHA256': sha(Path(shutil.which('pdftex')).resolve()),
                                      'pdfObservers': {'PyMuPDF': fitz.VersionBind, 'pypdf': pypdf.__version__},
                                      'sources': {path: sha(dist / path) for path in SOURCES}},
              'inputs': {path.name: sha(path) for path in sorted(FIXTURES.glob('*.tex'))}, 'cases': {}}
    with reference_runtime(dist, bundled_fonts=False) as runtime:
        executable, env = runtime
        env['max_print_line'] = '4096'
        def record_inputs(recorder):
            for line in recorder.read_text().splitlines():
                if not line.startswith('INPUT '):
                    continue
                path = Path(line[6:])
                if path.is_absolute() and path.is_relative_to(dist) and path.is_file():
                    result['reference']['sources'][path.relative_to(dist).as_posix()] = sha(path)
        record_inputs(Path(env['BAREN_REFERENCE_FORMAT_RECORDER']))
        for name in CASES:
            modes = {}
            for mode in ('dvi', 'pdf'):
                directory = work / name / mode
                directory.mkdir(parents=True, exist_ok=False)
                for filename in (name + '.tex', 'trace.tex'):
                    shutil.copyfile(FIXTURES / filename, directory / filename)
                run = subprocess.run([executable, '-fmt=pdflatex', '-output-format=' + mode,
                                      '-recorder', '-no-shell-escape', '-no-parse-first-line',
                                      '-halt-on-error', '-interaction=nonstopmode', name + '.tex'],
                                     cwd=directory, env=env, capture_output=True, text=True, timeout=45)
                console = run.stdout + run.stderr
                (directory / 'console.txt').write_text(console)
                record_inputs(directory / (name + '.fls'))
                value = {'exit': run.returncode, 'trace': observed([console], 'LANDSCAPE:'),
                         'errors': [line for line in console.splitlines() if line.startswith('!')]}
                if run.returncode == 0:
                    output = directory / (name + '.' + mode)
                    value['geometry'] = (geometry(RotationDVI(output, dist).run()) if mode == 'dvi'
                                         else pdf_geometry(output)) if output.exists() else []
                modes[mode] = value
            result['cases'][name] = modes
    return result


def verify(dist, keep=None):
    frozen = json.loads((FIXTURES / 'expected.json').read_bytes())
    with TemporaryDirectory(prefix='baren-landscape-') as temporary:
        current = observe(dist, keep or Path(temporary))
    rows = []
    for name in CASES:
        modes = current['cases'][name]
        rows.append({'case': name,
                     'dvi': {'exit': modes['dvi']['exit'], 'pages': len(modes['dvi'].get('geometry', [])),
                             'matchesFrozen': modes['dvi'] == frozen['cases'][name]['dvi']},
                     'pdf': {'exit': modes['pdf']['exit'], 'pages': len(modes['pdf'].get('geometry', [])),
                             'matchesFrozen': modes['pdf'] == frozen['cases'][name]['pdf']}})
    all_originals_succeeded = all(mode['exit'] == 0 for modes in current['cases'].values() for mode in modes.values())
    return {'schema': 1, 'frozenExpectationsSHA256': sha(FIXTURES / 'expected.json'),
            'referenceMatchesFrozen': current['reference'] == frozen['reference'],
            'inputsMatchFrozen': current['inputs'] == frozen['inputs'],
            'cases': rows, 'allOriginalsSucceeded': all_originals_succeeded,
            'oracleMatchesFrozen': current == frozen and all_originals_succeeded,
            'scope': 'Original-engine observations only. Direct PDF uses pdftex.def; DVI uses dvips.def. '
                     'The two geometries are recorded separately, without equating their coordinates. '
                     'No Baren, Native/Wasm, fresh WebKit PDF or application acceptance is inferred.'}


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--texmf-dist', required=True, type=Path)
    parser.add_argument('--keep', type=Path)
    args = parser.parse_args()
    report = verify(args.texmf_dist.resolve(), args.keep.resolve() if args.keep else None)
    print(json.dumps(report, indent=2))
    raise SystemExit(0 if report['oracleMatchesFrozen'] else 1)
