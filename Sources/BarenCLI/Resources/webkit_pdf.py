#!/usr/bin/env python3
"""Print a self-contained Baren HTML document using WebKitGTK (Linux)."""

import argparse
from datetime import datetime, timedelta, timezone
import json
import math
import os
import re
import struct
from pathlib import Path
from urllib.parse import unquote, urlsplit
import sys
import tempfile
import time


MEASURE_PAGES = """
return (async () => {
await document.fonts.ready;
await new Promise(requestAnimationFrame);
await Promise.all(Array.from(document.images, image => image.decode()));
// SVG images are not in document.images. Check the same resources before
// both static and dynamic printing, even if several placements share one.
await Promise.all(Array.from(document.querySelectorAll('svg image[data-baren-raster]'), async node => {
    const url = node.getAttribute('href');
    if (!url || !url.startsWith('data:image/png;base64,')) throw Error('Invalid embedded PNG');
    const image = new Image();
    image.src = url;
    await image.decode();
}));
if (document.documentElement.dataset.barenStatus === 'error') throw Error('Baren rendering failed');
await document.fonts.ready;
await new Promise(requestAnimationFrame);
const pages = Array.from(document.querySelectorAll('[data-baren-page]'));
if (!pages.length) throw Error("No [data-baren-page] elements in the document");
if (Array.from(document.fonts).some(font => font.status === 'error'))
    throw Error("An embedded font did not load");
const selection = inspectSelection ? getSelection() : null;
const irTag = document.getElementById('baren-document');
const ir = irTag ? JSON.parse(irTag.textContent) : null;
const result = pages.map((page,index) => {
    const box = page.getBoundingClientRect();
    let text;
    if (selection) {
        const range = document.createRange();
        range.selectNodeContents(page);
        selection.removeAllRanges();
        selection.addRange(range);
        text = selection.toString();
        selection.removeAllRanges();
    }
    const links = Array.from(page.querySelectorAll('a'), a => {
        const r = a.getBoundingClientRect();
        const href = a.getAttribute('href') || a.getAttribute('xlink:href') || '';
        const link = {href, rect:[r.left-box.left, r.top-box.top, r.right-box.left, r.bottom-box.top]};
        if (a.hasAttribute('data-baren-hdvips-link')) {
            const data = JSON.parse(a.getAttribute('data-baren-hdvips-link'));
            const target = href.startsWith('#') && document.getElementById(href.slice(1));
            if (data && data.unresolved === true) {
                if (href || 'uri' in data || a.getAttribute('aria-disabled') !== 'true') {
                    throw Error('Invalid unresolved hdvips link');
                }
            } else if (data && 'uri' in data) {
                if (data.nameHex !== '' || data.uri !== href) throw Error('Invalid hdvips URI target');
            } else if (!target || !data || target.getAttribute('data-baren-dest-hex') !== data.nameHex) {
                throw Error('Invalid hdvips fragment target');
            }
            link.hdvipsLink = data;
        }
        if (a.hasAttribute('data-baren-pdf-link')) {
            const data = JSON.parse(a.getAttribute('data-baren-pdf-link'));
            if (link.hdvipsLink || !data || typeof data.target !== 'string') throw Error('Invalid PDF link target');
            if ('unresolved' in data) {
                if (data.unresolved !== true || 'uri' in data || href || a.getAttribute('aria-disabled') !== 'true' ||
                    document.getElementById(data.target)?.hasAttribute('data-baren-pdf-anchor-sp'))
                    throw Error('Invalid unresolved PDF link');
            } else if ('uri' in data) {
                const inert = href === '' && a.getAttribute('aria-disabled') === 'true';
                if (data.target !== '' || typeof data.uri !== 'string' || (!inert && href !== data.uri))
                    throw Error('Invalid PDF URI target');
            } else if (href !== '#' + encodeURIComponent(data.target) ||
                       !document.getElementById(data.target)?.hasAttribute('data-baren-pdf-anchor-sp')) {
                throw Error('Invalid PDF link target');
            }
            link.pdfLink = data;
        }
        return link;
    });
    const anchors = Array.from(page.querySelectorAll('[id]'), el => {
        const rect = el.getBoundingClientRect();
        let x = rect.left, y = rect.top;
        if (el instanceof SVGGraphicsElement && rect.width === 0 && rect.height === 0) {
            const matrix = el.getScreenCTM();
            if (matrix) { x = matrix.e; y = matrix.f; }
        }
        const anchor = {id:el.id, x:x-box.left, y:y-box.top};
        const raw = el.getAttribute('data-baren-pdf-anchor-sp');
        if (raw !== null) {
            const xy = raw.split(' ').map(Number);
            if (xy.length !== 2 || xy.join(' ') !== raw || !xy.every(Number.isSafeInteger))
                throw Error('Invalid PDF link destination');
            anchor.pdfSP = xy;
        }
        return anchor;
    });
    const driverDestinations = Array.from(page.querySelectorAll('[data-baren-dest-hex]'), el => {
        const bp = name => {
            const raw = el.getAttribute(name);
            if (!raw || String(Number(raw)) !== raw) throw Error('Invalid hdvips destination coordinate');
            return Number(raw);
        };
        return {nameHex:el.getAttribute('data-baren-dest-hex'),
                xBP:bp('data-baren-dest-x-bp'), yBP:bp('data-baren-dest-y-bp')};
    });
    let metrics = ir?.units === 'sp' ? ir.pages?.[index] : null;
    const sheet = page.getAttribute('data-baren-sheet-sp');
    if (!metrics && sheet !== null) {
        // Match render.js paperExtent: four positive integers of at most 4000 pt in sp.
        if (sheet.length > 39) throw Error('Invalid Baren sheet dimensions');
        const dims = sheet.split(' ').map(Number);
        if (dims.length !== 4 || dims.join(' ') !== sheet ||
            dims.some(n => !Number.isSafeInteger(n) || n <= 0 || n > 4000 * 65536))
            throw Error('Invalid Baren sheet dimensions');
        const [widthSP, heightSP, mediaWidthSP, mediaHeightSP] = dims;
        metrics = {widthSP, heightSP, mediaWidthSP, mediaHeightSP};
    }
    const toBP = sp => sp / 65536 * 72 / 72.27;
    // Leave the field out of a page without labels, also for --inspect.
    const pageLabels = page.getAttribute('data-baren-pdf-page-labels');
    return {width:box.width, height:box.height, text, links, anchors, driverDestinations,
        pdfInfo:JSON.parse(page.getAttribute('data-baren-pdf-info')),
        pdfMetadataXML:JSON.parse(page.getAttribute('data-baren-pdf-metadata')),
        pdfOutlines:JSON.parse(page.getAttribute('data-baren-pdf-outlines')),
        hdvipsDocInfo:page.getAttribute('data-baren-hdvips-docinfo'),
        hdvipsNavigation:JSON.parse(page.getAttribute('data-baren-hdvips-navigation')),
        ...(pageLabels === null ? {} : {pdfPageLabels:JSON.parse(pageLabels)}),
        namedDestinations: metrics?.anchors?.map(anchor => anchor.id) ??
            anchors.filter(anchor => anchor.pdfSP).map(anchor => anchor.id),
        mediaHeightSP:metrics?.mediaHeightSP ?? metrics?.heightSP,
        logicalWidthBP:metrics ? toBP(metrics.widthSP) : box.width*.75,
        logicalHeightBP:metrics ? toBP(metrics.heightSP) : box.height*.75,
        mediaWidthBP:metrics ? toBP(metrics.mediaWidthSP ?? metrics.widthSP) : box.width*.75,
        mediaHeightBP:metrics ? toBP(metrics.mediaHeightSP ?? metrics.heightSP) : box.height*.75};
});
// GTK's virtual printer rounds its physical sheet to integral PDF points.
const widthBP = 3 * Math.ceil((Math.max(...result.map(p => p.width)) * .75 + 1) / 3);
const heightBP = 3 * Math.ceil((Math.max(...result.map(p => p.height)) * .75 + 1) / 3);
const printStyle = document.createElement('style');
printStyle.textContent = '@media print { @page { size: '+widthBP+'pt '+heightBP+'pt; margin:0; } ' +
    'html, body {width:'+widthBP+'pt!important; min-width:'+widthBP+'pt!important;}' +
    '.baren-pdf-hit{stroke:none!important;}' +
    '[data-baren-page]{page:auto!important;break-before:auto!important;page-break-before:auto!important;' +
    'break-after:auto!important;page-break-after:auto!important;}'+
    '[data-baren-page]+[data-baren-page]{break-before:page!important;page-break-before:always!important;} }';
document.head.append(printStyle);
return JSON.stringify({css_px_per_inch:96, pages:result});
})();
"""

