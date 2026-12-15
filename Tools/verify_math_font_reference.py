#!/usr/bin/env python3
"""Verify retained original-LaTeX math observations without rendering DVI.

Format note: this tool measures the virtual font slots and list geometry that
TeX itself shipped. A positive receipt does not expand virtual fonts, load
outlines, certify embedding rights, or add support to any Baren output path.
"""
import argparse
from collections import Counter
import hashlib
import json
from pathlib import Path, PurePosixPath
import re
import sys

from dvi_import import DVIError, Importer, MAX_INPUT, read_limited

SCHEMA = 'baren-original-math-font-reference-v1'
FIXTURES = Path(__file__).resolve().parents[1] / 'Tests/Fixtures/mathptmx-reference'
FONT = re.compile(r'[A-Za-z0-9_.-]{1,100}')
CASE = re.compile(r'[a-z][a-zA-Z0-9-]{0,63}')
SHA256 = re.compile(r'[0-9a-f]{64}')
TRACE = re.compile(rb'^(?:F[0-3]|WIDTH0|MUSKIPS|BOX[A-Z]+)=')
METRIC_LIMIT = 32767 * 4 + 512


class ReferenceError(ValueError):
    """A required provenance or measurement check failed."""


def digest(data):
    return hashlib.sha256(data).hexdigest()


def canonical_digest(value):
    return digest(json.dumps(value, sort_keys=True, separators=(',', ':')).encode('ascii'))


def require(ok, reason):
    if not ok:
        raise ReferenceError(reason)


def exact_file(root, name):
    value = PurePosixPath(name)
    require(value.parts and value.as_posix() == name and not value.is_absolute()
            and '..' not in value.parts and '\\' not in name,
            'Invalid relative reference path: ' + name)
    path = (root / Path(*value.parts)).resolve(strict=True)
    require(path.is_relative_to(root) and path.is_file(), 'Reference path is not an in-tree file: ' + name)
    return path


def pinned_file(root, name, sha256, maximum):
    require(isinstance(sha256, str) and SHA256.fullmatch(sha256), 'Invalid reference hash for: ' + name)
    raw = read_limited(exact_file(root, name), maximum)
    require(digest(raw) == sha256, 'Reference file digest differs: ' + name)
    return raw


def pinned_metric(texmf, name, pin):
    require(isinstance(name, str) and FONT.fullmatch(name) and '..' not in name,
            'Invalid pinned original TFM name')
    require(isinstance(pin, list) and len(pin) == 2 and isinstance(pin[0], str),
            'Invalid pinned original TFM entry: ' + name)
    path, sha256 = pin
    require(PurePosixPath(path).name == name + '.tfm', 'Pinned metric filename differs: ' + name)
    try:
        return pinned_file(texmf, path, sha256, METRIC_LIMIT)
    except FileNotFoundError as exc:
        raise ReferenceError('Missing pinned original TFM: ' + name) from exc


def distinct_entries(pairs):
    rows = dict(pairs)
    require(len(rows) == len(pairs), 'Duplicate reference manifest key')
    return rows


class OriginalMathDVI(Importer):
    def __init__(self, data, texmf, metrics):
        # This is DVI-relative geometry, not a PageDocument or physical media.
        super().__init__(data, texmf, (65536, 65536), (0, 0))
        self.pins = metrics

    def font_data(self, area, raw_name):
        name = raw_name.decode('ascii', errors='replace')
        if area or not FONT.fullmatch(name) or '..' in name:
            self.reject('Unrecognized local TFM name in math reference')
        if name not in self.pins:
            self.reject('No pinned original TFM: ' + name)
        return pinned_metric(self.tfm_dir, name, self.pins[name])

    def special(self, payload):
        # This exact declaration was present in the genuine LaTeX fixtures.
        # Its inherited implementation records a message, not a painted mark.
        # Do not admit the inherited empty-special-to-rule representation:
        # it adds an item to paintOrder and is outside this numerical profile.
        if payload != b'header=l3backend-dvips.pro':
            self.reject('unrecognized DVI special in the math reference profile')
        super().special(payload)

    def glyph_record(self, font, code, x, y, width):
        # No slot-to-Unicode guess and no VF driver execution.
        return [font.name.decode('ascii'), code, font.size, x, y, width]


