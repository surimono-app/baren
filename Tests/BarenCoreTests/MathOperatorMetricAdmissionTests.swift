import Foundation
import XCTest
@testable import BarenCore

final class MathOperatorMetricAdmissionTests: XCTestCase {
    private typealias Gate = MathOperatorMetricAdmission
    private let cm = "OT1/cmr/m/n"
    private let times = "OT1/ztmcm/m/n"
    private let stock = NFSSMathSizes(text: 655_360, script: 458_752, scriptscript: 327_680)
    private let timesSizes = NFSSMathSizes(text: 655_360, script: 484_966, scriptscript: 393_216)

    private func dims(_ w: Int64, _ h: Int64, _ d: Int64, _ i: Int64 = 0) -> Gate.Dimensions {
        Gate.Dimensions(advanceSP: w, heightSP: h, depthSP: d, italicCorrectionSP: i)
    }

    private func selection(_ name: String, _ size: Int64) -> NFSSPhysicalFont {
        NFSSPhysicalFont(name: name, sizeSP: size, hyphen: 45, skew: nil)
    }

    private func cmr10() throws -> TeXFontMetrics {
        try TeXFontMetrics(data: Data(PackageResources.cmr10_tfm))
    }

    // WIDTH0 and F0: Tests/Fixtures/mathptmx-reference/reference.json.
    // Additional independent pdfTeX 1.40.26 primitive measurements in sp:
    // load each named TFM at the indicated scale and read \fontcharwd,
    // \fontcharht, \fontchardp and \fontcharic. No DVI or VF expansion here.
    func testBundledOperatorZeroMatchesAllThreeOriginalStockScales() throws {
        let selected = [
            NFSSSelectionKey(descriptor: cm, size: stock.text): selection("cmr10", stock.text),
            NFSSSelectionKey(descriptor: cm, size: stock.script): selection("cmr7", stock.script),
            NFSSSelectionKey(descriptor: cm, size: stock.scriptscript): selection("cmr5", stock.scriptscript)
        ]
        let metrics = [
            "cmr10": try cmr10(),
            "cmr7": try TeXFontMetrics(data: Data(PackageResources.cmr7_tfm)),
            "cmr5": try TeXFontMetrics(data: Data(PackageResources.cmr5_tfm))
        ]
        let probes: [(MathStyle, String, Int64, Gate.Dimensions)] = [
            (.display, "cmr10", 655360, dims(327681, 422343, 0)),
            (.text, "cmr10", 655360, dims(327681, 422343, 0)),
            (.script, "cmr7", 458752, dims(261235, 295640, 0)),
            (.scriptscript, "cmr5", 327680, dims(223008, 211171, 0))
        ]
        for (style, name, size, dimensions) in probes {
            let reference = Gate.Reference(descriptor: cm, physical: FontInstance(name: name, size: size),
                                           slot: 48, dimensions: dimensions)
            try Gate.verify(reference, style: style, sizes: stock, selected: selected, metricsByName: metrics)
        }
    }

    func testPhysicalScaleNotRequestAndItalicNotAddedToAdvance() throws {
        let key = NFSSSelectionKey(descriptor: cm, size: stock.script)
        let reference = Gate.Reference(descriptor: cm, physical: FontInstance(name: "cmr10", size: 484966),
                                       slot: 102, dimensions: dims(148184, 336782, 0, 37720))
        try Gate.verify(reference, style: .script, sizes: stock, selected: [key: selection("cmr10", 484966)],
                        metricsByName: ["cmr10": try cmr10()])
    }

    func testEveryDimensionMattersAndNegativeDepthIsNotClamped() throws {
        let key = NFSSSelectionKey(descriptor: cm, size: stock.text)
        let face = FontInstance(name: "cmr10", size: stock.text)
        let metrics = ["cmr10": try cmr10()]
        let actual = dims(509726, 240435, -87245)
        func verify(_ dimensions: Gate.Dimensions) throws {
            let reference = Gate.Reference(descriptor: cm, physical: face, slot: 61, dimensions: dimensions)
            try Gate.verify(reference, style: .text, sizes: stock,
                            selected: [key: selection(face.name, face.size)], metricsByName: metrics)
        }
        try verify(actual)
        for wrong in [dims(509725, 240435, -87245), dims(509726, 240436, -87245),
                      dims(509726, 240435, 0), dims(509726, 240435, -87245, 1)] {
            XCTAssertThrowsError(try verify(wrong)) { error in
                XCTAssertEqual(error as? Gate.Failure, .differentDimensions(
                    font: face, slot: 61, expected: wrong, actual: actual
                ))
            }
        }
    }

