#!/usr/bin/env python3
"""Compare rotation and landscape output under three product profiles.

The direct profile uses the PDF format without an output override. The default
pdflatex profile uses the live DVI-mode driver. DVI remains the integer oracle.
"""
import argparse
import json
from pathlib import Path
import shutil
import subprocess
from tempfile import TemporaryDirectory

from compare_tex_document import ROOT, sha
from deferred_destinations import (LabelDVI, exported_destinations, first_destinations,
                                   label_pages, marked_source)
from serve_playground import reference_runtime
from verify_expl_quarks import observed
from verify_graphics_rotation import RotationDVI, geometry


def execute(args, **options):
    return subprocess.run(args, capture_output=True, timeout=60, **options)


def check(condition, message):
    if not condition:
        raise ValueError(message)


def check_portable(cli, wasm, args, folder, engine, profile, native, outputs):
    """Replay exactly one native success or its observed stop in the portable runtime."""
    rejection = outputs is None
    project = execute([cli, 'project', *args, *(['--replay-stop'] if rejection else [])])
    if rejection:
        check(project.returncode == 1 and project.stderr == native.stderr
              and set(json.loads(project.stdout)) == {'replayStop'}, 'Stop capture differs')
    else:
        check(project.returncode == 0, repr(project.stderr[:300]))
        saved = json.loads(project.stdout)
        check(saved['latexEngine'] == engine and saved.get('engineProfile', 'standard') == profile,
              'Project did not preserve the engine and profile')
    request = folder / 'project.json'
    request.write_bytes(project.stdout)
    portable = execute(['node', ROOT / 'Tools/run_wasm.cjs', '--full', request, wasm])
    if rejection:
        check(portable.returncode == 1 and not portable.stdout
              and portable.stderr == b'baren-wasm: ' + native.stderr[len(b'baren: '):],
              'Native/Wasm diagnostics differ: ' + repr(portable.stderr[:300]))
    else:
        check(portable.returncode == 0, repr(portable.stderr[:300]))
        doc, aux = outputs
        reply = json.loads(portable.stdout)
        check(reply['document'] == doc and reply['auxiliary'] == aux, 'Native/Wasm outputs differ')


def compare_case(cli, wasm, dist, runtime, folder, source, expected, prefix, profile):
    direct = profile == 'pdftex'
    engine = 'latex' if profile == 'dvi' else 'pdflatex'
    folder.mkdir(parents=True)
    for path in [source, *source.parent.glob('trace.tex')]:
        shutil.copyfile(path, folder / path.name)
    executable, env = runtime
    # Forcing -output-format=pdf changes the observable value of \pdfoutput.
    flags = [] if direct else ['-output-format=dvi']
    tex = execute([executable, '-fmt=pdflatex', *flags, '-no-shell-escape', '-no-parse-first-line',
                   '-halt-on-error', '-interaction=nonstopmode', source.name], cwd=folder, env=env)
    console = (tex.stdout + tex.stderr).decode()
    (folder / 'original.txt').write_text(console, encoding='utf-8')
    check(tex.returncode == 0, console[-500:])
    trace = observed([console], prefix)
    if direct and prefix == 'LANDSCAPE:':
        check(trace[:1] == ['LANDSCAPE:driver=pdftex.def/pdfoutput=1'], 'Unexpected PDF driver')
    else:
        check(trace == expected['trace'], 'Original trace differs from the frozen observation')
    markers = expected.get('markers')
    if markers is not None:
        labels = [[m[1], m[0]] for m in markers]
        check(label_pages((folder / (source.stem + '.aux')).read_text()) == labels,
              'Original label writes changed')
    rejection = None
    if source.stem == 'duplicate' and markers is not None:
        rejection = 'Empty or duplicate destination in deferred float output'
    if source.stem == 'unsupported-angle':
        rejection = ('PDF matrix requires an exact quarter-turn rotation' if direct
                     else 'Graphics rotation requires an exact multiple of 90 degrees')
    result = {'case': source.name, 'profile': profile,
              'referenceTraceLines': len(trace), 'expectDiagnostic': rejection}
    oracle = expected.get('geometry')
    if not direct and oracle is not None:
        path = folder / (source.stem + '.dvi')
        original = geometry(RotationDVI(path, dist).run()) if path.exists() else []
        check(original == oracle, 'Original DVI differs from the frozen observation')
        if markers is not None:
            # Keep the uninstrumented reference DVI and its auxiliary intact.
            tagged = execute([executable, '-fmt=pdflatex', '-output-format=dvi', '-no-shell-escape',
                              '-no-parse-first-line', '-halt-on-error', '-interaction=nonstopmode',
                              '-jobname=markers', marked_source(source.name)], cwd=folder, env=env)
            check(tagged.returncode == 0, repr(tagged.stdout[-400:]))
            reader = LabelDVI(folder / 'markers.dvi', dist)
            check(geometry(reader.run()) == original, 'Label probes changed physical output')
            check(label_pages((folder / 'markers.aux').read_text()) == labels
                  and observed([tagged.stdout.decode()], prefix) == trace, 'Label probes changed writes')
            check(reader.destinations == markers, 'Reference label positions changed')
    if direct:
        check((folder / (source.stem + '.pdf')).is_file() == (oracle != []),
              'Unexpected original PDF output')
    args = [source, '--texmf', dist, '--font-profile', 'computer-modern']
    args += ['--latex-engine', engine]
    if direct:
        args += ['--engine-profile', profile]
    if profile == 'standard' and source.stem == 'quarter-turns':
        invalid = folder / 'disabled-export'
        reject = execute([cli, 'build', *args, '--emit', 'dvi', '-o', invalid])
        check(reject.returncode == 1 and not invalid.exists() and
              b'DVI output requires --latex-engine latex' in reject.stderr,
              'Default pdflatex allowed classic DVI export')
        result['classicDVIExportRejected'] = True
    output = folder / 'native'
    export = profile == 'dvi' and bool(oracle) and not rejection
    native = execute([cli, 'build', *args, '--emit', 'json,dvi' if export else 'json', '-o', output])
    if rejection:
        check(native.returncode == 1 and native.stderr.startswith(b'baren: ')
              and rejection.encode() in native.stderr and not (output / 'pages.json').exists(),
              'Expected an explicit stop: ' + repr(native.stderr[:300]))
    else:
        check(native.returncode == 0, repr(native.stderr[:300]))
        doc = json.loads((output / 'pages.json').read_bytes())
        aux = json.loads((output / 'current/auxiliary.json').read_bytes())
        check(aux['status'] in ('stable', 'singlePass') and not aux['unresolved'], 'Non-terminal auxiliary state')
        driver, other = ('pdftex.def', 'dvips.def') if direct else ('dvips.def', 'pdftex.def')
        check(driver in doc['inputs'] and other not in doc['inputs'], 'Wrong driver loaded')
        actual = observed(doc['messages'], prefix)
        check(actual == trace, 'Trace differs: ' + repr((actual, trace))[:500])
        check(geometry(doc['pages']) == oracle, 'Page geometry differs from the original DVI')
        if markers is not None:
            actual = [[n, a['id'], a['xSP'], a['ySP']]
                      for n, page in enumerate(doc['pages'], 1) for a in page.get('anchors', [])]
            check(actual == first_destinations(markers), 'Destination order, page or position differs')
            check(label_pages(aux['files'].get(source.stem + '.aux', '')) == labels, 'Auxiliary label writes differ')
            result['destinations'] = len(actual)
            result['labelWrites'] = len(labels)
        if export:
            path = output / 'current/document.dvi'
            reread = LabelDVI(path, dist, exported=True) if markers is not None else RotationDVI(path, dist)
            check(geometry(reread.run()) == oracle, 'Re-exported DVI differs')
            if markers is not None:
                check(reread.destinations == exported_destinations(markers, oracle),
                      'Re-exported DVI destination records differ')
        result.update(pages=len(doc['pages']), checkedDVIExport=export)
    if wasm:
        check_portable(cli, wasm, args, folder, engine, profile, native, None if rejection else (doc, aux))
        result['nativeWasmMatch'] = True
    return result


