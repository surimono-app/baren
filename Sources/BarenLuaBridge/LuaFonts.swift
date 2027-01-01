import BarenCore
import BarenLua

/// Experimental. One input set belongs to one document generation. A
/// file name is an exact key in this value, never a host file system path.
package struct LuaFontInputs: Sendable {
    let generation: UInt64
    let files: [String: [UInt8]]

    package init(generation: UInt64, files: [String: [UInt8]]) throws {
        guard files.count <= 16 else { throw LuaFontFailure.resourceLimit }
        var remaining = 32 * 1_048_576
        for (key, bytes) in files {
            guard Self.validName(key) else { throw LuaFontFailure.invalidResourceName }
            guard bytes.count <= min(remaining, 8 * 1_048_576) else { throw LuaFontFailure.resourceLimit }
            remaining -= bytes.count
        }
        self.generation = generation
        self.files = files
    }

    static func validName(_ name: String) -> Bool {
        let bytes = name.utf8.prefix(129)
        guard (5...128).contains(bytes.count), bytes.first != 46,
              bytes.allSatisfy({ (65...90).contains($0) || (97...122).contains($0)
                  || (48...57).contains($0) || $0 == 45 || $0 == 95 || $0 == 46 }) else { return false }
        return name.hasSuffix(".otf") || name.hasSuffix(".ttf")
    }
}

/// Experimental. An unsupported request never triggers a font search.
package enum LuaFontFailure: Error, Equatable {
    case staleGeneration
    case invalidResourceName
    case resourceLimit
    case fontNotGranted(String)
    case invalidSpecification
    case unsupportedOption(String)
    case invalidSize
    case unsupportedFace
    case unsupportedMap
    case invalidMetrics
    case fontLimit
}

/// Experimental. Nominal glyph data, before script shaping or kerning.
package struct LuaNominalGlyph: Sendable, Equatable {
    package let id: Int
    package let width: Double
    package let widthSP: Int64

    init(id: Int, advance: Int, sizeSP: Int, unitsPerEm: Int) {
        self.id = id
        // luaotfload computes the scale first. Multiplying integers before
        // the division can move a result across the half-sp boundary.
        width = Double(advance) * (Double(sizeSP) / Double(unitsPerEm))
        widthSP = Int64((width + 0.5).rounded(.down))
    }
}

/// Experimental. The owner can resolve the selected resource in its
/// original input set and pass this plan to a horizontal OpenType shaper.
package struct LuaHarfFont: Sendable {
    package let id: Int
    package let resource: String
    package let sizeSP: Int
    package let script: String
    package let language: String
    package let features: [String: Bool]
    private let metrics: LuaOpenTypeMetrics
    package var unitsPerEm: Int { metrics.unitsPerEm }
    package var glyphCount: Int { metrics.glyphCount }

    fileprivate init(id: Int, request: LuaFontRequest, metrics: LuaOpenTypeMetrics) {
        self.id = id
        resource = request.resource
        sizeSP = request.sizeSP
        script = request.script
        language = request.language
        features = request.features
        self.metrics = metrics
    }

    package func glyph(for scalar: Unicode.Scalar) -> LuaNominalGlyph? {
        guard let id = metrics.glyph(scalar) else { return nil }
        return glyph(at: id)
    }

    package func glyph(at index: Int) -> LuaNominalGlyph? {
        guard let advance = metrics.advance(index) else { return nil }
        return LuaNominalGlyph(id: index, advance: advance, sizeSP: sizeSP, unitsPerEm: unitsPerEm)
    }
}

/// Experimental. A job publishes the completed engine result and its
/// font definitions together. IDs have no meaning in any other job.
package struct LuaFontJob {
    package let generation: UInt64
    package let result: EngineResult
    package let fonts: [LuaHarfFont]
}

private struct LuaFontRequest: Hashable {
    let resource: String
    let sizeSP: Int
    let script: String
    let language: String
    let features: [String: Bool]

