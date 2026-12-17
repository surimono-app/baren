#!/usr/bin/env python3
"""Exercise the CLI choice between pdflatex's default profile and direct PNG input."""
import argparse
import base64
import json
from pathlib import Path
from subprocess import DEVNULL
from tempfile import TemporaryDirectory

from verify_graphics_drivers import check, check_portable, execute


# Two RGB pixels, red then blue. No external image or network access required.
TILE = base64.b64decode('iVBORw0KGgoAAAANSUhEUgAAAAIAAAABCAIAAAB7QOjdAAAADUlEQVR4nGP4zwAE/wEHAAH/4iOeWQAAAABJRU5ErkJggg==')
SOURCE = r'''\documentclass{article}
\usepackage{graphicx}
\begin{document}
\includegraphics[width=24bp]{tile.png}
\end{document}
'''


def verify(cli, dist, wasm):
    help_text = execute([cli, '--help'])
    check(help_text.returncode == 0 and b'--latex-engine pdflatex' in help_text.stdout
          and b'--engine-profile pdftex' in help_text.stdout and b'defaults to standard' in help_text.stdout,
          'CLI help does not explain the default and direct graphics profiles')
    usage = execute([cli, 'diagnose'], stdin=DEVNULL)
    check(usage.returncode == 1 and b'[--latex-engine NAME] [--engine-profile standard|pdftex|dvi|ptex|uptex]' in usage.stderr,
          'Missing profiles in diagnose usage')
    with TemporaryDirectory() as tmp:
        root = Path(tmp)
        source = root / 'main.tex'
        source.write_text(SOURCE, encoding='ascii')
        (root / 'tile.png').write_bytes(TILE)
        bad_source = root / 'not-an-image.tex'
        bad_source.write_bytes(b'\x89not a document\n')
        bad = execute([cli, 'diagnose', bad_source, '--engine-profile', 'pdftex'], stdin=DEVNULL)
        issue, = json.loads(bad.stdout)['diagnostics']
        check(bad.returncode == 1 and issue['point']['file'] == bad_source.name and '0x89' in issue['reason']
              and 'png' not in issue['reason'].lower(), 'Invalid TeX is not a PNG driver failure')
        for direct in (False, True):
            folder = root / ('direct' if direct else 'default')
            folder.mkdir()
            args = [source, '--texmf', dist, '--font-profile', 'computer-modern', '--latex-engine', 'pdflatex']
            if direct:
                args += ['--engine-profile', 'pdftex']
            diagnostic = execute([cli, 'diagnose', *args], stdin=DEVNULL)
            out = folder / 'output'
            native = execute([cli, 'build', *args, '-o', out])
            check(diagnostic.returncode == native.returncode == (0 if direct else 1), 'Unexpected profile status')
            report = json.loads(diagnostic.stdout)
            driver = 'pdftex.def' if direct else 'dvips.def'
            check({'pdftex.def', 'dvips.def'} & set(report['inputs']) == {driver}
                  and 'tile.png' in report['inputs'], 'Unexpected driver or input')
            outputs = None
            if direct:
                doc = json.loads((out / 'pages.json').read_bytes())
                aux = json.loads((out / 'current/auxiliary.json').read_bytes())
                image, = doc['pages'][0]['images']
                asset = doc['rasterImages'][image['asset']]
                check(len(doc['pages']) == 1 and base64.b64decode(asset['png']) == TILE, 'PNG bytes changed')
                project = execute([cli, 'project', *args])
                check(project.returncode == 0, repr(project.stderr[:300]))
                saved = json.loads(project.stdout)
                check(saved['latexEngine'] == 'pdflatex' and saved['engineProfile'] == 'pdftex'
                      and base64.b64decode(saved['byteFiles']['tile.png']) == TILE,
                      'Project did not preserve the direct profile or PNG')
                outputs = doc, aux
            else:
                issue, = report['diagnostics']
                check(issue['point']['file'] == 'tile.png' and 'Input byte 0x89' in issue['reason']
                      and b'tile.png:1:1: Input byte 0x89' in native.stderr,
                      'Expected the default driver to encounter the PNG signature as source')
            if wasm:
                check_portable(cli, wasm, args, folder, 'pdflatex', 'pdftex' if direct else 'standard', native, outputs)


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    for flag in ('cli', 'texmf-dist', 'wasm'):
        parser.add_argument('--' + flag, type=lambda value: Path(value).resolve(), required=flag != 'wasm')
    options = parser.parse_args()
    verify(options.cli, options.texmf_dist, options.wasm)
    print('PNG driver selection verified' + (' with portable replay' if options.wasm else ''))