POLICY = (
    "default-src 'none'; script-src 'unsafe-inline'; style-src 'unsafe-inline'; "
    "font-src data:; img-src data:; connect-src 'none'; base-uri 'none'; "
    "object-src 'none'; frame-src 'none'; form-action 'none'"
)


def document_view_number(value):
    real = struct.unpack('!f', struct.pack('!f', value))[0]
    minimum = struct.unpack('!f', struct.pack('!f', 0.0001))[0]
    if real != 0 and abs(real) < minimum:
        raise ValueError('Unsupported PDF document view coordinate')
    short = float(format(real, '.6g'))
    return short


def validate_document_view(value, page_count):
    """Validate finite DOCVIEW data before touching a PDF or initializing GTK."""
    if not isinstance(value, dict) or not value or set(value) - {'pageMode', 'destination', 'language', 'displayDocTitle'}:
        raise ValueError('Invalid PDF document view')
    result = {}
    if 'pageMode' in value:
        mode = value['pageMode']
        if mode not in ('UseNone', 'UseOutlines', 'UseThumbs'):
            raise ValueError('Unsupported PDF document PageMode')
        result['pageMode'] = mode
    if 'language' in value:
        language = value['language']
        if not isinstance(language, str) or not re.fullmatch(r'[A-Za-z]{2,3}(?:-[A-Za-z]{2})?', language):
            raise ValueError('Unsupported PDF catalog language')
        result['language'] = language
    if 'displayDocTitle' in value:
        if not isinstance(value['displayDocTitle'], bool):
            raise ValueError('Invalid PDF title preference')
        result['displayDocTitle'] = value['displayDocTitle']
    if 'destination' in value:
        dest = value['destination']
        if not isinstance(dest, dict) or set(dest) != {'page', 'kind', 'parameters'}:
            raise ValueError('Invalid PDF document destination')
        page, kind, args = dest['page'], dest['kind'], dest['parameters']
        arities = {'Fit': 0, 'FitH': 1, 'FitV': 1, 'XYZ': 3}
        if (type(page) is not int or not 1 <= page <= page_count or not isinstance(kind, str)
                or kind not in arities or not isinstance(args, list) or len(args) != arities[kind]):
            raise ValueError('Unsupported PDF document destination')
        if any(v is not None and (type(v) not in (int, float) or not math.isfinite(v) or abs(v) > 999_999 or document_view_number(v) != v) for v in args):
            raise ValueError('Unsupported PDF document view coordinate')
        result['destination'] = {'page': page, 'kind': kind, 'parameters': args[:]}
    return result


def document_view_plan(html):
    embedded = re.search(r'<script\s+type="application/json"\s+id="baren-document"'
                         r'(?:\s+data-bitmap-origin="[^"]*")?>(.*?)</script>', html, re.S)
    static = re.search(r'<script\s+type="application/json"\s+id="baren-document-view">(.*?)</script>', html, re.S)
    if embedded and static:
        raise ValueError('Conflicting PDF document view metadata')
    if embedded:
        ir = json.loads(embedded[1])
        if ir.get('documentView') is None:
            return None
        return validate_document_view(ir['documentView'], len(ir.get('pages', [])))
    if static:
        value = json.loads(static[1])
        if not isinstance(value, dict) or set(value) != {'documentView', 'pageCount'} or type(value['pageCount']) is not int:
            raise ValueError('Invalid static PDF document view metadata')
        return validate_document_view(value['documentView'], value['pageCount'])
    return None


def apply_document_view(writer, value):
    from pypdf.generic import (ArrayObject, BooleanObject, DictionaryObject, FloatObject,
                               NameObject, NullObject, TextStringObject)
    from decimal import Decimal
    class ViewNumber(FloatObject):
        # Retain the accepted decimal operands without changing the writer
        # policy used for page geometry or other document numbers.
        def write_to_stream(self, stream, encryption_key=None):
            stream.write(format(Decimal(str(float(self))), 'f').encode('ascii'))
    view = validate_document_view(value, len(writer.pages))
    if 'pageMode' in view:
        writer._root_object[NameObject('/PageMode')] = NameObject('/' + view['pageMode'])
    if 'language' in view:
        writer._root_object[NameObject('/Lang')] = TextStringObject(view['language'])
    if 'displayDocTitle' in view:
        preferences = writer._root_object.get('/ViewerPreferences')
        preferences = DictionaryObject() if preferences is None else preferences.get_object()
        preferences[NameObject('/DisplayDocTitle')] = BooleanObject(view['displayDocTitle'])
        writer._root_object[NameObject('/ViewerPreferences')] = preferences
    if 'destination' in view:
        dest = view['destination']
        writer._root_object[NameObject('/OpenAction')] = ArrayObject([
            writer.pages[dest['page'] - 1].indirect_reference, NameObject('/' + dest['kind']),
            *[NullObject() if v is None else ViewNumber(v) for v in dest['parameters']]])
    return view


def glyph_unicode_plan(html):
    """Resolve explicit glyph registrations without changing the visible text.

    Only the generated JSON blocks are read; input JavaScript is never executed
    by this adapter. A verified original glyph name and a unique display-font
    variant are required for each affected run.
    """
    document = re.search(r'<script\s+type="application/json"\s+id="baren-document"'
                         r'(?:\s+data-bitmap-origin="[^"]*")?>(.*?)</script>', html, re.S)
    if not document:
        return None
    ir = json.loads(document[1])
    generation = ir.get('pdfGenerateUnicode', 1)
    if type(generation) is not int or not -2_147_483_647 <= generation <= 2_147_483_647:
        raise ValueError('Invalid final PDF Unicode generation setting')
    if generation <= 0:
        raise ValueError('WebKit PDF output does not support disabling ToUnicode generation (pdfgentounicode <= 0)')
    registrations = ir.get('pdfGlyphToUnicodeMappings')
    if not registrations:
        return None
    if not isinstance(registrations, dict) or len(registrations) > 100_000:
        raise ValueError('Invalid explicit PDF glyph registration table')
    for name, value in registrations.items():
        if not isinstance(name, str) or not name:
            raise ValueError('Invalid explicit PDF glyph name')
        if value is not None:
            if (not isinstance(value, str) or not re.fullmatch(r'[0-9A-F]+', value)
                    or len(value) % 4 or len(value) > 4096):
                raise ValueError('PDF glyph destination is not supported UTF-16BE: ' + name)
            try:
                bytes.fromhex(value).decode('utf-16-be')
            except UnicodeError as exc:
                raise ValueError('PDF glyph destination is not supported UTF-16BE: ' + name) from exc
    catalog_match = re.search(r'<script>window\.BarenCM=(.*?);</script>', html, re.S)
    catalog = json.loads(catalog_match[1]) if catalog_match else {}
    if not isinstance(catalog, dict):
        raise ValueError('Invalid PDF glyph font catalog')
    generic = any(not key.startswith('tfm:') for key in registrations)
    fonts = {}
    marks = re.compile(r'[\u0300-\u0304\u0306-\u0308\u030a-\u030c\u0327\u20d7]+$')
    for page in ir.get('pages', []):
        for run in page.get('runs', []):
            name = run.get('texFont')
            if not name:
                if generic and run.get('text', '').strip():
                    raise ValueError('Explicit PDF glyph mappings require a verified TeX font for every text run')
                continue
            relevant = generic or any(key.startswith('tfm:' + name + '/') for key in registrations)
            if not relevant:
                continue
            face = catalog.get(name, {})
            names, slots = face.get('glyphNames'), face.get('slots')
            if not isinstance(names, list) or not isinstance(slots, list) or len(names) != len(slots):
                raise ValueError('Original PDF glyph names are unavailable for TeX font: ' + name)
            slot = run.get('texSlot')
            if type(slot) is not int or not 0 <= slot < len(names):
                raise ValueError('Invalid TeX slot for explicit PDF glyph mapping: ' + name)
            glyph = names[slot]
            specific = 'tfm:' + name + '/' + glyph
            key = specific if specific in registrations else glyph
            if key not in registrations:
                continue
            mapping = slots[slot]
            text = run.get('text', '')
            base = marks.sub('', text)
            if text != base and base not in mapping and base in ('i', 'j'):
                dotless = {'i': 'ı', 'j': 'ȷ'}[base]
                if dotless in mapping:
                    base = dotless
            variant = mapping.get(base)
            if type(variant) is not int or variant < 0 or not text:
                raise ValueError('Explicit PDF glyph mapping is unavailable for a path-only glyph: ' + name + '/' + glyph)
            family = face.get('id', '') + 'v' + str(variant)
            if not re.fullmatch(r'Baren[A-Za-z0-9]+v[0-9]+', family):
                raise ValueError('Invalid generated PDF font identity')
            plan = fonts.setdefault(family, {'texFont': name, 'destinations': {}, 'glyphs': {}})
            if plan['texFont'] != name:
                raise ValueError('Ambiguous generated PDF font identity: ' + family)
            # Each generated variant has at most one glyph per Unicode value.
            # Include the logical ligature spelling as well as its presentation
            # form so already-normalized WebKit PDFs can be checked independently.
            sources = []
            for char, selected in mapping.items():
                if selected != variant:
                    continue
                if char == ' ':
                    # The generated font reserves U+0020 for inferred glue,
                    # independently of a TeX slot that also denotes space.
                    raise ValueError('Explicit mapping of the synthetic PDF space is unsupported')
                hexadecimal = char.encode('utf-16-be').hex().upper()
                target = registrations[key]
                if hexadecimal in plan['destinations'] and plan['destinations'][hexadecimal] != target:
                    raise ValueError('Ambiguous PDF glyph destination in ' + family)
                plan['destinations'][hexadecimal] = target
                sources.append(hexadecimal)
            plan['glyphs'][str(slot)] = sorted(sources)
    return {'fonts': fonts}


