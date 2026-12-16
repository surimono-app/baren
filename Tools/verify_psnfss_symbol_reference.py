#!/usr/bin/env python3
"""Verify explicitly supplied local inputs for one captured PSNFSS Symbol profile.

This is a reproduction check for the observed TeX Live 2026 Mac reference,
not a claim that other maps or fonts are incompatible. The PSNFSS archive's
unqualified "psyr Symbol" is not the renderer's actual local map binding.
No paths are discovered, no outlines are built, and no font is registered
or copied. A successful receipt proves input identity, not rendered output
or redistribution rights. Reported widths are physical TFM advances in
units of 2^-20 em, not virtual font advances.
"""
import argparse
from hashlib import sha256
import json
import os
from pathlib import Path
import re
import stat
import sys

from psnfss_vf import VFBindingError, _tfm_widths


PROFILE = "tl2026basic-mac-psyr-20261216"
_MAP_ROW = (b"psyr", b"StandardSymL", b"<usyr.pfb")
_FONT_NAME = "StandardSymL"
_FONT_VERSION = "001.005"
_FONT_MATRIX = (b"0.001", b"0.0", b"0.0", b"0.001", b"0.0", b"0.0")
# The complete effective map is pinned deliberately: this profile reproduces
# one observed environment. Unknown versions are unverified, not incompatible.
_PINS = {
    "pdftex.map": (408234, "b25111a91549a10f3d92f8238cf2afebfa0ca6d2b4b8b93710c59281b295a088"),
    "usyr.pfb": (33709, "2038021a7b6330936fea8562232b48796968fc913c1fd952d29e23bb1fdc891e"),
    "psyr.tfm": (1408, "025ed1e3d1565efb3346f414666c675f49c74d68a6c1dd22e54b754c3ac7371a"),
}
# Native addresses reached by the original zptmcm7t F0 virtual slots 0–10.
# These are local Type 1 names, not Unicode lookup or an 8r vector.
_NATIVE_SLOTS = (
    (71, "Gamma"), (68, "Delta"), (81, "Theta"), (76, "Lambda"),
    (88, "Xi"), (80, "Pi"), (83, "Sigma"), (161, "Upsilon1"),
    (70, "Phi"), (89, "Psi"), (87, "Omega"),
)


class SymbolReferenceError(ValueError):
    """The given inputs did not reproduce the exact captured reference."""


def _read_pinned(path, label, pin):
    size, expected = pin
    # A named pipe or device is not an explicitly supplied font file; open
    # nonblocking on POSIX and check the opened descriptor before reading.
    try:
        fd = os.open(path, os.O_RDONLY | getattr(os, "O_NONBLOCK", 0))
        try:
            info = os.fstat(fd)
            if not stat.S_ISREG(info.st_mode) or info.st_size != size:
                raise SymbolReferenceError(f"Wrong {label}: expected the captured regular file")
            with os.fdopen(fd, "rb", closefd=False) as stream:
                data = stream.read(size + 1)
        finally:
            os.close(fd)
    except OSError:
        # Report the input role and never echo a local filename.
        raise SymbolReferenceError(f"Could not read {label} reference input") from None
    if len(data) != size or sha256(data).hexdigest() != expected:
        raise SymbolReferenceError(f"Wrong {label}: does not match the captured digest")
    return data


def _check_routing(data):
    rows = [tuple(row) for line in data.splitlines() if (row := line.split())[:1] == [b"psyr"]]
    if rows != [_MAP_ROW]:
        raise SymbolReferenceError("Expected one embedded native psyr map row")


