import XCTest
@testable import BarenCore

final class FormatFragmentTests: XCTestCase {
    private func initialized(_ profile: BarenEngineProfile) throws -> EngineJob {
        let job = EngineJob(project: .memory([:]), fontProfile: .computerModern, engineProfile: profile)
        try job.installKernelConditionals()
        return job
    }

    private func macro(_ name: String, in job: EngineJob) throws -> TeXMacro {
        guard case .macro(let value)? = job.getMeaning(job.controlToken(name)) else {
            return try XCTUnwrap(nil, "Missing macro \(name)")
        }
        return value
    }

    func testFormatFragmentsPreserveSourceIdentityAndLocations() throws {
        let job = try initialized(.standard)
        for (name, file, line) in [
            ("renew@command", "<Baren command definitions>", 2),
            ("@vspace", "<Baren vertical space>", 3),
            ("@vspacer", "<Baren vertical space>", 4),
            ("shape@n@it", "<Baren body typewriter shapes>", 1),
            ("group_align_safe_begin:", "<Baren expl3 list support>", 6),
            ("aa", "<Baren T1 format>", 1),
            ("math@egroup", "<Baren supplementary symbols>", 15),
            ("DeclareEncodingSubset", "<Baren encoding subsets>", 1)
        ] {
            let first = try XCTUnwrap(macro(name, in: job).body.first)
            XCTAssertEqual(first.point.file, file, name)
            XCTAssertEqual(first.point.line, line, name)
        }
        _ = try macro("@acci", in: job)
        XCTAssertTrue(job.sameMeaning(job.controlToken("@acci"), job.controlToken("'")))
    }

    func testListSupportDoesNotResetOrShiftLaterKernelSourceLines() throws {
        let job = try initialized(.standard)
        let before = try XCTUnwrap(macro("languagename", in: job).body.first).point
        let after = try XCTUnwrap(macro("unrestored@protected@xdef", in: job).body.first).point
        // Both commands start on line 3 of their own source blocks. They
        // straddle the expl3 input, which has its own source coordinates.
        let classes = EngineJob.standardClassDefinitions
        let lines = [classes.beforeTemplates, classes.fromTemplates].reduce(0) { count, input in
            count + input.utf8.reduce(1) { $1 == 10 ? $0 + 1 : $0 }
        }
        XCTAssertEqual(before.file, "<Baren kernel>")
        XCTAssertEqual(after, SourcePoint(file: before.file, line: before.line + lines, column: 32))
    }

    func testClassTableDefinitionsAreInstalledOnlyInTheRequestingJob() throws {
        let table = "baren@endformattabular"
        let job = try initialized(.pdfTeX)
        XCTAssertNil(job.state.definitions[.control(table)])
        try job.installClassTextTables()
        let first = try XCTUnwrap(macro(table, in: job).body.first)
        XCTAssertEqual(first.point.file, "<Baren text tables>")
        XCTAssertEqual(first.point.line, 1)
        for profile in [BarenEngineProfile.pdfTeX, .dvi, .pTeX, .upTeX] {
            let other = try initialized(profile)
            XCTAssertNil(other.state.definitions[.control(table)])
        }
    }

    func testJapaneseOverridesKeepTheCommonBreakBodyAndClosingLocation() throws {
        let standard = try initialized(.standard)
        let common = try macro("@gnewline", in: standard).body
        let closing = try XCTUnwrap(common.last)
        XCTAssertEqual(closing.symbol, .control("fi"))
        let helper = TeXSymbol.control("pltx@adjust@wd@outputbox")
        for profile in [BarenEngineProfile.upTeX, .pdfTeX, .pTeX, .dvi, .standard] {
            let job = try initialized(profile)
            let actual = try macro("@gnewline", in: job).body
            let column = try XCTUnwrap(macro("@makecol", in: job).body.first)
            XCTAssertTrue(try job.hasKernelMeaning(job.controlToken("@makecol"), named: "@makecol"))
            if profile.isJapanese {
                XCTAssertEqual(column.point.file, "<Baren Japanese columns>")
                XCTAssertEqual(column.point.line, 4)
                XCTAssertNotNil(job.state.definitions[helper])
                XCTAssertEqual(actual.dropLast(3).map(\.symbol), common.dropLast().map(\.symbol))
                XCTAssertEqual(actual.suffix(3).map(\.symbol),
                               [.control("null"), .control("ignorespaces"), .control("fi")])
                for token in actual.suffix(3) { XCTAssertEqual(token.point, closing.point) }
            } else {
                XCTAssertNotEqual(column.point.file, "<Baren Japanese columns>")
                XCTAssertNil(job.state.definitions[helper])
                XCTAssertEqual(actual.map(\.symbol), common.map(\.symbol))
            }
        }
    }
}
