#!/usr/bin/env python3
"""Check finite ordinary DVI RGB/gray precision against original driver output.

The logical binary32 operands, TeX placement, and physical PDF observations
are separate gates. DeviceGray color management and PDF quantization are not
silently accepted as exact sRGB equivalence.
"""
import argparse
import hashlib
import json
import math
from pathlib import Path
import re
import shutil
import struct
import subprocess
from tempfile import TemporaryDirectory

from compare_tex_document import ROOT, PhysicalDVI, paint_steps, sha
from dvi_paths import verify_vector_export
from serve_playground import reference_runtime
from verify_document_view import command
from verify_pdf_glyph_unicode import original_run
from verify_pgf_rgb_components import (layout, native_paint, original_paint,
    geometry_comparison, svg_colors)
from verify_pgf_text_box import DVIPS_ARGUMENTS, PAPER, compare_pdf
from verify_postscript_black import driver_environment

FIXTURES = ROOT / 'Tests/Fixtures/dvi-color-components'


def binary32(value):
    return struct.unpack('!f', struct.pack('!f', float(value)))[0]


def nominal_components(tokens):
    return [[[binary32(component) for component in color] for color in page] for page in tokens]


def observe_scalars(tokens):
    tokens = sorted(set(tokens))
    if not tokens or any(not re.fullmatch(r'(?:[0-9]+(?:\.[0-9]*)?|\.[0-9]+)', value)
                         or len(value) > 80 or not 0 <= float(value) <= 1 for value in tokens):
        raise ValueError('The scalar control accepts only finite decimal operands in [0,1]')
    program = ' '.join(value + ' ==' for value in tokens) + ' quit'
    process = subprocess.run(['gs', '-q', '-dNODISPLAY', '-dBATCH', '-c', program],
                             capture_output=True, text=True, timeout=15, check=True)
    lines = process.stdout.splitlines()
    if len(lines) != len(tokens):
        raise ValueError('The original scalar control returned an unexpected record count')
    rows = {token: {'ghostscriptPrinted': line, 'binary32': binary32(line),
                   'inputBinary32': binary32(token)} for token, line in zip(tokens, lines, strict=True)}
    if any(row['binary32'] != row['inputBinary32'] for row in rows.values()):
        raise ValueError('Decimal parsing differs from the observed Ghostscript binary32 value')
    return rows, hashlib.sha256(program.encode()).hexdigest()


