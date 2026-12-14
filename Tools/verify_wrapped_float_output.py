#!/usr/bin/env python3
"""Compare wrapped float output with original DVI and, optionally, Wasm page and auxiliary data."""
import argparse
import json
from pathlib import Path
import shutil
from tempfile import TemporaryDirectory

from compare_tex_document import ROOT, sha
from deferred_destinations import LabelDVI, exported_destinations, label_pages, marked_source
from serve_playground import reference_runtime
from verify_graphics_rotation import RotationDVI, geometry
from verify_graphics_drivers import execute
from verify_expl_quarks import enforce_boundary_diagnostic_parity, verify
from verify_native_custom_output import verify_reexport

FIXTURES = ROOT / 'Tests/Fixtures/wrapped-float-output'
OBSERVABLE = 'A custom output routine that can observe special float penalties is unsupported'
MIXED = 'Floating material requires a separate ownership handoff'
INSERTS = 'Changed insertion handling in a custom output routine is unsupported'
INVALID = 'Invalid live one-page style at shipout'
BOUNDARIES = {
    **{'negative/' + key + '.tex': OBSERVABLE for key in (
        'path-observeh', 'path-observehold', 'path-observemid', 'path-observevert',
        'path-observevertfirst', 'path-restore', 'path-stub', 'queue-digits', 'queue-hold',
        'queue-mutable', 'queue-mutableh', 'queue-traceh')},
    'negative/path-stocklate.tex': 'Changed @specialoutput in special float output',
    'negative/queue-add.tex': 'Changed addpenalty in special float output',
    'negative/queue-needle.tex': 'Changed lastbox in special float output',
    'negative/queue-next.tex': 'Changed @next in special float output',
    'negative/queue-unskip.tex': 'Changed unskip in special float output',
    'negative/queue-hbot.tex': MIXED,
    'negative/waiting-oversize.tex': r'Unsupported material in a packed vbox: \@emptycol',
    'negative/waiting-drop.tex': 'A waiting float list changed before column selection',
    'negative/waiting-change.tex': 'A waiting float was replaced, copied or released before clearpage',
    'negative/waiting-badcount.tex': 'A waiting float was replaced, copied or released before clearpage',
    'negative/waiting-stuck.tex': 'A waiting float list changed before column selection',
    'negative/waiting-lose.tex': 'A waiting float was lost before clearpage',
    'negative/waiting-refuse.tex': 'A waiting float was lost before clearpage',
    'negative/waiting-after.tex': 'A waiting float was replaced, copied or released before clearpage',
    'negative/waiting-newpage.tex': 'A custom waiting queue requires a text column immediately followed by clearpage',
    'negative/waiting-figurep.tex': 'A custom waiting queue requires a text column immediately followed by clearpage',
    'negative/waiting-stop.tex': 'Waiting floats require a complete text column and next-column selection',
    'negative/waiting-room.tex': 'The selected waiting floats do not match the reserved column room',
    'negative/queue-ins.tex': 'Unsupported insertion class or nested insertion',
    'negative/queue-insteadof.tex': 'Unsupported special output at in-text float placement',
    'negative/queue-rein.tex': INSERTS,
    'negative/queue-void.tex': INSERTS,
    'negative/line-post.tex': 'Outer paragraph vertical adjustments require a single unframed column',
    'negative/line-foot.tex': 'Outer paragraph vertical adjustments with floating material or insertions',
    'negative/style-param.tex': INVALID,
    'negative/style-stale.tex': INVALID,
    'negative/style-negative.tex': 'Text in standard output page actions is unsupported',
    'negative/style-mark.tex': 'Custom clearpage with pending page material is unsupported',
}


LABELED = {
    'target-plain.tex': ('pin', 1, 1), 'target-standard.tex': ('pin', 1, 1),
    'target-conditional.tex': ('pin', 1, 1), 'target-toks.tex': ('pin', 1, 1),
    'spacing-firstlabel.tex': ('x', 1, 1), 'spacing-secondlabel.tex': ('x', 1, 1),
    'waiting-anchor.tex': ('later', 2, 3),
}