    init(_ arguments: [LuaScalar]) throws {
        guard arguments.count == 2, case .bytes(let bytes) = arguments[0],
              bytes.count <= 512, bytes.allSatisfy({ (33...126).contains($0) }),
              bytes.first == 91, let right = bytes.firstIndex(of: 93),
              right + 1 < bytes.count, bytes[right + 1] == 58 else {
            throw LuaFontFailure.invalidSpecification
        }
        resource = String(decoding: bytes[1..<right], as: UTF8.self)
        guard LuaFontInputs.validName(resource) else { throw LuaFontFailure.invalidResourceName }
        let size: Int?
        switch arguments[1] {
        case .integer(let value): size = Int(exactly: value)
        case .float(let value): size = Int(exactly: value)
        default: size = nil
        }
        guard let size, (1...1_073_741_823).contains(size) else { throw LuaFontFailure.invalidSize }
        sizeSP = size

        // The Harf mode, script, language and four flags are all explicit.
        // Repeated flags take their last value. Order does not affect identity.
        var mode = false
        var script: String?
        var language: String?
        var features: [String: Bool] = [:]
        let list = String(decoding: bytes.dropFirst(right + 2), as: UTF8.self)
        for item in list.split(separator: ";", omittingEmptySubsequences: false) {
            switch item {
            case "mode=harf":
                guard !mode else { throw LuaFontFailure.invalidSpecification }
                mode = true
            case "script=latn", "script=arab", "script=hebr":
                guard script == nil else { throw LuaFontFailure.invalidSpecification }
                script = String(item.dropFirst(7))
            case "language=dflt", "language=ara", "language=iwr":
                guard language == nil else { throw LuaFontFailure.invalidSpecification }
                language = String(item.dropFirst(9))
            case "+liga", "-liga", "+kern", "-kern", "+mark", "-mark", "+mkmk", "-mkmk":
                features[String(item.dropFirst())] = item.first == "+"
            default:
                throw LuaFontFailure.unsupportedOption(String(item))
            }
        }
        guard mode, let script, let language, features.count == 4 else {
            throw LuaFontFailure.invalidSpecification
        }
        self.script = script
        self.language = language
        self.features = features
    }
}

// Private to one synchronous document. Parsed, immutable metrics are
// shared across sizes and feature selections only within this job.
final class LuaFontRegistry {
    static let operations = [LuaOperation(library: "luaotfload", member: "define_font"),
                             LuaOperation(library: "font", member: "nextid"),
                             LuaOperation(library: "font", member: "current")]
    private let inputs: LuaFontInputs
    private var known: [LuaFontRequest: Int] = [:]
    private var metrics: [String: LuaOpenTypeMetrics] = [:]
    private(set) var fonts: [LuaHarfFont] = []

    init(_ inputs: LuaFontInputs, generation: UInt64) throws {
        guard inputs.generation == generation else { throw LuaFontFailure.staleGeneration }
        self.inputs = inputs
    }

    func evaluate(_ operation: LuaOperation, _ arguments: [LuaScalar],
                  checkpoint: () throws -> Void) throws -> [LuaScalar] {
        try checkpoint()
        switch (operation.library, operation.member) {
        case ("font", "current") where arguments.isEmpty:
            // Defining a font never selects it. This subset starts at nullfont.
            return [.integer(0)]
        case ("font", "nextid") where arguments.isEmpty:
            return [.integer(Int64(fonts.count + 1))]
        case ("luaotfload", "define_font"):
            let request = try LuaFontRequest(arguments)
            if let id = known[request] { return [.integer(Int64(id))] }
            guard let bytes = inputs.files[request.resource] else {
                throw LuaFontFailure.fontNotGranted(request.resource)
            }
            guard fonts.count < 256 else { throw LuaFontFailure.fontLimit }
            let face: LuaOpenTypeMetrics
            if let cached = metrics[request.resource] {
                face = cached
            } else {
                face = try LuaOpenTypeMetrics(bytes: bytes, checkpoint: checkpoint)
                metrics[request.resource] = face
            }
            let id = fonts.count + 1
            fonts.append(LuaHarfFont(id: id, request: request, metrics: face))
            known[request] = id
            return [.integer(Int64(id))]
        default:
            throw LuaTeXRegisters.Failure.arguments(operation.member)
        }
    }
}
