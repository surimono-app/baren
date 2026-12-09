# Original italic and slanted typewriter faces

These inputs select `cmitt10` and `cmsltt10` through the preloaded `OT1/cmtt`
declarations. The compiler uses the unchanged Computer Modern TFM files and
the corresponding AMS Type 1 outlines. No face substitution is involved.

The fixed observations cover both faces, typewriter punctuation, three declared
sizes, and restoration of the surrounding font selection. A separate currency
probe preserves the italic face's sterling sign at slot 36 and the slanted
face's dollar sign at the same slot. `expected.json`
records original traces and complete DVI geometry, including physical font
names, character slots, advances, positions, and output order. Its profile,
format, original source files, and metric files are pinned.

The older `preloaded-typewriter/unsupported/italic.tex` keeps its unchanged
source and original observation while moving into the accepted cases.
`cmtcsc10` and undeclared families remain explicit unsupported boundaries.
