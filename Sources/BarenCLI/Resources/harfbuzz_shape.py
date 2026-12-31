"""Shape one OpenType string for Baren's positioned XDV writer."""
import argparse
import ctypes as ct
from ctypes.util import find_library
import json
from pathlib import Path
import sys


class Feature(ct.Structure):
    _fields_ = [(k, ct.c_uint32) for k in ('tag', 'value', 'start', 'end')]


class GlyphInfo(ct.Structure):
    _fields_ = [(k, ct.c_uint32) for k in ('glyph', 'mask', 'cluster', 'private1', 'private2')]


class Position(ct.Structure):
    _fields_ = [(k, ct.c_int32) for k in ('advance_x', 'advance_y', 'offset_x', 'offset_y', 'private')]


def load_harfbuzz():
    path = find_library('harfbuzz')
    if not path:
        raise ValueError('shape-text requires the HarfBuzz shared library')
    hb = ct.CDLL(path)
    ptr, string, integer, unsigned = ct.c_void_p, ct.c_char_p, ct.c_int, ct.c_uint
    functions = {
        'version_string': (string, []),
        'blob_create_from_file_or_fail': (ptr, [string]),
        'blob_get_data': (ptr, [ptr, ct.POINTER(unsigned)]),
        'blob_destroy': (None, [ptr]),
        'face_count': (unsigned, [ptr]),
        'face_create': (ptr, [ptr, unsigned]),
        'face_destroy': (None, [ptr]),
        'face_get_glyph_count': (unsigned, [ptr]),
        'face_get_upem': (unsigned, [ptr]),
        'face_reference_table': (ptr, [ptr, ct.c_uint32]),
        'font_create': (ptr, [ptr]),
        'font_destroy': (None, [ptr]),
        'ot_font_set_funcs': (None, [ptr]),
        'font_set_scale': (None, [ptr, integer, integer]),
        'buffer_create': (ptr, []),
        'buffer_clear_contents': (None, [ptr]),
        'buffer_destroy': (None, [ptr]),
        'buffer_add_utf8': (None, [ptr, string, integer, unsigned, integer]),
        'direction_from_string': (integer, [string, integer]),
        'buffer_set_direction': (None, [ptr, integer]),
        'script_from_string': (ct.c_uint32, [string, integer]),
        'script_get_horizontal_direction': (integer, [ct.c_uint32]),
        'buffer_set_script': (None, [ptr, ct.c_uint32]),
        'language_from_string': (ptr, [string, integer]),
        'buffer_set_language': (None, [ptr, ptr]),
        'buffer_guess_segment_properties': (None, [ptr]),
        'feature_from_string': (integer, [string, integer, ct.POINTER(Feature)]),
        'shape_full': (integer, [ptr, ptr, ct.POINTER(Feature), unsigned, ct.POINTER(string)]),
        'buffer_allocation_successful': (integer, [ptr]),
        'buffer_get_glyph_infos': (ct.POINTER(GlyphInfo), [ptr, ct.POINTER(unsigned)]),
        'buffer_get_glyph_positions': (ct.POINTER(Position), [ptr, ct.POINTER(unsigned)]),
    }
    for name, (result, args) in functions.items():
        func = getattr(hb, 'hb_'+name)
        func.restype, func.argtypes = result, args
    return hb


def design_scale(hb, face):
    # HarfBuzz may substitute 1000 for an invalid unitsPerEm value.
    # The Experimental mode requires the selected face's own scale.
    head = hb.hb_face_reference_table(face, int.from_bytes(b'head', 'big'))
    if not head:
        raise ValueError('Cannot read the OpenType head table')
    try:
        size = ct.c_uint()
        data = hb.hb_blob_get_data(head, ct.byref(size))
        if not data or size.value < 20:
            raise ValueError('Missing OpenType unitsPerEm')
        upem = int.from_bytes(ct.string_at(data, 20)[18:20], 'big')
        if not 16 <= upem <= 16384 or upem != hb.hb_face_get_upem(face):
            raise ValueError('Invalid OpenType unitsPerEm for XeTeX positions')
        return upem
    finally:
        hb.hb_blob_destroy(head)


def xetex_points(units, size_sp, upem):
    """XeTeXFontInst::unitsToPoints uses single precision."""
    size = ct.c_float(size_sp / 65536).value
    product = ct.c_float(ct.c_float(units).value * size).value
    return ct.c_float(product / upem).value


