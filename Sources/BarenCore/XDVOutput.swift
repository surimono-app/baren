#if os(WASI)
import FoundationEssentials
#else
import Foundation
#endif

extension XDVInspection {
    /// Driver profiles for opt-in output of positioned specials.
    public enum Driver: String, Sendable {
        case xdvipdfmx
    }

    /// Serialize positioned native glyphs in paint order. Mixed page records
    /// require explicit order, which inspect() records starting with 0.20.
    public func encodedXDV() throws -> Data {
        var writer = NativeXDVWriter()
        try writer.write(self)
        return writer.bytes
    }

    /// An image the caller has checked and authorized for the driver.
    /// Exact UTF-8 paths can differ even when Swift compares two strings as equal.
    public struct ImageResource: Sendable {
        public let name: String
        public let pageCount: Int

        public init(_ name: String, pageCount: Int) {
            self.name = name
            self.pageCount = pageCount
        }
    }

    /// Serialize records for a specific driver. Supply authorized, relative
    /// UTF-8 image names without a leading "./". Supply the actual page count
    /// for a PDF and one for PNG or JPEG. Baren neither opens these files nor
    /// runs the driver. A host must confine the driver to the intended assets.
    /// The selected driver permits explicit and range links to URIs and
    /// resolved local destinations. Range links require the inspected linkStack.
    public func encodedXDV(for driver: Driver, images: [ImageResource] = []) throws -> Data {
        try JobDeadline.check()
        var writer = NativeXDVWriter()
        switch driver {
        case .xdvipdfmx:
            writer.driver = try XDVDriverSpecials(images)
        }
        try writer.write(self)
        try JobDeadline.check()
        return writer.bytes
    }

    /// Write a font-free figure document as DVI v2 for dvipdfmx.
    /// The API is experimental and can change in a minor release.
    /// Uses the same authorized images and positioned links as the XDV
    /// driver. Even unused native font declarations are rejected.
    /// The host is responsible for confining the external driver.
    public func encodedFigureDVI(images: [ImageResource] = []) throws -> Data {
        try JobDeadline.check()
        var writer = NativeXDVWriter(format: .dvi, driver: try XDVDriverSpecials(images))
        try writer.write(self)
        try JobDeadline.check()
        return writer.bytes
    }
}

private struct NativeXDVWriter {
    enum Format: UInt8 { case xdv = 7, dvi = 2 }
    var format: Format = .xdv
    var driverName: String { format == .xdv ? "xdvipdfmx" : "dvipdfmx" }
    var bytes = Data()
    var driver: XDVDriverSpecials?
    var links = XDVDriverLinks()
    var x: Int64 = 0, y: Int64 = 0
    var fonts = Set<Int64>()
    var recordCount = 0
    var stack: [(Int64, Int64)] = []
    var maximumDepth = 0, instructions = 0

    /// Recreate the nesting needed by the link driver. The positioned
    /// records still supply absolute coordinates. Pop restores the pen,
    /// while font selection, as in DVI, remains outside the stack.
    mutating func step(unwindTo low: Int, depth: Int) throws {
        // XDV inspection can retain more than the two drivers accept.
        // Check DVI_STACK_DEPTH_MAX before emitting the driver's postamble.
        guard depth <= 256 else { throw failure("\(driverName) link stack exceeds 256") }
        guard low <= stack.count, low <= depth else {
            throw failure("invalid link stack step")
        }
        instructions += stack.count - low + depth - low
        try checkInstructionCount()
        while stack.count > low {
            (x, y) = stack.removeLast()
            bytes.append(142)
        }
        while stack.count < depth {
            stack.append((x, y))
            bytes.append(141)
        }
        maximumDepth = max(maximumDepth, depth)
    }

    let units = [UInt8](arrayLiteral: 0x01, 0x83, 0x92, 0xc0, 0x1c, 0x3b, 0x00, 0x00, 0, 0, 3, 0xe8)

    func failure(_ text: String) -> BarenError {
        BarenError((format == .xdv ? "XDV output: " : "Figure DVI output: ") + text)
    }

    func checkInstructionCount() throws {
        guard instructions <= 2_000_000 else {
            throw failure(format == .xdv ? "too many XDV instructions" : "too many DVI instructions")
        }
    }

    mutating func number(_ value: Int64, _ length: Int, signed: Bool = false) throws {
        let bound = Int64(1) << (length * 8 - (signed ? 1 : 0))
        guard (signed ? -bound : 0) <= value, value < bound else { throw failure("operand outside field range") }
        for index in (0..<length).reversed() {
            bytes.append(UInt8(truncatingIfNeeded: value >> (index * 8)))
        }
    }