class ColorLayoutDVI(PhysicalDVI):
    """Observe original glyph/rule positions and ordinary-color special bytes.

    The actual PostScript renderer remains the independent oracle for PGF
    paths, saved graphics state, and physical PDF colors.
    """
    def __init__(self, path, dist):
        def resolve(name, extension):
            return next(dist.glob('fonts/' + extension + '/**/' + name + '.' + extension), None)
        super().__init__(path.read_bytes(), PAPER, resolve)
        self.payloads = []
        self.nominal = [0.0, 0.0, 0.0]
        self.saved_nominal = []
        self.physical_nominal = self.nominal

    def begin(self):
        self.physical_nominal = self.nominal
        super().begin()

    def special(self, payload):
        words = payload.split()
        if words[:1] == [b'color']:
            self.payloads.append({'page': len(self.pages) + 1, 'payload': payload.decode('ascii')})
            parts = words[1:]
            if parts == [b'pop']:
                # dvips retains its final global color on an extra pop.
                # The product's stricter empty-pop boundary is a separate
                # contract and is not silently expanded by this oracle.
                if self.saved_nominal:
                    self.nominal = self.saved_nominal.pop()
            else:
                push = parts[:1] == [b'push']
                spec = parts[1:] if push else parts
                names = {b'Black': [0, 0, 0], b'White': [1, 1, 1], b'Red': [1, 0, 0],
                         b'Green': [0, 1, 0], b'Blue': [0, 0, 1]}
                if len(spec) == 1 and spec[0] in names:
                    values = names[spec[0]]
                elif spec[:1] == [b'gray'] and len(spec) == 2:
                    values = [binary32(spec[1])] * 3
                elif spec[:1] == [b'rgb'] and len(spec) == 4:
                    values = [binary32(v) for v in spec[1:]]
                else:
                    self.reject('original fixture is outside the finite RGB/gray observer')
                if push:
                    self.saved_nominal.append(self.nominal)
                else:
                    # The original driver warns and discards local history
                    # when a global assignment occurs inside nested colors.
                    self.saved_nominal = []
                self.nominal = values
            self.physical_nominal = self.nominal
            self.ink = projected_packed(self.nominal)
            return
        if len(words) == 5 and words[0] == b'ps:' and words[-1] == b'setrgbcolor':
            if not all(re.fullmatch(rb'(?:0|1|0?\.[0-9]{1,16}|1\.0{1,16})', token)
                       for token in words[1:4]):
                self.reject('unexpected raw PostScript in color fixture')
            self.physical_nominal = [binary32(token) for token in words[1:4]]
            return
        if words == [b'ps:', b'0', b'setgray']:
            self.physical_nominal = [0.0, 0.0, 0.0]
            return
        # Prolog definitions have no TeX dimensions. Their complete effect is
        # executed by the independent dvips/Ghostscript paint pass below.
        if payload.startswith(b'!') or payload.strip() == b'ps:' or payload.strip().startswith(b'ps::'):
            return
        super().special(payload)

    def mark(self, kind, mark):
        mark['oracleNominalRGB'] = list(self.physical_nominal)
        super().mark(kind, mark)


def color_rows(pages):
    return [[page['runs' if step['kind'] == 'run' else 'rules'][step['index']]['oracleNominalRGB']
             for step in paint_steps(page)] for page in pages]


def nominal_postscript_paint(postscript, directory, physical):
    # Instrument a separate original-driver run before PDF color conversion.
    # Each wrapper observes currentrgbcolor and then calls the original paint
    # operator with exactly the original operand stack. The uninstrumented
    # PDF above remains the independent geometry/order/color observation.
    trace = ROOT / 'Tools/dvi_color_nominal_trace.ps'
    process = subprocess.run(['gs', '-q', '-dNODISPLAY', '-dBATCH', '-dSAFER',
                              '-f', str(trace), '-f', str(postscript)],
                             capture_output=True, text=True, timeout=60, check=True)
    (directory / 'nominal-ink.txt').write_text(process.stdout)
    flat = []
    for line in process.stdout.splitlines():
        match = re.fullmatch(r'BAREN-INK:(run|paint):([0-9]+):\[([^]]+)\]', line)
        if not match:
            raise ValueError('Unexpected original-driver paint trace: ' + line)
        kind, count, components = match.groups()
        color = [binary32(number) for number in components.split()]
        if len(color) != 3 or any(not math.isfinite(x) or not 0 <= x <= 1 for x in color):
            raise ValueError('Unexpected original-driver RGB components')
        flat.extend({'kind': kind, 'rgb': color} for _ in range(int(count)))
    expected = [item for page in physical for item in page]
    if len(flat) != len(expected) or any((a['kind'] == 'run') != (b['kind'] == 'run')
                                        for a,b in zip(flat,expected,strict=True)):
        raise ValueError('Instrumented original paint order differs from uninstrumented PDF')
    pages, offset = [], 0
    for page in physical:
        pages.append(flat[offset:offset + len(page)])
        offset += len(page)
    return pages, hashlib.sha256(process.stdout.encode()).hexdigest()