def xetex_sp(units, size_sp, upem, origin=0):
    """D2Fix adds half a scaled point and truncates toward zero."""
    return int((origin + xetex_points(units, size_sp, upem)) * 65536 + 0.5)


def icu_common(purpose, bind):
    for library in ('icuuc', 'icucore'):
        name = find_library(library)
        if name:
            try:
                return bind(ct.CDLL(name), name)
            except (OSError, AttributeError):
                continue
    raise ValueError(purpose + ' requires the ICU common library')


def icu_function(lib, name):
    """Both unsuffixed and major-version-suffixed symbols are in use."""
    import re
    version = re.search(r'\.(\d+)(?:\.|$)', Path(name).name)

    def function(symbol, result, *args):
        suffix = '_' + version[1] if version and not hasattr(lib, symbol) else ''
        f = getattr(lib, symbol + suffix)
        f.restype, f.argtypes = result, args
        return f

    return function


def icu_bidi():
    return icu_common('Automatic direction', bind_bidi)


def bind_bidi(lib, name):
    function = icu_function(lib, name)
    ptr, index, u8 = ct.c_void_p, ct.c_int32, ct.c_uint8
    out = ct.POINTER(index)
    return (function('ubidi_open', ptr), function('ubidi_close', None, ptr),
            function('ubidi_setPara', None, ptr, ct.POINTER(ct.c_uint16), index, u8, ptr, out),
            function('ubidi_countRuns', index, ptr, out),
            function('ubidi_getVisualRun', ct.c_int, ptr, index, out, out))


def bind_characters(lib, name):
    function = icu_function(lib, name)
    ptr, index = ct.c_void_p, ct.c_int32
    return (function('ubrk_open', ptr, ct.c_int, ct.c_char_p, ct.POINTER(ct.c_uint16),
                     index, ct.POINTER(index)),
            function('ubrk_close', None, ptr),
            function('ubrk_first', index, ptr),
            function('ubrk_next', index, ptr),
            function('u_hasBinaryProperty', ct.c_int8, index, ct.c_int))


def icu_text(text, purpose):
    """Translate UTF-16 boundaries back to byte offsets in the untouched input."""
    if any(ch in text for ch in ('\u0085', '\u2028', '\u2029')):
        raise ValueError(purpose + ' requires a single line')
    offsets = {0: 0}
    units = size = 0
    for ch in text:
        units += 2 if ord(ch) > 0xffff else 1
        size += len(ch.encode('utf-8'))
        offsets[units] = size
    data = text.encode('utf-16-le' if sys.byteorder == 'little' else 'utf-16-be')
    return (ct.c_uint16 * units).from_buffer_copy(data), offsets


def visual_runs(text, default_rtl):
    """Keep HarfBuzz clusters relative to the entire UTF-8 input."""
    source, offsets = icu_text(text, 'Automatic direction')
    units = len(source)
    create, close, set_para, count, visual = icu_bidi()
    bidi = create()
    if not bidi:
        raise ValueError('ICU could not allocate a paragraph')
    try:
        # UBIDI_DEFAULT_RTL / LTR: the script decides only in the absence
        # of a strong character. XeTeX uses visual order for placement.
        error = ct.c_int32()
        set_para(bidi, source, units, 0xff if default_rtl else 0xfe, None, ct.byref(error))
        if error.value > 0:
            raise ValueError('ICU rejected the paragraph')
        n = count(bidi, ct.byref(error))
        if error.value > 0 or not 1 <= n <= 1024:
            raise ValueError('Expected between 1 and 1024 visual runs')
        runs = []
        for i in range(n):
            a, length = ct.c_int32(), ct.c_int32()
            direction = visual(bidi, i, ct.byref(a), ct.byref(length))
            b = a.value + length.value
            if direction not in (0, 1) or length.value <= 0 or a.value not in offsets or b not in offsets:
                raise ValueError('Invalid ICU visual run')
            runs.append((offsets[a.value], offsets[b], 'rtl' if direction else 'ltr'))
        return runs
    finally:
        close(bidi)


