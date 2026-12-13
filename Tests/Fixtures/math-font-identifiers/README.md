# Math font identifiers

The fixtures read the three math font registers with `\the` before and after math setup. They retain a selector across a redefinition of its printed name, compare unassigned families with the null font, re-expand the frozen token, and measure text boxes. These are Computer Modern physical text fonts. Non-text math faces without a corresponding physical selector remain explicit errors.

Use `Tools/verify_math_font_identifiers.py` to check Native and Wasm against the pinned `SYM=` traces and DVI geometry in both engine profiles. The Swift tests also require an error if a font token is used as a definition target or as a character in a control sequence name.
