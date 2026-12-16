/// Numeric cross-check for one observed OT1 operator (family 0) slot.
/// The caller supplies an independent reference and a trusted metric catalog.
/// Success proves neither font provenance nor support for an entire face.
/// This does not resolve NFSS declarations, register a font, or render a glyph.
enum MathOperatorMetricAdmission {
    struct Dimensions: Equatable {
        let advanceSP, heightSP, depthSP, italicCorrectionSP: Int64
    }

    struct Reference {
        let descriptor: String
        let physical: FontInstance
        let slot: UInt8
        let dimensions: Dimensions
    }

    enum Failure: Error, Equatable {
        case invalidDescriptor(String)
        case invalidRequest(NFSSSelectionKey)
        case invalidReference(FontInstance)
        case unresolved(NFSSSelectionKey)
        case differentFace(expected: FontInstance, actual: FontInstance)
        case missingMetric(FontInstance)
        case missingSlot(font: FontInstance, slot: UInt8)
        case differentDimensions(font: FontInstance, slot: UInt8, expected: Dimensions, actual: Dimensions)
    }

    /// Check only this style and slot. The NFSS request can differ from the
    /// selected font scale. Compare the raw advance, not the width of a box
    /// with italic correction added. A negative depth is significant.
    static func verify(
        _ reference: Reference, style: MathStyle, sizes: NFSSMathSizes,
        selected: [NFSSSelectionKey: NFSSPhysicalFont], metricsByName: [String: TeXFontMetrics]
    ) throws {
        let descriptor = reference.descriptor
        let fields = descriptor.split(separator: "/", omittingEmptySubsequences: false)
        guard fields.count == 4, fields[0] == "OT1", fields.allSatisfy({ !$0.isEmpty }) else {
            throw Failure.invalidDescriptor(descriptor)
        }
        let request = NFSSSelectionKey(descriptor: descriptor, size: sizes.size(style))
        let limit: Int64 = 1 << 27
        guard request.size > 0, request.size < limit else { throw Failure.invalidRequest(request) }
        let expected = reference.physical
        guard !expected.name.isEmpty, expected.size > 0, expected.size < limit else {
            throw Failure.invalidReference(expected)
        }
        guard let resolved = selected[request] else { throw Failure.unresolved(request) }
        let face = FontInstance(name: resolved.name, size: resolved.sizeSP)
        guard face == expected else { throw Failure.differentFace(expected: expected, actual: face) }
        guard let metric = metricsByName[face.name] else { throw Failure.missingMetric(face) }

        let slot = reference.slot
        guard let advance = metric.width(of: slot, at: face.size),
              let height = metric.height(of: slot, at: face.size),
              let depth = metric.depth(of: slot, at: face.size),
              let italic = metric.italicCorrection(of: slot, at: face.size) else {
            throw Failure.missingSlot(font: face, slot: slot)
        }
        let actual = Dimensions(advanceSP: advance, heightSP: height, depthSP: depth, italicCorrectionSP: italic)
        guard actual == reference.dimensions else {
            throw Failure.differentDimensions(font: face, slot: slot, expected: reference.dimensions, actual: actual)
        }
    }
}
