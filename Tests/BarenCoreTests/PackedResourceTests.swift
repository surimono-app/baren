import Foundation
import XCTest
@testable import BarenCore

final class PackedResourceTests: XCTestCase {
    private var root: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
    }

    private func matchesOriginal(_ bytes: [UInt8], _ path: String,
                                 file: StaticString = #filePath, line: UInt = #line) throws {
        let original = try Data(contentsOf: root.appendingPathComponent("Sources/BarenCore/" + path))
        XCTAssertEqual(Data(bytes), original, path, file: file, line: line)
    }

    func testFontMetricBytesMatchOriginalFiles() throws {
        try matchesOriginal(PackageResources.barenroman_tfm, "Resources/barenroman.tfm")
        try matchesOriginal(PackageResources.cmr10_tfm, "Resources/cmr10.tfm")
        try matchesOriginal(PackageResources.cmex10_tfm, "Resources/cmex10.tfm")
        try matchesOriginal(PackageResources.ecrm1000_tfm, "Resources/ecrm1000.tfm")
        try matchesOriginal(PackageResources.eurb10_tfm, "Resources/eurb10.tfm")
        try matchesOriginal(PackageResources.ptmr8t_tfm, "Resources/ptmr8t.tfm")
    }

    func testJapaneseMappingAndMetricBytesMatchOriginalFiles() throws {
        try matchesOriginal(PackageResources.aliases_dat, "JapaneseTables/aliases.dat")
        try matchesOriginal(PackageResources.blocks_dat, "JapaneseTables/blocks.dat")
        try matchesOriginal(PackageResources.jis_dat, "JapaneseTables/jis.dat")
        try matchesOriginal(PackageResources.display_dat, "JapaneseTables/display.dat")
        try matchesOriginal(PackageResources.ptex_shifts_dat, "JapaneseTables/ptex-shifts.dat")
        try matchesOriginal(PackageResources.upjisr_h_tfm, "JapaneseTables/upjisr-h.tfm")
        try matchesOriginal(PackageResources.ujlreq_v_jidori_tfm, "JapaneseTables/ujlreq-v-jidori.tfm")
    }

    func testLargeCompanionTableMatchesOriginalFile() throws {
        try matchesOriginal(PackageResources.BarenCompanionMetrics_bin, "Resources/BarenCompanionMetrics.bin")
    }
}
