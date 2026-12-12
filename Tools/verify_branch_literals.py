#!/usr/bin/env python3
"""Exercise skipped branches on the native CLI and the actual offline Wasm host."""
import argparse
import json
from pathlib import Path
import subprocess
from tempfile import TemporaryDirectory


def repeated(body, hundreds):
    return (r'\def\body{\iffalse ' + body + r'\fi}\def\row{' + r'\body' * 10
            + r'}\def\rows{' + r'\row' * 10 + '}' + r'\rows' * hundreds + r'\end')


def cases():
    yield 'live', {'main.tex': r'''
\def\piece{letters}
\newcommand*{\plainpiece}{letters}
\ifx\piece\plainpiece\message{EQUAL}\fi
\edef\saved{\noexpand\iffalse\piece\noexpand\split\noexpand\message{LIVE}\noexpand\fi}
\let\split\else
\def\pick#1#2#3#4#5#6#7#8#9{\iffalse skipped##marker#9\message{ARG}\fi}
\saved\pick{}{}{}{}{}{}{}{}{\else}\end
'''}, None
    yield 'outer', {'main.tex': r'\def\foo{\iffalse abcdef\later ghijkl\fi}\outer\def\later{}\foo\end'}, (
        r'main.tex:1:25: Forbidden outer control sequence while scanning: \later')
    yield 'loader', {
        'main.tex': r'\RequirePackage{mylib}\fi\end',
        'mylib.sty': r'\ProvidesPackage{mylib}\def\foo{\iffalse abcdef}\foo',
    }, ('mylib.sty:1:47: Incomplete end of conditional from mylib.sty:1 at loader boundary\n'
        '  while reading mylib.sty:2:1\n  while reading main.tex:1:23')
    # Continuous oversized strings must not be broken up into many jumps.
    yield 'oversize', {'main.tex': repeated('a' * 8000, 11)}, 'main.tex:1:5935: TeX execution limit exceeded'
    # Even a macro with an eligible run must stop on sustained work.
    yield 'limit', {'main.tex': repeated('abcd' + r'\relax ' * 2048, 23)}, 'main.tex:1:3545: TeX execution limit exceeded'


def provenance(method):
    # The same definitions are scanned in both jobs. Only the selected one
    # differs: substituting an empty argument forces an ordinary body frame.
    # An everypar hook makes text event boundaries observable as source columns.
    run = 'abcdefgh' * 8
    return (r'\documentclass{baren}' + '\n'
            + r'\def\fast#1{\iffalse ' + run + r'\fi}'
            + r'\def\slow#1{\iffalse ' + run + r'#1\fi}\let\useit' + method + '\n'
            + r'\begin{document}\everypar{\relax}' + '\n'
            + r'\useit{}' * 32 + '\n'
            + 'Here is some text on the first line and a short passage to follow.\n' * 45
            + r'\end{document}')


def check(name, files, reason, cli, wasm, root):
    directory = root / name
    source = directory / 'input'
    source.mkdir(parents=True)
    for filename, body in files.items():
        (source / filename).write_bytes(body.encode())
    project = directory / 'project.json'
    project.write_text(json.dumps({'entry': 'main.tex', 'files': files}), encoding='utf-8')
    output = directory / 'native'
    native = subprocess.run([cli, 'build', source / 'main.tex', '--emit', 'json', '-o', output],
                            capture_output=True, timeout=120)
    runner = Path(__file__).with_name('run_wasm.cjs')
    web = subprocess.run(['node', runner, '--full', project, wasm], capture_output=True, timeout=120)
    pages = output / 'current/pages.json'
    if reason is None:
        native.check_returncode()
        web.check_returncode()
        document = json.loads(pages.read_bytes())
        auxiliary = json.loads((output / 'current/auxiliary.json').read_bytes())
        actual = json.loads(web.stdout)
        if name == 'live' and document['messages'] != ['EQUAL', 'LIVE', 'ARG']:
            raise ValueError('Incorrect conditional branch or macro equality')
        if name != 'live' and not any(page['runs'] for page in document['pages']):
            raise ValueError(f'{name}: expected visible text')
        if actual['document'] != document or actual['auxiliary'] != auxiliary:
            raise ValueError(f'{name}: output or trace mismatch')
        return {'name': name, 'messages': document['messages']}, (document, auxiliary)
    diagnostic = native.stderr.decode().removeprefix('baren: ').strip()
    other = web.stderr.decode().removeprefix('baren-wasm: ').strip()
    if (native.returncode != 1 or web.returncode != 1 or web.stdout.strip() or pages.exists()
            or reason != diagnostic or diagnostic != other):
        raise ValueError(f'{name}: unexpected outcome: {diagnostic!r}, {other!r}')
    return {'name': name, 'diagnostic': diagnostic}, None


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--cli', required=True, type=Path)
    parser.add_argument('--wasm', required=True, type=Path)
    args = parser.parse_args()
    with TemporaryDirectory(prefix='baren-branch-literals-') as directory:
        options = args.cli.resolve(), args.wasm.resolve(), Path(directory)
        rows = [check(name, files, reason, *options)[0] for name, files, reason in cases()]
        outputs = []
        for method in (r'\fast', r'\slow'):
            name = 'columns-' + method[1:]
            row, output = check(name, {'main.tex': provenance(method)}, None, *options)
            rows.append(row)
            outputs.append(output)
        if outputs[0] != outputs[1]:
            raise ValueError('Indexed and ordinary output differ, including source columns')
    print(json.dumps({'nativeWasmParity': True, 'cases': rows}, indent=2))


if __name__ == '__main__':
    main()
