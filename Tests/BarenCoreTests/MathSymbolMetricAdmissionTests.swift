import Foundation
import XCTest
@testable import BarenCore

final class MathSymbolMetricAdmissionTests: XCTestCase {
    private let descriptor = "OMS/cmsy/m/n"
    private let sizes = NFSSMathSizes(text: 655_360, script: 458_752, scriptscript: 327_680)
    private let styles: [MathStyle] = [.text, .script, .scriptscript]
    private let numbers = [5, 6] + Array(8...22)

    private func request(_ style: MathStyle) -> NFSSSelectionKey {
        NFSSSelectionKey(descriptor: descriptor, size: sizes.size(style))
    }

    private func font(_ name: String, _ size: Int64) -> NFSSPhysicalFont {
        NFSSPhysicalFont(name: name, sizeSP: size, hyphen: 45, skew: nil)
    }

    private func cmSelections() -> [NFSSSelectionKey: NFSSPhysicalFont] {
        [
            request(.text): font("cmsy10", sizes.text),
            request(.script): font("cmsy7", sizes.script),
            request(.scriptscript): font("cmsy5", sizes.scriptscript)
        ]
    }

    private func cmMetrics() throws -> [String: TeXFontMetrics] {
        [
            "cmsy10": try TeXFontMetrics(data: Data(PackageResources.cmsy10_tfm)),
            "cmsy7": try TeXFontMetrics(data: Data(PackageResources.cmsy7_tfm)),
            "cmsy5": try TeXFontMetrics(data: Data(PackageResources.cmsy5_tfm))
        ]
    }

    private func syntheticMetric(parameterCount: Int) throws -> TeXFontMetrics {
        // A well-formed characterless TFM: 6 count words, 2 header words
        // and four zero dimension entries. Omit only trailing fontdimens.
        var parameters = [UInt32](repeating: 0, count: parameterCount)
        parameters[4] = 0xFFF8_0000 // -0.5 of the selected size
        parameters[5] = 0x0010_0000 // one quad
        let counts: [UInt16] = [UInt16(12 + parameterCount), 2, 1, 0, 1, 1, 1, 1, 0, 0, 0, UInt16(parameterCount)]
        let words: [UInt32] = [0, 0x00A0_0000, 0, 0, 0, 0] + parameters
        let countsBytes = counts.flatMap { [UInt8($0 >> 8), UInt8(truncatingIfNeeded: $0)] }
        let wordsBytes = words.flatMap { word in
            [24, 16, 8, 0].map { UInt8(truncatingIfNeeded: word >> $0) }
        }
        return try TeXFontMetrics(data: Data(countsBytes + wordsBytes))
    }

    func testAdmitsAllRequiredStockCMSymbolDimensionsWithoutChangingFontSelection() throws {
        let selected = cmSelections()
        let result = try MathRoleMetricAdmission.admit(
            .symbols, descriptor: descriptor, sizes: sizes, selected: selected, metricsByName: try cmMetrics()
        )
        // Exact scaled fix_words for the bundled cmsy10, cmsy7 and cmsy5,
        // in TFM parameter order; no values obtained from MathLayout fallback.
        let expected: [[Int64]] = [
            [282168, 655361, 443356, 258036, 290803, 449545, 225995, 270593, 237825,
             189326, 98303, 162016, 253040, 32768, 1566310, 661913, 163840],
            [197518, 537033, 335950, 176116, 216166, 345050, 157909, 230542, 197774,
             131071, 65536, 131071, 162018, 32767, 779877, 530841, 114688],
            [141084, 482424, 303183, 126964, 165194, 335950, 174295, 165005, 132236,
             96484, 65535, 131071, 162020, 32768, 648805, 465305, 81920]
        ]
        for (style, values) in zip(styles, expected) {
            let admitted = result.metrics(for: style)
            let expectedRequest = request(style)
            let physical = try XCTUnwrap(selected[expectedRequest])
            XCTAssertEqual(admitted.request, expectedRequest)
            XCTAssertEqual(admitted.physical, FontInstance(name: physical.name, size: physical.sizeSP))
            XCTAssertEqual(admitted.parametersSP, Dictionary(uniqueKeysWithValues: zip(numbers, values)))
        }
        XCTAssertEqual(result.metrics(for: .display).request, request(.text))
        XCTAssertEqual(result.metrics(for: .display).parametersSP, result.metrics(for: .text).parametersSP)
    }

