"""Physical ink addresses in the bound PSNFSS OMS and OMX virtual fonts.

The only composite symbol in this profile is the slashed zero (OMS 59).
A VF PUSH saves coordinates, not the selected font. A physical face may
also be declared twice at distinct scales, e.g. cmex10 in the OMX font.
"""
from dataclasses import dataclass

from psnfss_f0 import Missing
from psnfss_vf import VFBindingError, _Bytes, _tfm_widths, bind_physical_tfms, read_vf_packets

ONE = 1 << 20


@dataclass(frozen=True)
class SymbolPiece:
    font: str
    scale: int
    slot: int
    x: int = 0


@dataclass(frozen=True)
class Symbol:
    virtual_advance: int
    pieces: tuple[SymbolPiece, ...]


def _piece(data, fonts):
    # Every non-composite, non-warning packet in these faces has exactly
    # one SETCHAR or SET1, optionally preceded by a short font selection.
    if not data:
        raise VFBindingError("Empty PSNFSS symbol")
    raw = _Bytes(data)
    current = 0
    op = raw.integer(1)
    if 171 <= op <= 234:
        current = op - 171
        op = raw.integer(1)
    if op > 128 or current not in fonts:
        raise VFBindingError("Unsupported PSNFSS symbol packet")
    slot = op if op < 128 else raw.integer(1)
    face, widths = fonts[current]
    if raw or slot not in widths:
        raise VFBindingError("Missing or trailing PSNFSS symbol material")
    return SymbolPiece(face.name, face.scale, slot)


def symbol_recipes(tfm, vf, physical, *, large):
    """Decode the already digest-checked source set from the local builder."""
    binding, packets = read_vf_packets(tfm, vf)
    expected = (("cmex10", ONE), ("cmex10", 943718), ("psyr", ONE), ("psyr", 1509939)) if large else (
        ("cmsy10", ONE), ("psyr", ONE), ("ptmr8r", ONE), ("rsfs10", ONE))
    if tuple((f.local_id, f.name, f.scale) for f in binding.fonts) != tuple(
            (i, name, scale) for i, (name, scale) in enumerate(expected)):
        raise VFBindingError("Unexpected PSNFSS symbol bindings")
    bind_physical_tfms(binding, {f.name: physical[f.name] for f in binding.fonts})
    fonts = {f.local_id: (f, _tfm_widths(physical[f.name])[2]) for f in binding.fonts}
    warnings = {96: "coproducttext", 97: "coproductdisplay"} if large else {113: "coproduct"}
    result = {}
    for slot, (advance, payload) in packets.items():
        if slot in warnings:
            if b"Warning: missing glyph `" + warnings[slot].encode("ascii") + b"'" not in payload:
                raise VFBindingError("Missing coproduct warning packet")
            result[slot] = Missing(advance, warnings[slot])
        elif not large and slot == 59:
            # PUSH, W3 0x01c6a7, FONT 2, SET '/', POP, SET '0'.
            if payload != bytes.fromhex("8d9601c6a7ad2f8e30") or not {47, 48} <= fonts[2][1].keys():
                raise VFBindingError("Unexpected OMS empty-set composition")
            result[slot] = Symbol(advance, (SymbolPiece("ptmr8r", ONE, 47, 0x01c6a7),
                                            SymbolPiece("ptmr8r", ONE, 48)))
        else:
            result[slot] = Symbol(advance, (_piece(payload, fonts),))
    return result
