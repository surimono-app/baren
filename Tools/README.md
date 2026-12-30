# Developer tools

These tools support the native library, the WebAssembly host, independent reference comparisons, and regeneration of bundled resources. They are optional for a native `swift build`.

## Runtime and output

| Tool | Purpose and requirements |
| --- | --- |
| [`measure_build.py`](PERFORMANCE.md) | Compare fresh native builds, CPU time, peak memory and saved bytes on macOS or Linux. Requires Python 3.10 or later. |
| `build_wasm.sh` | Build the WASI command with Swift 6.4.3 and its matching WebAssembly SDK. |
| `run_wasm.cjs` | Run a portable project through `Web/wasi-host.js` in Node.js. Pass the compiled module path explicitly. |
| `prerender.mjs` | Convert Baren-generated HTML to static HTML/SVG. Requires Node.js. |
| `render_pages.py` | Render page JSON using the bundled HTML template and font resources. Requires Python 3. |
| `dvi_import.py` | Independently read the supported classic DVI profile with TeX font metrics. |
| `build_tex_package_bundle.py` | [Build and verify LaTeX and AMS classes, graphics, layout, color and table packages from pinned local archives](tex-package-bundle.md). |
| `classic_dvi.py` | Run a local `dvips` and `ps2pdf` print path for Baren's bounded DVI output. |
| `serve_playground.py` | Provide a loopback server for caller-supplied HTML and optional trusted TeX reference compilation. Its `reference_runtime` helper also serves the reference tests. |

`build_playground.py` builds the English browser editor from the checked-in `Web` sources. Its default output is `.build/browser/Baren-Playground.html`; pass `--wasm` to embed a compiled module. The [editor guide](../Web/README.md) describes the offline runtime and corresponding-source manifest. To use the loopback server, select the generated page with `--html`. Reference compilation is opt-in and requires a local TeX Live installation. It runs a separate TeX executable and is not part of Baren's runtime compiler.

## Independent comparisons

