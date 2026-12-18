import XCTest
@testable import BarenCore

final class RunningPageStyleTests: XCTestCase {
    private func transition(_ style: RunningPageStyle, packed: RunningPageMaterial? = nil,
                            twoColumns: Bool = false) -> StandardOutputTransition {
        var result = StandardOutputTransition(penalty: nil, ships: true, writes: [])
        style.apply(to: &result, packed: packed, twoColumns: twoColumns)
        return result
    }

    func testNestedSelectionTransfersItsErrorAndLeavesParentFieldsInPlace() {
        var parent = RunningPageStyle()
        parent.setClassHead(-1, once: false)
        parent.selectOnce(.empty)
        var child = RunningPageStyle()
        child.select(.plain)
        parent.adoptNestedSelection(from: child)
        XCTAssertEqual(parent.style, .empty)
        child.selectOnce(.headings, head: -2)
        child.overrideError = "nested selection"
        parent.adoptNestedSelection(from: child)
        XCTAssertEqual(parent.selectedHeadError, "nested selection")
        XCTAssertEqual(parent.program(twoColumns: true), -2)
        child.selectOnce(.plain)
        parent.adoptNestedSelection(from: child)
        XCTAssertNil(parent.selectedHeadError)
        XCTAssertEqual(parent.style, .plain)
        parent.consumePage()
        XCTAssertEqual(parent.program(twoColumns: true), -1)
    }

    func testPlainFieldsAreSelectedAsASetAndExpireTogether() {
        var style = RunningPageStyle()
        style.select(.plain)
        style[plainOnce: false].prefix = "regular"
        style[plainOnce: false].error = "regular error"
        style.selectOnce(.plain)
        XCTAssertTrue(style.selectedPlain.isDefault)
        XCTAssertEqual(transition(style).standardParagraphResetStyle, .plain)
        style[plainOnce: true].size = 12
        style[plainOnce: true].font = .slanted
        style[plainOnce: true].prefix = "special"
        style[plainOnce: true].error = "current error"
        XCTAssertEqual(style.selectedPlain.error, "current error")
        XCTAssertEqual(transition(style).overrideFolioSize, 12)
        XCTAssertNil(transition(style).standardParagraphResetStyle)
        style.format = .upperRoman
        XCTAssertNil(transition(style).overrideFolioSize)
        style.consumePage()
        XCTAssertEqual(style.selectedPlain.prefix, "regular")
        XCTAssertEqual(style.selectedPlain.error, "regular error")
        XCTAssertTrue(style.isRegularPlain)
        style.selectOnce(.plain)
        XCTAssertTrue(style.selectedPlain.isDefault)
        XCTAssertNil(transition(style).standardParagraphResetStyle)
        style.format = .arabic
        XCTAssertEqual(transition(style).standardParagraphResetStyle, .plain)
    }

    func testNamedHeadUsesTheColumnCountAtConsumption() {
        var style = RunningPageStyle()
        style.select(.headings, head: 17)
        style.selectOnce(.headings, command: "ps@custom", resetsTopSkip: true, head: -2)
        XCTAssertTrue(style.hasLiveOverride(twoColumns: false))
        XCTAssertEqual(style.program(twoColumns: false), -2)
        XCTAssertNil(transition(style).styleOverride)
        XCTAssertFalse(style.hasLiveOverride(twoColumns: true))
        XCTAssertFalse(style.hasLiveFieldsInTwoColumns)
        XCTAssertNil(style.program(twoColumns: true))
        let named = transition(style, twoColumns: true)
        XCTAssertEqual(named.styleOverride?.command, "ps@custom")
        XCTAssertEqual(named.styleOverride?.resetsTopSkip, true)
        XCTAssertNil(named.headOnlyStyle)
        style.setClassHead(-3, once: true)
        XCTAssertTrue(style.hasLiveFieldsInTwoColumns)
        XCTAssertNil(transition(style, twoColumns: true).styleOverride)
        style.consumePage()
        XCTAssertEqual(style.program(twoColumns: true), 17)
        guard case .program(17)? = transition(style).headOnlyStyle else { return XCTFail("Lost regular head program") }
    }

    func testDetachedFrameReturnsOnlyThePendingPage() {
        var parent = RunningPageStyle()
        parent.select(.plain)
        parent.selectOnce(.headings, command: "ps@once", head: -1)
        parent.overrideError = "pending"
        var frame = parent
        frame.consumePage()
        frame.select(.headings, head: 3)
        frame[plainOnce: false].prefix = "inside"
        frame.format = .gobble
        frame.headError = "detached"
        frame.overrideError = "detached override"
        parent.adoptConsumedState(from: frame)
        XCTAssertTrue(parent.isRegularPlain)
        XCTAssertEqual(parent.overrideError, "pending")
        XCTAssertNil(parent.selectedHeadError)
        XCTAssertTrue(parent.selectedPlain.isDefault)
        XCTAssertEqual(parent.format, .arabic)
        XCTAssertEqual(transition(parent).standardFontLocalHookStyle, .plain)
        frame.selectOnce(.plain, command: "ps@inner")
        frame[plainOnce: true].size = 23
        parent.adoptConsumedState(from: frame)
        XCTAssertEqual(transition(parent).styleOverride?.command, "ps@inner")
        XCTAssertEqual(transition(parent).overrideFolioSize, 23)
        XCTAssertEqual(parent.overrideError, "pending")
        parent.selectOnce(.headings)
        XCTAssertNil(parent.selectedHeadError)
    }

    func testPackedAndBlankPagesPreserveTheCorrectResetProtocol() {
        var style = RunningPageStyle()
        let reset = RunningFieldReset(classHeadID: 7, indexed: false, localEquations: false, sloppy: .standard)
        let packed = RunningPageMaterial(fieldReset: reset, header: BarenPage(widthSP: 100, heightSP: 120))
        XCTAssertTrue(transition(style).usesLiveEmptyFields)
        style.select(.plain)
        style.ink = RGBComponents(packed: 0x123456)
        XCTAssertNil(transition(style).standardFontLocalHookStyle)
        XCTAssertEqual(transition(style).standardParagraphResetStyle, .plain)
        let replay = transition(style, packed: packed)
        XCTAssertEqual(replay.runningFieldReset?.classHeadID, 7)
        XCTAssertNil(replay.standardParagraphResetStyle)
        style.selectOnce(.headings, command: "ps@once")
        style.insertBlankVerso()
        let blank = transition(style, packed: packed)
        XCTAssertFalse(blank.usesLiveEmptyFields)
        XCTAssertEqual(blank.standardParagraphResetStyle, .empty)
        XCTAssertNil(blank.styleOverride)
        XCTAssertNil(blank.runningFieldReset)
    }
}
