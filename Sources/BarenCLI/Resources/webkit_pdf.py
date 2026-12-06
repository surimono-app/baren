#!/usr/bin/env python3
"""Print a self-contained Baren HTML document using WebKitGTK (Linux)."""

import argparse
from datetime import datetime, timedelta, timezone
import json
import math
import os
import re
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
        return {
            href: a.getAttribute('href') || a.getAttribute('xlink:href') || '',
            rect: [r.left-box.left, r.top-box.top, r.right-box.left, r.bottom-box.top]
        };
    });
    const anchors = Array.from(page.querySelectorAll('[id]'), el => {
        const rect = el.getBoundingClientRect();
        let x = rect.left, y = rect.top;
        if (el instanceof SVGGraphicsElement && rect.width === 0 && rect.height === 0) {
            const matrix = el.getScreenCTM();
            if (matrix) { x = matrix.e; y = matrix.f; }
        }
        return {id:el.id, x:x-box.left, y:y-box.top};
    });
    const metrics = ir?.units === 'sp' ? ir.pages?.[index] : null;
    const toBP = sp => sp / 65536 * 72 / 72.27;
    return {width:box.width, height:box.height, text, links, anchors,
        namedDestinations: (metrics?.anchors || []).map(anchor => anchor.id),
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
    GLib, Gtk, WebKit2, version = load_gtk()
    Gtk.Settings.get_default().set_property('gtk-print-backends', 'file')
    html = source.read_text(encoding='utf-8')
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
    report.update(engine='WebKitGTK', version=version, elapsed_seconds=round(time.monotonic()-started, 4))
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


def restore_ligatures(writer):
    from pypdf.generic import DecodedStreamObject, NameObject
    seen = set()
    for page in writer.pages:
        resources = page.get('/Resources')
        fonts = resources.get_object().get('/Font') if resources else None
        if not fonts:
            continue
        for ref in fonts.get_object().values():
            font = ref.get_object()
            descriptor = font.get('/FontDescriptor')
            if not descriptor or id(font) in seen:
                continue
            seen.add(id(font))
            name = str(descriptor.get_object().get('/FontName', ''))
            cmap = font.get('/ToUnicode')
            # All these generated catalogs map TeX ligature slots to the
            # corresponding source letters. Keep other PDF fonts untouched.
            generated = r'/(?:[A-Z]{6}\+)?Baren(?:(?:Forms|LM)\d+|(?:Termes|LocalNimbus)ptm[rb][ciob]?7t)v\d+'
            if not re.fullmatch(generated, name) or not cmap:
                continue
            before = cmap.get_object().get_data()
            after = logical_ligatures(before)
            if after != before:
                replacement = DecodedStreamObject()
                replacement.set_data(after)
                font[NameObject('/ToUnicode')] = writer._add_object(replacement)


def finalize_logical_pdf(raw_pdf, output, report, *, pdf_date=None):
    """Keep WebKit's page streams; restore page boundaries and navigable links."""
    try:
        from pypdf import PdfReader, PdfWriter, Transformation
        from pypdf.annotations import Link
        from pypdf.generic import ArrayObject, Destination, Fit, NameObject, RectangleObject, TextStringObject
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
    restore_ligatures(writer)
    destinations = {}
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
            destinations[anchor['id']] = (index, anchor['x']*.75, h-anchor['y']*.75)
    # Only compiler-declared targets become public PDF destinations. Other DOM
    # ids (including SVG clip paths) are still available for local HTML links.
    if names:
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
            writer.add_named_destination_array(title, dest.dest_array)
    report['pdf_named_destinations'] = len(names)
    # Rebuild link annotations from the same document as the painted pages.
    # Old ones may be absent on GTK, or present on future print backends.
    for page in writer.pages:
        if '/Annots' in page:
            page[NameObject('/Annots')] = ArrayObject(
                item for item in page['/Annots'] if item.get_object().get('/Subtype') != '/Link'
            )
    links = 0
    for index, measured in enumerate(pages):
        left, top = tops[index]
        for link in measured['links']:
            href = link['href']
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
            writer.add_annotation(page_number=index,annotation=annotation)
            links += 1
    if pdf_date is not None:
        writer.add_metadata({'/CreationDate': pdf_date, '/ModDate': pdf_date})
        writer.generate_file_identifiers()
    with output.open('wb') as stream:
        writer.write(stream)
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
