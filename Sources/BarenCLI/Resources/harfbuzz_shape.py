"""Shape one OpenType string or paragraph for Baren's positioned XDV writer."""
import argparse
import ctypes as ct
from ctypes.util import find_library
import json
import math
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


def design_scale(hb, face, engine='XeTeX'):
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
            raise ValueError('Invalid OpenType unitsPerEm for '+engine+' positions')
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


def lua_glue(raw, adjustments):
    """Index caller-supplied differences from normal spaces by UTF-8 offset."""
    spaces = [i for i, byte in enumerate(raw) if byte == 32]
    if adjustments is None:
        return dict.fromkeys(spaces, 0)
    values = adjustments.split(',', len(spaces))
    if len(values) != len(spaces):
        raise ValueError('Provide one --glue-adjust-sp value per ASCII space in input order')
    result = {}
    for offset, token in zip(spaces, values):
        digits = token[1:] if token[:1] in ('-', '+') else token
        if not (1 <= len(digits) <= 10 and digits.isascii() and digits.isdecimal()
                and -(1 << 31) <= int(token) < (1 << 31)):
            raise ValueError('Expected signed Int32 values in --glue-adjust-sp')
        result[offset] = int(token)
    return result


def lua_controls(hb, font, text):
    """Map independently shaped invisible characters to the font's space."""
    # luaotfload 3.29 with Unicode 16.0 data. Its invisible handler exempts
    # U+00AD, so the default HarfBuzz substitution would lose a real glyph.
    invisible = (
        (0x034F, 0x034F), (0x061C, 0x061C), (0x17B4, 0x17B5), (0x180B, 0x180F),
        (0x200B, 0x200F), (0x202A, 0x202E), (0x2060, 0x206F), (0xFE00, 0xFE0F),
        (0xFEFF, 0xFEFF), (0xFFF0, 0xFFF8), (0x13439, 0x1343F), (0x1BCA0, 0x1BCA3),
        (0x1D173, 0x1D17A), (0xE0000, 0xE0FFF),
    )

    def nominal(code):
        gid = ct.c_uint32()
        if not hb.hb_font_get_nominal_glyph(font, code, ct.byref(gid)) or not gid.value:
            raise ValueError('LuaHBTeX positioning requires a font covering the control and space')
        return gid.value

    result = {}
    offset = 0
    for char in text:
        code = ord(char)
        end = offset + len(char.encode('utf-8'))
        if code >= 0x034F and any(lo <= code <= hi for lo, hi in invisible):
            result[offset] = end, nominal(code), nominal(32)
        offset = end
    return result


def luahbtex_segment(hb, font, raw, end, rtl, infos, positions, count, scale, pen, glyphs, output,
                     glue, controls):
    """Append one horizontal Harf run in visual order. The pen is already in sp."""
    def sp(value):
        return math.floor(value * scale + 0.5)

    # A space must form its own cluster in logical order, including
    # in RTL runs. A ligature can start on the space and consume text.
    from collections import Counter
    starts = Counter(infos[i].cluster for i in range(count)) if glue or controls else {}
    for i in range(count):
        g, p = infos[i], positions[i]
        if not g.glyph:
            raise ValueError('LuaHBTeX positioning requires a font covering the text')
        if p.advance_y:
            raise ValueError('LuaHBTeX positioning requires horizontal advances')
        if raw[g.cluster] == 32:
            # Kerning can position the space glyph. TeX uses its
            # adjusted advance for glue but never draws that glyph.
            if g.cluster not in glue or (g.cluster + 1 < end and g.cluster + 1 not in starts):
                raise ValueError('Unsupported space cluster in LuaHBTeX positioning')
            pen += sp(p.advance_x) + glue.pop(g.cluster)
            continue
        # luaotfload stores the nominal glyph width and its adjustment on
        # separate nodes. In TRT the kern precedes the glyph in the logical
        # list, so in visual order the adjustment again comes after it.
        nominal = hb.hb_font_get_glyph_h_advance(font, g.glyph)
        offset = -sp(-p.offset_x) if rtl else sp(p.offset_x)
        gid = g.glyph
        width = sp(nominal)
        if g.cluster in controls:
            after, original, gid = controls.pop(g.cluster)
            if (original != g.glyph or starts[g.cluster] != 1
                    or (after < end and after not in starts)):
                raise ValueError('Unsupported invisible cluster in LuaHBTeX positioning')
            # The replacement space and its cancelling kern each round to
            # sp. At a half sp their sum is +1. Keep any original HB kern.
            space = hb.hb_font_get_glyph_h_advance(font, gid)
            cancel = sp(-space)
            width = sp(space) + cancel
            # The invisible handler always follows the glyph with this
            # kern in logical order. In TRT it moves the visual origin.
            if rtl:
                offset += cancel
        glyphs.append(dict(id=gid, xSP=pen + offset, ySP=-sp(p.offset_y)))
        output.append(g.cluster)
        pen += width + sp(p.advance_x - nominal)
    return pen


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


