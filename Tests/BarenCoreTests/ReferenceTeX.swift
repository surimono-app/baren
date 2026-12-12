import Foundation
import XCTest

/// Keep the native probes and their Python oracles on the same TeX installation.
struct ReferenceTeX {
    static let current = ReferenceTeX()
    let environment: [String: String]

    init(environment: [String: String] = ProcessInfo.processInfo.environment) {
        var directories = (environment["PATH"] ?? "").split(separator: ":")
            .filter { $0.hasPrefix("/") }.map(String.init)
        #if os(macOS)
        directories.append("/Library/TeX/texbin")
        #endif
        directories.append("/usr/bin")
        var values = environment
        values["PATH"] = directories.joined(separator: ":")
        self.environment = values
    }

    func executable(_ name: String, in directory: URL? = nil) -> URL? {
        let fm = FileManager.default
        let directories = directory.map { [$0] } ?? (environment["PATH"] ?? "").split(separator: ":").map {
            URL(fileURLWithPath: String($0), isDirectory: true)
        }
        for folder in directories {
            let tool = folder.appendingPathComponent(name)
            var isDirectory: ObjCBool = false
            if fm.fileExists(atPath: tool.path, isDirectory: &isDirectory), !isDirectory.boolValue,
               fm.isExecutableFile(atPath: tool.path) {
                return tool
            }
        }
        return nil
    }

    func pdfTeX() throws -> URL {
        guard let tool = executable("pdftex") else { throw XCTSkip("pdfTeX unavailable") }
        return tool
    }

    func distribution() throws -> URL {
        if let root = environment["BAREN_REFERENCE_TEXMF_DIST"], !root.isEmpty {
            return URL(fileURLWithPath: root, isDirectory: true)
        }
        // Let kpathsea expand TEXMFDIST. Do not select a second installation's query tool.
        let bin = executable("pdftex")?.deletingLastPathComponent()
        if let bin, let kpsewhich = executable("kpsewhich", in: bin) {
            let query = Process(), output = Pipe()
            query.executableURL = kpsewhich
            query.arguments = ["-var-value=TEXMFDIST"]
            query.environment = environment
            query.standardOutput = output
            try query.run()
            let data = output.fileHandleForReading.readDataToEndOfFile()
            query.waitUntilExit()
            let root = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .newlines)
            if query.terminationStatus == 0, root.hasPrefix("/") {
                return URL(fileURLWithPath: root, isDirectory: true)
            }
        }
        guard bin == nil || bin?.path == "/usr/bin" else {
            throw XCTSkip("No TeX distribution found alongside pdfTeX. Set BAREN_REFERENCE_TEXMF_DIST.")
        }
        return URL(fileURLWithPath: "/usr/share/texlive/texmf-dist", isDirectory: true)
    }
}

final class ReferenceTeXTests: XCTestCase {
    func testExplicitTreeWinsEvenIfMissing() throws {
        let reference = ReferenceTeX(environment: [
            "BAREN_REFERENCE_TEXMF_DIST": "/configured tree", "TEXMFDIST": "/installed"
        ])
        XCTAssertEqual(try reference.distribution().path, "/configured tree")
    }

    func testLookupIgnoresRelativeDirectoriesAndNonExecutableEntries() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? fm.removeItem(at: root) }
        let dirs = ["directory", "ordinary file", "first program", "second program"].map {
            root.appendingPathComponent($0, isDirectory: true)
        }
        for dir in dirs { try fm.createDirectory(at: dir, withIntermediateDirectories: true) }
        let paths = dirs.map { $0.appendingPathComponent("baren-test-tool") }
        try fm.createDirectory(at: paths[0], withIntermediateDirectories: false)
        for file in paths.dropFirst() {
            try Data().write(to: file)
            try fm.setAttributes([.posixPermissions: file == paths[1] ? 0o644 : 0o755], ofItemAtPath: file.path)
        }
        let path = dirs.map(\.path).joined(separator: ":")
        let reference = ReferenceTeX(environment: ["PATH": ".::relative:" + path])
        XCTAssertTrue(try XCTUnwrap(reference.environment["PATH"]).hasPrefix(path + ":"))
        XCTAssertEqual(reference.executable("baren-test-tool")?.path, paths[2].path)
        XCTAssertNil(reference.executable("baren-test-tool", in: dirs[1]))
        XCTAssertEqual(reference.executable("baren-test-tool", in: dirs[3])?.path, paths[3].path)
    }
}
