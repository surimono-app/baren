"""Fail-closed binary binding preflight for the offline PSNFSS builder.

vftovp can diagnose and repair malformed data while still emitting a VPL.
Check the original pair before starting that decoder or opening outlines.
This checks local identities and widths, not what any outline actually paints.
"""
from dataclasses import dataclass
import re
from struct import unpack_from


_ONE = 1 << 20


class VFBindingError(ValueError):
    """The source pair or the decoded mapped fonts do not agree."""


@dataclass(frozen=True)
class MappedFont:
    local_id: int
    name: str
    checksum: int
    scale: int
    design: int


@dataclass(frozen=True)
class VFBinding:
    fonts: tuple[MappedFont, ...]
    slots: tuple[int, ...]


class _Bytes:
    def __init__(self, data):
        self.data = memoryview(data)
        self.cursor = 0

    def __bool__(self):
        return self.cursor < len(self.data)

    def take(self, count):
        start = self.cursor
        end = start + count
        if end > len(self.data):
            raise VFBindingError("Truncated VF")
        self.cursor = end
        return self.data[start:end]

    def integer(self, count, signed=False):
        return int.from_bytes(self.take(count), "big", signed=signed)


def _tfm_widths(data):
    if len(data) < 32:
        raise VFBindingError("Truncated TFM")
    length, header, first, last, widths, heights, depths, italics, lig, kern, ext, params = (
        unpack_from(">12H", data)
    )
    slots = last - first + 1
    if (length * 4 != len(data) or header < 2 or not 0 <= first <= last <= 255
            or not widths or length != 6 + header + slots + widths + heights
            + depths + italics + lig + kern + ext + params):
        raise VFBindingError("Invalid TFM directories")
    checksum, design = unpack_from(">2I", data, 24)
    if not _ONE <= design < 1 << 31:
        raise VFBindingError("Invalid TFM design size")
    directory = 4 * (6 + header)
    table = directory + 4 * slots
    if unpack_from(">i", data, table)[0] != 0:
        raise VFBindingError("Invalid TFM zero width index")
    result = {}
    for slot in range(first, last + 1):
        index = data[directory + 4 * (slot - first)]
        if index >= widths:
            raise VFBindingError(f"Invalid TFM width index for slot {slot}")
        if index:
            result[slot] = unpack_from(">i", data, table + 4 * index)[0]
    return checksum, design, result


def _check_packet(data, local_ids):
    """Check framing, raw font references and stack shape, without painting."""
    raw = _Bytes(data)
    depth = 0
    while raw:
        op = raw.integer(1)
        if op <= 127 or op in (138, 147, 152, 161, 166):
            continue
        if op == 141:
            depth += 1
        elif op == 142:
            if depth == 0:
                raise VFBindingError("Unbalanced VF position stack")
            depth -= 1
        elif 171 <= op <= 238:
            local_id = op - 171 if op <= 234 else raw.integer(op - 234, signed=op == 238)
            if local_id not in local_ids:
                raise VFBindingError(f"Undefined raw VF font ID {local_id}")
        elif op in (132, 137):
            raw.take(8)
        elif 239 <= op <= 242:
            raw.take(raw.integer(op - 238))
        else:
            # set/put and signed motion operands may be 1-4 bytes.  Position
            # registers with no operand and push/pop were handled above.
            for start in (128, 133, 143, 148, 153, 157, 162, 167):
                if start <= op <= start + 3:
                    raw.take(op - start + 1)
                    break
            else:
                raise VFBindingError(f"Unsupported raw VF opcode {op}")
    if depth != 0:
        raise VFBindingError("Unbalanced VF position stack")


def read_vf_binding(tfm, vf):
    """Return mapped physical roles in original definition order."""
    return _read_vf(tfm, vf, None)


def read_vf_packets(tfm, vf):
    """Retain original (virtual width, packet bytes) only after full binding."""
    packets = {}
    binding = _read_vf(tfm, vf, packets)
    return binding, packets