def font_spans(hb, fonts, text, raw, *, words=False):
    """Pick the first face covering each extended grapheme within a word."""
    purpose = 'Paragraph layout' if words else 'Font fallback'
    create, close, first, advance, has_property = icu_common(purpose, bind_characters)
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

    source, offsets = icu_text(text, purpose)
    error = ct.c_int32()
    # UBRK_CHARACTER with the root locale, independent of the host's language.
    iterator = create(0, b'root', source, len(source), ct.byref(error))
    if not iterator:
        raise ValueError('ICU could not allocate a character iterator')
    spans, missing = [], []
    runs = 0
    word = 0

    def append_font(start, end, index):
        nonlocal runs
        runs += 1
        if runs > 1024:
            raise ValueError('At most 1024 font runs')
        first_in_word = not spans or spans[-1][2] is None
        spans.append((word if first_in_word else start, end, index))

    def finish_word(end):
        # A word of controls alone still belongs to the primary font.
        if word < end and (not spans or spans[-1][2] is None):
            append_font(word, end, 0)

    def clusters():
        start = 0
        while start < len(raw):
            end = offsets.get(advance(iterator))
            if end is None or end <= start:
                raise ValueError('Invalid ICU character boundary')
            # UAX #29 GB9b joins Prepend characters to a following
            # space. In a paragraph the gap is independent of those
            # characters, unless the space itself carries a mark.
            if words and end > start + 1 and raw[end-1] == 32:
                yield start, end-1
                start = end-1
            yield start, end
            start = end

    try:
        if error.value > 0 or first(iterator) != 0:
            raise ValueError('ICU could not segment the text')
        for start, end in clusters():
            if words and raw[start:end] in (b' ', b'\t', b'\n', b'\r', b'\r\n'):
                # Use the original graphemes. A literal space followed by
                # a mark belongs to a word, but TAB and CRLF break before it.
                finish_word(start)
                if spans and spans[-1][2] is None:
                    spans[-1] = (spans[-1][0], end, None)
                else:
                    spans.append((start, end, None))
                word = end
                continue
            # UCHAR_DEFAULT_IGNORABLE_CODE_POINT. A joiner or selector
            # does not need a standalone glyph in the chosen font.
            scalars = [c for c in map(ord, raw[start:end].decode())
                       if c in require_glyph or not has_property(c, 5)]
            if not scalars:
                # Keep an invisible cluster in its surrounding run, so it
                # cannot force a font change in the middle of a ligature.
                # Leading controls join the first visible cluster below.
                if spans and spans[-1][2] is not None:
                    begin, _, index = spans[-1]
                    spans[-1] = (begin, end, index)
                continue
            selected = next((i for i, (font, _) in enumerate(fonts) if covers(font, scalars)), None)
            if selected is None:
                missing.append(dict(utf8Start=start, utf8Length=end - start))
                selected = 0
            if spans and spans[-1][2] == selected:
                spans[-1] = (spans[-1][0], end, selected)
            else:
                append_font(start, end, selected)
    finally:
        close(iterator)
    finish_word(len(raw))
    return spans, missing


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


