"""Read the single-glyph VF packets used by the pinned NewTX faces."""
from io import BytesIO


def take(stream, size):
    data = stream.read(size)
    if len(data) != size:
        raise ValueError("Truncated virtual font")
    return data


def number(stream, width=1, *, signed=False):
    return int.from_bytes(take(stream, width), "big", signed=signed)


def glyph_packet(data, fonts):
    # Each character starts in the first declared font with w = x = 0.
    # Account for movements after SET as well, without shifting its origin.
    stream = BytesIO(data)
    current = next(iter(fonts))
    result = None
    h = w = x = 0
    while stream.tell() < len(data):
        op = number(stream)
        if op <= 131:
            slot = op if op < 128 else number(stream, op - 127)
            if result is not None or slot > 255:
                raise ValueError("Expected a single eight-bit VF character")
            result = (fonts[current], slot, h)
        elif 143 <= op <= 146:
            h += number(stream, op - 142, signed=True)
        elif 147 <= op <= 151:
            if op != 147:
                w = number(stream, op - 147, signed=True)
            h += w
        elif 152 <= op <= 156:
            if op != 152:
                x = number(stream, op - 152, signed=True)
            h += x
        elif 171 <= op <= 238:
            current = op - 171 if op < 235 else number(stream, op - 234)
            if current not in fonts:
                raise ValueError("Undefined VF font")
        else:
            raise ValueError(f"Unsupported VF opcode {op}")
    if result is None:
        raise ValueError("Missing VF character")
    return result


def virtual_slots(data, metrics):
    """Return (physical TeX name, slot, horizontal offset in 12.20 units)."""
    stream = BytesIO(data)
    if take(stream, 2) != b"\xf7\xca":
        raise ValueError("Invalid virtual font signature")
    take(stream, number(stream))
    checksum, design = number(stream, 4), number(stream, 4)
    if checksum not in (0, metrics.checksum) or design != round(metrics.designsize * 2**20):
        raise ValueError("VF and TFM headers disagree")
    fonts, result = {}, {}
    while True:
        op = number(stream)
        if op == 248:
            if any(b != 248 for b in stream.read()):
                raise ValueError("Trailing VF data")
            break
        if 243 <= op <= 246:
            index = number(stream, op - 242)
            take(stream, 4)  # checksum of the physical TFM
            scale, design = number(stream, 4), number(stream, 4)
            area, length = number(stream), number(stream)
            if result or index in fonts or area or not length or scale != 2**20 or not design:
                raise ValueError("Unsupported VF font definition")
            fonts[index] = take(stream, length).decode("ascii")
            continue
        if op > 242 or not fonts:
            raise ValueError("Unsupported VF command")
        long_packet = op == 242
        length = number(stream, 4) if long_packet else op
        slot = number(stream, 4 if long_packet else 1)
        width = number(stream, 4 if long_packet else 3, signed=long_packet)
        if slot in result or slot not in metrics.chars or not 0 < length <= 65535:
            raise ValueError("Invalid VF packet")
        if width != round(metrics.chars[slot]["width"] * 2**20):
            raise ValueError(f"VF and TFM widths disagree at {slot}")
        result[slot] = glyph_packet(take(stream, length), fonts)
    if result.keys() != metrics.chars.keys():
        raise ValueError("Incomplete VF character set")
    return result
