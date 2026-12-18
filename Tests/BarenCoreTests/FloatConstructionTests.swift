import XCTest
@testable import BarenCore

final class FloatConstructionTests: XCTestCase {
    func testOnlyThePackedBoxCanPassItsBindingToTheQueue() throws {
        var state = FloatConstruction()
        let register = NativeFloatRegister(number: 8, placement: 17, tokens: [])
        XCTAssertFalse(state.pack())
        XCTAssertFalse(state.submit())
        XCTAssertTrue(state.open(register: register, penalty: -10_002))
        XCTAssertTrue(state.building)
        XCTAssertTrue(state.hasBox)
        XCTAssertNil(state.packedBox)
        XCTAssertFalse(state.beginSpan())
        XCTAssertFalse(state.open(register: nil, penalty: 0))
        XCTAssertFalse(state.submit())
        XCTAssertTrue(state.pack())
        XCTAssertFalse(state.building)
        XCTAssertFalse(state.pack())
        XCTAssertFalse(state.beginSpan())
        XCTAssertFalse(state.endSpan())
        let box = try XCTUnwrap(state.packedBox)
        XCTAssertEqual(box.register?.number, 8)
        XCTAssertEqual(box.register?.placement, 17)
        XCTAssertEqual(box.penalty, -10_002)
        XCTAssertTrue(state.submit())
        XCTAssertFalse(state.hasBox)
        XCTAssertNil(state.packedBox)
        XCTAssertFalse(state.submit())
    }

    func testSpanningWrapperMustDelegateAndCloseBeforeSubmission() throws {
        for packBeforeClose in [false, true] {
            var state = FloatConstruction()
            XCTAssertTrue(state.beginSpan())
            XCTAssertFalse(state.hasBox)
            XCTAssertFalse(state.beginSpan())
            XCTAssertFalse(state.endSpan())
            XCTAssertTrue(state.open(register: nil, penalty: -10_003))
            XCTAssertTrue(state.awaitingSpanClose)
            if packBeforeClose {
                XCTAssertTrue(state.pack())
                XCTAssertFalse(state.open(register: nil, penalty: 0))
                XCTAssertFalse(state.submit())
            }
            XCTAssertTrue(state.endSpan())
            XCTAssertFalse(state.endSpan())
            if !packBeforeClose { XCTAssertTrue(state.pack()) }
            let box = try XCTUnwrap(state.packedBox)
            XCTAssertNil(box.register)
            XCTAssertEqual(box.penalty, -10_003)
            XCTAssertTrue(state.submit())
            XCTAssertFalse(state.awaitingSpanClose)
            XCTAssertTrue(state.open(register: nil, penalty: -10_002))
            XCTAssertTrue(state.pack())
            XCTAssertEqual(state.packedBox?.penalty, -10_002)
        }
    }
}
