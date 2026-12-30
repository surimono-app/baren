#!/usr/bin/env python3
"""Compare the standalone Swift client with one original LaTeX DVI.

LaTeX is used only to measure this fixed example. It is not part of
the Swift package, the WASI client or Baren's runtime.
"""
import argparse
import hashlib
import json
import os
from pathlib import Path
import re
import subprocess
import sys
import tempfile

from verify_math_font_reference import OriginalMathDVI, require

ROOT = Path(__file__).resolve().parents[1]
SOURCE = r"""\documentclass{article}
\begin{document}
\setbox0=\hbox{$\displaystyle\left\langle\frac{x^2_i}{\alpha+1}=\sqrt[3]{\hat x}\right\rangle$}
\typeout{API-MATH: \number\wd0,\number\ht0,\number\dp0,\number\fontdimen22\textfont2}
\shipout\box0
\end{document}
"""
FACES = ('cmex10', 'cmmi10', 'cmmi7', 'cmr5', 'cmr7', 'cmr10', 'cmsy10')


def run(args, cwd=ROOT):
    result = subprocess.run(args, cwd=cwd, stdin=subprocess.DEVNULL, stdout=subprocess.PIPE,
                            env=dict(os.environ, SOURCE_DATE_EPOCH='1735689600', FORCE_SOURCE_DATE='1'),
                            timeout=60)
    if result.returncode:
        # In particular, LaTeX reports most diagnostics on stdout.
        sys.stderr.buffer.write(result.stdout)
        result.check_returncode()
    return result.stdout


def digest(data):
    return hashlib.sha256(data).hexdigest()


def reference():
    with tempfile.TemporaryDirectory() as work:
        path = Path(work)
        (path / 'main.tex').write_bytes(SOURCE.encode('ascii'))
        log = run(['latex', '-no-shell-escape', '-halt-on-error', '-interaction=nonstopmode', 'main.tex'], path)
        dvi = (path / 'main.dvi').read_bytes()
    match = re.search(rb'^API-MATH: (\d+),(\d+),(\d+),(\d+)$', log, re.M)
    require(match, 'Missing original box measurement')
    width, ascent, descent, axis = map(int, match.groups())
    # Some of these fonts are preloaded in latex.fmt. Compare the original
    # files to the bundled TFMs before using the latter to decode DVI widths.
    metrics = {}
    for face in FACES:
        name = face + '.tfm'
        original = Path(os.fsdecode(run(['kpsewhich', name]).strip()))
        metrics[face] = [name, digest(original.read_bytes())]
    reader = OriginalMathDVI(dvi, ROOT / 'Sources/BarenCore/Resources', metrics)
    page, = reader.run()
    require(len(page['runs']) == 13 and len(page['rules']) == 2, 'Unexpected original fixture')
    ink = []
    for step in page['paintOrder']:
        if step['kind'] == 'run':
            name, slot, size, x, y, advance = page['runs'][step['index']]
            ink.append(('glyph', name, slot, size, x, y - ascent, advance))
        else:
            rule = page['rules'][step['index']]
            ink.append(('rule', rule['xSP'], rule['ySP'] - ascent, rule['widthSP'], rule['heightSP']))
    return (width, ascent, descent, -axis), ink, digest(dvi)


