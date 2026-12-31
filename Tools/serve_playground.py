#!/usr/bin/env python3
"""Serve the single-file playground on loopback. Opt in to a local TeX Live oracle."""
import argparse
from contextlib import contextmanager
from http.server import BaseHTTPRequestHandler, HTTPServer
import json
import os
from pathlib import Path
import re
import shutil
import subprocess
import sys
from tempfile import TemporaryDirectory
from urllib.parse import urlsplit

from dvi_import import read_document

ROOT = Path(__file__).resolve().parents[1]
ASSETS = ROOT / 'Sources/BarenCore/Resources'
BODY_LIMIT = 1024 * 1024
NAME = re.compile(r'[a-zA-Z0-9_][a-zA-Z0-9_.-]*(?:/[a-zA-Z0-9_][a-zA-Z0-9_.-]*)*\.(?:tex|cls|sty|clo|def|cfg|ini|fd|ldf|ltx|rtx|sto)\Z')
PAPER = re.compile(rb'^BAREN-PAPER-SP=([0-9]+),([0-9]+)\s*$', re.M)


def project(value):
    if not isinstance(value, dict) or not isinstance(value.get('files'), dict):
        raise ValueError('The manuscript file list is missing.')
    if value.get('latexEngine') not in (None, 'pdflatex') or value.get('engineProfile') not in (None, 'standard'):
        raise ValueError('Local reference mode requires a pdfLaTeX manuscript.')
    entry, files = value.get('entry'), value['files']
    if not 1 <= len(files) <= 32 or not isinstance(entry, str) or entry not in files or not entry.endswith('.tex'):
        raise ValueError('Specify 1 to 32 files and an entry .tex file from that list.')
    total = 0
    for name, content in files.items():
        if len(name) > 180 or not NAME.fullmatch(name) or not isinstance(content, str):
            raise ValueError('Check the names and types of the TeX manuscript, class and package files.')
        total += len(content.encode('utf-8'))
    if total > 512 * 1024:
        raise ValueError('The manuscript must not exceed 512 KiB in total.')
    distributed = value.get('distributionFiles')
    if distributed is not None and (not isinstance(distributed, list)
            or any(not isinstance(name, str) or name not in files for name in distributed)
            or len(set(distributed)) != len(distributed)):
        raise ValueError('Check the distribution input list.')
    times = value.get('fileTimes', {})
    if not isinstance(times, dict):
        raise ValueError('Check the input timestamps.')
    for name, stamp in times.items():
        if (name not in files or not isinstance(stamp, dict)
                or type(stamp.get('seconds')) is not int or not -62135596800 <= stamp['seconds'] <= 253402300799
                or type(stamp.get('utcOffset')) is not int or stamp['utcOffset'] != 0):
            raise ValueError('Local reference mode requires valid UTC timestamps for existing inputs.')
    return entry, files


def local_limits():
    import resource
    for kind, limit in [(resource.RLIMIT_CPU, 10), (resource.RLIMIT_FSIZE, 8 * 1024 * 1024)]:
        _, hard = resource.getrlimit(kind)
        resource.setrlimit(kind, (limit if hard == resource.RLIM_INFINITY else min(limit, hard), hard))


def run_tex(command, cwd, env, timeout):
    transcript = cwd / 'console.txt'
    with transcript.open('wb') as out:
        try:
            result = subprocess.run(command, cwd=cwd, env=env, stdin=subprocess.DEVNULL,
                                    stdout=out, stderr=subprocess.STDOUT, timeout=timeout,
                                    preexec_fn=local_limits if os.name == 'posix' else None)
        except subprocess.TimeoutExpired as exc:
            raise ValueError('The reference TeX process exceeded its time limit.') from exc
    raw = transcript.read_bytes()
    if result.returncode:
        errors = [line for line in raw.decode('utf-8', 'replace').splitlines() if line.startswith(('!', 'l.'))]
        detail = ' '.join(errors)[:1000] or raw[-640:].decode('utf-8', 'replace')
        raise ValueError('The reference TeX process could not complete typesetting. ' + detail)
    return raw


