"""Decode only the fixed label-marker protocol and Baren's own /DEST records."""
import re
from decimal import Decimal, ROUND_HALF_UP

from verify_graphics_rotation import RotationDVI


# A closed inspection grammar, not a PostScript evaluator. Allow the earlier
# byte form only for comparisons with archived DVI, and check the current
# writer's fixed transform, exact media and nominal view operands.
_DEC = rb'(-?[0-9]{1,6}\.[0-9]{5})'
_STATIC = re.compile(rb'ps: \[ /Dest <([0-9a-f]{2,131070})> /View \[/XYZ '
                     + _DEC + rb' ' + _DEC + rb' null\] /DEST pdfmark')
_DRIVER = re.compile(rb'ps: gsave currentpoint translate Resolution 72 div VResolution 72 div scale DVImag dup scale'
                     rb' \[ /Dest <([0-9a-f]{2,131070})> /View \[/XYZ '
                     + _DEC + rb' 72 sub ' + _DEC + rb' ' + _DEC
                     + rb' sub 72 sub transform matrix defaultmatrix itransform null\] /DEST pdfmark grestore')


def writer_destination(payload, *, height, at_origin):
    moved = _DRIVER.fullmatch(payload)
    if moved:
        name, x, media, y = moved.groups()
        if not at_origin or media.decode('ascii') != pdf_point(height):
            raise ValueError('Destination does not use the pinned DVI origin and media')
    else:
        old = _STATIC.fullmatch(payload)
        if not old:
            return None
        name, x, y = old.groups()
    return [bytes.fromhex(name.decode('ascii')).decode('utf-8'), x.decode('ascii'), y.decode('ascii')]


class LabelDVI(RotationDVI):
    def __init__(self, path, dist, *, exported=False):
        super().__init__(path, dist)
        self.destinations = []
        self.exported = exported

    def special(self, payload):
        if self.exported:
            try:
                value = writer_destination(payload, height=self.paper[1],
                                           at_origin=self.position() == self.origin)
            except (ValueError, UnicodeError) as exc:
                self.reject(str(exc))
            if value is not None:
                self.destinations.append([len(self.pages) + 1, *value])
                return
        else:
            m = re.fullmatch(rb'baren-label:((?:sub@)?[a-z]+)', payload)
            if m:
                self.destinations.append([len(self.pages) + 1, m[1].decode(), *self.point(*self.position())])
                return
        super().special(payload)


def marked_source(filename):
    # Only the extra reference pass is instrumented. A plain DVI pass
    # independently checks that the probe did not change any page or glyph.
    return (r'\AtBeginDocument{\let\SavedLabel\label'
            r'\def\label#1{\special{baren-label:#1}\SavedLabel{#1}}}'
            r'\input{' + filename + '}')


def first_destinations(markers):
    result = {}
    for marker in markers:
        result.setdefault(marker[1], marker)
    return list(result.values())


def pdf_point(sp):
    return str((Decimal(sp) * 7200 / (7227 * 65536)).quantize(Decimal('0.00001'), rounding=ROUND_HALF_UP))


def exported_destinations(markers, pages):
    return [[n, name, pdf_point(x), pdf_point(pages[n-1]['heightSP'] - y)]
            for n, name, x, y in first_destinations(markers)]


def label_pages(text):
    lines = [line for line in text.splitlines() if line.startswith(r'\newlabel')]
    fields = []
    for line in lines:
        match = re.fullmatch(r'\\newlabel\{([a-z]+)\}\{\{\}\{([0-9]+)\}\{\}\{\}\{\}\}', line)
        if match is None:
            raise ValueError('Unexpected label record in a deferred-float fixture: ' + line)
        fields.append([match[1], int(match[2])])
    return fields
