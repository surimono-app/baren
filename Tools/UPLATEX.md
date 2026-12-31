# Comparing two releases of upLaTeX

[Performance measurements](PERFORMANCE.md) · [Experimental tool](measure_jlreq.py)

The final TeX Live 2024 and 2025 snapshots gave the same layout for all ten
horizontal [jlreq examples](../Tests/Fixtures/jlreq-reference.json). For each
release the suite produced 26 pages, 746 glyphs and 8 visible rules. The
largest difference in a measured position was **0 sp**. In this run, going
from 2024 to 2025 changed the median elapsed time by **+10.3%** and the
median CPU time by **+11.5%**. These measurements describe the upstream
programs. See [native benchmarks](PERFORMANCE.md) for Baren timings.

## What changed between releases

| Component | TeX Live 2024 | TeX Live 2025 |
| --- | --- | --- |
| e-upTeX | p4.1.1-u1.30-230214-2.6 | p4.1.2-u2.00-250202-2.6 |
| LaTeX kernel | 2024-11-01 patch level 2 | 2025-11-01 |
| L3 programming layer | 2025-01-18 | 2026-01-19 |
| Selected packages | 21 | 21 |
| Selected archive members | 104 | 102 |

Both jobs use the same 2024-10-04 jlreq class from the 2024 distribution,
the same UTF-8 sources, two passes and the same subset of hyphenation
patterns. Each engine uses its own kernel, format, metrics and support
files. The two releases vary together, so the timings cannot identify a
single cause for the difference.

Every run matched the pinned observations for page count, ordered glyphs
(page, font name, size, slot, coordinates and advance), visible rules
(page, position and dimensions), diagnostic markers and auxiliary content.
The horizontal DVI comparison uses integer scaled points. It also checks
the only expected special, the dvips header at the first page's origin.
It covers neither rendering by a printer driver nor vertical material.

The raw auxiliary files matched across releases in all ten cases. The DVI
bytes changed in all ten. For example, the first fixture selects a font
with number 63 in 2024 and 67 in 2025. This changes the encoding of the
font selection instruction. Comparing font identities and positions avoids
reporting a layout change for that difference. For each release separately,
the DVI and auxiliary bytes were stable across all seven runs.

## Timings

Each row gives seconds for all ten documents and both passes, rounded to
four decimal places. Percentages use unrounded medians. The host was a
shared x86-64 Linux system running Debian 13.7 and Python 3.12.14 on an
Intel Xeon Platinum 8573C. The parent and all child processes were pinned
to one logical CPU. Other builds ran concurrently, so elapsed times include
scheduling delays. Repeat locally before drawing conclusions about speed.

| Trial | Elapsed 2024 | Elapsed 2025 | CPU 2024 | CPU 2025 |
| --- | ---: | ---: | ---: | ---: |
| 1 | 20.3729 | 23.5003 | 15.5853 | 17.7467 |
| 2 | 20.3988 | 21.9537 | 15.8927 | 17.4948 |
| 3 | 20.8890 | 22.5385 | 15.9244 | 17.2660 |
| 4 | 20.0978 | 22.1597 | 15.4108 | 17.2155 |
| 5 | 19.6565 | 22.4481 | 15.5582 | 17.3837 |
| 6 | 20.9802 | 25.8903 | 15.2531 | 17.3455 |
| Median | 20.3858 | 22.4933 | 15.5717 | 17.3646 |

One warm-up covered every source and both engines. Six measured trials
followed. For each document the two releases ran consecutively. The order
switched after each document and reversed on the next trial. Each pair of
passes ran in a fresh directory, with a new process per pass. The second
pass read the first pass's auxiliary file.

Elapsed time runs from just before process creation through the return of
`wait4`. CPU time sums user and system time for the same child. Both
include format loading and writing TeX output files. Archive preparation,
format generation, copying the sources, checking recorder files and
running upDVItype happen outside the measured interval.

## Repeating the comparison

Use Python 3.11 or newer on x86-64 Linux and a temporary directory where
the pinned binaries can run. From the repository root, list the required
archives without running TeX.

```sh
python3 -B Tools/measure_jlreq.py --list-archives
```

For a listed path such as `2024/archive/latex.tar.xz`, obtain
`archive/latex.tar.xz` under the matching
[2024](https://ftp.math.utah.edu/pub/tex/historic/systems/texlive/2024/tlnet-final/)
or [2025](https://ftp.math.utah.edu/pub/tex/historic/systems/texlive/2025/tlnet-final/)
snapshot. Preserve the listed paths beneath a local directory. The
[archive lock](../Tests/Fixtures/jlreq-engines.json) records byte counts,
SHA-256 digests, member names and the identities of each executable,
format and pattern selection. To prepare this lock, we verified each
package size and SHA-512 digest against the TeX Live database after
checking its signed checksum with the TeX Live distribution key
`C78B82D8C79512F79CC0D7C80D5E5D9106BAB6BC`.

The comparison runs offline. It checks each archive before unpacking
selected files in a temporary tree. It disables shell escape and
on-demand font generation and checks TeX's recorded inputs and outputs.
The job clock is fixed at 2025-01-01 00:00 UTC. Use a temporary path
containing only ASCII letters, digits, underscores, periods, slashes
and hyphens. To repeat the sample, select a CPU available to your process
in place of 2.

```sh
ARCHIVES=/path/to/archives
python3 -B Tools/measure_jlreq.py --archives "$ARCHIVES" --trials 0
taskset -c 2 python3 -B Tools/measure_jlreq.py --archives "$ARCHIVES" --trials 6 > comparison.json
```

Zero trials verifies every document once. An even count from 2 through
20 adds balanced timed trials. The JSON includes program and input
digests, engine banners, per-document DVI and auxiliary digests, counts,
elapsed nanoseconds and CPU microseconds. A mismatch in expected output,
an unpinned archive or a change within one release stops the comparison.
Set `BAREN_TEST_JLREQ_ARCHIVES` to the same directory to include the
real distributions in `test_measure_jlreq.py`. For the separate check
of Baren's native and Wasm output against the
same fixtures, see [verify_jlreq.py](verify_jlreq.py).
