# Original LaTeX3 backend source

`Tests/Fixtures/expl-color-initialization/l3backend-dvips.def` is an unchanged generated file from l3backend 2024-05-08. Its original copyright and LPPL notice remain in its header. It is not covered by Baren's MIT license.

The archive `latex3-original-2024-05-08.zip` is the complete, unchanged upstream repository source snapshot for the same tag. It includes the original l3backend source bundle and accompanying repository files. It is a **complete upstream source snapshot, not the CTAN binary package**; generated backend files and compiled documentation are build products and are not necessarily included in this source archive.

- Upstream: <https://github.com/latex3/latex3/tree/2024-05-08/l3backend>
- Original archive: <https://github.com/latex3/latex3/archive/refs/tags/2024-05-08.zip>
- Archive SHA-256: `0c8eec45870d9d0116a30cf5927f0ef9b663af23bf06bd0202861989758b3ea4`
- Original copyright: The LaTeX Project; see the original file headers.
- License: LaTeX Project Public License 1.3c or later; see [LPPL-1.3c.tex](../LPPL-1.3c.tex).

To generate the backend files, extract the archive, enter its `l3backend` directory, and run `tex l3backend.ins` with a configured TeX installation. The upstream `l3backend.ins` and `build.lua` define the source and generated file sets. Baren's fixture was checked against a fresh generation from these sources and matched byte for byte:

```text
SHA-256  3ffeb954071101c10422995800913dec324c06acc25f1d151bf56d849f1ad511
Bytes    35454
File     l3backend-dvips.def
```

Baren uses the original backend as a reference input and maintains the surrounding test harness and its own ported definitions. Baren does not claim to maintain or replace the upstream backend. Keep the complete original source archive and its notices with this fixture when redistributing this source tree.
