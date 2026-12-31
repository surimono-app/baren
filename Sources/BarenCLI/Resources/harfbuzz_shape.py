"""Shape a single directional OpenType run for Baren's positioned XDV writer."""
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
        'buffer_destroy': (None, [ptr]),
        'buffer_add_utf8': (None, [ptr, string, integer, unsigned, integer]),
        'direction_from_string': (integer, [string, integer]),
        'buffer_set_direction': (None, [ptr, integer]),
        'script_from_string': (ct.c_uint32, [string, integer]),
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


def xetex_sp(units, size_sp, upem):
    """Convert a cumulative design-space position as in XeTeX 0.999996."""
    # XeTeXFontInst::unitsToPoints uses single precision. D2Fix adds
    # half a scaled point and truncates toward zero, even below zero.
    size = ct.c_float(size_sp / 65536).value
    product = ct.c_float(ct.c_float(units).value * size).value
    points = ct.c_float(product / upem).value
    return int(points * 65536 + 0.5)


def shape(args):
    from contextlib import ExitStack
    hb = load_harfbuzz()
    raw = args.text.encode('utf-8')
    if not raw or len(raw) > 65535 or not 0 < args.size_sp <= 0x7fffffff:
        raise ValueError('Expected a nonempty UTF-8 run of at most 65535 bytes and a positive Int32 size')
    if any(ord(c) < 32 for c in args.text):
        raise ValueError('Provide one line of text')
    if not args.font.is_file() or args.font.stat().st_size > 128 * 1024 * 1024:
        raise ValueError('Expected a font file of at most 128 MiB')
    if len(bytes(args.font.resolve())) > 255:
        raise ValueError("Resolved font path exceeds the 255-byte XDV name field")
    if args.script and (len(args.script) != 4 or not args.script.isascii() or not args.script.isalpha()):
        raise ValueError('Expected a four-letter ISO 15924 script tag')
    if len(args.feature) > 64:
        raise ValueError('At most 64 features per run')
    with ExitStack() as release:
        def own(handle, destroy):
            if not handle:
                raise ValueError('HarfBuzz could not load the requested font or allocate a buffer')
            release.callback(destroy, handle)
            return handle
        blob = own(hb.hb_blob_create_from_file_or_fail(bytes(args.font)), hb.hb_blob_destroy)
        if not 0 <= args.face < hb.hb_face_count(blob):
            raise ValueError('Font face index is outside this font')
        face = own(hb.hb_face_create(blob, args.face), hb.hb_face_destroy)
        if not hb.hb_face_get_glyph_count(face):
            raise ValueError('This font has no glyphs')
        font = own(hb.hb_font_create(face), hb.hb_font_destroy)
        hb.hb_ot_font_set_funcs(font)
        scale = design_scale(hb, face) if args.xetex_positions else args.size_sp
        hb.hb_font_set_scale(font, scale, scale)
        buffer = own(hb.hb_buffer_create(), hb.hb_buffer_destroy)
        hb.hb_buffer_add_utf8(buffer, raw, len(raw), 0, len(raw))
        hb.hb_buffer_set_direction(buffer, hb.hb_direction_from_string(args.direction.encode(), -1))
        if args.script:
            hb.hb_buffer_set_script(buffer, hb.hb_script_from_string(args.script.encode(), -1))
        hb.hb_buffer_set_language(buffer, hb.hb_language_from_string(args.language.encode('ascii'), -1))
        hb.hb_buffer_guess_segment_properties(buffer)
        features = (Feature * len(args.feature))()
        for i, feature in enumerate(args.feature):
            if not hb.hb_feature_from_string(feature.encode('ascii'), -1, ct.byref(features[i])):
                raise ValueError('Invalid OpenType feature: '+feature)
        shapers = (ct.c_char_p * 2)(b'ot', None)
        if not hb.hb_shape_full(font, buffer, features, len(features), shapers) or not hb.hb_buffer_allocation_successful(buffer):
            raise ValueError('OpenType shaping failed')
        n, m = ct.c_uint(), ct.c_uint()
        infos = hb.hb_buffer_get_glyph_infos(buffer, ct.byref(n))
        positions = hb.hb_buffer_get_glyph_positions(buffer, ct.byref(m))
        if not n.value or n.value != m.value or n.value > 65535:
            raise ValueError('Glyph count is outside the XDV field range')
        # XeTeX also keeps the pen in single precision. This affects
        # long runs once design-space coordinates exceed 2^24.
        def add(position, delta):
            if args.xetex_positions:
                return ct.c_float(position + ct.c_float(delta).value).value
            return position + delta

        # Convert only after adding advances and mark offsets. Rounding
        # each individual advance to sp can shift every following glyph.
        def to_sp(value):
            return xetex_sp(value, args.size_sp, scale) if args.xetex_positions else value

        glyphs, clusters = [], []
        x, y = 0, 0
        for i in range(n.value):
            g, p = infos[i], positions[i]
            glyphs.append(dict(id=g.glyph, xSP=to_sp(add(x, p.offset_x)), ySP=to_sp(add(y, -p.offset_y))))
            clusters.append(g.cluster)
            x = add(x, p.advance_x)
            y = add(y, -p.advance_y)
        x = to_sp(x)
    lo, hi = -(1 << 31), (1 << 31)-1
    if not lo <= x <= hi or any(g['id'] > 65535 or not lo <= g['xSP'] <= hi or not lo <= g['ySP'] <= hi for g in glyphs):
        raise ValueError('Shaped width, glyph ID or glyph position exceeds the XDV field range')
    run = dict(actualText=args.text, fontID=0, xSP=0, ySP=0, widthSP=x, glyphs=glyphs)
    page = dict(counters=[1]+[0]*9, runs=[run], rules=[], specials=[], order=['run'])
    font = dict(id=0, sizeSP=args.size_sp, faceIndex=args.face, name=str(args.font.resolve()), vertical=False)
    shaping = dict(harfbuzz=hb.hb_version_string().decode(), direction=args.direction,
                   language=args.language, script=args.script, features=args.feature, utf8Clusters=clusters)
    if args.xetex_positions:
        shaping['positioning'] = 'xetex'
    return dict(version=7, maximumHeightSP=args.size_sp, maximumWidthSP=abs(x), fonts=[font], pages=[page],
                shaping=shaping)


if __name__ == '__main__':
    p = argparse.ArgumentParser(prog='baren shape-text', description=__doc__)
    p.add_argument('font', type=Path)
    p.add_argument('text')
    p.add_argument('--size-sp', type=int, default=655360)
    p.add_argument('--face', type=int, default=0)
    p.add_argument('--direction', choices=['ltr', 'rtl'], default='ltr')
    p.add_argument('--script')
    p.add_argument('--language', default='und')
    p.add_argument('--feature', action='append', default=[])
    p.add_argument('--xetex-positions', action='store_true',
                   help='Use XeTeX rounding for cumulative glyph positions and run width (Experimental)')
    try:
        print(json.dumps(shape(p.parse_args()), ensure_ascii=False, indent=2))
    except (ValueError, OSError, AttributeError) as error:
        sys.exit('baren shape-text: '+str(error))
