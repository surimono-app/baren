#!/usr/bin/env python3
"""Check generated Classic DVI navigation with a real dvips and Ghostscript.

Requires LaTeX with hyperref, dvips, ps2pdf, PyMuPDF, and pypdf. Only these
synthetic sources are passed to the drivers; this is not a general DVI reader.
"""
import argparse
import hashlib
import json
import os
from pathlib import Path
import subprocess
import tempfile

import fitz
from pypdf import PdfReader


PROFILES = {
    'plain': (1, 0, 0, []),
    'offset': (1, 25, -17, ['-O', '25bp,-17bp']),
    'enlarged': (1.35, 10, 16, ['-x', '1350', '-O', '10bp,16bp']),
    'shrunken': (.8, -14, 21, ['-x', '800', '-O', '-14bp,21bp']),
}
SOURCE = r'''
\documentclass{CLASS}
EXTRA
\pagestyle{empty}
\begin{document}
\noindent\hypertarget{target}{Target}\par
\vspace{14pt}
\noindent\hyperlink{target}{Return}\quad\href{https://example.com/}{Website}
\end{document}
'''
LETTER = r'''
\paperwidth=8.5in \paperheight=11in
\textwidth=345pt \textheight=550pt
\oddsidemargin=62pt \evensidemargin=62pt
\topmargin=16pt \headheight=12pt \headsep=25pt
'''
ENV = os.environ | {'SOURCE_DATE_EPOCH': '1735689600', 'FORCE_SOURCE_DATE': '1', 'TZ': 'UTC'}


def run(cwd, tag, *command):
    result = subprocess.run(command, cwd=cwd, env=ENV, stdout=subprocess.PIPE,
                            stderr=subprocess.STDOUT, timeout=45, check=False)
    (cwd / (tag + '.log')).write_bytes(result.stdout)
    if result.returncode:
        raise ValueError(f'{tag}: exit {result.returncode}: {result.stdout[-1200:].decode(errors="replace")}')


def near(actual, expected, tolerance, context):
    if abs(actual - expected) > tolerance:
        raise ValueError(f'{context}: got {actual:.5f}, expected {expected:.5f} +/- {tolerance:.5f}')


def observe(pdf):
    reader = PdfReader(pdf)
    target = reader.named_destinations['target']
    page = reader.pages[0]
    annotations = [ref.get_object() for ref in page['/Annots']]
    if len(reader.pages) != 1 or len(annotations) != 2 or target.typ != '/XYZ':
        raise ValueError('Expected a single page, one XYZ target and two links')
    if any(annotation['/Subtype'] != '/Link' for annotation in annotations):
        raise ValueError('Non-link annotation found')
    first, second = annotations
    if (str(first.get('/Dest', first.get('/A', {}).get('/D'))).lstrip('/') != 'target'
            or second['/A']['/URI'] != 'https://example.com/'):
        raise ValueError('Link targets changed')
    rectangles = [list(map(float, a['/Rect'])) for a in annotations]
    with fitz.open(pdf) as rendering:
        page = rendering[0]
        glyphs = [c for span in page.get_texttrace() for c in span['chars']]
        if not glyphs or glyphs[0][0] != ord('T') or not any(c[0] == ord('R') for c in glyphs):
            raise ValueError('Expected measured text anchors')
        height = page.rect.height
        target_glyph = [glyphs[0][2][0], height - glyphs[0][2][1]]
        link_glyph = next([c[2][0], height - c[2][1]] for c in glyphs if c[0] == ord('R'))
        raster = hashlib.sha256(page.get_pixmap(alpha=False).samples).hexdigest()
    return dict(point=[float(target.left), float(target.top)], rectangles=rectangles,
                targetGlyph=target_glyph, linkGlyph=link_glyph, raster=raster)


def finite_affine(rows, label, reference=False):
    ordinary = rows['plain']
    target = ordinary['point']
    glyph = ordinary['targetGlyph']
    rectangle = ordinary['rectangles'][0]
    if reference:
        # hdvips uses its own border and origin formula. Check measured
        # motion, not equality between unlike original and synthetic marks.
        for axis in (0, 1):
            near(target[axis], glyph[axis], 0.35, f'{label} stock axis {axis}')
        for name, (scale, dx, dy, _) in PROFILES.items():
            row = rows[name]
            for axis, shift in [(0, dx), (1, -dy)]:
                near(row['point'][axis] - row['targetGlyph'][axis],
                     scale * (target[axis] - glyph[axis]), 0.15, f'{label} reference {name} axis {axis}')
                if scale == 1:
                    near(row['point'][axis] - target[axis], shift, 0.15, f'{label} reference offset axis {axis}')
        return
    for axis in (0, 1):
        near(target[axis], glyph[axis], 0.08, f'{label} default axis {axis}')
    for name, (scale, dx, dy, _) in PROFILES.items():
        row = rows[name]
        for axis, shift in [(0, dx), (1, -dy)]:
            near(row['point'][axis] - row['targetGlyph'][axis],
                 scale * (target[axis] - glyph[axis]), 0.09, f'{label} {name} XYZ axis {axis}')
            if scale == 1:
                near(row['point'][axis] - target[axis], shift, .001, f'{label} {name} offset axis {axis}')
        for index in (0, 1):
            bound = row['rectangles'][index]
            base = ordinary['rectangles'][index]
            for a, b in [(0, 2), (1, 3)]:
                near(bound[b] - bound[a], scale * (base[b] - base[a]), .005, f'{label} {name} rectangle extent')
            # Both annotations share the same page transform; their
            # separations must scale without changing relative placement.
            for i in range(4):
                near(bound[i] - row['rectangles'][0][i],
                     scale * (base[i] - rectangle[i]), .005, f'{label} {name} rectangle placement')
        if scale == 1:
            for bound, base in zip(row['rectangles'], ordinary['rectangles']):
                for i, (x, y) in enumerate(zip(bound, base)):
                    near(x - y, dx if i % 2 == 0 else -dy, .001, f'{label} {name} rectangle offset')
        # The first link starts at the first Return glyph. Compare lower-left
        # offsets to the physical glyph under the observed driver transform.
        for axis in (0, 1):
            near(row['rectangles'][0][axis] - row['linkGlyph'][axis],
                 scale * (rectangle[axis] - ordinary['linkGlyph'][axis]),
                 .09, f'{label} {name} linked glyph axis {axis}')


