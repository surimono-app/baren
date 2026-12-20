#!/usr/bin/env python3
"""Compare custom output of native paragraphs with pinned original DVI data."""
import argparse
import json
from pathlib import Path
import shutil
import subprocess
from tempfile import TemporaryDirectory

from compare_tex_document import PhysicalDVI, ROOT, compare, sha
from deferred_destinations import writer_destination
from verify_expl_quarks import enforce_boundary_diagnostic_parity, verify

FIXTURES = ROOT / 'Tests/Fixtures/native-custom-output'
BOUNDARIES = {
    'negative/unconsumed-box.tex': 'Output routine did not use all of box 255',
    'negative/deadcycles.tex': '2 consecutive dead cycles',
    'negative/footnote.tex': 'Floating material requires a separate ownership handoff',
    'negative/float.tex': 'A custom output routine that can observe special float penalties is unsupported',
    'negative/persistent-geometry.tex': 'Persistent layout changes in a custom native output routine are unsupported',
    'negative/shipout-hook.tex': 'Direct shipout with nonempty shipout/before hook is unsupported',
    'negative/shipout-box-callback.tex': 'Direct shipout with nonempty box callbacks is unsupported',
}


class DestinationDVI(PhysicalDVI):
    """Accept only the exact, ordered destination records pinned by a fixture."""
    def __init__(self, *args, destinations, **kwargs):
        self.expected_destinations = destinations
        self.seen_destinations = 0
        super().__init__(*args, **kwargs)

    def run(self):
        pages = super().run()
        if self.seen_destinations != len(self.expected_destinations):
            self.reject('Missing destination in DVI reexport')
        return pages

    def special(self, payload):
        index = len(self.pages)
        media = self.page_media[index] if self.page_media is not None else self.paper
        try:
            value = writer_destination(payload, height=media[1], at_origin=self.position() == self.origin)
        except (ValueError, UnicodeError) as exc:
            self.reject(str(exc))
        if value is None:
            super().special(payload)
            return
        if self.seen_destinations == len(self.expected_destinations) or (
                [index + 1, *value] != self.expected_destinations[self.seen_destinations]):
            self.reject('Unexpected destination in DVI reexport')
        self.seen_destinations += 1


