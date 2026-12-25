# Use BarenCore from another Swift package

`ReaderCheck` compiles a supported manuscript with a reader layout and writes page JSON to standard output. It depends on the local `BarenCore` package product and exercises only its public API.

From the repository root:

```sh
swift run --build-system native --package-path Examples/sdk-client -c release ReaderCheck \
  Examples/minimal/main.tex Examples/reader-layout/a6.json
```

The example first runs a separate job with a short time limit. It then compiles the requested manuscript in the same process, checking that the earlier timeout does not corrupt subsequent compilation state. The selected paper, four margins, and text scale are passed together as a `ReaderPageLayout`.

The example is a Swift 6 package. It does not fetch any remote package dependencies. More complete preview lifecycle and cache handling are demonstrated in [reader-session-sdk](../reader-session-sdk/README.md).

## Try a pinned revision

Create an empty folder and use the following `Package.swift`. The revision
pins a development snapshot of Baren. Keep it and the generated
`Package.resolved` with the client so another build selects the same sources.
An initial checkout needs network access. The sample document uses the
bundled class and needs no external TeX tree.

```swift
// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "FirstPages",
    platforms: [.macOS("15.0")],
    dependencies: [
        .package(url: "https://github.com/surimono-app/baren.git",
                 revision: "e0ed526df902911fe48b9d3adb9abb4d6d05e7a1")
    ],
    targets: [
        .executableTarget(name: "FirstPages", dependencies: [
            .product(name: "BarenCore", package: "baren")
        ])
    ]
)
```

Save the next example as `Sources/FirstPages/main.swift`. The first page
refers to a label on the second. Check the reference state before saving.

```swift
import BarenCore
import Foundation

let source = #"""
\documentclass{baren}
\begin{document}
See page \pageref{next}.
\newpage
\section{Second page}\label{next}Here it is.
\end{document}
"""#
do {
    let job = try Baren.withTimeLimit(milliseconds: 30_000) {
        try Baren.compileProject(entry: "main.tex", files: ["main.tex": source])
    }
    let aux = job.auxiliary
    guard aux.status == .singlePass || aux.status == .stable,
          aux.unresolved.isEmpty,
          job.document.dviHyperrefLinks?.contains(where: { $0.unresolved == true }) != true,
          !job.document.pages.contains(where: { $0.runs.contains(where: { $0.unresolvedLink == true }) })
    else {
        throw BarenError("References need attention")
    }
    let pages = try Baren.json(job.document)
    try pages.write(to: URL(fileURLWithPath: "pages.json"), options: .withoutOverwriting)
    print(job.document.pages.count, "pages in", aux.passes, "passes")
} catch {
    FileHandle.standardError.write(Data("FirstPages: \(error)\n".utf8))
    exit(1)
}
```

Run `swift run -c release FirstPages` from the new folder. It prints the
page and pass counts and writes `pages.json` there. It refuses to overwrite
an existing file. Use a fresh folder or choose a different output name
when repeating the example. An application should also surface messages
and paper warnings, cancel superseded jobs and check that the result
belongs to the latest edit before exporting. See the
[compatibility and migration guide](../../Tools/COMPATIBILITY.md).

The package also provides `BarenParagraph` for applications that only
need paragraph layout. For that use case, depend on
`.product(name: "BarenParagraph", package: "baren")` and import
`BarenParagraph` in the client. Except for
`BarenTimeLimitError`, its declarations are
[experimental](../../Tools/COMPATIBILITY.md#experimental-declarations) and can
change in a minor release.