def rewrite_glyph_cmap(cmap, destinations, *, normalize_ligatures=False, matched_sources=None):
    """Rewrite only ToUnicode entries, using their original Unicode destination.

    WebKit's font program, glyph codes, advances and page streams are untouched.
    Suppression removes the CMap entry; it does not hide the painted glyph or
    promise that a PDF consumer will not infer text from another font table.
    """
    counts = {'mapped': 0, 'suppressed': 0}
    seen = set()
    ligatures = {f'{0xFB00 + i:04X}': text.encode('utf-16-be').hex().upper()
                 for i, text in enumerate(('ff', 'fi', 'fl', 'ffi', 'ffl'))}

    def convert(match):
        declared, kind, body = int(match[1]), match[2], match[3]
        clean = re.sub(rb'%[^\r\n]*', b'', body)
        entries = []
        if kind == b'bfchar':
            pattern = rb'<([0-9A-Fa-f]+)>\s*<([0-9A-Fa-f]+)>'
            rows = list(re.finditer(pattern, clean))
            if re.sub(pattern, b'', clean).strip() or len(rows) != declared:
                raise ValueError('Unsupported WebKit ToUnicode bfchar block')
            entries = [(row[1], row[2]) for row in rows]
        else:
            pattern = rb'<([0-9A-Fa-f]+)>\s*<([0-9A-Fa-f]+)>\s*(?:<([0-9A-Fa-f]+)>|(\[[^\]]*\]))'
            rows = list(re.finditer(pattern, clean))
            if re.sub(pattern, b'', clean).strip() or len(rows) != declared:
                raise ValueError('Unsupported WebKit ToUnicode bfrange block')
            for row in rows:
                first, last = int(row[1], 16), int(row[2], 16)
                length = last - first + 1
                if len(row[1]) != len(row[2]) or not 0 < length <= 65536:
                    raise ValueError('Invalid WebKit ToUnicode source range')
                if row[4] is not None:
                    array = row[4][1:-1]
                    values = re.findall(rb'<([0-9A-Fa-f]+)>', array)
                    if re.sub(rb'<[0-9A-Fa-f]+>', b'', array).strip() or len(values) != length:
                        raise ValueError('Invalid WebKit ToUnicode destination array')
                else:
                    initial, width = int(row[3], 16), len(row[3])
                    if initial + length - 1 >= 16 ** width:
                        raise ValueError('Overflow in WebKit ToUnicode destination range')
                    values = [f'{initial+i:0{width}X}'.encode() for i in range(length)]
                entries.extend((f'{first+i:0{len(row[1])}X}'.encode(), value)
                               for i, value in enumerate(values))
        if len(entries) > 65536:
            raise ValueError('WebKit ToUnicode mapping limit exceeded')
        changed, output = False, []
        for source, destination in entries:
            if len(source) % 2 or not 0 < len(source) <= 8 or len(destination) % 2:
                raise ValueError('Unsupported WebKit ToUnicode code width')
            canonical = source.upper()
            if canonical in seen:
                raise ValueError('Duplicate WebKit ToUnicode source code')
            seen.add(canonical)
            value = destination.decode('ascii').upper()
            if value in destinations:
                if matched_sources is not None:
                    matched_sources.add(value)
                target = destinations[value]
                if target is None:
                    counts['suppressed'] += 1
                    changed = True
                    continue
                counts['mapped'] += 1
            else:
                target = ligatures.get(value, value) if normalize_ligatures else value
            changed |= target != value
            output.append(b'<' + source + b'> <' + target.encode('ascii') + b'>')
        if not changed:
            return match[0]
        return b'\n'.join(str(len(output[i:i+100])).encode() + b' beginbfchar\n'
                          + b'\n'.join(output[i:i+100]) + b'\nendbfchar'
                          for i in range(0, len(output), 100))

    block = re.compile(rb'(\d+)\s+begin(bfchar|bfrange)\b(.*?)\bend\2\b', re.S)
    # Do not accept a valid prefix while silently ignoring an incomplete,
    # nested, or differently terminated mapping block later in the stream.
    masked = re.sub(rb'%[^\r\n]*', lambda m: b' ' * len(m[0]), cmap)
    remaining = block.sub(b'', masked)
    if re.search(rb'\b(?:begin|end)(?:bfchar|bfrange)\b', remaining):
        raise ValueError('Incomplete WebKit ToUnicode mapping block')
    parts, cursor = [], 0
    for match in block.finditer(masked):
        parts.append(cmap[cursor:match.start()])
        parts.append(convert([cmap[match.start():match.end()], match[1], match[2],
                              cmap[match.start(3):match.end(3)]]))
        cursor = match.end()
    parts.append(cmap[cursor:])
    return b''.join(parts), counts


def paper_mm(pages, width, height):
    """Convert measured CSS pixels to physical dimensions for GTK's print backend."""
    if (width is None) != (height is None):
        raise ValueError("Supply both --width-mm and --height-mm")
    if not pages:
        raise ValueError("The document has no pages")
    for page in pages:
        for key in ('width', 'height'):
            if not math.isfinite(page[key]) or page[key] <= 0:
                raise ValueError(f"Invalid {key} of page")
        for override, key in ((width, 'width'), (height, 'height')):
            if override is not None and (not math.isfinite(override) or override <= 0
                                         or abs(override - page[key] * 25.4 / 96) > 0.1):
                raise ValueError("Requested paper differs from HTML page geometry")
    if width is not None:
        return width, height
    # WebKitGTK uses one sheet for the whole job. Paint each logical sheet at
    # its original scale in the upper left, then crop to that page's own bounds.
    return tuple(max(page[key] for page in pages) * 25.4 / 96 for key in ('width', 'height'))


def pdf_date_from_epoch(value):
    if value is None:
        return None
    if not re.fullmatch(r'[+-]?[0-9]+', value):
        raise ValueError("SOURCE_DATE_EPOCH must be a signed integer in seconds")
    try:
        instant = datetime(1970, 1, 1, tzinfo=timezone.utc) + timedelta(seconds=int(value))
    except (ValueError, OverflowError) as exc:
        raise ValueError("SOURCE_DATE_EPOCH is outside the PDF date range") from exc
    return f"D:{instant.year:04d}" + instant.strftime("%m%d%H%M%SZ")


def load_gtk():
    try:
        import gi
        gi.require_version('Gtk', '3.0')
        for api in ('4.1', '4.0'):
            try:
                gi.require_version('WebKit2', api)
                break
            except ValueError:
                pass
        else:
            raise RuntimeError("Install gir1.2-webkit2-4.1 (or 4.0) and python3-gi")
        from gi.repository import GLib, Gtk, WebKit2
    except ImportError as exc:
        raise RuntimeError("Use /usr/bin/python3 with python3-gi and gir1.2-webkit2-4.1") from exc
    version = (WebKit2.get_major_version(), WebKit2.get_minor_version(), WebKit2.get_micro_version())
    if version < (2, 40, 0):
        raise RuntimeError(f"WebKitGTK 2.40 or later required, found {version}")
    if not Gtk.init_check()[0]:
        raise RuntimeError("No GTK display; use xvfb-run -a or an active Linux display")
    return GLib, Gtk, WebKit2, '.'.join(map(str, version))


