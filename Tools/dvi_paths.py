"""Read the closed vector grammar produced by classicDVI, without executing specials.

This is an export integrity check, separate from the original LaTeX/DVI oracle.
Unknown operators, a broken save/restore, extra operands and missing paint fail.
"""
import math
import re

from deferred_destinations import LabelDVI, exported_destinations
from dvi_import import ONE_INCH_SP, scale_fix_word, tfm_width_table
from verify_graphics_rotation import geometry


PREFIX = ('ps: gsave currentpoint translate Resolution 4736286.72 div VResolution 4736286.72 div scale DVImag dup scale '
          '-4736287 -4736287 translate newpath ').encode()
TYPES = {'moveto': ('move', 2), 'lineto': ('line', 2), 'curveto': ('curve', 6), 'closepath': ('close', 0)}


def number(text):
    if not re.fullmatch(r'-?\d+(?:\.\d+)?(?:[eE][+-]?\d+)?', text) or not math.isfinite(float(text)):
        raise ValueError('Invalid DVI numeric operand')
    return float(text)


def integer(text):
    if not re.fullmatch(r'-?\d+', text) or not -(1 << 31) <= int(text) < (1 << 31):
        raise ValueError('Invalid DVI integer operand')
    return int(text)


def channels(tokens):
    values = list(map(number, tokens))
    if len(values) != 3 or not all(0 <= x <= 1 for x in values):
        raise ValueError('Invalid exported RGB')
    return values


def parse_path(payload):
    if not payload.startswith(PREFIX):
        raise ValueError('Unexpected vector coordinate mapping')
    tokens = payload[len(PREFIX):].decode('ascii').split()
    if tokens[-1:] != ['grestore']:
        raise ValueError('Unbalanced path special')
    points, clips, stack, path = [], [], [], {}
    phase = 'clips'
    for word in tokens[:-1]:
        if word in TYPES:
            kind, arity = TYPES[word]
            if phase not in ('clips', 'paint', 'style') or len(stack) != arity or (not points and kind != 'move'):
                raise ValueError('Invalid segment in path special')
            points.append({'kind':kind, 'pointsSP':list(map(integer, stack))})
        elif word in ('clip', 'eoclip') and phase == 'clips' and not stack:
            clips.append({'evenOdd':word == 'eoclip', 'segments':points})
            points, phase = [], 'reset'
        elif word == 'newpath' and phase == 'reset' and not stack:
            phase = 'clips'
        elif word == 'setrgbcolor' and phase == 'clips' and not points:
            path.update(clips=clips, rgb=channels(stack))
            phase = 'paint'
        elif word == 'setlinewidth' and phase == 'paint' and not points and len(stack) == 1:
            path['widthSP'], phase = integer(stack[0]), 'cap'
        elif word == 'setlinecap' and phase == 'cap' and len(stack) == 1:
            path['lineCap'], phase = integer(stack[0]), 'join'
        elif word == 'setlinejoin' and phase == 'join' and len(stack) == 1:
            path['lineJoin'], phase = integer(stack[0]), 'miter'
        elif word == 'setmiterlimit' and phase == 'miter' and len(stack) == 1:
            path['miterLimit'], phase = number(stack[0]), 'dash'
        elif word == 'setdash' and phase == 'dash' and len(stack) >= 3 and stack[0] == '[' and stack[-2] == ']':
            path['dashSP'] = list(map(integer, stack[1:-2]))
            path['dashPhaseSP'], phase = integer(stack[-1]), 'style'
        elif (word in ('stroke', 'fill', 'eofill') and points and not stack and
              phase == ('style' if word == 'stroke' else 'paint')):
            path.update(segments=points, style='evenOdd' if word == 'eofill' else word)
            phase = 'done'
        elif phase != 'done' and (word in ('[', ']') or re.fullmatch(r'[-+0-9.eE]+', word)):
            stack.append(word)
            continue
        else:
            raise ValueError('Unexpected path operator: ' + word)
        stack = []
    if phase != 'done' or stack:
        raise ValueError('Incomplete vector special')
    if len(clips) > 32:
        raise ValueError('Excessive vector clipping depth')
    if path['style'] == 'stroke':
        dash = path['dashSP']
        if (path['widthSP'] <= 0 or path['miterLimit'] < 1 or path['lineCap'] not in range(3)
                or path['lineJoin'] not in range(3) or any(v < 0 for v in dash) or (dash and not any(dash))):
            raise ValueError('Invalid stroke parameters')
    return path