def direct_pdf_control(path):
    """Record the real direct-PDF driver separately, including filled rules."""
    import fitz
    result = []
    with fitz.open(path) as document:
        for page in document:
            paint = []
            for span in page.get_texttrace():
                for char in span['chars']:
                    paint.append((span['seqno'], {'kind': 'glyph', 'unicode': char[0],
                        'positionBP': list(char[2]), 'direction': list(span['dir']),
                        'components': list(span['color'])}))
            for drawing in page.get_drawings():
                paint.append((drawing['seqno'], {'kind': 'drawing', 'type': drawing['type'],
                    'boundsBP': list(drawing['rect']), 'strokeComponents': drawing['color'],
                    'fillComponents': drawing['fill'], 'widthBP': drawing['width']}))
            result.append({'mediaBoxBP': list(page.mediabox),
                          'paint': [row for _, row in sorted(paint, key=lambda pair: pair[0])]})
    # Normalize PyMuPDF tuples so the serialized and replayed values compare.
    return json.loads(json.dumps(result))


def observe(source, runtime, driver_env, dist, directory, *, direct=False, trace_prefix=None):
    run = original_run(source, 'dvi', runtime, directory / 'dvi')
    if run['exit']:
        raise ValueError('Original DVI input failed: ' + source.name)
    dvi = directory / 'dvi/main.dvi'
    importer = ColorLayoutDVI(dvi, dist)
    pages = importer.run()
    ps, pdf = directory / 'printed.ps', directory / 'printed.pdf'
    command(['dvips', *DVIPS_ARGUMENTS, '-o', ps, dvi], directory, 'dvips', driver_env)
    command(['ps2pdf', '-dSAFER', '-dAutoRotatePages=/None', ps, pdf], directory, 'ghostscript')
    import fitz
    with fitz.open(pdf) as document:
        media = [list(page.mediabox) for page in document]
    physical = original_paint(pdf)
    nominal, trace_sha = nominal_postscript_paint(ps, directory, physical)
    result = {'layout': layout(pages), 'paint': physical, 'mediaBoxesBP': media,
              'dviSHA256': sha(dvi), 'colorSpecials': importer.payloads,
              'ordinaryDVINominalGlyphAndRuleColors': color_rows(pages),
              'nominalPostScriptPaint': nominal, 'nominalTraceSHA256': trace_sha}
    stderr = (directory / 'dvips.stderr').read_text()
    result['driverDiagnostics'] = [line for line in stderr.splitlines()
                                   if line.startswith(("You've mistakenly", 'on page '))]
    if trace_prefix:
        result['trace'] = [line for line in (directory / 'dvi/console.txt').read_text().splitlines()
                           if line.startswith(trace_prefix)]
    if direct:
        direct_run = original_run(source, 'pdf', runtime, directory / 'direct-pdf')
        if direct_run['exit']:
            raise ValueError('Original direct-PDF control failed: ' + source.name)
        result['directPDFControl'] = direct_pdf_control(directory / 'direct-pdf/main.pdf')
    return result


def projected_packed(color):
    return sum(math.floor(channel * 255 + 0.5) << shift for channel, shift in zip(color, (16, 8, 0), strict=True))