def render(source, target, width, height, timeout, *, inspect_selection=True):
    # The file backend is a virtual printer. Fix its locale to locate it by name.
    os.environ['GTK_PRINT_BACKENDS'] = 'file'
    os.environ['LC_ALL'] = 'C.UTF-8'
    os.environ['LANGUAGE'] = 'C'
    html = source.read_text(encoding='utf-8')
    unicode_plan = glyph_unicode_plan(html)
    view_plan = document_view_plan(html)
    GLib, Gtk, WebKit2, version = load_gtk()
    Gtk.Settings.get_default().set_property('gtk-print-backends', 'file')
    view = WebKit2.WebView(
        web_context=WebKit2.WebContext.new_ephemeral(),
        default_content_security_policy=POLICY,
    )
    view.get_settings().set_print_backgrounds(True)
    view.get_settings().set_enable_dns_prefetching(False)
    # A mapped window is necessary for layout and animation-frame callbacks, even on Xvfb.
    window = Gtk.Window()
    window.set_default_size(1000, 800)
    window.add(view)
    loop = GLib.MainLoop()
    error = None
    operation = None
    report = None
    started = time.monotonic()

    def fail(message):
        nonlocal error
        if error is None:
            error = str(message)
        loop.quit()

    def check_navigation(_, decision, kind):
        if kind == WebKit2.PolicyDecisionType.NEW_WINDOW_ACTION:
            decision.ignore()
            return True
        if kind == WebKit2.PolicyDecisionType.NAVIGATION_ACTION:
            uri = decision.get_navigation_action().get_request().get_uri() or ''
            if uri.partition('#')[0] not in ('', 'about:blank'):
                decision.ignore()
                fail(f"Unexpected navigation while printing: {uri}")
                return True
        return False

    def failed_loading(_, event, uri, reason):
        fail(reason.message)
        return True

    def printed(_):
        loop.quit()

    def measured(webview, result, *_):
        nonlocal operation, report
        try:
            value = webview.call_async_javascript_function_finish(result)
            report = json.loads(value.to_string())
            w, h = paper_mm(report['pages'], width, height)
            # Give fixed-size DOM pages a physical sheet large enough to avoid overflow
            # from GTK's integral-point paper rounding. The output box below
            # restores the author's page size without scaling any painted mark.
            def sheet_mm(mm):
                # Three integral PDF points correspond to four integral CSS pixels.
                return 3 * math.ceil((mm*72/25.4+1)/3)*25.4/72
            paper = Gtk.PaperSize.new_custom('baren', 'Baren', sheet_mm(w), sheet_mm(h), Gtk.Unit.MM)
            setup = Gtk.PageSetup()
            setup.set_paper_size(paper)
            setup.set_left_margin(0, Gtk.Unit.MM)
            setup.set_right_margin(0, Gtk.Unit.MM)
            setup.set_top_margin(0, Gtk.Unit.MM)
            setup.set_bottom_margin(0, Gtk.Unit.MM)
            settings = Gtk.PrintSettings()
            settings.set_paper_size(paper)
            settings.set_scale(100.0)
            settings.set_printer('Print to File')
            settings.set('output-file-format', 'pdf')
            settings.set('output-uri', target.as_uri())
            operation = WebKit2.PrintOperation.new(webview)
            operation.set_page_setup(setup)
            operation.set_print_settings(settings)
            operation.connect('failed', lambda _, err: fail(err.message))
            operation.connect('finished', printed)
            # PyGObject releases differ in how they escape the C method name.
            printer = getattr(operation, 'print_', None) or getattr(operation, 'print')
            printer()
        except Exception as exc:
            fail(exc)

    def load_changed(webview, event):
        if event != WebKit2.LoadEvent.FINISHED:
            return
        try:
            # Only the inspection report consumes selected DOM text. The PDF
            # uses WebKit's native text output and measured link rectangles.
            script = "const inspectSelection = " + ("true" if inspect_selection else "false") + ";\n" + MEASURE_PAGES
            webview.call_async_javascript_function(
                script, -1, None, None, None, None, measured, None
            )
        except Exception as exc:
            fail(exc)

    def expired():
        fail(f"WebKit did not finish within {timeout:g} s")
        return GLib.SOURCE_REMOVE

    view.connect('decide-policy', check_navigation)
    view.connect('load-changed', load_changed)
    view.connect('load-failed', failed_loading)
    view.connect('web-process-terminated', lambda _, reason: fail(f"Web process terminated: {reason.value_nick}"))
    timer = GLib.timeout_source_new(max(1, int(timeout * 1000)))
    timer.set_callback(lambda *_: expired())
    timer.attach(None)
    try:
        window.show_all()
        view.load_html(html, 'about:blank')
        if error is None:
            loop.run()
    finally:
        timer.destroy()
        window.destroy()
    if error:
        raise RuntimeError(error)
    if report is None:
        raise RuntimeError("Print completed without page geometry")
    with target.open('rb') as pdf:
        if pdf.read(5) != b'%PDF-':
            raise RuntimeError("WebKit did not produce a PDF")
        pdf.seek(max(0, target.stat().st_size - 1024))
        if b'%%EOF' not in pdf.read():
            raise RuntimeError("Print output lacks a PDF end marker")
    if view_plan is not None:
        report['pdf_document_view'] = view_plan
    report.update(engine='WebKitGTK', version=version, elapsed_seconds=round(time.monotonic()-started, 4))
    if unicode_plan is not None:
        report['pdf_glyph_unicode_plan'] = unicode_plan
    return report


def logical_ligatures(cmap):
    """Expand Western presentation forms in a WebKit-generated PDF ToUnicode map."""
    letters = {0xFB00: 'ff', 0xFB01: 'fi', 0xFB02: 'fl', 0xFB03: 'ffi', 0xFB04: 'ffl'}
    # WebKit can encode adjacent Unicode values as one bfrange. Write those
    # ranges as explicit arrays whenever a destination becomes a string.
    def expand(code):
        word = letters.get(int(code, 16))
        return word.encode('utf-16-be').hex().upper().encode() if word else code

    def bfchar(block):
        return re.sub(rb'(<[0-9A-Fa-f]+>\s+)<([0-9A-Fa-f]{4})>',
                      lambda m: m[1] + b'<' + expand(m[2]) + b'>', block[0])

    def bfrange(block):
        def row(match):
            src0, src1, dst, array = match.groups()
            if array is not None:
                replaced = re.sub(rb'<([0-9A-Fa-f]{4})>', lambda m: b'<' + expand(m[1]) + b'>', array)
                return b'<' + src0 + b'> <' + src1 + b'> ' + replaced
            if len(dst) != 4:
                return match[0]
            start = int(dst, 16)
            length = int(src1, 16) - int(src0, 16) + 1
            if start > 0xFB04 or start + length <= 0xFB00:
                return match[0]
            if not 0 < length <= 0x10000 or start + length > 0x10000:
                raise ValueError('Invalid WebKit ToUnicode range')
            mapped = [b'<' + expand(f'{start+i:04X}'.encode()) + b'>' for i in range(length)]
            return b'<' + src0 + b'> <' + src1 + b'> [' + b' '.join(mapped) + b']'
        return re.sub(rb'<([0-9A-Fa-f]+)>\s*<([0-9A-Fa-f]+)>\s*(?:<([0-9A-Fa-f]+)>|(\[[^\]]*\]))', row, block[0])

    cmap = re.sub(rb'\bbeginbfchar\b.*?\bendbfchar\b', bfchar, cmap, flags=re.S)
    return re.sub(rb'\bbeginbfrange\b.*?\bendbfrange\b', bfrange, cmap, flags=re.S)


def pdf_fonts(writer):
    """Visit shared page and form font dictionaries once, including Type 0 fonts."""
    seen_resources, seen_fonts = set(), set()
    pending = [page.get('/Resources') for page in writer.pages]
    while pending:
        reference = pending.pop()
        if reference is None:
            continue
        resources = reference.get_object()
        if id(resources) in seen_resources:
            continue
        seen_resources.add(id(resources))
        if len(seen_resources) > 16_384:
            raise ValueError('PDF resource traversal limit exceeded')
        fonts = resources.get('/Font')
        if fonts:
            for reference in fonts.get_object().values():
                font = reference.get_object()
                if id(font) not in seen_fonts:
                    seen_fonts.add(id(font))
                    yield font
        objects = resources.get('/XObject')
        if objects:
            for reference in objects.get_object().values():
                form = reference.get_object()
                if form.get('/Subtype') == '/Form':
                    pending.append(form.get('/Resources'))


