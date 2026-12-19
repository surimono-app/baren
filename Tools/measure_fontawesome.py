#!/usr/bin/env python3
"""Build numeric records from the pdfTeX probe documented in Notices/FontAwesome5.md."""
import argparse
from pathlib import Path
import struct


ROOT = Path(__file__).resolve().parents[1]
ASSETS = ROOT / "Sources/BarenCore/Resources"
# DVI identifiers from tftopl. No glyph program or encoding is embedded.
FACES = {
    "fa5free0regular": ("BarenFACircleRegular", 0o27633762122, 37),
    "fa5free0solid": ("BarenFACircleSolid", 0o32454607147, 256),
}


def parse(lines):
    faces = {}
    for line in lines:
        if line.startswith("FACE="):
            name = line[5:]
            if name not in FACES or name in faces:
                raise ValueError("Unexpected or duplicate face")
            glyphs, params = {}, []
            faces[name] = glyphs, params
        elif line.startswith("GLYPH="):
            slot, *values = map(int, line[6:].split(","))
            if not 0 <= slot <= 255 or slot in glyphs or len(values) != 4:
                raise ValueError("Unexpected or duplicate slot")
            glyphs[slot] = values
        elif line.startswith("PARAM="):
            params.append(int(line[6:]))
    if set(faces) != set(FACES):
        raise ValueError("Incomplete measurement")
    return faces


def record(checksum, glyphs, parameters):
    # At 16 pt a scaled point is one unit of a TFM fix_word. The width
    # index zero marks a missing character, even for a real zero advance.
    tables = [[0] for _ in range(4)]
    info = []
    for slot in range(256):
        if slot not in glyphs:
            info.append(0)
            continue
        bits = 0
        for i, (value, table, shift, limit) in enumerate(zip(
                glyphs[slot], tables, (24, 20, 16, 10), (256, 16, 16, 64))):
            if value not in table[int(i == 0):]:
                table.append(value)
            if len(table) > limit:
                raise ValueError("Too many distinct measurements")
            bits |= table.index(value, int(i == 0)) << shift
        info.append(bits)
    dims = [v for table in tables for v in table] + parameters
    directory = [8 + len(info) + len(dims), 2, 0, 255, *map(len, tables), 0, 0, 0, 7]
    return (struct.pack(">12H2I", *directory, checksum, 10 << 20)
            + struct.pack(">256I", *info)
            + struct.pack(">" + "i" * len(dims), *dims))


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("log", type=Path, help="Log of the 16 pt measurement")
    parser.add_argument("--check", action="store_true")
    args = parser.parse_args()
    measured = parse(args.log.read_text(encoding="ascii").splitlines())
    for name, (stem, checksum, count) in FACES.items():
        glyphs, parameters = measured[name]
        if len(glyphs) != count or 187 not in glyphs or len(parameters) != 7 or parameters[0] != 0:
            raise ValueError("Incomplete measurement for " + name)
        data = record(checksum, glyphs, parameters)
        path = ASSETS / (stem + ".bin")
        if args.check:
            if path.read_bytes() != data:
                raise ValueError("Measurement mismatch for " + name)
        else:
            path.write_bytes(data)


if __name__ == "__main__":
    main()
