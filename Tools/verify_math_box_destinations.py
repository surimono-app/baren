#!/usr/bin/env python3
"""Check math and vertical box labels against plain and marked LaTeX runs."""
import argparse
import hashlib
import json
from pathlib import Path
import shutil
from tempfile import TemporaryDirectory

from compare_tex_document import ROOT, sha
from deferred_destinations import LabelDVI, exported_destinations, first_destinations
from serve_playground import reference_runtime
from verify_graphics_drivers import check, check_portable, execute
from verify_graphics_rotation import RotationDVI, geometry

FIXTURES = ROOT / 'Tests/Fixtures/math-box-destinations'


# AMS tags store the kernel label as \ltx@label. Put the same marker at
# that write, rather than where the alignment originally read the key.
def marked_source(filename):
    return (r'\makeatletter\AtBeginDocument{\let\SavedLabel\label'
            r'\def\label#1{\special{baren-label:#1}\SavedLabel{#1}}'
            r'\@ifundefined{ltx@label}{}{\let\ltx@label\label}}'
            r'\makeatother\input{' + filename + '}')


def labels(path):
    return [line for line in (path.read_text(encoding='utf-8').splitlines() if path.exists() else [])
            if line.startswith(r'\newlabel')]


def geometry_hash(pages):
    data = json.dumps(pages, sort_keys=True, separators=(',', ':')).encode()
    return hashlib.sha256(data).hexdigest()


def check_probes(lines, expected, folder=None):
    if 'probes' in expected:
        check([line for line in lines if line.startswith('PROBE:')] == expected['probes'],
              'Saved positions or write order differ')
    if folder is not None:
        for name in expected.get('absentOutputs', []):
            check(not (folder / name).exists(), 'Leader opened a suppressed output file')


def original(source, expected, folder, runtime, dist):
    folder.mkdir(parents=True)
    shutil.copyfile(source, folder / source.name)
    exe, env = runtime
    flags = [exe, '-fmt=pdflatex', '-output-format=dvi', '-no-shell-escape',
             '-no-parse-first-line', '-halt-on-error', '-interaction=nonstopmode']
    for job, entry in [('plain', source.name), ('markers', marked_source(source.name))]:
        for _ in range(expected.get('passes', 1)):
            process = execute([*flags, '-jobname=' + job, entry], cwd=folder, env=env)
            check(process.returncode == 0, repr(process.stdout[-500:]))
        check_probes(process.stdout.decode('utf-8', errors='replace').splitlines(), expected, folder)
        check(labels(folder / (job + '.aux')) == expected['labels'], 'Reference label writes changed')
    pages = geometry(RotationDVI(folder / 'plain.dvi', dist).run())
    check(geometry_hash(pages) == expected['geometrySHA256'], 'Reference DVI geometry changed')
    reader = LabelDVI(folder / 'markers.dvi', dist)
    check(geometry(reader.run()) == pages, 'Markers changed physical output')
    check(reader.destinations == expected['markers'], 'Reference positions changed')
    check([len(pages), sum(len(p['runs']) for p in pages), sum(len(p['rules']) for p in pages)]
          == [expected[k] for k in ('pages', 'glyphs', 'rules')], 'Unexpected physical counts')
    return pages


