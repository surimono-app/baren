# Saved PDF text-map fixture

`reader-code.pdf` is a saved final WebKit PDF of the project-owned `Examples/reader-code` document. `pages.json` was regenerated from the same source with the saved native compiler and `reader-layout.json`. Source and output SHA-256 identities are recorded in `provenance.json`.

The test changes explicit ToUnicode destinations and independently checks the text extracted from the rewritten PDF. Page content streams, font dictionaries apart from ToUnicode, Type 3 glyph programs, and page geometry must remain identical. When PyMuPDF is installed, rasterized pixels must also remain identical.

This is a saved-output regression test. It does not launch WebKit, and the original print command and exact WebKit version are unavailable. The saved PDF already has the existing `fi` ligature normalization. A separate fresh-print check is required to verify an installed GTK/WebKit pipeline.

The document source is project-owned and covered by the repository MIT license. Embedded glyphs retain the Computer Modern font notices shipped in `Notices`.
