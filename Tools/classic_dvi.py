"""Run the reference PostScript driver on a DVI file emitted by Baren."""
from pathlib import Path
import subprocess


def print_dvi(dvi, output, *, cwd, env, timeout):
    cwd = Path(cwd)
    postscript = cwd / 'document.ps'
    # Only this engine's bounded DVI is passed to dvips. Its specials contain
    # paper dimensions, bounded RGB colors, fixed PGF setup declarations and
    # writer-generated pdfmarks. Names
    # and URLs in those pdfmarks are hex strings, never PostScript source from
    # the manuscript. Shell commands in dvips are disabled.
    commands = [
        ['dvips', '-R2', '-Ppdf', '-u', 'cm.map', '-u', '+cmextra.map',
         '-u', '+symbols.map', '-u', '+euler.map', '-o', str(postscript), str(dvi)],
        ['ps2pdf', '-dSAFER', '-dAutoRotatePages=/None', str(postscript), str(output)],
    ]
    for command in commands:
        proc = subprocess.run(command, cwd=cwd, env=env, capture_output=True, timeout=timeout)
        if proc.returncode:
            raise ValueError(command[0] + ': ' + (proc.stderr + proc.stdout)[-1600:].decode(errors='replace'))
    if not output.is_file():
        raise ValueError('The PostScript driver did not publish a PDF')
