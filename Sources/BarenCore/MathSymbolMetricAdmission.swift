/// Numeric admission for one already-resolved family-2 symbol role.
/// This is not an NFSS resolver, a glyph check, or a registration operation.
/// The compiler's existing metric fallback does not use this candidate gate.
struct MathSymbolMetricAdmission {
    enum Failure: Error, Equatable {
        case invalidDescriptor(String)
        case invalidRequestedSize(style: MathStyle, sizeSP: Int64)
        case unresolved(style: MathStyle, request: NFSSSelectionKey)
        case invalidPhysicalSize(style: MathStyle, font: FontInstance)
        case missingMetric(style: MathStyle, font: FontInstance)
        case missingParameter(style: MathStyle, font: FontInstance, number: Int)
    }

    struct StyleMetrics {
        let request: NFSSSelectionKey
        let physical: FontInstance
        let parametersSP: [Int: Int64]

        fileprivate init(request: NFSSSelectionKey, physical: FontInstance, parametersSP: [Int: Int64]) {
            self.request = request
            self.physical = physical
            self.parametersSP = parametersSP
        }
    }

    private let text, script, scriptscript: StyleMetrics

    private init(text: StyleMetrics, script: StyleMetrics, scriptscript: StyleMetrics) {
        self.text = text
        self.script = script
        self.scriptscript = scriptscript
    }

    func metrics(for style: MathStyle) -> StyleMetrics {
        switch style {
        case .display, .text: return text
        case .script: return script
        case .scriptscript: return scriptscript
        }
    }

    /// Only the exact NFSS key is considered. Metric provenance belongs to
    /// the caller supplying `metricsByName`; this gate never discovers a TFM
    /// or substitutes another font when a selected name is unavailable.
    static func admit(
        descriptor: String, sizes: NFSSMathSizes,
        selected: [NFSSSelectionKey: NFSSPhysicalFont], metricsByName: [String: TeXFontMetrics]
    ) throws -> Self {
        let fields = descriptor.split(separator: "/", omittingEmptySubsequences: false)
        guard fields.count == 4, fields.allSatisfy({ !$0.isEmpty }) else {
            throw Failure.invalidDescriptor(descriptor)
        }

        func check(_ style: MathStyle) throws -> StyleMetrics {
            // TeX's font scale range is narrower than the dimension range.
            let limit: Int64 = 1 << 27
            let requested = sizes.size(style)
            guard requested > 0, requested < limit else {
                throw Failure.invalidRequestedSize(style: style, sizeSP: requested)
            }
            let request = NFSSSelectionKey(descriptor: descriptor, size: requested)
            guard let resolved = selected[request] else { throw Failure.unresolved(style: style, request: request) }
            let physical = FontInstance(name: resolved.name, size: resolved.sizeSP)
            guard physical.size > 0, physical.size < limit else {
                throw Failure.invalidPhysicalSize(style: style, font: physical)
            }
            guard !physical.name.isEmpty, let metric = metricsByName[physical.name] else {
                throw Failure.missingMetric(style: style, font: physical)
            }

            // TeX fills missing parameters through #7 with zero, but family 2
            // must supply all its math dimensions through #22. Read the actual
            // 12.20 words at the selected size; zero is not a missing value.
            var values: [Int: Int64] = [:]
            for number in [5, 6] + Array(8...22) {
                let value: Int64?
                switch number {
                case 5: value = metric.xHeight(at: physical.size)
                case 6: value = metric.quad(at: physical.size)
                default: value = metric.mathParameter(number, at: physical.size)
                }
                guard let value else { throw Failure.missingParameter(style: style, font: physical, number: number) }
                values[number] = value
            }
            return StyleMetrics(request: request, physical: physical, parametersSP: values)
        }

        return try Self(text: check(.text), script: check(.script), scriptscript: check(.scriptscript))
    }
}
