/// Dvips color specials are ordered whatsits. A saved box can be measured without
/// being drawn, and the same box can later be painted under different colors.
package enum DVIColorSpecial: Equatable, Sendable {
    case push(Int)
    /// RGB/gray components retain the original driver's binary32 operands.
    /// The packed cases remain available for the fixed palette and legacy
    /// CMYK/HSB projection; they do not claim color-managed conversion.
    case pushRGB(RGBComponents)
    case pop
    case set(Int)
    case setRGB(RGBComponents)
    /// Raw dvips black changes the PostScript graphics state, not its color
    /// stack. The direct-PDF profile retains the parsed but inactive event.
    case postScriptBlack
    case ignoredPostScriptBlack
    /// Exact binary RGB channels avoid silently rounding real PostScript ink
    /// into the document's eight-bit color representation.
    case postScriptRGB(Int)
    case ignoredPostScriptRGB(Int)
    case postScriptComponents(RGBComponents)
    case ignoredPostScriptComponents(RGBComponents)

    // dvips writes plain, unsigned decimal components. Keep this grammar
    // separate from general PostScript numbers. Check the decimal range
    // before conversion, including values just above 1 that round to 1.
    private static func postScriptChannel(_ word: String) -> Double? {
        if word == "0" { return 0 }
        if word == "1" { return 1 }
        let bytes = word.utf8
        guard let point = bytes.firstIndex(of: UInt8(ascii: ".")) else { return nil }
        let whole = bytes[..<point]
        let fraction = bytes[bytes.index(after: point)...]
        let zero = UInt8(ascii: "0"), one = UInt8(ascii: "1")
        guard whole.isEmpty || whole.elementsEqual([zero]) || whole.elementsEqual([one]),
              (1...16).contains(fraction.count), fraction.allSatisfy({ (zero...UInt8(ascii: "9")).contains($0) }),
              whole.first != one || fraction.allSatisfy({ $0 == zero }),
              let value = Float(word) else { return nil }
        return Double(value)
    }

    static func parse(_ text: String) -> Self? {
        func psSpace(_ byte: UInt8) -> Bool { [9, 10, 12, 13, 32].contains(byte) }
        if text.utf8.count <= 128 {
            let ps = text.utf8.split(whereSeparator: psSpace).map { String(decoding: $0, as: UTF8.self) }
            if ps == ["ps:", "0", "setgray"] { return .postScriptBlack }
            if ps.count == 5, ps.first == "ps:", ps.last == "setrgbcolor",
               let red = postScriptChannel(ps[1]), let green = postScriptChannel(ps[2]),
               let blue = postScriptChannel(ps[3]),
               let ink = try? RGBComponents(red: red, green: green, blue: blue) {
                return ink.unquantized.map(Self.postScriptComponents) ?? .postScriptRGB(ink.packed)
            }
        }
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
        case ("gray", 1): channels = Array(repeating: Double(Float(values[0])), count: 3)
        case ("rgb", 3): channels = values.map { Double(Float($0)) }
        case ("cmyk", 4): channels = values.prefix(3).map { max(0, 1 - $0 - values[3]) }
        case ("hsb", 3):
            let h = values[0] * 6, s = values[1], v = values[2]
            let fraction = h - Double(Int(h))
            let low = v * (1 - s), down = v * (1 - fraction * s), up = v * (1 - (1 - fraction) * s)
            channels = [[v, up, low], [down, v, low], [low, v, up],
                        [low, down, v], [up, low, v], [v, low, down]][Int(h) % 6]
        default: return nil
        }
        if model == "rgb" || model == "gray" {
            guard let rgb = try? RGBComponents(red: channels[0], green: channels[1], blue: channels[2]) else { return nil }
            if rgb.unquantized != nil { return push ? .pushRGB(rgb) : .setRGB(rgb) }
            return push ? .push(rgb.packed) : .set(rgb.packed)
        }
        let rgb = channels.reduce(0) { ($0 << 8) | Int(($1 * 255).rounded()) }
        return push ? .push(rgb) : .set(rgb)
    }

    var assignedInk: RGBComponents? {
        switch self {
        case .set(let rgb): return RGBComponents(packed: rgb)
        case .setRGB(let rgb): return rgb
        default: return nil
        }
    }

    // A kernel reset to the default black can keep an uncolored page's
    // original ink representation. Resolve this only in final paint order,
    // since a preceding column or page may still have an open color stack.
    var columnPaintStep: PaintStep {
        self == .push(0) ? PaintStep(kind: "columnBlackPush", index: 0) : paintStep
    }

    var paintStep: PaintStep {
        switch self {
        case .push(let rgb): return PaintStep(kind: "colorPush", index: rgb)
        case .pushRGB(let rgb): return PaintStep(kind: "colorPush", index: rgb.packed, ink: rgb)
        case .pop: return PaintStep(kind: "colorPop", index: 0)
        case .set(let rgb): return PaintStep(kind: "colorSet", index: rgb)
        case .setRGB(let rgb): return PaintStep(kind: "colorSet", index: rgb.packed, ink: rgb)
        case .postScriptBlack: return PaintStep(kind: "postScriptBlack", index: 0)
        case .ignoredPostScriptBlack: return PaintStep(kind: "ignoredPostScriptBlack", index: 0)
        case .postScriptRGB(let rgb): return PaintStep(kind: "postScriptRGB", index: rgb)
        case .ignoredPostScriptRGB(let rgb): return PaintStep(kind: "ignoredPostScriptRGB", index: rgb)
        case .postScriptComponents(let rgb): return PaintStep(kind: "postScriptRGB", index: rgb.packed, ink: rgb)
        case .ignoredPostScriptComponents(let rgb): return PaintStep(kind: "ignoredPostScriptRGB", index: rgb.packed, ink: rgb)
        }
    }
}

