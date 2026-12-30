# Experimental definition archives

A `FormatProject` can load one ordered set of definitions and compile several
documents with it. Each pass installs the definitions into a new engine job.
Labels, counters, opened files, assignments in the body and pages never flow
from one document to the next.

This is a package-only experiment. The CLI and the Swift and WebAssembly
client interfaces do not accept archives. Baren does not read TeX Live
`.fmt` files or run a general initialization script.

## Preparing a project

Supply one to 32 canonical, distinct project paths, up to 64 KiB of text in
total. Use the standard, DVI or pdfTeX engine. Up to 512 new ASCII control
words can be defined. The last source must end with `\dump`. For example,

```tex
\protected\def\fmtName#1{[#1]}
\font\fmtFace=cmr10\relax
\def\fmtHeading#1{{\fmtFace\fmtName{#1}}}
\dump
```

This example uses the Computer Modern profile. A declaration can use
`\def`, `\gdef` or a literal physical font name followed by `\relax` at
the design size. Arbitrary commands, file reads, computed font names,
replacement of existing control words and later material are errors.
Commands in a macro body run under the usual checks when expanded.

## Saving and loading

Only a trusted host can supply a saved archive. Give the project an
`Identity` with a stable identifier for the exact implementation, kernel
and embedded resources, a document or project authorization generation,
and optional revision labels for individual inputs. Keep labels stable
when inputs have not changed.

1. Prepare with the current authorized files and no archive. Call
   `archive()` and save its contents and expected digest. Store the digest
   separately in a trusted index. The contents can include private text.
   Use the same access restrictions and retention policy as the project.
2. On the next open, supply the current files, identity and the previously
   saved bytes and digest. Never take an archive or its expected digest
   from a document. A checksum alone cannot establish who made the file.
   Discard both on revocation. Do not supply inaccessible source files.
3. Check `disposition`. A hit is `restored`. A miss is `rebuilt(reason)`
   after preparing from current inputs. Missing or invalid required files
   still cause errors. Cancellation and deadline failures propagate. Cover
   the whole operation with the host budget via `Baren.withTimeLimit`.

The archive is an optimization. If saving fails, the prepared project
can still be used. The host owns storage, quotas and deletion.

## What changes the result

| Change | Action |
| --- | --- |
| Wrong digest, incomplete record or unknown archive revision | Rebuild |
| New implementation, authorization generation or engine | Rebuild |
| Changed order, path, revision label or exact UTF-8 bytes of a declaration source | Rebuild |
| Changed font profile with a font declaration | Rebuild |
| Changed bytes or revision label of a referenced external TFM | Rebuild and resolve the current metrics |
| Edits to a document body or auxiliary data, changes to an unused file | Reuse definitions and compile the document again |
| Font profile change with only macro definitions | Reuse definitions and resolve fonts when the document runs |

Version 1 uses the eight bytes `BarenDF\0` followed by little-endian
32-bit integers, byte tags and length-prefixed UTF-8 strings. It records
input digests, font identifiers, design sizes, external metric digests,
macro flags, parameter text, tokens, spelling and source coordinates.
It does not store external metric files. Each restore resolves the
metrics again and reconstructs the macro indexes. Decoding is bounded
by 2 MiB and 131,072 tokens. This private cache has no cross-version
compatibility guarantee.