def validated_native_paint(document):
    """Reject malformed or omitted paint data before the physical comparison.

    The shared comparison deliberately handles multiple finite families and
    pairs coordinates with zip. This family therefore verifies coordinate
    shape, integer units and complete paint indexing before using it.
    """
    if not isinstance(document.get('pages'), list) or not document['pages']:
        raise ValueError('Expected at least one finite color-probe page')
    for page in document['pages']:
        if any(type(page.get(key)) is not int for key in ('widthSP', 'heightSP')):
            raise ValueError('Page dimensions must be integer scaled points')
        groups = {'run': page['runs'], 'rule': page['rules'], 'path': page.get('paths', [])}
        if any(not isinstance(items, list) for items in groups.values()):
            raise ValueError('Expected native paint arrays')
        expected = {(kind, index) for kind, items in groups.items() for index in range(len(items))}
        seen = set()
        for step in paint_steps(page):
            kind, index = step['kind'], step['index']
            key = (kind, index)
            if type(index) is not int or key not in expected or key in seen:
                raise ValueError('Paint order has an invalid or repeated index')
            seen.add(key)
        if seen != expected:
            raise ValueError('Paint order omits native paint data')
        for kind, items in groups.items():
            dimensions = {'run': ('xSP', 'ySP', 'sizeSP', 'advanceSP'),
                          'rule': ('xSP', 'ySP', 'widthSP', 'heightSP'),
                          'path': ('widthSP',)}[kind]
            for item in items:
                if any(type(item.get(key)) is not int for key in dimensions):
                    raise ValueError('Paint coordinates must be integer scaled points')
                packed_key, precise_key = ('rgb', 'rgbComponents') if kind == 'path' else ('fillRGB', 'fillRGBComponents')
                if packed_key in item and (type(item[packed_key]) is not int or not 0 <= item[packed_key] <= 0xffffff):
                    raise ValueError('Packed paint color must be an unsigned 24-bit integer')
                if precise_key in item:
                    color = item[precise_key]
                    if (not isinstance(color, list) or len(color) != 3 or
                            any(type(value) not in (int, float) or not math.isfinite(value)
                                or not 0 <= value <= 1 for value in color)):
                        raise ValueError('Precise paint color must have three finite RGB components')
                if kind == 'path':
                    segments = item['segments']
                    if ([segment['kind'] for segment in segments] != ['move', 'line'] or
                            any(not isinstance(segment['pointsSP'], list) or len(segment['pointsSP']) != 2
                                or any(type(value) is not int for value in segment['pointsSP'])
                                for segment in segments)):
                        raise ValueError('Expected a finite move/line path with two coordinates per segment')
    return native_paint(document)


def named_paint_group_checks(groups, native_layout, original_layout, painted, expected_colors):
    """Keep body and running page-style color/position results separate."""
    if len(groups) != len(original_layout) or len(groups) != len(expected_colors):
        raise ValueError('Frozen named paint groups have the wrong page count')

    def marks(page):
        return [{'kind': step['kind'], **page[{'run': 'runs', 'rule': 'rules'}[step['kind']]][step['index']]}
                for step in page['paintOrder']]

    checks = []
    for page_index, named in enumerate(groups):
        reference_marks = marks(original_layout[page_index])
        actual_marks = marks(native_layout[page_index]) if page_index < len(native_layout) else []
        colors = [item['rgb'] for item in painted[page_index]] if page_index < len(painted) else []
        indices = [index for group in named for index in group['paintIndices']]
        if (not named or len({group['name'] for group in named}) != len(named)
                or any(not group['paintIndices'] for group in named)
                or any(type(index) is not int for index in indices)
                or sorted(indices) != list(range(len(reference_marks)))):
            raise ValueError('Frozen named paint groups must cover each paint element once')
        for group in named:
            selected = group['paintIndices']
            nominal = [expected_colors[page_index][index] for index in selected]
            actual_colors = [colors[index] for index in selected] if all(index < len(colors) for index in selected) else None
            exact_layout = (all(index < len(actual_marks) for index in selected)
                            and [actual_marks[index] for index in selected] == [reference_marks[index] for index in selected])
            checks.append({'page': page_index + 1, 'group': group['name'], 'paintedElements': len(selected),
                'expectedNominalComponents': nominal, 'observedNominalComponents': actual_colors,
                'nominalComponentsEqual': actual_colors == nominal, 'originalDVILayoutEqual': exact_layout})
    return checks