def figures(work, base, transformed, ref):
    results = {}
    for tag, origin in [('compact', ''), ('letter', LETTER)]:
        kinds = [('candidate', transformed), ('original', None)]
        if base:
            kinds += [('before', base)]
        for kind, cli in kinds:
            job = work / (tag + '-' + kind)
            job.mkdir()
            if cli is None:
                tex = SOURCE.replace('CLASS', 'article').replace('EXTRA', r'\usepackage[dvips]{hyperref}' + origin)
                (job / 'main.tex').write_text(tex, encoding='ascii')
                for i in (1, 2):
                    run(job, f'latex-{i}', *ref, '-no-shell-escape', '-interaction=nonstopmode',
                        '-halt-on-error', 'main.tex')
                dvi = 'main.dvi'
            else:
                tex = SOURCE.replace('CLASS', 'baren').replace('EXTRA', origin)
                (job / 'main.tex').write_text(tex, encoding='ascii')
                run(job, 'build', cli, 'build', 'main.tex', '--latex-engine', 'latex', '--font-profile',
                    'computer-modern', '--emit', 'json,dvi', '-o', 'build')
                dvi = 'build/current/document.dvi'
            values = {}
            for name, (_, _, _, args) in PROFILES.items():
                run(job, f'{name}-dvips', 'dvips', '-R2', '-Ppdf', '-D', '720', '-u', '+cm.map',
                    *args, '-o', f'{name}.ps', dvi)
                run(job, f'{name}-gs', 'ps2pdf', '-dSAFER', '-dAutoRotatePages=/None',
                    f'{name}.ps', f'{name}.pdf')
                values[name] = observe(job / f'{name}.pdf')
            if kind != 'before':
                finite_affine(values, tag + '-' + kind, reference=cli is None)
            results[tag + '-' + kind] = values
        if base:
            old, new = results[tag + '-before'], results[tag + '-candidate']
            for name in PROFILES:
                if old[name]['raster'] != new[name]['raster']:
                    raise ValueError(f'{tag} {name}: painted page changed')
            before, after = old['plain'], new['plain']
            if tag == 'letter' and any(before[key] != after[key] for key in ('point', 'rectangles')):
                raise ValueError('Default letter XYZ or link rectangle moved')
            for axis in (0, 1):
                # Absolute media rounding differs on the compact sheet;
                # navigation still must not move further from its own ink,
                # except for final pdfmark coordinate rounding.
                near(after['point'][axis], before['point'][axis], .05, f'{tag} default delta axis {axis}')
                old_error = abs(before['point'][axis] - before['targetGlyph'][axis])
                new_error = abs(after['point'][axis] - after['targetGlyph'][axis])
                if new_error > old_error + .002:
                    raise ValueError(f'{tag} moved away from the default glyph on axis {axis}')
            for fn in ('pages.json', 'current/auxiliary.json'):
                root, other = (work / (tag + '-' + k) / 'build' for k in ('candidate', 'before'))
                if json.loads((root / fn).read_bytes()) != json.loads((other / fn).read_bytes()):
                    raise ValueError(f'{tag} {fn} changed under the DVI writer fix')
    return results


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--cli', required=True, type=lambda value: Path(value).absolute())
    parser.add_argument('--baseline', type=lambda value: Path(value).absolute())
    parser.add_argument('--latex-command', nargs='+', default=['latex'],
                        help='The original LaTeX DVI command, optionally a pinned pdftex format')
    parser.add_argument('--out', required=True, type=Path)
    options = parser.parse_args()
    with tempfile.TemporaryDirectory(prefix='baren-dvips-navigation-') as temp:
        report = figures(Path(temp), options.baseline, options.cli, options.latex_command)
    with options.out.open('x', encoding='utf-8') as f:
        json.dump(report, f, indent=2, sort_keys=True)
        f.write('\n')
    print(f'Passed {len(report) * len(PROFILES)} physical prints')


if __name__ == '__main__':
    main()
