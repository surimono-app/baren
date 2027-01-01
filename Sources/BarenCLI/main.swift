import Foundation
import Dispatch
import BarenCore
#if os(Linux)
import Glibc
#else
import Darwin
#endif

private let version = "0.43.0-prototype"
let help = """
Baren \(version) · experimental Swift typesetter
  baren build FILE.tex [-o DIRECTORY] [--max-passes 1...8] [--emit html,json,pdf,dvi] [--texmf DIRECTORY]
  \(diagnoseUsage)
  baren lookup-package FILENAME [--catalog FILE.json]
  baren list-packages [--catalog FILE.json]
  baren check FILE.tex [--max-passes 1...8] [--texmf DIRECTORY] [--diagnostic-json]
  baren bibtex FILE.aux [--texmf DIR]    Write the generated .bbl to standard output
  baren index FILE.idx [--index-style STYLE.ist]  Write the generated .ind to standard output
  baren bench FILE.tex [--iterations N] [--texmf DIRECTORY] [--font-profile bundled|computer-modern]
  baren project FILE.tex [--font-profile bundled|computer-modern] [--texmf DIRECTORY] [--max-passes 1...8] > project.json
  baren project FILE.tex --replay-stop [options] > stop.json   Capture inputs for one failure (exit 1).
  build, check and project accept --timeout-ms MILLISECONDS for the complete compilation.
  build, check, project, bench and diagnose accept --latex-engine NAME and compatible --engine-profile values.
  --latex-engine pdflatex defaults to standard (pdfoutput=0).
  For the direct PDF graphics driver, add --engine-profile pdftex (pdfoutput=1) to build and project.
  The available engine names are latex, pdflatex, uplatex, platex, xelatex and lualatex. See baren engines for availability.
  Use --font-profile bundled|computer-modern to select the Latin font profile.
  build, check and project accept --bibtex to generate the bibliography between passes.
  build, check and project accept --makeindex to regenerate the basic index between passes.
  --index-style STYLE.ist enables automatic indexing using the selected style.
  build, check and project accept --reader-layout FILE.json (resolved sheet, margins and reading scale).
  build accepts --ps2pk35-catalog FILE for locally prepared Nimbus Times outlines.
  build accepts --psnfss-math-catalog FILE for locally prepared mathptmx outlines.
  build accepts --newtx-catalog FILE for locally prepared NewTX and TeX Gyre outlines.
  build accepts --bitmap-origin metafont|dvipdfmx for the EC/TS1 display baseline (default metafont).
  baren inspect-xdv FILE.xdv                Inspect the native glyph records in XeTeX v7 XDV
  baren shape-text FONT TEXT [--direction ltr|rtl|auto] [--feature liga=0]
      [--size-sp N] [--face INDEX] [--script TAG] [--language TAG] [--xetex-positions|--luahbtex-positions]
      [--glue-adjust-sp=N,...] [--fallback-font PATH]... [--wrap-sp N [--space-sp N] [--baseline-skip-sp N]
      [--paragraph-direction ltr|rtl]]
  Experimental --direction auto requires ICU with XeTeX or LuaHBTeX positions.
  Experimental --fallback-font requires --xetex-positions and ICU.
  Experimental --wrap-sp requires --xetex-positions, --direction auto and FriBidi.
  Experimental --glue-adjust-sp requires --luahbtex-positions.
  \(articleUsage)
  Experimental native article profile. Requires Python, ICU, HarfBuzz and explicit font files.
  baren write-xdv PAGE-RECORDS.json -o OUTPUT.xdv  Write positioned native glyphs to XeTeX v7 XDV
  baren engines                              List LaTeX engines and their default profiles as JSON
  baren --version
HTML and page JSON are always written. Add pdf to use the Linux WebKitGTK print
bridge. DISPLAY is required (e.g. xvfb-run -a baren build ... --emit pdf).
For current/document.dvi, use --font-profile computer-modern --emit dvi with --latex-engine latex, platex or uplatex.
Existing output produced by Baren is updated via a generation symlink.
"""

func failure(_ message: String) -> BarenError { BarenError(message) }