def compare(cli, wasm, dist, folder, source, expected, pages, profile):
    folder.mkdir()
    engine = 'latex' if profile == 'dvi' else 'pdflatex'
    args = [source, '--texmf', dist, '--font-profile', 'computer-modern', '--latex-engine', engine]
    if profile == 'pdftex':
        args += ['--engine-profile', profile]
    out = folder / 'native'
    native = execute([cli, 'build', *args, '--emit', 'json,dvi' if profile == 'dvi' else 'json', '-o', out])
    failure = expected['rejection']
    # The direct profile can reject an input before the leader is built.
    # This override is permitted only on an existing negative fixture. Pin
    # the complete diagnostic, including the source location and call stack.
    direct_stop = expected.get('pdftexRejection')
    if direct_stop is not None:
        check(failure and isinstance(direct_stop, str) and direct_stop.strip(),
              'A direct profile stop requires a negative fixture and a diagnostic')
        if profile == 'pdftex':
            failure = direct_stop
    outputs = None
    row = dict(case=source.name, profile=profile, expectedStop=failure)
    if failure:
        if profile == 'pdftex' and direct_stop is not None:
            check(native.stderr == b'baren: ' + direct_stop.encode() + b'\n',
                  'Direct profile diagnostic changed: ' + repr(native.stderr[:300]))
        check(native.returncode == 1 and native.stderr.startswith(b'baren: ')
              and failure.encode() in native.stderr and not (out / 'pages.json').exists(),
              'Expected explicit stop: ' + repr(native.stderr[:300]))
    else:
        check(native.returncode == 0, repr(native.stderr[:300]))
        doc = json.loads((out / 'pages.json').read_bytes())
        aux = json.loads((out / 'current/auxiliary.json').read_bytes())
        check_probes(doc.get('messages', []), expected)
        for name in expected.get('absentOutputs', []):
            check(name not in aux['files'], 'Leader executed a deferred stream operation')
        check(aux['status'] in ('stable', 'singlePass') and not aux['unresolved'], 'Auxiliary not settled')
        check(geometry(doc['pages']) == pages, 'Geometry or paint order differs')
        anchors = [[n, a['id'], a['xSP'], a['ySP']]
                   for n, p in enumerate(doc['pages'], 1) for a in p.get('anchors', [])]
        check(anchors == first_destinations(expected['markers']), 'Destination order, page or coordinates differ')
        records = [line for line in aux['files'].get(source.stem + '.aux', '').splitlines()
                   if line.startswith(r'\newlabel')]
        check(records == expected['labels'], 'Label values, pages or order differ')
        if profile == 'dvi':
            reader = LabelDVI(out / 'current/document.dvi', dist, exported=True)
            check(geometry(reader.run()) == pages, 'Re-exported classic DVI geometry differs')
            check(reader.destinations == exported_destinations(expected['markers'], pages),
                  'Classic DVI /DEST records differ')
        row.update(pages=len(pages), glyphs=expected['glyphs'], rules=expected['rules'],
                   destinations=len(anchors), writes=len(records), dviExport=profile == 'dvi')
        outputs = doc, aux
    check_portable(cli, wasm, args, folder, engine, profile, native, outputs)
    return dict(row, nativeWasmMatch=True)


def verify(cli, wasm, dist, work, fixtures=FIXTURES):
    frozen = json.loads((fixtures / 'expected.json').read_bytes())
    for name, digest in frozen['reference']['sources'].items():
        check(sha(dist / name) == digest, 'Different reference source: ' + name)
    inputs = {p.name: p for p in fixtures.glob('*.tex')}
    check(inputs.keys() == frozen['cases'].keys() and inputs, 'Unexpected fixture set')
    rows = []
    with reference_runtime(dist, bundled_fonts=False) as runtime:
        fmt = Path(runtime[1]['TEXFORMATS']) / 'pdflatex.fmt'
        check(sha(fmt) == frozen['reference']['formatSHA256'], 'Different reference format')
        for name, expected in frozen['cases'].items():
            source = inputs[name]
            check(sha(source) == expected['sha256'], 'Changed fixture: ' + name)
            folder = work / source.stem
            pages = original(source, expected, folder / 'reference', runtime, dist)
            for profile in ('standard', 'dvi', 'pdftex'):
                try:
                    rows.append(compare(cli, wasm, dist, folder / profile, source, expected, pages, profile))
                except (ValueError, OSError, KeyError) as error:
                    rows.append(dict(case=name, profile=profile, error=str(error)))
    return dict(nativeSHA256=sha(cli), wasmSHA256=sha(wasm), cases=rows,
                allChecksPass=all(row.get('nativeWasmMatch') for row in rows))


def main(fixtures=FIXTURES, description=__doc__):
    parser = argparse.ArgumentParser(description=description)
    for option in ('cli', 'texmf-dist', 'wasm', 'keep'):
        parser.add_argument('--' + option, type=lambda arg: Path(arg).resolve(), required=option != 'keep')
    args = parser.parse_args()
    with TemporaryDirectory(prefix='baren-box-labels-') as tmp:
        if args.keep:
            args.keep.mkdir(parents=True, exist_ok=False)
        report = verify(args.cli, args.wasm, args.texmf_dist, args.keep or Path(tmp), fixtures)
    print(json.dumps(report, indent=2))
    raise SystemExit(0 if report['allChecksPass'] else 1)


if __name__ == '__main__':
    main()
