import Foundation
import XCTest
@testable import BarenCore

final class MathExtensionMetricAdmissionTests: XCTestCase {
    private let descriptor = "OMX/cmex/m/n"
    private let styles: [MathStyle] = [.text, .script, .scriptscript]
    private let numbers = Array(8...13)
    private let requested = NFSSMathSizes(text: 655_360, script: 458_752, scriptscript: 327_680)

    private func key(_ style: MathStyle) -> NFSSSelectionKey {
        NFSSSelectionKey(descriptor: descriptor, size: requested.size(style))
    }

    private func physical(_ name: String, sizeSP: Int64) -> NFSSPhysicalFont {
        NFSSPhysicalFont(name: name, sizeSP: sizeSP, hyphen: 45, skew: nil)
    }

    private func selected(resolvedSizes: [Int64]) -> [NFSSSelectionKey: NFSSPhysicalFont] {
        Dictionary(uniqueKeysWithValues: zip(styles, resolvedSizes).map { style, size in
            (key(style), physical("cmex10", sizeSP: size))
        })
    }

    private func cmex() throws -> TeXFontMetrics {
        try TeXFontMetrics(data: Data(PackageResources.cmex10_tfm))
    }

    func testStockFixedExtensionUsesTheSameActualTenPointMetricForAllRequests() throws {
        let resolved = selected(resolvedSizes: [655_360, 655_360, 655_360])
        let result = try MathRoleMetricAdmission.admit(
            .extensions, descriptor: descriptor, sizes: requested, selected: resolved, metricsByName: ["cmex10": cmex()]
        )
        XCTAssertEqual(result.role, .extensions)
        // The bundled cmex10 TFM words #8...13, scaled at 10pt.
        let expected: [Int64] = [26_213, 72_818, 109_226, 131_071, 393_216, 65_536]
        for style in styles {
            let admitted = result.metrics(for: style)
            XCTAssertEqual(admitted.request, key(style))
            XCTAssertEqual(admitted.physical, FontInstance(name: "cmex10", size: 655_360))
            XCTAssertEqual(admitted.parametersSP, Dictionary(uniqueKeysWithValues: zip(numbers, expected)))
        }
        XCTAssertEqual(result.metrics(for: .display).request, key(.text))
        XCTAssertEqual(result.metrics(for: .display).parametersSP, result.metrics(for: .text).parametersSP)
    }

    func testExtensionParametersUseTheSeparateResolvedSizes() throws {
        // Use the bundled TFM, deliberately resolved at non-design sizes.
        // This verifies the numeric role, not a new NFSS rule or font family.
        let sizes: [Int64] = [655_360, 484_966, 393_216]
        let result = try MathRoleMetricAdmission.admit(
            .extensions, descriptor: descriptor, sizes: requested,
            selected: selected(resolvedSizes: sizes), metricsByName: ["cmex10": cmex()]
        )
        for (style, actual) in zip(styles, sizes) {
            XCTAssertEqual(result.metrics(for: style).request, key(style))
            XCTAssertEqual(result.metrics(for: style).physical.size, actual)
        }
        let script: [Int64] = [19_398, 53_885, 80_827, 96_993, 290_979, 48_496]
        let scriptscript: [Int64] = [15_728, 43_690, 65_536, 78_643, 235_929, 39_321]
        XCTAssertEqual(result.metrics(for: .script).parametersSP, Dictionary(uniqueKeysWithValues: zip(numbers, script)))
        XCTAssertEqual(result.metrics(for: .scriptscript).parametersSP, Dictionary(uniqueKeysWithValues: zip(numbers, scriptscript)))
    }

    func testAValidExtensionTFMLackingTheLastOperatorSpacingRefusesEachStyle() throws {
        let raw = PackageResources.cmex10_tfm
        // The last TFM table has thirteen parameters. Truncate exactly #13
        // and adjust both header counts, keeping the file valid and #12 intact.
        guard raw.count == 992, raw.prefix(2).elementsEqual([0, 248]),
              raw[22..<24].elementsEqual([0, 13]) else {
            return XCTFail("Unexpected bundled cmex10 TFM shape")
        }
        var shortened = Array(raw.dropLast(4))
        shortened[1] = 247
        shortened[23] = 12
        let partial = try TeXFontMetrics(data: Data(shortened))
        XCTAssertEqual(partial.mathParameter(12, at: 655_360), 393_216)
        XCTAssertNil(partial.mathParameter(13, at: 655_360))

        for style in styles {
            var resolved = selected(resolvedSizes: [655_360, 655_360, 655_360])
            resolved[key(style)] = physical("missing-last-spacing", sizeSP: 655_360)
            XCTAssertThrowsError(try MathRoleMetricAdmission.admit(
                .extensions, descriptor: descriptor, sizes: requested, selected: resolved,
                metricsByName: ["cmex10": cmex(), "missing-last-spacing": partial]
            )) { error in
                XCTAssertEqual(error as? MathRoleMetricAdmission.Failure, .missingParameter(
                    style: style, font: FontInstance(name: "missing-last-spacing", size: 655_360), number: 13
                ))
            }
        }
    }
}
