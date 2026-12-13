"""Decode only the fixed label-marker protocol and Baren's own /DEST records."""
import re
from decimal import Decimal, ROUND_HALF_UP

from verify_graphics_rotation import RotationDVI


class LabelDVI(RotationDVI):
    def __init__(self, path, dist, *, exported=False):
        super().__init__(path, dist)
        self.destinations = []
        self.exported = exported

    def special(self, payload):
        if self.exported:
            m = re.fullmatch(rb'ps: \[ /Dest <([0-9a-f]+)> /View \[/XYZ (-?[0-9]+\.[0-9]{5}) '
                             rb'(-?[0-9]+\.[0-9]{5}) null\] /DEST pdfmark', payload)
            if m:
                name = bytes.fromhex(m[1].decode('ascii')).decode('utf-8')
                self.destinations.append([len(self.pages) + 1, name, m[2].decode(), m[3].decode()])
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
