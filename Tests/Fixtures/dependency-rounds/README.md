# Dependency and auxiliary-file rounds

These original test manuscripts exercise a section declared in another file, a bibliography citation, and an index entry. The manuscript and index style were written for this test.

The input sequence is format initialization, a first LaTeX pass, bibliography and index generation, and subsequent LaTeX passes that resolve the section and citation references. The expected final references are section 1 and citation [1]. Auxiliary files become stable only after the required later pass.

Original TeX distribution files and external reference executables are separate inputs; they are not replaced by these small test classes. When recording a new reference, preserve the exact upstream versions and input bytes, distinguish files carried from a previous pass from files rewritten during the current pass, and compare the resulting auxiliary output before changing expectations.