def _read_vf(tfm, vf, packets):
    checksum, design, expected = _tfm_widths(tfm)
    raw = _Bytes(vf)
    if raw.integer(2) != 247 * 256 + 202:
        raise VFBindingError("Invalid VF preamble")
    raw.take(raw.integer(1))
    if (raw.integer(4), raw.integer(4)) != (checksum, design):
        raise VFBindingError("Virtual TFM/VF checksum or design size differs")

    fonts, local_ids, seen = [], set(), set()
    while raw:
        op = raw.integer(1)
        if op == 248:
            if any(byte != 248 for byte in raw.take(len(raw.data) - raw.cursor)):
                raise VFBindingError("Unexpected bytes after VF postamble")
            if not fonts:
                raise VFBindingError("No mapped physical fonts in VF")
            if seen != expected.keys():
                raise VFBindingError("Virtual TFM/VF slot sets differ")
            return VFBinding(tuple(fonts), tuple(sorted(seen)))
        if 243 <= op <= 246:
            if seen:
                raise VFBindingError("VF font declaration after a character packet")
            local_id = raw.integer(op - 242, signed=op == 246)
            if local_id in local_ids:
                raise VFBindingError(f"Duplicate raw VF font ID {local_id}")
            physical_checksum, scale, physical_design = (raw.integer(4) for _ in range(3))
            area, length = raw.integer(1), raw.integer(1)
            if area:
                raise VFBindingError("Mapped VF font areas are not supported by this builder")
            name = bytes(raw.take(length))
            if (not re.fullmatch(rb"[A-Za-z0-9][A-Za-z0-9_.-]*", name)
                    or not 0 < scale < 1 << 24 or not _ONE <= physical_design < 1 << 31):
                raise VFBindingError("Invalid mapped VF font identity or size")
            local_ids.add(local_id)
            fonts.append(MappedFont(local_id, name.decode("ascii"), physical_checksum, scale, physical_design))
            continue
        if op > 242 or not fonts:
            raise VFBindingError(f"Unexpected VF command {op} before a complete preamble")
        long = op == 242
        length = raw.integer(4) if long else op
        slot = raw.integer(4) if long else raw.integer(1)
        width = raw.integer(4, signed=True) if long else raw.integer(3)
        if slot not in expected or slot in seen:
            raise VFBindingError(f"Unexpected or duplicate virtual slot {slot}")
        if width != expected[slot]:
            raise VFBindingError(f"Virtual TFM/VF width differs for slot {slot}")
        payload = raw.take(length)
        _check_packet(payload, local_ids)
        if packets is not None:
            packets[slot] = (width, bytes(payload))
        seen.add(slot)
    raise VFBindingError("Missing VF postamble")


def _vpl_fix(parts):
    if len(parts) != 2 or parts[0] != "R":
        raise VFBindingError("Invalid VPL mapped font size")
    found = re.fullmatch(r"([0-9]{1,4})\.([0-9]{1,12})", parts[1])
    if not found:
        raise VFBindingError("Invalid VPL mapped font size")
    whole, fraction = found.groups()
    denominator = 10 ** len(fraction)
    # vftovp prints the shortest decimal that recovers the original fix_word.
    return int(whole) * _ONE + (int(fraction) * _ONE + denominator // 2) // denominator


def bind_physical_tfms(binding, metrics_by_name):
    """Check the builder's exact chosen physical TFM for each raw local ID.

    A zero VF checksum is unspecified, not the selected TFM's identity.
    vftovp fills it with the selected TFM checksum when one is present.
    Nonzero disagreement and design repair are never admitted here.
    """
    result = []
    for face in binding.fonts:
        raw = metrics_by_name.get(face.name)
        if raw is None:
            raise VFBindingError(f"Missing physical TFM {face.name}")
        checksum, design, _ = _tfm_widths(raw)
        if design != face.design or (face.checksum and checksum != face.checksum):
            raise VFBindingError(f"Mapped VF/TFM identity differs for {face.name}")
        result.append(checksum)
    return tuple(result)


def checked_vpl_fonts(nodes, binding, physical_checksums):
    """Return verified VPL ordinal, name and scale, without changing scale conversion."""
    # vftovp can discard invalid ink and still exit successfully. Check its
    # exact documented repair marker, not every comment or stderr diagnostic.
    repair = ("COMMENT", "THE", "TFM", "AND/OR", "VF", "FILE", "WAS", "BAD,",
              "SO", "THE", "DATA", "HAS", "BEEN", "CHANGED!")
    if any(tuple(entry) == repair for entry in nodes):
        raise VFBindingError("The VF converter reported repaired output")
    maps = [entry for entry in nodes if entry and entry[0] == "MAPFONT"]
    if len(maps) != len(binding.fonts) or len(maps) != len(physical_checksums):
        raise VFBindingError("Raw VF and VPL mapped font counts differ")
    result = []
    # vftovp emits MAPFONT ordinals in original definition order, not raw IDs.
    # The first entry is the implicit initial font in each packet.
    for index, (entry, face, checksum) in enumerate(zip(maps, binding.fonts, physical_checksums)):
        if entry[:3] != ["MAPFONT", "D", str(index)]:
            raise VFBindingError(f"Unexpected VPL mapped font ordinal {index}")
        fields = {}
        for field in entry[3:]:
            if not isinstance(field, list) or not field or field[0] in fields:
                raise VFBindingError(f"Invalid or duplicate VPL mapped font field {index}")
            fields[field[0]] = field[1:]
        expected_fields = {"FONTNAME", "FONTAT", "FONTDSIZE"}
        if checksum:
            expected_fields.add("FONTCHECKSUM")
        if fields.keys() != expected_fields:
            raise VFBindingError(f"Wrong VPL fields for mapped font {index}")
        if (fields["FONTNAME"] != [face.name]
                or _vpl_fix(fields["FONTAT"]) != face.scale
                or _vpl_fix(fields["FONTDSIZE"]) != face.design
                or (checksum and fields["FONTCHECKSUM"] != ["O", format(checksum, "o")])):
            raise VFBindingError(f"Raw VF and VPL identities differ for mapped font {index}")
        result.append((index, face.name, float(fields["FONTAT"][1])))
    return result
