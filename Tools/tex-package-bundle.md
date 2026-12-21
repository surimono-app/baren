# LaTeX classes and AMS inputs for Baren

This local bundle uses the [LaTeX2e 2024-11-01 PL2 tag](https://github.com/latex3/latex2e/tree/release-2024-11-01-PL2).
It contains 19 generated TeX inputs in a texmf tree and a version 1 package
catalog. The catalog records the SHA-256 of each unmodified file. Versions
identify the source release. Individual class and package dates in the files
can differ from the date of that release.

## Create and check a bundle

From a Baren source checkout with Python 3 and pdfTeX available, choose a
new directory under an existing parent. The generator uses iniTeX with shell
escape disabled. It extracts the original release into a temporary directory,
runs the base and AMS installers and checks every generated file before
writing the new directory. It never downloads anything.

```sh
python3 -B Tools/build_tex_package_bundle.py ./latex-inputs
python3 -B Tools/build_tex_package_bundle.py --check ./latex-inputs
```

Checking uses Python, the source archive and trusted catalog in the Baren checkout. It works
without pdfTeX. It rejects missing, altered, linked or extra files. Keep the
directory read-only during use. To update it, build into a different directory
and review the documents using the previous version before switching them.
If a write is interrupted, discard the unfinished copy or choose a fresh
directory. The verifier checks the entire directory, including the notices.

## Use it offline

With the verified directory and a Baren CLI, try a self-contained document
in a new project folder. These commands require no TeX installation.

```sh
baren list-packages --catalog ./latex-inputs/catalog.json
baren lookup-package amsmath.sty --catalog ./latex-inputs/catalog.json
mkdir paper && printf '%s\n' '\documentclass[11pt]{article}' '\usepackage{amsmath}' \
  '\begin{document}The sum is \(x+y\).\end{document}' > paper/main.tex
baren build paper/main.tex --texmf ./latex-inputs/texmf --latex-engine latex \
  --font-profile computer-modern --emit json,dvi -o ./paper-output
```

The CLI `--texmf` option supplies a search tree. It does not enforce a
document lock or verify a catalog at compile time. Avoid conflicting local
files in that example. For a host that tracks exact sources and detects
mixed editions, decode `catalog.json` as a `TeXPackageCatalog` and use
`TeXPackageResolver`. Supply the corresponding file from
`texmf/tex/latex/base/` or `texmf/tex/latex/amsmath/` when the resolver
requests it. Preserve the user's approved project scope. For Wasm, pass
the decoded catalog to `BarenWASI.listPackages` or
`BarenWASI.lookupPackage` and supply approved input bytes separately.
Looking up a package never downloads or installs it.

## Scope and version selection

- `latex-classes` groups article, book, report, letter, the six size files,
  fleqn and leqno. The four classes share size or equation options.
- `amsmath` groups amsmath, amstext, amsbsy, amsopn, amsgen, amscd and
  amsxtra. The intra-package dependencies stay together.

Each group is a single edition. The built-in four-file article catalog
keeps its original identity. Continue to supply that catalog and its four
original files to documents locked against it. The larger catalog has its
own version, location and manifest digest. The built-in version follows
the article class date. The larger set follows the release of the entire
source tree. If both are registered, select the exact class ID for the
document. The resolver rejects an ambiguous choice, even for a file whose
bytes are identical. Never silently change a lock.

The catalog describes available files. Feature coverage still depends on
the compiler. Examples with a commutative diagram using leaders or the
letter first-page footer can stop with an unsupported operation. Historical
LaTeX rollback versions, fonts, additional packages and a complete LaTeX
format are outside this bundle.

## Original work and notices

The full upstream source tag is preserved byte for byte in
`Notices/latex2e-original-2024-11-01-PL2.zip`. The tag resolves to
`08926fa6af2c978cbd19f14597252877619f6338` in the archive.
Its SHA-256 is `51a62e5a4f088d8f6ff83a0343ce8e575446493b27a3e6eecd92820d582197d3`.
The original copyright notices and [LPPL 1.3c or later](https://www.latex-project.org/lppl/lppl-1-3c/)
terms of the LaTeX Project, American Mathematical Society and individual
authors apply to their respective files. The generated headers retain their
specific terms and source references.

The archive includes `base/legal.txt`, `base/lppl.txt`, `base/manifest.txt`,
`required/amsmath/README.md` and `required/amsmath/manifest.txt`.
The generator also places unmodified copies of those five files in `Notices/`.
Keep the source archive and these notices with the generated files.
The source tag differs from a prepared CTAN distribution containing generated
manuals. This build is for local use. Verify distribution completeness,
including the LaTeX base system and the applicable manifests, before shipping.
