"""The external TX symbol font has a single independently drawn HTML slot."""
import unittest

from render_pages import ASSETS, export, stock_display


class TXTextRingTests(unittest.TestCase):
    def test_ring_is_selected_without_unrelated_faces(self):
        fonts, _ = stock_display(ASSETS, ["txsy"])
        self.assertEqual(set(fonts), {"txsy"})
        self.assertEqual([i for i, path in enumerate(fonts["txsy"]["paths"]) if path], [13])
        self.assertNotIn("txsy", stock_display(ASSETS, ["cmr10"])[0])

    def test_document_export_checks_the_slot(self):
        run = {"text": "◯", "texFont": "txsy", "texSlot": 13}
        document = {"version": 1, "units": "sp", "pages": [{"runs": [run]}]}
        self.assertIn("A414 413", export(document))
        for slot in [0, 12, 14, "13", None]:
            with self.subTest(slot=slot), self.assertRaisesRegex(ValueError, "TX display slot"):
                run["texSlot"] = slot
                export(document)


if __name__ == "__main__":
    unittest.main()
