#!/usr/bin/env python3
"""Verify an unchanged lipsum paragraph with original DVI and native/Wasm output.

Compilation, paragraph content, dependency identity, physical layout, auxiliary
completion, and portable output are reported separately. This one document does
not establish support for every lipsum command, option, or sentence range.
"""
import argparse
import base64
import hashlib
import json
from pathlib import Path
import re
import subprocess
from tempfile import TemporaryDirectory

from compare_tex_document import ROOT, check, marks, sha
from serve_playground import reference_runtime

FIXTURES = ROOT / 'Tests/Fixtures/lipsum-package'


def digest(value):
    return hashlib.sha256(json.dumps(value, sort_keys=True, separators=(',', ':')).encode()).hexdigest()


def physical_summary(document):
    pages = []
    letters = []
    glyph_count = 0
    rule_count = 0
    ligatures = {11: 'ff', 12: 'fi', 13: 'fl', 14: 'ffi', 15: 'ffl'}
    for page in document['pages']:
        glyphs, rules, order = marks(page)
        pages.append(dict(paper=[page['widthSP'], page['heightSP']], glyphs=glyphs,
                          rules=rules, paintOrder=order))
        glyph_count += len(glyphs)
        rule_count += len(rules)
        for slot, font, *_ in glyphs:
            if not re.fullmatch(r'cmr[0-9]+', font):
                continue
            if slot in ligatures:
                letters.append(ligatures[slot])
            elif 65 <= slot <= 90 or 97 <= slot <= 122:
                letters.append(chr(slot))
    paragraph = ''.join(letters)
    return dict(pages=len(pages), glyphs=glyph_count, rules=rule_count,
                physicalSHA256=digest(pages), paragraphLetterCount=len(paragraph),
                paragraphLettersSHA256=hashlib.sha256(paragraph.encode('ascii')).hexdigest(),
                paragraphBeginsCorrectly=paragraph.startswith('Loremipsumdolorsitamet'),
                paragraphEndsCorrectly=paragraph.endswith('dignissimrutrum'))


def captured_bytes(request, name):
    if name in request.get('files', {}):
        return request['files'][name].encode('utf-8')
    if name in request.get('byteFiles', {}):
        return base64.b64decode(request['byteFiles'][name], validate=True)
    raise ValueError('Missing captured input: ' + name)


def captured_dependencies(request, expected, document):
    distributed = set(request.get('distributionFiles', []))
    read = set(document['inputs'])
    result = {}
    for relative in expected['requiredRuntimeSources']:
        matches = [name for name, origin in request['origins'].items()
                   if origin.endswith('/' + relative)]
        values = []
        for name in matches:
            actual = hashlib.sha256(captured_bytes(request, name)).hexdigest()
            values.append(dict(logicalName=name, sha256=actual,
                               matchesPinnedSource=actual == expected['reference']['sources'][relative],
                               readFromDistribution=name in distributed, presentInDocumentInputs=name in read))
        result[relative] = values
    return result


def latin_warning(messages):
    return "Unknown language 'latin'" in re.sub(r'\s+', ' ', '\n'.join(messages))


