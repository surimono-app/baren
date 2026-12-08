# Alignment templates that inspect their entries

An ordinary `halign` template can read an entry's first token with `futurelet`
before its continuation opens implicit groups or boxes. Its column and row
terminators still belong to that entry. Counting executed groups at the first
read loses those terminators when the continuation opens another group.

Primitive alignments now track explicit input braces. Reading a brace, even
through a scanner such as `let`, changes that count; backing up the same token
undoes its contribution. Implicit `bgroup` and `egroup` meanings retain their
ordinary group behavior without changing the input-brace count. Each nested
alignment owns its own entry state. A row-ending macro may inspect the final
closing brace, back it up, and supply `cr` before the brace is executed.

The end of a template also checks that the actual entry group is ready to close.
It cannot silently close an extra box left open by the input. The rejected
fixtures include explicit/implicit brace mismatches and an alignment tab inside
an unclosed box. A macro argument cannot consume or return the private end
marker, and a cell cannot finish unless that marker actually executed. Merely
closing the same groups with later input braces does not complete the template.

The 44 frozen original pdfTeX observations separate 35 supported successful
inputs, eight malformed inputs rejected by the original, and one original-valid
input retained as an explicit unsupported boundary. They contain dimensions, local
assignment traces and rejected malformed inputs. `Tools/verify_primitive_alignment_prefix.py`
replays them, compares successful physical DVI output in exact scaled points,
and optionally compares complete Native/Wasm documents and auxiliary output.
The family includes empty cells, repeated templates, nested alignments, aliased
tabs, braces consumed by `let`, and both shared and materialized macro arguments.
Fresh replacement input is separate from unread lookahead, including repeated
stored token lists and the opening brace reinserted by a hash-brace macro.
The original-valid case that inspects the private end marker itself with
`futurelet` remains an explicit unsupported boundary; the marker is not given
the user-visible meaning of `egroup`. General spanning entries and arbitrary
output-routine material are also outside this family.

Character-code constants consume an explicit brace without retaining its
alignment-state contribution. TeX section 442 cancels that contribution before
expanding the optional-space lookahead. Otherwise the kernel's `eqnarray` row
macro can prematurely finish its entry when the following row starts with `&`.
The additional inputs cover both brace directions, control symbols and aliases,
non-brace characters with brace categories, literal braces with category 12,
closing-group lookahead, repeated macro input, nested alignments, and empty or
nonempty first cells after ordinary and starred row endings. The previous 33
original observations remain unchanged.

Mount the fixed original profile at `/tmp/baren-reference/039/profile` inside a
private namespace before running the verifier. `expected.json` fixes that path,
the format digest, original executable and relevant class, kernel and font
inputs. Keep the product and reference inputs read-only and write observations
to a separate directory.
