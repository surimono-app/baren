#!/usr/bin/env python3
"""Compare unchanged LaTeX source with pdfTeX's standard DVI glyphs and rules.

Exit 0 for an exact match of the recorded fields, 1 for a measured difference,
2 when a compiler or the comparison profile cannot produce usable evidence.
"""
import argparse
import colorsys
from decimal import Decimal, ROUND_HALF_UP
from difflib import SequenceMatcher
import hashlib
import json
import os
from pathlib import Path
import re
import shutil
import subprocess
import sys
from tempfile import TemporaryDirectory

from build_companion_assets import DESIGNS, FAMILIES, metric_record
from catalog_put_special import parse_catalog_put
from docview_special import merge_docview, parse_docview
from dvi_import import DVIError, Importer, MAX_INPUT, ONE_INCH_SP, read_limited
from serve_playground import PAPER, reference_runtime, run_tex

ROOT = Path(__file__).resolve().parents[1]
PGF_PROLOGS = json.loads((ROOT / 'Notices/PGF-standard-prologs.json').read_bytes())['declarations']
PGF_PROLOG_IDS = {row['payload'].encode('ascii'): row['id'] for row in PGF_PROLOGS}
DIST = Path('/usr/share/texlive/texmf-dist')
FACES = {'regular': 'barenroman', 'bold': 'barenbold', 'slanted': 'barenslanted', 'smallCaps': 'cmcsc10', 'italic': 'cmti10'}
RULE = ('xSP', 'ySP', 'widthSP', 'heightSP')
INPUT_EXTENSIONS = {'.tex', '.cls', '.clo', '.sty', '.cfg', '.ini', '.fd', '.def', '.ldf', '.ltx', '.rtx', '.sto', '.tfm', '.vf', '.bbl', '.ind'}