def verify(cli, dist, wasm=None, keep=None):
    expected_path = FIXTURES / 'expected.json'
    expected = json.loads(expected_path.read_bytes())
    entry = FIXTURES / expected['entry']['file']
    if sha(entry) != expected['entry']['sha256']:
        raise ValueError('The unchanged paragraph input differs from its frozen source')
    for relative, wanted in expected['reference']['sources'].items():
        if sha(dist / relative) != wanted:
            raise ValueError('An original dependency differs from its frozen source: ' + relative)
    report = dict(schema=1, nativeSHA256=sha(cli), wasmSHA256=sha(wasm) if wasm else None,
                  frozenExpectationsSHA256=sha(expected_path), entrySHA256=sha(entry),
                  fullDocumentCases=1, cases=[], boundaries=[])
    with TemporaryDirectory(prefix='baren-lipsum-') as temporary, reference_runtime(dist, bundled_fonts=False) as runtime:
        directory = keep or Path(temporary)
        directory.mkdir(parents=True, exist_ok=True)
        runtime[1]['max_print_line'] = '4096'
        comparison = check(entry, cli, dist, runtime, directory / 'physical', 'computer-modern', passes=2)
        row = dict(case=entry.stem, output=comparison, referenceCompleted=False,
                   nativeCompleted=False, wasmCompared=wasm is not None, allChecksPass=False)
        reference_file = directory / 'physical/reference-pages.json'
        if reference_file.is_file():
            reference = physical_summary(json.loads(reference_file.read_bytes()))
            reference_log = (directory / 'physical/oracle' / (entry.stem + '.log')).read_text(errors='replace')
            row.update(referenceCompleted=True, reference=reference,
                       referenceMatchesFrozen=reference == expected['referenceDocument'],
                       referenceWarningMatchesFrozen=latin_warning([reference_log]) == expected['unknownLatinWarning'])
        reference_files = comparison.get('referenceFiles', {})
        row['referenceDependenciesUnchanged'] = all(
            reference_files.get('texmf/' + name) == expected['reference']['sources'][name]
            for name in expected['requiredRuntimeSources'])
        row['stagedInputUnchanged'] = comparison.get('sourceFiles') == {
            expected['entry']['file']: expected['entry']['sha256']}
        if comparison['status'] in ('exact', 'different'):
            output = directory / 'physical/out'
            document = json.loads((output / 'pages.json').read_bytes())
            auxiliary = json.loads((output / 'current/auxiliary.json').read_bytes())
            actual = physical_summary(document)
            row.update(nativeCompleted=True, native=actual, nativeAuxiliaryStatus=auxiliary['status'],
                       nativeAuxiliaryPasses=auxiliary['passes'],
                       nativeAuxiliaryStable=auxiliary['status'] == 'stable' and not auxiliary['unresolved'],
                       nativeAuxiliaryComplete=(auxiliary['status'] in ('singlePass', 'stable')
                           and not auxiliary['unresolved'] and not auxiliary.get('unstableFiles')),
                       nativeAuxiliaryUnresolved=auxiliary['unresolved'],
                       nativeAuxiliaryFileCount=len(auxiliary['files']),
                       nativeParagraphMatchesFrozen=(
                           actual['paragraphLettersSHA256'] == expected['referenceDocument']['paragraphLettersSHA256']
                           and actual['paragraphLetterCount'] == expected['referenceDocument']['paragraphLetterCount']
                           and actual['paragraphBeginsCorrectly'] and actual['paragraphEndsCorrectly']),
                       nativePhysicalMatchesFrozen=actual['physicalSHA256'] == expected['referenceDocument']['physicalSHA256'],
                       nativeWarningMatchesFrozen=latin_warning(document['messages']) == expected['unknownLatinWarning'])
            capture = subprocess.run([str(cli), 'project', str(entry), '--texmf', str(dist),
                                      '--font-profile', 'computer-modern', '--max-passes', '2'],
                                     capture_output=True, timeout=45, check=True)
            request = json.loads(capture.stdout)
            (directory / 'project.json').write_bytes(capture.stdout)
            row['portableEntryUnchanged'] = hashlib.sha256(captured_bytes(request, request['entry'])).hexdigest() == expected['entry']['sha256']
            dependencies = captured_dependencies(request, expected, document)
            row['capturedDependencies'] = dependencies
            row['nativeDependenciesUnchanged'] = all(
                len(values) == 1 and all(values[0][field] for field in
                    ('matchesPinnedSource', 'readFromDistribution', 'presentInDocumentInputs'))
                for values in dependencies.values())
            if wasm:
                run = subprocess.run(['node', str(ROOT / 'Tools/run_wasm.cjs'), '--full',
                                      str(directory / 'project.json'), str(wasm)],
                                     capture_output=True, text=True, timeout=60)
                row.update(wasmExit=run.returncode, wasmDiagnostic=run.stderr.strip())
                if run.returncode == 0:
                    portable = json.loads(run.stdout)
                    (directory / 'wasm-result.json').write_text(run.stdout)
                    row['wasmDocumentAndAuxiliaryEqual'] = portable['document'] == document and portable['auxiliary'] == auxiliary
                    row['wasm'] = physical_summary(portable['document'])
                else:
                    row['wasmDocumentAndAuxiliaryEqual'] = False
            row['allChecksPass'] = all(row.get(field, False) for field in (
                'referenceMatchesFrozen', 'referenceWarningMatchesFrozen', 'referenceDependenciesUnchanged',
                'stagedInputUnchanged', 'nativeAuxiliaryComplete', 'nativeParagraphMatchesFrozen',
                'nativePhysicalMatchesFrozen', 'nativeWarningMatchesFrozen', 'portableEntryUnchanged',
                'nativeDependenciesUnchanged')) and comparison['status'] == 'exact' and row.get('wasmDocumentAndAuxiliaryEqual', True)
        report['cases'].append(row)
    report['originalInputsUnchanged'] = sha(entry) == expected['entry']['sha256'] and all(
        sha(dist / name) == wanted for name, wanted in expected['reference']['sources'].items())
    report['allChecksPass'] = report['originalInputsUnchanged'] and all(row['allChecksPass'] for row in report['cases'])
    report['scope'] = ('One byte-identical article document invoking lipsum[1], with the original lipsum package, '
                       'l3keys2e package, and lipsum.ltd.tex data. The reference format uses English patterns and '
                       'preserves the original unavailable-Latin warning. Full paragraph content, physical DVI fields, '
                       'input identity, auxiliary completion and raw status, and native/Wasm equality are independent checks. '
                       'Other paragraph ranges, sentence selection, package options, PDF output, and arbitrary documents are not inferred.')
    return report


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--cli', required=True, type=Path)
    parser.add_argument('--texmf-dist', type=Path, default=Path('/usr/share/texlive/texmf-dist'))
    parser.add_argument('--wasm', type=Path)
    parser.add_argument('--keep', type=Path, help='New directory for original DVI, captured project, and both outputs')
    args = parser.parse_args()
    try:
        result = verify(args.cli.resolve(), args.texmf_dist.resolve(), args.wasm.resolve() if args.wasm else None,
                        args.keep.resolve() if args.keep else None)
        print(json.dumps(result, indent=2))
        raise SystemExit(0 if result['allChecksPass'] else 1)
    except (OSError, ValueError, KeyError, subprocess.SubprocessError) as error:
        print(json.dumps(dict(schema=1, allChecksPass=False, status='verification_failed', diagnostic=str(error)), indent=2))
        raise SystemExit(2)
