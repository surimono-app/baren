"""Offline physical slot recipes for the original PSNFSS zptmcm7t operator face.

All distances are signed integers in units of 2^-20 virtual em, NOT sp or
rounded VPL decimals. Each physical face in this exact profile is at 1:1.
These are encoding addresses, not a font admission or permission to ship ink.
Never apply the Times 8r vector to native Symbol or CM slots.
"""
from collections.abc import Mapping
from dataclasses import dataclass
from enum import Enum
from hashlib import sha256
import re

from psnfss_vf import VFBindingError, _Bytes, _tfm_widths, bind_physical_tfms, read_vf_packets
from psnfss_vpl import VirtualGlyph


class Role(Enum):
    SYMBOL_NATIVE = "psyr"
    TIMES_8R = "ptmr8r"
    CM_NATIVE = "cmr10"


@dataclass(frozen=True)
class Piece:
    role: Role
    slot: int
    x: int
    advance: int


@dataclass(frozen=True)
class Recipe:
    virtual_advance: int
    end_x: int  # diagnostic only: not the advance of the virtual character
    pieces: tuple[Piece, ...]


@dataclass(frozen=True)
class Missing:
    virtual_advance: int
    warning: str  # original rule placeholder is NOT a usable glyph


# The three VF font definitions have unspecified checksums. Bind the exact
# supplied metrics, including bytes not covered by the TFM checksum field.
_PINS = {
    "zptmcm7t.tfm": "366b0b709ad0ebed1389ea6e73f99bd377f02ba03cddc53ade9730771b499b13",
    "zptmcm7t.vf": "4319d91345df11738d3cb665168c8136d1c1850477ade75d3897b2989e6dba0a",
    "psnfss.map": "617939461ae296eece51adaceeb7ca1ac21167838e14a0530159e03d496555b6",
    "psyr.tfm": "025ed1e3d1565efb3346f414666c675f49c74d68a6c1dd22e54b754c3ac7371a",
    "ptmr8r.tfm": "280bb0113e2586156cd9414aab226588bb0a4d0fdf71fe6c6475af70d9b61eef",
    "cmr10.tfm": "87f2d8981927644cbecaf3d639e96e348ea4e7be49d8804468bd8ba9ff3f5244",
}


def _fold(virtual_advance, payload, faces):
    """Only horizontal ink programs present in the pinned face."""
    raw = _Bytes(payload)
    current = next(iter(faces))  # first definition, not smallest local ID
    x = w = 0
    pieces = []
    while raw:
        op = raw.integer(1)
        if op <= 128:
            slot = op if op < 128 else raw.integer(1)
            role, widths = faces[current]
            if slot not in widths:
                raise VFBindingError(f"Missing physical slot {role.value}/{slot}")
            pieces.append(Piece(role, slot, x, widths[slot]))
            x += widths[slot]
        elif 171 <= op <= 234 and op - 171 in faces:
            current = op - 171
        elif op in (147, 149, 150):  # w0 repeats, w2 and w3 replace and move
            if op != 147:
                w = raw.integer(op - 147, signed=True)
            x += w
        else:
            raise VFBindingError(f"Unsupported operator ink opcode {op}")
    if not pieces:
        raise VFBindingError("Empty operator ink packet")
    return Recipe(virtual_advance, x, tuple(pieces))


def operator_recipes(tfm, vf, *, psnfss_map, psyr, ptmr8r, cmr10):
    """Return an explicit Recipe or Missing for every original operator slot.

    Only the input map with untransformed Symbol and 8r Times is accepted.
    No encoding vector, outline, external resolver or fallback is read here.
    In particular the 8r.enc inside the PSNFSS archive has a different file
    digest from the Times builder pin. Do not silently use that vector.
    """
    metrics = {"psyr": psyr, "ptmr8r": ptmr8r, "cmr10": cmr10}
    inputs = {"zptmcm7t.tfm": tfm, "zptmcm7t.vf": vf, "psnfss.map": psnfss_map}
    inputs.update({name + ".tfm": data for name, data in metrics.items()})
    for name, digest in _PINS.items():
        data = inputs[name]
        if type(data) is not bytes or sha256(data).hexdigest() != digest:
            raise VFBindingError(f"Wrong operator input: {name}")

    binding, packets = read_vf_packets(tfm, vf)
    bind_physical_tfms(binding, metrics)
    faces = {}
    for font in binding.fonts:
        if font.scale != 1 << 20:
            raise VFBindingError("Expected unit-scale operator components")
        faces[font.local_id] = (Role(font.name), _tfm_widths(metrics[font.name])[2])

    results = {}
    for slot in binding.slots:
        advance, payload = packets[slot]
        # These two SHA-pinned packets draw only substitute rules and issue
        # an xxx1 warning. Do not turn either into a successful ink recipe.
        if slot in (17, 32):
            _, marker, name = payload.partition(b"Warning: missing glyph ")
            if not marker or not name:
                raise VFBindingError(f"Missing upstream warning for slot {slot}")
            results[slot] = Missing(advance, (marker + name).decode("ascii"))
        else:
            results[slot] = _fold(advance, payload, faces)
    return results


