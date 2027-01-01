"""Measure the words of a native article for Baren's Swift line breaker."""
import argparse
from contextlib import ExitStack
import ctypes as ct
from functools import lru_cache
import json
from pathlib import Path
import sys

# The CLI runs Python in isolated mode. Load only the packaged sibling.
sys.path.insert(0, str(Path(__file__).resolve().parent))
import harfbuzz_shape as shaping


class Extents(ct.Structure):
    _fields_ = [(field, ct.c_int32) for field in ('left', 'top', 'width', 'height')]


def bind():
    # A document uses the same libraries for all its words.
    shaping.load_harfbuzz = lru_cache(maxsize=1)(shaping.load_harfbuzz)
    shaping.icu_bidi = lru_cache(maxsize=1)(shaping.icu_bidi)
    hb = shaping.load_harfbuzz()
    hb.hb_font_get_glyph_extents.argtypes = [ct.c_void_p, ct.c_uint32, ct.POINTER(Extents)]
    hb.hb_font_get_glyph_extents.restype = ct.c_int
    hb.hb_font_get_nominal_glyph.argtypes = [ct.c_void_p, ct.c_uint32, ct.POINTER(ct.c_uint32)]
    hb.hb_font_get_nominal_glyph.restype = ct.c_int
    hb.hb_font_get_glyph_h_advance.argtypes = [ct.c_void_p, ct.c_uint32]
    hb.hb_font_get_glyph_h_advance.restype = ct.c_int32
    return hb


class Face:
    def __init__(self, hb, cleanup, face):
        def own(value, release):
            if not value:
                raise ValueError('Could not open native article font')
            cleanup.callback(release, value)
            return value

        self.hb = hb
        self.path = Path(face['path'])
        self.size = face['sizeSP']
        self.args = dict(font=self.path, size_sp=self.size, script=face['script'], face=0,
                         language=face['language'], feature=face['features'], direction='auto',
                         xetex_positions=True, fallback_font=[], wrap_sp=None, space_sp=None,
                         baseline_skip_sp=None, paragraph_direction=None)
        blob = own(hb.hb_blob_create_from_file_or_fail(bytes(self.path)), hb.hb_blob_destroy)
        if hb.hb_face_count(blob) != 1:
            raise ValueError('Choose a single-face OpenType font for the article')
        raw = own(hb.hb_face_create(blob, 0), hb.hb_face_destroy)
        self.upem = shaping.design_scale(hb, raw)
        self.font = own(hb.hb_font_create(raw), hb.hb_font_destroy)
        hb.hb_ot_font_set_funcs(self.font)
        hb.hb_font_set_scale(self.font, self.upem, self.upem)
        space = ct.c_uint32()
        if not hb.hb_font_get_nominal_glyph(self.font, 32, ct.byref(space)):
            raise ValueError('Article font lacks a space')
        advance = hb.hb_font_get_glyph_h_advance(self.font, space.value)
        self.space = shaping.xetex_sp(advance, self.size, self.upem)
        self.boxes = {}

    def box(self, gid):
        if gid not in self.boxes:
            box = Extents()
            if not self.hb.hb_font_get_glyph_extents(self.font, gid, ct.byref(box)):
                raise ValueError('Missing outline metrics for native glyph')
            self.boxes[gid] = (shaping.xetex_points(box.top, self.size, self.upem) * 65536,
                               shaping.xetex_points(box.top + box.height, self.size, self.upem) * 65536)
        return self.boxes[gid]

    def measure(self, text):
        record = shaping.shape(argparse.Namespace(text=text, **self.args))
        run, = record['pages'][0]['runs']
        height = depth = 0
        for glyph in run['glyphs']:
            if not glyph['id']:
                raise ValueError('Selected article font has a missing glyph')
            top, bottom = self.box(glyph['id'])
            down = glyph['ySP']
            # XeTeX rounds the signed edge after subtracting the mark offset.
            height = max(height, int(ct.c_float(top - down).value + 0.5))
            depth = max(depth, -int(ct.c_float(bottom - down).value + 0.5))
        return dict(widthSP=run['widthSP'], heightSP=height, depthSP=depth, spaceSP=self.space,
                    glyphs=run['glyphs'])


def main():
    request = json.loads(sys.stdin.buffer.read(4 * 1024 * 1024 + 1))
    if not 1 <= len(request['fonts']) <= 64 or not 1 <= len(request['words']) <= 8192:
        raise ValueError('Invalid article measurement count')
    files = {Path(font['path']) for font in request['fonts']}
    if (any(not path.is_absolute() or not path.is_file() or len(bytes(path)) > 255 for path in files)
            or sum(path.stat().st_size for path in files) > 128 * 1024 * 1024):
        raise ValueError('Expected at most 128 MiB of article fonts with paths up to 255 bytes')
    hb = bind()
    output = []
    remaining = request['remainingGlyphs']
    if not len(request['words']) <= remaining <= 262144:
        raise ValueError('Invalid remaining glyph budget')
    with ExitStack() as release:
        faces = [Face(hb, release, face) for face in request['fonts']]
        for item in request['words']:
            metrics = faces[item['font']].measure(item['text'])
            remaining -= len(metrics['glyphs'])
            if remaining < 0:
                raise ValueError('Too many native glyphs in this article')
            output.append(metrics)
    json.dump(output, sys.stdout, separators=(',', ':'))


if __name__ == '__main__':
    try:
        main()
    except (OSError, ValueError, AttributeError, IndexError, KeyError, TypeError) as error:
        message = str(error)
        if message.startswith('shape-text requires '):
            message = message[len('shape-text '):]
        sys.exit('baren shape-article: ' + message)
