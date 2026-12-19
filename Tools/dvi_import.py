#!/usr/bin/env python3
"""Inspect standard TeX DVI v2 as Baren pages (fixed barenroman ASCII font).

Supported units are TeX82's preamble constants with magnification 1000.
Coordinates in runs are baselines in scaled points; rules use top-left corners.
A DVI move is retained in the subsequent geometry, never guessed to be a space.
"""
import argparse
from dataclasses import dataclass
from decimal import Decimal, InvalidOperation, ROUND_HALF_UP
import json
import os
from pathlib import Path
import struct
import sys
import tempfile


STANDARD_UNITS = (25400000, 473628672, 1000)
ONE_INCH_SP = 4736287
MAX_INPUT = 16 * 1024 * 1024
MAX_OPERATIONS = 2_000_000
MAX_MARKS = 150_000
MAX_PAGES = 2048
MAX_STACK = 512
MAX_FONTS = 1024
MAX_COORDINATE = 2**31 - 1
MAX_PAPER_PT = 4000  # same physical bound as the HTML renderer


class DVIError(ValueError):
    """Malformed document or unsupported DVI profile."""


def read_limited(path, limit):
    with Path(path).open('rb') as source:
        data = source.read(limit + 1)
    if len(data) > limit:
        raise DVIError(f'{Path(path).name}: file exceeds {limit} bytes')
    return data


def tfm_width_table(data):
    """Return checksum, design size in sp, and TFM slot -> raw fix_word."""
    if len(data) < 24 or len(data) % 4:
        raise DVIError('TFM: incomplete header or word')
    counts = struct.unpack_from('>12H', data)
    lf, lh, first, last, nw, nh, nd, ni, nl, nk, ne, np = counts
    size = last + 1 - first
    if (max(counts) > 32767 or lh < 2 or not 0 <= size <= 256
            or last > 255 or min(nw, nh, nd, ni) == 0
            or lf * 4 > len(data) or any(data[lf*4:]) or lf != 6 + lh + size + sum(counts[4:])):
        raise DVIError('TFM: invalid size table')
    checksum, design = struct.unpack_from('>II', data, 24)
    if not (1 << 20) <= design < (1 << 31):
        raise DVIError('TFM: invalid design size')
    start = 6 + lh
    widths = struct.unpack_from(f'>{nw}I', data, 4 * (start + size))
    if widths[0] or any(raw >> 24 not in (0, 255) for raw in widths):
        raise DVIError('TFM: invalid width table')
    slots = {}
    for n in range(size):
        width, hd, it, _ = data[(start+n)*4:(start+n+1)*4]
        if width >= nw or hd >> 4 >= nh or hd & 15 >= nd or it >> 2 >= ni:
            raise DVIError('TFM: invalid character index')
        if width:
            slots[first + n] = widths[width]
    return checksum, design >> 4, slots


