#!/usr/bin/env python3
"""Rebuild the embedded ptex-fonts 2022-09-10 JFMs and horizontal VF shifts.

Every retained horizontal VF is a direct JIS-coded glyph from rml/gbm with
one optional horizontal movement. Embedded outline coverage is checked again
at paint time using Baren's existing Unicode font subset.
"""
import argparse
from pathlib import Path
import shutil
import struct

from build_japanese_display import direct_shift

TABLES = Path(__file__).resolve().parents[1] / "Sources/BarenCore/JapaneseTables"
EXPECTED_CODES = {row << 8 | cell for row in range(33, 127) for cell in range(33, 127)}


def direct_packets(path, physical):
    data = path.read_bytes()
    if data[:2] != bytes([247, 202]):
        raise ValueError(f"Invalid VF preamble in {path}")
    pos = 3 + data[2] + 8
    if data[pos:pos+2] != bytes([243, 1]):
        raise ValueError(f"Unexpected VF default font identifier in {path}")
    scale = int.from_bytes(data[pos+6:pos+10], "big")
    length = sum(data[pos+14:pos+16])
    if data[pos+16:pos+16+length] != physical.encode() or scale != 1_008_957:
        raise ValueError(f"Unexpected physical font/scale in {path}")
    pos += 16 + length
    shifts = {}
    while data[pos] != 248:
        if data[pos] != 242:
            raise ValueError(f"Unexpected packet or additional font in {path}")
        length, code, _width = struct.unpack_from(">III", data, pos + 1)
        pos += 13
        shift = direct_shift(data[pos:pos+length], code)
        if shift is None or code in shifts:
            raise ValueError(f"Unsupported/duplicate VF packet {code} in {path}")
        shifts[code] = shift
        pos += length
    if set(shifts) != EXPECTED_CODES:
        raise ValueError(f"Unexpected JIS coverage in {path}")
    return shifts


def generate(dist, tables):
    standard = [prefix + str(i) for prefix in ("min", "goth", "tmin", "tgoth") for i in range(5, 11)]
    packed = bytearray()
    for group, names in [("standard", standard), ("jis", ["jis", "jisg", "jis-v", "jisg-v"])]:
        baseline = None
        for name in names:
            tfm = dist / "fonts/tfm/ptex-fonts" / group / (name + ".tfm")
            if group == "standard" and not name.endswith("10"):
                # ptex-fonts standard JFMs differ across the optical names
                # only in the 12.20 design size field at bytes 32–35.
                design = int(name[-1])
                exemplar = bytearray(tfm.with_name(name[:-1] + "10.tfm").read_bytes())
                exemplar[32:36] = (design << 20).to_bytes(4, "big")
                if exemplar != tfm.read_bytes():
                    raise ValueError(f"Optical design has distinct JFM metrics: {name}")
            else:
                shutil.copyfile(tfm, tables / tfm.name)
            if name.startswith("t") or name.endswith("-v"):
                continue
            vf = dist / "fonts/vf/ptex-fonts" / group / (name + ".vf")
            current = direct_packets(vf, "gbm" if name.startswith("goth") or name == "jisg" else "rml")
            if baseline is not None and current != baseline:
                raise ValueError(f"VF programs differ within {group}")
            baseline = current
        for code, shift in sorted(baseline.items()):
            if shift:
                packed += struct.pack(">BHi", int(group == "jis"), code, shift)
    (tables / "ptex-shifts.dat").write_bytes(packed)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("texmf_dist", type=Path)
    parser.add_argument("--output", type=Path, default=TABLES)
    args = parser.parse_args()
    generate(args.texmf_dist, args.output)