[`verify_external_math.py`](verify_external_math.py) checks the
[standalone Swift client](../Examples/math-client/README.md#compare-with-latex)
against LaTeX DVI, with an optional comparison to the WASI client.

`paragraph_indent_reference.py`, `font_layout_reference.py`, and `display_glue_reference.py` compile the corresponding bundled inputs with local `pdftex` and decode its DVI independently. Swift tests use these helpers when their prerequisites are available. The reference engine's integer scaled-point positions are not computed by Baren's layout implementation.

Run the tool tests from the repository root. Some Python tests use `pypdf`, `fonttools`, `pymupdf` and `pillow`. Missing Python packages can cause import errors. They are required only for development. If you use `uv`, you can run the Python suite in a temporary environment with `uv run --with pypdf --with fonttools --with pymupdf --with pillow python3 -B -m unittest discover -s Tools`. Tests that require external fixtures or reference engines may skip when those inputs are unavailable.

```sh
python3 -m unittest discover -s Tools
node --test Tools/test_prerender.mjs Web/test_wasi.cjs
```

To validate a change to the package inventory, regenerate all 19 inputs
from the original release with pdfTeX. The following command fails if the
tool is missing. The other checks also run on systems without TeX.

```sh
BAREN_REQUIRE_PDFTEX=1 python3 -B -m unittest discover -s Tools -p test_tex_package_bundle.py
```

The real-module tests in `Web/test_wasi.cjs` require `BAREN_WASM` and are skipped when it is unset.
Run them against the release WASI build to check startup memory and compilation:

```sh
sh Tools/build_wasm.sh && BAREN_WASM=.build/browser/baren.wasm node --test Web/test_wasi.cjs
```

The other host tests cover byte-oriented input/output, bounds, and clock behavior without compiling a module.

## Resource generators

Resource files are checked in so that ordinary builds do not need a font toolchain or network access. Generators consume separately supplied upstream files. Read the relevant notice and the script's arguments before regenerating assets; keep its source hashes and font naming requirements intact.

| Generator | Resource family |
| --- | --- |
| `build_metrics.py` | Baren's small ASCII metrics derived from Computer Modern Unicode. |
| `build_cm_glyph_assets.py` | Computer Modern and AMS outline display assets. |
| `build_companion_assets.py`, `build_companion_dvi_headers.py` | EC Text Companion metrics, display glyphs, and DVI headers. |
| `build_ec_text.py` | EC T1 text metrics and display glyphs. |
| `build_latin_modern.py` | Latin Modern metrics and renamed display fonts. |
| `build_psnfss_palatino.py` | T1 Palatino metrics and explicitly named Pagella display derivatives. |
| `build_psnfss_times.py` | PSNFSS Times display assets and optional locally prepared outlines. |
| `build_psnfss_courier.py`, `build_psnfss_helvetica.py`, `build_psnfss_companion.py` | OT1, T1 and TS1 PSNFSS metrics with renamed TeX Gyre display derivatives. |
| `build_psnfss_math_display.py` | A local mathptmx catalog for `--psnfss-math-catalog`. |
| `build_newtx_metrics.py`, `build_newtx_display.py` | Derived NewTX metrics and a local catalog for `--newtx-catalog`. |
| `build_dvips_display.py` | Display faces for the explicit `phvb` and `ptmb` selectors. |
| `build_bbm.py` | BBM metrics and traced display outlines. |
| `build_pdf_vector_fonts.py` | Figure label outlines derived from TeX Gyre designs. |
| `build_japanese_display.py` | Renamed Harano Aji subsets for horizontal Japanese text. |
| `build_ptex_metrics.py`, `build_jlreq_metrics.py`, `build_uptex_tables.py` | Japanese font measurements and character tables. |
| `build_utf8_input_format.py` | LaTeX UTF-8 input definitions with pinned source hashes. |
| `generate_unicode_case_tables.py` | Unicode 16.0.0 case data for the implemented expl3 behavior. |

`companion_display.py` and `cork_encoding.py` are shared implementation helpers. Font regeneration uses tools such as FontTools with Brotli support for WOFF2, METAFONT, and TeX utilities depending on the resource family; each generator specifies the actual inputs it needs. The complete original EC distribution in `Notices/EC` and `Sources/BarenCore/Resources` is a redistribution requirement, not a build cache.

## Embedded Core resource checks

Run `python3 Tools/generate_packed_resources.py --check` to verify every original Core resource against `Notices/MANIFEST-CoreResources.json` and check the generated Swift representation. Generation preserves the original font, metric, and mapping bytes and their component licenses. `python3 -m unittest discover -s Tools` includes an independent Base64 decoding comparison and rejection of changed original bytes.

The optional compatibility tools `verify_expl_x_variants.py`, `verify_expl_immediate_output.py`, and `verify_pdf_glyph_unicode.py` compare a supplied `--cli` and optional `--wasm` with a fixed original TeX Live tree. The glyph comparison additionally requires `pypdf`. Read each tool's `--help` for its inputs; missing or changed original dependencies are not compatibility passes.

The comma-list and option-processing comparisons are `verify_expl_clist_clear.py`, `verify_expl_cs_equality.py`, `verify_expl_clist_mutations.py`, `verify_expl_key_queries.py`, and `verify_expl_key_options.py`. They use frozen original-engine observations and distinguish accepted inputs, original-valid unsupported inputs, and inputs rejected by both engines. The option comparison reads the pinned, unmodified `l3keys2e` package. These tools accept `--cli`, an optional `--wasm`, and `--texmf-dist`; use `--keep` to retain their detailed output.

The same interface is used by `verify_expl_cs_free.py`, `verify_expl_int_assignment.py`, `verify_expl_string_assignment.py`, `verify_expl_integer_functions.py`, `verify_expl_bool_lazy.py`, `verify_expl_no_value_predicate.py`, and `verify_expl_protected_values.py`. Each reports its bounded comparison scope. `verify_expl_message_errors.py` checks error interpolation; `verify_expl_message_warnings.py` also verifies continuation and canonical warning text, separately from terminal-width wrapping.

`verify_lipsum_package.py` uses the same command-line interface to compile one unchanged document containing `\lipsum[1]`. It checks the pinned original package and data files, complete paragraph letters, classic DVI geometry, auxiliary convergence, and optional native/Wasm equality separately. It does not infer support for other paragraph ranges, sentence selection, arbitrary package options, or PDF output.

`verify_empty_catalog_put.py` compares the fixed empty Catalog PUT inputs against original pdfTeX, dvips and Ghostscript. It checks shipped box events and page numbers, physical DVI geometry, reconstructed declarations in Baren's emitted DVI, and the resulting PDF Catalog. The original direct-PDF profile's ignored-special behavior is checked separately. Supply `--cli`, `--texmf-dist`, optional `--wasm`, and a fresh `--keep` directory; `--driver-dist` selects the pinned additional dvips prologs. The tool requires `pypdf`, `dvips` and `ps2pdf`. The comparator also checks literal language and display-title preferences. Other dictionary entries, other objects and general PostScript retain explicit boundaries even when the original driver accepts them. These observations do not establish fresh WebKit printing or application acceptance.

`verify_last_node_type.py` uses the same `--cli`, `--texmf-dist`, optional `--wasm`, and `--keep` interface for finite vertical-list observations. It compares frozen original trace values and physical DVI independently, then checks optional Native/Wasm document and auxiliary equality. The fixture notes distinguish supported node observations from horizontal, math and custom-output boundaries.

`verify_graphics_scale.py` accepts `--cli`, `--texmf-dist`, optional `--wasm` and a fresh `--keep` directory. It checks the live graphics driver against original TeX scale and rotation scopes, exact rational geometry, box traces, nominal ink, re-exported DVI and explicit stops. See the [scale fixtures](../Tests/Fixtures/graphics-scale/README.md).

`verify_graphics_rotation.py` compares the fixed quarter-turn fixtures with original box-dimension traces, glyph origins and directions, rule rectangles and paint order. It accepts the same compiler and reference arguments. Exact integer DVI agreement is separate from the observed driver-dependent PDF rounding and from fresh WebKit printing; consult the fixture notes before interpreting a successful report.

`verify_postscript_black.py` compares the bounded raw black instruction against original dvips color-stack and page behavior, and separately against pdfTeX's direct-PDF no-effect behavior. It checks exact DVI placement, glyph/rule ink in independently printed PDFs, HTML data, normalized DVI and optional Native/Wasm equality. Supply `--cli`, `--texmf-dist`, `--driver-dist` and optional `--wasm`/`--keep`; PyMuPDF is required. Its frozen original format uses the stable profile path `/tmp/baren-reference/039/profile`; the [fixture notes](../Tests/Fixtures/postscript-black/README.md) give a read-only `bwrap` invocation and explain the active-PGF, rotation, Japanese-profile and numeric-grammar boundaries.

`verify_pgf_text_box.py` checks the complete translation-only `pgfs`/`pgfr` text-box protocol against original DVI layout and actual dvips/Ghostscript painting. It verifies physical glyph/rule/path ink and order, exact Page IR/SVG agreement, saved-position messages, resolved vector DVI export, its printed dvips result and optional Native/Wasm equality. It uses the same fixed profile namespace and arguments as the raw-black comparison. See its [fixture notes](../Tests/Fixtures/pgf-text-box/README.md) for the 0.02 bp PDF device tolerance and the explicit transform, clipping, navigation and protocol boundaries.

`observe_landscape_output.py` rechecks seven fixed `lscape` inputs in original pdfTeX DVI and direct PDF modes. It records output-helper order, void versus real empty boxes, body/folio directions and geometry. Supply `--texmf-dist` and optionally a fresh `--keep` directory. This is an original-engine oracle with pinned dependencies, not a Baren landscape acceptance test; the current native column diagnostic remains explicit.

`verify_native_outer_box.py` compares typed outer hbox/vbox/vtop contributions with pinned original traces and DVI. It accepts `--cli`, `--texmf-dist`, optional `--wasm`, `--keep`, and `--latex-engine latex|pdflatex`. The `latex` profile additionally reexports actual DVI and compares it at zero sp. Reader coverage and remaining output boundaries are documented in `Tests/Fixtures/native-outer-box/README.md`.