@contextmanager
def reference_runtime(dist, *, bundled_fonts=True, italian_patterns=False):
    """Use an installed TeX Live format or bootstrap one in a private temporary directory."""
    executable = shutil.which('pdftex')
    if not executable:
        raise ValueError('TeX Live pdftex was not found.')
    env = dict(os.environ)
    env.update(openin_any='p', openout_any='p', shell_escape='f', MKTEXTEX='0', MKTEXTFM='0',
               MKTEXPK='0', MKTEXFMT='0', SOURCE_DATE_EPOCH='1735689600', FORCE_SOURCE_DATE='1', TZ='UTC')
    with TemporaryDirectory(prefix='baren-format-') as tmp:
        directory = Path(tmp)
        if dist is not None:
            dist = dist.resolve()
            if not (dist/'tex/latex/base/latex.ltx').is_file():
                raise ValueError('The selected texmf-dist does not contain latex.ltx.')
            env.update(TEXMF=str(dist), TEXMFDIST=str(dist), TEXMFCNF=str(dist/'web2c'),
                       TEXINPUTS=os.pathsep.join(('.',f'{dist}/tex/latex//',f'{dist}/tex/generic//',f'{dist}/tex/plain//')),
                       TFMFONTS=(str(ASSETS) + os.pathsep if bundled_fonts else "") + f'{dist}/fonts/tfm//',
                       TEXFORMATS=str(directory), TEXFONTMAPS=f'{dist}/fonts/map//',
                       TEXMFVAR=str(directory), TEXMFSYSVAR=str(directory), VARTEXFONTS=str(directory/'fonts'))
            languages = 'english hyphen.tex\n'
            if italian_patterns:
                shutil.copyfile(ROOT / 'Sources/BarenParagraph/Resources/hyph-it.tex', directory / 'hyph-it.tex')
                shutil.copyfile(ROOT / 'Tests/Fixtures/linebreaking/loadhyph-it.tex', directory / 'loadhyph-it.tex')
                languages += 'italian loadhyph-it.tex\n'
            (directory/'language.dat').write_text(languages)
            run_tex([executable, '-ini','-etex','-recorder','-no-shell-escape','-no-parse-first-line','-halt-on-error',
                     '-interaction=nonstopmode','-progname=pdflatex','-jobname=pdflatex','pdflatex.ini'], directory, env, 40)
            if not bundled_fonts:
                env['BAREN_REFERENCE_FORMAT_RECORDER'] = str(directory/'pdflatex.fls')
        else:
            kpse = shutil.which('kpsewhich')
            found = subprocess.run([kpse, '-engine=pdftex', '-format=fmt', 'pdflatex.fmt'], env=env,
                                   capture_output=True, text=True, timeout=10) if kpse else None
            if not found or found.returncode or not found.stdout.strip():
                raise ValueError('pdflatex.fmt was not found. Configure TeX Live or specify --texmf-dist DIR.')
            env['TEXFORMATS'] = str(Path(found.stdout.strip()).resolve().parent) + os.pathsep
            if bundled_fonts:
                env['TFMFONTS'] = str(ASSETS) + os.pathsep + env.get('TFMFONTS', '')
        yield executable, env


def compile_reference(value, runtime):
    entry, files = project(value)
    executable, env = runtime
    with TemporaryDirectory(prefix='baren-tex-') as tmp:
        directory = Path(tmp)/'project'
        directory.mkdir()
        distribution = Path(tmp)/'distribution'
        distribution.mkdir()
        distributed = set(value.get('distributionFiles') or [])
        for name, content in files.items():
            path = (distribution if name in distributed else directory)/name
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_text(content, encoding='utf-8')
            if name in value.get('fileTimes', {}):
                seconds = value['fileTimes'][name]['seconds']
                try:
                    os.utime(path, (seconds, seconds))
                    if path.stat().st_mtime_ns // 1_000_000_000 != seconds:
                        raise ValueError('The input timestamp is outside the local filesystem range.')
                except (OSError, OverflowError) as error:
                    raise ValueError('Cannot set the local input timestamp.') from error
        job_env = dict(env)
        if distributed:
            # ./ always refers to the project; only ordinary lookups can reach
            # the captured distribution inputs. Do not mutate the shared format
            # environment or search nested logical names by basename.
            job_env['TEXINPUTS'] = os.pathsep.join(('.', str(distribution), env.get('TEXINPUTS', '')))
        command = (r'\pdfoutput=0 \AtBeginDocument{\immediate\write16{BAREN-PAPER-SP='
                   r'\number\paperwidth,\number\paperheight}}\input{' + entry + '}')
        raw = run_tex([executable,'-no-shell-escape','-no-parse-first-line','-no-mktex=tex','-no-mktex=tfm',
                       '-interaction=nonstopmode','-halt-on-error','-jobname=baren_output','-progname=pdflatex',
                       '-fmt=pdflatex',command], directory, job_env, 12)
        paper = PAPER.search(raw)
        if not paper:
            raise ValueError('Could not read the paper dimensions from the reference manuscript.')
        return read_document(directory/'baren_output.dvi', ASSETS, tuple(map(int, paper.groups())))


