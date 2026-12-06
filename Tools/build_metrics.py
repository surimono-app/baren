"""Regenerate the printable ASCII TFM companions for both embedded CMU faces."""
from pathlib import Path
import struct

from fontTools.ttLib import TTFont

ASSETS = Path(__file__).resolve().parents[1] / "Sources/BarenCore/Resources"


def make_metric(font_path, destination):
    with TTFont(font_path) as font:
        cmap = font.getBestCmap()
        units = font["head"].unitsPerEm
        widths = [0]
        indices = []
        for slot in range(32, 127):
            advance = font["hmtx"][cmap[slot]][0]
            scaled = round(advance * (1 << 20) / units)
            if scaled not in widths:
                widths.append(scaled)
            indices.append(widths.index(scaled))

    # Keep the existing roman fixture's reproducible height and depth table.
    height = [0, round(.7 * (1 << 20))]
    depth = [0, round(.2 * (1 << 20))]
    params = [0, widths[indices[0]], (1 << 20) // 6, (1 << 20) // 9,
              round(.43 * (1 << 20)), 1 << 20, 0]
    words = widths + height + depth + [0] + params
    size = 6 + 2 + len(indices) + len(words)
    data = bytearray(struct.pack(">12H", size, 2, 32, 126, len(widths), 2, 2, 1, 0, 0, 0, 7))
    data.extend(struct.pack(">II", 0, 10 << 20))
    for index in indices:
        data.extend(bytes([index, 0x11, 0, 0]))
    for word in words:
        data.extend(struct.pack(">i", word))
    assert len(data) == size * 4
    destination.write_bytes(data)


if __name__ == "__main__":
    make_metric(ASSETS / "cmunrm.otf", ASSETS / "barenroman.tfm")
    make_metric(ASSETS / "cmunsl.ttf", ASSETS / "barenslanted.tfm")
    make_metric(ASSETS / "cmunbx.ttf", ASSETS / "barenbold.tfm")