def _check_native_encoding(pfb):
    """Inspect the pinned clear header only, never any glyph programs."""
    if len(pfb) < 8 or pfb[:2] != b"\x80\x01":
        raise SymbolReferenceError("Invalid Symbol Type 1 clear segment")
    end = 6 + int.from_bytes(pfb[2:6], "little")
    if not 6 < end <= len(pfb) - 2 or pfb[end:end + 2] != b"\x80\x02":
        raise SymbolReferenceError("Invalid Symbol Type 1 segment boundary")
    clear = pfb[6:end]

    def decl(name):
        values = re.findall(rb"(?m)^/" + name + rb"[ \t]+([^\r\n]+)", clear)
        if len(values) != 1:
            raise SymbolReferenceError("Missing or duplicate Symbol Type 1 header declaration")
        return values[0].strip()

    matrix = re.fullmatch(rb"\[([^]]+)\]\s+readonly def", decl(b"FontMatrix"))
    if (decl(b"FontName") != b"/" + _FONT_NAME.encode("ascii") + b" def"
            or decl(b"version") != b"(" + _FONT_VERSION.encode("ascii") + b") readonly def"
            or decl(b"FontType") != b"1 def"
            or decl(b"Encoding") != b"256 array"
            or matrix is None or tuple(matrix[1].split()) != _FONT_MATRIX):
        raise SymbolReferenceError("Wrong Symbol Type 1 face, matrix or encoding")
    entries = {}
    for slot, glyph in re.findall(rb"\bdup\s+([0-9]{1,3})\s+/([A-Za-z0-9_.]+)\s+put\b", clear):
        key = int(slot)
        if key in entries or key > 255:
            raise SymbolReferenceError("Invalid or duplicate Symbol native slot")
        entries[key] = glyph.decode("ascii")
    actual = tuple((slot, entries.get(slot)) for slot, _ in _NATIVE_SLOTS)
    if actual != _NATIVE_SLOTS:
        raise SymbolReferenceError("Wrong glyph in Symbol native encoding")
    return actual


def verify_reference(pdftex_map, symbol_pfb, symbol_tfm):
    """Read only the three explicitly supplied local files and return facts."""
    inputs = (("pdftex.map", pdftex_map), ("usyr.pfb", symbol_pfb), ("psyr.tfm", symbol_tfm))
    map_data, pfb, tfm = (_read_pinned(path, label, _PINS[label]) for label, path in inputs)
    _check_routing(map_data)
    slots = _check_native_encoding(pfb)
    try:
        checksum, design, widths = _tfm_widths(tfm)
    except VFBindingError as error:
        raise SymbolReferenceError("Invalid captured psyr metric") from error
    if (checksum, design) != (0x72D162F0, 10 << 20) or any(slot not in widths for slot, _ in slots):
        raise SymbolReferenceError("Wrong Symbol metric identity or missing native slots")

    return {
        "profile": PROFILE,
        "fontName": _FONT_NAME,
        "version": _FONT_VERSION,
        "pdftexMap": b" ".join(_MAP_ROW).decode("ascii"),
        "sha256": {label: pin[1] for label, pin in _PINS.items()},
        "slots": [{"slot": slot, "name": glyph, "tfmAdvanceFix": widths[slot]}
                  for slot, glyph in slots],
        "evidence": "exact local inputs only; no rendering",
    }


class _ReferenceArguments(argparse.ArgumentParser):
    def error(self, _message):
        # argparse normally repeats unknown arguments, including path values.
        # Keep usage/help useful but never include caller-supplied tokens.
        self.print_usage(sys.stderr)
        self.exit(2, "Unverified Symbol reference: invalid arguments; see --help.\n")


def main(argv=None):
    parser = _ReferenceArguments(prog="verify_psnfss_symbol_reference.py", description=__doc__)
    parser.add_argument("--profile", choices=[PROFILE], required=True)
    parser.add_argument("--pdftex-map", type=Path, required=True)
    parser.add_argument("--symbol-pfb", type=Path, required=True)
    parser.add_argument("--symbol-tfm", type=Path, required=True)
    args = parser.parse_args(argv)
    try:
        outcome = verify_reference(args.pdftex_map, args.symbol_pfb, args.symbol_tfm)
    except SymbolReferenceError as error:
        print(f"Unverified Symbol reference: {error}", file=sys.stderr)
        return 1
    print(json.dumps(outcome, indent=2))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
