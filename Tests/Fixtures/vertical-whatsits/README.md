# Deferred operations in packed vertical lists

These fixtures compare saved positions and delayed stream operations placed directly in `vbox` and `vtop` lists. A whatsit contributes no dimensions and preserves `prevdepth`, but remains a real list node: it blocks `lastbox` and `unskip`, affects the first-node rule for `vtop`, and can precede a legal glue breakpoint. The saved operation runs only if its physical occurrence is shipped.

The original pdfTeX observations in `expected.json` were recorded independently in DVI and PDF modes. The input and original class/kernel files are pinned by SHA-256. Each supported case compares its trace and original DVI drawing with Native output; Wasm additionally compares the complete PageDocument and auxiliary result with Native. PDF-mode trace equality is not a claim about Baren PDF rendering or extraction.

The cases cover natural and stretched boxes, a box containing only whatsits, vtop, repeated copies, destructive and nondestructive unboxing, mutable box dimensions, vertical splitting and top pruning, immediate operations, discarded boxes, saved primitive aliases, current stream names and deferred token expansion. Generated file contents are compared with the original observation. A copied open/write/close sequence opens the path captured while building the box, then expands each write at its own shipout.

The older `save-positions/whatsits-internal-vertical-box.tex` and its frozen original observations remain unchanged. Its former unsupported boundary is now an ordinary comparison in that verifier.
