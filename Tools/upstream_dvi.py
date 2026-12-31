"""Read complete level-4 upDVItype reports with numeric opcodes enabled.

Coordinates and glyph widths come from the integer DVI registers. The reader
covers horizontal TeX DVI with standard scaled-point units and magnification
1000, as used by the locked jlreq fixtures. It never opens a font or a DVI file.
"""

from dataclasses import dataclass
import re


_FONT_NAME = r"[A-Za-z0-9][A-Za-z0-9_.+-]*"
_INT = r"-?[0-9]+"
_LOADED_FONT = re.compile(
    rf"Font ([0-9]+): ({_FONT_NAME})( scaled [0-9]+)?( \(JFM\))?"
    r"---loaded at size ([0-9]+) DVI units"
)
_FONT_MAGNIFICATION = re.compile(r"\(this font is magnified [0-9]+(?:\.[0-9]+)?%\)")
_COMMAND = re.compile(r"([0-9]+): (.*)")
_BOP = re.compile(rf"beginning of page {_INT}(?:\.{_INT}){{0,9}}")
_INLINE_OP = re.compile(r"(.*?) \{([0-9]+)\}(.*)")
_CHAR = re.compile(r'\("([0-9A-F]+)\)(.*)')
_MOTION = re.compile(rf"([hv]):=({_INT})([+-][0-9]+)=({_INT}), \1\1:={_INT}")
_STACK = re.compile(
    rf"level ([0-9]+):\(h=({_INT}),v=({_INT}),w=({_INT}),x=({_INT}),"
    rf"y=({_INT}),z=({_INT})(?:,d=({_INT}))?,hh={_INT},vv={_INT}\)"
)
_RULE = re.compile(rf"height ({_INT}), width ({_INT}) \((invisible|{_INT}x{_INT} pixels)\)")
_SPECIAL = re.compile(r"' \{(239|240|241|242)\}([ -~]*)'")
_SIGNED_RANGE = range(-(1 << 31), 1 << 31)
# The standard DVI reference point is one inch from each paper edge.
_ONE_INCH_SP = (7227 * 65536 + 50) // 100

# First opcode, operation name, register moved. The suffix of right and down
# starts at 1. For the other registers, suffix 0 reuses the saved operand.
_MOVE_GROUPS = (
    (143, "right", "h"),
    (147, "w", "h"),
    (152, "x", "h"),
    (157, "down", "v"),
    (161, "y", "v"),
    (166, "z", "v"),
)
_MOVES = {
    base + index: (name, register, index + (name in ("right", "down")))
    for base, name, register in _MOVE_GROUPS
    for index in range(4 if name in ("right", "down") else 5)
}


@dataclass
class _Registers:
    h: int = 0
    v: int = 0
    w: int = 0
    x: int = 0
    y: int = 0
    z: int = 0


@dataclass(frozen=True)
class _Font:
    name: str
    size: int
    japanese: bool


