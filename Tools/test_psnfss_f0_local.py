"""Verify the explicit local profile; ordinary discovery needs no local fonts."""
from hashlib import sha256
import json
import os
from pathlib import Path
import unittest
from unittest.mock import patch

import psnfss_f0_local as local
from psnfss_vf import VFBindingError


class OperatorLocalInputTests(unittest.TestCase):
    def test_untrusted_outline_never_reaches_parser(self):
        inputs = dict(psnfss_map=b"", psyr=b"", ptmr8r=b"", cmr10=b"",
                      symbol_pfb=b"", times_pfb=b"", cm_pfb=b"", times_8r=b"")
        with patch.object(local, "_evaluate_type1") as parse:
            with self.assertRaisesRegex(VFBindingError, r"input: psyr$"):
                local.compose_local_operator(b"", b"", **inputs)
            parse.assert_not_called()

    def test_type1_envelope_enforces_length_order_and_eof(self):
        def frame(tag, data):
            return bytes((128, tag)) + len(data).to_bytes(4, "little") + data
        head, body, tail = frame(1, b"header"), frame(2, b"ink"), frame(1, b"trailer")
        good = head + body + tail + b"\x80\x03"
        self.assertEqual(local._pfb_body(good), b"headerinktrailer")
        for bad in (good[:-1], good + b"\x00", good[1:], head + tail + body + b"\x80\x03",
                    head + b"\x80\x02\xff\xff\xff\x7f" + tail + b"\x80\x03"):
            with self.subTest(length=len(bad)), self.assertRaises(VFBindingError):
                local._pfb_body(bad)

    def test_metadata_failure_discloses_only_source_role(self):
        def rejected(_data):
            raise RuntimeError("/private/test sentinel")
        with patch.object(local, "_evaluate_type1", side_effect=rejected):
            with self.assertRaisesRegex(VFBindingError, r"outline: psyr$") as caught:
                local._source(local.Role.SYMBOL_NATIVE, b"", set(), {})
        self.assertTrue(caught.exception.__suppress_context__)


