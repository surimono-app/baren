#!/usr/bin/env python3
"""Build the audited horizontal upjisr-h display subset from the original VF, JFM character table and OFL font."""
import argparse
from collections import Counter
from hashlib import sha256
from pathlib import Path
import struct
from fontTools import subset
from fontTools.ttLib import TTFont

ROOT = Path(__file__).resolve().parents[1]
TABLES = ROOT / 'Sources/BarenCore/JapaneseTables'
ASSETS = ROOT / 'Sources/BarenCore/Resources'


def virtual_packets(data, expected_font=b'uprml-h'):
    if data[:2] != bytes([247, 202]):
        raise ValueError('Expected a VF preamble')
    pos = 3 + data[2] + 8
    fonts = {}
    while 243 <= data[pos] <= 246:
        n = data[pos] - 242
        ident = int.from_bytes(data[pos + 1:pos + 1 + n], 'big')
        pos += 1 + n + 12
        size = data[pos] + data[pos + 1]
        fonts[ident] = data[pos + 2:pos + 2 + size]
        pos += 2 + size
    if fonts.get(0) != expected_font:
        raise ValueError(f'Expected {expected_font.decode()} as the default physical Japanese font')
    while data[pos] != 248:
        op = data[pos]
        if op == 242:
            length, code, _ = struct.unpack_from('>III', data, pos + 1)
            pos += 13
        elif op <= 241:
            length, code = op, data[pos + 1]
            pos += 5
        else:
            raise ValueError('Unexpected VF opcode')
        yield code, data[pos:pos + length]
        pos += length


def direct_shift(packet, code):
    """Accept one physical glyph, with at most one leading right movement."""
    shift = 0
    if packet and 143 <= packet[0] <= 146:
        count = packet[0] - 142
        shift = int.from_bytes(packet[1:1 + count], 'big', signed=True)
        packet = packet[1 + count:]
    if not packet:
        return None
    if packet[0] <= 127:
        return shift if len(packet) == 1 and packet[0] == code else None
    count = packet[0] - 127
    if 1 <= count <= 4 and len(packet) == 1 + count and int.from_bytes(packet[1:], 'big') == code:
        return shift
    return None


def main():
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument('--vf', type=Path, required=True)
    ap.add_argument('--otf', type=Path, required=True)
    ap.add_argument('--face',choices=('mincho','gothic'),default='mincho')
    ap.add_argument('--output', type=Path)
    ap.add_argument('--coverage', type=Path)
    args = ap.parse_args()
    family = 'BarenJPMincho' if args.face=='mincho' else 'BarenJPGothic'
    physical_font = b'uprml-h' if args.face=='mincho' else b'upgbm-h'
    args.output = args.output or ASSETS / (family + '.woff2')
    compare_shared_coverage = args.face == 'gothic' and args.coverage is None
    args.coverage = args.coverage or TABLES / 'display.dat'
    jis = {x for (x,) in struct.iter_unpack('>H', (TABLES / 'jis.dat').read_bytes()) if x != 65535}
    font = TTFont(args.otf, recalcTimestamp=False)
    cmap = font.getBestCmap()
    covered = {}
    for code, packet in virtual_packets(args.vf.read_bytes(), physical_font):
        shift = direct_shift(packet, code)
        if code in jis and code in cmap and shift is not None:
            covered[code] = shift
    if len(covered) < 6800:
        raise ValueError('Unexpected reference glyph coverage')
    ranges = []
    for code, shift in sorted(covered.items()):
        if ranges and ranges[-1][1] + 1 == code and ranges[-1][2] == shift:
            ranges[-1][1] = code
        else:
            ranges.append([code, code, shift])
    table = b''.join(struct.pack('>HHi', *r) for r in ranges)
    if compare_shared_coverage:
        if args.coverage.read_bytes() != table:
            raise ValueError('Gothic VF coverage differs from the bundled shared table')
    else:
        args.coverage.write_bytes(table)
    options = subset.Options()
    options.layout_features = []
    options.name_IDs = ['*']
    sub = subset.Subsetter(options=options)
    sub.populate(unicodes=covered)
    sub.subset(font)
    # Keep copyright and license records. Rename every public family/style ID
    # because the source reserves its original family name for upstream fonts.
    for record in font['name'].names:
        if record.nameID in (1, 2, 3, 4, 6, 16, 17, 18, 20, 21, 22, 25):
            label = 'Regular' if record.nameID in (2, 17, 22) else family
            record.string = label.encode(record.getEncoding())
    cff = font['CFF '].cff
    cff.fontNames = [family]
    top = cff.topDictIndex[0]
    top.FamilyName = top.FullName = family
    for index, fd in enumerate(top.FDArray):
        fd.FontName = family + 'FD' + str(index)
    font.flavor = 'woff2'
    font.save(args.output)
    print(f'{len(covered)} mapped physical glyphs, {len(ranges)} ranges, shifts {dict(Counter(covered.values()))}')
    for path in (args.vf, args.otf, args.coverage, args.output):
        print(sha256(path.read_bytes()).hexdigest(), path.name)


if __name__ == '__main__':
    main()