    func testSameAdvanceCannotSubstituteAnotherFaceScaleOrMislabeledMetric() throws {
        let key = NFSSSelectionKey(descriptor: times, size: timesSizes.script)
        let face = FontInstance(name: "zptmcm7t", size: timesSizes.script)
        let reference = Gate.Reference(descriptor: times, physical: face, slot: 48,
                                       dimensions: dims(242483, 324439, 7512))
        let other = try cmr10()
        XCTAssertEqual(other.width(of: 48, at: timesSizes.script), reference.dimensions.advanceSP)
        for wrong in [FontInstance(name: "cmr10", size: face.size),
                      FontInstance(name: face.name, size: face.size + 1)] {
            XCTAssertThrowsError(try Gate.verify(
                reference, style: .script, sizes: timesSizes, selected: [key: selection(wrong.name, wrong.size)],
                metricsByName: [wrong.name: other]
            )) { error in
                XCTAssertEqual(error as? Gate.Failure, .differentFace(expected: face, actual: wrong))
            }
        }
        XCTAssertThrowsError(try Gate.verify(
            reference, style: .script, sizes: timesSizes, selected: [key: selection(face.name, face.size)],
            metricsByName: [face.name: other]
        )) { error in
            XCTAssertEqual(error as? Gate.Failure, .differentDimensions(
                font: face, slot: 48, expected: reference.dimensions, actual: self.dims(242483, 312533, 0)
            ))
        }
    }

    func testExactSelectionMetricAndPresentSlotAreRequiredEvenWhenAllValuesAreZero() throws {
        let key = NFSSSelectionKey(descriptor: cm, size: stock.text)
        let face = FontInstance(name: "cmr10", size: stock.text)
        let reference = Gate.Reference(descriptor: cm, physical: face, slot: 128, dimensions: dims(0, 0, 0))
        let font = selection(face.name, face.size)
        let metric = try cmr10()
        func verify(_ selected: [NFSSSelectionKey: NFSSPhysicalFont], _ metrics: [String: TeXFontMetrics]) throws {
            try Gate.verify(reference, style: .text, sizes: stock, selected: selected, metricsByName: metrics)
        }
        let near = NFSSSelectionKey(descriptor: cm, size: key.size + 1)
        let foreign = NFSSSelectionKey(descriptor: times, size: key.size)
        XCTAssertThrowsError(try verify([near: font, foreign: font], [face.name: metric])) { error in
            XCTAssertEqual(error as? Gate.Failure, .unresolved(key))
        }
        XCTAssertThrowsError(try verify([key: font], ["cmr7": metric])) { error in
            XCTAssertEqual(error as? Gate.Failure, .missingMetric(face))
        }
        XCTAssertThrowsError(try verify([key: font], [face.name: metric])) { error in
            XCTAssertEqual(error as? Gate.Failure, .missingSlot(font: face, slot: 128))
        }
    }

    func testInvalidRoleAndOutOfRangeSizesDoNotProceedToLookup() throws {
        func check(_ descriptor: String, _ requested: Int64, _ physical: Int64, _ failure: Gate.Failure) {
            let face = FontInstance(name: "cmr10", size: physical)
            let reference = Gate.Reference(descriptor: descriptor, physical: face, slot: 48, dimensions: dims(0, 0, 0))
            let sizes = NFSSMathSizes(text: requested, script: 458752, scriptscript: 327680)
            XCTAssertThrowsError(try Gate.verify(
                reference, style: .text, sizes: sizes, selected: [:], metricsByName: [:]
            )) { error in
                XCTAssertEqual(error as? Gate.Failure, failure)
            }
        }
        for wrong in ["OML/ztmcm/m/it", "OT1//m/n", "OT1/cmr/m/n/"] {
            check(wrong, stock.text, stock.text, .invalidDescriptor(wrong))
        }
        for wrong in [Int64(0), -1, 1 << 27] {
            check(cm, wrong, stock.text, .invalidRequest(NFSSSelectionKey(descriptor: cm, size: wrong)))
            check(cm, stock.text, wrong, .invalidReference(FontInstance(name: "cmr10", size: wrong)))
        }
    }