def font_spans(hb, fonts, text, raw):
    """Pick the first face with nominal glyphs for a whole extended grapheme."""
    create, close, first, advance, has_property = icu_common('Font fallback', bind_characters)
    glyph_for = hb.hb_font_get_nominal_glyph
    glyph_for.restype = ct.c_int
    glyph_for.argtypes = [ct.c_void_p, ct.c_uint32, ct.POINTER(ct.c_uint32)]
    glyph = ct.c_uint32()

    # ICU's Default_Ignorable_Code_Point includes characters that
    # HarfBuzz 10.2 (hb-unicode.hh) still shapes as ordinary glyphs:
    # Hangul fillers, Mongolian FVS4 and shorthand format controls.
    require_glyph = {0x115F, 0x1160, 0x180F, 0x3164, 0xFFA0, *range(0x1BCA0, 0x1BCA4)}

    def covers(font, scalars):
        return all(glyph_for(font, code, ct.byref(glyph)) and glyph.value for code in scalars)

    source, offsets = icu_text(text, 'Font fallback')
    error = ct.c_int32()
    # UBRK_CHARACTER with the root locale, independent of the host's language.
    iterator = create(0, b'root', source, len(source), ct.byref(error))
    if not iterator:
        raise ValueError('ICU could not allocate a character iterator')
    spans, missing = [], []
    try:
        if error.value > 0 or first(iterator) != 0:
            raise ValueError('ICU could not segment the text')
        start = 0
        while start < len(raw):
            end = offsets.get(advance(iterator))
            if end is None or end <= start:
                raise ValueError('Invalid ICU character boundary')
            # UCHAR_DEFAULT_IGNORABLE_CODE_POINT. A joiner or selector
            # does not need a standalone glyph in the chosen font.
            scalars = [c for c in map(ord, raw[start:end].decode())
                       if c in require_glyph or not has_property(c, 5)]
            if not scalars:
                # Keep an invisible cluster in its surrounding run, so it
                # cannot force a font change in the middle of a ligature.
                # Leading controls join the first visible cluster below.
                if spans:
                    begin, _, index = spans[-1]
                    spans[-1] = (begin, end, index)
                start = end
                continue
            selected = next((i for i, (font, _) in enumerate(fonts) if covers(font, scalars)), None)
            if selected is None:
                missing.append(dict(utf8Start=start, utf8Length=end - start))
                selected = 0
            if spans and spans[-1][2] == selected:
                spans[-1] = (spans[-1][0], end, selected)
            else:
                if len(spans) >= 1024:
                    raise ValueError('At most 1024 font runs')
                spans.append((start if spans else 0, end, selected))
            start = end
    finally:
        close(iterator)
    # A line of controls alone still belongs to the primary font.
    return spans or [(0, len(raw), 0)], missing


def font_runs(spans, directions):
    """Intersect logical font intervals with ICU's visual order, retaining byte indices."""
    from bisect import bisect_right
    if len(spans) == 1:
        # No transition. Keep the entire original string and the existing
        # single-font rounding across changes of direction.
        return [(*spans[0], directions)]
    starts = [a for a, _, _ in spans]
    groups = []
    for start, end, direction in directions:
        pieces = []
        i = bisect_right(starts, start) - 1
        while start < end:
            if len(groups) + len(pieces) >= 1024:
                raise ValueError('At most 1024 font runs')
            limit, index = min(end, spans[i][1]), spans[i][2]
            pieces.append((start, limit, index, [(start, limit, direction)]))
            start, i = limit, i + 1
        groups.extend(reversed(pieces) if direction == 'rtl' else pieces)
    return groups


