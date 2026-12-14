from pathlib import Path
from tempfile import TemporaryDirectory
import unittest

from build_newtx_display import checked_sources, physical_font
from render_pages import export, local_display
from unittest.mock import patch
from newtx_catalog import BYTE_COUNT, checked_catalog, load_catalog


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

    def testFontMapCannotSupplyAnUnrepresentedTransformation(self):
        with self.assertRaisesRegex(ValueError, "Unsupported font map"):
            physical_font({}, {"demo": {'demo Demo ".5 SlantFont" <demo.pfb'}}, "demo")

    def testCatalogIdentityIsRequiredBeforeParsing(self):
        with self.assertRaisesRegex(ValueError, "Unexpected NewTX"):
            checked_catalog(b"{}")
        with self.assertRaisesRegex(ValueError, "Unexpected NewTX"):
            checked_catalog(bytes(BYTE_COUNT))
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
