"""Offline 12.20 ink recipes for the pinned PSNFSS zptmcm7m math letters.

No font discovery, outline substitution or runtime installation. The synthetic
slant is a requirement on physical ink, never a change to a metric or origin.
"""
from dataclasses import dataclass
from enum import Enum
from hashlib import sha256

from psnfss_f0 import Missing
from psnfss_vf import VFBindingError, _Bytes, _tfm_widths, bind_physical_tfms, read_vf_packets


class LetterFace(Enum):
    SLANTED_SYMBOL = "psyro"       # native Symbol encoding, not unslanted psyr
    CM_ITALIC = "cmmi10"
    TIMES_ITALIC = "ptmri8r"       # TeXBase1Encoding, not a Unicode slot

    @property
    def map_slant_milli(self):
        """Additional SlantFont transform only; no intrinsic italic angle."""
        return 167 if self is LetterFace.SLANTED_SYMBOL else 0


@dataclass(frozen=True)
class Letter:
    virtual_advance: int          # The only advance to use for the virtual letter.
    face: LetterFace
    slot: int
    x: int
    advance: int                  # Physical TFM advance, not necessarily virtual.
    end_x: int                    # Diagnostic VF cursor after the last motion.


# Zero checksums in the original VF cannot identify the physical fonts.
_PINS = {
    "zptmcm7m.tfm": "1e2e84a2d851fce8688ebdb832f62f4e3d6d2a26d9fef719749e84f3c8f433c1",
    "zptmcm7m.vf": "f5ec8fd6aefc9d6344cd4f9d4d32ab57e015c17a4c7a0375a819f487f58191ac",
    "psnfss.map": "617939461ae296eece51adaceeb7ca1ac21167838e14a0530159e03d496555b6",
    "psyro.tfm": "367a327adff3b01a09a9279909d23f73582e2bf4203eedb381c078349a837a0c",
    "cmmi10.tfm": "e442c5487f84df70218ff37f775c87060856f5b6e04c011b6cadbbadfcf46645",
    "ptmri8r.tfm": "5a8d22bbac97332450c06d766ea8f4cac97ebe0c941da9d473a5d422b8bb0667",
}


def _letter(virtual_advance, payload, faces):
    """Decode exactly one physical SETCHAR and the observed horizontal motions."""
    raw = _Bytes(payload)
    current = next(iter(faces))
    ink = None
    x = w = 0
    while raw:
        op = raw.integer(1)
        if op <= 128:
            slot = op if op < 128 else raw.integer(1)
            face, widths = faces[current]
            if ink is not None or slot not in widths:
                raise VFBindingError("Multiple letters or missing physical slot")
            ink = face, slot, x, widths[slot]
            x += widths[slot]
        elif 171 <= op <= 234 and op - 171 in faces:
            current = op - 171
        elif op in (147, 149, 150):
            if op != 147:                      # w2 or w3 replaces w; w0 repeats it.
                w = raw.integer(op - 147, signed=True)
            x += w
        elif op in (154, 155):                 # x2 or x3: independent of w; no x0 here.
            x += raw.integer(op - 152, signed=True)
        else:
            raise VFBindingError(f"Unsupported letter ink opcode {op}")
    if ink is None:
        raise VFBindingError("Empty letter ink packet")
    return Letter(virtual_advance, *ink, x)


def letter_recipes(tfm, vf, *, psnfss_map, psyro, cmmi10, ptmri8r):
    """Return a single physical Letter or explicit Missing per source slot."""
    metrics = {"psyro": psyro, "cmmi10": cmmi10, "ptmri8r": ptmri8r}
    inputs = {"zptmcm7m.tfm": tfm, "zptmcm7m.vf": vf, "psnfss.map": psnfss_map}
    inputs.update({name + ".tfm": data for name, data in metrics.items()})
    for name, digest in _PINS.items():
        data = inputs[name]
        if type(data) is not bytes or sha256(data).hexdigest() != digest:
            raise VFBindingError(f"Wrong letter input: {name}")

    binding, packets = read_vf_packets(tfm, vf)
    bind_physical_tfms(binding, metrics)
    faces = {}
    for font in binding.fonts:
        if font.scale != 1 << 20:
            raise VFBindingError("Expected unit-scale letter components")
        faces[font.local_id] = LetterFace(font.name), _tfm_widths(metrics[font.name])[2]

    result = {}
    for slot, (advance, payload) in packets.items():
        if slot == 124:  # The pinned rule and warning are not a dotless j.
            _, marker, name = payload.partition(b"Warning: missing glyph ")
            if not marker or not name:
                raise VFBindingError("Missing upstream dotless-j warning")
            result[slot] = Missing(advance, (marker + name).decode("ascii"))
        else:
            result[slot] = _letter(advance, payload, faces)
    return result
