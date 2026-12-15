# NFSS pickup during the begin-document hook

Use an unmodified article class and the reference LaTeX format in DVI
mode. Compare the PU: lines with NFSSPickupTests, then compare the
physical glyphs with compare_tex_document.py using computer-modern
and the latex engine. Each input emits one body X and a page number.

- 01 appends a grouped observer in two operations. It sees the class
  font on a hit without reloading or replacing the active font.
- 02 acquires a size inside a group. The selection hook sees the new
  physical font before the baseline changes. The final selectfont in
  the begin hook reuses the global selector but sees the old font.
- 03 uses a labeled hook and changes only the definition macro. The
  initial hit and the repeated selection do not run the definition.

These inputs restore the wrapped macros before page output. They do
not establish changed-header, math-family or microtype support.