def bind_paragraph():
    """Bind the public FriBidi API for paragraph levels and paired brackets."""
    name = find_library('fribidi')
    missing = 'Paragraph layout requires FriBidi with bracket support'
    if not name:
        raise ValueError(missing)
    u, index, level = ct.c_uint32, ct.c_int, ct.c_int8
    p = ct.POINTER(u)
    levels = ct.POINTER(level)
    try:
        lib = ct.CDLL(name)

        def bind(symbol, result, *args):
            f = getattr(lib, 'fribidi_' + symbol)
            f.restype, f.argtypes = result, args
            return f

        return (bind('get_bidi_types', None, p, index, p),
                bind('get_bracket_types', None, p, index, p, p),
                bind('get_par_embedding_levels_ex', level, p, p, index, p, levels))
    except (AttributeError, OSError) as error:
        raise ValueError(missing) from error


def paragraph_order(text, default_rtl, base_level):
    """Resolve the original paragraph before choosing any line boundaries."""
    from bisect import bisect_right

    classify, brackets, resolve = bind_paragraph()
    offsets = [0]
    for ch in text:
        offsets.append(offsets[-1] + len(ch.encode('utf-8')))
    length = len(text)
    vector = ct.c_uint32 * length
    data = vector(*map(ord, text))
    classes, pairs = vector(), vector()
    levels = (ct.c_int8 * length)()
    classify(data, length, classes)
    brackets(data, length, classes, pairs)
    # FriBidiParType: the low bit is the direction. Weak defaults are
    # used only in the absence of a strong character (UAX #9 P2-P3).
    mode = 0x20 | int(bool(default_rtl)) if base_level is None else 0x110 | base_level
    base = ct.c_uint32(mode)
    if not resolve(classes, pairs, length, ct.byref(base), levels):
        raise ValueError('FriBidi could not resolve the paragraph')

    # Keep maximal runs of equal resolved levels. Testing a potential
    # break must not repeatedly copy a long word's individual scalars.
    bounds, values = [], []
    last = {0: 0}
    # For L1, include whitespace, isolates, explicit formatting and BN
    # (FriBidiCharType masks). Record the end of the last other scalar.
    ws = 0x00800000 | 0x00008000 | 0x00001000 | 0x00100000
    for i, level in enumerate(levels):
        if not values or level != values[-1]:
            bounds.append(offsets[i])
            values.append(level)
        last[offsets[i+1]] = last[offsets[i]] if classes[i] & ws else offsets[i+1]
    bounds.append(offsets[-1])
    base_level = base.value & 1

    def directions(start, end):
        # L1. Trim to the candidate line and reset its trailing spaces.
        suffix = max(start, last[end])
        i = bisect_right(bounds, start) - 1
        runs = []
        while start < suffix:
            until = min(bounds[i+1], suffix)
            runs.append((start, until, values[i]))
            start, i = until, i + 1
        if suffix < end:
            if runs and runs[-1][2] == base_level:
                suffix = runs.pop()[0]
            runs.append((suffix, end, base_level))
        if len(runs) > 1024:
            raise ValueError('At most 1024 visual runs before wrapping or in a candidate line')

        # L2. Reverse sequences at each descending level. HarfBuzz
        # receives logical text and applies the within-run direction,
        # mark positioning and mirroring itself.
        # For consecutive thresholds containing the very same runs,
        # pairs of reversals cancel. Skip the empty intervening levels.
        thresholds = sorted({r[2] for r in runs}, reverse=True)
        for level, lower in zip(thresholds, thresholds[1:] + [0]):
            if (level - lower) % 2 == 0:
                continue
            i = 0
            while i < len(runs):
                if runs[i][2] < level:
                    i += 1
                    continue
                j = i + 1
                while j < len(runs) and runs[j][2] >= level:
                    j += 1
                runs[i:j] = reversed(runs[i:j])
                i = j
        return [(a, b, 'rtl' if level & 1 else 'ltr') for a, b, level in runs]

    return base_level, directions


