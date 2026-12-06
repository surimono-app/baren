import BarenCore
import Foundation

// Exercise the public API in a fresh process before the shared LaTeX format
// has been initialized. A short first job must not affect a later document.
let start = CommandLine.arguments
guard start.count == 3 else { throw BarenError("Expected a source .tex and reader-layout JSON") }
let input = URL(fileURLWithPath: start[1])
let frame = try JSONDecoder().decode(ReaderPageLayout.self, from: Data(contentsOf: URL(fileURLWithPath: start[2])))
let first = #"\newcount\pos\def\step{\advance\pos1 \ifnum\pos<15000 \expandafter\step\fi}\step"#
do {
    _ = try Baren.withTimeLimit(milliseconds: 1) {
        try Baren.compile(entry: "first.tex", files: ["first.tex": first])
    }
    throw BarenError("First compilation should have timed out")
} catch where String(describing: error) == "Compilation time limit exceeded" {}

let output = try Baren.withTimeLimit(milliseconds: 30_000) {
    try Baren.compileProject(entry: input.lastPathComponent, root: input.deletingLastPathComponent(),
                             fontProfile: .computerModern, readerLayout: frame)
}
FileHandle.standardOutput.write(try Baren.json(output.document))