class _Report:
    def __init__(self, text):
        if not text.endswith("\n"):
            raise ValueError("truncated upDVItype report")
        self.lines = iter(enumerate(text.split("\n"), 1))
        self.line_number = 0
        self.line = ""
        self.fonts = {}
        self.defined_fonts = set()
        self.widths = {}
        self.glyphs = []
        self.rules = []
        self.specials = []
        self.pages = 0
        self.max_depth = 0

    def next(self):
        for self.line_number, line in self.lines:
            self.line = line.strip()
            if self.line:
                return True
        return False

    def fail(self, explanation):
        raise ValueError(f"upDVItype line {self.line_number}: {explanation}: {self.line!r}")

    def expect(self, pattern, explanation):
        if self.next():
            match = re.fullmatch(pattern, self.line)
            if match:
                return match
        self.fail(explanation)

    def header(self):
        for pattern in (
            r"This is upDVItype, Version .+",
            r"Options selected:",
            r"Starting page = \*",
            r"Maximum number of pages = [0-9]+",
            r"Output level = 4 \(the works\)",
            r"Resolution = [0-9]+\.[0-9]+ pixels per inch",
            r"numerator/denominator=25400000/473628672",
            r"magnification=1000; +[0-9]+\.[0-9]+ pixels per DVI unit",
        ):
            self.expect(pattern, "expected standard level-4 report header")
        comment = self.expect(r"'([ -~]*)'", "invalid preamble comment")[1]
        self.offset = 15 + len(comment)
        self.postamble = int(self.expect(r"Postamble starts at byte ([0-9]+)\.",
                                        "missing postamble offset")[1])
        bounds = self.expect(
            r"maxv=[0-9]+, maxh=[0-9]+, maxstackdepth=([0-9]+), totalpages=([0-9]+)",
            "missing postamble bounds",
        )
        self.declared_depth, self.declared_pages = map(int, bounds.groups())

    def read(self):
        self.header()
        has_line = self.next()
        if has_line and self.line == "pTeX DVI (id=3)":
            has_line = self.next()
        while has_line and self.line.startswith("Font "):
            font = _LOADED_FONT.fullmatch(self.line)
            if not font:
                self.fail("font failed to load or has an invalid definition")
            key, name, scale, jfm, size = font.groups()
            key, size = int(key), int(size)
            if key in self.fonts or key not in _SIGNED_RANGE or not 0 < size < 1 << 27:
                self.fail("duplicate font number or invalid font size")
            self.fonts[key] = _Font(name, size, bool(jfm))
            has_line = self.next()
            if scale and has_line and _FONT_MAGNIFICATION.fullmatch(self.line):
                has_line = self.next()

        while has_line:
            if self.offset >= self.postamble:
                self.fail("unexpected data after the last page")
            self.page()
            has_line = self.next()
        if self.pages != self.declared_pages or self.offset != self.postamble:
            self.fail("missing page or command before the postamble")
        # TeX may elide a redundant push/pop after updating max_push.
        if self.max_depth > self.declared_depth:
            self.fail("observed stack depth exceeds the postamble")
        if self.defined_fonts != self.fonts.keys():
            self.fail("missing in-page font definition")

        glyphs = []
        for page, key, slot, h, v in self.glyphs:
            width = self.widths.get((key, slot))
            if width is None:
                self.fail(f"put character {slot} in font {key} has no observed set width")
            font = self.fonts[key]
            glyphs.append([page, font.name, font.size, slot, h + _ONE_INCH_SP, v + _ONE_INCH_SP, width])
        return dict(pages=self.pages, glyphs=glyphs, rules=self.rules, specials=self.specials)

    def command(self):
        match = _COMMAND.fullmatch(self.line)
        if not match or int(match[1]) != self.offset or self.offset >= self.postamble:
            self.fail(f"expected a DVI command at byte {self.offset}")
        return match[2]

    def page(self):
        if not _BOP.fullmatch(self.command()):
            self.fail("expected beginning of page")
        self.offset += 45
        self.registers = _Registers()
        self.stack = []
        self.font = None
        while self.next():
            if self.line.startswith("[") and self.line.endswith("]"):
                continue  # upDVItype's supplemental printable-text view.
            if self.operation(self.command()):
                if self.stack:
                    self.fail("unbalanced page stack")
                self.pages += 1
                return
        self.fail("missing end of page")

    def operation(self, command):
        if command.startswith("setchar"):
            match = re.fullmatch(r"setchar([0-9]+) (.*)", command)
            if not match or not 0 <= int(match[1]) <= 127:
                self.fail("invalid implicit character opcode")
            self.character(int(match[1]), match[2], advance=True)
            self.offset += 1
            return False

        if command.startswith("xxx "):
            match = _SPECIAL.fullmatch(command[4:])
            if not match:
                self.fail("malformed or non-ASCII special")
            opcode, payload = match.groups()
            operand_bytes = int(opcode) - 238
            if len(payload) >= (1 << (8 * operand_bytes)):
                self.fail("special payload too long for opcode")
            self.specials.append([self.pages, self.registers.h + _ONE_INCH_SP,
                                  self.registers.v + _ONE_INCH_SP, payload])
            self.offset += 1 + operand_bytes + len(payload)
            return False

        match = _INLINE_OP.fullmatch(command)
        if not match:
            self.fail("numeric opcode missing or malformed")
        name, opcode, detail = match[1], int(match[2]), match[3].strip()
        if 128 <= opcode <= 131 or 133 <= opcode <= 136:
            advance = opcode <= 131
            width = opcode - (127 if advance else 132)
            slot = self.operand(name, "set" if advance else "put", width, signed=False)
            self.character(slot, detail, advance)
            self.offset += 1 + width
        elif opcode in _MOVES:
            self.move(opcode, name, detail)
        elif opcode in (132, 137):
            self.rule(opcode, name, detail)
        elif 171 <= opcode <= 238:
            self.select_font(opcode, name, detail)
        elif 243 <= opcode <= 246:
            self.define_font(opcode, name, detail)
        elif opcode in (141, 142):
            self.stack_command(opcode, name, detail)
        elif opcode in (138, 140) and name == {138: "nop", 140: "eop"}[opcode] and not detail:
            self.offset += 1
            return opcode == 140
        elif opcode == 255:
            if name != "dir 0" or detail:
                self.fail("unsupported DVI direction")
            self.offset += 2
        else:
            self.fail("unsupported opcode or malformed command")
        return False

    def operand(self, label, operation, width, *, signed):
        match = re.fullmatch(rf"{operation}{width} ({_INT})", label)
        if not match:
            self.fail("operation name does not match opcode")
        value = int(match[1])
        if width:
            limit = 1 << (8 * width - signed)
            if not (-limit if signed else 0) <= value < limit:
                self.fail("operand out of range for opcode")
        return value

    def character(self, slot, detail, advance):
        match = _CHAR.fullmatch(detail)
        if not match or int(match[1], 16) != slot:
            self.fail("invalid character slot or character diagnostic")
        if self.font is None:
            self.fail("character without a selected font")
        motion = match[2].strip()
        if self.fonts[self.font].japanese:
            if slot > 0x10FFFF or 0xD800 <= slot <= 0xDFFF:
                self.fail("Japanese character slot is not a Unicode scalar")
            jfm_type = re.fullmatch(r"type=[0-9]+(?: (.*))?", motion)
            if not jfm_type:
                self.fail("missing Japanese metric character type")
            motion = jfm_type[1] or ""
        elif slot > 255:
            self.fail("character slot exceeds the TFM range")
        self.glyphs.append((self.pages, self.font, slot, self.registers.h, self.registers.v))
        if advance:
            width = self.transition("h", motion)
            key = (self.font, slot)
            if self.widths.setdefault(key, width) != width:
                self.fail("inconsistent width for a font character")
        elif motion:
            self.fail("unexpected motion after put character")

    def transition(self, register, description, amount=None):
        match = _MOTION.fullmatch(description)
        if not match or match[1] != register:
            self.fail(f"missing or malformed {register} register transition")
        before, movement, after = map(int, match.groups()[1:])
        if (before != getattr(self.registers, register) or before + movement != after
                or movement not in _SIGNED_RANGE or after not in _SIGNED_RANGE
                or (amount is not None and amount != movement)):
            self.fail(f"inconsistent {register} register transition")
        setattr(self.registers, register, after)
        return movement

    def move(self, opcode, label, detail):
        name, register, width = _MOVES[opcode]
        value = self.operand(label, name, width, signed=True)
        if name in ("w", "x", "y", "z"):
            if width:
                setattr(self.registers, name, value)
            elif value != getattr(self.registers, name):
                self.fail(f"inconsistent saved {name} register")
        self.transition(register, detail, value)
        self.offset += 1 + width

    def rule(self, opcode, name, detail):
        match = _RULE.fullmatch(detail)
        expected = "setrule" if opcode == 132 else "putrule"
        if not match or name != expected:
            self.fail("malformed rule")
        height, width = int(match[1]), int(match[2])
        visible = height > 0 and width > 0
        if (height not in _SIGNED_RANGE or width not in _SIGNED_RANGE
                or visible == (match[3] == "invisible")):
            self.fail("invalid rule dimensions")
        if visible:
            x = self.registers.h + _ONE_INCH_SP
            y = self.registers.v + _ONE_INCH_SP - height
            self.rules.append([self.pages, x, y, width, height])
        if opcode == 132:
            move = self.expect(_MOTION, "missing setrule motion")
            self.transition("h", move[0], width)
        self.offset += 9

    def select_font(self, opcode, name, detail):
        if opcode <= 234:
            key = opcode - 171
            width = 0
            if name != f"fntnum{key}":
                self.fail("font number does not match opcode")
        else:
            width = opcode - 234
            key = self.operand(name, "fnt", width, signed=False)
        if key not in self.defined_fonts or detail != f"current font is {self.fonts[key].name}":
            self.fail("undefined font or inconsistent font selection")
        self.font = key
        self.offset += 1 + width

    def define_font(self, opcode, name, detail):
        width = opcode - 242
        key = self.operand(name, "fntdef", width, signed=False)
        if key not in self.fonts or detail != f": {self.fonts[key].name}":
            self.fail("missing or inconsistent postamble font definition")
        self.defined_fonts.add(key)
        self.offset += 15 + width + len(self.fonts[key].name)

    def stack_command(self, opcode, name, detail):
        if name != ("push" if opcode == 141 else "pop") or detail:
            self.fail("malformed push or pop")
        if opcode == 141:
            depth = len(self.stack)
            self.stack.append(_Registers(**vars(self.registers)))
            self.max_depth = max(self.max_depth, len(self.stack))
        else:
            if not self.stack:
                self.fail("unbalanced page stack")
            self.registers = self.stack.pop()
            depth = len(self.stack)
        match = self.expect(_STACK, "missing push or pop register trace")
        observed = tuple(map(int, match.groups()[:7]))
        if observed != (depth, *vars(self.registers).values()):
            self.fail("inconsistent push or pop register trace")
        if match[8] not in (None, "0"):
            self.fail("unsupported DVI direction")
        self.offset += 1


def observe_dvi(text: str) -> dict:
    """Return page count and ordered glyph, rule and special rows, or raise ValueError.

    Glyph rows contain page index, font name, size, slot, position and natural
    width. Rule rows contain page index, top-left position, width and height.
    Special rows contain page index, position and the ASCII payload.
    All spatial values are integer scaled points. Page indices start at zero.
    """
    return _Report(text).read()
