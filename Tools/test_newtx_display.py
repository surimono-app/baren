from pathlib import Path
from tempfile import TemporaryDirectory
import struct
import unittest

from build_newtx_display import checked_sources, physical_font
from build_newtx_metrics import metric_record
from render_pages import export, local_display
from unittest.mock import patch
from newtx_catalog import BYTE_COUNT, CATALOGS, checked_catalog, load_catalog


class NewTXDisplayTests(unittest.TestCase):
    def testMissingAndChangedInputsAreRejectedBeforeParsingFonts(self):
        with TemporaryDirectory() as directory:
            root = Path(directory)
            with self.assertRaises(FileNotFoundError):
                checked_sources(root)
            path = root / "fonts/tfm/public/newtx/ntx-Bold-tlf-ot1.tfm"
            path.parent.mkdir(parents=True)
            path.write_bytes(b"truncated")
            with self.assertRaisesRegex(ValueError, "mismatched"):
                checked_sources(root)

    def testNumericRecordOmitsOnlyDescriptiveWordsAndLengths(self):
        fields = [10, 3, 65, 65] + [0] * 8
        def metric(header):
            return struct.pack(">12H", *header) + b"checksum" + b"desc" + b"body"
        raw = metric(fields)
        self.assertEqual(metric_record(raw), raw[4:24] + b"checksumbody")
        for i, value in [(0, 11), (1, 1), (2, 66), (3, 256), (5, 1)]:
            changed = fields.copy()
            changed[i] = value
            with self.subTest(field=i), self.assertRaisesRegex(ValueError, "Invalid metric"):
                metric_record(metric(changed))
        with self.assertRaisesRegex(ValueError, "Truncated"):
            metric_record(raw[:31])

    def testNonstandardOutlineScaleIsRejected(self):
        font = {"FontName": "Demo", "FontMatrix": [0.005, 0, 0, 0.005, 0, 0]}
        with patch("build_newtx_display.T1Font", return_value=font):
            with self.assertRaisesRegex(ValueError, "FontMatrix"):
                physical_font({"demo.pfb": "test"}, {"demo": {"demo Demo <demo.pfb"}}, "demo")

    def testFontMapCannotSupplyAnUnrepresentedTransformation(self):
        with self.assertRaisesRegex(ValueError, "Unsupported font map"):
            physical_font({}, {"demo": {'demo Demo ".5 SlantFont" <demo.pfb'}}, "demo")

    def testExportersPinTheSameIdentity(self):
        root = Path(__file__).resolve().parents[1]
        for name in ("Sources/BarenCore/NewTXDisplayCatalog.swift", "Tools/prerender.mjs"):
            code = (root / name).read_text(encoding="utf-8")
            for size, digest in CATALOGS.items():
                self.assertIn(digest, code)
                self.assertIn(str(size), code.replace("_", ""))

    def testCatalogIdentityIsRequiredBeforeParsing(self):
        with self.assertRaisesRegex(ValueError, "Unexpected NewTX"):
            checked_catalog(b"{}")
        for size in CATALOGS:
            with self.subTest(size=size), self.assertRaisesRegex(ValueError, "Unexpected NewTX"):
                checked_catalog(bytes(size))
        with TemporaryDirectory() as directory:
            path = Path(directory) / "catalog.json"
            path.write_bytes(bytes(BYTE_COUNT + 1))
            with self.assertRaisesRegex(ValueError, "Unexpected NewTX"):
                load_catalog(path)

    def testOnlyAnExplicitVerifiedCatalogCanSupplyLocalFonts(self):
        run = {"text": "A", "texFont": "ntx-Regular-tlf-ot1", "texSlot": 65}
        doc = {"version": 1, "units": "sp", "pages": [{"runs": [run]}], "newTXCatalog": __file__}
        with self.assertRaisesRegex(ValueError, "catalog required"):
            export(doc)
        with self.assertRaisesRegex(ValueError, "Unexpected NewTX"):
            export(doc, newtx_catalog=__file__)
        run["texFont"] = "missing"
        with self.assertRaisesRegex(ValueError, "Unsupported TeX font"):
            export(doc)
        run["texFont"] = "cmr10"
        with self.assertRaisesRegex(ValueError, "Unexpected NewTX"):
            export(doc, newtx_catalog=__file__)

    def testOnlyRequestedFacesAndRepresentedSlotsAreSelected(self):
        name = "ntx-Regular-tlf-ot1"
        face = {"paths": [None, "", "M0 0Z"], "slots": [{}, {"A": 0}, {}]}
        run = {"text": "A", "texFont": name, "texSlot": 1}
        doc = {"pages": [{"runs": [run]}]}
        data = {"faces": {name: face, "ntxsy": face}, "notice": "license"}
        with patch("newtx_catalog.load_catalog", return_value=data):
            for slot in (1, 2):
                run["texSlot"] = slot
                self.assertEqual(local_display(doc, {name, "cmr10"}, "demo"), ({name: face}, "\n\nlicense"))
            for slot in (None, True, "1", -1, 0, 3):
                run["texSlot"] = slot
                with self.subTest(slot=slot), self.assertRaisesRegex(ValueError, "display slot"):
                    local_display(doc, {name}, "demo")
            run.update(texSlot=1, text="Z")
            with self.assertRaisesRegex(ValueError, "display slot"):
                local_display(doc, {name}, "demo")
            with self.assertRaisesRegex(ValueError, "display face"):
                local_display(doc, {"ntxmissing"}, "demo")


if __name__ == "__main__":
    unittest.main()