func printPDF(html: URL, to pdf: URL) throws {
    guard let script = Bundle.module.url(forResource: "webkit_pdf", withExtension: "py") else {
        throw failure("The packaged WebKit print bridge is missing")
    }
    let process = Process()
    process.executableURL = URL(fileURLWithPath: ProcessInfo.processInfo.environment["BAREN_PYTHON"] ?? "/usr/bin/python3")
    process.arguments = [script.path, html.path, pdf.path]
    try process.run()
    process.waitUntilExit()
    guard process.terminationStatus == 0 else { throw failure("WebKit print failed; the previous build is still available") }
}

// Both files are built inside a private generation. Group small JSON
// separators and keys, keeping large blocks in their original buffers.
private func writeStagedFile(_ url: URL, _ produce: ((Data) throws -> Void) throws -> Void) throws {
    try Data().write(to: url, options: .withoutOverwriting)
    let sink = try FileHandle(forWritingTo: url)
    do {
        var pending = Data()
        let limit = 16 * 1024
        func flush() throws {
            if !pending.isEmpty {
                try sink.write(contentsOf: pending)
                pending.removeAll(keepingCapacity: true)
            }
        }
        try produce { part in
            if part.count > limit - pending.count { try flush() }
            if part.count >= limit { try sink.write(contentsOf: part) }
            else { pending.append(part) }
        }
        try flush()
    } catch {
        try? sink.close()
        throw error
    }
    try sink.close()
}

func writeBuild(_ compiled: CompilationOutput, to output: URL, pdf: Bool, dvi: Bool, psnfssTimes: PSNFSSTimesPrintCatalog?, newTX: NewTXDisplayCatalog?, psnfssMath: PSNFSSMathDisplayCatalog?, bitmapOrigin: BarenBitmapOrigin) throws {
    let doc = compiled.document
    let fm = FileManager.default
    let links = ["index.html", "pages.json", "document.pdf"]
    // The generation path also works with directories created by 0.21.
    let parent = output.deletingLastPathComponent()
    try fm.createDirectory(at: parent, withIntermediateDirectories: true)
    let project = output.lastPathComponent
    guard !project.isEmpty, project != "." && project != ".." else { throw failure("Invalid output path") }
    let temporary = parent.appendingPathComponent(".baren-stage-" + UUID().uuidString)
    try fm.createDirectory(at: temporary, withIntermediateDirectories: false)
    defer { try? fm.removeItem(at: temporary) }
    let generation = UUID().uuidString
    let genRoot = temporary.appendingPathComponent(".baren-generations")
    let stage = genRoot.appendingPathComponent(generation)
    try fm.createDirectory(at: stage, withIntermediateDirectories: true)
    let html = stage.appendingPathComponent("index.html")
    let markup = try Baren.prepareHTML(doc, psnfssMath: psnfssMath, newTX: newTX, psnfssTimes: psnfssTimes,
                                     bitmapOrigin: bitmapOrigin) { pages in
        try writeStagedFile(stage.appendingPathComponent("pages.json")) { emit in
            for part in pages { try emit(part) }
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .prettyPrinted]
        try encoder.encode(compiled.auxiliary).write(to: stage.appendingPathComponent("auxiliary.json"))
    }
    try writeStagedFile(html) { try markup.write(to: $0) }
    if dvi { try doc.classicDVI().write(to: stage.appendingPathComponent("document.dvi")) }
    if pdf { try printPDF(html: html, to: stage.appendingPathComponent("document.pdf")) }

    let marker = ".baren-output-v1"
    let target = ".baren-generations/" + generation
    try Data("Baren build directory v1\n".utf8).write(to: temporary.appendingPathComponent(marker))
    for name in links {
        try fm.createSymbolicLink(atPath: temporary.appendingPathComponent(name).path, withDestinationPath: "current/" + name)
    }
    try fm.createSymbolicLink(atPath: temporary.appendingPathComponent("current").path, withDestinationPath: target)
    // The initial directory only becomes visible once every artifact is ready.
    if !fm.fileExists(atPath: output.path) && rename(temporary.path, output.path) == 0 { return }
    let info = try fm.attributesOfItem(atPath: output.path)
    let generationInfo = try? fm.attributesOfItem(atPath: output.appendingPathComponent(".baren-generations").path)
    guard info[.type] as? FileAttributeType == .typeDirectory,
          (try? String(contentsOf: output.appendingPathComponent(marker), encoding: .utf8)) == "Baren build directory v1\n",
          generationInfo?[.type] as? FileAttributeType == .typeDirectory,
          links.allSatisfy({ (try? fm.destinationOfSymbolicLink(atPath: output.appendingPathComponent($0).path)) == "current/" + $0 })
    else { throw failure("Output directory already exists and is not managed by Baren: " + output.path) }

    let destination = output.appendingPathComponent(target)
    try fm.moveItem(at: stage, to: destination)
    let next = output.appendingPathComponent(".next-" + generation)
    do {
        try fm.createSymbolicLink(atPath: next.path, withDestinationPath: target)
        guard rename(next.path, output.appendingPathComponent("current").path) == 0 else {
            throw failure("Could not publish the new build")
        }
    } catch {
        try? fm.removeItem(at: next)
        try? fm.removeItem(at: destination)
        throw error
    }
}

