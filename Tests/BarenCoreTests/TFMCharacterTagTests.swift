import Foundation
import XCTest
import BarenParagraph

final class TFMCharacterTagTests: XCTestCase {
    // The default first slot is A. The low ten bits of a
    // character record hold its tag and the index used by that tag.
    private let plain: UInt32 = 0x0110_0000
    private let missing: UInt32 = 0x0010_0000

    private func read(_ slots: [UInt32], first: UInt16 = 65, ligKern: [UInt32] = [],
                      kern: [UInt32] = [], recipes: [UInt32] = []) throws -> TeXFontMetrics {
        let dimensions: [UInt32] = [0, 0x0008_0000, 0, 0x000c_0000, 0, 0]
        var words: [UInt32] = [0, 10 << 20]
        words += slots
        words += dimensions
        words += ligKern
        words += kern
        words += recipes
        let counts: [UInt16] = [
            UInt16(words.count + 6), 2, first, first + UInt16(slots.count - 1), 2, 2, 1, 1,
            UInt16(ligKern.count), UInt16(kern.count), UInt16(recipes.count), 0
        ]
        let data = Data(counts.flatMap { withUnsafeBytes(of: $0.bigEndian) { Array($0) } }
            + words.flatMap { withUnsafeBytes(of: $0.bigEndian) { Array($0) } })
        return try TeXFontMetrics(data: data)
    }

    func testOnlyPresentCharactersUseTheirProgramsAndVariants() throws {
        for slot in [missing, plain] {
            let present = slot == plain
            let lig = try read([plain, slot | 0x0100], ligKern: [0x8041_0041])
            XCTAssertEqual(lig.pairAction(after: 66, before: 65),
                           present ? .ligature(operation: 0, replacement: 65) : nil)
            let kern = try read([plain, slot | 0x0100], ligKern: [0x8041_8000], kern: [0x0004_0000])
            XCTAssertEqual(kern.pairAction(after: 66, before: 65), present ? .kern(0x0004_0000) : nil)
            let larger = try read([plain, slot | 0x0241])
            XCTAssertEqual(larger.delimiterVariant(of: 66), present ? .larger(65) : nil)
            let ext = try read([plain, slot | 0x0300], recipes: [65])
            XCTAssertEqual(ext.delimiterVariant(of: 66),
                           present ? .extensible(top: nil, middle: nil, bottom: nil, repeatSlot: 65) : nil)
        }
    }

    private func assertInvalidIndex(_ slots: [UInt32], first: UInt16 = 65, ligKern: [UInt32] = [],
                                    recipes: [UInt32] = [], file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertThrowsError(try read(slots, first: first, ligKern: ligKern, recipes: recipes),
                             file: file, line: line) {
            XCTAssertEqual($0 as? TeXFontMetrics.ParseError, .invalidCharacterIndex, file: file, line: line)
        }
    }

    func testProgramAndRecipeIndicesAreValidatedEvenForMissingCharacters() {
        let program: UInt32 = 0x8041_0041
        for slot in [missing, plain] {
            assertInvalidIndex([plain, slot | 0x0100])
            assertInvalidIndex([plain, slot | 0x0101], ligKern: [program])
            assertInvalidIndex([plain, slot | 0x0300])
            assertInvalidIndex([plain, slot | 0x0301], recipes: [65])
            XCTAssertNoThrow(try read([plain, slot | 0x0101], ligKern: [program, program]))
            assertInvalidIndex([plain, slot | 0x0102], ligKern: [program, program])
            XCTAssertNoThrow(try read([plain, slot | 0x0301], recipes: [65, 65]))
            assertInvalidIndex([plain, slot | 0x0302], recipes: [65, 65])
            XCTAssertNoThrow(try read([plain, slot | 0x00ff]))
        }
    }

    func testFullRangeChainCanReachZeroButCannotLoopBackTo255() {
        for slot in [missing, plain] {
            var records = [plain]
            for index in 1...255 {
                let value = index == 66 ? slot : plain
                records.append(value | 0x0200 | UInt32(index - 1))
            }
            XCTAssertNoThrow(try read(records, first: 0))
            records[0] = plain | 0x02ff
            assertInvalidIndex(records, first: 0)
        }
    }

    func testLargerCharacterListsMustStayInRangeAndEnd() {
        for slot in [missing, plain] {
            XCTAssertNoThrow(try read([plain | 0x0242, slot | 0x0243, plain]))
            XCTAssertNoThrow(try read([plain, slot | 0x0241, plain | 0x0242]))
            XCTAssertNoThrow(try read([plain | 0x0243, slot, plain | 0x0242]))
            for records in [[plain, slot | 0x0240], [plain, slot | 0x0243], [plain, slot | 0x0242],
                            [plain | 0x0242, slot | 0x0241], [plain | 0x0243, slot | 0x0241, plain | 0x0242],
                            [plain, slot | 0x0243, plain | 0x0242]] {
                assertInvalidIndex(records)
            }
        }
    }
}
