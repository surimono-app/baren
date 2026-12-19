"""Convert METAFONT's actual black pixels to a searchable, independently named font.

The GF grid comes from the same 600 dpi ljfour mode used for TeX Live's
stock PK fonts. The outline follows pixel edges without tracing or smoothing.
"""
from collections import defaultdict
from io import BytesIO
import os
from pathlib import Path
import re
import struct
import subprocess

from fontTools.fontBuilder import FontBuilder
from fontTools.pens.ttGlyphPen import TTGlyphPen

EM = 4096
COPYRIGHT = "Original EC fonts copyright 1990–2012 Norbert Schwarz and Jörg Knappen."
CREDIT = "Derived by the Baren project from EC METAFONT output. Report display-font errors to the Baren project."
LICENSE = "EC font distribution conditions. The complete notice is distributed in EC-Fonts-License.txt."


def read_gf(raw):
    """Read GF character paint spans in signed baseline-relative pixel coordinates."""
    pos = 0

    def number(length, signed=False):
        nonlocal pos
        result = int.from_bytes(raw[pos:pos+length], "big", signed=signed)
        pos += length
        return result

    if number(1) != 247 or number(1) != 131:
        raise ValueError("Expected GF preamble")
    length = number(1)
    pos += length
    glyphs = {}
    slot = None
    while pos < len(raw):
        op = number(1)
        if op == 248:
            if slot is not None:
                raise ValueError("Unclosed GF character")
            _, design, _, hppp, vppp = struct.unpack_from(">IIIII", raw, pos)
            return glyphs, design / (1 << 20), hppp / 65536, vppp / 65536
        if op in (67, 68):
            if slot is not None:
                raise ValueError("Nested GF character")
            if op == 67:
                slot, _, left, _, _, y = (number(4, signed=True) for _ in range(6))
            else:
                slot, dx, xmax, _, y = (number(1) for _ in range(5))
                left = xmax - dx
            x, black = left, False
            rows = defaultdict(list)
        elif op == 69:
            glyphs[slot % 256] = dict(rows)
            slot = None
        elif 239 <= op <= 242:
            length = number(op - 238)
            pos += length
        elif op == 243:
            pos += 4
        elif op == 244:
            continue
        elif slot is None:
            raise ValueError(f"Unexpected GF opcode {op} outside a character")
        elif op <= 66:
            width = op if op < 64 else number(op - 63)
            if black and width:
                rows[y].append((x, x + width))
            x += width
            black = not black
        elif 70 <= op <= 73:
            y -= 1 + (0 if op == 70 else number(op - 70))
            x, black = left, False
        elif 74 <= op <= 238:
            y -= 1
            x, black = left + op - 74, True
        else:
            raise ValueError(f"Unsupported GF opcode {op}")
    raise ValueError("Missing GF postamble")


def boundaries(rows):
    """Trace the exact contours of a mask; clockwise edges keep ink on the right."""
    pixels = {(x, y) for y, spans in rows.items() for left, right in spans for x in range(left, right)}
    outgoing = defaultdict(set)
    for x, y in sorted(pixels):
        if (x-1, y) not in pixels:
            outgoing[x, y].add((x, y+1))
        if (x, y+1) not in pixels:
            outgoing[x, y+1].add((x+1, y+1))
        if (x+1, y) not in pixels:
            outgoing[x+1, y+1].add((x+1, y))
        if (x, y-1) not in pixels:
            outgoing[x+1, y].add((x, y))
    while outgoing:
        start = next(iter(outgoing))
        point, direction = start, None
        corners = []
        while True:
            options = outgoing[point]
            if len(options) == 1 or direction is None:
                target = min(options)
            else:
                # Two diagonally touching pixels share a corner. Taking a
                # right turn keeps their separate contours closed.
                dx, dy = direction
                right = (point[0] + dy, point[1] - dx)
                target = right if right in options else min(options)
            options.remove(target)
            if not options:
                del outgoing[point]
            step = target[0] - point[0], target[1] - point[1]
            if step != direction:
                corners.append(point)
            direction = step
            point = target
            if point == start:
                break
        if len(corners) > 2:
            a, b, c = corners[-1], corners[0], corners[1]
            if (b[0]-a[0])*(c[1]-b[1]) == (b[1]-a[1])*(c[0]-b[0]):
                corners.pop(0)
            yield corners


