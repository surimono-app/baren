# Direct typewriter body font acquisition

Packages may wrap `try@load@fontshape` and expect the wrapper to run only when NFSS acquires a new textual font key. Numerically equal sizes such as `9` and `9.00` are separate keys. A global font definition survives the local group that requested it; the loader's local definitions do not.

The finite body adapter handles non-Japanese `OT1/cmtt/m/n` requests with direct typewriter physical font declarations and the kernel family setup. It stores completed acquisitions as TeX font meanings and runs a changed public loader on the ordinary input stack inside the acquisition group. After local restoration and `aftergroup`, it selects the acquired font and retains the existing order of the selection hook, size update and encoding update.

A new key resolves the current shape declaration without using the descriptor/numeric-size cache. Consequently, redeclaring a shape preserves a previously acquired `9` font while a new `9.00` key uses the new declaration. Unchanged selections retain the established resolver and are recorded for later body cache hits. Arbitrary existing custom setups do not enter the new callback path.

Standard output still rejects changed public loaders. It may reuse an already acquired font meaning after checking that the final normal-size instance matches the saved physical output font. This does not enable new output callbacks or arbitrary font-cache macros.

## Boundaries

The native extraction continuation is private to ordinary execution. Loader-tail lookahead, macro arguments, numeric or definition scanning, and aftergroup lookahead cannot consume or inspect it. These cases fail before observing a token which would differ from the original extraction program. The same boundary applies inside boxes. Inspecting `currentiflevel`, `currentiftype` or `currentifbranch` during acquisition is also rejected: the native adapter does not interpret the internal `pickup@font` conditional. Callback completion must retain the caller's conditional stack.

Changed loaders combined with series/shape adjustment, substitution or size functions, request changes, pending assignment, nonzero `globaldefs`, reentrant selection and altered internal continuations remain explicit errors. Omitted extraction helpers must retain their kernel meanings, including after the loader returns. The live family, shape and adjustment programs must match their declaration metadata; a local wrapper cannot disappear when the acquisition group closes. Changing a shared roman/sans physical font or introducing different hyphen policies for sizes sharing one physical name is rejected. The original roman redeclaration fixture is retained as a boundary; the successful redeclaration uses typewriter fonts throughout. Document initialization, general font families and the original four complete acquisition probes are separate work. Corpus 034 is not accepted by this change.

`Tests/Fixtures/nfss-body-acquisition` contains eight success fixtures and sixteen valid-original boundary inputs. Their original observations include full DVI records and pinned metric hashes. `Tools/verify_nfss_body_acquisition.py` compares trace order, exact DVI geometry, Native/Wasm output and full boundary diagnostics. These frozen original observations alone do not assert that a candidate passed.
