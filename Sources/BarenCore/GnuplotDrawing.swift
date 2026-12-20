/// Decode a single terminal data section into the same typed drawing
/// vocabulary used by the PDF reader. The operand count is exact at every
/// operator. This is not an interpreter or a general drawing stack.
struct GnuplotDrawing {
    let profile: GnuplotEPS.Profile
    let corner: (x: Double, y: Double)
    private var pattern = false
    var cursor: GnuplotCursor
    static let commandLimit = 65_536
    var commands: [PDFDrawing] = [.geometry(.miter(3.8))]
    var path: [PDFDrawing] = []
    var current: (x: Double, y: Double)?
    var stroke: GnuplotEPS.Profile.Stroke?
    private var scale: Double = 1
    private var radius: Double = 31.5
    private var hasLine = false
    private var start: (x: Double, y: Double)?
    private var temporary: GnuplotEPS.Profile.Stroke?

    init(profile: GnuplotEPS.Profile, data: [UInt8], corner: (Double, Double) = (0, 0), at source: SourcePoint) {
        self.corner = corner
        self.profile = profile
        cursor = GnuplotCursor(bytes: data, source: source)
    }

    mutating func decode() throws -> [PDFDrawing] {
        var numbers: [Double] = []
        var count = 0
        while let byte = cursor.peek() {
            if (48...57).contains(byte) || byte == 45 || byte == 46 || byte == 43 {
                guard numbers.count < 7 else { throw cursor.error("Too many plot operands") }
                numbers.append(try cursor.number())
                continue
            }
            if count.isMultiple(of: 512) { try JobDeadline.check() }
            let op = try cursor.word()
            try execute(op, numbers)
            numbers.removeAll(keepingCapacity: true)
            count += 1
            guard count <= Self.commandLimit, commands.count <= Self.commandLimit, path.count <= 4096 else {
                throw cursor.error("Gnuplot drawing limit exceeded")
            }
        }
        guard numbers.isEmpty, path.isEmpty, temporary == nil, !pattern, commands.count > 1 else {
            throw cursor.error("Incomplete Gnuplot drawing")
        }
        return commands
    }

    private mutating func execute(_ op: String, _ values: [Double]) throws {
        if pattern && !["N", "M", "V", "L", "R", "Z", "Pattern2"].contains(op) {
            throw cursor.error("Unexpected operator in Gnuplot pattern")
        }
        switch (op, values.count) {
        case ("M", 2), ("N", 2), ("L", 2), ("V", 2), ("R", 2):
            if op == "N" { clearPath() }
            var x = values[0], y = values[1]
            if op == "V" || op == "R" {
                guard let current else { throw cursor.error("Relative plot path without current point") }
                x += current.x
                y += current.y
            }
            guard abs(x) <= 65_536, abs(y) <= 65_536 else { throw cursor.error("Plot coordinate out of range") }
            if op == "V" || op == "L" {
                guard current != nil else { throw cursor.error("Plot line without current point") }
                path.append(.geometry(.line([x, y])))
                hasLine = true
            } else {
                path.append(.geometry(.move([x, y])))
                start = (x, y)
            }
            current = (x, y)
        case ("Z", 0):
            guard let start, hasLine else { throw cursor.error("Missing plot subpath") }
            path.append(.geometry(.closePath))
            current = start
        case ("stroke", 0):
            try flush()
        case ("UL", 1), ("UP", 1):
            guard values[0] > 0, values[0] <= 100, temporary == nil else { throw cursor.error("Invalid plot scale") }
            if op == "UL" { scale = values[0] }
            else { radius = values[0] * 31.5 }
        case ("C", 3):
            guard stroke != nil, values.allSatisfy({ (0...1).contains($0) }) else { throw cursor.error("Invalid plot color") }
            stroke?.ink = try RGBComponents(red: values[0], green: values[1], blue: values[2])
        case ("LCb", 0), ("LCa", 0), ("LC2", 0):
            try cursor.require("setrgbcolor")
            guard stroke != nil else { throw cursor.error("Missing plot style") }
            stroke?.ink = RGBComponents(packed: op == "LC2" ? 0x0000ff : 0)
        case ("Star", 2):
            try flush()
            stroke?.dash = []
            let x = values[0], y = values[1], r = radius
            guard abs(x) + r <= 65_536, abs(y) + r <= 65_536 else {
                throw cursor.error("Gnuplot point symbol out of range")
            }
            for (dx, dy) in [(0.0, r), (r, 0.0), (r, -r), (r, r)] {
                path.append(.geometry(.move([x - dx, y - dy])))
                path.append(.geometry(.line([x + dx, y + dy])))
            }
            hasLine = true
            try flush()
        case ("[", 0), ("currentpoint", 0):
            guard let point = current, !hasLine else { throw cursor.error("Expected an isolated label position") }
            clearPath()
            try label(at: point, rotated: op == "currentpoint")
        case ("gsave", 0):
            guard path.isEmpty, temporary == nil, let style = stroke else { throw cursor.error("Unexpected plot save") }
            if cursor.peek() == 91 {
                try cursor.require("[", "]", "0", "setdash")
                temporary = style
                stroke?.dash = []
            } else {
                pattern = true
            }
        case ("Pattern2", 0):
            guard pattern, hasLine else { throw cursor.error("Missing Gnuplot pattern region") }
            try cursor.require("fill", "grestore")
            try patternFill()
            clearPath()
            pattern = false
        case ("PatternFill", 7):
            try legend(values)
        case ("grestore", 0):
            guard path.isEmpty, let prior = temporary else { throw cursor.error("Unexpected plot restore") }
            stroke = prior
            temporary = nil
        default:
            guard values.isEmpty, let style = try profile.stroke(op, scale: scale) else {
                throw cursor.error("Unsupported Gnuplot operator or arity")
            }
            try flush()
            stroke = style
        }
    }

