import XCTest
@testable import BarenCore

final class BibliographyLocaleTests: XCTestCase {
    private func key(_ s: String, _ language: BibliographyCollation, upper: Bool = false) throws -> BibliographyKey {
        try BibliographyKey(s, collation: language, upperFirst: upper, checkpoint: {})
    }

    func testSpanishStandardLetterBetweenNAndO() throws {
        let en = try key("N", .standard)
        let enye = try key("Ñ", .spanish)
        XCTAssertEqual(en.primary, try key("Ñ", .standard).primary)
        XCTAssertEqual(enye.primary, [0x2119])
        XCTAssertTrue(en.primary.lexicographicallyPrecedes(enye.primary))
        XCTAssertTrue(enye.primary.lexicographicallyPrecedes(try key("o", .spanish).primary))
        XCTAssertEqual(enye, try key("N\u{303}", .spanish))
        XCTAssertEqual(try key("Ññ", .spanish, upper: true).tertiary, [2, 8])
        XCTAssertEqual(try key("ch ll", .spanish), try key("ch ll", .standard))
    }

    func testSwedishFinalLettersAndRelatedNames() throws {
        let end = try key("åäö", .swedish)
        XCTAssertEqual(end.primary, [0x22FB, 0x22FC, 0x22FD])
        XCTAssertEqual(end, try key("a\u{30A}a\u{308}o\u{308}", .swedish))
        XCTAssertEqual(try key("\u{212B}", .swedish), try key("\u{C5}", .swedish))
        XCTAssertEqual(try key("Å", .standard).primary, try key("A", .standard).primary)
        XCTAssertEqual(try key("Å", .swedish).primary, try key("Ǻ", .swedish).primary)
        XCTAssertNotEqual(try key("Å", .swedish), try key("Ǻ", .swedish))
        let variants = try key("öøőœô", .swedish)
        XCTAssertEqual(variants.primary, Array(repeating: 0x22FD, count: 5))
        XCTAssertEqual(variants.secondary, [0x20, 0x21, 0x22, 0x23, 0x24])
        XCTAssertEqual(try key("O\u{338}", .swedish), try key("Ø", .swedish))
        XCTAssertEqual(try key("ę", .swedish).primary, try key("æ", .swedish).primary)
    }

    func testSwedishStandardProfileAndThorn() throws {
        let shared = try key("vw", .swedish)
        XCTAssertEqual(shared.primary, [0x2247, 0x2247])
        XCTAssertEqual(shared.secondary, [0x20, 0x21])
        XCTAssertNotEqual(try key("v", .standard).primary, try key("w", .standard).primary)
        XCTAssertEqual(try key("yüű", .swedish).secondary, [0x20, 0x21, 0x22])
        XCTAssertEqual(try key("dđð", .swedish).secondary, [0x20, 0x21, 0x22])
        XCTAssertEqual(try key("Þ", .swedish).primary, try key("TH", .swedish).primary)
        XCTAssertEqual(try key("Þþ", .swedish, upper: true).tertiary, [3, 3, 9, 9])
        XCTAssertEqual(try key("ᴭ", .swedish).tertiary, [0x14])
    }

    func testContractionsAcrossLowerClassesOnly() throws {
        for (s, combining, lang) in [("n", "\u{303}", BibliographyCollation.spanish), ("a", "\u{30A}", .swedish)] {
            let combined = s + combining
            let discontiguous = try key(s + "\u{323}" + combining, lang)
            XCTAssertEqual(discontiguous.primary, [lang == .spanish ? 0x2119 : 0x22FB])
            XCTAssertEqual(discontiguous.secondary, [0x20, 0x42])
            XCTAssertEqual(discontiguous, try key(combined + "\u{323}", lang))
            XCTAssertEqual(try key(s + "\u{301}" + combining, lang).primary, try key(s, lang).primary)
            XCTAssertEqual(try key(s + "\u{0}" + combining, lang).primary, try key(s, lang).primary)
        }
    }

    func testEveryTailoredStarterReachesItsPairInBothCases() throws {
        let cases: [(String, String, String)] = [
            ("dD", "\u{335}", "đĐ"), ("uU", "\u{308}", "üÜ"), ("uU", "\u{30B}", "űŰ"),
            ("aA", "\u{30A}", "åÅ"), ("aA", "\u{308}", "äÄ"), ("eE", "\u{328}", "ęĘ"),
            ("oO", "\u{308}", "öÖ"), ("oO", "\u{338}", "øØ"), ("oO", "\u{30B}", "őŐ"),
            ("oO", "\u{302}", "ôÔ"), ("nN", "\u{303}", "ñÑ"),
        ]
        for (starters, mark, expected) in cases {
            let lang: BibliographyCollation = starters == "nN" ? .spanish : .swedish
            for (letter, composed) in zip(starters, expected) {
                let input = String(letter) + mark
                XCTAssertEqual(try key(input, lang), try key(String(composed), lang))
                XCTAssertNotEqual(try key(input, lang), try key(input, .standard))
            }
        }
    }

    func testUntailoredTriplesAndRecentCombiningMark() throws {
        // A virama with the same combining class blocks the last component
        // of the Sinhala triple. The long solidus overlay has a lower class.
        for collation in [BibliographyCollation.standard, .spanish, .swedish] {
            let allowed = try key("\u{DD9}\u{DCF}\u{338}\u{DCA}", collation)
            XCTAssertEqual(allowed.primary, [0x2C9A])
            XCTAssertEqual(allowed.secondary, [0x20, 0x2F])
            XCTAssertEqual(try key("\u{DD9}\u{DCF}\u{94D}\u{DCA}", collation).primary,
                           [0x2C99, 0x2A3C, 0x2C9C])
            // U+10EFD was unassigned when the base weights shipped. Its
            // combining class is defined by the normalization version.
            let newer = try key("\u{438}\u{10EFD}\u{306}", collation)
            XCTAssertEqual(newer.primary, [0x23F2, 0xFBC2, 0x8EFD])
        }
    }
}