def restore_ligatures(writer, unicode_plan=None):
    from pypdf.generic import DecodedStreamObject, NameObject
    plans = unicode_plan.get('fonts', {}) if unicode_plan is not None else {}
    used = set()
    matched = {family: set() for family in plans}
    summary = {'fonts': 0, 'mapped': 0, 'suppressed': 0}
    for font in pdf_fonts(writer):
        descriptor = font.get('/FontDescriptor')
        if not descriptor and font.get('/Subtype') == '/Type0':
            descendants = font.get('/DescendantFonts')
            if descendants and len(descendants) == 1:
                descriptor = descendants[0].get_object().get('/FontDescriptor')
        name = str(descriptor.get_object().get('/FontName', '')) if descriptor else str(font.get('/BaseFont', ''))
        family = re.sub(r'^/(?:[A-Z]{6}\+)?', '', name)
        cmap = font.get('/ToUnicode')
        # All these generated catalogs map TeX ligature slots to the
        # corresponding source letters. Keep other PDF fonts untouched.
        generated = bool(re.fullmatch(r'Baren(?:(?:Forms|LM)\d+|(?:Termes|LocalNimbus)ptm[rb][ciob]?7t)v\d+', family))
        plan = plans.get(family)
        if plan is None and not generated:
            continue
        if not cmap:
            if plan is not None:
                raise ValueError('Explicit glyph registration requires a PDF ToUnicode map: ' + family)
            continue
        before = cmap.get_object().get_data()
        if plan is not None:
            after, counts = rewrite_glyph_cmap(before, plan['destinations'], normalize_ligatures=generated,
                                               matched_sources=matched[family])
            used.add(family)
            if counts['mapped'] or counts['suppressed']:
                summary['fonts'] += 1
            summary['mapped'] += counts['mapped']
            summary['suppressed'] += counts['suppressed']
        else:
            after = logical_ligatures(before)
        if after != before:
            replacement = DecodedStreamObject()
            replacement.set_data(after)
            font[NameObject('/ToUnicode')] = writer._add_object(replacement)
    if missing := set(plans) - used:
        raise ValueError('Registered display fonts are missing from PDF: ' + ', '.join(sorted(missing)))
    for family, plan in plans.items():
        # A single physical font can be split across several PDF subsets.
        # Require every used registered glyph across the whole family, with
        # any one of its equivalent presentation/logical spellings sufficient.
        groups = plan.get('glyphs')
        if groups is None:
            groups = {key: [key] for key in plan['destinations']}
        if absent := [slot for slot, sources in groups.items() if not matched[family].intersection(sources)]:
            raise ValueError('Registered glyphs could not be identified in PDF font: '
                             + family + ' (slots ' + ', '.join(sorted(absent)) + ')')
    return summary


def driver_text(field, error):
    if not isinstance(field, str):
        raise ValueError(error)
    if len(field) > 2048 or len(field) % 2 or not re.fullmatch('[0-9a-f]*', field):
        raise ValueError(error)
    raw = bytes.fromhex(field)
    try:
        if raw.startswith(b'\xfe\xff'):
            if len(raw) == 2:
                raise ValueError(error)
            value = raw[2:].decode('utf-16-be')
        else:
            value = raw.decode('ascii')
    except UnicodeError as exc:
        raise ValueError(error) from exc
    if any(ord(c) < 32 or ord(c) == 127 for c in value):
        raise ValueError(error)
    return value


def write_outline_tree(writer, entries, error, *, direct):
    """Both drivers declare direct child counts in preorder, with signed openness."""
    from pypdf.generic import ByteStringObject, DictionaryObject, NameObject, NumberObject, TextStringObject

    # A stack of (parent, remaining direct children) uses the pdfmark
    # preorder. Compute visible descendants separately for PDF /Count.
    stack = []
    parents = []
    nodes = []
    for count, title, key, encoded in entries:
        parent = stack[-1][0] if stack else None
        entry = writer.add_outline_item(title=title, page_number=None,
                                        parent=None if parent is None else nodes[parent], is_open=count >= 0)
        if encoded is not None:
            # pypdf would otherwise silently recode an ASCII-only UTF-16
            # title into PDFDocEncoding. Keep actions and names separate.
            entry.get_object()[NameObject('/Title')] = ByteStringObject(encoded)
        # A missing pdfTeX destination leaves the title without an action.
        if direct and key is not None:
            entry.get_object()[NameObject('/A')] = DictionaryObject({
                NameObject('/S'): NameObject('/GoTo'), NameObject('/D'): TextStringObject(key),
            })
        elif not direct:
            entry.get_object()[NameObject('/Dest')] = ByteStringObject(bytes.fromhex(key))
        if stack:
            stack[-1][1] -= 1
        if count:
            if len(stack) >= 64:
                raise ValueError(error)
            stack.append([len(nodes), abs(count)])
        while stack and not stack[-1][1]:
            stack.pop()
        parents.append(parent)
        nodes.append(entry)
    if stack:
        raise ValueError(error)
    if nodes:
        visible = [0] * len(nodes)
        total = 0
        for i in reversed(range(len(nodes))):
            count = visible[i] if entries[i][0] >= 0 else -visible[i]
            entry = nodes[i].get_object()
            if count:
                entry[NameObject('/Count')] = NumberObject(count)
            else:
                entry.pop('/Count', None)
            if parents[i] is None:
                total += 1 + max(0, count)
            else:
                visible[parents[i]] += 1 + max(0, count)
        writer.get_outline_root()[NameObject('/Count')] = NumberObject(total)
    return len(nodes)


def install_pdftex_outlines(writer, pages, targets, report):
    error = 'Invalid PDF outline'
    if any(page.get('pdfOutlines') is not None for page in pages[1:]):
        raise ValueError(error)
    items = pages[0].get('pdfOutlines') if pages else None
    if items is None:
        return
    if (not isinstance(items, list) or not 1 <= len(items) <= 65535
            or any(p.get('hdvipsNavigation') is not None for p in pages)):
        raise ValueError(error)
    entries = []
    size = 0
    for item in items:
        if not isinstance(item, dict) or set(item) - {'titleUTF16BE', 'unresolved'} != {'target', 'title', 'count'}:
            raise ValueError(error)
        key, title, count = item['target'], item['title'], item['count']
        if (not valid_pdftex_target(key, targets, item) or not valid_pdftex_text(title) or not title
                or type(count) is not int or abs(count) > 65535):
            raise ValueError(error)
        size += len(key) + len(title.encode('utf-8')) + 32
        if size > 4194304:
            raise ValueError(error)
        encoded = None
        if 'titleUTF16BE' in item:
            if item['titleUTF16BE'] is not True or len(title.encode('utf-16-be')) > 1022:
                raise ValueError(error)
            encoded = b'\xfe\xff' + title.encode('utf-16-be')
        entries.append((count, title, None if 'unresolved' in item else key, encoded))
    report['pdf_pdftex_outlines'] = write_outline_tree(writer, entries, error, direct=True)


def write_page_labels(writer, labels, page_count, error):
    """Write the checked label ranges of either driver to the catalog."""
    from pypdf.generic import ArrayObject, ByteStringObject, DictionaryObject, NameObject, NumberObject

    if not isinstance(labels, list) or not 1 <= len(labels) <= 4096:
        raise ValueError(error)
    nums = ArrayObject()
    previous = -1
    digits = 0
    for row in labels:
        if not isinstance(row, dict) or set(row) - {'prefixHex'} != {'index', 'start', 'style'}:
            raise ValueError(error)
        index, start, style = row['index'], row['start'], row['style']
        if (type(index) is not int or not previous < index < page_count or (previous < 0 and index)
                or type(start) is not int or not 1 <= start <= 2147483647
                or style not in ('D', 'r', 'R', 'a', 'A', 'blank') or (style == 'blank' and start != 1)):
            raise ValueError(error)
        prefix = b''
        if 'prefixHex' in row:
            if not driver_text(row['prefixHex'], error):
                raise ValueError(error)
            prefix = bytes.fromhex(row['prefixHex'])
            digits += len(row['prefixHex'])
            if digits > 2097152:
                raise ValueError(error)
        value = DictionaryObject()
        if prefix or style == 'blank':
            value[NameObject('/P')] = ByteStringObject(prefix)
        if style != 'blank':
            value[NameObject('/S')] = NameObject('/' + style)
            if start != 1:
                value[NameObject('/St')] = NumberObject(start)
        nums.extend((NumberObject(index), value))
        previous = index
    writer._root_object[NameObject('/PageLabels')] = DictionaryObject({NameObject('/Nums'): nums})
    return len(labels)


def install_pdftex_page_labels(writer, pages, report):
    error = 'Invalid PDF page labels'
    if any('pdfPageLabels' in page for page in pages[1:]):
        raise ValueError(error)
    if not pages or 'pdfPageLabels' not in pages[0]:
        return
    if any(page.get('hdvipsNavigation') is not None or page.get('hdvipsDocInfo') is not None
           or page.get('driverDestinations') or any('hdvipsLink' in link for link in page['links'])
           for page in pages):
        raise ValueError(error)
    labels = pages[0]['pdfPageLabels']
    report['pdf_pdftex_label_ranges'] = write_page_labels(writer, labels, len(pages), error)


