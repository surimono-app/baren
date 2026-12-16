"""Check a decoded vftovp MAP packet before converting any physical outlines.

These are font-builder coordinates (1000 units per virtual em), not DVI page
coordinates. No external commands, font discovery, or map substitution happen
here; the caller proves the selected physical font and supplies its advance.
"""
from dataclasses import dataclass
from math import isfinite
from typing import Callable, Collection, Sequence


# vftovp decodes signed 12.20 fix_words. Bound the converted outline
# coordinate and its accumulated positions to the same local range.
_EM_LIMIT = 2048
_COORDINATE_LIMIT = 1000 * _EM_LIMIT


class VirtualGlyph:
    """Shared builder glyph: virtual advance and positioned physical ink."""

    def __init__(self, width):
        self.width = 1000 * width
        self.parts = []

    def draw(self, pen):
        from fontTools.pens.transformPen import TransformPen

        for part, position in self.parts:
            if part is not None:
                part.draw(TransformPen(pen, position))
            else:
                x, y, w, h = position
                if w > 0 and h > 0:
                    pen.moveTo((x, y))
                    pen.lineTo((x+w, y))
                    pen.lineTo((x+w, y+h))
                    pen.lineTo((x, y+h))
                    pen.closePath()


class VPLPacketError(ValueError):
    """The packet cannot be represented by this converter."""


@dataclass(frozen=True)
class GlyphPlacement:
    font: int
    slot: int
    x: float
    y: float


@dataclass(frozen=True)
class RulePlacement:
    x: float
    y: float
    width: float
    height: float


@dataclass(frozen=True)
class VPLPacket:
    placements: tuple[GlyphPlacement | RulePlacement, ...]
    warning: str | None


def compile_packet(program: Sequence[Sequence[str]], fonts: Collection[int],
                   advance: Callable[[int, int], float]) -> VPLPacket:
    """Plan the supported MAP instructions, keeping warnings as inert data."""
    if not fonts or len(program) > 65535:
        raise VPLPacketError('Missing mapped fonts or VF operation budget exceeded')
    current = min(fonts)
    x = y = 0.0
    positions: list[tuple[float, float]] = []
    placements: list[GlyphPlacement | RulePlacement] = []
    warning = None

    def coordinate(value: float) -> bool:
        return isfinite(value) and -_COORDINATE_LIMIT <= value < _COORDINATE_LIMIT

    def dimension(value: str) -> float:
        em = float(value)
        if not isfinite(em) or not -_EM_LIMIT <= em < _EM_LIMIT:
            raise VPLPacketError('VF dimension outside the signed fix_word range')
        return 1000 * em

    for item in program:
        if not item:
            raise VPLPacketError('Empty VF operation')
        op, *args = item
        try:
            if op == 'SETCHAR' and len(args) == 2 and args[0] == 'O':
                slot = int(args[1], 8)
                if not 0 <= slot <= 255:
                    raise VPLPacketError('Expected an eight-bit VF slot')
                step = advance(current, slot)
                if not coordinate(step):
                    raise VPLPacketError('Physical advance outside the VF coordinate range')
                placements.append(GlyphPlacement(current, slot, x, y))
                x += step
            elif op == 'SELECTFONT' and len(args) == 2 and args[0] == 'D':
                current = int(args[1])
                if current not in fonts:
                    raise VPLPacketError('Undefined VF font')
            elif op == 'MOVERIGHT' and len(args) == 2 and args[0] == 'R':
                x += dimension(args[1])
            elif op == 'MOVEDOWN' and len(args) == 2 and args[0] == 'R':
                y -= dimension(args[1])
            elif op == 'PUSH' and not args and len(positions) < 512:
                positions.append((x, y))
            elif op == 'POP' and not args and positions:
                # DVI stack restores positions, not the selected font.
                x, y = positions.pop()
            elif op == 'SETRULE' and len(args) == 4 and args[::2] == ['R', 'R']:
                height, width = dimension(args[1]), dimension(args[3])
                if width > 0 and height > 0 and not coordinate(y + height):
                    raise VPLPacketError('VF rule outside the coordinate range')
                placements.append(RulePlacement(x, y, width, height))
                x += width
            elif op == 'SPECIAL' and len(args) >= 4 and args[:3] == ['Warning:', 'missing', 'glyph']:
                warning = ' '.join(args)
            else:
                raise VPLPacketError(f'Unsupported VF operation: {op} {args}')
        except VPLPacketError:
            raise
        except (ValueError, TypeError, OverflowError, KeyError) as error:
            raise VPLPacketError(f'Malformed VF operand or missing physical metric: {op} {args}') from error
        if not coordinate(x) or not coordinate(y):
            raise VPLPacketError('VF position outside the coordinate range')
    if positions:
        raise VPLPacketError('Unbalanced VF position stack')
    return VPLPacket(tuple(placements), warning)