def verify_reexport(report, cli, dist, work, expected, *, destinations_by_case=None):
    """Keep exported DVI evidence separate from the native Page IR comparison."""
    metrics = expected['reference']['metricFiles']

    def resolve(name, extension):
        pinned = [dist / path for path, digest in metrics.items()
                  if Path(path).name == name + '.' + extension and sha(dist / path) == digest]
        if len(pinned) > 1:
            raise ValueError('Ambiguous pinned DVI resource: ' + name + '.' + extension)
        if pinned:
            return pinned[0]
        matches = sorted((dist / 'fonts' / extension).glob('**/' + name + '.' + extension))
        if matches:
            raise ValueError('DVI reexport requires a pinned resource: ' + name + '.' + extension)
        return None

    for row in report['cases']:
        name = row['case']
        if name in expected['zeroPageCases']:
            row['nativeDVIReexport'] = {'status': 'not-applicable', 'reason': 'The original intentionally ships no page'}
            continue
        case = work / Path(name).stem
        native_path = case / 'physical/out'
        if not (native_path / 'pages.json').exists():
            row['nativeDVIReexport'] = {'status': 'native-unavailable'}
            row['allChecksPass'] = False
            continue
        source = case / 'physical/project' / Path(name).name
        output = case / 'dvi-reexport'
        result = subprocess.run([str(cli), 'build', str(source), '--texmf', str(dist),
            '--font-profile', 'computer-modern', '--latex-engine', 'latex', '--max-passes', '2',
            '--emit', 'json,dvi', '-o', str(output)], capture_output=True, timeout=45)
        (case / 'dvi-reexport.stdout').write_bytes(result.stdout)
        (case / 'dvi-reexport.stderr').write_bytes(result.stderr)
        observation = {'exit': result.returncode}
        if result.returncode == 0:
            document = json.loads((output / 'pages.json').read_bytes())
            original_document = json.loads((native_path / 'pages.json').read_bytes())
            auxiliary = json.loads((output / 'current/auxiliary.json').read_bytes())
            original_auxiliary = json.loads((native_path / 'current/auxiliary.json').read_bytes())
            papers = [(p['widthSP'], p['heightSP']) for p in document['pages']]
            destinations = (destinations_by_case or {}).get(name, [])
            importer = DestinationDVI((output / 'current/document.dvi').read_bytes(), papers[0], resolve,
                                      page_media=papers, destinations=destinations)
            exported = {'pages': importer.run()}
            if destinations:
                observation['checkedDestinations'] = destinations
            observation.update(dviSHA256=sha(output / 'current/document.dvi'),
                documentAndAuxiliaryUnchanged=document == original_document and auxiliary == original_auxiliary,
                comparison=compare(expected['cases'][name]['referenceDocument'], exported))
            (case / 'reexported-pages.json').write_text(json.dumps(exported) + '\n')
            observation['allChecksPass'] = observation['documentAndAuxiliaryUnchanged'] and observation['comparison']['status'] == 'exact'
        else:
            observation.update(allChecksPass=False, diagnostic=result.stderr.decode('utf-8', 'replace'))
        row['nativeDVIReexport'] = observation
        row['allChecksPass'] = row['allChecksPass'] and observation['allChecksPass']
    report['allChecksPass'] = all(row['allChecksPass'] for row in report['cases'] + report['boundaries'])


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--cli', type=Path, required=True)
    parser.add_argument('--texmf-dist', type=Path, required=True)
    parser.add_argument('--wasm', type=Path)
    parser.add_argument('--keep', type=Path)
    parser.add_argument('--latex-engine', choices=('latex', 'pdflatex'), default='latex')
    args = parser.parse_args()
    expected = json.loads((FIXTURES / 'expected.json').read_bytes())
    executable = shutil.which('pdftex')
    if executable is None or sha(Path(executable)) != expected['reference']['executableSHA256']:
        raise ValueError('The pinned original executable changed')
    for name, digest in expected['reference']['metricFiles'].items():
        if sha(args.texmf_dist / name) != digest:
            raise ValueError('The pinned font metric changed: ' + name)
    with TemporaryDirectory(prefix='baren-native-custom-output-') as temporary:
        work = args.keep.resolve() if args.keep else Path(temporary)
        report = verify(args.cli.resolve(), args.texmf_dist.resolve(),
                        args.wasm.resolve() if args.wasm else None, work,
                        fixtures=FIXTURES, boundary_reasons=BOUNDARIES, trace_prefix='CUSTOM:',
                        zero_page_cases=expected['zeroPageCases'], require_reference_format=True,
                        latex_engine=args.latex_engine,
                        scope='Native single-column paragraphs enter the live custom output token list. '
                              'The routine owns real box255 and may discard it or ship one or several copies. '
                              'Nonpainting marks and deferred operations return before pending body material. '
                              'Returned box material rejoins the contribution list; floating ownership, persistent layout mutations and nonempty '
                              'shipout hooks remain explicit boundaries.')
        if args.latex_engine == 'latex':
            verify_reexport(report, args.cli.resolve(), args.texmf_dist.resolve(), work, expected)
        else:
            report['nativeDVIReexport'] = {'status': 'not-applicable',
                'reason': 'This comparison reexports classic DVI only for the latex profile'}
    report['candidateLatexEngine'] = args.latex_engine
    report['originalEngineOutput'] = 'dvi'
    report['directPDFPhysicalAcceptanceGranted'] = False
    enforce_boundary_diagnostic_parity(report)
    print(json.dumps(report, indent=2))
    raise SystemExit(0 if report['allChecksPass'] else 1)
