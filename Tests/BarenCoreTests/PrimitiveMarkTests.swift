import XCTest
@testable import BarenCore

final class PrimitiveMarkTests: XCTestCase {
    private func compile(_ name: String) throws -> PageDocument {
        let folder = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Fixtures").appendingPathComponent(name)
        let raw = try String(contentsOf: folder.appendingPathComponent("main.tex"), encoding: .utf8)
        return try Baren.compile(entry: "main.tex", files: ["main.tex": raw.replacingOccurrences(of: "{article}", with: "{baren}")])
    }

    func testPageBoundariesCarryTokensByClassAndExposeTheShipoutSnapshot() throws {
        let messages = try compile("page-marks").messages
        XCTAssertEqual(messages.filter { $0.hasPrefix("MARK-") }, [
            "MARK-initial=[||]/[||]", "MARK-pending=[||]/[||]",
            "MARK-one=[|A-first|B-new]/[|seven|seven]", "MARK-two=[B-new|B-new|B-new]/[seven|seven|seven]",
            "MARK-three=[B-new||]/[seven|last|last]", "MARK-WRITE=[|four|four]/[last]"
        ])
    }

    func testSplitMarksRetainTopNodesAndResetOnSplittingAVoidBox() throws {
        let messages = try compile("split-marks").messages
        XCTAssertEqual(messages.filter { $0.hasPrefix("SPLIT-") }, [
            "SPLIT-A=[first|mid]/[nine-a|nine-a]", "SPLIT-B=[retained|tail]/[nine-b|nine-b]",
            "SPLIT-VOID=[|]/[|]", "SPLIT-1=[|first|mid]/[nine-a]", "SPLIT-2=[mid|retained|tail]/[nine-b]"
        ])
    }
}