    func testResolvedSizeIsNotTheRequestedOrDesignSizeAndZeroIsPresent() throws {
        var selected = cmSelections()
        selected[request(.script)] = font("synthetic", 393_216)
        var metrics = try cmMetrics()
        metrics["synthetic"] = try syntheticMetric(parameterCount: 22)
        let script = try MathRoleMetricAdmission.admit(
            .symbols, descriptor: descriptor, sizes: sizes, selected: selected, metricsByName: metrics
        ).metrics(for: .script)
        XCTAssertEqual(script.request.size, 458_752)
        XCTAssertEqual(script.physical, FontInstance(name: "synthetic", size: 393_216))
        XCTAssertEqual(script.parametersSP.keys.sorted(), numbers)
        XCTAssertEqual(script.parametersSP[5], -196_608)
        XCTAssertEqual(script.parametersSP[6], 393_216)
        XCTAssertEqual(script.parametersSP[22], 0)
        XCTAssertNil(script.parametersSP[7])
    }

    func testAValidTFMWithoutItsLastMathParameterRejectsEveryStyleInTurn() throws {
        var metrics = try cmMetrics()
        let incomplete = try syntheticMetric(parameterCount: 21)
        XCTAssertEqual(incomplete.mathParameter(21, at: 393_216), 0)
        XCTAssertNil(incomplete.mathParameter(22, at: 393_216))
        metrics["truncated-role"] = incomplete
        for style in styles {
            var selected = cmSelections()
            selected[request(style)] = font("truncated-role", 393_216)
            XCTAssertThrowsError(try MathRoleMetricAdmission.admit(
                .symbols, descriptor: descriptor, sizes: sizes, selected: selected, metricsByName: metrics
            )) { error in
                XCTAssertEqual(error as? MathRoleMetricAdmission.Failure, .missingParameter(
                    style: style, font: FontInstance(name: "truncated-role", size: 393_216), number: 22
                ))
            }
        }
    }

    func testNoNearbySizeOtherDescriptorOrKnownMetricCanFillAMissingSelection() throws {
        var selected = cmSelections()
        let script = request(.script)
        let actual = try XCTUnwrap(selected.removeValue(forKey: script))
        selected[NFSSSelectionKey(descriptor: descriptor, size: script.size + 1)] = actual
        selected[NFSSSelectionKey(descriptor: "OMS/cmsy/b/n", size: script.size)] = actual
        let metrics = try cmMetrics()
        XCTAssertThrowsError(try MathRoleMetricAdmission.admit(
            .symbols, descriptor: descriptor, sizes: sizes, selected: selected, metricsByName: metrics
        )) { error in
            XCTAssertEqual(error as? MathRoleMetricAdmission.Failure, .unresolved(style: .script, request: script))
        }
    }

    func testMissingPhysicalNameAndInvalidSizesAreNotSilentlyReplaced() throws {
        let metrics = try cmMetrics()
        var selected = cmSelections()
        let missing = FontInstance(name: "not-in-metric-catalog", size: sizes.scriptscript)
        selected[request(.scriptscript)] = font(missing.name, missing.size)
        XCTAssertThrowsError(try MathRoleMetricAdmission.admit(
            .symbols, descriptor: descriptor, sizes: sizes, selected: selected, metricsByName: metrics
        )) { error in
            XCTAssertEqual(error as? MathRoleMetricAdmission.Failure, .missingMetric(style: .scriptscript, font: missing))
        }

        let invalid = FontInstance(name: "cmsy5", size: 1 << 27)
        selected[request(.scriptscript)] = font(invalid.name, invalid.size)
        XCTAssertThrowsError(try MathRoleMetricAdmission.admit(
            .symbols, descriptor: descriptor, sizes: sizes, selected: selected, metricsByName: metrics
        )) { error in
            XCTAssertEqual(error as? MathRoleMetricAdmission.Failure, .invalidPhysicalSize(style: .scriptscript, font: invalid))
        }

        let invalidRequests = NFSSMathSizes(text: sizes.text, script: 0, scriptscript: sizes.scriptscript)
        XCTAssertThrowsError(try MathRoleMetricAdmission.admit(
            .symbols, descriptor: descriptor, sizes: invalidRequests, selected: selected, metricsByName: metrics
        )) { error in
            XCTAssertEqual(error as? MathRoleMetricAdmission.Failure, .invalidRequestedSize(style: .script, sizeSP: 0))
        }
    }

    func testMalformedDescriptorCannotBeAdmittedEvenWithAllDataSupplied() throws {
        let malformed = "OMS//m/n"
        let selected = Dictionary(uniqueKeysWithValues: styles.map { style in
            (NFSSSelectionKey(descriptor: malformed, size: sizes.size(style)), font("cmsy10", 655_360))
        })
        XCTAssertThrowsError(try MathRoleMetricAdmission.admit(
            .symbols, descriptor: malformed, sizes: sizes, selected: selected, metricsByName: try cmMetrics()
        )) { error in
            XCTAssertEqual(error as? MathRoleMetricAdmission.Failure, .invalidDescriptor(malformed))
        }
    }
}
