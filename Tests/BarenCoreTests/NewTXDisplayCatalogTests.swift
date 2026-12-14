#if !os(WASI)
import XCTest
@testable import BarenCore

final class NewTXDisplayCatalogTests: XCTestCase {
    func testSHA256OfEmptySingleBlockAndPaddedTwoBlockInputs() {
        XCTAssertEqual(DisplayCatalogDigest.sha256(Data()),
                       "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855")
        XCTAssertEqual(DisplayCatalogDigest.sha256(Data("abc".utf8)),
                       "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
        let message = "abcdbcdecdefdefgefghfghighijhijkijkljklmklmnlmnomnopnopq"
        XCTAssertEqual(DisplayCatalogDigest.sha256(Data(message.utf8)),
                       "248d6a61d20638b8e5c026930c3e6039a33ce45964ff2167f6ecedd419db06c1")
    }

    func testIncorrectCatalogSizeAndDigestAreRejectedBeforeDecoding() {
        for input in [Data("{}".utf8), Data(count: NewTXDisplayCatalog.byteCount)] {
            XCTAssertThrowsError(try NewTXDisplayCatalog(data: input)) { error in
                XCTAssertTrue(String(describing: error).contains("Unexpected NewTX display catalog"))
            }
        }
    }
}
#endif
