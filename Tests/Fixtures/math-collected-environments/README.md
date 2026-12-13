# Body collectors and environment groups

A collector can consume the tokens for `\end`, check the name and close its own group before returning to its caller. The tests record the current environment, the replacement text of a local macro, aftergroup tokens and hooks. The ordinary nested control uses the usual closing path. The last example uses the original AMS split collector inside an unnumbered equation.

Run `Tools/verify_math_collected_environments.py` with the fixed TeX tree, a release CLI and its Wasm module. Check both profiles against the original DVI and the ordered `SYM=` messages.
