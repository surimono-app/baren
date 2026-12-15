# Observable NFSS pickup

These seven independent article inputs exercise the public LaTeX macros,
not a substitute package or a replacement for micro-typography.

- 01: Verify the original meaning, append a grouped observer in two steps,
  and distinguish a cache hit from a newly defined font.
- 02: Invoke pickup explicitly on a local key. The global font survives;
  the current text font does not change. The loader's aftergroup runs first.
- 03: Wrap both macros independently, save and restore aliases, then keep
  only the definition wrapper. It runs on a miss but not on a hit.
- 04: Observe the old font during pickup, the new font at the selection
  hook, then the new baseline only after the size update.
- 05: A callback changes the outer font key globally but restores its local
  value. Selection must not write the global key again after the callback.
- 06: Verify the definition macro's meaning. A deferred bold merge still
  runs pickup once, after the shape check and before physical selection.
- 07: Reselect a font loaded inside a group. The second pickup is a cache
  hit even though group exit restored the original physical font.

Run the inputs with the reference LaTeX format in DVI mode and compare the
PU: messages with NFSSPickupTests and the output with compare_tex_document.py
using the computer-modern profile and latex engine. Each input emits one
body X and one page number. The test suite also checks rejection of private
continuation inspection, rewritten selector provenance and unsupported
callback contexts. A manual preload outside the tracked acquisition is not
promoted to a trusted body cache for a later changed loader. Changed output-page
and math-family acquisition, arbitrary font declarations and the pdfTeX
micro-typography primitives are not enabled by these probes.
