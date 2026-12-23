# Browser editor

The title and source download identify the Baren source tree used to build this page. Loading a different Wasm module in the editor leaves the bundled sources and their version unchanged.

The editor runs Baren's WebAssembly command in a browser worker and renders its page data with the same bundled renderer and fonts used by the native HTML output. It supports editable multi-file projects, cancellation, JSON import/export, paper size, four margins, integer text scaling from 80% through 200%, auxiliary outputs, and browser printing.

## Preview and output

Editing a source or the Reader settings cancels an active job. The previous
pages can remain on screen while you work. Replacing the Wasm module also
cancels the active Swift job and invalidates the previous output, even
if the selected file exceeds 128 MiB or fails to load. Choose a valid
module and compile again.

In Swift mode, wait for a current build with stable or single-pass reference
status. Missing references, unresolved link destinations, a reference cycle,
the pass limit or a module without recognized status leave a preview only.
Compile again after resolving the problem. Printing, page JSON and auxiliary
output require a current, resolved result. The browser print stylesheet hides
stale or provisional pages. You can still save your editable project with
valid Reader settings. The local reference server returns a DVI document
without a reference status. Studio keeps that mode available and honors
any unresolved links or reference problems reported by the server.

## Build and open

Use Python 3.10 or later and a Wasm module compiled from this source revision:

```sh
bash Tools/build_wasm.sh
python3 Tools/build_playground.py --wasm .build/browser/baren.wasm
```

Open `.build/browser/Baren-Playground.html` directly in a modern browser with WebAssembly, Worker, and gzip `DecompressionStream` support. The generated page contains its runtime, fonts, examples, module, and notices. It does not fetch a compiler or submit the manuscript to a remote service. The raw `editor.html` file is a build template and cannot run by itself.

Omit `--wasm` to build a page that displays the included reference samples and accepts a module through **Open Wasm**. Use `-o /path/to/editor.html` to choose another output location. The builder requires no third-party Python package.

The reference samples are fixed DVI observations at two text widths. Live Swift compilation and these precomposed samples are separate modes. Japanese text in examples is intentional compiler input. A supported example does not imply compatibility with every package or engine.

## Project size

The Swift/Wasm editor accepts up to 256 files of 1 MiB each. Sources, font metrics and ordinary assets share an 8 MiB budget. Binary PNG files with a PNG header and end marker have a separate 8 MiB budget. The JSON envelope allows 24 MiB including Base64 encoding and metadata. Supply PNG, PDF and TFM assets in `byteFiles`. Importing a file does not guarantee that its contents can be typeset.

The compiler counts repeated PNG metadata queries and image scans separately, up to 8 MiB for each per pass. Reading an image as TeX input uses the ordinary budget. Images never raise the interpreter step limit.

## Switching files

Open a project JSON with **Open project**. The entry file comes first in the source panel. Up to six files have individual buttons. Larger projects use a single **Project file** menu so package files leave room for the source. Switching files retains edits. Sources stored as original bytes stay read-only.

## WASI request compatibility

The command accepts one UTF-8 JSON object on standard input. Existing projects
without a protocol version use version 1. An explicit `protocolVersion` must
be the number `1`. The request protocol is separate from the page format
and the version of the Swift package.

| Request | Selector | Successful payload |
| --- | --- | --- |
| Typeset | omit `operation`, use `null`, or use `"compileProject"` | `document` and `auxiliary` |
| Write classic DVI | `"classicDVI"` | `dvi` (base64) |
| Inspect expansion | `"inspectExpansion"` | `inspection` |
| Look up a TeX file | `"lookupPackage"` with `path` and an optional `catalog` | `packageLookup` |
| List known packages | `"listPackages"` with an optional `catalog` | `packageInventory` |
| Replay a stop | provide `replayStop` and omit `operation` | diagnostic only |

For example, `{"protocolVersion":1,"entry":"a.tex","files":{"a.tex":"A\\end"}}`
requests ordinary typesetting. Check `ok` on the response before reading any
payload. A normal diagnostic has `ok: false` and an `error` string. A successful
WASI process exit alone does not imply a successful compilation.

Older builds could treat an unknown operation as ordinary typesetting.
Version 1 readers reject unknown operations and unsupported protocol versions.
The two package requests reject project files and never fetch anything.
Use one selector or omit it and call the corresponding JavaScript helper.
The helpers reject mismatched selectors before launching the module.
Studio imports editable typesetting projects only. Keep other operations in
their original request files and run them through the command or the host API.

The JavaScript host checks that a regular response contains a version 1 page
document with units `sp` and a pages array. Readers can ignore additive metadata.
Check any new feature that changes interpretation before using it. A new request
version or page format requires a compatible reader.

## Optional local reference compiler

The editor probes a reference service only when opened on a loopback HTTP host. `Tools/serve_playground.py --help` describes how to select the generated HTML and explicitly enable local TeX reference compilation. This mode sends the manuscript to the local TeX process and requires TeX Live. Browser-only Swift compilation does not require a server or TeX installation.

## Corresponding source and licenses

When a module is embedded, the page includes a downloadable source ZIP. `Tools/source-manifest.json` records the exact public files, modes, byte counts, and SHA-256 values used for that ZIP. `compiler_source.py` reads only these entries and rejects changed bytes or symbolic links; it never traverses the surrounding workspace. The source ZIP can be rebuilt from a source download without Git.

After changing public sources, review and stage the intended files, then update and commit the manifest together with the changes:

```sh
git add <reviewed-public-files>
python3 Tools/compiler_source.py --refresh-manifest
git add Tools/source-manifest.json
python3 Tools/compiler_source.py --check
```

The manifest includes itself in the archive without a recursive self-hash. Unlisted local files and Git metadata are excluded. The source manifest is a release inventory, not a substitute for reviewing files before publication.

Preserve the included licenses and original distribution archives when redistributing HTML. Font, LaTeX-derived, and WebAssembly runtime components retain the licenses described in `THIRD_PARTY_NOTICES.md` and `Notices`. The MIT license applies to original Baren code unless otherwise noted.