def check_tree(parts, dimensions, ink):
    # A preorder walk. Each sibling starts where the last one ended,
    # including null delimiters with empty paint ranges.
    shape = []
    cursor = 0
    require(all(len(row) == 12 and row[0] == 'part' for row in parts), 'Invalid part record')

    def visit(depth, start, limit):
        nonlocal cursor
        require(cursor < len(parts), 'Missing part')
        row = parts[cursor]
        cursor += 1
        require(int(row[1]) == depth, 'Invalid part depth')
        role = row[2]
        x, y, width, ascent, descent, lo, hi, first, end = map(int, row[3:])
        require(lo == start <= hi <= limit, 'Invalid paint range at ' + role)
        if role == 'atom':
            require(first >= 0 and end == first + 1, 'Expected one input item per atom in this example')
        else:
            require(first == end == -1, 'Unexpected input range at ' + role)
        shape.append((depth, role, lo, hi, first))
        if depth == 0:
            require(role == 'formula' and x == y == 0 and (width, ascent, descent) == dimensions[:3]
                    and hi == len(ink), 'Root differs from the original box')
        child_start = lo
        has_children = False
        while cursor < len(parts) and int(parts[cursor][1]) > depth:
            has_children = True
            child_start = visit(depth + 1, child_start, hi)
        if has_children:
            require(child_start == hi, 'Unclaimed ink at ' + role)
        elif hi != lo:
            require(hi == lo + 1, 'Expected one mark in ' + role)
            mark = ink[lo]
            if mark[0] == 'glyph':
                require(role != 'rule' and (x, y) == mark[4:6], 'Glyph origin differs at ' + role)
            else:
                require(role == 'rule' and descent == 0 and (x, y - ascent, width, ascent) == mark[1:],
                        'Rule bounds differ')
        return hi

    visit(0, 0, len(ink))
    require(cursor == len(parts), 'More than one root')
    # DVI cannot tell which parent owns an empty range. Check the example's
    # preorder separately, including the origin and paint range of each atom.
    expected = [
        (0, 'formula', 0, 15, -1), (1, 'atom', 0, 15, 0),
        (2, 'openingDelimiter', 0, 1, -1), (2, 'content', 1, 14, -1),
        (3, 'atom', 1, 8, 0), (4, 'openingDelimiter', 1, 1, -1), (4, 'fraction', 1, 8, -1),
        (5, 'numerator', 1, 4, -1), (6, 'atom', 1, 4, 0), (7, 'nucleus', 1, 2, -1),
        (7, 'superscript', 2, 3, -1), (7, 'subscript', 3, 4, -1), (5, 'rule', 4, 5, -1),
        (5, 'denominator', 5, 8, -1), (6, 'atom', 5, 6, 0), (6, 'atom', 6, 7, 1),
        (6, 'atom', 7, 8, 2), (4, 'closingDelimiter', 8, 8, -1), (3, 'atom', 8, 9, 1),
        (3, 'atom', 9, 14, 2), (4, 'rootIndex', 9, 10, -1), (5, 'atom', 9, 10, 0),
        (4, 'radical', 10, 14, -1), (5, 'radicalSign', 10, 11, -1), (5, 'rule', 11, 12, -1),
        (5, 'radicand', 12, 14, -1), (6, 'atom', 12, 14, 0), (7, 'accent', 12, 13, -1),
        (7, 'nucleus', 13, 14, -1), (2, 'closingDelimiter', 14, 15, -1),
    ]
    require(shape == expected, 'Component order, depth, paint range or origin differs from the example')


def compare(raw, dimensions, ink):
    lines = raw.decode('utf-8').splitlines()
    require(len(lines) > len(ink) + 1, 'Missing paint or placement data')
    require(lines[0] == 'box ' + ' '.join(map(str, dimensions)), 'Formula dimensions or axis differ')
    for number, expected in enumerate(ink, 1):
        # DVI has TFM slots, not Unicode extraction labels.
        record = lines[number].split(' ', 7)
        if expected[0] == 'glyph':
            require(len(record) == 8, 'Missing glyph record')
            record.pop()
        require(record == list(map(str, expected)), 'Different mark at index ' + str(number - 1))
    parts = [line.split() for line in lines[1 + len(ink):]]
    check_tree(parts, dimensions, ink)
    return len(parts)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('client', type=Path, help='Path to the built MathClient executable')
    parser.add_argument('--wasm', type=Path, help='Also run the MathClient WASI executable with the Baren host')
    args = parser.parse_args()
    dimensions, ink, dvi = reference()
    raw = run([args.client.resolve()])
    count = compare(raw, dimensions, ink)
    if args.wasm:
        other = run(['node', 'Tools/run_math_client.cjs', args.wasm.resolve()])
        require(raw == other, 'Native and Wasm client output differ')
    print(json.dumps(dict(dimensionsSP=dimensions, marks=len(ink), boxes=count, maxDifferenceSP=0,
                          dviSHA256=dvi, clientOutputSHA256=digest(raw), wasmChecked=bool(args.wasm))))


if __name__ == '__main__':
    main()
