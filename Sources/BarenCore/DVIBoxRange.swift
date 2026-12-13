/// Internal identity of an intact horizontal box. It follows the painted
/// material until page composition, glyph expansion and Reader sizing end.
/// The document exposes only ranges in physical paint order, never identity.
final class DVIBoxIdentity: Sendable {}

public struct DVIBoxRange: Codable, Sendable, Equatable {
    public let first: Int
    public let last: Int
}

extension BarenPage {
    mutating func retainDVIBoxRanges() {
        guard let order = paintOrder else { return }
        var ranges: [DVIBoxRange] = []
        var active: DVIBoxIdentity?
        var first = 0
        for (index, step) in order.enumerated() {
            let box: DVIBoxIdentity?
            switch step.kind {
            case "run": box = runs[step.index].dviBox
            case "rule": box = rules[step.index].dviBox
            default: box = nil
            }
            if box !== active {
                if active != nil { ranges.append(DVIBoxRange(first: first, last: index - 1)) }
                active = box
                first = index
            }
        }
        if active != nil { ranges.append(DVIBoxRange(first: first, last: order.count - 1)) }
        if !ranges.isEmpty { dviBoxRanges = ranges }
    }
}