func benchmark(_ input: URL, options: ArraySlice<String>) throws {
    var engine = EngineOptions()
    var count = 15, profile: BarenFontProfile = .bundled
    var texmf: URL?
    var arguments = options.makeIterator()
    while let flag = arguments.next() {
        guard let value = arguments.next() else { throw failure("Missing value for " + flag) }
        switch flag {
        case "--iterations":
            guard let n = Int(value), (1...1000).contains(n) else { throw failure("Expected --iterations 1...1000") }
            count = n
        case "--engine-profile", "--latex-engine":
            try engine.set(flag, value: value)
        case "--font-profile":
            guard let selected = BarenFontProfile(rawValue: value) else { throw failure("Expected bundled or computer-modern") }
            profile = selected
        case "--texmf": texmf = URL(fileURLWithPath: value)
        default: throw failure("Unknown benchmark option: " + flag)
        }
    }
    let engineProfile = try engine.resolve()
    let root = input.deletingLastPathComponent()
    var engineTimes: [UInt64] = [], layout: [UInt64] = [], total: [UInt64] = []
    var lastEvents = 0, pages = 0
    var expected: Data?
    var firstWork: CompilationWork?
    var identicalWork = true
    for i in 0..<(count + 3) {
        let result = try Baren.measureJob(entry: input.lastPathComponent, root: root, texmf: texmf, fontProfile: profile, engineProfile: engineProfile)
        if let firstWork { identicalWork = identicalWork && firstWork == result.work }
        else { firstWork = result.work }
        let bytes = try Baren.json(result.document)
        if let expected, expected != bytes { throw failure("Output changed between benchmark runs") }
        expected = bytes
        lastEvents = result.events
        pages = result.document.pages.count
        if i >= 3 {
            engineTimes.append(result.engineNS); layout.append(result.layoutNS)
            total.append(result.engineNS + result.layoutNS)
        }
    }
    func quantiles(_ samples: [UInt64]) -> [String: Double] {
        let sorted = samples.sorted()
        func value(_ p: Double) -> Double {
            Double(sorted[Int(ceil(p * Double(sorted.count))) - 1]) / 1_000_000
        }
        return ["p50": value(0.50), "p95": value(0.95)]
    }
    guard let work = firstWork else { throw failure("No benchmark samples") }
    let report: [String: Any] = [
        "operationCounts": ["passes": work.passes, "executionSteps": work.executionSteps,
                            "pushedTokens": work.pushedTokens, "sourceBytesRead": work.sourceBytesRead,
                            "budgetedTextBytes": work.budgetedTextBytes],
        "operationCountsIdentical": identicalWork,
        "profile": "warm-process-fresh-tex-job", "unit": "ms", "warmups": 3, "samples": count,
        "events": lastEvents, "pages": pages, "outputIdentical": true,
        "engine": quantiles(engineTimes), "layoutIncludingTFM": quantiles(layout), "total": quantiles(total)
    ]
    let data = try JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys])
    print(String(decoding: data, as: UTF8.self))
}

func inputData(at path: String, limit: Int) throws -> Data {
    let handle = try FileHandle(forReadingFrom: URL(fileURLWithPath: path))
    defer { try? handle.close() }
    var bytes = Data()
    while bytes.count <= limit {
        guard let chunk = try handle.read(upToCount: min(65_536, limit + 1 - bytes.count)), !chunk.isEmpty else { break }
        bytes.append(chunk)
    }
    return bytes
}

private func indexText(at path: String, limit: Int) throws -> String {
    let bytes = try inputData(at: path, limit: limit)
    guard bytes.count <= limit, let text = String(data: bytes, encoding: .utf8) else {
        throw failure("Expected UTF-8 input of at most " + String(limit) + " bytes: " + path)
    }
    return text
}

