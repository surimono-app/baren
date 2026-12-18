/// A mark-only return does not start a page. Any real contribution,
/// including a destination, requires replay of the already composed
/// suffix before the source token resumes. Writes stay pending until
/// an actual physical shipout in either case.
enum NativeOutputReturn {
    case prefix([(LayoutMark, SourcePoint)])
    case contributions([NativeOutputContribution], suffix: [NativeOutputContribution])

    struct Builder {
        private var prefix: [(LayoutMark, SourcePoint)] = []
        private var material: [NativeOutputContribution] = []

        mutating func append(_ node: NativeOutputContribution) {
            // Keep a pure prefix compact. If a later node requires replay,
            // carry the earlier marks into that list with their existing IDs.
            if material.isEmpty {
                switch node {
                case .box, .glue, .kern, .penalty, .mark(.anchor, _):
                    material = prefix.map { .mark($0.0, $0.1) }
                    prefix.removeAll()
                case let .mark(mark, point):
                    prefix.append((mark, point))
                    return
                }
            }
            material.append(node)
        }

        func finish(suffix: () throws -> [NativeOutputContribution]) rethrows -> NativeOutputReturn {
            if material.isEmpty { return .prefix(prefix) }
            return .contributions(material, suffix: try suffix())
        }
    }
}

extension NativeCustomOutput {
    /// Only destinations in the reinstalled suffix are registered again.
    /// A mark prefix leaves the ordinary carried column in control of them.
    func rebuiltDestinations(hasCarriedNotes: Bool) throws -> [String]? {
        guard case let .contributions(_, suffix) = returned else { return nil }
        guard !hasCarriedNotes else {
            throw BarenError("Incomplete native contribution suffix after custom output")
        }
        var rebuilt: [String] = []
        for node in suffix {
            switch node {
            case .box(let box, _, _): rebuilt += try material.nativeColumnDestinations(in: box)
            case .mark(.anchor(let id), _): rebuilt.append(id)
            default: break
            }
        }
        guard verticalPageSize > 0 else {
            throw BarenError("Returned native output material requires a positive page goal")
        }
        return rebuilt
    }
}
