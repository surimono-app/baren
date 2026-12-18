import XCTest
@testable import BarenCore

final class RunningPagePackingTests: XCTestCase {
    private func frame(replay: Bool = false, color: Bool = false, target: String? = nil) -> RunningPagePacking {
        RunningPagePacking(baselineRegister: 72, replayParagraph: replay, colored: color, paragraphTarget: target)
    }

    func testPhysicalFrameKeepsEffectsAcrossFieldGroups() {
        let page = frame()
        page.beginField(at: 4)
        page.recordMeaning(.control("par"), global: false)
        page.recordValue("parindent", global: false)
        page.recordSpaceFactor(46, global: false)
        page.recordGlue(.numbered(72), global: false)
        page.recordMeaning(.control("other"), global: true)
        page.recordSpaceFactor(65, global: true)
        XCTAssertNil(page.resetAssignment)
        page.recordStrut(27)
        page.endField()
        XCTAssertNil(page.field)
        // The page is still live while the header is packed to height.
        page.recordMeaning(.control("normalfont"), global: true)
        page.beginField(at: 6)
        XCTAssertEqual(page.strutRegisters, [27])
        page.recordValue("parindent", global: true)
        page.recordGlue(.parameter("baselineskip"), global: true)
        page.recordSpaceFactor(46, global: true)
        XCTAssertEqual(page.resetAssignment, "normalfont")
        page.endField()
        let next = frame()
        XCTAssertTrue(next.strutRegisters.isEmpty)
        XCTAssertNil(next.resetAssignment)
    }

    func testLiveResetChecksStorageIdentityAndSelectedHelpers() {
        let plain = frame()
        plain.recordGlue(.numbered(11), global: true)
        plain.recordMeaning(.control("reset@color"), global: true)
        plain.recordGlue(.muNumbered(72), global: true)
        plain.recordGlue(.muParameter("leftskip"), global: true)
        XCTAssertNil(plain.resetAssignment)
        plain.recordGlue(.numbered(72), global: true)
        XCTAssertEqual(plain.resetAssignment, "normalbaselineskip")

        let replay = frame(replay: true)
        replay.recordGlue(.numbered(11), global: true)
        XCTAssertEqual(replay.resetAssignment, "z@skip")
        let color = frame(color: true)
        color.recordMeaning(.control("reset@color"), global: true)
        XCTAssertEqual(color.resetAssignment, "reset@color")
        let target = frame(target: "custom")
        target.recordMeaning(.control("custom"), global: true)
        XCTAssertEqual(target.resetAssignment, "custom")
        let punctuation = frame()
        punctuation.recordSpaceFactor(46, global: true)
        XCTAssertEqual(punctuation.resetAssignment, "sfcode 46")
    }

    func testBaselineIdentityWinsOverTheNumberedResetAlias() {
        let frame = RunningPagePacking(baselineRegister: 11, replayParagraph: true,
                                       colored: false, paragraphTarget: nil)
        frame.recordGlue(.numbered(11), global: true)
        XCTAssertEqual(frame.resetAssignment, "normalbaselineskip")
    }

    func testOnlyTheInnerHBoxMayObserveItsGroupType() throws {
        for color in [false, true] {
            let page = frame(color: color)
            page.beginField(at: 5)
            let field = try XCTUnwrap(page.field)
            XCTAssertEqual(field.boxDepth, color ? 7 : 6)
            XCTAssertEqual(field.boundary(at: 5, horizontalBox: false), .field)
            XCTAssertEqual(field.boundary(at: 6, horizontalBox: false), color ? .driver : nil)
            XCTAssertEqual(field.boundary(at: field.boxDepth, horizontalBox: true), color ? .coloredBox : .field)
            XCTAssertNil(field.boundary(at: field.boxDepth, horizontalBox: false))
            XCTAssertNil(field.boundary(at: field.boxDepth + 1, horizontalBox: true))
            page.endField()
            XCTAssertNil(page.field)
        }
    }
}