def shape(args):
    from contextlib import ExitStack
    hb = load_harfbuzz()
    raw = args.text.encode('utf-8')
    if not raw or len(raw) > 65535 or not 0 < args.size_sp <= 0x7fffffff:
        raise ValueError('Expected a nonempty UTF-8 run of at most 65535 bytes and a positive Int32 size')
    if any(ord(c) < 32 for c in args.text):
        raise ValueError('Provide one line of text')
    if len(args.fallback_font) > 8:
        raise ValueError('At most 8 fallback fonts')
    if args.fallback_font and not args.xetex_positions:
        raise ValueError('Font fallback requires --xetex-positions')
    paths = [(args.font, args.face)] + [(path, 0) for path in args.fallback_font]
    total = 0
    for path, _ in paths:
        size = path.stat().st_size if path.is_file() else None
        if size is None or size > 128 * 1024 * 1024:
            raise ValueError('Expected a font file of at most 128 MiB')
        if len(bytes(path.resolve())) > 255:
            raise ValueError("Resolved font path exceeds the 255-byte XDV name field")
        total += size
    if total > 128 * 1024 * 1024:
        raise ValueError('Combined font size exceeds 128 MiB')
    if args.script and (len(args.script) != 4 or not args.script.isascii() or not args.script.isalpha()):
        raise ValueError('Expected a four-letter ISO 15924 script tag')
    if len(args.feature) > 64:
        raise ValueError('At most 64 features per run')
    if args.direction == 'auto' and not args.xetex_positions:
        raise ValueError('Automatic direction requires --xetex-positions')
    with ExitStack() as release:
        def own(handle, destroy):
            if not handle:
                raise ValueError('HarfBuzz could not load the requested font or allocate a buffer')
            release.callback(destroy, handle)
            return handle
        fonts = []
        for path, index in paths:
            blob = own(hb.hb_blob_create_from_file_or_fail(bytes(path)), hb.hb_blob_destroy)
            if not 0 <= index < hb.hb_face_count(blob):
                raise ValueError('Font face index is outside this font')
            face = own(hb.hb_face_create(blob, index), hb.hb_face_destroy)
            if not hb.hb_face_get_glyph_count(face):
                raise ValueError('This font has no glyphs')
            font = own(hb.hb_font_create(face), hb.hb_font_destroy)
            hb.hb_ot_font_set_funcs(font)
            scale = design_scale(hb, face) if args.xetex_positions else args.size_sp
            hb.hb_font_set_scale(font, scale, scale)
            fonts.append((font, scale))
        buffer = own(hb.hb_buffer_create(), hb.hb_buffer_destroy)
        script = hb.hb_script_from_string(args.script.encode(), -1) if args.script else None
        if args.direction == 'auto':
            rtl = hb.hb_direction_from_string(b'rtl', -1)
            runs = visual_runs(args.text, script and hb.hb_script_get_horizontal_direction(script) == rtl)
        else:
            runs = [(0, len(raw), args.direction)]
        language = hb.hb_language_from_string(args.language.encode('ascii'), -1)
        features = (Feature * len(args.feature))()
        for i, feature in enumerate(args.feature):
            if not hb.hb_feature_from_string(feature.encode('ascii'), -1, ct.byref(features[i])):
                raise ValueError('Invalid OpenType feature: '+feature)
        shapers = (ct.c_char_p * 2)(b'ot', None)
        if args.fallback_font:
            spans, missing = font_spans(hb, fonts, args.text, raw)
            groups = font_runs(spans, runs)
        else:
            groups = [(0, len(raw), 0, runs)]
        clusters = []

        def shape_group(font, scale, segments):
            # XeTeX also keeps the pen in single precision. This affects
            # long runs once design-space coordinates exceed 2^24.
            def add(position, delta):
                if args.xetex_positions:
                    return ct.c_float(position + ct.c_float(delta).value).value
                return position + delta

            # Convert only after adding advances and mark offsets. Rounding
            # each individual advance to sp can shift every following glyph.
            def to_sp(value, origin):
                return xetex_sp(value, args.size_sp, scale, origin) if args.xetex_positions else value

            glyphs = []
            x = 0
            origin_x = origin_y = 0.0
            for start, end, direction in segments:
                hb.hb_buffer_clear_contents(buffer)
                # Give each segment its context, without slicing or reordering the input.
                hb.hb_buffer_add_utf8(buffer, raw, len(raw), start, end - start)
                hb.hb_buffer_set_direction(buffer, hb.hb_direction_from_string(direction.encode(), -1))
                if script is not None:
                    hb.hb_buffer_set_script(buffer, script)
                hb.hb_buffer_set_language(buffer, language)
                hb.hb_buffer_guess_segment_properties(buffer)
                if (not hb.hb_shape_full(font, buffer, features, len(features), shapers)
                        or not hb.hb_buffer_allocation_successful(buffer)):
                    raise ValueError('OpenType shaping failed')
                n, m = ct.c_uint(), ct.c_uint()
                infos = hb.hb_buffer_get_glyph_infos(buffer, ct.byref(n))
                positions = hb.hb_buffer_get_glyph_positions(buffer, ct.byref(m))
                if n.value != m.value or len(clusters) + n.value > 65535:
                    raise ValueError('Glyph count is outside the XDV field range')
                # A segment of default-ignorable characters can disappear
                # entirely when the font has no space glyph.
                if not n.value:
                    continue
                x = y = 0
                for i in range(n.value):
                    g, p = infos[i], positions[i]
                    glyphs.append(dict(id=g.glyph, xSP=to_sp(add(x, p.offset_x), origin_x),
                                       ySP=to_sp(add(y, -p.offset_y), origin_y)))
                    clusters.append(g.cluster)
                    x = add(x, p.advance_x)
                    y = add(y, -p.advance_y)
                if args.xetex_positions:
                    # XeTeX sums single-precision widths in double precision.
                    # Rounding at a segment boundary would shift later glyphs.
                    origin_x += xetex_points(x, args.size_sp, scale)
                    origin_y += xetex_points(y, args.size_sp, scale)
            if args.xetex_positions:
                x = int(origin_x * 65536 + 0.5)
            return glyphs, x

        lo, hi = -(1 << 31), (1 << 31)-1
        placed = []
        overflow = 'Shaped width, glyph ID or glyph position exceeds the XDV field range'
        pen = 0
        for first, last, index, segments in groups:
            glyphs, width = shape_group(*fonts[index], segments)
            if not lo <= width <= hi or not lo <= pen + width <= hi:
                raise ValueError(overflow)
            for g in glyphs:
                if (g['id'] > 65535 or not lo <= g['xSP'] <= hi or not lo <= g['ySP'] <= hi
                        or not lo <= pen + g['xSP'] <= hi):
                    raise ValueError(overflow)
                g['xSP'] += pen
            placed.append(dict(actualText=raw[first:last].decode(), fontID=index,
                               xSP=pen, ySP=0, widthSP=width, glyphs=glyphs))
            # Each XDV font transition starts a new, independently rounded width.
            pen += width
        if not clusters:
            raise ValueError('Glyph count is outside the XDV field range')
    page = dict(counters=[1]+[0]*9, runs=placed, rules=[], specials=[], order=['run'] * len(placed))
    faces = [dict(id=i, sizeSP=args.size_sp, faceIndex=index, name=str(path.resolve()), vertical=False)
             for i, (path, index) in enumerate(paths)]
    shaping = dict(harfbuzz=hb.hb_version_string().decode(), direction=args.direction,
                   language=args.language, script=args.script, features=args.feature, utf8Clusters=clusters)
    if args.xetex_positions:
        shaping['positioning'] = 'xetex'
    if args.direction == 'auto':
        shaping['visualRuns'] = [dict(utf8Start=a, utf8Length=b - a, direction=d) for a, b, d in runs]
    if args.fallback_font:
        shaping['fontRuns'] = [dict(utf8Start=a, utf8Length=b - a, fontID=index)
                               for a, b, index, _ in groups]
        shaping['uncoveredClusters'] = missing
    return dict(version=7, maximumHeightSP=args.size_sp, maximumWidthSP=abs(pen), fonts=faces, pages=[page],
                shaping=shaping)


if __name__ == '__main__':
    p = argparse.ArgumentParser(prog='baren shape-text', description=__doc__)
    p.add_argument('font', type=Path)
    p.add_argument('text')
    p.add_argument('--fallback-font', type=Path, action='append', default=[], metavar='PATH',
                   help='Try another font per grapheme with ICU and --xetex-positions (Experimental)')
    p.add_argument('--size-sp', type=int, default=655360)
    # Preserve the abbreviation accepted before --fallback-font was added.
    p.add_argument('--face', '--fa', type=int, default=0)
    p.add_argument('--direction', choices=['ltr', 'rtl', 'auto'], default='ltr',
                   help='auto selects visual runs with ICU and --xetex-positions (Experimental)')
    p.add_argument('--script')
    p.add_argument('--language', default='und')
    p.add_argument('--feature', action='append', default=[])
    p.add_argument('--xetex-positions', action='store_true',
                   help='Use XeTeX rounding for cumulative glyph positions and run width (Experimental)')
    try:
        print(json.dumps(shape(p.parse_args()), ensure_ascii=False, indent=2))
    except (ValueError, OSError, AttributeError) as error:
        sys.exit('baren shape-text: '+str(error))