def install_driver_navigation(writer, pages, report):
    """Use byte destinations from the same name tree as the shipped DVI."""
    error = 'Invalid hdvips navigation'
    if any(page.get('hdvipsNavigation') is not None for page in pages[1:]):
        raise ValueError(error)
    data = pages[0].get('hdvipsNavigation') if pages else None
    if data is None:
        return
    if not isinstance(data, dict) or set(data) - {'outlines', 'labels'}:
        raise ValueError(error)
    outlines = data.get('outlines')
    if not isinstance(outlines, list) or len(outlines) > 65535 or not (outlines or 'labels' in data):
        raise ValueError(error)
    names = {row['nameHex'] for page in pages for row in page.get('driverDestinations', [])}
    entries = []
    for item in outlines:
        if not isinstance(item, dict) or set(item) != {'nameHex', 'titleHex', 'count'}:
            raise ValueError(error)
        key, count = item['nameHex'], item['count']
        if (not isinstance(key, str) or not key or key not in names or b'\0' in bytes.fromhex(key)
                or type(count) is not int or abs(count) > 65535):
            raise ValueError(error)
        title = driver_text(item['titleHex'], error)
        if not title:
            raise ValueError(error)
        entries.append((count, title, key, bytes.fromhex(item['titleHex'])))
    if entries:
        report['pdf_hdvips_outlines'] = write_outline_tree(writer, entries, error, direct=False)
    if 'labels' in data:
        report['pdf_hdvips_label_ranges'] = write_page_labels(writer, data['labels'], len(pages), error)


def driver_info_fields(info):
    """Match the named hdvips fields. UTF-16BE requires a BOM and complete scalars."""
    creator = 'LaTeX with hyperref'
    if info == 'default':
        return ('', '', '', '', creator)
    error = 'Invalid hdvips document information'
    # 4322 bytes of text after reserving the fixed DVI syntax and
    # quoting each byte as four characters. Allow the tag and separators.
    if not isinstance(info, str) or len(info) > 2 * 4322 + 9:
        raise ValueError(error)
    tag, _, data = info.partition(':')
    fields = data.split('/')
    if tag == 'hex5' and len(fields) == 5:
        if sum(map(len, fields)) > 2 * 4322:
            raise ValueError(error)
        custom_hex = fields.pop()
        if custom_hex == creator.encode('ascii').hex():
            raise ValueError(error)
        creator = driver_text(custom_hex, error)
    elif tag != 'hex' or len(fields) != 4 or not any(fields):
        raise ValueError(error)
    return (*[driver_text(field, error) for field in fields], creator)


def install_driver_destinations(writer, pages):
    """Merge the driver's byte-string targets without a DOM-coordinate conversion."""
    from pypdf.generic import ArrayObject, ByteStringObject, FloatObject, NameObject, NullObject
    targets = {}
    for index, page in enumerate(pages):
        rows = page.get('driverDestinations', [])
        if not isinstance(rows, list):
            raise ValueError('Invalid hdvips destination list')
        for row in rows:
            if not isinstance(row, dict) or set(row) != {'nameHex', 'xBP', 'yBP'}:
                raise ValueError('Invalid hdvips destination')
            name = row['nameHex']
            if not isinstance(name, str) or len(name) > 2048 or not re.fullmatch(r'(?:[0-9a-f]{2})*', name):
                raise ValueError('Invalid hdvips byte name')
            key = bytes.fromhex(name)
            coords = (row['xBP'], row['yBP'])
            if not all(type(v) in (int, float) and abs(v) <= 4_000_000 for v in coords):
                raise ValueError('Invalid hdvips coordinates')
            if key in targets or len(targets) >= 65535:
                raise ValueError('Duplicate or excessive hdvips destinations')
            dest = ArrayObject([writer.pages[index].indirect_reference, NameObject('/XYZ'),
                                FloatObject(coords[0]), FloatObject(coords[1]), NullObject()])
            targets[key] = (ByteStringObject(key), dest)
    count = len(targets)
    if count:
        # A PDF name tree is sorted by the actual encoded bytes, not by
        # Unicode code point. Even an empty byte string is a valid key.
        existing = writer.get_named_dest_root()
        for index in range(0, len(existing), 2):
            title = existing[index]
            if isinstance(title, bytes):
                raw = bytes(title)
            else:
                # pypdf 3.17 can return an unhashable bytearray and can
                # shorten a BOM-prefixed key on write. A matching GoTo in
                # another object must never be stranded by that conversion.
                raw = bytes(title.get_encoded_bytes())
                if title.autodetect_utf16 and bytes(title.original_bytes) != raw:
                    raise ValueError('PDF writer would change a UTF-16 destination name')
            if raw in targets:
                raise ValueError('Conflicting PDF destination names')
            targets[raw] = (title, existing[index + 1])
        del existing[:]
        for key in sorted(targets):
            existing.extend(targets[key])
    return count


def valid_driver_uri(value):
    """Validate a literal address, without repairing or normalizing untrusted data."""
    if not isinstance(value, str) or len(value) > 1024 or re.search(r'[^\x21-\x7e]', value):
        return False

    def host(name):
        if re.search(r'(?:^|\.)(?:[0-9]+|0x[0-9a-f]*)$', name, re.I):
            return False
        return len(name) <= 253 and all(
            re.fullmatch(r'[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?', label, re.I)
            for label in name.split('.')
        )

    mail = re.fullmatch(r'mailto:([a-z0-9._+-]{1,64})@([a-z0-9.-]+)', value, re.I)
    if mail:
        local = mail[1]
        return host(mail[2]) and not (local.startswith('.') or local.endswith('.') or '..' in local)
    web = re.fullmatch(r"https?://([a-z0-9.-]+)(?::([0-9]{1,5}))?([/?#][a-z0-9\-._~:/?#@!$&'()*+,;=%]*)?", value, re.I)
    return bool(web and host(web[1]) and (not web[2] or 1 <= int(web[2]) <= 65535)
                and not re.search(r'%(?![0-9a-f]{2})|%(?:[01][0-9a-f]|7f|5c)', web[3] or '', re.I))


def install_driver_link(writer, index, data, names):
    """The annotation rectangle is a device measurement, independent of DOM glyph bounds."""
    from pypdf.annotations import Link
    from pypdf.generic import ArrayObject, ByteStringObject, FloatObject, NameObject

    error = 'Invalid hdvips link annotation'
    fields = {'nameHex', 'rectBP', 'color', 'borderWidth', 'highlight'}
    if not isinstance(data, dict) or set(data) not in (fields, fields | {'uri'}, fields | {'unresolved'}):
        raise ValueError(error)
    name, rect, color = data['nameHex'], data['rectBP'], data['color']
    unresolved = 'unresolved' in data
    if unresolved and data['unresolved'] is not True:
        raise ValueError(error)
    if 'uri' in data:
        if name != '' or not valid_driver_uri(data['uri']):
            raise ValueError(error)
    elif (not isinstance(name, str) or not re.fullmatch(r'(?:[0-9a-f]{2}){1,1024}', name)
          or (name in names) == unresolved or b'\0' in bytes.fromhex(name)):
        raise ValueError(error)
    width, highlight = data['borderWidth'], data['highlight']
    if (not isinstance(rect, list) or len(rect) != 4
            or not all(type(n) in (int, float) and abs(n) <= 4_000_000 for n in rect)
            or rect[2] <= rect[0] or rect[3] <= rect[1]
            or not isinstance(color, list) or len(color) != 3
            or not all(type(n) in (int, float) and 0 <= n <= 1 for n in color)
            or type(width) not in (int, float) or not 0 <= width <= 32
            or highlight not in ('N', 'I', 'P', 'O')):
        raise ValueError(error)
    if unresolved:
        # A named /Dest may be absent from the name tree. Do not create
        # a page reference or URI to stand in for the missing target.
        from pypdf.generic import DictionaryObject, RectangleObject
        annotation = DictionaryObject({
            NameObject('/Type'): NameObject('/Annot'), NameObject('/Subtype'): NameObject('/Link'),
            NameObject('/Rect'): RectangleObject(tuple(rect)),
        })
    else:
        annotation = (Link(rect=tuple(rect), url=data['uri']) if 'uri' in data
                      else Link(rect=tuple(rect), target_page_index=names[name]))
    written = writer.add_annotation(page_number=index, annotation=annotation)
    if 'uri' not in data:
        written[NameObject('/Dest')] = ByteStringObject(bytes.fromhex(name))
    written[NameObject('/C')] = ArrayObject(FloatObject(n) for n in color)
    written[NameObject('/H')] = NameObject('/' + highlight)
    written[NameObject('/Border')] = ArrayObject(FloatObject(n) for n in (0, 0, width))


def valid_pdftex_text(value):
    return (isinstance(value, str) and len(value) <= 1024
            and not re.search(r'[\x00-\x1f\x7f\ud800-\udfff]', value)
            and (value.isascii() or len(value.encode('utf-16-be')) <= 1022))