def sha(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


# pdfTeX autoexpand creates these font instances in memory. Restrict
# the interpretation to explicit signed rates on stock CM, EC and PSNFSS
# virtual faces with both original metrics and VF programs verified.
EXPANDED_VIRTUAL = frozenset(('ptmr8t', 'ptmrc8t', 'ptmb8t', 'ptmbc8t', 'ptmri8t', 'ptmbi8t',
                              'pplr8t', 'pplrc8t', 'pplb8t', 'pplbc8t', 'pplri8t', 'pplbi8t'))
AUTOEXPANDED_TEXT = re.compile(
    rb'(cm(?:r|bx|bxti|ss|ssbx|ssi|ssdc|sl|tt|itt|sltt|ti|csc)[0-9]{1,2}'
    rb'|ec(?:rm|sl|bx|ti|bi)(?:0500|0600|0700|0800|0900|1000|1095|1200|1440|1728|2074|2488|2986|3583)'
    rb'|p(?:tm|pl)[rb][ci]?8t)([+-][1-9][0-9]{0,3})')


class PhysicalDVI(Importer):
    """Read an explicit DVI font/slot pair. Only the measured tree may supply metrics."""
    def __init__(self, data, paper, resolve, *, page_media=None):
        super().__init__(data, '.', paper, (ONE_INCH_SP, ONE_INCH_SP))
        self.page_media = page_media
        self.resolve = resolve
        self.metric_paths = {}
        self.virtual_paths = {}
        self.ink = None
        self.color_stack = []
        self.pgf_prologs = []
        self.document_view = None
        self.empty_catalog_put_pages = []
        self.catalog_puts = []

    def special(self, payload):
        try:
            catalog_put = parse_catalog_put(payload)
        except (ValueError, UnicodeError) as exc:
            self.reject(str(exc))
        if catalog_put is not None:
            if len(self.empty_catalog_put_pages) + len(self.catalog_puts) >= 1024:
                self.reject('Catalog PUT declaration limit exceeded')
            if catalog_put:
                self.catalog_puts.append(dict(page=len(self.pages) + 1, **catalog_put))
                self.document_view = merge_docview(self.document_view, catalog_put)
            else:
                self.empty_catalog_put_pages.append(len(self.pages) + 1)
            return
        try:
            view = parse_docview(payload)
        except (ValueError, UnicodeError) as exc:
            self.reject(str(exc))
        if view is not None:
            self.document_view = merge_docview(self.document_view, view)
            return
        if payload in PGF_PROLOG_IDS:
            self.pgf_prologs.append(PGF_PROLOG_IDS[payload])
            return
        if payload.split(maxsplit=1)[:1] == [b'color']:
            self.color_special(payload)
            return
        if not payload.startswith(b'papersize='):
            return super().special(payload)
        # geometry (dvips/dvipdfm) writes \the\paperwidth and \the\paperheight.
        # Verify the metadata against the independent LaTeX shipout register probe.
        match = re.fullmatch(rb'papersize=(\d{1,5}(?:\.\d{1,5})?)(pt|in),\s*(\d{1,5}(?:\.\d{1,5})?)(pt|in)', payload)
        if not match:
            self.reject('unsupported DVI paper declaration')

        def dimension(number, unit):
            # TeX stores a decimal coefficient as a rounded 16.16 fraction,
            # then converts an inch to 7227/100 pt using integer division.
            scaled = int((Decimal(number.decode('ascii')) * 65536).to_integral_value(rounding=ROUND_HALF_UP))
            return scaled * 7227 // 100 if unit == b'in' else scaled

        x, xu, y, yu = match.groups()
        media = (dimension(x, xu), dimension(y, yu))
        index = len(self.pages)
        if self.page_media is not None and index >= len(self.page_media):
            self.reject('DVI paper special for a page without a shipout probe')
        expected = self.page_media[index] if self.page_media is not None else self.paper
        if media != tuple(expected):
            self.reject('DVI paper special disagrees with probed page size')

    def color_special(self, payload):
        words = payload.split()[1:]
        if words == [b'pop']:
            if not self.color_stack:
                self.reject('empty DVI color stack')
            self.ink = self.color_stack.pop()
            return
        push = words[:1] == [b'push']
        spec = words[1:] if push else words
        named = {b'Black':0, b'White':0xffffff, b'Red':0xff0000, b'Green':0x00ff00,
                 b'Blue':0x0000ff, b'Cyan':0x00ffff, b'Magenta':0xff00ff, b'Yellow':0xffff00}
        if len(spec) == 1 and spec[0] in named:
            ink = named[spec[0]]
        else:
            arities = {b'gray':1, b'rgb':3, b'hsb':3, b'cmyk':4}
            if not spec or len(spec) - 1 != arities.get(spec[0]):
                self.reject('unsupported DVI color model')
            if any(not re.fullmatch(rb'(?:[0-9]+(?:\.[0-9]*)?|\.[0-9]+)', part) for part in spec[1:]):
                self.reject('invalid DVI color component')
            channels = [Decimal(part.decode('ascii')) for part in spec[1:]]
            if not all(0 <= x <= 1 for x in channels):
                self.reject('DVI color component outside [0,1]')
            if spec[0] == b'gray':
                channels *= 3
            elif spec[0] == b'hsb':
                channels = [Decimal(str(x)) for x in colorsys.hsv_to_rgb(*map(float, channels))]
            elif spec[0] == b'cmyk':
                channels = [max(0, 1 - channels[3] - x) for x in channels[:3]]
            ink = int.from_bytes(bytes(int((Decimal(x)*255).to_integral_value(rounding=ROUND_HALF_UP))
                                       for x in channels), 'big')
        if push:
            if len(self.color_stack) >= 32768:
                self.reject('DVI color stack limit exceeded')
            self.color_stack.append(self.ink)
        self.ink = ink

    def mark(self, kind, mark):
        if self.ink is not None:
            mark['fillRGB'] = self.ink
        super().mark(kind, mark)

    def font_widths(self, name, checksum, size, raw_widths):
        widths = super().font_widths(name, checksum, size, raw_widths)
        match = AUTOEXPANDED_TEXT.fullmatch(name)
        if match is None:
            return widths
        if checksum != 0:
            self.reject('nonzero checksum for an autoexpanded font')
        # First scale the base fix_word to the selected size, then round
        # each width in sp, as in auto_expand_font. These do not commute.
        scale = 1000 + int(match[2])
        return {slot: (-1 if w < 0 else 1) * ((abs(w) * scale + 500) // 1000)
                for slot, w in widths.items()}

    def font_data(self, area, name):
        match = AUTOEXPANDED_TEXT.fullmatch(name)
        if match is not None:
            if area or not -500 <= int(match[2]) <= 1000:
                self.reject('invalid autoexpanded font')
            if any(self.resolve(name.decode('ascii'), ext) is not None for ext in ('tfm', 'vf')):
                self.reject('ambiguous autoexpanded font with separate metrics')
            name = match[1]
        if area or not re.fullmatch(rb'[A-Za-z0-9_.-]{1,100}', name) or b'..' in name:
            self.reject('unsupported DVI font name or area')
        stem = name.decode('ascii')
        virtual = self.resolve(stem, 'vf')
        expanded_virtual = match is not None and stem in EXPANDED_VIRTUAL
        if expanded_virtual and virtual is None:
            self.reject('autoexpanded virtual font requires a verified VF')
        if virtual is not None:
            if match is not None and not expanded_virtual:
                self.reject('autoexpanded virtual font requires driver expansion')
            # Page IR retains the original virtual slot. Only compare slots whose
            # exact VF bytecode has been compiled into the distributed renderer.
            manifests = ('MANIFEST-BarenDvips.sha256', 'MANIFEST-BarenPSNFSSTimes.sha256', 'MANIFEST-BarenPSNFSSPalatino.sha256',
                         'MANIFEST-BarenPSNFSSHelvetica.sha256',
                         'MANIFEST-BarenPSNFSSCourier.sha256', 'MANIFEST-BarenPSNFSSCompanion.sha256')
            known = {Path(p).name: digest for manifest in manifests
                     for digest, p in (line.split() for line in (ROOT/'Notices'/manifest).read_text().splitlines())
                     if p.endswith(('.vf', '.tfm'))}
            if known.get(stem+'.vf') != sha(virtual):
                self.reject('virtual font requires driver expansion: ' + stem)
            self.virtual_paths[stem] = virtual
        metric = self.resolve(stem, 'tfm')
        if metric is None:
            self.reject('missing source TFM: ' + stem)
        data = read_limited(metric, 32767 * 4 + 512)
        if expanded_virtual and known.get(stem + '.tfm') != hashlib.sha256(data).hexdigest():
            self.reject('autoexpanded virtual font requires original TFM: ' + stem)
        self.metric_paths[stem] = metric
        return data

    def glyph_record(self, font, code, x, y, width):
        return {'texFont': font.name.decode('ascii'), 'texSlot': code, 'sizeSP': font.size,
                'xSP': x, 'ySP': y, 'advanceSP': width}


def paint_steps(page):
    if page.get('paintOrder') is not None:
        return page['paintOrder']
    return ([{'kind':'rule', 'index':i} for i in range(len(page.get('rules', [])))]
            + [{'kind':'run', 'index':i} for i in range(len(page['runs']))])


def painted_colors(page, kind):
    colors = []
    for step in paint_steps(page):
        if step['kind'] != kind:
            continue
        mark = page['runs' if kind == 'run' else 'rules'][step['index']]
        if kind == 'rule' and is_empty_special(mark):
            continue
        count = len(mark['text']) if kind == 'run' and 'texSlot' not in mark else 1
        colors.extend([mark.get('fillRGB', 0)] * count)
    return colors


def is_empty_special(mark):
    if 'dviEmptySpecial' not in mark:
        return False
    if (mark['dviEmptySpecial'] != 'empty'
            or any(type(mark.get(k)) is not int for k in RULE)
            or mark['widthSP'] != 0 or mark['heightSP'] != 0):
        raise ValueError('invalid empty DVI special carrier')
    return True


def empty_specials(page):
    """Read nonpainting whatsits after marks() has validated complete order."""
    return [(mark['xSP'], mark['ySP']) for step in paint_steps(page)
            if step['kind'] == 'rule'
            for mark in [page.get('rules', [])[step['index']]] if is_empty_special(mark)]


def marks(page):
    glyphs, rules, order = [], [], []
    runs = page['runs']
    rules_in = page.get('rules', [])
    steps = paint_steps(page)
    seen = set()
    for step in steps:
        kind, i = step['kind'], step['index']
        if (kind, i) in seen or type(i) is not int or i < 0:
            raise ValueError('invalid or repeated paint index')
        seen.add((kind, i))
        if kind == 'rule':
            if is_empty_special(rules_in[i]):
                order.append('e')
                continue
            rules.append(tuple(rules_in[i][k] for k in RULE))
            order.append('r')
            continue
        if kind != 'run':
            raise ValueError('unknown paint operation')
        run = runs[i]
        if 'texFont' in run and 'texSlot' in run:
            values = [(run['texSlot'], 0)]
            font = run['texFont']
            scale = run.get('horizontalPermille')
            if scale is not None:
                if type(scale) is not int or not 500 <= scale <= 2000:
                    raise ValueError('invalid glyph expansion')
                if scale != 1000:
                    font += f'{scale - 1000:+d}'
        else:
            if 'texSlot' in run or 'texFont' in run or 'horizontalPermille' in run:
                raise ValueError('incomplete raw glyph identity')
            values = list(zip(map(ord, run['text']), run.get('glyphOffsetsSP', [0]), strict=True))
            font = FACES[run.get('fontFace', 'regular')]
        for at, (slot, offset) in enumerate(values):
            next_offset = values[at+1][1] if at+1 < len(values) else run['advanceSP']
            glyphs.append((slot, font, run['sizeSP'], run['xSP'] + offset, run['ySP'], next_offset-offset))
            order.append('g')
    if len(seen) != len(runs) + len(rules_in):
        raise ValueError('paint order omits marks')
    return glyphs, rules, order


def paired(left, right):
    """Match ordered slots; geometry and face changes cannot hide a matching glyph."""
    a, b = [m[0] for m in left], [m[0] for m in right]
    if a == b:
        return [(0, 0, len(a))]
    prefix = 0
    while prefix < min(len(a), len(b)) and a[prefix] == b[prefix]:
        prefix += 1
    end_a, end_b = len(a), len(b)
    while end_a > prefix and end_b > prefix and a[end_a-1] == b[end_b-1]:
        end_a -= 1
        end_b -= 1
    blocks = [(0, 0, prefix)]
    if (end_a-prefix) * (end_b-prefix) <= 2_000_000:
        matcher = SequenceMatcher(None, a[prefix:end_a], b[prefix:end_b], autojunk=False)
        blocks.extend((i+prefix, j+prefix, n) for i, j, n in matcher.get_matching_blocks() if n)
    blocks.append((end_a, end_b, len(a)-end_a))
    return blocks


def compare(reference, actual):
    rp, ap = reference['pages'], actual['pages']
    counts = {k: 0 for k in ('referenceGlyphs', 'barenGlyphs', 'pairedGlyphs', 'unmatchedReference',
                               'unmatchedBaren', 'fontDifferences', 'sizeDifferences', 'advanceDifferences', 'positionDifferences',
                               'referenceRules', 'barenRules', 'ruleDifferences', 'paperDifferences', 'paintOrderDifferences')}
    maximum = {'xSP': 0, 'ySP': 0}
    examples = {}
    def note(key, value):
        if key not in examples:
            examples[key] = value
    for index in range(max(len(rp), len(ap))):
        l = rp[index] if index < len(rp) else None
        r = ap[index] if index < len(ap) else None
        lg, lr, lo = marks(l) if l is not None else ([], [], [])
        rg, rr, ro = marks(r) if r is not None else ([], [], [])
        le, re = empty_specials(l) if l is not None else [], empty_specials(r) if r is not None else []
        if le or re:
            for key, value in [('referenceEmptySpecials', len(le)), ('barenEmptySpecials', len(re))]:
                counts[key] = counts.get(key, 0) + value
            for special_index in range(max(len(le), len(re))):
                left = le[special_index] if special_index < len(le) else None
                right = re[special_index] if special_index < len(re) else None
                counts.setdefault('emptySpecialDifferences', 0)
                if left != right:
                    counts['emptySpecialDifferences'] += 1
                    note('emptySpecial', {'page': index + 1, 'special': special_index + 1,
                                          'reference': left, 'baren': right})
        for k, value in [('referenceGlyphs', len(lg)), ('barenGlyphs', len(rg)),
                         ('referenceRules', len(lr)), ('barenRules', len(rr))]:
            counts[k] += value
        if l is None or r is None:
            note('pages', {'page':index+1, 'missing': 'Baren' if r is None else 'pdfTeX'})
        elif (l['widthSP'], l['heightSP']) != (r['widthSP'], r['heightSP']):
            counts['paperDifferences'] += 1
            note('paper', {'page':index+1, 'reference':[l['widthSP'], l['heightSP']],
                           'baren':[r['widthSP'], r['heightSP']]})
        if lo != ro:
            counts['paintOrderDifferences'] += 1
        if l and r and any('fillRGB' in mark for page in (l, r) for kind in ('runs', 'rules')
                           for mark in page.get(kind, [])):
            # The default ink is black in both DVI and the printable page.
            for kind, key in [('run', 'glyphInkDifferences'), ('rule', 'ruleInkDifferences')]:
                left, right = painted_colors(l, kind), painted_colors(r, kind)
                counts[key] = counts.get(key, 0) + sum(a != b for a, b in zip(left, right)) + abs(len(left) - len(right))
                if left != right:
                    note(key, {'page':index+1, 'referenceInkCount':len(left), 'barenInkCount':len(right)})

        paired_count = 0
        for a, b, length in paired(lg, rg):
            paired_count += length
            for j in range(length):
                ref, got = lg[a+j], rg[b+j]
                for k, n, field in [('fontDifferences', 1, 'font'), ('sizeDifferences', 2, 'size'), ('advanceDifferences', 5, 'advance')]:
                    if ref[n] != got[n]:
                        counts[k] += 1
                        note(field, {'page':index+1, 'referenceGlyph':a+j+1, 'barenGlyph':b+j+1,
                                     'slot': ref[0], 'reference':ref[n], 'baren':got[n]})
                dx, dy = got[3] - ref[3], got[4] - ref[4]
                if dx or dy:
                    counts['positionDifferences'] += 1
                    maximum['xSP'] = max(maximum['xSP'], abs(dx))
                    maximum['ySP'] = max(maximum['ySP'], abs(dy))
                    note('position', {'page':index+1, 'referenceGlyph':a+j+1, 'barenGlyph':b+j+1,
                                      'slot': ref[0], 'deltaXSP':dx, 'deltaYSP':dy})
        counts['pairedGlyphs'] += paired_count
        counts['unmatchedReference'] += len(lg)-paired_count
        counts['unmatchedBaren'] += len(rg)-paired_count
        if len(lg) != paired_count or len(rg) != paired_count:
            note('slotSequence', {'page':index+1, 'referenceUnpaired':len(lg)-paired_count,
                                  'barenUnpaired':len(rg)-paired_count})
        for i in range(max(len(lr), len(rr))):
            x, y = lr[i] if i < len(lr) else None, rr[i] if i < len(rr) else None
            if x != y:
                counts['ruleDifferences'] += 1
                note('rule', {'page':index+1, 'rule':i+1, 'reference':x, 'baren':y})
    different = len(rp) != len(ap) or any(counts[k] for k in counts if
        k.endswith('Differences') or k.startswith('unmatched'))
    return {'status':'different' if different else 'exact', 'referencePages':len(rp), 'barenPages':len(ap),
            **counts, 'maxAbsoluteDeltaOfPairedOrigins':maximum, 'firstDifferencePerField':examples}


def stage_project(entry, target):
    # Copy recognized source files only. Generated aux/log/PDF files cannot affect either job.
    count = total = 0
    for root, dirs, files in os.walk(entry.parent, followlinks=False):
        directory = Path(root)
        dirs[:] = sorted(d for d in dirs if not d.startswith('.') and not (directory/d).is_symlink())
        for name in sorted(files):
            path = directory/name
            if name.startswith('.') or path.suffix.lower() not in INPUT_EXTENSIONS or path.is_symlink() or not path.is_file():
                continue
            size = path.stat().st_size
            total += size
            count += 1
            if count > 256 or size > 1_048_576 or total > 8_388_608:
                raise ValueError('project exceeds 256 source files, 1 MiB per file or 8 MiB total')
            destination = target/path.relative_to(entry.parent)
            destination.parent.mkdir(parents=True, exist_ok=True)
            shutil.copyfile(path, destination)
    if not (target / entry.name).is_file():
        raise ValueError('entry is outside the supported local TeX source profile')


def check(entry, cli, dist, runtime, work, profile=None, passes=2, inject_paper_probe=True, latex_engine=None):
    entry = entry.resolve()
    work = work.resolve()
    if work.is_relative_to(entry.parent):
        raise ValueError('comparison directory must be outside the input project')
    if not re.fullmatch(r'[A-Za-z0-9_-][A-Za-z0-9_. -]*\.tex', entry.name):
        raise ValueError('entry name must be an ASCII .tex filename')
    work.mkdir(parents=True, exist_ok=True)
    project, oracle, out = work/'project', work/'oracle', work/'out'
    project.mkdir()
    stage_project(entry, project)
    shutil.copytree(project, oracle)
    stem = entry.stem
    tex, env = runtime
    result = {'entry':entry.name, 'sourceSHA256':sha(entry), 'fontProfile': profile or 'bundled',
              'referencePasses':passes, 'referenceFontOverride':False,
              'sourceFiles':{p.relative_to(project).as_posix():sha(p) for p in sorted(project.rglob('*')) if p.is_file()}}
    # Some frozen inputs already record exactly one paper-size observation per
    # physical shipout. Keep those inputs byte-identical and do not inject a
    # second observation or silently collapse duplicate page records.
    probe = (r'\AddToHook{shipout/before}{\typeout{BAREN-PAPER-SP='
             r'\number\paperwidth,\number\paperheight}}') if inject_paper_probe else ''
    cmd = r'\pdfoutput=0' + probe + r'\input{"' + entry.name + '"}'
    try:
        for _ in range(passes):
            log = run_tex([tex, '-no-shell-escape','-no-parse-first-line','-halt-on-error','-interaction=nonstopmode',
                           '-recorder', '-fmt=pdflatex', '-progname=pdflatex', '-jobname='+stem, cmd], oracle, env, 30)
    except ValueError as exc:
        return dict(result, status='reference_failed', diagnostic=str(exc))
    papers = [tuple(map(int,p)) for p in PAPER.findall(log)]
    if not papers:
        return dict(result, status='reference_unmeasured', diagnostic='missing paper size')
    paths = set()
    for line in (oracle/(stem+'.fls')).read_text(errors='replace').splitlines():
        if line.startswith('INPUT '):
            path = (oracle/line[6:]).resolve()
            if path.is_file() and path.suffix in INPUT_EXTENSIONS:
                paths.add(path)
    format_metrics = set()
    recorder = env.get('BAREN_REFERENCE_FORMAT_RECORDER')
    if recorder:
        fls = Path(recorder)
        for line in fls.read_text(errors='replace').splitlines():
            if line.startswith('INPUT '):
                path = (fls.parent/line[6:]).resolve()
                if path.suffix == '.tfm' and path.is_file():
                    if not path.is_relative_to(dist):
                        return dict(result,status='reference_unmeasured',diagnostic='format used a metric outside the pinned tree')
                    format_metrics.add(path)
    def key(path):
        if path.is_relative_to(dist):
            return 'texmf/'+path.relative_to(dist).as_posix()
        if path.is_relative_to(oracle):
            return 'project/'+path.relative_to(oracle).as_posix()
        return 'external/'+path.name
    result['referenceFiles'] = {key(path):sha(path) for path in sorted(paths)}
    foreign = [key(path) for path in paths if path.suffix in {'.tfm','.vf'} and not
               (path.is_relative_to(dist) or path.is_relative_to(oracle))]
    if foreign:
        return dict(result,status='reference_unmeasured',
                    diagnostic='TeX read metrics outside its pinned tree or staged project: '+', '.join(sorted(foreign)))
    def resolve(stem, ext):
        wanted = stem+'.'+ext
        matches = sorted(path for path in paths if path.name == wanted)
        if not matches:
            matches = sorted(path for path in format_metrics if path.name == wanted)
        # VF files are looked up by the output driver. Never attribute an
        # unused staged TFM to a font already present in the loaded format.
        if ext == 'vf' and (oracle/wanted).is_file():
            return oracle/wanted
        if not matches:
            matches = sorted((dist/'fonts'/ext).glob('**/'+wanted))
        if len(matches) > 1:
            raise DVIError('ambiguous metric or virtual font: '+wanted)
        return matches[0] if matches else None
    try:
        importer = PhysicalDVI(read_limited(oracle/(stem+'.dvi'), MAX_INPUT), papers[0], resolve, page_media=papers)
        reference = {'pages':importer.run()}
        if importer.document_view is not None:
            reference['documentView'] = importer.document_view
        if importer.catalog_puts:
            reference['dviCatalogPuts'] = importer.catalog_puts
        if importer.empty_catalog_put_pages:
            reference['dviEmptyCatalogPuts'] = importer.empty_catalog_put_pages
        if len(papers) != len(reference['pages']):
            raise DVIError('paper size probe count differs from DVI page count')
        for page,(width,height) in zip(reference['pages'],papers):
            page.update(widthSP=width,heightSP=height)
        result['referenceMetrics'] = {name:{'file':key(path),'sha256':sha(path),
                                         'lookup':('document-recorder' if path in paths else
                                                   'format-recorder' if path in format_metrics else 'unique-in-texmf')}
                                      for name,path in sorted(importer.metric_paths.items())}
        if importer.virtual_paths:
            result['referenceVirtualSlots'] = {name: {'file': key(path), 'sha256': sha(path),
                                                'comparison': 'DVI slot and position before driver expansion'}
                                               for name, path in sorted(importer.virtual_paths.items())}
        (work/'reference-pages.json').write_text(json.dumps(reference, separators=(',',':')))
    except (DVIError, OSError) as exc:
        return dict(result, status='reference_unmeasured', diagnostic=str(exc))
    invocation = [str(cli), 'build', str(project/entry.name), '--texmf', str(dist), '-o', str(out), '--emit', 'json', '--max-passes', str(passes)]
    if profile:
        invocation += ['--font-profile',profile]
    if latex_engine is not None:
        invocation += ['--latex-engine', latex_engine]
    process = subprocess.run(invocation, capture_output=True, text=True, timeout=40)
    if process.returncode:
        return dict(result, status='baren_failed', diagnostic=process.stderr.strip()[-1600:])
    actual = json.loads((out/'pages.json').read_text())
    comparison = compare(reference, actual)
    comparison['documentViewEqual'] = reference.get('documentView') == actual.get('documentView')
    if not comparison['documentViewEqual']:
        comparison.update(status='different', referenceDocumentView=reference.get('documentView'),
                          nativeDocumentView=actual.get('documentView'))
    comparison['pgfDeclarationsEqual'] = importer.pgf_prologs == actual.get('dviPGFPrologs', [])
    if importer.pgf_prologs or actual.get('dviPGFPrologs'):
        comparison['referencePGFPrologs'] = importer.pgf_prologs
        comparison['nativePGFPrologs'] = actual.get('dviPGFPrologs', [])
    if not comparison['pgfDeclarationsEqual']:
        comparison['status'] = 'different'
    comparison['catalogPutsEqual'] = importer.catalog_puts == actual.get('dviCatalogPuts', [])
    if not comparison['catalogPutsEqual']:
        comparison.update(status='different', referenceCatalogPuts=importer.catalog_puts,
                          nativeCatalogPuts=actual.get('dviCatalogPuts', []))
    comparison['emptyCatalogPutsEqual'] = importer.empty_catalog_put_pages == actual.get('dviEmptyCatalogPuts', [])
    if importer.empty_catalog_put_pages or actual.get('dviEmptyCatalogPuts'):
        comparison['referenceEmptyCatalogPuts'] = importer.empty_catalog_put_pages
        comparison['nativeEmptyCatalogPuts'] = actual.get('dviEmptyCatalogPuts', [])
    if not comparison['emptyCatalogPutsEqual']:
        comparison['status'] = 'different'
    used = {glyph[1] for page in actual['pages'] for glyph in marks(page)[0]}
    hashes = {}
    resources = ROOT/'Sources/BarenCore/Resources'
    derived = {}
    for name in sorted(used & importer.metric_paths.keys()):
        if name[:4] in FAMILIES and name[4:] in DESIGNS:
            if not derived:
                packed = (resources/'BarenCompanionMetrics.bin').read_bytes()
                pins = {n.removesuffix('.tfm'): h for h, n in
                        (line.split() for line in (ROOT/'Notices/EC-metric-sources.sha256').read_text().splitlines())}
            index = FAMILIES.index(name[:4]) * len(DESIGNS) + DESIGNS.index(name[4:])
            record = metric_record(importer.metric_paths[name].read_bytes())
            derived[name] = {"sourceHashMatches": pins.get(name) == result['referenceMetrics'][name]['sha256'],
                             "all256WidthHeightDepthRecordsMatch": record == packed[index*3072:(index+1)*3072]}
        else:
            bundled = resources/(name+'.tfm')
            hashes[name] = bundled.is_file() and sha(bundled) == result['referenceMetrics'][name]['sha256']
    if derived:
        result['matchingDerivedMetrics'] = derived
    if not all(hashes.values()) or any(not all(fields.values()) for fields in derived.values()):
        comparison['status'] = 'different'
    return dict(result, barenInputs=actual['inputs'], matchingMetricFiles=hashes, **comparison)


def main():
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument('entry', type=Path)
    p.add_argument('--cli',type=Path,required=True)
    p.add_argument('--texmf-dist',type=Path,default=DIST)
    p.add_argument('--font-profile',choices=['bundled','computer-modern'])
    p.add_argument('--latex-engine', choices=['latex', 'pdflatex'])
    p.add_argument('--passes',type=int,choices=range(1,9),default=2)
    p.add_argument('--keep',type=Path,help='new directory for DVI, resolver trace and both page documents')
    args=p.parse_args()
    try:
        if args.keep:
            args.keep.mkdir(parents=True,exist_ok=False)
        with TemporaryDirectory(prefix='baren-compare-') as tmp, reference_runtime(args.texmf_dist, bundled_fonts=False) as runtime:
            result=check(args.entry,args.cli.resolve(),args.texmf_dist.resolve(),runtime,args.keep or Path(tmp),
                         args.font_profile,args.passes, latex_engine=args.latex_engine)
            result['pdfTeX']=subprocess.check_output([runtime[0],'--version'],text=True).splitlines()[0]
        print(json.dumps(result,indent=2,ensure_ascii=False))
        return {'exact':0,'different':1}.get(result['status'],2)
    except (OSError, ValueError, KeyError, IndexError, subprocess.SubprocessError) as exc:
        print(json.dumps({'status':'comparison_failed','diagnostic':str(exc)},ensure_ascii=False))
        return 2


if __name__ == '__main__':
    sys.exit(main())
