"""Compose zptmcm7t from one explicit, local, digest-pinned Type 1 profile.

For verification/build tooling only. No search paths, font substitution,
compiler registration, or serialization of the evaluated outlines. This
checks the explicit PSNFSS map, VF and physical roles together; unlike the
local Symbol reference verifier it does not check the effective pdftex.map
selected by a particular running TeX installation.
"""
from dataclasses import dataclass
from hashlib import sha256
from math import isfinite
import re

from psnfss_f0 import (
    Missing, OperatorOutlineSource, Recipe, Role, _8R_VECTOR, _MATRIX, _OUTLINES,
    compose_operator, operator_recipes,
)
from psnfss_vf import VFBindingError
from psnfss_vpl import VirtualGlyph


# These pins describe the observed TeX Live reference, not all valid Type 1
# sources or the environment that produced a historical published PDF.
_FACES = {
    Role.SYMBOL_NATIVE: (33709, "001.005"),
    Role.TIMES_8R: (46026, "1.05"),
    Role.CM_NATIVE: (35752, "003.002"),
}
_8R_FILE = (4850, "66dad15c944f0d457a095fd6e9dba30059a4882b1ffb1f4bf62850ce52c8f136")


@dataclass(frozen=True)
class LocalOperatorProfile:
    glyphs: dict[int, VirtualGlyph]
    missing: dict[int, Missing]


def _pin(data, size, digest, label):
    if type(data) is not bytes or len(data) != size or sha256(data).hexdigest() != digest:
        raise VFBindingError(f"Wrong explicit local operator input: {label}")


def _pfb_body(data):
    """Unwrap the single header/program/trailer sequence in these PFBs."""
    cursor = 0
    pieces = []
    for tag in (1, 2, 1):
        if data[cursor:cursor + 2] != bytes((128, tag)) or len(data) - cursor < 6:
            raise VFBindingError("Invalid local Type 1 framing")
        length = int.from_bytes(data[cursor + 2:cursor + 6], "little")
        cursor += 6
        if not 0 < length <= len(data) - cursor:
            raise VFBindingError("Invalid local Type 1 segment length")
        pieces.append(data[cursor:cursor + length])
        cursor += length
    if data[cursor:] != b"\x80\x03":
        raise VFBindingError("Invalid local Type 1 end marker")
    return b"".join(pieces)


def _times_vector(data):
    data = re.sub(rb"%[^\r\n]*", b"", data)
    match = re.fullmatch(
        rb"\s*/TeXBase1Encoding\s*\[((?:\s*/[A-Za-z0-9_.-]+){256})\s*\]\s*def\s*",
        data,
    )
    names = [] if match is None else re.findall(rb"/([A-Za-z0-9_.-]+)", match[1])
    if len(names) != 256 or sha256(b"\n".join(names)).hexdigest() != _8R_VECTOR:
        raise VFBindingError("Wrong explicit local Times encoding vector")
    return dict(enumerate(name.decode("ascii") for name in names))


def _evaluate_type1(data):
    from fontTools.t1Lib import T1Font

    class CapturedT1(T1Font):
        def __init__(self, body):
            # T1Font's path constructor sets the same two fields. Reuse its
            # lazy parser without reopening a path after verifying the bytes.
            self.data = body
            self.encoding = "ascii"

    font = CapturedT1(_pfb_body(data))
    return font, font.getGlyphSet()


@dataclass(frozen=True)
class _Ink:
    commands: tuple

    def draw(self, pen):
        for op, points in self.commands:
            getattr(pen, op)(*points)


_ARITY = {"moveTo": 1, "lineTo": 1, "curveTo": 3, "closePath": 0, "endPath": 0}


def _glyph_ink(glyph_set, name):
    from fontTools.pens.recordingPen import DecomposingRecordingPen

    pen = DecomposingRecordingPen(glyph_set, skipMissingComponents=False)
    glyph_set[name].draw(pen)
    if (not 0 < len(pen.value) <= 1024
            or not any(op in ("lineTo", "curveTo") for op, _ in pen.value)
            or any(_ARITY.get(op) != len(points) or any(
                len(point) != 2 or any(not isfinite(v) or abs(v) >= 16384 for v in point)
                for point in points) for op, points in pen.value)):
        raise VFBindingError("Unsupported or empty local Type 1 outline")
    return _Ink(tuple(pen.value))


def _source(role, data, slots, times_vector):
    try:
        font, glyph_set = _evaluate_type1(data)
        name, digest = _OUTLINES[role]
        _, version = _FACES[role]
        native = font["Encoding"]
        if (font["FontName"] != name or font["FontInfo"]["version"] != version
                or font["FontType"] != 1 or font["PaintType"] != 0
                or tuple(font["FontMatrix"]) != _MATRIX or len(native) != 256):
            raise VFBindingError("Wrong evaluated local Type 1 metadata")
        encoding = times_vector if role == Role.TIMES_8R else dict(enumerate(native))
        names = {encoding[slot] for slot in slots}
        if ".notdef" in names or not names <= glyph_set.keys():
            raise VFBindingError("Missing local Type 1 name")
        evaluated = {name: _glyph_ink(glyph_set, name) for name in sorted(names)}
        return OperatorOutlineSource(name, digest, tuple(font["FontMatrix"]), encoding, evaluated)
    except Exception:
        # The parser is processing caller-local files. Report the known role,
        # never dump its program, charstring operands or a private path.
        raise VFBindingError(f"Cannot bind explicit local operator outline: {role.value}") from None


def compose_local_operator(tfm, vf, *, psnfss_map, psyr, ptmr8r, cmr10,
                           symbol_pfb, times_pfb, cm_pfb, times_8r):
    """Return evaluated, placed ink and explicit Missing records in memory.

    Verify every input before invoking the outline parser. The physical
    roles are bound to the given bytes, not caller-supplied hash labels.
    This API does not opt a document or font into the compiler.
    """
    faces = {Role.SYMBOL_NATIVE: symbol_pfb, Role.TIMES_8R: times_pfb, Role.CM_NATIVE: cm_pfb}
    for role, data in faces.items():
        _pin(data, _FACES[role][0], _OUTLINES[role][1], role.value)
    _pin(times_8r, *_8R_FILE, "8r.enc")
    recipes = operator_recipes(tfm, vf, psnfss_map=psnfss_map, psyr=psyr, ptmr8r=ptmr8r, cmr10=cmr10)

    slots = {role: set() for role in Role}
    for recipe in recipes.values():
        if isinstance(recipe, Recipe):
            for piece in recipe.pieces:
                slots[piece.role].add(piece.slot)
    vector = _times_vector(times_8r)
    sources = {role: _source(role, data, slots[role], vector) for role, data in faces.items()}
    return LocalOperatorProfile(
        {slot: compose_operator(recipe, sources) for slot, recipe in recipes.items() if isinstance(recipe, Recipe)},
        {slot: recipe for slot, recipe in recipes.items() if isinstance(recipe, Missing)},
    )