def valid_pdftex_target(name, targets, item):
    # An item is marked exactly when no page has the name it refers to.
    unresolved = 'unresolved' in item
    if unresolved and item['unresolved'] is not True:
        return False
    return (isinstance(name, str) and re.fullmatch(r'[A-Za-z0-9*:._-]{1,256}', name)
            and name not in ('pages', 'baren-document', 'baren-document-view', 'baren-paper-style')
            and (name in targets) != unresolved)


def install_pdftex_metadata(writer, xml):
    from pypdf.generic import DecodedStreamObject, NameObject
    if (not isinstance(xml, str) or not xml or len(xml) > 1048576 or
            any(ord(c) < 32 and c not in '\t\r\n' or 0xd800 <= ord(c) <= 0xdfff for c in xml)):
        raise ValueError('Invalid PDF metadata')
    packet = xml.encode('utf-8')
    if len(packet) > 1048576 or '/Metadata' in writer._root_object:
        raise ValueError('Invalid PDF metadata size or duplicate stream')
    # Treat the packet as opaque data. The PDF writer owns the dictionary,
    # length and reference and never evaluates the XML.
    stream = DecodedStreamObject()
    stream[NameObject('/Type')] = NameObject('/Metadata')
    stream[NameObject('/Subtype')] = NameObject('/XML')
    stream.set_data(packet)
    writer._root_object[NameObject('/Metadata')] = writer._add_object(stream)
    return len(packet)


def pdftex_information(fields):
    """Allow only the supported PDF text fields, independently of the renderer."""
    names = {'Author', 'Title', 'Subject', 'Creator', 'Keywords', 'Producer', 'TemplateVersion'}
    error = 'Invalid PDF document information'
    if not isinstance(fields, dict) or not fields or set(fields) - names:
        raise ValueError(error)
    for value in fields.values():
        if not valid_pdftex_text(value):
            raise ValueError(error)
    return {'/' + key: value for key, value in fields.items()}


