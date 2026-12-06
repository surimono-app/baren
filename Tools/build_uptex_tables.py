#!/usr/bin/env python3
"""Reconstruct the character tables of e-upTeX u1.30 from its public numeric primitives."""
import argparse
from bisect import bisect_right
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path
import re
import struct
import subprocess
from tempfile import TemporaryDirectory

SIZE = 0x1000000
PREAMBLE = r"""\catcode`\{=1 \catcode`\}=2 \catcode`\#=6
\def\loop#1\repeat{\def\body{#1}\iterate}
\def\iterate{\body\let\next\iterate\else\let\next\relax\fi\next}
"""
ROOT = Path(__file__).resolve().parents[1] / 'Sources/BarenCore/JapaneseTables'


def run(engine, source):
    with TemporaryDirectory(prefix='baren-uptex-table-') as directory:
        Path(directory, 'main.tex').write_text(PREAMBLE + source + '\n\\end\n')
        result = subprocess.run([engine, '-ini', '-kanji=utf8', '-no-shell-escape', '-halt-on-error',
                                 '-interaction=nonstopmode', 'main.tex'], cwd=directory, capture_output=True,
                                timeout=180, check=True)
        if b'-u1.30-' not in result.stdout.splitlines()[0]:
            raise ValueError('Regenerate these tables with the pinned e-upTeX u1.30')
        return [(int(x), int(y)) for x, y in re.findall(rb'^B (\d+)/(-?\d+)$', result.stdout, re.M)]


def category_ranges(engine, digit):
    assign = ''
    if digit >= 0:
        assign = r"""\count0=0 \count1=0 \count2=15
\loop\kcatcode\count0=\count2\relax \advance\count0 by1 \advance\count1 by1
\ifnum\count1=DIVISOR \count1=0 \advance\count2 by1 \ifnum\count2=20 \count2=15 \fi\fi
\ifnum\count0<16777216 \repeat
""".replace('DIVISOR', str(5 ** digit))
    query = r"""\count0=0 \count3=-1
\loop\count4=\kcatcode\count0 \ifnum\count4=\count3 \else \immediate\write16{B \the\count0/\the\count4}\count3=\count4 \fi
\advance\count0 by1 \ifnum\count0<16777216 \repeat
"""
    return run(engine, assign + query)


def conversions(engine, name, start, end):
    text = r"""\count0=START \loop\count1=\COMMAND\count0\relax
\ifnum\count1>-1 \immediate\write16{B \the\count0/\the\count1}\fi
\advance\count0 by1 \ifnum\count0<END \repeat"""
    return dict(run(engine, text.replace('START', str(start)).replace('END', str(end)).replace('COMMAND', name)))


def tables(engine):
    # Assign numeric addresses in ascending order. Every alias of a register
    # will report the value written at the last address of its alias group.
    # Eleven base-five digits suffice to recover that address without assuming
    # that a group is contiguous or coincides with a Unicode block.
    with ThreadPoolExecutor(3) as pool:
        traces = list(pool.map(lambda level: category_ranges(engine, level), range(-1, 11)))
    starts = [[x for x, _ in t] for t in traces]
    breaks = sorted({x for row in starts for x in row})
    if any(not row or row[0] != 0 for row in starts):
        raise ValueError('Incomplete category trace')
    groups, rows = {}, []
    for n in breaks:
        values = [trace[bisect_right(bounds, n) - 1][1] for trace, bounds in zip(traces, starts)]
        group = sum((value - 15) * 5**i for i, value in enumerate(values[1:]))
        if not 0 <= group < SIZE or groups.setdefault(group, values[0]) != values[0]:
            raise ValueError('Invalid alias group')
        if not rows or rows[-1][1:] != (group, values[0]):
            rows.append((n, group, values[0]))
    numbers = {value: i for i, value in enumerate(sorted(groups))}
    forward = conversions(engine, 'jis', 0x2121, 0x7f00)
    reverse = conversions(engine, 'tojis', 0, 0x110000)
    inverse = {code: jis for jis, code in forward.items()}
    if any(reverse.get(code) != jis for code, jis in inverse.items()):
        raise ValueError('Inconsistent encoding round trip')
    return {
        'blocks.dat': b''.join(struct.pack('>IHB', n, numbers[g], c) for n, g, c in rows),
        'jis.dat': b''.join(struct.pack('>H', forward.get(256*r+c, 65535)) for r in range(33,127) for c in range(33,127)),
        'aliases.dat': b''.join(struct.pack('>HH', code, key) for code, key in sorted(reverse.items()) if code not in inverse),
    }


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--uptex', default='uptex')
    parser.add_argument('--output', type=Path, default=ROOT)
    parser.add_argument('--check', action='store_true', help='compare with existing resources without overwriting')
    args = parser.parse_args()
    for name, data in tables(args.uptex).items():
        target = args.output / name
        if args.check:
            if target.read_bytes() != data:
                raise SystemExit('Difference in ' + name)
        else:
            target.parent.mkdir(parents=True, exist_ok=True)
            target.write_bytes(data)
        print(name, len(data))


if __name__ == '__main__':
    main()
