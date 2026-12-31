# Measuring native performance

For an upstream baseline, see [Comparing two releases of upLaTeX](UPLATEX.md).
It covers the same ten horizontal jlreq documents on TeX Live 2024 and 2025.

Choose the quantity you want to compare. All commands below run from the repository root. The example projects use the bundled fonts and need no TeX installation.

```sh
swift build --build-system native -c release --product baren
CLI=.build/release/baren
"$CLI" bench Examples/references/main.tex --iterations 10
python3 Tools/measure_build.py --cli "$CLI" --sample references --runs 5
```

## Repeated typesetting

`bench` runs three warmups, then starts a fresh TeX job for each sample in the same process. It checks the page JSON for equality, including the warmups. It reports the engine and layout times in milliseconds, summed over the passes of each job. The total is the sum for that job. The p50 and p95 use nearest ranks. Loading the CLI, serializing and saving the document, displaying pages, and preparing a print preview are outside these intervals.

Record the page count and work counters. Investigate any change in pass count. To check convergence and unresolved references, run `build` and inspect `current/auxiliary.json` in its output directory. The `bench` report omits the auxiliary status and unresolved keys. The counters describe the first job. Check `operationCountsIdentical` before applying them to all samples.

## From launch to saved output

`measure_build.py` needs Python 3.10 or later on macOS or Linux. It uses a fresh process and empty output directory for each run. Each build can take up to five passes with a 30-second compiler deadline. The tool also stops a child that has not exited within 90 seconds of launch, including time spent saving files. The measurement includes process launch, typesetting, saving page JSON, auxiliary data and browser HTML, and process exit. It excludes subsequent checks, browser rendering and printing. OS file caches can be warm.

| Sample | Pages | Input |
| --- | ---: | --- |
| `minimal` | 1 | [Text and a fraction](../Examples/minimal/main.tex) |
| `references` | 2 | [Cross-references and a link](../Examples/references/main.tex) |
| `hundred` | 100 | Generated short paragraphs with fractions and explicit page breaks |

The synthetic example exercises page output. It does not reproduce the cost of a hundred pages of dense mathematics or graphics.

To compare two checkouts, keep each executable beside its SwiftPM resource directories. The script checks for both the BarenCLI and BarenHTMLAssets resources. Build both with the same toolchain and optimization flags. Record `git rev-parse HEAD`, `git status --short`, `swift --version`, and the build commands for both. Use an otherwise idle machine.

```sh
python3 Tools/measure_build.py --baseline ../baseline/.build/release/baren \
  --cli "$CLI" --sample hundred --runs 5 > comparison.json
```

The tool reverses the order on alternate trials. It rejects a failed build, an unexpected page count, unresolved references, incomplete convergence, or different bytes in pages, auxiliary output, HTML or stderr. This is a comparison for changes intended to preserve these outputs. Inspect any differences separately. Equal bytes alone do not establish fidelity to TeX.

The report includes input, binary and adjacent resource hashes, individual trials and per-binary medians. `wallNS` measures elapsed nanoseconds. `cpuUS` adds user and system CPU microseconds. CPU time can exceed elapsed time during parallel page encoding. `peakRSSBytes` is the high-water mark for that process. The tool uses [wait4](https://docs.python.org/3/library/os.html#os.wait4) and normalizes [Linux KiB](https://man7.org/linux/man-pages/man2/getrusage.2.html) and [macOS bytes](https://github.com/apple-oss-distributions/xnu/blob/main/bsd/kern/kern_resource.c). Every trial also launches the system `true` command by the same route outside the timed build. Check `controlPeakRSSBytes` because a child process can inherit a high-water mark from the measurement program at launch. Treat any reading close to the control as inconclusive. The tool keeps the full peak. On the Linux system used in development, retaining another 32 MiB in the parent increased the control's peak by approximately 32 MiB. In the same experiment on macOS the control stayed at 1.1 MiB. Peak RSS includes resident allocator pages and shared mappings. It cannot tell you how much memory the document still owns after closing it.

### Example run

These medians came from five runs per sample on an Apple M5 Pro running macOS 27.2.1, with the [#726 CLI](https://github.com/surimono-app/baren/pull/726) and the [#725 baseline](https://github.com/surimono-app/baren/pull/725) alternating. Both used Apple Swift 6.4.4 Release with whole-module optimization disabled (`-Xswiftc -no-whole-module-optimization -Xswiftc -gnone`). The numbers below are for #726. Repeated output bytes matched across the two executables for each sample.

| Sample | Passes | Launch to exit | CPU | Peak RSS |
| --- | ---: | ---: | ---: | ---: |
| Minimal | 1 | 105.1 ms | 100.9 ms | 31.1 MiB |
| References | 2 | 106.4 ms | 102.2 ms | 28.7 MiB |
| Hundred | 1 | 125.3 ms | 127.1 ms | 32.4 MiB |

## Interpreting longer workloads

A development measurement on an Apple M5 Pro compared a Release build at [#717](https://github.com/surimono-app/baren/pull/717) with pdfLaTeX on [arXiv 2406.00778v1](https://arxiv.org/abs/2406.00778v1). Both used three passes for 26 pages. Medians of three runs on the same machine were 5.582 seconds through PDF for pdfLaTeX, 10.103 seconds to finish typesetting for Baren and 11.424 seconds through JSON and HTML for Baren. The outputs and startup costs differ. Baren had not reached pdfLaTeX speed in this test. These are historical measurements of that build, separate from the bundled samples.

For an application, measure cold compilation, unchanged reopens, edits, first visible page, all pages ready and print preparation separately. Track document identity, permissions, actual dependency bytes, paper and margins, text scale and cache policy. Compare every final result with a fresh uncached compilation, including positions, links, warnings and auxiliary files. A reused result must still reflect the current inputs and permissions. Record the Wasm module's linear memory separately from browser or Node memory.