MATRIX_PREFIX = b'ps: gsave currentpoint currentpoint translate ['
MATRIX_SUFFIX = b' 0 0] concat neg exch neg exch translate'


def glyph_matrix(payload):
    """Decode the exported baseline vector without rounding it to an angle."""
    if not payload.startswith(MATRIX_PREFIX) or not payload.endswith(MATRIX_SUFFIX):
        raise ValueError('Invalid oblique glyph protocol')
    fields = payload[len(MATRIX_PREFIX):-len(MATRIX_SUFFIX)].decode('ascii').split(' ')
    if len(fields) != 4:
        raise ValueError('Expected four oblique glyph coefficients')
    x, y, c, d = map(number, fields)
    if x == 0 or y == 0 or (c, d) != (-y, x) or x*x + y*y > 2:
        raise ValueError('Invalid oblique glyph matrix')
    return {'x': x, 'y': y}


class VectorDVI(LabelDVI):
    def __init__(self, path, dist, media):
        super().__init__(path, dist, exported=True)
        self.page_media = media
        self.size_pages = []
        self.rgb = [0, 0, 0]
        self.oblique = None
        self.next_offset = None
        self.awaiting_restore = False

    def begin(self):
        if any(self.rgb) or len(self.pages) >= len(self.page_media):
            self.reject('Unexpected page or ink leaking across pages')
        self.paper = self.page_media[len(self.pages)]
        super().begin()
        self.page['paths'] = []

    def run(self):
        pages = super().run()
        if self.oblique is not None:
            self.reject('Unclosed oblique glyph')
        return pages

    def page_command(self, op):
        # ClassicDVI emits one advancing character at the current point and
        # restores the graphics state immediately. The matrix acts on the
        # glyph only. DVI advances by the untransformed TFM width.
        if self.oblique is not None:
            if self.op_offset != self.next_offset:
                self.reject('Intervening command in oblique glyph')
            if self.awaiting_restore:
                if not 239 <= op <= 242:
                    self.reject('Expected restore after oblique glyph')
            elif op > 128:
                self.reject('Expected a single advancing oblique glyph')
        super().page_command(op)

    def special(self, payload):
        if self.oblique is not None:
            if not self.awaiting_restore or payload != b'ps: currentpoint grestore moveto':
                self.reject('Unexpected special in oblique glyph')
            self.oblique = self.next_offset = None
            self.awaiting_restore = False
            return
        if payload.startswith(MATRIX_PREFIX):
            if self.rotation_stack or self.page is None:
                self.reject('Oblique glyph inside a rotation or outside a page')
            self.oblique = glyph_matrix(payload)
            self.next_offset = self.r.offset
            return
        if payload.startswith(PREFIX):
            if self.rotation_stack or self.page is None:
                self.reject('Positioned vector inside a rotation or outside a page')
            if self.position() != (ONE_INCH_SP, ONE_INCH_SP):
                self.reject('Vector device origin is not DVI (0,0)')
            paths = self.page['paths']
            self.page['paintOrder'].append({'kind':'path', 'index':len(paths)})
            paths.append(parse_path(payload))
            return
        if payload.startswith(b'color rgb '):
            self.rgb = channels(payload.decode('ascii').split()[2:])
            return
        if payload.startswith(b'color'):
            self.reject('Unexpected color command in export')
        if payload.startswith(b'papersize='):
            self.size_pages.append(len(self.pages))
        super().special(payload)

    def mark(self, kind, mark):
        if self.oblique is not None:
            if kind != 'runs' or self.awaiting_restore:
                self.reject('Expected one oblique glyph')
            x, y = self.oblique['x'], self.oblique['y']
            if not 1 <= mark['sizeSP'] * math.sqrt(x*x + y*y) < (1 << 27):
                self.reject('Invalid oblique glyph dimensions')
            mark['glyphMatrix'] = self.oblique
            self.awaiting_restore = True
            self.next_offset = self.r.offset
        mark['nominal'] = self.rgb
        super().mark(kind, mark)


