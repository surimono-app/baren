import Foundation
import BarenCore

let articleUsage = "baren shape-article ARTICLE.tex --font FAMILY PATH [--font FAMILY PATH]... -o OUTPUT.xdv"

private func measureNativeArticle(_ request: NativeArticleRequest) throws -> [NativeArticleMetrics] {
    guard let helper = Bundle.module.url(forResource: "native_article", withExtension: "py") else {
        throw failure("The packaged article font bridge is missing")
    }
    // Use files in a private, short-lived directory. A large request and
    // response can otherwise fill both sides of a synchronous pipe.
    let files = FileManager.default
    let directory = files.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    try files.createDirectory(at: directory, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
    defer { try? files.removeItem(at: directory) }
    let input = directory.appendingPathComponent("input.json")
    let output = directory.appendingPathComponent("output.json")
    try JSONEncoder().encode(request).write(to: input, options: .withoutOverwriting)
    try Data().write(to: output, options: .withoutOverwriting)
    let source = try FileHandle(forReadingFrom: input)
    defer { try? source.close() }
    let sink = try FileHandle(forWritingTo: output)
    defer { try? sink.close() }

    let process = Process()
    let python = ProcessInfo.processInfo.environment["BAREN_PYTHON"] ?? "/usr/bin/python3"
    process.executableURL = URL(fileURLWithPath: python)
    process.currentDirectoryURL = directory
    process.environment = ["PATH": "/usr/bin:/bin:/usr/sbin:/sbin", "LC_ALL": "C.UTF-8"]
    process.arguments = ["-I", "-B", helper.path]
    process.standardInput = source
    process.standardOutput = sink
    try process.run()
    process.waitUntilExit()
    guard process.terminationReason == .exit && process.terminationStatus == 0 else {
        throw failure("Native article font measurement failed")
    }
    let limit = 24 * 1_048_576
    let data = try inputData(at: output.path, limit: limit)
    guard data.count <= limit else { throw failure("Article measurements exceed 24 MiB") }
    return try JSONDecoder().decode([NativeArticleMetrics].self, from: data)
}

// Also catch an existing alias on a case-insensitive volume and hard
// links to a source or font. The final write still uses atomic replacement.
private func articleOutputOverlapsInput(_ output: String, _ inputs: [String]) throws -> Bool {
    if inputs.contains(output) { return true }
    let files = FileManager.default
    guard files.fileExists(atPath: output) else { return false }
    func identity(_ file: String) throws -> (UInt64, UInt64) {
        let info = try files.attributesOfItem(atPath: file)
        guard let volume = info[.systemNumber] as? NSNumber,
              let inode = info[.systemFileNumber] as? NSNumber else {
            throw failure("Cannot identify article input or output")
        }
        return (volume.uint64Value, inode.uint64Value)
    }
    let target = try identity(output)
    return try inputs.contains { try identity($0) == target }
}

func shapeArticle(_ args: [String]) throws {
    let usage = failure("Usage: " + articleUsage)
    guard args.count >= 7 else { throw usage }
    let source = URL(fileURLWithPath: args[1]).standardizedFileURL
    var paths: [[UInt8]: String] = [:]
    var output: URL?
    var index = 2
    while index < args.count {
        switch args[index] {
        case "--font":
            guard index + 2 < args.count else { throw usage }
            guard paths.count < 32 else { throw failure("An article accepts at most 32 font bindings") }
            let name = Array(args[index+1].utf8)
            let path = URL(fileURLWithPath: args[index+2]).standardizedFileURL.resolvingSymlinksInPath()
            guard (1...256).contains(name.count), paths[name] == nil else { throw failure("Invalid or repeated font name") }
            guard (try path.resourceValues(forKeys: [.isRegularFileKey])).isRegularFile == true else {
                throw failure("Expected a regular font file")
            }
            paths[name] = path.path
            index += 3
        case "-o":
            guard index + 1 < args.count, output == nil, !args[index+1].isEmpty else { throw usage }
            output = URL(fileURLWithPath: args[index+1]).standardizedFileURL
            index += 2
        default: throw usage
        }
    }
    guard let output, !paths.isEmpty else { throw usage }
    let resolved = output.resolvingSymlinksInPath().path
    let inputs = [source.resolvingSymlinksInPath().path] + Array(paths.values)
    guard try !articleOutputOverlapsInput(resolved, inputs) else {
        throw failure("Choose an output different from the input and fonts")
    }
    let data = try inputData(at: source.path, limit: 262144)
    let result = try NativeArticle.typeset(source: data, paths: paths, measure: measureNativeArticle)
    let summary: [String: Any] = [
        "pages": result.pages, "paragraphs": result.paragraphs, "lines": result.lines,
        "runs": result.runs, "glyphs": result.glyphs, "messages": result.messages
    ]
    let json = try JSONSerialization.data(withJSONObject: summary, options: .sortedKeys)
    try result.data.write(to: output, options: .atomic)
    print(String(decoding: json, as: UTF8.self))
}
