from pathlib import Path
from tempfile import TemporaryDirectory
import unittest

from build_newtx_display import checked_sources, physical_font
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


if __name__ == "__main__":
    unittest.main()