func run(_ args: [String], diagnosticJSON: inout Bool) throws {
    if args.first == "diagnose" {
        let status = try diagnose(Array(args.dropFirst()))
        if status != 0 { exit(status) }
        return
    }
    guard let cmd = args.first else { print(help); return }
    if ["--help","-h","help"].contains(cmd) { print(help); return }
    if cmd == "--version" { print("Baren \(version)"); return }
    if cmd == "lookup-package" || cmd == "list-packages" {
        let list = cmd == "list-packages"
        let required = list ? 1 : 2
        guard args.count == required || (args.count == required + 2 && args[required] == "--catalog") else {
            let usage = list ? "list-packages" : "lookup-package FILENAME"
            throw failure("Usage: baren " + usage + " [--catalog FILE.json]")
        }
        let catalog: TeXPackageCatalog
        if args.count > required {
            let data = try inputData(at: args[required + 1], limit: 12 * 1_048_576)
            catalog = try JSONDecoder().decode(TeXPackageCatalog.self, from: data)
        } else {
            catalog = try TeXPackageCatalog.standard()
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        let data = try list ? encoder.encode(catalog.inventory()) : encoder.encode(catalog.lookup(args[1]))
        FileHandle.standardOutput.write(data)
        return
    }
    if cmd == "inspect-xdv" {
        guard args.count == 2 else { throw failure("Usage: baren inspect-xdv FILE.xdv") }
        let data = try inputData(at: args[1], limit: XDVInspection.maximumBytes)
        let result = try XDVInspection.inspect(data)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .prettyPrinted]
        FileHandle.standardOutput.write(try encoder.encode(result))
        return
    }
    if cmd == "shape-article" {
        try shapeArticle(args)
        return
    }
    if cmd == "shape-text" {
        guard let helper = Bundle.module.url(forResource: "harfbuzz_shape", withExtension: "py") else {
            throw failure("The packaged HarfBuzz bridge is missing")
        }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: ProcessInfo.processInfo.environment["BAREN_PYTHON"] ?? "/usr/bin/python3")
        process.arguments = [helper.path] + Array(args.dropFirst())
        try process.run()
        process.waitUntilExit()
        if process.terminationStatus != 0 { exit(process.terminationStatus) }
        return
    }
    if cmd == "write-xdv" {
        guard args.count == 4, args[2] == "-o" else { throw failure("Usage: baren write-xdv PAGE-RECORDS.json -o OUTPUT.xdv") }
        let limit = 4 * XDVInspection.maximumBytes
        let data = try inputData(at: args[1], limit: limit)
        guard data.count <= limit else { throw failure("XDV page JSON exceeds 64 MiB") }
        let document = try JSONDecoder().decode(XDVInspection.self, from: data)
        let binary = try document.encodedXDV()
        try binary.write(to: URL(fileURLWithPath: args[3]), options: .atomic)
        return
    }
    if cmd == "engines" {
        guard args.count == 1 else { throw failure("Usage: baren engines") }
        let rows: [[String: Any]] = LaTeXEngine.allCases.map { engine in
            ["latexEngine": engine.rawValue, "engineProfile": engine.engineProfile?.rawValue as Any? ?? NSNull()]
        }
        let output = try JSONSerialization.data(withJSONObject: rows, options: [.prettyPrinted, .sortedKeys])
        print(String(decoding: output, as: UTF8.self))
        return
    }
    if cmd == "bibtex" {
        guard args.count == 2 || (args.count == 4 && args[2] == "--texmf") else { throw failure("Expected baren bibtex FILE.aux [--texmf DIR]") }
        let file = URL(fileURLWithPath: args[1]).standardizedFileURL
        let tree = args.count == 4 ? URL(fileURLWithPath: args[3]) : nil
        let result = try BarenBibTeX.generate(entry: file.lastPathComponent, root: file.deletingLastPathComponent(), texmf: tree)
        for line in result.messages + result.warnings { FileHandle.standardError.write(Data(("BibTeX: " + line + "\n").utf8)) }
        try FileHandle.standardOutput.write(contentsOf: Data(result.bibliography.utf8))
        return
    }
    if cmd == "index" {
        guard args.count == 2 || (args.count == 4 && args[2] == "--index-style") else {
            throw failure("Expected baren index FILE.idx [--index-style STYLE.ist]")
        }
        let source = try indexText(at: args[1], limit: 1_048_576)
        let style = args.count == 4 ? try indexText(at: args[3], limit: 65_536) : nil
        let index = try BackOfBookIndex.generate(source, style: style)
        try FileHandle.standardOutput.write(contentsOf: Data(index.utf8))
        return
    }
    guard ["build","check","bench","project"].contains(cmd), args.count >= 2 else { throw failure(help) }
    let input = URL(fileURLWithPath: args[1]).standardizedFileURL
    if cmd == "bench" { try benchmark(input, options: args.dropFirst(2)); return }
    var output = URL(fileURLWithPath: "baren-out").standardizedFileURL
    var texmf: URL?
    var engine = EngineOptions()
    var fontProfile: BarenFontProfile = .bundled
    var readerLayout: ReaderPageLayout?
    var indexStyle: String?
    var timeoutMilliseconds: Int?
    var psnfssTimes: PSNFSSTimesPrintCatalog?
    var newTX: NewTXDisplayCatalog?
    var psnfssMath: PSNFSSMathDisplayCatalog?
    var bitmapOrigin: BarenBitmapOrigin?
    var wantPDF = false, wantDVI = false, generateBibliography = false, generateIndex = false, maxPasses = 5
    var replayStop = false
    var i = 2
    while i < args.count {
        if cmd == "check", args[i] == "--diagnostic-json", !diagnosticJSON {
            diagnosticJSON = true; i += 1; continue
        }
        if cmd == "project", args[i] == "--replay-stop", !replayStop {
            replayStop = true; i += 1; continue
        }
        if args[i] == "--bibtex" { generateBibliography = true; i += 1; continue }
        if args[i] == "--makeindex" { generateIndex = true; i += 1; continue }
        guard i+1 < args.count else { throw failure(help) }
        if args[i] == "--max-passes", let n = Int(args[i+1]), (1...8).contains(n) {
            maxPasses = n; i += 2; continue
        }
        if args[i] == "--timeout-ms" {
            guard timeoutMilliseconds == nil, let value = Int(args[i+1]), value > 0 else {
                throw failure("Expected one positive --timeout-ms value")
            }
            timeoutMilliseconds = value
            i += 2; continue
        }
        if args[i] == "--engine-profile" || args[i] == "--latex-engine" {
            try engine.set(args[i], value: args[i + 1])
            i += 2; continue
        }
        if args[i] == "--font-profile" {
            guard let profile = BarenFontProfile(rawValue: args[i+1]) else { throw failure("Expected bundled or computer-modern") }
            fontProfile = profile; i += 2; continue
        }
        if args[i] == "--index-style" {
            indexStyle = try indexText(at: args[i + 1], limit: 65_536)
            i += 2; continue
        }
        if args[i] == "--reader-layout" {
            let data = try Data(contentsOf: URL(fileURLWithPath: args[i + 1]))
            readerLayout = try JSONDecoder().decode(ReaderPageLayout.self, from: data)
            i += 2; continue
        }
        if args[i] == "--texmf" { texmf = URL(fileURLWithPath: args[i+1]); i += 2; continue }
        guard cmd == "build" else { throw failure(help) }
        if args[i] == "-o" || args[i] == "--output" { output = URL(fileURLWithPath: args[i+1]).standardizedFileURL }
        else if args[i] == "--bitmap-origin" {
            guard bitmapOrigin == nil, let value = BarenBitmapOrigin(rawValue: args[i+1]) else {
                throw failure("Expected one --bitmap-origin metafont or dvipdfmx")
            }
            bitmapOrigin = value
        }
        else if args[i] == "--ps2pk35-catalog" {
            guard psnfssTimes == nil else { throw failure("Supply a single --ps2pk35-catalog") }
            let data = try Data(contentsOf: URL(fileURLWithPath: args[i+1]), options: .mappedIfSafe)
            psnfssTimes = try PSNFSSTimesPrintCatalog(data: data)
        } else if args[i] == "--psnfss-math-catalog" {
            guard psnfssMath == nil else { throw failure("Supply one --psnfss-math-catalog") }
            let data = try inputData(at: args[i+1], limit: PSNFSSMathDisplayCatalog.byteCount)
            psnfssMath = try PSNFSSMathDisplayCatalog(data: data)
        } else if args[i] == "--newtx-catalog" {
            guard newTX == nil else { throw failure("Supply one --newtx-catalog") }
            let data = try inputData(at: args[i+1], limit: NewTXDisplayCatalog.byteCount)
            newTX = try NewTXDisplayCatalog(data: data)
        } else if args[i] == "--emit" {
            let names = Set(args[i+1].split(separator: ",").map(String.init))
            guard !names.isEmpty, names.isSubset(of: ["pdf","html","json","dvi"]) else { throw failure("Supported outputs: html,json,pdf,dvi") }
            wantPDF = names.contains("pdf")
            wantDVI = names.contains("dvi")
        } else { throw failure("Unknown option: " + args[i]) }
        i += 2
    }
    let engineProfile = try engine.resolve()
    if wantDVI { try engineProfile.validateClassicDVIOutput(fontProfile: fontProfile) }
    if cmd == "project" {
        if replayStop {
            let (stop, diagnostic) = try StoppedProject.capture(entry: input.lastPathComponent,
                root: input.deletingLastPathComponent(), texmf: texmf, maxPasses: maxPasses,
                fontProfile: fontProfile, engineProfile: engineProfile, latexEngine: engine.latexEngine,
                readerLayout: readerLayout, generateBibliography: generateBibliography, generateIndex: generateIndex,
                indexStyle: indexStyle, timeoutMilliseconds: timeoutMilliseconds)
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
            let data = try encoder.encode(["replayStop": stop])
            guard data.count <= 12 * 1_048_576 else { throw failure("Replay request exceeds 12 MiB") }
            FileHandle.standardOutput.write(data)
            throw failure(diagnostic)
        }
        var portable = try Baren.withTimeLimit(milliseconds: timeoutMilliseconds) {
            try Baren.portableProject(entry: input.lastPathComponent, root: input.deletingLastPathComponent(), texmf: texmf, maxPasses: maxPasses, fontProfile: fontProfile, engineProfile: engineProfile, readerLayout: readerLayout, generateBibliography: generateBibliography, generateIndex: generateIndex, indexStyle: indexStyle)
        }
        portable.latexEngine = engine.latexEngine
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        FileHandle.standardOutput.write(try encoder.encode(portable))
        return
    }
    let compiled = try Baren.withTimeLimit(milliseconds: timeoutMilliseconds) {
        try Baren.compileProject(entry: input.lastPathComponent, root: input.deletingLastPathComponent(), maxPasses: maxPasses, texmf: texmf, fontProfile: fontProfile, engineProfile: engineProfile, readerLayout: readerLayout, generateBibliography: generateBibliography, generateIndex: generateIndex, indexStyle: indexStyle)
    }
    let doc = compiled.document
    for msg in doc.messages { FileHandle.standardError.write(Data((msg + "\n").utf8)) }
    if let warnings = doc.readerPaperWarnings, let first = warnings.first {
        let pages = Set(warnings.map(\.page)).count
        let message = "baren: Reader glyph origins outside the paper on \(pages) page(s). " +
            "First affected page: \(first.page) (\(first.role), \(first.edge.rawValue) edge). " +
            "See readerPaperWarnings in the page data.\n"
        FileHandle.standardError.write(Data(message.utf8))
    }
    if cmd == "build" {
        try writeBuild(compiled, to: output, pdf: wantPDF, dvi: wantDVI, psnfssTimes: psnfssTimes, newTX: newTX, psnfssMath: psnfssMath, bitmapOrigin: bitmapOrigin ?? .metafont)
        print(output.appendingPathComponent("index.html").path)
    }
    print("\(doc.pages.count) page(s), \(doc.inputs.count) input(s)")
}

private struct CommandDiagnostic: Encodable {
    let ok = false
    let error: String
    let missingInput: MissingTeXInput?
}

var diagnosticJSON = false
do {
    try run(Array(CommandLine.arguments.dropFirst()), diagnosticJSON: &diagnosticJSON)
} catch {
    if diagnosticJSON {
        let report = CommandDiagnostic(error: String(describing: error),
                                       missingInput: (error as? EngineDiagnostic)?.missingInput)
        if var data = try? JSONEncoder().encode(report) {
            data.append(10)
            FileHandle.standardError.write(data)
            exit(1)
        }
    }
    FileHandle.standardError.write(Data(("baren: " + String(describing: error) + "\n").utf8))
    exit(1)
}
