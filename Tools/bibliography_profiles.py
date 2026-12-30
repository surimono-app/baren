"""Reconstruct the bibliography profile inputs.

Usage: python3 -B Tools/bibliography_profiles.py /path/to/allkeys.txt
       python3 -B Tools/bibliography_profiles.py --japanese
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


def japanese_samples():
    kana = [*range(0x3040, 0x3100), *range(0x31F0, 0x3200), *range(0xFF60, 0xFFA0),
            0x3005, 0x303B, 0x1B000, 0x1B001, 0x1B100, 0x1B118, 0x32D3, 0x327F, 0x3352]
    marks = [(), (0x3099,), (0x309A,), (0xFF9E,), (0xFF9F,), (0x309B,), (0x309C,),
             (0x3099, 0x309A), (0x338, 0x3099)]
    suffixes = [0x30FC, 0xFF70, 0x309D, 0x30FD, 0x309E, 0x30FE, 0x3005, 0x30FB,
                0x3031, 0x3032, 0x3063, 0x3083, 0x30E3, 0x3042, 0]
    for first, middle, last in itertools.product(kana, marks, suffixes):
        yield encode((first, *middle, last))
    for triple in itertools.product(kana, suffixes[:4], (0x30FC, 0x309D, 0x30FD, 0x3099)):
        yield encode(triple)
    for start, end in [(0x3000, 0x3100), (0x31F0, 0x3200), (0xFF00, 0xFFF0),
                       (0x4E00, 0xA000), (0xF900, 0xFB00), (0x2F800, 0x2FA20)]:
        for n in range(start, end):
            yield encode([n])
    samples = ("阿部 亜細亜 青木 山田 新井 石井 きゃっこう ぽーと ｶﾞｰﾙ かゞみ かがみ バッハ "
               "ばつは はゞ 山々 佐々木 髙島 高島 マーク モーター アパート ㇰー こうひい コーヒー "
               "ｺｰﾋｰ ギリシア フランス べーとーべん")
    for name in samples.split():
        yield encode(map(ord, name))


def main():
    if len(sys.argv) != 2:
        raise SystemExit(__doc__)
    if sys.argv[1] == "--japanese":
        profiles = ("ja",)
        rows = list(dict.fromkeys(japanese_samples()))
        expected = 65_017
    else:
        profiles = ("en", "es", "sv")
        rows = list(dict.fromkeys(samples(read_table(Path(sys.argv[1])))))
        # Include the single code point again as the baseline of the repeat series.
        rows.extend(" ".join(["f73"] * count) for count in (1, 2, 3, 10, 256))
        expected = 34_175
    if len(rows) != expected:
        raise SystemExit("Incomplete input")
    digest = hashlib.sha256()
    for lang, option in itertools.product(profiles, ("-", "+")):
        for row in rows:
            data = f"{lang} {option} {row}\n".encode("ascii")
            digest.update(data)
            sys.stdout.buffer.write(data)
    print("Input SHA-256", digest.hexdigest(), file=sys.stderr)


if __name__ == "__main__":
    main()
