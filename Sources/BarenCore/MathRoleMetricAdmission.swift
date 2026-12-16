/// Numeric admission for one already-resolved family-2 or family-3 math role.
/// This is not an NFSS resolver, a glyph check, or a registration operation.
/// The existing compiler does not invoke this candidate gate.
struct MathRoleMetricAdmission {
    enum Role: Equatable {
        case symbols
        case extensions

        fileprivate var requiredParameters: [Int] {
            switch self {
            // x-height, quad, and the family-2 math dimensions through the axis.
            case .symbols: return [5, 6] + Array(8...22)
            // The family-3 rule thickness and five large-operator spacings.
            case .extensions: return Array(8...13)
            }
        }
    }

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

    let role: Role
    private let text, script, scriptscript: StyleMetrics

    private init(role: Role, text: StyleMetrics, script: StyleMetrics, scriptscript: StyleMetrics) {
        self.role = role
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
    /// The caller establishes the role; a complete metric set alone does not
    /// prove the supplied selection belongs in that family.
    static func admit(
        _ role: Role, descriptor: String, sizes: NFSSMathSizes,
        selected: [NFSSSelectionKey: NFSSPhysicalFont], metricsByName: [String: TeXFontMetrics]
    ) throws -> Self {
        let fields = descriptor.split(separator: "/", omittingEmptySubsequences: false)
        guard fields.count == 4, fields.allSatisfy({ !$0.isEmpty }) else {
            throw Failure.invalidDescriptor(descriptor)
        }

        let required = role.requiredParameters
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

            // TeX zero-fills parameters through #7. The contiguous TFM
            // table must still reach #22 for symbols or #13 for extensions,
            // proving the earlier selected fields are present. Scale the
            // actual 12.20 words; zero is not a missing value.
            var values: [Int: Int64] = [:]
            for number in required {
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

        return try Self(role: role, text: check(.text), script: check(.script), scriptscript: check(.scriptscript))
    }
}