@unittest.skipUnless(os.environ.get("BAREN_TEST_F0_TEXMF_DIST"), "explicit TeX Live fixture not configured")
class OperatorGenuineLocalTests(unittest.TestCase):
    """No ambient font search. The caller must opt in an exact local fixture."""

    @classmethod
    def setUpClass(cls):
        root = Path(os.environ["BAREN_TEST_F0_TEXMF_DIST"])
        rel = {
            "tfm": "fonts/tfm/adobe/times/zptmcm7t.tfm",
            "vf": "fonts/vf/adobe/times/zptmcm7t.vf",
            "psnfss_map": "fonts/map/dvips/psnfss/psnfss.map",
            "psyr": "fonts/tfm/adobe/symbol/psyr.tfm",
            "ptmr8r": "fonts/tfm/adobe/times/ptmr8r.tfm",
            "cmr10": "fonts/tfm/public/cm/cmr10.tfm",
            "symbol_pfb": "fonts/type1/urw/symbol/usyr.pfb",
            "times_pfb": "fonts/type1/urw/times/utmr8a.pfb",
            "cm_pfb": "fonts/type1/public/amsfonts/cm/cmr10.pfb",
            "times_8r": "fonts/enc/dvips/base/8r.enc",
        }
        cls.inputs = {key: (root / path).read_bytes() for key, path in rel.items()}

    def test_actual_outline_placement_against_independent_type1_readback(self):
        from fontTools.pens.boundsPen import ControlBoundsPen
        from fontTools.pens.recordingPen import RecordingPen

        profile = local.compose_local_operator(**self.inputs)
        self.assertEqual(set(profile.missing), {17, 32})
        self.assertEqual(len(profile.glyphs), 128)
        self.assertFalse(profile.glyphs.keys() & profile.missing.keys())
        self.assertEqual(sum(len(glyph.parts) for glyph in profile.glyphs.values()), 131)
        one = 1 << 20
        fixed = {
            8: (26, 0, 741, 673),             # native Phi
            11: (20, 0, 383 + 322958000 / one, 683),  # signed W2, original f+f
            43: (56, -83, 721, 583),         # native CMR10 plus
            105: (16, 0, 253, 683),         # old Nimbus i, not modern Termes
        }
        rows = []
        for slot in sorted(profile.glyphs.keys() | profile.missing.keys()):
            if slot in profile.missing:
                missing = profile.missing[slot]
                rows.append([slot, missing.virtual_advance, missing.warning])
                continue
            glyph = profile.glyphs[slot]
            pen = RecordingPen()
            glyph.draw(pen)
            self.assertTrue(any(op in ("lineTo", "curveTo") for op, _ in pen.value), f"slot {slot}")
            if slot in fixed:
                control = ControlBoundsPen(None)
                pen.replay(control)
                self.assertEqual(control.bounds, fixed[slot])
            stable = [[op, [[round(x * one), round(y * one)] for x, y in points]]
                      for op, points in pen.value]
            rows.append([slot, round(glyph.width * one / 1000), stable])
        # Independent fixed receipt from direct path-based T1Font parsing
        # and manual raw-VF placement. Persist only its digest, not the
        # glyph contours/Type 1 programs. Grid is 2^-20 outline unit.
        encoded = json.dumps(rows, separators=(",", ":")).encode("ascii")
        self.assertEqual(sha256(encoded).hexdigest(),
                         "32e64b1709ff849b0b7a7cb562934d1e6baa9bcb32fdb86708ceb61c4f6ed534")

    def test_bad_and_missing_roles_fail_before_parser(self):
        with patch.object(local, "_evaluate_type1") as parse:
            for key in ("symbol_pfb", "times_pfb", "cm_pfb", "times_8r"):
                data = self.inputs[key]
                bad = b"\0" if data[:1] != b"\0" else b"\1"
                for wrong in (None, b"", bad + data[1:]):
                    with self.subTest(role=key), self.assertRaises(VFBindingError):
                        local.compose_local_operator(**(self.inputs | {key: wrong}))
                omitted = {k: v for k, v in self.inputs.items() if k != key}
                with self.subTest(omitted=key), self.assertRaises(TypeError):
                    local.compose_local_operator(**omitted)
            miswired = {"symbol_pfb": self.inputs["times_pfb"], "times_pfb": self.inputs["symbol_pfb"]}
            with self.assertRaisesRegex(VFBindingError, r"input: psyr$"):
                local.compose_local_operator(**(self.inputs | miswired))
            with self.assertRaisesRegex(VFBindingError, "zptmcm7t.vf"):
                local.compose_local_operator(**(self.inputs | {"vf": b""}))
            parse.assert_not_called()

    def test_evaluated_metadata_or_missing_ink_is_not_accepted(self):
        original = local._evaluate_type1
        for key, wrong in (("PaintType", 2), ("FontType", 42), ("FontName", "HostFallback"),
                           ("FontMatrix", (0.002, 0, 0, 0.001, 0, 0)),
                           ("FontInfo", {"version": "other"}),
                           ("Encoding", [".notdef"] * 256)):
            def change(data):
                font, ink = original(data)
                font.font[key] = wrong
                return font, ink
            with self.subTest(field=key), patch.object(local, "_evaluate_type1", side_effect=change):
                with self.assertRaisesRegex(VFBindingError, r"outline: psyr$"):
                    local.compose_local_operator(**self.inputs)

        def without_phi(data):
            font, ink = original(data)
            return font, {name: value for name, value in ink.items() if name != "Phi"}
        with patch.object(local, "_evaluate_type1", side_effect=without_phi):
            with self.assertRaisesRegex(VFBindingError, r"outline: psyr$"):
                local.compose_local_operator(**self.inputs)


if __name__ == "__main__":
    unittest.main()
