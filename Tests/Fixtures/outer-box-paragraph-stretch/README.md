# Outer boxes and paragraph stretch

This supplemental regression separates two direct outer hboxes from the
paragraph glue before the following paragraphs. The original pdfTeX DVI
contains five glyphs on one page, with baseline offsets from A of
0, 786432, 1572864, 3320491, and 4587520 sp. The B/C boxes contribute no
paragraph stretch; the explicit vskip and the starts of D/E each contribute
10 pt of stretch.

The input SHA-256 is
`31e04e27a45ca63550b44b5801cb3152c191171a39ced8c60f7194e8bb797cde`.
The original DVI SHA-256 is
`b9d45184f459b2d0c07e2328d658863f055f264836e81ed2e5313a05cdc01669`.
The pinned pdfTeX executable and format hashes are respectively
`d0668e4e5c4f2eb213bb189e735e54d84542275bca29433ceaa687c1bf4e9ab2` and
`c7f8ac067a11418aac3b0b64c808facca6aca1b01df0a8d546716d39a0099835`.

`NativeColumnOutputTests` uses its existing small class probe and checks the
observed glyph order and all relative baselines. This case is separate from
the frozen 20-input native-column family and does not change its denominator.