    func testOriginalTimesOperatorAtAllThreeRecordedScalesWithExplicitPinnedTFM() throws {
        // A requested external comparison must read the exact TFM from
        // that tree, even when the same metric is embedded in the package.
        guard let root = ProcessInfo.processInfo.environment["BAREN_REFERENCE_TEXMF_DIST"], !root.isEmpty else {
            throw XCTSkip("Set BAREN_REFERENCE_TEXMF_DIST for the original zptmcm7t metric probe")
        }
        let tree = URL(fileURLWithPath: root, isDirectory: true).resolvingSymlinksInPath()
        let path = tree.appendingPathComponent("fonts/tfm/adobe/times/zptmcm7t.tfm").resolvingSymlinksInPath()
        guard path.pathComponents.starts(with: tree.pathComponents),
              try path.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true else {
            return XCTFail("Original operator metric must be a regular file in the configured TEXMF tree")
        }
        let handle = try FileHandle(forReadingFrom: path)
        defer { try? handle.close() }
        guard try handle.seekToEnd() == 2172 else { return XCTFail("Unexpected original metric length") }
        try handle.seek(toOffset: 0)
        let data = try XCTUnwrap(handle.read(upToCount: 2173))
        guard data.count == 2172,
              DisplayCatalogDigest.sha256(data) == "366b0b709ad0ebed1389ea6e73f99bd377f02ba03cddc53ade9730771b499b13" else {
            return XCTFail("Original zptmcm7t.tfm does not match the retained reference")
        }
        XCTAssertEqual(data, Data(PackageResources.zptmcm7t_tfm))
        try checkTimesOperator(TeXFontMetrics(data: data))
    }

    func testEmbeddedTimesOperatorAtAllThreeRecordedScales() throws {
        try checkTimesOperator(PSNFSSMath.operators.metrics())
    }

    func testVirtualAdvancesFromMathptmxReference() throws {
        // DVI from mathptmx.tex, including a script x and two variable operators.
        let rows: [(PSNFSSMath, String, String, UInt8, Int64, Int64)] = [
            (.letters, "zptmcm7m", "OML/ztmcm/m/it", 11, 655360, 413528),
            (.letters, "zptmcm7m", "OML/ztmcm/m/it", 120, 484966, 215322),
            (.symbols, "zptmcm7y", "OMS/ztmcm/m/n", 20, 655360, 509208),
            (.largeSymbols, "zptmcm7v", "OMX/ztmcm/m/n", 115, 655360, 655360),
            (.largeSymbols, "zptmcm7v", "OMX/ztmcm/m/n", 88, 655360, 672391)
        ]
        XCTAssertEqual(PSNFSSMath.operators.descriptor, times)
        XCTAssertNil(PSNFSSMath(rawValue: "ptmr7t"))
        for (role, name, descriptor, slot, size, advance) in rows {
            XCTAssertEqual(role.rawValue, name)
            XCTAssertEqual(role.descriptor, descriptor)
            XCTAssertEqual(try role.metrics().width(of: slot, at: size), advance)
        }
    }

    private func checkTimesOperator(_ metric: TeXFontMetrics) throws {
        let name = "zptmcm7t"
        let selected = [
            NFSSSelectionKey(descriptor: times, size: timesSizes.text): selection(name, 655360),
            NFSSSelectionKey(descriptor: times, size: timesSizes.script): selection(name, 484966),
            NFSSSelectionKey(descriptor: times, size: timesSizes.scriptscript): selection(name, 393216)
        ]
        let probes: [(MathStyle, Int64, UInt8, Gate.Dimensions)] = [
            (.text, 655360, 0, dims(395175, 438432, 0)),
            (.text, 655360, 10, dims(503311, 447603, 0)),
            (.text, 655360, 43, dims(509208, 380760, 53408)),
            (.text, 655360, 48, dims(327680, 438432, 10152)),
            (.text, 655360, 49, dims(327680, 438432, 0)),
            (.text, 655360, 50, dims(327680, 438432, 0)),
            (.text, 655360, 51, dims(327680, 438432, 10152)),
            (.text, 655360, 61, dims(509208, 239855, -87160)),
            (.script, 484966, 43, dims(376813, 281762, 39521)),
            (.script, 484966, 48, dims(242483, 324439, 7512)),
            (.script, 484966, 49, dims(242483, 324439, 0)),
            (.script, 484966, 50, dims(242483, 324439, 0)),
            (.script, 484966, 61, dims(376813, 177493, -64499)),
            (.scriptscript, 393216, 48, dims(196608, 263059, 6091)),
            (.scriptscript, 393216, 50, dims(196608, 263059, 0))
        ]
        for (style, size, slot, dimensions) in probes {
            let reference = Gate.Reference(descriptor: times, physical: FontInstance(name: name, size: size),
                                           slot: slot, dimensions: dimensions)
            try Gate.verify(reference, style: style, sizes: timesSizes, selected: selected, metricsByName: [name: metric])
        }
    }
}