class PlaygroundHandler(BaseHTTPRequestHandler):
    server_version = 'BarenPlayground'
    def send_bytes(self, status, content, kind):
        self.send_response(status)
        self.send_header('Content-Type', kind)
        self.send_header('Content-Length', str(len(content)))
        self.send_header('X-Content-Type-Options','nosniff')
        self.send_header('Cache-Control','no-store')
        self.end_headers()
        self.wfile.write(content)

    def send_json(self, status, value):
        self.send_bytes(status, json.dumps(value, ensure_ascii=False).encode(), 'application/json; charset=utf-8')

    def allowed(self, require_origin=False):
        port = self.server.server_port
        host = self.headers.get('Host', '')
        origin = self.headers.get('Origin')
        accepted = host in (f'127.0.0.1:{port}', f'localhost:{port}')
        if accepted and (origin == 'http://' + host or (origin is None and not require_origin)):
            return True
        self.send_json(403, {'ok':False, 'error':'Use a page opened from this local server.'})
        return False

    def do_GET(self):
        if not self.allowed():
            return
        path = urlsplit(self.path).path
        if path == '/api/capabilities':
            return self.send_json(200, {'reference':self.server.reference is not None})
        if path in ('/', '/Baren-Playground.html'):
            return self.send_bytes(200,self.server.playground,'text/html; charset=utf-8')
        if path == '/baren.wasm' and self.server.module is not None:
            return self.send_bytes(200,self.server.module,'application/wasm')
        self.send_error(404)

    def do_POST(self):
        if not self.allowed(require_origin=True):
            return
        if self.path != '/api/reference' or self.server.reference is None:
            return self.send_json(404, {'ok':False, 'error':'Local reference TeX is not enabled.'})
        if self.headers.get_content_type() != 'application/json':
            return self.send_json(415, {'ok':False, 'error':'The request must use application/json.'})
        try:
            length = int(self.headers.get('Content-Length', '0'))
        except ValueError:
            length = 0
        if not 0 < length <= BODY_LIMIT:
            return self.send_json(413, {'ok':False, 'error':'Check the request size.'})
        try:
            doc = compile_reference(json.loads(self.rfile.read(length)), self.server.reference)
        except (ValueError, OSError, RecursionError) as exc:
            return self.send_json(422, {'ok':False, 'error':str(exc)})
        self.send_json(200, {'ok':True, 'document':doc})


def main():
    from contextlib import nullcontext
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--html',type=Path,default=ROOT/'Baren-Playground.html')
    parser.add_argument('--wasm',type=Path,help='optional Swift WebAssembly module to serve alongside the HTML')
    parser.add_argument('--port',type=int,default=8765)
    parser.add_argument('--reference',action='store_true',help='allow this local page to compile trusted manuscripts with TeX Live')
    parser.add_argument('--texmf-dist',type=Path,help='bootstrap a local format for a TeX Live tree without one')
    args=parser.parse_args()
    try:
        html = args.html.read_bytes()
        wasm = args.wasm.read_bytes() if args.wasm else None
        with reference_runtime(args.texmf_dist) if args.reference else nullcontext() as tex:
            with HTTPServer(('127.0.0.1',args.port),PlaygroundHandler) as server:
                server.playground,server.reference,server.module = html,tex,wasm
                print(f'http://127.0.0.1:{server.server_port}/',flush=True)
                server.serve_forever()
    except KeyboardInterrupt:
        pass
    except (OSError, ValueError) as exc:
        parser.exit(1,f'baren-playground: {exc}\n')

if __name__ == '__main__':
    main()