def symbol_inventory(source):
    pattern = r'\("([^"]+)", ([0-9]+), "([^"]+)"\)'
    values = [(int(slot), char) for _, slot, char in re.findall(pattern, source.read_text())]
    if len(set(slot for slot, _ in values)) != len(values) or any(len(char) != 1 for _, char in values):
        raise ValueError("Display font requires one unique slot and Unicode scalar for each symbol")
    return dict(values)


def mf_environment(texmf):
    return {**os.environ, "SOURCE_DATE_EPOCH": "1735689600", "FORCE_SOURCE_DATE":"1", "TZ":"UTC", "TEXMFCNF": str(texmf/"web2c"), "TEXMF": str(texmf),
            "MFINPUTS": f".:{texmf}/metafont//:{texmf}/fonts/source//", "MFBASES": "."}


def run_mf(args, directory, environment):
    result = subprocess.run(["mf", "-recorder", "-interaction=nonstopmode", *args], cwd=directory,
                            env=environment, stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
    if result.returncode:
        raise RuntimeError(result.stdout.decode(errors="replace"))


def font_from_gf(raw, family, inventory, metrics, notice=LICENSE, *, copyright_text=COPYRIGHT, credit=CREDIT):
    masks, design, hppp, vppp = read_gf(raw)
    sx, sy = EM / (design * hppp), EM / (design * vppp)
    glyphs = {".notdef": TTGlyphPen(None).glyph(), "space": TTGlyphPen(None).glyph()}
    advances = {".notdef": (0, 0), "space": (EM // 3, 0)}
    cmap = {32: "space"}
    slots = [{} for _ in range(256)]
    for slot, text in inventory.items():
        if slot not in masks:
            raise ValueError(f"Missing METAFONT glyph {slot} in {family}")
        shape = TTGlyphPen(None)
        for contour in boundaries(masks[slot]):
            coordinates = [(round(x * sx), round(y * sy)) for x, y in contour]
            shape.moveTo(coordinates[0])
            for point in coordinates[1:]:
                shape.lineTo(point)
            shape.closePath()
        name = "s" + str(slot)
        glyph = shape.glyph()
        glyphs[name] = glyph
        xmin = min((p[0] for p in glyph.coordinates), default=0)
        width, = struct.unpack_from(">i", metrics, slot*12)
        advances[name] = round(width * EM / (1 << 20)), xmin
        cmap[ord(text)] = name
        slots[slot][text] = 0
    font = FontBuilder(EM, isTTF=True)
    font.setupGlyphOrder(list(glyphs))
    font.setupCharacterMap(cmap)
    font.setupGlyf(glyphs)
    font.setupHorizontalMetrics(advances)
    font.setupHorizontalHeader(ascent=round(EM*.8), descent=-round(EM*.2))
    font.setupOS2(sTypoAscender=round(EM*.8), sTypoDescender=-round(EM*.2),
                  usWinAscent=EM, usWinDescent=EM//2)
    font.setupNameTable({"familyName": family, "styleName": "Regular", "psName": family, "fullName": family,
                         "uniqueFontIdentifier": "Baren/1/" + family, "version": "Version 1.0",
                         "copyright": copyright_text, "description": credit, "licenseDescription": notice})
    font.setupPost()
    font.font["head"].created = font.font["head"].modified = 2082844800
    font.font.recalcTimestamp = False
    font.font.flavor = "woff2"
    output = BytesIO()
    font.save(output)
    return slots, output.getvalue()