def paragraph_lines(text, raw, default_rtl, spans, target, space, measure, *, base_level=None):
    """Fit words in logical order using each candidate's visual runs."""
    from bisect import bisect_right
    from itertools import groupby

    starts = [a for a, _, _ in spans]
    words = []
    for start, end, face in spans:
        if face is None:
            continue
        if words and words[-1][1] == start:
            words[-1][1] = end
        else:
            words.append([start, end])
    if not words:
        raise ValueError('Expected a paragraph with at least one word')

    def fragments(directions):
        for start, end, direction in directions:
            pieces = []
            i = bisect_right(starts, start) - 1
            while start < end:
                limit = min(end, spans[i][1])
                pieces.append((i, start, limit, direction))
                start, i = limit, i + 1
            yield from (reversed(pieces) if direction == 'rtl' else pieces)

    def groups(directions):
        if len(directions) == 1:
            # Both a candidate line and the paragraph start and end
            # on span boundaries. No visual intersection is needed.
            start, end, direction = directions[0]
            lo, hi = bisect_right(starts, start) - 1, bisect_right(starts, end - 1)
            indices = range(lo, hi)
            for i in reversed(indices) if direction == 'rtl' else indices:
                a, b, face = spans[i]
                yield a, b, face, [(a, b, direction)]
            return
        # Keep consecutive segments of the same word and font together
        # when they describe a single logical range. For example, the
        # digits in an Arabic word can precede its letters in paint order.
        for i, pieces in groupby(fragments(directions), key=lambda p: p[0]):
            _, _, face = spans[i]
            parts = [(a, b, d) for _, a, b, d in pieces]
            if len(parts) == 1:
                yield parts[0][0], parts[0][1], face, parts
                continue
            a, b = min(p[0] for p in parts), max(p[1] for p in parts)
            if sum(y - x for x, y, _ in parts) == b - a:
                yield a, b, face, parts
            else:
                for x, y, d in parts:
                    yield x, y, face, [(x, y, d)]

    level, line_order = paragraph_order(text, default_rtl, base_level)
    # A break can bring previously separated fragments of a word
    # together. Preserve the paragraph's XDV rounding boundaries.
    spans = sorted((a, b, face) for a, b, face, _ in groups(line_order(0, len(raw))))
    starts = [a for a, _, _ in spans]
    widths = {}

    def candidate(start, end):
        # L1 can move a word's suffix across a space. Use the actual
        # line's grouping, including any resulting run splits, for fit.
        runs = line_order(start, end)
        ordered = list(groups(runs))
        width = 0
        for _, _, face, parts in ordered:
            if face is None:
                width += space
            else:
                key = (face, tuple(parts))
                if key not in widths:
                    widths[key] = measure(face, parts)
                width += widths[key]
        return start, end, width, runs, ordered

    lines = []
    current = candidate(*words[0])
    for start, end in words[1:]:
        longer = candidate(current[0], end)
        if longer[2] > target:
            lines.append(current)
            current = candidate(start, end)
        else:
            current = longer
    lines.append(current)
    if (sum(len(line[3]) for line in lines) > 1024 or
            sum(face is not None for line in lines for _, _, face, _ in line[4]) > 1024):
        raise ValueError('At most 1024 visual or font runs in a paragraph')
    return level, lines


