import XCTest
@testable import BarenCore

final class BibliographyJapaneseTests: XCTestCase {
    private func key(_ field: String) throws -> BibliographyKey {
        try BibliographyKey(field, collation: .japanese, upperFirst: false, checkpoint: {})
    }

    func testJISRowsAndImplicitFallback() throws {
        let first = try key("亜唖娃阿")
        XCTAssertEqual(first.primary, [0x8000, 0x8001, 0x8002, 0x8003])
        XCTAssertEqual(first.fourth, [0x4E9C, 0x5516, 0x5A03, 0x963F])
        XCTAssertEqual(try key("一").primary, [0x804B])
        XCTAssertEqual(try key("一").fourth, [0x4E00])
        XCTAssertEqual(try key("\u{9FFC}").primary, [0xFB41, 0x9FFC])
        XCTAssertEqual(try key("\u{20000}").primary, [0xFB84, 0x8000])
        XCTAssertEqual(try key("\u{9FFC}").fourth, [0x9FFC, 0x9FFC])
    }

    func testEveryRankIncludingTheGapBetweenLevels() throws {
        let bytes = PackageResources.jis_dat
        var count = 0
        for cell in (15 * 94)..<(84 * 94) {
            let scalar = UInt16(bytes[cell * 2]) << 8 | UInt16(bytes[cell * 2 + 1])
            guard scalar != 0xFFFF else { continue }
            let character = try XCTUnwrap(Unicode.Scalar(scalar))
            XCTAssertEqual(try key(String(character)).primary, [UInt16(0x8000 + count)])
            count += 1
        }
        XCTAssertEqual(count, 6_355)
    }

    func testKanaSizeVoicingScriptAndWidth() throws {
        let plain = try key("は")
        let voiced = try key("ば")
        let halfVoiced = try key("ぱ")
        XCTAssertEqual(plain.primary, voiced.primary)
        XCTAssertEqual(plain.primary, halfVoiced.primary)
        XCTAssertEqual(plain.secondary, [0x20])
        XCTAssertEqual(voiced.secondary, [0x20, 0x37])
        XCTAssertEqual(halfVoiced.secondary, [0x20, 0x38])
        XCTAssertEqual(try key("ぁァあア").tertiary, [0xF, 0xF, 0x11, 0x11])
        XCTAssertEqual(try key("ぁァあア").fourth, [1, 2, 1, 2])
        XCTAssertEqual(try key("ピアノ"), try key("ﾋﾟｱﾉ"))
        XCTAssertEqual(try key("カ\u{3099}"), try key("ｶﾞ"))
        XCTAssertEqual(try key("Ｓｗｉｆｔ　１２３"), try key("Swift 123"))
        XCTAssertEqual(try key("\u{FF3C}\u{FFE3}").primary, [0x316, 0x209])
    }

    func testLengthDependsOnThePrecedingVowel() throws {
        for (letters, vowel) in [("ぁかャワガぱㇵ", "あ"), ("キじみゐビ", "い"),
                                 ("ュぐツっヴㇰ", "う"), ("ゑヱげぺヶ", "え"), ("ヲをヨごぽ", "お")] {
            for letter in letters {
                let s = String(letter)
                let result = try key(s + "ー")
                XCTAssertEqual(result.primary, try key(s + vowel).primary, s)
                XCTAssertEqual(result.tertiary.last, 7, s)
            }
        }
        XCTAssertEqual(try key("ｶﾞｰ"), try key("ガー"))
        XCTAssertEqual(try key("ｶﾞー"), try key("ガー"))
        XCTAssertEqual(try key("ガｰ").primary, [0x42E0, 0x1F60])
        XCTAssertEqual(try key("ンー").primary, [0x430A, 0x1F60])
        XCTAssertEqual(try key("アーー").primary, [0x42DA, 0x42DA, 0x1F60])
    }

    func testIterationMustMatchTheScript() throws {
        XCTAssertEqual(try key("かゝ").primary, try key("かか").primary)
        XCTAssertEqual(try key("かゝ").tertiary, [0x11, 0x10])
        XCTAssertEqual(try key("かゞ").secondary, [0x20, 0x20, 0x37])
        XCTAssertEqual(try key("カヽ").fourth, [2, 2])
        XCTAssertEqual(try key("かヽ").primary, [0x42E0, 0x1F61])
        XCTAssertEqual(try key("カゝ").primary, [0x42E0, 0x1F61])
        XCTAssertEqual(try key("キ\u{3099}ヽ").primary, [0x42E1, 0x42E1])
        XCTAssertEqual(try key("キ\u{309A}ー").primary, [0x42E1, 0x1F60])
        XCTAssertEqual(try key("々").primary, [0x1F57])
    }
}