    mutating func font(_ f: XDVInspection.Font) throws {
        let name = Array(f.name.utf8)
        guard f.sizeSP > 0, !name.isEmpty, name.count <= 255, !name.contains(0) else { throw failure("invalid native font name or size") }
        bytes.append(252)
        try number(f.id, 4, signed: true)
        try number(f.sizeSP, 4, signed: true)
        let flags: Int64 = (f.vertical ? 0x100 : 0) | (f.rgba != nil ? 0x200 : 0)
            | (f.extend != nil ? 0x1000 : 0) | (f.slant != nil ? 0x2000 : 0) | (f.embolden != nil ? 0x4000 : 0)
        try number(flags, 2)
        try number(Int64(name.count), 1)
        bytes.append(contentsOf: name)
        try number(f.faceIndex, 4)
        if let rgba = f.rgba { try number(rgba, 4) }
        for item in [f.extend, f.slant, f.embolden].compactMap({ $0 }) { try number(item, 4, signed: true) }
    }

    func difference(_ a: Int64, _ b: Int64) throws -> Int64 {
        let (value, overflow) = a.subtractingReportingOverflow(b)
        guard !overflow else { throw failure("coordinate outside supported range") }
        return value
    }

    mutating func move(toX newX: Int64, y newY: Int64) throws {
        if x != newX { instructions += 1; bytes.append(146); try number(difference(newX, x), 4, signed: true) }
        if y != newY { instructions += 1; bytes.append(160); try number(difference(newY, y), 4, signed: true) }
        x = newX
        y = newY
    }

    mutating func run(_ run: XDVInspection.Run) throws {
        guard fonts.contains(run.fontID) else { throw failure("undefined native font") }
        try move(toX: run.xSP, y: run.ySP)
        bytes.append(238)
        try number(run.fontID, 4, signed: true)
        if let text = run.actualText {
            bytes.append(254)
            try number(Int64(text.utf16.count), 2)
            for unit in text.utf16 { try number(Int64(unit), 2) }
        } else { bytes.append(253) }
        try number(run.widthSP, 4, signed: true)
        try number(Int64(run.glyphs.count), 2)
        for g in run.glyphs {
            try number(difference(g.xSP, x), 4, signed: true)
            try number(difference(g.ySP, y), 4, signed: true)
        }
        for g in run.glyphs { try number(g.id, 2) }
        let (next, overflow) = x.addingReportingOverflow(run.widthSP)
        guard !overflow else { throw failure("run width exceeds coordinate range") }
        x = next
        recordCount += run.glyphs.count
    }

    mutating func rule(_ r: XDVInspection.Rule) throws {
        guard r.heightSP > 0, r.widthSP > 0 else { throw failure("empty visible rule") }
        try move(toX: r.xSP, y: r.baselineSP)
        bytes.append(137) // put_rule leaves the horizontal position unchanged.
        try number(r.heightSP, 4, signed: true)
        try number(r.widthSP, 4, signed: true)
    }

    mutating func special(_ s: XDVInspection.Special) throws {
        if let driver, s.payload.starts(with: "pdf:image ".utf8) {
            do {
                try driver.checkImage(s.payload)
                links.drawable(depth: stack.count)
            }
            catch { throw failure("invalid \(driverName) image special: \(error)") }
        } else if driver != nil, s.payload.starts(with: "pdf:ann ".utf8) || s.payload.starts(with: "pdf:dest ".utf8)
                    || XDVDriverLinks.rangeBoundary(s.payload) != nil {
            do { try links.record(s.payload, depth: stack.count) }
            catch { throw failure("invalid \(driverName) link special: \(error)") }
        } else {
            let value = String(decoding: s.payload, as: UTF8.self)
            guard value == "color pop" || ["color push ", "papersize=", "pdf:pagesize "].contains(where: value.hasPrefix)
            else { throw failure("unsupported driver special in positioned output") }
        }
        try move(toX: s.xSP, y: s.ySP)
        bytes.append(242)
        try number(Int64(s.payload.count), 4)
        guard s.payload.count <= XDVInspection.maximumBytes - bytes.count else { throw failure("file exceeds 16 MiB") }
        bytes.append(s.payload)
    }

