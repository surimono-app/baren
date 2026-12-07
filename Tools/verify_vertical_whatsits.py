#!/usr/bin/env python3
"""Compare direct packed-vlist positions and deferred stream operations with pdfTeX."""
import argparse
import json
from pathlib import Path
from tempfile import TemporaryDirectory

from compare_tex_document import ROOT
from serve_playground import reference_runtime
from verify_expl_quarks import verify as verify_semantics
from verify_save_positions import original

FIXTURES = ROOT / 'Tests/Fixtures/vertical-whatsits'


def verify(cli, dist, wasm=None, keep=None):
    expected = json.loads((FIXTURES / 'expected.json').read_text())
    with TemporaryDirectory(prefix='baren-vertical-whatsits-') as temporary:
        work = keep or Path(temporary)
        report = verify_semantics(cli, dist, wasm, work, fixtures=FIXTURES,
                                  boundary_reasons={}, trace_prefix='BAREN-VIO:',
                                  scope='Direct saved-position and stream whatsits in packed vbox/vtop lists; '
                                  'dimensions, prevdepth, delayed expansion, repeated copies, unboxing, '
                                  'modified box dimensions, vertical splitting, retained prefixes and empty tails. '
                                  'The original DVI/PDF trace comparison is not a PDF rendering comparison.')
        with reference_runtime(dist, bundled_fonts=False) as runtime:
            runtime[1]['max_print_line'] = '4096'
            for row in report['cases']:
                name = row['case']
                frozen = expected['cases'][name]
                source = FIXTURES / name
                directory = work / source.stem
                pdf = original(source, runtime, directory / 'reference-pdf', 'pdf', prefix='BAREN-VIO:')
                row['referencePDF'] = pdf
                row['referencePDFMatchesFrozen'] = pdf == frozen['pdf']
                for mode, folder in [('DVI', directory / 'reference'), ('PDF', directory / 'reference-pdf')]:
                    files = {path.name: path.read_text() for path in sorted(folder.glob('vertical-*.txt'))}
                    row['reference' + mode + 'FilesMatchFrozen'] = files == frozen['generatedFiles']
                path = directory / 'physical/out/current/auxiliary.json'
                if path.exists():
                    files = json.loads(path.read_text())['files']
                    files = {name: value for name, value in files.items() if name != source.stem + '.aux'}
                    row['nativeGeneratedFiles'] = files
                    row['nativeGeneratedFilesMatchFrozen'] = files == frozen['generatedFiles']
                else:
                    row['nativeGeneratedFilesMatchFrozen'] = False
                row['allChecksPass'] = (row['allChecksPass'] and row['referencePDFMatchesFrozen']
                                       and row['referenceDVIFilesMatchFrozen'] and row['referencePDFFilesMatchFrozen']
                                       and row['nativeGeneratedFilesMatchFrozen'])
        report['originalOutputModesCompared'] = ['dvi', 'pdf']
        report['allChecksPass'] = all(row['allChecksPass'] for row in report['cases'])
        return report


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--cli', required=True, type=Path)
    parser.add_argument('--texmf-dist', type=Path, default=Path('/usr/share/texlive/texmf-dist'))
    parser.add_argument('--wasm', type=Path)
    parser.add_argument('--keep', type=Path)
    args = parser.parse_args()
    result = verify(args.cli.resolve(), args.texmf_dist.resolve(),
                    args.wasm.resolve() if args.wasm else None,
                    args.keep.resolve() if args.keep else None)
    print(json.dumps(result, indent=2))
    raise SystemExit(0 if result['allChecksPass'] else 1)
