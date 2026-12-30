"""Reconstruct the bibliography profile inputs from a local allkeys.txt.

Usage: python3 -B Tools/bibliography_profiles.py /path/to/allkeys.txt
Write requests to stdout. Pipe the output into the verifier's --keys mode.
"""

import hashlib
import itertools
import sys
from pathlib import Path

from generate_bibliography_collation import read_table


def encode(scalars):
    return " ".join(f"{n:x}" for n in scalars)


def samples(table):
    for sequence in table:
        yield encode(sequence)
    yield from [
        "438 10efd 306", "dd9 dcf 338 dca", "dd9 dcf 94d dca", "dd9 dcf dca",
        "fb2 f71 f80", "f71 f71 f72 f72", "f71 f71 f72 f72 f73",
    ]
    first = "NAaDdEeLNnOoUuWw"
    between = ("", "\0", "\u0301", "\u0308", "\u0303", "\u0327", "\u0323", "\u0323\u0338", "\u0335")
    last = "\u0335\u0308\u030b\u0328\u030a\u0303\u0338\u0302"
    for parts in itertools.product(first, between, last):
        yield encode(map(ord, "".join(parts)))
    names = "Ørsted Ulm Übel Þór ǿ ʒ Łódź Ľuboš 𐐷 かがく カガク Ämter A\u030angström ÅA æon ﬀ Œuvre Carl Chloë cH ÄäÅåÖö"
    for name in names.split():
        yield encode(map(ord, name))


def main():
    if len(sys.argv) != 2:
        raise SystemExit(__doc__)
    rows = list(dict.fromkeys(samples(read_table(Path(sys.argv[1])))))
    # Include the single code point again as the baseline of the repeat series.
    rows.extend(" ".join(["f73"] * count) for count in (1, 2, 3, 10, 256))
    if len(rows) != 34_175:
        raise SystemExit("Incomplete input")
    digest = hashlib.sha256()
    for lang, option in itertools.product(("en", "es", "sv"), ("-", "+")):
        for row in rows:
            data = f"{lang} {option} {row}\n".encode("ascii")
            digest.update(data)
            sys.stdout.buffer.write(data)
    print("Input SHA-256", digest.hexdigest(), file=sys.stderr)


if __name__ == "__main__":
    main()