def scale_fix_word(raw, size):
    """TeX82's store_scaled in sp; each division discards a remainder."""
    if not 0 < size < 1 << 27:
        raise DVIError('TFM: font scale outside TeX82 range')
    z, alpha = size, 16
    while z >= 1 << 23:
        z //= 2
        alpha *= 2
    a, b, c, d = raw.to_bytes(4, 'big')
    value = (((d * z // 256 + c * z) // 256) + b * z) // (256 // alpha)
    return value - alpha * z if a == 255 else value


class Reader:
    def __init__(self, data):
        self.data = data
        self.offset = 0

    def take(self, n):
        end = self.offset + n
        if end > len(self.data):
            raise DVIError(f'DVI offset {self.offset}: truncated operand')
        result = self.data[self.offset:end]
        self.offset = end
        return result

    def number(self, n, signed=False):
        return int.from_bytes(self.take(n), 'big', signed=signed)

    def done(self):
        return self.offset == len(self.data)


@dataclass(frozen=True)
class Font:
    name: bytes
    checksum: int
    size: int
    design: int
    widths: dict


def bounded_coordinate(value):
    if not -MAX_COORDINATE <= value <= MAX_COORDINATE:
        raise DVIError('coordinate outside supported 32-bit range')
    return value


class Importer:
    def __init__(self, data, tfm_dir, paper, origin):
        if len(data) > MAX_INPUT:
            raise DVIError('DVI byte budget exceeded')
        if any(not 0 < value <= MAX_PAPER_PT * 65536 for value in paper):
            raise DVIError('paper dimensions outside supported range')
        for value in origin:
            bounded_coordinate(value)
        self.r = Reader(data)
        self.tfm_dir = Path(tfm_dir)
        self.metrics = {}
        self.paper, self.origin = paper, origin
        self.pages = []
        self.page = None
        self.registers = [0] * 6  # h, v, w, x, y, z
        self.stack = []
        self.fonts = {}
        self.used_fonts = set()
        self.messages = []
        self.post_fonts = set()
        self.selected = None
        self.max_depth = self.marks = 0
        self.last_page = -1
        self.post = None
        self.op_offset = 0

    def reject(self, message):
        raise DVIError(f'DVI offset {self.op_offset}: {message}')

    def units(self):
        return tuple(self.r.number(4) for _ in range(3))

    def font_data(self, area, name):
        if area or name not in (b'barenroman', b'barenbold', b'barenslanted', b'cmcsc10', b'cmti10'):
            self.reject('unsupported font; expected a bundled Baren face with no area')
        return read_limited(self.tfm_dir / (name.decode('ascii') + '.tfm'), 32767 * 4 + 512)

    def font_widths(self, name, checksum, size, raw_widths):
        return {slot: scale_fix_word(raw, size) for slot, raw in raw_widths.items()}

    def define_font(self, n):
        key = self.r.number(n)
        checksum, size, design = (self.r.number(4) for _ in range(3))
        area, name_len = self.r.number(1), self.r.number(1)
        directory, name = self.r.take(area), self.r.take(name_len)
        if directory:
            self.reject('DVI font areas are unsupported')
        if name not in self.metrics:
            self.metrics[name] = tfm_width_table(self.font_data(directory, name))
        tfm_checksum, tfm_design, raw_widths = self.metrics[name]
        if tfm_checksum and checksum and checksum != tfm_checksum:
            self.reject('TFM checksum mismatch')
        if design != tfm_design or not 0 < size < 1 << 27:
            self.reject('TFM design size or DVI font scale mismatch')
        previous = self.fonts.get(key)
        if previous is not None:
            if (previous.name, previous.checksum, previous.size, previous.design) != (name, checksum, size, design):
                self.reject('conflicting font definitions')
        else:
            if len(self.fonts) >= MAX_FONTS:
                self.reject('font definition budget exceeded')
            self.fonts[key] = Font(name, checksum, size, design,
                                   self.font_widths(name, checksum, size, raw_widths))
        if self.post is not None:
            self.post_fonts.add(key)

    def begin(self):
        if self.page is not None or self.post is not None:
            self.reject('unexpected beginning of page')
        if len(self.pages) >= MAX_PAGES:
            self.reject('page budget exceeded')
        self.r.take(40)  # ten TeX counter values
        if self.r.number(4, signed=True) != self.last_page:
            self.reject('broken previous-page pointer')
        self.last_page = self.op_offset
        self.registers = [0] * 6
        self.selected = None
        self.stack.clear()
        self.page = {'widthSP': self.paper[0], 'heightSP': self.paper[1],
                     'runs': [], 'rules': [], 'anchors': [], 'paintOrder': []}

    def postamble(self):
        if self.page is not None or self.post is not None:
            self.reject('unexpected postamble')
        self.post = self.op_offset
        if self.r.number(4, signed=True) != self.last_page or self.units() != STANDARD_UNITS:
            self.reject('postamble does not match page chain or preamble')
        self.r.take(8)  # maxima of shipped page boxes, not physical paper dimensions
        depth, pages = self.r.number(2), self.r.number(2)
        if depth < self.max_depth or pages != len(self.pages):
            self.reject('postamble page count or stack size mismatch')

    def finish(self):
        if self.post is None or self.r.number(4, signed=True) != self.post or self.r.number(1) != 2:
            self.reject('invalid post_post pointer or format')
        tail = self.r.data[self.r.offset:]
        if len(tail) < 4 or any(byte != 223 for byte in tail):
            self.reject('invalid trailer padding')
        if not self.used_fonts <= self.post_fonts:
            self.reject('postamble omits a used font definition')

    def mark(self, kind, mark):
        self.marks += 1
        if self.marks > MAX_MARKS:
            self.reject('painted mark budget exceeded')
        self.page['paintOrder'].append({'kind': 'run' if kind == 'runs' else 'rule',
                                        'index': len(self.page[kind])})
        self.page[kind].append(mark)

    def move(self, axis, delta):
        self.registers[axis] = bounded_coordinate(self.registers[axis] + delta)

    def position(self):
        return (bounded_coordinate(self.origin[0] + self.registers[0]),
                bounded_coordinate(self.origin[1] + self.registers[1]))

    def paint_character(self, code, advance):
        if self.selected is None or self.selected not in self.fonts:
            self.reject('character without a defined current font')
        font = self.fonts[self.selected]
        if code not in font.widths:
            self.reject(f'missing TFM slot {code}')
        self.used_fonts.add(self.selected)
        width = font.widths[code]
        x, y = self.position()
        self.mark('runs', self.glyph_record(font, code, x, y, width))
        if advance:
            self.move(0, width)

    def glyph_record(self, font, code, x, y, width):
        if not 32 <= code < 127:
            self.reject(f'unsupported barenroman slot {code}')
        run = {'text': chr(code), 'xSP': x, 'ySP': y, 'sizeSP': font.size,
               'advanceSP': width, 'role': 'body'}
        if font.name == b'barenbold':
            run['fontFace'] = 'bold'
        elif font.name == b'barenslanted':
            run['fontFace'] = 'slanted'
        elif font.name == b'cmti10':
            run['fontFace'] = 'italic'
        elif font.name == b'cmcsc10':
            run['fontFace'] = 'smallCaps'
        return run

    def paint_rule(self, advance):
        height, width = self.r.number(4, signed=True), self.r.number(4, signed=True)
        if height > 0 and width > 0:
            x, y = self.position()
            self.mark('rules', {'xSP': x, 'ySP': bounded_coordinate(y-height),
                                'widthSP': width, 'heightSP': height})
        if advance:
            self.move(0, width)

    def page_command(self, op):
        if op <= 131:
            self.paint_character(op if op < 128 else self.r.number(op-127), True)
        elif op in (132, 137):
            self.paint_rule(op == 132)
        elif 133 <= op <= 136:
            self.paint_character(self.r.number(op-132), False)
        elif op == 140:
            if self.stack:
                self.reject('page ended with a nonempty stack')
            self.pages.append(self.page)
            self.page = None
        elif op == 141:
            if len(self.stack) >= MAX_STACK:
                self.reject('stack budget exceeded')
            self.stack.append(self.registers.copy())
            self.max_depth = max(self.max_depth, len(self.stack))
        elif op == 142:
            if not self.stack:
                self.reject('stack underflow')
            self.registers = self.stack.pop()
        elif 143 <= op <= 170:
            if op <= 146:
                self.move(0, self.r.number(op - 142, signed=True))
            elif 157 <= op <= 160:
                self.move(1, self.r.number(op - 156, signed=True))
            else:
                if op <= 151:
                    base, register, axis = 147, 2, 0
                elif op <= 156:
                    base, register, axis = 152, 3, 0
                elif op <= 165:
                    base, register, axis = 161, 4, 1
                else:
                    base, register, axis = 166, 5, 1
                if op != base:
                    self.registers[register] = self.r.number(op - base, signed=True)
                self.move(axis, self.registers[register])
        elif 171 <= op <= 238:
            self.selected = op - 171 if op <= 234 else self.r.number(op - 234)
            if self.selected not in self.fonts:
                self.reject('selection of undefined font')
            self.used_fonts.add(self.selected)
        elif 239 <= op <= 242:
            self.special(self.r.take(self.r.number(op - 238)))
        else:
            self.reject(f'unsupported opcode {op}')

    def special(self, payload):
        # An empty special is still a shipped whatsit. Keep its exact position
        # and order; zero-length xxx1 through xxx4 have the same meaning.
        if payload == b'':
            x, y = self.position()
            self.mark('rules', {'xSP': x, 'ySP': y, 'widthSP': 0, 'heightSP': 0,
                                'dviEmptySpecial': 'empty'})
            return
        # The stock format emits this declaration before ordinary text. This
        # importer captures page geometry and never executes a driver prologue.
        if payload != b'header=l3backend-dvips.pro':
            self.reject('unrecognized DVI special in the barenroman profile')
        if not self.messages:
            self.messages.append('dvips header declaration header=l3backend-dvips.pro '
                                 'recorded; no driver prologue was loaded or executed.')

    def run(self):
        if self.r.number(1) != 247 or self.r.number(1) != 2 or self.units() != STANDARD_UNITS:
            self.reject('expected TeX DVI v2 with standard units and magnification 1000')
        self.r.take(self.r.number(1))
        operations = 0
        while not self.r.done():
            operations += 1
            if operations > MAX_OPERATIONS:
                self.reject('instruction budget exceeded')
            self.op_offset = self.r.offset
            op = self.r.number(1)
            if op == 138:
                continue
            if 243 <= op <= 246:
                self.define_font(op - 242)
            elif op == 249:
                self.finish()
                return self.pages
            elif self.post is not None:
                self.reject('only font definitions and nops may follow post')
            elif op == 139:
                self.begin()
            elif op == 248:
                self.postamble()
            elif self.page is None:
                self.reject('page command outside a page')
            else:
                self.page_command(op)
        self.reject('missing post_post')


def read_document(path, tfm_dir, paper, origin=(ONE_INCH_SP, ONE_INCH_SP)):
    importer = Importer(read_limited(path, MAX_INPUT), tfm_dir, paper, origin)
    pages = importer.run()
    if not pages:
        raise DVIError('this page-output profile requires at least one DVI page')
    inputs = [Path(path).name] + sorted(name.decode('ascii') + '.tfm' for name in importer.metrics)
    return {'version': 1, 'units': 'sp', 'producer': 'reference-dvi',
            'pages': pages, 'inputs': inputs, 'messages': importer.messages}


def pt_to_sp(value):
    try:
        pt = Decimal(value)
        if not pt.is_finite() or not 0 < pt <= MAX_PAPER_PT:
            raise ValueError
        return int((pt * 65536).to_integral_value(rounding=ROUND_HALF_UP))
    except (ValueError, InvalidOperation) as exc:
        raise argparse.ArgumentTypeError(f'expected positive TeX pt, at most {MAX_PAPER_PT}') from exc


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('dvi', type=Path)
    parser.add_argument('--tfm-dir', required=True, type=Path)
    parser.add_argument('-o', '--output', required=True, type=Path)
    parser.add_argument('--paper-width', type=pt_to_sp, default=360 * 65536, metavar='PT')
    parser.add_argument('--paper-height', type=pt_to_sp, default=180 * 65536, metavar='PT')
    parser.add_argument('--origin-x-sp', type=int, default=ONE_INCH_SP)
    parser.add_argument('--origin-y-sp', type=int, default=ONE_INCH_SP)
    args = parser.parse_args(argv)
    tmp = None
    try:
        document = read_document(args.dvi, args.tfm_dir, (args.paper_width, args.paper_height),
                                 (args.origin_x_sp, args.origin_y_sp))
        protected = {args.dvi.resolve()} | {(args.tfm_dir/name).resolve() for name in document['inputs'][1:]}
        # A valid metric in the selected directory may be needed by a later
        # document even when this particular DVI has no font marks.
        if (args.output.resolve() in protected or
                (args.output.resolve().parent == args.tfm_dir.resolve() and args.output.suffix.lower() == '.tfm')):
            raise DVIError('output must be distinct from inputs')
        with tempfile.NamedTemporaryFile(mode='w', encoding='utf-8', dir=args.output.parent,
                                         prefix='.baren-dvi-', delete=False) as output:
            tmp = Path(output.name)
            json.dump(document, output, ensure_ascii=False, indent=2)
            output.write('\n')
        os.replace(tmp, args.output)
    except (DVIError, OSError) as exc:
        print(f'baren-dvi: {exc}', file=sys.stderr)
        return 1
    finally:
        if tmp is not None:
            tmp.unlink(missing_ok=True)
    return 0


if __name__ == '__main__':
    sys.exit(main())