def measure(data, texmf, metrics):
    reader = OriginalMathDVI(data, texmf.resolve(), metrics)
    pages = reader.run()
    require(bool(pages), 'Original math reference has no DVI pages')
    # Only the preserved paint order, typed rules, and exact glyph geometry
    # are compared. No accidental media or renderer state enters the hash.
    geometry = [{k: page[k] for k in ('runs', 'rules', 'paintOrder')} for page in pages]
    used = Counter((run[0], run[2]) for page in geometry for run in page['runs'])
    return {'virtualGeometrySHA256': canonical_digest(geometry),
            'glyphsPerPage': [len(page['runs']) for page in geometry],
            'rulesPerPage': [len(page['rules']) for page in geometry],
            'sizesAndGlyphCounts': [[font, size, count] for (font, size), count in sorted(used.items())],
            'observedTFMs': sorted(key.decode('ascii') for key in reader.metrics)}


def observe_case(case, spec, fixture, retained, texmf, metrics):
    require(CASE.fullmatch(case), 'Invalid reference case name: ' + case)
    source = spec['sourceSHA256']
    pinned_file(fixture, case + '.tex', source, 65536)
    prefix = case + '/reference/'
    pinned_file(retained, prefix + 'main.tex', source, 65536)
    data = pinned_file(retained, prefix + 'main.dvi', spec['dviSHA256'], MAX_INPUT)
    log = read_limited(exact_file(retained, prefix + 'stdout'), 1 << 20)
    semantic = [l.decode('ascii') for l in log.splitlines() if TRACE.match(l)]
    require(semantic == spec['semanticTrace'], 'Original math register/box trace differs: ' + case)
    geometry = measure(data, texmf, metrics)
    require(geometry == spec['geometry'], 'Original math DVI measurement differs: ' + case)
    return geometry


def verify(fixtures, retained, texmf):
    fixtures, retained, texmf = (p.resolve() for p in (fixtures, retained, texmf))
    manifest = json.loads(read_limited(exact_file(fixtures, 'reference.json'), 65536),
                          object_pairs_hook=distinct_entries)
    require(isinstance(manifest, dict) and manifest.get('format') == SCHEMA
            and all(isinstance(manifest.get(k), dict) for k in
                    ('declaredReferenceBindings', 'texmfSources', 'metrics', 'cases'))
            and bool(manifest['cases']), 'Invalid reference manifest format or cases')
    for source, sha256 in manifest['texmfSources'].items():
        pinned_file(texmf, source, sha256, 1 << 20)
    # The loaded NFSS registers can mention a font without using it on a
    # shipped DVI page. Validate every declared pin, not only DVI font_defs.
    for name, pin in manifest['metrics'].items():
        pinned_metric(texmf, name, pin)
    results = {case: observe_case(case, spec, fixtures, retained, texmf, manifest['metrics'])
               for case, spec in sorted(manifest['cases'].items())}
    return {'scope': 'original LaTeX numerical observation only', 'rendererVerified': False,
            'declaredReferenceBindings': manifest['declaredReferenceBindings'],
            'referenceBindingsVerified': False, 'cases': results}


def main(argv=None):
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument('--fixtures', type=Path, default=FIXTURES)
    p.add_argument('--retained', type=Path, required=True)
    p.add_argument('--texmf-dist', type=Path, required=True)
    args = p.parse_args(argv)
    try:
        print(json.dumps(verify(args.fixtures, args.retained, args.texmf_dist), indent=2))
    except (ValueError, OSError, KeyError, TypeError) as exc:
        print(f'baren-original-math: {exc}', file=sys.stderr)
        return 1
    return 0


if __name__ == '__main__':
    raise SystemExit(main())
