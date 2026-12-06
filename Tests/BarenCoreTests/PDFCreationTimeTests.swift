import XCTest
@testable import BarenCore

final class PDFCreationTimeTests: XCTestCase {
    func testPDFDateFormatsUTCAndFractionalOffsetsAcrossYearBoundary() {
        XCTAssertEqual(PDFCreationTime(seconds: 0, utcOffset: 0).pdfString, "D:19700101000000Z")
        XCTAssertEqual(PDFCreationTime(seconds: 0, utcOffset: -12_600).pdfString, "D:19691231203000-03'30'")
        XCTAssertEqual(PDFCreationTime(seconds: -1, utcOffset: 31_500).pdfString, "D:19700101084459+08'45'")
        XCTAssertEqual(PDFCreationTime(seconds: 951_827_697, utcOffset: 0).pdfString, "D:20000229123457Z")
    }
}