def measure_markers(source, folder, runtime, dist):
    """Add a reference-only special at the label, preserving the original geometry and writes."""
    label, page, page_count = LABELED[source.name]
    folder.mkdir(parents=True)
    shutil.copyfile(source, folder / source.name)
    exe, env = runtime
    flags = [exe, '-fmt=pdflatex', '-output-format=dvi', '-no-shell-escape',
             '-no-parse-first-line', '-halt-on-error', '-interaction=nonstopmode']
    for job, entry in [('plain', source.name), ('markers', marked_source(source.name))]:
        run = execute([*flags, '-jobname=' + job, entry], cwd=folder, env=env)
        if run.returncode != 0:
            raise ValueError('Reference label run failed: ' + source.name)
        if label_pages((folder / (job + '.aux')).read_text()) != [[label, page]]:
            raise ValueError('Reference label writes changed: ' + source.name)
    plain = geometry(RotationDVI(folder / 'plain.dvi', dist).run())
    reader = LabelDVI(folder / 'markers.dvi', dist)
    if geometry(reader.run()) != plain or len(plain) != page_count:
        raise ValueError('Label probe changed original DVI: ' + source.name)
    if [m[:2] for m in reader.destinations] != [[page, label]]:
        raise ValueError('Unexpected marker order: ' + source.name)
    return reader.destinations


def wrapped_destinations(expected, work, dist):
    result = {}
    with reference_runtime(dist, bundled_fonts=False) as runtime:
        if not Path(runtime[0]).is_absolute() or sha(Path(runtime[0])) != expected['reference']['executableSHA256']:
            raise ValueError('Marker engine differs from the pinned original executable')
        if sha(Path(runtime[1]['TEXFORMATS']) / 'pdflatex.fmt') != expected['reference']['formatSHA256']:
            raise ValueError('Marker format differs from the pinned original format')
        for name in LABELED:
            markers = measure_markers(FIXTURES / name, work / Path(name).stem / 'labels', runtime, dist)
            frozen = expected['cases'][name]
            if markers != frozen['markers']:
                raise ValueError('Original label position changed: ' + name)
            result[name] = exported_destinations(markers, frozen['referenceDocument']['pages'])
    return result


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--cli', type=Path, required=True)
    parser.add_argument('--texmf-dist', type=Path, required=True)
    parser.add_argument('--wasm', type=Path)
    parser.add_argument('--keep', type=Path)
    parser.add_argument('--latex-engine', choices=('latex', 'pdflatex'), default='latex')
    args = parser.parse_args()
    expected = json.loads((FIXTURES / 'expected.json').read_bytes())
    if {key for key in expected['cases'] if key.startswith('negative/')} != set(BOUNDARIES):
        raise ValueError('Boundary coverage changed')
    if len({Path(name).stem for name in expected['cases']}) != len(expected['cases']):
        raise ValueError('Each case must have a distinct working directory')
    if {key for key, row in expected['cases'].items() if 'markers' in row} != set(LABELED):
        raise ValueError('Label coverage changed')
    if args.keep and args.keep.exists() and any(args.keep.iterdir()):
        raise ValueError('--keep requires an empty or new directory')
    # This frozen profile uses the same canonical Linux mount and exact
    # format hash as the other original-TeX suites. Never set up a mount here.
    executable = shutil.which('pdftex')
    if not executable or not Path(executable).is_absolute() or sha(Path(executable)) != expected['reference']['executableSHA256']:
        raise ValueError('The pinned original executable changed')
    for name, digest in expected['reference']['metricFiles'].items():
        if sha(args.texmf_dist / name) != digest:
            raise ValueError('The pinned font metric changed: ' + name)
    if str(args.texmf_dist.resolve()) != expected['reference']['formatProfilePath']:
        raise ValueError('Run with the pinned original TeX profile at its recorded path')
    with TemporaryDirectory(prefix='baren-wrapped-float-output-') as temporary:
        work = args.keep.resolve() if args.keep else Path(temporary)
        report = verify(args.cli.resolve(), args.texmf_dist.resolve(),
                        args.wasm.resolve() if args.wasm else None, work,
                        fixtures=FIXTURES, boundary_reasons=BOUNDARIES, trace_prefix='WF:',
                        zero_page_cases=expected['zeroPageCases'], require_reference_format=True,
                        latex_engine=args.latex_engine,
                        scope=expected['scope'])
        if args.latex_engine == 'latex':
            verify_reexport(report, args.cli.resolve(), args.texmf_dist.resolve(), work, expected,
                            destinations_by_case=wrapped_destinations(expected, work, args.texmf_dist.resolve()))
        else:
            report['nativeDVIReexport'] = {'status': 'not-applicable',
                'reason': 'This comparison reexports classic DVI only for the latex profile'}
    report['candidateLatexEngine'] = args.latex_engine
    report['originalEngineOutput'] = 'dvi'
    report['directPDFPhysicalAcceptanceGranted'] = False
    enforce_boundary_diagnostic_parity(report)
    print(json.dumps(report, indent=2))
    raise SystemExit(0 if report['allChecksPass'] else 1)