def pdftex_bp(sp):
    """pdfTeX divide_scaled(..., one_hundred_bp, 5), in thousandths of a bp."""
    return (-1 if sp < 0 else 1) * ((abs(sp) * 100000 + 3289088) // 6578176) / 1000


def pdftex_point(x, y, height):
    # PageCoordinateOrigin.texPosition: the driver's rounded inch is one sp
    # larger than the inch scanned by TeX. Convert before flipping the y axis.
    if (type(height) is not int or not 0 < height <= 4000 * 65536
            or any(type(n) is not int or abs(n) > 2 ** 40 for n in (x, y))):
        raise ValueError('Invalid PDF link coordinates')
    return pdftex_bp(x - 1), pdftex_bp(height - (y - 1))


def install_pdftex_link(writer, index, link, targets, height):
    """Preserve named GoTo and literal URI actions with the specified attributes."""
    from pypdf.generic import (ArrayObject, DictionaryObject, FloatObject, NameObject,
                               NumberObject, RectangleObject, TextStringObject)
    from urllib.parse import quote

    data = link['pdfLink']
    error = 'Invalid PDF link annotation'
    if (not isinstance(data, dict) or 'hdvipsLink' in link
            or set(data) - {'zeroAreaContinuation', 'uri', 'unresolved'} != {'target', 'appearance', 'leftSP', 'topSP', 'rightSP', 'bottomSP'}):
        raise ValueError(error)
    name, style = data['target'], data['appearance']
    if not isinstance(style, dict) or set(style) - {'borderWidthBP', 'highlight', 'color', 'flags'}:
        raise ValueError(error)
    if 'uri' in data:
        uri = data['uri']
        if not isinstance(uri, str) or name != '' or 'unresolved' in data:
            raise ValueError(error)
        # An unqualified mailbox is preserved verbatim in the PDF action.
        # HTML never resolves that string relative to a local file.
        mailbox = valid_driver_uri('mailto:' + uri)
        if (not mailbox and not valid_driver_uri(uri)) or link['href'] != ('' if mailbox else uri):
            raise ValueError(error)
        action = DictionaryObject({NameObject('/Type'): NameObject('/Action'),
                                   NameObject('/S'): NameObject('/URI'),
                                   NameObject('/URI'): TextStringObject(uri)})
    else:
        # A missing target keeps its rectangle and appearance only. /A is
        # optional, and a dangling name could match after a later merge.
        if (not valid_pdftex_target(name, targets, data)
                or link['href'] != ('' if 'unresolved' in data else '#' + quote(name, safe='*'))):
            raise ValueError(error)
        action = None if 'unresolved' in data else DictionaryObject({
            NameObject('/S'): NameObject('/GoTo'), NameObject('/D'): TextStringObject(name)})
    left, top = pdftex_point(data['leftSP'], data['topSP'], height)
    right, bottom = pdftex_point(data['rightSP'], data['bottomSP'], height)
    zero_area = data['leftSP'] == data['rightSP'] or data['topSP'] == data['bottomSP']
    if (data['leftSP'] > data['rightSP'] or data['topSP'] > data['bottomSP']
            or ('zeroAreaContinuation' in data) != zero_area
            or (zero_area and data['zeroAreaContinuation'] is not True)):
        raise ValueError(error)
    annotation = DictionaryObject({
        NameObject('/Type'): NameObject('/Annot'), NameObject('/Subtype'): NameObject('/Link'),
        NameObject('/Rect'): RectangleObject((left, bottom, right, top)),
    })
    if action is not None:
        annotation[NameObject('/A')] = action
    if 'borderWidthBP' in style:
        width = style['borderWidthBP']
        if type(width) is not int or width not in (0, 1):
            raise ValueError(error)
        annotation[NameObject('/Border')] = ArrayObject(NumberObject(n) for n in (0, 0, width))
    if 'highlight' in style:
        if style['highlight'] not in ('N', 'I', 'O', 'P'):
            raise ValueError(error)
        annotation[NameObject('/H')] = NameObject('/' + style['highlight'])
    if 'flags' in style:
        if type(style['flags']) is not int or style['flags'] != 4:
            raise ValueError(error)
        annotation[NameObject('/F')] = NumberObject(4)
    if 'color' in style:
        color = style['color']
        if (not isinstance(color, list) or len(color) != 3
                or not all(type(n) in (int, float) and 0 <= n <= 1 for n in color)):
            raise ValueError(error)
        annotation[NameObject('/C')] = ArrayObject(FloatObject(n) for n in color)
    writer.add_annotation(page_number=index, annotation=annotation)


def finalize_logical_pdf(raw_pdf, output, report, *, pdf_date=None):
    """Keep WebKit's page streams; restore page boundaries and navigable links."""
    try:
        from pypdf import PdfReader, PdfWriter, Transformation
        from pypdf.annotations import Link
        from pypdf.generic import ArrayObject, ByteStringObject, Destination, Fit, NameObject, RectangleObject, TextStringObject
    except ImportError as exc:
        raise RuntimeError("Install python3-pypdf (pypdf 3.17 or later) for logical PDF export") from exc
    pages = report['pages']
    doc = PdfReader(raw_pdf)
    if not pages or len(doc.pages) != len(pages):
        raise ValueError(f"WebKit produced {len(doc.pages)} PDF pages for {len(pages)} logical pages")
    # The compiler declares destinations and links in the measured page data.
    # Other interactive PDF objects do not have corresponding placement data;
    # never silently leave their coordinates in the old, padded sheet space.
    names = {name for page in pages for name in page.get('namedDestinations', [])}
    if doc.outline:
        raise ValueError('Pre-existing PDF outlines are unsupported by the WebKit page adapter')
    if set(doc.named_destinations) - names:
        raise ValueError('Undeclared PDF destinations are unsupported by the WebKit page adapter')
    for page in doc.pages:
        if page.rotation % 360:
            raise ValueError('Rotated WebKit PDF pages are unsupported')
        if any(item.get_object().get('/Subtype') != '/Link' for item in page.get('/Annots', [])):
            raise ValueError('Non-link PDF annotations are unsupported by the WebKit page adapter')
    writer = PdfWriter()
    writer.append(doc)
    glyph_summary = restore_ligatures(writer, report.get('pdf_glyph_unicode_plan'))
    if 'pdf_glyph_unicode_plan' in report:
        report['pdf_glyph_unicode_applied'] = glyph_summary
    destinations = {}
    pdf_targets = set()
    tops = []
    for index, (page, measured) in enumerate(zip(writer.pages,pages)):
        old = page.mediabox
        left, top = float(old.left), float(old.top)
        w = measured.get('mediaWidthBP', measured.get('logicalWidthBP', measured['width'] * .75))
        h = measured.get('mediaHeightBP', measured.get('logicalHeightBP', measured['height'] * .75))
        if not (w <= float(old.width)+.05 and h <= float(old.height)+.05):
            raise ValueError("The print backend supplied a sheet smaller than the requested PDF MediaBox")
        # GTK rounds the print sheet up to an integral number of CSS pixels.
        # Preserve the cropped page's visible marks while putting its MediaBox
        # at the standard (0, 0) origin. A nonzero old MediaBox is not a changed
        # paper size: it requires the same translation of the content stream.
        page.add_transformation(Transformation().translate(tx=-left, ty=h-top))
        box = RectangleObject([0, 0, w, h])
        page.mediabox = box
        page.cropbox = box
        for key in ('/BleedBox', '/TrimBox', '/ArtBox'):
            if key in page:
                old_box = page[key]
                page[NameObject(key)] = RectangleObject([float(old_box[0])-left, float(old_box[1])+h-top,
                                                       float(old_box[2])-left, float(old_box[3])+h-top])
        tops.append((0, h))
        for anchor in measured.get('anchors', []):
            if anchor['id'] in destinations:
                raise ValueError('Duplicate destination: ' + anchor['id'])
            if 'pdfSP' in anchor:
                xy = anchor['pdfSP']
                if anchor['id'] not in names or not isinstance(xy, list) or len(xy) != 2:
                    raise ValueError('Invalid PDF link destination')
                x, y = pdftex_point(*xy, measured.get('mediaHeightSP'))
                pdf_targets.add(anchor['id'])
                destinations[anchor['id']] = (index, x, y)
            else:
                destinations[anchor['id']] = (index, anchor['x']*.75, h-anchor['y']*.75)
    # Only compiler-declared targets become public PDF destinations. Other DOM
    # ids (including SVG clip paths) are still available for local HTML links.
    if names:
        mixed_names = any(page.get('driverDestinations') for page in pages)
        existing = writer.get_named_dest_root()
        for i in range(len(existing) - 2, -1, -2):
            if str(existing[i]) in names:
                del existing[i:i + 2]
        for name in sorted(names):
            if name not in destinations:
                raise ValueError('Named destination does not exist: ' + name)
            index, x, y = destinations[name]
            title = TextStringObject(name)
            dest = Destination(title, writer.pages[index].indirect_reference, Fit.xyz(left=x, top=y))
            if mixed_names:
                # Match the DVI writer at creation time. Existing name-tree
                # keys keep their own serialization. The links rebuilt below
                # use explicit page destinations, independent of string decoding.
                existing.extend([ByteStringObject(name.encode('utf-8')), dest.dest_array])
            else:
                writer.add_named_destination_array(title, dest.dest_array)
    report['pdf_named_destinations'] = len(names) + install_driver_destinations(writer, pages)
    install_driver_navigation(writer, pages, report)
    install_pdftex_outlines(writer, pages, pdf_targets, report)
    install_pdftex_page_labels(writer, pages, report)
    for index, page in enumerate(pages):
        info = page.get('hdvipsDocInfo')
        if page.get('pdfMetadataXML') is not None:
            if index or info is not None:
                raise ValueError('Conflicting PDF metadata')
            report['pdf_metadata_bytes'] = install_pdftex_metadata(writer, page['pdfMetadataXML'])
        if page.get('pdfInfo') is not None:
            if index or info is not None:
                raise ValueError('Conflicting PDF document information')
            metadata = pdftex_information(page['pdfInfo'])
            writer.add_metadata(metadata)
            report['pdf_info_fields'] = sorted(metadata)
        if info is None:
            continue
        if index:
            raise ValueError('Invalid hdvips document information')
        # Like Ghostscript, retain the actual PDF producer. The driver names
        # Distiller in its default pdfmark even when another writer is used.
        title, subject, author, keywords, creator = driver_info_fields(info)
        writer.add_metadata({'/Creator': creator, '/Title': title, '/Subject': subject,
                             '/Author': author, '/Keywords': keywords})
        report['pdf_hdvips_document_info'] = 'default' if info == 'default' else 'custom'
    # Rebuild link annotations from the same document as the painted pages.
    # Old ones may be absent on GTK, or present on future print backends.
    for page in writer.pages:
        if '/Annots' in page:
            page[NameObject('/Annots')] = ArrayObject(
                item for item in page['/Annots'] if item.get_object().get('/Subtype') != '/Link'
            )
    driver_names = {item['nameHex']: i for i, page in enumerate(pages) for item in page.get('driverDestinations', [])}
    links = driver_links = pdf_links = 0
    for index, measured in enumerate(pages):
        left, top = tops[index]
        for link in measured['links']:
            href = link['href']
            if 'pdfLink' in link:
                install_pdftex_link(writer, index, link, pdf_targets, measured.get('mediaHeightSP'))
                links += 1
                pdf_links += 1
                continue
            if 'hdvipsLink' in link:
                payload = link['hdvipsLink']
                if isinstance(payload, dict) and payload.get('unresolved') is True:
                    valid_target = href == '' and 'uri' not in payload
                else:
                    valid_target = (payload['uri'] == href if isinstance(payload, dict) and 'uri' in payload
                                    else isinstance(href, str) and re.fullmatch(r'#baren-hdvips-[1-9][0-9]*', href))
                if not valid_target or driver_links >= 65535:
                    raise ValueError('Invalid hdvips link target')
                install_driver_link(writer, index, link['hdvipsLink'], driver_names)
                links += 1
                driver_links += 1
                continue
            x0, y0, x1, y1 = link['rect']
            if x1 <= x0 or y1 <= y0:
                continue
            rect = (left+x0*.75, top-y1*.75, left+x1*.75, top-y0*.75)
            if href.startswith('#'):
                anchor = destinations.get(unquote(href[1:]))
                if anchor is None:
                    raise ValueError('Internal link target does not exist: ' + href)
                target, x, y = anchor
                annotation = Link(rect=rect,target_page_index=target,fit=Fit.xyz(left=x,top=y))
            elif urlsplit(href).scheme.lower() in ('https', 'http', 'mailto'):
                annotation = Link(rect=rect,url=href)
            else:
                continue
            written = writer.add_annotation(page_number=index,annotation=annotation)
            if href.startswith('#'):
                # Older pypdf versions leave an integer page index in local
                # GoTo arrays. PDF requires an indirect reference here.
                written['/Dest'][0] = writer.pages[target].indirect_reference
            links += 1
    if 'pdf_document_view' in report:
        report['pdf_document_view_applied'] = apply_document_view(writer, report['pdf_document_view'])
    if pdf_date is not None:
        writer.add_metadata({'/CreationDate': pdf_date, '/ModDate': pdf_date})
        writer.generate_file_identifiers()
    with output.open('wb') as stream:
        writer.write(stream)
    if driver_links:
        report['pdf_hdvips_links'] = driver_links
    if pdf_links:
        report['pdf_pdftex_links'] = pdf_links
    report['pdf_link_annotations'] = links
    report['pdf_pages'] = len(pages)


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('html', type=Path)
    parser.add_argument('pdf', type=Path)
    parser.add_argument('--width-mm', type=float)
    parser.add_argument('--height-mm', type=float)
    parser.add_argument('--timeout', type=float, default=60)
    parser.add_argument('--inspect', action='store_true', help='write page geometry, selected text and link rectangles to stdout as JSON')
    args = parser.parse_args(argv)
    try:
        pdf_date = pdf_date_from_epoch(os.environ.get('SOURCE_DATE_EPOCH'))
        source = args.html.resolve(strict=True)
        target = args.pdf.absolute()
        if target.resolve() == source or (target.exists() and target.samefile(source)):
            raise ValueError("Input HTML and output PDF refer to the same file")
        if not math.isfinite(args.timeout) or not 0 < args.timeout < 86400:
            raise ValueError("--timeout must be between 0 and 86400 seconds")
        if (args.width_mm is None) != (args.height_mm is None):
            raise ValueError("Supply both --width-mm and --height-mm")
        with tempfile.TemporaryDirectory(prefix='.baren-print-', dir=target.parent) as td:
            staging = Path(td)/'print.pdf'
            report = render(source, staging, args.width_mm, args.height_mm, args.timeout, inspect_selection=args.inspect)
            logical = Path(td)/'logical.pdf'
            finalize_logical_pdf(staging, logical, report, pdf_date=pdf_date)
            os.replace(logical, target)
        if args.inspect:
            print(json.dumps(report, ensure_ascii=False))
        else:
            print(f"{target} — WebKitGTK {report['version']}, {len(report['pages'])} page(s) in the screen document")
        return 0
    except (RuntimeError, ValueError, OSError) as exc:
        print(f"baren-webkit: {exc}", file=sys.stderr)
        return 1


if __name__ == '__main__':
    sys.exit(main())
