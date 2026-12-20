"""Complete missing reexport expectations from retained original-engine DVI.

Only the original DVI, original paper-size log, unchanged source and pinned
metrics supply the document. Candidate Page IR is never an expectation input.
"""
import hashlib
import json
from pathlib import Path
import shutil

from compare_tex_document import PhysicalDVI, sha
from dvi_import import MAX_INPUT, read_limited
from serve_playground import PAPER


def require(condition, message):
    if not condition:
        raise ValueError(message)


def complete_original_documents(expected, report, fixtures, dist, work, missing_cases):
    """Return a new expectation map and the source of each added document.

    The caller explicitly identifies the finite cases with no stored physical
    document. Every retained document is reimported from original DVI and must
    equal the original-only JSON produced by the physical comparison helper.
    Existing frozen expectations remain byte-for-byte untouched on disk.
    """
    fixtures, dist, work = (Path(path).resolve() for path in (fixtures, dist, work))
    names = [row['case'] for row in report['cases']]
    require(len(names) == len(set(names)), 'Duplicate supported case in the original DVI observations')
    missing = set(missing_cases)
    require(missing <= set(names), 'A required original DVI observation is absent')
    require({name for name in names if 'referenceDocument' not in expected['cases'][name]} == missing,
            'The cases requiring an original DVI document differ from the declared finite set')
    require(report['frozenExpectationsSHA256'] == sha(fixtures / 'expected.json'),
            'The frozen expectation file changed after the original observations')
    reference = expected['reference']
    observed_format = {'profilePath': str(dist), 'formatSHA256': reference['formatSHA256']}
    require(str(dist) == reference['formatProfilePath'] and report.get('referenceFormat') == observed_format,
            'The original DVI observations use a different profile or format')
    executable = shutil.which('pdftex')
    require(executable is not None and sha(Path(executable)) == reference['executableSHA256'],
            'The original pdfTeX executable changed')
    for name, digest in reference['sources'].items():
        require(sha(dist / name) == digest, 'An original source dependency changed: ' + name)
    metrics = reference['metricFiles']
    for name, digest in metrics.items():
        require(sha(dist / name) == digest, 'An original font metric changed: ' + name)

    def resolve(name, extension):
        matches = [dist / path for path in metrics if Path(path).name == name + '.' + extension]
        require(len(matches) <= 1, 'Ambiguous pinned original DVI resource: ' + name + '.' + extension)
        if matches:
            return matches[0]
        unpinned = list((dist / 'fonts' / extension).glob('**/' + name + '.' + extension))
        require(not unpinned, 'Original DVI requires an unpinned resource: ' + name + '.' + extension)
        return None

    cases = dict(expected['cases'])
    evidence = []
    for row in report['cases']:
        name = row['case']
        if name not in missing:
            continue
        frozen = cases[name]
        require(row.get('referenceMatchesFrozen') is True and row['reference']['exit'] == 0
                and row['reference'] == {key: frozen[key] for key in ('exit', 'trace', 'errors')},
                'The original observation does not match its frozen successful trace: ' + name)
        source = fixtures / name
        physical = work / Path(name).stem / 'physical'
        oracle = physical / 'oracle'
        original_source = oracle / Path(name).name
        require(sha(source) == frozen['sha256'] and original_source.read_bytes() == source.read_bytes(),
                'The original DVI input differs from the frozen source: ' + name)
        console = oracle / 'console.txt'
        papers = [tuple(map(int, pair)) for pair in PAPER.findall(console.read_bytes())]
        require(papers and all(width > 0 and height > 0 for width, height in papers),
                'The original DVI paper-size observation is absent or invalid: ' + name)
        dvi = oracle / (Path(name).stem + '.dvi')
        importer = PhysicalDVI(read_limited(dvi, MAX_INPUT), papers[0], resolve, page_media=papers)
        document = {'pages': importer.run()}
        if importer.document_view is not None:
            document['documentView'] = importer.document_view
        if importer.catalog_puts:
            document['dviCatalogPuts'] = importer.catalog_puts
        if importer.empty_catalog_put_pages:
            document['dviEmptyCatalogPuts'] = importer.empty_catalog_put_pages
        require(len(document['pages']) == len(papers), 'Original paper-size and DVI page counts differ: ' + name)
        for page, (width, height) in zip(document['pages'], papers):
            page.update(widthSP=width, heightSP=height)
        retained = physical / 'reference-pages.json'
        require(document == json.loads(retained.read_bytes()),
                'The retained original document differs from reimported original DVI: ' + name)
        cases[name] = {**frozen, 'referenceDocument': document}
        evidence.append({'case': name, 'sourceSHA256': frozen['sha256'], 'originalDVI_SHA256': sha(dvi),
            'originalConsoleSHA256': sha(console), 'originalPaperSizesSP': [list(pair) for pair in papers],
            'retainedOriginalDocumentSHA256': sha(retained),
            'importedOriginalDocumentSHA256': hashlib.sha256(json.dumps(document, sort_keys=True,
                separators=(',', ':')).encode('utf-8')).hexdigest(),
            'referenceFormat': observed_format, 'referenceExecutableSHA256': reference['executableSHA256'],
            'usedOriginalMetrics': {name: {'file': path.relative_to(dist).as_posix(), 'sha256': sha(path)}
                                    for name, path in sorted(importer.metric_paths.items())},
            'candidateDocumentUsedAsExpectation': False,
            'retainedOriginalDocumentMatchesDVI': True})
    return {**expected, 'cases': cases}, evidence
