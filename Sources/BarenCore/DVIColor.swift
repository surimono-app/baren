/// Dvips color specials are ordered whatsits. A saved box can be measured without
/// being drawn, and the same box can later be painted under different colors.
public enum DVIColorSpecial: Equatable, Sendable {
    case push(Int)
    case pop
    case set(Int)

    static func parse(_ text: String) -> Self? {
        let words = text.split(whereSeparator: { $0 == " " || $0 == "\n" || $0 == "\t" })
        guard words.first == "color", words.count >= 2 else { return nil }
        if words[1] == "pop" { return words.count == 2 ? .pop : nil }
        let push = words[1] == "push"
        let spec = words.dropFirst(push ? 2 : 1)
        guard let model = spec.first else { return nil }
        let names = ["Black": 0x000000, "White": 0xffffff, "Red": 0xff0000,
                     "Green": 0x00ff00, "Blue": 0x0000ff, "Cyan": 0x00ffff,
                     "Magenta": 0xff00ff, "Yellow": 0xffff00]
        if spec.count == 1, let rgb = names[String(model)] { return push ? .push(rgb) : .set(rgb) }
        let values = spec.dropFirst().compactMap { Double($0) }
        guard values.count == spec.count - 1, values.allSatisfy({ (0...1).contains($0) }) else { return nil }
        let channels: [Double]
        switch (model, values.count) {
        case ("gray", 1): channels = Array(repeating: values[0], count: 3)
        case ("rgb", 3): channels = values
        case ("cmyk", 4): channels = values.prefix(3).map { max(0, 1 - $0 - values[3]) }
        case ("hsb", 3):
            let h = values[0] * 6, s = values[1], v = values[2]
            let fraction = h - Double(Int(h))
            let low = v * (1 - s), down = v * (1 - fraction * s), up = v * (1 - (1 - fraction) * s)
            channels = [[v, up, low], [down, v, low], [low, v, up],
                        [low, down, v], [up, low, v], [v, low, down]][Int(h) % 6]
        default: return nil
        }
        let rgb = channels.reduce(0) { ($0 << 8) | Int(($1 * 255).rounded()) }
        return push ? .push(rgb) : .set(rgb)
    }

    var paintStep: PaintStep {
        switch self {
        case .push(let rgb): return PaintStep(kind: "colorPush", index: rgb)
        case .pop: return PaintStep(kind: "colorPop", index: 0)
        case .set(let rgb): return PaintStep(kind: "colorSet", index: rgb)
        }
    }
}

extension PaintStep {
    var isColor: Bool { kind == "colorPush" || kind == "colorPop" || kind == "colorSet" }
}

extension BarenPage {
    mutating func appendColor(_ special: DVIColorSpecial) {
        trackPaintOrder()
        paintOrder?.append(special.paintStep)
    }

    var paintCount: Int { paintOrder?.count ?? (runs.count + rules.count) }
}

/// Resolve only after floats, page breaks, copied boxes and running heads have
/// acquired their final paint order. The exported IR contains ordinary sRGB ink.
struct DVIColorStack {
    private var current: Int?
    private var saved: [Int?] = []

    mutating func apply(to page: inout BarenPage) throws {
        guard let order = page.paintOrder else {
            if let current {
                for i in page.runs.indices { page.runs[i].fillRGB = current }
                for i in page.rules.indices { page.rules[i].fillRGB = current }
            }
            return
        }
        let hasPGF = page.rules.contains { $0.pgf != nil }
        var hasSpecials = false
        var pgfInks: [PaintStep] = []
        for step in order {
            switch step.kind {
            case "colorPush":
                guard saved.count < 32768 else { throw BarenError("DVI color stack limit exceeded") }
                saved.append(current)
                current = step.index
                hasSpecials = true
            case "colorPop":
                guard !saved.isEmpty else { throw BarenError("Cannot pop the empty DVI color stack") }
                current = saved.removeLast()
                hasSpecials = true
            case "colorSet":
                current = step.index
                hasSpecials = true
            case "run": if let current { page.runs[step.index].fillRGB = current }
            case "rule": if let current { page.rules[step.index].fillRGB = current }
            default: throw BarenError("Unknown paint operation")
            }
            // dvips emits a color operator at each change even if the DVI
            // color value repeats. A PGF setrgbcolor can intervene between
            // them. Preserve the event, including its position in a saved box.
            if hasPGF {
                pgfInks.append(step.isColor ? PaintStep(kind: "pgfInk", index: current ?? -1) : step)
            }
        }
        if hasSpecials { page.paintOrder = hasPGF ? pgfInks : order.filter { !$0.isColor } }
    }
}
