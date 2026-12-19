"""The external TX symbol font has a single independently drawn HTML slot."""
import unittest

from render_pages import ASSETS, export, stock_display


class FontAwesomeCircleTests(unittest.TestCase):
    def test_enables_only_the_requested_face_and_slot(self):
        for font in ["fa5free0regular", "fa5free0solid"]:
            fonts, _ = stock_display(ASSETS, [font])
            self.assertEqual(set(fonts), {font})
            self.assertEqual([i for i, path in enumerate(fonts[font]["paths"]) if path], [187])
            run = {"text": "○" if font.endswith("regular") else "●", "texFont": font, "texSlot": 187}
            document = {"version": 1, "units": "sp", "pages": [{"runs": [run]}]}
            html = export(document)
            self.assertIn("A484 484", html)
            self.assertEqual("A391 391" in html, font.endswith("regular"))
            for slot in [0, 186, 188, "187", None]:
                run["texSlot"] = slot
                with self.assertRaisesRegex(ValueError, "Unavailable Font Awesome display slot"):
                    export(document)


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