@dataclass(frozen=True)
class OperatorOutlineSource:
    """A caller-bound 1000-units/em glyph set, not a font loader.

    The caller must verify that these glyphs and native slot names are from
    the stated local source (or an independently equivalent proved adapter).
    Consistency checks here cannot authenticate caller-provided glyph objects.
    """

    name: str
    source_sha256: str
    matrix: tuple[float, ...]
    encoding: Mapping[int, str]
    glyphs: Mapping[str, object]


# Exact original outline sources observed in one genuine local pdfTeX
# profile. This composition code neither opens nor packages these sources.
_OUTLINES = {
    Role.SYMBOL_NATIVE: ("StandardSymL", "2038021a7b6330936fea8562232b48796968fc913c1fd952d29e23bb1fdc891e"),
    Role.TIMES_8R: ("NimbusRomNo9L-Regu", "2ef9d47303d25f3c9553a43255dae8c39160e130ad5ed34444e39dee03d796a1"),
    Role.CM_NATIVE: ("CMR10", "fdcede8794018df5f2b58f0905fb20a2b418ed8f67b73ee12445855dfbe5b1be"),
}
_MATRIX = (0.001, 0, 0, 0.001, 0, 0)
_SYMBOL_NAMES = {71: "Gamma", 68: "Delta", 81: "Theta", 76: "Lambda", 88: "Xi",
                 80: "Pi", 83: "Sigma", 161: "Upsilon1", 70: "Phi", 89: "Psi", 87: "Omega"}
_CM_NAMES = {40: "parenleft", 41: "parenright", 43: "plus", 61: "equal", 91: "bracketleft", 93: "bracketright"}
# SHA-256 of all 256 TeXBase1Encoding names in order, joined by LF with no
# trailing LF. The archive and installed vector have different file digests
# but identical names. This is a vector identity, not an outline identity.
_8R_VECTOR = "8839635ef68cdd2810bb3affa82158392ad257c9738365f53e2c0e6f0b8395e5"


def _check_outline_sources(sources):
    if set(sources) != set(Role):
        raise VFBindingError("Expected exactly three explicit operator outline roles")
    for role, source in sources.items():
        if (source.name, source.source_sha256) != _OUTLINES[role] or source.matrix != _MATRIX:
            raise VFBindingError(f"Wrong operator outline source or matrix: {role.value}")
        if role == Role.TIMES_8R:
            if source.encoding.keys() != set(range(256)):
                raise VFBindingError("Invalid operator 8r encoding slots")
            ordered = [source.encoding[i] for i in range(256)]
            if (any(type(name) is not str or re.fullmatch(r"[A-Za-z0-9_.-]+", name) is None
                    for name in ordered)
                    or sha256("\n".join(ordered).encode("ascii")).hexdigest() != _8R_VECTOR):
                raise VFBindingError("Wrong operator 8r encoding")
        else:
            expected = _SYMBOL_NAMES if role == Role.SYMBOL_NATIVE else _CM_NAMES
            if any(source.encoding.get(n) != name for n, name in expected.items()):
                raise VFBindingError(f"Wrong operator native encoding: {role.value}")


def compose_operator(recipe, sources):
    """Place exact physical glyphs in the same container as the text builder.

    Consume a checked source recipe. Fail closed instead of guessing a
    glyph from Unicode, selecting a host font, or drawing a missing rule.
    This is offline composition only, with no compiler or font admission.
    """
    if isinstance(recipe, Missing):
        raise VFBindingError("Cannot compose a missing operator glyph")
    if (not isinstance(recipe, Recipe) or not 0 < len(recipe.pieces) <= 2
            or type(recipe.virtual_advance) is not int or not 0 <= recipe.virtual_advance < 1 << 31):
        raise VFBindingError("Invalid operator outline recipe")
    _check_outline_sources(sources)
    glyph = VirtualGlyph(recipe.virtual_advance / (1 << 20))
    for piece in recipe.pieces:
        if (piece.role not in sources or type(piece.slot) is not int or not 0 <= piece.slot <= 255
                or type(piece.x) is not int or not -(1 << 31) <= piece.x < 1 << 31):
            raise VFBindingError("Invalid operator outline placement")
        if ((piece.role == Role.SYMBOL_NATIVE and piece.slot not in _SYMBOL_NAMES)
                or (piece.role == Role.CM_NATIVE and piece.slot not in _CM_NAMES)):
            raise VFBindingError("Unexpected operator native slot")
        source = sources[piece.role]
        name = source.encoding.get(piece.slot)
        shape = source.glyphs.get(name) if name and name != ".notdef" else None
        if shape is None or not callable(getattr(shape, "draw", None)):
            raise VFBindingError(f"Missing operator outline: {piece.role.value}/{piece.slot}")
        x = 1000 * piece.x / (1 << 20)
        glyph.parts.append((shape, (1, 0, 0, 1, x, 0)))
    return glyph
