#!/usr/bin/env python3
"""Generate XeTeX input normalization tables from the Unicode 15.1.0 UCD."""
import argparse
from hashlib import sha256
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
INPUTS = {
    "UnicodeData.txt": "2fc713e6a31a87c4850a37fe2caffa4218180fadb5de86b43a143ddb4581fb86",
    "CompositionExclusions.txt": "59d2d9e3dfdf0a999cf9dae11d594f053631222679a2f5710315ea07f7fe82af",
}
EXCLUDED = 1 << 31


def contents(directory, name):
    data = (directory / name).read_bytes()
    if sha256(data).hexdigest() != INPUTS[name]:
        raise ValueError(f"Unexpected Unicode 15.1.0 data in {name}")
    return data.decode("utf-8").splitlines()


def tables(directory):
    manual = set()
    for line in contents(directory, "CompositionExclusions.txt"):
        entry = line.partition("#")[0].strip()
        if entry:
            manual.add(int(entry, 16))

    mappings = {}
    classes = {}
    for row in contents(directory, "UnicodeData.txt"):
        fields = row.split(";")
        scalar = int(fields[0], 16)
        order = int(fields[3])
        if order:
            if fields[1].endswith(("First>", "Last>")) or not 0 < order < 256:
                raise ValueError(f"Unsupported combining class at U+{scalar:04X}")
            classes[scalar] = order
        raw = fields[5]
        if raw and not raw.startswith("<"):
            components = tuple(int(c, 16) for c in raw.split())
            if len(components) not in (1, 2) or 0 in components:
                raise ValueError(f"Invalid canonical decomposition at U+{scalar:04X}")
            mappings[scalar] = components

    # The runtime recursively splits a line before ordering its combining marks.
    # Validate the bound used by that code, including multi-step mappings.
    def expansion(scalar):
        if scalar not in mappings:
            return 1
        return sum(expansion(c) for c in mappings[scalar])

    if max(map(expansion, mappings)) != 4:
        raise ValueError("Unexpected expansion bound")

    # A pair starting with a combining mark is unreachable in standard
    # normalization. Keep it in the table for the line-initial behavior of
    # the XeTeX reference. Always exclude singletons and manual exclusions.
    pairs = set()
    triples = []
    for scalar, parts in sorted(mappings.items()):
        excluded = len(parts) == 1 or scalar in manual
        if not excluded and scalar in classes and parts[0] not in classes:
            raise ValueError("Unexpected composition with a combining result")
        if not excluded:
            if parts in pairs:
                raise ValueError(f"Duplicate composition at U+{scalar:04X}")
            pairs.add(parts)
        last = parts[1] if len(parts) == 2 else 0
        triples.append((scalar, parts[0], last | (EXCLUDED if excluded else 0)))

    ranges = []
    for scalar, order in sorted(classes.items()):
        if ranges and ranges[-1][2] == order and ranges[-1][1] + 1 == scalar:
            ranges[-1][1] = scalar
        else:
            ranges.append([scalar, scalar, order])
    return triples, ranges


def array(name, rows):
    lines = [f"    static let {name}: [UInt32] = ["]
    for start in range(0, len(rows), 5):
        values = (str(x) for triple in rows[start:start + 5] for x in triple)
        lines.append("        " + ", ".join(values) + ",")
    return "\n".join(lines + ["    ]"])


def generate(directory):
    mappings, ranges = tables(directory)
    header = """// Unicode 15.1.0, © 2001–2024 Unicode, Inc. See Notices/Unicode/Unicode-License.txt.
// Generated from UnicodeData.txt and CompositionExclusions.txt by Tools/generate_xe_normalization.py.
// Decomposition triples are scalar, first component, optional second component.
// Bit 31 marks singletons and manual composition exclusions. Combining class
// triples are inclusive range start, end, and nonzero canonical class.
enum XeCanonicalTables {
"""
    return (header + array("decompositions", mappings) + "\n"
            + array("classes", ranges) + "\n}\n")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("unicode_data", type=Path, help="Directory with the two Unicode 15.1 input files")
    parser.add_argument("--output", type=Path, default=ROOT / "Sources/BarenCore/XeCanonicalTables.swift")
    parser.add_argument("--check", action="store_true")
    args = parser.parse_args()
    data = generate(args.unicode_data).encode("utf-8")
    if args.check:
        if data != args.output.read_bytes():
            parser.error(f"{args.output} differs from the generated table")
    else:
        args.output.write_bytes(data)


if __name__ == "__main__":
    main()