def shape(args):
    from contextlib import ExitStack
    hb = load_harfbuzz()
    lua_positions = getattr(args, 'luahbtex_positions', False)
    adjustments = getattr(args, 'glue_adjust_sp', None)
    if adjustments is not None and not lua_positions:
        raise ValueError('--glue-adjust-sp requires --luahbtex-positions')
    if lua_positions:
        if args.xetex_positions:
            raise ValueError('Select only one positioning mode')
        hb.hb_font_get_nominal_glyph.argtypes = [ct.c_void_p, ct.c_uint32, ct.POINTER(ct.c_uint32)]
        hb.hb_font_get_nominal_glyph.restype = ct.c_int
        hb.hb_buffer_set_flags.argtypes = [ct.c_void_p, ct.c_uint]
        hb.hb_buffer_set_flags.restype = None
        hb.hb_buffer_set_cluster_level.argtypes = [ct.c_void_p, ct.c_int]
        hb.hb_buffer_set_cluster_level.restype = None
        hb.hb_font_get_glyph_h_advance.argtypes = [ct.c_void_p, ct.c_uint32]
        hb.hb_font_get_glyph_h_advance.restype = ct.c_int32
    wrapping = args.wrap_sp is not None
    # Treat ASCII source whitespace as word separators when wrapping.
    # Each replacement has the same byte count and UTF-16 length.
    text = args.text.translate({9: 32, 10: 32, 13: 32}) if wrapping else args.text
    raw = text.encode('utf-8')
    original = args.text.encode('utf-8') if text != args.text else raw
    if not raw or len(raw) > 65535 or not 0 < args.size_sp <= 0x7fffffff:
        raise ValueError('Expected a nonempty UTF-8 run of at most 65535 bytes and a positive Int32 size')
    if any(ord(c) < 32 for c in text):
        if wrapping:
            raise ValueError('Only TAB, LF and CR are allowed as ASCII controls in a paragraph')
        raise ValueError('Provide one line of text')
    if lua_positions:
        if any(c in text for c in ('\u0085', '\u2028', '\u2029')):
            raise ValueError('Provide a single line for LuaHBTeX positioning')
        glue = lua_glue(raw, adjustments)
    if wrapping:
        if not args.xetex_positions or args.direction != 'auto':
            raise ValueError('Wrapping requires --direction auto and --xetex-positions')
        if any(c in text for c in ('\u0085', '\u2028', '\u2029')):
            raise ValueError('Wrapping does not support Unicode line or paragraph separators')
        space = args.space_sp if args.space_sp is not None else (args.size_sp + 1) // 3
        skip = args.baseline_skip_sp if args.baseline_skip_sp is not None else (args.size_sp * 6 + 2) // 5
        if not (0 < args.wrap_sp <= 0x7fffffff and 0 <= space <= 0x7fffffff and 0 < skip <= 0x7fffffff):
            raise ValueError('Invalid paragraph width, space or baseline skip')
    elif any(v is not None for v in (args.space_sp, args.baseline_skip_sp, args.paragraph_direction)):
        raise ValueError('Paragraph options require --wrap-sp')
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
    if args.direction == 'auto' and not (args.xetex_positions or lua_positions):
        raise ValueError('Automatic direction requires --xetex-positions or --luahbtex-positions')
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
            if lua_positions:
                scale = design_scale(hb, face, 'LuaHBTeX')
                controls = lua_controls(hb, font, text)
            else:
                scale = design_scale(hb, face) if args.xetex_positions else args.size_sp
            hb.hb_font_set_scale(font, scale, scale)
            fonts.append((font, scale))
        buffer = own(hb.hb_buffer_create(), hb.hb_buffer_destroy)
        script = hb.hb_script_from_string(args.script.encode(), -1) if args.script else None
        if args.direction == 'auto':
            rtl = hb.hb_direction_from_string(b'rtl', -1)
            default_rtl = script and hb.hb_script_get_horizontal_direction(script) == rtl
            if not wrapping:
                runs = visual_runs(args.text, default_rtl)
        else:
            runs = [(0, len(raw), args.direction)]
        language = hb.hb_language_from_string(args.language.encode('ascii'), -1)
        features = (Feature * len(args.feature))()
        for i, feature in enumerate(args.feature):
            if not hb.hb_feature_from_string(feature.encode('ascii'), -1, ct.byref(features[i])):
                raise ValueError('Invalid OpenType feature: '+feature)
        shapers = (ct.c_char_p * 2)(b'ot', None)
        if args.fallback_font or wrapping:
            spans, missing = font_spans(hb, fonts, args.text, original, words=wrapping)
            if not wrapping:
                groups = font_runs(spans, runs)
        else:
            groups = [(0, len(raw), 0, runs)]
        clusters = []

        def shape_group(font, scale, segments, *, output=clusters):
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
                if lua_positions:
                    # HB_BUFFER_FLAG_PRESERVE_DEFAULT_IGNORABLES and
                    # HB_BUFFER_CLUSTER_LEVEL_MONOTONE_CHARACTERS, as in luaotfload.
                    hb.hb_buffer_set_flags(buffer, 4)
                    hb.hb_buffer_set_cluster_level(buffer, 1)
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
                if n.value != m.value or len(output) + n.value > 65535:
                    raise ValueError('Glyph count is outside the XDV field range')
                # A segment of default-ignorable characters can disappear
                # entirely when the font has no space glyph.
                if not n.value:
                    continue
                if lua_positions:
                    x = luahbtex_segment(hb, font, raw, end, direction == 'rtl', infos, positions,
                                         n.value, args.size_sp / scale, x, glyphs, output, glue, controls)
                    continue
                x = y = 0
                for i in range(n.value):
                    g, p = infos[i], positions[i]
                    glyphs.append(dict(id=g.glyph, xSP=to_sp(add(x, p.offset_x), origin_x),
                                       ySP=to_sp(add(y, -p.offset_y), origin_y)))
                    output.append(g.cluster)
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
        height, widest = args.size_sp, 0
        if wrapping:
            # Bound shaping work across distinct measurements of a
            # word, including rejected line endings. The final output
            # has its own aggregate 65535-glyph limit.
            budget = 4 * 65535

            def measure(index, segments):
                nonlocal budget
                glyphs, width = shape_group(*fonts[index], segments, output=[])
                budget -= len(glyphs)
                if budget < 0:
                    raise ValueError('Glyph count is outside the XDV field range')
                if not 0 <= width <= hi:
                    raise ValueError(overflow)
                return width

            base = {'ltr': 0, 'rtl': 1}.get(args.paragraph_direction)
            level, lines = paragraph_lines(text, raw, default_rtl, spans, args.wrap_sp, space,
                                           measure, base_level=base)
            height += (len(lines) - 1) * skip
            if height > hi:
                raise ValueError('Paragraph height exceeds the XDV field range')
            runs, groups = [], []
            layout = dict(text=args.text, baseLevel=level, widthSP=args.wrap_sp, spaceSP=space,
                          baselineSkipSP=skip, lines=[])
        else:
            lines = [(0, len(raw), None, runs, groups)]
        for number, (a, b, measured, directions, parts) in enumerate(lines):
            baseline = number * skip if wrapping else 0
            pen = 0
            first_run = len(placed)
            for first, last, index, segments in parts:
                if index is None:
                    pen += space
                    if pen > hi:
                        raise ValueError(overflow)
                    continue
                glyphs, width = shape_group(*fonts[index], segments)
                if not lo <= width <= hi or not lo <= pen + width <= hi:
                    raise ValueError(overflow)
                for g in glyphs:
                    if (g['id'] > 65535 or not lo <= g['xSP'] <= hi or not lo <= g['ySP'] <= hi
                            or not lo <= pen + g['xSP'] <= hi or not lo <= baseline + g['ySP'] <= hi):
                        raise ValueError(overflow)
                    g['xSP'] += pen
                    g['ySP'] += baseline
                placed.append(dict(actualText=original[first:last].decode(), fontID=index,
                                   xSP=pen, ySP=baseline, widthSP=width, glyphs=glyphs))
                if wrapping:
                    groups.append((first, last, index, segments))
                pen += width
            widest = max(widest, abs(pen))
            if wrapping:
                if pen != measured:
                    raise ValueError('Line direction changed a measured width')
                runs.extend(directions)
                layout['lines'].append(dict(utf8Start=a, utf8Length=b-a, firstRun=first_run,
                                            runCount=len(placed)-first_run, ySP=baseline,
                                            widthSP=pen, overflowSP=max(0, pen - args.wrap_sp)))
        if lua_positions and controls:
            raise ValueError('Unsupported invisible cluster in LuaHBTeX positioning')
        if lua_positions and glue:
            raise ValueError('Unsupported space cluster in LuaHBTeX positioning')
        if not clusters:
            raise ValueError('Glyph count is outside the XDV field range')
    page = dict(counters=[1]+[0]*9, runs=placed, rules=[], specials=[], order=['run'] * len(placed))
    faces = [dict(id=i, sizeSP=args.size_sp, faceIndex=index, name=str(path.resolve()), vertical=False)
             for i, (path, index) in enumerate(paths)]
    shaping = dict(harfbuzz=hb.hb_version_string().decode(), direction=args.direction,
                   language=args.language, script=args.script, features=args.feature, utf8Clusters=clusters)
    if args.xetex_positions:
        shaping['positioning'] = 'xetex'
    if lua_positions:
        shaping['positioning'] = 'luahbtex'
        if adjustments is not None:
            shaping['glueAdjustSP'] = [int(v) for v in adjustments.split(',')]
    if args.direction == 'auto':
        shaping['visualRuns'] = [dict(utf8Start=a, utf8Length=b - a, direction=d) for a, b, d in runs]
    if args.fallback_font or wrapping:
        shaping['fontRuns'] = [dict(utf8Start=a, utf8Length=b - a, fontID=index)
                               for a, b, index, _ in groups]
        shaping['uncoveredClusters'] = missing
    if wrapping:
        shaping['paragraph'] = layout
    return dict(version=7, maximumHeightSP=height, maximumWidthSP=widest, fonts=faces, pages=[page],
                shaping=shaping)