def verify(cli, wasm, dist, keep):
    rows, hashes = [], {}
    if keep:
        keep.mkdir(parents=True, exist_ok=False)
    with TemporaryDirectory(prefix='baren-drivers-') as tmp, reference_runtime(dist, bundled_fonts=False) as runtime:
        engine_hash = sha(Path(runtime[0]).resolve())
        runtime[1]['max_print_line'] = '4096'
        work = keep or Path(tmp)
        for family, prefix in [('graphics-rotation', 'ROTATION:'), ('landscape-output', 'LANDSCAPE:'),
                               ('deferred-float-output', 'FLOAT:'),
                               ('deferred-float-destinations', 'DEST:')]:
            fixtures = ROOT / 'Tests/Fixtures' / family
            path = fixtures / 'expected.json'
            frozen = json.loads(path.read_bytes())
            hashes[family] = sha(path)
            for name, digest in frozen['reference']['sources'].items():
                check(sha(dist / name) == digest, 'Distribution file changed: ' + name)
            inputs = (frozen['inputs'] if 'inputs' in frozen else
                      {name: item['sha256'] for name, item in frozen['cases'].items()})
            check({p.name: sha(p) for p in fixtures.glob('*.tex')} == inputs, 'Input set changed: ' + family)
            if family == 'deferred-float-destinations':
                check(set(frozen['cases']) == set(inputs) and all('markers' in c for c in frozen['cases'].values()),
                      'Missing label oracle')
            for name, record in frozen['cases'].items():
                source = fixtures / (name if name.endswith('.tex') else name + '.tex')
                for profile in ('dvi', 'pdftex', 'standard'):
                    directory = work / family / source.stem / profile
                    try:
                        rows.append(compare_case(cli, wasm, dist, runtime, directory, source,
                                                 record.get('dvi', record), prefix, profile))
                    except (KeyError, OSError, ValueError, subprocess.TimeoutExpired) as error:
                        rows.append({'case': source.name, 'profile': directory.name, 'error': str(error)})
    return {'schema': 1, 'nativeSHA256': sha(cli), 'wasmSHA256': sha(wasm) if wasm else None,
            'pdftexSHA256': engine_hash, 'frozenSHA256': hashes,
            'scope': 'Live driver traces, integer DVI geometry, output structure and explicit stops. '
                     'This does not compare PDF coordinates, rasterization or printing.',
            'cases': rows, 'allChecksPass': bool(rows) and all('error' not in row for row in rows)}


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    for flag in ('cli', 'texmf-dist', 'wasm', 'keep'):
        parser.add_argument('--' + flag, type=lambda s: Path(s).resolve(), required=flag in ('cli', 'texmf-dist'))
    options = parser.parse_args()
    report = verify(options.cli, options.wasm, options.texmf_dist, options.keep)
    print(json.dumps(report, indent=2))
    raise SystemExit(0 if report['allChecksPass'] else 1)