def verify(cli, dist, driver_dist, wasm=None, keep=None):
    import fitz
    frozen = json.loads((FIXTURES / 'expected.json').read_bytes())
    reference = frozen['reference']
    if str(dist) != reference['formatProfilePath'] or fitz.VersionBind != reference['pdfObservationPyMuPDFVersion']:
        raise ValueError('The original profile namespace or PDF observer changed')
    if not frozen['cases'] or set(frozen['cases']) != {p.name for p in FIXTURES.glob('*.tex')}:
        raise ValueError('The finite fixture set changed')
    for key, root in [('inputs', dist), ('driverPrologs', driver_dist)]:
        for name, digest in reference[key].items():
            if sha(root / name) != digest:
                raise ValueError('Original dependency changed: ' + name)
    for name, digest in reference['executables'].items():
        path = shutil.which(name)
        if not path or sha(Path(path)) != digest:
            raise ValueError('Original executable changed: ' + name)
    if sha(ROOT / 'Tools/dvi_color_nominal_trace.ps') != reference['nominalTraceProgramSHA256']:
        raise ValueError('The original nominal-paint observer changed')
    if sha(ROOT / 'Notices/PGF-standard-prologs.json') != reference['pgfStandardPrologsSHA256']:
        raise ValueError('The fixed PGF declarations changed')
    scalar_rows, scalar_program_sha = observe_scalars(reference['scalarObservation'])
    if scalar_rows != reference['scalarObservation'] or scalar_program_sha != reference['scalarObservationProgramSHA256']:
        raise ValueError('The independent Ghostscript scalar observation changed')
    for expected in frozen['cases'].values():
        observed = [[paint['rgb'] for paint in page] for page in expected['observation']['nominalPostScriptPaint']]
        if observed != expected['nominalComponents']:
            raise ValueError('Frozen nominal components do not match the original driver trace')
        if expected['dviExportExpected'] and observed != expected['observation']['ordinaryDVINominalGlyphAndRuleColors']:
            raise ValueError('Ordinary DVI colors differ from the original driver trace')
    rows, boundaries, seed = [], [], None
    with TemporaryDirectory(prefix='baren-dvi-rgb-') as temporary, reference_runtime(dist, bundled_fonts=False) as runtime:
        work = keep or Path(temporary)
        work.mkdir(parents=True, exist_ok=True)
        if sha(Path(runtime[1]['TEXFORMATS']) / 'pdflatex.fmt') != reference['formatSHA256']:
            raise ValueError('Original format changed')
        driver_env = driver_environment(runtime[1], dist, driver_dist)
        for name, expected in frozen['cases'].items():
            source, directory = FIXTURES / name, work / Path(name).stem
            if sha(source) != expected['sha256']:
                raise ValueError('Finite input changed: ' + name)
            original = observe(source, runtime, driver_env, dist, directory / 'reference',
                               direct=expected['directPDFControl'], trace_prefix=expected.get('tracePrefix'))
            row = {'case': name, 'referenceMatchesFrozen': original == expected['observation']}
            output = directory / 'native'
            options = ['--texmf', str(dist), '--latex-engine', 'latex', '--font-profile', 'computer-modern']
            emits = 'json,html,dvi'
            native = subprocess.run([str(cli), 'build', str(source), *options, '--emit', emits, '-o', str(output)],
                                    capture_output=True, text=True, timeout=90)
            row['nativeExit'] = native.returncode
            if expected.get('productBoundary'):
                reason = expected['productBoundary']
                row.update(compatibility='unsupported-original-warning-recovery',
                           nativeDiagnostic=native.stderr.strip(),
                           nativeMatchesExpected=native.returncode == 1 and reason in native.stderr)
                if wasm:
                    if seed is None:
                        raise ValueError('A supported request must precede a boundary input')
                    request = json.loads(json.dumps(seed))
                    previous = request['entry']
                    for key in ('files', 'byteFiles', 'origins'):
                        request.get(key, {}).pop(previous, None)
                    request['entry'] = name
                    request['files'][name] = source.read_text()
                    request.setdefault('origins', {})[name] = name
                    packet = directory / 'project.json'
                    packet.write_text(json.dumps(request))
                    response = subprocess.run(['node', str(ROOT / 'Tools/run_wasm.cjs'), '--full', str(packet), str(wasm)],
                                              capture_output=True, text=True, timeout=90)
                    diagnostic = response.stdout + response.stderr
                    row.update(wasmExit=response.returncode, wasmDiagnostic=diagnostic.strip(),
                               wasmMatchesExpected=response.returncode == 1 and reason in diagnostic)
                row['boundaryChecksPass'] = (row['referenceMatchesFrozen'] and row['nativeMatchesExpected']
                                             and row.get('wasmMatchesExpected', True))
                row['allChecksPass'] = row['boundaryChecksPass']
                boundaries.append(row)
                continue
            if native.returncode:
                rows.append(dict(row, nativeDiagnostic=native.stderr[-2400:], allChecksPass=False))
                continue
            document = json.loads((output / 'pages.json').read_bytes())
            painted = validated_native_paint(document)
            expected_colors = expected['nominalComponents']
            native_layout = layout(document['pages'])
            row['originalDVILayoutEqual'] = native_layout == original['layout']
            row['nominalComponentsEqual'] = [[item['rgb'] for item in page] for page in painted] == expected_colors
            if expected.get('tracePrefix'):
                row['nativeTrace'] = [line for message in document['messages'] for line in message.splitlines()
                                      if line.startswith(expected['tracePrefix'])]
                row['originalTraceEqual'] = row['nativeTrace'] == original['trace']
            if 'paintGroups' in expected:
                row['namedPaintGroups'] = named_paint_group_checks(expected['paintGroups'], native_layout,
                    original['layout'], painted, expected_colors)
                row['allNamedPaintGroupsPass'] = all(group['nominalComponentsEqual'] and group['originalDVILayoutEqual']
                                                    for group in row['namedPaintGroups'])
            packed = [[page[{'run':'runs','rule':'rules','path':'paths'}[step['kind']]][step['index']].get(
                       'rgb' if step['kind'] == 'path' else 'fillRGB', 0) for step in paint_steps(page)]
                      for page in document['pages']]
            row['packedProjectionEqual'] = packed == [[projected_packed(color) for color in page] for page in expected_colors]
            row['originalPhysicalPDFGatePass'], row['maximumPDFPositionErrorBP'] = compare_pdf(painted, original['paint'], 0.02)
            row['originalGeometryMatchesTolerance'], row['maximumPDFGeometryErrorBP'] = geometry_comparison(painted, original['paint'])
            row['originalRGBComponentsEqual'] = [[item['rgb'] for item in page] for page in painted] == [[item['rgb'] for item in page] for page in original['paint']]
            row['physicalMediaMatchesExpected'] = bool(original['mediaBoxesBP']) and all(box == [0, 0, 612, 792] for box in original['mediaBoxesBP'])
            row['paintedElements'] = sum(len(page) for page in painted)
            html = (output / 'index.html').read_text()
            embedded = re.search(r'<script type="application/json" id="baren-document">(.*?)</script>', html, re.S)
            row['htmlDocumentEqual'] = bool(embedded) and json.loads(embedded.group(1)) == document
            static = directory / 'static.html'
            subprocess.run(['node', str(ROOT / 'Tools/prerender.mjs'), str(output / 'index.html'), '-o', str(static)],
                           capture_output=True, timeout=90, check=True)
            svg = svg_colors(static.read_text())
            row['svgComponentsEqual'] = (len(svg) == len(painted) and all(len(a) == len(b) and
                all(kind == item['kind'] and max(abs(x-y) for x,y in zip(color,item['rgb'],strict=True)) <= 1e-15
                    for (kind,color),item in zip(a,b,strict=True)) for a,b in zip(svg,painted,strict=True)))
            if expected['dviExportExpected']:
                exported = ColorLayoutDVI(output / 'current/document.dvi', dist)
                exported_pages = exported.run()
                row['exportedDVILayoutEqual'] = layout(exported_pages) == original['layout']
                row['exportedDVINominalColorsEqual'] = color_rows(exported_pages) == expected_colors
            else:
                # The six PGF fixtures previously had no export. Keep the
                # frozen ordinary-color observations and audit all their paths.
                count = verify_vector_export(output / 'current/document.dvi', document, dist)
                row['exportedVectorCount'] = count
                row['exportedVectorPaintEqual'] = count == sum(
                    item['kind'] == 'path' for page in expected['observation']['paint'] for item in page)
            if wasm:
                request = subprocess.run([str(cli), 'project', str(source), *options], capture_output=True, timeout=90, check=True)
                packet = directory / 'project.json'
                packet.write_bytes(request.stdout)
                seed = json.loads(request.stdout)
                response = subprocess.run(['node', str(ROOT / 'Tools/run_wasm.cjs'), '--full', str(packet), str(wasm)],
                                          capture_output=True, timeout=90, check=True)
                portable = json.loads(response.stdout)
                auxiliary = json.loads((output / 'current/auxiliary.json').read_bytes())
                row['wasmDocumentAndAuxiliaryEqual'] = portable['document'] == document and portable['auxiliary'] == auxiliary
            keys = ['referenceMatchesFrozen', 'originalDVILayoutEqual', 'nominalComponentsEqual',
                    'packedProjectionEqual', 'physicalMediaMatchesExpected', 'htmlDocumentEqual', 'svgComponentsEqual',
                    'originalGeometryMatchesTolerance']
            if expected['dviExportExpected']:
                keys += ['exportedDVILayoutEqual', 'exportedDVINominalColorsEqual']
            else:
                keys.append('exportedVectorPaintEqual')
            if wasm:
                keys.append('wasmDocumentAndAuxiliaryEqual')
            if 'paintGroups' in expected:
                keys.append('allNamedPaintGroupsPass')
            if expected.get('tracePrefix'):
                keys.append('originalTraceEqual')
            row['representationChecksPass'] = all(row[key] is True for key in keys)
            row['allChecksPass'] = row['representationChecksPass'] and row['originalPhysicalPDFGatePass']
            rows.append(row)
    return {'schema': 1, 'nativeSHA256': sha(cli), 'wasmSHA256': sha(wasm) if wasm else None,
            'frozenExpectationsSHA256': sha(FIXTURES / 'expected.json'), 'cases': rows, 'boundaries': boundaries,
            'originalValidSupportedCases': len(rows),
            'originalWarningRecoveryUnsupportedCases': [row['case'] for row in boundaries],
            'allBoundaryChecksPass': all(row['boundaryChecksPass'] for row in boundaries),
            'representationChecksPass': bool(rows) and all(row.get('representationChecksPass') is True for row in rows),
            'originalPhysicalPDFGatePass': bool(rows) and all(row.get('originalPhysicalPDFGatePass') is True for row in rows),
            'allChecksPass': bool(rows) and all(row['allChecksPass'] for row in rows + boundaries),
            'scope': 'Finite ordinary DVI RGB/gray binary32 operands, color stack, boxes, PGF entry reset and restoration, exact DVI geometry, legacy packed projection, vector DVI export, HTML/SVG and optional Native/Wasm parity. The independent physical PDF gate keeps exact RGB equality and 0.02bp geometry. DeviceGray color management and small-value PDF quantization are not accepted as RGB equivalence. A global color change inside a pushed scope remains an explicit product boundary; original warning recovery is preserved separately. Direct PDF is an original-driver control for package fixtures, not a product-profile acceptance result.'}


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--cli', required=True, type=Path)
    parser.add_argument('--texmf-dist', required=True, type=Path)
    parser.add_argument('--driver-dist', required=True, type=Path)
    parser.add_argument('--wasm', type=Path)
    parser.add_argument('--keep', type=Path)
    args = parser.parse_args()
    result = verify(args.cli.resolve(), args.texmf_dist.resolve(), args.driver_dist.resolve(),
                    args.wasm.resolve() if args.wasm else None, args.keep.resolve() if args.keep else None)
    print(json.dumps(result, indent=2))
    raise SystemExit(0 if result['allChecksPass'] else 1)
