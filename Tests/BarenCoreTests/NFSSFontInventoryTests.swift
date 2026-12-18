import XCTest
@testable import BarenCore

final class NFSSFontInventoryTests: XCTestCase {
    private let a = FontInstance(name: "cmr10", size: 10 * 65_536)
    private let b = FontInstance(name: "cmtt9", size: 9 * 65_536)

    func testChildCopiesAcquisitionsAndPhysicalFontMergeIsSelective() throws {
        let parent = EngineJob(project: .memory(["main.tex": .text("")]))
        try parent.rememberNativeBodyFontCache("body", font: a)
        parent.nfssFonts.recordAcquisition(a, hyphen: 45)
        let child = EngineJob(project: parent.project)
        child.inheritTeXState(from: parent)
        XCTAssertEqual(child.nfssFonts.body["body"], a)
        XCTAssertTrue(child.nfssFonts.physical.contains(a))
        XCTAssertEqual(child.nfssFonts.bodyHyphenation[a.name], true)
        try child.rememberNativeBodyFontCache("head", font: b)
        child.nfssFonts.recordAcquisition(b, hyphen: -1)
        XCTAssertFalse(parent.nfssFonts.physical.contains(b))
        XCTAssertEqual(child.nfssFonts.bodyHyphenation[b.name], false)
        parent.nfssFonts.includePhysicalFonts(from: child.nfssFonts)
        XCTAssertEqual(parent.nfssFonts.physical, [a, b])
        XCTAssertNil(parent.nfssFonts.body["head"])
        XCTAssertNil(parent.nfssFonts.bodyHyphenation[b.name])
        XCTAssertTrue(child.state.nativeNFSSFontCaches.contains(.control("head")))
        XCTAssertFalse(parent.state.nativeNFSSFontCaches.contains(.control("head")))
    }

    func testSubstitutionPreflightsOnlyNewNamesAtCapacity() {
        var fonts = NFSSFontInventory()
        for i in 0..<4095 { XCTAssertTrue(fonts.register(a, as: "prior/\(i)")) }
        XCTAssertFalse(fonts.canRegister(["A", "B"]))
        XCTAssertTrue(fonts.canRegister(["prior/1", "A"]))
        XCTAssertTrue(fonts.register(b, as: "A"))
        XCTAssertFalse(fonts.register(a, as: "B"))
        XCTAssertNil(fonts.body["B"])
        XCTAssertTrue(fonts.canRegister(["prior/1", "A"]))
        XCTAssertTrue(fonts.register(a, as: "A"))
        XCTAssertEqual(fonts.body["A"], a)
        XCTAssertEqual(fonts.body.count, 4096)
    }
}