def nominal(item, key):
    packed = item.get(key, 0)
    return item.get(key+'Components', [((packed >> n) & 255) / 255 for n in (16, 8, 0)])


def path_record(path):
    record = {k:path[k] for k in ('style', 'clips', 'segments')}
    record['rgb'] = nominal(path, 'rgb')
    if path['style'] == 'stroke':
        for key in ('lineCap', 'lineJoin', 'miterLimit', 'widthSP', 'dashSP', 'dashPhaseSP'):
            record[key] = path[key]
    return record


def verify_vector_export(dvi, document, dist, *, reader=False):
    pages = document['pages']
    media = [(p.get('mediaWidthSP', p['widthSP']), p.get('mediaHeightSP', p['heightSP'])) for p in pages]
    driver = VectorDVI(dvi, dist, media)
    decoded = driver.run()
    if driver.size_pages != list(range(len(pages))) or len(decoded) != len(pages) or any(driver.rgb):
        raise ValueError('Exported page count, paper or final color state changed')
    if driver.pgf_prologs != document.get('dviPGFPrologs', []):
        raise ValueError('PGF declarations changed')
    markers = [[i, a['id'], a['xSP'], a['ySP']] for i,p in enumerate(pages,1) for a in p.get('anchors', [])]
    if driver.destinations != exported_destinations(markers, [{'heightSP':h} for _,h in media]):
        raise ValueError('Destination changed')
    widths = {}

    def paint(page, exported):
        basic = geometry([page])[0]
        indices = [item['index'] for item in basic['paintOrder'] if item['kind'] == 'path']
        if sorted(indices) != list(range(len(page.get('paths', [])))):
            raise ValueError('Missing or repeated vector paint')
        if not exported and reader:
            # The physical DVI font at a resized point size advances according
            # to its own scaled TFM, not a second scaling of an integer width.
            for item in basic['runs']:
                font = item['texFont']
                if font not in widths:
                    metric = next((dist/'fonts/tfm').rglob(font+'.tfm'))
                    widths[font] = tfm_width_table(metric.read_bytes())[2]
                item['advanceSP'] = scale_fix_word(widths[font][item['texSlot']], item['sizeSP'])
        records = []
        for step in basic['paintOrder']:
            key, i = step['kind'], step['index']
            if key == 'path':
                item = page['paths'][i]
                records.append((key, item if exported else path_record(item)))
            else:
                table = {'rule':'rules', 'run':'runs'}[key]
                original = page[table][i]
                item = basic[table][i]
                if key == 'run' and 'glyphMatrix' in original:
                    # ClassicDVI does not encode any of these together with a
                    # matrix. Do not drop them when projecting the page to paint.
                    if not exported and any(original.get(field) is not None for field in
                                            ('quarterTurns', 'link', 'glyphOffsetsSP', 'inkOffsetSP')):
                        raise ValueError('Incompatible attribute on oblique glyph')
                    item['glyphMatrix'] = original['glyphMatrix']
                item['fillRGB'] = original['nominal'] if exported else nominal(original, 'fillRGB')
                records.append((key, item))
        return records

    paths = 0
    for n, (raw, original) in enumerate(zip(decoded, pages, strict=True), 1):
        actual, expected = paint(raw, True), paint(original, False)
        if len(actual) != len(expected):
            raise ValueError(f'Exported paint count changed on page {n}')
        for i, (a, b) in enumerate(zip(actual, expected, strict=True)):
            if a != b:
                raise ValueError(f'Exported paint changed on page {n}, step {i}: {a!r} != {b!r}')
        paths += len(raw['paths'])
    return paths