extension PaintStep {
    var isColor: Bool {
        kind == "colorPush" || kind == "columnBlackPush" || kind == "colorPop" || kind == "colorSet"
            || kind == "postScriptBlack" || kind == "ignoredPostScriptBlack"
            || kind == "postScriptRGB" || kind == "ignoredPostScriptRGB"
    }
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
    static let maximumDepth = 32768
    private var current: RGBComponents?
    private var saved: [RGBComponents?] = []

    mutating func apply(to page: inout BarenPage) throws {
        guard let order = page.paintOrder else {
            if let current {
                for i in page.runs.indices { page.runs[i].setInk(current) }
                for i in page.rules.indices { page.rules[i].setInk(current) }
            }
            return
        }
        let hasPGF = page.rules.contains { $0.pgf != nil }
        if order.contains(where: { $0.kind == "postScriptBlack" || $0.kind == "postScriptRGB" }),
           let special = page.rules.first(where: { $0.pgf?.isPageTransform == true })?.pgf,
           case .pageTransform(let node) = special.body {
            let kind = node.body.isScale ? "scale" : "rotation"
            throw BarenError("Raw PostScript color combined with graphics \(kind) is unsupported")
        }
        // Each dvips page starts with the logical color preserved by its
        // prescan. A raw PostScript change does not survive that page setup.
        var physicalInk = current
        var hasSpecials = false
        // The PGF pass needs the page's starting ink even if no color whatsit
        // occurs on this page. It resolves text-box save/restore in paint order.
        var pgfInks: [PaintStep] = hasPGF ? [PaintStep(kind: "pgfPageInk", index: current?.packed ?? -1, ink: current)] : []
        for step in order {
            switch step.kind {
            case "colorPush", "columnBlackPush":
                guard saved.count < Self.maximumDepth else { throw BarenError("DVI color stack limit exceeded") }
                saved.append(current)
                if step.kind == "colorPush" || current != nil || physicalInk != nil || hasPGF {
                    current = step.ink ?? RGBComponents(packed: step.index)
                }
                physicalInk = current
                hasSpecials = true
            case "colorPop":
                guard !saved.isEmpty else { throw BarenError("Cannot pop the empty DVI color stack") }
                current = saved.removeLast()
                physicalInk = current
                hasSpecials = true
            case "colorSet":
                // dvips discards its complete color history and warns for a
                // global change inside pushed scopes. Its recovery also
                // tolerates extra pops; this bounded stack does neither.
                guard saved.isEmpty else {
                    throw BarenError("A global DVI color change inside a pushed color scope is unsupported")
                }
                current = step.ink ?? RGBComponents(packed: step.index)
                physicalInk = current
                hasSpecials = true
            case "postScriptBlack":
                physicalInk = RGBComponents(packed: 0)
                hasSpecials = true
            case "postScriptRGB":
                physicalInk = step.ink ?? RGBComponents(packed: step.index)
                hasSpecials = true
            case "ignoredPostScriptBlack", "ignoredPostScriptRGB":
                hasSpecials = true
                continue
            case "run": if let physicalInk { page.runs[step.index].setInk(physicalInk) }
            case "rule":
                if let physicalInk { page.rules[step.index].setInk(physicalInk) }
            default: throw BarenError("Unknown paint operation")
            }
            // dvips emits a color operator at each change even if the DVI
            // color value repeats. A PGF setrgbcolor can intervene between
            // them. Preserve the event, including its position in a saved box.
            if hasPGF {
                if step.kind == "postScriptBlack" {
                    pgfInks.append(PaintStep(kind: "pgfRawBlack", index: 0))
                } else if step.kind == "postScriptRGB" {
                    pgfInks.append(PaintStep(kind: "pgfRawRGB", index: step.index, ink: step.ink))
                } else {
                    pgfInks.append(step.isColor ? PaintStep(kind: "pgfInk", index: physicalInk?.packed ?? -1, ink: physicalInk) : step)
                }
            }
        }
        if hasPGF { page.paintOrder = pgfInks }
        else if hasSpecials { page.paintOrder = order.filter { !$0.isColor } }
    }
}