if __name__ == '__main__':
    p = argparse.ArgumentParser(prog='baren shape-text', description=__doc__)
    p.add_argument('font', type=Path)
    p.add_argument('text')
    p.add_argument('--fallback-font', type=Path, action='append', default=[], metavar='PATH',
                   help='Try another font per grapheme with ICU and --xetex-positions (Experimental)')
    p.add_argument('--size-sp', type=int, default=655360)
    p.add_argument('--wrap-sp', type=int, help='Wrap a paragraph at spaces (Experimental)')
    p.add_argument('--space-sp', type=int, help='Width of a word space with --wrap-sp (default: 1/3 em) (Experimental)')
    p.add_argument('--baseline-skip-sp', type=int, help='Distance between baselines (default: 1.2 em) (Experimental)')
    p.add_argument('--paragraph-direction', choices=['ltr', 'rtl'], help='Override the paragraph base direction (Experimental)')
    # Preserve the abbreviation accepted before --fallback-font was added.
    p.add_argument('--face', '--fa', type=int, default=0)
    p.add_argument('--direction', choices=['ltr', 'rtl', 'auto'], default='ltr',
                   help='auto selects ICU visual runs with XeTeX or LuaHBTeX positioning (Experimental)')
    p.add_argument('--script')
    # Keep the existing abbreviation when adding --luahbtex-positions.
    p.add_argument('--language', '--l', default='und')
    p.add_argument('--feature', action='append', default=[])
    p.add_argument('--xetex-positions', action='store_true',
                   help='Use XeTeX rounding for cumulative glyph positions and run width (Experimental)')
    p.add_argument('--luahbtex-positions', action='store_true',
                   help='Use luaotfload Harf rounding for horizontal glyphs and kerns (Experimental)')
    p.add_argument('--glue-adjust-sp', metavar='N,...',
                   help='Add signed sp per ASCII space in input order with --luahbtex-positions. '
                        'Use --glue-adjust-sp=-8,25 for a list starting with a negative value (Experimental)')
    try:
        print(json.dumps(shape(p.parse_args()), ensure_ascii=False, indent=2))
    except (ValueError, OSError, AttributeError) as error:
        sys.exit('baren shape-text: '+str(error))
