#!/usr/bin/env python3
"""Generate Baren's derived NewTX metrics without installing TeX or any font."""
import argparse
import hashlib
import json
import struct
from pathlib import Path


ROOT = Path(__file__).resolve().parents[1]
SOURCES = ROOT / "Notices/NewTX-metrics.json"
OUTPUT = ROOT / "Sources/BarenCore/Resources/BarenNewTXMetrics.bin"
MAGIC = b"BarenNewTXMetrics/1 Notices/NewTX.md\n"


def metric_record(raw):
    # Keep the table directory (except lf and lh), checksum, design size,
    # and numeric tables. The original coding scheme and family strings
    # are not used to find a font or choose a Unicode representation.
    if len(raw) < 32:
        raise ValueError("Truncated metric")
    lf, lh, bc, ec, *tables = struct.unpack_from(">12H", raw)
    if (len(raw) != 4 * lf or lh < 2 or bc > ec or ec > 255
            or 6 + lh + ec - bc + 1 + sum(tables) != lf):
        raise ValueError("Invalid metric directory")
    return raw[4:32] + raw[24 + 4 * lh:]


def generate(tree):
    manifest = json.loads(SOURCES.read_text(encoding="utf-8"))
    result = bytearray(MAGIC)
    covered = set()
    for path, digest in sorted(manifest.items()):
        name = Path(path).stem.encode("ascii")
        if name in covered or not 1 <= len(name) <= 63:
            raise ValueError("Duplicate or invalid metric name")
        raw = (tree / path).read_bytes()
        if hashlib.sha256(raw).hexdigest() != digest:
            raise ValueError("Unexpected version of " + path)
        record = metric_record(raw)
        result.extend(struct.pack(">BH", len(name), len(record)))
        result.extend(name)
        result.extend(record)
        covered.add(name)
    return bytes(result)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("texmf", type=Path, help="TeX Live tree with pinned newtx and tex-gyre packages")
    parser.add_argument("--output", type=Path, default=OUTPUT)
    parser.add_argument("--check", action="store_true")
    args = parser.parse_args()
    data = generate(args.texmf)
    if args.check:
        if not args.output.is_file() or args.output.read_bytes() != data:
            raise SystemExit("Missing or stale NewTX metrics")
    else:
        args.output.write_bytes(data)
    print(hashlib.sha256(data).hexdigest(), len(data), args.output.name)


if __name__ == "__main__":
    main()