    private mutating func clearPath() {
        path.removeAll(keepingCapacity: true)
        start = nil
        current = nil
        hasLine = false
    }

    private mutating func flush() throws {
        if hasLine {
            guard let stroke else { throw cursor.error("Plot path has no stroke style") }
            commands += [.geometry(.width(stroke.width)), .geometry(.dash(stroke.dash, 0)),
                         .color(stroke.ink, stroke: true)]
            commands += path
            commands.append(.paint(.stroke, thenStroke: false))
        }
        clearPath()
    }
}

extension GnuplotEPS.Profile {
    struct Stroke {
        var width: Double
        var dash: [Double]
        var ink: RGBComponents
    }

    /// Each terminal version assigns its own dash array to a numbered
    /// line type. Axis dashes instead use max(1, UL) in both versions.
    func stroke(_ name: String, scale: Double) throws -> Stroke? {
        let width = lineWidth * scale
        let black = RGBComponents(packed: 0)
        switch name {
        case "LTB" where version == .v52:
            return Stroke(width: 2 * width, dash: [], ink: black)
        case "LTb":
            return Stroke(width: version == .v46 ? 2 * width : width, dash: [], ink: black)
        case "LTa":
            // In both verified prologs UL uses 10*max(1,UL) for udl.
            // Dashlength is used by dl1/dl2, never by this axis type.
            let unit = 10 * max(1, scale)
            return Stroke(width: width / 2, dash: [unit, 2 * unit], ink: black)
        default: break
        }
        guard name.utf8.count == 3, name.hasPrefix("LT"), let n = name.utf8.last, (48...56).contains(n) else { return nil }
        let i = Int(n) - 48
        let colors = [0xff0000, 0x00ff00, 0x0000ff, 0xff00ff, 0x00ffff, 0xffff00, 0]
        let ink: RGBComponents
        switch i {
        case 7: ink = try RGBComponents(red: 1, green: 0.3, blue: 0)
        case 8: ink = try RGBComponents(red: 0.5, green: 0.5, blue: 0.5)
        default: ink = RGBComponents(packed: colors[i])
        }
        let patterns: [[Double]]
        switch version {
        case .v46:
            patterns = [[], [4,2], [2,3], [1,1.5], [6,2,1,2], [3,3,1,3], [2,2,2,6],
                        [1,2,6,2,1,2], [2,2,2,2,2,2,2,4]]
        case .v52:
            patterns = [[], [2,3], [1,1.5], [6,2,1,2], [1,2,6,2,1,2], [4,2],
                        [1.5,1.5,1.5,1.5,1.5,6], [3,3,1,3], [2,2,2,6]]
        }
        let unit = 10 * dashLength * (version == .v46 ? 1 : scale)
        return Stroke(width: width, dash: patterns[i].map { $0 * unit }, ink: ink)
    }
}
