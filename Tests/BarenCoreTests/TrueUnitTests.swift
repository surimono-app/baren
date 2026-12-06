import XCTest
@testable import BarenCore

final class TrueUnitTests: XCTestCase {
    func testMagnificationsAgainstPdfTeX() throws {
        let units = [".5truein","1truept","1.234567truecm","2.99999truebp","2.6truesp",
                     "3truecc","-28truemm","0.00123truedd","1.8truepc","1.5 TRUE in"]
        let expected: [Int:[Int]] = [
            1000: [2368143,65536,2302084,197344,2,2524467,-5221103,86,1415580,7104430],
            1200: [1973404,54613,1918398,164453,2,2103722,-4350918,71,1179648,5920358],
            1440: [1644503,45511,1598646,137043,1,1753097,-3625765,59,983040,4933583],
            32768: [72270,2000,70249,6021,0,77040,-159335,2,43200,216810],
            333: [7111512,196804,6913137,592625,7,7580976,-15678987,260,4250988,21334609],
        ]
        for (mag, values) in expected {
            var code = "\\mag=\(mag)\\relax "
            for unit in units { code += "\\dimen0=\(unit)\\relax\\typeout{\\number\\dimen0}" }
            let result = try TeXEngine.evaluate(entry: "main.tex", files: ["main.tex":code])
            XCTAssertEqual(result.messages, values.map(String.init))
        }
    }
    func testUnsupportedAndInconsistentMagnifications() {
        for code in [#"{\mag=1200 \dimen0=1truept}\dimen0=1truept"#, #"\mag=0 \dimen0=1truein"#,
                     #"\mag=32769 \dimen0=1truept"#, #"\dimen0=2trueem"#, #"\mag=1200 A\bye"#] {
            XCTAssertThrowsError(try TeXEngine.evaluate(entry:"main.tex", files:["main.tex":code])) {
                XCTAssertEqual(($0 as? EngineDiagnostic)?.point.file, "main.tex")
            }
        }
    }
}
