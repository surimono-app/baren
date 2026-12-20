#!/usr/bin/env python3
r"""Replay the ten horizontal upLaTeX fixtures against locked DVI observations.

Supply a flat directory containing the text dependencies listed in
Tests/Fixtures/jlreq-reference.json. Do not substitute a local TeX installation
with different hashes. The kernel option selects the upstream reference and
its recorded files, not a format for Baren. For example:

  python3 Tools/verify_jlreq.py --resources DIR --kernel 2024-11-01 \
    --class-date 2024-10-04 --native .build/release/baren-wasm --wasm baren.wasm

The references come from two uptex -fmt=uplatex -no-shell-escape passes over each fixture
as main.tex, followed by updvitype. The font metric hashes describe the
reference engine. Only the text inputs are sent to Baren. The Reader run is
additional and checks parity, not equivalence to the original page layout.

Reference preparation uses the second pass. For auxiliary SHA-256, remove
only the exact first line "\relax \n" and final "\gdef \@abspage@last{N}\n"
(N is the DVI page count). Hash the remaining bytes including all line ends.
Hash glyph and rule arrays with fingerprint() in zero-based page order.
A class-specific change overrides the corresponding reference fields only.
Run via unittest discovery with BAREN_TEST_JLREQ_ROOT containing subdirectories
KERNEL/CLASS-DATE/ and BAREN_TEST_JLREQ_NATIVE / BAREN_TEST_JLREQ_WASM set
to the respective native JSON executable and real WASI module. Set
BAREN_TEST_JLREQ_ALL_CLASSES=1 to include the unsupported 2026 class.
This reports unsupported commands as errors and exits unsuccessfully.
"""
import argparse
import hashlib
import json
import os
from pathlib import Path
import re
import subprocess
import sys
import tempfile

ROOT = Path(__file__).resolve().parents[1]
REFERENCE = ROOT / 'Tests/Fixtures/jlreq-reference.json'
READER = dict(paperWidthMM=148, paperHeightMM=210, textScalePercent=120,
              marginsMM=dict(top=13.2, right=14.4, bottom=15.1, left=11.6))


def digest(data):
    return hashlib.sha256(data).hexdigest()


def fingerprint(rows):
    return digest(json.dumps(rows, ensure_ascii=False, separators=(',', ':')).encode())


def checked_file(path, expected):
    data = path.read_bytes()
    if digest(data) != expected:
        raise ValueError(f'{path.name} SHA-256 mismatch (expected {expected}, got {digest(data)})')
    return data.decode('utf-8')


def observation(response):
    """Preserve order, font names, slots, advances and integer sp coordinates."""
    doc = response['document']
    glyphs, rules, observations = [], [], {}
    for number, page in enumerate(doc['pages']):
        for run in page['runs']:
            japanese = run.get('japaneseFont')
            glyphs.append([number, japanese or run['texFont'], run['sizeSP'],
                           ord(run['text']) if japanese else run['texSlot'],
                           run['xSP'], run['ySP'], run['advanceSP']])
        for rule in page['rules']:
            rules.append([number, rule['xSP'], rule['ySP'], rule['widthSP'], rule['heightSP']])
    for message in doc['messages']:
        if message.startswith('BAREN-'):
            match = re.fullmatch(r'BAREN-([\w-]+)=(-?\d+|PASS|DIFFERENT)', message)
            if not match or match[1] in observations:
                raise ValueError(f'unexpected trace {message!r}')
            observations[match[1]] = match[2]
    # The two upstream-only bookkeeping lines were removed when generating
    # the reference hashes. Compare Baren's entire auxiliary file as is.
    aux = response['auxiliary']['files'].get('main.aux', '')
    return dict(pages=len(doc['pages']), glyphs=fingerprint(glyphs), rules=fingerprint(rules),
                observations=observations, auxiliary=digest(aux.encode()))


def project_files(manifest, directory, kernel, class_date):
    packages = manifest['kernels'][kernel]['files']
    classes = manifest['classes'][class_date]['files']
    return {name: checked_file(directory / name, checksum)
            for name, checksum in {**packages, **classes}.items()}


def execute(command, data=None):
    env = dict(os.environ, SOURCE_DATE_EPOCH='1735689600', FORCE_SOURCE_DATE='1', TZ='UTC')
    completed = subprocess.run(command, input=data, capture_output=True, env=env, timeout=90)
    if completed.returncode:
        error = completed.stderr or completed.stdout
        raise ValueError(error.decode(errors='replace')[:500])
    result = json.loads(completed.stdout)
    if result.get('ok') is not True:
        raise ValueError(str(result.get('error', 'invalid response')))
    return result


def check(args, project, expected, reader):
    data = json.dumps(project, ensure_ascii=False).encode()
    with tempfile.TemporaryDirectory() as temp:
        path = Path(temp) / 'project.json'
        path.write_bytes(data)
        native = execute([args.native], data)
        wasm = execute(['node', ROOT / 'Tools/run_wasm.cjs', '--full', path, args.wasm])
    if native != wasm:
        raise ValueError('Native/Wasm response mismatch')
    if (not native['document']['pages'] or native['auxiliary']['unresolved']
            or native['auxiliary']['status'] not in ('singlePass', 'stable')):
        raise ValueError('empty document, unstable output or unresolved references')
    if not reader:
        actual = observation(native)
        errors = {key: (expected[key], actual[key]) for key in expected if actual[key] != expected[key]}
        if errors:
            raise ValueError(f'upLaTeX mismatch {errors}')


def main():
    data = json.loads(REFERENCE.read_bytes())
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument('--kernel', choices=data['kernels'], required=True)
    parser.add_argument('--class-date', choices=data['classes'], required=True)
    for flag in ('resources', 'native', 'wasm'):
        parser.add_argument('--' + flag, type=Path, required=True)
    parser.add_argument('--reader', action='store_true', help='also check A5 at 120%')
    args = parser.parse_args()
    files = project_files(data, args.resources, args.kernel, args.class_date)
    failures = 0
    for name, case in data['fixtures'].items():
        source = checked_file(ROOT / case['source'], case['sha256'])
        names = data['commonInputs'] + case.get('extra', [])
        inputs = {key: files[key] for key in names}
        project = dict(entry='main.tex', files={'main.tex': source, **inputs},
                       engineProfile='uptex', fontProfile='computer-modern')
        expected = {**case['expected'], **case.get('changes', {}).get(args.class_date, {})}
        for mode in (['normal', 'reader'] if args.reader else ['normal']):
            if mode == 'reader':
                project['readerLayout'] = READER
            try:
                check(args, project, expected, mode == 'reader')
            except (KeyError, OSError, TypeError, ValueError, subprocess.TimeoutExpired) as error:
                print(f'FAIL {name} {mode} {error}', file=sys.stderr)
                failures += 1
            else:
                print(f'PASS {name} {mode}', flush=True)
    return int(failures != 0)


if __name__ == '__main__':
    sys.exit(main())