    mutating func contents(_ page: XDVInspection.Page) throws {
        typealias Op = XDVInspection.Operation
        let counts: [(Op, Int)] = [(.run, page.runs.count), (.rule, page.rules.count), (.special, page.specials.count)]
        guard counts.allSatisfy({ $0.1 <= 150_000 }) else { throw failure("too many page records") }
        let order: [Op]
        if let specified = page.order { order = specified }
        else {
            let present = counts.filter { $0.1 > 0 }
            guard present.count <= 1 else { throw failure("mixed records require paint order") }
            order = present.first.map { Array(repeating: $0.0, count: $0.1) } ?? []
        }
        let steps = driver == nil ? nil : page.linkStack
        if driver != nil {
            let required = links.inRange || page.specials.contains { XDVDriverLinks.rangeBoundary($0.payload) != nil }
            guard !required || (page.order != nil && steps?.count == order.count),
                  steps == nil || required else { throw failure("missing or inconsistent link stack") }
        }
        var i = 0, j = 0, k = 0
        for (index, operation) in order.enumerated() {
            if driver != nil { try JobDeadline.check() }
            if let steps {
                let frame = steps[index]
                try step(unwindTo: Int(frame.unwindTo), depth: Int(frame.depth))
            }
            instructions += 1
            switch operation {
            case .run:
                guard i < page.runs.count else { throw failure("invalid run order") }
                instructions += 1 // native font selection
                if !page.runs[i].glyphs.isEmpty { links.drawable(depth: stack.count) }
                try run(page.runs[i]); i += 1
            case .rule:
                guard j < page.rules.count else { throw failure("invalid rule order") }
                try rule(page.rules[j]); j += 1
            case .special:
                guard k < page.specials.count else { throw failure("invalid special order") }
                try special(page.specials[k]); k += 1
            }
            recordCount += 1
            try checkInstructionCount()
            guard recordCount <= 150_000, bytes.count <= XDVInspection.maximumBytes else { throw failure("too many page records or bytes") }
        }
        if steps != nil {
            try step(unwindTo: 0, depth: 0)
            do { try links.endPage() }
            catch { throw failure("invalid \(driverName) link: \(error)") }
        }
        guard i == page.runs.count, j == page.rules.count, k == page.specials.count else { throw failure("paint order omits page records") }
    }

    mutating func write(_ doc: XDVInspection) throws {
        guard doc.version == 7, doc.pages.count <= 2048, doc.fonts.count <= 4096 else { throw failure("unsupported document") }
        if format == .dvi {
            guard doc.fonts.isEmpty, doc.pages.allSatisfy({ $0.runs.isEmpty }) else {
                throw failure("DVI v2 cannot represent native fonts or glyph runs")
            }
        }
        // Postamble and trailer, font definitions twice, and page boundaries.
        instructions = 2 + doc.fonts.count * 2 + doc.pages.count * 2
        bytes.append(contentsOf: [247, format.rawValue])
        bytes.append(contentsOf: units)
        bytes.append(0)
        for f in doc.fonts {
            guard fonts.insert(f.id).inserted else { throw failure("duplicate font ID") }
            try font(f)
        }
        var previous: Int64 = -1
        for (index, page) in doc.pages.enumerated() {
            if driver != nil { try JobDeadline.check() }
            let start = Int64(bytes.count)
            bytes.append(139)
            let counters = page.counters ?? ([Int64(index + 1)] + [Int64](repeating: 0, count: 9))
            guard counters.count == 10 else { throw failure("expected ten page counters") }
            for value in counters { try number(value, 4, signed: true) }
            try number(previous, 4, signed: true)
            previous = start
            x = 0; y = 0
            try contents(page)
            bytes.append(140)
        }
        if driver != nil {
            do { try links.finish() }
            catch { throw failure("invalid \(driverName) link: \(error)") }
        }
        let post = Int64(bytes.count)
        bytes.append(248)
        try number(previous, 4, signed: true)
        bytes.append(contentsOf: units)
        guard let height = doc.maximumHeightSP, let width = doc.maximumWidthSP else { throw failure("document requires postamble dimensions") }
        try number(height, 4)
        try number(width, 4)
        try number(Int64(maximumDepth), 2)
        try number(Int64(doc.pages.count), 2)
        for f in doc.fonts { try font(f) }
        bytes.append(249)
        try number(post, 4, signed: true)
        bytes.append(contentsOf: [format.rawValue, 223, 223, 223, 223])
        while bytes.count % 4 != 0 { bytes.append(223) }
        guard bytes.count <= XDVInspection.maximumBytes else { throw failure("file exceeds 16 MiB") }
    }
}
